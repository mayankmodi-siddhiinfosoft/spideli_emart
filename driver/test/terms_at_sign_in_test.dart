import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/app/auth_screen/terms_at_sign_in_screen.dart';
import 'package:driver/app/terms_and_condition/terms_and_condition_screen.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/dash_board_controller.dart';
import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/driver_sign_in.dart';
import 'package:driver/services/terms_at_sign_in.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/legal_text.dart';
import 'package:driver/widget/terms_acceptance.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// F51 question 2: a driver whose account holds no Terms acceptance (created
/// by a company or the admin, or signed up before the app saved it on
/// 3 Nov 2026) accepts once, at sign-in or app start, before the dashboard.
void main() {
  final Future<void> Function(String uid) realWrite = TermsAtSignIn.write;
  final void Function(UserModel user) realOpen = TermsAtSignInScreen.openDashboard;
  final Future<void> Function() realLogOut = TermsAtSignInScreen.logOut;

  tearDown(() {
    TermsAtSignIn.write = realWrite;
    TermsAtSignInScreen.openDashboard = realOpen;
    TermsAtSignInScreen.logOut = realLogOut;
  });

  group('who is asked', () {
    test('a profile with no acceptance on record', () {
      expect(TermsAtSignIn.needed({'id': 'd1', 'role': 'driver'}), isTrue);
      expect(TermsAtSignIn.needed({'id': 'd1', 'termsAcceptedAt': null}), isTrue);
      expect(TermsAtSignIn.needed({'id': 'd1'}, pendingWrites: true), isTrue, reason: 'another field waiting to be sent');
    });

    test('never one that has it, whatever wrote it', () {
      expect(TermsAtSignIn.needed({'termsAcceptedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 20))}), isFalse);
      expect(TermsAtSignIn.needed({'termsAcceptedAt': '2026-11-20T10:00:00Z'}), isFalse);
      expect(TermsAtSignIn.needed({'termsAcceptedAt': null}, pendingWrites: true), isFalse, reason: "the server's time, written and not sent yet");
    });

    test('the sign-in decides on the profile as stored, before the dashboard', () {
      final String source = File('lib/services/driver_sign_in.dart').readAsStringSync();
      expect(source, contains('openAfterSignIn(userModel, askTerms: TermsAtSignIn.needed(data, pendingWrites: snapshot.metadata.hasPendingWrites));'));
      final String open = source.substring(source.indexOf('static Future<AccountResult> open('), source.indexOf('static void openAfterSignIn('));
      expect(open, isNot(contains('openDashboard(userModel)')), reason: 'every sign-in goes through the check');
    });
  });

  group('saving the acceptance', () {
    late FakeFirebaseFirestore db;

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
    });

    test("the server's time, alone in its write; the profile is otherwise untouched", () async {
      await db.doc('users/d1').set({'id': 'd1', 'role': 'driver', 'firstName': 'Ama', 'active': true, 'ownerId': 'c1'});
      expect(await TermsAtSignIn.save('d1'), isTrue);
      final Map<String, dynamic> stored = (await db.doc('users/d1').get()).data()!;
      expect(stored[LegalText.acceptedAtField], isA<Timestamp>());
      expect(stored..remove(LegalText.acceptedAtField), {'id': 'd1', 'role': 'driver', 'firstName': 'Ama', 'active': true, 'ownerId': 'c1'});
    });

    test('a later save of the profile leaves it as it is', () {
      final UserModel asked = UserModel.fromJson({'id': 'd1', 'role': 'driver'});
      expect(FireStoreUtils.userSaveData(asked).containsKey(LegalText.acceptedAtField), isFalse);
      final Timestamp at = Timestamp.fromDate(DateTime.utc(2026, 12, 7, 9));
      expect(FireStoreUtils.userSaveData(UserModel.fromJson({'id': 'd2', 'termsAcceptedAt': at}))[LegalText.acceptedAtField], at);
    });

    test('a profile that is gone: not saved', () async {
      expect(await TermsAtSignIn.save('gone'), isFalse);
      expect((await db.doc('users/gone').get()).exists, isFalse);
    });

    test('no connection: the write stays queued and the dashboard opens', () async {
      TermsAtSignIn.write = (_) => Completer<void>().future;
      expect(await TermsAtSignIn.save('d1', wait: const Duration(milliseconds: 50)), isTrue);
    });

    test('refused by the security rules: the driver is not kept from working', () async {
      TermsAtSignIn.write = (_) async => throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
      expect(await TermsAtSignIn.save('d1'), isTrue);
    });

    test('any other failure: not saved, to try again', () async {
      TermsAtSignIn.write = (_) async => throw StateError('boom');
      expect(await TermsAtSignIn.save('d1'), isFalse);
      TermsAtSignIn.write = (_) async => throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
      expect(await TermsAtSignIn.save('d1'), isFalse);
    });
  });

  group('the screen', () {
    late List<String> written;
    late List<String> opened;
    late int loggedOut;
    final UserModel driver = UserModel.fromJson({'id': 'd1', 'role': 'driver', 'firstName': 'Ama', 'active': true});

    setUp(() {
      EasyLoading.instance.animationDuration = Duration.zero;
      written = [];
      opened = [];
      loggedOut = 0;
      TermsAtSignIn.write = (String uid) async => written.add(uid);
      TermsAtSignInScreen.openDashboard = (UserModel user) => opened.add(user.id!);
      TermsAtSignInScreen.logOut = () async => loggedOut++;
    });

    tearDown(() {
      Constant.termsAndConditions = '';
      Constant.privacyPolicy = '';
      Get.reset();
    });

    Future<void> show(WidgetTester tester, {Locale locale = const Locale('en', 'US')}) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GetMaterialApp(
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS, 'fr_FR': trFR, 'ar_AR': lnAr},
        locale: locale,
        builder: EasyLoading.init(),
        home: const Scaffold(),
      ));
      DriverSignIn.openAfterSignIn(driver, askTerms: true);
      await tester.pumpAndSettle();
    }

    Finder text(String s) => find.text(s, findRichText: true);

    testWidgets('shown in place of the dashboard: why, the two documents, the box, Continue and Log out', (tester) async {
      await show(tester);
      expect(find.byType(TermsAtSignInScreen), findsOneWidget);
      expect(text(TermsAtSignInScreen.heading), findsOneWidget);
      expect(text(TermsAtSignInScreen.explanation), findsOneWidget);
      expect(text('Terms and Conditions'), findsNWidgets(2), reason: 'the title and its row');
      expect(text('Privacy Policy'), findsOneWidget);
      expect(find.byType(TermsAcceptanceBox), findsOneWidget);
      expect(text('Continue'), findsOneWidget);
      expect(text('Log out'), findsOneWidget);
    });

    testWidgets('Continue without ticking the box: refused, as at sign-up', (tester) async {
      await show(tester);
      await tester.tap(text('Continue'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(text(TermsAcceptance.required), findsOneWidget);
      expect(written, isEmpty);
      expect(opened, isEmpty);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('ticked: the acceptance is saved, then the dashboard opens', (tester) async {
      await show(tester);
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.tap(text('Continue'));
      await tester.pump();
      expect(written, ['d1']);
      expect(opened, ['d1']);
    });

    testWidgets('not saved: says so and stays, to try again', (tester) async {
      TermsAtSignIn.write = (_) async => throw StateError('boom');
      await show(tester);
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.tap(text('Continue'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(text('Something went wrong. Please try again.'), findsOneWidget);
      expect(opened, isEmpty);
      expect(find.byType(TermsAtSignInScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Log out leaves without accepting', (tester) async {
      await show(tester);
      await tester.tap(text('Log out'));
      await tester.pump();
      expect(loggedOut, 1);
      expect(written, isEmpty);
    });

    testWidgets("its rows open the drivers' own Terms and Privacy Policy", (tester) async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await db.doc('settings/${LegalText.termsDoc}').set({
        LegalText.field(LegalText.customers, privacy: false): '<p>Customer terms</p>',
        LegalText.field(LegalText.drivers, privacy: false): '<p>Driver terms test</p>',
      });
      await db.doc('settings/${LegalText.privacyDoc}').set({LegalText.field(LegalText.customers, privacy: true): '<p>Customer privacy</p>'});
      await show(tester);
      await tester.tap(find.widgetWithText(DsListTile, 'Terms and Conditions'));
      await tester.pumpAndSettle();
      expect(find.byType(TermsAndConditionScreen), findsOneWidget);
      expect(find.textContaining('Driver terms test', findRichText: true), findsOneWidget);
      Get.back();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(DsListTile, 'Privacy Policy'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Customer privacy', findRichText: true), findsOneWidget, reason: 'no drivers text: the Customers one');
    });

    testWidgets('in French', (tester) async {
      await show(tester, locale: const Locale('fr', 'FR'));
      expect(text('Avant de continuer'), findsOneWidget);
      expect(text('Veuillez lire et accepter les Conditions générales et la Politique de confidentialité pour continuer à utiliser l’application.'), findsOneWidget);
      expect(text('Poursuivre'), findsOneWidget);
      expect(text('Se déconnecter'), findsOneWidget);
    });

    testWidgets('in Arabic', (tester) async {
      await show(tester, locale: const Locale('ar', 'AR'));
      expect(text('قبل المتابعة'), findsOneWidget);
      expect(text('يرجى قراءة الشروط والأحكام وسياسة الخصوصية والموافقة عليها لمواصلة استخدام التطبيق.'), findsOneWidget);
    });
  });

  test('its texts in English, French and Arabic; Log out is the dashboards\' own', () {
    for (final String key in const [TermsAtSignInScreen.heading, TermsAtSignInScreen.explanation]) {
      expect((enUS.containsKey(key), trFR.containsKey(key), lnAr.containsKey(key)), (true, true, true), reason: key);
    }
    expect(TermsAtSignInScreen.logOut, DriverSessions.signOutToLogin);
    expect(TermsAtSignInScreen.openDashboard, DriverSignIn.openDashboard);
  });
}
