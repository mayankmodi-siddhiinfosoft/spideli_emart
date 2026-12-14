import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/real_estate_records.dart';
import 'package:customer/utils/real_estate_records_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Real Estate phase 2, the rules both apps share (the same file in
/// Customer and Driver): agency management (RE4), leases and rents (RE5),
/// reports and repairs (RE5b), projects and reservations (RE6), the
/// owner's monthly statement (RE9).
void main() {
  // FieldValue.serverTimestamp() binds the field-value factory the first time
  // it is used: make the fake Firestore first.
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 11, 9, 30);
  Timestamp at(int y, int m, int d, [int h = 12]) => Timestamp.fromDate(DateTime.utc(y, m, d, h));

  ReProperty property({String id = 'p1', String owner = 'own', String managedBy = 'owner', String status = ReStatus.published, String mandateId = '', String region = 'dla'}) => ReProperty.fromJson({
        'sectionId': 'sec',
        'regionId': region,
        'currency': 'XAF',
        'title': 'Villa $id',
        'ownerId': owner,
        'managedBy': managedBy,
        'status': status,
        'mandateId': mandateId,
      }, id: id);

  ReAgency agency({String id = 'ag', Object? fee = 8, String section = 'sec', String region = 'dla', String verification = 'approved', bool verified = true, bool active = true}) => ReAgency.fromJson({
        'name': 'Douala Immo',
        'sectionId': section,
        'regionId': region,
        'managementFee': fee,
        'verification': {'status': verification},
        'isDocumentVerify': verified,
        'isActive': active,
      }, id: id);

  ReMandate mandate({String id = 'm1', String propertyId = 'p1', String owner = 'own', String status = ReMandateStatus.requested, num? fee = 8, List<Map<String, dynamic>> history = const [], Timestamp? requestedAt}) =>
      ReMandate.fromJson({
        'propertyId': propertyId,
        'ownerId': owner,
        'agencyId': 'ag',
        'agencyName': 'Douala Immo',
        'regionId': 'dla',
        'feePercent': fee,
        'status': status,
        'history': history,
        'requestedAt': requestedAt,
      }, id: id);

  ReLease lease({String id = 'l1', String tenant = 'ten', String status = ReLeaseStatus.active, Timestamp? createdAt, String mandateId = '', String agencyId = '', Object? dueDay = 5}) => ReLease.fromJson({
        'propertyId': 'p1',
        'propertyTitle': 'Villa p1',
        'ownerId': 'own',
        'agencyId': agencyId,
        'mandateId': mandateId,
        'tenantId': tenant,
        'tenantName': 'Amina',
        'sectionId': 'sec',
        'regionId': 'dla',
        'currency': 'XAF',
        'rent': 150000,
        'charges': 10000,
        'deposit': 300000,
        'dueDay': dueDay,
        'status': status,
        'createdAt': createdAt,
      }, id: id);

  ReLeaseRent rent(String id, {String period = '2026-12', String status = ReRentStatus.due, String owner = 'own', String propertyId = 'p1', String title = 'Villa p1', String leaseId = 'l1', num amount = 150000, String currency = 'XAF', String via = '', Timestamp? paidAt, Map<String, dynamic>? split, num? commissionOwed, String agencyId = '', List<Map<String, dynamic>> repairs = const []}) =>
      ReLeaseRent.fromJson({
        'leaseId': leaseId,
        'period': period,
        'propertyId': propertyId,
        'propertyTitle': title,
        'ownerId': owner,
        'agencyId': agencyId,
        'tenantId': 'ten',
        'amount': amount,
        'currency': currency,
        'status': status,
        'paidVia': via,
        'paidAt': paidAt,
        'split': split,
        'commissionOwed': commissionOwed,
        'repairs': repairs,
      }, id: id);

  ReTicket ticket({String id = 't1', String status = ReTicketStatus.open, String tenant = 'ten', String urgency = 'normal', Timestamp? createdAt, List<Map<String, dynamic>> messages = const []}) => ReTicket.fromJson({
        'kind': ReTicketKind.repair,
        'title': 'Leak',
        'description': 'Water under the sink',
        'status': status,
        'tenantId': tenant,
        'urgency': urgency,
        'messages': messages,
        'createdAt': createdAt,
      }, id: id);

  ReRepair repair({String id = 'r1', String status = ReRepairStatus.waitingOwner, String owner = 'own', String paidBy = 'agency', String doneOn = '2026-12-03', num cost = 25000, Timestamp? createdAt}) => ReRepair.fromJson({
        'title': 'Pipe',
        'cost': cost,
        'currency': 'XAF',
        'doneOn': doneOn,
        'paidBy': paidBy,
        'status': status,
        'ownerId': owner,
        'createdAt': createdAt,
      }, id: id);

  ReProject project({String id = 'pr1', String status = ReProjectStatus.active, String agencyId = '', String ownerId = 'own', String ownerStatus = '', Object? hidden, String section = 'sec', String region = 'dla', Timestamp? createdAt}) => ReProject.fromJson({
        'title': 'Résidence $id',
        'agencyId': agencyId,
        'ownerId': ownerId,
        'ownerStatus': ownerStatus,
        'hidden': hidden,
        'sectionId': section,
        'regionId': region,
        'currency': 'XAF',
        'status': status,
        'createdAt': createdAt,
      }, id: id);

  RePresaleUnit unit({String id = 'u1', String projectId = 'pr1', String status = ReUnitStatus.available, num price = 25000000, String currency = ''}) => RePresaleUnit.fromJson({
        'projectId': projectId,
        'title': 'Flat $id',
        'price': price,
        'currency': currency,
        'status': status,
      }, id: id);

  ReReservation reservation({String id = 'rs1', String unitId = 'u1', String client = 'cli', String status = ReReservationStatus.requested, Timestamp? createdAt}) =>
      ReReservation.fromJson({'unitId': unitId, 'projectId': 'pr1', 'clientId': client, 'status': status, 'createdAt': createdAt}, id: id);

  group('RE4 agency management', () {
    test('a property can be handed when it is the owner’s, managed by them, not sold or archived, with no open mandate', () {
      expect(ReMandateRules.canHand(property(), 'own', const []), isTrue);
      expect(ReMandateRules.canHand(property(), 'other', const []), isFalse);
      expect(ReMandateRules.canHand(property(), '', const []), isFalse);
      expect(ReMandateRules.canHand(property(managedBy: 'agency'), 'own', const []), isFalse);
      expect(ReMandateRules.canHand(property(status: ReStatus.sold), 'own', const []), isFalse);
      expect(ReMandateRules.canHand(property(status: ReStatus.archived), 'own', const []), isFalse);
      expect(ReMandateRules.canHand(property(status: ReStatus.draft), 'own', const []), isTrue);
      for (final String s in [ReMandateStatus.requested, ReMandateStatus.active, ReMandateStatus.ending]) {
        expect(ReMandateRules.canHand(property(), 'own', [mandate(status: s)]), isFalse, reason: s);
      }
      for (final String s in [ReMandateStatus.refused, ReMandateStatus.cancelled, ReMandateStatus.ended]) {
        expect(ReMandateRules.canHand(property(), 'own', [mandate(status: s)]), isTrue, reason: s);
      }
      // Another property's open mandate does not count.
      expect(ReMandateRules.canHand(property(), 'own', [mandate(propertyId: 'p2')]), isTrue);
    });

    test('an agency is offered in the property’s section and region, active, approved, with a fee', () {
      expect(ReMandateRules.offers(agency(), property()), isTrue);
      expect(ReMandateRules.offers(agency(fee: null), property()), isFalse);
      expect(ReMandateRules.offers(agency(fee: 120), property()), isFalse, reason: 'a fee above 100 is no fee');
      expect(ReMandateRules.offers(agency(fee: 0), property()), isTrue);
      expect(ReMandateRules.offers(agency(region: 'yde'), property()), isFalse);
      expect(ReMandateRules.offers(agency(section: 'other'), property()), isFalse);
      expect(ReMandateRules.offers(agency(verification: 'pending'), property()), isFalse);
      expect(ReMandateRules.offers(agency(verified: false), property()), isFalse);
      expect(ReMandateRules.offers(agency(active: false), property()), isFalse);
    });

    test('the first thing that stops handing a property is named', () {
      ReMandateProblem? problem({ReProperty? p, ReAgency? a, bool accepted = true, num? shown = 8, List<ReMandate> mine = const []}) =>
          ReMandateRules.handProblem(property: p, agency: a, uid: 'own', mandates: mine, feeAccepted: accepted, feeShown: shown);
      expect(problem(a: agency()), ReMandateProblem.propertyRequired);
      expect(problem(p: property(managedBy: 'agency'), a: agency()), ReMandateProblem.propertyNotFree);
      expect(problem(p: property(), a: agency(), mine: [mandate()]), ReMandateProblem.propertyNotFree);
      expect(problem(p: property()), ReMandateProblem.agencyRequired);
      expect(problem(p: property(), a: agency(region: 'yde')), ReMandateProblem.agencyNotOffered);
      expect(problem(p: property(), a: agency(fee: 9)), ReMandateProblem.feeChanged);
      expect(problem(p: property(), a: agency(), accepted: false), ReMandateProblem.feeNotAccepted);
      expect(problem(p: property(), a: agency()), isNull);
      expect(problem(p: property(), a: agency(), shown: null), isNull);
    });

    test('the new mandate waits for the agency with the fee read now and one history line', () {
      final Map<String, dynamic> d = ReMandateRules.newMandate(id: 'rem_1', property: property(), agency: agency(fee: 7.5), uid: 'own', now: now);
      expect(d['status'], ReMandateStatus.requested);
      expect(d['feePercent'], 7.5);
      expect(d['ownerId'], 'own');
      expect(d['agencyId'], 'ag');
      expect(d['agencyName'], 'Douala Immo');
      expect(d['propertyTitle'], 'Villa p1');
      expect([d['sectionId'], d['regionId']], ['sec', 'dla']);
      for (final String k in ['requestedAt', 'createdAt', 'updatedAt']) {
        expect(d[k], isA<FieldValue>(), reason: k);
      }
      final List history = d['history'] as List;
      expect(history, hasLength(1));
      expect(history.single, {'at': Timestamp.fromDate(now), 'by': 'owner', 'action': 'requested', 'note': '7.5 %'});
      expect(d.containsKey('managedBy'), isFalse, reason: 'the property and its manager are the server’s');
      expect(ReMandateRules.newMandateId(now), matches(RegExp(r'^rem_\d+_[a-z0-9]{10}$')));
      expect(ReMandateRules.feeText(8), '8 %');
      expect(ReMandateRules.feeText(8.0), '8 %');
    });

    test('withdraw only while waiting, take back only while managed', () {
      expect(ReMandateRules.canWithdraw(mandate(), 'own'), isTrue);
      expect(ReMandateRules.canWithdraw(mandate(), 'other'), isFalse);
      expect(ReMandateRules.canWithdraw(mandate(status: ReMandateStatus.active), 'own'), isFalse);
      expect(ReMandateRules.canTakeBack(mandate(status: ReMandateStatus.active), 'own'), isTrue);
      expect(ReMandateRules.canTakeBack(mandate(status: ReMandateStatus.ending), 'own'), isFalse);
      expect(ReMandateRules.canTakeBack(mandate(), 'own'), isFalse);

      final Map<String, dynamic> first = ReMandateRules.historyLine(now.subtract(const Duration(days: 3)), 'requested', '8 %');
      final Map<String, dynamic> w = ReMandateRules.withdrawWrite(mandate(history: [first]), now);
      expect(w['status'], ReMandateStatus.cancelled);
      expect(w['history'], [first, ReMandateRules.historyLine(now, 'cancelled', '')]);
      expect(w.keys, unorderedEquals(['status', 'history', 'updatedAt']));
    });

    test('taking back gives notice: the agency keeps it the region’s days, or it comes back at once', () {
      final ReMandate m = mandate(status: ReMandateStatus.active, history: [ReMandateRules.historyLine(now, 'requested', '8 %')]);
      final Map<String, dynamic> t = ReMandateRules.takeBackWrite(m, noticeDays: 10, reason: '  Selling it  ', now: now);
      expect(t['status'], ReMandateStatus.ending);
      expect(t['noticeBy'], 'owner');
      expect(t['noticeAt'], isA<FieldValue>());
      expect(t['endsAt'], Timestamp.fromDate(now.add(const Duration(days: 10))));
      expect(t['endReason'], 'Selling it');
      expect((t['history'] as List).last, ReMandateRules.historyLine(now, 'notice', 'Selling it'));
      expect((t['history'] as List), hasLength(2));
      expect(t.keys, isNot(contains('managedBy')));
      expect(ReMandateRules.takeBackWrite(m, noticeDays: 0, reason: '', now: now)['endsAt'], isA<FieldValue>());
    });

    test('a property’s mandate: its mandateId, else its open one', () {
      final List<ReMandate> all = [mandate(id: 'm1', status: ReMandateStatus.ended), mandate(id: 'm2', status: ReMandateStatus.active), mandate(id: 'm3', propertyId: 'p2')];
      expect(ReMandateRules.of(property(mandateId: 'm1'), all)?.id, 'm1');
      expect(ReMandateRules.of(property(), all)?.id, 'm2');
      expect(ReMandateRules.of(property(id: 'p3'), all), isNull);
      final List<ReMandate> sorted = [mandate(id: 'a', status: ReMandateStatus.ended, requestedAt: at(2026, 12, 10)), mandate(id: 'b', requestedAt: at(2026, 11, 1)), mandate(id: 'c', status: ReMandateStatus.active, requestedAt: at(2026, 12, 1))]
        ..sort(ReMandateRules.listOrder);
      expect(sorted.map((m) => m.id), ['c', 'b', 'a']);
    });
  });

  group('RE5 leases and rents', () {
    test('a lease waiting for the tenant comes first, then the newest', () {
      final List<ReLease> l = [lease(id: 'a', createdAt: at(2026, 12, 1)), lease(id: 'b', status: ReLeaseStatus.pending, createdAt: at(2026, 10, 1)), lease(id: 'c', status: ReLeaseStatus.ended, createdAt: at(2026, 12, 5))]
        ..sort(ReLeaseRules.listOrder);
      expect(l.map((x) => x.id), ['b', 'c', 'a']);
      expect(lease().monthly, 160000);
    });

    test('the due day stays between 1 and 28, in the period’s month', () {
      expect(lease(dueDay: 31).dueDay, 28);
      expect(lease(dueDay: 0).dueDay, 1);
      expect(lease(dueDay: null).dueDay, 1);
      expect(ReLeaseRules.dueOn('2027-02', 31), DateTime(2027, 2, 28));
      expect(ReLeaseRules.dueOn('2026-12', 5), DateTime(2026, 12, 5));
      expect(ReLeaseRules.dueOn('2026-13', 5), isNull);
      expect(ReLeaseRules.dueOn('', 5), isNull);
      expect(ReLeaseRules.monthOf('2026-1'), isNull);
    });

    test('Pay the rent opens the oldest rent due or late; the late ones are counted', () {
      final List<ReLeaseRent> rents = [
        rent('r1', period: '2026-12'),
        rent('r2', period: '2026-10', status: ReRentStatus.paid),
        rent('r3', period: '2026-11', status: ReRentStatus.late),
        rent('r4', period: '2026-09', status: ReRentStatus.declared),
      ];
      expect(ReLeaseRules.rentToPay(rents)?.id, 'r3');
      expect(ReLeaseRules.lateCount(rents), 1);
      expect(ReLeaseRules.rentToPay([rent('x', status: ReRentStatus.paid)]), isNull);
      expect((List.of(rents)..sort(ReLeaseRules.rentsNewestFirst)).map((r) => r.id), ['r1', 'r3', 'r2', 'r4']);
    });

    test('a rent’s wallet lines: their title and month, their order is a rent', () {
      expect(ReRentWalletLine.title('Real Estate rent 2026-10'), (key: ReRentWalletLine.rentKey, period: '2026-10'));
      expect(ReRentWalletLine.title(' Real Estate repair reimbursement 2027-01 '), (key: ReRentWalletLine.repairKey, period: '2027-01'));
      expect(ReRentWalletLine.title('Real Estate rent 2026-13'), isNull);
      expect(ReRentWalletLine.title('Real Estate rent'), isNull);
      expect(ReRentWalletLine.title('Real Estate estimate'), isNull);
      expect(ReRentWalletLine.title(null), isNull);
      expect(ReRentWalletLine.isRentOrder('rel_1796962477971_qa9ipqzjo1_2026-10'), isTrue);
      expect(ReRentWalletLine.isRentOrder('rer_1796958061318_qaest00001'), isFalse);
      expect(ReRentWalletLine.isRentOrder(null), isFalse);
    });

    test('a rent push opens the rent while it is to pay, else the lease', () {
      expect(ReLeaseRules.pushOpensRent(rent('r', status: ReRentStatus.due)), isTrue);
      expect(ReLeaseRules.pushOpensRent(rent('r', status: ReRentStatus.late)), isTrue);
      expect(ReLeaseRules.pushOpensRent(rent('r', status: ReRentStatus.declared)), isFalse);
      expect(ReLeaseRules.pushOpensRent(rent('r', status: ReRentStatus.paid)), isFalse);
      expect(ReLeaseRules.pushOpensRent(null), isFalse);
    });

    test('the tenant answers only their own lease, while it waits', () {
      expect(ReLeaseRules.awaitsTenant(lease(status: ReLeaseStatus.pending), 'ten'), isTrue);
      expect(ReLeaseRules.awaitsTenant(lease(status: ReLeaseStatus.pending), 'other'), isFalse);
      expect(ReLeaseRules.awaitsTenant(lease(), 'ten'), isFalse);
    });

    test('the website’s pages of the leases and rents', () {
      expect(ReLeaseRules.leasesPage().toString(), 'https://spideli.com/my-rentals');
      expect(ReLeaseRules.leasePage('l 1', base: 'http://127.0.0.1:18091/').toString(), 'http://127.0.0.1:18091/my-rentals/l%201');
      expect(ReLeaseRules.rentPage('l1_2026-12').toString(), 'https://spideli.com/my-rentals/rent/l1_2026-12');
    });
  });

  group('RE5b reports and repairs', () {
    test('a report needs the tenant’s active lease, a kind, a subject, a description and 6 photos at most', () {
      ReTicketProblem? problem({ReLease? l, String uid = 'ten', String kind = ReTicketKind.repair, String title = 'Leak', String description = 'Water', int photos = 0}) =>
          ReTicketRules.reportProblem(lease: l ?? lease(), uid: uid, kind: kind, title: title, description: description, photos: photos);
      expect(problem(), isNull);
      expect(problem(l: lease(status: ReLeaseStatus.pending)), ReTicketProblem.leaseNotActive);
      expect(problem(l: lease(status: ReLeaseStatus.ended)), ReTicketProblem.leaseNotActive);
      expect(problem(uid: 'other'), ReTicketProblem.leaseNotActive);
      expect(problem(kind: 'other'), ReTicketProblem.kindRequired);
      expect(problem(kind: ReTicketKind.complaint), isNull);
      expect(problem(title: '   '), ReTicketProblem.titleRequired);
      expect(problem(title: 'x' * 121), ReTicketProblem.titleTooLong);
      expect(problem(title: 'x' * 120), isNull);
      expect(problem(description: ''), ReTicketProblem.descriptionRequired);
      expect(problem(description: 'x' * 2001), ReTicketProblem.descriptionTooLong);
      expect(problem(photos: 7), ReTicketProblem.tooManyPhotos);
      expect(problem(photos: 6), isNull);
    });

    test('the new report is open, copied from the lease, with no message and no repair', () {
      final Map<String, dynamic> d = ReTicketRules.newTicket(
        id: 'rtk_1',
        lease: lease(agencyId: 'ag'),
        uid: 'ten',
        tenantName: ' Amina ',
        kind: ReTicketKind.repair,
        title: ' Leak ',
        description: ' Water under the sink ',
        urgent: true,
        photos: const ['https://x.test/a.jpg'],
      );
      expect(d['status'], ReTicketStatus.open);
      expect(d['messages'], isEmpty);
      expect([d['repairId'], d['closedAt'], d['closedBy'], d['source']], ['', null, '', 'app']);
      expect([d['leaseId'], d['propertyId'], d['ownerId'], d['agencyId'], d['regionId']], ['l1', 'p1', 'own', 'ag', 'dla']);
      expect([d['title'], d['description'], d['tenantName']], ['Leak', 'Water under the sink', 'Amina']);
      expect(d['urgency'], 'urgent');
      final ReTicket t = ReTicket.fromJson(d, id: 'rtk_1');
      expect(t.urgent, isTrue);
      expect(t.isClosed, isFalse);
      expect(ReTicketRules.newTicketId(now), matches(RegExp(r'^rtk_\d+_[a-z0-9]{10}$')));
    });

    test('a reply adds one message by the tenant; a solved report opens again; a closed one takes none', () {
      final Map<String, dynamic> old = {'at': Timestamp.fromDate(now.subtract(const Duration(days: 1))), 'by': 'agency', 'name': 'Douala Immo', 'text': 'We come tomorrow', 'photos': <String>[]};
      final Map<String, dynamic> w = ReTicketRules.replyWrite(ticket(status: ReTicketStatus.solved, messages: [old]), name: ' Amina ', text: ' Still leaking ', photos: const ['p.jpg'], now: now);
      expect(w['messages'], [
        old,
        {'at': Timestamp.fromDate(now), 'by': 'tenant', 'name': 'Amina', 'text': 'Still leaking', 'photos': ['p.jpg']},
      ]);
      expect(w['status'], ReTicketStatus.open);
      expect(ReTicketRules.replyWrite(ticket(), name: 'A', text: 'x', photos: const [], now: now).containsKey('status'), isFalse);

      expect(ReTicketRules.replyProblem(ticket(), 'ten', text: 'Hello', photos: 0), isNull);
      expect(ReTicketRules.replyProblem(ticket(), 'ten', text: '', photos: 1), isNull);
      expect(ReTicketRules.replyProblem(ticket(), 'ten', text: '  ', photos: 0), ReTicketProblem.replyEmpty);
      expect(ReTicketRules.replyProblem(ticket(), 'ten', text: 'x' * 2001, photos: 0), ReTicketProblem.replyTooLong);
      expect(ReTicketRules.replyProblem(ticket(), 'ten', text: 'x', photos: 5), ReTicketProblem.tooManyReplyPhotos);
      expect(ReTicketRules.replyProblem(ticket(status: ReTicketStatus.closed), 'ten', text: 'x', photos: 0), ReTicketProblem.closed);
      expect(ReTicketRules.replyProblem(ticket(), 'other', text: 'x', photos: 0), ReTicketProblem.closed);

      final Map<String, dynamic> c = ReTicketRules.closeWrite();
      expect([c['status'], c['closedBy']], [ReTicketStatus.closed, 'tenant']);
      expect(c['closedAt'], isA<FieldValue>());
    });

    test('open reports first (urgent first), then solved, then closed', () {
      final List<ReTicket> t = [
        ticket(id: 'closed', status: ReTicketStatus.closed, createdAt: at(2026, 12, 10)),
        ticket(id: 'solved', status: ReTicketStatus.solved, createdAt: at(2026, 12, 9)),
        ticket(id: 'open', createdAt: at(2026, 12, 8)),
        ticket(id: 'urgent', urgency: 'urgent', createdAt: at(2026, 12, 1)),
        ticket(id: 'working', status: ReTicketStatus.inProgress, createdAt: at(2026, 12, 7)),
      ]..sort(ReTicketRules.listOrder);
      expect(t.map((x) => x.id), ['urgent', 'open', 'working', 'solved', 'closed']);
    });

    test('the owner answers a repair waiting for them; refusing needs a note', () {
      expect(ReRepairRules.canAnswer(repair(), 'own'), isTrue);
      expect(ReRepairRules.canAnswer(repair(), 'other'), isFalse);
      expect(ReRepairRules.canAnswer(repair(status: ReRepairStatus.approved), 'own'), isFalse);
      expect(ReRepairRules.answerProblem(repair(), 'own', approve: true, note: ''), isNull);
      expect(ReRepairRules.answerProblem(repair(), 'own', approve: false, note: '  '), ReRepairProblem.noteRequired);
      expect(ReRepairRules.answerProblem(repair(), 'own', approve: false, note: 'Too expensive'), isNull);
      expect(ReRepairRules.answerProblem(repair(), 'own', approve: true, note: 'x' * 1001), ReRepairProblem.noteTooLong);
      expect(ReRepairRules.answerProblem(repair(status: ReRepairStatus.recorded), 'own', approve: true, note: ''), ReRepairProblem.notWaiting);

      final Map<String, dynamic> a = ReRepairRules.approveWrite(repair(cost: 42000), note: ' OK ');
      expect([a['status'], a['remaining']], [ReRepairStatus.approved, 42000]);
      expect((a['ownerAnswer'] as Map)['note'], 'OK');
      expect(a['approvedAt'], isA<FieldValue>());
      final Map<String, dynamic> r = ReRepairRules.refuseWrite(note: ' Too expensive ');
      expect(r['status'], ReRepairStatus.refused);
      expect((r['ownerAnswer'] as Map)['note'], 'Too expensive');
      expect(r.containsKey('remaining'), isFalse);

      final List<ReRepair> sorted = [repair(id: 'a', status: ReRepairStatus.recorded, createdAt: at(2026, 12, 10)), repair(id: 'b', createdAt: at(2026, 12, 1))]..sort(ReRepairRules.listOrder);
      expect(sorted.map((x) => x.id), ['b', 'a']);
    });
  });

  group('RE6 projects and reservations', () {
    test('a project is public unless cancelled, hidden, or an agency’s waiting for its owner', () {
      expect(ReProjectRules.isPublic(project()), isTrue);
      expect(ReProjectRules.isPublic(project(status: ReProjectStatus.completed)), isTrue);
      expect(ReProjectRules.isPublic(project(status: ReProjectStatus.cancelled)), isFalse);
      expect(ReProjectRules.isPublic(project(hidden: {'by': 'admin', 'reason': 'Fake'})), isFalse);
      expect(ReProjectRules.isPublic(project(hidden: <String, dynamic>{})), isTrue);
      expect(ReProjectRules.isPublic(project(agencyId: 'ag', ownerStatus: ReOwnerStatus.pending)), isFalse);
      expect(ReProjectRules.isPublic(project(agencyId: 'ag', ownerStatus: ReOwnerStatus.refused)), isFalse);
      expect(ReProjectRules.isPublic(project(agencyId: 'ag', ownerStatus: ReOwnerStatus.accepted)), isTrue);
      expect(ReProjectRules.isPublic(project(agencyId: 'ag', ownerId: '')), isTrue, reason: 'the agency’s own project');
      expect(ReProjectRules.listed(project(), sectionId: 'sec', customerRegions: const []), isTrue);
      expect(ReProjectRules.listed(project(), sectionId: 'sec', customerRegions: const ['yde']), isFalse);
      expect(ReProjectRules.listed(project(), sectionId: 'other', customerRegions: const []), isFalse);
    });

    test('the units available and the lowest available price', () {
      final s = ReProjectRules.unitsSummary([unit(id: 'a', price: 30000000), unit(id: 'b', price: 21000000, status: ReUnitStatus.sold), unit(id: 'c', price: 25000000)]);
      expect([s.available, s.from], [2, 25000000]);
      final none = ReProjectRules.unitsSummary([unit(status: ReUnitStatus.reserved)]);
      expect([none.available, none.from], [0, null]);
      final List<RePresaleUnit> sorted = [unit(id: 'x', status: ReUnitStatus.sold, price: 1), unit(id: 'y', price: 9), unit(id: 'z', price: 5)]..sort(ReProjectRules.unitOrder);
      expect(sorted.map((u) => u.id), ['z', 'y', 'x']);
      final List<ReProject> home = [project(id: 'done', status: ReProjectStatus.completed, createdAt: at(2026, 12, 10)), project(id: 'new', createdAt: at(2026, 11, 1))]..sort(ReProjectRules.homeOrder);
      expect(home.map((p) => p.id), ['new', 'done']);
    });

    test('the owner answers an agency’s project while it waits for them', () {
      final ReProject waiting = project(agencyId: 'ag', ownerStatus: ReOwnerStatus.pending);
      expect(ReProjectRules.waitingForOwner(waiting), isTrue);
      expect(ReProjectRules.canAnswer(waiting, 'own'), isTrue);
      expect(ReProjectRules.canAnswer(waiting, 'other'), isFalse);
      expect(ReProjectRules.canAnswer(project(), 'own'), isFalse, reason: 'their own project waits for nobody');
      expect(ReProjectRules.canAnswer(project(agencyId: 'ag', ownerStatus: ReOwnerStatus.accepted), 'own'), isFalse);
      expect(ReProjectRules.ownerAnswerWrite(accept: true)['ownerStatus'], ReOwnerStatus.accepted);
      expect(ReProjectRules.ownerAnswerWrite(accept: false)['ownerStatus'], ReOwnerStatus.refused);
      expect(ReProjectRules.left(1000000, 250000), 750000);
      expect(ReProjectRules.left(null, 250000), isNull);
    });

    test('a reservation request: signed in, an active public project not the customer’s, an available unit not asked yet', () {
      ReReservationProblem? problem({ReProject? p, RePresaleUnit? u, bool noUnit = false, String uid = 'cli', String userAgencyId = '', String authorId = '', List<ReReservation> mine = const [], String message = ''}) =>
          ReProjectRules.reservationProblem(project: p ?? project(), unit: noUnit ? null : (u ?? unit()), uid: uid, userAgencyId: userAgencyId, agencyAuthorId: authorId, mine: mine, message: message);
      expect(problem(), isNull);
      expect(problem(uid: ''), ReReservationProblem.signIn);
      expect(problem(p: project(status: ReProjectStatus.completed)), ReReservationProblem.projectClosed);
      expect(problem(p: project(hidden: {'by': 'admin'})), ReReservationProblem.projectClosed);
      expect(problem(p: project(agencyId: 'ag', ownerStatus: ReOwnerStatus.pending)), ReReservationProblem.projectClosed);
      expect(problem(uid: 'own'), ReReservationProblem.ownProject);
      expect(problem(p: project(agencyId: 'ag', ownerId: ''), userAgencyId: 'ag'), ReReservationProblem.ownProject);
      expect(problem(p: project(agencyId: 'ag', ownerId: ''), authorId: 'cli'), ReReservationProblem.ownProject);
      expect(ReReservationProblem.ownProject.message, 'This is your own project.');
      expect(problem(noUnit: true), ReReservationProblem.unitRequired);
      expect(problem(u: unit(status: ReUnitStatus.reserved)), ReReservationProblem.unitTaken);
      expect(problem(u: unit(projectId: 'other')), ReReservationProblem.unitTaken);
      expect(problem(mine: [reservation()]), ReReservationProblem.alreadyAsked);
      expect(ReReservationProblem.alreadyAsked.message, 'You have already asked to reserve this unit.');
      expect(problem(mine: [reservation(status: ReReservationStatus.confirmed)]), ReReservationProblem.alreadyAsked);
      expect(problem(mine: [reservation(status: ReReservationStatus.refused)]), isNull, reason: 'a refused request can be asked again');
      expect(problem(mine: [reservation(unitId: 'u2')]), isNull);
      expect(problem(message: 'x' * 1001), ReReservationProblem.messageTooLong);
    });

    test('the reservation request copies the unit and the project; nothing is paid', () {
      final Map<String, dynamic> d = ReProjectRules.newReservation(id: 'rsv_1', unit: unit(price: 25000000), project: project(agencyId: 'ag', ownerStatus: ReOwnerStatus.accepted), uid: 'cli', clientName: ' Jean ', message: ' Call me ');
      expect([d['status'], d['deposit'], d['answer'], d['source']], [ReReservationStatus.requested, null, '', 'app']);
      expect([d['unitId'], d['unitTitle'], d['projectId'], d['agencyId'], d['ownerId']], ['u1', 'Flat u1', 'pr1', 'ag', 'own']);
      expect([d['price'], d['currency'], d['clientId'], d['clientName'], d['message']], [25000000, 'XAF', 'cli', 'Jean', 'Call me']);
      expect(ReProjectRules.newReservationId(now), matches(RegExp(r'^rsv_\d+_[a-z0-9]{10}$')));

      expect(ReProjectRules.canCancel(reservation(), 'cli'), isTrue);
      expect(ReProjectRules.canCancel(reservation(), 'other'), isFalse);
      expect(ReProjectRules.canCancel(reservation(status: ReReservationStatus.confirmed), 'cli'), isFalse);
      final Map<String, dynamic> c = ReProjectRules.cancelWrite();
      expect([c['status'], c['cancelledBy'], c['answer']], [ReReservationStatus.cancelled, 'client', '']);
    });
  });

  group('RE9 the monthly statement', () {
    test('this month and the 23 before, in UTC', () {
      final List<String> m = ReStatementRules.months(DateTime.utc(2026, 12, 31, 23, 30));
      expect(m, hasLength(24));
      expect([m.first, m[1], m.last], ['2026-12', '2026-11', '2025-01']);
      expect(ReStatementRules.months(DateTime.utc(2027, 1, 1, 0, 30)).first, '2027-01');
      expect(ReStatementRules.range('2026-12'), (DateTime.utc(2026, 12), DateTime.utc(2027, 1)));
      expect(ReStatementRules.range('2026-13'), isNull);
    });

    test('a rent paid through Spideli shows its split; one paid outside the commission owed and the agency’s fee', () {
      final ReStatementLine s = ReStatementRules.line(rent('a', status: ReRentStatus.paid, via: ReRentVia.spideli, split: {'commission': 7500, 'agencyShare': 12000, 'ownerShare': 125500}, repairs: [{'repairId': 'r1', 'title': 'Pipe', 'amount': 5000, 'via': 'spideli'}]));
      expect([s.throughSpideli, s.amount, s.commission, s.fee, s.repairs, s.net], [true, 150000, 7500, 12000, 5000, 125500]);

      final ReStatementLine o = ReStatementRules.line(rent('b', status: ReRentStatus.paid, via: ReRentVia.outside, commissionOwed: 7500, agencyId: 'ag', repairs: [{'amount': 5000}]), feePercent: 8);
      expect([o.throughSpideli, o.amount, o.commission, o.fee, o.repairs, o.net], [false, 150000, 7500, 12000, 5000, 125500]);

      final ReStatementLine own = ReStatementRules.line(rent('c', status: ReRentStatus.paid, via: ReRentVia.outside, commissionOwed: 7500), feePercent: 8);
      expect([own.fee, own.net], [0, 142500], reason: 'no agency: no fee');

      final ReStatementLine small = ReStatementRules.line(rent('d', amount: 10000, status: ReRentStatus.paid, via: ReRentVia.outside, commissionOwed: 500, repairs: [{'amount': 50000}]));
      expect(small.net, 0, reason: 'never below nothing');

      expect(ReStatementRules.line(rent('e', amount: 150001, status: ReRentStatus.paid, via: ReRentVia.outside, agencyId: 'ag'), feePercent: 7.5).fee, 11250);
      expect(ReStatementRules.line(rent('f', amount: 1000.5, currency: 'EUR', status: ReRentStatus.paid, via: ReRentVia.outside, agencyId: 'ag'), feePercent: 7.5).fee, 75.04);
    });

    test('the month’s paid rents by property, their totals, the unpaid rents and the repairs the owner paid', () {
      final List<ReLeaseRent> rents = [
        rent('b1', propertyId: 'pB', title: 'Bastos flat', leaseId: 'l2', status: ReRentStatus.paid, via: ReRentVia.outside, agencyId: 'ag', commissionOwed: 7500, paidAt: at(2026, 12, 20)),
        rent('a1', propertyId: 'pA', title: 'Akwa villa', status: ReRentStatus.paid, via: ReRentVia.spideli, split: {'commission': 7500, 'agencyShare': 0, 'ownerShare': 142500}, paidAt: Timestamp.fromDate(DateTime.utc(2026, 12, 31, 23, 30))),
        rent('a0', propertyId: 'pA', title: 'Akwa villa', period: '2026-11', status: ReRentStatus.paid, via: ReRentVia.spideli, split: {'ownerShare': 142500}, paidAt: at(2026, 11, 30)),
        rent('a2', propertyId: 'pA', title: 'Akwa villa', period: '2027-01', status: ReRentStatus.paid, via: ReRentVia.spideli, split: {'ownerShare': 142500}, paidAt: Timestamp.fromDate(DateTime.utc(2027, 1, 1))),
        rent('u1', period: '2026-12'),
        rent('u2', period: '2026-11', status: ReRentStatus.late),
        rent('u3', period: '2026-12', status: ReRentStatus.declared),
        rent('u4', period: '2027-01'),
        rent('x1', owner: 'someone', status: ReRentStatus.paid, via: ReRentVia.spideli, paidAt: at(2026, 12, 5)),
      ];
      final ReStatement s = ReStatementRules.build(
        month: '2026-12',
        uid: 'own',
        rents: rents,
        leases: {'l2': lease(id: 'l2', mandateId: 'm2', agencyId: 'ag')},
        mandates: {'m2': mandate(id: 'm2', status: ReMandateStatus.active, fee: 8)},
        repairs: [repair(id: 'o1', paidBy: 'owner', doneOn: '2026-12-03'), repair(id: 'o2', paidBy: 'agency'), repair(id: 'o3', paidBy: 'owner', doneOn: '2026-11-30'), repair(id: 'o4', owner: 'someone', paidBy: 'owner')],
      );
      expect(s.properties.map((p) => p.title), ['Akwa villa', 'Bastos flat']);
      expect(s.properties.first.lines.map((l) => l.rent.id), ['a1'], reason: 'paid in December in UTC only');
      final ReStatementLine b = s.properties.last.lines.single;
      expect([b.fee, b.net], [12000, 130500], reason: 'the fee of the lease’s mandate');
      expect(s.properties.last.totals['XAF']!.net, 130500);
      expect(s.grandTotals['XAF']!.amount, 300000);
      expect(s.grandTotals['XAF']!.commission, 15000);
      expect(s.grandTotals['XAF']!.net, 273000);
      expect(s.unpaid.map((r) => r.id), ['u2', 'u1', 'u3']);
      expect(s.ownerRepairs.map((r) => r.id), ['o1']);
      expect(s.isEmpty, isFalse);
      expect(ReStatementRules.build(month: '2025-01', uid: 'own', rents: rents.where((r) => r.isPaid), leases: const {}, mandates: const {}, repairs: const []).isEmpty, isTrue);
      expect(ReStatementRules.build(month: '2026-12', uid: '', rents: rents, leases: const {}, mandates: const {}, repairs: const []).isEmpty, isTrue);
    });
  });
}
