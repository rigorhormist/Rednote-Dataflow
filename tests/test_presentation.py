"""Offline checks for composed analysis, public place evidence and replay."""
import asyncio
import json
import unittest
from unittest.mock import AsyncMock,patch

from pydantic import ValidationError
from test_workspace import model,server,TOKEN
from test_discovery import batch,identifier
from discovery import Query,Run,Searches
from presentation import Finding,Option,Place,Route,Area,ui_text
import transport


class PresentationTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.store=model.Store(':memory:')
        self.addCleanup(self.store.db.close)
        self.api=server.Workspace(self.store)
        self.data=batch(1)
        for i,place in enumerate(['展览馆','东站','市民广场','湿地公园']):
            self.data['feeds'][i]['noteCard']['displayTitle']='上海'+place
        self.upstream=AsyncMock(return_value=self.data)
        self.cli=AsyncMock(side_effect=AssertionError('Unexpected CLI call'))
        for obj,key,sub in [(transport,'read_tool',self.upstream),(server.writer,'run_codex',self.cli)]:
            change=patch.object(obj,key,sub)
            change.start()
            self.addCleanup(change.stop)
        self.run=Run(self.store,Query(query='上海看展步行，看看中心一公里范围',limit=4))
        await self.run.search('看展')
        self.places=[Place(label=n,locality='上海市',text='开放信息请复核',sources=[i+1])
                     for i,n in enumerate(['展览馆','东站','市民广场','湿地公园'])]

    def cache(self,nums):
        for n in nums:
            nid=identifier(n)
            raw={'note':{'noteId':nid,'desc':'核对过的文字，步行先到市民广场，顺路看展',
                         'time':1700000000000,'title':'上海攻略','xsecToken':TOKEN},
                 'comments':{'list':[]}}
            self.store.details(nid,raw)
            self.store.save("update notes set title='内部标题',memo='私人备忘',opener='跟进开场白' where id=?",nid)

    def test_map_is_opt_in_and_grounded_and_survives_roundtrip(self):
        data={'title':'上海游','selected':[1,2,3,4]}
        self.assertEqual(self.run.result(data)['windows'],[])
        self.run.add_map('上海看展','',self.places,
            [Route(label='候选步行线',stops=[2,1,3,2],mode='walk'),Route(label='备选',stops=[1,4])],
            [Area(label='步行附近',stops=[1],radius_m=1000),Area(label='三点范围',stops=[1,2,3,1])])
        saved=self.run.result(data)
        w=saved['windows'][0]
        self.assertEqual(w['areas'][0]['radius'],1000)
        self.assertEqual(w['areas'][1]['stops'],[1,2,3])
        self.assertEqual(w['routes'][0]['mode'],'walk')
        self.assertEqual(w['rows'][0]['sources'],[identifier(1)])
        self.assertEqual(saved['reviewed'],{})
        self.assertNotIn(TOKEN,str(w))
        self.assertNotIn('latitude',str(w))
        self.assertFalse(self.run.result(dict(data,selected=[1,2,3]))['windows'])
        with self.assertRaises(ValueError):self.run.add_map('另一张','',self.places)
        self.store.save('insert into searches values(?,?,?)',saved['id'],saved['stamp'],model.dump(saved))
        self.assertEqual(Searches(self.store).resume()['result']['windows'],[w])

    async def test_map_rejects_foreign_sources_private_locations_and_unread_names(self):
        for row in [dict(label='外滩'),dict(locality='杭州'),dict(sources=[19]),
                    dict(sources=[1,3]),dict(label='123.45'),dict(label='私人住宅'),
                    dict(locality='13012345678'),dict(label='https://foo'),dict(sources=[99])]:
            place=Place(**{**self.places[0].model_dump(),**row})
            with self.subTest(row=row),self.assertRaises(ValueError):self.run.add_map('地图','',[place])
        for change in [dict(latitude=31.23),dict(url='https://example.com'),dict(sources=[True])]:
            with self.assertRaises(ValidationError):Place(**{**self.places[0].model_dump(),**change})
        with self.assertRaises(ValueError):ui_text('文\u202e字',4)
        source=Place(label='市民广场',locality='上海',sources=[1])
        with self.assertRaises(ValueError):self.run.add_map('地图','',[source])
        self.cache([1])
        await self.run.details([1])
        self.run.add_map('地图','',[source])
        self.assertEqual(len(self.run.windows),1)

    async def test_slow_upstream_preserves_cached_evidence_and_stops_remote_reads(self):
        self.cache([2])
        self.run.read_seconds=139
        rows=await self.run.details([1,2,3])
        self.assertIn('error',rows[0])
        self.assertIn('body',rows[1])
        self.assertIn('error',rows[2])
        self.upstream.assert_awaited_once()
        self.run.add_window('checklist','检查','',[Finding(label='开放时间',text='先核对',sources=[2])])
        self.assertEqual(len(self.run.windows),1)

    def test_bad_geometries_are_atomic(self):
        for routes,areas in [
            ([Route(label='无效',stops=[0,1])],[]),([Route(label='无效',stops=[1,1])],[]),
            ([Route(label='越界',stops=[1,5])],[]),([],[Area(label='线',stops=[1,2])]),
            ([],[Area(label='无圆心',stops=[1,2],radius_m=1000)]),
            ([],[Area(label='重叠',stops=[1,2,2,3])]),([],[Area(label='越界',stops=[1,2,6])]),
            ([Route(label='超量',stops=[1,2])]*5,[])]:
            with self.assertRaises(ValueError):self.run.add_map('分布','',self.places,routes,areas)
        for radius in (0,-100,1.2,True,100001,'100'):
            with self.assertRaises(ValidationError):Area(label='圈',stops=[1],radius_m=radius)
        self.assertFalse(self.run.windows)

    async def test_guide_variants_require_checked_text_and_share_a_citation_budget(self):
        row=Finding(label='进馆',value='上午',text='带证件',sources=[1])
        for kind in ('facts','plan','checklist','cautions'):
            with self.assertRaises(ValueError):self.run.add_window(kind,kind,'',[row])
        self.cache([1,2,3,4,5])
        await self.run.details([1,2,3,4])
        with self.assertRaises(ValueError):await self.run.details([5])
        self.assertIn('body',(await self.run.details([1]))[0])
        self.upstream.assert_awaited_once()
        with self.assertRaises(ValueError):
            self.run.add_window('facts','数字','',[Finding(label='缺值',text='',sources=[1])])
        for kind in ('facts','plan','checklist','cautions'):
            self.run.add_window(kind,kind,'',[row])
        self.assertEqual(self.run.windows[1]['rows'][0]['value'],'上午')
        options=[Option(label='甲',cells=['一'],sources=[1,2]),Option(label='乙',cells=['二'],sources=[2])]
        with self.assertRaises(ValueError):self.run.add_window('options','比较','',options,columns=['一','二'])
        self.run.add_window('options','比较','',options,columns=['用时'])
        self.run.add_map('图','',self.places)
        bad=Finding(label='超过篇数',text='第五篇',sources=[5])
        with self.assertRaises(ValueError):self.run.add_window('overview','题目','',[bad])
        self.run.add_window('timeline','发布时间','',[row])
        with self.assertRaises(ValueError):self.run.add_window('plan','新计划','',[row])
        result=self.run.result({'title':'指南','selected':[1,2,3,4]})
        self.assertEqual(len(result['windows']),7)
        self.assertEqual(set(result['reviewed']),set(result['ids']))

    def save_original(self,mode='codex'):
        data=self.run.result({'title':'看展','selected':[1,2,3,4]})
        data['request']['mode']=mode
        data.pop('reviewed',None)
        self.store.save("insert into searches values(?,?,?)",data['id'],data['stamp'],model.dump(data))
        return data

    async def test_revisit_analyzes_only_the_saved_selection_without_new_search(self):
        data=self.save_original()
        self.cache([1,2,5])
        self.store.save("update notes set detail=replace(detail,'步行先到','这段不属于入选笔记') where id=?",identifier(5))
        async def fresh(name,params):
            nid=params['feed_id']
            if nid in (identifier(1),identifier(2)):
                return {'data':{'note':{'noteId':nid,'desc':'今天核对过的文字，步行先到市民广场。'}}}
            return {}
        self.upstream.side_effect=fresh
        async def simulate(prompt,schema,**kwargs):
            for private in ('内部标题','私人备忘','跟进开场白',TOKEN,'这段不属于入选笔记',identifier(1)):
                self.assertNotIn(private,prompt.decode())
            self.assertIn('今天核对过的文字',prompt.decode())
            self.assertNotIn('顺路看展',prompt.decode())
            run=self.api.searches.active
            with self.assertRaises(ValueError):await run.search('无权重新搜')
            run.add_window('checklist','出发前','',[Finding(label='核对地址',text='先看展',sources=[1])])
            run.add_map('位置','',self.places)
            return (b'{"type":"turn.completed"}',b'{"title":"other","selected":[2]}')
        self.cli.side_effect=simulate
        job=(await self.api.handle('analyze',{'id':data['id']}))['running']
        self.assertTrue(job['analyzing'])
        self.assertNotIn('preview',job)
        await self.api.searches.active.task
        after=self.api.searches.resume()['result']
        self.assertEqual(after['basedOn'],data['id'])
        self.assertNotEqual(after['id'],data['id'])
        self.assertEqual(after['calls'],data['calls'])
        self.assertEqual(after['request'],data['request'])
        self.assertEqual(after['title'],data['title'])
        self.assertEqual([item['id'] for item in after['items']],data['ids'])
        self.assertEqual([w['kind'] for w in after['windows']],['checklist','map'])
        self.assertEqual(len(after['reviewed']),2)
        self.assertTrue(self.api.searches.recents()['items'][0]['analysis'])
        self.assertEqual(self.api.searches.recall(data['id'])['result']['windows'],[])
        calls=self.upstream.await_args_list
        self.assertEqual([c.args[0] for c in calls],['search_feeds']+['get_feed_detail']*4)
        self.assertEqual({c.args[1]['feed_id'] for c in calls[1:]},{identifier(n) for n in range(1,5)})
        self.assertEqual(after['reading'],{'target':4,'attempted':4,'unavailable':2})

    async def test_revisit_failure_and_cancel_preserve_prior_snapshot(self):
        d=self.save_original()
        async def live(name,args):
            return {'data':{'note':{'noteId':args['feed_id'],'desc':'新正文'}}}
        self.upstream.side_effect=live
        with self.assertRaises(ValueError):self.api.searches.analyze('missing',123)
        self.cli.side_effect=None
        self.cli.return_value=(b'{"type":"turn.completed"}',b'{"title":"untouched","selected":[]}')
        run=self.api.searches.analyze(d['id'],123)['running']
        await self.api.searches.active.task
        self.assertIn('error',self.api.searches.progress(run['id']))
        self.assertEqual(self.api.searches.resume()['result']['id'],d['id'])
        started=asyncio.Event()
        async def slow(*a,**k):
            started.set()
            await asyncio.Event().wait()
        self.cli.side_effect=slow
        run=self.api.searches.analyze(d['id'],123)['running']
        await asyncio.wait_for(started.wait(),1)
        await self.api.searches.cancel(run['id'])
        self.assertEqual(self.api.searches.resume()['result']['id'],d['id'])
        self.assertEqual(len(self.api.searches.recents()['items']),1)

    async def test_search_retains_trailing_and_missing_citations_without_extra_items(self):
        self.run.request.limit=2
        self.run.add_map('位置','',[self.places[2],self.places[3]])
        self.cli.side_effect=None
        self.cli.return_value=(b'{"type":"turn.completed"}',b'{"title":"walk","selected":[1,2,3]}')
        result=self.run.result(await self.run.ask(123))
        self.assertEqual(result['ids'],[identifier(3),identifier(4)])
        self.assertEqual(result['windows'][0]['kind'],'map')

    async def test_tool_schema_is_public_and_steers_away_from_raw_coordinates(self):
        all_tools={t.name:t for t in await server.gateway.list_tools()}
        self.assertIn('draw_map',all_tools)
        self.assertIn('compare_options',all_tools)
        for tool in all_tools.values(): self.assertTrue(tool.annotations.readOnlyHint)
        schema=json.dumps(all_tools['draw_map'].inputSchema)
        self.assertIn('radius_m',schema)
        self.assertNotIn('longitude',schema)
        self.assertNotIn('latitude',schema)
        with self.assertRaises(ValueError): self.api.searches.analyze(self.save_original('keyword')['id'],123)
