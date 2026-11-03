import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/controllers/sign_up_controller.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/terms_acceptance.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The Terms and Privacy checkbox on registration (client point 103).
void main() {
  test('the sentence is cut around its links, in each language\'s own order', () {
    expect(TermsAcceptance.parts('I accept the @terms and the @privacy'), ['I accept the ', '@terms', ' and the ', '@privacy']);
    expect(TermsAcceptance.parts('@privacy then @terms.'), ['@privacy', ' then ', '@terms', '.']);
    expect(TermsAcceptance.parts('no links'), ['no links']);
  });

  test('every word has its English and Arabic', () {
    for (final String key in const [TermsAcceptance.sentence, TermsAcceptance.terms, TermsAcceptance.privacy, TermsAcceptance.required]) {
      expect(enUS.containsKey(key), isTrue, reason: key);
      expect(arAR.containsKey(key), isTrue, reason: key);
    }
    expect(TermsAcceptance.parts(arAR[TermsAcceptance.sentence]!).where((p) => p.startsWith('@')).toSet(), {'@terms', '@privacy'});
  });

  test('the acceptance is saved on the user, and only when there is one', () {
    final Timestamp at = Timestamp.fromDate(DateTime(2026, 11, 3));
    expect(UserModel.fromJson({'id': 'u1', 'termsAcceptedAt': at}).toJson()['termsAcceptedAt'], at, reason: 'a later save keeps it');
    expect(UserModel.fromJson({'id': 'u1'}).toJson().containsKey('termsAcceptedAt'), isFalse, reason: 'an older account');
  });

  test('all four apps carry the same box', () {
    String body(String path) => File(path).readAsStringSync().split('\n').where((line) => !line.startsWith('import ')).join('\n');
    final String mine = body('lib/widget/terms_acceptance.dart');
    expect(body('../vendor/lib/widget/terms_acceptance.dart'), mine);
    expect(body('../driver/lib/widget/terms_acceptance.dart'), mine);
    expect(body('../spideli_provider/lib/widgets/terms_acceptance.dart'), mine);
  });

  testWidgets('without the tick nothing is registered, and it says why', (tester) async {
    final SignUpController controller = SignUpController();
    await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold()));
    await controller.signUpWithEmailAndPassword();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(TermsAcceptance.required), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    Get.reset();
  });

  group('the box', () {
    Future<List<String>> pump(WidgetTester tester, {bool accepted = false, ValueChanged<bool>? onChanged}) async {
      final List<String> opened = [];
      await tester.pumpWidget(
        GetMaterialApp(
          theme: DsTheme.light(),
          translationsKeys: const {'en_US': enUS},
          locale: const Locale('en', 'US'),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: TermsAcceptanceBox(accepted: accepted, onChanged: onChanged ?? (_) {}, onOpenTerms: () => opened.add('terms'), onOpenPrivacy: () => opened.add('privacy')),
            ),
          ),
        ),
      );
      return opened;
    }

    testWidgets('it reads as the client asked', (tester) async {
      await pump(tester);
      expect(find.textContaining('I accept the Terms and Conditions and the Privacy Policy', findRichText: true), findsOneWidget);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    });

    testWidgets('a tap on the box or the sentence ticks and unticks it', (tester) async {
      final List<bool> changes = [];
      await pump(tester, onChanged: changes.add);
      await tester.tap(find.byType(Checkbox));
      expect(changes, [true]);
      await pump(tester, accepted: true, onChanged: changes.add);
      await tester.tapAt(tester.getTopLeft(find.byType(RichText).last) + const Offset(10, 6));
      expect(changes, [true, false]);
    });

    testWidgets('the links open the documents and do not tick it', (tester) async {
      final List<bool> changes = [];
      final List<String> opened = await pump(tester, onChanged: changes.add);
      final RichText sentence = tester.widget<RichText>(find.byType(RichText).last);
      void tapLink(String text) {
        (sentence.text as TextSpan).visitChildren((span) {
          if (span is TextSpan && span.text == text) (span.recognizer as dynamic).onTap();
          return true;
        });
      }

      tapLink(TermsAcceptance.terms);
      tapLink(TermsAcceptance.privacy);
      expect(opened, ['terms', 'privacy']);
      expect(changes, isEmpty);
    });
  });
}
