#!/usr/bin/env python3
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
"""
Tests for davidium_mcp.py.

The protocol and HTTP security tests need nothing. The browser test drives a
real Chromium-based browser and only runs if DAVIDIUM_TEST_BROWSER points at
its executable.
"""

import http.client
import http.server
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import davidium_mcp as mcp  # pylint: disable=wrong-import-position


class FakeCdp:
    """Stands in for the DevTools connection."""

    def __init__(self):
        self.calls = []
        self._sessions = {}

    def call(self, method, params=None, session=None, timeout=30):
        self.calls.append((method, params))
        if method == 'Target.getTargets':
            return {'targetInfos': [{'targetId': 'T1', 'type': 'page', 'title': 'A', 'url': 'u'},
                                    {'targetId': 'W1', 'type': 'service_worker'}]}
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
        response = server.handle(request('tools/call', {'name': 'browser_click', 'arguments': {}}))
        self.assertEqual(-32602, response['error']['code'])

    def test_tool_argument_validation(self):
        server = make_server()
        result = server.handle(request('tools/call', {
            'name': 'browser_navigate',
            'arguments': {'tab_id': 'T1'}
        }))['result']
        self.assertTrue(result['isError'])
        result = server.handle(request('tools/call', {
            'name': 'browser_list_tabs',
            'arguments': {'bogus': 1}
        }))['result']
        self.assertTrue(result['isError'])

    def test_list_tabs_only_returns_pages(self):
        result = make_server().handle(request('tools/call', {
            'name': 'browser_list_tabs',
            'arguments': {}
        }))['result']
        tabs = json.loads(result['content'][0]['text'])
        self.assertEqual(['T1'], [t['tab_id'] for t in tabs])

    def test_navigate_refuses_local_schemes(self):
        for url in ('file:///etc/passwd', 'javascript:alert(1)', 'data:text/html,hi', 'ftp://x'):
            result = make_server().handle(request('tools/call', {
                'name': 'browser_navigate',
                'arguments': {'tab_id': 'T1', 'url': url}
            }))['result']
            self.assertTrue(result['isError'], url)

    def test_set_exit_country_validates_before_touching_the_browser(self):
        cdp = FakeCdp()
        server = mcp.McpServer(mcp.Tools(cdp))
        for bad in ('USA', '1x', "us'); alert(1); ('", ''):
            result = server.handle(request('tools/call', {
                'name': 'davidium_set_exit_country',
                'arguments': {'mode': bad}
            }))['result']
            self.assertTrue(result['isError'], bad)
        self.assertEqual([], cdp.calls)

    def test_security_level_validates(self):
        result = make_server().handle(request('tools/call', {
            'name': 'davidium_set_security_level',
            'arguments': {'level': 'paranoid'}
        }))['result']
        self.assertTrue(result['isError'])

    def test_locator_requires_ref_or_selector(self):
        with self.assertRaises(mcp.McpError):
            mcp._locator_js(None, None)  # pylint: disable=protected-access
        # The selector is JSON-escaped inside the script, so the quotes are escaped.
        locator = mcp._locator_js(7, None)  # pylint: disable=protected-access
        self.assertIn('data-davidium-ref=\\"7\\"', locator)
        self.assertEqual('document.querySelector("a b")',
                         mcp._locator_js(None, 'a b'))  # pylint: disable=protected-access


class RecordingCdp(FakeCdp):
    """A FakeCdp that can open tabs and navigate, and remembers every call."""

    def call(self, method, params=None, session=None, timeout=30):
        self.calls.append((method, params))
        if method == 'Target.createTarget':
            return {'targetId': 'NEW'}
        if method == 'Target.getTargetInfo':
            return {'targetInfo': {'title': 't', 'url': 'u'}}
        return super().call(method, params, session, timeout)

    def on_target(self, target_id, method, params=None, timeout=30):  # pylint: disable=unused-argument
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
            result = call_tool(mcp.McpServer(mcp.Tools(cdp)), 'browser_navigate',
                               {'tab_id': 'T1', 'url': url})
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
            result = call_tool(mcp.McpServer(mcp.Tools(cdp)), 'browser_new_tab',
                               {'url': url, 'timeout': 0})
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
        for url in ('https://example.com', 'http://example.com', 'about:blank',
                    'chrome://version'):
            cdp = RecordingCdp()
            result = call_tool(mcp.McpServer(mcp.Tools(cdp)), 'browser_navigate',
                               {'tab_id': 'T1', 'url': url, 'timeout': 0})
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
        for name, arguments in (('davidium_new_identity', {}),
                                ('davidium_set_exit_country', {'mode': 'us'})):
            result = call_tool(server, name, arguments)
            self.assertTrue(result['isError'], name)
            self.assertIn('direct (no-Tor) mode', result['content'][0]['text'])
        self.assertEqual([], cdp.calls)

    def test_tor_tools_work_by_default(self):
        tools = mcp.Tools(RecordingCdp())
        sent = []
        tools._settings_call = sent.append  # pylint: disable=protected-access
        server = mcp.McpServer(tools)
        self.assertNotIn('isError', call_tool(server, 'davidium_new_identity', {}))
        self.assertNotIn('isError', call_tool(server, 'davidium_set_exit_country', {'mode': 'us'}))
        self.assertEqual(2, len(sent))

    def test_security_level_tool_is_not_a_tor_tool(self):
        tools = mcp.Tools(RecordingCdp(), direct=True)
        sent = []
        tools._settings_call = sent.append  # pylint: disable=protected-access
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

    def test_direct_flag_exists_on_the_command_line(self):
        output = subprocess.run([sys.executable, mcp.__file__, '--help'], capture_output=True,
                                text=True, check=True).stdout
        self.assertIn('--direct', output)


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


@unittest.skipUnless(os.environ.get('DAVIDIUM_TEST_BROWSER'), 'set DAVIDIUM_TEST_BROWSER')
class BrowserTest(unittest.TestCase):
    """Drives a real browser over stdio, like an agent would."""

    PAGE = (b'<!doctype html><title>T</title><input id=q name=q>'
            b'<button onclick="out.textContent=q.value">go</button><div id=out></div>')

    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.mkdtemp()

        class Page(http.server.BaseHTTPRequestHandler):

            def do_GET(self):  # pylint: disable=invalid-name
                body = BrowserTest.PAGE
                if self.path == '/slow':
                    time.sleep(1.5)  # Longer than the polling interval.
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
        cls.browser = subprocess.Popen([
            os.environ['DAVIDIUM_TEST_BROWSER'], '--headless=new', '--remote-debugging-port=0',
            f'--user-data-dir={cls.directory}', '--no-first-run', '--disable-gpu', 'about:blank'
        ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        port_file = os.path.join(cls.directory, 'DevToolsActivePort')
        for _ in range(100):
            if os.path.exists(port_file):
                break
            time.sleep(0.2)
        cls.server = subprocess.Popen([
            sys.executable, mcp.__file__, '--transport', 'stdio', '--devtools-active-port-file',
            port_file
        ], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        cls.next_id = 0

    @classmethod
    def tearDownClass(cls):
        cls.server.stdin.close()
        cls.server.wait(timeout=10)
        cls.server.stdout.close()
        cls.browser.terminate()
        cls.browser.wait(timeout=10)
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
        self.assertEqual('hello', self.tool('browser_get_text', tab_id=tab, selector='#out')['text'])
        self.assertEqual('image', self.tool('browser_screenshot', tab_id=tab)['type'])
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
