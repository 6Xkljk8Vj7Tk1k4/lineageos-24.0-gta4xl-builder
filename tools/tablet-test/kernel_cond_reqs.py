#!/usr/bin/env python3
"""kernel_cond_reqs.py MATRIX_XML KERNEL_CONFIG KERNEL_VERSION

The conditional kernel requirements of a framework compatibility matrix, checked against a
kernel configuration. "vintf" on the device stops at the first group of requirements that
fails; on this tablet that is the unconditional group (options left out on purpose), so the
groups with conditions are never looked at. Those hold, for arm64, CFI, Shadow Call Stack,
KFENCE and software PAN.

For every <kernel> fragment of the running kernel's series (4.19) that has conditions and
whose conditions all hold, prints one line per requirement that is not met, in vintf's words:
  Missing config CONFIG_X
  For config CONFIG_X, value = V but required W
"""
import re
import sys
import xml.etree.ElementTree as ET

matrix, config, kver = sys.argv[1:4]
series = '.'.join(kver.split('.')[:2])
have = {}
for line in open(config, errors='replace'):
    m = re.match(r'^(CONFIG_\w+)=(.*)$', line.strip())
    if m:
        have[m.group(1)] = m.group(2)


def met(key, want):
    """Does the configuration give key the value want (as the matrix writes it)?"""
    v = have.get(key)
    if want == 'n':
        return v is None
    if v is None:
        return False
    return v.strip('"') == want.strip('"')


for k in ET.parse(matrix).getroot().findall('kernel'):
    if '.'.join((k.get('version') or '').split('.')[:2]) != series:
        continue
    cond = [(c.findtext('key'), c.findtext('value')) for c in k.findall('conditions/config')]
    if not cond or not all(met(a, b) for a, b in cond):
        continue
    for c in k.findall('config'):
        key, want = c.findtext('key'), c.findtext('value')
        if met(key, want):
            continue
        if key in have:
            print('For config %s, value = %s but required %s' % (key, have[key], want))
        else:
            print('Missing config %s' % key)
