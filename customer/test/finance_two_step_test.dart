// Spec F50, client point 50 (point 96): two-step verification for Spideli
// Finance. Optional, turned on in Finance > Security (a code by SMS at each
// sign-in), recommended on Finance Home while it is off, and asked again when
// Finance is opened more than 12 hours after the last check. The second
// factor lives in Firebase Authentication only (nothing in Firestore).
import 'dart:async';

import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:customer/screen_ui/finance/security_screens.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_security_rules.dart';
import 'package:customer/utils/mfa_challenge.dart';
import 'package:customer/utils/preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Info extends Fake implements UserInfo {
  _Info(this.providerId);

  @override
  final String providerId;
}

class _Token extends Fake implements IdTokenResult {
  _Token(this.authTime, this.signInProvider);

  @override
  final DateTime? authTime;

  @override
  final String? signInProvider;
}

class _MultiFactor extends Fake implements MultiFactor {
  _MultiFactor(this.factors);

  final List<MultiFactorInfo> factors;
  final List<String> removed = [];

  @override
  Future<List<MultiFactorInfo>> getEnrolledFactors() async => List.of(factors);

  @override
  Future<void> unenroll({String? factorUid, MultiFactorInfo? multiFactorInfo}) async {
    removed.add(factorUid!);
    factors.removeWhere((f) => f.uid == factorUid);
  }
}

class _User extends Fake implements User {
  _User({
    this.uid = 'u1',
    this.providers = const ['password'],
    this.email = 'ama@example.cm',
    this.emailVerified = true,
    this.phoneNumber,
    DateTime? signedInAt,
    List<MultiFactorInfo>? factors,
  })  : signedInAt = signedInAt ?? DateTime.now(),
        multiFactor = _MultiFactor(factors ?? []);

  @override
  final String uid;
  final List<String> providers;
  @override
  final String? email;
  @override
  bool emailVerified;
  @override
  final String? phoneNumber;
  DateTime signedInAt;
  @override
  final _MultiFactor multiFactor;

  /// The customer opened the link in the mail app meanwhile.
  bool verifiesOnReload = false;

  @override
  List<UserInfo> get providerData => [for (final p in providers) _Info(p)];

  @override
  Future<void> reload() async {
    if (verifiesOnReload) emailVerified = true;
  }

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async => _Token(signedInAt, providers.first);

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async => 'TOKEN';
}

PhoneMultiFactorInfo _phone(String uid, String number) =>
    PhoneMultiFactorInfo(displayName: 'Phone', enrollmentTimestamp: DateTime.utc(2026, 12, 7).millisecondsSinceEpoch / 1000, factorId: 'phone', uid: uid, phoneNumber: number);

String _iso(String s) => '\u2066$s\u2069';

void main() {
  group('the rules', () {
    final now = DateTime(2026, 12, 7, 20);
    bool fresh({Duration? auth, Duration? checked}) =>
        FinanceTwoStepRules.fresh(authTime: auth == null ? null : now.subtract(auth), checkedAt: checked == null ? null : now.subtract(checked), now: now);

    test('Finance opens without asking for 12 hours after the last sign-in or check', () {
      expect(fresh(auth: const Duration(hours: 1)), isTrue);
      expect(fresh(auth: const Duration(hours: 11, minutes: 59)), isTrue);
      expect(fresh(auth: const Duration(hours: 12)), isFalse);
      expect(fresh(auth: const Duration(days: 3)), isFalse);
      expect(fresh(auth: const Duration(hours: 20), checked: const Duration(hours: 2)), isTrue, reason: "this phone's check is the latest");
      expect(fresh(auth: const Duration(hours: 2), checked: const Duration(hours: 20)), isTrue);
      expect(fresh(), isFalse, reason: 'nothing known: asked');
    });

    test("a clock set back is not believed; a phone whose clock is behind Firebase's uses its own stamp", () {
      expect(fresh(auth: const Duration(hours: 1), checked: const Duration(hours: -24)), isFalse, reason: 'stamped tomorrow: the clock went back');
      expect(fresh(checked: const Duration(minutes: -3)), isTrue, reason: 'within 5 minutes');
      expect(fresh(auth: const Duration(hours: -2)), isFalse, reason: "a sign-in 2 hours ahead of this phone's clock");
      expect(fresh(auth: const Duration(hours: -2), checked: const Duration(hours: 1)), isTrue);
    });

    test('Finance Home recommends it while it is off, never to a phone-number account', () {
      expect(FinanceTwoStepRules.recommend(enrolledFactors: 0, eligibility: MfaEligibility.ready), isTrue);
      expect(FinanceTwoStepRules.recommend(enrolledFactors: 0, eligibility: MfaEligibility.emailUnverified), isTrue, reason: 'the e-mail is confirmed on the way');
      expect(FinanceTwoStepRules.recommend(enrolledFactors: 0, eligibility: MfaEligibility.unsupportedSignIn), isFalse);
      expect(FinanceTwoStepRules.recommend(enrolledFactors: 1, eligibility: MfaEligibility.ready), isFalse);
    });
  });

  group('opening Finance', () {
    late DateTime now;
    late int asked;
    late bool answer;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Preferences.initPref();
      now = DateTime(2026, 12, 7, 20);
      asked = 0;
      answer = true;
      FinanceEntrance.clock = () => now;
      FinanceEntrance.confirmIdentity = () async {
        asked++;
        return answer;
      };
    });

    test('signed out: nothing to protect, its screens ask to sign in', () async {
      FinanceReauth.currentUser = () => null;
      expect(await FinanceEntrance.check(), isTrue);
      expect(asked, 0);
    });

    test('signed in less than 12 hours ago: opens; later: asked once, then not for 12 hours', () async {
      final user = _User(signedInAt: now.subtract(const Duration(hours: 1)));
      FinanceReauth.currentUser = () => user;
      expect(await FinanceEntrance.check(), isTrue);
      expect(asked, 0);

      now = now.add(const Duration(hours: 12));
      expect(await FinanceEntrance.check(), isTrue);
      expect(asked, 1, reason: '13 hours after signing in');
      expect(Preferences.getInt(FinanceEntrance.stampKey('u1')), now.millisecondsSinceEpoch, reason: 'kept on this phone');

      now = now.add(const Duration(hours: 11));
      expect(await FinanceEntrance.check(), isTrue);
      expect(asked, 1, reason: "the phone's stamp: not asked again for 12 hours");

      now = now.add(const Duration(hours: 1));
      expect(await FinanceEntrance.check(), isTrue);
      expect(asked, 2);
    });

    test('cancelled: Finance stays closed, nothing kept, asked again next time', () async {
      FinanceReauth.currentUser = () => _User(signedInAt: now.subtract(const Duration(days: 2)));
      answer = false;
      expect(await FinanceEntrance.check(), isFalse);
      expect(Preferences.getInt(FinanceEntrance.stampKey('u1')), 0);
      expect(await FinanceEntrance.check(), isFalse);
      expect(asked, 2);
    });

    test("another account on the same phone has its own check; a clock set back asks again", () async {
      final first = _User(signedInAt: now.subtract(const Duration(days: 2)));
      FinanceReauth.currentUser = () => first;
      expect(await FinanceEntrance.check(), isTrue);
      expect(asked, 1);
      FinanceReauth.currentUser = () => _User(uid: 'u2', signedInAt: now.subtract(const Duration(days: 2)));
      expect(await FinanceEntrance.check(), isTrue);
      expect(asked, 2, reason: "u1's check does not open u2's Finance");

      // An hour back: without the rule, u1's stamp would open Finance.
      FinanceReauth.currentUser = () => first;
      now = now.subtract(const Duration(hours: 1));
      expect(await FinanceEntrance.check(), isTrue);
      expect(asked, 3, reason: "the stamp is ahead of the phone's clock");
    });

    test('a second tap while it asks waits for the same answer', () async {
      FinanceReauth.currentUser = () => _User(signedInAt: now.subtract(const Duration(days: 2)));
      final gate = Completer<bool>();
      FinanceEntrance.confirmIdentity = () {
        asked++;
        return gate.future;
      };
      final a = FinanceEntrance.check();
      final b = FinanceEntrance.check();
      gate.complete(true);
      expect(await a, isTrue);
      expect(await b, isTrue);
      expect(asked, 1);
    });
  });

  group('the screens', () {
    Widget host(Widget home, {Locale locale = const Locale('en', 'US')}) => GetMaterialApp(
          theme: DsTheme.light(),
          translationsKeys: {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
          locale: locale,
          builder: EasyLoading.init(),
          home: home,
        );

    setUp(() {
      EasyLoading.instance.animationDuration = Duration.zero;
      FinanceSecurityScreen.regionDial = () => '+237';
    });

    tearDown(Get.reset);

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// Lets the last toast run out.
    Future<void> toastsGone(WidgetTester tester) => tester.pump(const Duration(seconds: 3));

    void tall(WidgetTester tester) {
      tester.view.physicalSize = const Size(420, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    group('the code sheet', () {
      late int resent;
      late List<String> tried;
      late String? answer;

      setUp(() {
        resent = 0;
        tried = [];
        answer = null;
      });

      Widget form() => Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MfaCodeForm(
                phone: '••• 69',
                verificationId: () => 'vid',
                resend: () async => resent++,
                complete: (credential) async {
                  tried.add(credential.smsCode ?? '');
                  return answer;
                },
              ),
            ),
          );

      DsButton button(WidgetTester tester, String label) => tester.widget<DsButton>(find.widgetWithText(DsButton, label));

      testWidgets('"Enter the code sent to ••• 69"; "Resend the code" after 60 seconds', (tester) async {
        await tester.pumpWidget(host(form()));
        await tester.pump();
        expect(find.text('Enter the code sent to ${_iso('••• 69')}'), findsOneWidget);
        expect(button(tester, 'Resend the code in 60 s').onPressed, isNull);
        await tester.pump(const Duration(seconds: 59));
        expect(button(tester, 'Resend the code in 1 s').onPressed, isNull);
        await tester.pump(const Duration(seconds: 1));
        expect(button(tester, 'Resend the code').onPressed, isNotNull);
        await tester.tap(find.text('Resend the code'));
        await tester.pump();
        expect(resent, 1);
        expect(find.text('A new code was sent.'), findsOneWidget);
        expect(button(tester, 'Resend the code in 60 s').onPressed, isNull, reason: 'a new code, a new minute');
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('a wrong code, too many tries, a code too short', (tester) async {
        await tester.pumpWidget(host(form()));
        await tester.pump();
        await tester.enterText(find.byType(TextField), '12345');
        await tester.tap(find.text('Verify'));
        await tester.pump();
        expect(find.text('Enter the 6-digit code sent by SMS.'), findsOneWidget);
        expect(tried, isEmpty);

        answer = MfaErrors.messageKey('invalid-verification-code');
        await tester.enterText(find.byType(TextField), '123456');
        await tester.tap(find.text('Verify'));
        await tester.pump();
        expect(tried, ['123456']);
        expect(find.text('This code is not right.'), findsOneWidget);

        answer = MfaErrors.messageKey('too-many-requests');
        await tester.tap(find.text('Verify'));
        await tester.pump();
        expect(find.text('Too many tries. Try again later.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('the right code closes the sheet with true', (tester) async {
        bool? result;
        await tester.pumpWidget(host(Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () async => result = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => form())), child: const Text('open')),
          ),
        )));
        await tester.tap(find.text('open'));
        await settle(tester);
        await tester.enterText(find.byType(TextField), '654321');
        await tester.tap(find.text('Verify'));
        await settle(tester);
        expect(tried, ['654321']);
        expect(result, isTrue);
        expect(find.text('open'), findsOneWidget);
      });

      testWidgets('in French', (tester) async {
        await tester.pumpWidget(host(form(), locale: const Locale('fr', 'FR')));
        await tester.pump();
        expect(find.text('Saisissez le code envoyé au ${_iso('••• 69')}'), findsOneWidget);
        expect(find.text('Renvoyer le code dans 60 s'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    });

    group('Finance > Security', () {
      late int linksSent;
      late bool linkSent;

      setUp(() {
        linksSent = 0;
        linkSent = true;
        FinanceSecurityScreen.sendEmailLink = (_) async {
          linksSent++;
          return linkSent;
        };
      });

      testWidgets('on: the masked number, read only; turning it off confirms, then removes it', (tester) async {
        tall(tester);
        final user = _User(factors: [_phone('f1', '+237612345669')]);
        FinanceReauth.currentUser = () => user;
        await tester.pumpWidget(host(const FinanceSecurityScreen()));
        await settle(tester);
        expect(find.text('On: a code is sent to ${_iso('••• 69')} when you sign in'), findsOneWidget);
        expect(find.text('On'), findsOneWidget);
        expect(find.text(_iso('••• 69')), findsOneWidget, reason: 'the row: never the whole number');
        expect(find.textContaining('612345669'), findsNothing);
        expect(find.text('Turn on two-step verification'), findsNothing);
        expect(find.text('Add another phone number'), findsNothing);

        await tester.tap(find.text('Turn off two-step verification'));
        await settle(tester);
        expect(find.text('Turn off two-step verification?'), findsOneWidget);
        expect(find.text('Your Finance account will be less protected.'), findsOneWidget);
        await tester.tap(find.text('Turn off'));
        await settle(tester);
        expect(user.multiFactor.removed, ['f1']);
        expect(find.text('Off'), findsOneWidget);
        expect(find.text('Protect your Finance account: turn on two-step verification.'), findsOneWidget);
        expect(find.text('Turn on two-step verification'), findsOneWidget);
        await toastsGone(tester);
      });

      testWidgets('turning it off can be cancelled', (tester) async {
        tall(tester);
        final user = _User(factors: [_phone('f1', '+237612345669')]);
        FinanceReauth.currentUser = () => user;
        await tester.pumpWidget(host(const FinanceSecurityScreen()));
        await settle(tester);
        await tester.tap(find.text('Turn off two-step verification'));
        await settle(tester);
        await tester.tap(find.text('Keep it'));
        await settle(tester);
        expect(user.multiFactor.removed, isEmpty);
        expect(find.text('On'), findsOneWidget);
      });

      testWidgets('an unconfirmed e-mail: the link is sent, "Confirm your e-mail first", nothing else', (tester) async {
        tall(tester);
        final user = _User(emailVerified: false);
        FinanceReauth.currentUser = () => user;
        await tester.pumpWidget(host(const FinanceSecurityScreen()));
        await settle(tester);
        expect(find.text('Off'), findsOneWidget);
        await tester.tap(find.text('Turn on two-step verification'));
        await settle(tester);
        expect(linksSent, 1);
        expect(find.text('Confirm your e-mail first, then come back.'), findsOneWidget);
        expect(find.text('Add a phone number'), findsNothing, reason: 'it stops there');

        linkSent = false;
        await tester.tap(find.text('Turn on two-step verification'));
        await settle(tester);
        expect(find.text('The e-mail could not be sent now. Try again in a few minutes.'), findsOneWidget);

        // Confirmed in the mail app meanwhile: the number is asked, from the
        // country of the region.
        user.verifiesOnReload = true;
        await tester.tap(find.text('Turn on two-step verification'));
        await settle(tester);
        expect(linksSent, 2);
        expect(find.text('Add a phone number'), findsOneWidget);
        expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '+237 ');
        expect(find.text('The e-mail could not be sent now. Try again in a few minutes.'), findsNothing);
      });

      testWidgets('a phone-number account: no switch, the explanation (in French)', (tester) async {
        tall(tester);
        FinanceReauth.currentUser = () => _User(providers: ['phone'], email: null, emailVerified: false, phoneNumber: '+237612345669');
        await tester.pumpWidget(host(const FinanceSecurityScreen(), locale: const Locale('fr', 'FR')));
        await settle(tester);
        expect(find.text('Validation en deux étapes'), findsOneWidget);
        expect(find.text("Votre connexion utilise déjà un code SMS. Spideli Finance le redemande à l'ouverture de Finance."), findsOneWidget);
        expect(find.text('Activer la validation en deux étapes'), findsNothing);
        expect(find.text('Désactivée'), findsOneWidget);
      });
    });

    group('the Finance Home banner', () {
      testWidgets('shown while it is off; "Turn on" opens Security; gone once it is on', (tester) async {
        tall(tester);
        bool recommended = true;
        FinanceTwoStep.recommended = () async => recommended;
        FinanceReauth.currentUser = () => null;
        await tester.pumpWidget(host(const Scaffold(body: Column(children: [FinanceTwoStepBanner(), Text('Home')]))));
        await settle(tester);
        expect(find.text('Protect your Finance account: turn on two-step verification.'), findsOneWidget);
        await tester.tap(find.text('Turn on'));
        await settle(tester);
        expect(find.byType(FinanceSecurityScreen), findsOneWidget);

        recommended = false;
        Get.back();
        await settle(tester);
        expect(find.text('Home'), findsOneWidget);
        expect(find.text('Protect your Finance account: turn on two-step verification.'), findsNothing);

        recommended = true;
        FinanceTwoStep.changes.value++;
        await settle(tester);
        expect(find.text('Protect your Finance account: turn on two-step verification.'), findsOneWidget, reason: 'turned off in Security');
      });
    });
  });
}
