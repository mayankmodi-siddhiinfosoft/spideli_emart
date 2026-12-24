import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:ui' show ImageByteFormat;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/travel_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/travel/travel_ticket_screen.dart';
import 'package:customer/screen_ui/travel/travel_widgets.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/travel_service.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/push_tap.dart';
import 'package:customer/utils/receipt_signature.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show Intl;
import 'package:customer/service/localization_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A bus ticket (APP-SPEC-TR-TRAVEL 3.4; design .qa/specs/TRAVEL-DESIGN.md
/// T-D8): the company, the route, the state, the day and time, the class,
/// the passengers with their seat numbers, what was paid, until when it is
/// valid; the QR code holding exactly the code, the code under it; the
/// state's note and the buttons each state allows (Cancel asks first, then
/// the website's page; Change and Rebook the change page, with the token);
/// the changes with their amounts; the toast of a booking once; the copy
/// kept on the phone shown offline (never another customer's); a push's
/// unknown code; French, Arabic right to left in dark, 320 dp at 1.3x text.
void main() {
  late FakeFirebaseFirestore db;
  final DateTime now = DateTime(2026, 12, 22, 10);
  UserModel? userBefore;
  final List<FinanceTopupScreen> opened = [];
  const Map<String, String> bearer = {'Authorization': 'Bearer tok'};
  const String code = 'TRV-AAAAAA';

  Map<String, dynamic> ticket({
    String customer = 'alice',
    String status = 'booked',
    DateTime? at,
    DateTime? validUntil,
    List<Map<String, dynamic>> history = const [],
    String company = 'QA Express',
  }) =>
      {
        'code': code,
        'customerId': customer,
        'status': status,
        'departureId': 'r1_20261223_0700',
        'departureDate': '2026-12-23',
        'departureTime': '07:00',
        'departAt': Timestamp.fromDate(at ?? now.add(const Duration(days: 1))),
        'validUntil': Timestamp.fromDate(validUntil ?? DateTime(2027, 1, 21, 10)),
        'companyName': company,
        'from': {'city': 'Yaounde', 'place': 'Mvan'},
        'to': {'city': 'Douala', 'place': 'Akwa'},
        'classKey': 'std',
        'className': 'Standard',
        'currency': 'XAF',
        'regionId': 'yde',
        'amount': 12000,
        'paidTotal': 12500,
        'passengers': [
          {'number': 7, 'name': 'Alice Mbarga', 'phone': '+237600000001', 'class': 'std'},
          {'number': 8, 'name': 'Paul Mbarga', 'phone': '', 'class': 'std'},
        ],
        'history': history,
      };

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    TrService.db = null;
    TrService.uidSource = () => 'alice';
    TrService.now = () => now;
    TrService.pickedRegionSource = () => null;
    TravelTicketScreen.ticketSource = TrService.watchTicket;
    TravelTicketScreen.copyAfter = const Duration(seconds: 3);
    NetworkMonitor.probe = () async => true;
    NetworkMonitor.offline.value = false;
    TransactionGuard.reset();
    EasyLoading.instance
      ..animationDuration = Duration.zero
      ..displayDuration = const Duration(milliseconds: 1);
    userBefore = Constant.userModel;
    Constant.userModel = UserModel(id: 'alice', firstName: 'Alice');
    Constant.sectionConstantModel = null;
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    opened.clear();
    websiteIdToken = () async => 'tok';
    openWebsitePage = (browser) async {
      opened.add(browser);
      return null;
    };
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
    await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
    await db.doc('tr_bookings/$code').set(ticket());
  });

  tearDown(() {
    Constant.userModel = userBefore;
    TravelTicketScreen.ticketSource = TrService.watchTicket;
    TravelTicketScreen.copyAfter = const Duration(seconds: 3);
    websiteIdToken = () async => null;
    openWebsitePage = (browser) async => await Get.to<Map<String, dynamic>?>(() => browser);
    EasyLoading.removeAllCallbacks();
  });

  Future<void> frames(WidgetTester tester, [int n = 10]) async {
    for (int i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// EasyLoading is one for the whole file: its loader and toasts run out
  /// before the next step.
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
    String ticketCode = code,
    String? toast,
    Locale locale = const Locale('en', 'US'),
    bool dark = false,
    Size size = const Size(390, 2200),
    double textScale = 1,
    bool settle = true,
  }) async {
    await tester.runAsync(() => RegionService.ensureLoaded(force: true));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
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
        home: TravelTicketScreen(code: ticketCode, toast: toast),
      ),
    );
    if (settle) await frames(tester);
  }

  Finder key(String k) => find.byKey(Key(k), skipOffstage: false);

  Finder textWith(String part) => find.textContaining(part, skipOffstage: false);

  Finder inKey(String k, Finder f) => find.descendant(of: key(k), matching: f);

  TrBooking mine([Map<String, dynamic>? json]) => TrBooking.fromJson(json ?? ticket(), id: code);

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

  /// The buttons shown, by key.
  List<String> buttons() => [for (final String k in ['tr_change', 'tr_rebook', 'tr_cancel']) if (key(k).evaluate().isNotEmpty) k];

  /// The state chip's words.
  String chip(WidgetTester tester) => tester.widget<DsStatusChip>(inKey('tr_ticket_state', find.byType(DsStatusChip))).label;

  testWidgets('a booked ticket: company, route, state, day and time, class, seats, paid, valid until; Change and Cancel', (tester) async {
    await open(tester);
    expect(key('tr_ticket_loading'), findsNothing);
    expect(tester.widget<Text>(key('tr_ticket_company')).data, contains('QA Express'));
    expect(chip(tester), 'Booked');
    expect(inKey('tr_ticket_route', textWith('Yaounde, Mvan')), findsOneWidget);
    expect(inKey('tr_ticket_route', textWith('Douala, Akwa')), findsOneWidget);
    expect(inKey('tr_ticket_when', textWith('23 Dec 2026')), findsOneWidget);
    expect(inKey('tr_ticket_when', textWith('07:00')), findsOneWidget);
    expect(inKey('tr_ticket_until', textWith('Valid until 21 Jan 2027')), findsOneWidget);
    expect(inKey('tr_ticket_class', find.text('Class')), findsOneWidget);
    expect(inKey('tr_ticket_class', textWith('Standard')), findsOneWidget);
    expect(inKey('tr_ticket_paid', find.text('Paid')), findsOneWidget);
    expect(inKey('tr_ticket_paid', find.text(trTicketMoney(12500, mine()))), findsOneWidget);
    expect(trTicketMoney(12500, mine()), allOf(contains('12'), contains('500'), contains('FCFA')));
    // The passengers with their seat numbers; never their phones.
    expect(inKey('tr_ticket_details', find.text('Passengers')), findsOneWidget);
    expect(inKey('tr_seat:7', find.text('Seat 7')), findsOneWidget);
    expect(inKey('tr_seat:8', find.text('Seat 8')), findsOneWidget);
    expect(inKey('tr_passenger:0', textWith('Alice Mbarga')), findsOneWidget);
    expect(inKey('tr_passenger:1', textWith('Paul Mbarga')), findsOneWidget);
    expect(textWith('600000001'), findsNothing);
    // In the spec's order (3.4): the class, the passengers, then what was paid.
    expect(tester.getTopLeft(key('tr_ticket_class')).dy, lessThan(tester.getTopLeft(key('tr_passenger:0')).dy));
    expect(tester.getTopLeft(key('tr_ticket_paid')).dy, greaterThan(tester.getTopLeft(key('tr_passenger:1')).dy));
    // No note for a booked ticket; Change and Cancel only.
    expect(key('tr_ticket_note'), findsNothing);
    expect(buttons(), ['tr_change', 'tr_cancel']);
    expect(find.text('Change the departure'), findsOneWidget);
    expect(find.text('Cancel the ticket'), findsOneWidget);
    expect(key('tr_ticket_history'), findsNothing);
    expect(key('tr_ticket_offline'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the QR code holds exactly the code; the code under it, selectable, monospace; "Show this code at boarding"', (tester) async {
    await open(tester);
    final Finder qr = find.byType(QrImageView);
    expect(qr, findsOneWidget);
    final QrImageView view = tester.widget<QrImageView>(qr);
    expect(view.key, const ValueKey('tr-qr:$code'));
    expect(view.backgroundColor, Colors.white);
    expect(view.errorCorrectionLevel, QrErrorCorrectLevel.M);
    expect(tester.getSize(qr).width, greaterThanOrEqualTo(TrQrBlock.minSize));
    // What the drawn QR code holds: the same modules as a QR code of the
    // code alone, not of anything longer.
    final QrPainter painter = tester.widget<CustomPaint>(find.descendant(of: qr, matching: find.byType(CustomPaint)).first).painter! as QrPainter;
    QrPainter of(String data) => QrPainter(
          data: data,
          version: QrVersions.auto,
          errorCorrectionLevel: QrErrorCorrectLevel.M,
          gapless: painter.gapless,
          eyeStyle: painter.eyeStyle,
          dataModuleStyle: painter.dataModuleStyle,
        );
    await tester.runAsync(() async {
      Future<List<int>> bytes(QrPainter p) async => (await p.toImageData(132, format: ImageByteFormat.rawRgba))!.buffer.asUint8List();
      final List<int> drawn = await bytes(painter);
      expect(drawn, await bytes(of(code)), reason: 'the QR code is of the code');
      expect(drawn, isNot(await bytes(of('$code '))));
      expect(drawn, isNot(await bytes(of('https://spideli.com/travel/my-tickets/$code'))));
    });
    final Finder written = find.byKey(const ValueKey('tr-ticket-code'));
    final SelectableText selectable = tester.widget<SelectableText>(written);
    expect(selectable.data, code);
    expect(selectable.style!.fontFamily, 'monospace');
    expect(tester.getTopLeft(written).dy, greaterThan(tester.getBottomLeft(qr).dy), reason: 'the code under the QR code');
    expect(inKey('tr_ticket_qr', find.text('Show this code at boarding')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every state: its chip, its note and only the buttons it allows', (tester) async {
    final Map<String, (Map<String, dynamic>, String, String?, List<String>)> cases = {
      'booked': (ticket(), 'Booked', null, ['tr_change', 'tr_cancel']),
      'missed': (
        ticket(at: now.subtract(const Duration(days: 2))),
        'Missed, to rebook',
        "This departure left without your ticket being used: you can rebook it until the end of its validity (the company's rebooking fee applies).",
        ['tr_rebook'],
      ),
      'used': (ticket(status: 'boarded', at: now.subtract(const Duration(days: 5))), 'Used', null, <String>[]),
      'cancelled': (ticket(status: 'open'), 'Cancelled, to rebook', 'This ticket was cancelled: rebook it on another departure until the end of its validity.', ['tr_rebook']),
      'expired (cancelled)': (ticket(status: 'open', validUntil: now.subtract(const Duration(days: 1))), 'Expired', "This ticket's validity has ended.", <String>[]),
      'expired (missed)': (
        ticket(at: now.subtract(const Duration(days: 33)), validUntil: now.subtract(const Duration(days: 3))),
        'Expired',
        "This ticket's validity has ended.",
        <String>[],
      ),
      'refunded': (ticket(status: 'refunded'), 'Refunded', 'The company cancelled this departure. The full amount was refunded to your Spideli wallet.', <String>[]),
      'unknown': (ticket(status: 'held'), 'Other', null, <String>[]),
    };
    for (final MapEntry<String, (Map<String, dynamic>, String, String?, List<String>)> c in cases.entries) {
      await tester.runAsync(() => db.doc('tr_bookings/$code').set(c.value.$1));
      await open(tester);
      expect(chip(tester), c.value.$2, reason: c.key);
      if (c.value.$3 == null) {
        expect(key('tr_ticket_note'), findsNothing, reason: c.key);
      } else {
        expect(inKey('tr_ticket_note', find.text(c.value.$3!)), findsOneWidget, reason: c.key);
      }
      expect(buttons(), c.value.$4, reason: c.key);
      // The QR code only while the ticket can still board (booked, missed,
      // cancelled: rebooked with the same code); used, refunded and expired
      // show their state instead (as the event tickets).
      final bool qr = !const {'used', 'expired (cancelled)', 'expired (missed)', 'refunded'}.contains(c.key);
      expect(find.byType(QrImageView), qr ? findsOneWidget : findsNothing, reason: c.key);
      expect(key('tr_ticket_qr'), qr ? findsOneWidget : findsNothing, reason: c.key);
      // "Show this code at boarding" only on a booked ticket: a missed or
      // cancelled one must be rebooked first, an unknown state is not told
      // to board (review 22 Dec: a cancelled ticket said it).
      expect(find.text('Show this code at boarding'), c.key == 'booked' ? findsOneWidget : findsNothing, reason: c.key);
      if (!qr) {
        expect(inKey('tr_ticket_qr_hidden', find.byKey(const Key('tr_ticket_qr_state'))), findsOneWidget, reason: c.key);
        expect(tester.widget<Text>(key('tr_ticket_qr_state')).data, c.value.$2, reason: c.key);
        expect(tester.widget<Text>(inKey('tr_ticket_qr_hidden', key('tr_ticket_qr_code'))).data, trCode(code), reason: '${c.key}: the code for reference');
      } else {
        expect(key('tr_ticket_qr_hidden'), findsNothing, reason: c.key);
      }
      expect(tester.takeException(), isNull, reason: c.key);
    }
  });

  testWidgets('a used ticket: "Used on" the day of boarding in place of the QR code', (tester) async {
    await tester.runAsync(() => db.doc('tr_bookings/$code').set({
          ...ticket(status: 'boarded', at: now.subtract(const Duration(days: 1))),
          'boardedAt': Timestamp.fromDate(DateTime(2026, 12, 21, 6, 50)),
        }));
    await open(tester);
    expect(find.byType(QrImageView), findsNothing);
    expect(inKey('tr_ticket_qr_hidden', find.text('Used on 21 Dec 2026')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('live: boarded on the Store panel, the ticket turns Used and its buttons go', (tester) async {
    await open(tester);
    expect(buttons(), ['tr_change', 'tr_cancel']);
    expect(find.byType(QrImageView), findsOneWidget);
    await tester.runAsync(() => db.doc('tr_bookings/$code').update({'status': 'boarded'}));
    await frames(tester);
    expect(chip(tester), 'Used');
    expect(buttons(), isEmpty);
    expect(find.byType(QrImageView), findsNothing, reason: 'a used ticket boards no more');
    expect(key('tr_ticket_qr_hidden'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the changes, latest first: Cancelled, Rebooked, Departure changed, the new departure and what was paid', (tester) async {
    await tester.runAsync(() => db.doc('tr_bookings/$code').set(ticket(history: [
          {'kind': 'reschedule', 'at': Timestamp.fromDate(DateTime(2026, 12, 18, 9)), 'toLabel': 'Yaounde → Douala, 22 Dec 2026 15:30', 'fee': 500, 'diff': 0},
          {'kind': 'cancel', 'at': Timestamp.fromDate(DateTime(2026, 12, 19, 9)), 'fee': 0},
          {'kind': 'rebook', 'at': Timestamp.fromDate(DateTime(2026, 12, 20, 9)), 'toLabel': 'Yaounde → Douala, 23 Dec 2026 07:00', 'fee': 1000, 'diff': 2000},
        ])));
    await open(tester);
    final Finder history = key('tr_ticket_history');
    expect(find.descendant(of: history, matching: find.text('Changes to this ticket')), findsOneWidget);
    final TrBooking b = mine();
    // Latest first.
    expect(inKey('tr_history:0', find.text('Rebooked')), findsOneWidget);
    expect(inKey('tr_history:0', textWith('20 Dec 2026')), findsOneWidget);
    expect(inKey('tr_history:0', textWith('New departure: ')), findsOneWidget);
    expect(inKey('tr_history:0', textWith('23 Dec 2026 07:00')), findsOneWidget);
    expect(inKey('tr_history:0', find.text('Paid @amount'.trParams({'amount': trTicketMoney(3000, b)}))), findsOneWidget, reason: 'fee + difference');
    expect(inKey('tr_history:1', find.text('Cancelled')), findsOneWidget);
    expect(inKey('tr_history:1', textWith('New departure')), findsNothing);
    expect(inKey('tr_history:1', textWith('Paid')), findsNothing, reason: 'nothing paid');
    expect(inKey('tr_history:2', find.text('Departure changed')), findsOneWidget);
    expect(inKey('tr_history:2', textWith('22 Dec 2026 15:30')), findsOneWidget);
    expect(inKey('tr_history:2', find.text('Paid @amount'.trParams({'amount': trTicketMoney(500, b)}))), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the ticket\'s dates are Cameroon\'s days whatever the phone\'s zone; a change names its departure in the app\'s language, not the website\'s stored text', (tester) async {
    // 20 Jan 2027 23:59 in Douala (UTC+1) is already 21 Jan on a phone in
    // India (UTC+5:30) or further east.
    final DateTime lateUtc = DateTime.utc(2027, 1, 20, 22, 59);
    await tester.runAsync(() async {
      await db.doc('tr_departures/r1_20261222_1530').set({'routeId': 'r1', 'date': '2026-12-22', 'time': '15:30', 'status': 'scheduled'});
      await db.doc('tr_bookings/$code').set({
        ...ticket(validUntil: lateUtc, history: [
          {'kind': 'reschedule', 'at': Timestamp.fromDate(DateTime.utc(2026, 12, 18, 23, 30)), 'from': 'r1_20261221_0700', 'to': 'r1_20261222_1530', 'toLabel': 'Yaounde → Douala, 22 Dec 2026 15:30', 'fee': 500},
          {'kind': 'rebook', 'at': Timestamp.fromDate(DateTime.utc(2026, 12, 20, 9)), 'from': 'r1_20261222_1530', 'to': 'r1_20261223_0700', 'toLabel': 'Yaounde → Douala, 23 Dec 2026 07:00', 'fee': 1000},
          {'kind': 'reschedule', 'at': Timestamp.fromDate(DateTime.utc(2026, 12, 17, 9)), 'from': 'x', 'to': 'gone_departure', 'toLabel': 'Yaounde → Douala, 21 Dec 2026 07:00', 'fee': 0},
        ]),
      });
    });
    expect(trValidUntil(mine()), 'tr_valid_until'.trParams({'date': trShortDay(DateTime(2027, 1, 20))}));
    // The app's dates follow its language (LocalizationService.followInIntl).
    await tester.runAsync(() => initializeDateFormatting());
    LocalizationService.followInIntl(const Locale('fr'));
    addTearDown(() => Intl.defaultLocale = null);
    await open(tester, locale: const Locale('fr', 'FR'));
    expect(inKey('tr_ticket_until', textWith('20 janv. 2027')), findsOneWidget);
    expect(inKey('tr_ticket_until', textWith('21 janv.')), findsNothing);
    // 18 Dec 23:30 UTC is 19 Dec in Douala.
    expect(inKey('tr_history:1', textWith('19 déc. 2026')), findsOneWidget);
    // The current departure, from the ticket itself: French, no stored English.
    expect(inKey('tr_history_to:0', textWith('Yaounde → Douala')), findsOneWidget);
    // (the day and the time are isolated for right-to-left text: checked apart)
    expect(inKey('tr_history_to:0', textWith('23 déc. 2026')), findsOneWidget);
    expect(inKey('tr_history_to:0', textWith('07:00')), findsOneWidget);
    expect(inKey('tr_history_to:0', textWith('Dec 2026')), findsNothing);
    expect(inKey('tr_history_to:0', textWith('Nouveau départ')), findsOneWidget);
    // An earlier departure, as the server has it.
    expect(inKey('tr_history_to:1', textWith('22 déc. 2026')), findsOneWidget);
    expect(inKey('tr_history_to:1', textWith('15:30')), findsOneWidget);
    expect(inKey('tr_history_to:1', textWith('Dec 2026')), findsNothing);
    // A departure that cannot be read: the stored text, rather than nothing.
    expect(inKey('tr_history_to:2', textWith('21 Dec 2026 07:00')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic: a change\'s new departure points to the destination (←), as the route lines do; left to right →', (tester) async {
    await tester.runAsync(() => db.doc('tr_bookings/$code').set(ticket(history: [
          {'kind': 'reschedule', 'at': Timestamp.fromDate(DateTime.utc(2026, 12, 18, 9)), 'from': 'r1_20261222_0700', 'to': 'r1_20261223_0700', 'toLabel': 'Yaounde → Douala, 23 Dec 2026 07:00', 'fee': 500},
        ])));
    await open(tester, locale: const Locale('ar', 'AR'), dark: true);
    final String line = tester.widget<Text>(inKey('tr_history_to:0', find.byType(Text))).data!;
    expect(line, startsWith(arAR['New departure: @label']!.replaceAll('@label', '')));
    // "→" does not mirror: right to left, "Yaounde → Douala" shows as "Douala → Yaounde".
    expect(line, contains('←'));
    expect(line, isNot(contains('→')));
    expect(line, contains('\u2068Yaounde\u2069 ← \u2068Douala\u2069'), reason: 'from first, then the arrow to the destination');
    // (left to right "Yaounde → Douala": the French test above)
    expect(tester.takeException(), isNull);
  });

  testWidgets('Cancel the ticket asks first; the website\'s ticket page opens only after Yes, with the token', (tester) async {
    await open(tester);
    await tapKey(tester, 'tr_cancel');
    expect(find.text('Cancel this ticket?'), findsOneWidget);
    expect(find.text("It is not refunded: you can rebook it (with the company's fee) until the end of its validity."), findsOneWidget);
    await tester.tap(find.text('Keep the ticket'));
    await frames(tester);
    await idle(tester);
    expect(opened, isEmpty, reason: 'kept: nothing opens');
    expect(find.text('Cancel this ticket?'), findsNothing);

    await tapKey(tester, 'tr_cancel');
    await tester.tap(find.widgetWithText(DsButton, 'Cancel the ticket').last);
    await frames(tester);
    await idle(tester);
    final FinanceTopupScreen b = opened.single;
    expect([b.page, b.headers, b.barTitle, b.leaveTitle], [Uri.parse('https://spideli.com/travel/my-tickets/$code'), bearer, 'Cancel the ticket', 'Leave this page?']);
    // Cancelled on the website: the page follows.
    await tester.runAsync(() => db.doc('tr_bookings/$code').update({'status': 'open'}));
    await frames(tester);
    expect(chip(tester), 'Cancelled, to rebook');
    expect(buttons(), ['tr_rebook']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Change the departure and Rebook open the website\'s change page with the token', (tester) async {
    await open(tester);
    await tapKey(tester, 'tr_change');
    await idle(tester);
    expect([opened.last.page, opened.last.headers, opened.last.barTitle], [Uri.parse('https://spideli.com/travel/my-tickets/$code/change'), bearer, 'Change the departure']);

    await tester.runAsync(() => db.doc('tr_bookings/$code').set(ticket(status: 'open')));
    await frames(tester);
    await tapKey(tester, 'tr_rebook');
    await idle(tester);
    expect(opened, hasLength(2));
    expect([opened.last.page, opened.last.headers, opened.last.barTitle], [Uri.parse('https://spideli.com/travel/my-tickets/$code/change'), bearer, 'Rebook']);
    // A missed ticket rebooks too.
    await tester.runAsync(() => db.doc('tr_bookings/$code').set(ticket(at: now.subtract(const Duration(days: 1)))));
    await frames(tester);
    await tapKey(tester, 'tr_rebook');
    await idle(tester);
    expect(opened, hasLength(3));
    expect(opened.last.page, Uri.parse('https://spideli.com/travel/my-tickets/$code/change'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the booking\'s toast shows once, after the first frame, and never again when the ticket changes', (tester) async {
    EasyLoading.instance.displayDuration = const Duration(seconds: 2);
    int shown = 0;
    EasyLoading.addStatusCallback((s) {
      if (s == EasyLoadingStatus.show) shown++;
    });
    const String toast = 'Your ticket is booked. Show its QR code at boarding.';
    await open(tester, toast: toast, settle: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(toast), findsOneWidget);
    expect(shown, 1);
    await tester.runAsync(() => db.doc('tr_bookings/$code').update({'paidTotal': 13000}));
    await frames(tester, 30);
    expect(find.text(toast), findsNothing);
    expect(shown, 1, reason: 'once');
    await idle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('each confirmed ticket is kept on the phone (the customer\'s own, without phones)', (tester) async {
    expect(TrService.cachedTicket(code), isNull);
    await open(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    final TrBooking? copy = TrService.cachedTicket(code);
    expect(copy?.code, code);
    expect(copy?.seatNumbers, [7, 8]);
    expect(Preferences.getString(TrService.copyKey(code)), isNot(contains('600000001')));
    await tester.runAsync(() => db.doc('tr_bookings/$code').update({'status': 'open'}));
    await frames(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(TrService.cachedTicket(code)?.status, 'open', reason: 'the last confirmed copy');
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline: the stream fails, the copy kept shows with "Saved copy — you are offline", no buttons; Retry reads again', (tester) async {
    await tester.runAsync(() => TrService.saveTicketCopy(mine()));
    TravelTicketScreen.ticketSource = (String c, {bool confirmed = false}) => Stream<TrBooking?>.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
    await open(tester);
    expect(inKey('tr_ticket_offline', find.text('Saved copy — you are offline')), findsOneWidget);
    expect(chip(tester), 'Booked');
    expect(tester.widget<QrImageView>(find.byType(QrImageView)).key, const ValueKey('tr-qr:$code'));
    expect([key('tr_seat:7'), key('tr_seat:8')], everyElement(findsOneWidget));
    expect(buttons(), isEmpty, reason: 'the actions need the server');
    // Back online.
    TravelTicketScreen.ticketSource = TrService.watchTicket;
    await tester.tap(inKey('tr_ticket_offline', find.text('Retry')));
    await frames(tester);
    expect(key('tr_ticket_offline'), findsNothing);
    expect(buttons(), ['tr_change', 'tr_cancel']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline: no answer for a while, or none, shows the copy; without a copy the error or "not available"', (tester) async {
    await tester.runAsync(() => TrService.saveTicketCopy(mine()));
    final StreamController<TrBooking?> silent = StreamController<TrBooking?>.broadcast();
    addTearDown(silent.close);
    TravelTicketScreen.ticketSource = (String c, {bool confirmed = false}) => silent.stream;
    TravelTicketScreen.copyAfter = const Duration(seconds: 1);
    await open(tester, settle: false);
    await tester.pump();
    expect(key('tr_ticket_loading'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(key('tr_ticket_offline'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);

    // The stream says nothing is there (offline, not in Firestore's cache):
    // the server confirms nothing offline.
    TravelTicketScreen.ticketSource = (String c, {bool confirmed = false}) => confirmed ? const Stream<TrBooking?>.empty() : Stream<TrBooking?>.value(null);
    await open(tester);
    expect(key('tr_ticket_offline'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);

    // No copy: the error with Retry, or "not available"; nothing else.
    await tester.runAsync(() => Preferences.clearKeyData(TrService.copyKey(code)));
    TravelTicketScreen.ticketSource = (String c, {bool confirmed = false}) => Stream<TrBooking?>.error(StateError('offline'));
    await open(tester);
    expect(key('tr_ticket_error'), findsOneWidget);
    expect(find.text('Could not load this ticket. Check your connection and try again.'), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
    TravelTicketScreen.ticketSource = (String c, {bool confirmed = false}) => Stream<TrBooking?>.value(null);
    await open(tester);
    expect(find.text('This ticket is not available.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a copy kept, then the server says the ticket is gone or not mine: the copy and its QR code go', (tester) async {
    await tester.runAsync(() => TrService.saveTicketCopy(mine()));
    final StreamController<TrBooking?> page = StreamController<TrBooking?>.broadcast();
    final StreamController<TrBooking?> server = StreamController<TrBooking?>.broadcast();
    addTearDown(page.close);
    addTearDown(server.close);
    TravelTicketScreen.ticketSource = (String c, {bool confirmed = false}) => confirmed ? server.stream : page.stream;
    await open(tester);
    // Offline first: the cache has nothing, the copy shows.
    page.add(null);
    await frames(tester);
    expect(key('tr_ticket_offline'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    // Back online: the server answers none (deleted, or another account's now).
    server.add(null);
    await frames(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await frames(tester);
    expect(find.byType(QrImageView), findsNothing);
    expect(key('tr_ticket_offline'), findsNothing);
    expect(find.text('This ticket is not available.'), findsOneWidget);
    expect(TrService.cachedTicket(code), isNull, reason: 'the stale copy is removed');
    expect(TrService.savedCodes(), isNot(contains(code)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline: another customer\'s copy on the phone is never shown', (tester) async {
    // A copy left by another account signed in before on this phone.
    await Preferences.setString(TrService.copyKey(code), jsonEncode(TrBooking.fromJson(ticket(customer: 'bob', company: 'Bob Lines'), id: code).toCache(savedAt: now)));
    await Preferences.setString(TrService.copiesKey, jsonEncode([code]));
    TravelTicketScreen.ticketSource = (String c, {bool confirmed = false}) => Stream<TrBooking?>.error(StateError('offline'));
    await open(tester);
    expect(key('tr_ticket_error'), findsOneWidget);
    expect(key('tr_ticket_offline'), findsNothing);
    expect(textWith('Bob Lines'), findsNothing);
    expect(textWith('Seat'), findsNothing);
    TravelTicketScreen.ticketSource = (String c, {bool confirmed = false}) => Stream<TrBooking?>.value(null);
    await open(tester);
    expect(find.text('This ticket is not available.'), findsOneWidget);
    expect(textWith('Bob Lines'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('F65: a paid ticket ends with Spideli\'s signature, under its changes; nothing while it is off', (tester) async {
    ReceiptSignature.db = () => db;
    ReceiptSignature.last = ReceiptSignature.none;
    addTearDown(() {
      ReceiptSignature.db = () => FirebaseFirestore.instance;
      ReceiptSignature.last = ReceiptSignature.none;
    });
    await tester.runAsync(() => db.doc('tr_bookings/$code').set(ticket(history: [
          {'kind': 'reschedule', 'at': Timestamp.fromDate(DateTime(2026, 12, 18, 9)), 'toLabel': 'Yaounde → Douala, 23 Dec 2026 07:00', 'fee': 500, 'diff': 0},
        ])));
    await tester.runAsync(() => db.doc(ReceiptSignature.path).set({'enabled': true, 'name': 'Spideli SA', 'title': 'Direction'}));
    await open(tester);
    expect(find.byType(ReceiptSignatureBlock), findsOneWidget);
    expect(find.text('Spideli SA', skipOffstage: false), findsOneWidget);
    expect(find.text('Direction', skipOffstage: false), findsOneWidget);
    final double bottomOfRest = [
      for (final String k in ['tr_ticket_details', 'tr_ticket_history']) tester.getRect(key(k)).bottom,
    ].reduce((a, b) => a > b ? a : b);
    expect(tester.getRect(find.text('Spideli SA')).top, greaterThan(bottomOfRest), reason: 'at the bottom');
    expect(tester.getRect(find.text('Spideli SA')).right, closeTo(tester.getRect(key('tr_ticket_details')).right, 1), reason: 'right-aligned');
    await tester.runAsync(() => db.doc(ReceiptSignature.path).set({'enabled': false, 'name': 'Spideli SA', 'title': 'Direction'}));
    await frames(tester);
    expect(find.text('Spideli SA', skipOffstage: false), findsNothing);
  });

  testWidgets('a push\'s code that is unknown, bad or another customer\'s: "This ticket is not available.", no error toast', (tester) async {
    int shown = 0;
    EasyLoading.addStatusCallback((s) {
      if (s == EasyLoadingStatus.show) shown++;
    });
    await tester.runAsync(() => db.doc('tr_bookings/TRV-BOBBOB').set({...ticket(customer: 'bob', company: 'Bob Lines'), 'code': 'TRV-BOBBOB'}));
    for (final String c in [
      'TRV-ZZZZZZ',
      PushTap.docId({'type': 'tr_ticket_booked', 'bookingId': 'TRV-bad/../users'}, 'bookingId'),
      'TRV-bad/../users',
      'TRV-BOBBOB',
    ]) {
      await open(tester, ticketCode: c);
      expect(key('tr_ticket_not_available'), findsOneWidget, reason: c);
      expect(find.text('This ticket is not available.'), findsOneWidget, reason: c);
      expect(find.byType(QrImageView), findsNothing, reason: c);
      expect(textWith('Bob Lines'), findsNothing, reason: c);
    }
    expect(shown, 0, reason: 'no toast');
    expect(TrService.cachedTicket('TRV-BOBBOB'), isNull, reason: 'never kept');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a guest: the Log in state, nothing read', (tester) async {
    TrService.uidSource = () => '';
    Constant.userModel = null;
    await open(tester);
    expect(key('tr_guest'), findsOneWidget);
    expect(find.text('Log in to book a bus ticket.'), findsOneWidget);
    expect(find.text('Log In'), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('French: the state, the seats, the note, the buttons and the words of the QR code', (tester) async {
    await open(tester, locale: const Locale('fr', 'FR'));
    expect(chip(tester), frFR['tr_state_booked']);
    expect(find.text('Place 7'), findsOneWidget);
    expect(find.text(frFR['Show this code at boarding']!), findsOneWidget);
    expect(find.text(frFR['Change the departure']!), findsOneWidget);
    expect(find.text(frFR['Cancel the ticket']!), findsOneWidget);
    expect(textWith('Valable jusqu'), findsOneWidget);
    expect(inKey('tr_ticket_details', find.text(frFR['tr_passengers']!)), findsOneWidget);
    await tester.runAsync(() => db.doc('tr_bookings/$code').set(ticket(status: 'open')));
    await frames(tester);
    expect(chip(tester), frFR['tr_state_cancelled']);
    expect(find.text(frFR['This ticket was cancelled: rebook it on another departure until the end of its validity.']!), findsOneWidget);
    expect(find.text(frFR['Rebook']!), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic in dark: right to left, the company and the state start on the right', (tester) async {
    await open(tester, locale: const Locale('ar', 'AR'), dark: true);
    final BuildContext card = tester.element(key('tr_ticket_card'));
    expect(Directionality.of(card), TextDirection.rtl);
    expect(Theme.of(card).brightness, Brightness.dark);
    expect(chip(tester), arAR['tr_state_booked']);
    expect(find.text(arAR['Seat @n']!.replaceAll('@n', '7')), findsOneWidget);
    expect(find.text(arAR['Show this code at boarding']!), findsOneWidget);
    expect(tester.getRect(key('tr_ticket_company')).right, greaterThan(300), reason: 'starts on the right');
    // The code stays left to right.
    expect(tester.widget<SelectableText>(find.byKey(const ValueKey('tr-ticket-code'))).data, code);
    expect(tester.takeException(), isNull);
  });

  // 320 dp at 1.3x text with the test font (letters 1em wide).
  for (final (String name, Locale locale, bool dark) in [
    ('English', const Locale('en', 'US'), false),
    ('French', const Locale('fr', 'FR'), false),
    ('Arabic, dark', const Locale('ar', 'AR'), true),
  ]) {
    testWidgets('320 dp at 1.3x text, $name: a booked ticket with changes, a missed one and the offline copy fit', (tester) async {
      await tester.runAsync(() => db.doc('tr_bookings/$code').set(ticket(history: [
            {'kind': 'reschedule', 'at': Timestamp.fromDate(DateTime(2026, 12, 18, 9)), 'toLabel': 'Yaounde → Douala, 22 Dec 2026 15:30', 'fee': 500},
          ])));
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      expect(trouble(tester), isEmpty);
      expect(find.byType(QrImageView), findsOneWidget);
      await paintAll(tester);
      await tester.runAsync(() => db.doc('tr_bookings/$code').set(ticket(at: now.subtract(const Duration(days: 2)))));
      await frames(tester);
      expect(key('tr_ticket_note'), findsOneWidget);
      await paintAll(tester);
      TravelTicketScreen.ticketSource = (String c, {bool confirmed = false}) => Stream<TrBooking?>.error(StateError('offline'));
      await open(tester, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
      expect(key('tr_ticket_offline'), findsOneWidget);
      await paintAll(tester);
    });
  }

  // Then with the app's font and its real letter widths. Last in the file.
  for (final (String name, Locale locale, bool dark) in [
    ('French, dark', const Locale('fr', 'FR'), true),
    ('Arabic', const Locale('ar', 'AR'), false),
  ]) {
    testWidgets('320 dp at 1.3x text with the app\'s font, $name: nothing overflows, no word cut, the QR code whole', (tester) async {
      await tester.runAsync(() async {
        final FontLoader font = FontLoader(AppThemeData.fontFamily);
        for (final String weight in ['regular', 'medium', 'semi_bold', 'bold']) {
          font.addFont(Future.value(ByteData.sublistView(File('assets/fonts/essential_sans_$weight.otf').readAsBytesSync())));
        }
        await font.load();
      });
      await db.doc('tr_bookings/$code').set(ticket(history: [
        {'kind': 'rebook', 'at': Timestamp.fromDate(DateTime(2026, 12, 18, 9)), 'toLabel': 'Yaounde → Douala, 23 Dec 2026 07:00', 'fee': 1000},
      ]));
      await db.doc('tr_bookings/TRV-CCCCCC').set({...ticket(status: 'open'), 'code': 'TRV-CCCCCC'});
      for (final String c in [code, 'TRV-CCCCCC']) {
        await open(tester, ticketCode: c, locale: locale, dark: dark, size: const Size(320, 640), textScale: 1.3);
        expect(trouble(tester), isEmpty);
        final List<String> cut = [
          for (final Element e in find.byType(RichText).evaluate())
            if ((e.renderObject! as RenderParagraph).didExceedMaxLines) (e.widget as RichText).text.toPlainText(),
        ];
        expect(cut, isEmpty, reason: '$name, $c');
        final Rect qr = tester.getRect(find.byType(QrImageView));
        expect([qr.left >= 0, qr.right <= 320], [true, true], reason: 'the QR code whole');
        await paintAll(tester);
      }
    });
  }
}
