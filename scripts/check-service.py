"""Smoke-test a packaged service on a random loopback port with throwaway data only."""
import contextlib
import http.client
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time


def call(port, action, data=None, status=200):
    client = http.client.HTTPConnection('127.0.0.1', port, timeout=2)
    path = '/api/' + action if data is not None else action
    try:
        client.request('POST' if data is not None else 'GET', path,
                       json.dumps(data) if data is not None else None,
                       {'Content-Type': 'application/json', 'X-DataFlow': '1',
                        'Origin': f'http://127.0.0.1:{port}'})
        response = client.getresponse()
        payload = response.read()
        assert response.status == status, (response.status, path)
        return json.loads(payload) if status == 200 else response.headers
    finally:
        client.close()


def check_analysis(result):
    """Check one complete analysis using public response fields, without logging note IDs."""
    ids={note['id'] for note in result['items']}
    assert len(ids)==len(result['items'])
    stats=result['reading']
    checked=set(result['reviewed'])
    assert not result.get('analysisIssue') and result['windows']
    assert checked<=ids
    assert len(checked)<=stats['target']<=len(ids)
    assert len(checked)<=stats['attempted']<=len(ids)
    assert stats['attempted']-stats['unavailable']==len(checked)
    cited=set()
    for section in result['windows']:
        for row in section['rows']:
            sources=set(row['sources'])
            assert sources and sources<=ids
            if section['kind'] not in ('map','groups','timeline'):
                assert sources<=checked
            cited.update(sources)
        if section['kind']=='options':
            rows=section['rows']
            assert len(rows)>=2
            assert len({row['label'].casefold() for row in rows})==len(rows)
            assert len({tuple(row['cells']) for row in rows})==len(rows)
    return len(cited)


@contextlib.contextmanager
def service(executable, folder, *, isolated_home=False):
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        port = sock.getsockname()[1]
    env = {'HOME': str(folder if isolated_home else Path.home()), 'DATAFLOW_PRIVATE': folder, 'DATAFLOW_PORT': str(port),
           'PATH': '/usr/bin:/bin', 'LANG': 'zh_CN.UTF-8'}
    process = subprocess.Popen([executable], env=env, cwd=folder)
    try:
        deadline = time.monotonic()+20
        while time.monotonic() < deadline and process.poll() is None:
            try:
                if call(port, '/health')['service'] == 'dataflow':
                    break
            except OSError:
                time.sleep(.15)
        else:
            raise RuntimeError('DataFlowService failed to start')
        yield port
    finally:
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=8)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


if __name__ == '__main__':
    executable = Path(sys.argv[1]).resolve()
    codex=executable.with_name("codex")
    assert codex.is_file() and os.access(codex,os.X_OK)
    reader=executable.with_name("DataFlowContent")
    assert reader.is_file() and os.access(reader,os.X_OK)
    native=executable.with_name("xiaohongshu-mcp")
    assert native.is_file() and os.access(native,os.X_OK)
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
    import xhs_browser
    resources = executable.parent.parent/'Resources'
    xhs_browser.verify_archive(resources/xhs_browser.NAME)
    assert not any(resources.glob('Chromium-*.dmg'))
    # An invalid note must be rejected locally. No external network in bundle verification.
    invalid=subprocess.run([reader],input=b'{"id":"invalid","token":"abc"}',capture_output=True,timeout=10)
    assert invalid.returncode==0 and json.loads(invalid.stdout)['state']!='page'
    with tempfile.TemporaryDirectory() as folder:
        with service(executable, folder, isolated_home=True) as port:
            assert call(port, '/', status=302)['Location'] == 'dataflow://search'
            call(port, '/app.js', status=404)
            call(port, '/tools/mcp', status=403)
            state = call(port, 'resume', {})
            assert state['settings']['mode']=='keyword'
            assert call(port,'codexStatus',{})==dict(available=True,logged=False,personal=False,
                                                     embedded=True,method='none')
            call(port,'codexLogin',{'url':'forbidden'},status=400)
            call(port,'codexLogout',{},status=400)
            assert call(port,'status',{'localOnly':True}) == {'logged':False,'name':''}
            assert call(port,'status',{'localOnly':True,'includeState':True}) == dict(logged=False,name='',state='missing')
            assert call(port,'status',{'refresh':True}) == {'logged':False,'name':''}
            call(port, 'discover', {'query':'离线检查','mode':'keyword'}, status=400)
            call(port, 'loginCode', {'url':'forbidden'}, status=400)
            for retired in ('library', 'lead', 'saveLeads', 'notifications', 'notification', 'unread'):
                call(port, retired, {}, status=400)
            assert not (Path(folder)/'xiaohongshu').exists()
            assert state['localRuntime']==1 and not state.get('result') and not state.get('running')
            assert state['settings']['readImages'] is False and state['settings']['readComments'] is False
            prefs = dict(state['settings'], mode='codex', limit=37, readLimit=24, span='一周内', kind='图文',
                         readImages=True, readComments=True)
            assert call(port, 'searchSettings', prefs)['settings'] == prefs
            call(port, 'searchSettings', dict(prefs,limit=101), status=400)
            call(port, 'searchSettings', dict(prefs,readLimit=0), status=400)
            call(port, 'searchSettings', dict(prefs,readImages=1), status=400)
            call(port, 'reviewPlan', {'id':'fixture','plan':{}}, status=400)
            call(port, 'reviewTrip', {'id':'fixture','plan':{}}, status=400)
            assert call(port, 'stopReview', {'id':'fixture'}) == {'ok':True}
            areas=call(port,'worldAreas',{'searchID':'','localities':['曼彻斯特','连云港','大阪']})['cities']
            assert set(areas)=={'曼彻斯特','大阪'}
            assert areas['曼彻斯特']['zone']=='Europe/London' and areas['大阪']['region']=='JP'
            call(port, 'worldPlaces', {'id':'geo','batch':{}}, status=400)
            assert call(port, 'stopWorld', {'id':'geo'}) == {'ok':True}
            call(port, 'matchPlaces', {'id':'fixture','batch':{}}, status=400)
            assert call(port, 'stopMatching', {'id':'fixture'}) == {'ok':True}
        with service(executable, folder, isolated_home=True) as port:
            assert call(port, 'resume', {})['settings'] == prefs
        print('Packaged service verified with isolated data and a restart.')
