import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/fin_people.dart';
import 'package:customer/screen_ui/finance/finance_chat_screens.dart';
import 'package:customer/service/finance_account_marks.dart';
import 'package:customer/service/finance_chat_service.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// [real], counting the reads (one `collection()` call per read), or failing
/// every read while [offline] (no connection: never "deleted").
class _CountingDb extends Fake implements FirebaseFirestore {
  _CountingDb(this.real);

  final FakeFirebaseFirestore real;
  final List<String> reads = [];
  bool offline = false;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) {
    reads.add(offline ? '$path (offline)' : path);
    return offline ? _OfflineCollection() : real.collection(path);
  }
}

FirebaseException _unavailable() => FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');

// ignore: subtype_of_sealed_class
class _OfflineCollection extends Fake implements CollectionReference<Map<String, dynamic>> {
  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _OfflineDoc();

  @override
  Query<Map<String, dynamic>> where(Object field, {Object? isEqualTo, Object? isNotEqualTo, Object? isLessThan, Object? isLessThanOrEqualTo, Object? isGreaterThan,
          Object? isGreaterThanOrEqualTo, Object? arrayContains, Iterable<Object?>? arrayContainsAny, Iterable<Object?>? whereIn, Iterable<Object?>? whereNotIn, bool? isNull}) =>
      throw _unavailable();
}

// ignore: subtype_of_sealed_class
class _OfflineDoc extends Fake implements DocumentReference<Map<String, dynamic>> {
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) => Future.error(_unavailable());
}

/// Spideli F33 on the Finance screens: grey (not verified), black (deleted
/// account) and nothing while loading or offline, the line above a tontine
/// with deleted members, the name a record keeps, the actions hidden for a
/// deleted person, and the check made again before money or an invitation.
void main() {
  final Finder green = find.byKey(const ValueKey('verified-badge'));
  final Finder grey = find.byKey(const ValueKey('unverified-badge'));
  final Finder black = find.byKey(const ValueKey('deleted-badge'));

  late FakeFirebaseFirestore real;
  late _CountingDb db;

  setUp(() async {
    real = FakeFirebaseFirestore();
    db = _CountingDb(real);
    AccountStatus.db = () => db;
    AccountStatus.signedIn = () => true;
    AccountStatus.reset();
    FinanceMarks.reset();
    FinancePeople.debugDb = db;
    FinancePeople.reset();
    FinanceService.debugUid = 'me';
    await real.collection('users').doc('awa').set({'firstName': 'Awa', 'lastName': 'Ndiaye', 'kycStatus': 'approved'});
    await real.collection('users').doc('binta').set({'firstName': 'Binta', 'lastName': 'Diallo'});
    await real.collection('users').doc('marked').set({'firstName': 'Cheikh', 'kycLevel': 'full', 'isDeleted': true});
    // 'gone': no profile any more (hard-deleted).
  });

  tearDown(() {
    AccountStatus.reset();
    AccountStatus.db = () => FirebaseFirestore.instance;
    FinanceMarks.reset();
    FinancePeople.reset();
    FinancePeople.debugDb = null;
    FinanceService.debugUid = null;
    FinanceChatService.debugDb = null;
  });

  group('FinanceMarks', () {
    test('a tontine: every member read in one query, then from memory', () async {
      final marks = await FinanceMarks.batch(['awa', 'binta', 'marked', 'gone', 'demo_1', '']);
      expect(marks, {'awa': AccountMark.verified, 'binta': AccountMark.unverified, 'marked': AccountMark.deleted, 'gone': AccountMark.deleted});
      expect(db.reads, ['users'], reason: 'one whereIn query of 4 ids; demo and empty ids are never read');
      // The rows share the answers: no read, and the same Future each build.
      expect(identical(FinanceMarks.of('awa'), FinanceMarks.of('awa')), isTrue);
      expect(await FinanceMarks.of('gone'), AccountMark.deleted);
      expect(FinanceMarks.known('binta'), AccountMark.unverified);
      expect(await FinanceMarks.of('demo_1'), AccountMark.none);
      expect(db.reads, ['users']);
      expect(FinanceMarks.deletedAmong(marks, ['awa', 'marked', 'gone', 'gone']), 2);
    });

    test('offline: no badge at all, never black, asked again later', () async {
      db.offline = true;
      final marks = await FinanceMarks.batch(['awa', 'gone']);
      expect(marks.values.toSet(), {AccountMark.none});
      expect(await FinanceMarks.of('gone'), AccountMark.none);
      expect(FinanceMarks.known('gone'), isNull);
      expect(await FinanceMarks.isDeletedNow('gone'), isFalse, reason: 'not known: the action goes on, the server decides');
      expect(FinanceMarks.deletedAmong(marks, ['awa', 'gone']), 0);
      // Back online (and the 30 s pause after a failure over): read again.
      db.offline = false;
      AccountStatus.reset();
      expect(await FinanceMarks.of('gone'), AccountMark.deleted);
    });

    test('before money or an invitation: the profile is read again, now', () async {
      expect(await FinanceMarks.of('binta'), AccountMark.unverified);
      // Deleted after the screen was opened.
      await real.collection('users').doc('binta').delete();
      expect(await FinanceMarks.of('binta'), AccountMark.unverified, reason: 'the screen keeps its answer');
      expect(await FinanceMarks.isDeletedNow('binta'), isTrue);
      expect(await FinanceMarks.of('binta'), AccountMark.deleted, reason: 'the rows learn it too');
      expect(await FinanceMarks.isDeletedNow('awa'), isFalse);
      expect(await FinanceMarks.isDeletedNow('marked'), isTrue);
      expect(await FinanceMarks.isDeletedNow(''), isFalse);
      await expectLater(FinanceMarks.requireThere('gone', {'email': 'x@example.com'}),
          throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', 'account_deleted').having((e) => e.details['email'], 'email', 'x@example.com')));
      await FinanceMarks.requireThere('awa');
    });

    test('the refusal is said in words, in every language', () {
      expect(FinanceErrors.messageKey('account_deleted'), 'This account was deleted');
      expect(enUS['This account was deleted'], 'This account was deleted');
      expect(frFR['This account was deleted'], isNotEmpty);
      expect(arAR['This account was deleted'], isNotEmpty);
      expect(frFR['Deleted account'], isNotEmpty);
    });
  });

  group('names and the tontine line', () {
    test('the name a record keeps; none kept: "Deleted account" only when deleted', () {
      expect(financeNameOf('Awa Ndiaye', AccountMark.deleted, '-'), 'Awa Ndiaye');
      expect(financeNameOf('  ', AccountMark.deleted, '-'), 'Deleted account');
      expect(financeNameOf(null, AccountMark.none, 'Member'), 'Member');
      expect(financeNameOf(null, AccountMark.unverified, 'Member'), 'Member');
    });

    test('"1 member\'s account was deleted" / "N members\' accounts were deleted"', () {
      expect(financeDeletedMembersText(0), isNull);
      expect(financeDeletedMembersText(1), "1 member's account was deleted");
      expect(financeDeletedMembersText(3), "3 members' accounts were deleted");
    });
  });

  group('widgets', () {
    Future<void> pump(WidgetTester tester, Widget child, {bool settle = true}) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GetMaterialApp(
        debugShowCheckedModeBanner: false,
        theme: DsTheme.light(),
        translationsKeys: const {'en_US': enUS, 'fr_FR': frFR},
        locale: const Locale('en', 'US'),
        fallbackLocale: const Locale('en', 'US'),
        home: child is Scaffold || child is FinScaffold || child is FinanceChatScreen ? child : Scaffold(body: child),
      ));
      if (settle) await tester.pumpAndSettle();
    }

    Widget member(String uid) => FinBody(children: [
          FinSection(divided: true, children: [
            FinancePersonName(
              uid: uid,
              builder: (context, name, mark) => FinListTile(
                icon: Icons.person_outline_rounded,
                title: financeNameOf(name, mark, 'Member'),
                titleMark: mark,
                trailing: mark.isDeleted ? null : const Text('Message'),
              ),
            ),
          ]),
        ]);

    testWidgets('nothing while loading, then grey for an account not verified', (tester) async {
      await pump(tester, member('binta'), settle: false);
      expect(grey, findsNothing);
      expect(green, findsNothing);
      expect(black, findsNothing);
      await tester.pumpAndSettle();
      expect(grey, findsOneWidget);
      expect(tester.widget<Icon>(find.descendant(of: grey, matching: find.byType(Icon))).color, AccountBadge.grey);
      expect(find.text('Binta Diallo'), findsOneWidget);
    });

    testWidgets('green for a verified member', (tester) async {
      await pump(tester, member('awa'));
      expect(green, findsOneWidget);
      expect(grey, findsNothing);
    });

    testWidgets('a deleted member: black, "Deleted account", no Message, not read again on a rebuild', (tester) async {
      await pump(tester, member('gone'));
      expect(black, findsOneWidget);
      expect(find.text('Deleted account'), findsOneWidget);
      expect(find.text('Message'), findsNothing);
      expect(tester.takeException(), isNull);
      final int reads = db.reads.length;
      await pump(tester, KeyedSubtree(key: const ValueKey('again'), child: member('gone')));
      expect(black, findsOneWidget);
      expect(db.reads.length, reads, reason: 'the profile that does not exist is remembered (FinancePeople and FinanceMarks)');
    });

    testWidgets('offline: no badge, the Message action stays', (tester) async {
      db.offline = true;
      await pump(tester, member('gone'));
      expect(black, findsNothing);
      expect(grey, findsNothing);
      expect(find.text('Message'), findsOneWidget);
    });

    testWidgets('a demo member and the user themself: never a badge, no read', (tester) async {
      await pump(tester, FinBody(children: [
        FinanceMarkOf(uid: 'demo_awa', builder: (context, mark) => Text('demo ${mark.name}')),
        FinanceMarkOf(uid: 'me', builder: (context, mark) => Text('me ${mark.name}')),
      ]));
      expect(find.text('demo none'), findsOneWidget);
      expect(find.text('me none'), findsOneWidget);
      expect(db.reads, isEmpty);
    });

    testWidgets('the invitation row: the badge right after the inviter\'s name', (tester) async {
      await pump(
        tester,
        FinBody(children: [
          FinListTile(
            icon: Icons.groups_2_outlined,
            title: 'Tontine Awa',
            subtitle: 'Invited by Cheikh · 10 000 XAF · Weekly',
            subtitleBadge: ('Invited by Cheikh', AccountMark.deleted),
          ),
        ]),
      );
      expect(black, findsOneWidget);
      expect(find.textContaining('Invited by Cheikh', findRichText: true), findsOneWidget);
      expect(find.textContaining('10 000 XAF', findRichText: true), findsOneWidget);
    });

    testWidgets('the tontine line: shown with a deleted member, nothing without', (tester) async {
      await pump(tester, const FinBody(children: [FinanceDeletedMembersNotice(count: 2), FinanceDeletedMembersNotice(count: 0)]));
      expect(find.byKey(const ValueKey('deleted-members-notice')), findsOneWidget);
      expect(find.text("2 members' accounts were deleted"), findsOneWidget);
    });

    testWidgets('finConfirm: a black badge on the line naming a deleted person', (tester) async {
      await pump(
        tester,
        Center(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => finConfirm(
                title: 'Join this tontine?',
                lines: [('Amount', '10 000 XAF'), ('Invited by', 'Cheikh')],
                marks: {'Invited by': AccountMark.deleted, 'Amount': AccountMark.none},
                confirmLabel: 'Join',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(black, findsOneWidget);
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
    });

    group('money still owed to a deleted account (a tontine payout, a penalty)', () {
      Future<bool?> ask(WidgetTester tester, List<String> uids, {String? tap}) async {
        bool? answer;
        await pump(
          tester,
          Center(
            child: TextButton(
              onPressed: () async => answer = await financeGoOnIfDeleted(uids, message: 'Approve anyway?', confirmLabel: 'Approve', loader: false),
              child: const Text('approve'),
            ),
          ),
        );
        await tester.tap(find.text('approve'));
        await tester.pumpAndSettle();
        if (tap != null) {
          expect(find.text('Approve anyway?'), findsOneWidget);
          expect(find.text('This account was deleted'), findsOneWidget);
          await tester.tap(find.text(tap));
          await tester.pumpAndSettle();
        } else {
          expect(find.text('Approve anyway?'), findsNothing);
        }
        return answer;
      }

      testWidgets('deleted: the warning, then it goes on when confirmed', (tester) async {
        expect(await ask(tester, ['gone'], tap: 'Approve'), isTrue);
      });

      testWidgets('deleted: the warning, nothing when the user keeps it', (tester) async {
        expect(await ask(tester, ['gone'], tap: 'Keep it'), isFalse);
      });

      testWidgets('several penalties: one warning when any is owed to a deleted account', (tester) async {
        expect(await ask(tester, ['awa', 'gone', 'marked'], tap: 'Approve'), isTrue);
      });

      testWidgets('an account still there: no warning, it goes on', (tester) async {
        expect(await ask(tester, ['awa', 'binta']), isTrue);
      });

      testWidgets('offline: no warning, it goes on (the server decides)', (tester) async {
        db.offline = true;
        expect(await ask(tester, ['gone']), isTrue);
      });
    });

    group('a direct Finance chat', () {
      setUp(() => FinanceChatService.debugDb = real);

      testWidgets('with a deleted account: black badge, no box to write', (tester) async {
        await pump(tester, FinanceChatScreen(target: FinanceChatTarget.direct('me', 'gone', 'Deleted account')));
        expect(black, findsOneWidget);
        expect(find.byKey(const ValueKey('chat-account-deleted')), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('with a member not verified: grey badge, the box to write', (tester) async {
        await pump(tester, FinanceChatScreen(target: FinanceChatTarget.direct('me', 'binta', 'Binta Diallo')));
        expect(grey, findsOneWidget);
        expect(find.byKey(const ValueKey('chat-account-deleted')), findsNothing);
        expect(find.byType(TextField), findsOneWidget);
      });
    });
  });
}
