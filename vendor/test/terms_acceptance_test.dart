import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/controller/signup_controller.dart';
import 'package:vendor/lang/app_ar.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/widget/terms_acceptance.dart';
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
    expect(UserModel.fromJson({'id': 'u1', 'termsAcceptedAt': at}).toJson()['termsAcceptedAt'], at, reason: 'a later save keeps it');
    expect(UserModel.fromJson({'id': 'u1'}).toJson().containsKey('termsAcceptedAt'), isFalse, reason: 'an older account');
  });

  testWidgets('without the tick nothing is registered, and it says why', (tester) async {
    final controller = SignupController();
    await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold()));
    await controller.signUpWithEmailAndPassword();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(TermsAcceptance.required), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    Get.reset();
  });

  group('the documents behind the links', () {
    late FakeFirebaseFirestore db;

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.termsAndConditions = '';
      Constant.privacyPolicy = '';
    });

    tearDown(() {
      Constant.termsAndConditions = '';
      Constant.privacyPolicy = '';
    });

    test('read when opened, if the settings did not bring them', () async {
      await db.collection('settings').doc('termsAndConditions').set({'terms_and_condition': '<p>Terms</p>'});
      await db.collection('settings').doc('privacyPolicy').set({'privacy_policy': '<p>Privacy</p>'});
      expect(await FireStoreUtils.legalDocument(privacy: false), '<p>Terms</p>');
      expect(await FireStoreUtils.legalDocument(privacy: true), '<p>Privacy</p>');
    });

    test('what the settings brought needs no read', () async {
      Constant.termsAndConditions = '<p>Loaded</p>';
      expect(await FireStoreUtils.legalDocument(privacy: false), '<p>Loaded</p>');
    });

    test('none written yet: empty, for the screen to say so', () async {
      expect(await FireStoreUtils.legalDocument(privacy: true), '');
    });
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
      FireStoreUtils.fireStore = db;
      Constant.termsAndConditions = '';
      Constant.privacyPolicy = '';
    });

    tearDown(() {
      Constant.termsAndConditions = '';
      Constant.privacyPolicy = '';
    });

    test('the stores\' own texts, else the Customers texts', () async {
      await db.doc('settings/termsAndConditions').set({'terms_and_condition': '<p>Customers</p>', 'terms_and_condition_store': '<p>Own</p>'});
      await db.doc('settings/privacyPolicy').set({'privacy_policy': '<p>Customers privacy</p>', 'privacy_policy_store': '<p><br></p>'});
      expect(await FireStoreUtils.legalDocument(privacy: false), '<p>Own</p>');
      expect(await FireStoreUtils.legalDocument(privacy: true), '<p>Customers privacy</p>');
    });

    test('an empty paragraph the settings brought is read again', () async {
      Constant.termsAndConditions = '<p><br></p>';
      await db.doc('settings/termsAndConditions').set({'terms_and_condition': '<p>Customers</p>'});
      expect(await FireStoreUtils.legalDocument(privacy: false), '<p>Customers</p>');
    });

    test('the acceptance goes with the new profile, with the server\'s time; a later save leaves it', () async {
      final UserModel user = UserModel(id: 'v1', role: 'vendor', firstName: 'A');
      expect(await FireStoreUtils.updateUser(user, isNew: true, acceptedTerms: true), isTrue);
      final Object? at = (await db.doc('users/v1').get()).data()?['termsAcceptedAt'];
      expect(at, isA<Timestamp>());
      expect(user.termsAcceptedAt, isNull, reason: 'the phone\'s time is never sent');
      user.firstName = 'B';
      expect(await FireStoreUtils.updateUser(user), isTrue);
      final Map<String, dynamic> saved = (await db.doc('users/v1').get()).data()!;
      expect((saved['firstName'], saved['termsAcceptedAt']), ('B', at));
    });

    test('nothing without the box: a delivery man or employee the store creates', () async {
      expect(await FireStoreUtils.updateUser(UserModel(id: 'v2', role: 'vendor', firstName: 'C'), isNew: true), isTrue);
      expect((await db.doc('users/v2').get()).data()!.containsKey('termsAcceptedAt'), isFalse);
    });
  });
}
