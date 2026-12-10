#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""
Tests for davidium_mcp.py.

The protocol and HTTP security tests need nothing. LauncherTest starts the real
launcher against a fake browser (a small script that speaks the DevTools pipe
protocol on file descriptors 3 and 4), so it checks the whole path: the pipe, the
tools, both transports and the start and stop of the browser. The browser test
drives a real Chromium-based browser and only runs if DAVIDIUM_TEST_BROWSER
points at its executable.
"""
# pylint: disable=too-many-lines,too-many-public-methods

import http.client
import http.server
import json
import os
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import davidium_mcp as mcp # pylint: disable=wrong-import-position


class FakeCdp:
    """Stands in for the DevTools connection."""

    def __init__(self):
        self.calls = []
        self._sessions = {}

    def forget(self, target_id):
        self._sessions.pop(target_id, None)

    def call(self, method, params=None, session=None, timeout=30):
        self.calls.append((method, params))
        if method == 'Target.getTargets':
            return {
                'targetInfos': [{
                    'targetId': 'T1',
                    'type': 'page',
                    'title': 'A',
                    'url': 'u'
                }, {
                    'targetId': 'W1',
                    'type': 'service_worker'
                }]
            }
        return {}


def make_server(read_only=False):
    return mcp.McpServer(mcp.Tools(FakeCdp()), read_only)


def request(method, params=None, request_id=1):
    message = {'jsonrpc': '2.0', 'method': method}
    if params is not None:
        message['params'] = params
    if request_id is not None:
        message['id'] = request_id
    return message


class ProtocolTest(unittest.TestCase):

    def test_initialize_echoes_supported_version(self):
        response = make_server().handle(request('initialize', {'protocolVersion': '2024-11-05'}))
        self.assertEqual('2024-11-05', response['result']['protocolVersion'])
        self.assertIn('tools', response['result']['capabilities'])
        self.assertEqual('davidium', response['result']['serverInfo']['name'])

    def test_initialize_falls_back_to_latest(self):
        response = make_server().handle(request('initialize', {'protocolVersion': '1999-01-01'}))
        self.assertEqual(mcp.SUPPORTED_PROTOCOLS[0], response['result']['protocolVersion'])

    def test_notification_has_no_response(self):
        self.assertIsNone(make_server().handle(request('notifications/initialized', None, None)))

    def test_unknown_method(self):
        response = make_server().handle(request('resources/list'))
        self.assertEqual(-32601, response['error']['code'])

    def test_invalid_json_and_message(self):
        self.assertEqual(-32700, make_server().handle_text('{nope')['error']['code'])
        self.assertEqual(-32600, make_server().handle([1])['error']['code'])

    def test_every_tool_has_an_implementation_and_valid_schema(self):
        tools = make_server().tool_list()
        self.assertEqual(len(mcp.TOOL_DEFS), len(tools))
        for tool in tools:
            self.assertTrue(callable(getattr(mcp.Tools, tool['name'])), tool['name'])
            self.assertEqual('object', tool['inputSchema']['type'])
            for field in tool['inputSchema'].get('required', []):
                self.assertIn(field, tool['inputSchema']['properties'])

    def test_read_only_hides_and_blocks_mutating_tools(self):
        server = make_server(read_only=True)
        names = {t['name'] for t in server.tool_list()}
        self.assertIn('browser_snapshot', names)
        self.assertNotIn('browser_click', names)
        self.assertNotIn('browser_evaluate', names)
        self.assertNotIn('davidium_new_identity', names)
        self.assertNotIn('davidium_connect', names)
        response = server.handle(request('tools/call', {'name': 'browser_click', 'arguments': {}}))
        self.assertEqual(-32602, response['error']['code'])

    def test_tool_argument_validation(self):
        server = make_server()
        result = server.handle(
            request('tools/call', {
                'name': 'browser_navigate',
                'arguments': {
                    'tab_id': 'T1'
                }
            }))['result']
        self.assertTrue(result['isError'])
        result = server.handle(
            request('tools/call', {
                'name': 'browser_list_tabs',
                'arguments': {
                    'bogus': 1
                }
            }))['result']
        self.assertTrue(result['isError'])

    def test_list_tabs_only_returns_pages(self):
        result = make_server().handle(
            request('tools/call', {
                'name': 'browser_list_tabs',
                'arguments': {}
            }))['result']
        tabs = json.loads(result['content'][0]['text'])
        self.assertEqual(['T1'], [t['tab_id'] for t in tabs])

    def test_navigate_refuses_local_schemes(self):
        for url in ('file:///etc/passwd', 'javascript:alert(1)', 'data:text/html,hi', 'ftp://x'):
            result = make_server().handle(
                request('tools/call', {
                    'name': 'browser_navigate',
                    'arguments': {
                        'tab_id': 'T1',
                        'url': url
                    }
                }))['result']
            self.assertTrue(result['isError'], url)

    def test_set_exit_country_validates_before_touching_the_browser(self):
        cdp = FakeCdp()
        server = mcp.McpServer(mcp.Tools(cdp))
        for bad in ('USA', '1x', "us'); alert(1); ('", ''):
            result = server.handle(
                request('tools/call', {
                    'name': 'davidium_set_exit_country',
                    'arguments': {
                        'mode': bad
                    }
                }))['result']
            self.assertTrue(result['isError'], bad)
        self.assertEqual([], cdp.calls)

    def test_security_level_validates(self):
        result = make_server().handle(
            request('tools/call', {
                'name': 'davidium_set_security_level',
                'arguments': {
                    'level': 'paranoid'
                }
            }))['result']
        self.assertTrue(result['isError'])

    def test_locator_requires_ref_or_selector(self):
        with self.assertRaises(mcp.McpError):
            mcp._locator_js(None, None) # pylint: disable=protected-access
        # The selector is JSON-escaped inside the script, so the quotes are escaped.
        locator = mcp._locator_js(7, None) # pylint: disable=protected-access
        self.assertIn('data-davidium-ref=\\"7\\"', locator)
        self.assertEqual('document.querySelector("a b")', mcp._locator_js(None, 'a b')) # pylint: disable=protected-access


class RecordingCdp(FakeCdp):
    """A FakeCdp that can open tabs and navigate, and remembers every call."""

    def call(self, method, params=None, session=None, timeout=30):
        self.calls.append((method, params))
        if method == 'Target.createTarget':
            return {'targetId': 'NEW'}
        if method == 'Target.getTargetInfo':
            return {'targetInfo': {'title': 't', 'url': 'u'}}
        return super().call(method, params, session, timeout)

    def on_target(self, target_id, method, params=None, timeout=30): # pylint: disable=unused-argument
        return self.call(method, params)


def call_tool(server, name, arguments):
    return server.handle(request('tools/call', {'name': name, 'arguments': arguments}))['result']


def opened_text(server, url):
    return call_tool(server, 'browser_new_tab', {'url': url})['content'][0]['text']


# Not loadable by either tool. Each must be refused before any DevTools call.
REFUSED_URLS = ('file:///etc/hostname', 'javascript:alert(1)', 'data:text/html,hi',
                'view-source:https://example.com', 'ftp://example.com/x', 'example.com',
                '//example.com', '/etc/passwd', ' javascript:alert(1)', 'JAVASCRIPT:alert(1)',
                'java\tscript:alert(1)', 5)


class UrlSchemeTest(unittest.TestCase):
    """browser_navigate and browser_new_tab share one scheme check."""

    def test_new_tab_refuses_other_schemes_before_any_cdp_call(self):
        for url in REFUSED_URLS:
            cdp = RecordingCdp()
            result = call_tool(mcp.McpServer(mcp.Tools(cdp)), 'browser_new_tab', {'url': url})
            self.assertTrue(result['isError'], url)
            self.assertEqual([], cdp.calls, url)

    def test_navigate_refuses_other_schemes_before_any_cdp_call(self):
        for url in REFUSED_URLS:
            cdp = RecordingCdp()
            result = call_tool(mcp.McpServer(mcp.Tools(cdp)), 'browser_navigate', {
                'tab_id': 'T1',
                'url': url
            })
            self.assertTrue(result['isError'], url)
            self.assertEqual([], cdp.calls, url)

    def test_both_tools_give_the_same_refusal(self):
        server = mcp.McpServer(mcp.Tools(RecordingCdp()))
        for url in ('file:///etc/hostname', 'example.com'):
            opened = call_tool(server, 'browser_new_tab', {'url': url})
            navigated = call_tool(server, 'browser_navigate', {'tab_id': 'T1', 'url': url})
            self.assertEqual(opened, navigated, url)
        self.assertEqual('refusing to navigate to a file URL', opened_text(server, 'file:///x'))
        self.assertEqual('refusing to navigate to a relative URL', opened_text(server, 'a.b'))

    def test_new_tab_still_opens_allowed_urls(self):
        for url in ('https://example.com', 'http://example.com', 'about:blank'):
            cdp = RecordingCdp()
            result = call_tool(mcp.McpServer(mcp.Tools(cdp)), 'browser_new_tab', {
                'url': url,
                'timeout': 0
            })
            self.assertNotIn('isError', result, url)
            self.assertIn(('Target.createTarget', {'url': url}), cdp.calls)

    def test_new_tab_without_url_opens_about_blank(self):
        for arguments in ({}, {'url': ''}):
            cdp = RecordingCdp()
            result = call_tool(mcp.McpServer(mcp.Tools(cdp)), 'browser_new_tab', arguments)
            self.assertNotIn('isError', result)
            self.assertIn(('Target.createTarget', {'url': 'about:blank'}), cdp.calls)

    def test_navigate_keeps_accepting_what_it_accepted_before(self):
        # chrome: and about: stay allowed for browser_navigate; neither tool was widened.
        for url in ('https://example.com', 'http://example.com', 'about:blank', 'chrome://version'):
            cdp = RecordingCdp()
            result = call_tool(mcp.McpServer(mcp.Tools(cdp)), 'browser_navigate', {
                'tab_id': 'T1',
                'url': url,
                'timeout': 0
            })
            self.assertNotIn('isError', result, url)
            self.assertIn(('Page.navigate', {'url': url}), cdp.calls)


class NetworkModeTest(unittest.TestCase):
    """Tor is the default. Direct mode is explicit and only changes what the server reports."""

    def status(self, tools):
        result = call_tool(mcp.McpServer(tools), 'davidium_status', {})
        return json.loads(result['content'][0]['text'])

    def test_default_is_tor(self):
        tools = mcp.Tools(FakeCdp())
        self.assertFalse(tools.direct)
        status = self.status(tools)
        self.assertEqual('tor', status['network'])
        self.assertIn('tor_exit_mode', status)
        self.assertIn('tor_bootstrap_percent', status)

    def test_direct_status_says_direct_and_has_no_tor_fields(self):
        status = self.status(mcp.Tools(FakeCdp(), direct=True))
        self.assertEqual('direct', status['network'])
        self.assertNotIn('tor_exit_mode', status)
        self.assertNotIn('tor_bootstrap_percent', status)

    def test_direct_refuses_tor_tools_without_touching_the_browser(self):
        cdp = RecordingCdp()
        server = mcp.McpServer(mcp.Tools(cdp, direct=True))
        for name, arguments in (('davidium_new_identity', {}), ('davidium_connect', {}),
                                ('davidium_set_exit_country', {
                                    'mode': 'us'
                                })):
            result = call_tool(server, name, arguments)
            self.assertTrue(result['isError'], name)
            self.assertIn('direct (no-Tor) mode', result['content'][0]['text'])
        self.assertEqual([], cdp.calls)

    def test_tor_tools_work_by_default(self):
        tools = mcp.Tools(RecordingCdp())
        sent = []
        tools._settings_call = sent.append # pylint: disable=protected-access
        server = mcp.McpServer(tools)
        self.assertNotIn('isError', call_tool(server, 'davidium_new_identity', {}))
        self.assertNotIn('isError', call_tool(server, 'davidium_connect', {}))
        self.assertNotIn('isError', call_tool(server, 'davidium_set_exit_country', {'mode': 'us'}))
        self.assertEqual(3, len(sent))
        self.assertIn('davidiumConnect', sent[1])

    def test_exit_country_accepts_only_random_or_a_country(self):
        tools = mcp.Tools(RecordingCdp())
        sent = []
        tools._settings_call = sent.append # pylint: disable=protected-access
        server = mcp.McpServer(tools)
        self.assertNotIn('isError', call_tool(server, 'davidium_set_exit_country',
                                              {'mode': 'Random'}))
        for mode in ('auto', 'usa', '1x', ''):
            self.assertTrue(
                call_tool(server, 'davidium_set_exit_country', {'mode': mode})['isError'], mode)
        self.assertEqual(1, len(sent))

    def test_security_level_tool_is_not_a_tor_tool(self):
        tools = mcp.Tools(RecordingCdp(), direct=True)
        sent = []
        tools._settings_call = sent.append # pylint: disable=protected-access
        result = call_tool(mcp.McpServer(tools), 'davidium_set_security_level', {'level': 'safer'})
        self.assertNotIn('isError', result)
        self.assertEqual(1, len(sent))

    def test_instructions_and_descriptions_follow_the_mode(self):

        def init(tools):
            return mcp.McpServer(tools).handle(request('initialize', {}))['result']['instructions']

        def navigate_description(tools):
            listed = mcp.McpServer(tools).handle(request('tools/list'))['result']['tools']
            return next(t['description'] for t in listed if t['name'] == 'browser_navigate')

        self.assertEqual(mcp.INSTRUCTIONS, init(mcp.Tools(FakeCdp())))
        self.assertIn('Goes through Tor', navigate_description(mcp.Tools(FakeCdp())))
        self.assertIn('DIRECT', init(mcp.Tools(FakeCdp(), direct=True)))
        self.assertNotIn('Tor.', navigate_description(mcp.Tools(FakeCdp(), direct=True)))

    def test_direct_is_detected_from_the_browser_arguments_and_environment(self):
        # Exactly what the browser itself tests: --davidium-no-tor, or DAVIDIUM_TOR=0.
        self.assertFalse(mcp.is_direct_mode([], {}))
        self.assertFalse(mcp.is_direct_mode(['--no-first-run'], {'DAVIDIUM_TOR': '1'}))
        for value in ('', '00', 'false', ' 0', '0 '):
            self.assertFalse(mcp.is_direct_mode([], {'DAVIDIUM_TOR': value}), value)
        self.assertTrue(mcp.is_direct_mode([], {'DAVIDIUM_TOR': '0'}))
        self.assertTrue(mcp.is_direct_mode(['--davidium-no-tor']))
        self.assertTrue(mcp.is_direct_mode(['--davidium-no-tor=1']))
        # Chromium reads no switches after a bare --, and a look-alike is not the switch.
        self.assertFalse(mcp.is_direct_mode(['--', '--davidium-no-tor'], {}))
        self.assertFalse(mcp.is_direct_mode(['--davidium-no-tor-x', 'davidium-no-tor'], {}))

    def test_there_is_no_flag_that_turns_direct_mode_on(self):
        output = subprocess.run([sys.executable, mcp.__file__, '--help'],
                                capture_output=True,
                                text=True,
                                check=True).stdout
        self.assertNotIn('--direct', output)
        self.assertNotIn('--cdp-port', output)
        self.assertNotIn('DevToolsActivePort', output)


class HostCheckTest(unittest.TestCase):

    def test_host_header(self):
        for good in ('127.0.0.1:9251', 'localhost', 'localhost:1', '[::1]:9251', '[::1]'):
            self.assertTrue(mcp.is_loopback_host_header(good), good)
        for bad in ('', 'evil.example', 'evil.example:9251', '127.0.0.1.evil.example',
                    '10.0.0.5:9251'):
            self.assertFalse(mcp.is_loopback_host_header(bad), bad)
        self.assertTrue(mcp.is_loopback_host_header('davidium', {'davidium'}))

    def test_origin(self):
        self.assertTrue(mcp.is_loopback_origin('http://localhost:3000'))
        self.assertFalse(mcp.is_loopback_origin('https://evil.example'))
        self.assertFalse(mcp.is_loopback_origin('null'))


class HttpTest(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.token = 'test-token-123'
        handler = mcp.make_http_handler(make_server(), cls.token, {'davidium'})
        cls.httpd = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler)
        cls.port = cls.httpd.server_address[1]
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        cls.httpd.server_close()

    def post(self, body, headers=None, path='/mcp', token=True):
        connection = http.client.HTTPConnection('127.0.0.1', self.port, timeout=5)
        send = {'Content-Type': 'application/json'}
        if token:
            send['Authorization'] = f'Bearer {self.token}'
        send.update(headers or {})
        connection.request('POST', path, body=json.dumps(body), headers=send)
        response = connection.getresponse()
        data = response.read()
        connection.close()
        return response.status, data

    def test_authorized_request(self):
        status, data = self.post(request('tools/list'))
        self.assertEqual(200, status)
        self.assertTrue(json.loads(data)['result']['tools'])

    def test_notification_gets_202(self):
        status, _ = self.post(request('notifications/initialized', None, None))
        self.assertEqual(202, status)

    def test_missing_or_wrong_token(self):
        self.assertEqual(401, self.post(request('ping'), token=False)[0])
        self.assertEqual(401, self.post(request('ping'), {'Authorization': 'Bearer nope'})[0])
        self.assertEqual(401, self.post(request('ping'), {'Authorization': self.token})[0])

    def test_dns_rebinding_and_cross_site_are_refused(self):
        self.assertEqual(403, self.post(request('ping'), {'Host': 'evil.example'})[0])
        self.assertEqual(403, self.post(request('ping'), {'Origin': 'https://evil.example'})[0])
        self.assertEqual(200, self.post(request('ping'), {'Host': 'davidium:9251'})[0])

    def test_wrong_path_and_method(self):
        self.assertEqual(404, self.post(request('ping'), path='/other')[0])
        connection = http.client.HTTPConnection('127.0.0.1', self.port, timeout=5)
        connection.request('GET', '/mcp')
        self.assertEqual(405, connection.getresponse().status)

    def test_oversized_body(self):
        connection = http.client.HTTPConnection('127.0.0.1', self.port, timeout=5)
        connection.putrequest('POST', '/mcp')
        connection.putheader('Authorization', f'Bearer {self.token}')
        connection.putheader('Content-Length', str(mcp.MAX_BODY_BYTES + 1))
        connection.endheaders()
        self.assertEqual(413, connection.getresponse().status)


class TokenTest(unittest.TestCase):

    def test_created_private_and_reused(self):
        directory = tempfile.mkdtemp()
        try:
            path = os.path.join(directory, 'sub', 'token')
            first = mcp.load_or_create_token(path)
            self.assertGreaterEqual(len(first), 32)
            self.assertEqual(first, mcp.load_or_create_token(path))
            if os.name == 'posix':
                self.assertEqual(0, stat.S_IMODE(os.stat(path).st_mode) & 0o077)
        finally:
            shutil.rmtree(directory)


FAKE_BROWSER = r"""#!__PYTHON__
# A stand-in for the browser: speaks the --remote-debugging-pipe protocol on fds 3 and 4.
import json, os, signal, sys, time

LOG = os.environ['FAKE_BROWSER_LOG']
MODE = os.environ.get('FAKE_BROWSER_MODE', '')


def log(**fields):
    with open(LOG, 'a') as handle:
        handle.write(json.dumps(fields) + '\n')


fds = sorted(int(n) for n in os.listdir('/proc/self/fd') if int(n) > 2)
fds = [fd for fd in fds if os.path.exists('/proc/self/fd/%d' % fd)]
log(event='start', argv=sys.argv[1:], fds=fds, pid=os.getpid(), pgid=os.getpgrp(),
    tor=os.environ.get('DAVIDIUM_TOR'))
print('this line on stdout must not reach the MCP client', flush=True)
if MODE == 'stubborn':
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
else:
    signal.signal(signal.SIGTERM, lambda *_: (log(event='sigterm'), os._exit(0)))

pages = {}
sessions = {}
count = [0]


def send(message):
    os.write(4, json.dumps(message).encode() + b'\0')


def info(tid):
    return {'targetId': tid, 'type': 'page', 'title': 'title of ' + pages[tid], 'url': pages[tid]}


def handle(message):
    method, params, session = message['method'], message.get('params', {}), message.get('sessionId')
    reply = {'id': message['id']}
    if session:
        reply['sessionId'] = session
    if method == 'Browser.close':
        reply['result'] = {}
        send(reply)
        log(event='close')
        os._exit(0)
    if method == 'Test.crash':
        os._exit(7)
    if method == 'Target.getTargets':
        infos = [info(t) for t in pages] + [{'targetId': 'W', 'type': 'service_worker'}]
        reply['result'] = {'targetInfos': infos}
    elif method == 'Target.createTarget':
        count[0] += 1
        tid = 'T%d' % count[0]
        pages[tid] = params['url']
        reply['result'] = {'targetId': tid}
    elif method == 'Target.getTargetInfo':
        reply['result'] = {'targetInfo': info(params['targetId'])}
    elif method == 'Target.attachToTarget' and params['targetId'] not in pages:
        reply['error'] = {'code': -32602, 'message': 'No target with given id found'}
    elif method == 'Target.attachToTarget':
        sid = 'S' + params['targetId']
        sessions[sid] = params['targetId']
        send({'method': 'Target.attachedToTarget', 'params': {'sessionId': sid}})
        reply['result'] = {'sessionId': sid}
    elif method == 'Target.closeTarget':
        pages.pop(params['targetId'], None)
        for sid, tid in list(sessions.items()):
            if tid == params['targetId']:
                send({'method': 'Target.detachedFromTarget', 'params': {'sessionId': sid}})
                del sessions[sid]
        reply['result'] = {'success': True}
    elif method == 'Target.activateTarget':
        reply['result'] = {}
    elif session not in sessions:
        reply['error'] = {'code': -32001, 'message': 'Session with given id not found.'}
    elif method == 'Page.navigate':
        pages[sessions[session]] = params['url']
        reply['result'] = {'frameId': 'F'}
    elif method == 'Page.captureScreenshot':
        reply['result'] = {'data': 'iVBORw0KGgo='}
    elif method == 'Runtime.evaluate':
        expression = params['expression']
        url = pages[sessions[session]]
        if 'chrome.send(' in expression:
            log(event='chrome_send', expression=expression, url=url)
            value = True
        elif 'typeof window.__davidiumMarker' in expression:
            value = ['undefined', 'complete']
        elif expression == 'location.href':
            value = url
        elif expression.startswith('document.body ?'):
            value = 'text of ' + url
        else:
            value = None
        reply['result'] = {'result': {'type': 'object', 'value': value}}
    else:
        reply['result'] = {}
    send(reply)


buffer = b''
while True:
    try:
        chunk = os.read(3, 65536)
    except OSError:
        chunk = b''
    if not chunk:
        log(event='eof')
        if MODE == 'stubborn':
            time.sleep(600)
        sys.exit(0)
    buffer += chunk
    while b'\0' in buffer:
        raw, buffer = buffer.split(b'\0', 1)
        handle(json.loads(raw))
"""


def write_fake_browser(directory):
    path = os.path.join(directory, 'fake-browser')
    with open(path, 'w', encoding='utf-8') as handle:
        handle.write(FAKE_BROWSER.replace('__PYTHON__', sys.executable))
    os.chmod(path, 0o755)
    return path


def read_log(path):
    if not os.path.exists(path):
        return []
    with open(path, encoding='utf-8') as handle:
        return [json.loads(line) for line in handle if line.strip()]


def wait_for(condition, timeout=10):
    deadline = time.time() + timeout
    while time.time() < deadline:
        if condition():
            return True
        time.sleep(0.05)
    return False


def process_exists(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    # A zombie still answers; it counts as gone for these tests.
    try:
        with open(f'/proc/{pid}/stat', encoding='utf-8') as handle:
            return handle.read().rsplit(')', 1)[1].split()[0] != 'Z'
    except OSError:
        return False


class PipeCdpTest(unittest.TestCase):
    """The pipe client, against a thread that plays the browser."""

    def setUp(self):
        to_browser_read, self.to_browser_write = os.pipe()
        self.from_browser_read, from_browser_write = os.pipe()
        self.browser_read, self.browser_write = to_browser_read, from_browser_write
        self.closed = threading.Event()
        self.cdp = mcp.Cdp(self.from_browser_read, self.to_browser_write, self.closed.set)

    def tearDown(self):
        for descriptor in (self.to_browser_write, self.browser_read, self.browser_write,
                           self.from_browser_read):
            try:
                os.close(descriptor)
            except OSError:
                pass

    def read_message(self):
        data = b''
        while not data.endswith(b'\0'):
            data += os.read(self.browser_read, 1)
        return json.loads(data[:-1])

    def reply(self, message):
        os.write(self.browser_write, json.dumps(message).encode() + b'\0')

    def test_messages_are_json_ended_by_nul_in_both_directions(self):
        outcome = {}
        thread = threading.Thread(
            target=lambda: outcome.update(self.cdp.call('Browser.getVersion', {'a': 1})))
        thread.start()
        message = self.read_message()
        self.assertEqual({
            'id': message['id'],
            'method': 'Browser.getVersion',
            'params': {
                'a': 1
            }
        }, message)
        self.reply({'id': message['id'], 'result': {'product': 'x'}})
        thread.join(5)
        self.assertEqual({'product': 'x'}, outcome)

    def test_events_are_skipped_and_a_reply_split_over_reads_is_joined(self):
        outcome = {}
        thread = threading.Thread(target=lambda: outcome.update(self.cdp.call('M')))
        thread.start()
        message = self.read_message()
        data = json.dumps({'id': message['id'], 'result': {'big': 'x' * 300000}}).encode()
        self.reply({'method': 'Target.targetCreated', 'params': {}})
        os.write(self.browser_write, b'not json\0')
        os.write(self.browser_write, data[:100])
        time.sleep(0.1)
        os.write(self.browser_write, data[100:] + b'\0')
        thread.join(5)
        self.assertEqual(300000, len(outcome['big']))

    def test_errors_are_raised_and_sessions_are_flattened(self):
        results = []

        def work():
            try:
                self.cdp.on_target('T1', 'Page.navigate', {'url': 'u'})
            except mcp.McpError as error:
                results.append(str(error))

        thread = threading.Thread(target=work)
        thread.start()
        attach = self.read_message()
        self.assertEqual({'targetId': 'T1', 'flatten': True}, attach['params'])
        self.reply({'method': 'Target.attachedToTarget', 'params': {}})
        self.reply({'id': attach['id'], 'result': {'sessionId': 'S1'}})
        command = self.read_message()
        self.assertEqual('S1', command['sessionId'])
        self.reply({
            'id': command['id'],
            'sessionId': 'S1',
            'error': {
                'message': 'Session not found'
            }
        })
        thread.join(5)
        self.assertEqual(['Page.navigate: Session not found'], results)
        self.assertNotIn('T1', self.cdp._sessions) # pylint: disable=protected-access

    def test_detached_session_is_forgotten(self):
        self.cdp._sessions['T1'] = 'S1' # pylint: disable=protected-access
        self.reply({'method': 'Target.detachedFromTarget', 'params': {'sessionId': 'S1'}})
        self.assertTrue(wait_for(lambda: 'T1' not in self.cdp._sessions)) # pylint: disable=protected-access

    def test_timeout_and_loss_of_the_browser(self):
        with self.assertRaises(mcp.McpError) as caught:
            self.cdp.call('Slow', timeout=0.2)
        self.assertIn('timed out', str(caught.exception))
        errors = []
        thread = threading.Thread(target=lambda: errors.append(self._lost_call()))
        thread.start()
        self.read_message()
        os.close(self.browser_write) # The browser closes its end: end of file.
        thread.join(5)
        self.assertIn('browser connection lost', errors[0])
        self.assertTrue(self.closed.wait(5))
        with self.assertRaises(mcp.McpError):
            self.cdp.call('After')

    def _lost_call(self):
        try:
            self.cdp.call('Lost')
        except mcp.McpError as error:
            return str(error)
        return ''


class BrowserArgumentsTest(unittest.TestCase):
    """What the launcher accepts after --, and what it adds."""

    def test_ports_and_second_pipes_are_refused(self):
        for argument in ('--remote-debugging-port=0', '--remote-debugging-port=9222',
                         '--remote-debugging-address=0.0.0.0', '--remote-debugging-pipe',
                         '--remote-debugging-pipe=cbor', '-remote-debugging-port=1',
                         '--remote-debugging-io-pipes=3,4'):
            with self.assertRaises(mcp.McpError, msg=argument):
                mcp.check_browser_args(['--no-first-run', argument])

    def test_other_arguments_pass(self):
        mcp.check_browser_args([
            '--no-first-run', '--user-data-dir=/x', 'https://example.com/', '--',
            '--remote-debugging-port=0'
        ])
        mcp.check_browser_args([])

    def test_navigator_webdriver_stays_false(self):
        # --remote-debugging-pipe would make it true; the launcher turns that Blink feature off.
        self.assertEqual(['--disable-blink-features=AutomationControlled', '--a'],
                         mcp.browser_command_line(['--a']))
        self.assertEqual(['--disable-blink-features=Foo,AutomationControlled'],
                         mcp.browser_command_line(['--disable-blink-features=Foo']))
        self.assertEqual(['--disable-blink-features=AutomationControlled,Foo'],
                         mcp.browser_command_line(
                             ['--disable-blink-features=AutomationControlled,Foo']))
        self.assertEqual(
            ['--disable-blink-features=A', '--disable-blink-features=B,AutomationControlled'],
            mcp.browser_command_line(['--disable-blink-features=A', '--disable-blink-features=B']))
        self.assertEqual(
            ['--disable-blink-features=AutomationControlled', '--', '--disable-blink-features=X'],
            mcp.browser_command_line(['--', '--disable-blink-features=X']))

    def test_split_at_the_first_double_dash(self):
        self.assertEqual((['--a', 'b'], ['--c', '--', 'd']),
                         mcp.split_arguments(['--a', 'b', '--', '--c', '--', 'd']))
        self.assertEqual((['--a'], []), mcp.split_arguments(['--a']))

    def test_user_data_dir_from_arguments(self):
        self.assertEqual('/p', mcp.user_data_dir_from_args(['--no-first-run',
                                                            '--user-data-dir=/p']))
        self.assertIsNone(mcp.user_data_dir_from_args(['--user-data-dir', '/p']))
        self.assertIsNone(mcp.user_data_dir_from_args([]))


class LauncherTest(unittest.TestCase):
    """The real launcher process against the fake browser."""

    def setUp(self):
        self.directory = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.directory, True)
        self.browser = write_fake_browser(self.directory)
        self.log = os.path.join(self.directory, 'browser.log')
        self.processes = []
        self.addCleanup(self.cleanup_processes)

    def cleanup_processes(self):
        for process in self.processes:
            if process.poll() is None:
                process.kill()
            process.wait()
            for stream in (process.stdin, process.stdout, process.stderr):
                if stream:
                    stream.close()
        for event in read_log(self.log):
            if event.get('event') == 'start' and process_exists(event['pid']):
                os.kill(event['pid'], signal.SIGKILL)

    def launch(self, *arguments, env=None):
        environment = dict(os.environ, FAKE_BROWSER_LOG=self.log)
        environment.pop('DAVIDIUM_TOR', None)
        environment.update(env or {})
        process = subprocess.Popen( # pylint: disable=consider-using-with
            [sys.executable, mcp.__file__, '--browser', self.browser] + list(arguments),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=environment)
        self.processes.append(process)
        return process

    def started(self):
        self.assertTrue(wait_for(lambda: read_log(self.log)), 'the browser did not start')
        return read_log(self.log)[0]

    def rpc(self, process, method, params=None, request_id=1):
        process.stdin.write(json.dumps(request(method, params, request_id)) + '\n')
        process.stdin.flush()
        return json.loads(process.stdout.readline())

    def tool(self, process, name, **arguments):
        response = self.rpc(process, 'tools/call', {'name': name, 'arguments': arguments})
        return response['result']

    def text(self, result):
        self.assertFalse(result.get('isError'), result)
        return result['content'][0]['text']

    def test_browser_gets_the_pipe_on_fds_3_and_4_and_nothing_else(self):
        process = self.launch('--transport', 'stdio', '--user-data-dir', self.directory, '--',
                              '--no-first-run', 'about:blank')
        start = self.started()
        self.assertEqual([
            '--remote-debugging-pipe', '--disable-blink-features=AutomationControlled',
            f'--user-data-dir={self.directory}', '--no-first-run', 'about:blank'
        ], start['argv'])
        # Only the two pipe ends: no inherited sockets, files or other pipe ends.
        self.assertEqual([3, 4], start['fds'])
        # The browser is in its own process group, so it can be stopped with its helpers.
        self.assertEqual(start['pid'], start['pgid'])
        self.assertEqual(
            '2024-11-05',
            self.rpc(process, 'initialize',
                     {'protocolVersion': '2024-11-05'})['result']['protocolVersion'])

    def test_the_browsers_stdout_does_not_reach_the_mcp_client(self):
        process = self.launch('--transport', 'stdio')
        self.started()
        # The fake printed a line on stdout when it started. The first thing the client reads
        # must be the reply to its own request.
        response = self.rpc(process, 'ping')
        self.assertEqual({'jsonrpc': '2.0', 'id': 1, 'result': {}}, response)

    def test_tools_work_over_the_pipe(self):
        process = self.launch('--transport', 'stdio')
        self.started()
        opened = json.loads(self.text(self.tool(process, 'browser_new_tab', url='about:blank')))
        tab = opened['tab_id']
        self.assertEqual('title of about:blank <about:blank>', opened['page'])
        tabs = json.loads(self.text(self.tool(process, 'browser_list_tabs')))
        self.assertEqual([tab], [t['tab_id'] for t in tabs])
        navigated = self.text(
            self.tool(process,
                      'browser_navigate',
                      tab_id=tab,
                      url='https://example.com/',
                      timeout=5))
        self.assertEqual('title of https://example.com/ <https://example.com/>', navigated)
        self.assertEqual('text of https://example.com/',
                         self.text(self.tool(process, 'browser_get_text', tab_id=tab)))
        shot = self.tool(process, 'browser_screenshot', tab_id=tab)
        self.assertEqual('image', shot['content'][0]['type'])
        self.assertEqual('closed', self.text(self.tool(process, 'browser_close_tab', tab_id=tab)))
        self.assertEqual([], json.loads(self.text(self.tool(process, 'browser_list_tabs'))))
        # A tab that is gone is an error for the agent, not a crash of the server.
        self.assertTrue(self.tool(process, 'browser_get_text', tab_id=tab)['isError'])

    def test_scheme_checks_still_apply(self):
        process = self.launch('--transport', 'stdio')
        self.started()
        for tool, arguments in (('browser_new_tab', {
                'url': 'file:///etc/hostname'
        }), ('browser_navigate', {
                'tab_id': 'T1',
                'url': 'javascript:1'
        })):
            result = self.tool(process, tool, **arguments)
            self.assertTrue(result['isError'])
            self.assertIn('refusing to navigate to a', result['content'][0]['text'])

    def test_settings_controls_use_chrome_send_in_a_settings_tab(self):
        process = self.launch('--transport', 'stdio')
        self.started()
        self.text(self.tool(process, 'davidium_set_security_level', level='safer'))
        self.text(self.tool(process, 'davidium_set_exit_country', mode='de'))
        self.text(self.tool(process, 'davidium_new_identity'))
        self.text(self.tool(process, 'davidium_connect'))
        sent = [e for e in read_log(self.log) if e['event'] == 'chrome_send']
        self.assertEqual([
            "chrome.send('davidiumSetSecurityLevel', [1]); true",
            "chrome.send('davidiumSetExitMode', [\"de\"]); true",
            "chrome.send('davidiumNewCircuit'); true",
            "chrome.send('davidiumConnect'); true"
        ], [e['expression'] for e in sent])
        self.assertEqual({'chrome://settings/system'}, {e['url'] for e in sent})
        self.assertEqual([], json.loads(self.text(self.tool(process, 'browser_list_tabs'))))

    def test_read_only(self):
        process = self.launch('--transport', 'stdio', '--read-only')
        self.started()
        names = {t['name'] for t in self.rpc(process, 'tools/list')['result']['tools']}
        self.assertIn('browser_snapshot', names)
        self.assertNotIn('browser_click', names)
        self.assertNotIn('davidium_new_identity', names)

    def test_status_is_tor_by_default_and_direct_only_when_asked_for(self):

        def status(*extra, env=None):
            before = len(read_log(self.log))
            process = self.launch('--transport', 'stdio', '--', *extra, env=env)
            self.assertTrue(wait_for(lambda: len(read_log(self.log)) > before))
            result = json.loads(self.text(self.tool(process, 'davidium_status')))
            instructions = self.rpc(process, 'initialize', {})['result']['instructions']
            process.stdin.close()
            process.wait(timeout=20)
            return result, instructions

        result, instructions = status()
        self.assertEqual('tor', result['network'])
        self.assertNotIn('DIRECT', instructions)
        for extra, env in ((('--davidium-no-tor', ), None), ((), {'DAVIDIUM_TOR': '0'})):
            result, instructions = status(*extra, env=env)
            self.assertEqual('direct', result['network'])
            self.assertIn('DIRECT', instructions)
        result, _ = status(env={'DAVIDIUM_TOR': '1'})
        self.assertEqual('tor', result['network'])
        # The launcher never turns the mode on: the browser sees what the caller gave it.
        self.assertEqual({None, '0', '1'},
                         {e['tor']
                          for e in read_log(self.log) if e['event'] == 'start'})

    def test_status_reads_local_state_and_the_tor_log_of_the_profile(self):
        profile = os.path.join(self.directory, 'profile')
        os.makedirs(os.path.join(profile, 'davidium', 'tor'))
        with open(os.path.join(profile, 'Local State'), 'w', encoding='utf-8') as handle:
            json.dump({'davidium': {'security_level': 2, 'tor': {'exit_mode': 'de'}}}, handle)
        with open(os.path.join(profile, 'davidium', 'tor', 'notice.log'), 'w',
                  encoding='utf-8') as handle:
            handle.write('Bootstrapped 45% (loading)\n')
        process = self.launch('--transport', 'stdio', '--', f'--user-data-dir={profile}')
        result = json.loads(self.text(self.tool(process, 'davidium_status')))
        self.assertEqual('safest', result['security_level'])
        self.assertEqual('de', result['tor_exit_mode'])
        self.assertEqual(45, result['tor_bootstrap_percent'])

    def test_http_transport_needs_the_token(self):
        token_file = os.path.join(self.directory, 'run', 'token')
        process = self.launch('--port', '0', '--token-file', token_file, '--allow-host', 'davidium')
        line = process.stderr.readline()
        port = int(line.rsplit(':', 1)[1].split('/')[0])
        with open(token_file, encoding='utf-8') as handle:
            token = handle.read().strip()
        self.assertEqual(0, stat.S_IMODE(os.stat(token_file).st_mode) & 0o077)

        def post(headers):
            connection = http.client.HTTPConnection('127.0.0.1', port, timeout=20)
            connection.request('POST', '/mcp', json.dumps(request('tools/list')),
                               dict({'Content-Type': 'application/json'}, **headers))
            response = connection.getresponse()
            body = response.read()
            connection.close()
            return response.status, body

        self.assertEqual(401, post({})[0])
        self.assertEqual(401, post({'Authorization': 'Bearer wrong'})[0])
        self.assertEqual(403, post({'Authorization': f'Bearer {token}', 'Host': 'evil.example'})[0])
        self.assertEqual(200,
                         post({
                             'Authorization': f'Bearer {token}',
                             'Host': 'davidium:9251'
                         })[0])
        status, body = post({'Authorization': f'Bearer {token}'})
        self.assertEqual(200, status)
        self.assertIn('browser_snapshot', {t['name'] for t in json.loads(body)['result']['tools']})
        # Nothing but the pipe: the browser has no DevTools port, so nothing listens besides MCP.
        self.assertNotIn('remote-debugging-port', ' '.join(self.started()['argv']))

    def test_http_transport_requires_a_token_file(self):
        result = subprocess.run([sys.executable, mcp.__file__, '--browser', self.browser],
                                capture_output=True,
                                text=True,
                                check=False)
        self.assertEqual(2, result.returncode)
        self.assertIn('--token-file', result.stderr)
        self.assertEqual([], read_log(self.log))

    def test_bad_command_lines_are_refused_before_the_browser_starts(self):
        for arguments, message in (
            (['--transport', 'stdio', '--', '--remote-debugging-port=0'], 'owns the DevTools pipe'),
            (['--transport', 'stdio', '--', '--remote-debugging-pipe'], 'owns the DevTools pipe'),
            (['--transport', 'stdio', '--user-data-dir', '/a', '--',
              '--user-data-dir=/b'], 'differ'),
        ):
            result = subprocess.run([sys.executable, mcp.__file__, '--browser', self.browser] +
                                    arguments,
                                    capture_output=True,
                                    text=True,
                                    check=False)
            self.assertEqual(2, result.returncode, arguments)
            self.assertIn(message, result.stderr)
        for command in ([], ['--browser', os.path.join(self.directory,
                                                       'missing')], ['--browser', self.directory]):
            result = subprocess.run([sys.executable, mcp.__file__, '--transport', 'stdio'] +
                                    command,
                                    capture_output=True,
                                    text=True,
                                    check=False)
            self.assertEqual(2, result.returncode, command)
        self.assertEqual([], read_log(self.log))

    def test_the_server_exits_when_the_browser_exits(self):
        process = self.launch('--transport', 'stdio')
        pid = self.started()['pid']
        self.text(self.tool(process, 'browser_list_tabs'))
        os.kill(pid, signal.SIGTERM) # The browser quits by itself, as if the user closed it.
        self.assertEqual(0, process.wait(timeout=20))
        self.assertIn('the browser exited with status 0', process.stderr.read())

    def test_the_server_exits_with_the_status_of_a_crashed_browser(self):
        # Kill the fake browser from outside: the server notices and ends.
        process = self.launch('--transport', 'stdio')
        pid = self.started()['pid']
        os.kill(pid, signal.SIGKILL)
        self.assertEqual(128 + signal.SIGKILL, process.wait(timeout=20))
        self.assertIn('the browser exited with status 137', process.stderr.read())

    def test_the_browser_is_stopped_when_the_server_stops(self):
        for how in ('stdin', 'sigterm', 'sigint'):
            with self.subTest(how):
                if os.path.exists(self.log):
                    os.remove(self.log)
                process = self.launch('--transport', 'stdio')
                pid = self.started()['pid']
                self.assertTrue(process_exists(pid))
                if how == 'stdin':
                    process.stdin.close()
                else:
                    os.kill(process.pid, signal.SIGTERM if how == 'sigterm' else signal.SIGINT)
                self.assertEqual(0, process.wait(timeout=20))
                self.assertFalse(process_exists(pid), 'the browser is still running')
                self.assertIn('sigterm', [e['event'] for e in read_log(self.log)])

    def test_the_browser_sees_the_pipe_close_if_the_server_is_killed(self):
        process = self.launch('--transport', 'stdio')
        pid = self.started()['pid']
        process.kill()
        process.wait(timeout=10)
        self.assertTrue(wait_for(lambda: not process_exists(pid)), 'the browser did not exit')
        self.assertIn('eof', [e['event'] for e in read_log(self.log)])

    def test_a_browser_that_ignores_sigterm_is_killed(self):
        os.environ['FAKE_BROWSER_LOG'] = self.log
        self.addCleanup(os.environ.pop, 'FAKE_BROWSER_LOG', None)
        os.environ['FAKE_BROWSER_MODE'] = 'stubborn'
        self.addCleanup(os.environ.pop, 'FAKE_BROWSER_MODE', None)
        browser = mcp.Browser(self.browser, [])
        pid = self.started()['pid']
        self.assertEqual(browser.pid, pid)
        started = time.time()
        browser.stop(grace=0.5)
        self.assertTrue(browser.exited.is_set())
        self.assertEqual(128 + signal.SIGKILL, browser.status)
        self.assertLess(time.time() - started, 10)
        self.assertFalse(process_exists(pid))

    def test_a_browser_that_cannot_start_is_reported(self):
        broken = os.path.join(self.directory, 'broken')
        with open(broken, 'w', encoding='utf-8') as handle:
            handle.write('#!/nonexistent/interpreter\n')
        os.chmod(broken, 0o755)
        result = subprocess.run(
            [sys.executable, mcp.__file__, '--browser', broken, '--transport', 'stdio'],
            capture_output=True,
            text=True,
            check=False)
        self.assertEqual(1, result.returncode)
        self.assertIn('could not start', result.stderr)


@unittest.skipUnless(os.environ.get('DAVIDIUM_TEST_BROWSER'), 'set DAVIDIUM_TEST_BROWSER')
class BrowserTest(unittest.TestCase):
    """Drives a real browser through the launcher over stdio, like an agent would."""

    PAGE = (b'<!doctype html><title>T</title><input id=q name=q>'
            b'<button onclick="out.textContent=q.value">go</button><div id=out></div>')

    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.mkdtemp()

        class Page(http.server.BaseHTTPRequestHandler):

            def do_GET(self): # pylint: disable=invalid-name
                body = BrowserTest.PAGE
                if self.path == '/slow':
                    time.sleep(1.5) # Longer than the polling interval.
                    body = b'<!doctype html><title>Slow</title><p id=done>slow page loaded</p>'
                self.send_response(200)
                self.send_header('Content-Type', 'text/html')
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        cls.web = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Page)
        threading.Thread(target=cls.web.serve_forever, daemon=True).start()
        cls.url = f'http://127.0.0.1:{cls.web.server_address[1]}/'
        # The launcher starts the browser itself. DAVIDIUM_TEST_BROWSER_ARGS adds arguments
        # for the environment, for example --no-sandbox in a container without user namespaces.
        extra = os.environ.get('DAVIDIUM_TEST_BROWSER_ARGS', '').split()
        # Direct (no-Tor) mode: in Tor mode davidium sends loopback addresses through Tor
        # too, like Tor Browser, so the test page on 127.0.0.1 would not load.
        cls.server = subprocess.Popen( # pylint: disable=consider-using-with
            [
                sys.executable, mcp.__file__, '--transport', 'stdio', '--browser',
                os.environ['DAVIDIUM_TEST_BROWSER'], '--', '--headless=new',
                f'--user-data-dir={cls.directory}', '--no-first-run', '--disable-gpu'
            ] + extra + ['about:blank'],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            env=dict(os.environ, DAVIDIUM_TOR='0'),
            text=True)
        cls.next_id = 0

    @classmethod
    def tearDownClass(cls):
        cls.server.stdin.close() # The launcher stops the browser and exits.
        cls.server.wait(timeout=30)
        cls.server.stdout.close()
        cls.web.shutdown()
        cls.web.server_close()
        shutil.rmtree(cls.directory, ignore_errors=True)

    def tool(self, name, **arguments):
        type(self).next_id += 1
        message = request('tools/call', {'name': name, 'arguments': arguments}, self.next_id)
        self.server.stdin.write(json.dumps(message) + '\n')
        self.server.stdin.flush()
        result = json.loads(self.server.stdout.readline())['result']
        self.assertFalse(result.get('isError'), result)
        return result['content'][0]

    def test_type_click_read(self):
        tab = json.loads(self.tool('browser_new_tab', url=self.url)['text'])['tab_id']
        snapshot = json.loads(self.tool('browser_snapshot', tab_id=tab)['text'])
        field = next(e['ref'] for e in snapshot['elements'] if e['tag'] == 'input')
        button = next(e['ref'] for e in snapshot['elements'] if e['tag'] == 'button')
        self.tool('browser_type', tab_id=tab, ref=field, text='abc')
        self.tool('browser_type', tab_id=tab, ref=field, text='hello')
        self.tool('browser_click', tab_id=tab, ref=button)
        self.assertEqual('hello',
                         self.tool('browser_get_text', tab_id=tab, selector='#out')['text'])
        self.assertEqual('image', self.tool('browser_screenshot', tab_id=tab)['type'])
        self.tool('browser_close_tab', tab_id=tab)

    def test_the_page_does_not_see_an_automated_browser(self):
        tab = json.loads(self.tool('browser_new_tab', url=self.url)['text'])['tab_id']
        self.assertEqual(
            'false',
            self.tool('browser_evaluate', tab_id=tab, expression='navigator.webdriver')['text'])
        self.tool('browser_close_tab', tab_id=tab)

    def test_navigation_waits_for_the_new_page(self):
        # A new tab starts on an empty document that already counts as loaded, and
        # so does the old page during a navigation. Reading the page straight after
        # the call returns must still give the NEW page.
        tab = json.loads(self.tool('browser_new_tab', url=self.url + 'slow')['text'])['tab_id']
        self.assertEqual('slow page loaded', self.tool('browser_get_text', tab_id=tab)['text'])
        self.tool('browser_navigate', tab_id=tab, url=self.url)
        self.assertIn('go', self.tool('browser_get_text', tab_id=tab)['text'])
        self.tool('browser_navigate', tab_id=tab, url=self.url + 'slow')
        self.assertEqual('slow page loaded', self.tool('browser_get_text', tab_id=tab)['text'])
        self.tool('browser_close_tab', tab_id=tab)


if __name__ == '__main__':
    unittest.main()
