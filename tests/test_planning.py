"""Offline checks for roadbook provenance and the explicit planning review."""
import asyncio
from copy import deepcopy
import json
import unittest
from unittest.mock import AsyncMock,patch

from pydantic import ValidationError
from test_workspace import model,server,TOKEN
from test_discovery import identifier
from presentation import Place,Route,Visit,map_window
from roadbook import enrich_maps


class PlanningServiceTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.db=model.Store(':memory:')
        self.addCleanup(self.db.db.close)
        self.ws=server.Workspace(self.db)
        self.api=self.ws.handle
        self.plan={
            'day':'2026-12-21','start':600,'finish':978,'preference':'想在海边多留半小时。',
            'visits':[{'number':1,'name':'老街','selected':['北入口','十五号院'],'stay':80,
                       'locked':True,'arrival':600,'travel':31,'mode':'drive','breakMinutes':45,'detailMinutes':[5,30]},
                      {'number':2,'name':'海滨公园','selected':['观景台'],'stay':80,'locked':False,
                       'arrival':756,'anchor':940,'sunset':1000,'mode':'end'}]}
        self.answer={'summary':'先逛老街，在海边多留时间。','visits':[
            dict(number=1,stay=80,advice='从北入口进。'),dict(number=2,stay=110,advice='到观景台等日落。')]}
        self.done=b'{"type":"item.completed","item":{"type":"agent_message"}}\n{"type":"turn.completed"}'
        self.cli=AsyncMock(return_value=(self.done,json.dumps(self.answer)))
        mock=patch.object(server.writer,'run_codex',self.cli)
        mock.start()
        self.addCleanup(mock.stop)

    async def test_no_automatic_write_or_tools(self):
        before=self.db.db.total_changes
        got=await self.api('reviewPlan',dict(id='ok',plan=self.plan))
        self.assertEqual(got,self.answer)
        self.assertEqual(before,self.db.db.total_changes)
        self.assertFalse(self.ws.plan_reviews)
        prompt,schema=self.cli.await_args.args
        self.assertIn('十五号院',prompt.decode())
        self.assertIn('半小时',prompt.decode())
        self.assertEqual(schema['required'],['summary','visits'])
        self.assertNotIn(TOKEN,prompt.decode())
        self.assertNotIn('options',self.cli.await_args.kwargs)
        self.assertNotIn('extra_env',self.cli.await_args.kwargs)

    async def test_invalid_requests_never_run_codex(self):
        bad=[dict(self.plan,day='2026-02-29'),dict(self.plan,start=1440),dict(self.plan,start=True),
             dict(self.plan,latitude=1),dict(self.plan,visits=[]),dict(self.plan,preference='长'*501)]
        for extra in [dict(number=2),dict(selected=['']),dict(mode='end'),dict(stay=500),dict(locked=0),
                      dict(anchor=-1),dict(detailMinutes=[5]),dict(detailMinutes=[False,5]),dict(xsec_token=TOKEN),
                      dict(reserveMinutes=15),dict(reserveReason='access'),dict(reserveReason='invented',reserveMinutes=15),
                      dict(reserveMinutes=32,reserveReason='route'),dict(reserveMinutes=True,reserveReason='access'),
                      dict(estimatedArrival=1)]:
            change=deepcopy(self.plan)
            change['visits'][0].update(extra)
            bad.append(change)
        for plan in bad:
            with self.assertRaises(ValueError):
                await self.api('reviewPlan',dict(id='no',plan=plan))
        self.cli.assert_not_awaited()

    async def test_review_preserves_existing_travel_allowances(self):
        self.plan['visits'][0].update(reserveMinutes=15,reserveReason='access')
        self.plan['visits'][1]['estimatedArrival']=True
        self.assertEqual(await self.api('reviewPlan',dict(id='reserve',plan=self.plan)),self.answer)
        prompt=self.cli.await_args.args[0].decode()
        plan=json.loads(prompt.splitlines()[-1])
        self.assertEqual(plan['visits'][0]['travel'],31)
        self.assertEqual(plan['visits'][0]['reserveMinutes'],15)
        self.assertEqual(plan['visits'][0]['reserveReason'],'access')
        self.assertTrue(plan['visits'][1]['estimatedArrival'])
        self.assertIn('不要重复',prompt)

    async def test_rejects_tool_use_missing_events_lock_changes_and_invalid_advice(self):
        def changed(index,**kwargs):
            data=deepcopy(self.answer)
            data['visits'][index].update(kwargs)
            return data
        for answer in [changed(0,stay=90),changed(1,number=3),changed(1,stay=0),changed(1,stay=True),
                       changed(1,advice='https://example.invalid'),dict(self.answer,unexpected=TOKEN),
                       dict(self.answer,visits=self.answer['visits'][:1]),dict(self.answer,summary='')]:
            self.cli.return_value=(self.done,json.dumps(answer))
            with self.assertRaises(RuntimeError):
                await self.api('reviewPlan',dict(id='bad',plan=self.plan))
        for events in [b'',b'{}',b'not json',b'{"type":"item.started","item":{"type":"mcp_tool_call"}}\n'+self.done]:
            self.cli.return_value=(events,json.dumps(self.answer))
            with self.assertRaises(RuntimeError):
                await self.api('reviewPlan',dict(id='bad',plan=self.plan))
        self.assertFalse(self.ws.plan_reviews)

    async def test_stop_and_restart(self):
        begun=asyncio.Event()
        async def wait(*args,**kwargs):
            begun.set()
            await asyncio.Event().wait()
        self.cli.side_effect=wait
        task=asyncio.create_task(self.api('reviewPlan',dict(id='original',plan=self.plan)))
        await asyncio.wait_for(begun.wait(),1)
        self.assertTrue((await self.api('stopReview',dict(id='different')))['ok'])
        self.assertFalse(task.done())
        with self.assertRaises(ValueError):await self.api('reviewPlan',dict(id='other',plan=self.plan))
        self.assertTrue((await self.api('stopReview',dict(id='original')))['ok'])
        with self.assertRaisesRegex(ValueError,'停止审查'):await task
        self.assertFalse(self.ws.plan_reviews)
        self.cli.side_effect=None
        self.assertEqual(await self.api('reviewPlan',dict(id='next',plan=self.plan)),self.answer)


class RoadbookTests(unittest.TestCase):
    def setUp(self):
        self.texts=['老街北入口进，先逛十五号院。老街有文创小吃街。','从老街的十五号院出来向海边走。',
                    '从海滨公园的东门去看日落。','上海老街、沿海桥、海滨公园。']
        self.places=[Place(label='老街',locality='上海',sources=[1],tips=[
            dict(text='逛小吃街',sources=[1]),dict(text='去十五号院',sources=[1,2,2]),
            dict(text='去十五号院',sources=[2])],details=[
            dict(label='十五号院',sources=[1,2],minutes=30),dict(label='北入口',sources=[1],minutes=5)]),
            Place(label='海滨公园',locality='上海',sources=[3])]
        self.route=Route(label='看海',stops=[1,2],start='10:00',finish='18:30',
                         visits=[Visit(stay=45,via='drive'),Visit(stay=85,beforeSunset=60)])
    def render(self,places=None,route=None):
        def evidence(n):return identifier(n),'上海',self.texts[n-1]
        return map_window('路线','',places or self.places,[route or self.route],[],evidence,'上海')
    def test_structured_details_require_verified_body_and_correct_visit_times(self):
        result=self.render()
        self.assertEqual(result['rows'][0]['tips'][0],dict(text='去十五号院',sources=[identifier(1),identifier(2)]))
        self.assertEqual(result['rows'][0]['details'][0]['label'],'十五号院')
        self.assertEqual(result['routes'][0]['visits'][1]['beforeSunset'],60)
        self.assertEqual(result['routes'][0]['visits'][0]['via'],'drive')
        for params in [dict(details=[dict(label='编造商店',sources=[1])]),
                       dict(details=[dict(label='东门',sources=[3])]),dict(tips=[dict(text='无效来源',sources=[3])])]:
            with self.assertRaises(ValueError):
                self.render([Place(label='老街',locality='上海',sources=[1],**params),self.places[1]])
        for changes in [dict(visits=[Visit(stay=40)]),dict(start='19:00'),
                        dict(visits=[Visit(stay=45),Visit(stay=80,at='15:00',beforeSunset=60)])]:
            with self.assertRaises(ValueError):self.render(route=self.route.model_copy(update=changes))
        with self.assertRaises(ValidationError):Visit(stay=10,at='25:00')
    def test_replay_only_uses_matching_reviewed_bodies_without_mutation(self):
        store=model.Store(':memory:')
        self.addCleanup(store.db.close)
        ids=[identifier(i) for i in range(1,5)]
        stamps={}
        for nid,body in zip(ids,self.texts):
            store.cache(nid,TOKEN)
            store.details(nid,{'note':{'noteId':nid,'desc':body},'comments':{'list':[{'content':'老街一号楼'}]}})
            stamps[nid]=store.record(nid)['refreshed']
        store.save('update notes set refreshed=refreshed+10 where id=?',ids[1])
        doc=self.render()
        route=doc['routes'][0]
        route.pop('visits')
        for row in doc['rows']:
            row.pop('details',None);row.pop('tips',None)
        options={'kind':'options','rows':[dict(label='看海',cells=['老街、沿海桥、海滨公园'],sources=[ids[3]])]}
        raw={'ids':ids,'reviewed':stamps,'windows':[options,doc]}
        snapshot=model.dump(raw)
        before=store.db.total_changes
        data=json.loads(snapshot)
        enrich_maps(store,data)
        resolved=data['windows'][1]
        self.assertEqual(resolved['routes'][0]['stops'],[1,3,2])
        self.assertEqual(resolved['rows'][2]['label'],'沿海桥')
        first=resolved['rows'][0]
        self.assertEqual(first['mentions'],[ids[0],ids[3]])
        self.assertIn('北入口',[x['label'] for x in first['details']])
        self.assertNotIn('一号楼',str(data))
        self.assertNotIn(TOKEN,str(data))
        self.assertEqual(resolved['routes'][0]['option']['label'],'看海')
        self.assertEqual(snapshot,model.dump(raw))
        self.assertEqual(before,store.db.total_changes)
