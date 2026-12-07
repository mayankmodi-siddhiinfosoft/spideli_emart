#!/usr/bin/env python3
"""F31, F36 and F38 on a phone (local emulators only). Run after seed_last_days.py.
  F31  tontines: pot on (at most 12 cycles), restart on
  F36  investments switched off, with the admin's message
  F38  lending: the borrower chooses the terms (2-15 % a year, 1-6
       installments, at most 6 months, 7 days between installments)"""
from seed import FS, call, enc


def merge(path, data):
    mask = '&'.join(f'updateMask.fieldPaths={k}' for k in data)
    call('PATCH', f'{FS}/{path}?{mask}', {'fields': {k: enc(v) for k, v in data.items()}})


merge('finance_settings/qa_douala_tontines', {'pot': {'enabled': True, 'maxCycles': 12}, 'restart': {'enabled': True}})
merge('finance_settings/qa_douala_investments', {'enabled': False, 'disabledMessage': 'Investments are paused for maintenance until Monday.'})
merge('finance_settings/qa_douala_lending', {'borrowerTerms': {'enabled': True, 'minInterestPercent': 2, 'maxInterestPercent': 15, 'maxInstallments': 6, 'maxMonths': 6, 'minDaysBetween': 7}})
print('ok: F31 pot and restart, F36 investments off, F38 borrower terms')

# Point 41: a Professional and an Association tontine (Amina admin, Jean a member),
# no guarantor asked in either; in the Professional one Amina's salary is
# 30,000 XAF, confirmed, so she may borrow at most 10,000 XAF (a third).
import datetime, json, os
from seed import HERE, NOW, REGION, put
u = json.load(open(os.path.join(HERE, 'uids.json')))
amina, jean = u['amina'], u['jean']
names = {amina: 'Amina Diallo', jean: 'Jean Mbarga'}
for tid, name, kind in (('qa_t_pro', 'Bureau (pro)', 'professional'), ('qa_t_assoc', 'Quartier (association)', 'association')):
    put(f'tontines/{tid}', {
        'id': tid, 'name': name, 'description': '', 'rules': '', 'currency': 'XAF', 'contributionAmount': 3000, 'frequency': 'monthly', 'membersLimit': 5,
        'payoutOrderMethod': 'fixed', 'startDate': NOW + datetime.timedelta(days=5), 'status': 'forming', 'type': kind, 'adminIds': [amina],
        'memberIds': [amina, jean], 'currentCycle': 0, 'potAccountId': f'tontine_{tid}', 'regionId': REGION, 'createdBy': amina,
        'penaltyAmount': 0, 'penaltyGraceDays': 2, 'createdAt': NOW, 'updatedAt': NOW})
    for pos, uid in enumerate((amina, jean), 1):
        put(f'tontine_members/{tid}_{uid}', {'id': f'{tid}_{uid}', 'tontineId': tid, 'tontineName': name, 'userId': uid, 'displayName': names[uid], 'email': '',
                                            'role': 'admin' if uid == amina else 'member', 'status': 'active', 'payoutPosition': pos, 'joinedAt': NOW, 'createdAt': NOW})
put(f'member_salaries/qa_t_pro_{amina}', {'tontineId': 'qa_t_pro', 'userId': amina, 'monthlySalary': 30000, 'currency': 'XAF',
                                          'declaredAt': NOW, 'confirmedBy': amina, 'confirmedAt': NOW})
print('ok: point 41 professional (salary 30,000 confirmed) and association tontines')
