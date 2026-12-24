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
import 'package:customer/screen_ui/commodities/commodities_home_screen.dart';
import 'package:customer/screen_ui/commodities/commodities_widgets.dart';
import 'package:customer/screen_ui/commodities/commodity_item_screen.dart';
import 'package:customer/screen_ui/commodities/my_commodities_screen.dart';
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

/// The Commodities home (APP-SPEC-CO-COMMODITIES 3.1; design
/// .qa/specs/COMMODITIES-DESIGN.md D2-D6): the Available / Needs tabs with
/// their counts, the kind, product and words filters, the published posts of
/// the customer's region newest first a page at a time, the Post box (Post,
/// My Commodities, the documents' state, no region), a guest, the loading
/// skeleton and pull to refresh; English, French, Arabic right to left, dark,
/// 320 dp at 1.3x text. Never the poster.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 22, 10);
  final SectionModel section = SectionModel(id: 'sec', name: 'Spideli Commodities', serviceTypeFlag: commoditiesFlag, regionIds: ['yde', 'dla']);
  UserModel? userBefore;
  final List<FinanceTopupScreen> opened = [];

  Map<String, dynamic> post({
    String centre = 'available',
    String kind = 'product',
    String title = 'Yellow maize',
    String code = 'CMD-000001',
    String productId = 'maize',
    String productName = 'Maize',
    String region = 'yde',
    String status = 'open',
    String owner = 'bob',
    String sectionId = 'sec',
    DateTime? published,
    DateTime? validUntil,
    num? price = 10000,
    bool onRequest = false,
    int interested = 0,
    String city = 'Mfoundi',
  }) =>
      {
        'code': code,
        'section': centre,
        'kind': kind,
        'title': title,
        if (kind == 'product') ...{'productId': productId, 'productName': productName, 'quantity': 2, 'unit': 'tonnes'},
        if (kind == 'service') 'lookingFor': 'Trucks from Yaounde to Douala',
        'price': ?price,
        'priceOnRequest': onRequest,
        // An empty photo link: the placeholder, never a network image.
        'photos': [''],
        'regionId': region,
        'currency': 'XAF',
        'city': city,
        'ownerId': owner,
        'sectionId': sectionId,
        'status': status,
        'interestCount': interested,
        'publishedAt': Timestamp.fromDate(published ?? DateTime(2026, 12, 1)),
        if (validUntil != null) 'validUntil': Timestamp.fromDate(validUntil),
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
    await db.doc('regions/dla').set({'id': 'dla', 'name': 'Douala', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
    await db.doc('sections/sec').set({'name': 'Spideli Commodities', 'serviceTypeFlag': commoditiesFlag, 'isActive': true, 'regionIds': ['yde', 'dla']});
    await db.doc('users/alice').set({'firstName': 'Alice', 'regionIds': ['yde'], 'commoditiesDocumentVerify': true});
    // The poster: never shown (C7).
    await db.doc('users/bob').set({'firstName': 'Bobby', 'lastName': 'Poster', 'phoneNumber': '699112233', 'countryCode': '+237', 'email': 'bobby@poster.test'});
    await db.doc('com_categories/grains').set({'name': 'Grains', 'order': 1, 'active': true});
    await db.doc('com_categories/oils').set({'name': 'Oils', 'order': 2, 'active': true});
    await db.doc('com_categories/off').set({'name': 'Switched off', 'order': 3, 'active': false});
    await db.doc('com_products/maize').set({'name': 'Maize', 'categoryId': 'grains', 'units': ['tonnes'], 'active': true});
    await db.doc('com_products/rice').set({'name': 'Rice', 'categoryId': 'grains', 'units': ['bags'], 'active': true});
    await db.doc('com_products/palm').set({'name': 'Palm oil', 'categoryId': 'oils', 'units': ['litres'], 'active': true});
    await db.doc('com_products/gone').set({'name': 'Hidden', 'categoryId': 'off', 'units': ['kg'], 'active': true});
    await db.doc('com_items/a1').set(post(published: DateTime(2026, 12, 20), interested: 1));
    await db.doc('com_items/a2').set(post(kind: 'service', title: 'Truck transport', code: 'CMD-000002', price: null, onRequest: true, published: DateTime(2026, 12, 19), city: 'Nsam'));
    await db.doc('com_items/n1').set(post(centre: 'needs', title: 'Palm oil wanted', code: 'CMD-000003', productId: 'palm', productName: 'Palm oil', price: 900, interested: 3));
    // Not on the home: another region, being checked, past its date, another section.
    await db.doc('com_items/x_dla').set(post(region: 'dla', title: 'Douala cocoa', code: 'CMD-000004', city: 'Akwa'));
    await db.doc('com_items/x_wait').set(post(status: 'waiting', owner: 'alice', title: 'Waiting beans', code: 'CMD-000005'));
    await db.doc('com_items/x_exp').set(post(validUntil: DateTime(2026, 12, 21), title: 'Old sorghum', code: 'CMD-000006'));
    await db.doc('com_items/x_other').set(post(sectionId: 'other', title: 'Other section', code: 'CMD-000007'));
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
  /// before the next step (design pitfall: a loader left would cover it).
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
        home: CommoditiesHomeScreen(section: section),
      ),
    );
    if (settle) await frames(tester);
  }

  Finder card(String id) => find.byKey(Key('com_item_$id'), skipOffstage: false);

  List<int?> counts(WidgetTester tester) => [for (final DsSegment s in tester.widget<DsSegmentedTabs>(find.byKey(const Key('com_tabs'), skipOffstage: false)).segments) s.count];

  /// Whether some text on screen contains [part] (codes and names are
  /// wrapped in direction marks).
  Finder textWith(String part) => find.textContaining(part, skipOffstage: false);

  void neverThePoster() {
    for (final String part in ['Bobby', 'Poster', '699112233', 'bobby@poster.test', 'bob']) {
      expect(textWith(part), findsNothing, reason: 'the poster is never shown (C7): $part');
    }
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key), skipOffstage: false));
    await frames(tester, 2);
    await tester.tap(find.byKey(Key(key)));
    await frames(tester);
  }

  Future<void> tapNeeds(WidgetTester tester) async {
    final Finder needs = find.descendant(of: find.byKey(const Key('com_tabs')), matching: find.text('com_tab_needs'.tr));
    await tester.ensureVisible(needs);
    await frames(tester, 2);
    await tester.tap(needs);
    await frames(tester);
  }

  // What went wrong on screen since the last look: '' if nothing, else the
  // error and the Rows and Columns that overflow, with what made them.
  String trouble(WidgetTester tester) {
    final Object? e = tester.takeException();
    if (e == null) return '';
    final List<Element> overflowing = [
      for (final Element el in find.byWidgetPredicate((w) => w is Flex, skipOffstage: false).evaluate())
        if (el.renderObject!.toStringShort().contains('OVERFLOWING')) el,
    ];
    return [e, for (final Element el in overflowing) el.debugGetCreatorChain(10)].join('\n');
  }

  // Down the page a part at a time, so every part is painted, then back up.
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

  testWidgets('Available: the published posts of the customer\'s region, newest first, with their facts; Needs with its count; never the poster', (tester) async {
    await open(tester);
    expect(counts(tester), [2, 1]);
    expect(card('a1'), findsOneWidget);
    expect(card('a2'), findsOneWidget);
    for (final String id in ['n1', 'x_dla', 'x_wait', 'x_exp', 'x_other']) {
      expect(card(id), findsNothing, reason: id);
    }
    expect(tester.getRect(card('a1')).top, lessThan(tester.getRect(card('a2')).top), reason: 'newest published first');
    expect(textWith('Posts in'), findsOneWidget);
    expect(textWith('Yaounde'), findsWidgets);
    // The card: badges, code and product, title, quantity and city, count, price.
    final Finder a1 = card('a1');
    expect(find.descendant(of: a1, matching: find.text('Available')), findsOneWidget);
    expect(find.descendant(of: a1, matching: find.text('Product')), findsOneWidget);
    expect(find.descendant(of: a1, matching: find.textContaining('CMD')), findsOneWidget);
    expect(find.descendant(of: a1, matching: find.textContaining('Maize')), findsOneWidget);
    expect(find.descendant(of: a1, matching: find.textContaining('Yellow maize')), findsOneWidget);
    expect(find.descendant(of: a1, matching: find.textContaining('2 tonnes')), findsOneWidget);
    expect(find.descendant(of: a1, matching: find.textContaining('Mfoundi')), findsOneWidget);
    expect(find.descendant(of: a1, matching: find.text('1 person interested')), findsOneWidget);
    expect(find.descendant(of: a1, matching: find.textContaining('10')), findsWidgets);
    expect(find.descendant(of: card('a2'), matching: find.text('Service')), findsOneWidget);
    expect(find.descendant(of: card('a2'), matching: find.text('Price on request')), findsOneWidget);
    expect(find.descendant(of: card('a2'), matching: find.text('Nobody interested yet')), findsOneWidget);
    // The Post box of a customer whose documents are approved.
    expect(find.byKey(const Key('com_post_box')), findsOneWidget);
    expect(tester.widget<DsButton>(find.byKey(const Key('com_post'))).onPressed, isNotNull);
    expect(find.byKey(const Key('com_docs_box')), findsNothing);
    neverThePoster();

    await tapNeeds(tester);
    expect(card('n1'), findsOneWidget);
    expect(card('a1'), findsNothing);
    expect(find.descendant(of: card('n1'), matching: find.text('Need')), findsOneWidget);
    expect(find.descendant(of: card('n1'), matching: find.textContaining('Target price')), findsOneWidget);
    expect(find.descendant(of: card('n1'), matching: find.text('3 people interested')), findsOneWidget);
    neverThePoster();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the filters: kind, product grouped by category and searchable, words; the tab counts follow them; Clear the filters', (tester) async {
    await open(tester);
    // Kind: a service.
    await tapKey(tester, 'com_kind_service');
    expect(counts(tester), [1, 0]);
    expect(card('a2'), findsOneWidget);
    expect(card('a1'), findsNothing);
    expect(find.byKey(const Key('com_product')), findsNothing, reason: 'a service has no product');
    expect(find.byKey(const Key('com_clear')), findsOneWidget);
    await tapKey(tester, 'com_kind_all');
    expect(counts(tester), [2, 1]);
    expect(find.byKey(const Key('com_clear')), findsNothing);

    // The product sheet: grouped by category in their order, searchable.
    await tapKey(tester, 'com_product');
    expect(find.text('Choose a product'), findsOneWidget);
    expect(find.byKey(const Key('com_product_any')), findsOneWidget);
    expect(find.text('Grains'), findsOneWidget);
    expect(find.text('Oils'), findsOneWidget);
    expect(find.text('Switched off'), findsNothing);
    expect(find.byKey(const Key('com_product_gone')), findsNothing, reason: 'its category is switched off');
    expect(tester.getRect(find.text('Grains')).top, lessThan(tester.getRect(find.text('Oils')).top));
    expect(tester.getRect(find.byKey(const Key('com_product_maize'))).top, lessThan(tester.getRect(find.byKey(const Key('com_product_rice'))).top));
    expect(tester.getRect(find.byKey(const Key('com_product_rice'))).top, lessThan(tester.getRect(find.text('Oils')).top));
    await tester.enterText(find.descendant(of: find.byKey(const Key('com_product_search')), matching: find.byType(TextField)), 'pal');
    await frames(tester, 3);
    expect(find.byKey(const Key('com_product_maize')), findsNothing);
    expect(find.text('Grains'), findsNothing);
    await tester.tap(find.byKey(const Key('com_product_palm')));
    await frames(tester);
    expect(find.text('Choose a product'), findsNothing);
    expect(counts(tester), [0, 1]);
    expect(find.text('No post matches your search'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('com_product')), matching: find.textContaining('Palm oil')), findsOneWidget);
    await tapNeeds(tester);
    expect(card('n1'), findsOneWidget);
    expect(tester.widget<CommoditiesHomeScreen>(find.byType(CommoditiesHomeScreen)).section.id, 'sec');
    expect(tester.state<CommoditiesHomeScreenState>(find.byType(CommoditiesHomeScreen)).filters.productId, 'palm');

    // Words: the code (any case), the city.
    await tapKey(tester, 'com_clear');
    expect(counts(tester), [2, 1]);
    await tester.enterText(find.descendant(of: find.byKey(const Key('com_words')), matching: find.byType(TextField)), 'cmd-000002');
    await frames(tester);
    expect(counts(tester), [1, 0]);
    await tester.enterText(find.descendant(of: find.byKey(const Key('com_words')), matching: find.byType(TextField)), 'mfoundi');
    await frames(tester);
    expect(counts(tester), [1, 1]);
    await tester.enterText(find.descendant(of: find.byKey(const Key('com_words')), matching: find.byType(TextField)), 'nothing like it');
    await frames(tester);
    expect(counts(tester), [0, 0]);
    final Finder empty = find.byKey(const Key('com_empty'));
    expect(find.descendant(of: empty, matching: find.text('No post matches your search')), findsOneWidget);
    await tester.tap(find.descendant(of: empty, matching: find.text('Clear the filters')));
    await frames(tester);
    expect(counts(tester), [2, 1]);
    expect(card('n1'), findsOneWidget, reason: 'the filters cleared, the tab kept');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Post opens the website\'s post page of this section with the customer\'s token; My Commodities and a card open their screens', (tester) async {
    await open(tester);
    await tapKey(tester, 'com_post');
    await idle(tester);
    final FinanceTopupScreen b = opened.single;
    expect(b.page, Uri.parse('https://spideli.com/commodities/post?sectionId=sec'));
    expect(b.headers, {'Authorization': 'Bearer tok'});
    expect(b.barTitle, 'Post an offer or a need');
    expect(find.byType(MyCommoditiesScreen), findsNothing, reason: 'left before posting: nothing else');

    await tapKey(tester, 'com_mine');
    expect(find.byType(MyCommoditiesScreen), findsOneWidget);
    expect(tester.widget<MyCommoditiesScreen>(find.byType(MyCommoditiesScreen)).section?.id, 'sec');
    Get.back();
    await frames(tester);

    await tester.tap(card('a1'));
    await frames(tester);
    final CommodityItemScreen item = tester.widget<CommodityItemScreen>(find.byType(CommodityItemScreen));
    expect([item.itemId, item.initial?.code, item.section?.id], ['a1', 'CMD-000001', 'sec']);
    await idle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('documents not approved: the box says where they stand with Verify my account, and Post waits', (tester) async {
    await db.doc('documents/trade_reg').set({'title': 'Trade register', 'type': 'commodities', 'enable': true, 'frontSide': true, 'backSide': false});
    Future<void> expectBox(String text, {required String action}) async {
      final Finder box = find.byKey(const Key('com_docs_box'));
      expect(box, findsOneWidget);
      expect(find.descendant(of: box, matching: find.text(text)), findsOneWidget);
      expect(find.descendant(of: box, matching: find.text(action)), findsOneWidget);
      expect(tester.widget<DsButton>(find.byKey(const Key('com_post'))).onPressed, isNull, reason: 'no posting before the documents are approved');
    }

    // Not sent.
    await db.doc('users/alice').set({'firstName': 'Alice', 'regionIds': ['yde']});
    await open(tester);
    await expectBox('Your documents are needed to post.', action: 'Verify my account');
    expect(card('a1'), findsOneWidget, reason: 'the posts show all the same');

    // Being checked.
    await tester.runAsync(() async {
      await db.doc('documents_verify/alice').set({
        'documents': [
          {'documentId': 'trade_reg', 'frontImage': 'https://storage.test/f.jpg', 'status': 'uploaded'},
        ],
      });
      await db.doc('users/alice').update({'commoditiesDocumentVerify': false});
    });
    await frames(tester);
    await expectBox('Spideli is checking your documents.', action: 'Account verification');

    // A document refused.
    await tester.runAsync(() => db.doc('documents_verify/alice').set({
          'documents': [
            {'documentId': 'trade_reg', 'frontImage': 'https://storage.test/f.jpg', 'status': 'rejected'},
          ],
        }));
    await frames(tester);
    await expectBox('A document was refused. Please send it again.', action: 'Verify my account');

    await tester.tap(find.descendant(of: find.byKey(const Key('com_docs_box')), matching: find.text('Verify my account')));
    await frames(tester);
    expect(find.byType(CommoditiesDocumentsScreen), findsOneWidget);
    Get.back();
    await frames(tester);

    // Approved: the box goes, Post opens.
    await tester.runAsync(() => db.doc('users/alice').update({'commoditiesDocumentVerify': true}));
    await frames(tester);
    expect(find.byKey(const Key('com_docs_box')), findsNothing);
    expect(tester.widget<DsButton>(find.byKey(const Key('com_post'))).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no region of the customer in the section: no posting, the region line says why, the posts of every region show', (tester) async {
    await db.doc('users/alice').set({'firstName': 'Alice', 'regionIds': ['abj'], 'countryISOCode': 'CI', 'countryCode': '+225', 'commoditiesDocumentVerify': true});
    await open(tester);
    final Finder box = find.byKey(const Key('com_post_box'));
    expect(find.descendant(of: box, matching: find.text('Commodities is not open in your region yet.')), findsOneWidget);
    expect(tester.widget<DsButton>(find.byKey(const Key('com_post'))).onPressed, isNull);
    expect(tester.widget<DsButton>(find.byKey(const Key('com_mine'))).onPressed, isNotNull, reason: 'My Commodities stays');
    expect(find.descendant(of: find.byKey(const Key('com_list_header')), matching: find.text('All regions')), findsOneWidget);
    expect(counts(tester), [3, 1]);
    expect(card('x_dla'), findsOneWidget, reason: 'no region known: every region');
    expect(tester.takeException(), isNull);
  });

  testWidgets('pull to refresh reads the region again: the list follows it', (tester) async {
    await open(tester);
    expect(card('x_dla'), findsNothing);
    await tester.runAsync(() => db.doc('users/alice').update({'regionIds': ['dla']}));
    // Pulled down: the RefreshIndicator runs the screen's load.
    final Future<void> refreshed = tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
    await frames(tester, 20);
    await refreshed;
    expect(textWith('Douala'), findsWidgets);
    expect(card('x_dla'), findsOneWidget);
    expect(card('a1'), findsNothing);
    expect(counts(tester), [1, 0]);
    expect(find.text('No needs in your region yet'), findsNothing);
    await tapNeeds(tester);
    expect(find.text('No needs in your region yet'), findsOneWidget);
    expect(find.text('Spideli publishes each post once it has checked it.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ten posts at first, then View more; the first frame shows the skeleton; the posts are live', (tester) async {
    for (int i = 0; i < 12; i++) {
      await db.doc('com_items/p$i').set(post(title: 'Lot $i', code: 'CMD-1000$i', published: DateTime(2026, 11, 1 + i)));
    }
    await open(tester, settle: false);
    expect(find.byKey(const Key('com_loading')), findsOneWidget);
    await frames(tester);
    expect(find.byKey(const Key('com_loading')), findsNothing);
    expect(counts(tester), [14, 1]);
    expect(find.byType(ComItemCard, skipOffstage: false), findsNWidgets(10));
    await tapKey(tester, 'com_more');
    expect(find.byType(ComItemCard, skipOffstage: false), findsNWidgets(14));
    expect(find.byKey(const Key('com_more'), skipOffstage: false), findsNothing);

    // Live: a post closed by Spideli leaves, a new one comes.
    await tester.runAsync(() async {
      await db.doc('com_items/a1').update({'status': 'in_progress'});
      await db.doc('com_items/a9').set(post(title: 'Fresh lot', code: 'CMD-000099', published: DateTime(2026, 12, 21)));
    });
    await frames(tester);
    expect(card('a1'), findsNothing);
    expect(card('a9'), findsOneWidget);
    expect(counts(tester), [14, 1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a guest: the invitation to log in, no box, no posts', (tester) async {
    ComService.uidSource = () => '';
    Constant.userModel = null;
    await open(tester);
    expect(find.byKey(const Key('com_guest')), findsOneWidget);
    expect(find.text('Log in to see the offers and needs.'), findsOneWidget);
    expect(find.text('Log In'), findsOneWidget);
    expect(find.byKey(const Key('com_post_box')), findsNothing);
    expect(find.byType(ComItemCard), findsNothing);
    expect(find.byType(DsSegmentedTabs), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('French: the words of the tabs, badges, box and counts', (tester) async {
    await open(tester, locale: const Locale('fr', 'FR'));
    expect(find.text('Offres'), findsOneWidget);
    expect(find.text('Besoins'), findsOneWidget);
    expect(find.descendant(of: card('a1'), matching: find.text('Offre')), findsOneWidget);
    expect(find.descendant(of: card('a1'), matching: find.text('Produit')), findsOneWidget);
    expect(find.text(frFR['Post an offer or a need']!), findsOneWidget);
    expect(find.text(frFR['My Commodities']!), findsOneWidget);
    expect(find.text(frFR['1 person interested']!), findsOneWidget);
    expect(find.text(frFR['Price on request']!), findsOneWidget);
    neverThePoster();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic reads right to left: Available on the right, the cards in Arabic', (tester) async {
    await open(tester, locale: const Locale('ar', 'AR'));
    final Finder available = find.text(arAR['com_tab_available']!);
    final Finder needs = find.text(arAR['com_tab_needs']!);
    expect(available, findsOneWidget);
    expect(needs, findsOneWidget);
    expect(tester.getCenter(available).dx, greaterThan(tester.getCenter(needs).dx));
    expect(find.descendant(of: card('a1'), matching: find.text(arAR['com_badge_available']!)), findsOneWidget);
    expect(find.text(arAR['Post an offer or a need']!), findsOneWidget);
    expect(tester.getCenter(find.byKey(const Key('com_post'))).dx, greaterThan(tester.getCenter(find.byKey(const Key('com_mine'))).dx));
    neverThePoster();
    expect(tester.takeException(), isNull);
  });

  // 320 dp at 1.3x text, the narrowest phone with large text, with the test
  // font whose letters are squares 1em wide (wider than any real font's).
  for (final (String name, Locale locale, bool dark) in [
    ('English', const Locale('en', 'US'), false),
    ('French', const Locale('fr', 'FR'), false),
    ('French, dark', const Locale('fr', 'FR'), true),
    ('Arabic', const Locale('ar', 'AR'), false),
    ('Arabic, dark', const Locale('ar', 'AR'), true),
  ]) {
    testWidgets('320 dp at 1.3x text, $name: the box, the tabs, the filters and the cards fit', (tester) async {
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      expect(trouble(tester), isEmpty);
      expect([card('a1'), card('a2'), find.byKey(const Key('com_post_box'))], everyElement(findsOneWidget));
      await paintAll(tester);
      await tapKey(tester, 'com_product');
      expect(trouble(tester), isEmpty);
      await tester.tap(find.byKey(const Key('com_product_palm')));
      await frames(tester);
      expect(trouble(tester), isEmpty);
      await paintAll(tester);
    });
  }

  // Then with the app's font and its real letter widths. Last in the file: a
  // font, once loaded, stays for the tests after it.
  for (final (String name, Locale locale, bool dark, double width, double scale) in [
    ('French, dark', const Locale('fr', 'FR'), true, 320, 1.3),
    ('Arabic', const Locale('ar', 'AR'), false, 320, 1.3),
    // The box's buttons: one under the other when a name would be cut or
    // wrap (a common phone), side by side when both fit on one line (a
    // tablet).
    ('French', const Locale('fr', 'FR'), false, 360, 1.0),
    ('English', const Locale('en', 'US'), false, 600, 1.0),
  ]) {
    testWidgets('${width.round()} dp at ${scale}x text with the app\'s font, $name: nothing overflows', (tester) async {
      await tester.runAsync(() async {
        final FontLoader font = FontLoader(AppThemeData.fontFamily);
        for (final String weight in ['regular', 'medium', 'semi_bold', 'bold']) {
          font.addFont(Future.value(ByteData.sublistView(File('assets/fonts/essential_sans_$weight.otf').readAsBytesSync())));
        }
        await font.load();
      });
      await open(tester, locale: locale, dark: dark, size: Size(width, 640), textScale: scale);
      expect(trouble(tester), isEmpty);
      expect([card('a1'), card('a2'), find.byKey(const Key('com_post_box'))], everyElement(findsOneWidget));
      // The app's own words are read whole (the box's buttons, the tabs):
      // only the posts' data may be cut.
      final List<String> cut = [
        for (final String box in ['com_post_box', 'com_tabs'])
          for (final Element e in find.descendant(of: find.byKey(Key(box)), matching: find.byType(RichText)).evaluate())
            if ((e.renderObject! as RenderParagraph).didExceedMaxLines) (e.widget as RichText).text.toPlainText(),
      ];
      expect(cut, isEmpty, reason: '$name: cut: $cut');
      if (locale.languageCode == 'en') {
        expect(tester.getCenter(find.byKey(const Key('com_post'))).dy, tester.getCenter(find.byKey(const Key('com_mine'))).dy);
      }
      await paintAll(tester);
      await tapNeeds(tester);
      expect(card('n1'), findsOneWidget);
      await paintAll(tester);
    });
  }
}
