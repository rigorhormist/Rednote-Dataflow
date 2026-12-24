"""Install this Mac's signed DataFlow build, preserving the existing catalogue and launch agent."""
import contextlib
from datetime import datetime
import hashlib
import http.client
import json
import os
from pathlib import Path
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / 'dist/DataFlow.app'
APP = Path('/Applications/DataFlow.app')
DATA = Path.home() / 'Library/Application Support/DataFlow'
OLD = ROOT / 'private'
HELPER = Path('Contents/Helpers/DataFlowService.app/Contents/MacOS/DataFlowService')
PLIST = Path.home()/'Library/LaunchAgents/local.dataflow.app.plist'
TABLES = ('notes','notices','history','drafts','settings','searches')


def verify(app):
    with (app/'Contents/Info.plist').open('rb') as f:
        if plistlib.load(f)['CFBundleIdentifier'] != 'studio.dataflow.desktop':
            raise RuntimeError('应用标识不符，未替换。')
    requirement='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
    subprocess.run(['codesign','--verify','--deep','--strict','-R='+requirement,app],check=True)
    result=subprocess.run(['codesign','-dv','--verbose=4',app],capture_output=True,check=True,text=True)
    return next(l for l in result.stderr.splitlines() if l.startswith('TeamIdentifier='))


def manager(op):
    if (APP/HELPER).exists():
        command=[APP/HELPER,'--manage',op]
    else:
        command=[ROOT/'.venv/bin/python','-B',ROOT/'manage.py',op]
    subprocess.run(command,check=True,cwd=ROOT)


def resume():
    conn=http.client.HTTPConnection('127.0.0.1',18082,timeout=5)
    try:
        conn.request('POST','/api/resume','{}',{'X-DataFlow':'1','Origin':'http://127.0.0.1:18082',
                                                 'Content-Type':'application/json'})
        response=conn.getresponse()
        if response.status!=200:raise RuntimeError('无法核对当前搜索。')
        return json.loads(response.read())
    finally:
        conn.close()


def rows(path, backup=None):
    with contextlib.closing(sqlite3.connect(path.as_uri()+'?mode=ro',uri=True)) as db:
        if db.execute('pragma integrity_check').fetchone()!=('ok',):
            raise RuntimeError('数据库未通过完整性检查。')
        if db.execute("select count(*) from history where state='pending'").fetchone()[0]:
            raise RuntimeError('正在提交回复，请稍后再安装。')
        result={}
        for table in TABLES:
            records=list(db.execute(f'select * from {table} order by rowid'))
            result[table]=(len(records),hashlib.sha256(repr(records).encode()).digest())
        result['leads']=(db.execute('select count(*) from notes where pin=1').fetchone()[0],)
        if backup:
            with contextlib.closing(sqlite3.connect(backup)) as out:
                db.backup(out)
            backup.chmod(0o600)
        return result


def install():
    os.umask(0o077)
    if any(path.is_symlink() for path in (APP, DATA, OLD, PLIST, DATA/'dataflow.sqlite', OLD/'dataflow.sqlite')):
        raise RuntimeError('安装位置是链接，已保留。')
    team=verify(BUILD)
    if APP.exists() and team!=verify(APP):
        raise RuntimeError('本机已安装不同签名的应用，已保留。')
    if subprocess.run(['pgrep','-x','DataFlow'],stdout=subprocess.DEVNULL).returncode==0:
        raise RuntimeError('请先退出 DataFlow，再安装。')
    migrating=not (DATA/'dataflow.sqlite').is_file() and (OLD/'dataflow.sqlite').is_file()
    previous=OLD if migrating else DATA
    plans=previous/'plans.json'
    if plans.is_symlink():
        raise RuntimeError('规划存档是符号链接，请检查路径。')
    if migrating and DATA.exists() and any(DATA.iterdir()):
        raise RuntimeError('应用支持目录已有内容，已保留。')
    database=previous/'dataflow.sqlite'
    upgrading=database.is_file()
    if upgrading:
        rows(database)
    running=PLIST.exists()
    if running:
        manager('status')
        if resume().get('running'):raise RuntimeError('正在检索，请稍后再安装。')
    backup=None
    if upgrading or APP.exists() or running or plans.is_file():
        OLD.mkdir(mode=0o700,parents=True,exist_ok=True)
        backup=OLD/('backup-native-'+datetime.now().strftime('%Y%m%d-%H%M%S'))
        backup.mkdir(mode=0o700)
        if plans.is_file():
            shutil.copyfile(plans,backup/'plans.json')
        if APP.exists():
            subprocess.run(['/usr/bin/ditto','-c','-k','--keepParent',APP,backup/'DataFlow.zip'],check=True)
        if running:shutil.copyfile(PLIST,backup/'previous.plist')
    with tempfile.TemporaryDirectory(prefix='.DataFlow-stage-',dir=APP.parent) as scratch:
        staged=Path(scratch)/'DataFlow.app'
        subprocess.run(['/usr/bin/ditto',BUILD,staged],check=True)
        verify(staged)
        if running and resume().get('running'):raise RuntimeError('正在检索，请稍后再安装。')
        replaced,installed=False,False
        old=Path(scratch)/'Previous.app'
        if running:manager('stop')
        try:
            # A clean install has no catalogue. Only the installed service
            # creates the schema, with its normal permissions and defaults.
            before=None
            if upgrading:
                snapshot=backup/'dataflow.sqlite'
                before=rows(database,snapshot)
                if before!=rows(snapshot):raise RuntimeError('数据库备份不一致。')
            if migrating:
                DATA.parent.mkdir(parents=True,exist_ok=True)
                with tempfile.TemporaryDirectory(prefix='.dataflow-',dir=DATA.parent) as temp:
                    candidate=Path(temp)/'DataFlow'
                    candidate.mkdir(mode=0o700)
                    shutil.copyfile(snapshot,candidate/'dataflow.sqlite')
                    # Never transfer browser profiles, account sessions or logs.
                    for name in ('plans.json','codex-path','backend-path','xhs-mode'):
                        source=OLD/name
                        if not source.is_symlink() and source.is_file():
                            shutil.copyfile(source,candidate/name)
                    if rows(candidate/'dataflow.sqlite')!=before:raise RuntimeError('数据库复制校验失败。')
                    candidate.replace(DATA)
            if APP.exists():
                APP.rename(old)
                replaced=True
            staged.rename(APP)
            installed=True
            verify(APP)
            manager('start')
            state=resume()
            after=rows(DATA/'dataflow.sqlite')
            if before is not None and after!=before:raise RuntimeError('安装前后记录不一致。')
            with PLIST.open('rb') as f:
                if plistlib.load(f)['ProgramArguments']!=[str(APP/HELPER)]:
                    raise RuntimeError('后台服务路径不正确。')
            print('All persisted rows match.' if upgrading else 'Initialized a new catalogue.',
                  {k:v[0] for k,v in after.items()})
            print('Restored results:',len((state.get('result') or {}).get('items',[])))
            if backup:print('Rollback copy:',backup)
            if migrating and (OLD/'xiaohongshu').is_dir():
                print('已保留源码版浏览器数据。请在安装版重新登录小红书。')
            print('Installed:',APP)
        except BaseException:
            if installed:
                if PLIST.exists():manager('stop')
                APP.rename(staged)
            if replaced:old.rename(APP)
            if running:manager('start')
            raise


if __name__=='__main__':
    install()
