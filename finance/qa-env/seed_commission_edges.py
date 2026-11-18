#!/usr/bin/env python3
"""F8 edge cases on a phone (local emulators only), as the app or admin had
left them; then the region's savings rate goes from 5 % to 10 %:
  qa_goal_old     Amina's solo goal from before F8 (no commissionPercent),
                  10,000 saved: a withdrawal pays in full.
  qa_goal_cancel  Amina's solo goal created at 5 %, 8,000 saved: cancelling
                  pays 7,600 and Spideli 400 (not the region's new 10 %).
  qa_policy_old   a policy from before F8 (no brokeragePercent), premium 2
                  due: paying it sets nothing aside for the insurer.
  qa_policy_cut   a 20 % policy whose premium 2 was paid but the app stopped
                  before setting the insurer's share aside: opening the policy
                  posts the 8,000.
Run after seed.py."""
import datetime
import json
import os

from seed import FS, HERE, NOW, REGION, call, enc, put

u = json.load(open(os.path.join(HERE, 'uids.json')))
amina = u['amina']
day = lambda n: NOW + datetime.timedelta(days=n)


def goal(gid, name, saved, pct):
    put(f'savings_goals/{gid}', {
        'id': gid, 'ownerId': amina, 'memberIds': [amina], 'invitedIds': [], 'name': name, 'purpose': 'travel', 'description': '', 'currency': 'XAF',
        'targetAmount': 100000, 'savedAmount': saved, 'status': 'active', 'accountId': f'goal_{gid}', **({'commissionPercent': pct} if pct is not None else {}),
        'regionId': REGION, 'createdAt': day(-60), 'updatedAt': NOW,
    })
    put(f'financial_accounts/goal_{gid}', {'id': f'goal_{gid}', 'kind': 'savings_goal', 'refId': gid, 'currency': 'XAF', 'memberIds': [amina], 'balance': saved,
                                         'normalSide': 'credit', 'status': 'active', 'lastTxId': '', 'createdAt': day(-60), 'updatedAt': NOW})


goal('qa_goal_old', 'Voyage (before F8)', 10000, None)
goal('qa_goal_cancel', 'Ordinateur 5 %', 8000, 5)


def policy(pid, name, brokerage):
    put(f'insurance_policies/{pid}', {
        'id': pid, 'userId': amina, 'quoteId': f'q_{pid}', 'productId': 'qa_health', 'productName': name, 'partnerName': 'Demo Insurer (test)', 'category': 'health',
        'currency': 'XAF', 'premium': 120000, 'frequency': 'monthly', 'installmentAmount': 10000, 'deductible': 10000, 'coverages': [{'name': 'Hospital stay', 'limit': 2000000}],
        'coverStart': day(-30), 'coverEnd': day(335), 'termsVersion': 1, 'signatureName': 'Amina Diallo', 'acceptedAt': day(-31), 'autoRenew': False, 'status': 'active',
        **({'brokeragePercent': brokerage} if brokerage is not None else {}), 'activatedAt': day(-30), 'regionId': REGION, 'createdAt': day(-31), 'updatedAt': NOW,
    })
    put(f'insurance_premiums/{pid}_1', {'id': f'{pid}_1', 'userId': amina, 'policyId': pid, 'amount': 10000, 'currency': 'XAF', 'dueDate': day(-31), 'status': 'paid',
                                       'paidAt': day(-31), 'txId': f'tx_{pid}_1', 'reference': 'SPF-QA-P1', 'payment': {'method': 'wallet'}, 'regionId': REGION, 'createdAt': day(-31), 'updatedAt': NOW})


policy('qa_policy_old', 'Old Health Cover (before F8)', None)
put('insurance_premiums/qa_policy_old_2', {'id': 'qa_policy_old_2', 'userId': amina, 'policyId': 'qa_policy_old', 'amount': 10000, 'currency': 'XAF', 'dueDate': day(2), 'status': 'due', 'regionId': REGION, 'createdAt': NOW, 'updatedAt': NOW})
policy('qa_policy_cut', 'Family Health Cover 20 %', 20)
put('insurance_premiums/qa_policy_cut_2', {'id': 'qa_policy_cut_2', 'userId': amina, 'policyId': 'qa_policy_cut', 'amount': 10000, 'currency': 'XAF', 'dueDate': day(-1), 'status': 'paid',
                                         'paidAt': day(-1), 'txId': 'tx_qa_cut_2', 'reference': 'SPF-QA-CUT2', 'payment': {'method': 'wallet'}, 'regionId': REGION, 'createdAt': day(-1), 'updatedAt': day(-1)})

call('PATCH', f'{FS}/finance_settings/{REGION}_savings?updateMask.fieldPaths=commissionPercent', {'fields': {'commissionPercent': enc(10)}})
call('PATCH', f'{FS}/finance_settings/{REGION}_insurance?updateMask.fieldPaths=brokeragePercent', {'fields': {'brokeragePercent': enc(20)}})
print('ok: 2 goals, 2 policies; region savings rate now 10 %')
