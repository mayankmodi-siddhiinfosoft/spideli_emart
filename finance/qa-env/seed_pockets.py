#!/usr/bin/env python3
"""The F17 wallet pockets test (APP-SPEC-F17-WALLET-POCKETS, section 10),
local emulators only. Run after seed.py and BEFORE seed_billers_regions.py,
so Kribi and India copy these settings (India in INR):
  - Douala's wallet settings get `pockets`, on, 5 pockets at most, moves
    from 100 to 500,000 XAF (minor units: XAF has no decimals).
Only the named fields change (an update mask), as the admin panel saves them."""
import urllib.parse

from seed import FS, NOW, REGION, call, enc


def patch(path, data):
    mask = '&'.join('updateMask.fieldPaths=' + urllib.parse.quote(k) for k in data)
    call('PATCH', f'{FS}/{path}?{mask}', {'fields': {k: enc(v) for k, v in data.items()}})


pockets = {'enabled': True, 'maxPockets': 5, 'minTransfer': {'XAF': 100}, 'maxTransfer': {'XAF': 500000}}
patch(f'finance_settings/{REGION}_wallet', {'pockets': pockets, 'updatedAt': NOW})
print('ok: pockets on in', REGION, '(5 at most; moves of 100 to 500,000 XAF)')
