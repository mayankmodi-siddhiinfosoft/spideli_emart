#!/usr/bin/env python3
"""Prints what the local test data says now, for checking the phone test of points
87 and 88: balances, the bookings' money fields, tasks and wallet rows."""
import json
import os
import sys
import urllib.request

from seed import FS, HERE


def get(path):
    req = urllib.request.Request(f'{FS}/{path}', headers={'Authorization': 'Bearer owner'})
    try:
        return json.load(urllib.request.urlopen(req))
    except Exception:
        return None


def dec(v):
    if 'nullValue' in v:
        return None
    for k in ('booleanValue', 'stringValue'):
        if k in v:
            return v[k]
    if 'integerValue' in v:
        return int(v['integerValue'])
    if 'doubleValue' in v:
        return v['doubleValue']
    if 'timestampValue' in v:
        return v['timestampValue'][:19]
    if 'arrayValue' in v:
        return [dec(x) for x in v['arrayValue'].get('values', [])]
    if 'mapValue' in v:
        return {k: dec(x) for k, x in v['mapValue'].get('fields', {}).items()}
    return str(v)


def fields(doc):
    return {k: dec(v) for k, v in (doc or {}).get('fields', {}).items()}


def listed(path):
    out, token = [], ''
    while True:
        d = get(f'{path}?pageSize=300' + (f'&pageToken={token}' if token else ''))
        out += (d or {}).get('documents', [])
        token = (d or {}).get('nextPageToken', '')
        if not token:
            return out


MONEY = ['status', 'payment_method', 'paymentStatus', 'hasTasks', 'taskPayment', 'tasksTotal', 'tasksDone', 'tasksCount', 'tasksPaid', 'tasksCredited', 'providerCredited', 'extraChargesCredited', 'providerCreditReversed',
         'workerId', 'cancelledBy', 'vendorCredited', 'productServiceCommission', 'productServiceCommissionType', 'productServiceCommissionValue', 'adminCommission']

uids = json.load(open(os.path.join(HERE, 'uids.json')))
print('balances:', {k: fields(get(f'users/{uids[k]}')).get('wallet_amount') for k in ('amina', 'paul', 'sam') if k in uids}, 'store:', fields(get('vendors/odqa_store')).get('wallet_amount'))
for b in sys.argv[1:] or ['odqa_tasks', 'odqa_prepaid', 'odqa_fixed', 'odqa_cancel']:
    coll = 'vendor_orders' if 'store' in b else 'provider_orders'
    f = fields(get(f'{coll}/{b}'))
    print(f'--- {b}:', {k: f[k] for k in MONEY if k in f})
    for t in listed(f'{coll}/{b}/tasks'):
        tf = fields(t)
        print('   task', {k: tf.get(k) for k in ('title', 'price', 'workerId', 'status', 'paid', 'paidMethod', 'doneBy', 'order')}, 'files', len(tf.get('files') or []), 'comments', [(c.get('role'), c.get('text')) for c in map(fields, listed(f"{coll}/{b}/tasks/{t['name'].rsplit('/', 1)[1]}/comments"))])
rows = [fields(d) for d in listed('wallet')]
for b in sys.argv[1:] or ['odqa_tasks', 'odqa_prepaid', 'odqa_fixed', 'odqa_cancel']:
    for r in sorted((r for r in rows if r.get('order_id') == b), key=lambda r: str(r.get('date'))):
        print(f'   wallet {b}:', r.get('transactionUser'), '+' if r.get('isTopUp') else '-', r.get('amount'), r.get('note'), r.get('payment_method'))
