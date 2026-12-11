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
    with open(path, encoding='utf-8', errors='replace') as log_file:
        text = log_file.read()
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
    """Summarize URLs, hosts, proxies, sockets, and DNS events from a net-log."""
    log = load_netlog(path)
    consts = log['constants']
    ev_types = {v: k for k, v in consts['logEventTypes'].items()}
    src_types = {v: k for k, v in consts['logSourceType'].items()}
    counts = {
        'urls': collections.Counter(),
        'hosts': collections.Counter(),
        'proxies': collections.Counter(),
        'sockets': collections.Counter(),
        'dns': collections.Counter(),
    }
    for event in log.get('events', []):
        etype = ev_types.get(event.get('type'), str(event.get('type')))
        params = event.get('params') or {}
        src = src_types.get(event.get('source', {}).get('type'), '?')
        if etype == 'URL_REQUEST_START_JOB' and 'url' in params:
            counts['urls'][(params.get('method', ''), params['url'])] += 1
        elif etype == 'REQUEST_ALIVE' and 'url' in params:
            counts['urls'][('alive', params['url'])] += 1
        elif etype in ('PROXY_RESOLUTION_SERVICE_RESOLVED_PROXY_LIST',
                       'PROXY_RESOLUTION_SERVICE') and 'proxy_info' in params:
            counts['proxies'][str(params['proxy_info'])] += 1
        elif etype in ('TCP_CONNECT_ATTEMPT', 'UDP_CONNECT', 'TCP_CONNECT'):
            addr = params.get('address') or params.get('address_list')
            if addr:
                counts['sockets'][(etype, str(addr))] += 1
        elif etype in ('HOST_RESOLVER_DNS_TASK', 'HOST_RESOLVER_MANAGER_JOB',
                       'HOST_RESOLVER_MANAGER_REQUEST',
                       'HOST_RESOLVER_SYSTEM_TASK') and ('host' in params
                                                         or 'dns_query_type' in params):
            counts['dns'][(etype, str(params.get('host', '')))] += 1
        elif etype in ('SOCKS5_CONNECT', 'SOCKS_CONNECT'):
            counts['hosts'][('socks', str(params.get('host', '')))] += 1
        if src == 'URL_REQUEST' and etype == 'URL_REQUEST_START_JOB':
            match = re.match(r'^[a-z-]+://([^/]+)', params.get('url', ''))
            if match:
                counts['hosts'][('url', match.group(1))] += 1
    return {
        'urls': sorted([list(k) + [v] for k, v in counts['urls'].items()]),
        'hosts': sorted([list(k) + [v] for k, v in counts['hosts'].items()]),
        'proxies': sorted([[k, v] for k, v in counts['proxies'].items()]),
        'sockets': sorted([list(k) + [v] for k, v in counts['sockets'].items()]),
        'dns': sorted([list(k) + [v] for k, v in counts['dns'].items()]),
    }


ADDR_RE = re.compile(r'(connect|sendto|sendmsg|sendmmsg)\((\d+), \{sa_family=(AF_\w+)'
                     r'(?:, sin6?_port=htons\((\d+)\))?'
                     r'(?:, (?:sin_addr=inet_addr\("([^"]+)"\)|inet_pton\(AF_INET6, "([^"]+)"'
                     r'|sun_path=(@?"[^"]*")|nl_pid=\d+))?')


def strace_summary(path):
    """Summarize connect/send syscalls and non-loopback inet targets from strace."""
    seen = collections.Counter()
    with open(path, encoding='utf-8', errors='replace') as trace_file:
        for line in trace_file:
            match = ADDR_RE.search(line)
            if not match:
                continue
            call, _fd, fam, port, ipv4, ipv6, unix = match.groups()
            if fam == 'AF_UNIX':
                target = unix or '?'
            elif fam in ('AF_INET', 'AF_INET6'):
                target = f'{ipv4 or ipv6}:{port}'
            else:
                target = fam
            seen[(call, fam, target)] += 1
    out = sorted([list(k) + [v] for k, v in seen.items()])
    non_local = [
        row for row in out if row[1] in ('AF_INET', 'AF_INET6') and not (row[2].startswith(
            '127.') or row[2].startswith('::1:') or row[2].startswith('::ffff:127.'))
    ]
    return {'calls': out, 'non_loopback_inet': non_local}


def main():
    """CLI entrypoint to summarize netlog and strace for a runtime check run."""
    run = sys.argv[1]
    result = {'run': run}
    try:
        result['netlog'] = netlog_summary(f'{run}/netlog.json')
    except (OSError, ValueError, KeyError) as err:
        result['netlog_error'] = repr(err)
    try:
        result['strace'] = strace_summary(f'{run}/strace.txt')
    except OSError as err:
        result['strace_error'] = repr(err)
    text = json.dumps(result, indent=1)
    if '--json' in sys.argv:
        with open(sys.argv[sys.argv.index('--json') + 1], 'w', encoding='utf-8') as out_file:
            out_file.write(text)
    print(text)


if __name__ == '__main__':
    main()
