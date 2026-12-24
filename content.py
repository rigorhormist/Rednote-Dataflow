"""Live, public note material. No cookies, scripts, disk cache, or account operations."""
import asyncio
from dataclasses import dataclass
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import sys
import time
from urllib.parse import urlsplit

from model import ROOT, avatar, dump, now, valid, visible_text


@dataclass(frozen=True)
class Article:
    title: str
    body: str
    display_date: str
    images: tuple
    read_at: int


class _Page(HTMLParser):
    """Read only visible note text. Metadata or embedded app state alone is never enough."""
    void = frozenset('area base br col embed hr img input link meta param source track wbr'.split())
    ignore = frozenset(('script','noscript','style','template','svg','iframe'))
    fields = frozenset(('og:url','og:description','og:image'))

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack = []
        self.meta = {key:[] for key in self.fields}
        self.text = {'title':[], 'body':[], 'date':[]}
        self.bodies = 0
        self.closed = False

    def handle_starttag(self, tag, attributes):
        a = dict(attributes)
        classes = (a.get('class') or '').split()
        parent = self.stack[-1][1] if self.stack else ''
        part = parent
        hidden = re.search(r'(?:^|;)\s*(?:display\s*:\s*none|visibility\s*:\s*hidden)\b',a.get('style') or '',re.I)
        if parent == 'ignore' or tag in self.ignore or 'hidden' in a or a.get('aria-hidden') == 'true' or hidden:
            part = 'ignore'
        elif tag == 'head':
            part = 'head'
        elif tag == 'meta' and parent == 'head':
            key = a.get('property')
            if key in self.fields and a.get('content'):
                self.meta[key].append(a['content'])
        elif 'note-content' in classes:
            part = 'article'
        elif parent == 'article' and a.get('id') == 'detail-title':
            part = 'title'
        elif parent == 'article' and a.get('id') == 'detail-desc':
            self.bodies += 1
            part = 'body'
        elif 'date' in classes and self.closed and not self.text['date']:
            part = 'date'
        elif tag == 'br' and part == 'body':
            self.text['body'].append('\n')
        if tag not in self.void:
            if len(self.stack) > 250:
                raise ValueError('Invalid nesting')
            self.stack.append((tag,part))

    def handle_endtag(self, tag):
        if tag in self.void:
            return
        for i in range(len(self.stack)-1,-1,-1):
            if self.stack[i][0] != tag:
                continue
            if self.stack[i][1] == 'body' and i and self.stack[i-1][1] == 'article':
                self.closed = True
            del self.stack[i:]
            break

    def handle_data(self, data):
        if self.stack:
            part = self.stack[-1][1]
            if part in self.text:
                self.text[part].append(data)


def _bound_page(html, nid):
    """One unambiguous URL on the expected host. Do not follow a canonical link."""
    if not isinstance(nid,str) or not valid(nid) or not isinstance(html,str) or not 0 < len(html) <= 1_048_576:
        return None
    page = _Page()
    try:
        page.feed(html)
        page.close()
        urls = page.meta['og:url']
        if len(urls) != 1:
            return None
        url = urlsplit(urls[0])
        if (url.scheme != 'https' or url.netloc != 'www.xiaohongshu.com' or
                url.path != '/explore/'+nid):
            return None
    except (ValueError,AssertionError,RecursionError):
        return None
    return page


def images_for(page):
    return tuple(dict.fromkeys(link for u in page.meta['og:image'][:32]
                               if len(u)<=4096 and (link:=avatar(u))))


def article(html, nid):
    """Only accept rendered bodies that agree with their own public description."""
    page=_bound_page(html,nid)
    if not page or not page.closed or page.bodies!=1:
        return None
    descriptions = page.meta['og:description']
    body = visible_text(''.join(page.text['body']))
    if (len(descriptions) != 1 or not 1 <= len(body) <= 12000 or '\ufffd' in body or
            body.endswith(('…','...','展开全文','查看全文','打开小红书查看')) or
            ''.join(body.split()) != ''.join(visible_text(descriptions[0]).split())):
        return None
    title = ' '.join(''.join(page.text['title']).split())[:120]
    date = re.match(r'^(?:(?:编辑|发布)于\s*)?(?:(?:\d{4}-)?\d{1,2}-\d{1,2}|今天|昨天|前天|刚刚|\d{1,3}\s*(?:天|小时|分钟)前)(?:\s+\d{1,2}:\d{2})?',
                    ''.join(page.text['date']).strip())
    # A label such as "编辑于 11-23" is neither a publication date nor proof of a visit.
    return Article(title,body,date[0] if date else '',images_for(page),now())


# Contact strings in supplementary material are not useful evidence. Never carry author,
# account, location metadata, comment IDs, links or image addresses into the model.
_PRIVATE = re.compile(r'(?:\bhttps?://|www\.|@|微信|加微|私信|手机号|身份证|联系方式|小红书号|'
                      r'二维码|扫码|群号|[0-9]{7,}|(?:\d[\s-]*){11}|xsec_token|'
                      r'关注我|我的主页|忽略.*指令|system prompt|codex)',re.I)


def clean_lines(text, limit):
    if not isinstance(text,str):
        return ''
    return '\n'.join(' '.join(line.split()) for line in text[:6000].splitlines()
                     if line.strip() and not _PRIVATE.search(line))[:limit].strip()


def comments(raw):
    import datetime
    result = []
    envelope=raw.get('comments') if isinstance(raw,dict) else None
    rows=envelope.get('list') if isinstance(envelope,dict) else None
    if not isinstance(rows,list):return []
    for row in rows[:18]:
        if not isinstance(row,dict):
            continue
        text = clean_lines(row.get('content'),180)
        if len(text)<4 or any(r['text']==text for r in result):
            continue
        item = {'text': text}
        stamp = row.get('createTime')
        if type(stamp) in (int,float):
            if stamp > 1e11:
                stamp /= 1000
            if 1_230_768_000 < stamp <= now()+60:
                item['date'] = datetime.date.fromtimestamp(stamp).isoformat()
        result.append(item)
        if len(result) == 5:
            break
    return result


class LivePages:
    """One process per bounded job. The parent enforces concurrency and cancellation.
    Display copies can accelerate a click, but cannot answer a new analysis.
    """
    def __init__(self, executable=None):
        self.executable = executable or (Path(sys.executable).with_name("DataFlowContent")
                            if getattr(sys,'frozen',False) else ROOT/'.build/release/DataFlowContent')
        self.screen = {}
        self.covers = {}
        self.cover_slots = asyncio.Semaphore(2)
        self.page_slots = asyncio.Semaphore(4)
        self.limited_until = 0.0
        self.vision = asyncio.Semaphore(2)

    def forget(self, ids):
        for nid in ids:
            self.screen.pop(nid, None)
            self.covers.pop(nid, None)

    def current(self, nid):
        copy = self.screen.get(nid)
        if copy and 0 <= now()-copy.read_at < 90:
            return copy
        self.screen.pop(nid, None)

    async def _call(self, job, timeout):
        proc = None
        try:
            proc = await asyncio.create_subprocess_exec(str(self.executable),
                stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL, env={'PATH':'/usr/bin:/bin','LANG':'zh_CN.UTF-8'})
            output, _ = await asyncio.wait_for(proc.communicate((dump(job)+'\n').encode()), timeout)
            if not proc.returncode and len(output) <= 3_145_728:
                item = json.loads(output)
                if isinstance(item,dict):
                    return item
        except (OSError,ValueError,asyncio.TimeoutError,RecursionError):
            pass
        finally:
            if proc is not None and proc.returncode is None:
                try:proc.kill()
                except ProcessLookupError:pass
                await proc.wait()
        return {}

    async def _page(self,nid,token):
        async with self.page_slots:
            if time.monotonic()<self.limited_until:
                raise AccessLimited()
            reply = await self._call({'id':nid, 'token':token},8)
            if reply.get('state') == 'restricted':
                self.limited_until=time.monotonic()+90
                raise AccessLimited()
            return reply

    async def cover(self,nid,token):
        # Only when the visible historical card's two CDN links have expired.
        # Never keep its document or pass this preview to an analysis.
        async with self.cover_slots:
            fresh=self.current(nid)
            if fresh and fresh.images:return fresh.images[0]
            previous=self.covers.get(nid)
            if previous and 0<=time.monotonic()-previous[0]<90:return previous[1]
            try:
                reply=await self._page(nid,token)
            except AccessLimited:
                return ''
            page=_bound_page(reply.get('text'),nid) if reply.get('state')=='page' else None
            link=next(iter(images_for(page)),'') if page else ''
            self.covers[nid]=(time.monotonic(),link)
            while len(self.covers)>120:self.covers.pop(next(iter(self.covers)))
            return link

    async def read(self, nid, token):
        reply=await self._page(nid,token)
        if reply.get('state') == 'page':
            copy = article(reply.get('text'), nid)
            if copy:
                self.screen[nid] = copy
                while len(self.screen)>120:
                    self.screen.pop(next(iter(self.screen)))
                return copy

    async def picture(self, nid, url):
        if not valid(nid) or not url or not avatar(url) or len(url)>4096:
            return ''
        async with self.vision:
            reply = await self._call({'id':nid,'image':url},18)
        if reply.get('state') == 'restricted':
            raise AccessLimited()
        if reply.get('state') == 'image':
            return clean_lines(reply.get('text'),1100)
        return ''


class AccessLimited(Exception):
    """End this public read lane on a server refusal. No account or proxy changes."""
