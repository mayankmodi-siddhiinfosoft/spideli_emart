// ignore_for_file: subtype_of_sealed_class
// F49 (APP-SPEC-F49-VOTERS-SEE-ASSESSMENT), client point 49: "Allow any member
// of a Tontine to see the credit assessment of a borrower before voting."
//
// While a group votes on a loan, the members who vote (eligibleVoterIds) see
// the borrower's credit assessment above Approve / Decline: the score out of
// 850, the band in its colour, the reasons (+ / -), when it was made and
// whether it is the Spideli credit score. Never the reasons' details, never
// for anyone else, never once the vote is over. The panel writes it
// (`loan_applications/{id}.voterAssessment`); without one the member is told
// and votes all the same. The borrower is told before sending a group request.
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/user_model.dart';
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
import 'package:shared_preferences/shared_preferences.dart';

/// [real], whose transactions answer once their writes are in.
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

const Map<String, dynamic> _settings = {
  'currencies': ['XAF'],
  'durationsMonths': [3, 6, 12],
  'repaymentFrequencies': ['monthly'],
  'purposes': ['business'],
  'interest': {'method': 'flat', 'annualPercent': 12},
  'voting': {'quorumPercent': 50, 'approvalPercent': 60, 'durationHours': 48},
  'paymentMethods': ['wallet'],
};

/// What the panel writes when the admin opens the vote (spec section 2), with
/// a detail line and a count the members must never see.
Map<String, dynamic> _assessment({int score = 640, String band = 'Fair', String source = 'review', bool dated = true}) => {
      'score': score,
      'band': band,
      'factors': [
        {'label': 'Identity verified', 'impact': 'positive', 'detail': 'KYC basic since March'},
        {'label': 'Contributions paid late', 'impact': 'negative', 'detail': '3 contributions paid after the due date', 'count': 3},
        {'label': 'Savings history', 'impact': 'positive'},
      ],
      'source': source,
      if (dated) 'assessedAt': Timestamp.fromDate(DateTime(2026, 12, 5, 10)),
    };

void main() {
  group('the assessment the panel writes', () {
    DateTime? date(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

    test('the score, the band, the reasons in order, the source and the date; no detail', () {
      final VoterAssessment a = VoterAssessment.fromMap(_assessment(source: 'score'), date)!;
      expect([a.score, a.band, a.source, a.fromCreditScore, a.assessedAt], [640, 'fair', 'score', true, DateTime(2026, 12, 5, 10)]);
      expect([for (final f in a.factors) (f.label, f.impact, f.detail)], [
        ('Identity verified', 'positive', ''),
        ('Contributions paid late', 'negative', ''),
        ('Savings history', 'positive', ''),
      ]);
    });

    test('a band in any case, or none (from the score); an unknown impact is neither + nor -', () {
      VoterAssessment? of(Map<String, dynamic> m) => VoterAssessment.fromMap(m, date);
      expect(of({'score': 760, 'band': 'EXCELLENT'})!.band, 'excellent');
      expect([for (final s in [760, 700, 600, 450]) of({'score': s})!.band], ['excellent', 'good', 'fair', 'poor']);
      expect(of({'score': '700'})!.band, 'good');
      final VoterAssessment a = of({
        'score': 640,
        'factors': [
          {'label': ' Identity verified ', 'impact': 'Positive'},
          {'label': '', 'impact': 'negative'},
          {'impact': 'negative'},
          {'label': 'Other', 'impact': 'mixed'},
          'not a reason',
        ],
      })!;
      expect([for (final f in a.factors) (f.label, f.impact)], [('Identity verified', 'positive'), ('Other', 'neutral')]);
      expect([a.source, a.assessedAt], ['review', null]);
    });

    test('nothing to show: no map, no score, or a score off the 300-850 scale', () {
      for (final dynamic v in [null, 'x', 3, <String, dynamic>{}, {'score': 'high'}, {'score': 299}, {'score': 851}, {'score': double.nan}]) {
        expect(VoterAssessment.fromMap(v, date), isNull, reason: '$v');
      }
      expect(VoterAssessment.fromMap({'score': 300}, date)!.score, 300);
      expect(VoterAssessment.fromMap({'score': 850}, date)!.score, 850);
    });

    test('on the loan; a loan without one has none', () {
      Loan loan(Map<String, dynamic> extra) => Loan.fromMap({'id': 'l1', 'borrowerId': 'b', 'groupId': 't1', 'status': 'voting', 'eligibleVoterIds': ['x', 'y'], ...extra}, date);
      expect(loan({'voterAssessment': _assessment()}).voterAssessment?.score, 640);
      expect(loan({}).voterAssessment, isNull);
    });

    test('shown to the members who vote, while the vote is open, and to nobody else', () {
      Loan loan({String status = 'voting', String groupId = 't1', String visibility = 'group'}) => Loan.fromMap({
            'id': 'l1', 'borrowerId': 'b', 'groupId': groupId, 'visibility': visibility, 'status': status, //
            'eligibleVoterIds': ['x', 'y'], 'guarantor': {'userId': 'g', 'status': 'accepted'}, 'voterAssessment': _assessment(),
          }, date);
      final Loan voting = loan();
      expect([for (final uid in ['x', 'y', 'b', 'g', 'z', '']) VoterAssessment.shownTo(voting, uid)], [true, true, false, false, false, false]);
      for (final status in ['submitted', 'under_review', 'funding', 'rejected', 'cancelled', 'active']) {
        expect(VoterAssessment.shownTo(loan(status: status), 'x'), isFalse, reason: status);
      }
      expect(VoterAssessment.shownTo(loan(groupId: '', visibility: 'public'), 'x'), isFalse);
    });

    test('the bands and the known reasons in English, French and Arabic; the bands are not the ratings\' words', () {
      expect([for (final b in LoanRisk.bands) LoanRisk.key(b)], ['credit_band_excellent', 'credit_band_good', 'credit_band_fair', 'credit_band_poor']);
      expect(LoanRisk.key('unknown'), 'credit_band_poor');
      expect([for (final b in LoanRisk.bands) enUS[LoanRisk.key(b)]], ['Excellent', 'Good', 'Fair', 'Poor']);
      expect([for (final b in LoanRisk.bands) frFR[LoanRisk.key(b)]], ['Excellent', 'Bon', 'Moyen', 'Faible']);
      expect([for (final b in LoanRisk.bands) arAR[LoanRisk.key(b)]], ['ممتاز', 'جيد', 'مقبول', 'ضعيف']);
      // The spec's table (section 3.4).
      expect([for (final r in VoterAssessment.knownReasons) frFR[r]], ['Identité vérifiée', 'Identité non vérifiée', 'Cotisations à temps', 'Cotisations payées en retard', 'Cotisations manquées']);
      expect([for (final r in VoterAssessment.knownReasons) arAR[r]], ['الهوية موثقة', 'الهوية غير موثقة', 'المساهمات في موعدها', 'مساهمات مدفوعة متأخرة', 'مساهمات فائتة']);
      expect([for (final r in VoterAssessment.knownReasons) enUS[r]], VoterAssessment.knownReasons);
      expect(VoterAssessment.isKnownReason('Savings history'), isFalse);
    });
  });

  group('on the screens', () {
    late FakeFirebaseFirestore real;
    late _Db db;

    Widget host(Widget home, {Locale locale = const Locale('en', 'US'), double scale = 1}) => GetMaterialApp(
          theme: DsTheme.light(),
          translationsKeys: {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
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

    void sized(WidgetTester tester, Size size) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
    }

    Finder text(String s) => find.text(s, findRichText: true);

    /// "640 / 850", as the card writes a score.
    String score(int n) => '${ltr('$n')}${ltr(' / 850')}';

    void noError(WidgetTester tester) {
      final Object? e = tester.takeException();
      if (e != null) fail(e is FlutterError ? e.toStringDeep() : '$e');
    }

    void signIn(String uid) {
      FinanceRegion.uidSource = () => uid;
      TransactionGuard.uid = () => uid;
      FinanceService.debugUid = uid;
      FinanceLendingService.debugUid = uid;
      FinanceGroupService.debugUid = uid;
      Constant.userModel = UserModel(id: uid, regionIds: [_region]);
    }

    /// b asks group t1 (x and y vote; g is the guarantor) for a loan.
    Future<void> loan({String status = 'voting', Map<String, dynamic>? assessment}) => real.doc('loan_applications/l1').set({
          'id': 'l1',
          'borrowerId': 'b',
          'groupId': 't1',
          'groupName': 'Entre amis',
          'visibility': 'group',
          'anonymous': true,
          'status': status,
          'regionId': _region,
          'currency': 'XAF',
          'amount': 100000,
          'fundedAmount': 0,
          'outstandingAmount': 0,
          'repaidAmount': 0,
          'durationMonths': 3,
          'repaymentFrequency': 'monthly',
          'purpose': 'business',
          'eligibleVoterIds': ['x', 'y'],
          'lenderIds': <String>[],
          'guarantor': {'userId': 'g', 'status': 'accepted'},
          'votes': {'yes': 0, 'no': 0},
          'votingEndsAt': Timestamp.fromDate(DateTime.now().add(const Duration(hours: 40))),
          'createdAt': Timestamp.fromDate(DateTime.now().subtract(const Duration(hours: 2))),
          'voterAssessment': ?assessment,
        });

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
      signIn('x');
      await real.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'name': 'CFA franc', 'symbol': 'FCFA', 'isActive': true});
      await real.doc('regions/$_region').set({'id': _region, 'name': 'Yaounde', 'currencyId': 'xaf', 'financeEnabled': true, 'publish': true});
      await RegionService.ensureLoaded(force: true);
      await FinanceRegion.choose(_region);
      await real.doc('finance_settings/${_region}_lending').set({..._settings, 'regionId': _region, 'module': 'lending'});
      await real.doc('tontines/t1').set({
        'id': 't1', 'name': 'Entre amis', 'type': 'group', 'currency': 'XAF', 'status': 'active', //
        'adminIds': ['x'], 'memberIds': ['b', 'x', 'y'], 'regionId': _region,
      });
    });

    tearDown(() {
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

    testWidgets('a member who votes: the score, the band and the reasons above the buttons; no detail; a new assessment shows at once', (tester) async {
      sized(tester, const Size(420, 2400));
      await loan(assessment: _assessment(source: 'score'));
      await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
      await settle(tester);
      noError(tester);
      expect(text('CREDIT ASSESSMENT'), findsOneWidget);
      expect(text(score(640)), findsOneWidget);
      expect(text('Fair'), findsOneWidget);
      expect(text('Identity verified'), findsOneWidget);
      expect(text('Contributions paid late'), findsOneWidget);
      expect(text('Savings history'), findsOneWidget);
      expect(text('+'), findsNWidgets(2));
      expect(text('−'), findsOneWidget);
      expect(text('Assessed on ${ltr('05 Dec 2026')} · Spideli credit score'), findsOneWidget);
      // Never the details or the counts.
      expect(find.textContaining('KYC basic', findRichText: true), findsNothing);
      expect(find.textContaining('after the due date', findRichText: true), findsNothing);
      // Above Approve / Decline, which stay.
      expect(tester.getTopLeft(text('CREDIT ASSESSMENT')).dy, lessThan(tester.getTopLeft(text('Approve')).dy));
      expect(tester.widget<DsButton>(find.ancestor(of: text('Approve'), matching: find.byType(DsButton))).onPressed, isNotNull);

      // The admin saves a new assessment during the vote.
      await real.doc('loan_applications/l1').update({'voterAssessment': _assessment(score: 610, source: 'review')});
      await settle(tester);
      expect(text(score(610)), findsOneWidget);
      expect(text(score(640)), findsNothing);
      expect(text('Assessed on ${ltr('05 Dec 2026')}'), findsOneWidget);
      noError(tester);
    });

    testWidgets('no assessment on the loan: said, and the member still votes', (tester) async {
      sized(tester, const Size(420, 2400));
      await loan();
      await tester.pumpWidget(host(const LoanScreen(loanId: 'l1')));
      await settle(tester);
      expect(text('The credit assessment is not available.'), findsOneWidget);
      expect(text('CREDIT ASSESSMENT'), findsNothing);
      await tester.ensureVisible(text('Approve'));
      await tester.pump();
      await tester.tap(text('Approve'));
      await settle(tester);
      await tester.tap(text('Confirm my vote'));
      await settle(tester);
      expect((await real.collection('loan_votes').get()).docs, hasLength(1));
      await tester.pump(const Duration(seconds: 6));
      noError(tester);
    });

    testWidgets('the borrower, the guarantor and a member who does not vote never see it', (tester) async {
      sized(tester, const Size(420, 2400));
      await loan(assessment: _assessment());
      for (final uid in ['b', 'g', 'z']) {
        signIn(uid);
        await tester.pumpWidget(host(LoanScreen(key: ValueKey(uid), loanId: 'l1')));
        await settle(tester);
        expect(text('CREDIT ASSESSMENT'), findsNothing, reason: uid);
        expect(text('The credit assessment is not available.'), findsNothing, reason: uid);
        expect(text(score(640)), findsNothing, reason: uid);
      }
      noError(tester);
    });

    testWidgets('once the vote is over it is gone, even before the panel removes it', (tester) async {
      sized(tester, const Size(420, 2400));
      for (final status in ['funding', 'rejected', 'cancelled']) {
        await loan(status: status, assessment: _assessment());
        await tester.pumpWidget(host(LoanScreen(key: ValueKey(status), loanId: 'l1')));
        await settle(tester);
        expect(text('CREDIT ASSESSMENT'), findsNothing, reason: status);
        expect(text('The credit assessment is not available.'), findsNothing, reason: status);
      }
      noError(tester);
    });

    testWidgets('the borrower is told before sending a request to their group, not to the Loan Centre', (tester) async {
      sized(tester, const Size(420, 2400));
      signIn('b');
      const String told = 'The members of your group will see your credit assessment (score, band and reasons) while they vote.';
      final LendingConfig cfg = LendingConfig.parse(_settings)!;
      await tester.pumpWidget(host(LoanApplyScreen(config: cfg)));
      await settle(tester);
      expect(text(told), findsOneWidget);
      await tester.tap(text('Loan Centre (Public)'));
      await settle(tester);
      expect(text(told), findsNothing);
      noError(tester);
    });

    for (final (Locale locale, double scale, String title, String band, String reason) in [
      (const Locale('fr', 'FR'), 1.5, 'ÉVALUATION DE CRÉDIT', 'Moyen', 'Identité vérifiée'),
      (const Locale('ar', 'AR'), 1.5, 'التقييم الائتماني', 'مقبول', 'الهوية موثقة'),
      (const Locale('ar', 'AR'), 1.0, 'التقييم الائتماني', 'مقبول', 'مساهمات مدفوعة متأخرة'),
    ]) {
      testWidgets('small phone, large text: in ${locale.languageCode} x$scale', (tester) async {
        sized(tester, const Size(320, 640));
        await loan(assessment: _assessment(source: 'score'));
        await tester.pumpWidget(host(const LoanScreen(loanId: 'l1'), locale: locale, scale: scale));
        await settle(tester);
        noError(tester);
        final Finder list = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(text(title), 150, scrollable: list);
        noError(tester);
        expect(text(band), findsOneWidget);
        await tester.scrollUntilVisible(text(reason), 150, scrollable: list);
        // A reason the app does not know stays as the panel wrote it.
        await tester.scrollUntilVisible(text('Savings history'), 150, scrollable: list);
        for (int i = 0; i < 6; i++) {
          await tester.drag(list, const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 100));
          noError(tester);
        }
      });
    }
  });
}
