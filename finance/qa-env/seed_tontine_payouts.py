#!/usr/bin/env python3
"""The F21 edge cases on a phone (local emulators only): two started
tontines of three (Amina, Jean, Fatou; Jean the admin, Amina first to
receive), 4,115 XAF each, so a full pot is 12,345 XAF:
  qa_t_old   created before F21: no commissionPercent (pays 0 %).
  qa_t_rate  created at 2.5 % (Spideli takes 309 of 12,345).
Then the region's rate goes to 5 %, which neither may follow. The
contributions are paid with customer.mjs (tontine-pay). Run after seed.py."""
import datetime
import json
import os

from seed import FS, HERE, NOW, REGION, call, enc, put

u = json.load(open(os.path.join(HERE, 'uids.json')))
amina, jean, fatou = u['amina'], u['jean'], u['fatou']
order = [amina, jean, fatou]


def tontine(tid, name, pct):
    put(f'tontines/{tid}', {
        'id': tid, 'name': name, 'description': '', 'rules': '', 'currency': 'XAF', 'contributionAmount': 4115, 'frequency': 'monthly', 'membersLimit': 3,
        'payoutOrderMethod': 'fixed', 'startDate': NOW, 'status': 'active', 'type': 'group', 'adminIds': [jean], 'memberIds': order, 'currentCycle': 1,
        'nextDueAt': NOW + datetime.timedelta(days=1), 'potAccountId': f'tontine_{tid}', **({'commissionPercent': pct} if pct is not None else {}),
        'regionId': REGION, 'createdBy': jean, 'createdAt': NOW - datetime.timedelta(days=40), 'startedAt': NOW - datetime.timedelta(days=1), 'updatedAt': NOW,
    })
    names = {amina: 'Amina Diallo', jean: 'Jean Mbarga', fatou: 'Fatou Ndiaye'}
    for pos, uid in enumerate(order, 1):
        put(f'tontine_members/{tid}_{uid}', {'id': f'{tid}_{uid}', 'tontineId': tid, 'tontineName': name, 'userId': uid, 'displayName': names[uid], 'email': '',
                                            'role': 'admin' if uid == jean else 'member', 'status': 'active', 'payoutPosition': pos, 'joinedAt': NOW, 'createdAt': NOW})
    for n, uid in enumerate(order, 1):
        put(f'tontine_cycles/{tid}_{n}', {'id': f'{tid}_{n}', 'tontineId': tid, 'number': n, 'dueDate': NOW + datetime.timedelta(days=30 * (n - 1) + 1),
                                         'beneficiaryUserId': uid, 'expectedAmount': 12345, 'collectedAmount': 0, 'currency': 'XAF',
                                         'status': 'collecting' if n == 1 else 'upcoming', 'createdAt': NOW})
    put(f'financial_accounts/tontine_{tid}', {'id': f'tontine_{tid}', 'kind': 'tontine_pot', 'refId': tid, 'currency': 'XAF', 'balance': 0,
                                             'normalSide': 'credit', 'status': 'active', 'lastTxId': '', 'createdAt': NOW, 'updatedAt': NOW})


tontine('qa_t_old', 'Famille (before F21)', None)
tontine('qa_t_rate', 'Amis 2.5 %', 2.5)
call('PATCH', f'{FS}/finance_settings/{REGION}_tontines?updateMask.fieldPaths=commissionPercent', {'fields': {'commissionPercent': enc(5)}})
print('ok: qa_t_old (no rate), qa_t_rate (2.5 %), region now 5 %')
