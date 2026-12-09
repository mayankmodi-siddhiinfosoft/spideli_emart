import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/real_estate_service.dart';
import 'package:customer/utils/home_services.dart';
import 'package:customer/utils/push_tap.dart';
import 'package:customer/utils/real_estate_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Real Estate, the client's side (APP-SPEC-RE-REAL-ESTATE-MODULE
/// 4.1 to 4.5): what RealEstateService reads and writes.
void main() {
  // FieldValue.serverTimestamp() binds the field-value factory the first time
  // it is used: make the fake Firestore first.
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 9, 10, 30);
  late FakeFirebaseFirestore db;
  late List<String> told;

  Map<String, dynamic> prop(String id, {String status = ReStatus.published, String section = 'sec_re', String region = 'yde', String purpose = RePurpose.rent, String owner = 'owner_1', String agency = '', bool featured = false, DateTime? publishedAt}) => {
        'id': id,
        'sectionId': section,
        'regionId': region,
        'currency': 'XAF',
        'typeId': 'house',
        'purpose': purpose,
        'title': 'House $id',
        'rent': {'amount': 150000, 'depositMonths': 2, 'charges': 0},
        if (purpose != RePurpose.rent) 'sale': {'price': 90000000, 'onRequest': false},
        'city': 'Yaoundé',
        'photos': ['https://x.test/$id.jpg'],
        'managedBy': agency.isEmpty ? 'owner' : 'agency',
        'ownerId': owner,
        'agencyId': agency,
        'agentId': '',
        'status': status,
        'featured': featured,
        if (publishedAt != null) 'publishedAt': Timestamp.fromDate(publishedAt),
      };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    RealEstateService.uidSource = () => 'alice';
    RealEstateService.now = () => now;
    RealEstateService.regionsSource = () => const ['yde'];
    told = [];
    RealEstateService.notifyNewRequest = (r, p) async => told.add('${r.id}:${p.id}');
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
  });

  group('the list (spec 4.1)', () {
    test('published properties of the section in the client\'s regions, featured first then the latest', () async {
      await db.collection('re_properties').doc('rep_old').set(prop('rep_old', publishedAt: DateTime(2026, 1, 1)));
      await db.collection('re_properties').doc('rep_new').set(prop('rep_new', publishedAt: DateTime(2026, 12, 1)));
      await db.collection('re_properties').doc('rep_star').set(prop('rep_star', featured: true, publishedAt: DateTime(2025, 1, 1)));
      await db.collection('re_properties').doc('rep_draft').set(prop('rep_draft', status: ReStatus.pending));
      await db.collection('re_properties').doc('rep_far').set(prop('rep_far', region: 'dla'));
      await db.collection('re_properties').doc('rep_food').set(prop('rep_food', section: 'sec_food'));
      final list = await RealEstateService.properties('sec_re');
      expect(list.map((p) => p.id), ['rep_star', 'rep_new', 'rep_old']);
      expect(await RealEstateService.properties(''), isEmpty);
    });

    test('the lister: an owner\'s first name only, approved or not', () async {
      await db.collection('users').doc('owner_1').set({'firstName': ' Paul ', 'lastName': 'Mbarga', 'phoneNumber': '690000000', 'isDocumentVerify': true});
      final o = await RealEstateService.owner('owner_1');
      expect(o!.firstName, 'Paul');
      expect(o.verified, isTrue);
      expect(await RealEstateService.owner('nobody'), isNull);
      expect(await RealEstateService.owner(''), isNull);
    });
  });

  group('a request (spec 4.3)', () {
    test('written with status new, source app and server times; the owner told', () async {
      await db.collection('re_properties').doc('rep_1').set(prop('rep_1', purpose: RePurpose.both));
      final p = ReProperty.fromJson(prop('rep_1', purpose: RePurpose.both), id: 'rep_1');
      final String id = await RealEstateService.sendRequest(property: p, kind: ReRequestKind.buy, slots: const [ReSlot(date: '2026-12-10', time: '15:00')], message: ' Hello ', offeredPrice: 85000000);
      expect(RegExp(r'^rer_\d+_[a-z0-9]{10}$').hasMatch(id), isTrue, reason: id);
      final stored = (await db.collection('re_requests').doc(id).get()).data()!;
      expect(stored['status'], 'new');
      expect(stored['source'], 'app');
      expect(stored['clientId'], 'alice');
      expect(stored['ownerId'], 'owner_1');
      expect(stored['agencyId'], '');
      expect(stored['kind'], 'buy');
      expect(stored['message'], 'Hello');
      expect(stored['offeredPrice'], 85000000);
      expect(stored['preferredSlots'], [
        {'date': '2026-12-10', 'time': '15:00'},
      ]);
      expect(stored['createdAt'], isA<Timestamp>());
      expect(stored['updatedAt'], isA<Timestamp>());
      expect(stored.containsKey('answer'), isFalse);
      await pumpEventQueue();
      expect(told, ['$id:rep_1']);
    });

    test('the rules stop it before anything is written', () async {
      await db.collection('re_properties').doc('rep_1').set(prop('rep_1'));
      final p = ReProperty.fromJson(prop('rep_1'), id: 'rep_1');
      const slots = [ReSlot(date: '2026-12-10')];
      Future<ReRequestProblem?> problem(Future<String> Function() send) async {
        try {
          await send();
          return null;
        } on ReRequestException catch (e) {
          return e.problem;
        }
      }

      expect(await problem(() => RealEstateService.sendRequest(property: p, kind: ReRequestKind.buy, slots: slots, message: '')), ReRequestProblem.notAccepted, reason: 'not for sale');
      expect(await problem(() => RealEstateService.sendRequest(property: p, kind: ReRequestKind.visit, slots: const [], message: '')), ReRequestProblem.slotRequired);
      RealEstateService.uidSource = () => 'owner_1';
      expect(await problem(() => RealEstateService.sendRequest(property: p, kind: ReRequestKind.visit, slots: slots, message: '')), ReRequestProblem.ownProperty);
      RealEstateService.uidSource = () => 'alice';
      expect((await db.collection('re_requests').get()).docs, isEmpty);

      // One open request of a kind at a time, as the server has them.
      expect(await problem(() => RealEstateService.sendRequest(property: p, kind: ReRequestKind.visit, slots: slots, message: '')), isNull);
      expect(await problem(() => RealEstateService.sendRequest(property: p, kind: ReRequestKind.visit, slots: slots, message: '')), ReRequestProblem.alreadyOpen);
      expect(await problem(() => RealEstateService.sendRequest(property: p, kind: ReRequestKind.rent, slots: const [], message: '')), isNull, reason: 'another kind');

      // Taken off meanwhile: the property as the server has it now counts.
      await db.collection('re_properties').doc('rep_1').update({'status': ReStatus.rented});
      expect(await problem(() => RealEstateService.sendRequest(property: p, kind: ReRequestKind.visit, slots: const [ReSlot(date: '2026-12-11')], message: '')), ReRequestProblem.notAvailable);
      await db.collection('re_properties').doc('rep_1').delete();
      expect(await problem(() => RealEstateService.sendRequest(property: p, kind: ReRequestKind.visit, slots: const [ReSlot(date: '2026-12-11')], message: '')), ReRequestProblem.notAvailable);
      expect((await db.collection('re_requests').get()).docs, hasLength(2));
    });

    test('offline or signed out: nothing is written', () async {
      await db.collection('re_properties').doc('rep_1').set(prop('rep_1'));
      final p = ReProperty.fromJson(prop('rep_1'), id: 'rep_1');
      NetworkMonitor.probe = () async => false;
      await expectLater(RealEstateService.sendRequest(property: p, kind: ReRequestKind.visit, slots: const [ReSlot(date: '2026-12-10')], message: ''), throwsA(isA<OfflineException>()));
      NetworkMonitor.probe = () async => true;
      RealEstateService.uidSource = () => '';
      await expectLater(RealEstateService.sendRequest(property: p, kind: ReRequestKind.visit, slots: const [ReSlot(date: '2026-12-10')], message: ''), throwsStateError);
      expect((await db.collection('re_requests').get()).docs, isEmpty);
      expect(told, isEmpty);
    });
  });

  group('my requests (spec 4.4)', () {
    Future<void> seedRequest(String id, {String client = 'alice', String status = ReRequestStatus.newRequest, DateTime? at}) => db.collection('re_requests').doc(id).set({
          'id': id,
          'kind': 'visit',
          'propertyId': 'rep_1',
          'clientId': client,
          'ownerId': 'owner_1',
          'agencyId': '',
          'status': status,
          'createdAt': Timestamp.fromDate(at ?? now),
        });

    test('only mine, latest first', () async {
      await seedRequest('rer_a', at: DateTime(2026, 12, 1));
      await seedRequest('rer_b', at: DateTime(2026, 12, 8));
      await seedRequest('rer_c', client: 'bob');
      final list = await RealEstateService.myRequests().first;
      expect(list.map((r) => r.id), ['rer_b', 'rer_a']);
      RealEstateService.uidSource = () => '';
      expect(await RealEstateService.myRequests().first, isEmpty);
    });

    test('cancelled only while new', () async {
      await seedRequest('rer_a');
      await seedRequest('rer_b', status: ReRequestStatus.inProgress);
      await seedRequest('rer_c', client: 'bob');
      await RealEstateService.cancelRequest('rer_a');
      final a = (await db.collection('re_requests').doc('rer_a').get()).data()!;
      expect(a['status'], 'cancelled');
      expect(a['cancelledAt'], isA<Timestamp>());
      await expectLater(RealEstateService.cancelRequest('rer_b'), throwsA(isA<StateError>().having((e) => e.message, 'message', 'not_new')));
      await expectLater(RealEstateService.cancelRequest('rer_c'), throwsStateError, reason: 'not mine');
      await expectLater(RealEstateService.cancelRequest('rer_none'), throwsStateError);
      expect((await db.collection('re_requests').doc('rer_b').get()).data()!['status'], 'in_progress');
    });

    test('a paid estimate\'s wallet lines are priced in its request\'s region (RE3 2.3)', () async {
      await db.collection('re_requests').doc('rer_est').set({'id': 'rer_est', 'kind': 'estimate', 'clientId': 'alice', 'regionId': 'dla', 'currency': 'XAF'});
      WalletTransactionModel line(String id, String orderId, {String? region}) =>
          WalletTransactionModel.fromJson({'id': id, 'order_id': orderId, 'isTopUp': false, 'note': 'Real Estate estimate', 'amount': 25000, 'regionId': ?region});
      final Map<String, String> regions = await RealEstateService.walletOrderRegions([
        line('rer_est_c', 'rer_est'),
        line('rer_est_r', 'rer_est'),
        line('rer_gone_c', 'rer_gone'),
        line('rer_own_c', 'rer_est', region: 'yde'),
        line('w_order', 'ord_1'),
      ]);
      expect(regions, {'rer_est': 'dla'}, reason: 'read once; a missing request, a line with its own region and an order are left out');
    });
  });

  group('banners and pushes (spec 4.1, 4.5)', () {
    test('a banner may open a property', () {
      expect(HomeBanner(imageUrl: 'x', redirectType: 'property', redirectId: 'rep_1').targetIn('real-estate-service'), BannerTarget.property);
      expect(HomeBanner(imageUrl: 'x', redirectType: 'property', redirectId: ' ').targetIn('real-estate-service'), BannerTarget.none);
      expect(HomeBanner(imageUrl: 'x', redirectType: 'external_link', redirectId: 'https://x.test').targetIn('real-estate-service'), BannerTarget.link);
    });

    test('a request moved or answered opens My property requests', () {
      expect(PushTap.targetOf({'type': 're_request_update', 'requestId': 'rer_1'}), PushTapTarget.propertyRequests);
      expect(PushTap.targetOf({'type': RePushTypes.requestUpdate}), PushTapTarget.propertyRequests);
      expect(PushTap.targetOf({'type': RePushTypes.newRequest}), isNull, reason: 'the owner\'s push, for the Driver app');
    });
  });
}
