#!/usr/bin/env python3
"""The F8 commissions test on a phone (local emulators only), as
APP-SPEC-F8's examples: 5 % on savings payouts, 2 % on investment
subscriptions and redemptions (the QA fund charges 1 %), 20 % brokerage on
insurance premiums. Also what the admin would have done before: Amina's
position in the QA fund (to ask for a redemption) and an active policy of hers
whose first premium is paid and second (10,000) is due. Run after seed.py."""
import datetime
import json
import os

from seed import FS, HERE, NOW, REGION, call, enc, put

uids = json.load(open(os.path.join(HERE, 'uids.json')))
amina = uids['amina']


def patch(path, fields):
    mask = '&'.join(f'updateMask.fieldPaths={k}' for k in fields)
    call('PATCH', f'{FS}/{path}?{mask}', {'fields': {k: enc(v) for k, v in fields.items()}})


patch(f'finance_settings/{REGION}_savings', {'commissionPercent': 5})
patch(f'finance_settings/{REGION}_investments', {'commission': {'subscriptionPercent': 2, 'redemptionPercent': 2}})
patch(f'finance_settings/{REGION}_insurance', {'brokeragePercent': 20})

put(f'investment_holdings/{amina}_qa_money_market', {
    'userId': amina, 'fundId': 'qa_money_market', 'fundName': 'Spideli Demo Money Market Fund', 'assetClass': 'money_market', 'currency': 'XAF',
    'units': 100.0, 'redeemableUnits': 100.0, 'investedAmount': 100000, 'currentValue': 105240, 'redeemableValue': 105240,
    'realizedGains': 0, 'unrealizedGains': 5240, 'valuedAt': NOW, 'updatedAt': NOW,
})

P = 'qa_policy_amina'
put(f'insurance_policies/{P}', {
    'id': P, 'userId': amina, 'quoteId': 'qa_quote_amina', 'productId': 'qa_health', 'productName': 'Family Health Cover (sample)', 'partnerName': 'Demo Insurer (test)',
    'category': 'health', 'currency': 'XAF', 'premium': 120000, 'frequency': 'monthly', 'installmentAmount': 10000, 'deductible': 10000,
    'coverages': [{'name': 'Hospital stay', 'description': 'Room and treatment', 'limit': 2000000}],
    'coverStart': NOW - datetime.timedelta(days=30), 'coverEnd': NOW + datetime.timedelta(days=335), 'termsVersion': 1,
    'signatureName': 'Amina Diallo', 'acceptedAt': NOW - datetime.timedelta(days=31), 'autoRenew': False, 'status': 'active',
    'brokeragePercent': 20, 'activatedAt': NOW - datetime.timedelta(days=30), 'regionId': REGION, 'createdAt': NOW - datetime.timedelta(days=31), 'updatedAt': NOW,
})
put(f'insurance_premiums/{P}_1', {
    'id': f'{P}_1', 'userId': amina, 'policyId': P, 'amount': 10000, 'currency': 'XAF', 'dueDate': NOW - datetime.timedelta(days=31), 'status': 'paid',
    'paidAt': NOW - datetime.timedelta(days=31), 'txId': 'tx_qa_premium_1', 'reference': 'SPF-QA-PREM1', 'payment': {'method': 'wallet'},
    'insurerShareTxId': 'tx_qa_admin_share_1', 'regionId': REGION, 'createdAt': NOW - datetime.timedelta(days=31), 'updatedAt': NOW,
})
put(f'insurance_premiums/{P}_2', {
    'id': f'{P}_2', 'userId': amina, 'policyId': P, 'amount': 10000, 'currency': 'XAF', 'dueDate': NOW + datetime.timedelta(days=2), 'status': 'due',
    'regionId': REGION, 'createdAt': NOW, 'updatedAt': NOW,
})
print('ok F8: savings 5 %, investments 2 %, brokerage 20 %, holding and policy for Amina')
