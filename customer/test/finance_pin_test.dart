// F86 (24 Dec 2026): the Spideli Finance PIN — its rules, where it is kept,
// the entrance and the pay sheet's use of it, and the PIN page.

import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/screen_ui/finance/finance_pin_screens.dart';
import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_pin_rules.dart';
import 'package:customer/utils/preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _User extends Fake implements User {
  _User([this.uid = 'u1']);

  @override
  final String uid;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    FinanceReauth.currentUser = () => _User();
    FinancePin.openPage = (mode, {why}) async => fail('no PIN page expected');
    FinancePin.clock = DateTime.now;
  });

  group('rules', () {
    test('four digits; 1111, 1234 and 9876 are too easy', () {
      expect(FinancePinRules.wellFormed('2580'), isTrue);
      for (final bad in ['', '123', '12345', '12a4', '١٢٣٤']) {
        expect(FinancePinRules.wellFormed(bad), isFalse, reason: bad);
      }
      for (final easy in ['1111', '0000', '1234', '6789', '4321', '9876']) {
        expect(FinancePinRules.tooEasy(easy), isTrue, reason: easy);
      }
      for (final ok in ['1357', '2580', '1243', '9078']) {
        expect(FinancePinRules.tooEasy(ok), isFalse, reason: ok);
      }
    });

    test('kept salted and hashed: never the PIN itself, only for its account', () {
      final String a = FinancePinRules.record('u1', '1357');
      final String b = FinancePinRules.record('u1', '1357');
      expect(a, isNot(contains('1357')));
      expect(a, startsWith('v1:'));
      expect(a, isNot(b), reason: 'a new salt each time');
      expect(FinancePinRules.matches(a, 'u1', '1357'), isTrue);
      expect(FinancePinRules.matches(b, 'u1', '1357'), isTrue);
      expect(FinancePinRules.matches(a, 'u1', '1358'), isFalse);
      expect(FinancePinRules.matches(a, 'u2', '1357'), isFalse, reason: 'another account');
      expect(FinancePinRules.matches(null, 'u1', '1357'), isFalse);
      expect(FinancePinRules.matches('garbage', 'u1', '1357'), isFalse);
    });
  });

  group('kept on the phone', () {
    test('five wrong PINs block it; a new PIN unblocks it', () async {
      await FinancePinStore.save('u1', '1357');
      expect(FinancePinStore.isSet('u1'), isTrue);
      expect(FinancePinStore.isSet('u2'), isFalse);
      for (int left = 4; left >= 1; left--) {
        final check = await FinancePinStore.check('u1', '0000');
        expect(check.ok, isFalse);
        expect(check.triesLeft, left);
      }
      final last = await FinancePinStore.check('u1', '0000');
      expect(last.blocked, isTrue);
      expect((await FinancePinStore.check('u1', '1357')).ok, isFalse, reason: 'blocked: even the right PIN');
      await FinancePinStore.save('u1', '2468');
      expect(FinancePinStore.fails('u1'), 0);
      expect((await FinancePinStore.check('u1', '2468')).ok, isTrue);
    });

    test('a right PIN clears the wrong ones counted before', () async {
      await FinancePinStore.save('u1', '1357');
      await FinancePinStore.check('u1', '0000');
      await FinancePinStore.check('u1', '0000');
      expect((await FinancePinStore.check('u1', '1357')).ok, isTrue);
      expect(FinancePinStore.fails('u1'), 0);
    });

    test('signing out keeps the PIN, nothing else', () async {
      await FinancePinStore.save('u1', '1357');
      await Preferences.setString('someOtherSetting', 'x');
      await Preferences.clearSharPreference();
      expect(Preferences.getString('someOtherSetting'), '');
      expect(FinancePinStore.isSet('u1'), isTrue);
      expect((await FinancePinStore.check('u1', '1357')).ok, isTrue);
    });

    test('removed', () async {
      await FinancePinStore.save('u1', '1357');
      await FinancePinStore.remove('u1');
      expect(FinancePinStore.isSet('u1'), isFalse);
    });
  });

  group('opening Finance', () {
    late int identityAsked;
    late int pinAsked;
    late bool pinAnswer;

    setUp(() {
      identityAsked = 0;
      pinAsked = 0;
      pinAnswer = true;
      FinanceEntrance.confirmIdentity = () async {
        identityAsked++;
        return true;
      };
      FinanceEntrance.askPin = () async {
        pinAsked++;
        return pinAnswer;
      };
      FinanceEntrance.pinSet = FinancePinStore.isSet;
    });

    test('with a PIN: the PIN every time, never the SMS check', () async {
      await FinancePinStore.save('u1', '1357');
      expect(await FinanceEntrance.check(), isTrue);
      expect(await FinanceEntrance.check(), isTrue);
      expect(pinAsked, 2);
      expect(identityAsked, 0);
      pinAnswer = false;
      expect(await FinanceEntrance.check(), isFalse, reason: 'cancelled: Finance stays closed');
    });

    test('nobody signed in: nothing asked', () async {
      FinanceReauth.currentUser = () => null;
      expect(await FinanceEntrance.check(), isTrue);
      expect(pinAsked, 0);
    });
  });

  group('paying', () {
    test('no PIN: nothing asked', () async {
      expect(await FinancePin.forPayment(), isTrue);
    });

    test('a PIN: asked, unless the customer signed in again for this payment', () async {
      await FinancePinStore.save('u1', '1357');
      final List<String?> asked = [];
      FinancePin.openPage = (mode, {why}) async {
        asked.add(why);
        return true;
      };
      expect(await FinancePin.forPayment(), isTrue);
      expect(asked, [FinancePin.payWhy]);

      FinancePin.markSignedInAgain();
      expect(await FinancePin.forPayment(), isTrue);
      expect(asked.length, 1, reason: 'just signed in again: not asked');
      expect(await FinancePin.forPayment(), isTrue);
      expect(asked.length, 2, reason: 'the sign-in counted for one payment only');

      DateTime now = DateTime(2026, 12, 24, 10);
      FinancePin.clock = () => now;
      FinancePin.markSignedInAgain();
      now = now.add(const Duration(minutes: 3));
      await FinancePin.forPayment();
      expect(asked.length, 3, reason: 'too long ago');

      FinancePin.openPage = (mode, {why}) async => null;
      expect(await FinancePin.forPayment(), isFalse, reason: 'closed without the PIN: nothing is paid');
    });
  });

  group('the PIN page', () {
    Widget host(Widget home, {Locale locale = const Locale('en', 'US')}) => GetMaterialApp(
          theme: DsTheme.light(),
          translationsKeys: {'en_US': enUS, 'fr_FR': frFR, 'ar_AR': arAR},
          locale: locale,
          builder: EasyLoading.init(),
          home: home,
        );

    setUp(() => EasyLoading.instance.animationDuration = Duration.zero);
    tearDown(Get.reset);

    void tall(WidgetTester tester) {
      tester.view.physicalSize = const Size(420, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<void> type(WidgetTester tester, String digits) async {
      for (final d in digits.split('')) {
        await tester.tap(find.byKey(Key('pin_key_$d')));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 50));
    }

    /// Opens the page over a first screen; [answers] gets what it answered.
    Future<List<bool?>> open(WidgetTester tester, FinancePinMode mode, {Locale locale = const Locale('en', 'US')}) async {
      final List<bool?> answers = [];
      await tester.pumpWidget(host(const SizedBox.expand(), locale: locale));
      Get.to<bool>(() => FinancePinScreen(mode: mode, why: FinancePin.openWhy))!.then(answers.add);
      await tester.pumpAndSettle();
      return answers;
    }

    testWidgets('choosing: too easy, two different PINs, then saved', (tester) async {
      tall(tester);
      final answers = await open(tester, FinancePinMode.create);
      expect(find.text('Choose your Finance PIN'), findsOneWidget);
      await type(tester, '1234');
      expect(find.text('This PIN is too easy to guess. Choose another one.'), findsOneWidget);
      await type(tester, '1357');
      expect(find.text('Confirm your Finance PIN'), findsOneWidget);
      await type(tester, '1358');
      expect(find.text('The two PINs are different. Choose your PIN again.'), findsOneWidget);
      expect(find.text('Choose your Finance PIN'), findsOneWidget);
      await type(tester, '1357');
      await type(tester, '1357');
      await tester.pumpAndSettle();
      expect(answers, [true]);
      expect(FinancePinRules.matches(FinancePinStore.record('u1'), 'u1', '1357'), isTrue);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('entering: wrong PINs say how many tries are left, then it is blocked', (tester) async {
      tall(tester);
      await FinancePinStore.save('u1', '1357');
      final answers = await open(tester, FinancePinMode.enter);
      expect(find.text('Enter your Finance PIN to open Spideli Finance.'), findsOneWidget);
      expect(find.text('Forgot PIN?'), findsOneWidget);
      await type(tester, '0000');
      expect(find.text('Wrong PIN. 4 tries left.'), findsOneWidget);
      await type(tester, '0000');
      await type(tester, '0000');
      expect(find.text('Wrong PIN. 2 tries left.'), findsOneWidget);
      await type(tester, '0000');
      expect(find.text('Wrong PIN. 1 try left.'), findsOneWidget);
      await type(tester, '0000');
      expect(find.text('Too many wrong PINs. Tap “Forgot PIN?” to choose a new one.'), findsOneWidget);
      await type(tester, '1357');
      expect(answers, isEmpty, reason: 'blocked: the keypad does nothing');
      expect(find.byKey(const Key('pin_dot_0')), findsOneWidget);
    });

    testWidgets('entering the right PIN answers true', (tester) async {
      tall(tester);
      await FinancePinStore.save('u1', '1357');
      final answers = await open(tester, FinancePinMode.enter);
      await type(tester, '1357');
      await tester.pumpAndSettle();
      expect(answers, [true]);
    });

    testWidgets('in French', (tester) async {
      tall(tester);
      await FinancePinStore.save('u1', '1357');
      await open(tester, FinancePinMode.enter, locale: const Locale('fr', 'FR'));
      expect(find.text('Saisissez votre code PIN Finance pour ouvrir Spideli Finance.'), findsOneWidget);
      expect(find.text('Code PIN oublié ?'), findsOneWidget);
      await type(tester, '0000');
      expect(find.text('Code PIN erroné. Il vous reste 4 essais.'), findsOneWidget);
    });

    testWidgets('in Arabic: two tries left has its own word', (tester) async {
      tall(tester);
      await FinancePinStore.save('u1', '1357');
      await FinancePinStore.check('u1', '0000');
      await FinancePinStore.check('u1', '0000');
      await open(tester, FinancePinMode.enter, locale: const Locale('ar', 'AR'));
      expect(find.text('نسيت رمز PIN؟'), findsOneWidget);
      await type(tester, '0000');
      expect(find.text('رمز PIN خاطئ. بقيت محاولتان.'), findsOneWidget);
    });
  });
}
