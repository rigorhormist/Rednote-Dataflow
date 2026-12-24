"""Plain, source-bound descriptions. The Mac resolves places and draws the layers."""
from typing import Literal
import re
import unicodedata

from pydantic import BaseModel, ConfigDict, Field, StrictInt


def ui_text(value, limit, *, required=False):
    # Model output is plain text. Authored note text is not rewritten.
    result = ' '.join(re.sub(r'[·•・|｜]+', ' ', value).split())
    if (required and not result) or len(result)>limit or re.search(
            r'https?://|xsec_token|[\x00-\x08\x0b-\x1f\u202a-\u202e\u2066-\u2069]', result,re.I):
        raise ValueError('请用简短文字，不要包含链接。')
    return result


class PresentationInput(BaseModel):
    model_config = ConfigDict(extra='forbid', str_strip_whitespace=True)


class Finding(PresentationInput):
    label: str = Field(min_length=1, max_length=26)
    text: str = Field(max_length=110)
    sources: list[StrictInt] = Field(min_length=1, max_length=24)
    value: str = Field(default='',max_length=24,description='plan 的时段，或 facts 的关键值。其余可省略。')


class Comparison(PresentationInput):
    source: StrictInt
    label: str = Field(min_length=1, max_length=26)
    cells: list[str] = Field(min_length=1, max_length=4)


class Option(PresentationInput):
    label: str = Field(min_length=1,max_length=26)
    cells: list[str] = Field(min_length=1,max_length=4)
    sources: list[StrictInt] = Field(min_length=1,max_length=8)


class PlaceTip(PresentationInput):
    text: str = Field(min_length=1,max_length=86,description='一条具体建议，如入口、看点、休息或分歧')
    sources: list[StrictInt] = Field(min_length=1,max_length=24,description='提到此处并支持这条建议的已读笔记')


class DetailStop(PresentationInput):
    label: str = Field(min_length=2,max_length=24,description='可勾选的小地点，如入口、院落或展厅，直接引用原文的名称')
    sources: list[StrictInt] = Field(min_length=1,max_length=12)
    minutes: StrictInt = Field(default=15,ge=5,le=120)


class Place(PresentationInput):
    label: str = Field(min_length=2,max_length=42,description='原帖中出现的公开地点名，尽量用全称')
    locality: str = Field(min_length=2,max_length=30,description='原帖或提问明确给出的城市、区县')
    text: str = Field(default='',max_length=90,description='为什么值得去或怎么选择')
    sources: list[StrictInt] = Field(min_length=1,max_length=24,description='明确提到该地点的笔记编号')
    tips: list[PlaceTip] = Field(default_factory=list,max_length=12,description='逐条写攻略，合并相同建议的来源')
    details: list[DetailStop] = Field(default_factory=list,max_length=32,description='该地点所有可单独勾选的细分地点，有原文依据才填')


Clock = Field(default=None,pattern=r'^(?:[01]\d|2[0-3]):[0-5]\d$')


class Visit(PresentationInput):
    stay: StrictInt = Field(ge=0,le=360,description='建议停留分钟，不含交通和独立用餐，纯换乘可填 0')
    at: str | None = Clock
    beforeSunset: StrictInt | None = Field(default=None,ge=0,le=180,description='需要赶日落时，提前到达的分钟数')
    via: Literal['auto','walk','drive'] | None = Field(default=None,description='离开本站去下一站的方式')
    meal: bool = Field(default=False,strict=True,description='停留已含用餐时填 true')


class Route(PresentationInput):
    label: str = Field(min_length=1,max_length=22)
    stops: list[StrictInt] = Field(min_length=2,max_length=16,description='按顺序填写 places 的序号，从 1 开始')
    mode: Literal['walk','drive','auto','sequence'] = 'auto'
    start: str | None = Clock
    finish: str | None = Clock
    visits: list[Visit] = Field(default_factory=list,max_length=16,description='与 stops 等长，依次给出每站停留、限制和下一段交通')
    flexible: bool = Field(default=False,strict=True,description='只有中间地点可自由换序时才开启')


class Area(PresentationInput):
    label: str = Field(min_length=1,max_length=22)
    stops: list[StrictInt] = Field(min_length=1,max_length=12,description='圆心或沿边界依次列出的至少三个地点序号，从 1 开始')
    radius_m: StrictInt | None = Field(default=None,ge=50,le=100000,description='圆的参考半径，单位米。多边形留空')


KindOfSection = Literal['overview','groups','timeline','plan','facts','checklist','cautions']
SECTIONS = ('overview','groups','timeline','plan','facts','checklist','cautions','comparison','options')
RICH = ('overview','plan','facts','checklist','cautions','comparison','options')


def _normal(text):
    return ''.join(c for c in unicodedata.normalize('NFKC',text).casefold() if c.isalnum())


def _geo_text(text):
    # These two short fields are the only strings sent to a map provider.
    value=ui_text(text,42,required=True)
    if (len(_normal(value))<2 or not any(ch.isalpha() for ch in value)
            or not re.fullmatch(r"[\w \-'.()（）&]+",value)
            or re.search(r'\d{7}|[a-z]\.[a-z]{2,}|家庭住址|私人住宅|我家|我住|住址|宿舍|门牌|手机|微信|\d+室',value,re.I)):
        raise ValueError('地图只接受公开地名和城市，不要填写个人地址、联系方式或坐标。')
    return value


def _region(text):
    return re.sub('[省市区县]','',_normal(text))


def map_window(title,summary,places,routes,areas,evidence,query):
    """Resolve references here, not coordinates. Arbitrary GeoJSON/URLs are never accepted."""
    if not 1<=len(places)<=32 or len(routes)>4 or len(areas)>4:
        raise ValueError('一张地图可放一至三十二个地点、最多四条路线、四个范围。')
    window={'kind':'map','title':ui_text(title,22,required=True),'summary':ui_text(summary,180),
            'rows':[], 'routes':[], 'areas':[], 'followups':[]}
    seen=set()
    for i,place in enumerate(places,1):
        label=_geo_text(place.label)
        locality=_geo_text(place.locality)
        key=(_normal(label),_normal(locality))
        if key in seen:
            raise ValueError(f'第 {i} 个地点重复，请合并来源。')
        seen.add(key)
        texts=[query]
        refs=[]
        for number in dict.fromkeys(place.sources):
            nid,title,body=evidence(number)
            if not any(_normal(label) in _normal(part) for part in (title,body)):
                raise ValueError(f'第 {i} 个地点需用笔记 {number} 里出现的地名。请改用原文或移除该引用。')
            texts.extend([title,body])
            refs.append(nid)
        region=_region(locality)
        if len(region)<2 or not any(region in _region(text) for text in texts):
            raise ValueError(f'第 {i} 个地点的城市或区县需见于问题或引用，尽量用原文里的简称。')
        row={'label':label,'locality':locality,'text':ui_text(place.text,90),'sources':refs}
        tips={}
        for tip in place.tips:
            text=ui_text(tip.text,86,required=True)
            entry=tips.setdefault(_normal(text),{'text':text,'sources':[]})
            for number in dict.fromkeys(tip.sources):
                nid,title,body=evidence(number)
                if not body or not any(_normal(label) in _normal(part) for part in (title,body)):
                    raise ValueError(f'第 {i} 个地点的建议只能引用提到该地点的已读笔记，核对笔记 {number}。')
                if nid not in entry['sources']:entry['sources'].append(nid)
                if nid not in refs:refs.append(nid)
        if tips:row['tips']=sorted(tips.values(),key=lambda tip:-len(tip['sources']))
        details={}
        for detail in place.details:
            name=_geo_text(detail.label)
            if _normal(name)==_normal(label):continue
            entry=details.setdefault(_normal(name),{'label':name,'minutes':detail.minutes,'sources':[]})
            for number in dict.fromkeys(detail.sources):
                nid,title,body=evidence(number)
                if not body or _normal(name) not in _normal(body) or not any(
                        _normal(label) in _normal(part) for part in (title,body)):
                    raise ValueError(f'第 {i} 个地点的细分地点要有同一篇已读正文支持，请核对笔记 {number}。')
                if nid not in entry['sources']:entry['sources'].append(nid)
                if nid not in refs:refs.append(nid)
        if details:row['details']=sorted(details.values(),key=lambda item:-len(item['sources']))
        window['rows'].append(row)

    def layer(entry):
        if not all(1<=index<=len(places) for index in entry.stops):
            raise ValueError('路线和范围使用 places 的序号，从 1 开始。')
        return {'label':ui_text(entry.label,22,required=True),'stops':entry.stops}

    labels=set()
    for path in routes:
        line=layer(path)
        name=_normal(line['label'])
        if not name or name in labels:raise ValueError('每条行程请用不同的名称。')
        labels.add(name)
        if any(a==b for a,b in zip(path.stops,path.stops[1:])):
            raise ValueError('相邻两站不能相同。')
        if path.visits and len(path.visits)!=len(path.stops):
            raise ValueError('每条行程的 visits 要按停靠顺序与 stops 一一对应。')
        if any(v.at and v.beforeSunset is not None for v in path.visits):
            raise ValueError('同一站只设一个到达约束。')
        times=[t for t in (path.start,*(v.at for v in path.visits),path.finish) if t]
        if times!=sorted(times) or (path.start and path.start==path.finish):
            raise ValueError('请按同一天的先后顺序填写出发、预约和最晚结束时间。')
        if path.start:line['start']=path.start
        if path.finish:line['finish']=path.finish
        if path.visits:line['visits']=[v.model_dump(exclude_none=True) for v in path.visits]
        if path.flexible and len(set(path.stops[:-1]))==len(path.stops)-1 and not any(
                v.at or v.beforeSunset is not None or v.meal or v.via for v in path.visits):
            line['flexible']=True
        window['routes'].append(dict(line,mode=path.mode))
    if sum(len(path.stops)-1 for path in routes)>36:
        raise ValueError('请保留主要站点，合计最多三十六段。')
    for area in areas:
        shape=layer(area)
        if area.radius_m is not None:
            if len(area.stops)!=1:
                raise ValueError('圆形范围要有一个圆心。')
            shape['radius']=area.radius_m
        else:
            indices=area.stops[:-1] if len(area.stops)>1 and area.stops[0]==area.stops[-1] else area.stops
            if len(set(indices))<3 or len(set(indices))!=len(indices):
                raise ValueError('多边形请按边界顺序给出三个以上不同地点。')
            shape['stops']=indices
        window['areas'].append(shape)
    return window
