"""Local search and data service for the native DataFlow application."""
import os
import sys

# Management must never open the database or interrupt a pending send.
if __name__ == '__main__' and sys.argv[1:2] == ['--manage']:
    import manage
    del sys.argv[1]
    manage.run()
    sys.exit(0)

import asyncio
from contextlib import asynccontextmanager
import io
import json
import re
import secrets
import stat
from urllib.parse import urlsplit,parse_qs
import qrcode
import qrcode.image.svg
import uvicorn
from starlette.applications import Starlette
from starlette.responses import RedirectResponse,JSONResponse,Response
from starlette.routing import Mount, Route
import discovery
import codex_account
import content
import geoselection
import worldplaces
import planning
import transport
import xhs_runtime
import writer
from model import Store,dump,digest,now,valid

def string(p,k,limit=160,required=True):
    v=p.get(k,'')
    if not isinstance(v,str) or len(v)>limit or (required and not v.strip()) or any(ord(c)<32 and c not in '\r\n\t' for c in v):
        raise ValueError('请检查输入内容和长度。')
    return v.strip()
def choice(p,key,values):
    v=string(p,key)
    if v not in values:raise ValueError('选项已失效，请重新选择。')
    return v

def _session_source():
    """Return a local hint and an opaque cache key. Never open a session file."""
    try:
        # An external-service marker makes the native browser's session
        # irrelevant. Only a live check can confirm an external account.
        try:
            info=(xhs_runtime.PRIVATE/'xhs-mode').lstat()
            hint='unknown'
        except FileNotFoundError:
            native=xhs_runtime.native
            if native.home.is_symlink():return 'unknown',None
            info=native.cookies.lstat()
            hint='saved'
        if not stat.S_ISREG(info.st_mode) or not info.st_size:return 'unknown',None
        return hint,(info.st_dev,info.st_ino,info.st_mtime_ns,info.st_ctime_ns,info.st_size)
    except FileNotFoundError:
        return 'missing',None
    except OSError:
        return 'unknown',None

class Workspace:
    def __init__(self,store,*,pages=None):
        self.db=store
        self.pages=pages
        self.details=transport.SharedDetails()
        self.searches=discovery.Searches(store,shared_details=self.details,pages=pages)
        self.pending={}
        self.send_lock=asyncio.Lock()
        self.ai_lock=asyncio.Lock()
        self.codex=codex_account.Accounts()
        self.plan_reviews={}
        self.places=geoselection.PlaceMatcher(store)
        self.world=worldplaces.WorldPlaces(store)
        self.lanes=asyncio.Semaphore(2)
        self.reads={}
        self.identity=None
        self.identity_source=None
        self.login_generation=0
        self.login_time=0
        self.identity_lock=asyncio.Lock()
        self.login_lock=asyncio.Lock()
    async def network(self,action,p):
        async with self.lanes:
            return await transport.call(action,p)
    async def identify(self,refresh=False):
        async with self.identity_lock:
            if refresh or now()-self.login_time>120 or not self.identity:
                self.identity_source=None
                generation=self.login_generation
                source=_session_source()
                self.identity=await self.network('status',{})
                self.login_time=now()
                if generation==self.login_generation and not self.login_lock.locked() and source==_session_source():
                    self.identity_source=source
            return self.identity
    def local_status(self):
        source=_session_source()
        state,key=source
        if (key is not None and self.identity_source==source and 0<=now()-self.login_time<=120
                and self.identity and isinstance(self.identity.get('is_logged_in'),bool)):
            logged=self.identity['is_logged_in']
            return {'state':'checked','logged':logged,'name':(self.identity.get('username') or '') if logged else ''}
        return {'state':state,'logged':False,'name':''}
    async def open(self,nid,refresh=False,more=False):
        r=self.db.record(nid)
        if not refresh and not more and r['detail'] and self.db.current_detail(nid):return self.db.note(nid,True)
        # Multiple windows and quick close/reopen share a single in-flight fetch.
        # Closing a view cannot discard a valid result that is about to arrive.
        for key in ((nid,True),(nid,False)):
            if key in self.reads:
                note=await asyncio.shield(self.reads[key])
                if not more or key[1]:return note
        key=(nid,more)
        if key not in self.reads:
            task=asyncio.create_task(self._read_detail(nid,more))
            self.reads[key]=task
            def done(result):
                self.reads.pop(key,None)
                if not result.cancelled():result.exception()
            task.add_done_callback(done)
        return await asyncio.shield(self.reads[key])
    async def _read_detail(self,nid,more):
        params={'feed_id':nid,'xsec_token':self.db.record(nid)['token'],'load_all_comments':more}
        if more:params['comment_config']={'max_comment_items':35,'click_more_replies':True,'max_replies_threshold':8,'scroll_speed':'normal'}
        try:
            request=(self.network('detail',params) if more else
                     self.details.get(nid,lambda:self.network('detail',params)))
            result=await asyncio.wait_for(request,timeout=330 if more else 60)
        except asyncio.TimeoutError:
            raise transport.XhsError('小红书响应较慢，请稍后重试。') from None
        return self.db.details(nid,result.get('data') or {})
    async def profile(self,nid):
        if not valid(nid):raise ValueError('请从已打开的笔记查看作者。')
        target=self.db.target(nid)
        uid=target['author']['id']
        if not uid:raise ValueError('这篇笔记暂时没有作者主页。')
        result=await self.network('profile',{'user_id':uid,'xsec_token':target['params']['xsec_token'],'tab':'note'})
        info=result.get('userBasicInfo') or {}
        items=[]
        seen={nid}
        for row in result.get('feeds') or []:
            other=row.get('id')
            card=row.get('noteCard') or {}
            owner=(card.get('user') or {}).get('userId')
            if owner and owner!=uid:continue
            if not valid(other) or other in seen or not row.get('xsecToken'):continue
            seen.add(other)
            if not self.db.one('select 1 from notes where id=?',other):
                self.db.cache(other,row['xsecToken'],card)
            items.append({'id':other,'title':self.db.note(other)['title']})
            if len(items)==8:break
        return {'bio':str(info.get('desc') or '')[:500],'items':items}
    async def preview(self,ref,body):
        target=self.db.target(ref)
        if not target['params']:raise ValueError('当前内容不支持公开回复。')
        account=await self.identify()
        if not account.get('is_logged_in') or not account.get('user_id'):
            raise ValueError('请先确认小红书账号已登录。')
        key=secrets.token_urlsafe(28)
        target_key=target['params'].get('comment_id') or target['params']['feed_id']
        signature=digest(dump([account['user_id'],target_key,body]))
        existing=self.db.one('select state from history where signature=?',signature)
        if existing and existing[0]!='failed':
            raise ValueError('这条内容已经提交过，或上次结果待核实。请先查看发送记录。')
        self.pending={k:v for k,v in self.pending.items() if v[0]>now()}
        self.pending[key]=(now()+120,signature,ref,body,account['user_id'],target)
        return {'ticket':key,'account':account.get('username') or '当前登录账号','mode':target['mode'],'author':target['author']['name'],
                'title':target['title'],'quote':target['quote'],'body':body}
    async def send(self,ticket):
        entry=self.pending.pop(ticket,None)
        if not entry or entry[0]<now():raise ValueError('确认已过期或已使用，请重新预览。')
        if self.send_lock.locked():raise ValueError('已有内容正在提交，请稍后核对。')
        async with self.send_lock:
            _,sig,ref,body,user,target=entry
            account=await self.identify(True)
            if not account.get('is_logged_in') or user!=account.get('user_id') or target!=self.db.target(ref):
                raise ValueError('账号或回复对象有变化，本次未发送。')
            affected=self.db.save("""insert into history values(?,?,?,?,?,?,?,?)
                on conflict(signature) do update set state='pending',stamp=excluded.stamp where history.state='failed'""",
                sig,target['mode'],ref,target['author']['name'],target['title'],body,'pending',now()).rowcount
            if affected!=1:raise ValueError('已提交相同内容，请勿重复操作。')
            state='unknown'
            try:
                result=await self.network(target['mode'],dict(target['params'],content=body))
                if result.get('status')!='submitted':raise transport.XhsError('请在小红书核实发送结果。',True)
                state='submitted'
                saved=self.db.one('select data from drafts where ref=?',ref)
                if saved and json.loads(saved[0]).get('body')==body:
                    self.db.save('delete from drafts where ref=? and data=?',ref,saved[0])
                return {'status':state}
            except transport.XhsError as e:
                if not e.uncertain:state='failed'
                raise
            finally:
                self.db.save('update history set state=? where signature=?',state,sig)
    async def handle(self,op,p,port=18082):
        if op in ('codexStatus','codexLogin','codexWait','codexCancel','codexLogout'):
            if op in ('codexLogin','codexLogout') and (self.ai_lock.locked() or self.plan_reviews or
                    self.places.jobs or self.world.jobs or (self.searches.active and not self.searches.active.finished)):
                raise ValueError('请等当前任务完成后再切换 Codex 账号。')
            return await self.codex.handle(op,p)
        if op=='worldAreas':
            return await self.world.areas(p)
        if op=='worldPlaces':
            return await self.world.lookup(string(p,'id',48),p.get('batch'))
        if op=='stopWorld':
            return await self.world.stop(string(p,'id',48))
        if op=='matchPlaces':
            return await self.places.resolve(string(p,'id',48),p.get('batch'))
        if op=='stopMatching':
            return await self.places.stop(string(p,'id',48))
        if op in ('reviewPlan','reviewTrip'):
            ident=string(p,'id',48)
            if self.plan_reviews:raise ValueError('另一个行程正在审查，请稍后再试。')
            review=planning.suggest_trip if op=='reviewTrip' else planning.suggest
            task=asyncio.create_task(review(p.get('plan')))
            self.plan_reviews[ident]=task
            try:
                return await task
            except asyncio.CancelledError:
                raise ValueError('已停止审查。') from None
            finally:self.plan_reviews.pop(ident,None)
        if op=='stopReview':
            task=self.plan_reviews.get(string(p,'id',48))
            if task:
                task.cancel()
                await asyncio.gather(task,return_exceptions=True)
            return {'ok':True}
        if op=='discover':
            if __name__=='__main__' and not xhs_runtime.external() and not xhs_runtime.native.configured():
                raise ValueError('请打开「账号管理」，用小红书 App 扫码登录。')
            return self.searches.start(p,port)
        if op=='analyze':return self.searches.analyze(string(p,'id',24),port)
        if op=='extend':return self.searches.extend(string(p,'id',24),port)
        if op=='progress':return self.searches.progress(string(p,'id',24),p.get('known'),p.get('selected') is True)
        if op=='cancel':return await self.searches.cancel(string(p,'id',24))
        if op=='resume':return dict(self.searches.resume(),localRuntime=1)
        if op=='searchSettings':return self.searches.configure(p)
        if op=='recents':return self.searches.recents()
        if op=='recall':return self.searches.recall(string(p,'id',24))
        if op=='forget':return self.searches.forget(string(p,'id',24))
        if op=='loginCode':
            if p:raise ValueError('获取登录码无需提供账号信息。')
            if self.login_lock.locked():raise ValueError('正在获取登录码，请稍候。')
            async with self.login_lock:
                self.login_generation+=1
                self.identity_source=None
                self.identity=None
                data=await self.network('loginCode',{})
                result=transport.login_code(data)
                if not result.get('logged') and not xhs_runtime.external():
                    # The MCP writes its private session after the scan completes.
                    # No browser launches on every polling tick.
                    native=xhs_runtime.native
                    native.issued(result['expires'],native.stamp())
                return result
        if op=='status':
            if p.get('localOnly') is True:
                # Opening the sheet must not start a browser or queue a status request.
                if p.get('includeState') is True:return self.local_status()
                login=(self.identity or {}) if 0<=now()-self.login_time<=120 else {}
            elif p.get('polling') is True and not xhs_runtime.external() and xhs_runtime.native.waiting():
                return {'logged':False,'name':''}
            else:
                login=await self.identify(p.get('refresh') is True)
            return {'logged':login.get('is_logged_in') is True,'name':login.get('username') or ''}
        if op in ('search','resolve'):
            query=string(p,'query',1600)
            if query.startswith('https://'):
                u=urlsplit(query)
                m=re.fullmatch('/(?:explore|discovery/item)/([0-9a-f]{24})/?',u.path)
                if u.hostname not in ('www.xiaohongshu.com','xiaohongshu.com') or u.username or u.port or not m:
                    raise ValueError('请使用完整笔记网址，或按标题关键词搜索。')
                nid=m[1]
                token=parse_qs(u.query).get('xsec_token',[''])[0]
                if token:self.db.cache(nid,token)
                if op=='resolve':return self.db.note(nid)
                return {'items':[await self.open(nid,refresh=bool(token))]}
            if op=='resolve':raise ValueError('请粘贴完整的小红书笔记网址。')
            if len(query)>70:raise ValueError('搜索关键词请控制在 70 字以内。')
            sort=choice(p,'sort',('综合','最新','最多点赞','最多评论','最多收藏'))
            span=choice(p,'span',('不限','一天内','一周内','半年内'))
            res=await self.network('search',{'keyword':query,'filters':{'sort_by':sort,'publish_time':span}})
            ids=self.db.cache_feeds(res.get('feeds') or [])
            return {'items':[self.db.note(nid) for nid in ids]}
        # This endpoint completes locally, even with a busy upstream service.
        if op=='cover':
            nid=string(p,'id')
            record=self.db.record(nid)
            if not self.pages or not valid(nid) or not record['token'] or not record['card']:
                return {'url':''}
            return {'url':await self.pages.cover(nid,record['token'])}
        if op=='reader':return self.db.live_note(string(p,'id'),True,self.pages)
        if op=='open':return await self.open(string(p,'id'),p.get('refresh') is True,p.get('more') is True)
        if op=='profile':return await self.profile(string(p,'id'))
        if op=='preview':
            if set(p)!={'ref','body'}:raise ValueError('请核对公开回复对象。')
            return await self.preview(string(p,'ref'),string(p,'body',300))
        if op=='send':
            if set(p)!={'ticket'}:raise ValueError('发送请求不正确。')
            return await self.send(string(p,'ticket'))
        if op=='history':
            return {'items':[dict(r) for r in self.db.db.execute('select mode,ref,author,title,body,state,stamp from history order by stamp desc limit 100')]}
        if op=='drafts':
            return {'items':[dict(json.loads(r[0]),stamp=r[1]) for r in self.db.db.execute('select data,stamp from drafts order by stamp desc')]}
        if op=='conversation':
            name=string(p,'name',50)
            incoming=string(p,'incoming',1200)
            ref='mobile/'+secrets.token_hex(16)
            d=dict(ref=ref,key='dm/'+ref,dm=True,body='',incoming=incoming,author={'name':name,'id':'','avatar':''},
                   title='手机私信',quote='',mode='dm')
            self.db.save('insert into drafts values (?,?,?)',d['key'],dump(d),now())
            return d
        if op=='discard':
            self.db.save('delete from drafts where ref=?',string(p,'key'))
            return {'ok':True}
        if op in ('draft','suggest','qr'):
            ref=string(p,'ref')
            dm=p.get('dm') is True
            if op=='draft' and ref.startswith('notice/'):
                # Older drafts remain editable locally. Never resolve a retired
                # recipient or recreate a discarded draft from its old reference.
                key='dm/'+ref if dm else ref
                row=self.db.one('select data from drafts where ref=?',key)
                if not row:raise ValueError('未找到这份旧草稿。')
                draft=json.loads(row[0])
                draft['body']=string(p,'body',300)
                if dm and 'incoming' in p:
                    draft['incoming']=string(p,'incoming',1200,False)
                self.db.save('update drafts set data=?,stamp=? where ref=?',dump(draft),now(),key)
                return {'ok':True,'key':key}
            t=self.db.target(ref)
            if t['mode']=='dm' and not dm:raise ValueError('手机私信不能公开发送。')
            if dm and not t['author']['id'] and t['mode']!='dm':raise ValueError('缺少有效作者，请重新查看原帖。')
            if op=='qr':
                if not dm:raise ValueError('仅适用于手机接续。')
                if not t['author']['id'] and p.get('copyText') is not True:
                    raise ValueError('请在手机端打开原会话。')
                url='https://www.xiaohongshu.com/user/profile/'+t['author']['id']
                value=string(p,'body',300) if p.get('copyText') is True else url
                buf=io.BytesIO()
                qrcode.make(value,image_factory=qrcode.image.svg.SvgPathImage,box_size=6,border=4).save(buf)
                return Response(buf.getvalue(),media_type='image/svg+xml')
            body=string(p,'body',300,op=='draft')
            incoming=string(p,'incoming',1200,False) if dm else ''
            if op=='draft':
                key=('dm/'+ref if dm else ref)
                d=dict(ref=ref,key=key,dm=dm,body=body,incoming=incoming,author=t['author'],title=t['title'],quote=t['quote'],mode='dm' if dm else t['mode'])
                self.db.save('insert or replace into drafts values (?,?,?)',key,dump(d),now())
                return {'ok':True,'key':key}
            if self.ai_lock.locked():raise ValueError('Codex 正在起草其他内容，请稍后再试。')
            ctx={'mode':'dm' if dm else t['mode'],'title':t['title'],'description':t['description'],
                 'quote':incoming or t['quote'],'current':body,'instruction':string(p,'instruction',600,False)}
            async with self.ai_lock:
                return {'body':await writer.suggest(ctx)}
        raise ValueError('不支持该操作。')

db=Store()
db.seed()
db.save("update history set state='unknown' where state='pending'")
workspace=Workspace(db,pages=content.LivePages() if __name__=='__main__' else None)
# Do not persist a temporary fallback or change an existing user's preference.
if __name__=='__main__' and not writer.find_cli():
    workspace.searches.default_mode='keyword'
PORT=int(os.environ.get('DATAFLOW_PORT',18082))
origins={f'127.0.0.1:{PORT}',f'localhost:{PORT}'}

async def account_request(request, work, timeout=22):
    # The JSON body is fully consumed. Closing the sheet or choosing Cancel
    # closes this connection. Release the lock and propagate cancellation to MCP.
    async def disconnected():
        while (await request.receive())['type']!='http.disconnect':
            await asyncio.sleep(0)
    job=asyncio.create_task(work)
    watch=asyncio.create_task(disconnected())
    try:
        done,_=await asyncio.wait((job,watch),timeout=timeout,return_when=asyncio.FIRST_COMPLETED)
        if not done:
            raise transport.XhsError('等待超时，请稍后重试。')
        return job.result() if job in done else Response(status_code=499)
    finally:
        for task in (job,watch):
            task.cancel()
        await asyncio.gather(job,watch,return_exceptions=True)

async def endpoint(request):
    host=request.headers.get('host','')
    if host not in origins:return Response(status_code=403)
    if request.url.path=='/health':return JSONResponse({'service':'dataflow'})
    if request.method=='GET':
        # Old bookmarks can only focus DataFlow. No queries or other actions are forwarded.
        if request.url.path in ('/', '/index.html'):
            return RedirectResponse('dataflow://search',status_code=302)
        return Response(status_code=404)
    if (request.headers.get('origin')!='http://'+host or request.headers.get('x-dataflow')!='1'
          or request.headers.get('sec-fetch-site','same-origin')!='same-origin'
          or request.headers.get('content-type')!='application/json'):
        return Response(status_code=403)
    try:
        max_size={'reviewPlan':65536,'reviewTrip':1_048_576,
                  'matchPlaces':131072,'worldPlaces':196608}.get(request.path_params['op'],20000)
        if not 1<=int(request.headers.get('content-length','0'))<=max_size:return Response(status_code=413)
        p=await request.json()
        if not isinstance(p,dict):raise ValueError('请求内容无效。')
        op=request.path_params['op']
        work=workspace.handle(op,p,request.scope['server'][1])
        if op in ('codexLogin','codexWait'):
            r=await account_request(request,work,timeout=codex_account.SIGN_IN_SECONDS+15 if op=='codexWait' else 20)
        elif op=='loginCode' or (op=='status' and p.get('localOnly') is not True):
            r=await account_request(request,work)
        else:
            r=await work
        return r if isinstance(r,Response) else JSONResponse(r,headers={'Cache-Control':'no-store'} if op.startswith('codex') else None)
    except transport.XhsError as e:
        return JSONResponse({'error':str(e),'uncertain':e.uncertain},status_code=502)
    except (RuntimeError,ValueError) as e:
        return JSONResponse({'error':str(e)[:200]},status_code=400)
    except Exception as e:
        print('DataFlow operation failed',type(e).__name__,file=sys.stderr)
        return JSONResponse({'error':'请求未确认，请先检查本机服务和操作记录。'},status_code=500)

gateway=discovery.gateway()

@asynccontextmanager
async def lifespan(app):
    async with gateway.session_manager.run():
        try:
            if __name__=='__main__' and not db.one("select 1 from settings where k='search_settings'"):
                try:
                    connected=(await codex_account.status())['logged']
                except RuntimeError:
                    connected=False
                workspace.searches.default_mode='codex' if connected else 'keyword'
            yield
        finally:
            await workspace.codex.close()
            if workspace.searches.active:
                await workspace.searches.cancel(workspace.searches.active.id)
            reads=[*workspace.reads.values(),*workspace.plan_reviews.values(),*workspace.places.jobs.values(),
                   *workspace.world.jobs.values()]
            for task in reads:task.cancel()
            await asyncio.gather(*reads,return_exceptions=True)
            await xhs_runtime.native.close()

app=Starlette(lifespan=lifespan,routes=[
    Mount('/tools',app=gateway.streamable_http_app()),
    Route('/api/{op}',endpoint,methods=['POST']),Route('/{path:path}',endpoint,methods=['GET'])])
from starlette.middleware.base import BaseHTTPMiddleware
async def security(request,call_next):
    if request.url.path.startswith('/tools'):
        run=workspace.searches.active
        if run and run.presenter:run=run.presenter
        if (request.headers.get('host') not in origins or 'origin' in request.headers
            or not run or not run.key or run.request.mode!='codex'
            or not secrets.compare_digest(request.headers.get('authorization','').encode(),('Bearer '+run.key).encode())):
            return Response(status_code=403)
        request.state.run=run
    response=await call_next(request)
    response.headers.update({'Cache-Control':'no-store','X-Frame-Options':'DENY','X-Content-Type-Options':'nosniff',
        'Referrer-Policy':'no-referrer','Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"})
    return response
app.add_middleware(BaseHTTPMiddleware, dispatch=security)
if __name__=='__main__':
    uvicorn.run(app,host='127.0.0.1',port=PORT,proxy_headers=False,ws='none',access_log=False,server_header=False,timeout_graceful_shutdown=10)
