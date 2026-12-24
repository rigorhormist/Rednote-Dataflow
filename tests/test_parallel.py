"""Offline concurrency checks. No account, external MCP or real Codex calls."""
import asyncio
import unittest
from unittest.mock import AsyncMock,patch

import transport
from discovery import Query, Run, PARALLEL_DETAILS
from test_discovery import batch, identifier
from test_workspace import model,server


class ParallelReads(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.db=model.Store(':memory:')
        self.addCleanup(self.db.db.close)
        self.workspace=server.Workspace(self.db)
        self.ids=self.db.cache_feeds(batch(1,12)['feeds'])
        self.started=asyncio.Queue()
        self.blocked={nid:asyncio.Event() for nid in self.ids}
        self.active=set()
        self.stopped=set()
        self.errors=set()
        self.peak=0
        self.network=AsyncMock(side_effect=self.fake)
        for operation in (patch.object(transport,'read_tool',self.network),
                          patch.object(transport,'call',self.network),
                          patch.object(server.writer,'run_codex',side_effect=AssertionError('No CLI'))):
            operation.start()
            self.addCleanup(operation.stop)

    def run_for(self,limit):
        request=Query(query='两种玩法',readLimit=limit)
        snapshot={'ids':self.ids,'id':'before','request':request.model_dump()}
        return Run(self.db,request,revisit=snapshot,shared_details=self.workspace.details)

    async def fake(self,name,args):
        self.assertIn(name,('get_feed_detail','detail'))
        nid=args['feed_id']
        self.assertNotIn(nid,self.active)
        self.started.put_nowait(nid)
        self.active.add(nid)
        self.peak=max(self.peak,len(self.active))
        try:
            await self.blocked[nid].wait()
            if nid in self.errors:raise transport.XhsError('服务暂不可用')
            return {'data':{'note':{'noteId':nid,'desc':'公开正文 '+str(self.ids.index(nid)+1)},
                            'comments':{'list':[]}}}
        except asyncio.CancelledError:
            self.stopped.add(nid)
            raise
        finally:
            self.active.remove(nid)

    async def wait_starts(self,n):
        return [await asyncio.wait_for(self.started.get(),1) for _ in range(n)]

    async def test_sliding_window_preserves_rank_and_refills_without_a_batch_barrier(self):
        run=self.run_for(6)
        order=[run.source(n) for n in run._source_order(run.public_titles)]
        task=asyncio.create_task(run.prepare_sources())
        first,second,third=await self.wait_starts(3)
        self.assertEqual(len(self.active),3)
        self.assertIn('并行',run.phase)
        self.blocked[second].set()
        fourth,=await self.wait_starts(1)
        self.assertEqual(self.active,{first,third,fourth})
        self.assertEqual(run.read_count,1)
        self.blocked[fourth].set()
        fifth,=await self.wait_starts(1)
        self.blocked[third].set()
        sixth,=await self.wait_starts(1)
        self.assertEqual(self.active,{first,fifth,sixth})
        for event in self.blocked.values():event.set()
        await asyncio.wait_for(task,1)
        self.assertEqual(self.peak,PARALLEL_DETAILS)
        self.assertEqual([run.source(no) for no in run.opened],order[:6])
        self.assertEqual(run.reading_stats(),dict(target=6,attempted=6,unavailable=0))
        self.assertEqual(self.network.await_count,6)
        self.assertFalse(run.pending_reads or run.shared_details.pending)

    async def test_cache_reduces_reserved_slots_and_ordinal_request_preserves_duplicates(self):
        run=self.run_for(3)
        self.db.details(identifier(7),{'note':{'noteId':identifier(7),'desc':'本地正文'}})
        task=asyncio.create_task(run.details([4,7,2,7,4]))
        a,b=await self.wait_starts(2)
        self.assertEqual({a,b},{identifier(4),identifier(2)})
        self.blocked[b].set()
        self.blocked[a].set()
        response=await asyncio.wait_for(task,1)
        self.assertEqual([item['no'] for item in response],[4,7,2,7,4])
        self.assertEqual(run.read_count,3)
        self.assertEqual(self.network.await_count,2)
        self.assertEqual(self.peak,2)
        with self.assertRaises(ValueError):await run.details([1])
        self.assertEqual(await run.details([4,7,2,7,4]),response)

    async def test_failures_reduce_concurrency_and_success_reopens_slots(self):
        run=self.run_for(5)
        task=asyncio.create_task(run.prepare_sources())
        a,b,c=await self.wait_starts(3)
        self.errors.update([a,b])
        self.blocked[a].set()
        self.blocked[b].set()
        async def two_failed():
            while run.read_failures<2:await asyncio.sleep(0)
        await asyncio.wait_for(two_failed(),1)
        self.assertEqual(self.active,{c})
        self.assertTrue(self.started.empty())
        self.blocked[c].set()
        await self.wait_starts(3)
        self.assertEqual(len(self.active),3)
        for event in self.blocked.values():event.set()
        await asyncio.wait_for(task,1)
        self.assertEqual(run.reading_stats(),dict(target=5,attempted=7,unavailable=2))
        self.assertEqual(run.read_failures,0)
        self.assertEqual(self.peak,3)

    async def test_read_deadline_charges_overlapping_wall_time_only_once(self):
        run=self.run_for(3)
        async def delayed(name,args):
            await asyncio.sleep(.045)
            return {'data':{'note':{'noteId':args['feed_id'],'desc':'可用正文'}}}
        self.network.side_effect=delayed
        loop=asyncio.get_running_loop()
        start=loop.time()
        await run.prepare_sources()
        duration=loop.time()-start
        self.assertGreaterEqual(run.read_seconds,.04)
        self.assertLessEqual(run.read_seconds,duration+.002)
        self.assertEqual(run.read_count,3)
        late=self.run_for(4)
        late.read_seconds=late.read_budget-2
        await late.prepare_sources()
        self.assertEqual(late.read_count,0)  # An old read is never a new run's evidence.
        self.assertEqual(late.reading_stats(),dict(target=4,attempted=0,unavailable=0))
        self.assertEqual(self.network.await_count,3)

    async def test_timeout_replaced_without_losing_the_other_two_or_reordering(self):
        run=self.run_for(4)
        order=list(run._source_order(run.public_titles))
        slow=run.source(order[0])
        async def source(name,args):
            result=await self.fake(name,args)
            if args['feed_id']==slow:raise asyncio.TimeoutError()
            return result
        self.network.side_effect=source
        task=asyncio.create_task(run.prepare_sources())
        first,second,third=await self.wait_starts(3)
        self.assertEqual(first,slow)
        self.blocked[first].set()
        self.blocked[third].set()
        fourth,fifth=await self.wait_starts(2)
        self.assertEqual(self.active,{second,fourth,fifth})
        for event in self.blocked.values():event.set()
        await asyncio.wait_for(task,1)
        self.assertEqual(run.reading_stats(),dict(target=4,attempted=5,unavailable=1))
        self.assertEqual([n for n,x in run.opened.items() if x.get('body')],order[1:5])
        self.assertFalse(self.db.note(slow)['hasDetail'])
        self.assertFalse(run.pending_reads or run.shared_details.pending or self.active)

    async def test_analysis_timeout_does_not_cancel_a_shared_reader(self):
        run=self.run_for(1)
        nid=self.ids[0]
        reader=asyncio.create_task(self.workspace.open(nid))
        await self.wait_starts(1)
        with self.assertRaisesRegex(ValueError,'超时'):
            await run.read('get_feed_detail',{'feed_id':nid},timeout=.04)
        self.assertEqual(self.active,{nid})
        self.assertEqual(self.workspace.details.pending[nid].users,1)
        self.assertFalse(run.pending_reads)
        self.blocked[nid].set()
        note=await asyncio.wait_for(reader,1)
        self.assertTrue(note['hasDetail'])
        self.assertEqual(self.network.await_count,1)
        self.assertFalse(self.workspace.details.pending or self.workspace.reads or self.stopped)

    async def test_cancel_drops_all_network_work_except_user_opened_note(self):
        run=self.run_for(6)
        searches=self.workspace.searches
        searches.active=run
        run.task=asyncio.create_task(searches._work(run,1))
        a,b,c=await self.wait_starts(3)
        reader=asyncio.create_task(self.workspace.open(b))
        async def joined():
            while self.workspace.details.pending[b].users<2:await asyncio.sleep(0)
        await asyncio.wait_for(joined(),1)
        await asyncio.wait_for(searches.cancel(run.id),1)
        self.assertEqual(self.stopped,{a,c})
        self.assertEqual(self.active,{b})
        self.assertFalse(run.pending_reads or run.key)
        self.assertEqual(self.network.await_count,3)
        self.assertIn('已停止',searches.progress(run.id)['error'])
        self.assertFalse(searches.resume()['result'])
        self.blocked[b].set()
        note=await asyncio.wait_for(reader,1)
        self.assertEqual(note['id'],b)
        self.assertTrue(note['hasDetail'])
        self.assertFalse(self.workspace.details.pending or self.workspace.reads)
        self.assertFalse(self.db.note(a)['hasDetail'] or self.db.note(c)['hasDetail'])

    async def test_open_first_then_background_analysis_joins_the_same_request(self):
        run=self.run_for(1)
        first=run.source(next(run._source_order(run.public_titles)))
        reader=asyncio.create_task(self.workspace.open(first))
        await self.wait_starts(1)
        task=asyncio.create_task(run.prepare_sources())
        async def joined():
            while self.workspace.details.pending[first].users<2:await asyncio.sleep(0)
        await asyncio.wait_for(joined(),1)
        self.blocked[first].set()
        note,_=await asyncio.gather(reader,task)
        self.assertEqual(note['id'],first)
        self.assertEqual(set(run.reviewed(run.ids)),{first})
        self.assertEqual(self.network.await_count,1)
        self.assertFalse(run.shared_details.pending)

    async def test_shutdown_cancels_every_active_child_and_skips_unscheduled_notes(self):
        searches=self.workspace.searches
        run=self.run_for(9)
        searches.active=run
        run.task=asyncio.create_task(searches._work(run,1))
        active=set(await self.wait_starts(3))
        await asyncio.wait_for(searches.cancel(run.id),1)
        self.assertEqual(active,self.stopped)
        self.assertEqual(self.network.await_count,3)
        self.assertFalse(run.pending_reads or run.shared_details.pending or self.active)
        self.assertTrue(run.task.done())
        self.assertFalse(searches.resume()['result'])
        self.assertFalse(any(self.db.note(nid)['hasDetail'] for nid in self.ids))
