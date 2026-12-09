import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/real_estate_rules.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Real Estate, the owner mode of the Driver app
/// (APP-SPEC-RE-REAL-ESTATE-MODULE 2.7, 2.8 and 5): what
/// RealEstateOwnerService reads and writes.
void main() {
  // FieldValue.serverTimestamp() binds the field-value factory the first time
  // it is used: make the fake Firestore first.
  setUpAll(FakeFirebaseFirestore.new);

  final DateTime now = DateTime(2026, 12, 9, 10, 30);
  late FakeFirebaseFirestore db;
  late List<String> uploaded;
  late List<String> told;

  ReProperty form({String id = 'rep_1', String purpose = RePurpose.rent, String title = 'Villa'}) => ReProperty(
        id: id,
        sectionId: 'sec_re',
        regionId: 'yde',
        currency: 'XAF',
        typeId: 'house',
        purpose: purpose,
        title: title,
        rent: const ReRent(amount: 150000, depositMonths: 2),
        city: 'Yaoundé',
        address: const ReAddress(address: 'Rue 1', locality: 'Bastos'),
      );

  final File picked = File('/nowhere/photo.jpg');
  const ReProofFile? noProof = null;
  final ReProofFile proof = ReProofFile(file: File('/nowhere/titre.pdf'), name: 'Titre.PDF');

  Future<String> save({ReProperty? f, bool isNew = true, bool send = false, List<RePhoto>? photos, ReProofFile? proofFile, String proofType = 'Land title'}) => RealEstateOwnerService.saveProperty(
        form: f ?? form(),
        isNew: isNew,
        send: send,
        photos: photos ?? [RePhoto.picked(picked)],
        proofType: proofType,
        proofFile: proofFile,
      );

  Future<String?> refusal(Future<Object?> Function() run) async {
    try {
      await run();
      return null;
    } on ReOwnerException catch (e) {
      return e.message;
    }
  }

  Future<Map<String, dynamic>> stored(String id) async => (await db.collection('re_properties').doc(id).get()).data()!;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    RealEstateOwnerService.uidSource = () => 'owner_1';
    RealEstateOwnerService.now = () => now;
    uploaded = [];
    RealEstateOwnerService.upload = (file, path, type) async {
      uploaded.add('$path|$type');
      return 'https://files.test/$path';
    };
    told = [];
    RealEstateOwnerService.notifyClient = (r, to, title) async => told.add('${r.id}:$to:$title');
    NetworkMonitor.probe = () async => true;
    TransactionGuard.reset();
    await db.collection('users').doc('owner_1').set({'id': 'owner_1', 'role': 'driver', 'isOwner': true, 'isDocumentVerify': false, 'regionId': 'yde', 'serviceTypes': ['real-estate-service']});
    await db.collection('re_settings').doc('yde').set({'reviewProperties': true, 'maxPhotos': 3});
  });

  group('the status rule of spec 2.7', () {
    test('a new property saved without sending is a draft: no proof or photo needed, the owner\'s own', () async {
      expect(await save(photos: const []), ReStatus.draft);
      final p = await stored('rep_1');
      expect(p['status'], 'draft');
      expect(p['ownerId'], 'owner_1');
      expect(p['managedBy'], 'owner');
      expect(p['agencyId'], '');
      expect(p['featured'], false);
      expect(p['createdBy'], 'owner:owner_1');
      expect(p['createdAt'], isA<Timestamp>());
      expect(p['district'], 'Bastos');
      expect(p.containsKey('publishedAt'), isFalse);
      expect((await db.collection('re_properties').doc('rep_1').collection('private').doc('ownership').get()).exists, isFalse);
    });

    test('sent with a photo and the proof: waiting for review; the files stored first, the proof private', () async {
      expect(await save(send: true, proofFile: proof), ReStatus.pending);
      expect(uploaded, hasLength(2));
      expect(uploaded[0], startsWith('real_estate/owner_1/photos/rep_1_'));
      expect(uploaded[0], endsWith('.jpg|image/jpeg'));
      expect(uploaded[1], startsWith('real_estate_private/owner_1/rep_1_'));
      expect(uploaded[1], endsWith('.pdf|application/pdf'));
      final p = await stored('rep_1');
      expect(p['status'], 'pending');
      expect(p['photos'], [startsWith('https://files.test/real_estate/owner_1/photos/')]);
      expect(p.toString(), isNot(contains('real_estate_private')), reason: 'the proof\'s link is never on the public property');
      final own = (await db.collection('re_properties').doc('rep_1').collection('private').doc('ownership').get()).data()!;
      expect(own['type'], 'Land title');
      expect(own['uploadedBy'], 'owner:owner_1');
      expect(own['url'], startsWith('https://files.test/real_estate_private/owner_1/'));
      expect(own.keys.toSet(), {'type', 'url', 'uploadedAt', 'uploadedBy'});
    });

    test('sending needs a photo and the proof', () async {
      expect(await refusal(() => save(send: true, photos: const [], proofFile: proof)), 'Add at least one photo before sending.');
      expect(await refusal(() => save(send: true, proofFile: noProof)), 'Add the proof of ownership before sending.');
      expect(await refusal(() => save(photos: List.filled(4, RePhoto.picked(picked)))), 'Too many photos for this region.');
      expect(await refusal(() => save(f: form(title: ' '))), 'Enter a title.');
      expect((await db.collection('re_properties').get()).docs, isEmpty);
    });

    test('published at once only where the region does not review, the owner is approved and the proof is there', () async {
      await db.collection('re_settings').doc('yde').set({'reviewProperties': false});
      expect(await save(send: true, proofFile: proof), ReStatus.pending, reason: 'the owner is not approved yet');
      await db.collection('users').doc('owner_1').update({'isDocumentVerify': true});
      expect(await save(f: form(id: 'rep_2'), send: true, proofFile: proof), ReStatus.published);
      final p = await stored('rep_2');
      expect(p['publishedAt'], isA<Timestamp>());
      // The proof kept from before counts.
      expect(await save(isNew: false, send: true, photos: const [RePhoto.stored('https://files.test/a.jpg')]), ReStatus.published);
    });

    test('a published or refused property changed goes back to review, never featured by its owner', () async {
      await db.collection('re_properties').doc('rep_1').set({...ReRules.ownerPropertyWrite(form(), uid: 'owner_1', status: ReStatus.published, isNew: true), 'featured': true});
      await db.collection('re_properties').doc('rep_1').collection('private').doc('ownership').set(ReRules.ownershipWrite(type: 'Land title', url: 'https://x', uid: 'owner_1'));
      expect(await save(isNew: false, photos: const [RePhoto.stored('https://files.test/a.jpg')], proofType: 'Sale deed'), ReStatus.pending);
      final p = await stored('rep_1');
      expect(p['featured'], false);
      expect(p['createdBy'], 'owner:owner_1', reason: 'the creation fields are kept');
      expect((await db.collection('re_properties').doc('rep_1').collection('private').doc('ownership').get()).data()!['type'], 'Sale deed', reason: 'the kind of proof changed alone');
      expect(uploaded, isEmpty, reason: 'a stored photo is not sent again');
      await db.collection('re_properties').doc('rep_1').update({'status': ReStatus.refused});
      expect(await save(isNew: false, photos: const [RePhoto.stored('https://files.test/a.jpg')]), ReStatus.pending);
    });

    test('closed, an agency\'s, someone else\'s, saved twice or gone: refused', () async {
      Future<void> seed(String id, Map<String, dynamic> extra) => db.collection('re_properties').doc(id).set({...ReRules.ownerPropertyWrite(form(id: id), uid: 'owner_1', status: ReStatus.published, isNew: true), ...extra});
      await seed('rep_sold', {'status': ReStatus.sold});
      await seed('rep_agency', {'managedBy': 'agency', 'agencyId': 'ag_1'});
      await seed('rep_other', {'ownerId': 'owner_2'});
      expect(await refusal(() => save(f: form(id: 'rep_sold'), isNew: false)), 'This property is closed: it can no longer be changed.');
      expect(await refusal(() => save(f: form(id: 'rep_agency'), isNew: false)), 'This property is managed by an agency: only the agency can change it.');
      expect(await refusal(() => save(f: form(id: 'rep_other'), isNew: false)), 'This property is not yours.');
      expect(await refusal(() => save(f: form(id: 'rep_sold'))), 'This property was already saved. Please open it again.');
      expect(await refusal(() => save(f: form(id: 'rep_gone'), isNew: false)), 'This property no longer exists.');
      expect((await stored('rep_sold'))['status'], 'sold');
    });

    test('offline or signed out: nothing is stored', () async {
      NetworkMonitor.probe = () async => false;
      await expectLater(save(), throwsA(isA<OfflineException>()));
      NetworkMonitor.probe = () async => true;
      RealEstateOwnerService.uidSource = () => '';
      expect(await refusal(() => save()), 'Please sign in again.');
      expect(uploaded, isEmpty);
      expect((await db.collection('re_properties').get()).docs, isEmpty);
    });
  });

  group('the requests (spec 2.8, 5.5)', () {
    Future<void> seedRequest(String id, {String status = ReRequestStatus.newRequest, String owner = 'owner_1', String agency = '', String kind = 'visit', DateTime? at}) => db.collection('re_requests').doc(id).set({
          'id': id,
          'kind': kind,
          'propertyId': 'rep_1',
          'clientId': 'alice',
          'ownerId': owner,
          'agencyId': agency,
          'status': status,
          'createdAt': Timestamp.fromDate(at ?? now),
        });

    test('the owner\'s own, not an agency\'s, latest first', () async {
      await seedRequest('rer_a', at: DateTime(2026, 12, 1));
      await seedRequest('rer_b', at: DateTime(2026, 12, 8));
      await seedRequest('rer_agency', agency: 'ag_1');
      await seedRequest('rer_other', owner: 'owner_2');
      expect((await RealEstateOwnerService.requestsToAnswer().first).map((r) => r.id), ['rer_b', 'rer_a']);
    });

    test('answered along the flow; the client told', () async {
      await seedRequest('rer_a');
      final r = ReRequest.fromJson((await db.collection('re_requests').doc('rer_a').get()).data()!, id: 'rer_a');
      final DateTime visit = now.add(const Duration(days: 2));
      await RealEstateOwnerService.answer(r, to: ReRequestStatus.visitPlanned, text: ' See you ', visitAt: visit, propertyTitle: 'Villa');
      final a = (await db.collection('re_requests').doc('rer_a').get()).data()!;
      expect(a['status'], 'visit_planned');
      expect(a['answer'], {'text': 'See you', 'visitAt': Timestamp.fromDate(visit), 'by': 'owner:owner_1'});
      expect(a['answeredAt'], isA<Timestamp>());
      await pumpEventQueue();
      expect(told, ['rer_a:visit_planned:Villa']);

      // Done keeps the planned visit.
      final planned = ReRequest.fromJson(a, id: 'rer_a');
      await RealEstateOwnerService.answer(planned, to: ReRequestStatus.done, text: '');
      expect(((await db.collection('re_requests').doc('rer_a').get()).data()!['answer'] as Map)['visitAt'], Timestamp.fromDate(visit));
    });

    test('what the flow refuses', () async {
      await seedRequest('rer_a');
      await seedRequest('rer_agency', agency: 'ag_1');
      final r = ReRequest.fromJson((await db.collection('re_requests').doc('rer_a').get()).data()!, id: 'rer_a');
      expect(await refusal(() => RealEstateOwnerService.answer(r, to: ReRequestStatus.refused, text: ' ')), 'Write the reason to the client.');
      expect(await refusal(() => RealEstateOwnerService.answer(r, to: ReRequestStatus.visitPlanned, text: '')), 'Choose the date and time of the visit.');
      expect(await refusal(() => RealEstateOwnerService.answer(r, to: ReRequestStatus.visitPlanned, text: '', visitAt: now.subtract(const Duration(hours: 1)))), 'The visit cannot be in the past.');
      final agency = ReRequest.fromJson((await db.collection('re_requests').doc('rer_agency').get()).data()!, id: 'rer_agency');
      expect(await refusal(() => RealEstateOwnerService.answer(agency, to: ReRequestStatus.inProgress, text: '')), 'This request is answered by the agency.');
      // The client cancelled it meanwhile.
      await db.collection('re_requests').doc('rer_a').update({'status': ReRequestStatus.cancelled});
      expect(await refusal(() => RealEstateOwnerService.answer(r, to: ReRequestStatus.inProgress, text: '')), 'This request changed meanwhile: check it again.');
      expect(await refusal(() => RealEstateOwnerService.answer(ReRequest(id: 'rer_none', ownerId: 'owner_1'), to: ReRequestStatus.inProgress, text: '')), 'This request no longer exists.');
      await pumpEventQueue();
      expect(told, isEmpty);
    });

    test('the client: first name and initial, the number to call', () async {
      await db.collection('users').doc('alice').set({'firstName': 'Alice', 'lastName': 'nguema', 'countryCode': '+237', 'phoneNumber': '690 11 22 33', 'email': 'a@x.test'});
      final c = await RealEstateOwnerService.client('alice');
      expect(c!.shortName, 'Alice N.');
      expect(c.phone, '+237690112233');
      expect(await RealEstateOwnerService.client('nobody'), isNull);
    });
  });

  group('region and address (spec 5.6)', () {
    test('regionId and ownerAddress only; never location', () async {
      await db.collection('users').doc('owner_1').update({'location': {'latitude': 1, 'longitude': 2}});
      await RealEstateOwnerService.saveRegionAndAddress(regionId: 'dla', address: ' Rue 2 ', city: 'Douala', zipCode: '', location: const ReLocation(4.05, 9.7));
      final u = (await db.collection('users').doc('owner_1').get()).data()!;
      expect(u['regionId'], 'dla');
      expect(u['ownerAddress'], {
        'address': 'Rue 2',
        'city': 'Douala',
        'zipCode': '',
        'location': const ReLocation(4.05, 9.7).toJson(),
      });
      expect(u['location'], {'latitude': 1, 'longitude': 2}, reason: 'the drivers\' live position is not touched');
      await RealEstateOwnerService.saveRegionAndAddress(regionId: '', address: 'Rue 3', city: 'Douala', zipCode: '237');
      final again = (await db.collection('users').doc('owner_1').get()).data()!;
      expect(again['regionId'], 'dla', reason: 'kept when none is chosen');
      expect((again['ownerAddress'] as Map)['location'], isNull);
    });

    test('the owner\'s profile read back', () async {
      await db.collection('users').doc('owner_1').update({
        'firstName': 'Paul',
        'sectionIds': ['sec_re'],
        'sectionNames': {'sec_re': 'Real Estate'},
        'ownerAddress': {'address': 'Rue 1', 'city': 'Yaoundé', 'zipCode': '', 'location': null},
      });
      final p = await RealEstateOwnerService.profile().first;
      expect(p!.regionId, 'yde');
      expect(p.sectionIds, ['sec_re']);
      expect(p.city, 'Yaoundé');
      expect(p.location, isNull);
      expect(p.approved, isFalse);
    });
  });
}
