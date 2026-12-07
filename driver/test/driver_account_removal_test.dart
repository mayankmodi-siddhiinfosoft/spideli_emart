import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/owner_home_controller.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/utils/account_reauth.dart';
import 'package:driver/utils/account_removal.dart';
import 'package:driver/utils/login_validation.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuthException;
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _OwnerHome extends OwnerHomeController {
  int refreshed = 0;

  @override
  Future<void> getDriverList() async => refreshed++;
}

/// Spec F30 in the driver app: who may delete their own account, the company
/// deleting its drivers through the website, and signing in again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('who may delete their own account', () {
    bool may(Map<String, dynamic> data) => UserModel.fromJson({'id': 'u1', 'role': 'driver', ...data}).canDeleteOwnAccount;

    test('an independent driver and a company owner', () {
      expect(may({}), isTrue);
      expect(may({'ownerId': '', 'vendorID': '', 'isOwner': false}), isTrue);
      expect(may({'isOwner': true}), isTrue);
      expect(may({'isOwner': true, 'ownerId': 'u1'}), isTrue);
    });

    test("not a company's driver, nor a store's delivery man", () {
      expect(may({'ownerId': 'company'}), isFalse);
      expect(may({'ownerId': 'company', 'isOwner': false}), isFalse);
      expect(may({'vendorID': 'store'}), isFalse);
    });

    test('not before the account is loaded', () => expect(UserModel().canDeleteOwnAccount, isFalse));

    test('all five dashboards go by it, and the app deletes no account itself', () {
      for (final String path in [
        'lib/app/dash_board_screen/dash_board_screen.dart',
        'lib/app/cab_screen/cab_dashboard_screen.dart',
        'lib/app/parcel_screen/parcel_dashboard_screen.dart',
        'lib/app/rental_service/rental_dashboard_screen.dart',
        'lib/app/owner_screen/owner_dashboard_screen.dart',
      ]) {
        final String source = File(path).readAsStringSync();
        expect(source, contains('if (controller.userModel.value.canDeleteOwnAccount)'), reason: path);
        expect(source, contains('onTap: DeleteAccountFlow.start'), reason: path);
      }
      for (final File file in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        expect(file.readAsStringSync(), isNot(contains('cloudfunctions.net/deleteUser')), reason: file.path);
      }
    });
  });

  group('signing in again: the method', () {
    ReauthMethod of(List<String> providers, {String? email = 'a@b.co', String? phone = '+237600000000', String? signedInWith}) =>
        AccountReauth.methodOf(providers, email: email, phone: phone, signedInWith: signedInWith);

    test("the account's only one", () {
      expect(of(['password']), ReauthMethod.password);
      expect(of(['phone']), ReauthMethod.phone);
      expect(of(['google.com']), ReauthMethod.google);
      expect(of(['apple.com']), ReauthMethod.apple);
    });

    test('of several: the one signed in with, else password, phone, Google, Apple', () {
      expect(of(['google.com', 'password'], signedInWith: 'google.com'), ReauthMethod.google);
      expect(of(['google.com', 'password']), ReauthMethod.password);
      expect(of(['apple.com', 'phone'], signedInWith: 'custom'), ReauthMethod.phone);
      expect(of(['google.com', 'password'], signedInWith: 'phone'), ReauthMethod.password);
    });

    test('never one that cannot be asked', () {
      expect(of(['password', 'google.com'], email: ''), ReauthMethod.google);
      expect(of(['phone'], phone: null), ReauthMethod.none);
      expect(of(['oidc.linkedin']), ReauthMethod.none);
      expect(of([]), ReauthMethod.none);
    });

    test('what is said when it fails; nothing when the person closed it', () {
      FirebaseAuthException auth(String code) => FirebaseAuthException(code: code);
      expect(AccountReauth.messageOf(const GoogleSignInException(code: GoogleSignInExceptionCode.canceled), ReauthMethod.google), isNull);
      expect(AccountReauth.messageOf(auth('wrong-password'), ReauthMethod.password), LoginValidation.invalidCredentials);
      expect(AccountReauth.messageOf(auth('invalid-credential'), ReauthMethod.google), LoginValidation.genericError);
      expect(AccountReauth.messageOf(auth('invalid-verification-code'), ReauthMethod.phone), 'Invalid Code');
      expect(AccountReauth.messageOf(auth('user-mismatch'), ReauthMethod.google), 'Use the account you are signed in with.');
      expect(AccountReauth.messageOf(auth('network-request-failed'), ReauthMethod.apple), LoginValidation.noConnection);
      expect(AccountReauth.messageOf(StateError('x'), ReauthMethod.none), LoginValidation.genericError);
    });
  });

  Future<void> start(WidgetTester tester) =>
      tester.pumpWidget(GetMaterialApp(locale: const Locale('en'), builder: EasyLoading.init(), home: const Scaffold()));

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> finish(WidgetTester tester) async {
    await settle(tester);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  }

  group('signing in again: the password sheet', () {
    testWidgets('a wrong password stays, the right one closes with true', (tester) async {
      await start(tester);
      final List<String> tried = [];
      Object? result = 'open';
      unawaited(
        Get.bottomSheet<bool>(
          ReauthPasswordSheet(
            email: 'a@b.co',
            submit: (password) async {
              tried.add(password);
              if (password != 'right') throw FirebaseAuthException(code: 'wrong-password');
            },
          ),
          isScrollControlled: true,
        ).then((value) => result = value),
      );
      await settle(tester);
      await tester.tap(find.text('Confirm'));
      await settle(tester);
      expect(tried, isEmpty);
      await tester.enterText(find.byType(TextFormField), 'wrong');
      await tester.tap(find.text('Confirm'));
      await settle(tester);
      expect(find.text(LoginValidation.invalidCredentials), findsOneWidget);
      expect(result, 'open');
      await tester.enterText(find.byType(TextFormField), ' right ');
      await tester.tap(find.text('Confirm'));
      await settle(tester);
      expect(tried, ['wrong', 'right']);
      expect(result, isTrue);
      await finish(tester);
    });
  });

  group("a company's driver", () {
    late List<http.Request> sent;
    late http.Response Function(http.Request) answer;
    http.Response json(int status, Map<String, Object?> body) => http.Response.bytes(utf8.encode(jsonEncode(body)), status);
    Map<String, dynamic> bodyOf(http.Request r) => jsonDecode(r.body) as Map<String, dynamic>;

    setUp(() async {
      final db = FakeFirebaseFirestore();
      await db.doc('settings/Version').set({'websiteUrl': 'https://site.test'});
      sent = [];
      answer = (_) => json(200, {'status': 'okay', 'allowed': true, 'reauth': false});
      AccountRemoval.db = () => db;
      AccountRemoval.idToken = () async => 'TOKEN';
      AccountRemoval.client = () => MockClient((r) async {
            sent.add(r);
            return answer(r);
          });
      NetworkMonitor.probe = () async => true;
      Constant.userModel = UserModel(id: 'company', role: 'driver', isOwner: true);
    });

    tearDown(() => Constant.userModel = null);

    final UserModel driver = UserModel(id: 'd1', firstName: 'Awa', lastName: 'Ndi', role: 'driver', ownerId: 'company');

    testWidgets('is deleted by the website, once confirmed by name; the list is read again', (tester) async {
      await start(tester);
      final _OwnerHome home = _OwnerHome();
      unawaited(home.deleteDriver(driver));
      await settle(tester);
      expect(find.textContaining('Awa Ndi'), findsOneWidget);
      answer = (_) => json(200, {'status': 'okay', 'message': 'Gone'});
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect([for (final r in sent) r.url.toString()], List.filled(2, 'https://site.test/api/delete-user'));
      expect([for (final r in sent) bodyOf(r)['uuid']], ['d1', 'd1']);
      expect([for (final r in sent) bodyOf(r)['check']], [true, null]);
      expect(home.refreshed, 1);
      await finish(tester);
    });

    testWidgets('with something unfinished is kept', (tester) async {
      answer = (_) => json(409, {
            'status': 'error',
            'code': 'blocked',
            'message': 'Not yet.',
            'blockers': [
              {'code': 'orders', 'text': '1 order is in progress.'}
            ]
          });
      await start(tester);
      final _OwnerHome home = _OwnerHome();
      unawaited(home.deleteDriver(driver));
      await settle(tester);
      expect(find.text('1 order is in progress.'), findsOneWidget);
      await tester.tap(find.text('OK'));
      expect((sent.length, home.refreshed), (1, 0));
      await finish(tester);
    });

    testWidgets("without an id, or the company's own: nothing is sent", (tester) async {
      await start(tester);
      await _OwnerHome().deleteDriver(UserModel(firstName: 'Awa'));
      await _OwnerHome().deleteDriver(UserModel(id: 'company'));
      expect(sent, isEmpty);
      await finish(tester);
    });
  });
}
