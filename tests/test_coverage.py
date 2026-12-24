"""Offline acceptance tests for the two model turns and source coverage."""
import asyncio
import json
import unittest
from unittest.mock import AsyncMock,patch

import httpx
import transport
from discovery import Run,Query,reading_target
from presentation import Finding,Option
from test_discovery import identifier,batch
from test_workspace import model,server,TOKEN


class CoverageTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.db=model.Store(':memory:')
        self.addCleanup(self.db.db.close)
        self.ws=server.Workspace(self.db)
        self.pages=[]
        self.checked=[]
        self.ids=[]
        self.read=AsyncMock(side_effect=self.upstream)
        self.cli=AsyncMock(side_effect=self.model_turn)
        for operation in (patch.object(transport,'read_tool',self.read),
                          patch.object(server.writer,'run_codex',self.cli)):
            operation.start()
            self.addCleanup(operation.stop)

    def test_automatic_or_explicit_read_limit(self):
        for n,regular,deep in [(0,0,0),(4,4,4),(20,14,20),(60,40,60),(100,60,100),(800,60,100)]:
            self.assertEqual(reading_target(n),regular)
            self.assertEqual(reading_target(n,deep=True),deep)
            self.assertEqual(reading_target(n,60),min(n,60))
        for bad in (0,101,False,'100',1.5):
            with self.assertRaises(ValueError):self.ws.searches.configure({'readLimit':bad})

    async def upstream(self,name,params):
        if name=='search_feeds':
            page=batch(len(self.pages)*20+1)
            self.pages.append(page)
            return page
        self.assertEqual(name,'get_feed_detail')
        self.assertFalse(params['load_all_comments'])
        self.ids.append(params['feed_id'])
        return {'data':{'note':{'noteId':params['feed_id'],'title':'散步攻略','desc':'清晨沿河，下午逛展。',
                               'xsecToken':TOKEN},'comments':{'list':[]}}}

    async def model_turn(self,prompt,schema,options,extra_env,timeout):
        run=self.ws.searches.active
        active=run.presenter or run
        self.assertEqual(extra_env['DATAFLOW_SESSION'],active.key)
        self.assertNotIn(TOKEN,prompt.decode())
        if not active.revisit:
            self.assertIn('analyze',schema['required'])
            for keyword in ('散步','展馆','沿河','路线'):
                await active.search(keyword)
            # Candidate 1-10 and 71-80 never participate.
            result={'title':'市区散步','selected':list(range(70,10,-1)),'analyze':active.request.query!='只看原帖'}
        else:
            brief=json.loads(prompt.decode().splitlines()[-1])
            self.assertEqual(len(brief['notes']),60)
            self.assertNotIn('analyze',schema['required'])
            self.assertNotIn('内部备注',prompt.decode())
            with self.assertRaises(ValueError):await active.search('禁止重复搜索')
            self.checked.append([r['no'] for r in brief['checked']])
            body=self.checked[-1]
            self.assertEqual(len(set(body)),len(body))
            self.assertEqual(len(body),active.target)
            self.assertTrue(all('沿河' in r['body'] for r in brief['checked']))
            active.add_window('options','散步怎么选','看天气安排。',[
                Option(label='沿河散步',cells=['晴天','适合早晨'],sources=body[:6]),
                Option(label='下午看展',cells=['下雨','适合下午'],sources=body[6:12])],
                columns=['天气','时段'])
            result={'title':'市区散步','selected':body}
        return b'{"type":"turn.completed"}',json.dumps(result,ensure_ascii=False)

    async def finish(self,job):
        await self.ws.searches.active.task
        state=self.ws.searches.progress(job['running']['id'])
        self.assertNotIn('error',state)
        self.assertFalse(self.ws.searches.active.key)
        return state['result']

    async def test_selected_sources_then_deep_and_override_preserve_original(self):
        original=await self.finish(await self.ws.handle('discover',{'query':'两套散步方案','limit':60}))
        self.assertEqual(len(original['items']),60)
        self.assertEqual(original['total'],80)
        self.assertEqual(original['windows'][0]['kind'],'options')
        self.assertEqual(len(original['windows'][0]['rows']),2)
        self.assertEqual(len(original['reviewed']),40)
        self.assertEqual(len(self.ids),40)
        self.assertFalse(self.ws.searches.active.presenter.key)
        ids=[item['id'] for item in original['items']]
        self.assertEqual(ids,[identifier(i) for i in range(70,10,-1)])
        self.db.save("update notes set memo='内部备注'")
        deeper=await self.finish(await self.ws.handle('analyze',{'id':original['id']}))
        self.assertEqual([item['id'] for item in deeper['items']],ids)
        self.assertEqual(len(deeper['reviewed']),60)
        self.assertEqual(len(self.ids),100)
        self.assertEqual(deeper['reading']['unavailable'],0)
        self.ws.searches.configure({'readLimit':60,'limit':2})
        all_notes=await self.finish(await self.ws.handle('analyze',{'id':original['id']}))
        self.assertEqual(all_notes['request'],original['request'])
        self.assertEqual(set(self.ids),set(ids))
        self.assertEqual(len(self.ids),160)
        self.assertEqual(len(self.pages),4)
        self.assertEqual(len(all_notes['reviewed']),60)
        self.assertEqual(all_notes['reading']['target'],60)
        self.assertEqual(len(self.ws.searches.recall(original['id'])['result']['reviewed']),40)

    async def test_raw_request_has_no_implicit_read_or_model_pass(self):
        r=await self.finish(await self.ws.handle('discover',{'query':'只看原帖','limit':60}))
        self.assertFalse(r['windows'])
        self.assertFalse(self.ids)
        self.assertEqual(self.cli.await_count,1)

    async def test_hundred_long_bodies_reach_analysis_and_can_be_reopened(self):
        request=Query(query='对照行程',limit=100,readLimit=100)
        run=Run(self.db,request)
        for n in range(5):
            await run.search('行程'+str(n))
        snapshot=run.result({'title':'行程','selected':list(range(1,101))})
        for n,nid in enumerate(snapshot['ids'],1):
            self.db.details(nid,{'note':{'noteId':nid,'desc':f'旧版{n}'}})
        analysis=Run(self.db,request,revisit=snapshot)
        async def fresh(name,fields):
            nid=fields['feed_id']
            # The synthetic upstream serves today's longer revision.
            self.ids.append(nid)
            return {'data':{'note':{'noteId':nid,'desc':f'开头{int(nid,16)}，'+'中'*1800+f'结尾{int(nid,16)}。'}}}
        self.read.side_effect=fresh
        async def check(prompt,*args,**kwargs):
            brief=json.loads(prompt.decode().splitlines()[-1])
            notes={item['no']:item['body'] for item in brief['checked']}
            self.assertEqual(set(notes),set(range(1,101)))
            self.assertLessEqual(sum(map(len,notes.values())),36500)
            for i,excerpt in notes.items():
                self.assertTrue(excerpt.startswith(f'开头{i}，'))
                self.assertTrue(excerpt.endswith(f'结尾{i}。'))
            extended=await analysis.details([100,85,12])
            self.assertEqual([n['no'] for n in extended],[100,85,12])
            self.assertTrue(all('中'*1800 in n['body'] for n in extended))
            analysis.add_window('overview','行程选择','',[
                Finding(label='全程',text='清晨出发',sources=[1,100])])
            return b'{"type":"turn.completed"}',b'{"title":"A","selected":[1,100]}'
        self.cli.side_effect=check
        result=await analysis.execute(123)
        self.assertEqual(result['reading'],{'target':100,'attempted':100,'unavailable':0})
        self.assertEqual(len(result['reviewed']),100)
        self.assertEqual(len(set(self.ids)),100)

    async def test_extension_only_reads_additions_then_deep_can_include_both_batches(self):
        original=await self.finish(await self.ws.handle('discover',{'query':'两套散步方案','limit':60}))
        async def extend(prompt,*args,**kwargs):
            run=self.ws.searches.active
            if not run.presenter:
                await run.search('雨天路线')
                answer={'title':'新增','selected':[3,1,2],'analyze':True}
            else:
                staged=run.presenter
                self.assertEqual(staged.ids,[identifier(n) for n in [83,81,82]])
                self.assertEqual(staged.read_count,3)
                staged.add_window('facts','雨天','',[
                    Finding(label='出发',value='清晨',text='沿河',sources=[1])])
                answer={'title':'新增','selected':[1]}
            return b'{"type":"turn.completed"}',json.dumps(answer)
        self.cli.side_effect=extend
        more=await self.finish(await self.ws.handle('extend',{'id':original['id']}))
        self.assertEqual(more['added'],3)
        self.assertEqual(more['windows'][:-1],original['windows'])
        self.assertEqual(more['windows'][-1]['rows'][0]['sources'],[identifier(83)])
        self.assertEqual(len(more['reviewed']),43)
        self.assertEqual(more['reading']['target'],3)
        self.assertEqual(len(set(self.ids)),len(self.ids))
        self.assertEqual(len(self.pages),5)
        async def whole(prompt,*args,**kwargs):
            active=self.ws.searches.active
            self.assertEqual(len(active.ids),63)
            self.assertEqual(active.read_count,63)
            one_old=next(n for n in active.opened if n<=60)
            active.add_window('overview','新旧路线','',[
                Finding(label='出发',text='清晨沿河',sources=[one_old,61])])
            return b'{"type":"turn.completed"}',b'{"title":"A","selected":[]}'
        self.cli.side_effect=whole
        deeper=await self.finish(await self.ws.handle('analyze',{'id':more['id']}))
        self.assertEqual(len(deeper['reviewed']),63)
        self.assertEqual(len(self.ids),106)
        self.assertEqual(len(self.pages),5)
        self.assertEqual(deeper['calls'],more['calls'])
        self.assertEqual(deeper['basedOn'],more['id'])

    async def test_mcp_exposes_presentations_only_after_selection_with_new_key(self):
        run=Run(self.db,Query(query='街区',limit=3))
        await run.search('街区')
        saved=run.result({'title':'散步','selected':[5,4,3]})
        args={'kind':'groups','title':'街区','summary':'',
              'rows':[{'label':'公园','text':'散步','sources':[1]}]}
        async def call(key,name,arguments,status=200):
            response=await client.post('/tools/mcp',headers={
                'Authorization':'Bearer '+key,'Accept':'application/json, text/event-stream'},
                json={'jsonrpc':'2.0','id':1,'method':'tools/call',
                      'params':{'name':name,'arguments':arguments}})
            self.assertEqual(response.status_code,status)
            if status==200:return response.json()['result'].get('isError',False)
        with patch.object(server.workspace.searches,'active',run):
            async with server.app.router.lifespan_context(server.app), httpx.AsyncClient(
                    transport=httpx.ASGITransport(app=server.app),base_url='http://127.0.0.1:18082') as client:
                self.assertTrue(await call(run.key,'show_window',args))
                self.assertTrue(await call(run.key,'read_notes',{'numbers':[1]}))
                self.assertFalse(run.windows)
                self.assertFalse(self.ids)
                run.presenter=Run(self.db,run.request,revisit=saved,initial=True)
                await call(run.key,'show_window',args,403)
                self.assertTrue(await call(run.presenter.key,'search_feeds',{'keyword':'公园'}))
                self.assertFalse(await call(run.presenter.key,'show_window',args))
                self.assertEqual(run.presenter.windows[0]['rows'][0]['sources'],[identifier(5)])
                self.assertEqual(len(self.pages),1)
                run.finished=True

    async def test_lost_model_turn_keeps_search_and_fails_closed(self):
        async def interrupted(*args,**kwargs):
            if self.ws.searches.active.presenter:raise RuntimeError('模型不可用')
            return await self.model_turn(*args,**kwargs)
        self.cli.side_effect=interrupted
        result=await self.finish(await self.ws.handle('discover',{'query':'比较','limit':60}))
        self.assertEqual(len(result['items']),60)
        self.assertTrue(result['analysisIssue'])
        self.assertFalse(result['windows'])
        self.assertEqual(len(result['reviewed']),40)
        self.assertEqual(result['reading'],{'target':40,'attempted':40,'unavailable':0})
        self.assertFalse(self.ws.searches.active.presenter.key)
        retry=await self.finish(await self.ws.handle('analyze',{'id':result['id']}))
        self.assertEqual(len(retry['reviewed']),60)
        self.assertEqual(len(self.ids),100)
        self.assertFalse(retry['analysisIssue'])

    async def test_empty_or_wrong_note_does_not_replace_cached_text_or_use_a_slot(self):
        original=Run(self.db,Query(query='散步',limit=20,readLimit=2))
        await original.search('散步')
        snapshot=original.result({'title':'散步','selected':[1,2,3,4]})
        run=Run(self.db,original.request,revisit=snapshot,initial=True)
        first,second,third,fourth=list(run._source_order(run.public_titles))
        nid=run.source(first)
        self.db.details(nid,{'note':{'noteId':nid,'desc':'此前读取的内容'}})
        self.db.save('update notes set refreshed=1 where id=?',nid)
        self.read.side_effect=[
            {'data':{'note':{'noteId':nid,'desc':'  '}}},
            {'data':{'note':{'noteId':nid,'desc':'其他笔记'}}},
            {'data':{'note':{'noteId':run.source(third),'desc':'早晨'}}},
            {'data':{'note':{'noteId':run.source(fourth),'desc':'傍晚'}}}]
        await run.prepare_sources()
        self.assertEqual(self.db.note(nid)['desc'],'此前读取的内容')
        self.assertEqual(self.db.record(nid)['refreshed'],1)
        self.assertEqual(run.reading_stats(),{'target':2,'attempted':4,'unavailable':2})
        self.assertEqual(set(run.reviewed(run.ids)),{run.source(third),run.source(fourth)})
        for number in [first,second]:
            with self.assertRaises(ValueError):
                run.add_window('overview','结论','',[Finding(label='早晨',text='',sources=[number])])

    async def test_stop_during_automatic_reads_cancels_the_nested_session(self):
        started=asyncio.Event()
        stopped=asyncio.Event()
        async def stalled(name,params):
            if name=='search_feeds':return await self.upstream(name,params)
            started.set()
            try:await asyncio.Event().wait()
            finally:stopped.set()
        self.read.side_effect=stalled
        job=await self.ws.handle('discover',{'query':'请比较','limit':60})
        await asyncio.wait_for(started.wait(),2)
        run=self.ws.searches.active
        await self.ws.handle('cancel',{'id':job['running']['id']})
        self.assertTrue(stopped.is_set())
        self.assertTrue(run.task.done())
        self.assertFalse(run.key or run.presenter.key)
        self.assertIsNone(self.ws.searches.resume()['result'])

    async def test_repeated_failures_stop_reads_without_counting_titles(self):
        read=Run(self.db,Query(query='散步',limit=20))
        await read.search('散步')
        snapshot=read.result({'title':'路线','selected':list(range(1,21))})
        self.read.side_effect=transport.XhsError('服务暂时不可用')
        run=Run(self.db,read.request,revisit=snapshot)
        await run.prepare_sources()
        self.assertEqual(run.reading_stats(),{'target':20,'attempted':3,'unavailable':3})
        self.assertEqual(run.reviewed(run.ids),{})
        with self.assertRaises(ValueError):
            run.add_window('facts','用时','',[Finding(label='估计',value='1 小时',text='散步',sources=[1])])

    async def test_distinct_plans_and_independent_authors(self):
        run=Run(self.db,Query(query='散步',limit=20))
        await run.search('散步')
        snapshot=run.result({'title':'路线','selected':list(range(1,21))})
        deep=Run(self.db,run.request,revisit=snapshot)
        deep.authors={n:('甲' if n<16 else '乙') for n in deep.public_titles}
        order=list(deep._source_order(deep.public_titles))
        self.assertEqual({deep.authors[n] for n in order[:2]},{'甲','乙'})
        await deep.prepare_sources()
        a,b=list(deep.opened)[:2]
        left=Option(label='慢行',cells=['清晨'],sources=[a])
        for right in [Option(label='慢行',cells=['下午'],sources=[b]),
                      Option(label='看展',cells=['清晨'],sources=[b])]:
            with self.assertRaises(ValueError):
                deep.add_window('options','选项','',[left,right],columns=['时间'])
        self.assertFalse(deep.windows)
