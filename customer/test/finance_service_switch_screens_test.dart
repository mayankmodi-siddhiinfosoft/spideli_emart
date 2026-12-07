// F36 (APP-SPEC-F36-SERVICES-ON-OFF) on the screens: a service the admin
// switched off stays visible, greyed with "Not available" and tappable; a tap
// that can only start something new says why instead of opening; a service
// with records opens with the notice at the top; intelligence (no money) is
// off as a whole. The admin's words are shown as written, in every language,
// and everything follows the switch live. Small phones, large text, Arabic.
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/coach_screens.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/fin_kit.dart';
import 'package:customer/screen_ui/finance/finance_dashboard_screen.dart';
import 'package:customer/screen_ui/finance/finance_service_switch.dart';
import 'package:customer/screen_ui/finance/intelligence_screens.dart';
import 'package:customer/service/finance_intel_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _home = 'yaounde';
const String _other = 'douala';

/// The standard text (spec section 3.2) and "Not available", with the
/// translations proposed for the language files.
const String _standard = 'This service is not available at the moment.';
const String _fr = 'Ce service n\'est pas disponible pour le moment.';
const String _ar = 'هذه الخدمة غير متاحة حاليًا.';
const Map<String, String> _newFr = {_standard: _fr, 'Not available': 'Non disponible'};
const Map<String, String> _newAr = {_standard: _ar, 'Not available': 'غير متاح'};

/// What an admin wrote, in the region's language: shown exactly so.
const String _admin = 'Tontines : retour le 15 janvier. Back on 15 January.';

void main() {
  late FakeFirebaseFirestore real;

  Widget host(Widget home, {Locale locale = const Locale('en', 'US'), double scale = 1}) => GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: {
          'en_US': enUS,
          'fr_FR': {...frFR, ..._newFr},
          'ar_AR': {...arAR, ..._newAr},
        },
        locale: locale,
        builder: EasyLoading.init(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: Directionality(textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr, child: child!),
          ),
        ),
        home: home,
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The toast is gone (its 5 seconds), so no timer is left at the end.
  Future<void> toastGone(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
  }

  void sized(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
  }

  Future<void> switchOff(String module, {String region = _home, String? message}) => real.doc('finance_settings/${region}_$module').set({
        'regionId': region,
        'module': module,
        'enabled': false,
        'disabledMessage': message ?? '',
        'serviceChangedAt': DateTime(2026, 12, 4),
        'serviceChangedBy': 'admin:1',
      });

  Future<void> switchOn(String module, {String region = _home}) => real.doc('finance_settings/${region}_$module').set({'regionId': region, 'module': module, 'enabled': true});

  /// The switches are read live, as while the Finance dashboard is open.
  void live() {
    FinanceRegion.retain();
    addTearDown(FinanceRegion.release);
  }

  Finder text(String s) => find.text(s, findRichText: true);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    TransactionGuard.reset();
    EasyLoading.instance.animationDuration = Duration.zero;
    real = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = real;
    FinanceIntelService.debugDb = real;
    FinanceService.debugUid = 'me';
    FinanceService.debugDb = real;
    TransactionGuard.db = () => real;
    TransactionGuard.uid = () => 'me';
    NetworkMonitor.probe = () async => true;
    FinanceRegion.uidSource = () => 'me';
    await real.doc('users/me').set({'id': 'me', 'regionIds': [_home]});
    Constant.userModel = UserModel(id: 'me', regionIds: [_home]);
    await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
    for (final (id, name) in [(_home, 'Yaounde'), (_other, 'Douala')]) {
      await real.doc('regions/$id').set({'id': id, 'name': name, 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
    }
    await RegionService.ensureLoaded(force: true);
    await FinanceRegion.choose(_home);
  });

  tearDown(() {
    FinanceIntelService.debugDb = null;
    FinanceService.debugUid = null;
    FinanceService.debugDb = null;
    TransactionGuard.reset();
    Constant.userModel = null;
  });

  testWidgets('Services tab: each switched-off service greyed with "Not available", tappable; the others as usual; live', (tester) async {
    sized(tester, const Size(420, 1400));
    live();
    await switchOff(FinanceModules.tontines);
    await switchOff(FinanceModules.cards, message: _admin);
    await switchOff(FinanceModules.lending, region: _other);
    await tester.pumpWidget(host(const FinanceServicesTab()));
    await settle(tester);
    expect(text('Not available'), findsNWidgets(2), reason: 'tontines and cards; lending is off in another region only');
    expect(text('Save in a group and take turns receiving the pot'), findsNothing);
    expect(text('Create cards for online payments and manage them'), findsNothing);
    expect(text('Borrow from your groups, with your credit score'), findsOneWidget);
    expect(text('Tontine'), findsOneWidget, reason: 'still visible');
    expect(text(_admin), findsNothing, reason: 'the words are for the tap and the notice');

    await switchOn(FinanceModules.tontines);
    await settle(tester);
    expect(text('Not available'), findsOneWidget);
    expect(text('Save in a group and take turns receiving the pot'), findsOneWidget);
  });

  testWidgets('a greyed tile stays a button that opens its service', (tester) async {
    sized(tester, const Size(420, 900));
    int opened = 0;
    await tester.pumpWidget(host(Scaffold(
      body: FinServiceGroup(title: 'Save and invest', accent: FinAccent.save, services: [
        FinService(Icons.groups_2_outlined, 'Tontine', 'Save in a group', () => opened++, off: true),
        FinService(Icons.savings_outlined, 'Collective savings', 'Save towards a goal', () => opened++),
      ]),
    )));
    await settle(tester);
    expect(text('Not available'), findsOneWidget);
    await tester.tap(text('Tontine'));
    await tester.tap(text('Not available'));
    expect(opened, 2);
  });

  testWidgets('round actions: Add money and Send say why instead of opening (the words as written); Withdraw is never greyed', (tester) async {
    sized(tester, const Size(420, 900));
    live();
    await switchOff(FinanceModules.wallet);
    await switchOff(FinanceModules.transfers, message: _admin);
    final opened = <String>[];
    await tester.pumpWidget(host(
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: FinanceServiceStates(
            builder: (context, states) => FinActions(actions: [
              FinAction(Icons.add_rounded, 'Add money', FinanceServiceSwitch.newAction(states, FinanceModules.wallet, () => opened.add('add')),
                  off: FinanceServiceSwitch.isOff(states, FinanceModules.wallet)),
              FinAction(Icons.north_east_rounded, 'Send', FinanceServiceSwitch.newAction(states, FinanceModules.transfers, () => opened.add('send')),
                  off: FinanceServiceSwitch.isOff(states, FinanceModules.transfers)),
              FinAction(Icons.south_west_rounded, 'Withdraw', () => opened.add('withdraw')),
            ]),
          ),
        ),
      ),
      locale: const Locale('fr', 'FR'),
    ));
    await settle(tester);
    expect(text('Non disponible'), findsNWidgets(2));

    await tester.tap(text('Add money'));
    await tester.pump();
    expect(text(_fr), findsOneWidget, reason: 'the standard text, in the app language');
    await toastGone(tester);

    await tester.tap(text('Send'));
    await tester.pump();
    expect(text(_admin), findsOneWidget, reason: "the admin's words, never translated");
    await toastGone(tester);

    await tester.tap(text('Withdraw'));
    expect(opened, ['withdraw']);

    // Switched on again: they open.
    await switchOn(FinanceModules.wallet);
    await settle(tester);
    expect(text('Non disponible'), findsOneWidget);
    await tester.tap(text('Add money'));
    expect(opened, ['withdraw', 'add']);
  });

  testWidgets('inside a service, a "new" button asks on tap: off says why, on opens the form', (tester) async {
    sized(tester, const Size(420, 900));
    await switchOff(FinanceModules.tontines, message: _admin);
    await tester.pumpWidget(host(Scaffold(
      body: Center(
        child: Builder(
          builder: (context) => DsButton.primary(
            label: 'Create a tontine',
            onPressed: () => FinanceServiceSwitch.openNew(FinanceModules.tontines, () => const Scaffold(body: Text('the form'))),
          ),
        ),
      ),
    )));
    await settle(tester);
    await tester.tap(text('Create a tontine'));
    await settle(tester);
    expect(text(_admin), findsOneWidget);
    expect(text('the form'), findsNothing);
    await toastGone(tester);

    await switchOn(FinanceModules.tontines);
    await tester.tap(text('Create a tontine'));
    await settle(tester);
    expect(text('the form'), findsOneWidget);
  });

  testWidgets("the notice of a service with records: its words, live; in a record's own region; nothing while on", (tester) async {
    sized(tester, const Size(420, 900));
    live();
    await tester.pumpWidget(host(
      const Scaffold(
        body: Column(children: [
          FinanceServiceNotice(FinanceModules.tontines),
          FinanceServiceNotice(FinanceModules.lending, regionId: _other),
          Text('my tontines'),
        ]),
      ),
      locale: const Locale('ar', 'AR'),
    ));
    await settle(tester);
    expect(find.byType(DsInlineAlert), findsNothing);
    expect(text('my tontines'), findsOneWidget);

    await switchOff(FinanceModules.tontines, message: _admin);
    await settle(tester);
    expect(text(_admin), findsOneWidget, reason: 'as written, in an Arabic app too');
    expect(text('my tontines'), findsOneWidget, reason: 'what the customer has stays below');

    await switchOff(FinanceModules.lending);
    await settle(tester);
    expect(find.byType(DsInlineAlert), findsOneWidget, reason: "lending is off in the customer's region, not in the loan's");
    await switchOff(FinanceModules.lending, region: _other);
    await settle(tester);
    expect(text(_ar), findsOneWidget, reason: 'the standard text, in Arabic');

    await switchOn(FinanceModules.tontines);
    await switchOn(FinanceModules.lending, region: _other);
    await settle(tester);
    expect(find.byType(DsInlineAlert), findsNothing);
  });

  testWidgets('intelligence is off as a whole: the markets say so in place of their content', (tester) async {
    sized(tester, const Size(420, 900));
    await switchOff(FinanceModules.intelligence);
    await tester.pumpWidget(host(const IntelligenceScreen(view: IntelligenceView.markets)));
    await settle(tester);
    expect(text('Not available'), findsOneWidget);
    expect(text(_standard), findsOneWidget);
    expect(text('Markets'), findsOneWidget, reason: 'the title stays');
  });

  testWidgets('a screen of intelligence follows the switch live', (tester) async {
    sized(tester, const Size(420, 900));
    live();
    await tester.pumpWidget(host(const FinanceServiceScreen(
      module: FinanceModules.intelligence,
      title: 'Markets',
      icon: Icons.insights_outlined,
      child: Scaffold(body: Text('the markets')),
    )));
    await settle(tester);
    expect(text('the markets'), findsOneWidget);
    await switchOff(FinanceModules.intelligence, message: _admin);
    await settle(tester);
    expect(text('the markets'), findsNothing);
    expect(text(_admin), findsOneWidget);
    await switchOn(FinanceModules.intelligence);
    await settle(tester);
    expect(text('the markets'), findsOneWidget);
  });

  testWidgets("AI assistant: the coach greyed; a tap opens its screen, which says the admin's words as written (French app)", (tester) async {
    sized(tester, const Size(420, 900));
    await switchOff(FinanceModules.intelligence, message: _admin);
    await tester.pumpWidget(host(const AiAssistantScreen(), locale: const Locale('fr', 'FR')));
    await settle(tester);
    expect(text('Non disponible'), findsOneWidget);
    await tester.tap(text('Non disponible'));
    await settle(tester);
    expect(find.byType(CoachScreen), findsOneWidget);
    expect(text(_admin), findsOneWidget);
    expect(text('Non disponible'), findsOneWidget, reason: "the coach's own screen (the tile is under it)");
    // Never agreed to the coach: nothing to take back, so nothing else.
    expect(find.byType(DsButton), findsNothing);
  });

  group('what the customer gave stays theirs to take back while intelligence is off', () {
    Future<void> consent(Map<String, dynamic> fields) => real.doc('coach_consents/me').set({'version': 1, 'withdrawn': false, 'shareSummary': true, ...fields});

    testWidgets('the coach: someone who agreed still reaches its settings, to stop it or delete the conversations', (tester) async {
      sized(tester, const Size(420, 900));
      await consent(const {});
      await switchOff(FinanceModules.intelligence, message: _admin);
      await tester.pumpWidget(host(const CoachScreen()));
      await settle(tester);
      expect(text(_admin), findsOneWidget);
      expect(text('New conversation'), findsNothing, reason: 'nothing new while off');
      await tester.tap(text('Coach settings'));
      await settle(tester);
      expect(text('Use my Spideli Finance totals'), findsOneWidget);
      await tester.tap(text('Stop using the coach'));
      await settle(tester);
      expect(text('Stop using the coach?'), findsOneWidget);
      expect(text('Stop'), findsOneWidget);
      expect(text('Stop and delete'), findsOneWidget);
      await tester.tap(text('Cancel'));
      await settle(tester);

      // Stopped (the server wrote it): nothing left to take back.
      await consent(const {'withdrawn': true});
      await settle(tester);
      expect(text('Coach settings'), findsNothing);
      expect(text(_admin), findsOneWidget);
    });

    testWidgets('the coach: nothing for someone who already stopped it', (tester) async {
      sized(tester, const Size(420, 900));
      await consent(const {'withdrawn': true});
      await switchOff(FinanceModules.intelligence);
      await tester.pumpWidget(host(const CoachScreen()));
      await settle(tester);
      expect(text(_standard), findsOneWidget);
      expect(text('Coach settings'), findsNothing);
    });

    Future<void> opportunity() =>
        real.doc('investment_opportunities/o1').set({'id': 'o1', 'title': 'Agro CM', 'summary': 'Cassava flour', 'currency': 'XAF', 'minTicket': 50000, 'riskLevel': 4, 'status': 'open', 'published': true});

    testWidgets("an opportunity opened from a notification: the admin's words, nothing new; an interest already shared can still be withdrawn; live", (tester) async {
      sized(tester, const Size(420, 900));
      live();
      await opportunity();
      await real.doc('opportunity_interests/o1_me').set({'opportunityId': 'o1', 'userId': 'me', 'interested': true, 'message': '', 'name': 'Awa Ndiaye', 'email': 'awa@example.com'});
      await switchOff(FinanceModules.intelligence, message: _admin);
      await tester.pumpWidget(host(const OpportunityScreen(opportunityId: 'o1')));
      await settle(tester);
      expect(text(_admin), findsOneWidget);
      expect(text('Not available'), findsOneWidget);
      expect(text('Agro CM'), findsNothing, reason: 'off as a whole');
      expect(text('I am interested'), findsNothing);
      expect(text('Not for me'), findsNothing);
      expect(text('Interest sent'), findsOneWidget, reason: 'the owner still has the name and email');

      await tester.tap(text('Withdraw my interest'));
      await settle(tester);
      await tester.tap(text('Withdraw'));
      await settle(tester);
      final answer = (await real.doc('opportunity_interests/o1_me').get()).data()!;
      expect(answer['interested'], isFalse);
      expect(answer.keys, isNot(anyOf(contains('name'), contains('email'))));
      expect(text('Interest withdrawn'), findsOneWidget);
      expect(text('Withdraw my interest'), findsNothing);
      expect(text('Interest sent'), findsNothing);
      expect(text(_admin), findsOneWidget, reason: 'still off');
      await toastGone(tester);

      // The admin switches it back on: the opportunity, and its buttons.
      await switchOn(FinanceModules.intelligence);
      await settle(tester);
      expect(text(_admin), findsNothing);
      expect(text('Agro CM'), findsOneWidget);
      expect(text('I am interested'), findsOneWidget);
      expect(text('Not for me'), findsOneWidget);
    });

    testWidgets('an opportunity never answered, or closed since: the words only', (tester) async {
      sized(tester, const Size(420, 900));
      await opportunity();
      await switchOff(FinanceModules.intelligence);
      await tester.pumpWidget(host(const OpportunityScreen(opportunityId: 'o1'), locale: const Locale('fr', 'FR')));
      await settle(tester);
      expect(text(_fr), findsOneWidget);
      expect(find.byType(DsButton), findsNothing);

      // Shared, then closed by its owner: withdrawing is refused by then, so it is not offered.
      await real.doc('opportunity_interests/o1_me').set({'opportunityId': 'o1', 'userId': 'me', 'interested': true, 'name': 'Awa Ndiaye', 'email': 'awa@example.com'});
      await real.doc('investment_opportunities/o1').update({'status': 'closed'});
      await settle(tester);
      expect(text(_fr), findsOneWidget);
      expect(find.byType(DsButton), findsNothing);
    });
  });

  group('small phones (320 x 640), text 1.5', () {
    final String longest = 'É' * 300;

    for (final locale in const [Locale('en', 'US'), Locale('ar', 'AR')]) {
      testWidgets('${locale.languageCode}: tiles, actions, the notice and an off screen never overflow', (tester) async {
        sized(tester, const Size(320, 640));
        for (final m in FinanceModules.all) {
          await switchOff(m, message: m == FinanceModules.tontines ? longest : null);
        }
        await tester.pumpWidget(host(const FinanceServicesTab(), locale: locale, scale: 1.5));
        await settle(tester);
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
        await settle(tester);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(host(
          Scaffold(
            body: ListView(padding: const EdgeInsets.all(16), children: [
              const FinanceServiceNotice(FinanceModules.tontines),
              FinanceServiceStates(
                builder: (context, states) => Column(children: [
                  Container(
                    color: FinColors.navy,
                    padding: const EdgeInsets.all(12),
                    child: FinActions(onHero: true, actions: [
                      FinAction(Icons.add_rounded, 'Add money'.tr, () {}, off: FinanceServiceSwitch.isOff(states, FinanceModules.wallet)),
                      FinAction(Icons.north_east_rounded, 'Send money'.tr, () {}, off: FinanceServiceSwitch.isOff(states, FinanceModules.transfers)),
                      FinAction(Icons.receipt_outlined, 'Pay bills'.tr, () {}, off: FinanceServiceSwitch.isOff(states, FinanceModules.bills)),
                      FinAction(Icons.south_west_rounded, 'Withdraw'.tr, () {}),
                    ]),
                  ),
                  FinActions(actions: [
                    FinAction(Icons.savings_outlined, 'Collective savings'.tr, () {}, off: FinanceServiceSwitch.isOff(states, FinanceModules.savings)),
                    FinAction(Icons.trending_up_rounded, 'Investment'.tr, () {}, off: FinanceServiceSwitch.isOff(states, FinanceModules.investments)),
                    FinAction(Icons.swap_horiz_rounded, 'Convert'.tr, () {}, off: FinanceServiceSwitch.isOff(states, FinanceModules.wallet)),
                  ]),
                ]),
              ),
            ]),
          ),
          locale: locale,
          scale: 1.5,
        ));
        await settle(tester);
        expect(text(longest), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
        await settle(tester);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(host(const IntelligenceScreen(view: IntelligenceView.funding), locale: locale, scale: 1.5));
        await settle(tester);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
