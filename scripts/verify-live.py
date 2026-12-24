"""Explicit, read-only acceptance search using the packaged MCP helper and an isolated DB.

This spends Codex quota and contacts the already connected account. Not run during builds.
"""
import runpy
import os
from pathlib import Path
import tempfile
import sys
import time

base=Path(__file__).resolve().parent
helpers=runpy.run_path(str(base/'check-service.py'))
call,service=helpers['call'],helpers['service']
bundle=base.parent/'dist/DataFlow.app/Contents/Helpers/DataFlowService.app'
pointer=Path.home()/'Library/Application Support/DataFlow/backend-path'
if not pointer.exists():
    pointer=base.parent/'private/backend-path'

if __name__=='__main__':
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as home:
        (Path(home)/'xhs-mode').write_text('external')
        (Path(home)/'backend-path').write_text(pointer.read_text())
        with service(bundle/'Contents/MacOS/DataFlowService',home) as port:
            spatial='--map' in sys.argv[1:]
            prompt=('找三篇上海武康路散步笔记。想从武康大楼出发，比较两种走法，按原文推荐沿途几站，'
                    '用地图画出步行路线和起点周围 1 公里的范围，附出发前清单。' if spatial else
                    '找两篇上海散步路线的图文笔记，只看原帖。')
            limit=3 if spatial else 2
            started=time.monotonic()
            state=call(port,'discover',{'mode':'codex','limit':limit,'query':prompt,'kind':'图文'})
            deadline=started+425
            last=''
            while 'running' in state and time.monotonic()<deadline:
                run=state['running']
                if last!=run['phase']:
                    last=run['phase']
                    print(round(time.monotonic()-started),last,flush=True)
                time.sleep(1)
                state=call(port,'progress',{'id':run['id'],'known':run['count']})
            if state.get('error'):
                raise SystemExit(state['error'])
            if 'running' in state:
                call(port,'cancel',{'id':state['running']['id']})
                raise SystemExit('搜索用时过长。')
            result=state['result']
            assert 0<len(result['items'])<=limit
            if spatial:
                cited=helpers['check_analysis'](result)
                assert result['reading']['target']==len(result['items'])
                charts=[w for w in result['windows'] if w['kind']=='map']
                print('Analysis',[(w['kind'],len(w['rows'])) for w in result['windows']],
                      len(result['reviewed']),'read,',cited,'cited')
                assert charts and charts[0]['routes']
                assert any(a.get('radius')==1000 for a in charts[0]['areas'])
            else:
                assert not result['windows'] and not result.get('reviewed')
                assert not result.get('reading') and not result.get('analysisIssue')
            assert len(result['calls'])>=1
            assert all(item['filters']['note_type']=='图文' for item in result['calls'])
            assert call(port,'resume',{})['result']==result
            local=call(port,'reader',{'id':result['items'][0]['id']})
            assert local['link'].startswith('https://www.xiaohongshu.com/explore/'+local['id'])
            print('Verified bundled Codex and Xiaohongshu MCP.',result['total'],'candidates,',
                  len(result['items']),'selected, local reader ready.',round(time.monotonic()-started,1),'seconds.')
