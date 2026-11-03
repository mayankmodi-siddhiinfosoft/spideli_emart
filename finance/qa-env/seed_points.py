#!/usr/bin/env python3
"""Adds what the phone test of the client's points 77-103 needs (local emulators
only). Run ./start.sh, seed.py and seed_ondemand.py first, then this.

    settings/termsAndConditions, settings/privacyPolicy   the documents of point 103
    parcel, cab and rental sections                       their homes (points 78, 86)
    banner_items, position "bottom", in each section      point 86
    35 products in QA Store                               points 77, 79
    odqa_store_2   wallet-paid store order, placed        point 83: reject it
"""

import json
import os

from seed import HERE, NOW, REGION, put
from seed_ondemand import ADDRESS, SECTION, STORE, STORE_SECTION, VAT, author

PARCEL_SECTION = 'odqa_parcel'
CAB_SECTION = 'odqa_cab'
RENTAL_SECTION = 'odqa_rental'
CURRENT = {'enable': True, 'type': 'percentage', 'commission': 10}


def main():
    uids = json.load(open(os.path.join(HERE, 'uids.json')))
    amina = uids['amina']

    # What the sign-up rules and the apps' settings load read.
    put('settings/vendor', {'auto_approve_vendor': True, 'auto_approve_store': True, 'subscription_model': False, 'isEmployeeManagement': False})
    put('settings/provider', {'auto_approve_provider': True})
    put('settings/DriverNearBy', {'auto_approve_driver': True, 'driverRadios': '50', 'driverOrderAcceptRejectDuration': 60, 'selectedMapType': 'google', 'mapType': 'inappmap'})
    put('settings/globalSettings', {'app_store_color': '#0A84FF', 'app_customer_color': '#0A84FF', 'order_ringtone_url': '', 'defaultCountryCode': 'CM', 'isEnableAdsFeature': False})

    put('settings/termsAndConditions', {'terms_and_condition': '<h2>Test terms</h2><p>The terms and conditions of the local test environment.</p>'})
    put('settings/privacyPolicy', {'privacy_policy': '<h2>Test privacy</h2><p>The privacy policy of the local test environment.</p>'})

    common = {'isActive': True, 'color': '#0A84FF', 'sectionImage': '', 'nearByRadius': '5000', 'theme': 'theme_2', 'referralAmount': '0', 'regionIds': [REGION], 'adminCommision': CURRENT}
    put(f'sections/{PARCEL_SECTION}', {**common, 'id': PARCEL_SECTION, 'name': 'Parcel', 'serviceType': 'Parcel Delivery Service', 'serviceTypeFlag': 'parcel_delivery', 'order': 3})
    put(f'sections/{CAB_SECTION}', {**common, 'id': CAB_SECTION, 'name': 'Cab', 'serviceType': 'Cab Service', 'serviceTypeFlag': 'cab-service', 'rideType': 'ride', 'order': 4})
    put(f'sections/{RENTAL_SECTION}', {**common, 'id': RENTAL_SECTION, 'name': 'Rental', 'serviceType': 'Rental Service', 'serviceTypeFlag': 'rental-service', 'order': 5})
    put('parcel_categories/odqa_box', {'id': 'odqa_box', 'title': 'Box', 'image': '', 'publish': True, 'set_order': 1, 'sectionId': PARCEL_SECTION})
    put('parcel_weight/odqa_small', {'id': 'odqa_small', 'title': 'Up to 5 kg', 'delivery_charge': '1000', 'sectionId': PARCEL_SECTION, 'publish': True})

    for section in (SECTION, STORE_SECTION, PARCEL_SECTION, CAB_SECTION, RENTAL_SECTION):
        put(f'banner_items/foot_{section}', {'id': f'foot_{section}', 'title': 'Bottom banner', 'photo': '', 'position': 'bottom', 'sectionId': section, 'is_publish': True, 'set_order': 1, 'redirect_type': '', 'redirect_id': ''})

    put('vendor_categories/odqa_food', {'id': 'odqa_food', 'title': 'Groceries', 'photo': '', 'publish': True, 'section_id': STORE_SECTION, 'review_attributes': []})
    for n in range(1, 36):
        put(f'vendor_products/odqa_p{n:02d}', {
            'id': f'odqa_p{n:02d}', 'name': f'Product {n:02d}', 'description': f'Test product {n}', 'price': '1000', 'disPrice': '0', 'vendorID': STORE, 'categoryID': 'odqa_food',
            'section_id': STORE_SECTION, 'publish': True, 'quantity': -1, 'veg': True, 'nonveg': False, 'photo': '', 'photos': [], 'createdAt': NOW, 'takeawayOption': False, 'addOnsTitle': [], 'addOnsPrice': [],
            'item_attribute': None, 'product_specification': {}, 'calories': 0, 'grams': 0, 'proteins': 0, 'fats': 0, 'reviewsCount': 0, 'reviewsSum': 0, 'isWholesale': False,
        })

    store = {'id': STORE, 'title': 'QA Store', 'author': uids['sam'], 'section_id': STORE_SECTION, 'packagingCharge': '0'}
    put('vendor_orders/odqa_store_2', {
        'id': 'odqa_store_2', 'vendorID': STORE, 'vendor': store, 'author': author(amina), 'authorID': amina, 'address': ADDRESS, 'status': 'Order Placed', 'section_id': STORE_SECTION, 'createdAt': NOW,
        'takeAway': True, 'payment_method': 'wallet', 'discount': 0, 'specialDiscount': {'special_discount': 0, 'special_discount_label': 0, 'specialType': ''}, 'deliveryCharge': '0', 'tip_amount': '0', 'notes': '', 'couponCode': '', 'couponId': '',
        'taxScope': 'order', 'taxSetting': [VAT], 'driverDeliveryTax': [], 'packagingTax': [], 'platformTax': [], 'platformFee': '0.0', 'packagingChargeEnable': False, 'regionId': REGION, 'rejectedByDrivers': [],
        'products': [{'id': 'odqa_rice', 'name': 'Rice 5 kg', 'price': '5000', 'discountPrice': '0', 'quantity': 1, 'extras_price': '0', 'extras': [], 'photo': '', 'vendorID': STORE, 'category_id': '', 'taxSetting': []}],
        'adminCommission': '10', 'adminCommissionType': 'percentage', 'productServiceCommissionType': 'fixed', 'productServiceCommissionValue': 300.0,
    })
    put('wallet/debit_odqa_store_2', {'id': 'debit_odqa_store_2', 'amount': 5500, 'date': NOW, 'isTopUp': False, 'order_id': 'odqa_store_2', 'user_id': amina, 'payment_method': 'Wallet', 'payment_status': 'success', 'transactionUser': 'customer', 'note': 'Order Amount debited'})
    print('seeded')


if __name__ == '__main__':
    main()
