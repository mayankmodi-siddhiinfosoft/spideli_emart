import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuthException;
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/profile_controller.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/account_reauth.dart';
import 'package:vendor/utils/account_removal.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/panel_login.dart';
import 'package:vendor/utils/store_author.dart';

/// Spec F30: deleting an account, in the store app.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('who may delete what', () {
    test('"Delete account" is the owner\'s only', () {
      expect(ProfileController.canDeleteAccount(UserModel(id: 'o', role: 'vendor')), isTrue);
      expect(ProfileController.canDeleteAccount(UserModel(id: 'e', role: 'employee')), isFalse);
      expect(ProfileController.canDeleteAccount(UserModel(id: 'd', role: 'driver')), isFalse);
      expect(ProfileController.canDeleteAccount(UserModel(id: 'x')), isFalse);
      expect(ProfileController.canDeleteAccount(null), isFalse);
    });

    test('employees and delivery men are deleted by the owner of that store', () {
      final UserModel owner = UserModel(id: 'o1', role: 'vendor');
      expect(StoreAuthor.owns(storeAuthor: 'o1', signedIn: owner), isTrue);
      expect(StoreAuthor.owns(storeAuthor: 'o2', signedIn: owner), isFalse, reason: 'another owner\'s store');
      expect(StoreAuthor.owns(storeAuthor: null, signedIn: owner), isFalse, reason: 'a store that could not be read');
      expect(StoreAuthor.owns(storeAuthor: '', signedIn: UserModel(role: 'vendor')), isFalse);
      expect(StoreAuthor.owns(storeAuthor: 'e1', signedIn: UserModel(id: 'e1', role: 'employee')), isFalse);
      expect(StoreAuthor.owns(storeAuthor: 'o1', signedIn: null), isFalse);
    });
  });

  group('the panel login', () {
    tearDown(() {
      PanelLogin.client = http.Client.new;
      Constant.storeUrl = '';
    });

    test('is removed by the panel, without a token', () async {
      final List<http.Request> sent = [];
      PanelLogin.client = () => MockClient((request) async {
        sent.add(request);
        return http.Response('{"status":"okay"}', 200);
      });
      Constant.storeUrl = 'https://store.example/';
      await PanelLogin.remove('u1');
      expect(sent.single.url.toString(), 'https://store.example/api/delete-user');
      expect(jsonDecode(sent.single.body), {'uuid': 'u1'});
      expect(sent.single.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
    });

    test('a failure is ignored, and nothing is sent without an address or an account', () async {
      int sent = 0;
      PanelLogin.client = () => MockClient((request) async {
        sent++;
        throw http.ClientException('down');
      });
      await PanelLogin.remove('u1');
      expect(sent, 0);
      Constant.storeUrl = 'https://store.example';
      await PanelLogin.remove(' ');
      expect(sent, 0);
      await PanelLogin.remove('u1');
      expect(sent, 1);
    });
  });

  group('signing in again', () {
    test('by what the account has', () {
      expect(AccountReauth.methodFor(['password', 'google.com'], email: 'a@b.c'), 'password');
      expect(AccountReauth.methodFor(['phone'], phone: '+237600000000'), 'phone');
      expect(AccountReauth.methodFor(['phone']), isNull);
      expect(AccountReauth.methodFor(['google.com']), 'google.com');
      expect(AccountReauth.methodFor(['apple.com']), 'apple.com');
      expect(AccountReauth.methodFor(const []), isNull);
      // The one they signed in with comes first.
      expect(AccountReauth.methodFor(['password', 'google.com'], email: 'a@b.c', signedInWith: 'google.com'), 'google.com');
      expect(AccountReauth.methodFor(['password', 'phone'], email: 'a@b.c', phone: '+237600000000', signedInWith: 'phone'), 'phone');
      expect(AccountReauth.methodFor(['password', 'apple.com'], email: 'a@b.c', signedInWith: 'apple.com'), 'apple.com');
      // Not one this account has, or not one this app signs in with.
      expect(AccountReauth.methodFor(['password'], email: 'a@b.c', signedInWith: 'google.com'), 'password');
      expect(AccountReauth.methodFor(['password'], email: 'a@b.c', signedInWith: 'custom'), 'password');
    });

    testWidgets('the password is trimmed like at login', (tester) async {
      final List<String> tried = [];
      await tester.pumpWidget(GetMaterialApp(
        theme: DsTheme.light(),
        builder: (context, child) => DsBrandTheme(child: EasyLoading.init()(context, child)),
        home: const Scaffold(body: Center(child: Text('home'))),
      ));
      final Future<bool?> result = Get.bottomSheet<bool>(
        ReauthSheet(text: 't', label: 'Password', empty: 'e', obscure: true, submit: (v) async => tried.add(v)),
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '  secret ');
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(await result, isTrue);
      expect(tried, ['secret']);
    });

    test('says what went wrong', () {
      String of(String code, {bool password = false}) => AccountReauth.messageOf(FirebaseAuthException(code: code), password: password);
      expect(of('invalid-credential', password: true), 'Incorrect password.');
      expect(of('invalid-credential'), 'Could not confirm your identity. Please try again.');
      expect(of('invalid-verification-code'), 'Invalid Code');
      expect(of('user-mismatch'), 'Use the account you are signed in with.');
      expect(of('network-request-failed'), AccountRemovalFlow.offlineText);
      expect(AccountReauth.messageOf(StateError('x')), 'Could not confirm your identity. Please try again.');
    });

    Future<Future<bool?> Function()> open(WidgetTester tester, Widget sheet) async {
      await tester.pumpWidget(GetMaterialApp(
        theme: DsTheme.light(),
        builder: (context, child) => DsBrandTheme(child: EasyLoading.init()(context, child)),
        home: const Scaffold(body: Center(child: Text('home'))),
      ));
      final Future<bool?> result = Get.bottomSheet<bool>(sheet, isScrollControlled: true, backgroundColor: Colors.transparent);
      await tester.pumpAndSettle();
      return () => result;
    }

    testWidgets('a wrong password stays on the sheet, the right one closes it', (tester) async {
      final List<String> tried = [];
      final result = await open(
        tester,
        ReauthSheet(
          text: 'text',
          label: 'Password',
          empty: 'nothing typed',
          obscure: true,
          submit: (value) async {
            tried.add(value);
            if (value != 'right') throw FirebaseAuthException(code: 'invalid-credential');
          },
        ),
      );
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(find.text('nothing typed'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'wrong');
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(find.text('Incorrect password.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'right');
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(await result(), isTrue);
      expect(tried, ['wrong', 'right']);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('closing the sheet is a no', (tester) async {
      final result = await open(tester, ReauthSheet(text: 'text', label: 'Password', empty: 'e', submit: (_) async {}));
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(await result(), isNull);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('a code Android read itself closes it, once', (tester) async {
      int confirmed = 0;
      final result = await open(
        tester,
        ReauthSheet(text: 'text', label: 'Code', empty: 'e', code: true, submit: (_) async {}, retrieved: Future.delayed(const Duration(seconds: 1), () => () async => confirmed++)),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(await result(), isTrue);
      expect(confirmed, 1);
      expect(find.text('home'), findsOneWidget);
    });
  });

  group('staff are deleted by their document id', () {
    test('the list carries the document id, whatever the id field says', () async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      Constant.userModel = UserModel(id: 'owner', role: 'vendor', vendorID: 's1');
      final Timestamp at = Timestamp.now();
      await db.doc('users/emp1').set({'role': 'employee', 'vendorID': 's1', 'createdAt': at, 'firstName': 'No id'});
      await db.doc('users/emp2').set({'id': 'stale', 'role': 'employee', 'vendorID': 's1', 'createdAt': at});
      await db.doc('users/drv1').set({'id': '', 'role': 'driver', 'vendorID': 's1', 'createdAt': at});
      expect((await FireStoreUtils.getAllEmployee())!.map((u) => u.id).toSet(), {'emp1', 'emp2'});
      expect((await FireStoreUtils.getAllDrivers())!.map((u) => u.id), ['drv1']);
      Constant.userModel = null;
    });
  });

  group('what is kept and what is gone', () {
    test('ownerDeleted is read tolerantly and never written back', () {
      expect(VendorModel.fromJson({'ownerDeleted': true}).ownerDeleted, isTrue);
      for (final Object? other in [null, false, 0, 'x']) {
        expect(VendorModel.fromJson({'ownerDeleted': other}).ownerDeleted, isFalse);
      }
      expect(VendorModel.fromJson(const {}).ownerDeleted, isFalse);
      expect(VendorModel.fromJson({'ownerDeleted': true}).toJson().containsKey('ownerDeleted'), isFalse);
    });

    test('saving a store does not open one closed meanwhile', () async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await db.doc('vendors/s').set({'id': 's', 'title': 'Old', 'reststatus': false, 'ownerDeleted': true});
      await FireStoreUtils.updateVendor(VendorModel(id: 's', title: 'New', reststatus: true));
      final Map<String, dynamic> stored = (await db.doc('vendors/s').get()).data()!;
      expect(stored['title'], 'New');
      // (The fake replaces the document where Firestore merges the fields.)
      expect(stored['reststatus'], isNot(true));
    });

    test('a deleted account is never re-created by a later write', () async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      await FireStoreUtils.updateUser(UserModel(id: 'gone', role: 'vendor'));
      expect(await FireStoreUtils.setUserActive('gone', true), isFalse);
      expect(await FireStoreUtils.addDriverOrder('gone', 'order'), isFalse);
      expect(await FireStoreUtils.releaseDriverOrder('gone', 'order'), isFalse);
      expect((await db.doc('users/gone').get()).exists, isFalse);
      Constant.userModel = null;
    });

    test('a person who is gone: the saved name, else "Deleted account" (only when known to be deleted)', () async {
      expect(UserModel.nameOf(UserModel(firstName: 'Ada', lastName: 'L'), saved: 'x'), 'Ada L');
      expect(UserModel.nameOf(null, saved: 'Ada'), 'Ada');
      expect(UserModel.nameOf(null, saved: 'Ada', deleted: true), 'Ada');
      expect(UserModel.nameOf(UserModel(), saved: ' ', deleted: true), 'Deleted account');
      expect(UserModel.nameOf(null, deleted: true), 'Deleted account');
      // F33: no name and not known to be deleted (a phone-only customer, a
      // read that failed): a neutral word, never "Deleted account".
      expect(UserModel.nameOf(UserModel(), saved: ' '), 'Customer');
      expect(UserModel.nameOf(null), 'Customer');
      FireStoreUtils.fireStore = FakeFirebaseFirestore();
      expect(await FireStoreUtils.getUserById(''), isNull);
      expect(await FireStoreUtils.getUserById('gone'), isNull);
    });

    test('nothing in the app deletes a profile, a sign-in or calls deleteUser', () {
      for (final File file in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final String code = file.readAsStringSync();
        expect(code.contains('cloudfunctions.net/deleteUser'), isFalse, reason: file.path);
        expect(RegExp(r'CollectionName\.(users|vendors)\)\.doc\([^)]*\)\.delete\(').hasMatch(code), isFalse, reason: file.path);
      }
    });
  });
}
