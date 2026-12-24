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
import 'package:customer/screen_ui/commodities/my_commodities_screen.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reMoney;
import 'package:customer/service/commodities_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_rules.dart' show ltr;
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// My Commodities (APP-SPEC-CO-COMMODITIES 3.4; design
/// .qa/specs/COMMODITIES-DESIGN.md D1, D7-D9, D11, D12): the customer's
/// posts with their status, refusal reason, interested count, "Valid until"
/// and the actions their status allows; their interests with what they
/// proposed; their deals (both sides merged) with the label of their side,
/// the seller's fee and what they receive, and Pay only for the buyer of a
/// deal through Spideli waiting for the payment, from the deal document;
/// the deal of a push highlighted and scrolled to; the documents' state and
/// Post. In English, French and Arabic (right to left), on a 320 dp screen
/// at 1.3x text and in dark mode.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 22, 10);
  final SectionModel section = SectionModel(id: 'sec', serviceTypeFlag: commoditiesFlag, regionIds: ['yde']);
  final List<FinanceTopupScreen> opened = [];
  Map<String, dynamic>? answer;
  UserModel? userBefore;
  const Map<String, String> bearer = {'Authorization': 'Bearer tok'};

  Map<String, dynamic> post(String status, {String owner = 'alice', DateTime? validUntil, String reason = '', int interested = 0, int hoursAgo = 1}) => {
        'code': 'CMD-000123',
        'section': 'available',
        'kind': 'product',
        'title': 'Maize $status',
        'productName': 'Maize',
        'quantity': 2,
        'unit': 't',
        'price': 10000,
        'photos': ['', 'http://not-https.example/x.jpg'],
        'status': status,
        'ownerId': owner,
        'sectionId': 'sec',
        'regionId': 'yde',
        'currency': 'XAF',
        'city': 'Yaounde',
        'interestCount': interested,
        if (reason.isNotEmpty) 'refusedReason': reason,
        if (validUntil != null) 'validUntil': Timestamp.fromDate(validUntil),
        'updatedAt': Timestamp.fromDate(now.subtract(Duration(hours: hoursAgo))),
      };

  /// A deal of every status, where alice buys ('buy') or sells ('sell').
  Map<String, dynamic> deal(String status, String role, {int hoursAgo = 1, String? payment}) => {
        'itemId': 'cmi_$status',
        'itemCode': 'CMD-000042',
        'itemTitle': 'Maize',
        'buyerId': role == 'buy' ? 'alice' : 'zed',
        'sellerId': role == 'buy' ? 'zed' : 'alice',
        'amount': 10000,
        'currency': 'XAF',
        'regionId': 'yde',
        'payment': payment ?? (status == ComDealStatus.agreed ? ComDealPayment.outside : ComDealPayment.spideli),
        'status': status,
        'fee': {'type': 'percent', 'value': 5},
        if (status == ComDealStatus.cancelled && role == 'buy') 'refunded': 10000,
        'createdAt': Timestamp.fromDate(now.subtract(Duration(hours: hoursAgo))),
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
    answer = null;
    websiteIdToken = () async => 'tok';
    openWebsitePage = (browser) async {
      opened.add(browser);
      return answer;
    };
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
    await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'currencyId': 'xaf', 'countryCode': 'CM', 'publish': true});
    await db.doc('sections/sec').set({'name': 'Spideli Commodities', 'serviceTypeFlag': commoditiesFlag, 'isActive': true, 'regionIds': ['yde']});
    await db.doc('users/alice').set({'firstName': 'Alice', 'regionIds': ['yde'], 'commoditiesDocumentVerify': true});
    await db.doc('documents/trade_reg').set({'type': 'commodities', 'enable': true, 'title': 'Trade register', 'frontSide': true, 'backSide': false});
  });

  tearDown(() {
    Constant.userModel = userBefore;
    websiteIdToken = () async => null;
    openWebsitePage = (browser) async => await Get.to<Map<String, dynamic>?>(() => browser);
  });

  Future<void> seedAll() async {
    await db.doc('com_items/p_wait').set(post(ComStatus.waiting, hoursAgo: 1));
    await db.doc('com_items/p_open').set(post(ComStatus.open, validUntil: DateTime(2027, 1, 15), interested: 3, hoursAgo: 2));
    await db.doc('com_items/p_exp').set(post(ComStatus.open, validUntil: DateTime(2026, 12, 20), interested: 1, hoursAgo: 3));
    await db.doc('com_items/p_ref').set(post(ComStatus.refused, reason: 'Blurred photos', hoursAgo: 4));
    await db.doc('com_items/p_set').set(post(ComStatus.settled, hoursAgo: 5));
    await db.doc('com_items/bob_post').set(post(ComStatus.open, owner: 'bob'));
    await db.doc('com_interests/i1').set({
      'itemId': 'cmi_1',
      'itemCode': 'CMD-000001',
      'itemTitle': 'Cocoa beans',
      'unit': 't',
      'userId': 'alice',
      'price': 900,
      'quantity': 2,
      'message': 'Delivered to Douala',
      'status': 'new',
      'regionId': 'yde',
      'currency': 'XAF',
      'createdAt': Timestamp.fromDate(now.subtract(const Duration(hours: 1))),
    });
    await db.doc('com_interests/i2').set({'itemId': 'cmi_2', 'itemCode': 'CMD-000002', 'userId': 'alice', 'status': 'chosen', 'createdAt': Timestamp.fromDate(now.subtract(const Duration(hours: 2)))});
    await db.doc('com_interests/bob_i').set({'itemId': 'cmi_1', 'itemCode': 'CMD-000099', 'userId': 'bob', 'price': 1, 'status': 'new'});
    int h = 1;
    for (final String s in ComDealStatus.all) {
      for (final String role in ['buy', 'sell']) {
        await db.doc('com_deals/d_${s}_$role').set(deal(s, role, hoursAgo: h++));
      }
    }
    await db.doc('com_deals/d_outside_buy').set(deal(ComDealStatus.awaitingPayment, 'buy', hoursAgo: h++, payment: ComDealPayment.outside));
    await db.doc('com_deals/d_bob').set({...deal(ComDealStatus.awaitingPayment, 'buy'), 'buyerId': 'bob'});
  }

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lets EasyLoading's queue run out (one queue for the whole file: a
  /// loader left in it would cover the next test's taps).
  Future<void> idle(WidgetTester tester) async {
    bool over = false;
    EasyLoading.dismiss(animation: false).whenComplete(() => over = true);
    for (int i = 0; i < 100 && !(over && !EasyLoading.isShow); i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    Widget? home,
    Locale locale = const Locale('en', 'US'),
    bool dark = false,
    Size size = const Size(390, 2400),
    double textScale = 1,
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
        home: home ?? MyCommoditiesScreen(section: section),
      ),
    );
    await frames(tester);
    await idle(tester);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await frames(tester, 2);
    await tester.tap(find.byKey(Key(key)));
    await frames(tester);
  }

  Future<void> tab(WidgetTester tester, String label) async {
    // The tabs scroll sideways: bring the chip into view first.
    final Finder chip = find.descendant(of: find.byKey(const Key('com_mine_tabs')), matching: find.text(label));
    await tester.ensureVisible(chip);
    await frames(tester, 2);
    await tester.tap(chip);
    await frames(tester);
  }

  String money(num n) => ltr(reMoney(n, regionId: 'yde', currency: 'XAF'));

  Finder within(String key, Finder f) => find.descendant(of: find.byKey(Key(key)), matching: f);

  // Down the page a part at a time, so every part is painted (a Row or a
  // Column reports an overflow when it paints), then back to the top.
  Future<void> paintAll(WidgetTester tester) async {
    final ScrollPosition p = tester.state<ScrollableState>(find.descendant(of: find.byType(MyCommoditiesScreen), matching: find.byType(Scrollable)).first).position;
    for (int i = 0; i < 80 && p.pixels < p.maxScrollExtent; i++) {
      p.jumpTo(min(p.pixels + 300, p.maxScrollExtent));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull, reason: 'at ${p.pixels}');
    }
    p.jumpTo(0);
    await frames(tester, 2);
    expect(tester.takeException(), isNull);
  }

  Future<void> loadAppFont(WidgetTester tester) async {
    await tester.runAsync(() async {
      final FontLoader font = FontLoader(AppThemeData.fontFamily);
      for (final String weight in ['regular', 'medium', 'semi_bold', 'bold']) {
        font.addFont(Future.value(ByteData.sublistView(File('assets/fonts/essential_sans_$weight.otf').readAsBytesSync())));
      }
      await font.load();
    });
  }

  testWidgets('My posts: the status each poster sees, the reason, the interested count, until when, and only the actions it allows', (tester) async {
    await tester.runAsync(seedAll);
    await open(tester);
    expect(find.byKey(const Key('com_post_bob_post')), findsNothing, reason: 'only the customer\'s own posts');
    for (final String id in ['p_wait', 'p_open', 'p_exp', 'p_ref', 'p_set']) {
      expect(find.byKey(Key('com_post_$id')), findsOneWidget, reason: id);
    }
    // Newest change first.
    double top(String id) => tester.getTopLeft(find.byKey(Key('com_post_$id'))).dy;
    expect(top('p_wait') < top('p_open') && top('p_open') < top('p_exp') && top('p_exp') < top('p_ref') && top('p_ref') < top('p_set'), isTrue);

    final Map<String, (String, Set<String>)> expected = {
      'p_wait': ('Being checked', {'edit', 'withdraw'}),
      'p_open': ('Published', {'edit', 'extend', 'withdraw'}),
      'p_exp': ('Expired', {'edit', 'extend'}),
      'p_ref': ('Not published', {'edit'}),
      'p_set': ('Done', {}),
    };
    expected.forEach((id, e) {
      expect(within('com_post_$id', find.text(e.$1)), findsOneWidget, reason: '$id shows ${e.$1}');
      for (final String action in ['edit', 'extend', 'withdraw']) {
        expect(find.byKey(Key('com_post_${action}_$id')), e.$2.contains(action) ? findsOneWidget : findsNothing, reason: '$id $action');
      }
    });
    expect(tester.widget<Text>(find.byKey(const Key('com_post_reason_p_ref'))).data, 'Reason: Blurred photos');
    expect(tester.widget<Text>(find.byKey(const Key('com_post_until_p_open'))).data, 'Valid until 15 Jan 2027');
    expect(within('com_post_p_open', find.text('3 people interested')), findsOneWidget);
    expect(within('com_post_p_exp', find.text('1 person interested')), findsOneWidget);
    expect(within('com_post_p_wait', find.text('Nobody interested yet')), findsOneWidget);
    expect(find.text('My posts'), findsOneWidget);
    expect(within('com_mine_tabs', find.text('5')), findsOneWidget, reason: 'the count of my posts');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Edit, Extend and Withdraw open the website\'s exact pages with the token', (tester) async {
    await tester.runAsync(seedAll);
    await open(tester);
    await tapKey(tester, 'com_post_edit_p_open');
    await idle(tester);
    await tapKey(tester, 'com_post_extend_p_exp');
    await idle(tester);
    expect([for (final b in opened) b.page.toString()], ['https://spideli.com/commodities/post/p_open/edit', 'https://spideli.com/commodities/post/p_exp/edit?extend=1']);
    expect([for (final b in opened) b.headers], [bearer, bearer]);
    expect([for (final b in opened) b.barTitle], ['Edit my post', 'Extend my post']);

    // Withdraw asks first.
    await tapKey(tester, 'com_post_withdraw_p_wait');
    expect(find.text('Withdraw this post?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await frames(tester);
    expect(opened, hasLength(2), reason: 'cancelled: nothing opened');
    await tapKey(tester, 'com_post_withdraw_p_wait');
    await tester.tap(find.text('Withdraw').last);
    await frames(tester);
    await idle(tester);
    expect(opened.last.page.toString(), 'https://spideli.com/my-commodities?tab=posts&withdraw=p_wait');
    expect(opened.last.headers, bearer);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap on a post opens it', (tester) async {
    await tester.runAsync(seedAll);
    await open(tester);
    await tester.tap(within('com_post_p_ref', find.text('Maize refused')));
    await frames(tester);
    expect(tester.widget<CommodityItemScreen>(find.byType(CommodityItemScreen)).itemId, 'p_ref');
    expect(tester.takeException(), isNull);
  });

  testWidgets('My interests: the post\'s code and title, the status, what was proposed and when; never someone else\'s', (tester) async {
    await tester.runAsync(seedAll);
    await open(tester, home: MyCommoditiesScreen(section: section, initialTab: MyCommoditiesTab.interests));
    expect(find.byKey(const Key('com_interest_bob_i')), findsNothing);
    expect(within('com_interest_i1', find.textContaining('Cocoa beans')), findsOneWidget);
    expect(within('com_interest_i1', find.textContaining('CMD')), findsOneWidget);
    expect(within('com_interest_state_i1', find.text('Sent to Spideli')), findsOneWidget);
    expect(within('com_interest_state_i2', find.text('Chosen')), findsOneWidget);
    expect(within('com_interest_i1', find.text('${money(900)} / t')), findsOneWidget);
    expect(within('com_interest_i1', find.text('2 t')), findsOneWidget);
    expect(within('com_interest_i1', find.text('Delivered to Douala')), findsOneWidget);
    expect(within('com_interest_i1', find.text('22 Dec 2026')), findsOneWidget);
    expect(within('com_interest_i2', find.text('Your price')), findsNothing, reason: 'nothing proposed: no price line');
    expect(within('com_mine_tabs', find.text('2')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('My deals: both sides merged, the label of the customer\'s side for each status, the seller\'s fee and what they receive', (tester) async {
    await tester.runAsync(seedAll);
    await open(tester, home: MyCommoditiesScreen(section: section, initialTab: MyCommoditiesTab.deals));
    expect(find.byKey(const Key('com_deal_d_bob')), findsNothing, reason: 'never a deal of someone else');
    final Map<String, String> labels = {
      'd_awaiting_payment_buy': 'Waiting for your payment',
      'd_awaiting_payment_sell': "Waiting for the buyer's payment",
      'd_agreed_buy': 'Agreed (paid outside Spideli)',
      'd_agreed_sell': 'Agreed; fee ${money(500)} to pay to Spideli',
      'd_paid_buy': 'Paid, held by Spideli',
      'd_paid_sell': 'Paid, held by Spideli; you receive ${money(9500)}',
      'd_settled_buy': 'Done',
      'd_settled_sell': 'Done (through Spideli: paid to your wallet)',
      'd_cancelled_buy': 'Cancelled (refunded to your wallet: ${money(10000)})',
      'd_cancelled_sell': 'Cancelled',
      'd_outside_buy': 'Waiting for your payment',
    };
    labels.forEach((id, label) {
      expect(within('com_deal_label_$id', find.text(label)), findsOneWidget, reason: id);
      final bool buy = id.endsWith('_buy');
      expect(within('com_deal_role_$id', find.text(buy ? 'You buy' : 'You sell')), findsOneWidget, reason: id);
      expect(within('com_deal_$id', find.text(money(10000))), findsOneWidget, reason: '$id: the total');
      // The seller sees Spideli's fee; what they receive when Spideli pays them.
      expect(find.byKey(Key('com_deal_fee_$id')), buy ? findsNothing : findsOneWidget, reason: '$id fee');
      final bool receives = !buy && !id.contains('agreed') && !id.contains('cancelled');
      expect(find.byKey(Key('com_deal_receive_$id')), receives ? findsOneWidget : findsNothing, reason: '$id receive');
      // Pay: only the buyer's deal through Spideli waiting for the payment.
      expect(find.byKey(Key('com_deal_pay_$id')), id == 'd_awaiting_payment_buy' ? findsOneWidget : findsNothing, reason: '$id pay');
    });
    expect(within('com_deal_fee_d_awaiting_payment_sell', find.text(money(500))), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('com_deal_receive_d_settled_sell'))).data, 'You receive ${money(9500)}');
    expect(within('com_deal_d_agreed_sell', find.text('Outside Spideli')), findsOneWidget);
    expect(within('com_deal_d_paid_buy', find.text('Through Spideli')), findsOneWidget);
    expect(within('com_mine_tabs', find.text('11')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Pay opens the deal\'s pay page with the token, as the server has the deal', (tester) async {
    await tester.runAsync(seedAll);
    await open(tester, home: MyCommoditiesScreen(section: section, initialTab: MyCommoditiesTab.deals));
    answer = {'status': 'paid', 'amount': 10000, 'currency': 'XAF'};
    await tapKey(tester, 'com_deal_pay_d_awaiting_payment_buy');
    await idle(tester);
    final FinanceTopupScreen b = opened.single;
    expect([b.page.toString(), b.headers, b.barTitle, b.topupId], ['https://spideli.com/commodities/deal/d_awaiting_payment_buy/pay', bearer, 'Pay the deal', 'd_awaiting_payment_buy']);

    // The server says the deal moved on meanwhile: nothing opens.
    opened.clear();
    await tester.runAsync(() => db.doc('com_deals/d_awaiting_payment_buy').update({'status': 'cancelled'}));
    await frames(tester);
    expect(find.byKey(const Key('com_deal_pay_d_awaiting_payment_buy')), findsNothing, reason: 'the list follows the deal');
    expect(opened, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a push\'s deal: My deals opens on it, highlighted and scrolled to; the section is found (D12)', (tester) async {
    await tester.runAsync(seedAll);
    await open(tester, size: const Size(390, 700), home: const MyCommoditiesScreen(initialTab: MyCommoditiesTab.deals, focusDealId: 'd_cancelled_sell'));
    Finder cardOf(String id) => find.descendant(of: find.byKey(Key('com_deal_$id')), matching: find.byType(DsCard)).first;
    final Finder card = cardOf('d_cancelled_sell');
    expect(tester.widget<DsCard>(card).borderColor, DsColors.light.brand);
    expect(tester.widget<DsCard>(cardOf('d_paid_buy')).borderColor, isNull);
    final Rect view = tester.getRect(find.descendant(of: find.byType(MyCommoditiesScreen), matching: find.byType(SingleChildScrollView)).first);
    final Rect r = tester.getRect(card);
    expect(r.top >= view.top && r.top < view.bottom, isTrue, reason: 'scrolled to the deal ($r in $view)');
    expect(find.byKey(const Key('com_mine_post')), findsOneWidget, reason: 'the section found, the region known, documents approved');

    // A deal that is not the customer's (an untrusted push): nothing.
    await tester.pumpWidget(const SizedBox());
    await open(tester, size: const Size(390, 700), home: const MyCommoditiesScreen(initialTab: MyCommoditiesTab.deals, focusDealId: 'd_bob'));
    expect(find.byKey(const Key('com_deal_d_bob')), findsNothing);
    for (final Element e in find.byType(DsCard).evaluate()) {
      expect((e.widget as DsCard).borderColor, isNull);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the documents\' state with Account verification, and Post when the documents and the region allow', (tester) async {
    await tester.runAsync(seedAll);
    await open(tester);
    expect(within('com_docs_box', find.text('Documents approved')), findsOneWidget);
    expect(find.byKey(const Key('com_region_line')), findsOneWidget);
    expect(find.text('Your region: Yaounde'), findsOneWidget);
    await tapKey(tester, 'com_mine_post');
    await idle(tester);
    expect(opened.single.page.toString(), 'https://spideli.com/commodities/post?sectionId=sec');
    expect(opened.single.headers, bearer);

    await tester.ensureVisible(within('com_docs_box', find.text('Account verification')));
    await frames(tester, 2);
    await tester.tap(within('com_docs_box', find.text('Account verification')));
    await frames(tester);
    expect(find.byType(CommoditiesDocumentsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('documents being checked: no Post; no region: no Post and why', (tester) async {
    await tester.runAsync(() async {
      await db.doc('users/alice').update({'commoditiesDocumentVerify': false});
      await db.doc('documents_verify/alice').set({
        'documents': [
          {'documentId': 'trade_reg', 'frontImage': 'https://x/f.jpg', 'status': 'uploaded'},
        ],
      });
    });
    await open(tester);
    expect(within('com_docs_box', find.text('Spideli is checking your documents.')), findsOneWidget);
    expect(within('com_docs_box', find.text('Account verification')), findsOneWidget);
    expect(find.byKey(const Key('com_mine_post')), findsNothing);

    await tester.runAsync(() async {
      await db.doc('users/alice').set({'firstName': 'Alice', 'commoditiesDocumentVerify': true});
      await db.doc('regions/dla').set({'id': 'dla', 'name': 'Douala', 'currencyId': 'xaf', 'countryCode': 'CM', 'publish': true});
    });
    await tester.pumpWidget(const SizedBox());
    await open(tester, home: MyCommoditiesScreen(section: SectionModel(id: 'sec', serviceTypeFlag: commoditiesFlag, regionIds: ['yde', 'dla'])));
    expect(find.text('Commodities is not open in your region yet.'), findsOneWidget);
    expect(find.byKey(const Key('com_mine_post')), findsNothing);
    expect(within('com_docs_box', find.text('Documents approved')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty tabs say what shows there; a guest is asked to log in', (tester) async {
    await open(tester);
    expect(find.text('No posts yet'), findsOneWidget);
    expect(find.text('The offers and needs you post show here.'), findsOneWidget);
    await tab(tester, 'My interests');
    expect(find.text('No interests yet'), findsOneWidget);
    await tab(tester, 'My deals');
    expect(find.text('No deals yet'), findsOneWidget);
    expect(find.text('The deals Spideli makes for you show here.'), findsOneWidget);

    ComService.uidSource = () => '';
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(find.byKey(const Key('com_mine_guest')), findsOneWidget);
    expect(find.text('Please log in to use Commodities'), findsOneWidget);
    expect(find.text('Log In'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('French: the tabs, statuses, deals and Pay in French', (tester) async {
    await tester.runAsync(seedAll);
    await open(tester, locale: const Locale('fr', 'FR'), home: MyCommoditiesScreen(section: section, initialTab: MyCommoditiesTab.deals));
    for (final String k in ['My posts', 'My interests', 'My deals']) {
      expect(find.text(frFR[k]!), findsOneWidget, reason: k);
    }
    expect(within('com_deal_label_d_awaiting_payment_buy', find.text(frFR['com_deal_wait_your_payment']!)), findsOneWidget);
    expect(within('com_deal_role_d_paid_sell', find.text(frFR['You sell']!)), findsOneWidget);
    expect(within('com_deal_pay_d_awaiting_payment_buy', find.text(frFR['Pay']!)), findsOneWidget);
    await tab(tester, frFR['My posts']!);
    expect(within('com_post_p_exp', find.text(frFR['com_item_expired']!)), findsOneWidget);
    expect(within('com_post_edit_p_open', find.text(frFR['Edit']!)), findsOneWidget);
    expect(find.text('My posts'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic, right to left: the tabs, statuses and deals in Arabic', (tester) async {
    await tester.runAsync(seedAll);
    await open(tester, locale: const Locale('ar', 'AR'), home: MyCommoditiesScreen(section: section, initialTab: MyCommoditiesTab.deals));
    expect(Directionality.of(tester.element(find.byKey(const Key('com_mine_tabs')))), TextDirection.rtl);
    for (final String k in ['My posts', 'My interests', 'My deals']) {
      expect(find.text(arAR[k]!), findsOneWidget, reason: k);
    }
    expect(within('com_deal_label_d_awaiting_payment_buy', find.text(arAR['com_deal_wait_your_payment']!)), findsOneWidget);
    expect(within('com_deal_role_d_awaiting_payment_buy', find.text(arAR['You buy']!)), findsOneWidget);
    await tab(tester, arAR['My posts']!);
    expect(within('com_post_p_exp', find.text(arAR['com_item_expired']!)), findsOneWidget);
    await paintAll(tester);
  });

  for (final (String name, Locale locale, bool dark) in [
    ('English, dark', const Locale('en', 'US'), true),
    ('French', const Locale('fr', 'FR'), false),
    ('Arabic, dark', const Locale('ar', 'AR'), true),
  ]) {
    testWidgets('a 320 dp screen at 1.3x text ($name): every tab fits, nothing overflows', (tester) async {
      await loadAppFont(tester);
      await tester.runAsync(seedAll);
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      final Map<String, String> words = locale.languageCode == 'fr' ? frFR : (locale.languageCode == 'ar' ? arAR : enUS);
      await paintAll(tester);
      // Each tab's name is read whole: three cut ones read "Mes …" alike.
      for (final String k in ['My posts', 'My interests', 'My deals']) {
        final RenderParagraph label = tester.renderObject<RenderParagraph>(find.descendant(of: find.byKey(const Key('com_mine_tabs')), matching: find.text(words[k]!)));
        expect(label.didExceedMaxLines, isFalse, reason: '$name: "${words[k]}" is cut');
      }
      // No word of the screen is cut either (the seeded data is short).
      List<String> cut() => [
            for (final Element e in find.byType(RichText).evaluate())
              if ((e.renderObject! as RenderParagraph).didExceedMaxLines) (e.widget as RichText).text.toPlainText(),
          ];
      expect(cut(), isEmpty, reason: '$name, My posts');
      await tab(tester, words['My interests']!);
      await paintAll(tester);
      expect(cut(), isEmpty, reason: '$name, My interests');
      await tab(tester, words['My deals']!);
      await paintAll(tester);
      expect(cut(), isEmpty, reason: '$name, My deals');
      if (dark) expect(Theme.of(tester.element(find.byKey(const Key('com_mine_tabs')))).brightness, Brightness.dark);
      expect(tester.takeException(), isNull);
    });
  }
}
