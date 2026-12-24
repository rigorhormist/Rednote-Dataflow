"""Run an ephemeral in-memory test app, without access to any production transport."""
import asyncio
import socket
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from test_workspace import server, NOTE, TOKEN, DETAIL
import uvicorn
import discovery
from test_discovery import batch

OTHER='f'*24
async def fixture(action, params):
    if action=='status':
        return {'is_logged_in':True,'user_id':'0'*24,'username':'离线测试'}
    if action=='profile':
        return {'userBasicInfo':{'desc':'仅供离线测试'},'feeds':[
            {'id':OTHER,'xsecToken':'offline','noteCard':{'displayTitle':'测试主页笔记'}}]}
    if action=='detail':
        if params['feed_id']!=OTHER:
            return {'data':{'note':dict(DETAIL['note'],noteId=params['feed_id'],title='离线散步笔记',
                          imageList=[{'urlDefault':'https://fixture.xhscdn.com/1'},
                                     {'urlDefault':'https://fixture.xhscdn.com/2'}]),
                    'comments':DETAIL['comments']}}
        return {'data':{'note':dict(DETAIL['note'],noteId=OTHER,title='测试主页笔记')}}
    if action in ('reply','comment'):
        return {'status':'submitted'}
    raise RuntimeError('未知模拟接口')

async def no_cli(*args,**kwargs):
    raise AssertionError('No Codex processes in the offline fixture')

async def suggest(material):
    return '已经收到，我帮你看一下。'

async def read_tool(name,params):
    if name=='get_feed_detail':
        return {'data':{'note':{'noteId':params['feed_id'],'title':'散步实测',
                    'desc':'上海世纪公园、上海科技馆和世纪广场，上午先看展，下午散步。'},
                    'comments':{'list':[]}}}
    if name!='search_feeds':
        raise AssertionError('Unexpected external call')
    if params['keyword']=='无结果':
        return {'feeds':[]}
    start={'另一条路':15, '第三条路':32}.get(params['keyword'],1)
    if params['filters']['sort_by']=='最新':start+=12
    result=batch(start)
    for i,entry in enumerate(result['feeds']):
        card=entry['noteCard']
        card['type']='normal' if i%3 else 'video'
        card['cover']['urlDefault']='https://fixture.xhscdn.com/'+str(i)
        card['user']={'nickname':'离线用户'}
    return result

async def ask(self,port):
    if self.revisit:
        self.add_window('plan','城市散步','先看展，再去散步。',[
            discovery.Finding(label='看展',text='先去科技馆',value='上午',sources=[1])])
        self.add_map('沿线地点','',[
            discovery.Place(label=n,locality='上海',sources=[1]) for n in ('世纪公园','上海科技馆','世纪广场')],
            [discovery.Route(label='游览',stops=[2,3,1])],
            [discovery.Area(label='附近',stops=[1],radius_m=1000),discovery.Area(label='片区',stops=[1,2,3])])
        self.add_window('checklist','出发前','',[
            discovery.Finding(label='查看开放时间',text='核对周末安排',sources=[1])])
        return {'title':'忽略','selected':[1]}
    if self.request.query=='停止测试':
        await asyncio.Event().wait()
    if self.previous:
        await self.search('第三条路')
    else:
        await self.search(self.request.query)
        if self.request.query=='预览中途停止':
            await asyncio.Event().wait()
        if '散步' in self.request.query:
            await self.search('另一条路')
            self.add_window('groups','街区选择','沿河散步。',[
                discovery.Finding(label='河边',text='沿河',sources=[1,2,3]),
                discovery.Finding(label='林间',text='小道',sources=[4])],['只看适合傍晚的路线'])
    return {'title':'散步路线' if '散步' in self.request.query else self.request.query[:12],
            'selected':list(range(1,len(self.ids)+1))}

if __name__=='__main__':
    server.transport.call=fixture
    server.transport.read_tool=read_tool
    discovery.Run.ask=ask
    server.writer.suggest=suggest
    server.writer.run_codex=no_cli
    server.db.cache(NOTE,TOKEN)
    server.db.details(NOTE,DETAIL)
    with socket.socket() as sock:
        sock.bind(('127.0.0.1',0))
        host='127.0.0.1:'+str(sock.getsockname()[1])
        server.origins={host}
        print('http://'+host,flush=True)
        uvicorn.Server(uvicorn.Config(server.app,log_level='error')).run(sockets=[sock])
