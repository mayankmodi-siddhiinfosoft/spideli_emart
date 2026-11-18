#!/usr/bin/env python3
"""The F4 billers-per-region test (local emulators only): a second Finance
region, Kribi (QA), XAF, with the same Finance settings as Douala, and the
billers as the admin now writes them, each with a regionId (country and
currency from its region):
  Douala: City Power and Vision TV; one unpublished biller.
  Kribi:  City Water and Kribi Internet.
  none:   a demo biller without a region (shown nowhere, as on live).
  India (QA), INR, another country: India Power, in rupees (min 100.00).
Run after seed.py."""
import json
import urllib.request

from seed import FS, NOW, REGION, call, put

OTHER = 'qa_kribi'
put(f'regions/{OTHER}', {'id': OTHER, 'name': 'Kribi (QA)', 'code': 'CM', 'countryCode': 'CM', 'currencyId': 'qa_xaf', 'zoneIds': [], 'publish': True, 'financeEnabled': True})

# The same Finance settings as Douala, under Kribi's id.
q = {'structuredQuery': {'from': [{'collectionId': 'finance_settings'}]}}
req = urllib.request.Request(f'{FS}:runQuery', data=json.dumps(q).encode(), headers={'Authorization': 'Bearer owner', 'Content-Type': 'application/json'})
n = 0
for row in json.load(urllib.request.urlopen(req)):
    doc = row.get('document')
    if not doc or not doc['name'].split('/')[-1].startswith(REGION + '_'):
        continue
    module = doc['name'].split('/')[-1][len(REGION) + 1:]
    fields = dict(doc['fields'])
    fields['regionId'] = {'stringValue': OTHER}
    call('PATCH', f'{FS}/finance_settings/{OTHER}_{module}', {'fields': fields})
    n += 1

def biller(id_, region, **data):
    put(f'utility_billers/{id_}', {'country': 'CM', 'currency': 'XAF', 'published': True, **({'regionId': region} if region else {}), **data, 'updatedAt': NOW})

common_open = {'amountType': 'open', 'min': 1000, 'max': 500000, 'feePercent': 1, 'feeFixed': 0, 'feeMax': 2000}
biller('qa_power', REGION, name='City Power (Douala test biller)', category='electricity', order=1, accountLabel='Meter number', accountHint='11 digits on your meter', accountPattern='[0-9]{11}', **common_open)
biller('qa_tv', REGION, name='Vision TV packages (Douala test biller)', category='tv', order=2, amountType='packages', feePercent=0, accountLabel='Smart card number', accountPattern='[0-9]{10}',
       packages=[{'code': 'basic', 'name': 'Basic - 1 month', 'amount': 5000}, {'code': 'family', 'name': 'Family - 1 month', 'amount': 12000}])
biller('qa_gas_hidden', REGION, name='Douala Gas (unpublished)', category='gas', order=3, published=False, accountLabel='Customer number', **common_open)
biller('qa_water', OTHER, name='City Water (Kribi test biller)', category='water', order=1, amountType='due', max=300000, feeFixed=100, accountLabel='Contract number', accountPattern='[0-9]{8}')
biller('qa_net_kribi', OTHER, name='Kribi Internet (test biller)', category='internet', order=2, accountLabel='Customer number', accountPattern='[0-9]{6}', **common_open)
biller('qa_demo_noregion', None, name='Demo biller without a region', category='electricity', order=0, accountLabel='Account', **common_open)
# A region in another country and currency, as on live (India, INR).
INDIA = 'qa_india'
put('currencies/qa_inr', {'id': 'qa_inr', 'code': 'INR', 'name': 'Indian rupee', 'symbol': '₹', 'decimal_degits': 2, 'isActive': False, 'symbolAtRight': False})
put(f'regions/{INDIA}', {'id': INDIA, 'name': 'India (QA)', 'code': 'IN', 'countryCode': 'IN', 'currencyId': 'qa_inr', 'zoneIds': [], 'publish': True, 'financeEnabled': True})
req = urllib.request.Request(f'{FS}:runQuery', data=json.dumps(q).encode(), headers={'Authorization': 'Bearer owner', 'Content-Type': 'application/json'})
for row in json.load(urllib.request.urlopen(req)):
    doc = row.get('document')
    if not doc or not doc['name'].split('/')[-1].startswith(REGION + '_'):
        continue
    module = doc['name'].split('/')[-1][len(REGION) + 1:]
    raw = json.dumps(doc['fields']).replace('"XAF"', '"INR"')
    fields = json.loads(raw)
    fields['regionId'] = {'stringValue': INDIA}
    call('PATCH', f'{FS}/finance_settings/{INDIA}_{module}', {'fields': fields})
put('utility_billers/qa_power_in', {'country': 'IN', 'currency': 'INR', 'published': True, 'regionId': INDIA, 'name': 'India Power (test biller)', 'category': 'electricity',
                                    'order': 1, 'amountType': 'open', 'min': 10000, 'max': 5000000, 'feePercent': 1, 'feeFixed': 0, 'feeMax': 20000,
                                    'accountLabel': 'Consumer number', 'accountPattern': '[0-9]{10}', 'updatedAt': NOW})
print(f'ok: regions {OTHER} and {INDIA}, {n} settings copied each, 7 billers')
