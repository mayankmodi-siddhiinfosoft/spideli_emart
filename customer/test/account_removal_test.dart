import 'dart:async';
import 'dart:convert';

import 'package:customer/utils/account_removal.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Spec F30: the website deletes the account; what each answer means, and the
/// steps of a deletion.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<http.Request> sent;
  late FutureOr<http.Response> Function(http.Request) answer;

  http.Response json(int status, Map<String, Object?> body) => http.Response.bytes(utf8.encode(jsonEncode(body)), status);
  Map<String, dynamic> bodyOf(http.Request r) => jsonDecode(r.body) as Map<String, dynamic>;

  setUp(() async {
    final db = FakeFirebaseFirestore();
    await db.doc('settings/Version').set({'websiteUrl': 'https://site.test/'});
    sent = [];
    answer = (_) => json(200, {'status': 'okay', 'allowed': true, 'reauth': false});
    AccountRemoval.db = () => db;
    AccountRemoval.idToken = () async => 'TOKEN';
    AccountRemoval.currentUid = () => 'me';
    AccountRemoval.end();
    AccountRemoval.client = () => MockClient((r) async {
          sent.add(r);
          return await answer(r);
        });
    NetworkMonitor.probe = () async => true;
  });

  group('the answers', () {
    AccountRemovalResult of(int status, Object body, {bool check = false}) => AccountRemovalResult.of(status, body is String ? body : jsonEncode(body), check: check);

    test('each status and code', () {
      expect(of(200, {'status': 'okay', 'message': 'Deleted'}).answer, RemovalAnswer.deleted);
      final allowed = of(200, {'status': 'okay', 'allowed': true, 'reauth': true}, check: true);
      expect((allowed.answer, allowed.reauth), (RemovalAnswer.allowed, true));
      expect(of(401, {'status': 'error', 'code': 'sign_in'}).answer, RemovalAnswer.signIn);
      expect(of(401, {'status': 'error', 'code': 'reauth_required'}).answer, RemovalAnswer.reauthRequired);
      for (final code in ['employee_self', 'store_driver_self', 'company_driver_self', 'worker_self', 'not_allowed']) {
        final r = of(403, {'status': 'error', 'code': code, 'message': 'No'});
        expect((r.answer, r.message), (RemovalAnswer.refused, 'No'));
      }
      final blocked = of(409, {
        'status': 'error',
        'code': 'blocked',
        'message': 'Not yet',
        'blockers': [
          {'code': 'wallet', 'text': 'Your wallet holds 500 XAF.'},
          {'code': 'new_one', 'text': 'Something new.'},
          {'code': 'empty', 'text': ' '},
          'odd',
        ]
      });
      expect(blocked.answer, RemovalAnswer.blocked);
      expect(blocked.reasons, ['Your wallet holds 500 XAF.', 'Something new.']);
      for (final status in [500, 503, 404, 302, 429]) {
        expect(of(status, {'status': 'error', 'code': 'try_again'}).answer, RemovalAnswer.tryAgain, reason: '$status');
      }
      // A proxy's page while the website may go on deleting: not known.
      for (final status in [502, 504, 524, 408]) {
        expect(of(status, '<html>timeout</html>').answer, RemovalAnswer.unknown, reason: '$status');
        expect(of(status, '<html>timeout</html>', check: true).answer, RemovalAnswer.tryAgain, reason: '$status');
      }
    });

    test('a page instead of the answer is never a deletion', () {
      expect(of(200, '<html>portal</html>').answer, RemovalAnswer.unknown);
      expect(of(200, '<html>portal</html>', check: true).answer, RemovalAnswer.tryAgain);
      expect(of(200, {'status': 'okay'}, check: true).answer, RemovalAnswer.tryAgain);
    });
  });

  group('asking', () {
    test('who, what, the token and the language', () async {
      Get.locale = const Locale('fr');
      await AccountRemoval.ask(uuid: 'w1', check: true);
      expect(sent.single.url.toString(), 'https://site.test/api/delete-user');
      expect(sent.single.headers['Authorization'], 'Bearer TOKEN');
      expect(bodyOf(sent.single), {'uuid': 'w1', 'check': true, 'lang': 'fr'});
      Get.locale = const Locale('de');
      await AccountRemoval.ask(check: false);
      expect(bodyOf(sent.last), {'lang': 'en'});
    });

    test('offline: nothing is sent', () async {
      NetworkMonitor.probe = () async => false;
      expect((await AccountRemoval.ask(check: false)).answer, RemovalAnswer.offline);
      expect(sent, isEmpty);
    });

    test('a lost answer: not known for a deletion, nothing for a check', () async {
      answer = (_) => throw http.ClientException('lost');
      expect((await AccountRemoval.ask(check: false)).answer, RemovalAnswer.unknown);
      expect((await AccountRemoval.ask(check: true)).answer, RemovalAnswer.offline);
    });

    test('no session: sign in', () async {
      AccountRemoval.idToken = () async => null;
      expect((await AccountRemoval.ask(check: false)).answer, RemovalAnswer.signIn);
      expect(sent, isEmpty);
    });

    test('half deleted before: the last token asks the server to finish, for that account only', () async {
      AccountRemoval.begin();
      await AccountRemoval.ask(check: true);
      AccountRemoval.idToken = () async => throw FirebaseAuthException(code: 'user-not-found');
      answer = (_) => json(200, {'status': 'okay'});
      expect((await AccountRemoval.ask(check: false)).answer, RemovalAnswer.deleted);
      expect(sent.last.headers['Authorization'], 'Bearer TOKEN');
      // Another account signed in on the phone: never the old token.
      AccountRemoval.currentUid = () => 'other';
      AccountRemoval.begin();
      expect((await AccountRemoval.ask(check: false)).answer, RemovalAnswer.signIn);
      AccountRemoval.end();
    });

    test('whether the sign-in is gone', () async {
      expect(await AccountRemoval.signInGone(refresh: () async => 'x'), isFalse);
      expect(await AccountRemoval.signInGone(refresh: () async => throw FirebaseAuthException(code: 'user-not-found')), isTrue);
      expect(await AccountRemoval.signInGone(refresh: () async => throw FirebaseAuthException(code: 'network-request-failed')), isNull);
      // Disabled or revoked is not deleted.
      for (final code in ['user-disabled', 'user-token-expired', 'invalid-user-token']) {
        expect(await AccountRemoval.signInGone(refresh: () async => throw FirebaseAuthException(code: code)), isNull, reason: code);
      }
      expect(await AccountRemoval.signInGone(refresh: () async => throw FirebaseAuthException(code: 'unknown', message: 'An internal error: [ USER_NOT_FOUND ]')), isTrue);
      // Signed out by the SDK during the deletion.
      AccountRemoval.begin();
      AccountRemoval.currentUid = () => '';
      expect(await AccountRemoval.signInGone(refresh: () async => 'x'), isTrue);
      AccountRemoval.end();
    });
  });

  group('the steps', () {
    late int reauths, dones, kepts;
    bool identity = true;
    setUp(() {
      reauths = dones = kepts = 0;
      identity = true;
    });

    Future<void> start(WidgetTester tester) async {
      await tester.pumpWidget(GetMaterialApp(locale: const Locale('en'), builder: EasyLoading.init(), home: const Scaffold()));
    }

    Future<void> own() => AccountRemovalFlow.own(
          reauth: () async {
            reauths++;
            return identity;
          },
          done: () async => dones++,
          kept: () async => kepts++,
        );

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

    testWidgets('allowed, confirmed, deleted: done once', (tester) async {
      await start(tester);
      unawaited(own());
      await settle(tester);
      expect(find.text('Delete'), findsOneWidget);
      expect(dones, 0);
      answer = (_) => json(200, {'status': 'okay', 'message': 'Gone'});
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect((reauths, dones), (0, 1));
      expect([for (final r in sent) bodyOf(r)['check']], [true, null]);
      await finish(tester);
    });

    testWidgets('not confirmed: nothing is deleted', (tester) async {
      await start(tester);
      unawaited(own());
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(sent, hasLength(1));
      expect(dones, 0);
      await finish(tester);
    });

    testWidgets('signed in too long ago: the identity first, and not confirmed stops', (tester) async {
      answer = (_) => json(200, {'status': 'okay', 'allowed': true, 'reauth': true});
      identity = false;
      await start(tester);
      unawaited(own());
      await settle(tester);
      expect(reauths, 1);
      expect(find.text('Delete'), findsNothing);
      identity = true;
      unawaited(own());
      await settle(tester);
      expect(find.text('Delete'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await finish(tester);
    });

    testWidgets('something unfinished: every reason, and no deletion', (tester) async {
      answer = (_) => json(409, {
            'status': 'error',
            'code': 'blocked',
            'message': 'Your account cannot be deleted yet.',
            'blockers': [
              {'code': 'tontine', 'text': 'You are in an active tontine.'},
              {'code': 'orders', 'text': '2 orders are in progress.'}
            ]
          });
      await start(tester);
      unawaited(own());
      await settle(tester);
      expect(find.text('Your account cannot be deleted yet.'), findsOneWidget);
      expect(find.text('You are in an active tontine.'), findsOneWidget);
      expect(find.text('2 orders are in progress.'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect((sent.length, dones), (1, 0));
      await finish(tester);
    });

    testWidgets('the answer is lost and the sign-in cannot tell: not known, the account is kept on the phone', (tester) async {
      await start(tester);
      unawaited(own());
      await settle(tester);
      answer = (_) => throw http.ClientException('lost');
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.text(AccountRemovalFlow.unknownText), findsOneWidget);
      expect((dones, kepts), (0, 1));
      await tester.tap(find.text('OK'));
      await finish(tester);
    });

    testWidgets('a check after a lost answer finds the account gone', (tester) async {
      answer = (_) => json(401, {'status': 'error', 'code': 'sign_in'});
      AccountRemoval.idToken = () async => throw FirebaseAuthException(code: 'user-not-found');
      await start(tester);
      unawaited(own());
      await settle(tester);
      await settle(tester);
      await settle(tester);
      expect(dones, 1);
      await finish(tester);
    });

    testWidgets('an owner never deletes an empty id or their own account', (tester) async {
      await start(tester);
      for (final id in ['', ' ', 'me']) {
        unawaited(AccountRemovalFlow.staff(uuid: id, title: 'Delete', question: 'Sure?', done: () async => dones++));
        await settle(tester);
        await tester.tap(find.text('OK'));
        await settle(tester);
      }
      expect(sent, isEmpty);
      expect(dones, 0);
      await finish(tester);
    });

    testWidgets("an owner's staff: no sign-in again; a refusal says why", (tester) async {
      await start(tester);
      unawaited(AccountRemovalFlow.staff(uuid: 'e1', title: 'Delete', question: 'Sure?', done: () async => dones++));
      await settle(tester);
      expect(bodyOf(sent.single)['uuid'], 'e1');
      answer = (_) => json(403, {'status': 'error', 'code': 'not_allowed', 'message': 'Not yours.'});
      await tester.tap(find.text('Delete').last);
      await settle(tester);
      expect(find.text('Not yours.'), findsOneWidget);
      expect(dones, 0);
      await tester.tap(find.text('OK'));
      await finish(tester);
    });
  });
}
