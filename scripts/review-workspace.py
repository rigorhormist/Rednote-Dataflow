"""Capture only the debug review window with synthetic, in-memory workspace data.

Build with DATAFLOW_VISUAL_TEST=1 scripts/build-app.sh debug, then run this file.
Set DATAFLOW_REVIEW_RECORD=1 for an optional silent recording of page switches.
"""
import base64
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import plistlib
import struct
import subprocess
import tempfile
import threading
import time
import zlib

import qrcode

ROOT = Path(__file__).resolve().parents[1]
BUNDLE = ROOT / '.build/Review/DataFlow.app/Contents'
SCENES = ('start', 'accounts', 'accounts-saved', 'accounts-connected', 'accounts-compact', 'accounts-scan',
          'multiline', 'settings', 'more', 'workspace', 'layout', 'drafts', 'planning', 'standard', 'compact', 'wide', 'collapsed')


def sample_code():
    # Use only the existing QR dependency. No account, URL, or token is encoded.
    qr = qrcode.QRCode(border=3)
    qr.add_data("DataFlow preview only")
    matrix = qr.get_matrix()
    edge = len(matrix) * 6
    rows = b''.join((b'\0' + b''.join((b'\0' if dot else b'\xff') * 6 for dot in row)) * 6 for row in matrix)

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', edge, edge, 8, 0, 0, 0, 0))
           + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))
    return dict(logged=False, expires=180, image='data:image/png;base64,' + base64.b64encode(png).decode())


def fixture(now):
    # Two updates from the same author. Never count them as separate reviewers.
    entries = [
        ('青禾', '眼镜和头戴耳机，终于能和平共处了', '换了细镜腿后，戴两小时也没压痕。原来那副粗框半小时就夹得疼。'),
        ('林屿', '通勤三个月，开放式耳机还值得买吗？', '每天地铁 40 分钟，戴着眼镜很舒服。进隧道就很难听清播客。'),
        ('南风', '每天开会两小时，耳挂和镜腿打架了', '耳后空间小，开放式耳挂刚好压住镜腿，试了几天只能退掉。'),
        ('橘子汽水', '降噪够用，却撑不到下午', '戴粗框眼镜。头戴耳机隔音好，但午后开会时太阳穴会胀。'),
        ('青禾', '半年后再看那副软耳垫', '软垫舒服，但夏天闷热。最近每隔一小时会摘下来休息。'),
        ('白桃', '工位和地铁上，我会换着戴', '办公室喜欢开放式，能听到同事叫我。通勤用入耳式更清楚。'),
        ('橡木桌', '在图书馆试了三种音量', '开放式开到一半音量，邻座还能听见，安静的地方我换成入耳式。'),
        ('阿远', '换小一号耳塞后不再胀了', '小号硅胶套戴了一整段高铁，镜腿也没有额外压力。'),
        ('一只麦', '小耳道的长时间佩戴记录', '入耳式换了两种耳塞，超过一小时还是不舒服，最后选了头戴式。'),
        ('十二格', '骑车时试戴开放式耳机', '戴眼镜和头盔时有点挤，换了轻薄的耳挂后才好一些。'),
    ]
    stamp = int(now) - 420
    items = []
    for i, (author, title, body) in enumerate(entries, 1):
        items.append(dict(id=f'note-{i}', title=title, kind='normal', summary=body, desc=body,
                          author=dict(id='author-'+author, name=author, avatar=''),
                          thumb='', preview='', photos=[], comments=[], hasDetail=True,
                          likes=47*i+3, count=7*i, collects=21*i, refreshed=stamp,
                          time=stamp-86400*(190 if i == 1 else i*2)))
    def refs(*numbers):
        return [items[n-1]['id'] for n in numbers]

    title = '戴眼镜，哪种耳机更适合久戴？'
    windows = [
        dict(kind='overview', title=title, followups=[],
             summary='办公室先试开放式，地铁上优先试入耳式。戴眼镜时，要看镜腿与耳机在哪儿接触。',
             rows=[
                 dict(label='先看镜腿厚度', text='粗框在耳垫下容易受压。换细镜腿后，有人连续戴了两小时也没留下压痕。', sources=refs(1, 4)),
                 dict(label='耳挂也可能夹耳', text='开放式少了耳罩的压力，但耳后空间小时，耳挂会挤到镜腿。', sources=refs(2, 3, 10)),
                 dict(label='别忽略长期变化', text='同一位作者半年后补充，软耳垫夏天会闷。两篇记录只代表一个人的体验。', sources=refs(1, 5)),
             ]),
        dict(kind='comparison', title='三种佩戴方式', summary='', followups=[], columns=['适用场景', '试戴时留意'],
             rows=[
                 dict(label='开放式', cells=['办公室', '耳挂挤压和漏音'], sources=refs(3, 6, 7)),
                 dict(label='入耳式', cells=['地铁通勤', '耳塞大小和胀痛'], sources=refs(6, 8, 9)),
                 dict(label='头戴式', cells=['固定工位', '镜腿压痕和闷热'], sources=refs(1, 4, 5)),
             ]),
    ]
    query = '戴眼镜每天听两小时，选哪种耳机？看看长期体验和反例。'
    settings = dict(mode='codex', limit=10, readLimit=10, readImages=False, readComments=False)
    result = dict(id='headphones', title=title, stamp=stamp, request=dict(query=query, **settings),
                  total=32, items=items, windows=windows, reviewed={n['id']:stamp for n in items},
                  reading=dict(target=10, attempted=10, unavailable=0),
                  channels=dict(pages=6, details=4, pictures=0, comments=0),
                  calls=[dict(keyword=keyword, filters={}, count=16) for keyword in
                         ('眼镜 耳机 久戴', '耳机 压镜腿 长期体验')])
    recents = [dict(id=result['id'], title=title, query=query, analysis=True, stamp=stamp, count=len(items))]
    for i, topic in enumerate(['通勤背包的肩带会不会勒肩', '小户型扫地机的边角清洁', '京都雨天的室内去处',
                               '手冲咖啡磨豆机对比', '一人开发的记账工具', '周末骑行路线'], 1):
        recents.append(dict(id=f'past-{i}', title=topic, query=topic, analysis=True,
                            stamp=stamp-86400*(1, 2, 4, 7, 12, 20)[i-1], count=8+2*i))
    drafts = []
    for n, message in [(0, '想问一下，换细框之前和之后用的是同一副耳垫吗？'),
                       (1, '你在地铁上听播客时，车厢里和站台上的差别明显吗？'),
                       (7, '换小号耳塞之后，隔音效果有变化吗？')]:
        note = items[n]
        drafts.append(dict(key='comment/'+note['id'], ref=note['id'], mode='comment',
                           title=note['title'], author=note['author'], body=message,
                           quote='', incoming='', dm=False, stamp=stamp-3600*(n+1)))
    state = dict(localRuntime=1, settings=settings, result=result)
    return {'codexStatus':dict(available=True, logged=False, method='none', personal=False, embedded=True),
            'resume':state, 'recall':state, 'recents':dict(items=recents), 'drafts':dict(items=drafts),
            'cover':dict(url=''), 'history':dict(items=[]), 'status':dict(logged=False, name='', state='missing'),
            'loginCode':sample_code()}


class ReviewHandler(BaseHTTPRequestHandler):
    def do_POST(self):
        size = int(self.headers.get('Content-Length', 0))
        if not 0 < size < 4096 or self.headers.get('X-DataFlow') != '1':
            return self.send_error(400)
        data = json.loads(self.rfile.read(size))
        action = self.path.removeprefix('/api/')
        if action == 'loginCode':
            self.server.login_requests += 1
        response = self.server.responses.get(action)
        if action == 'recall' and data.get('id') == 'past-1':
            row = self.server.responses['recents']['items'][1]
            result = dict(response['result'], id=row['id'], title=row['title'], stamp=row['stamp'],
                          request=dict(response['result']['request'], query=row['query']),
                          items=[], windows=[], calls=[], reviewed={})
            response = dict(response, result=result)
        if response is None or (action == 'recall' and data.get('id') != response['result']['id']):
            return self.send_error(404)
        payload = json.dumps(response, ensure_ascii=False).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(payload)))
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        self.wfile.write(payload)


def main():
    plist = plistlib.loads((BUNDLE/'Info.plist').read_bytes())
    if plist['CFBundleIdentifier'] != 'studio.dataflow.review':
        raise SystemExit('请先构建独立的 Review 版本。')
    folder = Path(os.getenv('DATAFLOW_REVIEW_FOLDER', ROOT/'.build/workspace-review')).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    selected = os.getenv('DATAFLOW_RECAPTURE') or ','.join(SCENES)
    names = selected.split(',')
    if not set(names).issubset(SCENES):
        raise SystemExit('可选截图名称为 '+', '.join(SCENES))
    record = os.getenv('DATAFLOW_REVIEW_RECORD') == '1'
    with tempfile.TemporaryDirectory(prefix='df-review-') as home, ThreadingHTTPServer(('127.0.0.1', 0), ReviewHandler) as server:
        if server.server_port == 18082:
            raise SystemExit('隔离服务端口冲突。')
        server.responses = fixture(time.time())
        server.login_requests = 0
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            output = Path(home)/'captures'
            env = dict(HOME=home, CFFIXED_USER_HOME=home, TMPDIR=home, PATH='/usr/bin:/bin',
                       DATAFLOW_REVIEW_PORT=str(server.server_port), DATAFLOW_REVIEW_WORKSPACE='1',
                       DATAFLOW_REVIEW_FOLDER=str(output), DATAFLOW_REVIEW_RECORD=str(int(record)))
            if os.getenv('DATAFLOW_RECAPTURE'):
                env['DATAFLOW_RECAPTURE'] = selected
            subprocess.run([BUNDLE/'MacOS/DataFlow', '-ApplePersistenceIgnoreState', 'YES'],
                           cwd=home, env=env, check=True, timeout=75)
            if 'accounts-scan' in names and server.login_requests != 1:
                raise SystemExit('预览中扫码按钮应恰好申请一次模拟二维码。')
            files = [name+'.png' for name in names] + (['workspace.mp4'] if record else [])
            if not (output/'.complete').is_file() or not all((output/f).is_file() for f in files):
                raise SystemExit('独立预览未完成，请检查 Review 构建和截图权限。')
            for filename in files:
                (output/filename).replace(folder/filename)
            print(folder)
        finally:
            server.shutdown()


if __name__ == '__main__':
    main()
