"""Check real native synthetic JSON fixtures, optionally parse using pinned Xray.

No profile data, service, network capture, TUN start or administrator access.
"""
import argparse
import json
from pathlib import Path
import subprocess
import sys

from prepare_core import check_core

ROOT = Path(__file__).resolve().parent.parent
DNS = {'type': 'field', 'inboundTag': ['moonroad-tun'], 'network': 'tcp,udp',
       'port': '53,853', 'outboundTag': 'vpn'}
GUARD = {'action': 'block', 'network': 'tcp,udp', 'port': '53,853'}
# Expected ordered non-DNS rules, separate from the C++ implementation.
MODES = {
    'tls': ('full', [], []),
    'reality': ('full', [], []),
    'ws': ('full', [], []),
    'xhttp': ('full', [], []),
    'include': ('selective', [], ['192.0.2.0/24', '2001:db8::/32']),
    'domains': ('include', ['example.net'], []),
    'mixed': ('include', ['example.net'], ['1.1.1.1/32', '2001:db8::/32']),
    'wide': ('include', [], ['0.0.0.0/0']),
    'exclude': ('exclude', ['example.net'], ['192.0.2.0/24']),
    'exclude-ip': ('exclude', [], ['1.1.1.1/32', '9.9.9.9/32']),
    'exclude-domains': ('exclude', ['example.net'], []),
    'exclude-empty': ('exclude', [], []),
}


def need(ok, message):
    if not ok:
        raise ValueError(message)


def verify(cfg, name):
    mode, domains, ips = MODES[name]
    prefix = {'type': 'field', 'inboundTag': ['moonroad-tun']}
    need(len(cfg['inbounds']) == 1, 'one inbound required')
    tun = cfg['inbounds'][0]
    need(tun['tag'] == 'moonroad-tun' and tun['protocol'] == 'tun', 'TUN identity')
    s = tun['settings']
    need(s['autoOutboundsInterface'] == 'auto', 'outbound interface contract')
    need(s['autoSystemRoutingTable'] == (ips if mode == 'selective' else ['0.0.0.0/0', '::/0']), 'route plan')
    need(bool(tun.get('sniffing')) == bool(domains), 'domain sniff scope')
    if domains:
        need(tun['sniffing']['routeOnly'] is True, 'domain routeOnly')
    if mode == 'selective':
        need('dns' not in s and 'autoSystemWfpBlockLeak' not in s, 'selective DNS unchanged')
    else:
        need(s['dns'] == ['1.1.1.1', '9.9.9.9'], 'resolver contract')
        need(s['autoSystemWfpBlockLeak'] == ['dns', 'misconfigtun'], 'WFP contract')
    tags = [o['tag'] for o in cfg['outbounds']]
    if mode == 'full':
        need(tags == ['vpn'] and 'routing' not in cfg, 'full only VPN')
        return
    need(tags == (['direct', 'vpn'] if mode == 'selective' else ['vpn', 'direct']), 'default outbound')
    direct = next(o for o in cfg['outbounds'] if o['tag'] == 'direct')
    need(direct['protocol'] == 'freedom', 'direct protocol')
    need(direct.get('settings') == (None if mode == 'selective' else {'finalRules': [GUARD]}), 'direct destination-port guard')
    match, fallback = ('direct', 'vpn') if mode == 'exclude' else ('vpn', 'direct')
    expected = [] if mode == 'selective' else [DNS]
    if domains:
        expected.append(dict(prefix, domain=['domain:' + d for d in domains], outboundTag=match))
    if ips:
        expected.append(dict(prefix, ip=ips, outboundTag=match))
    expected.append(dict(prefix, network='tcp,udp', outboundTag=fallback))
    need(cfg['routing'] == {'domainStrategy': 'AsIs', 'rules': expected}, 'ordered routing rules')


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--fixture', required=True, type=Path)
    ap.add_argument('--pinned-core', action='store_true', help='also validate each config with the local pinned Windows core')
    args = ap.parse_args()
    exe = args.fixture.resolve(strict=True)
    core = ROOT / 'vendor/xray/windows'
    if args.pinned_core:
        lock = json.loads((ROOT / 'tools/core.lock.json').read_text(encoding='utf-8'))
        check_core(core, lock)
    for name in MODES:
        result = subprocess.run([str(exe), '--fixture', name], check=True, stdout=subprocess.PIPE, timeout=30)
        verify(json.loads(result.stdout), name)
        if args.pinned_core:
            # -test only: constructs and validates the config, does not start TUN.
            result = subprocess.run([str(core / 'xray.exe'), 'run', '-test', '-config', 'stdin:'],
                                    cwd=core, input=result.stdout, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, timeout=30)
            if result.returncode:
                print(result.stdout.decode('utf-8', errors='replace'), file=sys.stderr)
                raise ValueError(f'Pinned Xray rejected fixture {name}')
        print('PASS: DNS CONFIG', name)
    print(f'PASS: {len(MODES)} native JSON fixtures' + (' and pinned Xray configuration tests' if args.pinned_core else ' (core/runtime not exercised)'))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print('STOP: DNS CONFIG:', error, file=sys.stderr)
        sys.exit(1)
