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
import time
import zipfile

VERSION = 'v1.0.2'
BIN = Path(__file__).resolve().parent
STATE = Path.home()/'.local/state/vpn-kit'
REPO = 'hooweiwei/vpn-kit'
CORE = 'MetaCubeX/mihomo'
CACHE_SECONDS = 300
FILES = ('vpn-assets', 'vpn_update.py', 'vpn_ui.py', 'vpncfg', 'vpnping', 'vpn')


def version(tag):
    if not re.fullmatch(r'v[0-9]+\.[0-9]+\.[0-9]+', tag):
        raise ValueError('无效的正式版本号')
    return tuple(map(int, tag[1:].split('.')))


class RequestError(ValueError):
    pass


def fetch(url, *, location=False, proxy=None):
    # Capture headers separately so failed responses never expose raw curl commands.
    with tempfile.TemporaryDirectory() as tmp:
        headers = Path(tmp)/'headers'
        cmd = ['curl', '-q', '-sL', '--proto', '=https', '--connect-timeout', '8',
               '--max-time', '30', '--max-filesize', '4194304', '-D', str(headers),
               '-w', '\n%{http_code} %{url_effective}']
        if location:
            cmd += ['-o', os.devnull]
        if proxy:
            cmd += ['-x', proxy]
        proc = subprocess.run(cmd + [url], stdout=subprocess.PIPE)
        if proc.returncode:
            raise RequestError('连接超时，请检查网络或代理' if proc.returncode == 28 else '下载失败，请检查网络或代理')
        body, _, info = proc.stdout.rpartition(b'\n')
        status, _, final = info.decode().partition(' ')
        if status == '200':
            return final if location else body
        last = headers.read_text(errors='replace').split('HTTP/')[-1]
        if status in ('403', '429') and (status == '429' or b'rate limit' in body.lower()
                                        or re.search(r'(?im)^x-ratelimit-remaining:\s*0\s*$', last)):
            reset = re.search(r'(?im)^x-ratelimit-reset:\s*(\d{1,10})\s*$', last)
            retry = re.search(r'(?im)^retry-after:\s*(\d{1,6})\s*$', last)
            until = int(reset[1]) if reset else time.time() + int(retry[1]) if retry else 0
            when = time.strftime('%H:%M:%S', time.localtime(until)) + ' 后' if until > time.time() else '稍后'
            raise RequestError(f'GitHub 请求受限，请{when}重试')
        raise RequestError(f'GitHub 请求失败 (HTTP {status})')


def release_info(repo, proxy=''):
    api = f'https://api.github.com/repos/{repo}/releases/latest'
    web = f'https://github.com/{repo}/releases'
    try:
        release = json.loads(fetch(api))
    except RequestError as original:
        try:
            final = fetch(web+'/latest', location=True)
            if not final.startswith(web+'/tag/'):
                raise RequestError('发布页地址异常')
            tag = final[len(web+'/tag/'):]
            version(tag)
            return tag, None
        except ValueError:
            if repo == CORE:
                mirror = os.getenv('VPN_DOWNLOAD_MIRROR', '').rstrip('/')
                sources = []
                if mirror:
                    sources.append((mirror+'/'+api, ''))
                if proxy:
                    sources.append((api, proxy))
                for url, via in sources:
                    try:
                        release = json.loads(fetch(url, proxy=via))
                        break
                    except ValueError:
                        continue
                else:
                    raise original
            else:
                raise original
    tag = release['tag_name']
    version(tag)
    if release['draft'] or release['prerelease']:
        raise ValueError('非正式发布')
    return tag, release


def checked_tag(repo, proxy=''):
    # Cache only display data. Installs always re-resolve the release and digest.
    path = STATE/('kit.tag' if repo == REPO else 'core.tag')
    try:
        if 0 <= time.time() - path.stat().st_mtime < CACHE_SECONDS:
            tag = path.read_text().strip()
            version(tag)
            return tag
    except (OSError, ValueError):
        pass
    tag, _ = release_info(repo, proxy)
    try:
        STATE.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=STATE) as tmp:
            temp = Path(tmp)/'tag'
            temp.write_text(tag)
            os.replace(temp, path)
    except OSError:
        pass
    return tag


def latest():
    tag, release = release_info(REPO)
    name = f'vpn-kit-{tag}.zip'
    if release is None:
        html = fetch(f'https://github.com/{REPO}/releases/expanded_assets/{tag}').decode()
        match = re.search(r'<clipboard-copy\b[^>]*aria-label="Copy to clipboard digest for ' +
                          re.escape(name) + r'"[^>]*\bvalue="(sha256:[a-f0-9]{64})"', html)
        digest = match[1] if match else ''
    else:
        digest = next((a.get('digest') for a in release['assets'] if a['name'] == name), '')
    if not re.fullmatch('sha256:[a-f0-9]{64}', digest or ''):
        raise ValueError('缺少官方 SHA-256 校验信息，已停止更新')
    return tag, f'https://github.com/{REPO}/releases/download/{tag}/{name}', digest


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
    if action == 'core-tag':
        print(checked_tag(CORE, expected))
        return
    if action not in ('probe', 'version', 'upgrade', 'rollback', 'check'):
        raise ValueError('未知操作')
    if action == 'version':
        print(VERSION)
        return
    if action != 'rollback':
        if action == 'upgrade':
            tag, url, digest = latest()
        else:
            tag = checked_tag(REPO)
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
    except (KeyError, TypeError, json.JSONDecodeError):
        sys.exit('GitHub 发布信息格式异常，请稍后重试')
    except Exception as exc:
        sys.exit(('内核检查失败 · ' if sys.argv[1:2] == ['core-tag'] else 'VPN Kit 更新失败 · ')+str(exc))
