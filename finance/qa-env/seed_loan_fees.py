#!/usr/bin/env python3
"""The F18 loan fees test on a phone (local emulators only): the region's
lending settings with Spideli's fees (as APP-SPEC-F18's examples: origination
2 %, insurance 3 % for a Good score with 80 % to the insurer, 10 % commission
on the lenders' interest, half the late fees to Spideli, capped at 10 %),
Amina's Good credit score, and Fatou in the loan group as her guarantor.
Run after seed.py and seed_loan_group.py."""
import json
import os

from seed import HERE, NOW, REGION, put

uids = json.load(open(os.path.join(HERE, 'uids.json')))
amina, jean, fatou = uids['amina'], uids['jean'], uids['fatou']
GROUP = 'qa_loan_group'

put(f'finance_settings/{REGION}_lending', {
    'currencies': ['XAF'], 'minAmount': {'XAF': 5000}, 'maxAmount': {'XAF': 2000000},
    'durationsMonths': [3, 6, 12], 'repaymentFrequencies': ['monthly'], 'purposes': ['business', 'education', 'other'],
    'interest': {'method': 'flat', 'annualPercent': 12}, 'latePenaltyPercent': 2,
    'voting': {'quorumPercent': 50, 'approvalPercent': 50, 'durationHours': 48}, 'paymentMethods': ['wallet'],
    # F18: Spideli's fees.
    'feePercent': 2,
    'insurance': {'premiumPercent': {'excellent': 2, 'good': 3, 'fair': 4, 'poor': 5}, 'insurerSharePercent': 80},
    'lenderCommissionPercent': 10,
    'lateFee': {'platformSharePercent': 50, 'capPercent': 10},
    'regionId': REGION, 'module': 'lending', 'createdAt': NOW, 'updatedAt': NOW, 'updatedBy': 'admin:qa',
})
put(f'credit_scores/{amina}', {'userId': amina, 'score': 700, 'band': 'good', 'updatedAt': NOW})
put(f'tontines/{GROUP}', {
    'id': GROUP, 'name': 'Tontine QA Advisory', 'description': 'Test group', 'currency': 'XAF', 'contributionAmount': 5000, 'frequency': 'monthly', 'status': 'active', 'adminIds': [amina],
    'memberIds': [amina, jean, fatou], 'membersLimit': 10, 'currentCycle': 1, 'createdBy': amina, 'createdAt': NOW, 'updatedAt': NOW, 'regionId': REGION, 'startDate': NOW,
})
put(f'tontine_members/{GROUP}_{fatou}', {'id': f'{GROUP}_{fatou}', 'tontineId': GROUP, 'userId': fatou, 'role': 'member', 'status': 'active', 'joinedAt': NOW, 'regionId': REGION})
print('ok lending fees, Amina good, Fatou in', GROUP)
