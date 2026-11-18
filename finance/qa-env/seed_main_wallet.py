#!/usr/bin/env python3
"""The F6 main wallet test (APP-SPEC-F6-MAIN-WALLET-TRANSFER, section 6),
local emulators only. Run after seed.py and BEFORE seed_billers_regions.py,
so Kribi and India copy these settings (India in INR):
  - Douala's wallet settings get `mainWallet`, both directions on, min 500
    and max 500,000 XAF (minor units: XAF has no decimals);
  - Amina has 10,000 XAF in her main wallet (`users.wallet_amount`).
Only the named fields change (an update mask), as the admin panel saves them."""
import urllib.parse

from seed import FS, NOW, REGION, call, enc
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
uids = json.load(open(os.path.join(HERE, 'uids.json')))


def patch(path, data):
    mask = '&'.join('updateMask.fieldPaths=' + urllib.parse.quote(k) for k in data)
    call('PATCH', f'{FS}/{path}?{mask}', {'fields': {k: enc(v) for k, v in data.items()}})


both = {'enabled': True, 'min': {'XAF': 500}, 'max': {'XAF': 500000}}
patch(f'finance_settings/{REGION}_wallet', {'mainWallet': {'toFinance': both, 'toMain': both}, 'updatedAt': NOW})
patch(f"users/{uids['amina']}", {'wallet_amount': 10000})
print('ok: mainWallet on in', REGION, '(500 to 500,000 XAF both ways); amina main wallet 10,000 XAF')
