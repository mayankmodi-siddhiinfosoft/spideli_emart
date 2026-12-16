#!/usr/bin/env python3
"""The F41 test on a phone (local emulators only,
APP-SPEC-F41-TONTINE-LOAN-GUARANTOR): an Association tontine sponsored by an
association ("Association Quartier Uni"), a Professional tontine sponsored by
a company ("Bureau Alpha SARL"), both business profiles of their own
(users/qa_sponsor_assoc, users/qa_sponsor_co: no sign-in, no test account
touched), and a Group tontine; Amina the administrator, Jean a member of each. Amina's salary in the
Professional one is 30,000 XAF, confirmed: she may borrow at most 10,000.
Unlike seed_f31_f38.py it leaves investments and the lending terms alone.

    python3 seed_f41_tontines.py               # group.guarantorRequired absent (= true)
    python3 seed_f41_tontines.py --group-off   # group.guarantorRequired false
    python3 seed_f41_tontines.py --group-on    # back to absent

Run after seed.py."""
import datetime
import json
import os
import sys

from seed import FS, HERE, NOW, REGION, call, enc, put

u = json.load(open(os.path.join(HERE, 'uids.json')))
amina, jean, fatou, eli = u['amina'], u['jean'], u['fatou'], u['eli']
assoc, company = 'qa_sponsor_assoc', 'qa_sponsor_co'


def patch(path, fields):
    mask = '&'.join(f'updateMask.fieldPaths={k}' for k in fields)
    call('PATCH', f'{FS}/{path}?{mask}', {'fields': {k: enc(v) for k, v in fields.items() if v is not None}})


if '--group-off' in sys.argv or '--group-on' in sys.argv:
    off = '--group-off' in sys.argv
    patch(f'finance_settings/{REGION}_tontines', {'group': {'guarantorRequired': False} if off else None})
    print('group.guarantorRequired', 'false' if off else 'absent')
    sys.exit(0)

# The sponsors' business names (users/{uid}.businessProfile.companyName), on
# documents of their own. (A first version of this seed put them on Fatou's
# and Eli's accounts: removed again.)
for uid in (fatou, eli):
    call('PATCH', f'{FS}/users/{uid}?updateMask.fieldPaths=accountType&updateMask.fieldPaths=businessProfile', {'fields': {}})
put(f'users/{assoc}', {'id': assoc, 'firstName': 'Quartier', 'lastName': 'Uni', 'role': 'customer', 'accountType': 'business',
                       'businessProfile': {'companyName': 'Association Quartier Uni', 'kind': 'association', 'registrationNumber': 'QA-ASSO-1', 'status': 'approved'}})
put(f'users/{company}', {'id': company, 'firstName': 'Bureau', 'lastName': 'Alpha', 'role': 'customer', 'accountType': 'business',
                         'businessProfile': {'companyName': 'Bureau Alpha SARL', 'kind': 'company', 'registrationNumber': 'QA-RC-1', 'status': 'approved'}})

names = {amina: 'Amina Diallo', jean: 'Jean Mbarga'}
for tid, name, kind, sponsor in (('qa_t_pro', 'Bureau (pro)', 'professional', company),
                                 ('qa_t_assoc', 'Quartier (association)', 'association', assoc),
                                 ('qa_t_group', 'Les amis (groupe)', 'group', None)):
    put(f'tontines/{tid}', {
        'id': tid, 'name': name, 'description': '', 'rules': '', 'currency': 'XAF', 'contributionAmount': 3000, 'frequency': 'monthly', 'membersLimit': 5,
        'payoutOrderMethod': 'fixed', 'startDate': NOW + datetime.timedelta(days=5), 'status': 'forming', 'type': kind, 'adminIds': [amina],
        'memberIds': [amina, jean], 'currentCycle': 0, 'potAccountId': f'tontine_{tid}', 'regionId': REGION, 'createdBy': amina,
        'penaltyAmount': 0, 'penaltyGraceDays': 2, 'createdAt': NOW, 'updatedAt': NOW, **({'sponsorId': sponsor} if sponsor else {})})
    for pos, uid in enumerate((amina, jean), 1):
        put(f'tontine_members/{tid}_{uid}', {'id': f'{tid}_{uid}', 'tontineId': tid, 'tontineName': name, 'userId': uid, 'displayName': names[uid], 'email': '',
                                            'role': 'admin' if uid == amina else 'member', 'status': 'active', 'payoutPosition': pos, 'joinedAt': NOW, 'createdAt': NOW,
                                            **({'sponsoredBy': sponsor} if sponsor else {})})
put(f'member_salaries/qa_t_pro_{amina}', {'tontineId': 'qa_t_pro', 'userId': amina, 'monthlySalary': 30000, 'currency': 'XAF',
                                          'declaredAt': NOW, 'confirmedBy': amina, 'confirmedAt': NOW})
print('ok: F41 professional (Bureau Alpha SARL), association (Association Quartier Uni) and group tontines')
