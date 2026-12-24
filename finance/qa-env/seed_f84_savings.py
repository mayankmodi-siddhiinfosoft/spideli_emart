#!/usr/bin/env python3
"""F84 (APP-SPEC-F84-SAVINGS-DEADLINE-COMMISSION) on a phone, local emulators
only: the spec's example rates in the QA region's savings settings, 1 % on
each payout, 5 % before a goal's deadline and 0.5 % from it.

  python3 seed_f84_savings.py on    # 1 %, 5 % before, 0.5 % after
  python3 seed_f84_savings.py off   # back to 5 % flat (seed_commissions.py), no deadline rates

Run after seed.py. The rates are copied onto a goal when it is created, so
goals made before keep theirs."""
import sys

from seed import FS, REGION, call, enc

mode = (sys.argv[1:] or ['on'])[0]
path = f'finance_settings/{REGION}_savings'
if mode == 'on':
    fields = {'commissionPercent': 1, 'commissionBeforeDeadlinePercent': 5, 'commissionAfterDeadlinePercent': 0.5}
    mask = '&'.join(f'updateMask.fieldPaths={k}' for k in fields)
    call('PATCH', f'{FS}/{path}?{mask}', {'fields': {k: enc(v) for k, v in fields.items()}})
    print(f'ok F84 on: {path} 1 %, 5 % before the deadline, 0.5 % from it')
elif mode == 'off':
    keep = {'commissionPercent': 5}
    mask = '&'.join(f'updateMask.fieldPaths={k}' for k in ['commissionPercent', 'commissionBeforeDeadlinePercent', 'commissionAfterDeadlinePercent'])
    call('PATCH', f'{FS}/{path}?{mask}', {'fields': {k: enc(v) for k, v in keep.items()}})
    print(f'ok F84 off: {path} 5 % flat, no deadline rates')
else:
    sys.exit('usage: seed_f84_savings.py on|off')
