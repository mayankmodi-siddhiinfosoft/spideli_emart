# Writes the four hosted gateways' settings documents in the live Firestore
# (project spideli-870b0), the way the admin panel writes Stripe's and the
# others' (.claude/PAYMENT-GATEWAYS-CONTRACT.md, section 2):
#   settings/mycoolpay_settings, settings/mypvit_settings,
#   settings/sebpay_cm_settings, settings/sebpay_gn_settings
# The apps read them like every other gateway (FireStoreUtils.getPaymentSettingsData)
# and call the providers with the keys they hold.
#
# The KEYS ARE NOT IN THIS FILE: they are read from a local file you fill in
# yourself, .qa/gateway_keys.json (the .qa folder is never committed). Make it
# from the example the first run writes, put each account's keys in it, and
# set "enable": true only for a gateway that is ready.
#
# MERGE, never destroy: only the fields in the keys file are written; a key
# already in Firestore is left as it is unless you pass --overwrite. A gateway
# with no keys in the file is not touched. DRY RUN by default (prints what it
# would write, keys masked); writes only with --apply.
#
#   python3 .claude/seed_gateway_settings.py                 # show what it would write
#   python3 .claude/seed_gateway_settings.py --apply         # write it
#   python3 .claude/seed_gateway_settings.py --apply --overwrite   # also replace keys already set
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

KEY = 'AIzaSyDzPw53B4IC7ghgwjSdng4FmBg860V9zPs'  # the apps' public web API key (as seed_finance_config.py)
BASE = 'https://firestore.googleapis.com/v1/projects/spideli-870b0/databases/(default)/documents'
APPLY = '--apply' in sys.argv
OVERWRITE = '--overwrite' in sys.argv
HERE = os.path.dirname(os.path.abspath(__file__))
KEYS_FILE = os.path.join(HERE, '..', '.qa', 'gateway_keys.json')

# The public fields each document starts with, and the key fields it takes.
GATEWAYS = {
    'mycoolpay_settings': {
        'base': {'name': 'MyCoolPay', 'countryCode': 'CM', 'isSandbox': False, 'enable': False, 'regionIds': []},
        'keys': ['publicKey', 'privateKey'],
        'optional': ['returnUrl', 'image'],
    },
    'mypvit_settings': {
        'base': {'name': 'MyPVIT', 'countryCode': 'GA', 'isSandbox': True, 'enable': False, 'regionIds': [], 'ownerCharge': 'MERCHANT'},
        'keys': ['accountCode', 'password', 'secretCode', 'linkCode', 'statusCode', 'callbackCode', 'successRedirectCode', 'failedRedirectCode'],
        'optional': ['ownerCharge', 'service', 'baseUrl', 'returnUrl', 'image'],
    },
    'sebpay_cm_settings': {
        'base': {'name': 'Sebpay', 'countryCode': 'CM', 'isSandbox': False, 'enable': False, 'regionIds': []},
        'keys': ['publicKey', 'secretKey'],
        'optional': ['baseUrl', 'callbackUrl', 'returnUrl', 'image'],
    },
    'sebpay_gn_settings': {
        'base': {'name': 'Sebpay', 'countryCode': 'GN', 'isSandbox': False, 'enable': False, 'regionIds': []},
        'keys': ['publicKey', 'secretKey'],
        'optional': ['baseUrl', 'callbackUrl', 'returnUrl', 'image'],
    },
}

SECRET_FIELDS = {'privateKey', 'password', 'secretKey'}


def example():
    out = {}
    for doc, g in GATEWAYS.items():
        out[doc] = {'enable': False, 'isSandbox': g['base']['isSandbox'], **{k: '' for k in g['keys']}}
    return out


def to_value(v):
    if isinstance(v, bool):
        return {'booleanValue': v}
    if isinstance(v, int):
        return {'integerValue': str(v)}
    if isinstance(v, float):
        return {'doubleValue': v}
    if isinstance(v, list):
        return {'arrayValue': {'values': [to_value(x) for x in v]}} if v else {'arrayValue': {}}
    if v is None:
        return {'nullValue': None}
    return {'stringValue': str(v)}


def from_value(v):
    if 'stringValue' in v:
        return v['stringValue']
    if 'booleanValue' in v:
        return v['booleanValue']
    if 'integerValue' in v:
        return int(v['integerValue'])
    if 'doubleValue' in v:
        return v['doubleValue']
    if 'arrayValue' in v:
        return [from_value(x) for x in v['arrayValue'].get('values', [])]
    return None


def request(method, url, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read() or b'{}')
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b'{}')


def mask(field, value):
    if field in SECRET_FIELDS or field.endswith('Key'):
        s = str(value)
        return (s[:4] + '…' + s[-2:]) if len(s) > 8 else '••••'
    return value


def main():
    if not os.path.exists(KEYS_FILE):
        os.makedirs(os.path.dirname(KEYS_FILE), exist_ok=True)
        with open(KEYS_FILE, 'w') as f:
            json.dump(example(), f, indent=2)
        print(f'Wrote an empty keys file: {os.path.normpath(KEYS_FILE)}')
        print('Fill in each account\'s keys (copied from the providers\' dashboards), then run this again.')
        return
    keys = json.load(open(KEYS_FILE))
    for doc, g in GATEWAYS.items():
        given = {k: v for k, v in (keys.get(doc) or {}).items() if v not in ('', None)}
        if not any(k in given for k in g['keys']):
            print(f'- {doc}: no keys in the file, not touched')
            continue
        missing = [k for k in g['keys'] if k not in given]
        status, current = request('GET', f'{BASE}/settings/{doc}?key={KEY}')
        existing = {k: from_value(v) for k, v in current.get('fields', {}).items()} if status == 200 else {}
        fields = {}
        for k, v in g['base'].items():
            if k not in existing:
                fields[k] = v
        for k in ['enable', 'isSandbox', *g['optional']]:
            if k in given:
                fields[k] = given[k]
        for k in g['keys']:
            if k in given and (OVERWRITE or k not in existing or existing.get(k) in ('', None)):
                fields[k] = given[k]
            elif k in given:
                print(f'  {doc}.{k}: already set in Firestore, kept (use --overwrite to replace)')
        shown = {k: mask(k, v) for k, v in fields.items()}
        print(f'- {doc}: {"create" if status != 200 else "update"} {json.dumps(shown, ensure_ascii=False)}')
        if missing:
            print(f'  missing in the file: {", ".join(missing)} (the gateway refuses payments until they are set)')
        if not APPLY or not fields:
            continue
        mask_params = '&'.join(f'updateMask.fieldPaths={urllib.parse.quote(k)}' for k in fields)
        status, res = request('PATCH', f'{BASE}/settings/{doc}?key={KEY}&{mask_params}', {'fields': {k: to_value(v) for k, v in fields.items()}})
        print(f'  written: HTTP {status}' + ('' if status == 200 else f' {res.get("error", {}).get("message", "")}'))
    if not APPLY:
        print('\nDry run: nothing written. Run again with --apply to write.')


if __name__ == '__main__':
    main()
