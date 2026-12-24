"""Opt into a live comparison of body acquisition on the same selected links.

Reads only IDs, search cards and their share tokens from the latest selection.
No earlier bodies, memos or drafts enter the in-memory test store. No Codex
request and no account writes. Only aggregate timing/coverage leave the process.
"""
import argparse
import asyncio
import contextlib
import json
from pathlib import Path
import sqlite3
import sys
import time

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source',type=Path,default=Path(__file__).resolve().parents[1])
    parser.add_argument('--count',type=int,default=8)
    parser.add_argument('--pool',type=int,default=12)
    options = parser.parse_args()
    sys.path.insert(0,str(options.source.resolve()))
    from model import Store, PRIVATE
    from discovery import Run, Query

    async def measure():
        with contextlib.closing(sqlite3.connect((PRIVATE/'dataflow.sqlite').as_uri()+'?mode=ro',uri=True)) as source:
            current = source.execute('select json_extract(result,"$.ids") from searches order by rowid desc limit 1').fetchone()
            ids = json.loads(current[0])[:options.pool]
            db = Store(':memory:')
            for nid in ids:
                token, card = source.execute('select token,card from notes where id=?',(nid,)).fetchone()
                db.cache(nid,token,json.loads(card))
        try:
            request = Query(query='比较两种走法',readLimit=options.count)
            run = Run(db,request,revisit={'ids':ids,'id':'timing'},initial=True)
            if hasattr(run,'pages'):
                from content import LivePages
                run.pages = LivePages()
            assert db.one('select count(*) from notes where detail is not null')[0] == 0
            start = time.monotonic()
            task = asyncio.create_task(run.prepare_sources())
            last = -1
            while not task.done():
                if run.read_count != last:
                    last = run.read_count
                    print(round(time.monotonic()-start,2),'s',last,'bodies',flush=True)
                await asyncio.sleep(.05)
            await task
            elapsed = round(time.monotonic()-start,2)
            print(elapsed,'s',len(ids),'links',run.read_count,'bodies',run.reading_stats(),
                  sum(x.get('source')=='page' for x in run.opened.values()),'rendered')
            run.close()
        finally:
            db.db.close()
            if hasattr(sys.modules.get('xhs_runtime'), 'native'):
                await sys.modules['xhs_runtime'].native.close()

    asyncio.run(measure())
