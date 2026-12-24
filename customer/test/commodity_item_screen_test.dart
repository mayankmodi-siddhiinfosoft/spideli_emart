import 'dart:io';
import 'dart:math' show min;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/commodities_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/commodities/commodities_documents_screen.dart';
import 'package:customer/screen_ui/commodities/commodity_item_screen.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/service/commodities_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// A Commodities post (APP-SPEC-CO-COMMODITIES 3.2; design
/// .qa/specs/COMMODITIES-DESIGN.md D1, D7, D8): the photos, the badges, the
/// code, the summary and the details; I'm interested (the website's page,
/// with the customer's token) and the privacy line; "You are interested"
/// with the proposal and its status; the poster's status, refusal reason
/// and Edit my post / Extend / Withdraw; the documents' state; a guest; a
/// post that is not available; a push without the section; English,
/// French, Arabic right to left, dark, 320 dp at 1.3x text. Never the
/// poster.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 22, 10);
  final SectionModel section = SectionModel(id: 'sec', name: 'Spideli Commodities', serviceTypeFlag: commoditiesFlag, regionIds: ['yde']);
  UserModel? userBefore;
  final List<FinanceTopupScreen> opened = [];
  const Map<String, String> bearer = {'Authorization': 'Bearer tok'};

  Map<String, dynamic> post({
    String centre = 'available',
    String kind = 'product',
    String status = 'open',
    String owner = 'bob',
    DateTime? validUntil,
    num? price = 10000,
    String refusedReason = '',
    int interested = 1,
    List<String> photos = const [''],
  }) =>
      {
        'code': 'CMD-000001',
        'section': centre,
        'kind': kind,
        'title': kind == 'service' ? 'Truck transport' : 'Yellow maize',
        if (kind == 'product') ...{'productId': 'maize', 'productName': 'Maize', 'quantity': 2, 'unit': 'tonnes', 'quality': 'Grade A, dry'},
        if (kind == 'service') 'lookingFor': 'Trucks from Yaounde to Douala',
        'description': 'Harvested in November.',
        'price': ?price,
        'photos': photos,
        'regionId': 'yde',
        'currency': 'XAF',
        'city': 'Mfoundi',
        'ownerId': owner,
        'sectionId': 'sec',
        'status': status,
        'interestCount': interested,
        if (refusedReason.isNotEmpty) 'refusedReason': refusedReason,
        'publishedAt': Timestamp.fromDate(DateTime(2026, 12, 20)),
        'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 20)),
        'validUntil': Timestamp.fromDate(validUntil ?? DateTime(2026, 12, 30, 23, 59, 59)),
      };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    ComService.uidSource = () => 'alice';
    ComService.now = () => now;
    ComService.pickedRegionSource = () => null;
    NetworkMonitor.probe = () async => true;
    NetworkMonitor.offline.value = false;
    TransactionGuard.reset();
    EasyLoading.instance
      ..animationDuration = Duration.zero
      ..displayDuration = const Duration(milliseconds: 1);
    userBefore = Constant.userModel;
    Constant.userModel = UserModel(id: 'alice', firstName: 'Alice');
    Constant.sectionConstantModel = null;
    opened.clear();
    websiteIdToken = () async => 'tok';
    openWebsitePage = (browser) async {
      opened.add(browser);
      return null;
    };
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
    await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
    await db.doc('sections/sec').set({'name': 'Spideli Commodities', 'serviceTypeFlag': commoditiesFlag, 'isActive': true, 'regionIds': ['yde']});
    await db.doc('users/alice').set({'firstName': 'Alice', 'regionIds': ['yde'], 'commoditiesDocumentVerify': true});
    // The poster: never shown (C7).
    await db.doc('users/bob').set({'firstName': 'Bobby', 'lastName': 'Poster', 'phoneNumber': '699112233', 'countryCode': '+237', 'email': 'bobby@poster.test'});
    await db.doc('com_items/a1').set(post());
  });

  tearDown(() {
    Constant.userModel = userBefore;
    websiteIdToken = () async => null;
    openWebsitePage = (browser) async => await Get.to<Map<String, dynamic>?>(() => browser);
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// EasyLoading is one for the whole file: its loader and toasts run out
  /// before the next step (a loader left would cover the next dialog).
  Future<void> idle(WidgetTester tester) async {
    bool over = false;
    EasyLoading.dismiss(animation: false).whenComplete(() => over = true);
    for (int i = 0; i < 100 && !(over && !EasyLoading.isShow); i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(over && !EasyLoading.isShow, isTrue, reason: 'no loader or toast left');
  }

  Future<void> open(
    WidgetTester tester, {
    String itemId = 'a1',
    ComItem? initial,
    SectionModel? withSection,
    bool noSection = false,
    Locale locale = const Locale('en', 'US'),
    bool dark = false,
    Size size = const Size(390, 1800),
    double textScale = 1,
    bool settle = true,
  }) async {
    await tester.runAsync(() => RegionService.ensureLoaded(force: true));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
    // A second open in a test starts on its own page: the app before it
    // (and GetX's navigator, under a global key) goes first.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      GetMaterialApp(
        theme: DsTheme.light(),
        darkTheme: DsTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        translationsKeys: const {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
        locale: locale,
        fallbackLocale: const Locale('en', 'US'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: EasyLoading.init()(context, child),
        ),
        home: CommodityItemScreen(itemId: itemId, initial: initial, section: noSection ? null : (withSection ?? section)),
      ),
    );
    if (settle) await frames(tester);
  }

  Finder key(String k) => find.byKey(Key(k), skipOffstage: false);

  Finder textWith(String part) => find.textContaining(part, skipOffstage: false);

  /// The words of the Text keyed [k].
  String keyed(WidgetTester tester, String k) => tester.widget<Text>(key(k)).data ?? '';

  void neverThePoster() {
    for (final String part in ['Bobby', 'Poster', '699112233', 'bobby@poster.test', 'bob']) {
      expect(textWith(part), findsNothing, reason: 'the poster is never shown (C7): $part');
    }
  }

  Future<void> tapKey(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await frames(tester, 2);
    await tester.tap(find.byKey(Key(k)));
    await frames(tester);
  }

  String trouble(WidgetTester tester) {
    final Object? e = tester.takeException();
    if (e == null) return '';
    final List<Element> overflowing = [
      for (final Element el in find.byWidgetPredicate((w) => w is Flex, skipOffstage: false).evaluate())
        if (el.renderObject!.toStringShort().contains('OVERFLOWING')) el,
    ];
    return [e, for (final Element el in overflowing) el.debugGetCreatorChain(10)].join('\n');
  }

  Future<void> paintAll(WidgetTester tester) async {
    final ScrollPosition p = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    for (int i = 0; i < 60 && p.pixels < p.maxScrollExtent; i++) {
      p.jumpTo(min(p.pixels + 300, p.maxScrollExtent));
      await tester.pump(const Duration(milliseconds: 100));
      expect(trouble(tester), isEmpty, reason: 'at ${p.pixels}');
    }
    p.jumpTo(0);
    await frames(tester, 2);
    expect(trouble(tester), isEmpty);
  }

  testWidgets('another customer\'s published post: the summary and the details, I\'m interested with the privacy line; never the poster', (tester) async {
    await open(tester);
    expect(find.byType(DsSkeletonDetail), findsNothing);
    expect(key('com_photos'), findsNothing, reason: 'an empty photo link is no photo');
    expect(find.text('Available'), findsOneWidget);
    expect(find.text('Product'), findsWidgets);
    expect(textWith('CMD'), findsWidgets, reason: 'the code, in the title and the head');
    expect(keyed(tester, 'com_item_head'), allOf(contains('CMD'), contains('Maize')));
    expect(keyed(tester, 'com_item_title'), contains('Yellow maize'));
    final Finder summary = key('com_summary');
    expect(find.descendant(of: summary, matching: textWith('2 tonnes')), findsOneWidget);
    expect(find.descendant(of: summary, matching: textWith('Mfoundi')), findsOneWidget);
    expect(find.descendant(of: summary, matching: textWith('Yaounde')), findsOneWidget);
    expect(find.descendant(of: summary, matching: textWith('Valid until 30 Dec 2026')), findsOneWidget);
    expect(find.descendant(of: summary, matching: find.text('1 person interested')), findsOneWidget);
    expect(keyed(tester, 'com_item_price'), allOf(contains('10'), contains('000'), contains('tonnes')));
    final Finder details = key('com_details');
    expect(find.descendant(of: details, matching: textWith('Grade A, dry')), findsOneWidget);
    expect(find.descendant(of: details, matching: textWith('Harvested in November.')), findsOneWidget);
    expect(find.descendant(of: details, matching: find.text('What is offered')), findsNothing, reason: 'a product');
    // Another customer's post: no status, no actions of the poster.
    expect(key('com_owner_box'), findsNothing);
    expect(key('com_edit'), findsNothing);
    // I'm interested at the bottom, with what Spideli does with the details.
    expect(find.descendant(of: find.byType(DsStickyBar), matching: key('com_interest')), findsOneWidget);
    expect(find.descendant(of: find.byType(DsStickyBar), matching: find.text('Only Spideli sees your price and your details. Spideli contacts you to make the deal.')), findsOneWidget);
    expect(key('com_docs_box'), findsNothing);
    neverThePoster();

    await tester.tap(key('com_interest'));
    await frames(tester);
    await idle(tester);
    final FinanceTopupScreen b = opened.single;
    expect(b.page, Uri.parse('https://spideli.com/commodities/item/a1'));
    expect(b.headers, bearer);
    expect(b.barTitle, "I'm interested");
    expect(tester.takeException(), isNull);
  });

  testWidgets('once sent: "You are interested" with the proposal and its status, live; no second I\'m interested', (tester) async {
    await open(tester);
    expect(key('com_interest'), findsOneWidget);
    // The website records the interest: the page follows it.
    await tester.runAsync(() => db.doc('com_interests/cmn_1').set({
          'itemId': 'a1',
          'itemCode': 'CMD-000001',
          'userId': 'alice',
          'price': 9500,
          'quantity': 2,
          'message': 'I collect in Mfoundi.',
          'status': 'new',
          'regionId': 'yde',
          'currency': 'XAF',
        }));
    // Somebody else's interest: never read nor shown (C6).
    await tester.runAsync(() => db.doc('com_interests/cmn_2').set({'itemId': 'a1', 'userId': 'carol', 'price': 11111, 'status': 'new'}));
    await frames(tester);
    final Finder card = key('com_you_are_interested');
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('You are interested')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Your proposal')), findsOneWidget);
    expect(keyed(tester, 'com_interest_price'), allOf(contains('9'), contains('500'), contains('tonnes')));
    expect(find.descendant(of: card, matching: textWith('2 tonnes')), findsOneWidget);
    expect(find.descendant(of: card, matching: textWith('I collect in Mfoundi.')), findsOneWidget);
    expect(find.descendant(of: key('com_interest_status'), matching: find.text('Sent to Spideli')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Only Spideli sees your price and your details. Spideli contacts you to make the deal.')), findsOneWidget);
    expect(key('com_interest'), findsNothing);
    expect(find.byType(DsStickyBar), findsNothing);
    expect(textWith('11'), findsNothing, reason: 'another customer\'s price');

    await tester.runAsync(() => db.doc('com_interests/cmn_1').update({'status': 'chosen'}));
    await frames(tester);
    expect(find.descendant(of: key('com_interest_status'), matching: find.text('Chosen')), findsOneWidget);
    neverThePoster();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a need for a service: what is looked for and the description; no price line without a target price', (tester) async {
    await db.doc('com_items/s1').set(post(centre: 'needs', kind: 'service', price: null, interested: 0));
    await open(tester, itemId: 's1');
    expect(find.text('Need'), findsOneWidget);
    expect(find.text('Service'), findsOneWidget);
    expect(key('com_item_price'), findsNothing);
    expect(find.descendant(of: key('com_summary'), matching: find.text('Nobody interested yet')), findsOneWidget);
    final Finder details = key('com_details');
    expect(find.descendant(of: details, matching: find.text('What is looked for')), findsOneWidget);
    expect(find.descendant(of: details, matching: textWith('Trucks from Yaounde to Douala')), findsOneWidget);
    expect(find.descendant(of: details, matching: textWith('Harvested in November.')), findsOneWidget);
    expect(key('com_interest'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('documents not approved: no I\'m interested; the box says where they stand, with Verify my account', (tester) async {
    await db.doc('documents/trade_reg').set({'title': 'Trade register', 'type': 'commodities', 'enable': true, 'frontSide': true, 'backSide': false});
    await db.doc('users/alice').set({'firstName': 'Alice', 'regionIds': ['yde']});
    await open(tester);
    Future<void> expectBox(String text, String action) async {
      expect(key('com_interest'), findsNothing);
      expect(find.byType(DsStickyBar), findsNothing);
      final Finder box = key('com_docs_box');
      expect(find.descendant(of: box, matching: find.text(text)), findsOneWidget);
      expect(find.descendant(of: box, matching: find.text(action)), findsOneWidget);
    }

    await expectBox('Your documents are needed to show your interest.', 'Verify my account');
    await tester.runAsync(() async {
      await db.doc('documents_verify/alice').set({
        'documents': [
          {'documentId': 'trade_reg', 'frontImage': 'https://storage.test/f.jpg', 'status': 'uploaded'},
        ],
      });
      await db.doc('users/alice').update({'commoditiesDocumentVerify': false});
    });
    await frames(tester);
    await expectBox('Spideli is checking your documents.', 'Account verification');
    await tester.runAsync(() => db.doc('documents_verify/alice').set({
          'documents': [
            {'documentId': 'trade_reg', 'frontImage': 'https://storage.test/f.jpg', 'status': 'rejected'},
          ],
        }));
    await frames(tester);
    await expectBox('A document was refused. Please send it again.', 'Verify my account');
    await tester.tap(find.text('Verify my account'));
    await frames(tester);
    expect(find.byType(CommoditiesDocumentsScreen), findsOneWidget);
    Get.back();
    await frames(tester);
    await tester.runAsync(() => db.doc('users/alice').update({'commoditiesDocumentVerify': true}));
    await frames(tester);
    expect(key('com_docs_box'), findsNothing);
    expect(key('com_interest'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the poster\'s published post: its status and Edit my post, Extend, Withdraw, each on its website page with the token', (tester) async {
    await db.doc('com_items/m1').set(post(owner: 'alice'));
    await open(tester, itemId: 'm1');
    final Finder box = key('com_owner_box');
    expect(find.descendant(of: box, matching: find.text('This is your post.')), findsOneWidget);
    expect(find.descendant(of: key('com_item_status'), matching: find.text('Published')), findsOneWidget);
    expect([key('com_edit'), key('com_extend'), key('com_withdraw')], everyElement(findsOneWidget));
    expect(key('com_interest'), findsNothing, reason: 'not on one\'s own post');
    expect(find.byType(DsStickyBar), findsNothing);

    await tapKey(tester, 'com_edit');
    await idle(tester);
    expect([opened.last.page, opened.last.headers, opened.last.barTitle], [Uri.parse('https://spideli.com/commodities/post/m1/edit'), bearer, 'Edit my post']);

    await tapKey(tester, 'com_extend');
    await idle(tester);
    expect([opened.last.page, opened.last.headers, opened.last.barTitle], [Uri.parse('https://spideli.com/commodities/post/m1/edit?extend=1'), bearer, 'Extend my post']);

    // Withdraw asks first.
    await tapKey(tester, 'com_withdraw');
    expect(find.text('Withdraw this post?'), findsOneWidget);
    expect(opened, hasLength(2));
    await tester.tap(find.widgetWithText(DsButton, 'Withdraw').last);
    await frames(tester);
    await idle(tester);
    expect(opened, hasLength(3));
    expect([opened.last.page, opened.last.headers, opened.last.barTitle], [Uri.parse('https://spideli.com/my-commodities?tab=posts&withdraw=m1'), bearer, 'Withdraw my post']);

    // Withdrawn on the website: the page follows, no action left.
    await tester.runAsync(() => db.doc('com_items/m1').update({'status': 'cancelled'}));
    await frames(tester);
    expect(find.descendant(of: key('com_item_status'), matching: find.text('Cancelled')), findsOneWidget);
    expect([key('com_edit'), key('com_extend'), key('com_withdraw')], everyElement(findsNothing));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the poster\'s post in each status: the actions it allows, the refusal reason, the check line', (tester) async {
    final Map<String, (Map<String, dynamic>, String, List<String>)> cases = {
      'waiting': (post(owner: 'alice', status: 'waiting'), 'Being checked', ['com_edit', 'com_withdraw']),
      'refused': (post(owner: 'alice', status: 'refused', refusedReason: 'The photo is blurred.'), 'Not published', ['com_edit']),
      'expired': (post(owner: 'alice', validUntil: DateTime(2026, 12, 21)), 'Expired', ['com_edit', 'com_extend']),
      'in_progress': (post(owner: 'alice', status: 'in_progress'), 'In progress', []),
      'settled': (post(owner: 'alice', status: 'settled'), 'Done', []),
    };
    for (final MapEntry<String, (Map<String, dynamic>, String, List<String>)> c in cases.entries) {
      await tester.runAsync(() => db.doc('com_items/m_${c.key}').set(c.value.$1));
      await open(tester, itemId: 'm_${c.key}');
      expect(find.descendant(of: key('com_item_status'), matching: find.text(c.value.$2)), findsOneWidget, reason: c.key);
      for (final String action in ['com_edit', 'com_extend', 'com_withdraw']) {
        expect(key(action), c.value.$3.contains(action) ? findsOneWidget : findsNothing, reason: '${c.key}: $action');
      }
      expect(key('com_interest'), findsNothing);
      if (c.key == 'refused') {
        expect(find.descendant(of: key('com_refused_reason'), matching: textWith('Reason: ')), findsOneWidget);
        expect(find.descendant(of: key('com_refused_reason'), matching: textWith('The photo is blurred.')), findsOneWidget);
      }
      if (c.key == 'waiting') expect(find.text('Spideli publishes each post once it has checked it.'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: c.key);
    }
  });

  testWidgets('"This post is not available.": missing, another customer\'s post being checked or past its date, or gone while open', (tester) async {
    await db.doc('com_items/w').set(post(status: 'waiting'));
    await db.doc('com_items/e').set(post(validUntil: DateTime(2026, 12, 21)));
    for (final String id in ['zzz', 'w', 'e', 'com_items/a1']) {
      await open(tester, itemId: id);
      expect(key('com_item_not_available'), findsOneWidget, reason: id);
      expect(find.text('This post is not available.'), findsOneWidget, reason: id);
      expect(key('com_interest'), findsNothing, reason: id);
    }
    // Opened from a list, then taken off by Spideli.
    await open(tester, initial: ComItem.fromJson(post(), id: 'a1'));
    expect(key('com_summary'), findsOneWidget);
    await tester.runAsync(() => db.doc('com_items/a1').delete());
    await frames(tester);
    expect(key('com_item_not_available'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opened from a list: the post at once from the list, before the read', (tester) async {
    await open(tester, initial: ComItem.fromJson({...post(), 'title': 'From the list'}, id: 'a1'), settle: false);
    expect(find.byType(DsSkeletonDetail), findsNothing);
    expect(textWith('From the list'), findsOneWidget);
    await frames(tester);
    expect(textWith('Yellow maize'), findsOneWidget, reason: 'then the server\'s');
    // Without a list: the skeleton first.
    await open(tester, settle: false);
    expect(find.byType(DsSkeletonDetail), findsOneWidget);
    await frames(tester);
    expect(find.byType(DsSkeletonDetail), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('from a push, without the section: the section is found and named, never made the app\'s', (tester) async {
    await open(tester, noSection: true);
    expect(find.text('Spideli Commodities'), findsOneWidget);
    expect(Constant.sectionConstantModel, isNull);
    expect(key('com_interest'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a guest: the Log in line, no I\'m interested, nothing read', (tester) async {
    ComService.uidSource = () => '';
    Constant.userModel = null;
    await open(tester);
    expect(key('com_item_guest'), findsOneWidget);
    expect(find.text('Log in to show your interest.'), findsOneWidget);
    expect(find.text('Log In'), findsOneWidget);
    expect(key('com_interest'), findsNothing);
    expect(key('com_summary'), findsNothing);
    // Opened with the post (from a list): the post, then the line.
    await open(tester, initial: ComItem.fromJson(post(), id: 'a1'));
    expect(key('com_summary'), findsOneWidget);
    expect(key('com_item_guest'), findsOneWidget);
    expect(key('com_interest'), findsNothing);
    neverThePoster();
    expect(tester.takeException(), isNull);
  });

  testWidgets('French: the words of the post, the button and the privacy line', (tester) async {
    await open(tester, locale: const Locale('fr', 'FR'));
    expect(find.text('Offre'), findsOneWidget);
    expect(find.text(frFR["I'm interested"]!), findsOneWidget);
    expect(frFR["I'm interested"], 'Ça m\'intéresse');
    expect(find.text(frFR['Only Spideli sees your price and your details. Spideli contacts you to make the deal.']!), findsOneWidget);
    expect(find.text(frFR['1 person interested']!), findsOneWidget);
    expect(textWith('Valable jusqu'), findsOneWidget);
    neverThePoster();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic reads right to left: the badges and the facts start on the right', (tester) async {
    await open(tester, locale: const Locale('ar', 'AR'));
    final Finder available = find.text(arAR['com_badge_available']!);
    expect(available, findsOneWidget);
    expect(tester.getCenter(available).dx, greaterThan(195));
    expect(find.text(arAR["I'm interested"]!), findsOneWidget);
    final Finder interested = find.text(arAR['1 person interested']!);
    expect(interested, findsOneWidget);
    expect(tester.getRect(interested).right, greaterThan(300), reason: 'right aligned');
    // The place: each part isolated, joined with the Arabic comma (a Latin
    // one read "Douala (QA) ,Douala", 23 Dec 2026).
    expect(find.text('\u2068Mfoundi\u2069، \u2068Yaounde\u2069', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('Mfoundi\u2069, ', skipOffstage: false), findsNothing);
    neverThePoster();
    expect(tester.takeException(), isNull);
  });

  // 320 dp at 1.3x text with the test font (letters 1em wide).
  for (final (String name, Locale locale, bool dark) in [
    ('English', const Locale('en', 'US'), false),
    ('French', const Locale('fr', 'FR'), false),
    ('French, dark', const Locale('fr', 'FR'), true),
    ('Arabic', const Locale('ar', 'AR'), false),
    ('Arabic, dark', const Locale('ar', 'AR'), true),
  ]) {
    testWidgets('320 dp at 1.3x text, $name: another\'s post, an interest, the poster\'s view fit', (tester) async {
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      expect(trouble(tester), isEmpty);
      expect(key('com_interest'), findsOneWidget);
      await paintAll(tester);
      await tester.runAsync(() => db.doc('com_interests/cmn_1').set({'itemId': 'a1', 'userId': 'alice', 'price': 9500, 'quantity': 2, 'message': 'I collect it.', 'status': 'chosen'}));
      await frames(tester);
      expect(key('com_you_are_interested'), findsOneWidget);
      await paintAll(tester);
      await tester.runAsync(() => db.doc('com_items/m1').set(post(owner: 'alice', status: 'refused', refusedReason: 'The photo is blurred.')));
      await tester.runAsync(() => db.doc('com_items/m2').set(post(owner: 'alice')));
      for (final String id in ['m1', 'm2']) {
        await open(tester, itemId: id, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
        expect(trouble(tester), isEmpty);
        expect(key('com_owner_box'), findsOneWidget);
        await paintAll(tester);
      }
    });
  }

  // Then with the app's font and its real letter widths. Last in the file.
  for (final (String name, Locale locale, bool dark) in [
    ('French, dark', const Locale('fr', 'FR'), true),
    ('Arabic', const Locale('ar', 'AR'), false),
  ]) {
    testWidgets('320 dp at 1.3x text with the app\'s font, $name: nothing overflows', (tester) async {
      await tester.runAsync(() async {
        final FontLoader font = FontLoader(AppThemeData.fontFamily);
        for (final String weight in ['regular', 'medium', 'semi_bold', 'bold']) {
          font.addFont(Future.value(ByteData.sublistView(File('assets/fonts/essential_sans_$weight.otf').readAsBytesSync())));
        }
        await font.load();
      });
      await db.doc('com_items/m2').set(post(owner: 'alice'));
      for (final String id in ['a1', 'm2']) {
        await open(tester, itemId: id, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
        expect(trouble(tester), isEmpty);
        // No word is cut (the seeded data is short).
        final List<String> cut = [
          for (final Element e in find.byType(RichText).evaluate())
            if ((e.renderObject! as RenderParagraph).didExceedMaxLines) (e.widget as RichText).text.toPlainText(),
        ];
        expect(cut, isEmpty, reason: '$name, $id');
        await paintAll(tester);
      }
    });
  }
}
