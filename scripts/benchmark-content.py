"""Opt-in read-only timing run against a packaged helper, using temporary state.

Uses the connected local backend and Codex quota. No note text, IDs or URLs are logged.
"""
import argparse
import os
from pathlib import Path
import runpy
import sqlite3
import tempfile
import time

base = Path(__file__).resolve().parent
helpers = runpy.run_path(str(base / 'check-service.py'))
call, service = helpers['call'], helpers['service']
pointer = Path.home() / 'Library/Application Support/DataFlow/backend-path'
if not pointer.exists():
    pointer = base.parent / 'private/backend-path'


def measure(app, target, read, query):
    exe = app / 'Contents/Helpers/DataFlowService.app/Contents/MacOS/DataFlowService'
    with tempfile.TemporaryDirectory() as home:
        (Path(home) / 'backend-path').write_text(pointer.read_text())
        with service(exe.resolve(), home) as port:
            started = time.monotonic()
            state = call(port, 'discover', dict(mode='codex', limit=target, query=query,
                                                readLimit=read, kind='图文'))
            last = None
            db = sqlite3.connect((Path(home) / 'dataflow.sqlite').as_uri()+'?mode=ro', uri=True)
            try:
                while 'running' in state:
                    run = state['running']
                    if time.monotonic() - started > 485:
                        call(port, 'cancel', {'id': run['id']})
                        raise SystemExit('Timed out')
                    details = db.execute('select count(*) from notes where detail is not null').fetchone()[0]
                    sample = (run['phase'], run['count'], details, bool(run.get('selected')), bool(run.get('report')))
                    if sample != last:
                        print(round(time.monotonic() - started, 2), *sample, flush=True)
                        last = sample
                    time.sleep(.25)
                    state = call(port, 'progress', {'id': run['id'], 'known': run['count'], 'selected':bool(run.get('selected'))})
            finally:
                db.close()
            elapsed = time.monotonic() - started
            if state.get('error'):
                raise SystemExit('Search failed')
            result = state['result']
            print(round(elapsed, 2), 's,', len(result['items']), 'selected,', result.get('reading'), result.get('channels'),
                  'windows', [(w['kind'], len(w['rows'])) for w in result['windows']])
            assert 0 < len(result['items']) <= target
            print(helpers['check_analysis'](result), 'cited')
            assert call(port, 'resume', {})['result'] == result


if __name__ == '__main__':
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=base.parent/'dist/DataFlow.app')
    parser.add_argument('--limit', type=int, default=10)
    parser.add_argument('--read', type=int, default=8)
    parser.add_argument('--query', default='找上海武康路散步的图文笔记，比较两种走法，告诉我从哪儿开始、吃什么和大概用时，附原帖。')
    options = parser.parse_args()
    measure(options.app, options.limit, options.read, options.query)
