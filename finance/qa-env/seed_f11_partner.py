#!/usr/bin/env python3
"""The F11 phase 3 test on a phone (local emulators only,
APP-SPEC-F11-PHASE3-PARTNER-FUNDS): a finance partner's fund with its own
Spideli commission (3 % in and out, the region keeps 2 %), Amina's position in
it (to redeem), and the partner's security, IPO and stock collection.

    python3 seed_f11_partner.py            # the partner's percentage set
    python3 seed_f11_partner.py --blank    # blanked in the admin: no commission

Run after seed.py."""
import datetime
import json
import os
import sys

from seed import FS, HERE, NOW, REGION, call, enc, put

uids = json.load(open(os.path.join(HERE, 'uids.json')))
amina = uids['amina']
PARTNER = {'partnerId': 'qa_partner_fedhen', 'partnerName': 'Fedhen Capital'}


def patch(path, fields):
    mask = '&'.join(f'updateMask.fieldPaths={k}' for k in fields)
    call('PATCH', f'{FS}/{path}?{mask}', {'fields': {k: enc(v) for k, v in fields.items()}})


if '--blank' in sys.argv:
    # The admin blanked the partner's percentage: the fund loses `commission`.
    call('PATCH', f'{FS}/investment_funds/qa_partner_fund?updateMask.fieldPaths=commission', {'fields': {}})
    print('qa_partner_fund: commission removed')
    sys.exit(0)

# The region's rate (F8): 2 % in and out; Markets shows stocks, IPOs,
# collections and news (point 75: the News tab was never on screen locally).
patch(f'finance_settings/{REGION}_investments', {'commission': {'subscriptionPercent': 2, 'redemptionPercent': 2}})
patch(f'finance_settings/{REGION}_intelligence', {'markets': {'enabled': True, 'stocks': True, 'ipos': True, 'collections': True, 'news': True}})

put('investment_funds/qa_partner_fund', {
    **PARTNER,
    'name': 'Fedhen Croissance Afrique',
    'manager': 'Fedhen Capital',
    'published': True,
    'status': 'open',
    'order': 2,
    'description': 'A partner fund for the QA environment (F11 phase 3). Not a real offer.',
    'objective': 'Long-term growth from Central African equities.',
    'assetClass': 'equities',
    'riskLevel': 5,
    'currency': 'XAF',
    'minInvestment': 10000,
    'minAdditional': 5000,
    'fees': {'subscriptionPercent': 1, 'managementPercent': 1.5, 'redemptionPercent': 0.5, 'performancePercent': 0},
    'navPerUnit': 1000.0,
    'navDate': NOW,
    'lockUpDays': 0,
    'settlementDays': 2,
    'redemption': {'allowed': True, 'partial': True},
    'terms': 'QA partner fund terms. Not a real offer.',
    'termsVersion': 1,
    'performance': {'ytd': 6.2, 'oneYear': 8.4},
    'eligibility': 'Verified Spideli customers (test).',
    # The partner's own Spideli commission (F11 phase 3).
    'commission': {'subscriptionPercent': 3, 'redemptionPercent': 3},
})

put(f'investment_holdings/{amina}_qa_partner_fund', {
    'userId': amina, 'fundId': 'qa_partner_fund', 'fundName': 'Fedhen Croissance Afrique', 'assetClass': 'equities', 'currency': 'XAF',
    'units': 50.0, 'redeemableUnits': 50.0, 'investedAmount': 50000, 'currentValue': 50000, 'redeemableValue': 50000,
    'realizedGains': 0, 'unrealizedGains': 0, 'valuedAt': NOW, 'updatedAt': NOW,
})

# The partner's market data (§3.4): no `source`, the partner publishes it.
put('market_securities/qa_sec_fedhen', {
    **PARTNER, 'published': True, 'type': 'stock', 'symbol': 'FEDH', 'name': 'Fedhen Holding SA', 'exchange': 'BVMAC',
    'country': 'CM', 'currency': 'XAF', 'sector': 'Financials', 'price': 12500, 'change': 150, 'changePercent': 1.21,
    'updatedAt': NOW, 'delayed': False,
})
put('ipo_listings/qa_ipo_fedhen', {
    **PARTNER, 'published': True, 'company': 'Fedhen Agro SA', 'symbol': 'FAGR', 'exchange': 'BVMAC', 'country': 'CM',
    'sector': 'Agriculture', 'currency': 'XAF', 'priceLow': 9000, 'priceHigh': 11000, 'status': 'upcoming',
    'openDate': NOW + datetime.timedelta(days=10), 'closeDate': NOW + datetime.timedelta(days=24), 'updatedAt': NOW,
})
put('stock_collections/qa_col_fedhen', {
    **PARTNER, 'published': True, 'title': 'Fedhen picks', 'summary': "The partner's selection of Central African stocks.",
    'theme': 'Central Africa', 'securityIds': ['qa_sec_fedhen'], 'riskLevel': 5, 'order': 1,
})
print('F11 partner fund, holding and market data seeded')
