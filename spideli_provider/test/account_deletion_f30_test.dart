import 'dart:convert';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/provider_service_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/provider_region.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/profile/profile_screen.dart';
import 'package:spideliprovider/utils/account_reauth.dart';
import 'package:spideliprovider/utils/account_removal.dart';

/// Spec F30 in the Provider app.
void main() {
  group('signing in again', () {
    test('the way the account signs in', () {
      ReauthMethod of(List<String> providers, {String? email, String? phone, String? signedInWith}) => AccountReauth.methodOf(providers, email: email, phone: phone, signedInWith: signedInWith);
      expect(of(['password'], email: 'a@b.c'), ReauthMethod.password);
      expect(of(['google.com', 'password'], email: 'a@b.c'), ReauthMethod.password);
      expect(of(['password']), ReauthMethod.none);
      expect(of(['phone'], phone: '+237600000000'), ReauthMethod.phone);
      expect(of(['phone']), ReauthMethod.none);
      expect(of(['google.com'], email: 'a@b.c'), ReauthMethod.google);
      expect(of(['apple.com'], email: 'a@b.c'), ReauthMethod.apple);
      expect(of([]), ReauthMethod.none);
      // The way it signed in this time comes first.
      expect(of(['password', 'google.com'], email: 'a@b.c', signedInWith: 'google.com'), ReauthMethod.google);
      expect(of(['password', 'phone'], email: 'a@b.c', phone: '+237600000000', signedInWith: 'phone'), ReauthMethod.phone);
      expect(of(['password', 'apple.com'], email: 'a@b.c', signedInWith: 'apple.com'), ReauthMethod.apple);
      // Not one of its providers, or not usable: the usual order.
      expect(of(['password'], email: 'a@b.c', signedInWith: 'custom'), ReauthMethod.password);
      expect(of(['phone', 'google.com'], signedInWith: 'phone'), ReauthMethod.google);
    });

    test('its messages', () {
      expect(AccountReauth.messageOf('wrong-password'), 'Incorrect password.');
      expect(AccountReauth.messageOf('invalid-verification-code'), 'Invalid code.');
      expect(AccountReauth.messageOf('user-mismatch'), 'Use the account you are signed in with.');
      expect(AccountReauth.messageOf('network-request-failed'), contains('No internet connection'));
      expect(AccountReauth.messageOf('anything'), AccountReauth.failed);
    });

    Future<void> open(WidgetTester tester) async {
      addTearDown(Get.reset);
      await tester.pumpWidget(GetMaterialApp(theme: DsTheme.light(), home: const Scaffold(body: Text('home'))));
    }

    testWidgets('the password is asked in place, and cancelling is false', (tester) async {
      await open(tester);
      String? typed = 'none';
      AccountReauth.ask(text: 'Enter it', label: 'Password', secret: true, error: 'Incorrect password.').then((v) => typed = v);
      await tester.pumpAndSettle();
      expect(find.text('Incorrect password.'), findsOneWidget);
      // Nothing typed: it stays.
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(typed, 'none');
      await tester.enterText(find.byType(EditableText), ' secret ');
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(typed, 'secret');

      AccountReauth.ask(text: 'Enter it', label: 'Password').then((v) => typed = v);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(typed, isNull);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('a code the phone reads itself closes what is asked, and nothing else', (tester) async {
      await open(tester);
      String? typed = 'none';
      AccountReauth.ask(text: 'Enter it', label: 'Code', number: true, close: Future<void>.delayed(const Duration(seconds: 2))).then((v) => typed = v);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(typed, isNull);
      expect(find.text('home'), findsOneWidget);
    });
  });

  group('the panel login', () {
    Future<List<http.Request>> sent(String url, {String uid = 'p1', int status = 200, bool fails = false}) async {
      final List<http.Request> requests = [];
      providerUrl = url;
      await http.runWithClient(
        () => ProfileScreen.removePanelLogin(uid),
        () => MockClient((request) async {
          requests.add(request);
          if (fails) throw http.ClientException('down');
          return http.Response('{}', status);
        }),
      );
      return requests;
    }

    test('only the uuid, with no token', () async {
      final http.Request r = (await sent('https://provider.example.com/')).single;
      expect('${r.url}', 'https://provider.example.com/api/delete-user');
      expect(jsonDecode(r.body), {'uuid': 'p1'});
      expect(r.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
    });

    test('a failure is ignored, and nothing is sent without an address', () async {
      expect(await sent('https://provider.example.com', status: 500), hasLength(1));
      expect(await sent('https://provider.example.com', fails: true), hasLength(1));
      expect(await sent(''), isEmpty);
      expect(await sent('null'), isEmpty);
      expect(await sent('https://provider.example.com', uid: ''), isEmpty);
    });
  });

  test('the panel refuses a provider who still has workers: said with its reasons', () {
    final AccountRemovalResult r = AccountRemovalResult.of(409, jsonEncode({'status': 'error', 'code': 'blocked', 'message': 'Not yet', 'blockers': [{'code': 'has_workers', 'text': 'Delete your workers first'}]}), check: true);
    expect(r.answer, RemovalAnswer.blocked);
    expect(AccountRemovalFlow.wordsOf(r).reasons, ['Delete your workers first']);
  });

  test('a service whose owner left is not published again, and the field is not written back', () {
    final ProviderServiceModel gone = ProviderServiceModel.fromJson({'id': 's1', 'publish': true, 'ownerDeleted': true});
    expect(gone.ownerDeleted, isTrue);
    expect(gone.publish, isFalse);
    expect(gone.toJson().containsKey('ownerDeleted'), isFalse);
    for (final Object? value in [null, false, 'yes', 1]) {
      final ProviderServiceModel s = ProviderServiceModel.fromJson({'id': 's1', 'publish': true, 'ownerDeleted': value});
      expect(s.ownerDeleted, isFalse, reason: '$value');
      expect(s.publish, isTrue, reason: '$value');
    }
  });

  test('a booking keeps the name of a worker whose account was deleted', () {
    Map<String, dynamic> entry(String id, String name) => {'workerId': id, 'workerName': name, 'assignedBy': 'p1'};
    OnProviderOrderModel order(List<Map<String, dynamic>> log) => OnProviderOrderModel.fromJson({'id': 'b1', 'workerId': 'w1', 'assignmentLog': log});
    expect(order([entry('w2', 'Other'), entry('w1', 'Wale Ade')]).savedWorkerName, 'Wale Ade');
    expect(order([entry('w2', 'Other'), entry('w1', ' ')]).savedWorkerName, '');
    expect(order([]).savedWorkerName, '');
  });

  group('a deleted profile is never created again', () {
    late FakeFirebaseFirestore db;

    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.firestore = db;
    });

    tearDown(() => MyAppState.currentUser = null);

    Future<bool> exists(String path) async => (await db.doc(path).get()).exists;

    test('the provider: saved fields, region', () async {
      expect(await FireStoreUtils.updateCurrentUser(User(id: 'p1', firstName: 'Ada')), isNull);
      await FireStoreUtils.writeUserFields('p1', {'companyName': 'Ada & Co'});
      await expectLater(ProviderRegion.change('p1', 'cm'), throwsA(anything));
      expect(await exists('users/p1'), isFalse);

      await db.doc('users/p1').set({'id': 'p1', 'wallet_amount': 500});
      expect(await FireStoreUtils.updateCurrentUser(User(id: 'p1', firstName: 'Ada')), isNotNull);
      await FireStoreUtils.writeUserFields('p1', {'companyName': 'Ada & Co'});
      final Map<String, dynamic> saved = (await db.doc('users/p1').get()).data()!;
      expect(saved['firstName'], 'Ada');
      expect(saved['companyName'], 'Ada & Co');
      expect(saved['wallet_amount'], 500);
    });

    test('sign-up still creates it', () async {
      await FireStoreUtils.writeUserFields('p2', {'regionId': 'cm'}, create: true);
      expect(await FireStoreUtils.updateCurrentUser(User(id: 'p2', firstName: 'Ada'), create: true), isNotNull);
      expect((await db.doc('users/p2').get()).data()?['firstName'], 'Ada');
    });

    test('a worker deleted while the list was open', () async {
      MyAppState.currentUser = User(id: 'p1');
      await expectLater(FireStoreUtils.firebaseUpdateWorker(User(id: 'w1', providerId: 'p1', firstName: 'Wale')), throwsA(isA<WorkerGoneException>()));
      expect(await exists('providers_workers/w1'), isFalse);
    });

    test('the list holds the workers by their document id', () async {
      MyAppState.currentUser = User(id: 'p1');
      await db.doc('providers_workers/w1').set({'providerId': 'p1', 'firstName': 'Wale'});
      await db.doc('providers_workers/w2').set({'id': 'other', 'providerId': 'p1'});
      expect((await FireStoreUtils.getAllWorkers()).map((w) => w.id), unorderedEquals(['w1', 'w2']));
    });

    test('gone only as the server says', () async {
      expect(await FireStoreUtils.goneOnServer('users', 'p1'), isTrue);
      await db.doc('users/p1').set({'id': 'p1'});
      expect(await FireStoreUtils.goneOnServer('users', 'p1'), isFalse);
      expect(await FireStoreUtils.goneOnServer('users', ''), isNull);
    });
  });
}
