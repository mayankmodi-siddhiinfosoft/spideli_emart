import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/real_estate_records.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/re_projects_service.dart';
import 'package:customer/service/re_rentals_service.dart';
import 'package:customer/utils/push_tap.dart';
import 'package:customer/utils/real_estate_records_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Real Estate phase 2, the Customer app: the tenant's leases, rents
/// and reports (RE5, RE5b), the public projects and the reservation
/// requests (RE6), as ReRentalsService and ReProjectsService read and write
/// them.
void main() {
  // FieldValue.serverTimestamp() binds the field-value factory the first time
  // it is used: make the fake Firestore first.
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 11, 10);
  late FakeFirebaseFirestore db;
  late List<String> uploaded;

  Future<Map<String, dynamic>?> doc(String collection, String id) async => (await db.collection(collection).doc(id).get()).data();

  Future<ReLease> lease({String id = 'l1', String status = ReLeaseStatus.active, String tenant = 'ten'}) async {
    final Map<String, dynamic> data = {
      'propertyId': 'p1',
      'propertyTitle': 'Villa Akwa',
      'ownerId': 'own',
      'agencyId': 'ag',
      'tenantId': tenant,
      'tenantName': 'Amina Njoya',
      'sectionId': 'sec',
      'regionId': 'dla',
      'currency': 'XAF',
      'rent': 150000,
      'dueDay': 5,
      'status': status,
      'createdAt': Timestamp.fromDate(now),
    };
    await db.collection(ReCollections.leases).doc(id).set(data);
    return ReLease.fromJson(data, id: id);
  }

  Future<ReTicket> ticket({String status = ReTicketStatus.open}) async {
    final Map<String, dynamic> data = {'kind': ReTicketKind.repair, 'title': 'Leak', 'description': 'Water', 'status': status, 'tenantId': 'ten', 'leaseId': 'l1', 'messages': <Map<String, dynamic>>[]};
    await db.collection(ReCollections.tickets).doc('t1').set(data);
    return ReTicket.fromJson(data, id: 't1');
  }

  Future<void> expectProblem(Future<Object?> Function() action, Object problem) async {
    try {
      await action();
      fail('expected $problem');
    } on ReTicketException catch (e) {
      expect(e.problem, problem);
    } on ReReservationException catch (e) {
      expect(e.problem, problem);
    }
  }

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    uploaded = [];
    ReRentalsService.uidSource = () => 'ten';
    ReRentalsService.now = () => now;
    ReRentalsService.upload = (file, path) async {
      uploaded.add(path);
      return 'https://files.test/$path.jpg';
    };
    ReProjectsService.uidSource = () => 'cli';
    ReProjectsService.now = () => now;
    ReProjectsService.regionsSource = () => const [];
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
  });

  group('RE5 my rentals', () {
    test('only the tenant’s leases, the one waiting for them first', () async {
      await lease(id: 'a');
      await lease(id: 'b', status: ReLeaseStatus.pending);
      await lease(id: 'c', tenant: 'someone');
      expect((await ReRentalsService.myLeases().first).map((l) => l.id), ['b', 'a']);
    });

    test('a rent push opens the rent while it is due or late', () {
      expect(PushTap.targetOf({'type': 're_rent_reminder', 'rentId': 'l1_2026-12', 'leaseId': 'l1'}), PushTapTarget.rent);
      expect(PushTap.targetOf({'type': 're_rent_late', 'rentId': 'l1_2026-12'}), PushTapTarget.rent);
      expect(PushTap.targetOf({'type': 're_request_update'}), PushTapTarget.propertyRequests);
    });

    test('a rent’s wallet line is priced in its rent’s region (RE5 2.3)', () async {
      await db.collection(ReCollections.rents).doc('rel_1_2026-10').set({'tenantId': 'ten', 'regionId': 'cm', 'period': '2026-10'});
      await db.collection(ReCollections.rents).doc('rel_2_2026-11').set({'tenantId': 'ten', 'period': '2026-11'});
      final List<WalletTransactionModel> lines = [
        WalletTransactionModel(id: 'rel_1_2026-10_t', orderId: 'rel_1_2026-10', note: 'Real Estate rent 2026-10'),
        WalletTransactionModel(id: 'rel_1_2026-10_t2', orderId: 'rel_1_2026-10', regionId: 'gn'),
        WalletTransactionModel(id: 'rel_2_2026-11_t', orderId: 'rel_2_2026-11'),
        WalletTransactionModel(id: 'rel_3_2026-12_t', orderId: 'rel_3_2026-12'),
        WalletTransactionModel(id: 'rer_9_c', orderId: 'rer_9'),
      ];
      expect(await ReRentalsService.walletOrderRegions(lines), {'rel_1_2026-10': 'cm'});
    });
  });

  group('RE5b reports', () {
    test('a report on the active lease is open, copied from it, with its photos in the tenant’s folder', () async {
      final ReLease l = await lease();
      final String id = await ReRentalsService.report(lease: l, kind: ReTicketKind.repair, title: ' Leak ', description: ' Water under the sink ', urgent: true, photos: [File('a.jpg'), File('b.png')]);
      expect(id, matches(RegExp(r'^rtk_\d+_[a-z0-9]{10}$')));
      expect(uploaded, ['real_estate/tickets/ten/${id}_0', 'real_estate/tickets/ten/${id}_1']);
      final Map<String, dynamic> d = (await doc(ReCollections.tickets, id))!;
      expect([d['status'], d['kind'], d['title'], d['urgency'], d['tenantId'], d['tenantName'], d['ownerId'], d['agencyId'], d['source']],
          [ReTicketStatus.open, ReTicketKind.repair, 'Leak', 'urgent', 'ten', 'Amina Njoya', 'own', 'ag', 'app']);
      expect(d['photos'], hasLength(2));
      expect(d['messages'], isEmpty);
    });

    test('a lease ended on the server takes no report, and nothing is uploaded or written', () async {
      final ReLease local = await lease();
      await db.collection(ReCollections.leases).doc('l1').update({'status': ReLeaseStatus.ended});
      await expectProblem(() => ReRentalsService.report(lease: local, kind: ReTicketKind.complaint, title: 'Noise', description: 'At night', urgent: false, photos: [File('a.jpg')]), ReTicketProblem.leaseNotActive);
      expect(uploaded, isEmpty);
      expect((await db.collection(ReCollections.tickets).get()).docs, isEmpty);
    });

    test('offline, nothing is sent', () async {
      final ReLease l = await lease();
      NetworkMonitor.probe = () async => false;
      await expectLater(ReRentalsService.report(lease: l, kind: ReTicketKind.repair, title: 'Leak', description: 'Water', urgent: false, photos: const []), throwsA(isA<OfflineException>()));
      expect((await db.collection(ReCollections.tickets).get()).docs, isEmpty);
    });

    test('a reply adds the tenant’s message and opens a solved report again; a closed one takes none', () async {
      final ReTicket t = await ticket(status: ReTicketStatus.solved);
      await ReRentalsService.reply(t, text: ' Still leaking ', photos: [File('c.jpg')]);
      Map<String, dynamic> d = (await doc(ReCollections.tickets, 't1'))!;
      expect(d['status'], ReTicketStatus.open);
      final Map m = (d['messages'] as List).single as Map;
      expect([m['by'], m['text'], (m['photos'] as List).length], ['tenant', 'Still leaking', 1]);

      await ReRentalsService.close(t);
      d = (await doc(ReCollections.tickets, 't1'))!;
      expect([d['status'], d['closedBy']], [ReTicketStatus.closed, 'tenant']);
      await expectProblem(() => ReRentalsService.reply(t, text: 'Hello', photos: const []), ReTicketProblem.closed);
      await expectProblem(() => ReRentalsService.close(t), ReTicketProblem.closed);
      expect((d['messages'] as List), hasLength(1));
    });

    test('an empty reply is refused before anything is uploaded', () async {
      final ReTicket t = await ticket();
      await expectProblem(() => ReRentalsService.reply(t, text: '  ', photos: const []), ReTicketProblem.replyEmpty);
      expect(uploaded, isEmpty);
    });
  });

  group('RE6 projects and reservations', () {
    Future<void> project(String id, {String status = ReProjectStatus.active, String ownerStatus = ReOwnerStatus.accepted, Object? hidden, String agencyId = 'ag', String ownerId = 'own', String section = 'sec', DateTime? createdAt}) =>
        db.collection(ReCollections.projects).doc(id).set({
          'title': 'Résidence $id',
          'agencyId': agencyId,
          'ownerId': ownerId,
          'ownerStatus': ownerStatus,
          'hidden': hidden,
          'sectionId': section,
          'regionId': 'dla',
          'currency': 'XAF',
          'status': status,
          'createdAt': Timestamp.fromDate(createdAt ?? now),
        });

    Future<void> unit(String id, String projectId, {String status = ReUnitStatus.available, num price = 25000000}) =>
        db.collection(ReCollections.presaleUnits).doc(id).set({'projectId': projectId, 'sectionId': 'sec', 'title': 'Flat $id', 'price': price, 'currency': 'XAF', 'status': status});

    test('the home lists the public projects of the section, under construction first, with their units', () async {
      await project('done', status: ReProjectStatus.completed, createdAt: now);
      await project('building', createdAt: now.subtract(const Duration(days: 30)));
      await project('waiting', ownerStatus: ReOwnerStatus.pending);
      await project('hidden', hidden: {'by': 'admin', 'reason': 'Fake'});
      await project('cancelled', status: ReProjectStatus.cancelled);
      await project('elsewhere', section: 'other');
      await unit('u1', 'building', price: 30000000);
      await unit('u2', 'building', price: 21000000);
      await unit('u3', 'building', status: ReUnitStatus.sold, price: 1000);
      await unit('u4', 'done', status: ReUnitStatus.reserved);
      final List<ReProjectCard> cards = await ReProjectsService.projects('sec');
      expect(cards.map((c) => c.project.id), ['building', 'done']);
      expect([cards.first.available, cards.first.from], [2, 21000000]);
      expect([cards.last.available, cards.last.from], [0, null]);
      expect(await ReProjectsService.projects(''), isEmpty);
    });

    test('a reservation request copies the unit; the unit is not changed and nothing is paid', () async {
      await project('pr1');
      await unit('u1', 'pr1');
      final ReProject p = (await ReProjectsService.readProject('pr1'))!;
      final RePresaleUnit u = RePresaleUnit.fromJson((await doc(ReCollections.presaleUnits, 'u1'))!, id: 'u1');
      final String id = await ReProjectsService.reserve(project: p, unit: u, message: ' Call me after 5 pm ');
      final Map<String, dynamic> d = (await doc(ReCollections.reservations, id))!;
      expect([d['status'], d['clientId'], d['unitId'], d['projectId'], d['price'], d['currency'], d['message'], d['deposit'], d['source']],
          [ReReservationStatus.requested, 'cli', 'u1', 'pr1', 25000000, 'XAF', 'Call me after 5 pm', null, 'app']);
      expect((await doc(ReCollections.presaleUnits, 'u1'))!['status'], ReUnitStatus.available);

      await expectProblem(() => ReProjectsService.reserve(project: p, unit: u, message: ''), ReReservationProblem.alreadyAsked);
      expect((await db.collection(ReCollections.reservations).get()).docs, hasLength(1));
    });

    test('the customer’s own project, their agency’s, a taken unit or a hidden project is refused', () async {
      await project('pr1');
      await unit('u1', 'pr1');
      final ReProject p = (await ReProjectsService.readProject('pr1'))!;
      RePresaleUnit u = RePresaleUnit.fromJson((await doc(ReCollections.presaleUnits, 'u1'))!, id: 'u1');

      ReProjectsService.uidSource = () => 'own';
      await expectProblem(() => ReProjectsService.reserve(project: p, unit: u, message: ''), ReReservationProblem.ownProject);

      ReProjectsService.uidSource = () => 'agent';
      await db.collection('users').doc('agent').set({'agencyId': 'ag'});
      await expectProblem(() => ReProjectsService.reserve(project: p, unit: u, message: ''), ReReservationProblem.ownProject);

      ReProjectsService.uidSource = () => 'boss';
      await db.collection(ReCollections.agencies).doc('ag').set({'name': 'Douala Immo', 'authorId': 'boss'});
      await expectProblem(() => ReProjectsService.reserve(project: p, unit: u, message: ''), ReReservationProblem.ownProject);

      ReProjectsService.uidSource = () => 'cli';
      await db.collection(ReCollections.presaleUnits).doc('u1').update({'status': ReUnitStatus.reserved});
      await expectProblem(() => ReProjectsService.reserve(project: p, unit: u, message: ''), ReReservationProblem.unitTaken);

      await db.collection(ReCollections.presaleUnits).doc('u1').update({'status': ReUnitStatus.available});
      await db.collection(ReCollections.projects).doc('pr1').update({'hidden': {'by': 'admin'}});
      u = RePresaleUnit.fromJson((await doc(ReCollections.presaleUnits, 'u1'))!, id: 'u1');
      await expectProblem(() => ReProjectsService.reserve(project: p, unit: u, message: ''), ReReservationProblem.projectClosed);

      ReProjectsService.uidSource = () => '';
      await expectProblem(() => ReProjectsService.reserve(project: p, unit: u, message: ''), ReReservationProblem.signIn);
      expect((await db.collection(ReCollections.reservations).get()).docs, isEmpty);
    });

    test('a request is cancelled while it waits; once answered it stays', () async {
      await db.collection(ReCollections.reservations).doc('rs1').set({'clientId': 'cli', 'unitId': 'u1', 'projectId': 'pr1', 'status': ReReservationStatus.requested});
      await db.collection(ReCollections.reservations).doc('rs2').set({'clientId': 'cli', 'unitId': 'u2', 'projectId': 'pr1', 'status': ReReservationStatus.confirmed});
      final List<ReReservation> mine = await ReProjectsService.myReservations().first;
      await ReProjectsService.cancel(mine.firstWhere((r) => r.id == 'rs1'));
      final Map<String, dynamic> d = (await doc(ReCollections.reservations, 'rs1'))!;
      expect([d['status'], d['cancelledBy'], d['answer']], [ReReservationStatus.cancelled, 'client', '']);
      await expectLater(ReProjectsService.cancel(mine.firstWhere((r) => r.id == 'rs2')), throwsA(isA<StateError>().having((e) => e.message, 'message', 'not_requested')));
      expect((await doc(ReCollections.reservations, 'rs2'))!['status'], ReReservationStatus.confirmed);
    });
  });
}
