#!/usr/bin/env python3
"""Adds On Demand and store test data to the QA environment (local emulators only),
for testing the Admin Product & Service Commission (client point 87) and task jobs
(point 88) on a phone. Run ./start.sh, then seed.py, then this.

Fictional people, same local password as seed.py. Amina (seed.py) is the customer.
    Paul Ngono   paul.ngono@spideli.test   provider
    Wendy Fotso  wendy.fotso@spideli.test  worker of Paul
    Yves Kamga   yves.kamga@spideli.test   worker of Paul
    Sam Eto      sam.eto@spideli.test      store owner

The section takes the current commission at 10% and this commission at 5%. The
store sets its own: 300 XAF, fixed. The service uses tasks. Orders record the rule
only, as placing does; crediting works out the amount. Bookings and orders:
    odqa_tasks    hourly, placed, nothing paid: a task job
    odqa_prepaid  fixed price, paid by wallet, placed: a task job, accept it first
    odqa_fixed    fixed price x 3, paid by wallet, placed: a fixed 200 XAF for each
    odqa_cancel   fixed price, paid by wallet, accepted and credited: to cancel
    odqa_store_1  store order of 2 items, takeaway, placed: the store's 300 XAF for each
"""

import datetime
import json
import os

from seed import DOUALA, FS, Geo, HERE, NOW, REGION, call, enc, put, sign_up

SECTION = 'odqa_ondemand'
STORE_SECTION = 'odqa_shop'
STORE = 'odqa_store'
LATER = NOW + datetime.timedelta(days=365)
EARLIER = NOW - datetime.timedelta(hours=1)
VAT = {'id': 'odqa_vat', 'title': 'VAT', 'tax': '10', 'type': 'percentage', 'enable': True, 'country': 'Cameroon'}
CURRENT = {'enable': True, 'type': 'percentage', 'commission': 10}
PLAN = {
    'id': 'odqa_plan', 'name': 'QA plan', 'description': '', 'type': 'free', 'price': '0', 'place': '1', 'isEnable': True,
    'expiryDay': '-1', 'itemLimit': '-1', 'orderLimit': '-1', 'createdAt': NOW,
    'features': {'chat': True, 'dineIn': False, 'qrCodeGenerate': False, 'restaurantMobileApp': True, 'ownerMobileApp': True},
}
PLAN_FIELDS = {'subscriptionPlanId': 'odqa_plan', 'subscription_plan': PLAN, 'subscriptionExpiryDate': LATER, 'subscriptionTotalOrders': '-1'}
ADDRESS = {
    'id': 'odqa_address', 'address': 'Rue Joss, Bonanjo', 'addressAs': 'Home', 'landmark': 'Near the Akwa roundabout', 'locality': 'Douala, Cameroon', 'isDefault': True,
    'location': {'latitude': DOUALA.lat, 'longitude': DOUALA.lng},
}


def geohash(lat, lng, precision=9):
    alphabet = '0123456789bcdefghjkmnpqrstuvwxyz'
    lat_range, lng_range = [-90.0, 90.0], [-180.0, 180.0]
    bits, code, even = 0, 0, True
    out = ''
    while len(out) < precision:
        rng, value = (lng_range, lng) if even else (lat_range, lat)
        mid = (rng[0] + rng[1]) / 2
        code = code * 2 + (1 if value >= mid else 0)
        rng[0 if value >= mid else 1] = mid
        even = not even
        bits += 1
        if bits == 5:
            out += alphabet[code]
            bits, code = 0, 0
    return out


G = {'geohash': geohash(DOUALA.lat, DOUALA.lng), 'geopoint': Geo(DOUALA.lat, DOUALA.lng)}


def person(uid, first, last, email, phone, role, **extra):
    return {
        'id': uid, 'email': email, 'firstName': first, 'lastName': last, 'profilePictureURL': '', 'fcmToken': '', 'countryCode': '+237', 'phoneNumber': phone,
        'createdAt': NOW, 'active': True, 'isActive': True, 'role': role, 'isDocumentVerify': True, 'regionId': REGION, 'regionIds': [REGION],
        'latitude': DOUALA.lat, 'longitude': DOUALA.lng, 'location': {'latitude': DOUALA.lat, 'longitude': DOUALA.lng}, 'g': G, **extra,
    }


def service(provider_uid, unit='Fixed', price='10000'):
    return {
        'id': 'odqa_service', 'title': 'Home painting', 'description': 'Painting, room by room', 'author': provider_uid, 'authorName': 'Paul Ngono', 'authorProfilePic': '',
        'sectionId': SECTION, 'categoryId': 'odqa_category', 'subCategoryId': '', 'price': price, 'disPrice': '0', 'priceUnit': unit, 'publish': True, 'photos': [],
        'address': 'Rue Joss, Bonanjo', 'latitude': DOUALA.lat, 'longitude': DOUALA.lng, 'g': G, 'phoneNumber': '650000404', 'reviewsCount': 0, 'reviewsSum': 0,
        'days': ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'], 'startTime': '00:00', 'endTime': '23:59', 'createdAt': NOW, 'tasksEnabled': True, **PLAN_FIELDS,
    }


def author(uid):
    return {
        'id': uid, 'firstName': 'Amina', 'lastName': 'Diallo', 'email': 'amina.diallo@spideli.test', 'phoneNumber': '650000101', 'countryCode': '+237', 'profilePictureURL': '',
        'fcmToken': '', 'role': 'customer', 'active': True, 'createdAt': NOW, 'shippingAddress': [ADDRESS],
    }


def booking(id_, customer, provider_uid, unit, status, method, paid, **extra):
    return {
        'id': id_, 'authorID': customer, 'author': author(customer), 'address': ADDRESS, 'createdAt': NOW, 'payment_method': method, 'paymentStatus': paid,
        'provider': service(provider_uid, unit), 'quantity': 1, 'sectionId': SECTION, 'status': status, 'scheduleDateTime': EARLIER, 'notes': '',
        'discount': '0', 'discountLabel': '', 'discountType': '', 'couponCode': '', 'otp': '432100', 'reason': '', 'workerId': '', 'extraCharges': '', 'extraChargesDescription': '',
        'adminCommission': '10', 'adminCommissionType': 'percentage', 'taxSetting': [VAT], 'platformFee': '0.0', 'platformTax': [], 'regionId': REGION,
        'productServiceCommissionType': 'percentage', 'productServiceCommissionValue': 5.0, **extra,
    }


def main():
    uids = json.load(open(os.path.join(HERE, 'uids.json')))
    amina = uids['amina']
    provider = sign_up('paul.ngono@spideli.test', 'Paul Ngono')
    worker = sign_up('wendy.fotso@spideli.test', 'Wendy Fotso')
    second_worker = sign_up('yves.kamga@spideli.test', 'Yves Kamga')
    owner = sign_up('sam.eto@spideli.test', 'Sam Eto')
    uids.update(paul=provider, wendy=worker, yves=second_worker, sam=owner)
    json.dump(uids, open(os.path.join(HERE, 'uids.json'), 'w'), indent=2)

    # Settings the apps read when they start and at checkout.
    put('settings/AdminProductServiceCommission', {'isEnabled': True})
    put('settings/document_verification_settings', {'isProviderVerification': False, 'isWorkerVerification': False, 'isStoreVerification': False, 'isDriverVerification': False})
    put('settings/walletSettings', {'isEnabled': True})
    put('settings/CODSettings', {'isEnabled': True})
    put('settings/stripeSettings', {'isEnabled': False, 'clientpublishableKey': 'pk_test_qa', 'stripeSecret': ''})
    for doc in ('payFastSettings', 'MercadoPago', 'paypalSettings', 'flutterWave', 'payStack', 'PaytmSettings', 'razorpaySettings', 'midtrans_settings', 'orange_money_settings', 'xendit_settings'):
        put(f'settings/{doc}', {'isEnabled': False, 'isEnable': False, 'enable': False})

    # The customer's wallet (not Finance): she pays tasks and balances from it.
    call('PATCH', f'{FS}/users/{amina}?updateMask.fieldPaths=wallet_amount&updateMask.fieldPaths=shippingAddress', {'fields': {'wallet_amount': enc(100000), 'shippingAddress': enc([ADDRESS])}})

    product_service = {'enable': True, 'type': 'percentage', 'commission': 5}
    section = {'isActive': True, 'color': '#0A84FF', 'sectionImage': '', 'nearByRadius': '5000', 'theme': 'theme_2', 'referralAmount': '0', 'regionIds': [REGION], 'adminCommision': CURRENT, 'productServiceCommission': product_service}
    put(f'sections/{SECTION}', {**section, 'id': SECTION, 'name': 'On Demand', 'serviceType': 'On-Demand Service', 'serviceTypeFlag': 'ondemand-service', 'order': 1})
    put(f'sections/{STORE_SECTION}', {**section, 'id': STORE_SECTION, 'name': 'Shop', 'serviceType': 'Multivendor Delivery Service', 'serviceTypeFlag': 'delivery-service', 'order': 2})
    put('provider_categories/odqa_category', {'id': 'odqa_category', 'title': 'Painting', 'sectionId': SECTION, 'level': 0, 'publish': True, 'image': ''})
    put('providers_services/odqa_service', service(provider))

    put(f'users/{provider}', person(provider, 'Paul', 'Ngono', 'paul.ngono@spideli.test', '650000404', 'provider', wallet_amount=100000, section_id=SECTION, **PLAN_FIELDS))
    put(f'providers_workers/{worker}', person(worker, 'Wendy', 'Fotso', 'wendy.fotso@spideli.test', '650000505', 'worker', wallet_amount=0, providerId=provider, online=True, address='Bonanjo, Douala', salary='0', section_id=SECTION))
    put(f'providers_workers/{second_worker}', person(second_worker, 'Yves', 'Kamga', 'yves.kamga@spideli.test', '650000707', 'worker', wallet_amount=0, providerId=provider, online=True, address='Akwa, Douala', salary='0', section_id=SECTION))
    put(f'users/{owner}', person(owner, 'Sam', 'Eto', 'sam.eto@spideli.test', '650000606', 'vendor', wallet_amount=200000, vendorID=STORE, section_id=STORE_SECTION, sectionId=STORE_SECTION, **PLAN_FIELDS))
    store = {
        'id': STORE, 'title': 'QA Store', 'description': 'Test store', 'author': owner, 'authorName': 'Sam Eto', 'authorProfilePic': '', 'section_id': STORE_SECTION, 'zoneId': 'qa_douala', 'regionId': REGION,
        'location': 'Rue Joss, Bonanjo', 'latitude': DOUALA.lat, 'longitude': DOUALA.lng, 'g': G, 'phonenumber': '650000606', 'countryCode': '+237', 'photo': '', 'photos': [], 'packagingCharge': '0', 'publish': True,
        'isOpen': True, 'isSelfDelivery': False, 'wallet_amount': 50000, 'createdAt': NOW, 'productServiceCommission': {'enable': True, 'type': 'fixed', 'commission': 300}, **PLAN_FIELDS,
    }
    put(f'vendors/{STORE}', store)

    put('provider_orders/odqa_tasks', booking('odqa_tasks', amina, provider, 'Hourly', 'Order Placed', '', True, hasTasks=True))
    put('provider_orders/odqa_prepaid', booking('odqa_prepaid', amina, provider, 'Fixed', 'Order Placed', 'wallet', True, hasTasks=True))
    put('provider_orders/odqa_fixed', booking('odqa_fixed', amina, provider, 'Fixed', 'Order Placed', 'wallet', True, quantity=3, productServiceCommissionType='fixed', productServiceCommissionValue=200.0))
    put('provider_orders/odqa_cancel', booking('odqa_cancel', amina, provider, 'Fixed', 'Order Accepted', 'wallet', True, newScheduleDateTime=EARLIER, providerCredited=True, productServiceCommission=500.0))
    # What accepting odqa_cancel credited: 11 000, less 1 000 and 500.
    for row, amount, top_up, note in (('a', 11000, True, 'Booking Amount'), ('b', 1000, False, 'Admin commission Deducted')):
        put(f'wallet/odqa_cancel_{row}', {'id': f'odqa_cancel_{row}', 'amount': amount, 'date': NOW, 'isTopUp': top_up, 'order_id': 'odqa_cancel', 'user_id': provider, 'payment_method': 'Wallet', 'payment_status': 'success', 'transactionUser': 'provider', 'serviceType': 'ondemand-service', 'note': note})
    put('wallet/pscommission_odqa_cancel', {'id': 'pscommission_odqa_cancel', 'amount': 500, 'date': NOW, 'isTopUp': False, 'order_id': 'odqa_cancel', 'user_id': provider, 'payment_method': 'Wallet', 'payment_status': 'success', 'transactionUser': 'provider', 'serviceType': 'ondemand-service', 'note': 'Admin Product & Service Commission Deducted'})

    put('vendor_orders/odqa_store_1', {
        'id': 'odqa_store_1', 'vendorID': STORE, 'vendor': store, 'author': author(amina), 'authorID': amina, 'address': ADDRESS, 'status': 'Order Placed', 'section_id': STORE_SECTION, 'createdAt': NOW,
        'takeAway': True, 'payment_method': 'wallet', 'discount': 0, 'specialDiscount': {'special_discount': 0, 'special_discount_label': 0, 'specialType': ''}, 'deliveryCharge': '0', 'tip_amount': '0', 'notes': '', 'couponCode': '', 'couponId': '',
        'taxScope': 'order', 'taxSetting': [VAT], 'driverDeliveryTax': [], 'packagingTax': [], 'platformTax': [], 'platformFee': '0.0', 'packagingChargeEnable': False, 'regionId': REGION, 'rejectedByDrivers': [],
        'products': [{'id': 'odqa_rice', 'name': 'Rice 5 kg', 'price': '5000', 'discountPrice': '0', 'quantity': 2, 'extras_price': '0', 'extras': [], 'photo': '', 'vendorID': STORE, 'category_id': '', 'taxSetting': []}],
        'adminCommission': '10', 'adminCommissionType': 'percentage', 'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 300.0,
    })
    print(json.dumps({'paul': provider, 'wendy': worker, 'yves': second_worker, 'sam': owner}))


if __name__ == '__main__':
    main()
