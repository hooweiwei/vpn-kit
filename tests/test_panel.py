"""Offline smoke tests. Run with python3 -B -m unittest discover -s tests."""
from contextlib import redirect_stdout
import io
from unittest.mock import patch
import fcntl
import json
import os
from pathlib import Path
import pty
import re
import select
import shutil
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unittest

BIN = Path(__file__).resolve().parents[1] / 'bin'
sys.path.insert(0, str(BIN))
import vpn_ui as ui


class PanelTest(unittest.TestCase):
    def test_format(self):
        self.assertEqual(ui.fit('🇭🇰 香港 01', 7), '🇭🇰 香港')
        self.assertNotIn('\033', ui.clean('\033[2J'))
        self.assertEqual(ui.rows(['香港', 'Tokyo', 'Tokyo 2'], {'Tokyo 2': 12}, 'tok'),
                         [(3, 'Tokyo 2'), (2, 'Tokyo')])

    def test_grid(self):
        with patch.object(ui.Panel, 'refresh'):
            panel = ui.Panel()
        panel.names = ['🇭🇰 香港A%02d | 下载专用 | x0.01' % i for i in range(1, 48)]
        panel.now = panel.names[27]
        panel.pos = 27
        panel.conf = '订阅.yaml'
        panel.running = True
        panel.mode, panel.tun, panel.proxy, panel.group = 'rule', '开', '开', '选择节点'

        def render(cols=80, height=50):
            with patch.object(os, 'get_terminal_size', return_value=(cols, height)), redirect_stdout(io.StringIO()) as buf:
                panel.draw()
            lines = re.sub(r'\033\[[HKJ]', '', buf.getvalue()).splitlines()
            self.assertLessEqual(len(lines), min(30, height))
            for line in lines:
                self.assertEqual(ui.fit(line, cols-1), line)
            return lines

        lines = render()
        self.assertIn('1–30/47', lines[11])
        self.assertIn('SOCKS:7891', lines[7])
        self.assertEqual(lines[1], '│' + 'VPN KIT'.center(77) + '│')
        self.assertEqual(lines[2], '│' + ui.VERSION.center(77) + '│')
        self.assertIn('模式 规则分流', lines[4])
        self.assertIn('线路', lines[12])
        self.assertIn('倍率', lines[12])
        self.assertIn('下载专用', lines[13])
        self.assertIn('x0.01', lines[13])
        self.assertIn('●', lines[26])
        with patch.object(ui, 'run', return_value='v99.0.0'), patch.object(panel, 'draw'):
            panel.action((0, 3, 30))
            self.assertEqual(panel.offer, 'v99.0.0')
            panel.action('left')
            self.assertIsNone(panel.offer)
        self.assertEqual(panel.hits[18, 8], 's')
        self.assertEqual(panel.hits[18, 9], 'm')
        self.assertEqual(panel.hits[18, 10], 't')
        wide = render(120)
        self.assertTrue(wide[4].rstrip().endswith('模式 规则分流'))
        self.assertEqual(panel.hits[109, 8], 'r')
        self.assertEqual(panel.hits[109, 9], 'q')
        self.assertEqual(panel.hits[118, 10], 'esc')
        self.assertNotIn((119, 10), panel.hits)
        render()
        panel.action((0, 52, 14))
        self.assertEqual(panel.pos, 1)
        panel.action('down')
        panel.action('left')
        self.assertEqual(panel.pos, 2)
        panel.action((65, 52, 14))
        self.assertIn('7–36/47', render()[11])
        panel.action('pgdn')
        render()
        panel.action('pgdn')
        self.assertIn('19–47/47', render()[11])
        self.assertEqual(panel.pos, 46)
        self.assertNotIn((52, 28), panel.hits)
        self.assertIn('33–47/47', render(79)[11])
        self.assertEqual(panel.across, 1)
        panel.delays = {panel.now: 10}
        render(80, 16)
        self.assertEqual(panel.size, 16)
        panel.query = 'A28'
        self.assertIn('1–1/1', render()[11])
        self.assertEqual(panel.across, 1)
        render(42, 10)
        panel.query = ''
        for cols in (42, 65, 70, 71, 80, 98, 125, 165):
            for height in (10, 18, 19, 24, 50):
                render(cols, height)

    def test_node_styles(self):
        name = '🇭🇰 香港 | IEPL | x1.5'
        self.assertEqual(ui.node_fields(name), ('🇭🇰 香港', 'IEPL', 'x1.5'))
        self.assertEqual(ui.node_fields('香港 | x2'), ('香港', '', 'x2'))
        self.assertEqual(ui.node_fields('DIRECT'), ('DIRECT', '', ''))
        with patch.object(sys.stdout, 'isatty', return_value=True), patch.dict(os.environ, COLORTERM='truecolor'):
            os.environ.pop('NO_COLOR', None)
            os.environ['TERM'] = 'xterm'
            row = ui.panel_node(48, True, (1234, name), name, {name: 91}, True)
            self.assertIn('48;2;35;49;59', row)
            self.assertIn('38;2;147;200;164', row)
            os.environ['NO_COLOR'] = '1'
            plain = ui.panel_node(48, True, (1234, name), name, {name: 91}, True)
            self.assertEqual(re.sub(r'\033\[[0-9;]*m', '', row), plain)
            self.assertTrue(plain.startswith('›●1234'))
            self.assertEqual(sum(map(ui.cell_width, plain)), 48)

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for name in ['vpn', 'vpn-assets', 'vpn_ui.py', 'vpn_update.py', 'vpnping']:
            shutil.copy(BIN/name, self.root/name)
        self.env = dict(os.environ, HOME=temp.name, PATH=temp.name+':/usr/bin:/bin',
                        VPN_SERVICE='test', TERM='xterm-256color', PYTHONDONTWRITEBYTECODE='1')
        for key in ['VPN_GROUP', 'VPN_CONFIG', 'NO_COLOR']:
            self.env.pop(key, None)
        cfg = self.root/'.config/vpn'
        (cfg/'logs').mkdir(parents=True)
        (cfg/'logs/mihomo.log').write_text('hello from logs\n')
        (cfg/'test.yaml').touch()
        (self.root/'vpn-assets').write_text('vpn_prepare_config_geo() { return 0; }\n')
        self.script('sudo', 'echo 123')
        self.script('networksetup', 'echo "Enabled: Yes"')
        self.script('pbcopy', 'cat > "$HOME/copied"')
        self.script('curl', '''case "$*" in
            *PATCH*) printf 204 ;;
            *PUT*) echo "$*" > "$HOME/put"; printf 204 ;;
            *proxies*) cat "$HOME/nodes" ;;
            *) printf '204 0.123' ;;
        esac''')
        data = {'proxies': {'group': {'type':'Selector', 'all':['香港', '东京', '纽约'], 'now':'香港'}}}
        (self.root/'nodes').write_text(json.dumps(data))
        for name, start, end, body in [
            ('vpn_ui.py', 'def api(', 'def group_data(', '''def api(path):
    return json.loads((Path.home()/'nodes').read_text()) if path == 'proxies' else {'mode':'rule'}

'''),
            ('vpnping', 'def get(', 'def detect_group(', '''def get(path, timeout=5):
    if path == '/proxies':
        return json.load(open(os.path.expanduser('~/nodes')))
    return {'香港': 83, '东京': 20}

''')]:
            path = self.root/name
            s = path.read_text()
            path.write_text(s[:s.index(start)]+body+s[s.index(end):])

    def script(self, name, body):
        path = self.root/name
        path.write_text('#!/bin/bash\n'+body+'\n')
        path.chmod(0o755)

    def test_commands(self):
        def vpn(*args):
            return subprocess.check_output([self.root/'vpn', *args], env=self.env, text=True)
        result = vpn('ping')
        self.assertLess(result.index('东京'), result.index('83 ms'))
        self.assertRegex(result, r'2 +20 ms +东京')
        self.assertNotIn('\033', result)
        self.assertRegex(vpn('node'), r'\* +1 +香港')
        for kind, value in dict(ui.COPY, node='香港', config=str(self.root/'.config/vpn/config.yaml')).items():
            vpn('copy', kind)
            self.assertEqual((self.root/'copied').read_text(), value)

    def test_interruption(self):
        self.interact(True)

    def test_interaction(self):
        self.interact(False)

    def interact(self, interrupt):
        master, slave = pty.openpty()
        self.addCleanup(os.close, slave)
        self.addCleanup(os.close, master)
        def resize(cols):
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 16, cols, 0, 0))
        resize(75)
        original = termios.tcgetattr(slave)
        proc = subprocess.Popen([self.root/'vpn', 'ui'], env=self.env,
                                stdin=slave, stdout=slave, stderr=slave)
        self.addCleanup(proc.wait)
        self.addCleanup(proc.kill)
        def expect(needle, keys=''):
            if keys:
                os.write(master, keys.encode())
            end = time.monotonic()+5
            buf = b''
            while time.monotonic() < end:
                if select.select([master], [], [], .1)[0]:
                    buf += os.read(master, 32768)
                    if needle.encode() in buf:
                        return re.sub(r'\033\[[0-9;]*m', '', buf.decode(errors='replace'))
                if proc.poll() is not None:
                    break
            self.fail(buf.decode(errors='replace'))
        expect('东京')
        if interrupt:
            proc.send_signal(2)
            expect('\033[?1049l')
            self.assertEqual(proc.wait(timeout=3), 0)
            self.assertTrue(termios.tcgetattr(slave)[3] & termios.ECHO)
            return
        expect('已复制 http', '\033[<0;4;3M')
        self.assertEqual((self.root/'copied').read_text(), ui.HTTP)
        expect('已复制 node', '\033[<0;10;8Mc')
        self.assertEqual((self.root/'copied').read_text(), '东京')
        expect('测速完成', 't')
        expect('搜索  东京', '/东京')
        expect('已切到', '\r\r')
        self.assertEqual((self.root/'.config/vpn/.selected-node').read_text(), '东京')
        expect('hello from logs', 'l')
        expect('test.yaml', 'f')
        expect('恢复上次节点', '\r')
        self.assertEqual((self.root/'.config/vpn/.active-config').read_text().strip(),
                         str(self.root/'.config/vpn/test.yaml'))
        expect('全局代理', 'm')
        expect('模式 = global', '\033[B\r')
        expect('全局代理', 'm')
        resize(35)
        expect('窗口过小')
        resize(75)
        expect('全局代理')
        expect('\033[?1049l', 'q')
        self.assertEqual(proc.wait(timeout=3), 0)
        restored = termios.tcgetattr(slave)
        # Darwin sets PENDIN when restoring canonical mode, until the next read.
        restored[3] &= ~termios.PENDIN
        original[3] &= ~termios.PENDIN
        self.assertEqual(restored, original)
