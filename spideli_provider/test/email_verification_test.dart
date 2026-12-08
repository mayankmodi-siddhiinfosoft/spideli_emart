// Spec F39: an account created by e-mail confirms the address first, while
// the admin asks it (settings/email_verification).
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/lang/app_fr.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/utils/email_verification.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _Words extends Translations {
  @override
  Map<String, Map<String, String>> get keys => {'en': enUS, 'fr': frFR};
}

void main() {
  group('the admin setting', () {
    test('each kind of account has its own tick', () {
      final settings = {'customers': false, 'providers': true};
      expect(EmailVerification.requiredBy(settings, EmailVerification.providers), isTrue);
      expect(EmailVerification.requiredBy(settings, EmailVerification.customers), isFalse);
      expect(EmailVerification.requiredBy(settings, EmailVerification.stores), isFalse);
    });

    test('a missing document or a value that is not true is off', () {
      expect(EmailVerification.requiredBy(null, EmailVerification.providers), isFalse);
      expect(EmailVerification.requiredBy({'providers': 'true'}, EmailVerification.providers), isFalse);
    });
  });

  test('only a marked account that has not confirmed is stopped', () {
    expect(EmailVerification.blocks(marked: true, emailVerified: false), isTrue);
    expect(EmailVerification.blocks(marked: true, emailVerified: true), isFalse);
    expect(EmailVerification.blocks(marked: false, emailVerified: false), isFalse);
  });

  group('the profile mark', () {
    test('read from the profile, absent on older accounts', () {
      expect(User.fromJson({'id': 'a', 'emailVerificationRequired': true}).emailVerificationRequired, isTrue);
      expect(User.fromJson({'id': 'b'}).emailVerificationRequired, isFalse);
    });

    test('written only when true, so an update never adds or removes it', () {
      expect(User.fromJson({'id': 'a', 'emailVerificationRequired': true}).toJson()['emailVerificationRequired'], isTrue);
      expect(User.fromJson({'id': 'b'}).toJson().containsKey('emailVerificationRequired'), isFalse);
    });
  });

  test('every message has an English and a French text', () {
    for (final String key in [
      EmailVerification.title,
      EmailVerification.linkSent,
      EmailVerification.linkNotSent,
      EmailVerification.notConfirmed,
      EmailVerification.resend,
      EmailVerification.resent,
      EmailVerification.resendFailed,
      EmailVerification.goToSignIn,
      EmailVerification.close,
    ]) {
      expect(enUS[key], isNotNull, reason: key);
      expect(frFR[key], isNotNull, reason: key);
      if (key.contains('@email')) expect(frFR[key], contains('@email'), reason: key);
    }
  });

  Future<void> openApp(WidgetTester tester, Widget Function(BuildContext) onOpen) async {
    await tester.pumpWidget(GetMaterialApp(
      translations: _Words(),
      locale: const Locale('fr'),
      home: Builder(builder: (context) => TextButton(onPressed: () => onOpen(context), child: const Text('open'))),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('sign-in: Resend sends the link again and says so', (tester) async {
    int sent = 0;
    bool closed = false;
    await openApp(tester, (_) {
      EmailVerification.showNotConfirmed('ana@spideli.test', () async {
        sent++;
        return true;
      }).then((_) => closed = true);
      return const SizedBox();
    });
    expect(find.textContaining('ana@spideli.test'), findsOneWidget);
    await tester.tap(find.text("Renvoyer l'e-mail"));
    await tester.pumpAndSettle();
    expect(sent, 1);
    expect(find.text('E-mail renvoyé. Vérifiez votre boîte de réception et vos spams.'), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });

  testWidgets('sign-in: a refused resend says to wait', (tester) async {
    await openApp(tester, (_) {
      EmailVerification.showNotConfirmed('ana@spideli.test', () async => false);
      return const SizedBox();
    });
    await tester.tap(find.text("Renvoyer l'e-mail"));
    await tester.pumpAndSettle();
    expect(find.text("L'e-mail n'a pas pu être envoyé pour le moment. Réessayez dans quelques minutes."), findsOneWidget);
  });

  testWidgets('sign-up: the link sent, or how to get it again', (tester) async {
    await openApp(tester, (_) {
      EmailVerification.showLinkSent('ana@spideli.test', sent: true);
      return const SizedBox();
    });
    expect(find.textContaining('Nous avons envoyé un lien à ana@spideli.test'), findsOneWidget);
    await tester.tap(find.text('Aller à la connexion'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('sign-up: the link could not be sent', (tester) async {
    await openApp(tester, (_) {
      EmailVerification.showLinkSent('ana@spideli.test', sent: false);
      return const SizedBox();
    });
    expect(find.textContaining("utilisez Renvoyer l'e-mail"), findsOneWidget);
  });
}
