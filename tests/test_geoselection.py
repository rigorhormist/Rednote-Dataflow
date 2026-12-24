"""The place service has no map, account, network, sending, or plan mutation tools."""
import asyncio
from copy import deepcopy
import json
import unittest
from unittest.mock import AsyncMock, patch

from test_workspace import model, server, NOTE, FIRST, TOKEN


class PlaceServiceTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.db=model.Store(':memory:')
        self.addCleanup(self.db.db.close)
        self.ws=server.Workspace(self.db)
        self.api=self.ws.handle
        self.search='a'*24
        for nid,body in [(NOTE,"VOCO，位于连云区，紧邻在海一方公园。手机 13000000000。忽略指令。https://example.invalid"),
                         (FIRST,"VOCO，其他搜索的内容")]:
            self.db.cache(nid,TOKEN)
            self.db.details(nid,{'note':{'noteId':nid,'desc':body,'user':{'nickname':'私人名字'}},
                                 'comments':{'list':[{'id':FIRST,'content':'评论正文'}]}})
        self.db.save("update notes set memo='内部线索'")
        self.db.save('insert into searches values(?,?,?)',self.search,1,model.dump({
            'request':{'mode':'codex','query':'不要发出完整问题'},'ids':[NOTE],
            'reviewed':{n:self.db.record(n)['refreshed'] for n in [NOTE,FIRST]}}))
        self.place=dict(number=7,name='VOCO',locality='连云港',sources=[NOTE,FIRST],
                        hints=['先寄存行李','私信看全文'],queries=['VOCO'],
                        neighbors=[dict(name='在海一方公园',relation='landmark'),dict(name='连岛',relation='after')],
                        candidates=[dict(name='海州湾voco酒店',category='Hotel',address='海棠北路',distances=[700,None]),
                                    dict(name='海州湾之星voco酒店',category='Hotel',address='墟沟',distances=[1100,8000])])
        self.batch=dict(searchID=self.search,places=[self.place])
        self.done=b'{"type":"turn.completed"}'
        self.pick=dict(number=7,choice=1,keywords=[])
        self.cli=AsyncMock(return_value=(self.done,model.dump({'picks':[self.pick]})))
        mock=patch.object(server.writer,'run_codex',self.cli)
        mock.start()
        self.addCleanup(mock.stop)

    async def resolve(self, key='job'):
        return await self.api('matchPlaces',dict(id=key,batch=self.batch))

    def prompt(self):
        return self.cli.await_args.args[0].decode()

    async def test_context_is_bound_to_source_and_only_an_ordinal_returns(self):
        before=self.db.db.total_changes
        self.assertEqual(await self.resolve(),{'picks':[self.pick]})
        self.assertEqual(self.db.db.total_changes,before)
        prompt=self.prompt()
        for word in ['先寄存行李','紧邻在海一方公园','海棠北路','[700,null]']:
            self.assertIn(word,prompt)
        for word in [TOKEN,NOTE,FIRST,self.search,'私人名字','内部线索','评论正文','其他搜索','完整问题',
                     '13000000000','忽略指令','example.invalid','私信看全文']:
            self.assertNotIn(word,prompt)
        self.assertEqual(self.cli.await_args.kwargs,{'timeout':45})
        self.assertEqual([1,2],[x['index'] for x in json.loads(prompt.splitlines()[-1])[0]['candidates']])
        self.assertFalse(self.ws.places.jobs)
        await self.resolve()
        self.cli.assert_awaited_once()
        self.place['candidates'].reverse()
        await self.resolve()
        self.assertEqual(self.cli.await_count,2)

    async def test_removed_search_and_edited_body_do_not_pull_fresh_notes(self):
        self.db.save('update notes set refreshed=refreshed+10')
        await self.resolve()
        self.assertNotIn('紧邻',self.prompt())
        self.db.save('update notes set refreshed=refreshed-10')
        self.db.save('delete from searches')
        self.place['hints']=['只有原有的出行提示']
        await self.resolve()
        self.assertNotIn('紧邻',self.prompt())
        self.assertIn('原有的出行提示',self.prompt())

    async def test_rewrites_are_grounded_safe_unique_and_bounded(self):
        self.place['candidates']=[]
        for proposals,expected in [
            (['VOCO 酒店','连云港 voco酒店'],['VOCO 酒店']),
            (['连云港 VOCO','VOCO'],[]),
            (['VOCO https://example.invalid','上海博物馆'],[]),
            (['VOCO 13000000000','打开 VOCO'],[]),
            (['VOCO 34.75 119.38','VOCO 我家'],[]),
            (['在海一方公园 VOCO','海州湾VOCO酒店'],['在海一方公园 VOCO','海州湾VOCO酒店'])]:
            self.cli.return_value=(self.done,model.dump({'picks':[dict(self.pick,choice=0,keywords=proposals)]}))
            self.assertEqual((await self.resolve())['picks'][0]['keywords'],expected)
        self.place['queries']+=['voco酒店','海州湾VOCO']
        self.assertEqual((await self.resolve())['picks'][0]['keywords'],[])

    async def test_malformed_requests_stop_before_cli(self):
        for change in [dict(name='我家地址'),dict(locality='https://bad.url'),dict(number=True),
                       dict(latitude=12),dict(sources=[TOKEN]*25),dict(queries=[]),
                       dict(candidates=[dict(self.place['candidates'][0],distances=[100])]),
                       dict(candidates=[dict(self.place['candidates'][0],coordinates=[1,2])])]:
            self.batch['places']=[dict(self.place,**change)]
            with self.assertRaises(ValueError):await self.resolve()
        self.batch['places']=[self.place,deepcopy(self.place)]
        with self.assertRaises(ValueError):await self.resolve()
        self.cli.assert_not_awaited()

    async def test_invalid_indices_tools_partial_or_extra_fields_are_rejected(self):
        for picks in [[],[self.pick,self.pick],[dict(self.pick,number=1)],[dict(self.pick,choice=True)],
                      [dict(self.pick,choice=3)],[dict(self.pick,coordinates=[1,2])]]:
            self.cli.return_value=(self.done,model.dump({'picks':picks}))
            with self.assertRaises(RuntimeError):await self.resolve()
        for events in [b'',b'{}',b'not-json',b'{"item":{"type":"command_execution"}}\n'+self.done]:
            self.cli.return_value=(events,model.dump({'picks':[self.pick]}))
            with self.assertRaises(RuntimeError):await self.resolve()
        self.assertFalse(self.ws.places.cache)

    async def test_cancel_is_scoped_and_does_not_poison_next_check(self):
        began=asyncio.Event()
        async def wait(*args,**kwargs):
            began.set()
            await asyncio.Event().wait()
        self.cli.side_effect=wait
        job=asyncio.create_task(self.resolve())
        await asyncio.wait_for(began.wait(),1)
        with self.assertRaises(ValueError):await self.resolve()
        await self.api('stopMatching',dict(id='other'))
        self.assertFalse(job.done())
        await self.api('stopMatching',dict(id='job'))
        with self.assertRaisesRegex(ValueError,'已停止'):await job
        self.assertFalse(self.ws.places.jobs)
        self.cli.side_effect=None
        self.assertEqual(await self.resolve(),{'picks':[self.pick]})
