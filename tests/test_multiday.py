"""Offline service checks for cross-day handoffs. No real Codex call or live plans."""
import asyncio
from copy import deepcopy
import json
import unittest
from unittest.mock import AsyncMock,patch

from test_workspace import model,server,TOKEN


class WholeTripTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.db=model.Store(':memory:')
        self.addCleanup(self.db.db.close)
        self.ws=server.Workspace(self.db)
        self.api=self.ws.handle
        def day(date,places,fixed):
            visits=[dict(number=i+1,name=s,selected=[],stay=50,locked=i==0,
                         mode='walk' if i==0 else 'end') for i,s in enumerate(places)]
            return dict(title='海边两天',city='连云港',fixedStart=fixed,end=950,
                        plan=dict(day=date,start=500,preference='希望看日落',visits=visits))
        self.trip=dict(title='连岛和花果山',days=[
            day('2026-12-31',['连岛','海滨酒店'],True),
            day('2027-01-01',['海滨酒店','花果山'],False)],
            nights=[{'from':'海滨酒店','to':'海滨酒店','sameStop':True,'lodging':'海滨酒店',
                     'specified':True,'estimated':False,'interval':990}])
        self.answer={'days':[dict(number=i,departure=500 if i==1 else 515,summary='行程留有余地。',
                         visits=[dict(number=1,stay=50,advice='先寄存行李。'),
                                 dict(number=2,stay=60,advice='留足时间。')],
                         overnight='饭后回海滨酒店，次日退房后上山。' if i==1 else '') for i in (1,2)]}
        self.done=b'{"type":"item.completed","item":{"type":"agent_message"}}\n{"type":"turn.completed"}'
        self.cli=AsyncMock(return_value=(self.done,json.dumps(self.answer)))
        patcher=patch.object(server.writer,'run_codex',self.cli)
        patcher.start()
        self.addCleanup(patcher.stop)

    async def run_trip(self,data=None):
        return await self.api('reviewTrip',dict(id='review',plan=self.trip if data is None else data))

    async def test_one_joint_review_no_write(self):
        initial=self.db.db.total_changes
        response=await self.run_trip()
        self.assertEqual(2,len(response['days']))
        self.assertIn('退房',response['days'][0]['overnight'])
        self.assertNotIn('overnight',response['days'][1])
        self.assertEqual(515,response['days'][1]['departure'])
        self.assertEqual(self.db.db.total_changes,initial)
        self.cli.assert_awaited_once()
        prompt,schema=self.cli.await_args.args
        sent=json.loads(prompt.splitlines()[-1])
        self.assertEqual(self.trip['nights'],sent['nights'])
        self.assertEqual(['2026-12-31','2027-01-01'],[d['plan']['day'] for d in sent['days']])
        self.assertIn('退房',prompt.decode())
        self.assertNotIn(TOKEN,prompt.decode())
        self.assertEqual(['days'],schema['required'])
        self.assertFalse(self.ws.plan_reviews)

    async def test_reject_inconsistent_input_before_running(self):
        for path,value in [
            (('nights',),[]),(('nights',0,'from'),'另一个站'),(('nights',0,'to'),'不相邻'),
            (('nights',0,'lodging'),'字'*61),(('nights',0,'lat'),31),(('nights',0,'specified'),1),
            (('days',1,'plan','day'),'2027-01-02'),(('days',0,'fixedStart'),'yes'),
            (('days',0,'end'),240),(('days',1,'plan','visits',0,'number'),3),
            (('days',1,'plan','visits',0,'travel'),-1),(('days',0,'plan','token'),TOKEN)]:
            changed=deepcopy(self.trip)
            ref=changed
            for part in path[:-1]:ref=ref[part]
            ref[path[-1]]=value
            with self.subTest(path=path),self.assertRaises(ValueError):
                await self.run_trip(changed)
        self.cli.assert_not_awaited()

    async def test_incomplete_days_locked_start_and_untrusted_replies_rejected(self):
        bad=[dict(days=self.answer['days'][:1]),dict(days=self.answer['days'][::-1])]
        for i,extra in [(0,dict(departure=501)),(1,dict(departure=681)),(1,dict(departure=True)),
                        (0,dict(overnight='')),(1,dict(overnight='再住一晚')),
                        (0,dict(overnight='https://example.invalid')),(1,dict(summary='')),
                        (0,dict(unknown=1)),(1,dict(visits=[]))]:
            answer=deepcopy(self.answer)
            answer['days'][i].update(extra)
            bad.append(answer)
        answer=deepcopy(self.answer)
        answer['days'][1]['visits'][0]['stay']=35
        bad.append(answer)
        for value in bad:
            self.cli.return_value=(self.done,json.dumps(value))
            with self.assertRaises(RuntimeError):await self.run_trip()
        self.cli.return_value=(b'{"type":"item.completed","item":{"type":"command_execution"}}\n'+self.done,
                               json.dumps(self.answer))
        with self.assertRaises(RuntimeError):await self.run_trip()
        self.assertFalse(self.ws.plan_reviews)

    async def test_cancel_trip_does_not_cancel_a_different_request(self):
        started=asyncio.Event()
        async def blocked(*args,**kwargs):
            started.set()
            await asyncio.Event().wait()
        self.cli.side_effect=blocked
        job=asyncio.create_task(self.run_trip())
        await asyncio.wait_for(started.wait(),1)
        await self.api('stopReview',dict(id='unrelated'))
        self.assertFalse(job.done())
        with self.assertRaises(ValueError):
            await self.api('reviewPlan',dict(id='another',plan=self.trip['days'][1]['plan']))
        await self.api('stopReview',dict(id='review'))
        with self.assertRaisesRegex(ValueError,'停止审查'):await job
        self.assertFalse(self.ws.plan_reviews)
