"""Terminal presentation and on-demand controller. All mutations go through vpn."""
import json
import os
from pathlib import Path
import re
import select
import signal
import subprocess
import sys
import tempfile
import termios
import time
import tty
import unicodedata
import urllib.request

sys.dont_write_bytecode = True
from vpn_update import VERSION, version

BIN = Path(__file__).resolve().parent
HOME = Path.home() / '.config/vpn'
HTTP = 'http://127.0.0.1:7890'
SOCKS = 'socks5://127.0.0.1:7891'
MODES = {'rule': '规则分流', 'global': '全局代理', 'direct': '全部直连'}
COPY = {'http': HTTP, 'socks': SOCKS,
        'env': f'export http_proxy={HTTP}\nexport https_proxy={HTTP}'}
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def clean(value):
    return re.sub(r'[\x00-\x1f\x7f-\x9f]', ' ', str(value))


def paint(value, code):
    if not sys.stdout.isatty() or 'NO_COLOR' in os.environ or os.getenv('TERM') == 'dumb':
        return value
    return f'\033[{code}m{value}\033[0m'


def cell_width(c):
    if unicodedata.combining(c) or c in '\ufe0f\u200d':
        return 0
    return 2 if unicodedata.east_asian_width(c) in 'WF' else 1


def fit(text, limit):
    size = 0
    for i, c in enumerate(text):
        size += cell_width(c)
        if size > limit:
            return text[:i]
    return text


def cell(text, width):
    text = clean(text)
    if fit(text, width) != text:
        text = fit(text, width-1) + '…'
    return text + ' ' * (width - sum(map(cell_width, text)))


def rows(names, delays=None, query=''):
    result = [(i, n) for i, n in enumerate(names, 1) if query.casefold() in n.casefold()]
    if delays is not None:
        result.sort(key=lambda pair: delay(delays, pair[1]) or float('inf'))
    return result


def delay(delays, name):
    value = delays.get(name)
    return value if isinstance(value, int) and value > 0 else None


# Use the terminal's default colors and its own ANSI accents.
PANEL_STYLES = {
    'text': '0', 'title': '1', 'muted': '2', 'rule': '2',
    'key': '36', 'live': '32', 'warn': '33', 'bad': '31',
}


def panel_style(role, focus=False):
    return '7' if focus else PANEL_STYLES[role]


def segment(text, role='text', focus=False):
    return paint(text, panel_style(role, focus))


def node_fields(name):
    parts = [part.strip() for part in name.split('|')]
    if len(parts) > 1 and all(parts):
        rate = parts.pop() if re.fullmatch(r'[xX×]\d+(?:\.\d+)?', parts[-1]) else ''
        return parts[0], ' | '.join(parts[1:]), rate
    return name, '', ''


def panel_node(width, timed, item=None, current='', delays=None, focus=False):
    heading = item is None
    index, name = item or ('#', '节点名称')
    active = not heading and name == current
    def field(text, role='muted'):
        return segment(text, role, focus)
    result = field('›' if focus else ' ', 'key') + field('●' if active else ' ', 'live')
    result += field(cell(f'{index:>4}', 5) + ' ')
    space = width - 8
    if timed:
        ms = None if heading else delay(delays, name)
        label = '   延迟  ' if heading else f'{ms:4} ms  ' if ms else '   超时  '
        tone = 'muted' if heading or (ms and ms < 100) else 'warn' if ms and ms < 250 else 'bad'
        result += field(cell(label, 9), tone)
        space -= 9
    role = 'muted' if heading else 'live' if active else 'title' if focus else 'text'
    if space < 30:
        return result + field(cell(name, space), role)
    title, route, rate = ('节点名称', '线路', '倍率') if heading else node_fields(name)
    if not route and not rate:
        return result + field(cell(title, space), role)
    # Share surplus width between the three fields, keeping both gutters.
    extra = space - 30
    name_width = 14 + extra * 2 // 5
    route_width = 8 + extra * 3 // 10
    rate_width = space - name_width - route_width - 2
    return result + field(cell(title, name_width), role) + field(
        ' ' + cell(route, route_width) + ' ' + cell(rate, rate_width))


def node_line(index, name, current, delays):
    marker = ' *' if name == current else '  '
    prefix = f'{marker} {index:4}  '
    if delays is not None:
        ms = delay(delays, name)
        label = f'{ms:5} ms' if ms else '    超时'
        prefix += paint(label, 31 if not ms or ms >= 250 else 33 if ms >= 100 else 32) + '  '
    title = clean(name)
    if name == current:
        title = paint(title, '1;36')
    return prefix + title


def show_nodes(group, data, delays=None, query=''):
    now = data.get('now', '?')
    items = rows(data.get('all', []), delays, query)
    print(paint('  ' + clean(group), '1;36'), ' · 当前 *', clean(now))
    for i, n in items:
        print(node_line(i, n, now, delays))
    if not items:
        print('没有匹配的节点')
    elif delays is not None:
        count = sum(bool(delay(delays, n)) for _, n in items)
        print(f'  可用 {count}/{len(items)} · vpn node <原序号> 切换')


def run(*args):
    p = subprocess.run([str(x) for x in args], stdin=subprocess.DEVNULL,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       text=True, errors='replace')
    if p.returncode:
        raise ValueError(p.stdout.strip().splitlines()[-1] if p.stdout.strip() else '命令失败')
    return p.stdout


def api(path):
    with OPENER.open('http://127.0.0.1:9090/' + path, timeout=3) as r:
        return json.load(r)


def group_data():
    proxies = api('proxies')['proxies']
    group = os.getenv('VPN_GROUP') or max(
        (k for k, v in proxies.items() if k != 'GLOBAL' and v.get('type') == 'Selector'),
        key=lambda k: len(proxies[k].get('all', [])), default='')
    return group, proxies.get(group, {})


def copy_value(kind, conf, node):
    values = dict(COPY, config=conf, node=node)
    if kind not in values:
        raise ValueError('用法: vpn copy http|socks|env|node|config')
    if not values[kind]:
        raise ValueError('当前没有可复制的节点')
    if subprocess.run(['pbcopy'], input=values[kind].encode()).returncode:
        raise ValueError('无法写入剪贴板')
    return '✓ 已复制 ' + kind


def status(conf, pid, proxy):
    print(paint('  VPN KIT '+VERSION, '1;36'), paint(' ● 内核运行中' if pid else ' ○ 内核未运行', 32 if pid else 33))
    print('  系统代理  ' + {'Yes': '开启', 'No': '关闭'}.get(proxy, '未知'))
    print('  配置      ' + clean(Path(conf).name))
    if pid:
        try:
            cfg = api('configs')
            _, data = group_data()
            print('  节点      ' + paint(clean(data.get('now', '无选择组')), '1;36'))
            print('  模式      ' + MODES.get(cfg.get('mode'), '?'),
                  ' · TUN', '开启' if cfg.get('tun', {}).get('enable') else '关闭')
        except (ValueError, OSError, KeyError):
            print(paint('  无法读取控制接口', 33))
    print('  HTTP      127.0.0.1:7890   SOCKS5  127.0.0.1:7891')
    if pid:
        print('  连通性    检测中…', end='', flush=True)
        try:
            code, seconds = run('curl', '-s', '-o', '/dev/null', '-w', '%{http_code} %{time_total}',
                                '--max-time', '6', '-x', HTTP,
                                'https://www.google.com/generate_204').split()
            info = paint(f'Google 204 · {float(seconds)*1000:.0f} ms', 32) if code == '204' else paint('HTTP ' + clean(code), 33)
        except (OSError, ValueError):
            info = paint('探测失败', 31)
        print(('\r\033[K' if os.getenv('TERM') != 'dumb' else '\n') + '  连通性    ' + info)
    print(paint('  vpn ui  控制台    vpn status -v  诊断', 2))


class Panel:
    def __init__(self):
        self.offer = None
        self.page = '节点'
        self.query = self.message = ''
        self.message_at = 0.0
        self.editing = False
        self.pos = self.start = 0
        self.click = (None, 0)
        self.job = self.delays = None
        self.refresh()

    def refresh(self):
        self.conf, pid, proxy = run(BIN/'vpn', '_state').splitlines()[:3]
        self.running = bool(pid)
        self.proxy = {'Yes': '开', 'No': '关'}.get(proxy, '?')
        self.mode, self.tun, self.group, self.data = '?', '?', '', {}
        if pid:
            try:
                cfg = api('configs')
                self.mode = cfg.get('mode', '?')
                self.tun = '开' if cfg.get('tun', {}).get('enable') else '关'
                self.group, self.data = group_data()
            except (ValueError, OSError, KeyError):
                self.notify('无法读取控制接口 · r 重试')
        self.now = self.data.get('now', '')
        previous = getattr(self, 'snapshot', None)
        self.snapshot = (self.conf, self.group, self.data.get('all', []))
        if previous != self.snapshot or not pid:
            self.delays = None
        self.open('节点')

    def notify(self, text):
        self.message = text
        self.message_at = time.monotonic()

    def open(self, page):
        self.page, self.query, self.editing = page, '', False
        self.pos = self.start = 0
        self.click = (None, 0)
        if page == '节点':
            self.names = self.data.get('all', [])
            if self.now in self.names:
                self.pos = [n for _, n in rows(self.names, self.delays)].index(self.now)
        elif page == '配置':
            self.names = sorted(p.name for p in HOME.glob('*.yaml') if p.is_file())
        elif page == '日志':
            self.names = run(BIN/'vpn', 'log', 200).splitlines()
            self.pos = max(0, len(self.names)-1)
        else:
            self.names = list(MODES)

    def draw(self):
        cols, height = os.get_terminal_size()
        w = min(cols-1, 125)
        self.hits = {}
        lines = []
        roomy = height >= 19
        rule = '─' * w
        bar = segment('╶' + '─'*(w-2) + '╴', 'rule')
        # Reserve the last column for [Esc] 返回 instead of a full fifth.
        slot = max(8, w // 5, (w - 11) // 4)

        def line(s, style=None):
            s = fit(clean(s), w)
            lines.append(paint(s, style) if style else s)

        def buttons(entries):
            labels = []
            for i, (key, caption) in enumerate(entries):
                hot, _, action = caption.partition(' ')
                label = '[' + hot + '] ' + action
                span = min(slot, w-i*slot)
                if fit(label, span-1) != label:
                    label = '[' + hot + ']'
                    hot = label[1:label.index(']')]
                left = 1+i*slot
                for col in range(left, left+sum(map(cell_width, label))):
                    self.hits[col, len(lines)+1] = key
                labels.append(segment('[', 'muted') + segment(hot, 'key') +
                              segment(']', 'muted') + segment(cell(label, span)[len(hot)+2:]))
            lines.append(''.join(labels))

        if roomy:
            edge = segment('│', 'rule')
            lines.append(segment('┌' + rule[2:] + '┐', 'rule'))
            mark = '-=> '
            title = 'VPN KIT'
            logo_width = len(mark) + len(title)
            left = (w-2-logo_width)//2
            right = w-2-logo_width-left
            lines.append(edge + ' '*left + segment(mark, 'key') +
                         segment(title, 'title') + ' '*right + edge)
            lines.append(edge + segment(VERSION.center(w-2), 'muted') + edge)
            lines.append(segment('└' + rule[2:] + '┘', 'rule'))

        def pair(label, value, size, tone='text'):
            return segment(label+' ', 'muted') + segment(cell(value, size-1-sum(map(cell_width, label))), tone)

        power = '● 运行中' if self.running else '○ 未运行'
        mode = MODES.get(self.mode, '—')
        sidebar = 26 if w >= 69 and height >= 24 else 0
        if sidebar:
            def status(label, value, detail, content, tone='text'):
                lines.append(segment(' '+cell(label, 10), 'muted') +
                             segment(cell(value, sidebar-11), tone) +
                             segment(cell(detail, 7), 'muted') +
                             segment(cell(content, w-sidebar-7), 'text'))

            status('状态', power, '模式', mode, 'live' if self.running else 'warn')
            status('系统代理', self.proxy, '节点', self.now or '—')
            status('TUN', self.tun, '配置', Path(self.conf).name)
            if height > 24:
                lines.append(bar)
        else:
            # Leave extra room for node and config names, with a one-cell gutter.
            first = max(14, w // 4)
            middle = (w-first) // 2
            last = w-first-middle
            lines.append(pair('状态', power, first, 'live' if self.running else 'warn') +
                         pair('系统代理', self.proxy, middle) + pair('TUN', self.tun, last))
            lines.append(pair('模式', mode, first) +
                         pair('节点', self.now or '—', middle-1) + segment(' ') +
                         pair('配置', Path(self.conf).name, last))
            if roomy:
                lines.append(bar)
            buttons([('h', 'h HTTP:7890' if slot >= 15 else 'h HTTP'),
                     ('s', 's SOCKS:7891' if slot >= 15 else 's SOCKS'),
                     ('e', 'e 环境变量'), ('p', 'p 配置路径'), ('r', 'r 刷新')])
            buttons([('o', 'o 关闭' if self.running else 'o 开启'), ('m', 'm 模式'),
                     ('f', 'f 配置'), ('l', 'l 日志'), ('q', 'q 退出')])
            tools = [('enter', 'Enter 切换')] if self.page != '日志' else []
            if self.page == '节点':
                tools.append(('t', 't 测速'))
            buttons(tools + [('/', '/ 搜索'), ('c', 'c 复制'), ('esc', 'Esc 返回')])
            if roomy:
                lines.append(bar)
        body = len(lines)
        content_width = w-sidebar
        self.items = rows(self.names, self.delays if self.page == '节点' else None, self.query)
        count = len(self.items)
        self.pos = min(max(0, self.pos), max(0, count-1))
        nodes = self.page == '节点'
        header = roomy and nodes
        short = sidebar and height < 26
        capacity = max(1, height-body-3-int(roomy))
        depth = min(15, capacity)
        self.across = 2 if nodes and content_width >= 79 and count > depth else 1
        width = (content_width-3)//2 if self.across == 2 else content_width
        self.size = depth*self.across
        # Fill the left column first, then the right, within one scrolling window.
        last = max(0, count-self.size)
        self.start = max(min(self.start, last, self.pos), self.pos-self.size+1)
        end = min(count, self.start+self.size)
        span = f'{self.start+1}–{end}/{count}' if count else '0/0'
        context = '搜索  ' + self.query + '▏' if self.editing else self.query or self.group
        legend = nodes and content_width >= 65 and not (self.editing or self.query)
        lines.append(segment(self.page, 'title') +
                     segment(cell(f'  {span}   {context}', content_width-4-(23 if legend else 0)), 'muted') +
                     (segment('● 当前连接   ', 'live') + segment('› 光标位置', 'key') if legend else ''))
        divider = segment(' · ', 'rule')
        if header:
            lines.append((' '*3).join([panel_node(width, self.delays is not None)]*self.across))
        elif roomy:
            lines.append('')
        for row in range(depth):
            top = self.start + row
            if nodes:
                parts = []
                for col in range(self.across):
                    k = top + col*depth
                    if k < end:
                        parts.append(panel_node(width, self.delays is not None, self.items[k],
                                                self.now, self.delays, k == self.pos))
                        left = sidebar+1+col*(width+3)
                        for x in range(left, left+width):
                            self.hits[x, len(lines)+1] = k
                    else:
                        parts.append('')
                lines.append(divider.join(parts) if parts[-1] else parts[0])
            elif top < end:
                n = self.items[top][1]
                current = (self.page == '配置' and str(HOME/n) == self.conf) or (self.page == '模式' and n == self.mode)
                title = MODES[n] if self.page == '模式' else n
                prefix = ('› ' if top == self.pos else '  ') + ('● ' if current else '  ')
                lines.append(segment(cell(prefix + title, width), 'live' if current else 'text', top == self.pos))
                for x in range(sidebar+1, sidebar+width+1):
                    self.hits[x, len(lines)] = top
            else:
                lines.append('')
        if not count:
            lines[body+1+int(header)] = segment(' 暂无结果' if self.running else ' 按 o 启动 VPN', 'muted')
        if sidebar:
            menu = [
                None, ('o', '关闭代理' if self.running else '开启代理'), ('m', '切换模式'),
                ('f', '选择配置'), ('l', '查看日志'), ('r', '刷新'),
                ('h', 'HTTP :7890'), ('s', 'SOCKS :7891'), ('e', '环境变量'), ('p', '配置路径'),
                ('t', '测速'), ('/', '搜索'), ('c', '复制名称' if nodes else '复制'),
                ('u', '确认更新' if self.offer else '检查更新'),
                ('Esc', '清除' if self.query else '返回'), ('q', '退出'),
            ]
            footer_rows = 2
            avail = max(0, height-body-footer_rows)
            head, tail = menu[:1], menu[-3:]
            middle = [entry for entry in menu[1:-3] if entry is not None]
            spare = max(0, avail-len(head)-len(middle)-len(tail))
            menu = head + middle[:max(0, avail-len(head)-len(tail)-spare)] + [None]*min(spare, 1) + tail
            menu = menu[:avail]
            lines.extend([''] * (body+len(menu)-len(lines)))
            for y in range(body, len(lines)):
                entry = menu[y-body] if y-body < len(menu) else None
                prefix = ' '*(sidebar-3)
                if y == body:
                    prefix = segment(cell(' 操作', sidebar-3), 'title')
                elif entry:
                    key, caption = entry
                    if (key == 't' and not nodes) or (key == 'u' and self.job):
                        prefix = segment(cell(f' [{key}] {caption}', sidebar-3), 'muted')
                    else:
                        prefix = (segment(' [', 'muted') + segment(key, 'key') + segment('] ', 'muted') +
                                  segment(cell(caption, sidebar-7-len(key))))
                        for x in range(2, sidebar-2):
                            self.hits[x, y+1] = key.lower()
                lines[y] = prefix + segment('│  ', 'rule') + lines[y]
        arrows = '↑↓←→' if self.across == 2 else '↑↓'
        hint = f'{arrows} 移动    Enter 确认    PgUp/PgDn 翻页'
        if self.editing:
            hint = 'Enter 完成搜索'
        if self.message and time.monotonic()-self.message_at >= 3:
            self.message = ''
        message = self.message
        if self.job:
            message = '测速中… 仍可浏览'
        elif self.offer:
            message = f'更新到 {self.offer} · 仅更新工具，按 u 确认，其他键取消'
        if roomy or sidebar:
            lines.append(bar)

        footer = ''
        used = 0
        if message:
            text = fit(' ' + message, w)
            footer = segment(text, 'live' if message.startswith('✓') else 'warn')
            used = sum(map(cell_width, text))
        elif not sidebar and not self.job:
            caption = '确认更新' if self.offer else '检查更新'
            footer = segment('[u]', 'key') + segment(' '+caption)
            used = 4+sum(map(cell_width, caption))
            for x in range(1, used+1):
                self.hits[x, len(lines)+1] = 'u'
        if not (message and used > w//2):
            for text in (hint, hint.replace('    ', ' '), f'{arrows} 移动  Enter 确认'):
                gap = w-used-sum(map(cell_width, text))
                if gap >= 2:
                    footer += ' '*gap + segment(text, 'muted')
                    break
        lines.append(footer)
        self.small = cols < 42 or height < 10
        if self.small:
            lines = [fit('窗口过小 · 需要 42×10 · q 退出', w)]
            self.hits.clear()
        base = segment('\033[K')
        print('\033[H' + '\r\n'.join(s+base for s in lines)+segment('\033[J'), end='', flush=True)

    def action(self, key):
        if self.small:
            return key == 'q'
        if isinstance(key, tuple):
            b, x, y = key
            if b in (64, 65):
                step = -3 if b == 64 else 3
                self.start = max(0, self.start+step)
                self.pos += step
                return
            key = self.hits.get((x, y), self.hits.get((0, y)))
            if b != 0 or key is None:
                return
            self.editing = False
            if isinstance(key, int):
                self.pos = key
                target = self.items[key]
                last, when = self.click
                self.click = target, time.monotonic()
                if last != target or time.monotonic()-when > .4:
                    return
                key = 'enter'
        offer, self.offer = self.offer, None
        if self.editing:
            if key == 'esc':
                self.query, self.editing = '', False
            elif key in ('enter', 'up', 'down'):
                self.editing = False
            elif key == 'back':
                self.query = self.query[:-1]
            elif len(key) == 1 and key.isprintable():
                self.query += key
            self.pos = 0
            return
        if key == 'q':
            return True
        if key in ('left', 'right') and self.across == 2:
            depth = self.size//2
            target = self.start+(self.pos-self.start)%depth + (depth if key == 'right' else 0)
            if target < len(self.items):
                self.pos = target
        elif key in ('up', 'down', 'pgup', 'pgdn'):
            step = {'up':-1, 'down':1, 'pgup':-self.size, 'pgdn':self.size}[key]
            self.pos += step
            if key in ('pgup', 'pgdn'):
                self.start = max(0, self.start+step)
        elif key == '/':
            self.editing = True
        elif key == 'esc':
            if self.query:
                self.query, self.pos = '', 0
            else:
                self.open('节点')
        elif key in ('f','l','m'):
            self.open({'f':'配置','l':'日志','m':'模式'}[key])
        elif key in ('h','s','p','e','c'):
            kind = {'h':'http','s':'socks','e':'env','p':'config','c':'node'}[key]
            if key == 'c' and self.items:
                name = self.items[self.pos][1]
                if self.page == '配置':
                    self.notify(copy_value('config', str(HOME/name), ''))
                else:
                    self.notify(copy_value(kind, self.conf, name))
            elif key != 'c':
                self.notify(copy_value(kind, self.conf, self.now))
        elif self.job:
            return
        elif key == 'u':
            self.notify('更新工具中…' if offer else '检查工具更新中…')
            self.draw()
            updater = BIN/'vpn_update.py'
            if offer:
                self.notify(run(sys.executable, updater, 'upgrade', offer).strip())
            else:
                tag = run(sys.executable, updater, 'probe').strip()
                if version(tag) > version(VERSION):
                    self.offer = tag
                else:
                    self.notify('✓ VPN Kit 已是最新 '+VERSION)
        elif key == 't' and (not self.group or self.page != '节点'):
            self.notify('请先在节点页选择可用的节点组')
        elif key == 't':
            self.output = tempfile.TemporaryFile()
            self.job = subprocess.Popen([BIN/'vpnping', 'json'], stdout=self.output,
                                        stderr=subprocess.STDOUT, env=dict(os.environ, VPN_GROUP=self.group))
        elif key == 'r':
            if self.page == '日志':
                self.open('日志')
            else:
                self.refresh()
        elif key == 'o':
            self.execute('off' if self.running else 'on')
        elif key == 'enter' and self.items:
            _, name = self.items[self.pos]
            if self.page == '配置':
                if os.getenv('VPN_CONFIG'):
                    raise ValueError('请先取消 VPN_CONFIG 环境变量')
                self.execute('use', HOME/name)
            elif self.page == '模式':
                self.execute('mode', name)
            elif self.page == '节点':
                self.execute('node', '--name', name)

    def execute(self, *args):
        self.notify('执行中…')
        self.draw()
        result = run(BIN/'vpn', *args)
        self.notify(result.strip().splitlines()[-1] if result.strip() else '完成')
        self.refresh()

    def finish_ping(self):
        job, self.job = self.job, None
        with self.output as f:
            f.seek(0)
            result = f.read().decode(errors='replace')
        if job.returncode:
            raise ValueError(result.strip() or '测速失败')
        self.delays = json.loads(result)
        if self.page == '节点' and self.items:
            selected = self.items[self.pos]
            self.pos = rows(self.names, self.delays, self.query).index(selected)
        self.click = (None, 0)
        self.notify('测速完成 · 已按延迟排序，编号不变')


def read_key():
    def byte():
        data = os.read(0, 1)
        if not data:
            raise EOFError
        return data
    data = byte()
    if data == b'\033':
        while len(data) < 40 and select.select([0], [], [], .04)[0]:
            data += byte()
            if len(data) == 2 and data[1:] not in (b'[', b'O'):
                break
            if len(data) >= 3 and 64 <= data[-1] <= 126:
                break
        if data == b'\033[M':
            # Legacy xterm mouse reports have three additional bytes.
            return tuple(byte()[0] - 32 for _ in range(3))
        match = re.fullmatch(rb'\033\[<(\d+);(\d+);(\d+)M', data)
        if match:
            return tuple(map(int, match.groups()))
        return {b'\033':'esc', b'\033[A':'up', b'\033[B':'down',
                b'\033[C':'right', b'\033[D':'left', b'\033[5~':'pgup', b'\033[6~':'pgdn'}.get(data, '')
    while len(data) < 4:
        try:
            return {b'\r':'enter', b'\n':'enter', b'\x7f':'back', b'\x08':'back'}.get(data, data.decode())
        except UnicodeDecodeError:
            data += byte()
    return data.decode(errors='replace')


def main():
    if not sys.stdin.isatty() or not sys.stdout.isatty() or os.getenv('TERM') == 'dumb':
        sys.exit('vpn ui 需要交互终端，请使用 vpn status')
    panel = Panel()
    old = termios.tcgetattr(0)
    def stop(*_):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGHUP, stop)
    try:
        tty.setcbreak(0)
        print('\033[?1049h\033[?25l\033[?1000h\033[?1006h', end='')
        while True:
            panel.draw()
            size = os.get_terminal_size()
            try:
                while size == os.get_terminal_size():
                    if panel.job and panel.job.poll() is not None:
                        panel.finish_ping()
                        break
                    if select.select([0], [], [], .15 if panel.job else .5)[0]:
                        if panel.action(read_key()):
                            return
                        break
                    if panel.message or panel.job:
                        panel.draw()
            except (OSError, ValueError, KeyError) as error:
                panel.notify(str(error))
    finally:
        termios.tcsetattr(0, termios.TCSADRAIN, old)
        print('\033[?1006l\033[?1000l\033[?25h\033[?1049l', end='', flush=True)
        if panel.job:
            panel.job.kill()
            panel.job.wait()
            panel.output.close()


if __name__ == '__main__':
    try:
        command, conf, arg = sys.argv[1:4]
        if command == 'status':
            status(conf, arg, sys.argv[4])
        elif command == 'copy':
            node = group_data()[1].get('now') if arg == 'node' else None
            print(copy_value(arg, conf, node))
        else:
            main()
    except (KeyboardInterrupt, EOFError):
        pass
    except (OSError, ValueError, KeyError) as error:
        sys.exit(clean(error))
