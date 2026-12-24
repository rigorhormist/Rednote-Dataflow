"""Offline tests of saved search settings, tool boundaries and source-backed results."""
import asyncio
import json
import unittest
from unittest.mock import AsyncMock, patch

import httpx
from test_workspace import model, server, TOKEN
from discovery import Comparison, Finding, Query, Run, Searches
import transport


def identifier(n):
    return f'{n:024x}'


def batch(start, length=20):
    return {'feeds':[{'id':identifier(i),'modelType':'note','xsecToken':TOKEN,
                       'noteCard':{'displayTitle':f'公开标题 {i}', 'type':'normal',
                                   'cover':{'width':640,'height':850},
                                   'interactInfo':{'likedCount':str(i)}}}
                     for i in range(start,start+length)]}


class SearchTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.db=model.Store(':memory:')
        self.addCleanup(self.db.db.close)
        self.ws=server.Workspace(self.db)
        self.service=self.ws.searches
        self.api=self.ws.handle
        self.reader=AsyncMock(return_value=batch(1))
        self.cli=AsyncMock(side_effect=AssertionError('Unexpected Codex call'))
        for mock in (patch.object(transport,'read_tool',self.reader),
                     patch.object(server.writer,'run_codex',self.cli)):
            mock.start()
            self.addCleanup(mock.stop)

    async def complete(self,response):
        active=self.service.active
        self.assertEqual(active.id,response['running']['id'])
        await active.task
        self.assertFalse(active.key)
        result=await self.api('progress',{'id':active.id})
        self.assertNotIn('error',result)
        return result['result']

    async def test_retired_lead_routes_preserve_private_columns(self):
        first=identifier(1)
        self.db.cache(first,TOKEN)
        self.db.save("update notes set pin=1,tag='收录',stage='沟通中',memo='已有备注',added=10 where id=?",first)
        result=await self.complete(await self.api('discover',{'query':'散步','mode':'keyword','limit':4}))
        self.assertEqual(result['items'][0]['id'],first)
        for note in (result['items'][0],await self.api('reader',{'id':first})):
            self.assertTrue({'saved','stage','memo','tag'}.isdisjoint(note))
        for op,data in [('library',{}),('lead',{'id':first,'saved':False}),
                        ('lead',{'id':first,'stage':'已完成','memo':'覆盖'}),
                        ('saveLeads',{'id':result['id'],'ids':[identifier(2)]})]:
            with self.assertRaisesRegex(ValueError,'不支持'):
                await self.api(op,data)
        self.assertEqual(tuple(self.db.one('select pin,tag,stage,memo,added from notes where id=?',first)),
                         (1,'收录','沟通中','已有备注',10))
        self.assertEqual(self.db.one('select count(*) from notes where pin=1')[0],1)
        self.cli.assert_not_awaited()

    async def test_saved_filters_override_tool_choices_and_recover(self):
        settings={'limit':7,'span':'一周内','kind':'图文','scope':'已关注','location':'同城','sort':'最新'}
        saved=(await self.api('searchSettings',settings))['settings']
        self.assertEqual(Searches(self.db).settings(),saved)
        async def ask(run,port):
            res=await run.search('山路','最多评论','半年内','视频','已看过','附近')
            self.assertEqual(res['target'],7)
            self.assertEqual(len(res['notes']),20)
            self.assertEqual(len(self.service.progress(run.id)['running']['preview']),7)
            return {'title':'山路','selected':[2,2,1]+list(range(3,21))}
        with patch.object(Run,'ask',ask):
            r=await self.complete(await self.api('discover',{'query':'需要比较山路'}))
        self.assertEqual(r['total'],20)
        self.assertEqual(len(r['items']),7)
        self.assertEqual(r['items'][0]['id'],identifier(2))
        self.assertFalse(r['windows'])  # Words in the user's question never open a panel.
        expected={'sort_by':'最新','publish_time':'一周内','note_type':'图文',
                  'search_scope':'已关注','location':'同城'}
        self.reader.assert_awaited_once_with('search_feeds',{'keyword':'山路','filters':expected})
        await self.api('searchSettings',{})
        self.assertIsNone(self.service.settings()['limit'])
        self.assertEqual(Searches(self.db).resume()['result'],r)
        self.assertEqual(r['request']['scope'],'已关注')
        self.assertNotIn(TOKEN,str(r))

    async def test_bad_filters_and_queries_cannot_start_a_run(self):
        for p in [{'limit':v} for v in (0,101,True,2.8,'2')]+[{'scope':'全部好友'},{'mode':'auto'},
                 {'span':'一年内'},{'location':'北京'},{'sort':'abc'},{'other':None}]:
            with self.subTest(p=p),self.assertRaises(ValueError):
                await self.api('searchSettings',p)
        for query in (' ', 'x'*601,'https://example.com', 'xSec_Token=hidden','a\0b'):
            with self.assertRaises(ValueError):
                await self.api('discover',{'query':query})
        self.assertIsNone(self.service.active)
        self.reader.assert_not_awaited()

    async def test_keyword_can_collect_across_rankings_without_codex(self):
        self.reader.side_effect=[batch(1),batch(16)]
        r=await self.complete(await self.api('discover',dict(query='照片',limit=28,mode='keyword')))
        self.assertEqual(r['total'],35)
        self.assertEqual([n['id'] for n in r['items']],[identifier(i) for i in range(1,29)])
        self.assertEqual([c['filters']['sort_by'] for c in r['calls']],['综合','最新'])
        self.assertEqual(r['windows'],[])
        self.cli.assert_not_awaited()
        with self.assertRaises(ValueError):
            self.service.extend(r['id'],9999)

    async def test_cited_only_selection_does_not_restrict_the_requested_count(self):
        run=Run(self.db,Query(query='给出两条路线',limit=6))
        await run.search('街区')
        run.add_window('groups','街区','',[
            Finding(label='沿河',text='靠近河边',sources=[1]),
            Finding(label='林间',text='树荫多',sources=[2])])
        data={'title':'路线','selected':[1,2]}
        self.cli.side_effect=None
        self.cli.return_value=(b'{"type":"turn.completed"}',b'{"selected":[2,5,4,6,9,11]}')
        final=run.result(await run.complete_list(data))
        self.assertEqual(final['ids'],[identifier(i) for i in (1,2,5,4,6,9)])
        self.assertEqual(len(final['windows']),1)
        self.assertNotIn(TOKEN,str(self.cli.await_args))
        self.assertNotIn('options',self.cli.await_args.kwargs)
        self.cli.side_effect=RuntimeError('optional pass unavailable')
        self.assertEqual(await run.complete_list(data),data)
        longer=dict(data,selected=[1,2,4])
        self.assertEqual(await run.complete_list(longer),longer)
        self.assertEqual(self.cli.await_count,2)

    async def test_fixed_sort_never_silently_broadens_the_query(self):
        for limit in (None,1,45):
            r=await self.complete(await self.api('discover',dict(query='散步',limit=limit,mode='keyword',sort='最新')))
            self.assertEqual(len(r['items']),min(limit or 20,20))
            self.assertEqual(len(r['calls']),1)
            self.assertEqual(r['calls'][0]['filters']['sort_by'],'最新')

    async def test_partial_batches_are_labelled_and_failures_preserve_last_search(self):
        error=transport.XhsError('暂时无法查询')
        self.reader.side_effect=[batch(1),error,error]
        r=await self.complete(await self.api('discover',dict(query='街区',limit=30,mode='keyword')))
        self.assertTrue(r['partial'])
        self.assertEqual(len(r['items']),20)
        self.assertNotIn('count',r['calls'][1])
        response=await self.api('discover',dict(query='街区',mode='keyword'))
        await self.service.active.task
        failure=self.service.progress(response['running']['id'])
        self.assertIn('error',failure)
        self.assertEqual(self.service.resume()['result']['id'],r['id'])

    async def test_extension_preserves_snapshot_and_excludes_all_seen_notes(self):
        self.reader.side_effect=[batch(1),batch(16)]
        async def ask(run,port):
            if not run.previous:
                await run.search('山路')
                run.add_window('groups','山路分类','',[Finding(label='林间',text='',sources=[1])])
                return {'title':'山路','selected':[1,2]}
            with self.assertRaises(ValueError):
                await run.search('山路')
            notes=await run.search('登山')
            self.assertEqual(notes['excluded_previous'],5)
            self.assertEqual(run.ids[0],identifier(21))
            self.assertEqual(run.request.limit,4)
            self.assertEqual(run.request.scope,'未看过')
            return {'title':'更多','selected':[1,2,3,4,5]}
        with patch.object(Run,'ask',ask):
            prev=await self.complete(await self.api('discover',dict(query='山路',limit=4,scope='未看过')))
            await self.api('searchSettings',{'limit':1,'scope':'已关注','mode':'keyword'})
            r=await self.complete(await self.api('extend',{'id':prev['id']}))
        self.assertEqual((len(r['items']),r['added'],r['total']),(6,4,35))
        self.assertEqual(r['windows'],prev['windows'])
        self.assertEqual(r['request'],prev['request'])
        self.assertEqual(self.service.recents()['items'][0]['id'],r['id'])
        await self.api('recall',{'id':prev['id']})
        self.assertEqual(Searches(self.db).resume()['result'],prev)
        await self.api('forget',{'id':prev['id']})
        self.assertEqual(self.service.resume()['result']['id'],r['id'])
        self.assertEqual(self.db.record(identifier(1))['id'],identifier(1))

    async def test_public_sources_only(self):
        card=batch(1,2)
        card['feeds']+=[card['feeds'][0],{'modelType':'hot_query'},None,
                        {'modelType':'note','id':identifier(3),'xsecToken':'','noteCard':{}}]
        self.reader.side_effect=[card,{'data':{'note':{'noteId':identifier(1),'time':1700000000000,
                                  'desc':'公开正文'},'comments':{'list':[]}}}]
        self.db.cache(identifier(1),TOKEN)
        self.db.save("update notes set memo='私人备注', title='内部标题', opener='本机开场白'")
        run=Run(self.db,Query(query='山路'))
        cards=await run.search('路线')
        text=await run.details([1])
        self.assertEqual(len(cards['notes']),2)
        self.assertIn('公开正文',str(text))
        for value in ['私人备注','内部标题','本机开场白',TOKEN,identifier(1)]:
            self.assertNotIn(value,str((cards,text)))
        for bad in [0,-1,3,True,3.5,'1']:
            with self.assertRaises(ValueError):
                run.source(bad)
        with self.assertRaises(ValueError):
            run.result({'title':'无来源','selected':[10]})
        with self.assertRaises(ValueError):
            run.add_window('overview','无来源','',[Finding(label='假引文',text='文字',sources=[5])])

    async def test_windows_validate_references_dates_and_columns(self):
        run=Run(self.db,Query(query='对比',limit=2))
        await run.search('散步')
        rows=[Comparison(label='街区',source=i,cells=['清晨']) for i in (1,2)]
        with self.assertRaises(ValueError):
            run.add_window('comparison','对比','',rows,columns=['时间'])
        run.opened={1:{'body':'清晨','date':'2026-12-15'},2:{'body':'清晨','date':'2026-12-16'}}
        with self.assertRaises(ValueError):
            run.add_window('comparison','对比','',rows,columns=['时间','时长'])
        with self.assertRaises(ValueError):
            run.add_window('overview','插入链接','https://example.com/',[Finding(label='a',text='',sources=[1])])
        with self.assertRaises(ValueError):
            run.add_window('timeline','时间线','',[Finding(label='a',text='',sources=[3])])
        with self.assertRaises(ValueError):
            run.add_window('groups','分组','',[Finding(label='a',text='',sources=[1,2,3])])
        run.add_window('comparison','街区·对比','',rows,columns=['时间'])
        run.add_window('timeline','日期','',[Finding(label='散步',text='',sources=[i]) for i in (1,2)])
        self.assertEqual(run.windows[0]['title'],'街区 对比')
        self.assertEqual(run.windows[1]['rows'][0]['date'],'2026-12-16')
        self.assertEqual(len(run.result({'title':'笔记','selected':[1,2]})['windows']),2)
        self.assertFalse(run.result({'title':'笔记','selected':[1]})['windows'])

    async def test_cancel_stops_reads_without_saving(self):
        started=asyncio.Event()
        stopped=asyncio.Event()
        async def slow(*args):
            started.set()
            try:await asyncio.Event().wait()
            finally:stopped.set()
        self.reader.side_effect=slow
        response=await self.api('discover',{'query':'街道','mode':'keyword'})
        ident=response['running']['id']
        await asyncio.wait_for(started.wait(),2)
        with self.assertRaises(ValueError):
            await self.api('discover',{'query':'另一个'})
        await self.api('cancel',{'id':ident})
        await asyncio.wait_for(stopped.wait(),2)
        self.assertIsNone(self.service.resume()['result'])
        self.assertFalse(self.service.active.key)
        self.assertIn('已停止',self.service.progress(ident)['error'])

    async def test_tools_refuse_non_read_calls_and_untrusted_sessions(self):
        with self.assertRaises(transport.XhsError):
            await ORIGINAL_READER('post_comment_to_feed',{})
        run=Run(self.db,Query(query='散步'))
        origin='http://127.0.0.1:18082'
        with patch.object(server.workspace.searches,'active',run):
            async with httpx.AsyncClient(transport=httpx.ASGITransport(app=server.app),base_url=origin) as client:
                for headers in ({},{'Authorization':'Bearer bogus'},
                      {'Authorization':'Bearer '+run.key,'Origin':origin},
                      {'Authorization':'Bearer '+run.key,'Host':'external.invalid'}):
                    r=await client.post('/tools/mcp',headers=headers,json={})
                    self.assertEqual(r.status_code,403)
                r=await client.post('/api/searchSettings',json={'limit':1})
                self.assertEqual(r.status_code,403)

    async def test_restricted_cli_and_unauthorized_events(self):
        async def ask_fake(prompt,schema,options,extra_env,timeout):
            self.assertNotIn(TOKEN.encode(),prompt)
            self.assertNotIn(run.key.encode(),prompt)
            self.assertIn('127.0.0.1:5678/tools/mcp',options[1])
            self.assertEqual(extra_env['DATAFLOW_SESSION'],run.key)
            await run.search('山路')
            return events,json.dumps({'title':'山路','selected':[1]})
        self.cli.side_effect=ask_fake
        for event in ({'type':'command_execution'}, {'type':'mcp_tool_call','server':'elsewhere'},
                      {'type':'web_search'}, {'type':'file_change'}):
            run=Run(self.db,Query(query='山路'))
            events=json.dumps({'item':event})+'\n'+json.dumps({'type':'turn.completed'})
            with self.assertRaises(RuntimeError):
                await run.ask(5678)
        run=Run(self.db,Query(query='山路'))
        events=json.dumps({'type':'turn.completed'})
        self.assertEqual((await run.ask(5678))['selected'],[1])


ORIGINAL_READER=transport.read_tool

