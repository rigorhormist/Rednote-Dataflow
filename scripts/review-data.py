"""Run the native review on a disposable snapshot, never the active account or workspace."""
import contextlib
import http.client
import json
import os
from pathlib import Path
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parent.parent
sys.path.insert(0,str(root))
from model import PRIVATE

with tempfile.TemporaryDirectory() as home:
    with socket.socket() as sock:
        sock.bind(('127.0.0.1',0))
        port=sock.getsockname()[1]
    snapshot=Path(home)/'dataflow.sqlite'
    with contextlib.closing(sqlite3.connect((PRIVATE/'dataflow.sqlite').as_uri()+'?mode=ro',uri=True)) as source, \
         contextlib.closing(sqlite3.connect(snapshot)) as target:
        source.backup(target)
        analysis=os.getenv('DATAFLOW_REVIEW_ANALYSIS')
        reading=os.getenv('DATAFLOW_REVIEW_READING')
        if analysis:
            snapshot=json.loads(Path(analysis).read_text())
            record=target.execute('select id,result from searches where id=?',(snapshot['basedOn'],)).fetchone()
            if record:
                result=json.loads(record[1])
                result.update(windows=snapshot['windows'],reviewed=snapshot['reviewed'])
                if 'reading' in snapshot:result['reading']=snapshot['reading']
                assert all(set(r['sources'])<=set(result['ids']) for w in result['windows'] for r in w['rows'])
                target.execute('update searches set result=? where id=?',(json.dumps(result,ensure_ascii=False),record[0]))
                record=(record[0],)
        elif os.getenv('DATAFLOW_REVIEW_CONTENT')=='1' and not os.getenv('DATAFLOW_REVIEW_QUERY'):
            record=target.execute("""select id from searches where exists(
                select 1 from json_each(result,'$.windows') where json_array_length(value,'$.routes')>=2)
                and exists(select 1 from json_each(result,'$.windows') where json_extract(value,'$.kind')='options')
                order by rowid desc limit 1""").fetchone()
        elif reading and not os.getenv('DATAFLOW_REVIEW_QUERY'):
            record=target.execute("""select id from searches where json_extract(result,'$.request.query') like '%东海%'
                       and result like '%普通日怎么分配时间%' order by rowid desc limit 1""").fetchone()
            if not record:
                record=target.execute("""select id from searches where json_extract(result,'$.request.query') like '%东海%'
                                         order by rowid desc limit 1""").fetchone()
        else:
            record=target.execute("""select id from searches where json_extract(result,'$.request.query')=?
                         order by rowid desc limit 1""", (os.getenv('DATAFLOW_REVIEW_QUERY',
                         '找上海适合独自散步的街区，避开热门景点。整理三条路线，附原帖。'),)).fetchone()
        if not record:
            sys.exit("未找到视觉测试用的搜索。可用 DATAFLOW_REVIEW_QUERY 指定已保存的搜索内容。")
        target.execute("insert or replace into settings values('current_search',?)",record)
        target.commit()
    if os.getenv("DATAFLOW_TEST_OPEN")=="1" and (PRIVATE/"backend-path").is_file():
        (Path(home)/'xhs-mode').write_text('external')
        (Path(home)/'backend-path').write_text((PRIVATE/'backend-path').read_text())
    service=subprocess.Popen([sys.executable,'-B','server.py'],cwd=root,
            env=dict(os.environ,DATAFLOW_PORT=str(port),DATAFLOW_PRIVATE=home))
    try:
        for i in range(120):
            try:
                client=http.client.HTTPConnection("127.0.0.1",port,timeout=1)
                client.request('GET','/health')
                if client.getresponse().status==200:
                    break
            except OSError:
                time.sleep(.1)
            finally:
                client.close()
        else:
            sys.exit('测试服务未能启动。')
        subprocess.run([root/'.build/Review/DataFlow.app/Contents/MacOS/DataFlow',
                    '-ApplePersistenceIgnoreState','YES'],env=dict(os.environ,DATAFLOW_REVIEW_PORT=str(port)),
                    timeout=300 if analysis or reading else 55,check=True)
    finally:
        service.terminate()
        service.wait(timeout=8)
