import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_records_service.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/re_statement_pdf.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Real Estate phase 2, the owner mode of the Driver app: what
/// ReOwnerRecordsService reads and writes for agency management (RE4), the
/// repairs (RE5b), the agencies' projects (RE6) and the statement (RE9).
/// The PDF's labels (English).
ReStatementPdfLabels pdfLabels() => ReStatementPdfLabels(
    title: 'Monthly statement',
    month: 'Month',
    owner: 'Owner',
    generatedOn: 'Generated on',
    period: 'Month',
    paidOn: 'Paid on',
    how: 'How it was paid',
    rent: 'Rent',
    commission: "Spideli's commission",
    agencyFee: "The agency's fee",
    repairs: 'Repairs',
    net: 'Your net',
    total: 'Total',
    allProperties: 'All your properties',
    unpaid: 'Rents not paid yet',
    property: 'Property',
    state: 'State',
    amount: 'Amount',
    ownerRepairs: 'Repairs you paid',
    day: 'Day',
    what: 'What',
    cost: 'Cost',
    nothing: 'Nothing this month',
    note: 'Through Spideli: ...',
    page: 'Page',
    viaLabel: (via) => via == ReRentVia.spideli ? 'Through Spideli' : 'Outside Spideli',
    stateLabel: (r) => r.status,
  );

void main() {
  // FieldValue.serverTimestamp() binds the field-value factory the first time
  // it is used: make the fake Firestore first.
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 11, 10);
  late FakeFirebaseFirestore db;

  Future<Map<String, dynamic>?> doc(String collection, String id) async => (await db.collection(collection).doc(id).get()).data();

  Future<ReProperty> property({String id = 'p1', String managedBy = 'owner'}) async {
    final Map<String, dynamic> data = {'sectionId': 'sec', 'regionId': 'dla', 'currency': 'XAF', 'title': 'Villa $id', 'ownerId': 'own', 'managedBy': managedBy, 'status': ReStatus.published};
    await db.collection(ReCollections.properties).doc(id).set(data);
    return ReProperty.fromJson(data, id: id);
  }

  Future<ReAgency> agency({num fee = 8}) async {
    final Map<String, dynamic> data = {'name': 'Douala Immo', 'sectionId': 'sec', 'regionId': 'dla', 'managementFee': fee, 'verification': {'status': 'approved'}, 'isDocumentVerify': true, 'isActive': true};
    await db.collection(ReCollections.agencies).doc('ag').set(data);
    return ReAgency.fromJson(data, id: 'ag');
  }

  Future<ReMandate> mandate(String status, {String id = 'm1'}) async {
    final Map<String, dynamic> data = {
      'propertyId': 'p1',
      'ownerId': 'own',
      'agencyId': 'ag',
      'agencyName': 'Douala Immo',
      'regionId': 'dla',
      'feePercent': 8,
      'status': status,
      'history': [ReMandateRules.historyLine(now.subtract(const Duration(days: 20)), 'requested', '8 %')],
    };
    await db.collection(ReCollections.mandates).doc(id).set(data);
    return ReMandate.fromJson(data, id: id);
  }

  Future<void> expectRefused(Future<Object?> Function() action, String message) async {
    try {
      await action();
      fail('expected "$message"');
    } on ReOwnerException catch (e) {
      expect(e.message, message);
    }
  }

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    ReOwnerRecordsService.uidSource = () => 'own';
    ReOwnerRecordsService.now = () => now;
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
  });

  group('RE4 agency management', () {
    test('the agencies offered: the property’s section and region, approved, with a fee', () async {
      final ReProperty p = await property();
      await agency();
      await db.collection(ReCollections.agencies).doc('other_region').set({'name': 'Yaoundé Immo', 'sectionId': 'sec', 'regionId': 'yde', 'managementFee': 5, 'verification': {'status': 'approved'}, 'isDocumentVerify': true});
      await db.collection(ReCollections.agencies).doc('no_fee').set({'name': 'Akwa Homes', 'sectionId': 'sec', 'regionId': 'dla', 'verification': {'status': 'approved'}, 'isDocumentVerify': true});
      expect((await ReOwnerRecordsService.agenciesFor(p)).map((a) => a.id), ['ag']);
    });

    test('handing a property writes a mandate waiting for the agency, with its fee; the property is not changed', () async {
      final ReProperty p = await property();
      final ReAgency a = await agency();
      final String id = await ReOwnerRecordsService.handToAgency(property: p, agency: a, feeAccepted: true, feeShown: 8);
      expect(id, matches(RegExp(r'^rem_\d+_[a-z0-9]{10}$')));
      final Map<String, dynamic> m = (await doc(ReCollections.mandates, id))!;
      expect([m['status'], m['ownerId'], m['agencyId'], m['feePercent'], m['propertyId']], [ReMandateStatus.requested, 'own', 'ag', 8, 'p1']);
      expect((m['history'] as List).single['action'], 'requested');
      expect((await doc(ReCollections.properties, 'p1'))!['managedBy'], 'owner');
    });

    test('a fee changed meanwhile, a fee not accepted or a property already asked is refused, and nothing is written', () async {
      final ReProperty p = await property();
      final ReAgency shown = await agency();
      await agency(fee: 9);
      await expectRefused(() => ReOwnerRecordsService.handToAgency(property: p, agency: shown, feeAccepted: true, feeShown: 8), ReMandateProblem.feeChanged.message);
      await expectRefused(() => ReOwnerRecordsService.handToAgency(property: p, agency: shown, feeAccepted: false, feeShown: 9), ReMandateProblem.feeNotAccepted.message);
      expect((await db.collection(ReCollections.mandates).get()).docs, isEmpty);
      await mandate(ReMandateStatus.requested);
      await expectRefused(() => ReOwnerRecordsService.handToAgency(property: p, agency: shown, feeAccepted: true, feeShown: 9), ReMandateProblem.propertyNotFree.message);
      expect((await db.collection(ReCollections.mandates).get()).docs, hasLength(1));
    });

    test('offline, nothing is sent', () async {
      final ReProperty p = await property();
      final ReAgency a = await agency();
      NetworkMonitor.probe = () async => false;
      await expectLater(ReOwnerRecordsService.handToAgency(property: p, agency: a, feeAccepted: true, feeShown: 8), throwsA(isA<OfflineException>()));
      expect((await db.collection(ReCollections.mandates).get()).docs, isEmpty);
    });

    test('a request is withdrawn while it waits, once', () async {
      final ReMandate m = await mandate(ReMandateStatus.requested);
      await ReOwnerRecordsService.withdraw(m);
      final Map<String, dynamic> d = (await doc(ReCollections.mandates, 'm1'))!;
      expect(d['status'], ReMandateStatus.cancelled);
      expect((d['history'] as List).map((h) => h['action']), ['requested', 'cancelled']);
      await expectRefused(() => ReOwnerRecordsService.withdraw(m), ReMandateProblem.notAllowed.message);
    });

    test('taking a property back gives the region’s notice (30 days when it sets none, at once with 0)', () async {
      ReMandate m = await mandate(ReMandateStatus.active);
      await db.collection(ReCollections.settings).doc('dla').set({'mandateNoticeDays': 10});
      expect(await ReOwnerRecordsService.takeBack(m, reason: ' Selling '), 10);
      Map<String, dynamic> d = (await doc(ReCollections.mandates, 'm1'))!;
      expect([d['status'], d['noticeBy'], d['endReason']], [ReMandateStatus.ending, 'owner', 'Selling']);
      expect((d['endsAt'] as Timestamp).toDate(), now.add(const Duration(days: 10)));
      await expectRefused(() => ReOwnerRecordsService.takeBack(m, reason: ''), ReMandateProblem.notAllowed.message);

      m = await mandate(ReMandateStatus.active, id: 'm2');
      await db.collection(ReCollections.settings).doc('dla').delete();
      expect(await ReOwnerRecordsService.takeBack(m, reason: ''), ReMandateRules.defaultNoticeDays);

      m = await mandate(ReMandateStatus.active, id: 'm3');
      await db.collection(ReCollections.settings).doc('dla').set({'mandateNoticeDays': 0});
      expect(await ReOwnerRecordsService.takeBack(m, reason: ''), 0);
      d = (await doc(ReCollections.mandates, 'm3'))!;
      expect(d['status'], ReMandateStatus.ending);
      expect(d['endsAt'], isA<Timestamp>());

      await expectRefused(() => ReOwnerRecordsService.takeBack(m, reason: 'x' * 1001), ReMandateProblem.reasonTooLong.message);
    });

    test('only the owner’s mandates are listed, open ones first', () async {
      await mandate(ReMandateStatus.ended, id: 'm_old');
      await mandate(ReMandateStatus.active, id: 'm_now');
      await db.collection(ReCollections.mandates).doc('theirs').set({'ownerId': 'someone', 'status': ReMandateStatus.active});
      expect((await ReOwnerRecordsService.myMandates().first).map((m) => m.id), ['m_now', 'm_old']);
    });
  });

  group('RE5b repairs', () {
    Future<ReRepair> repair({String status = ReRepairStatus.waitingOwner}) async {
      final Map<String, dynamic> data = {'title': 'Pipe', 'cost': 25000, 'currency': 'XAF', 'paidBy': 'agency', 'status': status, 'ownerId': 'own', 'agencyId': 'ag'};
      await db.collection(ReCollections.repairs).doc('r1').set(data);
      return ReRepair.fromJson(data, id: 'r1');
    }

    test('approving takes all of the cost from the next rents', () async {
      final ReRepair r = await repair();
      await ReOwnerRecordsService.answerRepair(r, approve: true, note: ' Fine ');
      final Map<String, dynamic> d = (await doc(ReCollections.repairs, 'r1'))!;
      expect([d['status'], d['remaining'], (d['ownerAnswer'] as Map)['note']], [ReRepairStatus.approved, 25000, 'Fine']);
      await expectRefused(() => ReOwnerRecordsService.answerRepair(r, approve: false, note: 'No'), ReRepairProblem.notWaiting.message);
    });

    test('refusing needs a note and leaves nothing to take', () async {
      final ReRepair r = await repair();
      await expectRefused(() => ReOwnerRecordsService.answerRepair(r, approve: false, note: ' '), ReRepairProblem.noteRequired.message);
      await ReOwnerRecordsService.answerRepair(r, approve: false, note: 'Too expensive');
      final Map<String, dynamic> d = (await doc(ReCollections.repairs, 'r1'))!;
      expect([d['status'], d.containsKey('remaining')], [ReRepairStatus.refused, false]);
    });

    test('a repair the agency already recorded is not answered', () async {
      final ReRepair local = await repair();
      await db.collection(ReCollections.repairs).doc('r1').update({'status': ReRepairStatus.recorded});
      await expectRefused(() => ReOwnerRecordsService.answerRepair(local, approve: true, note: ''), ReRepairProblem.notWaiting.message);
    });
  });

  group('RE6 projects', () {
    Future<ReProject> project({String ownerStatus = ReOwnerStatus.pending}) async {
      final Map<String, dynamic> data = {'title': 'Résidence Bonapriso', 'agencyId': 'ag', 'ownerId': 'own', 'ownerStatus': ownerStatus, 'sectionId': 'sec', 'regionId': 'dla', 'status': ReProjectStatus.active};
      await db.collection(ReCollections.projects).doc('pr1').set(data);
      return ReProject.fromJson(data, id: 'pr1');
    }

    test('the owner accepts an agency’s project once', () async {
      final ReProject p = await project();
      await ReOwnerRecordsService.answerProject(p, accept: true);
      expect((await doc(ReCollections.projects, 'pr1'))!['ownerStatus'], ReOwnerStatus.accepted);
      await expectRefused(() => ReOwnerRecordsService.answerProject(p, accept: false), 'This project was already answered.');
      expect((await doc(ReCollections.projects, 'pr1'))!['ownerStatus'], ReOwnerStatus.accepted);
    });

    test('or refuses it', () async {
      await ReOwnerRecordsService.answerProject(await project(), accept: false);
      expect((await doc(ReCollections.projects, 'pr1'))!['ownerStatus'], ReOwnerStatus.refused);
    });

    test('the reservations of one project, the Store panel’s address', () async {
      await db.collection(ReCollections.reservations).doc('a').set({'ownerId': 'own', 'projectId': 'pr1', 'status': 'requested'});
      await db.collection(ReCollections.reservations).doc('b').set({'ownerId': 'own', 'projectId': 'pr2', 'status': 'requested'});
      await db.collection(ReCollections.reservations).doc('c').set({'ownerId': 'someone', 'projectId': 'pr1', 'status': 'requested'});
      expect((await ReOwnerRecordsService.projectReservations('pr1').first).map((r) => r.id), ['a']);
      expect(await ReOwnerRecordsService.storePanelUrl(), '');
      await db.collection('settings').doc('Version').set({'storeUrl': 'https://store.spideli.com/ '});
      expect(await ReOwnerRecordsService.storePanelUrl(), 'https://store.spideli.com');
    });
  });

  group('RE9 the statement', () {
    test('built from the owner’s own records, the fee from the lease’s mandate', () async {
      await db.collection(ReCollections.leases).doc('l1').set({'ownerId': 'own', 'mandateId': 'm1', 'agencyId': 'ag', 'status': 'active'});
      await mandate(ReMandateStatus.active);
      Map<String, dynamic> rent(String owner, String period, {String status = 'paid', Timestamp? paidAt}) => {
            'ownerId': owner,
            'leaseId': 'l1',
            'propertyId': 'p1',
            'propertyTitle': 'Villa p1',
            'agencyId': 'ag',
            'period': period,
            'amount': 150000,
            'currency': 'XAF',
            'status': status,
            'paidVia': 'outside',
            'commissionOwed': 7500,
            'paidAt': paidAt,
          };
      await db.collection(ReCollections.rents).doc('l1_2026-12').set(rent('own', '2026-12', paidAt: Timestamp.fromDate(DateTime.utc(2026, 12, 6))));
      await db.collection(ReCollections.rents).doc('l1_2026-11').set(rent('own', '2026-11', status: 'late'));
      await db.collection(ReCollections.rents).doc('theirs').set(rent('someone', '2026-12', paidAt: Timestamp.fromDate(DateTime.utc(2026, 12, 6))));
      await db.collection(ReCollections.repairs).doc('o1').set({'ownerId': 'own', 'paidBy': 'owner', 'doneOn': '2026-12-02', 'cost': 20000, 'currency': 'XAF', 'title': 'Lock', 'status': 'recorded'});

      final ReStatement s = await ReOwnerRecordsService.statement('2026-12');
      final ReStatementLine l = s.properties.single.lines.single;
      expect([l.amount, l.commission, l.fee, l.net], [150000, 7500, 12000, 130500]);
      expect(s.unpaid.map((r) => r.id), ['l1_2026-11']);
      expect(s.ownerRepairs.map((r) => r.id), ['o1']);

      ReOwnerRecordsService.uidSource = () => '';
      expect((await ReOwnerRecordsService.statement('2026-12')).isEmpty, isTrue);
      ReOwnerRecordsService.uidSource = () => 'own';

      // The PDF: a document with the month and the totals in Latin-1 text.
      final List<int> bytes = ReStatementPdf.build(
        statement: s,
        labels: pdfLabels(),
        monthLabel: 'December 2026',
        ownerName: 'Paul Mbarga',
        generatedOn: '11 Dec 2026',
        money: (amount, currency, regionId) => '$amount $currency',
        dayText: (d) => '${d.day}/${d.month}/${d.year}',
      );
      expect(latin1.decode(bytes.take(5).toList()), '%PDF-');
      expect(bytes.length, greaterThan(1000));
      expect(ReStatementPdf.fileName('2026-12'), 'statement-2026-12.pdf');
    });

    test('the last evening of a month in UTC is in that month, and its day says so whatever the phone’s zone', () async {
      Map<String, dynamic> rent(String period, DateTime paidAt) => {
            'ownerId': 'own',
            'leaseId': 'l1',
            'propertyId': 'p1',
            'propertyTitle': 'Villa',
            'period': period,
            'amount': 100000,
            'currency': 'XAF',
            'status': 'paid',
            'paidVia': 'spideli',
            'split': {'commission': 5000, 'agencyShare': 0, 'ownerShare': 95000},
            'paidAt': Timestamp.fromDate(paidAt),
          };
      await db.collection(ReCollections.rents).doc('l1_2026-09').set(rent('2026-09', DateTime.utc(2026, 9, 30, 23, 30)));
      await db.collection(ReCollections.rents).doc('l1_2026-10').set(rent('2026-10', DateTime.utc(2026, 11, 1, 0, 30)));
      final ReStatement sep = await ReOwnerRecordsService.statement('2026-09');
      expect(sep.properties.single.lines.single.rent.id, 'l1_2026-09');
      expect((await ReOwnerRecordsService.statement('2026-10')).isEmpty, isTrue);
      expect((await ReOwnerRecordsService.statement('2026-11')).properties.single.lines.single.rent.id, 'l1_2026-10');

      final List<DateTime> days = [];
      ReStatementPdf.build(
        statement: sep,
        labels: pdfLabels(),
        monthLabel: 'September 2026',
        ownerName: 'Paul Mbarga',
        generatedOn: '11 Dec 2026',
        money: (amount, currency, regionId) => '$amount $currency',
        dayText: (d) {
          days.add(d);
          return '${d.day}/${d.month}/${d.year}';
        },
      );
      expect(days.map((d) => (d.isUtc, d.day, d.month)), [(true, 30, 9)]);
    });
  });
}
