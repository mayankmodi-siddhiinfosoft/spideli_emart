// ignore_for_file: subtype_of_sealed_class
// F38 (APP-SPEC-F38-BORROWER-LOAN-TERMS) on the screens, client point 38:
// "Allow the customer requesting a loan to define for themselves the
// repayment date, the repayment interest rate, and the number of
// installments they intend to make (once, twice, etc.) to repay the loan."
//
// Where the region allows it, the request form asks the borrower's rate,
// number of installments and last repayment date in place of a duration and
// a frequency, shows what they give and has them confirmed before sending;
// voters, lenders and the guarantor read them as the borrower's proposal;
// the agreement shows the dates of a pay-out today. Anywhere else the form
// is as before. Small phones, large text, Arabic. The rules, the plans and
// the service: finance_borrower_terms_test.dart.
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/guarantor_screens.dart';
import 'package:customer/screen_ui/finance/lending_screens.dart';
import 'package:customer/service/finance_account_marks.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_lending_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:shared_preferences/shared_preferences.dart';

/// [real], whose transactions answer once their writes are in (the fake's
/// own answer comes before).
class _Db extends Fake implements FirebaseFirestore {
  _Db(this.real);

  final FakeFirebaseFirestore real;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => real.doc(path);

  @override
  WriteBatch batch() => real.batch();

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    final T r = await real.runTransaction(transactionHandler);
    for (int i = 0; i < 20; i++) {
      await Future<void>.value();
    }
    return r;
  }
}

const String _region = 'yaounde';

/// The new texts of F38, with the translations proposed for the language
/// files (lib/lang is not edited here: English falls back to the key).
const Map<String, String> _newFr = {
  'installment': 'échéance',
  'installments': 'échéances',
  'last on @date': 'la dernière le @date',
  'Proposed by the borrower': 'Proposé par l\'emprunteur',
  'Proposed by you': 'Proposé par vous',
  'Last repayment date': 'Date du dernier remboursement',
  'Interest rate': 'Taux d\'intérêt',
  'Interest rate (% a year)': 'Taux d\'intérêt (% par an)',
  'From @min to @max': 'De @min à @max',
  'From @first to @last': 'Du @first au @last',
  'in one go': 'en une fois',
  'Send this loan request?': 'Envoyer cette demande de prêt ?',
  'These are the terms you propose. They cannot be changed once the request is sent.':
      'Voici les conditions que vous proposez. Elles ne peuvent plus être modifiées une fois la demande envoyée.',
  'If the loan is paid out today': 'Si le prêt est versé aujourd\'hui',
  'The dates are set when the loan is paid out: those shown are for a pay-out today.':
      'Les dates sont fixées au versement du prêt : celles affichées valent pour un versement aujourd\'hui.',
  'The last installment is due on @date instead of @chosen: installments are at least @days days apart, counted from the pay-out.':
      'La dernière échéance est due le @date au lieu du @chosen : les échéances sont espacées d\'au moins @days jours, à compter du versement.',
  'Your region no longer lets borrowers choose the terms of a loan. Open the request form again.':
      'Votre région ne permet plus aux emprunteurs de choisir les conditions d\'un prêt. Ouvrez à nouveau le formulaire de demande.',
  'This interest rate is outside the limits of your region.': 'Ce taux d\'intérêt est en dehors des limites de votre région.',
  'This number of installments is outside the limits of your region.': 'Ce nombre d\'échéances est en dehors des limites de votre région.',
  'The last repayment date is too early for this number of installments.': 'La date du dernier remboursement est trop proche pour ce nombre d\'échéances.',
  'The last repayment date is too far away for your region.': 'La date du dernier remboursement est trop éloignée pour votre région.',
};
const Map<String, String> _newAr = {
  'installment': 'قسط',
  'installments': 'أقساط',
  'last on @date': 'آخرها في @date',
  'Proposed by the borrower': 'مقترح من المقترض',
  'Proposed by you': 'مقترح منك',
  'Last repayment date': 'تاريخ آخر سداد',
  'Interest rate': 'معدل الفائدة',
  'Interest rate (% a year)': 'معدل الفائدة (% سنويًا)',
  'From @min to @max': 'من @min إلى @max',
  'From @first to @last': 'من @first إلى @last',
  'in one go': 'دفعة واحدة',
  'Send this loan request?': 'إرسال طلب القرض هذا؟',
  'These are the terms you propose. They cannot be changed once the request is sent.': 'هذه هي الشروط التي تقترحها. لا يمكن تغييرها بعد إرسال الطلب.',
  'If the loan is paid out today': 'إذا صُرف القرض اليوم',
  'The dates are set when the loan is paid out: those shown are for a pay-out today.': 'تُحدَّد التواريخ عند صرف القرض: التواريخ المعروضة هي لصرف يتم اليوم.',
  'The last installment is due on @date instead of @chosen: installments are at least @days days apart, counted from the pay-out.':
      'يستحق القسط الأخير في @date بدلًا من @chosen: يفصل بين الأقساط @days أيام على الأقل، تُحسب من تاريخ الصرف.',
  'Your region no longer lets borrowers choose the terms of a loan. Open the request form again.': 'لم تعد منطقتك تسمح للمقترضين باختيار شروط القرض. افتح نموذج الطلب من جديد.',
  'This interest rate is outside the limits of your region.': 'معدل الفائدة هذا خارج حدود منطقتك.',
  'This number of installments is outside the limits of your region.': 'عدد الأقساط هذا خارج حدود منطقتك.',
  'The last repayment date is too early for this number of installments.': 'تاريخ آخر سداد قريب جدًا لهذا العدد من الأقساط.',
  'The last repayment date is too far away for your region.': 'تاريخ آخر سداد بعيد جدًا بالنسبة لمنطقتك.',
};

/// The region's Member loans settings: its own rate is 12 % a year, flat,
/// and Spideli keeps 2 % of a pay-out.
const Map<String, dynamic> _base = {
  'currencies': ['XAF'],
  'durationsMonths': [3, 6, 12],
  'repaymentFrequencies': ['monthly'],
  'purposes': ['business'],
  'interest': {'method': 'flat', 'annualPercent': 12},
  'feePercent': 2,
  'voting': {'quorumPercent': 50, 'approvalPercent': 60, 'durationHours': 48},
  'paymentMethods': ['wallet'],
};

/// The borrower chooses: from 5 % to 12 % a year, up to 6 installments, the
/// last one within 12 months, at least 7 days apart.
const Map<String, dynamic> _choice = {'enabled': true, 'minInterestPercent': 5, 'maxInterestPercent': 12, 'maxInstallments': 6, 'maxMonths': 12, 'minDaysBetween': 7};

/// F73 (APP-SPEC-F73 section 5): the same, with durations of 1, 3, 6 and 12
/// months or a day on the calendar, and both ways of charging the rate, once
/// from 1 % to 25 % of the amount.
const Map<String, dynamic> _f73 = {
  ..._choice,
  'durationMonths': [1, 3, 6, 12],
  'interestTypes': ['per_duration', 'one_time'],
  'minOneTimePercent': 1,
  'maxOneTimePercent': 25,
};

LendingConfig _cfg({bool on = true, Map<String, dynamic> terms = _choice, Map<String, dynamic> extra = const {}}) =>
    LendingConfig.parse({..._base, if (on) 'borrowerTerms': terms, ...extra})!;

/// F73: the line under the rate, a year ([min] and [max] as typed).
String _yearLine(String min, String max) => "A year, over the loan's duration · from ${ltr('$min %')} to ${ltr('$max %')}";

/// F73: the line under the rate, once on the amount.
String _onceLine(String min, String max) => 'Once on the amount, whatever the duration · from ${ltr('$min %')} to ${ltr('$max %')}';

String _money(int minor) => FinanceMoney.format(minor, 'XAF');
String _day(DateTime d) => ltr(DateFormat('dd MMM yyyy').format(d));

/// "8 % a year", as the screens write a rate a borrower proposed.
String _rate(String percent) => '${ltr('$percent %')} a year';

void main() {
  late FakeFirebaseFirestore real;
  late _Db db;

  final DateTime today = LoanCalculator.dayOf(DateTime.now());
  DateTime inDays(int days) => LoanCalculator.daysAfter(today, days);
  DateTime endOf(DateTime day) => DateTime(day.year, day.month, day.day, 23, 59, 59, 999);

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

  Finder text(String s) => find.text(s, findRichText: true);
  Finder has(String s) => find.textContaining(s, findRichText: true);

  /// Nothing overflowed and nothing threw; else the whole report.
  void noError(WidgetTester tester) {
    final Object? e = tester.takeException();
    if (e != null) fail(e is FlutterError ? e.toStringDeep() : '$e');
  }

  /// The words of the one text [f] finds.
  String shown(WidgetTester tester, Finder f) => tester.widget<RichText>(f).text.toPlainText();

  /// The signed-in user.
  void signIn(String uid) {
    FinanceRegion.uidSource = () => uid;
    TransactionGuard.uid = () => uid;
    FinanceService.debugUid = uid;
    FinanceLendingService.debugUid = uid;
    FinanceGroupService.debugUid = uid;
    Constant.userModel = UserModel(id: uid, regionIds: [_region]);
  }

  Future<void> settings({bool on = true, Map<String, dynamic> terms = _choice, Map<String, dynamic> extra = const {}}) =>
      real.doc('finance_settings/${_region}_lending').set({..._base, if (on) 'borrowerTerms': terms, ...extra, 'regionId': _region, 'module': 'lending'});

  /// A running tontine of [type] with the borrower and two other members.
  Future<void> tontine(String id, String name, String type) => real.doc('tontines/$id').set({
        'id': id,
        'name': name,
        'type': type,
        if (type == 'association') 'sponsorId': 'sponsor_1',
        'currency': 'XAF',
        'status': 'active',
        'adminIds': ['a'],
        'memberIds': ['b', 'x', 'y'],
        'regionId': _region,
      });

  /// A request of b whose borrower chose the terms: 8 % a year, [count]
  /// installments, the last one on [finalDay].
  Map<String, dynamic> ownLoan({required DateTime finalDay, int count = 3, String status = 'funding', bool public = true, Map<String, dynamic> extra = const {}}) => {
        'id': 'l1',
        'borrowerId': 'b',
        'groupId': public ? '' : 't1',
        'groupName': public ? 'Loan Centre' : 'Entre associations',
        'visibility': public ? 'public' : 'group',
        'anonymous': true,
        'status': status,
        'regionId': _region,
        'currency': 'XAF',
        'amount': 100000,
        'fundedAmount': 0,
        'outstandingAmount': 0,
        'repaidAmount': 0,
        'interestPercent': 8,
        'durationMonths': 3,
        'repaymentFrequency': 'custom',
        'termsChosenByBorrower': true,
        'installmentCount': count,
        'finalRepaymentDate': Timestamp.fromDate(endOf(finalDay)),
        'purpose': 'business',
        'description': 'Stock for the shop',
        'eligibleVoterIds': public ? <String>[] : ['x', 'y'],
        'lenderIds': <String>[],
        'votes': {'yes': 0, 'no': 0},
        'createdAt': Timestamp.fromDate(DateTime.now().subtract(const Duration(hours: 2))),
        ...extra,
      };

  // ---- The form.

  /// The date the picker of the form answers with, and what it was asked.
  DateTime? picked;
  final List<(DateTime initial, DateTime first, DateTime last)> asked = [];

  DsButton button(WidgetTester tester, String label) => tester.widgetList<DsButton>(find.byWidgetPredicate((w) => w is DsButton && w.label == label)).first;

  Finder fieldOf(String label) => find.descendant(of: find.byWidgetPredicate((w) => w is DsTextField && w.label == label), matching: find.byType(TextField));

  /// Chooses [option] in the dropdown [of].
  Future<void> choose(WidgetTester tester, Finder of, String option) async {
    await tester.ensureVisible(of);
    await tester.pump();
    await tester.tap(of);
    await settle(tester);
    await tester.tap(has(option).last);
    await settle(tester);
  }

  Future<void> chooseGroup(WidgetTester tester, String name) => choose(tester, find.byType(DropdownButtonFormField<String>).first, name);

  Future<void> chooseCount(WidgetTester tester, String option) => choose(tester, find.byType(DropdownButtonFormField<int>), option);

  Future<void> typeIn(WidgetTester tester, Finder field, String value) async {
    await tester.ensureVisible(field);
    await tester.pump();
    await tester.enterText(field, value);
    await settle(tester);
  }

  /// Client point 73: taps the chip [label] (a duration, how the rate is charged).
  Future<void> tapChip(WidgetTester tester, String label) async {
    final Finder chip = find.widgetWithText(ChoiceChip, label);
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await settle(tester);
  }

  /// The number of installments shown, and how many the field offers.
  (String, int) countShown(WidgetTester tester) {
    final FinPickerField<int> f = tester.widget(find.byType(FinPickerField<int>));
    return (f.options.firstWhere((o) => o.$1 == f.value).$2, f.options.length);
  }

  bool chipOn(WidgetTester tester, String label) => tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label)).selected;

  /// The day of the last installment, picked on the calendar: 'Custom date'
  /// first (client point 73) when its field is not on the form yet.
  Future<void> pickDate(WidgetTester tester, DateTime day) async {
    picked = day;
    if (fieldOf('Last repayment date'.tr).evaluate().isEmpty) await tapChip(tester, 'Custom date'.tr);
    final Finder field = fieldOf('Last repayment date'.tr);
    await tester.ensureVisible(field);
    await tester.pump();
    await tester.tap(field);
    await settle(tester);
  }

  Future<void> tapSend(WidgetTester tester) async {
    await tester.tap(text('Send my request'.tr).first);
    await settle(tester);
  }

  Future<List<Map<String, dynamic>>> requests() async => [for (final d in (await real.collection('loan_applications').get()).docs) d.data()];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    EasyLoading.instance.animationDuration = Duration.zero;
    real = FakeFirebaseFirestore();
    db = _Db(real);
    FireStoreUtils.fireStore = real;
    TransactionGuard.reset();
    TransactionGuard.db = () => db;
    NetworkMonitor.probe = () async => true;
    FinanceService.debugDb = db;
    FinanceLendingService.debugDb = db;
    FinanceLendingService.debugPushed = (type, to, values) {};
    FinanceLendingService.resetKept();
    FinanceGroupService.debugDb = db;
    AccountStatus.db = () => real;
    AccountStatus.signedIn = () => true;
    AccountStatus.reset();
    FinanceMarks.reset();
    for (final (id, first) in [('b', 'Awa'), ('g', 'Binta'), ('x', 'Xavier'), ('y', 'Yao')]) {
      await real.doc('users/$id').set({'id': id, 'firstName': first, 'lastName': 'Test', 'email': '$id@example.com', 'kycLevel': 'basic', 'regionIds': [_region]});
    }
    signIn('b');
    await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
    await real.doc('regions/$_region').set({'id': _region, 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
    await RegionService.ensureLoaded(force: true);
    await FinanceRegion.choose(_region);
    await settings();
    picked = null;
    asked.clear();
    LoanApplyScreen.debugPickDate = (initial, first, last) async {
      asked.add((initial, first, last));
      return picked;
    };
  });

  tearDown(() {
    LoanApplyScreen.debugPickDate = null;
    FinanceService.debugUid = null;
    FinanceService.debugDb = null;
    FinanceLendingService.debugUid = null;
    FinanceLendingService.debugDb = null;
    FinanceLendingService.debugPushed = null;
    FinanceLendingService.resetKept();
    FinanceGroupService.debugUid = null;
    FinanceGroupService.debugDb = null;
    AccountStatus.reset();
    AccountStatus.db = () => FirebaseFirestore.instance;
    FinanceMarks.reset();
    TransactionGuard.reset();
    Constant.userModel = null;
  });

  group('the request form', () {
    testWidgets('a region that does not let borrowers choose: the form is as before', (tester) async {
      sized(tester, const Size(420, 2400));
      await settings(on: false);
      await tontine('t1', 'Entre associations', 'association');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg(on: false))));
      await settle(tester);
      expect(has('Duration'), findsOneWidget);
      expect(text('3 months'), findsOneWidget);
      expect(text('12 months'), findsOneWidget);
      expect(has('Repayments'), findsOneWidget);
      expect(text('Every month'), findsOneWidget);
      expect(has('Interest rate'), findsNothing);
      expect(has('Number of installments'), findsNothing);
      expect(has('Last repayment date'), findsNothing);
      // Its estimate, with the region's rate and its period.
      await chooseGroup(tester, 'Entre associations');
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
      expect(text('ESTIMATED REPAYMENTS'), findsOneWidget);
      expect(text('12% a year'), findsOneWidget);
      expect(has('Last repayment date'), findsNothing);
      // Sent at once, without the confirmation of the borrower's terms.
      await tapSend(tester);
      expect(text('Send this loan request?'), findsNothing);
      final sent = (await requests()).single;
      expect((sent['durationMonths'], sent['repaymentFrequency']), (3, 'monthly'));
      expect(sent.containsKey('termsChosenByBorrower'), isFalse);
      expect(sent.containsKey('installmentCount'), isFalse);
      expect(sent.containsKey('finalRepaymentDate'), isFalse);
      await toastGone(tester);
    });

    testWidgets('a region that does (F38, no F73 settings): the number of installments, a day on the calendar and the rate (%), in place of the region\'s durations and a frequency', (tester) async {
      sized(tester, const Size(420, 2400));
      await tontine('t1', 'Entre associations', 'association');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      // F73: "Interest rate (%)", and under it how it is applied and its limits.
      expect(has('Interest rate (%)'), findsOneWidget);
      expect(has('Interest rate (% a year)'), findsNothing);
      expect(text(_yearLine('5', '12')), findsOneWidget);
      expect(has('Number of installments'), findsOneWidget);
      expect(text('1 (in one go)'), findsOneWidget, reason: 'once, unless the borrower chooses more');
      // The region lists no duration: no duration chip (not even the app's
      // 1, 3, 6 or 12 months of 22 Dec), the day on the calendar (F38 as before).
      for (final String d in ['1 month', '3 months', '6 months', '12 months', 'Custom date']) {
        expect(find.widgetWithText(ChoiceChip, d), findsNothing, reason: d);
      }
      expect(find.byWidgetPredicate((w) => w is DsFieldLabel && w.text == 'Duration'), findsNothing);
      expect(fieldOf('Last repayment date'), findsOneWidget);
      // One way of charging the rate: nothing to choose (F73 question 1).
      expect(find.byWidgetPredicate((w) => w is DsFieldLabel && w.text == 'Interest type'), findsNothing);
      expect(text('Charged once on the amount'), findsNothing);
      // The grey window while the day is being chosen: from a week (one installment) to 12 months.
      expect(text('From ${_day(inDays(7))} to ${_day(LoanCalculator.monthsAfter(today, 12))}'), findsOneWidget);
      expect(has('Repayments'), findsNothing);
      expect(text('Every month'), findsNothing);
      // Nothing to send yet: the form says what is missing.
      final String missing = shown(tester, has('To continue'));
      expect(missing, allOf(contains('Group'), contains('Amount'), contains('Interest rate'), contains('Last repayment date')));
      expect(missing, isNot(contains('Duration')));
      expect(button(tester, 'Send my request').onPressed, isNull);
      // The numbers of installments the region allows: 1 to 6.
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await settle(tester);
      for (final option in ['2', '3', '4', '5', '6']) {
        expect(text(option), findsOneWidget);
      }
      expect(text('7'), findsNothing);
      await tester.tap(text('6').last);
      await settle(tester);
      // F73 section 3.1: the window now starts 6 x 7 days from today.
      expect(text('From ${_day(inDays(42))} to ${_day(LoanCalculator.monthsAfter(today, 12))}'), findsOneWidget);
    });

    testWidgets('F73: the region\'s durations as chips and Custom date; a listed one shows its last day, not asked, without the grey window', (tester) async {
      sized(tester, const Size(420, 2400));
      await settings(terms: _f73);
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg(terms: _f73))));
      await settle(tester);
      expect(find.byWidgetPredicate((w) => w is DsFieldLabel && w.text == 'Duration'), findsOneWidget);
      for (final String d in ['1 month', '3 months', '6 months', '12 months', 'Custom date']) {
        expect(find.widgetWithText(ChoiceChip, d), findsOneWidget, reason: d);
        expect(chipOn(tester, d), isFalse, reason: d);
      }
      expect(shown(tester, has('To continue')), allOf(contains('Duration'), isNot(contains('Last repayment date'))));
      // No date field, and no grey window, until 'Custom date'.
      expect(fieldOf('Last repayment date'), findsNothing);
      expect(has('From ${_day(inDays(7))} to'), findsNothing);
      // 6 months: its last day, shown, not asked.
      final DateTime six = LoanCalculator.monthsAfter(today, 6);
      await tapChip(tester, '6 months');
      expect(chipOn(tester, '6 months'), isTrue);
      expect(text('Last repayment: ${_day(six)}'), findsOneWidget);
      expect(fieldOf('Last repayment date'), findsNothing);
      expect(has('From ${_day(inDays(7))} to'), findsNothing);
      // 'Custom date': the calendar, with the grey window while the day is chosen.
      await tapChip(tester, 'Custom date');
      expect(text('Last repayment: ${_day(six)}'), findsNothing);
      expect(fieldOf('Last repayment date'), findsOneWidget);
      expect(text('From ${_day(inDays(7))} to ${_day(LoanCalculator.monthsAfter(today, 12))}'), findsOneWidget);
      await pickDate(tester, inDays(60));
      expect(asked.single, (inDays(7), inDays(7), LoanCalculator.monthsAfter(today, 12)));
      expect(has('From ${_day(inDays(7))} to'), findsNothing, reason: 'no grey window once the day is chosen');
      expect(tester.widget<TextField>(fieldOf('Last repayment date')).controller!.text, _day(inDays(60)));
      // A region of 6 months offers no 12-month duration.
      final Map<String, dynamic> sixMonths = {..._f73, 'maxMonths': 6};
      await settings(terms: sixMonths);
      await tester.pumpWidget(host(LoanApplyScreen(key: UniqueKey(), config: _cfg(terms: sixMonths))));
      await settle(tester);
      expect([for (final d in ['1 month', '3 months', '6 months', '12 months', 'Custom date']) find.widgetWithText(ChoiceChip, d).evaluate().length], [1, 1, 1, 0, 1]);
    });

    testWidgets('F73: only the listed durations: no Custom date; one way of charging the rate: no choice, its own limits under the rate', (tester) async {
      sized(tester, const Size(420, 2400));
      final Map<String, dynamic> listOnly = {..._f73, 'durationsOnly': true};
      await settings(terms: listOnly);
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg(terms: listOnly))));
      await settle(tester);
      expect([for (final d in ['1 month', '3 months', '6 months', '12 months', 'Custom date']) find.widgetWithText(ChoiceChip, d).evaluate().length], [1, 1, 1, 1, 0]);
      expect(fieldOf('Last repayment date'), findsNothing);
      // Both ways offered: the choice, a year first, and the yearly line.
      expect(find.byWidgetPredicate((w) => w is DsFieldLabel && w.text == 'Interest type'), findsOneWidget);
      expect(chipOn(tester, 'Spread over the duration'), isTrue);
      expect(chipOn(tester, 'Charged once on the amount'), isFalse);
      expect(text(_yearLine('5', '12')), findsOneWidget);
      // Once only: no choice, used; its own limits.
      final Map<String, dynamic> onceOnly = {..._f73, 'interestTypes': ['one_time']};
      await settings(terms: onceOnly);
      await tester.pumpWidget(host(LoanApplyScreen(key: UniqueKey(), config: _cfg(terms: onceOnly))));
      await settle(tester);
      expect(find.byWidgetPredicate((w) => w is DsFieldLabel && w.text == 'Interest type'), findsNothing);
      expect(text('Spread over the duration'), findsNothing);
      expect(text(_onceLine('1', '25')), findsOneWidget);
      expect(text(_yearLine('5', '12')), findsNothing);
      // 20 % once is fine there (above the yearly 12 %).
      await typeIn(tester, fieldOf('Interest rate (%)'), '20');
      expect(shown(tester, has('To continue')), isNot(contains('Interest rate')));
    });

    testWidgets('F73: switching the way of charging the rate: each with its limits; a rate the region fixes is filled in, then taken away', (tester) async {
      sized(tester, const Size(420, 2400));
      final Map<String, dynamic> fixedOnce = {..._f73, 'minOneTimePercent': 10, 'maxOneTimePercent': 10};
      await settings(terms: fixedOnce);
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg(terms: fixedOnce))));
      await settle(tester);
      TextField rate() => tester.widget<TextField>(fieldOf('Interest rate (%)'));
      expect((rate().controller!.text, rate().enabled), ('', true));
      await typeIn(tester, fieldOf('Interest rate (%)'), '20');
      expect(tester.widget<DsTextField>(find.byWidgetPredicate((w) => w is DsTextField && w.label == 'Interest rate (%)')).errorText, _yearLine('5', '12'), reason: '20 % a year: above 12 %');
      await tapChip(tester, 'Charged once on the amount');
      expect((rate().controller!.text, rate().enabled), ('10', false));
      expect(text(_onceLine('10', '10')), findsOneWidget);
      expect(shown(tester, has('To continue')), isNot(contains('Interest rate')));
      await tapChip(tester, 'Spread over the duration');
      expect((rate().controller!.text, rate().enabled), ('', true));
      expect(shown(tester, has('To continue')), contains('Interest rate'));
    });

    testWidgets('F73: a duration sets the last day; the installments are those it leaves; sent with its day, its months, a year and durationChoice', (tester) async {
      sized(tester, const Size(420, 2600));
      await settings(terms: _f73);
      await tontine('t1', 'Entre associations', 'association');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg(terms: _f73))));
      await settle(tester);
      await chooseGroup(tester, 'Entre associations');
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
      await typeIn(tester, fieldOf('Interest rate (%)'), '8');
      // 6 installments, then a month: 4 fit (7 days apart).
      await chooseCount(tester, '6');
      final DateTime month = LoanCalculator.monthsAfter(today, 1), three = LoanCalculator.monthsAfter(today, 3);
      await tapChip(tester, '1 month');
      expect(chipOn(tester, '1 month'), isTrue);
      final int fitMonth = LoanCalculator.daysBetween(today, month) ~/ 7;
      expect(fitMonth, inInclusiveRange(4, 4), reason: '28 to 31 days');
      expect(countShown(tester), ('$fitMonth', fitMonth));
      expect(fieldOf('Last repayment date'), findsNothing, reason: 'no date field for a duration');
      expect(has('To continue'), findsNothing);
      expect(text('ESTIMATED REPAYMENTS'), findsOneWidget);
      expect(text(_day(month)), findsOneWidget, reason: 'the estimate\'s last repayment date');
      expect(text('Last repayment: ${_day(month)}'), findsOneWidget);
      // Three months: the 6 chosen before, again.
      await tapChip(tester, '3 months');
      expect(countShown(tester), ('6', 6));
      expect(text(_day(three)), findsOneWidget);
      // 3 installments, and sent.
      await chooseCount(tester, '3');
      await tapSend(tester);
      final Finder sheet = find.byType(DsSheet);
      expect(find.descendant(of: sheet, matching: text('3. ${_day(three)}')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: text('3 months')), findsOneWidget, reason: 'the duration picked');
      await tester.tap(find.descendant(of: sheet, matching: text('Send my request')));
      await settle(tester);
      final sent = (await requests()).single;
      expect(sent['finalRepaymentDate'], Timestamp.fromDate(endOf(three)));
      expect((sent['durationMonths'], sent['installmentCount'], sent['interestType'], sent['durationChoice'], sent['repaymentFrequency']), (3, 3, 'per_duration', 3, 'custom'));
      expect(sent.containsKey('interestMode'), isFalse);
      await toastGone(tester);
    });

    testWidgets('F73: the spec\'s example: 250 000 XAF, 6 months, 3 installments, 20 % once: 50 000 of interest, 300 000 to repay and the fees, then sent so', (tester) async {
      sized(tester, const Size(420, 2600));
      await settings(terms: _f73);
      await tontine('t1', 'Entre associations', 'association');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg(terms: _f73))));
      await settle(tester);
      await chooseGroup(tester, 'Entre associations');
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '250000');
      final DateTime six = LoanCalculator.monthsAfter(today, 6);
      await tapChip(tester, '6 months');
      await chooseCount(tester, '3');
      await tapChip(tester, 'Charged once on the amount');
      expect(chipOn(tester, 'Charged once on the amount'), isTrue);
      expect(chipOn(tester, 'Spread over the duration'), isFalse);
      expect(text(_onceLine('1', '25')), findsOneWidget);
      await typeIn(tester, fieldOf('Interest rate (%)'), '20');
      expect(has('To continue'), findsNothing);
      // The estimate: 20 % of 250 000 = 50 000, whatever the 6 months; 300 000 to repay; 2 % of it Spideli's (5 000).
      expect(text('${ltr('20 %')} once'), findsOneWidget);
      expect(text('charged once, whatever the duration'), findsOneWidget);
      expect(text(_money(50000)), findsOneWidget);
      expect(text(_money(300000)), findsOneWidget);
      expect(text(_money(99999)), findsOneWidget, reason: 'each installment');
      expect(text('Origination fee (${ltr('2')} %)'), findsOneWidget);
      expect(text(_money(245000)), findsOneWidget, reason: 'what the borrower receives');
      // The preview: every date and amount, the interest, the total and the fees.
      await tapSend(tester);
      final Finder sheet = find.byType(DsSheet);
      Finder inSheet(String s) => find.descendant(of: sheet, matching: text(s));
      expect(inSheet('${ltr('20 %')} once'), findsOneWidget);
      expect(inSheet('6 months'), findsOneWidget);
      expect(inSheet('3. ${_day(six)}'), findsOneWidget);
      expect(inSheet(_money(99999)), findsNWidgets(2));
      expect(inSheet(_money(100002)), findsOneWidget);
      expect(inSheet(_money(50000)), findsOneWidget);
      expect(inSheet(_money(5000)), findsOneWidget);
      expect(inSheet(_money(300000)), findsOneWidget);
      await tester.tap(inSheet('Send my request'));
      await settle(tester);
      final sent = (await requests()).single;
      expect((sent['amount'], sent['interestType'], sent['durationChoice'], sent['interestPercent'], sent['installmentCount'], sent['durationMonths']), (250000, 'one_time', 6, 20.0, 3, 6));
      expect(sent['finalRepaymentDate'], Timestamp.fromDate(endOf(six)));
      expect(sent.containsKey('interestMode'), isFalse);
      // The request opens: "20 % once" and "6 months · 3 installments · last on ...".
      await settle(tester);
      expect(text('${ltr('20 %')} once'), findsOneWidget);
      expect(text('charged once, whatever the duration'), findsOneWidget);
      expect(has('6 months · 3 installments · last on ${_day(six)}'), findsOneWidget);
      await toastGone(tester);
    });

    testWidgets('a region that lists no duration and no frequency: the form opens and asks the borrower\'s terms', (tester) async {
      sized(tester, const Size(420, 2400));
      const Map<String, dynamic> bare = {'durationsMonths': <int>[], 'repaymentFrequencies': <String>[]};
      await settings(extra: bare);
      await tontine('t1', 'Entre associations', 'association');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg(extra: bare))));
      await settle(tester);
      noError(tester);
      expect(has('Interest rate (%)'), findsOneWidget);
      expect(fieldOf('Last repayment date'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '3 months'), findsNothing, reason: 'F73: no duration of the app\'s own, and never the region\'s list');
    });

    testWidgets('one rate only in the region: shown, not asked', (tester) async {
      sized(tester, const Size(420, 2400));
      final Map<String, dynamic> one = {..._choice, 'minInterestPercent': 9.5, 'maxInterestPercent': 9.5};
      await settings(terms: one);
      await tester.pumpWidget(host(LoanApplyScreen(config: LendingConfig.parse({..._base, 'borrowerTerms': one})!)));
      await settle(tester);
      final TextField rate = tester.widget<TextField>(fieldOf('Interest rate (%)'));
      expect((rate.controller!.text, rate.enabled), ('9.5', false));
      expect(shown(tester, has('To continue')), isNot(contains('Interest rate')));
    });

    testWidgets('one rate only, with more decimals than shown: still not asked, so the form can be sent', (tester) async {
      sized(tester, const Size(420, 2400));
      final Map<String, dynamic> one = {..._choice, 'minInterestPercent': 33.33333, 'maxInterestPercent': 33.33333};
      await settings(terms: one);
      await tester.pumpWidget(host(LoanApplyScreen(config: LendingConfig.parse({..._base, 'borrowerTerms': one})!)));
      await settle(tester);
      expect(shown(tester, has('To continue')), isNot(contains('Interest rate')));
    });

    testWidgets('the date picker offers the days the region allows, and the day picked is the last repayment date', (tester) async {
      sized(tester, const Size(420, 2400));
      LoanApplyScreen.debugPickDate = null;
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      await chooseCount(tester, '2');
      final Finder field = fieldOf('Last repayment date');
      await tester.ensureVisible(field);
      await tester.pump();
      await tester.tap(field);
      await settle(tester);
      // F73 section 3.1: from today + 2 installments x 7 days to 12 months from today.
      final DatePickerDialog picker = tester.widget(find.byType(DatePickerDialog));
      expect((picker.initialDate, picker.firstDate, picker.lastDate), (inDays(14), inDays(14), LoanCalculator.monthsAfter(today, 12)));
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, _day(inDays(14)));
      expect(shown(tester, has('To continue')), isNot(contains('Last repayment date')));
      // Two weeks leave the two installments chosen.
      expect(countShown(tester), ('2', 2));
      // No grey window under the day picked.
      expect(has('to ${_day(LoanCalculator.monthsAfter(today, 12))}'), findsNothing);
    });

    testWidgets('what the terms give is shown as they are chosen, then confirmed with every installment before the request is sent', (tester) async {
      sized(tester, const Size(420, 2600));
      await tontine('t1', 'Entre associations', 'association');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      await chooseGroup(tester, 'Entre associations');
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
      expect(text('ESTIMATED REPAYMENTS'), findsNothing, reason: 'not before the terms are chosen');
      await typeIn(tester, fieldOf('Interest rate (%)'), '8');
      await chooseCount(tester, '3');
      // F73 section 3.1: the picker offers from today + 3 installments x 7 days.
      await pickDate(tester, inDays(90));
      expect(asked.single, (inDays(21), inDays(21), LoanCalculator.monthsAfter(today, 12)));

      // The live preview: 100 000 at 8 % a year over 90 days, flat: 1 973 of interest.
      expect(text('ESTIMATED REPAYMENTS'), findsOneWidget);
      expect(text(_money(33990)), findsOneWidget);
      expect(text(_rate('8')), findsOneWidget);
      expect(text('flat rate'), findsOneWidget);
      expect(text(_money(1973)), findsOneWidget);
      expect(text(_money(101973)), findsOneWidget);
      expect(text('Every month'), findsNothing, reason: 'no period');
      expect(text(_day(inDays(90))), findsNWidgets(2), reason: 'the field and the estimate');
      // Spideli's fees as on any request (F18): 2 % of the pay-out.
      expect(text('Origination fee (${ltr('2')} %)'), findsOneWidget);
      expect(text(_money(98000)), findsOneWidget);
      expect(has('To continue'), findsNothing);
      await tester.tap(text('See the schedule'));
      await settle(tester);
      expect(text('If the loan is paid out today'), findsOneWidget);
      expect(text('1. ${_day(inDays(30))}'), findsOneWidget);
      expect(text('2. ${_day(inDays(60))}'), findsOneWidget);
      expect(text('3. ${_day(inDays(90))}'), findsOneWidget);
      expect(text(_money(33993)), findsOneWidget, reason: 'the last one takes the rounding');
      await tester.tap(text('Hide the schedule'));
      await settle(tester);

      // Before sending: the confirmation, with every installment's date and amount.
      await tapSend(tester);
      expect(text('Send this loan request?'), findsOneWidget);
      expect(text('These are the terms you propose. They cannot be changed once the request is sent.'), findsOneWidget);
      final Finder sheet = find.byType(DsSheet);
      Finder inSheet(String s) => find.descendant(of: sheet, matching: text(s));
      expect(inSheet(_money(100000)), findsOneWidget);
      expect(inSheet(_rate('8')), findsOneWidget);
      expect(inSheet('flat rate'), findsOneWidget);
      expect(inSheet('Number of installments'), findsOneWidget);
      expect(inSheet('3'), findsOneWidget);
      expect(inSheet('Last repayment date'), findsOneWidget);
      expect(inSheet(_day(inDays(90))), findsOneWidget);
      expect(inSheet('If the loan is paid out today'), findsOneWidget);
      expect(inSheet('1. ${_day(inDays(30))}'), findsOneWidget);
      expect(inSheet('2. ${_day(inDays(60))}'), findsOneWidget);
      expect(inSheet('3. ${_day(inDays(90))}'), findsOneWidget);
      expect(inSheet(_money(33990)), findsNWidgets(2));
      expect(inSheet(_money(33993)), findsOneWidget);
      expect(inSheet('Total interest'), findsOneWidget);
      expect(inSheet(_money(1973)), findsOneWidget);
      expect(inSheet('Origination fee (${ltr('2')} %)'), findsOneWidget);
      expect(inSheet(_money(2000)), findsOneWidget);
      expect(inSheet('You receive'), findsOneWidget);
      expect(inSheet(_money(98000)), findsOneWidget);
      expect(inSheet('Total to repay'), findsOneWidget);
      expect(inSheet(_money(101973)), findsOneWidget);
      expect(find.descendant(of: sheet, matching: has('This is an estimate.')), findsOneWidget);

      // "Change": back on the form, nothing sent.
      await tester.tap(inSheet('Change'));
      await settle(tester);
      expect(text('Send this loan request?'), findsNothing);
      expect(await requests(), isEmpty);
      expect(has('Interest rate (%)'), findsOneWidget);

      // Confirmed: the request is sent with the borrower's terms.
      await tapSend(tester);
      await tester.tap(find.descendant(of: find.byType(DsSheet), matching: text('Send my request')));
      await settle(tester);
      final sent = (await requests()).single;
      expect((sent['status'], sent['amount'], sent['groupId']), ('submitted', 100000, 't1'));
      expect((sent['termsChosenByBorrower'], sent['installmentCount'], sent['interestPercent'], sent['repaymentFrequency']), (true, 3, 8.0, 'custom'));
      expect(sent['finalRepaymentDate'], Timestamp.fromDate(endOf(inDays(90))));
      expect(sent['durationMonths'], LoanCalculator.monthsUntil(today, inDays(90)));
      // The request opens: its terms, said to be the borrower's own.
      await settle(tester);
      expect(text('TERMS'), findsOneWidget);
      expect(text('Proposed by you'), findsOneWidget);
      expect(text(_rate('8')), findsOneWidget);
      expect(has('3 installments · last on ${_day(inDays(90))}'), findsOneWidget);
      await toastGone(tester);
    });

    testWidgets('in one go: one installment on the chosen day', (tester) async {
      sized(tester, const Size(420, 2600));
      await tontine('t1', 'Entre associations', 'association');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      await chooseGroup(tester, 'Entre associations');
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
      await typeIn(tester, fieldOf('Interest rate (%)'), '7,5');
      await pickDate(tester, inDays(60));
      // 100 000 at 7.5 % a year over 60 days: 1 233 of interest.
      expect(text(_rate('7.5')), findsOneWidget);
      expect(text(_money(101233)), findsNWidgets(2), reason: 'the installment and the total');
      await tapSend(tester);
      final Finder sheet = find.byType(DsSheet);
      expect(find.descendant(of: sheet, matching: text('1. ${_day(inDays(60))}')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: text('2. ${_day(inDays(60))}')), findsNothing);
      await tester.tap(find.descendant(of: sheet, matching: text('Send my request')));
      await settle(tester);
      final sent = (await requests()).single;
      expect((sent['installmentCount'], sent['interestPercent'], sent['finalRepaymentDate']), (1, 7.5, Timestamp.fromDate(endOf(inDays(60)))));
      await toastGone(tester);
    });

    testWidgets('F73-6 (emulator, 23 Dec 2026): a region with F38 alone: no duration in the confirmation or on the request, which is sent with neither interestType nor durationChoice', (tester) async {
      sized(tester, const Size(420, 2600));
      await tontine('t1', 'Entre associations', 'association');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      await chooseGroup(tester, 'Entre associations');
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
      await typeIn(tester, fieldOf('Interest rate (%)'), '8');
      await pickDate(tester, inDays(60));
      await tapSend(tester);
      final Finder sheet = find.byType(DsSheet);
      expect(find.descendant(of: sheet, matching: text('Last repayment date')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: text('Duration')), findsNothing, reason: 'F38 as before: no duration was offered');
      expect(find.descendant(of: sheet, matching: text('Custom date')), findsNothing);
      await tester.tap(find.descendant(of: sheet, matching: text('Send my request')));
      await settle(tester);
      final sent = (await requests()).single;
      expect((sent['termsChosenByBorrower'], sent['installmentCount'], sent['interestPercent']), (true, 1, 8.0));
      expect(sent.keys.toSet().intersection({'interestType', 'durationChoice'}), isEmpty);
      // The request opens: its terms as F38 showed them.
      await settle(tester);
      expect(text('Proposed by you'), findsOneWidget);
      expect(text('Duration'), findsNothing);
      expect(has('custom date'), findsNothing);
      expect(has('1 installment · last on ${_day(inDays(60))}'), findsOneWidget);
      await toastGone(tester);
    });

    testWidgets('client point 73: a day that leaves fewer installments brings the count down; a day no longer allowed is said in red, with the window', (tester) async {
      sized(tester, const Size(420, 2600));
      await tontine('t1', 'Entre associations', 'association');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      await chooseGroup(tester, 'Entre associations');
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
      await typeIn(tester, fieldOf('Interest rate (%)'), '8');
      await chooseCount(tester, '3');
      // Ten days leave one installment: the count comes down, and the request can be sent.
      await pickDate(tester, inDays(10));
      expect(countShown(tester), ('1 (in one go)', 1));
      expect(has('The last repayment date is too early'), findsNothing);
      expect(has('To continue'), findsNothing);
      expect(text('ESTIMATED REPAYMENTS'), findsOneWidget);
      // Thirty days: the 3 chosen before, again.
      await pickDate(tester, inDays(30));
      expect(countShown(tester), ('3', 4));
      expect(has('To continue'), findsNothing);
      expect(text(_day(inDays(30))), findsNWidgets(2), reason: 'the field and the estimate');
      // A day before the window (the form was left open): in red, with the days that do.
      await pickDate(tester, inDays(3));
      expect(has('The last repayment date is too early for this number of installments.'), findsOneWidget);
      expect(has('From ${_day(inDays(7))} to ${_day(LoanCalculator.monthsAfter(today, 12))}'), findsOneWidget);
      expect(shown(tester, has('To continue')), contains('Last repayment date'));
      expect(button(tester, 'Send my request').onPressed, isNull);
      await tapSend(tester);
      expect(text('Send this loan request?'), findsNothing);
      expect(await requests(), isEmpty);
    });

    testWidgets('a rate outside the region\'s limits: said under the field, and the request cannot be sent', (tester) async {
      sized(tester, const Size(420, 2600));
      await tontine('t1', 'Entre associations', 'association');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      await chooseGroup(tester, 'Entre associations');
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
      await pickDate(tester, inDays(60));
      for (final String wrong in ['13', '4.99', '0']) {
        await typeIn(tester, fieldOf('Interest rate (%)'), wrong);
        expect(shown(tester, has('To continue')), contains('Interest rate'), reason: wrong);
        expect(button(tester, 'Send my request').onPressed, isNull, reason: wrong);
        expect(text('ESTIMATED REPAYMENTS'), findsNothing, reason: wrong);
        final DsTextField field = tester.widget<DsTextField>(find.byWidgetPredicate((w) => w is DsTextField && w.label == 'Interest rate (%)'));
        expect(field.errorText, _yearLine('5', '12'), reason: wrong);
      }
      // Letters and a third decimal are not typed at all.
      await typeIn(tester, fieldOf('Interest rate (%)'), '12');
      await typeIn(tester, fieldOf('Interest rate (%)'), '8 %');
      expect(tester.widget<TextField>(fieldOf('Interest rate (%)')).controller!.text, '12');
      expect(has('To continue'), findsNothing);
      expect(text(_rate('12')), findsOneWidget);
    });

    testWidgets('an Association tontine: no guarantor is asked, and the request is sent without one (client point 41)', (tester) async {
      sized(tester, const Size(420, 2600));
      await tontine('t1', 'Entre associations', 'association');
      // F41: the association sponsoring it, by its business name.
      await real.doc('users/sponsor_1').set({'id': 'sponsor_1', 'accountType': 'business', 'businessProfile': {'companyName': 'Quartier Uni', 'kind': 'association'}});
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      await chooseGroup(tester, 'Entre associations');
      await settle(tester);
      expect(has('Guarantor Spideli Email'), findsNothing);
      expect(text('GUARANTOR'), findsNothing);
      expect(text("No guarantor needed: \u2068Quartier Uni\u2069 answers for this tontine's loans."), findsOneWidget);
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
      await typeIn(tester, fieldOf('Interest rate (%)'), '8');
      await chooseCount(tester, '2');
      await pickDate(tester, inDays(60));
      expect(has('To continue'), findsNothing);
      await tapSend(tester);
      await tester.tap(find.descendant(of: find.byType(DsSheet), matching: text('Send my request')));
      await settle(tester);
      final sent = (await requests()).single;
      expect((sent['status'], sent['groupId'], sent['termsChosenByBorrower'], sent['installmentCount']), ('submitted', 't1', true, 2));
      expect(sent.containsKey('guarantor'), isFalse);
      await toastGone(tester);
    });

    testWidgets("F41: a Group tontine whose region sets group.guarantorRequired false: no guarantor step, sent without one", (tester) async {
      sized(tester, const Size(420, 2600));
      await real.doc('finance_settings/${_region}_tontines').set({'regionId': _region, 'module': 'tontines', 'group': {'guarantorRequired': false}});
      await tontine('t2', 'Les amis', 'group');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      await chooseGroup(tester, 'Les amis');
      await settle(tester);
      expect(text('GUARANTOR'), findsNothing);
      expect(has('Guarantor Spideli Email'), findsNothing);
      expect(has('No guarantor needed'), findsNothing, reason: 'nobody answers for it in its place');
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
      await typeIn(tester, fieldOf('Interest rate (%)'), '8');
      await chooseCount(tester, '2');
      await pickDate(tester, inDays(60));
      expect(has('To continue'), findsNothing);
      await tapSend(tester);
      await tester.tap(find.descendant(of: find.byType(DsSheet), matching: text('Send my request')));
      await settle(tester);
      final sent = (await requests()).single;
      expect((sent['status'], sent['groupId']), ('submitted', 't2'));
      expect(sent.containsKey('guarantor'), isFalse);
      await toastGone(tester);
    });

    testWidgets('a Group tontine: the guarantor is asked, and the request is not sent without one (client point 41)', (tester) async {
      sized(tester, const Size(420, 2600));
      await tontine('t2', 'Les amis', 'group');
      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      await chooseGroup(tester, 'Les amis');
      expect(text('GUARANTOR'), findsOneWidget);
      expect(has('Guarantor Spideli Email'), findsOneWidget);
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
      await typeIn(tester, fieldOf('Interest rate (%)'), '8');
      await chooseCount(tester, '2');
      await pickDate(tester, inDays(60));
      // Everything but the guarantor.
      final String missing = shown(tester, has('To continue'));
      expect(missing, contains('Guarantor'));
      expect(missing, isNot(contains('Interest rate')));
      expect(missing, isNot(contains('Last repayment date')));
      expect(button(tester, 'Send my request').onPressed, isNull);
      await tapSend(tester);
      expect(text('Send this loan request?'), findsNothing);
      expect(await requests(), isEmpty);
    });

    testWidgets('a Professional tontine: its salary cap, or why no loan yet; never the cap of the tontine chosen before (client point 41)', (tester) async {
      sized(tester, const Size(420, 2600));
      await tontine('p1', 'Staff Alpha', 'professional');
      await tontine('p2', 'Staff Beta', 'professional');
      await tontine('t1', 'Entre associations', 'association');
      // Confirmed in Alpha (a third: 30,000); declared only in Beta.
      Future<void> salary(String tid, {bool confirmed = true}) => real.doc('member_salaries/${tid}_b').set({
            'tontineId': tid,
            'userId': 'b',
            'monthlySalary': 90000,
            'currency': 'XAF',
            'declaredAt': Timestamp.fromDate(DateTime(2026, 11, 1)),
            'confirmedBy': confirmed ? 'a' : null,
            'confirmedAt': confirmed ? Timestamp.fromDate(DateTime(2026, 11, 2)) : null,
          });
      await salary('p1');
      await salary('p2', confirmed: false);
      // The salary's read answers in real time (the fake's snapshots).
      Future<void> pick(String name) async {
        await chooseGroup(tester, name);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await settle(tester);
      }

      await tester.pumpWidget(host(LoanApplyScreen(config: _cfg())));
      await settle(tester);
      await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '40000');

      await pick('Staff Alpha');
      expect(has('Professional tontine salary cap'), findsOneWidget);
      expect(has('GUARANTOR'), findsNothing);
      // F41: no sponsor on this tontine: the company, unnamed.
      expect(text('No guarantor needed: the company behind this tontine answers for its loans.'), findsOneWidget);
      expect(shown(tester, has('To continue')), contains('Amount exceeds salary cap'));

      await pick('Staff Beta');
      expect(has('Professional tontine salary cap'), findsNothing);
      expect(has('must be declared and confirmed by the tontine\'s administrator'), findsOneWidget);
      final String missing = shown(tester, has('To continue'));
      expect(missing, contains('Confirmed salary'));
      expect(missing, isNot(contains('Amount exceeds salary cap')));

      await pick('Entre associations');
      expect(has('Professional tontine salary cap'), findsNothing);
      expect(has('must be declared and confirmed'), findsNothing);
      expect(shown(tester, has('To continue')), allOf(isNot(contains('Confirmed salary')), isNot(contains('salary cap'))));
    });
  });

  group('lenders, voters and the guarantor', () {
    testWidgets('the Loan Centre: the rate the borrower proposed, its installments and the last day, said to be theirs; no month, no period', (tester) async {
      sized(tester, const Size(420, 900));
      final DateTime last = DateTime(2027, 3, 1);
      final LoanOffer own = LoanOffer.fromMap({
        'loanId': 'l1', 'visibility': 'public', 'status': 'funding', 'amount': 100000, 'currency': 'XAF', 'fundedAmount': 25000, 'purpose': 'business', //
        'durationMonths': 3, 'repaymentFrequency': 'custom', 'interestPercent': 8, 'termsChosenByBorrower': true, 'installmentCount': 3,
        'finalRepaymentDate': Timestamp.fromDate(endOf(last)), 'scoreBand': 'good', 'regionId': _region,
      }, FinanceGroupService.toDate);
      final LoanOffer other = LoanOffer.fromMap({
        'loanId': 'l2', 'visibility': 'public', 'status': 'funding', 'amount': 50000, 'currency': 'XAF', 'fundedAmount': 0, 'purpose': 'business', //
        'durationMonths': 6, 'repaymentFrequency': 'monthly', 'interestPercent': 0, 'regionId': _region,
      }, FinanceGroupService.toDate);
      await tester.pumpWidget(host(Scaffold(
        body: ListView(padding: const EdgeInsets.all(16), children: [LoanOfferTile(offer: own, config: _cfg()), LoanOfferTile(offer: other, config: _cfg())]),
      )));
      await settle(tester);
      // The spec's line: "8 % a year · 3 installments · last on 1 Mar 2027".
      expect(has('Interest ${_rate('8')} · 3 installments · last on ${_day(last)}'), findsOneWidget);
      expect(text('Proposed by the borrower'), findsOneWidget);
      expect(has('3 months'), findsNothing);
      expect(has('No schedule'), findsNothing);
      expect(has('ustom'), findsNothing);
      expect(find.descendant(of: find.byType(LoanOfferTile).first, matching: has('12%')), findsNothing, reason: 'never the region\'s rate on the borrower\'s loan');
      // Any other request, as before: the region's rate and its period.
      expect(text('6 months · Every month'), findsOneWidget);
      expect(has('Interest ${ltr('12%')} a year'), findsOneWidget);
    });

    testWidgets('one installment: "1 installment"', (tester) async {
      sized(tester, const Size(420, 600));
      final LoanOffer own = LoanOffer.fromMap({
        'loanId': 'l1', 'visibility': 'public', 'status': 'funding', 'amount': 100000, 'currency': 'XAF', 'fundedAmount': 0, 'purpose': 'business', //
        'durationMonths': 1, 'repaymentFrequency': 'custom', 'interestPercent': 7.5, 'termsChosenByBorrower': true, 'installmentCount': 1,
        'finalRepaymentDate': Timestamp.fromDate(endOf(DateTime(2027, 1, 15))), 'regionId': _region,
      }, FinanceGroupService.toDate);
      await tester.pumpWidget(host(Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [LoanOfferTile(offer: own, config: _cfg())]))));
      await settle(tester);
      expect(has('${_rate('7.5')} · 1 installment · last on ${_day(DateTime(2027, 1, 15))}'), findsOneWidget);
    });

    testWidgets('a member who votes: the terms on the loan and in the vote, as the borrower\'s proposal', (tester) async {
      sized(tester, const Size(420, 2200));
      signIn('x');
      await tontine('t1', 'Entre associations', 'association');
      await real.doc('loan_applications/l1').set(ownLoan(
        finalDay: inDays(90),
        status: 'voting',
        public: false,
        extra: {'votingEndsAt': Timestamp.fromDate(DateTime.now().add(const Duration(hours: 40)))},
      ));
      await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
      await settle(tester);
      // The headline: its installments and its last day, no month count and no period.
      expect(has('3 installments · last on ${_day(inDays(90))}'), findsOneWidget);
      expect(has('3 months'), findsNothing);
      expect(has('No schedule'), findsNothing);
      expect(has('Every month'), findsNothing);
      // The terms, said to be the borrower's.
      expect(text('TERMS'), findsOneWidget);
      expect(text(_rate('8')), findsOneWidget);
      expect(text('Number of installments'), findsOneWidget);
      expect(text('Last repayment date'), findsOneWidget);
      expect(text(_day(inDays(90))), findsOneWidget);
      expect(text('Proposed by the borrower'), findsOneWidget);
      expect(text('Proposed by you'), findsNothing);
      // The vote: what the member approves.
      await tester.ensureVisible(text('Approve'));
      await tester.pump();
      await tester.tap(text('Approve'));
      await settle(tester);
      final Finder sheet = find.byType(DsSheet);
      expect(find.descendant(of: sheet, matching: text('${_rate('8')} · 3 installments · last on ${_day(inDays(90))}')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: text('Proposed by the borrower')), findsOneWidget);
      await tester.tap(text('Confirm my vote'));
      await settle(tester);
      expect((await real.collection('loan_votes').get()).docs, hasLength(1));
      expect(text('You voted to approve.'), findsOneWidget);
      await toastGone(tester);
    });

    // APP-SPEC-F41-TONTINE-LOAN-GUARANTOR §3.5: on the loan, who answers for
    // it when its tontine asks for no guarantor.
    for (final (type, sponsor, line) in [
      ('association', 'Quartier Uni', "No guarantor needed: \u2068Quartier Uni\u2069 answers for this tontine's loans."),
      ('association', null, 'No guarantor needed: the association behind this tontine answers for its loans.'),
      ('group', null, null),
    ]) {
      testWidgets('F41: a loan in a $type tontine${sponsor == null ? '' : ' sponsored by $sponsor'}: ${line ?? 'no sponsor line'}', (tester) async {
        sized(tester, const Size(420, 2200));
        signIn('x');
        await tontine('t1', 'Entre associations', type);
        if (sponsor != null) await real.doc('users/sponsor_1').set({'id': 'sponsor_1', 'businessProfile': {'companyName': sponsor, 'kind': 'association'}});
        await real.doc('loan_applications/l1').set(ownLoan(
          finalDay: inDays(90),
          status: 'voting',
          public: false,
          extra: {'votingEndsAt': Timestamp.fromDate(DateTime.now().add(const Duration(hours: 40)))},
        ));
        await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
        await settle(tester);
        if (line == null) {
          expect(has('No guarantor needed'), findsNothing);
        } else {
          expect(text(line), findsOneWidget);
        }
      });
    }

    testWidgets('a lender: the terms on the loan before they lend', (tester) async {
      sized(tester, const Size(420, 2200));
      signIn('x');
      await real.doc('loan_applications/l1').set(ownLoan(finalDay: inDays(90)));
      await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
      await settle(tester);
      expect(has('3 installments · last on ${_day(inDays(90))}'), findsOneWidget);
      expect(text('TERMS'), findsOneWidget);
      expect(text(_rate('8')), findsOneWidget);
      expect(text('Proposed by the borrower'), findsOneWidget);
      expect(text('Lend to this member'), findsOneWidget);
      expect(has('3 months'), findsNothing);
      expect(has('No schedule'), findsNothing);
    });

    testWidgets('the guarantor: the terms they vouch for, in place of a duration and a frequency', (tester) async {
      sized(tester, const Size(420, 2600));
      signIn('g');
      // The note names the guarantor as their account does.
      Constant.userModel = UserModel(id: 'g', firstName: 'Binta', lastName: 'Test', regionIds: [_region]);
      await real.doc('loan_applications/l1').set(ownLoan(
        finalDay: inDays(90),
        status: 'guarantor_pending',
        extra: {'borrowerName': 'Awa Test', 'guarantor': {'userId': 'g', 'status': 'invited'}},
      ));
      await tester.pumpWidget(host(const GuarantorRequestScreen(loanId: 'l1')));
      await settle(tester);
      expect(text(_rate('8')), findsOneWidget);
      expect(text('Number of installments'), findsOneWidget);
      expect(text('Last repayment date'), findsOneWidget);
      expect(text(_day(inDays(90))), findsOneWidget);
      expect(text('Proposed by the borrower'), findsOneWidget);
      expect(text('Duration'), findsNothing);
      expect(text('Repayment frequency'), findsNothing);
      expect(has('No schedule'), findsNothing);
    });
  });

  // F73 section 3.2: a rate charged once reads "20 % once" wherever the
  // loan's terms are shown, and the duration picked comes first ("6 months ·
  // 3 installments · last on ..."); a loan of the 22 Dec 2026 test builds
  // (interestMode) still reads once; an older loan reads "a year" and no
  // duration.
  group('F73: how the rate is charged and the duration picked, for everyone who reads them', () {
    final String once = '${ltr('8 %')} once';

    testWidgets('the Loan Centre tile', (tester) async {
      sized(tester, const Size(420, 1400));
      final DateTime last = DateTime(2027, 3, 1);
      LoanOffer offer(String id, Map<String, dynamic> extra) => LoanOffer.fromMap({
            'loanId': id, 'visibility': 'public', 'status': 'funding', 'amount': 100000, 'currency': 'XAF', 'fundedAmount': 0, 'purpose': 'business', //
            'durationMonths': 3, 'repaymentFrequency': 'custom', 'interestPercent': 8, 'termsChosenByBorrower': true, 'installmentCount': 3,
            'finalRepaymentDate': Timestamp.fromDate(endOf(last)), 'regionId': _region, ...extra,
          }, FinanceGroupService.toDate);
      await tester.pumpWidget(host(Scaffold(
        body: ListView(padding: const EdgeInsets.all(16), children: [
          LoanOfferTile(offer: offer('l1', {'interestType': 'one_time', 'durationChoice': 3}), config: _cfg()),
          LoanOfferTile(offer: offer('l2', {'interestType': 'per_duration', 'durationChoice': 'custom'}), config: _cfg()),
          LoanOfferTile(offer: offer('l3', {'interestMode': 'one_time'}), config: _cfg()),
          LoanOfferTile(offer: offer('l4', {}), config: _cfg()),
        ]),
      )));
      await settle(tester);
      // The spec's lines: "20 % once" and "6 months · 3 installments · last on 23 Jun 2027".
      expect(has('Interest $once · 3 months · 3 installments · last on ${_day(last)}'), findsOneWidget);
      expect(has('Interest ${_rate('8')} · custom date · 3 installments · last on ${_day(last)}'), findsOneWidget);
      expect(has('Interest $once · 3 installments · last on ${_day(last)}'), findsOneWidget, reason: 'a 22 Dec copy: once, no duration');
      expect(has('Interest ${_rate('8')} · 3 installments · last on ${_day(last)}'), findsOneWidget, reason: 'an older copy: a year');
    });

    testWidgets('a member who votes: the terms and the vote', (tester) async {
      sized(tester, const Size(420, 2200));
      signIn('x');
      await tontine('t1', 'Entre associations', 'association');
      await real.doc('loan_applications/l1').set(ownLoan(
        finalDay: inDays(90),
        status: 'voting',
        public: false,
        extra: {'interestType': 'one_time', 'durationChoice': 3, 'votingEndsAt': Timestamp.fromDate(DateTime.now().add(const Duration(hours: 40)))},
      ));
      await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
      await settle(tester);
      expect(text(once), findsOneWidget);
      expect(text('charged once, whatever the duration'), findsOneWidget);
      expect(text(_rate('8')), findsNothing);
      expect(has('3 months · 3 installments · last on ${_day(inDays(90))}'), findsOneWidget);
      expect(text('Duration'), findsOneWidget);
      expect(text('3 months'), findsOneWidget);
      await tester.ensureVisible(text('Approve'));
      await tester.pump();
      await tester.tap(text('Approve'));
      await settle(tester);
      final Finder sheet = find.byType(DsSheet);
      expect(find.descendant(of: sheet, matching: text('$once · 3 months · 3 installments · last on ${_day(inDays(90))}')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: text('charged once, whatever the duration')), findsOneWidget);
    });

    testWidgets('a member who votes on a loan of the 22 Dec 2026 test builds (interestMode): still once', (tester) async {
      sized(tester, const Size(420, 2200));
      signIn('x');
      await tontine('t1', 'Entre associations', 'association');
      await real.doc('loan_applications/l1').set(ownLoan(
        finalDay: inDays(90),
        status: 'voting',
        public: false,
        extra: {'interestMode': 'one_time', 'votingEndsAt': Timestamp.fromDate(DateTime.now().add(const Duration(hours: 40)))},
      ));
      await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
      await settle(tester);
      expect(text(once), findsOneWidget);
      expect(text(_rate('8')), findsNothing);
      expect(text('Duration'), findsNothing, reason: 'no duration kept');
      await tester.ensureVisible(text('Approve'));
      await tester.pump();
      await tester.tap(text('Approve'));
      await settle(tester);
      expect(find.descendant(of: find.byType(DsSheet), matching: text('$once · 3 installments · last on ${_day(inDays(90))}')), findsOneWidget);
    });

    testWidgets('the guarantor', (tester) async {
      sized(tester, const Size(420, 2600));
      signIn('g');
      Constant.userModel = UserModel(id: 'g', firstName: 'Binta', lastName: 'Test', regionIds: [_region]);
      await real.doc('loan_applications/l1').set(ownLoan(
        finalDay: inDays(90),
        status: 'guarantor_pending',
        extra: {'interestType': 'one_time', 'durationChoice': 'custom', 'borrowerName': 'Awa Test', 'guarantor': {'userId': 'g', 'status': 'invited'}},
      ));
      await tester.pumpWidget(host(const GuarantorRequestScreen(loanId: 'l1')));
      await settle(tester);
      expect(text(once), findsOneWidget);
      expect(text('charged once, whatever the duration'), findsOneWidget);
      expect(text(_rate('8')), findsNothing);
      expect(text('Custom date'), findsOneWidget, reason: 'the duration picked');
    });

    testWidgets('the agreement: the rate of the amount and its total', (tester) async {
      sized(tester, const Size(420, 2600));
      final Map<String, dynamic> raw = ownLoan(finalDay: inDays(90), status: 'agreement_pending', extra: {'interestType': 'one_time', 'durationChoice': 3, 'fundedAmount': 100000, 'lenderIds': ['x']});
      await real.doc('loan_applications/l1').set(raw);
      await real.doc('loan_agreements/l1').set({...LoanPlans.agreement(Loan.fromMap(raw, FinanceGroupService.toDate), _cfg(), DateTime.now()), 'createdAt': Timestamp.now()});
      await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
      await settle(tester);
      expect(text('LOAN AGREEMENT'), findsOneWidget);
      expect(text(once), findsNWidgets(2), reason: 'the terms and the agreement');
      expect(text('charged once, whatever the duration · Proposed by you'), findsOneWidget);
      expect(text(_money(108000)), findsOneWidget);
      expect(text(_rate('8')), findsNothing);
    });

    testWidgets('an agreement of the 22 Dec 2026 test builds (interestMode): still once', (tester) async {
      sized(tester, const Size(420, 2600));
      final Map<String, dynamic> raw = ownLoan(finalDay: inDays(90), status: 'agreement_pending', extra: {'fundedAmount': 100000, 'lenderIds': ['x']});
      await real.doc('loan_applications/l1').set(raw);
      final Map<String, dynamic> agreement = LoanPlans.agreement(Loan.fromMap(raw, FinanceGroupService.toDate), _cfg(), DateTime.now())
        ..remove('interestType')
        ..['interestMode'] = 'one_time';
      await real.doc('loan_agreements/l1').set({...agreement, 'createdAt': Timestamp.now()});
      await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
      await settle(tester);
      expect(text('charged once, whatever the duration · Proposed by you'), findsOneWidget);
    });
  });

  group('the agreement, for the borrower', () {
    Future<void> agreed(DateTime finalDay, {int count = 3}) async {
      final Map<String, dynamic> raw = ownLoan(finalDay: finalDay, count: count, status: 'agreement_pending', extra: {'fundedAmount': 100000, 'lenderIds': ['x']});
      await real.doc('loan_applications/l1').set(raw);
      final Loan loan = Loan.fromMap(raw, FinanceGroupService.toDate);
      final Map<String, dynamic> a = LoanPlans.agreement(loan, _cfg(), DateTime.now());
      await real.doc('loan_agreements/l1').set({...a, 'createdAt': Timestamp.now()});
    }

    testWidgets('the rate they proposed, the installments and their dates for a pay-out today, to the day they chose', (tester) async {
      sized(tester, const Size(420, 2600));
      await agreed(inDays(90));
      await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
      await settle(tester);
      expect(text('LOAN AGREEMENT'), findsOneWidget);
      expect(text(_rate('8')), findsNWidgets(2), reason: 'the terms and the agreement');
      expect(text('Proposed by you'), findsNWidgets(2));
      expect(text('12% a year'), findsNothing, reason: 'never the region\'s rate');
      expect(text(_money(101973)), findsOneWidget);
      expect(text('REPAYMENT SCHEDULE'), findsOneWidget);
      expect(text('Repayments'), findsNothing, reason: 'no period');
      expect(has('No schedule'), findsNothing);
      expect(text('First installment'), findsOneWidget);
      expect(text(_day(inDays(30))), findsOneWidget);
      expect(text(_day(inDays(90))), findsNWidgets(2), reason: 'the terms and the schedule');
      expect(text('The dates are set when the loan is paid out: those shown are for a pay-out today.'), findsOneWidget);
      expect(has('The last installment is due on'), findsNothing);
      await tester.ensureVisible(text('See the schedule'));
      await tester.pump();
      await tester.tap(text('See the schedule'));
      await settle(tester);
      expect(text('1. ${_day(inDays(30))}'), findsOneWidget);
      expect(text('2. ${_day(inDays(60))}'), findsOneWidget);
      expect(text('3. ${_day(inDays(90))}'), findsOneWidget);
      expect(text(_money(33993)), findsOneWidget);
    });

    testWidgets('the funding took long: the last installment later than chosen, said before they accept', (tester) async {
      sized(tester, const Size(420, 2800));
      // The last day in 10 days, 3 installments at least 7 days apart: 21 days.
      await agreed(inDays(10));
      await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
      await settle(tester);
      expect(
        text('The last installment is due on ${_day(inDays(21))} instead of ${_day(inDays(10))}: installments are at least 7 days apart, counted from the pay-out.'),
        findsOneWidget,
      );
      expect(text(_day(inDays(7))), findsOneWidget, reason: 'the first installment');
      expect(text(_day(inDays(21))), findsOneWidget, reason: 'the last one');
      expect(text(_money(100460)), findsOneWidget, reason: 'the interest of the 21 days');
      await tester.ensureVisible(text('See the schedule'));
      await tester.pump();
      await tester.tap(text('See the schedule'));
      await settle(tester);
      expect(text('2. ${_day(inDays(14))}'), findsOneWidget);
    });
  });

  group('small phone (320 x 640), large text, Arabic', () {
    for (final (Locale locale, double scale) in [(const Locale('en', 'US'), 1.5), (const Locale('fr', 'FR'), 1.5), (const Locale('ar', 'AR'), 1.5), (const Locale('ar', 'AR'), 1.0)]) {
      final String name = '${locale.languageCode} x$scale';

      testWidgets('the form with the borrower\'s terms and its confirmation ($name)', (tester) async {
        sized(tester, const Size(320, 640));
        await settings(terms: _f73);
        await tontine('t1', 'Entre associations', 'association');
        await tester.pumpWidget(host(LoanApplyScreen(config: _cfg(terms: _f73)), locale: locale, scale: scale));
        await settle(tester);
        noError(tester);
        await chooseGroup(tester, 'Entre associations');
        await typeIn(tester, find.descendant(of: find.byType(FinAmountField), matching: find.byType(TextField)), '100000');
        await typeIn(tester, fieldOf('Interest rate (%)'.tr), '8');
        await chooseCount(tester, '3');
        // F73: a listed duration and its last day, the way the rate is charged
        // and its line, then 'Custom date' and a day before the window: the
        // error under the field.
        await tapChip(tester, '3 ${'months'.tr}');
        noError(tester);
        expect(has("Last repayment: @date".trParams({'date': ''}).trim()), findsOneWidget);
        await tapChip(tester, 'Charged once on the amount'.tr);
        noError(tester);
        await typeIn(tester, fieldOf('Interest rate (%)'.tr), '20');
        noError(tester);
        await tapChip(tester, 'Custom date'.tr);
        noError(tester);
        await pickDate(tester, inDays(3));
        noError(tester);
        expect(has('The last repayment date is too early for this number of installments.'.tr), findsOneWidget);
        await pickDate(tester, inDays(90));
        noError(tester);
        // The whole form, top to bottom.
        final Finder list = find.byType(Scrollable).first;
        for (int i = 0; i < 12; i++) {
          await tester.drag(list, const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 100));
          noError(tester);
        }
        // The confirmation.
        expect(button(tester, 'Send my request'.tr).onPressed, isNotNull);
        await tapSend(tester);
        noError(tester);
        expect(text('Send this loan request?'.tr), findsOneWidget);
        final Finder sheet = find.byType(DsSheet);
        final Finder inner = find.descendant(of: sheet, matching: find.byType(Scrollable));
        if (inner.evaluate().isNotEmpty) {
          for (int i = 0; i < 6; i++) {
            await tester.drag(inner.first, const Offset(0, -250));
            await tester.pump(const Duration(milliseconds: 100));
            noError(tester);
          }
        }
        // Its buttons stay in reach.
        expect(find.descendant(of: sheet, matching: text('Change'.tr)).hitTestable(), findsOneWidget);
        await tester.tap(find.descendant(of: sheet, matching: text('Change'.tr)));
        await settle(tester);
        expect(await requests(), isEmpty);
        noError(tester);
      });

      testWidgets('the Loan Centre tile, the loan for a voter and the vote ($name)', (tester) async {
        sized(tester, const Size(320, 640));
        signIn('x');
        final LoanOffer own = LoanOffer.fromMap({
          'loanId': 'l1', 'visibility': 'public', 'status': 'funding', 'amount': 100000000, 'currency': 'XAF', 'fundedAmount': 25000000, 'purpose': 'business', //
          'durationMonths': 12, 'repaymentFrequency': 'custom', 'interestPercent': 12.75, 'termsChosenByBorrower': true, 'installmentCount': 12,
          'finalRepaymentDate': Timestamp.fromDate(endOf(inDays(360))), 'scoreBand': 'excellent', 'regionId': _region,
          // F73: the longest line, a rate charged once and a duration.
          'interestType': 'one_time', 'durationChoice': 12,
        }, FinanceGroupService.toDate);
        await tester.pumpWidget(host(Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [LoanOfferTile(offer: own, config: _cfg())])), locale: locale, scale: scale));
        await settle(tester);
        noError(tester);
        expect(text('Proposed by the borrower'.tr), findsOneWidget);

        await tontine('t1', 'Entre associations', 'association');
        await real.doc('loan_applications/l1').set(ownLoan(
          finalDay: inDays(360),
          count: 12,
          status: 'voting',
          public: false,
          extra: {'amount': 100000000, 'interestPercent': 12.75, 'interestType': 'one_time', 'durationChoice': 12, 'votingEndsAt': Timestamp.fromDate(DateTime.now().add(const Duration(hours: 40)))},
        ));
        await tester.pumpWidget(host(const LoanScreen(loanId: 'l1'), locale: locale, scale: scale));
        await settle(tester);
        noError(tester);
        final Finder list = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(text('Terms'.tr.toUpperCase()), 150, scrollable: list);
        noError(tester);
        for (int i = 0; i < 8; i++) {
          await tester.drag(list, const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 100));
          noError(tester);
        }
        await tester.ensureVisible(text('Approve'.tr));
        await tester.pump();
        await tester.tap(text('Approve'.tr));
        await settle(tester);
        noError(tester);
        expect(find.descendant(of: find.byType(DsSheet), matching: text('Proposed by the borrower'.tr)), findsOneWidget);
      });

      testWidgets('the agreement with a last installment later than chosen ($name)', (tester) async {
        sized(tester, const Size(320, 640));
        final Map<String, dynamic> raw = ownLoan(finalDay: inDays(10), status: 'agreement_pending', extra: {'fundedAmount': 100000, 'lenderIds': ['x']});
        await real.doc('loan_applications/l1').set(raw);
        await real.doc('loan_agreements/l1').set({...LoanPlans.agreement(Loan.fromMap(raw, FinanceGroupService.toDate), _cfg(), DateTime.now()), 'createdAt': Timestamp.now()});
        await tester.pumpWidget(host(const LoanScreen(loanId: 'l1'), locale: locale, scale: scale));
        await settle(tester);
        noError(tester);
        final Finder list = find.byType(Scrollable).first;
        for (int i = 0; i < 10; i++) {
          await tester.drag(list, const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 100));
          noError(tester);
        }
        expect(text('Proposed by you'.tr), findsWidgets);
      });
    }
  });
}
