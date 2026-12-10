#!/usr/bin/env python3
"""Summarise one run_check.sh run: every network request the browser made
(net-log URL requests, sockets and DNS jobs) and every connect()/sendto() the
browser processes made (strace), so a traffic audit can list each one.

Usage: analyze_run.py RUN_DIR [--json OUT]
"""
import collections
import json
import re
import sys


def load_netlog(path):
    """Read a net-log file; a log cut off at exit still yields its events."""
    text = open(path, encoding='utf-8', errors='replace').read()
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        # The browser may stop before it writes the closing brackets.
        text = text.rstrip().rstrip(',')
        for end in (']}', '\n]}', '}]}'):
            try:
                return json.loads(text + end)
            except json.JSONDecodeError:
                continue
        raise


def netlog_summary(path):
    log = load_netlog(path)
    consts = log['constants']
    ev_types = {v: k for k, v in consts['logEventTypes'].items()}
    src_types = {v: k for k, v in consts['logSourceType'].items()}
    urls = collections.Counter()
    hosts = collections.Counter()
    proxies = collections.Counter()
    sockets = collections.Counter()
    dns = collections.Counter()
    for ev in log.get('events', []):
        etype = ev_types.get(ev.get('type'), str(ev.get('type')))
        params = ev.get('params') or {}
        src = src_types.get(ev.get('source', {}).get('type'), '?')
        if etype == 'URL_REQUEST_START_JOB' and 'url' in params:
            urls[(params.get('method', ''), params['url'])] += 1
        elif etype == 'REQUEST_ALIVE' and 'url' in params:
            urls[('alive', params['url'])] += 1
        elif etype in ('PROXY_RESOLUTION_SERVICE_RESOLVED_PROXY_LIST',
                       'PROXY_RESOLUTION_SERVICE') and 'proxy_info' in params:
            proxies[str(params['proxy_info'])] += 1
        elif etype in ('TCP_CONNECT_ATTEMPT', 'UDP_CONNECT', 'TCP_CONNECT'):
            addr = params.get('address') or params.get('address_list')
            if addr:
                sockets[(etype, str(addr))] += 1
        elif etype in ('HOST_RESOLVER_DNS_TASK', 'HOST_RESOLVER_MANAGER_JOB',
                       'HOST_RESOLVER_MANAGER_REQUEST',
                       'HOST_RESOLVER_SYSTEM_TASK') and (
                           'host' in params or 'dns_query_type' in params):
            dns[(etype, str(params.get('host', '')))] += 1
        elif etype == 'SOCKS5_CONNECT' or etype == 'SOCKS_CONNECT':
            hosts[('socks', str(params.get('host', '')))] += 1
        if src == 'URL_REQUEST' and etype == 'URL_REQUEST_START_JOB':
            m = re.match(r'^[a-z-]+://([^/]+)', params.get('url', ''))
            if m:
                hosts[('url', m.group(1))] += 1
    return {
        'urls': sorted([list(k) + [v] for k, v in urls.items()]),
        'hosts': sorted([list(k) + [v] for k, v in hosts.items()]),
        'proxies': sorted([[k, v] for k, v in proxies.items()]),
        'sockets': sorted([list(k) + [v] for k, v in sockets.items()]),
        'dns': sorted([list(k) + [v] for k, v in dns.items()]),
    }


ADDR_RE = re.compile(
    r'(connect|sendto|sendmsg|sendmmsg)\((\d+), \{sa_family=(AF_\w+)'
    r'(?:, sin6?_port=htons\((\d+)\))?'
    r'(?:, (?:sin_addr=inet_addr\("([^"]+)"\)|inet_pton\(AF_INET6, "([^"]+)"'
    r'|sun_path=(@?"[^"]*")|nl_pid=\d+))?')


def strace_summary(path):
    seen = collections.Counter()
    for line in open(path, encoding='utf-8', errors='replace'):
        m = ADDR_RE.search(line)
        if not m:
            continue
        call, _fd, fam, port, v4, v6, unix = m.groups()
        if fam == 'AF_UNIX':
            target = unix or '?'
        elif fam in ('AF_INET', 'AF_INET6'):
            target = f'{v4 or v6}:{port}'
        else:
            target = fam
        seen[(call, fam, target)] += 1
    out = sorted([list(k) + [v] for k, v in seen.items()])
    non_local = [
        row for row in out if row[1] in ('AF_INET', 'AF_INET6') and
        not (row[2].startswith('127.') or row[2].startswith('::1:') or
             row[2].startswith('::ffff:127.'))
    ]
    return {'calls': out, 'non_loopback_inet': non_local}


def main():
    run = sys.argv[1]
    result = {'run': run}
    try:
        result['netlog'] = netlog_summary(f'{run}/netlog.json')
    except (OSError, ValueError, KeyError) as e:
        result['netlog_error'] = repr(e)
    try:
        result['strace'] = strace_summary(f'{run}/strace.txt')
    except OSError as e:
        result['strace_error'] = repr(e)
    text = json.dumps(result, indent=1)
    if '--json' in sys.argv:
        open(sys.argv[sys.argv.index('--json') + 1], 'w',
             encoding='utf-8').write(text)
    print(text)


if __name__ == '__main__':
    main()
