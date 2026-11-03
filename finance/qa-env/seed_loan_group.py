#!/usr/bin/env python3
"""A tontine of two for testing the member loan flow on a phone (local emulators
only): Amina borrows, Jean is the one voter and the lender. Run after seed.py."""
import json
import os

from seed import HERE, NOW, REGION, put

GROUP = 'qa_loan_group'
uids = json.load(open(os.path.join(HERE, 'uids.json')))
amina, jean = uids['amina'], uids['jean']
put(f'tontines/{GROUP}', {
    'id': GROUP, 'name': 'Tontine QA Advisory', 'description': 'Test group', 'currency': 'XAF', 'contributionAmount': 5000, 'frequency': 'monthly', 'status': 'active', 'adminIds': [amina],
    'memberIds': [amina, jean], 'membersLimit': 10, 'currentCycle': 1, 'createdBy': amina, 'createdAt': NOW, 'updatedAt': NOW, 'regionId': REGION, 'startDate': NOW,
})
for uid, role in ((amina, 'admin'), (jean, 'member')):
    put(f'tontine_members/{GROUP}_{uid}', {'id': f'{GROUP}_{uid}', 'tontineId': GROUP, 'userId': uid, 'role': role, 'status': 'active', 'joinedAt': NOW, 'regionId': REGION})
print('ok', GROUP)
