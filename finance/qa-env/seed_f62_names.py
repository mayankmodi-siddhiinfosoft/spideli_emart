#!/usr/bin/env python3
"""The F62 test on a phone (local emulators only, APP-SPEC-F62-NAMES-EN-FR):
English and French names on the sections, two service groups and the
services, as the admin now saves them (`names: {en, fr}` next to `name`).

- Sections: Carpool "Covoiturage", Electronics "Électronique", Parcel "Colis",
  Fashion with a BLANK French name (English in every language), and a new
  on-demand section "Home Services" / "Services à domicile" for the Provider.
- Groups: "Transport & Delivery" / "Transport et livraison" (Carpool,
  Parcel) and "Online Shopping &amp; Restaurant" (stored HTML-escaped, as the
  first seeding did) / "Achats en ligne et restauration" (Electronics,
  Fashion). Home Services stays ungrouped ("Others").
- Services: the flags the local sections use, with "Cab Service" /
  "Service de taxi" and the others.
- A Provider test account, qa.provider.hawa@spideli.test (the seed password),
  with no section yet: the Plans screen asks for one.
- A cab section "City Rides" / "Courses en ville" (group Transport), its
  vehicle type, and a cab driver qa.driver.kofi@spideli.test (the seed
  password): his vehicle page shows the service's name ("Service de taxi").

    python3 seed_f62_names.py           # all of the above
    python3 seed_f62_names.py --remove  # names, groups and services gone, Home Services off

Run after seed.py."""
import sys

from seed import AUTH, FS, NOW, call, enc, put, sign_up

SECTIONS = {
    'qa_sec_cp': ({'en': 'Carpool', 'fr': 'Covoiturage'}, 'qa_grp_transport'),
    'qa_sec_parcel': ({'en': 'Parcel', 'fr': 'Colis'}, 'qa_grp_transport'),
    'qa_sec_elec': ({'en': 'Electronics', 'fr': 'Électronique'}, 'qa_grp_shop'),
    'qa_sec_fashion': ({'en': 'Fashion', 'fr': ''}, 'qa_grp_shop'),
}
GROUPS = {
    'qa_grp_transport': {'id': 'qa_grp_transport', 'name': 'Transport & Delivery', 'names': {'en': 'Transport & Delivery', 'fr': 'Transport et livraison'}, 'order': 1, 'publish': True},
    'qa_grp_shop': {'id': 'qa_grp_shop', 'name': 'Online Shopping &amp; Restaurant', 'names': {'en': 'Online Shopping &amp; Restaurant', 'fr': 'Achats en ligne et restauration'}, 'order': 2, 'publish': True},
}
SERVICES = [
    ('ecommerce-service', 'Ecommerce Service', 'Service e-commerce'),
    ('delivery-service', 'Multivendor Delivery Service', 'Livraison multi-vendeurs'),
    ('cab-service', 'Cab Service', 'Service de taxi'),
    ('parcel_delivery', 'Parcel Service', 'Service de colis'),
    ('rental-service', 'Rental Service', 'Location de véhicules'),
    ('ondemand-service', 'On Demand Service', 'Service à la demande'),
    ('carpool-service', 'Carpool Service', 'Service de covoiturage'),
    ('finance-service', 'Spideli Finance', 'Spideli Finance'),
]
HOME = 'qa_sec_home'
CAB = 'qa_sec_cab'
PROVIDER_EMAIL = 'qa.provider.hawa@spideli.test'
CAB_DRIVER_EMAIL = 'qa.driver.kofi@spideli.test'


def patch(path, fields):
    mask = '&'.join(f'updateMask.fieldPaths={k}' for k in fields)
    call('PATCH', f'{FS}/{path}?{mask}', {'fields': {k: enc(v) for k, v in fields.items() if v is not None}})


def delete(path):
    try:
        call('DELETE', f'{FS}/{path}')
    except Exception:
        pass


if '--remove' in sys.argv:
    for sid in SECTIONS:
        patch(f'sections/{sid}', {'names': None, 'serviceGroup': None})
    patch(f'sections/{HOME}', {'isActive': False})
    patch(f'sections/{CAB}', {'isActive': False})
    for gid in GROUPS:
        delete(f'service_groups/{gid}')
    for flag, _, _ in SERVICES:
        delete(f'services/qa_svc_{flag.replace("-", "_")}')
    print('F62 names, groups and services removed; Home Services and City Rides switched off')
    sys.exit(0)

for sid, (names, group) in SECTIONS.items():
    patch(f'sections/{sid}', {'names': names, 'serviceGroup': group})
for gid, data in GROUPS.items():
    put(f'service_groups/{gid}', data)
for flag, en, fr in SERVICES:
    put(f'services/qa_svc_{flag.replace("-", "_")}', {'flag': flag, 'name': en, 'names': {'en': en, 'fr': fr}})

# The on-demand section, shaped like the Electronics one (regions, theme).
elec = call('GET', f'{FS}/sections/qa_sec_elec')['fields']
home = {k: v for k, v in elec.items() if k in ('regionIds', 'theme', 'nearByRadius', 'adminCommision', 'referralAmount')}
home.update({k: enc(v) for k, v in {
    'id': HOME, 'name': 'Home Services', 'names': {'en': 'Home Services', 'fr': 'Services à domicile'},
    'serviceType': 'On Demand Service', 'serviceTypeFlag': 'ondemand-service', 'isActive': True, 'order': 6,
    'color': '#7A3E9D', 'sectionImage': '', 'markerIcon': '',
}.items()})
call('PATCH', f'{FS}/sections/{HOME}', {'fields': home})

# The Provider: an account of its own, no section yet.
existing = call('POST', f'{FS}:runQuery', {'structuredQuery': {'from': [{'collectionId': 'users'}], 'where': {'fieldFilter': {'field': {'fieldPath': 'email'}, 'op': 'EQUAL', 'value': {'stringValue': PROVIDER_EMAIL}}}}})
uid = next((x['document']['name'].split('/')[-1] for x in existing if x.get('document')), None)
if uid is None:
    uid = sign_up(PROVIDER_EMAIL, 'Hawa Ndiaye')
amina = call('POST', f'{FS}:runQuery', {'structuredQuery': {'from': [{'collectionId': 'users'}], 'where': {'fieldFilter': {'field': {'fieldPath': 'email'}, 'op': 'EQUAL', 'value': {'stringValue': 'amina.diallo@spideli.test'}}}}})
af = next(x['document']['fields'] for x in amina if x.get('document'))
provider = {k: v for k, v in af.items() if k in ('regionId', 'regionIds', 'zoneId', 'countryCode')}
provider.update({k: enc(v) for k, v in {
    'id': uid, 'firstName': 'Hawa', 'lastName': 'Ndiaye', 'email': PROVIDER_EMAIL, 'phoneNumber': '650000909',
    'role': 'provider', 'active': True, 'isActive': True, 'section_id': '', 'wallet_amount': 0,
    'emailVerificationRequired': False, 'appIdentifier': 'android', 'createdAt': NOW, 'termsAcceptedAt': NOW,
    'profilePictureURL': '', 'fcmToken': '',
}.items()})
call('PATCH', f'{FS}/users/{uid}', {'fields': provider})
# The cab section (in the Transport group) and its vehicle type.
cab = {k: v for k, v in elec.items() if k in ('regionIds', 'theme', 'nearByRadius', 'adminCommision', 'referralAmount')}
cab.update({k: enc(v) for k, v in {
    'id': CAB, 'name': 'City Rides', 'names': {'en': 'City Rides', 'fr': 'Courses en ville'}, 'serviceGroup': 'qa_grp_transport',
    'serviceType': 'Cab Service', 'serviceTypeFlag': 'cab-service', 'rideType': 'ride', 'isActive': True, 'order': 7,
    'color': '#1E6FD9', 'sectionImage': '', 'markerIcon': '',
}.items()})
call('PATCH', f'{FS}/sections/{CAB}', {'fields': cab})
put('vehicle_type/qa_cab_car', {
    'id': 'qa_cab_car', 'name': 'Car', 'isActive': True, 'sectionId': CAB, 'capacity': '4',
    'delivery_charges_per_km': 500, 'minimum_delivery_charges': 1000, 'minimum_delivery_charges_within_km': 2,
    'short_description': 'Comfortable car', 'description': 'Test car', 'vehicle_icon': '', 'supported_vehicle': 'car',
    'regionIds': [r['stringValue'] for r in elec.get('regionIds', {}).get('arrayValue', {}).get('values', [])],
})

# The cab driver: shaped like Paul (zone, region, position), cab only.
def find_user(email):
    rows = call('POST', f'{FS}:runQuery', {'structuredQuery': {'from': [{'collectionId': 'users'}], 'where': {'fieldFilter': {'field': {'fieldPath': 'email'}, 'op': 'EQUAL', 'value': {'stringValue': email}}}}})
    return next(((x['document']['name'].split('/')[-1], x['document']['fields']) for x in rows if x.get('document')), (None, None))


kofi, _ = find_user(CAB_DRIVER_EMAIL)
if kofi is None:
    kofi = sign_up(CAB_DRIVER_EMAIL, 'Kofi Mensah')
_, paul = find_user('qa.driver.paul@spideli.test')
driver = {k: v for k, v in (paul or {}).items() if k in ('zoneId', 'regionId', 'regionIds', 'g', 'location', 'latitude', 'longitude', 'countryCode')}
driver.update({k: enc(v) for k, v in {
    'id': kofi, 'firstName': 'Kofi', 'lastName': 'Mensah', 'email': CAB_DRIVER_EMAIL, 'phoneNumber': '650000912',
    'role': 'driver', 'active': True, 'isActive': True, 'isDocumentVerify': True, 'isOnline': False, 'wallet_amount': 0,
    'serviceTypes': ['cab-service'], 'sectionIds': [CAB], 'sectionId': CAB, 'sectionNames': {CAB: 'City Rides'},
    'vehicleType': 'Car', 'carName': 'Toyota', 'carNumber': 'LT 512 QA', 'reviewsCount': 0, 'reviewsSum': 0,
    'createdAt': NOW, 'termsAcceptedAt': NOW, 'profilePictureURL': '', 'fcmToken': '',
}.items()})
call('PATCH', f'{FS}/users/{kofi}', {'fields': driver})
print('F62 names seeded: 4 sections (+ Home Services, City Rides), 2 groups, %d services; provider %s; cab driver %s' % (len(SERVICES), PROVIDER_EMAIL, CAB_DRIVER_EMAIL))
