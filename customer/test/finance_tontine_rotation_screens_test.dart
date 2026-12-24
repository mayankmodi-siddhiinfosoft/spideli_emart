// Client point 69 on the screens: the creation form of a tontine with a pot
// and fewer members than cycles (the client's 3 members, a pot of 3,000 over
// 12 months), and the tontine's page before and after it starts.
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/tontine_screens.dart';
import 'package:customer/service/finance_account_marks.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final settings = <String, dynamic>{
    'currencies': ['XAF'],
    'frequencies': ['monthly'],
    'paymentMethods': ['wallet'],
    'payoutOrderMethods': ['fixed'],
    'minMembers': 2,
    'maxMembers': 30,
    'minContribution': {'XAF': 1000},
    'pot': {'enabled': true, 'maxCycles': 24},
  };

  Widget host(Widget home, {Locale locale = const Locale('en', 'US'), bool dark = false}) => GetMaterialApp(
        theme: dark ? DsTheme.dark() : DsTheme.light(),
        translationsKeys: {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
        locale: locale,
        builder: EasyLoading.init(
          builder: (context, child) => Directionality(textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr, child: child!),
        ),
        home: home,
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(900, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(Get.reset);
  }

  String money(int amount) => FinanceMoney.format(amount, 'XAF');

  group('the creation form', () {
    final cfg = TontineConfig.parse(settings)!;
    Finder fieldOf(String label) => find.descendant(of: find.byWidgetPredicate((w) => w is DsTextField && w.label == label.tr), matching: find.byType(TextField));
    Finder potField() => find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField));
    // The row under Pot and Duration (the plan and the summary repeat it below).
    String amount(WidgetTester tester) => tester.widget<FinRow>(find.byWidgetPredicate((w) => w is FinRow && w.label == 'Amount per member, per cycle'.tr).first).value;

    Future<void> open(WidgetTester tester, {Locale locale = const Locale('en', 'US'), TontineConfig? config, bool dark = false}) async {
      tall(tester);
      SharedPreferences.setMockInitialValues({});
      EasyLoading.instance.animationDuration = Duration.zero;
      await tester.pumpWidget(host(TontineFormScreen(config: config ?? cfg), locale: locale, dark: dark));
      await settle(tester);
    }

    Future<void> type(WidgetTester tester, Finder field, String text) async {
      await tester.enterText(field, text);
      await tester.pump();
    }

    Future<void> fill(WidgetTester tester, {required String pot, required String duration, required String members}) async {
      await type(tester, potField(), pot);
      await type(tester, fieldOf('Duration (number of cycles)'), duration);
      await type(tester, fieldOf('Number of members'), members);
    }

    testWidgets('the client\'s case: 3 members, 3,000 over 12 months: 1,000 each, 4 times each, no refusal', (tester) async {
      await open(tester);
      await fill(tester, pot: '3000', duration: '12', members: '');
      expect(amount(tester), '-', reason: 'never pot / duration (250) before the members are known');
      expect(find.textContaining(' rounds: each member receives '), findsNothing);
      await type(tester, fieldOf('Number of members'), '3');
      expect(amount(tester), money(1000));
      // F69 §4.4: the plan under the amount, in the spec's words.
      expect(find.text('3 members · 12 cycles · 4 rounds: each member receives ${money(3000)} 4 times'), findsOneWidget);
      expect(find.textContaining('members are needed for'), findsNothing, reason: 'the refusal the client saw');
      expect(find.textContaining('With more cycles than members'), findsNothing);
      // The plan: one beneficiary a cycle and the fund 0 after each; every place before the start.
      expect(find.text(money(0)), findsNWidgets(12));
      expect(find.text('All 3 members must have joined before the tontine starts.'), findsOneWidget);
      expect(find.text(TontinePlan.soleAdminTurns.replaceAll('@k', '4')), findsOneWidget);
      // Over 6 months: 2 times each, still 1,000.
      await type(tester, fieldOf('Duration (number of cycles)'), '6');
      expect((amount(tester), find.text('3 members · 6 cycles · 2 rounds: each member receives ${money(3000)} 2 times').evaluate().length), (money(1000), 1));
    });

    testWidgets('the contribution waits for a valid number of members: never pot / duration first', (tester) async {
      // A minimum of 250, so 3,000 / 12 would be accepted on its own.
      await open(tester, config: TontineConfig.parse({...settings, 'minContribution': {'XAF': 250}}));
      await fill(tester, pot: '3000', duration: '12', members: '');
      expect(amount(tester), '-', reason: 'not 250, then 1,000 once 3 members are typed');
      await type(tester, fieldOf('Number of members'), '31');
      expect(amount(tester), '-', reason: 'above the maximum');
      await type(tester, fieldOf('Number of members'), '3');
      expect(amount(tester), money(1000));
      await type(tester, fieldOf('Number of members'), '12');
      expect(amount(tester), money(250), reason: 'one member a cycle: as F31');
      expect(find.textContaining(' rounds: each member receives '), findsNothing);
    });

    testWidgets('members that cannot share the cycles in whole rounds, a pot they cannot divide: said where, with the nearest pots', (tester) async {
      await open(tester);
      await fill(tester, pot: '3000', duration: '12', members: '5');
      // F69 §4.3, in the spec's words, with the cycles 5 members allow (pot.maxCycles 24).
      expect(find.text('With more cycles than members, the duration must be a multiple of the number of members (e.g. 5 members: 5, 10, 15 or 20 cycles).'), findsOneWidget);
      // 10 cycles are 2 rounds of 5 (a pot of 5,000: 1,000 each, the region's minimum).
      await type(tester, fieldOf('Duration (number of cycles)'), '10');
      await type(tester, potField(), '5000');
      expect(find.textContaining('With more cycles than members'), findsNothing);
      expect(amount(tester), money(1000));
      expect(find.text('5 members · 10 cycles · 2 rounds: each member receives ${money(5000)} 2 times'), findsOneWidget);
      await type(tester, potField(), '3000');
      await type(tester, fieldOf('Duration (number of cycles)'), '12');
      expect(amount(tester), '-');
      await type(tester, fieldOf('Number of members'), '3');
      await type(tester, potField(), '3500');
      expect(find.text(TontinePlan.notDivisibleByMembers), findsOneWidget);
      expect(amount(tester), '-');
      expect((find.text(money(3498)).evaluate().length, find.text(money(3501)).evaluate().length), (1, 1));
      await tester.tap(find.text(money(3501)));
      await tester.pump();
      expect(amount(tester), money(1167));
      expect(find.text(TontinePlan.notDivisibleByMembers), findsNothing);
    });

    testWidgets('at least one member per cycle: as before (18 members, 1,200,000 over 12 months: 100,000)', (tester) async {
      await open(tester);
      await fill(tester, pot: '1200000', duration: '12', members: '18');
      expect(amount(tester), money(100000));
      expect(find.textContaining(' rounds: each member receives '), findsNothing);
      expect(find.text('With 18 members. The plan is made again with the members present at the start.'), findsOneWidget);
      expect(find.textContaining('Spideli approves each of your'), findsNothing);
    });

    testWidgets('in French, as the client sees it', (tester) async {
      await open(tester, locale: const Locale('fr', 'FR'));
      await fill(tester, pot: '3000', duration: '12', members: '3');
      expect(find.text('Montant par membre, par cycle'), findsWidgets);
      expect(amount(tester), money(1000));
      expect(find.text('3 membres · 12 cycles · 4 tours : chaque membre reçoit ${money(3000)} 4 fois'), findsOneWidget);
      expect(find.text('Les 3 membres doivent avoir rejoint la tontine avant son démarrage.'), findsOneWidget);
      // Section titles are drawn in capitals.
      expect((find.text('PLAN').evaluate().length, find.text('FORFAIT').evaluate().length), (1, 0), reason: 'the plan section, not a subscription');
      expect(find.text('Fonds après'), findsOneWidget);
      await type(tester, fieldOf('Number of members'), '5');
      expect(find.text('Avec plus de cycles que de membres, la durée doit être un multiple du nombre de membres (ex. 5 membres : 5, 10, 15 ou 20 cycles).'), findsOneWidget);
    });

    testWidgets('in Arabic (right to left), dark theme: the same, nothing cut', (tester) async {
      await open(tester, locale: const Locale('ar', 'AR'), dark: true);
      await fill(tester, pot: '3000', duration: '12', members: '3');
      expect(amount(tester), money(1000));
      expect(find.text('الأعضاء: 3 · الدورات: 12 · الجولات: 4 — يستلم كل عضو ${money(3000)}، عدد المرات: 4'), findsOneWidget);
      expect(find.text('يجب أن ينضم جميع الأعضاء الـ3 قبل بدء التونتين.'), findsOneWidget);
      expect(find.textContaining('توافق Spideli على كل دفعة من دفعاتك الـ4.'), findsOneWidget, reason: 'the only administrator notice, in Arabic');
      expect(find.textContaining('Each member'), findsNothing);
      await type(tester, fieldOf('Number of members'), '5');
      expect(find.text('عندما تكون الدورات أكثر من الأعضاء، يجب أن تكون المدة من مضاعفات عدد الأعضاء (مثال: لعدد أعضاء 5، عدد الدورات 5, 10, 15 أو 20).'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'no overflow');
    });
  });

  group('the tontine page', () {
    late FakeFirebaseFirestore real;

    // The client's tontine: A created it, B and C joined; 1,000 each a month, the pot of 3,000 over 12 months.
    Map<String, dynamic> tontineDoc([Map<String, dynamic> extra = const {}]) => {
          'id': 't1',
          'name': 'Family',
          'currency': 'XAF',
          'contributionAmount': 1000,
          'potAmount': 3000,
          'durationCycles': 12,
          'frequency': 'monthly',
          'membersLimit': 3,
          'payoutOrderMethod': 'fixed',
          'status': 'forming',
          'currentCycle': 0,
          'type': 'group',
          'adminIds': ['a'],
          'memberIds': ['a', 'b', 'c'],
          'createdBy': 'a',
          'regionId': 'yde',
          'commissionPercent': 0,
          'startDate': Timestamp.fromDate(DateTime(2027, 1, 10)),
          ...extra,
        };
    const names = {'a': 'Awa', 'b': 'Bea', 'c': 'Cyr'};

    void as(String uid) {
      FinanceService.debugUid = uid;
      FinanceGroupService.debugUid = uid;
      TransactionGuard.uid = () => uid;
      FinanceRegion.uidSource = () => uid;
    }

    Future<void> open(WidgetTester tester, {Locale locale = const Locale('en', 'US'), bool dark = false}) async {
      tall(tester);
      await tester.pumpWidget(host(const TontineScreen(tontineId: 't1'), locale: locale, dark: dark));
      await settle(tester);
    }

    Future<void> started() async {
      await real.doc('tontines/t1').update({'status': 'active', 'currentCycle': 1, 'nextDueAt': Timestamp.fromDate(DateTime(2027, 1, 10)), 'startedAt': Timestamp.now()});
      for (int k = 1; k <= 12; k++) {
        final String uid = ['a', 'b', 'c'][(k - 1) % 3];
        await real.doc('tontine_cycles/t1_$k').set({
          'id': 't1_$k',
          'tontineId': 't1',
          'number': k,
          'dueDate': Timestamp.fromDate(DateTime(2027, k, 10)),
          'beneficiaryUserId': uid,
          'beneficiaryUserIds': [uid],
          'expectedAmount': 3000,
          'collectedAmount': 0,
          'currency': 'XAF',
          'status': k == 1 ? 'collecting' : 'upcoming',
        });
      }
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      TransactionGuard.reset();
      EasyLoading.instance.animationDuration = Duration.zero;
      real = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = real;
      FinanceService.debugDb = real;
      FinanceGroupService.debugDb = real;
      FinancePaymentService.debugDb = real;
      FinancePeople.debugDb = real;
      FinancePeople.reset();
      FinanceMarks.reset();
      TransactionGuard.db = () => real;
      NetworkMonitor.probe = () async => true;
      as('a');
      for (final uid in names.keys) {
        await real.doc('users/$uid').set({'id': uid, 'regionIds': ['yde']});
      }
      Constant.userModel = UserModel(id: 'a', regionIds: ['yde']);
      await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await real.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
      await real.doc('finance_settings/yde_tontines').set({...settings, 'regionId': 'yde', 'module': 'tontines'});
      await RegionService.ensureLoaded(force: true);
      await FinanceRegion.choose('yde');
      await real.doc('tontines/t1').set(tontineDoc());
      for (final (i, uid) in names.keys.indexed) {
        await real.doc('tontine_members/t1_$uid').set({
          'id': 't1_$uid',
          'tontineId': 't1',
          'userId': uid,
          'displayName': names[uid],
          'status': 'active',
          'role': uid == 'a' ? 'admin' : 'member',
          'payoutPosition': i + 1,
        });
      }
      await real.doc('financial_accounts/tontine_t1').set({'id': 'tontine_t1', 'kind': 'tontine_pot', 'refId': 't1', 'currency': 'XAF', 'balance': 0, 'status': 'active'});
    });

    tearDown(() {
      FinanceService.debugUid = null;
      FinanceService.debugDb = null;
      FinanceGroupService.debugDb = null;
      FinanceGroupService.debugUid = null;
      FinancePaymentService.debugDb = null;
      FinancePeople.debugDb = null;
      FinancePeople.reset();
      FinanceMarks.reset();
      TransactionGuard.reset();
      Constant.userModel = null;
    });

    testWidgets('before the start: one member a cycle, 4 turns each; the only administrator is told Spideli approves each of their turns', (tester) async {
      await open(tester);
      expect(find.text(TontinePlan.soleAdminTurns.replaceAll('@k', '4')), findsOneWidget);
      expect(find.text('Each member receives the pot 4 times.'), findsOneWidget);
      expect(find.text('1 member'), findsNWidgets(12), reason: 'the schedule before the start');
      expect(find.text('Start the tontine'), findsOneWidget);
      // With B as a second administrator, B approves A's turns: no notice.
      await real.doc('tontines/t1').update({'adminIds': ['a', 'b']});
      await settle(tester);
      expect(find.textContaining('Spideli approves each of your'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('before the start, a place empty: every member must have joined (the places, not the cycles)', (tester) async {
      await real.doc('tontines/t1').update({'memberIds': ['a', 'b']});
      await real.doc('tontine_members/t1_c').update({'status': 'invited'});
      await open(tester);
      expect(find.text('All 3 members must have joined before the tontine starts.'), findsOneWidget);
      expect(find.textContaining('12 members'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('started: the schedule names each cycle\'s beneficiary; B receives in cycles 2, 5, 8 and 11', (tester) async {
      as('b');
      await started();
      // A penalty B would owe to themself is never shown.
      await real.doc('tontine_penalties/t1_2_b_b').set({
        'id': 't1_2_b_b',
        'tontineId': 't1',
        'tontineName': 'Family',
        'cycleId': 't1_2',
        'cycleNumber': 2,
        'userId': 'b',
        'beneficiaryUserId': 'b',
        'regionId': 'yde',
        'currency': 'XAF',
        'amount': 500,
        'status': 'owed',
      });
      await open(tester);
      expect(find.text('You receive in cycles 2, 5, 8, 11'), findsOneWidget);
      final schedule = [
        for (final r in tester.widgetList<FinRow>(find.byType(FinRow)))
          if (RegExp(r'^Cycle \d+ · ').hasMatch(r.label)) r.value,
      ];
      expect(schedule, [for (int k = 0; k < 12; k++) ['Awa', 'You', 'Cyr'][k % 3]]);
      expect(find.text('Late contribution penalties'), findsNothing);
      expect(find.textContaining('Spideli approves each of your'), findsNothing, reason: 'B is not an administrator');
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('started, in French', (tester) async {
      as('b');
      await started();
      await open(tester, locale: const Locale('fr', 'FR'));
      expect(find.text('Vous recevez aux cycles 2, 5, 8, 11'), findsOneWidget);
      expect(find.text('Chaque membre reçoit la cagnotte 4 fois.'), findsOneWidget);
      // The schedule's title is the noun, not the verb "Planifier" (23 Dec 2026).
      expect(find.text('ÉCHÉANCIER'), findsOneWidget);
      expect(find.text('PLANIFIER'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('started, in Arabic (right to left), dark theme', (tester) async {
      as('b');
      await started();
      await open(tester, locale: const Locale('ar', 'AR'), dark: true);
      expect(find.text('تستلم في الدورات 2, 5, 8, 11'), findsOneWidget);
      expect(find.text('عدد مرات استلام كل عضو للحصيلة: 4.'), findsOneWidget);
      expect(find.text('الجدول الزمني'), findsOneWidget);
      expect(find.text('جدولة'), findsNothing);
      expect(tester.takeException(), isNull, reason: 'no overflow');
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
