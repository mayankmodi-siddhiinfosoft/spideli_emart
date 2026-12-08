import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:spideliprovider/controller/signup_controller.dart';
import 'package:spideliprovider/controller/terms_condition_controller.dart';
import 'package:spideliprovider/lang/app_ar.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/privacyPolicy/privacy_policy.dart';
import 'package:spideliprovider/widgets/terms_acceptance.dart';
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
      expect(lnAr.containsKey(key), isTrue, reason: key);
    }
    expect(TermsAcceptance.parts(lnAr[TermsAcceptance.sentence]!).where((p) => p.startsWith('@')).toSet(), {'@terms', '@privacy'});
  });

  test('the acceptance is saved on the user, and only when there is one', () {
    final Timestamp at = Timestamp.fromDate(DateTime(2026, 11, 3));
    expect(User.fromJson({'id': 'u1', 'termsAcceptedAt': at}).toJson()['termsAcceptedAt'], at, reason: 'a later save keeps it');
    expect(User.fromJson({'id': 'u1'}).toJson().containsKey('termsAcceptedAt'), isFalse, reason: 'an older account');
  });

  testWidgets('without the tick nothing is registered, and it says why', (tester) async {
    final controller = SignUpController();
    await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold()));
    await controller.signUpWithEmailAndPassword(tester.element(find.byType(Scaffold)));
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

  group('spec F51', () {
    late FakeFirebaseFirestore db;

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.firestore = db;
    });

    tearDown(Get.reset);

    test('the pages read the providers\' own texts, else the Customers texts', () async {
      await db.doc('settings/termsAndConditions').set({'terms_and_condition': '<p>Customers</p>', 'terms_and_condition_provider': '<p>Providers</p>'});
      await db.doc('settings/privacyPolicy').set({'privacy_policy': '<p>Customers privacy</p>', 'privacy_policy_provider': '<p><br></p>'});
      final TermsConditionController legal = TermsConditionController()..onInit();
      expect((legal.termsLoaded.value, legal.privacyLoaded.value), (false, false));
      await pumpEventQueue();
      expect(legal.termsAndCondition.value, '<p>Providers</p>');
      expect(legal.privacyPolicy.value, '<p>Customers privacy</p>');
      expect((legal.termsLoaded.value, legal.privacyLoaded.value), (true, true));
    });

    testWidgets('a page with nothing to show says so instead of loading for ever', (tester) async {
      await db.doc('settings/privacyPolicy').set({'privacy_policy': '<p><br></p>'});
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), home: const PrivacyPolicy()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Not available right now.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    });

    test('the acceptance goes with the new profile, with the server\'s time; a later save leaves it', () async {
      final User user = User(id: 'p1', firstName: 'Ada');
      expect(await FireStoreUtils.updateCurrentUser(user, create: true, acceptedTerms: true), isNotNull);
      final Object? at = (await db.doc('users/p1').get()).data()?['termsAcceptedAt'];
      expect(at, isA<Timestamp>());
      expect(user.termsAcceptedAt, isNull, reason: 'the phone\'s time is never sent');
      user.firstName = 'Ada B';
      expect(await FireStoreUtils.updateCurrentUser(user), isNotNull);
      final Map<String, dynamic> saved = (await db.doc('users/p1').get()).data()!;
      expect((saved['firstName'], saved['termsAcceptedAt']), ('Ada B', at));
    });

    test('an e-mail sign-up: in the profile\'s own write; nothing without the box', () async {
      expect(await FireStoreUtils.firebaseCreateNewUser(User(id: 'p2', firstName: 'Ada'), acceptedTerms: true), isNull);
      expect((await db.doc('users/p2').get()).data()?['termsAcceptedAt'], isA<Timestamp>());
      expect(await FireStoreUtils.firebaseCreateNewUser(User(id: 'p3', firstName: 'Ada')), isNull);
      expect(await FireStoreUtils.updateCurrentUser(User(id: 'p4', firstName: 'Ada'), create: true), isNotNull);
      for (final String id in const ['p3', 'p4']) {
        expect((await db.doc('users/$id').get()).data()!.containsKey('termsAcceptedAt'), isFalse, reason: id);
      }
    });
  });
}
