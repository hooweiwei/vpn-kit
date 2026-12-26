"""On-demand updates for the user-owned CLI. Never install privileged helpers."""
import fcntl
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

VERSION = 'v1.0.0'
BIN = Path(__file__).resolve().parent
STATE = Path.home()/'.local/state/vpn-kit'
REPO = 'hooweiwei/vpn-kit'
FILES = ('vpn-assets', 'vpn_update.py', 'vpn_ui.py', 'vpncfg', 'vpnping', 'vpn')


def version(tag):
    if not re.fullmatch(r'v[0-9]+\.[0-9]+\.[0-9]+', tag):
        raise ValueError('无效的正式版本号')
    return tuple(map(int, tag[1:].split('.')))


def fetch(url):
    return subprocess.check_output(['curl', '-q', '-fsSL', '--proto', '=https',
                                    '--max-time', '30', '--max-filesize', '4194304', url])


def latest():
    release = json.loads(fetch(f'https://api.github.com/repos/{REPO}/releases/latest'))
    tag = release['tag_name']
    version(tag)
    if release['draft'] or release['prerelease']:
        raise ValueError('非正式发布')
    name = f'vpn-kit-{tag}.zip'
    asset = next((a for a in release['assets'] if a['name'] == name), None)
    if not asset or not re.fullmatch('sha256:[a-f0-9]{64}', asset.get('digest') or ''):
        raise ValueError('找不到带 SHA-256 校验的发布包')
    return tag, f'https://github.com/{REPO}/releases/download/{tag}/{name}', asset['digest']


def unpack(data, digest, stage):
    if 'sha256:'+hashlib.sha256(data).hexdigest() != digest:
        raise ValueError('发布包 SHA-256 校验失败')
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        for name in FILES:
            entry = archive.getinfo('bin/'+name)
            if not 0 < entry.file_size <= 1024*1024:
                raise ValueError('发布文件大小异常')
            path = stage/name
            path.write_bytes(archive.read(entry))
            path.chmod(0o755 if name in ('vpn', 'vpnping', 'vpncfg') else 0o644)


def validate(folder, tag):
    for name in FILES:
        path = folder/name
        if path.is_symlink() or not path.is_file():
            raise ValueError('文件缺失或为符号链接: '+name)
        if name in ('vpn', 'vpn-assets'):
            subprocess.run(['bash', '-n', path], check=True)
        else:
            compile(path.read_bytes(), str(path), 'exec')
    if subprocess.check_output([folder/'vpn', '_kit-version'], text=True).strip() != tag:
        raise ValueError('版本校验失败')


def apply(source, tag):
    validate(source, tag)
    # Keep immutable snapshots by version. Switch the rollback pointer last.
    backup = Path(tempfile.mkdtemp(dir=STATE, prefix='snapshot-'))
    for name in FILES:
        if (BIN/name).is_symlink():
            raise ValueError('拒绝替换符号链接: '+name)
        shutil.copy2(BIN/name, backup/name)
    validate(backup, VERSION)
    (backup/'version').write_text(VERSION)
    with tempfile.TemporaryDirectory(dir=BIN) as tmp:
        stage = Path(tmp)
        for name in FILES:
            shutil.copy2(source/name, stage/name)
            shutil.copy2(backup/name, stage/(name+'.old'))
        changed = []
        try:
            for name in FILES:
                os.replace(stage/name, BIN/name)
                changed.append(name)
            validate(BIN, tag)
            (STATE/'next').write_text(backup.name)
            os.replace(STATE/'next', STATE/'previous')
        except BaseException:
            for name in reversed(changed):
                os.replace(stage/(name+'.old'), BIN/name)
            raise


def update(action, expected=''):
    if action not in ('probe', 'version', 'upgrade', 'rollback', 'check'):
        raise ValueError('未知操作')
    if action == 'version':
        print(VERSION)
        return
    if action != 'rollback':
        tag, url, digest = latest()
        if action == 'probe':
            print(tag)
            return
        if version(tag) <= version(VERSION):
            print('✓ VPN Kit 已是最新 '+VERSION)
            return
        if action == 'check':
            print(f'VPN Kit {VERSION} → {tag}，运行 vpn upgrade kit')
            return
        if expected and tag != expected:
            raise ValueError('发布版本已变化，请重新检查')
    if BIN != (Path.home()/'.local/bin').resolve():
        raise ValueError('请从 ~/.local/bin/vpn 更新，源码目录请使用 git pull')
    STATE.mkdir(parents=True, exist_ok=True)
    with (STATE/'lock').open('a') as lock, tempfile.TemporaryDirectory(dir=STATE) as tmp:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        validate(BIN, VERSION)
        if action == 'rollback':
            if not (STATE/'previous').exists():
                raise ValueError('没有可回退的工具版本')
            source = STATE/(STATE/'previous').read_text()
            if source.resolve().parent != STATE.resolve() or not source.name.startswith('snapshot-'):
                raise ValueError('备份路径异常')
            tag = (source/'version').read_text()
            version(tag)
        else:
            source = Path(tmp)
            unpack(fetch(url), digest, source)
        apply(source, tag)
        print(f'✓ VPN Kit {VERSION} → {tag}，重新打开控制台生效')


if __name__ == '__main__':
    try:
        update(*sys.argv[1:])
    except Exception as exc:
        sys.exit('VPN Kit 更新失败 · '+str(exc))
