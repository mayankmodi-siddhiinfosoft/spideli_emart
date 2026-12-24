import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/commodities_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/commodities/commodities_widgets.dart';
import 'package:customer/screen_ui/commodities/my_commodities_screen.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/service/commodities_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/commodities_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Spideli Commodities' reads and the one write (APP-SPEC-CO-COMMODITIES;
/// design .qa/specs/COMMODITIES-DESIGN.md D1-D12), on a fake Firestore: each
/// query carries the rules' own filter; the documents go where carpool's
/// go, every other entry kept; the five website pages open with the
/// customer's token and close on what Firestore says, and refuse before
/// opening what the customer may not do.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 22, 10);
  final List<String> uploads = [];

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    ComService.uidSource = () => 'alice';
    ComService.now = () => now;
    ComService.uploader = (File f, String path) async {
      uploads.add(path);
      return 'https://storage.test/$path';
    };
    ComService.fileSize = (File f) async => 1000;
    ComService.pickedRegionSource = () => null;
    uploads.clear();
    NetworkMonitor.probe = () async => true;
    NetworkMonitor.offline.value = false;
    TransactionGuard.reset();
    Constant.sectionConstantModel = null;
    Constant.userModel = null;
  });

  Future<Map<String, dynamic>> stored(String path) async => (await db.doc(path).get()).data()!;

  /// Why [action] was refused (a sentence key, a StateError's message,
  /// 'offline'), null when it went through.
  Future<String?> refusal(Future<void> Function() action) async {
    try {
      await action();
      return null;
    } on ComException catch (e) {
      return e.key;
    } on StateError catch (e) {
      return e.message;
    } on OfflineException {
      return 'offline';
    }
  }

  /// Lets the fake's snapshots arrive.
  Future<void> settle() async {
    for (int i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Map<String, dynamic> post({String status = 'open', String owner = 'bob', String section = 'sec', String region = 'yde', DateTime? published, DateTime? validUntil, String code = ''}) => {
        'code': code,
        'section': 'available',
        'kind': 'product',
        'title': 'Cocoa',
        'status': status,
        'ownerId': owner,
        'sectionId': section,
        'regionId': region,
        'currency': 'XAF',
        if (published != null) 'publishedAt': Timestamp.fromDate(published),
        if (validUntil != null) 'validUntil': Timestamp.fromDate(validUntil),
      };

  group('reads: each query carries the rules\' filter (D4, D5)', () {
    test('the home: published posts of the section, in the region, newest first; nothing for a guest', () async {
      await db.doc('com_items/a').set(post(published: DateTime(2026, 12, 20)));
      await db.doc('com_items/b').set(post(region: 'dla'));
      await db.doc('com_items/c').set(post(status: 'waiting'));
      await db.doc('com_items/d').set(post(section: 'other'));
      await db.doc('com_items/e').set(post(validUntil: DateTime(2026, 12, 1)));
      await db.doc('com_items/f').set(post(published: DateTime(2026, 12, 21), validUntil: now.add(const Duration(hours: 1))));
      expect((await ComService.watchPublished('sec', regionId: 'yde').first).map((i) => i.id), ['f', 'a']);
      expect((await ComService.watchPublished('sec').first).map((i) => i.id), ['f', 'a', 'b'], reason: 'no region known: every region');

      // Published is checked again at each event (an expired post stays open
      // until the admin's hourly job).
      final List<List<String>> events = [];
      final sub = ComService.watchPublished('sec', regionId: 'yde').listen((l) => events.add([for (final i in l) i.id]));
      await settle();
      ComService.now = () => now.add(const Duration(hours: 2));
      await db.doc('com_items/a').update({'interestCount': 2});
      await settle();
      await sub.cancel();
      expect([events.first, events.last], [
        ['f', 'a'],
        ['a'],
      ]);

      ComService.uidSource = () => '';
      expect(await ComService.watchPublished('sec').first, isEmpty);
      expect(await ComService.watchItem('a').first, isNull);
    });

    test('a post: live and read once; missing, or an id with a slash: none', () async {
      await db.doc('com_items/a').set(post(code: 'CMD-000001'));
      expect((await ComService.readItem('a'))!.code, 'CMD-000001');
      expect((await ComService.watchItem('a').first)!.ownedBy('bob'), isTrue);
      expect(await ComService.readItem('zzz'), isNull);
      expect(await ComService.watchItem('zzz').first, isNull);
      expect(await ComService.readItem('com_items/a'), isNull);
      // Ids Firestore refuses (a forged notice): none, nothing read.
      for (final String bad in ['.', '..', '__name__']) {
        expect(await ComService.readItem(bad), isNull, reason: bad);
        expect(await ComService.watchItem(bad).first, isNull, reason: bad);
        expect(await ComService.readDeal(bad), isNull, reason: bad);
        expect(await ComService.watchDeal(bad).first, isNull, reason: bad);
      }
    });

    test('My posts: any status, newest change first; the ids before posting, the new post after', () async {
      await db.doc('com_items/m1').set({...post(status: 'waiting', owner: 'alice'), 'createdAt': Timestamp.fromDate(DateTime(2026, 12, 1))});
      await db.doc('com_items/m2').set({...post(status: 'refused', owner: 'alice'), 'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 10))});
      await db.doc('com_items/o1').set(post());
      expect((await ComService.watchMine().first).map((i) => i.id), ['m2', 'm1']);
      final Set<String> before = await ComService.myItemIds();
      expect(before, {'m1', 'm2'});
      expect(await ComService.readNewPost(before), isNull);
      expect(await ComService.watchNewPost(before).first, isNull);
      await db.doc('com_items/m3').set({...post(status: 'waiting', owner: 'alice', code: 'CMD-000009'), 'createdAt': Timestamp.fromDate(now)});
      expect(await ComService.readNewPost(before), {'id': 'm3', 'code': 'CMD-000009', 'status': 'waiting'});
      expect(await ComService.watchNewPost(before).first, {'id': 'm3', 'code': 'CMD-000009', 'status': 'waiting'});
      ComService.uidSource = () => '';
      expect([await ComService.watchMine().first, await ComService.myItemIds()], [isEmpty, isEmpty]);
    });

    test('interests: the customer\'s own only, newest first; one post\'s by a query', () async {
      await db.doc('com_interests/n1').set({'itemId': 'a', 'userId': 'alice', 'status': 'new', 'createdAt': Timestamp.fromDate(DateTime(2026, 12, 1))});
      await db.doc('com_interests/n2').set({'itemId': 'b', 'userId': 'alice', 'status': 'chosen', 'createdAt': Timestamp.fromDate(DateTime(2026, 12, 5))});
      await db.doc('com_interests/x1').set({'itemId': 'a', 'userId': 'bob', 'price': 5});
      expect((await ComService.watchMyInterests().first).map((i) => i.id), ['n2', 'n1']);
      expect((await ComService.interestFor('a').first)!.id, 'n1');
      expect((await ComService.readInterestFor('a'))!.id, 'n1');
      expect([await ComService.interestFor('zzz').first, await ComService.readInterestFor('zzz')], [null, null]);
      ComService.uidSource = () => '';
      expect([await ComService.watchMyInterests().first, await ComService.interestFor('a').first], [isEmpty, null]);
    });

    test('deals: bought and sold, merged, each once, newest first, live', () async {
      Map<String, dynamic> deal(String buyer, String seller, int day) => {'buyerId': buyer, 'sellerId': seller, 'status': 'agreed', 'createdAt': Timestamp.fromDate(DateTime(2026, 12, day))};
      await db.doc('com_deals/d1').set(deal('alice', 'bob', 1));
      await db.doc('com_deals/d2').set(deal('bob', 'alice', 3));
      await db.doc('com_deals/d3').set(deal('carl', 'dan', 4));
      await db.doc('com_deals/d4').set(deal('alice', 'alice', 2));
      expect((await ComService.watchMyDeals().first).map((d) => d.id), ['d2', 'd4', 'd1']);
      final List<List<String>> events = [];
      final sub = ComService.watchMyDeals().listen((l) => events.add([for (final d in l) d.id]));
      await settle();
      await db.doc('com_deals/d5').set(deal('dan', 'alice', 9));
      await settle();
      await sub.cancel();
      expect(events.last, ['d5', 'd2', 'd4', 'd1']);
      expect((await ComService.readDeal('d1'))!.buyerIs('alice'), isTrue);
      expect([await ComService.readDeal('zzz'), await ComService.readDeal('a/b')], [null, null]);
      expect((await ComService.watchDeal('d2').first)!.sellerIs('alice'), isTrue);
    });

    test('the catalogue: active categories by order then name, active products of active categories by name', () async {
      await db.doc('com_categories/c1').set({'name': 'Metals', 'order': 2, 'active': true});
      await db.doc('com_categories/c2').set({'name': 'Agriculture', 'order': 1, 'active': true});
      await db.doc('com_categories/c3').set({'name': 'Old', 'order': 0, 'active': false});
      await db.doc('com_products/p1').set({'name': 'Cocoa', 'categoryId': 'c2', 'units': ['t'], 'active': true});
      await db.doc('com_products/p2').set({'name': 'Copper', 'categoryId': 'c1', 'active': true});
      await db.doc('com_products/p3').set({'name': 'Coffee', 'categoryId': 'c2', 'active': false});
      await db.doc('com_products/p4').set({'name': 'Ash', 'categoryId': 'c3', 'active': true});
      final c = await ComService.catalogue();
      expect(c.categories.map((x) => x.name), ['Agriculture', 'Metals']);
      expect(c.products.map((x) => x.name), ['Cocoa', 'Copper']);
    });
  });

  group('the section and the region (D2, D12)', () {
    test('the current section when it is the Commodities one, else its document, else the first active one', () async {
      await db.doc('sections/com2').set({'name': 'Commodities', 'serviceTypeFlag': 'commodities-service', 'isActive': true});
      await db.doc('sections/food').set({'name': 'Food', 'serviceTypeFlag': 'delivery-service', 'isActive': true});
      await db.doc('sections/com_off').set({'name': 'Old', 'serviceTypeFlag': 'commodities-service', 'isActive': false});
      final SectionModel current = SectionModel(id: 'sec', serviceTypeFlag: 'commodities-service');
      Constant.sectionConstantModel = current;
      expect(await ComService.section(), same(current));
      expect(await ComService.section(sectionId: 'sec'), same(current));
      expect((await ComService.section(sectionId: 'com_off'))!.id, 'com_off');
      Constant.sectionConstantModel = SectionModel(id: 'food', serviceTypeFlag: 'delivery-service');
      expect((await ComService.section())!.id, 'com2');
      expect((await ComService.section(sectionId: 'food'))!.id, 'com2', reason: 'not a Commodities section');
      expect(Constant.sectionConstantModel!.id, 'food', reason: 'never set from a push');
      await db.doc('sections/com2').delete();
      expect(await ComService.section(), isNull);
    });

    test('the customer\'s region: the account read again, else the profile in memory', () async {
      await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await db.doc('currencies/xof').set({'id': 'xof', 'code': 'XOF', 'name': 'CFA franc', 'symbol': 'CFA', 'isActive': true});
      await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'currencyId': 'xaf', 'countryCode': 'CM', 'publish': true});
      await db.doc('regions/abj').set({'id': 'abj', 'name': 'Abidjan', 'currencyId': 'xof', 'countryCode': 'CI', 'publish': true});
      await RegionService.ensureLoaded(force: true);
      final SectionModel section = SectionModel(id: 'sec', serviceTypeFlag: commoditiesFlag, regionIds: ['abj', 'yde']);
      await db.doc('users/alice').set({'regionIds': ['yde']});
      expect(await ComService.customerRegion(section), const ComRegion(id: 'yde', name: 'Yaounde', currency: 'XAF'));
      await db.doc('users/alice').set({'countryISOCode': 'ci'});
      expect((await ComService.customerRegion(section))?.id, 'abj');
      await db.doc('users/alice').set({'countryCode': '+237'});
      expect((await ComService.customerRegion(section))?.id, 'yde');
      await db.doc('users/alice').delete();
      Constant.userModel = UserModel(id: 'alice', regionIds: ['abj']);
      expect((await ComService.customerRegion(section))?.id, 'abj', reason: 'the profile in memory');
      ComService.uidSource = () => '';
      expect(await ComService.customerRegion(section), isNull, reason: 'a guest, two regions: none');
      expect((await ComService.customerRegion(SectionModel(id: 'sec', regionIds: ['yde'])))?.id, 'yde');
      expect(await ComService.customerRegion(SectionModel(id: 'sec', regionIds: [])), isNull);
    });
  });

  group('documents: written by the app, as carpool (D10)', () {
    setUp(() async {
      await db.doc('documents/trade_reg').set({'title': 'Trade register', 'type': 'commodities', 'enable': true, 'frontSide': true, 'backSide': false});
      await db.doc('documents/id_card').set({'title': 'ID card', 'type': 'commodities', 'enable': true, 'frontSide': true, 'backSide': true});
      await db.doc('documents/old').set({'title': 'Old', 'type': 'commodities', 'enable': false});
      await db.doc('documents/licence').set({'title': 'Licence', 'type': 'carpool', 'enable': true});
      await db.doc('users/alice').set({'firstName': 'Alice', 'carpoolDocumentVerify': true});
      await db.doc('documents_verify/alice').set({
        'id': 'alice',
        'type': 'customer',
        'documents': [
          {'documentId': 'licence', 'frontImage': 'https://l', 'status': 'approved', 'approvedBy': 'admin'},
        ],
      });
    });

    test('the documents asked: enabled ones of the type, by title', () async {
      expect((await ComService.docTypes()).map((t) => t.id), ['id_card', 'trade_reg']);
      expect(await ComService.readDocFlag(), isNull);
      expect(await ComService.readDocState(), ComDocState.needed, reason: 'carpool\'s approved document does not count');
    });

    test('sending one: photos in the customer\'s folder, the entry added, every other kept, the flag false', () async {
      final types = {for (final t in await ComService.docTypes()) t.id: t};
      expect(await refusal(() => ComService.sendDocument(types['id_card']!, front: File('front.jpg'))), ComRules.backMissingKey);
      expect(await refusal(() => ComService.sendDocument(types['trade_reg']!, front: File('scan.heic'))), ComRules.photoTypeKey);
      ComService.fileSize = (File f) async => ComRules.maxPhotoBytes;
      expect(await refusal(() => ComService.sendDocument(types['trade_reg']!, front: File('big.png'))), ComRules.photoTooBigKey);
      ComService.fileSize = (File f) async => 1000;
      NetworkMonitor.probe = () async => false;
      expect(await refusal(() => ComService.sendDocument(types['trade_reg']!, front: File('a.png'))), 'offline');
      NetworkMonitor.probe = () async => true;
      NetworkMonitor.offline.value = false;
      expect(uploads, isEmpty, reason: 'nothing uploaded before every check passed');

      await ComService.sendDocument(types['id_card']!, front: File('/tmp/front.JPEG'), back: File('back.webp'));
      final int ms = now.millisecondsSinceEpoch;
      expect(uploads, ['commodities_documents/alice/id_card_front_$ms.jpg', 'commodities_documents/alice/id_card_back_$ms.webp']);
      final dv = await stored('documents_verify/alice');
      // The record's own type is not written (merge keeps it on Firestore;
      // the fake's transaction set ignores merge, so it is not read here).
      expect(dv['id'], 'alice');
      final List docs = dv['documents'] as List;
      expect(docs.first, {'documentId': 'licence', 'frontImage': 'https://l', 'status': 'approved', 'approvedBy': 'admin'}, reason: 'kept as stored');
      expect(docs.last, {
        'documentId': 'id_card',
        'frontImage': 'https://storage.test/commodities_documents/alice/id_card_front_$ms.jpg',
        'backImage': 'https://storage.test/commodities_documents/alice/id_card_back_$ms.webp',
        'status': 'uploaded',
      });
      final user = await stored('users/alice');
      expect([user['commoditiesDocumentVerify'], user['carpoolDocumentVerify'], user['firstName']], [false, true, 'Alice']);
      expect([await ComService.readDocFlag(), await ComService.watchDocFlag().first], [false, false]);
      expect([await ComService.readDocState(), await ComService.watchDocState().first], [ComDocState.checking, ComDocState.checking]);
      expect((await ComService.watchMyDocs().first).keys, ['licence', 'id_card']);

      // Refused by the admin: sent again; approved: locked.
      await db.doc('documents_verify/alice').update({
        'documents': [
          docs.first,
          {...docs.last as Map, 'status': 'rejected', 'rejectReason': 'Blurred'},
        ],
      });
      expect(await ComService.readDocState(), ComDocState.refused);
      await ComService.sendDocument(types['id_card']!, front: File('f.png'), back: File('b.png'));
      final again = ((await stored('documents_verify/alice'))['documents'] as List).last as Map;
      expect([again['status'], again.containsKey('rejectReason'), again['frontImage']], ['uploaded', false, endsWith('.png')]);
      await db.doc('documents_verify/alice').update({
        'documents': [
          docs.first,
          {...again, 'status': 'approved'},
        ],
      });
      await db.doc('users/alice').update({'commoditiesDocumentVerify': true});
      expect(await ComService.readDocState(), ComDocState.approved);
      final int before = uploads.length;
      expect(await refusal(() => ComService.sendDocument(types['id_card']!, front: File('f.png'), back: File('b.png'))), ComRules.approvedLockedKey);
      expect(uploads.length, before, reason: 'a locked document uploads nothing');
      expect((await stored('users/alice'))['commoditiesDocumentVerify'], isTrue, reason: 'the app never writes true, nor false over an approved one it refused');
    });

    test('a first record gets the holder type; a guest sends nothing', () async {
      ComService.uidSource = () => 'bob';
      await db.doc('users/bob').set({'firstName': 'Bob'});
      final type = (await ComService.docTypes()).firstWhere((t) => t.id == 'trade_reg');
      await ComService.sendDocument(type, front: File('a.png'));
      final dv = await stored('documents_verify/bob');
      expect([dv['id'], dv['type'], (dv['documents'] as List).single['documentId']], ['bob', 'customer', 'trade_reg']);
      ComService.uidSource = () => '';
      expect(await refusal(() => ComService.sendDocument(type, front: File('a.png'))), 'sign_in_required');
      expect([await ComService.readDocFlag(), await ComService.readDocState(), await ComService.watchDocState().first], [null, ComDocState.needed, ComDocState.needed]);
    });

    test('the documents\' state, live: the flag and the Commodities uploads', () async {
      final List<ComDocState> states = [];
      final sub = ComService.watchDocState().listen(states.add);
      await settle();
      final type = (await ComService.docTypes()).firstWhere((t) => t.id == 'trade_reg');
      await ComService.sendDocument(type, front: File('a.png'));
      await settle();
      await db.doc('users/alice').update({'commoditiesDocumentVerify': true});
      await settle();
      await sub.cancel();
      expect(states.first, ComDocState.needed);
      expect(states, containsAllInOrder([ComDocState.needed, ComDocState.checking, ComDocState.approved]));
    });
  });

  group('the website\'s pages (D1)', () {
    final List<FinanceTopupScreen> opened = [];
    Map<String, dynamic>? answer;

    setUp(() {
      opened.clear();
      answer = null;
      websiteIdToken = () async => 'tok';
      openWebsitePage = (browser) async {
        opened.add(browser);
        return answer;
      };
    });

    tearDown(() {
      websiteIdToken = () async => null;
      openWebsitePage = (browser) async => await Get.to<Map<String, dynamic>?>(() => browser);
    });

    /// Lets EasyLoading's queue run out on this tree, frames on the test's
    /// clock and the rest on the real one: it is one for the whole file, and
    /// a loader left in it would cover the next test's dialog.
    Future<void> idle(WidgetTester tester) async {
      bool over = false;
      EasyLoading.dismiss(animation: false).whenComplete(() => over = true);
      for (int i = 0; i < 100 && !(over && !EasyLoading.isShow); i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
      expect(over && !EasyLoading.isShow, isTrue, reason: 'no loader or toast left');
    }

    Future<void> app(WidgetTester tester) async {
      EasyLoading.instance
        ..animationDuration = Duration.zero
        ..displayDuration = const Duration(milliseconds: 1);
      await tester.pumpWidget(GetMaterialApp(builder: EasyLoading.init(), home: const Scaffold()));
      await idle(tester);
    }

    /// Runs [open] for real (the fake Firestore), then lets its loader and
    /// toast go.
    Future<T?> run<T>(WidgetTester tester, Future<T?> Function() open) async {
      T? result;
      await tester.runAsync(() async {
        result = await open();
      });
      await idle(tester);
      return result;
    }

    const Map<String, String> bearer = {'Authorization': 'Bearer tok'};

    testWidgets('I\'m interested: the post\'s page with the token, closed by the interest; refused before opening', (tester) async {
      await app(tester);
      await tester.runAsync(() async {
        await db.doc('users/alice').set({'commoditiesDocumentVerify': true});
        await db.doc('com_items/cmi_1').set(post(code: 'CMD-000001'));
        await db.doc('com_items/mine').set(post(owner: 'alice'));
        await db.doc('com_items/gone').set(post(status: 'waiting'));
      });
      final ComItem item = ComItem.fromJson(post(), id: 'cmi_1');
      answer = {'id': 'cmn_1', 'status': 'new'};
      expect(await run(tester, () => openComInterest(item)), {'id': 'cmn_1', 'status': 'new'});
      final FinanceTopupScreen b = opened.single;
      expect([b.page.toString(), b.headers, b.topupId, b.barTitle, b.leaveTitle, b.failedText, b.notFoundText, b.serverErrorText], [
        'https://spideli.com/commodities/item/cmi_1',
        bearer,
        'cmi_1',
        "I'm interested",
        'Leave this page?',
        'Could not open this page.',
        'This page is not available right now. Nothing was changed.',
        'The website did not answer. Please try again in a moment.',
      ]);
      expect([b.isFinal!(null), b.isFinal!({'id': 'cmn_1'})], [false, true]);
      await tester.runAsync(() async {
        expect(await b.status!.first, isNull, reason: 'no interest yet: the page stays open');
        await db.doc('com_interests/cmn_1').set({'itemId': 'cmi_1', 'userId': 'alice', 'price': 900, 'status': 'new'});
        expect(await b.readNow!(), {'id': 'cmn_1', 'price': 900, 'quantity': null, 'message': '', 'status': 'new'});
      });

      // Refused before opening: already interested, one's own post, not
      // published, documents not approved, no token.
      opened.clear();
      expect(await run(tester, () => openComInterest(item)), isNull);
      expect(await run(tester, () => openComInterest(ComItem.fromJson(post(owner: 'alice'), id: 'mine'))), isNull);
      expect(await run(tester, () => openComInterest(ComItem.fromJson(post(), id: 'gone'))), isNull);
      await tester.runAsync(() => db.doc('users/alice').update({'commoditiesDocumentVerify': false}));
      expect(await run(tester, () => openComInterest(ComItem.fromJson(post(), id: 'cmi_2'))), isNull);
      await tester.runAsync(() async {
        await db.doc('users/alice').update({'commoditiesDocumentVerify': true});
        await db.doc('com_items/cmi_2').set(post());
      });
      websiteIdToken = () async => null;
      expect(await run(tester, () => openComInterest(ComItem.fromJson(post(), id: 'cmi_2'))), isNull);
      expect(opened, isEmpty);
      websiteIdToken = () async => 'tok';
      answer = null;
      expect(await run(tester, () => openComInterest(ComItem.fromJson(post(), id: 'cmi_2'))), isNull, reason: 'left before sending');
      expect(opened.single.page.toString(), 'https://spideli.com/commodities/item/cmi_2');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a guest is asked to log in, and nothing opens', (tester) async {
      await app(tester);
      ComService.uidSource = () => '';
      final Future<Map<String, dynamic>?> result = openComInterest(ComItem.fromJson(post(), id: 'cmi_1'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Please log in to use Commodities'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(await result, isNull);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Post: the section\'s page, closed by the customer\'s new post; then My posts', (tester) async {
      await app(tester);
      final SectionModel section = SectionModel(id: 'sec', serviceTypeFlag: commoditiesFlag, regionIds: ['yde']);
      await tester.runAsync(() async {
        await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
        await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'currencyId': 'xaf', 'countryCode': 'CM', 'publish': true});
        await RegionService.ensureLoaded(force: true);
        await db.doc('users/alice').set({'commoditiesDocumentVerify': true, 'regionIds': ['yde']});
        await db.doc('com_items/old').set(post(owner: 'alice'));
      });
      answer = {'id': 'new', 'code': 'CMD-000777', 'status': 'waiting'};
      expect(await run(tester, () => openComPost(section)), answer);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(MyCommoditiesScreen), findsOneWidget, reason: 'then My Commodities, My posts');
      final FinanceTopupScreen b = opened.single;
      expect([b.page.toString(), b.headers, b.barTitle, b.leaveTitle], ['https://spideli.com/commodities/post?sectionId=sec', bearer, 'Post an offer or a need', 'Leave this page?']);
      expect([b.isFinal!(null), b.isFinal!({'id': ''}), b.isFinal!({'id': 'x'})], [false, false, true]);
      await tester.runAsync(() async {
        expect(await b.status!.first, isNull, reason: 'the post already there does not close the page');
        await db.doc('com_items/new').set(post(owner: 'alice', status: 'waiting', code: 'CMD-000777'));
        expect(await b.readNow!(), {'id': 'new', 'code': 'CMD-000777', 'status': 'waiting'});
      });

      // Not opened: documents not approved, no region; left before posting.
      opened.clear();
      await tester.runAsync(() => db.doc('users/alice').update({'commoditiesDocumentVerify': false}));
      expect(await run(tester, () => openComPost(section, openMine: false)), isNull);
      await tester.runAsync(() => db.doc('users/alice').update({'commoditiesDocumentVerify': true}));
      expect(await run(tester, () => openComPost(SectionModel(id: 'sec', regionIds: []), openMine: false)), isNull);
      expect(opened, isEmpty);
      answer = null;
      expect(await run(tester, () => openComPost(section, openMine: false)), isNull);
      expect(opened, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Edit and Extend: the post\'s edit page, closed once it changed; only the poster, when its status allows', (tester) async {
      await app(tester);
      final DateTime t0 = DateTime(2026, 12, 1);
      await tester.runAsync(() async {
        await db.doc('com_items/m1').set({...post(owner: 'alice', validUntil: DateTime(2026, 12, 30)), 'updatedAt': Timestamp.fromDate(t0)});
        await db.doc('com_items/m2').set(post(owner: 'alice', status: 'settled'));
        await db.doc('com_items/m3').set(post(owner: 'alice', status: 'waiting'));
      });
      final ComItem m1 = ComItem.fromJson(post(owner: 'alice'), id: 'm1');
      final Map<String, dynamic> before = {'status': 'open', 'updatedAt': t0.millisecondsSinceEpoch, 'validUntil': DateTime(2026, 12, 30).millisecondsSinceEpoch};
      answer = {...before, 'validUntil': DateTime(2027, 1, 30).millisecondsSinceEpoch, 'updatedAt': now.millisecondsSinceEpoch};
      expect(await run(tester, () => openComEdit(m1, extend: true)), answer);
      final FinanceTopupScreen b = opened.single;
      expect([b.page.toString(), b.headers, b.barTitle], ['https://spideli.com/commodities/post/m1/edit?extend=1', bearer, 'Extend my post']);
      expect([b.isFinal!(null), b.isFinal!(before), b.isFinal!({...before, 'status': 'waiting'})], [false, false, true]);
      await tester.runAsync(() async => expect(await b.status!.first, before));
      answer = before;
      expect(await run(tester, () => openComEdit(m1)), isNull, reason: 'left without a change');
      expect(opened.last.page.toString(), 'https://spideli.com/commodities/post/m1/edit');

      opened.clear();
      expect(await run(tester, () => openComEdit(ComItem.fromJson(post(), id: 'm1'))), isNull, reason: 'not the poster');
      expect(await run(tester, () => openComEdit(ComItem.fromJson(post(owner: 'alice'), id: 'm2'))), isNull, reason: 'settled');
      expect(await run(tester, () => openComEdit(ComItem.fromJson(post(owner: 'alice'), id: 'm3'), extend: true)), isNull, reason: 'a post being checked is not extended');
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Edit: Spideli cancels, makes a deal on or settles the post while its page is open: "cannot be changed", not "updated"', (tester) async {
      await app(tester);
      EasyLoading.instance.displayDuration = const Duration(seconds: 2);
      addTearDown(() => EasyLoading.instance.displayDuration = const Duration(milliseconds: 1));
      final DateTime t0 = DateTime(2026, 12, 1);
      await tester.runAsync(() => db.doc('com_items/m1').set({...post(owner: 'alice', status: 'waiting'), 'updatedAt': Timestamp.fromDate(t0)}));
      final ComItem m1 = ComItem.fromJson(post(owner: 'alice', status: 'waiting'), id: 'm1');

      /// Opens the edit page, answered with [status]; returns the result and
      /// the toast shown.
      Future<(Map<String, dynamic>?, String?)> edit(String status) async {
        answer = {'status': status, 'updatedAt': now.millisecondsSinceEpoch, 'validUntil': null};
        Map<String, dynamic>? result;
        await tester.runAsync(() async {
          result = await openComEdit(m1);
        });
        // The loader goes, then the toast shows (frames on the test's clock,
        // EasyLoading's own futures on the real one).
        String? toast;
        for (int i = 0; i < 40 && toast == null; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          for (final String t in [ComRules.cannotChangeKey, 'Your post is updated.', "Your post is sent back to Spideli's check."]) {
            if (find.text(t).evaluate().isNotEmpty) toast = t;
          }
        }
        await idle(tester);
        return (result, toast);
      }

      for (final String status in ['cancelled', 'in_progress', 'settled']) {
        expect(await edit(status), (null, ComRules.cannotChangeKey), reason: status);
      }
      // The customer's own change still says so.
      final (Map<String, dynamic>? sent, String? toast) = await edit('waiting');
      expect([sent, toast], [answer, "Your post is sent back to Spideli's check."]);
      expect(opened, hasLength(4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Withdraw: My Commodities on the website, closed once cancelled', (tester) async {
      await app(tester);
      await tester.runAsync(() async {
        await db.doc('com_items/m1').set(post(owner: 'alice', status: 'waiting'));
        await db.doc('com_items/m2').set(post(owner: 'alice', status: 'in_progress'));
      });
      answer = {'status': 'cancelled', 'updatedAt': null, 'validUntil': null};
      expect(await run(tester, () => openComWithdraw(ComItem.fromJson(post(owner: 'alice'), id: 'm1'), ask: false)), answer);
      final FinanceTopupScreen b = opened.single;
      expect([b.page.toString(), b.headers, b.barTitle], ['https://spideli.com/my-commodities?tab=posts&withdraw=m1', bearer, 'Withdraw my post']);
      expect([b.isFinal!({'status': 'waiting'}), b.isFinal!({'status': 'cancelled'})], [false, true]);
      opened.clear();
      expect(await run(tester, () => openComWithdraw(ComItem.fromJson(post(owner: 'alice'), id: 'm2'), ask: false)), isNull);
      expect(await run(tester, () => openComWithdraw(ComItem.fromJson(post(), id: 'm1'), ask: false)), isNull);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Pay: the buyer\'s deal through Spideli waiting for the payment, with the payment\'s words', (tester) async {
      await app(tester);
      Map<String, dynamic> deal(String buyer, String payment) => {'buyerId': buyer, 'sellerId': 'zed', 'status': 'awaiting_payment', 'payment': payment, 'amount': 10000, 'currency': 'XAF'};
      await tester.runAsync(() async {
        await db.doc('com_deals/d1').set(deal('alice', 'spideli'));
        await db.doc('com_deals/d2').set(deal('alice', 'outside'));
        await db.doc('com_deals/d3').set(deal('bob', 'spideli'));
      });
      answer = {'status': 'paid', 'amount': 10000, 'currency': 'XAF'};
      expect(await run(tester, () => openComPay(ComDeal.fromJson(deal('alice', 'spideli'), id: 'd1'))), answer);
      final FinanceTopupScreen b = opened.single;
      expect([b.page.toString(), b.headers, b.barTitle, b.leaveTitle, b.failedText], ['https://spideli.com/commodities/deal/d1/pay', bearer, 'Pay the deal', null, null]);
      expect([b.isFinal!(null), b.isFinal!({'status': 'awaiting_payment'}), b.isFinal!({'status': 'cancelled'})], [false, false, true]);
      await tester.runAsync(() async => expect(await b.status!.first, {'status': 'awaiting_payment', 'amount': 10000, 'currency': 'XAF'}));
      answer = {'status': 'awaiting_payment'};
      expect(await run(tester, () => openComPay(ComDeal.fromJson(deal('alice', 'spideli'), id: 'd1'))), isNull, reason: 'left before paying');
      opened.clear();
      expect(await run(tester, () => openComPay(ComDeal.fromJson(deal('alice', 'spideli'), id: 'd2'))), isNull, reason: 'paid outside Spideli');
      expect(await run(tester, () => openComPay(ComDeal.fromJson(deal('alice', 'spideli'), id: 'd3'))), isNull, reason: 'the server says another buyer');
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
