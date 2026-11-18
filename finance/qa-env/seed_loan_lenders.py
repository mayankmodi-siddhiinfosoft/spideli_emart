#!/usr/bin/env python3
"""F18 section 4 on a phone (local emulators only), what the app had done
before: two loans Amina is repaying (already paid out, loan accounts at 0).
  qa_two_lenders  100,000 lent by Jean (60 %) and Fatou (40 %), with F18 fees
                  (10 % commission on interest, 50 % of late fees to Spideli).
                  Instalment 1 is the spec's example: 50,000 + 5,000 interest +
                  1,000 late fee = 56,000 due. Jean should collect 33,000,
                  Fatou 22,000, Spideli 1,000.
  qa_no_fees      30,000 lent by Jean, made before F18 (no `fees`): his share
                  is paid in full.
Run after seed.py, seed_loan_group.py and seed_loan_fees.py."""
import datetime
import json
import os

from seed import HERE, NOW, REGION, put

u = json.load(open(os.path.join(HERE, 'uids.json')))
amina, jean, fatou = u['amina'], u['jean'], u['fatou']
FEES = {'originationPercent': 2.0, 'riskBand': 'good', 'insurancePremiumPercent': 3.0, 'insurerSharePercent': 80.0, 'lenderCommissionPercent': 10.0, 'lateFeePlatformSharePercent': 50.0}
day = lambda n: NOW + datetime.timedelta(days=n)


def loan(lid, amount, fees, lenders, installments):
    outstanding = sum(i['amountDue'] for i in installments)
    put(f'loan_applications/{lid}', {
        'id': lid, 'borrowerId': amina, 'borrowerName': 'Amina Diallo', 'groupId': 'qa_loan_group', 'groupName': 'Tontine QA Advisory', 'visibility': 'group', 'anonymous': True,
        'interestPercent': 12, **({'fees': fees} if fees else {}), 'status': 'active', 'currency': 'XAF', 'amount': amount, 'fundedAmount': amount,
        'outstandingAmount': outstanding, 'repaidAmount': 0, 'durationMonths': len(installments), 'repaymentFrequency': 'monthly', 'purpose': 'business',
        'eligibleVoterIds': [jean, fatou], 'lenderIds': [l for l, _ in lenders], 'votes': {'yes': 2, 'no': 0}, 'regionId': REGION,
        'createdAt': day(-40), 'fundedAt': day(-35), 'acceptedAt': day(-34), 'disbursedAt': day(-34), 'agreementVersion': 1, 'updatedAt': NOW,
    })
    put(f'loan_schedules/{lid}', {'loanId': lid, 'borrowerId': amina, 'currency': 'XAF', 'installments': installments, 'createdAt': day(-34), 'updatedAt': NOW})
    put(f'financial_accounts/loan_{lid}', {'id': f'loan_{lid}', 'kind': 'loan', 'refId': lid, 'currency': 'XAF', 'balance': 0, 'normalSide': 'credit', 'status': 'active', 'lastTxId': '', 'createdAt': day(-35), 'updatedAt': NOW})
    for uid, lent in lenders:
        fid = f'{lid}_{uid}_1'
        put(f'loan_fundings/{fid}', {'id': fid, 'loanId': lid, 'lenderId': uid, 'borrowerId': amina, 'amount': lent, 'currency': 'XAF', 'status': 'succeeded', 'funding': 'wallet',
                                    'reference': f'SPF-QA-{uid[:4]}', 'txId': f'tx_qa_fund_{uid[:6]}', 'requestKey': f'qa_{fid}', 'collected': 0, 'createdAt': day(-35)})


def inst(n, principal, interest, penalty=0, status='upcoming', due=None):
    return {'number': n, 'dueDate': due or day(30 * n - 34), 'principal': principal, 'interest': interest, 'penalty': penalty,
            'amount': principal + interest, 'amountDue': principal + interest + penalty, 'paidAmount': 0, 'status': status}


loan('qa_two_lenders', 100000, FEES, [(jean, 60000), (fatou, 40000)],
     [inst(1, 50000, 5000, 1000, 'overdue', day(-4)), inst(2, 50000, 5000)])
loan('qa_no_fees', 30000, None, [(jean, 30000)],
     [inst(1, 10000, 300), inst(2, 10000, 300), inst(3, 10000, 300)])
print('ok: qa_two_lenders (56,000 due), qa_no_fees (10,300 due)')
