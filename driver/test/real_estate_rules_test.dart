import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/utils/real_estate_rules.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE sections 2, 3, 4, 5):
/// the rules the Customer app and the Driver app's owner mode share
/// (lib/utils/real_estate_rules.dart and lib/models/real_estate_model.dart are
/// the same file in both apps; this test is too, but for its imports).
void main() {
  final DateTime now = DateTime(2026, 12, 9, 10, 30);

  ReProperty property({
    String id = 'rep_1',
    String purpose = RePurpose.rent,
    String status = ReStatus.published,
    String ownerId = 'owner',
    String agencyId = '',
    String agentId = '',
    String currency = 'XAF',
    ReRent? rent = const ReRent(amount: 150000, depositMonths: 2),
    ReSale? sale,
    List<String> photos = const ['https://x.test/1.jpg'],
    bool featured = false,
    DateTime? publishedAt,
    String city = 'Yaoundé',
    String typeId = 'house',
    String title = 'Villa',
    ReFeatures features = const ReFeatures(bedrooms: 3),
    String videoUrl = '',
    String regionId = 'reg_1',
  }) =>
      ReProperty(
        id: id,
        sectionId: 'sec_re',
        regionId: regionId,
        currency: currency,
        typeId: typeId,
        purpose: purpose,
        title: title,
        rent: rent,
        sale: sale,
        city: city,
        features: features,
        photos: photos,
        videoUrl: videoUrl,
        ownerId: ownerId,
        agencyId: agencyId,
        agentId: agentId,
        managedBy: agencyId.isEmpty ? ReManagedBy.owner : ReManagedBy.agency,
        status: status,
        featured: featured,
        publishedAt: publishedAt,
      );

  ReRequest request({String id = 'rer_1', String kind = ReRequestKind.visit, String status = ReRequestStatus.newRequest, String clientId = 'alice', String propertyId = 'rep_1', String ownerId = 'owner', String agencyId = '', ReAnswer? answer}) =>
      ReRequest(id: id, kind: kind, status: status, clientId: clientId, propertyId: propertyId, ownerId: ownerId, agencyId: agencyId, answer: answer);

  group('money', () {
    test('XAF, XOF, GNF and RWF are whole; the others take 2 decimals', () {
      for (final c in ['XAF', 'xof', ' GNF ', 'RWF']) {
        expect(ReMoney.decimals(c), 0, reason: c);
      }
      expect(ReMoney.decimals('EUR'), 2);
      expect(ReMoney.fits(150000, 0), isTrue);
      expect(ReMoney.fits(1500.5, 0), isFalse);
      expect(ReMoney.fits(19.99, 2), isTrue);
      expect(ReMoney.fits(19.999, 2), isFalse);
    });

    test('what is typed becomes a number, or null', () {
      expect(ReMoney.parse('12500'), 12500);
      expect(ReMoney.parse('12 500'), 12500);
      expect(ReMoney.parse('12500,50'), 12500.5);
      expect(ReMoney.parse('12500.5'), 12500.5);
      for (final t in ['', 'abc', '-5', '1e5', '1.2.3']) {
        expect(ReMoney.parse(t), isNull, reason: t);
      }
      expect(ReMoney.parseWhole('3'), 3);
      expect(ReMoney.parseWhole('3.5'), isNull);
      expect(ReMoney.parseWhole('-1'), isNull);
    });
  });

  group('the client\'s list and search (spec 3, 4.1)', () {
    test('only published properties of the section, in the client\'s regions (none known: all)', () {
      expect(ReRules.listed(property(), sectionId: 'sec_re', customerRegions: const []), isTrue);
      expect(ReRules.listed(property(), sectionId: 'sec_re', customerRegions: const ['reg_1']), isTrue);
      expect(ReRules.listed(property(), sectionId: 'sec_re', customerRegions: const ['reg_2']), isFalse);
      expect(ReRules.listed(property(), sectionId: 'sec_other', customerRegions: const []), isFalse);
      for (final s in [ReStatus.draft, ReStatus.pending, ReStatus.refused, ReStatus.rented, ReStatus.sold, ReStatus.archived]) {
        expect(ReRules.listed(property(status: s), sectionId: 'sec_re', customerRegions: const []), isFalse, reason: s);
      }
    });

    test('featured first, then the latest published', () {
      final list = [
        property(id: 'old', publishedAt: DateTime(2026, 1, 1)),
        property(id: 'none'),
        property(id: 'new', publishedAt: DateTime(2026, 12, 1)),
        property(id: 'star', featured: true, publishedAt: DateTime(2025, 1, 1)),
      ]..sort(ReRules.byShowOrder);
      expect(list.map((p) => p.id), ['star', 'new', 'old', 'none']);
    });

    test('a search filters on purpose, type, city, price and bedrooms', () {
      final rent = property(id: 'r');
      final sale = property(id: 's', purpose: RePurpose.sale, rent: null, sale: const ReSale(price: 90000000));
      final both = property(id: 'b', purpose: RePurpose.both, sale: const ReSale(onRequest: true));
      expect(ReRules.matches(rent, const ReSearch(purpose: RePurpose.rent)), isTrue);
      expect(ReRules.matches(sale, const ReSearch(purpose: RePurpose.rent)), isFalse);
      expect(ReRules.matches(both, const ReSearch(purpose: RePurpose.sale)), isTrue);
      expect(ReRules.matches(rent, const ReSearch(typeId: 'flat')), isFalse);
      expect(ReRules.matches(rent, const ReSearch(city: ' yaoundé ')), isTrue, reason: 'the same city, other case and spaces');
      expect(ReRules.matches(rent, const ReSearch(minBedrooms: 4)), isFalse);
      expect(ReRules.matches(rent, const ReSearch(minPrice: 100000, maxPrice: 200000)), isTrue);
      expect(ReRules.matches(rent, const ReSearch(maxPrice: 100000)), isFalse);
      expect(ReRules.matches(sale, const ReSearch(purpose: RePurpose.sale, maxPrice: 100000000)), isTrue);
      expect(ReRules.matches(both, const ReSearch(purpose: RePurpose.sale, maxPrice: 1)), isFalse, reason: 'price on request has no price to compare');
      expect(ReRules.cities([rent, property(id: 'x', city: 'yaoundé'), property(id: 'y', city: 'Douala')]), ['Douala', 'Yaoundé']);
    });
  });

  group('requests (spec 2.8, 3, 4.3)', () {
    test('a visit always; renting when for rent; buying when for sale', () {
      expect(ReRules.kindsAccepted(property()), [ReRequestKind.visit, ReRequestKind.rent]);
      expect(ReRules.kindsAccepted(property(purpose: RePurpose.sale, rent: null, sale: const ReSale(price: 1))), [ReRequestKind.visit, ReRequestKind.buy]);
      expect(ReRules.kindsAccepted(property(purpose: RePurpose.both, sale: const ReSale(onRequest: true))), [ReRequestKind.visit, ReRequestKind.rent, ReRequestKind.buy]);
    });

    ReRequestProblem? problem({ReProperty? p, String kind = ReRequestKind.visit, String clientId = 'alice', List<ReRequest> mine = const [], List<ReSlot>? slots, String message = '', num? offeredPrice}) =>
        ReRules.requestProblem(
          property: p ?? property(),
          kind: kind,
          clientId: clientId,
          clientRequests: mine,
          slots: slots ?? const [ReSlot(date: '2026-12-10', time: '10:00')],
          message: message,
          offeredPrice: offeredPrice,
          now: now,
        );

    test('the rules of spec 3 and 4.3', () {
      expect(problem(), isNull);
      expect(problem(p: property(status: ReStatus.pending)), ReRequestProblem.notAvailable);
      expect(problem(clientId: 'owner'), ReRequestProblem.ownProperty);
      expect(problem(p: property(agencyId: 'ag', agentId: 'agent'), clientId: 'agent'), ReRequestProblem.ownProperty);
      expect(problem(kind: ReRequestKind.buy, slots: const []), ReRequestProblem.notAccepted);
      expect(problem(mine: [request()]), ReRequestProblem.alreadyOpen);
      expect(problem(mine: [request(status: ReRequestStatus.inProgress)]), ReRequestProblem.alreadyOpen);
      expect(problem(mine: [request(status: ReRequestStatus.done)]), isNull, reason: 'a closed request does not count');
      expect(problem(mine: [request(kind: ReRequestKind.rent)]), isNull, reason: 'another kind');
      expect(problem(mine: [request(propertyId: 'rep_2')]), isNull, reason: 'another property');
      expect(problem(message: 'x' * 1001), ReRequestProblem.messageTooLong);
      expect(problem(message: 'x' * 1000), isNull);
    });

    test('preferred dates: from today, at most two, different, one for a visit', () {
      expect(problem(slots: const []), ReRequestProblem.slotRequired);
      expect(problem(kind: ReRequestKind.rent, slots: const []), isNull, reason: 'optional to rent');
      expect(problem(slots: const [ReSlot(date: '2026-12-09')]), isNull, reason: 'today, no time');
      expect(problem(slots: const [ReSlot(date: '2026-12-08')]), ReRequestProblem.slotPast);
      expect(problem(slots: const [ReSlot(date: '2026-12-09', time: '09:00')]), ReRequestProblem.slotPast, reason: 'earlier today');
      expect(problem(slots: const [ReSlot(date: '2026-02-31')]), ReRequestProblem.slotInvalid);
      expect(problem(slots: const [ReSlot(date: '2026-12-10', time: '25:00')]), ReRequestProblem.slotInvalid);
      expect(problem(slots: const [ReSlot(date: '2026-12-10'), ReSlot(date: '2026-12-10')]), ReRequestProblem.sameSlots);
      expect(problem(slots: const [ReSlot(date: '2026-12-10'), ReSlot(date: '2026-12-11'), ReSlot(date: '2026-12-12')]), ReRequestProblem.tooManySlots);
    });

    test('an offered price on a purchase: above 0, in the currency\'s decimals', () {
      final sale = property(purpose: RePurpose.sale, rent: null, sale: const ReSale(price: 90000000));
      expect(problem(p: sale, kind: ReRequestKind.buy, slots: const [], offeredPrice: 85000000), isNull);
      expect(problem(p: sale, kind: ReRequestKind.buy, slots: const []), isNull, reason: 'optional');
      expect(problem(p: sale, kind: ReRequestKind.buy, slots: const [], offeredPrice: 0), ReRequestProblem.priceInvalid);
      expect(problem(p: sale, kind: ReRequestKind.buy, slots: const [], offeredPrice: 100.5), ReRequestProblem.priceWhole);
      final eur = property(purpose: RePurpose.sale, rent: null, sale: const ReSale(price: 1000), currency: 'EUR');
      expect(problem(p: eur, kind: ReRequestKind.buy, slots: const [], offeredPrice: 100.55), isNull);
      expect(problem(p: eur, kind: ReRequestKind.buy, slots: const [], offeredPrice: 100.555), ReRequestProblem.priceDecimals);
    });

    test('the request written: the property\'s owner, agency, section, region and currency; new; from the app', () {
      final p = property(agencyId: 'ag', agentId: 'agent', purpose: RePurpose.both, sale: const ReSale(price: 1));
      final w = ReRules.newRequest(id: 'rer_1', property: p, kind: ReRequestKind.buy, clientId: 'alice', message: ' Hi ', slots: const [], offeredPrice: 5);
      expect(w['status'], 'new');
      expect(w['source'], 'app');
      expect(w['ownerId'], 'owner');
      expect(w['agencyId'], 'ag');
      expect(w['agentId'], 'agent');
      expect(w['sectionId'], 'sec_re');
      expect(w['regionId'], 'reg_1');
      expect(w['currency'], 'XAF');
      expect(w['message'], 'Hi');
      expect(w['offeredPrice'], 5);
      expect(w['createdAt'], isA<FieldValue>());
      expect(w.containsKey('answer'), isFalse);
      expect(w.keys.toSet(), {'id', 'kind', 'propertyId', 'sectionId', 'regionId', 'currency', 'clientId', 'ownerId', 'agencyId', 'agentId', 'message', 'preferredSlots', 'offeredPrice', 'status', 'source', 'createdAt', 'updatedAt'},
          reason: 'exactly the fields the Firestore rules accept');
      final visit = ReRules.newRequest(id: 'rer_2', property: p, kind: ReRequestKind.visit, clientId: 'alice', message: '', slots: const [ReSlot(date: '2026-12-10')], offeredPrice: 5);
      expect(visit['offeredPrice'], isNull, reason: 'only a purchase carries a price');
    });

    test('the client cancels only while new', () {
      expect(ReRules.canCancel(request(), 'alice'), isTrue);
      expect(ReRules.canCancel(request(), 'mallory'), isFalse);
      for (final s in [ReRequestStatus.inProgress, ReRequestStatus.visitPlanned, ReRequestStatus.done, ReRequestStatus.refused, ReRequestStatus.cancelled]) {
        expect(ReRules.canCancel(request(status: s), 'alice'), isFalse, reason: s);
      }
      expect(ReRules.cancelWrite().keys.toSet(), {'status', 'cancelledAt', 'updatedAt'});
    });

    test('ids are rer_/rep_<ms>_<10 letters or digits>', () {
      final id = ReRules.newRequestId(now, Random(1));
      expect(RegExp(r'^rer_\d+_[a-z0-9]{10}$').hasMatch(id), isTrue, reason: id);
      expect(id.split('_')[1], '${now.millisecondsSinceEpoch}');
      expect(RegExp(r'^rep_\d+_[a-z0-9]{10}$').hasMatch(ReRules.newPropertyId(now)), isTrue);
      expect(ReRules.slotDate(DateTime(2026, 3, 4)), '2026-03-04');
      expect(ReRules.slotTime(9, 5), '09:05');
    });

    test('a request read back', () {
      final r = ReRequest.fromJson({
        'kind': 'VISIT',
        'status': 'visit_planned',
        'currency': 'xaf',
        'preferredSlots': [
          {'date': '2026-12-10', 'time': '10:00'},
          'bad',
        ],
        'answer': {'text': 'Ok', 'visitAt': Timestamp.fromDate(DateTime(2026, 12, 11, 10)), 'by': 'owner:o'},
        'offeredPrice': '1200',
      }, id: 'rer_9');
      expect(r.id, 'rer_9');
      expect(r.kind, 'visit');
      expect(r.currency, 'XAF');
      expect(r.preferredSlots, const [ReSlot(date: '2026-12-10', time: '10:00')]);
      expect(r.answer!.visitAt, DateTime(2026, 12, 11, 10));
      expect(r.isOpen, isTrue);
      expect(r.offeredPrice, 1200);
    });
  });

  group('paid estimates (RE3 3.1, RE3b 3.1): shown, never written', () {
    const String storage = 'https://firebasestorage.googleapis.com/v0/b/b/o/';
    ReRequest estimate({String status = ReRequestStatus.newRequest, String payment = ReEstimatePayment.paid, ReAnswer? answer}) =>
        ReRequest(id: 'rer_e', kind: ReRequestKind.estimate, status: status, clientId: 'alice', agencyId: 'ag', paymentStatus: payment, answer: answer);

    test('an estimate read back, as the website writes it', () {
      final r = ReRequest.fromJson({
        'kind': 'estimate',
        'propertyId': '',
        'ownerId': '',
        'agencyId': 'ag_1',
        'clientId': 'alice',
        'currency': 'xaf',
        'status': 'expired',
        'estimateOf': {'typeId': 'house', 'city': 'Douala', 'address': 'Rue 1', 'area': '150.5', 'landArea': 300, 'bedrooms': '3', 'photos': ['$storage a.jpg', '', '$storage a.jpg']},
        'price': 25000,
        'paymentStatus': 'REFUNDED',
        'paidAt': Timestamp.fromDate(DateTime(2026, 12, 1, 9)),
        'answerBy': Timestamp.fromDate(DateTime(2026, 12, 8, 9)),
        'refundedAt': Timestamp.fromDate(DateTime(2026, 12, 8, 10)),
        'refundReason': 'late',
        'commission': 2500,
        'agencyEarning': 22500,
      }, id: 'rer_7');
      expect(r.isEstimate, isTrue);
      expect(r.estimateOf!.city, 'Douala');
      expect(r.estimateOf!.area, 150.5);
      expect(r.estimateOf!.landArea, 300);
      expect(r.estimateOf!.bedrooms, 3);
      expect(r.estimateOf!.photos, ['$storage a.jpg'], reason: 'each once, no empty link');
      expect(r.price, 25000);
      expect(r.paymentStatus, ReEstimatePayment.refunded);
      expect(r.answerBy, DateTime(2026, 12, 8, 9));
      expect(r.refundedAt, DateTime(2026, 12, 8, 10));
      expect(r.refundReason, 'late');
      expect(r.isOpen, isFalse, reason: 'expired is final');
      expect(ReRequestStatus.finals, contains(ReRequestStatus.expired));
      expect(ReRequest.fromJson({'kind': 'visit'}).estimateOf, isNull);
    });

    test('never cancelled by the client, even while new', () {
      expect(ReRules.canCancel(estimate(), 'alice'), isFalse);
      expect(ReRules.canCancel(request(), 'alice'), isTrue, reason: 'a visit request still is');
    });

    test('the deadline shows while the money is held and the agency has not answered', () {
      expect(ReRules.estimateAwaitsAnswer(estimate()), isTrue);
      expect(ReRules.estimateAwaitsAnswer(estimate(status: ReRequestStatus.inProgress)), isTrue);
      expect(ReRules.estimateAwaitsAnswer(estimate(status: ReRequestStatus.done, payment: ReEstimatePayment.settled)), isFalse);
      expect(ReRules.estimateAwaitsAnswer(estimate(status: ReRequestStatus.expired, payment: ReEstimatePayment.refunded)), isFalse);
      expect(ReRules.estimateAwaitsAnswer(request()), isFalse, reason: 'not an estimate');
    });

    test('the range once done, lower first; none without both ends', () {
      const done = ReRequestStatus.done;
      expect(ReRules.estimateRange(estimate(status: done, answer: const ReAnswer(estimateMin: 45000000, estimateMax: 52000000))), (45000000, 52000000));
      expect(ReRules.estimateRange(estimate(status: done, answer: const ReAnswer(estimateMin: 9, estimateMax: 5))), (5, 9));
      expect(ReRules.estimateRange(estimate(status: done, answer: const ReAnswer(estimateMin: 9))), isNull);
      expect(ReRules.estimateRange(estimate(status: ReRequestStatus.refused, answer: const ReAnswer(text: 'No', estimateMin: 1, estimateMax: 2))), isNull);
    });

    test('photos: Firebase Storage links only, clean, each once, six at most', () {
      final List<String> links = [
        '${storage}1.jpg',
        'https://example.com/2.jpg',
        'http://firebasestorage.googleapis.com/v0/b/b/o/3.jpg',
        '${storage}4 4.jpg',
        '${storage}5".jpg',
        "${storage}6'.jpg",
        '${storage}7<.jpg',
        '$storage${'x' * 1000}.jpg',
        '  ${storage}1.jpg ',
        for (int i = 10; i < 20; i++) '$storage$i.jpg',
      ];
      expect(ReRules.estimatePhotos(links), ['${storage}1.jpg', for (int i = 10; i < 15; i++) '$storage$i.jpg']);
      expect(ReRules.estimatePhotos(const []), isEmpty);
      const String emulator = 'http://127.0.0.1:9199/';
      expect(ReRules.estimatePhotos(['${emulator}v0/b/b/o/a.jpg', 'https://x.test/b.jpg']), isEmpty, reason: 'no test link in a live build');
      expect(ReRules.estimatePhotos(['${emulator}v0/b/b/o/a.jpg', 'https://x.test/b.jpg'], alsoStart: emulator), ['${emulator}v0/b/b/o/a.jpg']);
    });
  });

  group('the owner (spec 2.7, 2.8, 5)', () {
    test('a Real Estate owner, approved or not', () {
      expect(ReRules.isRealEstateOwner(isOwner: true, serviceTypes: const ['real-estate-service']), isTrue);
      expect(ReRules.isRealEstateOwner(isOwner: false, serviceTypes: const ['real-estate-service']), isFalse);
      expect(ReRules.isRealEstateOwner(isOwner: true, serviceTypes: const ['delivery-service']), isFalse);
      expect(ReRules.ownerApproved(isDocumentVerify: true), isTrue);
      expect(ReRules.ownerApproved(isAutoVerify: true), isTrue);
      expect(ReRules.ownerApproved(), isFalse);
    });

    test('the status rule of spec 2.7', () {
      String next({String? current, bool send = true, bool review = true, bool approved = true, bool proof = true}) =>
          ReRules.nextStatus(current: current, send: send, reviewProperties: review, ownerApproved: approved, hasProof: proof);
      expect(next(send: false), ReStatus.draft, reason: 'a new property saved without sending');
      expect(next(current: ReStatus.draft, send: false), ReStatus.draft);
      expect(next(), ReStatus.pending, reason: 'sent, the region reviews');
      expect(next(review: false), ReStatus.published, reason: 'no review, approved, proof');
      expect(next(review: false, approved: false), ReStatus.pending);
      expect(next(review: false, proof: false), ReStatus.pending);
      expect(next(current: ReStatus.published, send: false), ReStatus.pending, reason: 'a published property changed goes back to review');
      expect(next(current: ReStatus.refused, send: false), ReStatus.pending);
      expect(next(current: ReStatus.pending, send: false), ReStatus.pending, reason: 'never back to draft');
      for (final s in ReStatus.locked) {
        expect(() => next(current: s), throwsStateError, reason: s);
      }
    });

    test('who may change a property', () {
      expect(ReRules.ownerCanEdit(property(ownerId: 'o'), 'o'), isTrue);
      expect(ReRules.ownerCanEdit(property(ownerId: 'o'), 'x'), isFalse);
      expect(ReRules.ownerCanEdit(property(ownerId: 'o', agencyId: 'ag'), 'o'), isFalse, reason: 'an agency\'s is read-only');
      expect(ReRules.ownerCanEdit(property(ownerId: 'o', status: ReStatus.sold), 'o'), isFalse);
      expect(ReRules.canSaveAsDraft(null), isTrue);
      expect(ReRules.canSaveAsDraft(ReStatus.draft), isTrue);
      expect(ReRules.canSaveAsDraft(ReStatus.pending), isFalse);
    });

    test('what stops a save', () {
      RePropertyProblem? check(ReProperty p, {bool sending = true, bool proof = true, int max = 3}) => ReRules.propertyProblem(p, sending: sending, hasProof: proof, maxPhotos: max);
      expect(check(property()), isNull);
      expect(check(property(typeId: '')), RePropertyProblem.typeRequired);
      expect(check(property(title: ' ')), RePropertyProblem.titleRequired);
      expect(check(property(title: 'x' * 121)), RePropertyProblem.titleTooLong);
      expect(check(property(city: '')), RePropertyProblem.cityRequired);
      expect(check(property(rent: null)), RePropertyProblem.rentRequired);
      expect(check(property(rent: const ReRent(amount: 1500.5))), RePropertyProblem.amountWhole);
      expect(check(property(currency: 'EUR', rent: const ReRent(amount: 1500.555))), RePropertyProblem.amountDecimals);
      expect(check(property(rent: const ReRent(amount: 1, depositMonths: 25))), RePropertyProblem.depositInvalid);
      expect(check(property(rent: const ReRent(amount: 1, charges: -1))), RePropertyProblem.chargesInvalid);
      expect(check(property(purpose: RePurpose.sale, rent: null)), RePropertyProblem.saleRequired);
      expect(check(property(purpose: RePurpose.sale, rent: null, sale: const ReSale(onRequest: true))), isNull, reason: 'price on request');
      expect(check(property(features: const ReFeatures(area: 0))), RePropertyProblem.areaInvalid);
      expect(check(property(features: const ReFeatures(area: 12.345))), RePropertyProblem.areaInvalid);
      expect(check(property(features: const ReFeatures(bedrooms: -1))), RePropertyProblem.roomsInvalid);
      expect(check(property(photos: List.filled(4, 'p'))), RePropertyProblem.tooManyPhotos);
      expect(check(property(videoUrl: 'http://x.test/v')), RePropertyProblem.videoInvalid);
      expect(check(property(videoUrl: 'https://youtu.be/x')), isNull);
      expect(check(property(photos: const [])), RePropertyProblem.photoRequired);
      expect(check(property(), proof: false), RePropertyProblem.proofRequired);
      expect(check(property(photos: const []), sending: false, proof: false), isNull, reason: 'a draft needs neither');
    });

    test('the owner\'s write: theirs, no agency, never featured, published at only when published', () {
      final p = property(purpose: RePurpose.rent, sale: const ReSale(price: 1));
      final w = ReRules.ownerPropertyWrite(p, uid: 'o', status: ReStatus.pending, isNew: true);
      expect(w['managedBy'], 'owner');
      expect(w['ownerId'], 'o');
      expect(w['agencyId'], '');
      expect(w['agentId'], '');
      expect(w['featured'], false);
      expect(w['createdBy'], 'owner:o');
      expect(w['sale'], isNull, reason: 'not for sale');
      expect(w.containsKey('publishedAt'), isFalse);
      expect(w.keys, isNot(contains('refusedReason')));
      expect(w.keys, isNot(contains('review')));
      final again = ReRules.ownerPropertyWrite(p, uid: 'o', status: ReStatus.published, isNew: false);
      expect(again['publishedAt'], isA<FieldValue>());
      expect(again.containsKey('createdBy'), isFalse);
      expect(again.containsKey('createdAt'), isFalse);
      expect(ReRules.ownershipWrite(type: 'Land title', url: 'https://x', uid: 'o').keys.toSet(), {'type', 'url', 'uploadedAt', 'uploadedBy'});
    });

    test('the answer flow of spec 2.8', () {
      expect(ReRules.nextAnswerStatuses(ReRequestStatus.newRequest), [ReRequestStatus.inProgress, ReRequestStatus.visitPlanned, ReRequestStatus.done, ReRequestStatus.refused]);
      expect(ReRules.nextAnswerStatuses(ReRequestStatus.inProgress), [ReRequestStatus.visitPlanned, ReRequestStatus.done, ReRequestStatus.refused]);
      expect(ReRules.nextAnswerStatuses(ReRequestStatus.visitPlanned), [ReRequestStatus.done, ReRequestStatus.refused]);
      for (final s in ReRequestStatus.finals) {
        expect(ReRules.nextAnswerStatuses(s), isEmpty, reason: s);
      }
      ReAnswerProblem? check(ReRequest r, String to, {String text = '', DateTime? visitAt, String uid = 'owner'}) => ReRules.answerProblem(r, uid: uid, to: to, text: text, visitAt: visitAt, now: now);
      expect(check(request(), ReRequestStatus.inProgress), isNull);
      expect(check(request(), ReRequestStatus.inProgress, uid: 'x'), ReAnswerProblem.notYours);
      expect(check(request(agencyId: 'ag'), ReRequestStatus.inProgress), ReAnswerProblem.notYours, reason: 'the agency answers');
      expect(check(request(), ReRequestStatus.cancelled), ReAnswerProblem.notAllowed);
      expect(check(request(status: ReRequestStatus.done), ReRequestStatus.refused, text: 'x'), ReAnswerProblem.notAllowed);
      expect(check(request(), ReRequestStatus.visitPlanned), ReAnswerProblem.visitRequired);
      expect(check(request(), ReRequestStatus.visitPlanned, visitAt: now.subtract(const Duration(minutes: 1))), ReAnswerProblem.visitPast);
      expect(check(request(), ReRequestStatus.visitPlanned, visitAt: now.add(const Duration(days: 1))), isNull);
      expect(check(request(), ReRequestStatus.refused, text: '  '), ReAnswerProblem.reasonRequired);
      expect(check(request(), ReRequestStatus.refused, text: 'Already rented'), isNull);
      expect(check(request(), ReRequestStatus.done, text: 'x' * 1001), ReAnswerProblem.textTooLong);
    });

    test('the answer written; a planned visit kept when done', () {
      final planned = request(status: ReRequestStatus.visitPlanned, answer: ReAnswer(text: 'See you', visitAt: DateTime(2026, 12, 11, 10), by: 'owner:owner'));
      final done = ReRules.answerWrite(planned, to: ReRequestStatus.done, text: '', by: 'owner:owner');
      expect(done['status'], 'done');
      expect((done['answer'] as Map)['visitAt'], Timestamp.fromDate(DateTime(2026, 12, 11, 10)));
      expect((done['answer'] as Map)['by'], 'owner:owner');
      expect(done.keys.toSet(), {'status', 'answer', 'answeredAt', 'updatedAt'});
      final refused = ReRules.answerWrite(request(), to: ReRequestStatus.refused, text: ' No ', by: 'owner:owner');
      expect((refused['answer'] as Map).containsKey('visitAt'), isFalse);
      expect((refused['answer'] as Map)['text'], 'No');
    });

    test('the client as the owner sees them', () {
      expect(ReRules.clientShortName('Asha', 'kamga'), 'Asha K.');
      expect(ReRules.clientShortName('Asha', ''), 'Asha');
      expect(ReRules.showsClientPhone(request()), isTrue);
      expect(ReRules.showsClientPhone(request(status: ReRequestStatus.cancelled)), isFalse);
      expect(ReRules.phoneOf('+237', '6 90 00 00 00'), '+237690000000');
      expect(ReRules.phoneOf('237', '690000000'), '+237690000000');
      expect(ReRules.phoneOf('+237', '+237690000000'), '+237690000000', reason: 'the number carries its code');
      expect(ReRules.phoneOf('+237', ''), '');
    });
  });

  group('words', () {
    test('every message of the rules is in the English and French files (shown with .tr)', () {
      final List<String> messages = [
        for (final p in ReRequestProblem.values) p.message,
        for (final p in RePropertyProblem.values) p.message,
        for (final p in ReAnswerProblem.values) p.message,
      ];
      // The Customer app shows the requests' messages; the Driver app the
      // property's and the answer's.
      final List<String> shown = [
        for (final m in messages)
          if (_shownHere(m)) m,
      ];
      expect(shown.where((m) => !enUS.containsKey(m)), isEmpty);
      expect(shown.where((m) => !_french.containsKey(m)), isEmpty);
    });
  });
}

/// This app's French map (frFR in the Customer app, trFR in the Driver app).
const Map<String, String> _french = trFR;

/// The rules' messages this app shows.
bool _shownHere(String message) => RePropertyProblem.values.any((p) => p.message == message) || ReAnswerProblem.values.any((p) => p.message == message);
