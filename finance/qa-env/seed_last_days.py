#!/usr/bin/env python3
"""F5, F23, F25, F26, F28 and F29 on an emulator (local emulators only). Run
after seed.py, seed_pockets.py, seed_main_wallet.py and seed_tontine_payouts.py.
  F5   an Event section with a concert (Classic 2,000, VIP 10,000) and an ended one
  F23  Amina owes Jean a 500 XAF penalty; a tontine Amina created (Jean a member)
  F25  in the Loan Centre: Jean's published loan (guarantor Fatou), one still
       submitted, and Amina's own published one
  F26  languages fr / en active, ar inactive, default fr
  F28  maintenance off;  F29  automatic contribution on (7 days)"""
import datetime
import json
import os

from seed import FS, HERE, NOW, REGION, call, enc, put

u = json.load(open(os.path.join(HERE, 'uids.json')))
amina, jean, fatou = u['amina'], u['jean'], u['fatou']
day = lambda n: NOW + datetime.timedelta(days=n)

# F5
put('sections/qa_sec_events', {'id': 'qa_sec_events', 'name': 'Events', 'serviceType': 'Event Service', 'serviceTypeFlag': 'event-service', 'isActive': True,
                               'order': 2, 'color': '#FF6839', 'sectionImage': '', 'regionIds': [REGION], 'theme': 'theme_2'})
put('event_categories/qa_cat', {'id': 'qa_cat', 'title': 'Concerts', 'description': '', 'photo': '', 'order': 1, 'isActive': True})
put('event_organizers/qa_org', {'id': 'qa_org', 'name': 'Wouri Live', 'description': 'Concerts in Douala', 'logo': '', 'phone': '', 'email': '', 'website': '', 'isActive': True})


def event(eid, title, start, status='on_sale'):
    put(f'events/{eid}', {
        'id': eid, 'title': title, 'sectionId': 'qa_sec_events', 'regionId': REGION, 'currency': 'XAF', 'timezone': 'Africa/Douala',
        'categoryId': 'qa_cat', 'categoryName': 'Concerts', 'organizerId': 'qa_org', 'organizerName': 'Wouri Live', 'image': '', 'photos': [],
        'startAt': start, 'endAt': start + datetime.timedelta(hours=4), 'venueName': 'Palais des Congres', 'venueAddress': 'Bonanjo, Douala',
        'latitude': 4.04, 'longitude': 9.69, 'description': 'An evening of live music.', 'program': '20:00 Doors', 'accessInfo': 'Gate B',
        'practicalInfo': 'Bring your ticket.', 'conditions': 'No refund.', 'documents': [],
        'ticketTypes': {'classic': {'id': 'classic', 'name': 'Classic', 'price': 2000, 'quantity': 100, 'sold': 10, 'order': 1, 'isActive': True},
                        'vip': {'id': 'vip', 'name': 'VIP', 'price': 10000, 'quantity': 5, 'sold': 4, 'order': 2, 'isActive': True}},
        'fromPrice': 2000, 'totalQuantity': 105, 'ticketsSold': 14, 'status': status, 'statusNote': '', 'isPublished': True, 'isFeatured': True, 'maxPerOrder': 4,
        'createdAt': NOW, 'updatedAt': NOW})


event('qa_concert', 'Douala Jazz Night', day(12))
event('qa_ended', 'Old Festival', day(-5))

# F23
names = {amina: 'Amina Diallo', jean: 'Jean Mbarga', fatou: 'Fatou Ndiaye'}
put('tontine_penalties/qa_t_rate_0_' + amina, {
    'id': 'qa_t_rate_0_' + amina, 'tontineId': 'qa_t_rate', 'tontineName': 'Amis 2.5 %', 'cycleId': 'qa_t_rate_0', 'cycleNumber': 1, 'userId': amina,
    'beneficiaryUserId': jean, 'regionId': REGION, 'currency': 'XAF', 'amount': 500, 'status': 'owed', 'dueDate': day(-9), 'createdAt': day(-3), 'updatedAt': day(-3)})
call('PATCH', f'{FS}/tontines/qa_t_rate?updateMask.fieldPaths=penaltyAmount&updateMask.fieldPaths=penaltyGraceDays', {'fields': {'penaltyAmount': enc(500), 'penaltyGraceDays': enc(2)}})
put('tontines/qa_t_mine', {
    'id': 'qa_t_mine', 'name': 'Ma tontine', 'description': '', 'rules': '', 'currency': 'XAF', 'contributionAmount': 3000, 'frequency': 'monthly', 'membersLimit': 5,
    'payoutOrderMethod': 'fixed', 'startDate': day(5), 'status': 'forming', 'type': 'group', 'adminIds': [amina], 'memberIds': [amina, jean], 'currentCycle': 0,
    'potAccountId': 'tontine_qa_t_mine', 'regionId': REGION, 'createdBy': amina, 'penaltyAmount': 300, 'penaltyGraceDays': 2, 'createdAt': NOW, 'updatedAt': NOW})
for pos, uid in enumerate((amina, jean), 1):
    put(f'tontine_members/qa_t_mine_{uid}', {'id': f'qa_t_mine_{uid}', 'tontineId': 'qa_t_mine', 'tontineName': 'Ma tontine', 'userId': uid, 'displayName': names[uid], 'email': '',
                                            'role': 'admin' if uid == amina else 'member', 'status': 'active', 'payoutPosition': pos, 'joinedAt': NOW, 'createdAt': NOW})

# F25
put(f'finance_settings/{REGION}_lending', {
    'currencies': ['XAF'], 'minAmount': {'XAF': 5000}, 'maxAmount': {'XAF': 2000000}, 'durationsMonths': [3, 6, 12], 'repaymentFrequencies': ['monthly'],
    'purposes': ['business', 'education', 'other'], 'interest': {'method': 'flat', 'annualPercent': 12}, 'feePercent': 1, 'latePenaltyPercent': 2,
    'voting': {'quorumPercent': 50, 'approvalPercent': 50, 'durationHours': 48}, 'paymentMethods': ['wallet'], 'groupGuarantorRequired': True,
    'loanCentre': {'enabled': True, 'guarantorRequired': True, 'maxAmount': {'XAF': 500000}},
    'regionId': REGION, 'module': 'lending', 'createdAt': NOW, 'updatedAt': NOW, 'updatedBy': 'admin:qa'})


def centre(lid, borrower, guarantor, amount, status):
    base = {'visibility': 'public', 'groupId': '', 'amount': amount, 'currency': 'XAF', 'durationMonths': 6, 'repaymentFrequency': 'monthly', 'interestPercent': 12,
            'purpose': 'business', 'status': status, 'fundedAmount': 0, 'regionId': REGION, 'createdAt': day(-3), 'updatedAt': NOW,
            'votes': {'yes': 0, 'no': 0}, **({'publishedAt': day(-1)} if status == 'funding' else {})}
    put(f'loan_applications/{lid}', {
        **base, 'id': lid, 'borrowerId': borrower, 'borrowerName': names[borrower], 'groupName': '', 'anonymous': True, 'scoreBand': 'good',
        'guarantor': {'userId': guarantor, 'status': 'accepted', 'invitedAt': day(-3), 'respondedAt': day(-2)}, 'liablePartyId': guarantor,
        'outstandingAmount': 0, 'repaidAmount': 0, 'description': 'QA', 'eligibleVoterIds': [], 'lenderIds': [],
        **({'approvedBy': 'admin:qa', 'approvedAt': day(-1)} if status == 'funding' else {})})
    put(f'loan_offers/{lid}', {**base, 'loanId': lid, 'scoreBand': 'good', 'votingEndsAt': None})


centre('qa_lc_jean', jean, fatou, 60000, 'funding')
centre('qa_lc_waiting', fatou, jean, 40000, 'submitted')
centre('qa_lc_amina', amina, jean, 25000, 'funding')

# F26, F28, F29
put('settings/languages', {'defaultLanguage': 'fr', 'list': [
    {'title': 'English', 'slug': 'en', 'flag': '', 'is_rtl': False, 'isActive': True},
    {'title': 'Francais', 'slug': 'fr', 'flag': '', 'is_rtl': False, 'isActive': True},
    {'title': 'Arabic', 'slug': 'ar', 'flag': '', 'is_rtl': True, 'isActive': False}]})
put('settings/maintenance_settings', {'isMaintenanceModeForCustomer': False})
call('PATCH', f'{FS}/finance_settings/{REGION}_tontines?updateMask.fieldPaths=autopay&updateMask.fieldPaths=penalty',
     {'fields': {'autopay': enc({'enabled': True, 'maxDaysBefore': 7}), 'penalty': enc({'enabled': True, 'graceDays': 2, 'max': {'XAF': 1000}})}})
print('ok: last days')
