#!/usr/bin/env python3
"""Client point 111 (the green verified badge): verified and unverified people
and a store for a phone test of the .qa Customer app, on the local emulators
only. Run ./start.sh, then seed.py, then seed_ondemand.py, then this.

    Amina   customer, KYC basic (seed.py)        -> her own badge
    Jean    customer, KYC basic (seed.py)        -> badge as a transfer recipient
    Fatou   customer, no KYC (seed.py)           -> no badge
    Paul    provider, isDocumentVerify true      -> badge on the provider
    Wendy   worker of Paul, true                 -> badge on booking odqa_worker_job
    Yves    worker of Paul, false                -> no badge
    Sam     store owner, true; QA Store has NO isDocumentVerify of its own,
            so the store's badge comes from Sam (the owner fallback)
    Didier  driver, true, delivering odqa_store_2 -> badge on the driver card

Fictional people, same local-only password as seed.py.
    python3 seed_verified.py store-flag false   sets QA Store's own flag (live test)
    python3 seed_verified.py store-flag none    removes it again (owner fallback)
    python3 seed_verified.py kyc amina off|on   Amina's KYC fields off / back to basic
"""

import json
import os
import sys

from seed import FS, HERE, NOW, REGION, call, enc, put, sign_up
from seed_ondemand import ADDRESS, PLAN_FIELDS, STORE, STORE_SECTION, VAT, author, booking, person


def patch(path, fields):
    """Sets (or, with value None, removes) top-level fields of an existing document."""
    mask = '&'.join(f'updateMask.fieldPaths={k}' for k in fields)
    call('PATCH', f'{FS}/{path}?{mask}', {'fields': {k: enc(v) for k, v in fields.items() if v is not None}})


def uids():
    return json.load(open(os.path.join(HERE, 'uids.json')))


def main():
    u = uids()
    driver = sign_up('didier.essomba@spideli.test', 'Didier Essomba')
    u['didier'] = driver
    json.dump(u, open(os.path.join(HERE, 'uids.json'), 'w'), indent=2)

    patch(f"users/{u['paul']}", {'isDocumentVerify': True})
    patch(f"providers_workers/{u['wendy']}", {'isDocumentVerify': True})
    patch(f"providers_workers/{u['yves']}", {'isDocumentVerify': False})
    patch(f"users/{u['sam']}", {'isDocumentVerify': True})
    patch(f'vendors/{STORE}', {'isDocumentVerify': None})

    driver_doc = person(driver, 'Didier', 'Essomba', 'didier.essomba@spideli.test', '650000808', 'driver', wallet_amount=0, serviceType='delivery-service')
    put(f'users/{driver}', driver_doc)

    put('provider_orders/odqa_worker_job', booking('odqa_worker_job', u['amina'], u['paul'], 'Fixed', 'Order Assigned', 'wallet', True, workerId=u['wendy']))

    store = {
        'id': STORE, 'title': 'QA Store', 'author': u['sam'], 'authorName': 'Sam Eto', 'section_id': STORE_SECTION, 'location': 'Rue Joss, Bonanjo',
        'phonenumber': '650000606', 'countryCode': '+237', 'photo': '', 'regionId': REGION,
    }
    put('vendor_orders/odqa_store_2', {
        'id': 'odqa_store_2', 'vendorID': STORE, 'vendor': store, 'author': author(u['amina']), 'authorID': u['amina'], 'address': ADDRESS, 'status': 'In Transit',
        'section_id': STORE_SECTION, 'createdAt': NOW, 'takeAway': False, 'payment_method': 'wallet', 'discount': 0,
        'specialDiscount': {'special_discount': 0, 'special_discount_label': 0, 'specialType': ''}, 'deliveryCharge': '500', 'tip_amount': '0', 'notes': '',
        'couponCode': '', 'couponId': '', 'taxScope': 'order', 'taxSetting': [VAT], 'driverDeliveryTax': [], 'packagingTax': [], 'platformTax': [],
        'platformFee': '0.0', 'packagingChargeEnable': False, 'regionId': REGION, 'rejectedByDrivers': [], 'driverID': driver, 'driver': driver_doc,
        'products': [{'id': 'odqa_rice', 'name': 'Rice 5 kg', 'price': '5000', 'discountPrice': '0', 'quantity': 1, 'extras_price': '0', 'extras': [], 'photo': '', 'vendorID': STORE, 'category_id': '', 'taxSetting': []}],
        'adminCommission': '10', 'adminCommissionType': 'percentage', 'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 300.0,
    })
    print('seeded #111: Paul, Wendy verified; Yves not; QA Store via its owner Sam; Didier delivering odqa_store_2; Wendy on odqa_worker_job')


if __name__ == '__main__':
    if len(sys.argv) > 2 and sys.argv[1] == 'store-flag':
        patch(f'vendors/{STORE}', {'isDocumentVerify': {'true': True, 'false': False}.get(sys.argv[2])})
        print('QA Store isDocumentVerify =', sys.argv[2])
    elif len(sys.argv) > 3 and sys.argv[1] == 'kyc':
        on = sys.argv[3] == 'on'
        patch(f"users/{uids()[sys.argv[2]]}", {'kycLevel': 'basic' if on else '', 'kycStatus': 'approved' if on else ''})
        print(sys.argv[2], 'KYC', 'on' if on else 'off')
    else:
        main()
