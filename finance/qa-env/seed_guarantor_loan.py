#!/usr/bin/env python3
"""The F15 guarantor test on a phone (local emulators only): the region's
lending settings, and a group loan where Amina asks Jean to be her guarantor.
Jean signs in, reads the note, signs and accepts. Run after seed.py and
seed_loan_group.py."""
import datetime
import json
import os

from seed import HERE, NOW, REGION, put

LOAN = 'qa_guarantor_loan'
uids = json.load(open(os.path.join(HERE, 'uids.json')))
amina, jean = uids['amina'], uids['jean']

put(f'finance_settings/{REGION}_lending', {
    'currencies': ['XAF'], 'minAmount': {'XAF': 5000}, 'maxAmount': {'XAF': 2000000},
    'durationsMonths': [3, 6, 12], 'repaymentFrequencies': ['monthly'], 'purposes': ['business', 'education', 'other'],
    'interest': {'method': 'flat', 'annualPercent': 12}, 'feePercent': 1, 'latePenaltyPercent': 2,
    'voting': {'quorumPercent': 50, 'approvalPercent': 50, 'durationHours': 48}, 'paymentMethods': ['wallet'],
    'groupGuarantorRequired': True,
    'guarantor': {'noteText': 'I, {guarantor}, agree to stand as guarantor for {borrower} for a loan of {amount}. '
                  'If {borrower} does not repay, Spideli may ask me to repay what is still owed. (QA environment text.)'},
    'regionId': REGION, 'module': 'lending', 'createdAt': NOW, 'updatedAt': NOW, 'updatedBy': 'admin:qa',
})
put(f'loan_applications/{LOAN}', {
    'id': LOAN, 'borrowerId': amina, 'borrowerName': 'Amina Diallo', 'groupId': 'qa_loan_group', 'groupName': 'Tontine QA Advisory',
    'visibility': 'group', 'anonymous': True, 'interestPercent': 12, 'scoreBand': 'good',
    'guarantor': {'userId': jean, 'status': 'invited', 'invitedAt': NOW - datetime.timedelta(minutes=5)},
    'liablePartyId': jean, 'status': 'guarantor_pending', 'currency': 'XAF', 'amount': 50000,
    'fundedAmount': 0, 'outstandingAmount': 0, 'repaidAmount': 0, 'durationMonths': 6, 'repaymentFrequency': 'monthly',
    'purpose': 'business', 'description': 'QA test loan', 'eligibleVoterIds': [jean], 'lenderIds': [],
    'votes': {'yes': 0, 'no': 0}, 'regionId': REGION, 'createdAt': NOW, 'updatedAt': NOW,
})
print('ok', LOAN)
