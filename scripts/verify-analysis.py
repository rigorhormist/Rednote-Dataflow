"""Read-only analysis rehearsal on a temporary copy. Uses the local Codex CLI."""
import contextlib
import json
import os
from pathlib import Path
import runpy
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time

root=Path(__file__).resolve().parent.parent
sys.path.insert(0,str(root))
from model import PRIVATE
helpers=runpy.run_path(str(root/'scripts/check-service.py'))
call=helpers['call']


if __name__=='__main__':
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as home:
        with socket.socket() as sock:
            sock.bind(('127.0.0.1',0))
            port=sock.getsockname()[1]
        db=Path(home)/'dataflow.sqlite'
        with contextlib.closing(sqlite3.connect((PRIVATE/'dataflow.sqlite').as_uri()+'?mode=ro',uri=True)) as source, \
             contextlib.closing(sqlite3.connect(db)) as target:
            source.backup(target)
        if os.environ.get('DATAFLOW_REVIEW_FETCH')=='1':
            (Path(home)/'xhs-mode').write_text('external')
            (Path(home)/'backend-path').write_text((PRIVATE/'backend-path').read_text())
        command=[sys.executable,'-B','server.py']
        if os.environ.get('DATAFLOW_REVIEW_BUNDLE'):
            command=[str(root/'dist/DataFlow.app/Contents/Helpers/DataFlowService.app/Contents/MacOS/DataFlowService')]
        service=subprocess.Popen(command,cwd=root,env=dict(os.environ,DATAFLOW_PRIVATE=home,DATAFLOW_PORT=str(port)))
        try:
            for i in range(120):
                try:
                    if call(port,'/health')['service']=='dataflow':break
                except OSError:time.sleep(.1)
            else:raise RuntimeError('未能启动测试服务')
            original=call(port,'resume',{})['result']
            state=call(port,'analyze',{'id':original['id']})
            started=time.monotonic()
            last=''
            while 'running' in state:
                job=state['running']
                if time.monotonic()-started>1650:
                    call(port,'cancel',{'id':job['id']})
                    raise RuntimeError('分析超时')
                if last!=job['phase']:
                    print(job['phase'],flush=True)
                    last=job['phase']
                time.sleep(1)
                state=call(port,'progress',{'id':job['id']})
            if state.get('error'):raise RuntimeError(state['error'])
            result=state['result']
            assert result['basedOn']==original['id'] and result['id']!=original['id']
            assert result['calls']==original['calls'] and result['request']==original['request']
            ids=[n['id'] for n in original['items']]
            assert [n['id'] for n in result['items']]==ids
            cited=helpers['check_analysis'](result)
            assert call(port,'resume',{})['result']==result
            assert call(port,'recall',{'id':original['id']})['result']['windows']==original['windows']
            print('Verified',len(ids),'items,',len(result['reviewed']),'read,',
                  cited,'cited,',
                  result.get('reading'),
                  [(w['kind'],len(w['rows'])) for w in result['windows']],round(time.monotonic()-started,1),'s')
            if os.getenv('DATAFLOW_REVIEW_ANALYSIS'):
                subset={k:result[k] for k in ('basedOn','windows','reviewed','reading') if k in result}
                Path(os.environ['DATAFLOW_REVIEW_ANALYSIS']).write_text(json.dumps(subset,ensure_ascii=False))
        finally:
            service.terminate()
            service.wait(timeout=8)
