#!/usr/bin/env python3
"""Fill the ledger-aware S1 rollback template (deploy/full_chain/ledger_aware_rollback/*.tmpl.sql).
usage: fill_template.py <expected-role> <output.sql>   (reads ledger_baseline.csv next to this file)
Test data only: the baseline ledger here is the staging ledger of 2026-12-06 before S1."""
import hashlib, os, sys
here = os.path.dirname(os.path.abspath(__file__))
role, out = sys.argv[1], sys.argv[2]
rows = sorted(tuple(l.strip().split(',')) for l in open(os.path.join(here, 'ledger_baseline.csv')) if l.strip())
vals = ','.join("('%s','%s')" % r for r in rows)
sha = hashlib.sha256(','.join(v + ':' + n for v, n in rows).encode()).hexdigest()
pairs = "('20261203141000','licence_foundation'),('20261203142000','licence_admin_rpcs'),('20261203143000','licence_admin_read_rpcs')"
t = open(os.path.join(here, '..', '..', 'deploy', 'full_chain', 'ledger_aware_rollback', 'rollback_s1_ledger_aware.v5.tmpl.sql')).read()
for k, v in {'<<EXPECTED_ROLE>>': role, '<<BASELINE_ROWS>>': vals, '<<BASELINE_COUNT>>': str(len(rows)),
             '<<BASELINE_SHA256>>': sha, '<<S1_PAIRS>>': pairs}.items():
    t = t.replace(k, v)
assert '<<' not in t, 'unfilled placeholder'
open(out, 'w').write(t)
