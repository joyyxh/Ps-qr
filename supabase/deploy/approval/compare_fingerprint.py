#!/usr/bin/env python3
"""Compare two schema_fingerprint.sql outputs (one 'class|object|hash' per line). Usage:
   compare_fingerprint.py expected.txt live.txt [--ignore-rowcount]
Prints objects only in expected (missing live), only in live (extra live), and objects whose hash differs.
Exit 0 only when identical."""
import sys
def load(p, ignore):
    d = {}
    for line in open(p, encoding='utf-8'):
        line = line.strip().strip('"')
        if not line or line.startswith('line'): continue
        parts = line.split('|')
        if len(parts) < 3: continue
        if ignore and parts[0] == 'rowcount': continue
        d[(parts[0], '|'.join(parts[1:-1]))] = parts[-1]
    return d
exp = load(sys.argv[1], '--ignore-rowcount' in sys.argv)
live = load(sys.argv[2], '--ignore-rowcount' in sys.argv)
missing = sorted(set(exp) - set(live)); extra = sorted(set(live) - set(exp))
changed = sorted(k for k in set(exp) & set(live) if exp[k] != live[k])
for k in missing: print('MISSING in live :', k[0], k[1])
for k in extra:   print('EXTRA in live   :', k[0], k[1])
for k in changed: print('DIFFERENT       :', k[0], k[1])
print(f'{len(exp)} expected, {len(live)} live, {len(missing)} missing, {len(extra)} extra, {len(changed)} different')
sys.exit(0 if not (missing or extra or changed) else 1)
