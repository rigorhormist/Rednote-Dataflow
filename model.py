"""DataFlow single-user catalogue. The upstream session stays outside the catalogue."""
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import sys
import time
from urllib.parse import urlencode,urlsplit

ROOT=Path(__file__).resolve().parent
APP_DATA=Path.home() / 'Library' / 'Application Support' / 'DataFlow'
# A packaged service never looks for data inside its signed bundle.
DEFAULT_DATA=APP_DATA if getattr(sys,'frozen',False) or (APP_DATA/'dataflow.sqlite').is_file() else ROOT/'private'
PRIVATE=Path(os.environ.get('DATAFLOW_PRIVATE') or DEFAULT_DATA)
os.umask(0o077)
PRIVATE.mkdir(mode=0o700,parents=True,exist_ok=True)
def now():return int(time.time())
def dump(data):return json.dumps(data,ensure_ascii=False,separators=(',',':'))
def digest(value):return hashlib.sha256(value.encode()).hexdigest()
def valid(value):return bool(re.fullmatch('[a-f0-9]{24}',str(value or '')))
def avatar(url):
    try:
        if not isinstance(url,str) or len(url)>4096:return ''
        u=urlsplit(url)
        if (u.scheme not in ('http','https','') or not re.fullmatch(r'[a-z0-9.-]+\.xhscdn\.com',u.hostname or '')
                or u.username is not None or u.password is not None or u.port is not None or u.fragment):return ''
        return u._replace(scheme='https').geturl()
    except (TypeError,ValueError):return ''
def person(u):
    uid=u.get('userId') or u.get('user_id') or ''
    return {'id':uid if valid(uid) else '', 'name':u.get('nickname') or u.get('nickName') or '小红书用户','avatar':avatar(u.get('avatar'))}
def comments_for(n):
    out=[]
    def add(c,level=0):
        if level>3 or not valid(c.get('id')):return
        out.append({'id':c['id'],'user':person(c.get('userInfo') or {}),'text':str(c.get('content') or ''),'time':c.get('createTime') or 0,
                    'depth':level,'likes':c.get('likeCount') or 0})
        for child in c.get('subComments') or []:add(child,level+1)
    for comment in n.get('list') or []:add(comment)
    return out
def visible_text(s):return re.sub(r'\[话题\]#',' ',s or '').strip()

def video_source(note):
    media=(note.get('video') or {}).get('media') or {}
    streams=media.get('stream') or {}
    for group in streams.values():
        for item in group or []:
            src=avatar(item.get('masterUrl'))
            if src:return src
    return ''

class Store:
    def __init__(self,file=PRIVATE/'dataflow.sqlite'):
        # A later analysis can only join an actual read from its own lifetime.
        # Process-local revisions avoid same-second matches and clock skew.
        self.detail_version=0
        self.live_details={}
        self.db=sqlite3.connect(file,isolation_level=None)
        self.db.row_factory=sqlite3.Row
        self.db.execute('PRAGMA busy_timeout=3000')
        # Keep legacy columns and tables intact for upgrades and rollback.
        self.db.executescript('''
        CREATE TABLE IF NOT EXISTS notes(id TEXT PRIMARY KEY, token TEXT, title TEXT, extra TEXT, tag TEXT, opener TEXT,
          detail TEXT, card TEXT, pin INTEGER, stage TEXT, memo TEXT, refreshed INTEGER, added INTEGER);
        CREATE TABLE IF NOT EXISTS notices(id TEXT PRIMARY KEY,tab TEXT, data TEXT,stamp INTEGER);
        CREATE TABLE IF NOT EXISTS history(signature TEXT PRIMARY KEY, mode TEXT, ref TEXT, author TEXT, title TEXT, body TEXT, state TEXT, stamp INTEGER);
        CREATE TABLE IF NOT EXISTS drafts(ref TEXT PRIMARY KEY, data TEXT, stamp INTEGER);
        CREATE TABLE IF NOT EXISTS settings(k TEXT PRIMARY KEY,v TEXT);
        CREATE TABLE IF NOT EXISTS searches(id TEXT PRIMARY KEY, stamp INTEGER, result TEXT);
        ''')
    def one(self,sql,*params):return self.db.execute(sql,params).fetchone()
    def save(self,sql,*params):return self.db.execute(sql,params)
    def seed(self):
        # Historical installations already own their catalogue. Never import
        # developer account fixtures into a fresh installation.
        self.save("insert or ignore into settings values('seeded','yes')")
    def record(self,nid):
        row=self.one("select * from notes where id=?",nid)
        if not row:raise ValueError('未找到该笔记，请重新搜索。')
        return row
    def cache(self,nid,token,card=None):
        if not valid(nid) or not token or len(token)>1024:raise ValueError('笔记链接缺少有效来源，请从搜索结果中打开。')
        self.save("""insert into notes values(?,?,'','','','',NULL,?,0,'','',0,?)
          on conflict(id) do update set token=excluded.token, card=case when excluded.card!='{}' then excluded.card else notes.card end""",
          nid,token,dump(card or {}),now())
    def details(self,nid,raw):
        n=raw.get('note') or {}
        if n.get('noteId')!=nid:raise ValueError('笔记返回内容与所选目标不一致。')
        self.save('update notes set detail=?, refreshed=? where id=?',dump(raw),now(),nid)
        self.detail_version+=1
        self.live_details[nid]=(self.detail_version,time.monotonic())
        return self.note(nid,True)
    def current_detail(self,nid,since=0):
        version,instant=self.live_details.get(nid,(0,0))
        return version>since and time.monotonic()-instant<90
    def cache_feeds(self,feeds):
        """Return unique note IDs in source order. Never accept a suggested search as a post."""
        ids=[]
        for row in feeds:
            if not isinstance(row,dict) or row.get('modelType')!='note':continue
            nid,token,card=row.get('id'),row.get('xsecToken'),row.get('noteCard')
            if not valid(nid) or nid in ids or not isinstance(card,dict):continue
            if not isinstance(token,str) or not token or len(token)>1024:continue
            self.cache(nid,token,card)
            self.live_details.pop(nid,None)
            ids.append(nid)
        return ids
    def note(self,nid,full=False,*,card_only=False):
        r=self.record(nid)
        detail={} if card_only else json.loads(r['detail'] or '{}')
        card=json.loads(r['card'])
        n=detail.get('note') or card
        desc=visible_text(n.get('desc'))
        title=n.get('title') or n.get('displayTitle') or r['title'] or desc.split('#')[0][:58] or '查看笔记'
        images=[avatar(img.get('urlDefault') or img.get('urlPre')) for img in n.get('imageList') or []]
        cover=card.get('cover') or next(iter(n.get('imageList') or []),{})
        thumb=avatar(cover.get('urlDefault') or cover.get('urlPre'))
        stats=n.get('interactInfo') or {}
        item={'id':nid,'title':title,'author':person(n.get('user') or {}),'desc':desc if full else desc[:80],
            'time':n.get('time') or 0,'refreshed':0 if card_only else r['refreshed'],'likes':stats.get('likedCount'),
            'count':stats.get('commentCount'),'summary':r['extra'],
            'width':cover.get('width'),'height':cover.get('height'),'kind':n.get('type') or card.get('type') or '',
            'collects':stats.get('collectedCount'),'preview':avatar(cover.get('urlPre')),
            'thumb':thumb or next((x for x in images if x),''),'hasDetail':bool(detail)}
        if full:
            comments=detail.get('comments') or {}
            item.update({'photos':[x for x in images if x],'video':video_source(n),'comments':comments_for(comments),'more':bool(comments.get('hasMore')),
                'opener':r['opener'],'link':'https://www.xiaohongshu.com/explore/'+nid+'?'+urlencode({'xsec_token':r['token'],'xsec_source':'pc_search'})})
        return item
    def live_note(self,nid,full=False,pages=None):
        """A fresh card must take precedence over an unrelated old reader snapshot."""
        if self.current_detail(nid):return self.note(nid,full)
        item=self.note(nid,full,card_only=True)
        page=pages.current(nid) if pages else None
        if page:
            item.update(title=page.title or item['title'],desc=page.body if full else page.body[:80],
                        publicDate=page.display_date,publicBody=True,refreshed=page.read_at)
            if page.images:item['thumb']=page.images[0]
            if full:item['photos']=list(page.images)
        return item
    def target(self,ref):
        """Resolve all actionable IDs from server-held data. Never accept an arbitrary recipient."""
        if ref.startswith('mobile/'):
            row=self.one('select data from drafts where ref=?','dm/'+ref)
            if not row:raise ValueError('未找到这份手机私信草稿。')
            d=json.loads(row[0])
            return dict(mode='dm',author=d['author'],title=d['title'],description='',quote='',params={})
        parts=ref.split('/')
        if len(parts) not in (1,2) or not valid(parts[0]):raise ValueError('请选择具体笔记或评论。')
        nid=parts[0]
        n=self.note(nid,True)
        if not n['hasDetail']:raise ValueError('请先打开完整笔记。')
        data=dict(mode='comment',author=n['author'],title=n['title'],description=n['desc'],quote='',
                  params={'feed_id':nid,'xsec_token':self.record(nid)['token']})
        if len(parts)==2:
            c=next((x for x in n['comments'] if x['id']==parts[1]),None)
            if not c:raise ValueError('所选评论已不在当前列表，请重新选择。')
            data.update(mode='reply',author=c['user'],quote=c['text'])
            data['params']['comment_id']=c['id']
        return data
