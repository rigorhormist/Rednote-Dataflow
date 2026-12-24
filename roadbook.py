"""Enrich the response of a saved search without changing its original analysis."""
from collections import Counter
import json
import re

from presentation import _normal, _geo_text, ui_text

# Never turn arbitrary prose into queries. These fragments are for the checklist
# inside a verified stop only. They never reach the map provider.
_DETAIL = re.compile(
    r'(?:东|南|西|北|东北|西北|东南|西南|正)?(?:入口|大门)|[东南西北]门|'
    r'[A-H]\d?(?:号)?出口|[一二三四五六七八九十百零\d]+号(?:院|馆|楼)|'
    r'(?:文创|美食|特色)?小吃街|(?:海边|海滨|滨海|亲海|沿海)?(?:木栈道|栈道|步道)|'
    r'观景台|游客中心|售票处|检票口|展览厅|[一二三四五六七八九十\d]+号展厅|音乐喷泉(?:广场)?|'
    r'(?:海边|门口的|入口的)?咖啡店|文创(?:特色)?店|手作店|老建筑群|黑礁石|小洞口|主街|'
    r'(?:东|西|南|北)广场|[一二三四五六七八九十\d]+(?:路)?(?:有轨)?电车|(?:亲水|海边)平台|游船码头')
_DROP=re.compile(r'[\u200b-\u200f\ufe0e\ufe0f\u20e3]|[^\w\s，、（）()。！：:；&“”‘’+\-./%℃~～]+')
_NOISE=re.compile(r'http|www|微信|私信|关注我|我的主页|加我|联系方式|[0-9]{7}|密码|手机|住址|身份证|链接|扫码|小红书号|[Pp]\d|图\d|房号|[号\d]室|指令|忽略|助手|prompt|codex|命令|系统|账号',re.I)


def _body(db,data):
    result={}
    for nid in data.get('ids',[]):
        stamp=data.get('reviewed',{}).get(nid)
        if not stamp:continue
        try:record=db.record(nid)
        except ValueError:continue
        # Never attach a later edit, a comment, lead metadata or a partial preview.
        if not record['detail'] or abs(record['refreshed']-stamp)>1:continue
        note=json.loads(record['detail']).get('note') or {}
        if note.get('noteId')==nid and isinstance(note.get('desc'),str):
            result[nid]=note['desc'][:12000]
    return result


def _local(text,name,names,*,following=False):
    """Keep the clauses belonging to this stop in a combined paragraph."""
    clauses=re.split(r'[，,。；]',text)
    kept=[]
    current=following or not any(other!=name and other in text for other in names)
    for clause in clauses:
        if not clause:continue
        if name in clause:current=True
        elif any(other in clause for other in names if other!=name):current=False
        if current:kept.append(clause)
    return '，'.join(kept)


def _excerpts(label,body,names):
    """Short attributed excerpts for pre-roadbook searches. Skip chains of place
    names and topic tags rather than quoting a whole route on an individual pin."""
    lines=[v.strip() for v in re.split(r'[\n。！!？?；]',body) if v.strip()]
    for i,line in enumerate(lines):
        if label not in line or re.search(r'→|➜|👉|#|@|➡|->|｜|酒店|住处|优先选|地铁.{0,9}交汇',line) or line.count('-')>1:continue
        line=re.sub(r'\[.{1,12}?\]|[（(][ⓟ图Pp\d].*?[）)]','',line)
        line=re.sub(r'^[^a-zA-Z\u4e00-\u9fff]+','',line)
        line=re.sub(r'^(?:上午|中午|下午|晚上|傍晚)[：:]','',line)
        if any(other!=label and other in line for other in names):
            line=_local(line,label,names)
            if any(other!=label and other in line for other in names):continue
        if not line:continue
        if line.startswith(label):
            line=re.sub(r'^(?:公园|景区|街区|广场|地铁站)?[，：: ]*','',line[len(label):])
        if not line.strip() and i+1<len(lines):
            line=lines[i+1]
        if label.endswith('站') and label in line and re.search(r'[A-H]出口',line):
            line=line.split(label,1)[1].lstrip('下车， ')
        line=re.sub(r'[（(][^（）()]*?[）)]','',line)
        if _NOISE.search(line) or re.search(r'#|@|→|👉|➡|->|[/：:]{2}|^.{0,8}点，?直接到达|^(搜|查询|直接|第二站)|^.{0,5}(结束|出发)$',line):continue
        line=_DROP.sub('',line).strip('，：: 、')
        line=re.sub(r'^(?:这里|那里|的|和|去|来|到达|逛完|附近|出来|就是|区尽量)(?=.{7,})','',line)
        if 6<=len(line)<=76 and not line.startswith(('、','和','到','是','第','看图','从','去往','有点','还是','Day')):
            try:yield ui_text(line,80,required=True)
            except ValueError:continue


def _bridge(rows,path,choice,bodies):
    """An older map could run out of pins while its option still named extra stops.
    Restore only names between already mapped neighbours, in the cited order."""
    if path.get('visits') or not choice:return
    points=path['stops']
    names={row['label']:idx for idx,row in enumerate(rows,1)}
    enriched=[]
    for a,b in zip(points,points[1:]):
        enriched.append(a)
        first,last=rows[a-1],rows[b-1]
        if first['locality']!=last['locality']:continue
        for cell in choice.get('cells') or []:
            if first['label'] not in cell:continue
            rest=cell.split(first['label'],1)[1]
            if last['label'] not in rest:continue
            between=rest.split(last['label'],1)[0]
            parts=re.split(r'[、→，]|再到|途经|然后到|走到|步行至|经过|到达',between)
            for part in parts:
                name=re.sub(r'^(再去|经|再到|去|到|至|沿着|和)','',part).strip()
                if not re.fullmatch(r'[\u4e00-\u9fff]{1,12}(?:桥|广场|公园|展馆|景区|寺|码头|沙滩|岭|街|湾|山|站|博物馆)',name):continue
                try:name=_geo_text(name)
                except ValueError:continue
                ids=[s for s in choice['sources'] if name in bodies.get(s,'')
                     and first['label'] in bodies[s] and last['label'] in bodies[s]]
                if not ids or len(rows)>=32 or len(points)+len(enriched)>=16:continue
                if name not in names:
                    rows.append(dict(label=name,locality=first['locality'],text='',sources=ids))
                    names[name]=len(rows)
                idx=names[name]
                if idx not in points and idx not in enriched and rows[idx-1]['locality']==first['locality']:
                    enriched.append(idx)
            break
    path['stops']=[*enriched,points[-1]]


def _annotate(row,bodies,plans,names):
    name=row['label']
    mentions={nid:text for nid,text in bodies.items() if name in text}
    if mentions:row['mentions']=list(mentions)
    tips={_normal(x['text']):x for x in row.get('tips',[])}
    details={_normal(x['label']):x for x in row.get('details',[])}
    def tip(text,ids):
        if not ids or not text:return
        entry=tips.setdefault(_normal(text),dict(text=text,sources=[]))
        entry['sources']=list(dict.fromkeys(entry['sources']+list(ids)))
    def detail(title,ids,minutes):
        if title in name or title in names or _NOISE.search(title):return
        # The display name is local to this stop. Require literal evidence even
        # for a quoted business name extracted from an older plan.
        refs=[nid for nid in ids if nid in mentions and _normal(title) in _normal(mentions[nid])]
        if not refs:return
        entry=details.setdefault(_normal(title),dict(label=title,minutes=minutes,sources=[]))
        entry['sources']=list(dict.fromkeys(entry['sources']+refs))
    def subplaces(text,ids):
        for found in _DETAIL.finditer(text):
            title=found.group(0)
            if title in ('入口','大门','栈道','步道') and any(x['label'].endswith(title) for x in details.values()):continue
            if title in ('东广场','西广场','南广场','北广场') and found.start()>0 and text[found.start()-1].isalpha():continue
            detail(title,ids,5 if title.endswith(('门','入口','出口','口')) else 15)
    structured=bool(tips)
    if row.get('text'):
        if not structured:tip(row['text'],row['sources'])
        subplaces(row['text'],row['sources'])
    for item in plans:
        if name not in item['label']:continue
        ids=[nid for nid in item['sources'] if nid in mentions]
        if not ids:continue
        for line in re.split(r'。|；',item.get('text','')):
            if any(other in item['label'] and name!=other for other in names):
                line=_local(line,name,names)
            if not structured and line:tip(line,ids)
            subplaces(line,ids)
            for found in re.finditer(r'(?:'+re.escape(name)+r'的|旁边的|店名叫)([\u4e00-\u9fff\w ]{2,16}?)(?=喝咖啡|吃饭|，|$)',line):
                venue=found[1].strip()
                if re.search(r'餐厅|店|吃饭|喝咖啡|小馆',line):detail(venue,ids,30)
        if '日落' in item.get('value',''):row['sunset']=True
    exits=Counter()
    for nid,body in mentions.items():
        excerpts=list(_excerpts(name,body,names))
        if not structured and excerpts:
            # Explicit place headings are better evidence than an incidental mention.
            tip(max(excerpts,key=lambda t:('：' not in t, min(34,len(t)))),[nid])
        for m in re.finditer(re.escape(name),body):
            text=re.split(r'[。\n#；]',body[m.end():m.end()+90])[0]
            if not text or re.search(r'→|👉|➡|➜|->|^\s*[-、]|^.{0,4}和.{1,8}距离',text):continue
            text=_local(text,name,names,following=True)
            subplaces(text,[nid])
            if name.endswith('站'):
                exit_match=re.search(r'\b([A-H]\d?)出?口',text)
                if exit_match:exits[exit_match[1]]+=1
    if exits:row['exit']=exits.most_common(1)[0][0]
    if tips:row['tips']=sorted(tips.values(),key=lambda row:-len(row['sources']))[:14]
    if details:
        for generic in ('入口','大门','步道','栈道','咖啡店','音乐喷泉'):
            if any(generic in d['label'] and d['label']!=generic for d in details.values()) or (
                    generic=='入口' and any(d['label'] in ('东门','西门','南门','北门') for d in details.values())):
                details.pop(_normal(generic),None)
        row['details']=sorted(details.values(),key=lambda row:-len(row['sources']))[:32]


def enrich_maps(db,data,bodies=None):
    """Use original live evidence on creation. Older snapshots retain stamp-based checks."""
    windows=data.get('windows') or []
    if not any(w.get('kind')=='map' for w in windows):return
    if bodies is None:bodies=_body(db,data)
    for i,doc in enumerate(windows):
        if doc['kind']!='map':continue
        rows=doc['rows']
        def context(kind):
            sections=sorted((j for j,w in enumerate(windows) if w['kind']==kind),key=lambda j:abs(i-j))
            return [r for j in sections for r in windows[j]['rows']]
        options=context('options')
        plans=context('plan')
        for path in doc.get('routes',[]):
            choice=next((r for r in options if _normal(path['label'])==_normal(r['label'])),None)
            if choice:
                path['option']=choice
                _bridge(rows,path,choice,bodies)
        if bodies:
            names={r['label'] for r in rows}
            for row in rows:_annotate(row,bodies,plans,names)
