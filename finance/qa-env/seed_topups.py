#!/usr/bin/env python3
"""The F14 website top-up test (APP-SPEC-F14-FINANCE-TOPUP-GATEWAYS), local
emulators only. Run after seed.py and seed_billers_regions.py (Kribi XAF,
India INR). Only the gateways' public switches and regions are written:
no keys or secrets (the website keeps those).

  mycoolpay  on, every region (regionIds empty)  -> offered in XAF regions
  mypvit     on, Douala only                     -> offered in Douala only
  sebpay_cm  on through `enable`, Douala only    -> offered in Douala only
  sebpay_gn  on, every region                    -> listed, but takes GNF only
  pispi      off                                 -> never listed

Douala's wallet settings (seed.py) offer deposits by mobile money and card,
500 to 2,000,000 XAF."""
from seed import NOW, put

GATEWAYS = {
    'mycoolpay_settings': {'isEnabled': True, 'regionIds': []},
    'mypvit_settings': {'isEnabled': True, 'regionIds': ['qa_douala']},
    'sebpay_cm_settings': {'enable': True, 'regionIds': ['qa_douala']},
    'sebpay_gn_settings': {'isEnabled': True, 'regionIds': []},
    'pispi_settings': {'isEnabled': False, 'regionIds': []},
}
for doc, data in GATEWAYS.items():
    put(f'settings/{doc}', {**data, 'updatedAt': NOW})
print('ok: 5 gateway switches (no keys):', ', '.join(f"{d.split('_settings')[0]}={'on' if (v.get('isEnabled') or v.get('enable')) else 'off'}{v['regionIds'] or ''}" for d, v in GATEWAYS.items()))
