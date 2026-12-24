"""Check a local build or ZIP with a disposable HOME, optionally request one QR."""
import argparse
import base64
import http.client
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import time
import uuid
import zipfile

root = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(root))
import xhs_browser

helpers = runpy.run_path(str(root/'scripts/check-service.py'))


def challenge(port):
    # No credentials, login, real account or model. Do not print the challenge.
    client = http.client.HTTPConnection('127.0.0.1', port, timeout=30)
    started = time.monotonic()
    try:
        client.request('POST','/api/loginCode',b'{}',{'Content-Type':'application/json',
                       'Origin':f'http://127.0.0.1:{port}','X-DataFlow':'1'})
        r = client.getresponse()
        elapsed = time.monotonic()-started
        assert r.status == 200, f"Login code unavailable (HTTP {r.status}, {elapsed:.2f}s)"
        assert r.getheader('Cache-Control') == 'no-store'
        item = json.loads(r.read(1_049_000))
        assert set(item)=={'image','expires'} and 0 < item['expires'] <= 600
        prefix, data=item['image'].split(',',1)
        assert prefix in ('data:image/png;base64','data:image/jpeg;base64')
        image = base64.b64decode(data, validate=True)
        assert image.startswith((b'\x89PNG\r\n\x1a\n', b'\xff\xd8\xff'))
        # Check the same image size and decoder as the app without a file,
        # clipboard, log entry, or a command-line argument containing the code.
        subprocess.run(['/usr/bin/swift', '-e', '''
            import Foundation
            import ImageIO
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard let input = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(input) == 1,
                  let image = CGImageSourceCreateImageAtIndex(input, 0, nil),
                  (32...2048).contains(image.width), (32...2048).contains(image.height)
            else { exit(1) }
        '''], input=image, check=True, timeout=30)
        assert not helpers['call'](port, 'status', {'refresh':True,'polling':True})['logged']
        print(f'Login image verified in memory after {elapsed:.2f}s. No scan or login.')
    finally:
        client.close()


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('artifact',type=Path)
    parser.add_argument('--login-code',action='store_true',help='Request a live QR without displaying or scanning it')
    args=parser.parse_args()
    source=args.artifact.resolve(strict=True)
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='dataflow-isolated-') as folder:
        work=Path(folder)
        if source.suffix=='.zip':
            with zipfile.ZipFile(source) as archive:
                assert archive.testzip() is None
                assert all(Path(name).name not in {'dataflow.sqlite','server.log','backend-path','cookies.json',
                                                   'session.json','plans.json','auth.env','codex-path','auth.json',
                                                   '.dataflow-active','config.toml'}
                           for name in archive.namelist())
            subprocess.run(['/usr/bin/ditto','-x','-k',source,work],check=True)
            source=work/'DataFlow.app'
        subprocess.run(['/usr/bin/codesign','--verify','--strict','--deep',source],check=True)
        helper=source/'Contents/Helpers/DataFlowService.app/Contents'
        exe=helper/'MacOS/DataFlowService'
        assert os.access(helper/'MacOS/xiaohongshu-mcp',os.X_OK)
        codex=helper/'MacOS/codex'
        assert os.access(codex,os.X_OK)
        subprocess.run(['codesign','--verify','--strict',codex],check=True)
        resources=helper/'Resources'
        xhs_browser.verify_archive(resources/xhs_browser.NAME)
        assert not any(resources.glob('Chromium-*.dmg'))
        assets=source/'Contents/Resources'
        for name in ('Xiaohongshu-MCP-LICENSE.txt','Xiaohongshu-MCP-NOTICES.txt','Chromium-NOTICES.txt',
                     'Paradev-LICENSE.txt','Codex-LICENSE.txt','AppIcon.icns'):
            assert (assets/name).stat().st_size>1000
        assert 'Codex CLI' in (assets/'Codex-NOTICES.txt').read_text()
        assert not (assets/'DataFlow.svg').exists()
        for name in ('Xiaohongshu.svg','Codex.svg','Account-Logos.txt','LOBEHUB-LICENSE'):
            assert (assets/name).stat().st_size>0
        for binary in (source/'Contents/MacOS/DataFlow', helper/'MacOS/DataFlowContent'):
            assert str(Path.home()).encode() not in binary.read_bytes()
        os.environ['HOME']=str(work)
        isolated=work/'Empty Workspace'
        isolated.mkdir()
        # Exercise the real embedded login transport. Never open the URL or
        # complete authorization. Both home directories belong to this test.
        with helpers['service'](exe,isolated) as port:
            call=helpers['call']
            assert call(port,'resume',{})['settings']['mode']=='keyword'
            expected=dict(available=True,logged=False,method='none',personal=False,embedded=True)
            assert call(port,'codexStatus',{})==expected
            request={'id':str(uuid.uuid4())}
            try:
                start=call(port,'codexLogin',request)
                assert set(start)=={'url'} and start['url'].startswith('https://auth.openai.com/oauth/authorize?')
            finally:
                assert call(port,'codexCancel',request)=={'ok':True}
            call(port,'codexWait',request,status=400)
            assert call(port,'codexStatus',{})==expected
            assert not (work/'.codex').exists()
            assert not (isolated/'codex-home/.dataflow-active').exists()
        # Explicitly unavailable in this test, even when the developer has a CLI.
        (isolated/'codex-path').write_text(str(work/'no-cli'))
        with helpers['service'](exe,isolated) as port:
            assert helpers['call'](port,'resume',{})['settings']['mode']=='keyword'
            assert helpers['call'](port,'status',{})['logged'] is False
            assert not (isolated/'xiaohongshu').exists()
            if args.login_code:
                challenge(port)
                assert xhs_browser.installed(isolated/'xiaohongshu')
                assert (isolated/'xiaohongshu/session.json').stat().st_mode & 0o077 == 0
        print('Signature, embedded Codex sign-in and cancellation, private startup and keyword fallback verified.')


if __name__=='__main__':
    main()
