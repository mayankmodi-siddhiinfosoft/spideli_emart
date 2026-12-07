import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/fin_kit.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/finance_transfer_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// [real], counting the reads (one `collection()` call per read), or failing
/// every read while [failing] (offline, no access).
class _CountingDb extends Fake implements FirebaseFirestore {
  _CountingDb(this.real);

  final FakeFirebaseFirestore real;
  final List<String> reads = [];
  bool failing = false;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) {
    reads.add(failing ? '$path (failed)' : path);
    return failing ? _FailingCollection() : real.collection(path);
  }
}

// ignore: subtype_of_sealed_class
class _FailingCollection extends Fake implements CollectionReference<Map<String, dynamic>> {
  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _FailingDoc();
}

// ignore: subtype_of_sealed_class
class _FailingDoc extends Fake implements DocumentReference<Map<String, dynamic>> {
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) =>
      Future.error(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'));
}

/// Client point 111 in Spideli Finance: the green "Verified" badge after a
/// customer's name (Finance KYC approved) on members, transfer counterparts,
/// the guarantor and chats, from the [FinancePeople] session cache and the
/// transfer recipient lookup, and the Finance widgets that show it.
void main() {
  const String name = 'Awa Ndiaye';
  const String longName = 'Awa Ndiaye Mbarga Tchoupo Fotsing Nkengfack Abessolo Essomba';
  final Finder badge = find.byKey(const ValueKey('verified-badge'));

  group('FinancePerson', () {
    test('verified is the customer rule on the users document, read only', () {
      FinancePerson of(Map<String, dynamic> m) => FinancePerson.of('a', {'firstName': 'Awa', 'lastName': 'Ndiaye', 'email': 'awa@example.com', ...m});
      expect(of({'kycStatus': 'approved'}).verified, isTrue);
      expect(of({'kycStatus': 'APPROVED '}).verified, isTrue);
      expect(of({'kycLevel': 'basic'}).verified, isTrue);
      expect(of({'kycLevel': 'full', 'kycStatus': 'submitted'}).verified, isTrue);
      expect(of({'kycLevel': 'none'}).verified, isFalse);
      expect(of({'kycLevel': ''}).verified, isFalse);
      expect(of({'kycStatus': 'rejected'}).verified, isFalse);
      expect(of({}).verified, isFalse);
      // Never the documents flag (false on every customer) nor a business approval alone.
      expect(of({'isDocumentVerify': true}).verified, isFalse);
      expect(of({'accountType': 'business', 'businessProfile': {'status': 'approved'}}).verified, isFalse);
    });

    test('the name, email and push token are read as before', () {
      final p = FinancePerson.of('a', {'firstName': 'Awa', 'lastName': 'Ndiaye', 'email': ' awa@example.com ', 'fcmToken': 'tok', 'kycLevel': 'basic'});
      expect((p.uid, p.name, p.email, p.token, p.verified), ('a', name, 'awa@example.com', 'tok', true));
      expect(FinancePerson.of('b', {'email': 'b@example.com'}).name, 'b@example.com');
      expect(const FinancePerson(uid: 'c', name: 'C', email: '', token: '').verified, isFalse);
    });
  });

  group('FinancePeople', () {
    late FakeFirebaseFirestore real;
    late _CountingDb db;

    setUp(() {
      real = FakeFirebaseFirestore();
      db = _CountingDb(real);
      FinancePeople.debugDb = db;
      FinancePeople.reset();
    });

    tearDown(() {
      FinancePeople.reset();
      FinancePeople.debugDb = null;
    });

    test('an account is read once for the session, with its badge', () async {
      await real.collection('users').doc('a').set({'firstName': 'Awa', 'lastName': 'Ndiaye', 'kycStatus': 'approved'});
      expect(FinancePeople.cachedPerson('a'), isNull);
      expect(await FinancePeople.verifiedOf('a'), isTrue);
      expect(FinancePeople.cachedPerson('a')?.name, name);
      expect(FinancePeople.cachedPerson('a')?.verified, isTrue);
      // A later change is not read again within the session.
      await real.collection('users').doc('a').update({'kycStatus': 'rejected'});
      expect(await FinancePeople.verifiedOf('a'), isTrue);
      expect((await FinancePeople.byId('a'))?.name, name);
      expect(db.reads, ['users']);
    });

    test('rows asking for the same account at once share one read', () async {
      await real.collection('users').doc('a').set({'firstName': 'Awa', 'kycLevel': 'basic'});
      final results = await Future.wait([FinancePeople.verifiedOf('a'), FinancePeople.verifiedOf('a'), FinancePeople.byId('a').then((p) => p?.verified ?? false)]);
      expect(results, [true, true, true]);
      expect(db.reads, ['users']);
    });

    test('not verified: no KYC, level none, or the documents flag only', () async {
      await real.collection('users').doc('b').set({'firstName': 'Binta'});
      await real.collection('users').doc('c').set({'firstName': 'Cheikh', 'kycLevel': 'none'});
      await real.collection('users').doc('d').set({'firstName': 'Djibril', 'isDocumentVerify': true});
      expect(await FinancePeople.verifiedOf('b'), isFalse);
      expect(await FinancePeople.verifiedOf('c'), isFalse);
      expect(await FinancePeople.verifiedOf('d'), isFalse);
    });

    test('no id: no badge and no read', () async {
      expect(await FinancePeople.verifiedOf(''), isFalse);
      expect(await FinancePeople.verifiedOf(null), isFalse);
      expect(await FinancePeople.byId(''), isNull);
      expect(db.reads, isEmpty);
    });

    test('an account that does not exist: no badge, remembered for the session (F33: a deleted account is not read on every rebuild)', () async {
      expect(await FinancePeople.verifiedOf('ghost'), isFalse);
      expect(FinancePeople.cachedPerson('ghost'), isNull);
      expect(identical(FinancePeople.byId('ghost'), FinancePeople.byId('ghost')), isTrue, reason: 'a rebuilt row gets the same Future');
      expect(await FinancePeople.byId('ghost'), isNull);
      expect(db.reads, ['users']);
      // A new session reads it again.
      FinancePeople.reset();
      await real.collection('users').doc('ghost').set({'firstName': 'Ghost', 'kycStatus': 'approved'});
      expect(await FinancePeople.verifiedOf('ghost'), isTrue);
      expect(db.reads, ['users', 'users']);
    });

    test('a failed read: no badge, not cached, the next try reads again', () async {
      await real.collection('users').doc('a').set({'firstName': 'Awa', 'kycStatus': 'approved'});
      db.failing = true;
      expect(await FinancePeople.verifiedOf('a'), isFalse);
      expect(FinancePeople.cachedPerson('a'), isNull);
      db.failing = false;
      expect(await FinancePeople.verifiedOf('a'), isTrue);
      expect(db.reads, ['users (failed)', 'users']);
    });

    test('an account found by email serves later rows without a read', () async {
      await real.collection('users').doc('a').set({'firstName': 'Awa', 'lastName': 'Ndiaye', 'email': 'awa@example.com', 'role': 'customer', 'kycLevel': 'full'});
      final p = await FinancePeople.byEmail('Awa@Example.com');
      expect(p?.uid, 'a');
      expect(p?.verified, isTrue);
      expect(await FinancePeople.verifiedOf('a'), isTrue);
      expect(db.reads, ['users']);
    });
  });

  group('transfer recipient', () {
    test('pick: verified from the users document found', () {
      (String, Map<String, dynamic>) user(Map<String, dynamic> m) => ('a', {'firstName': 'Awa', 'lastName': 'Ndiaye', 'role': 'customer', ...m});
      expect(RecipientMatch.pick([user({'kycStatus': 'approved'})], 'me').recipient!.verified, isTrue);
      expect(RecipientMatch.pick([user({'kycLevel': 'basic'})], 'me').recipient!.verified, isTrue);
      expect(RecipientMatch.pick([user({})], 'me').recipient!.verified, isFalse);
      expect(RecipientMatch.pick([user({'kycLevel': 'none'})], 'me').recipient!.verified, isFalse);
      expect(RecipientMatch.pick([user({'isDocumentVerify': true})], 'me').recipient!.verified, isFalse);
      // The rest of the pick is unchanged.
      final r = RecipientMatch.pick([user({'kycStatus': 'approved', 'fcmToken': 'tok'})], 'me').recipient!;
      expect((r.uid, r.name, r.fcmToken), ('a', name, 'tok'));
      expect(const TransferRecipient('a', 'Awa', '').verified, isFalse);
    });

    TransferDraft draft({required bool kyc}) => TransferDraft(
          channel: 'internal',
          currency: 'XAF',
          amount: 10000,
          fee: 150,
          recipient: const {'email': 'awa@example.com'},
          recipientName: name,
          recipientId: 'a',
          recipientKycVerified: kyc,
        );

    test('the badge is never written into the transfer or a beneficiary', () {
      expect(const TransferDraft(channel: 'internal', currency: 'XAF', amount: 1, fee: 0, recipient: {}, recipientName: 'A').recipientKycVerified, isFalse);
      List<FinanceWrite> writes(TransferDraft d) => TransferPlans.internal(
            id: 'k1',
            d: d,
            senderId: 'me',
            senderName: 'Moi',
            funding: const FinanceFunding.wallet(),
            senderWalletId: 'wallet_me_XAF',
            recipientWallet: (id: 'wallet_a_XAF', exists: true),
            txId: 'tx_1_k',
          );
      Map<String, dynamic> transfer(TransferDraft d) => writes(d).firstWhere((w) => w.path.startsWith('money_transfers/')).data;
      final verified = transfer(draft(kyc: true));
      final plain = transfer(draft(kyc: false));
      expect(verified.keys.toSet(), plain.keys.toSet());
      expect(verified.containsKey('recipientKycVerified'), isFalse);
      // The stored mark still means "an internal Spideli account", not KYC.
      expect(verified['recipientVerified'], isTrue);
      expect(plain['recipientVerified'], isTrue);
      final b = TransferPlans.beneficiary('me', draft(kyc: true));
      expect(b.keys.toSet(), TransferPlans.beneficiary('me', draft(kyc: false)).keys.toSet());
      expect(b.toString(), isNot(contains('KycVerified')));
    });
  });

  group('words', () {
    test('the marks that only say an account exists are not "verified"', () {
      expect(enUS['Spideli account'], 'Spideli account');
      expect(frFR['Spideli account'], 'Compte Spideli');
      expect(arAR['Spideli account'], 'حساب Spideli');
      expect(enUS['Account found'], 'Account found');
      expect(frFR['Account found'], 'Compte trouvé');
      expect(arAR['Account found'], 'تم العثور على الحساب');
      expect(enUS.containsKey('Recipient verified'), isFalse, reason: 'it meant an internal account, not KYC');
    });
  });

  group('Finance widgets', () {
    Future<void> pump(WidgetTester tester, Widget child, {double scale = 1, TextDirection dir = TextDirection.ltr, bool dark = false, bool scaffold = true}) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GetMaterialApp(
        debugShowCheckedModeBanner: false,
        theme: DsTheme.light(),
        darkTheme: DsTheme.dark(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        translationsKeys: const {'en_US': enUS, 'fr_FR': frFR},
        locale: const Locale('en', 'US'),
        fallbackLocale: const Locale('en', 'US'),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: Directionality(textDirection: dir, child: scaffold ? Scaffold(body: child) : child),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Widget tile({required bool verified, String title = name}) => FinBody(children: [
          FinSection(divided: true, children: [
            FinListTile(
              icon: Icons.person_outline_rounded,
              title: title,
              titleMark: verified ? AccountMark.verified : AccountMark.none,
              subtitle: 'Member · joined 18 Nov 2026',
              amount: '-1 250 000 XAF',
              status: 'completed',
              statusLabel: 'Completed',
            ),
          ]),
        ]);

    testWidgets('FinListTile: no badge unless verified, the title as before', (tester) async {
      await pump(tester, tile(verified: false));
      expect(badge, findsNothing);
      expect(find.text(name), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('FinListTile: the green badge right after the name', (tester) async {
      await pump(tester, tile(verified: true));
      expect(badge, findsOneWidget);
      final Icon icon = tester.widget<Icon>(find.byIcon(Icons.verified));
      expect(icon.color, AccountBadge.green);
      expect(icon.size, 14);
      expect(tester.getTopLeft(badge).dx, greaterThan(tester.getTopLeft(find.text(name)).dx));
      expect(tester.takeException(), isNull);
    });

    for (final (String label, double scale, TextDirection dir, bool dark) in [
      ('text 1.3', 1.3, TextDirection.ltr, false),
      ('text 1.3, right to left', 1.3, TextDirection.rtl, false),
      ('text 1.3, dark', 1.3, TextDirection.ltr, true),
    ]) {
      testWidgets('FinListTile: a long verified name shrinks, the badge stays visible ($label)', (tester) async {
        await pump(tester, tile(verified: true, title: longName), scale: scale, dir: dir, dark: dark);
        expect(tester.takeException(), isNull);
        expect(badge, findsOneWidget);
        final Rect b = tester.getRect(badge);
        expect(b.left, greaterThanOrEqualTo(0));
        expect(b.right, lessThanOrEqualTo(320));
        final Rect text = tester.getRect(find.text(longName));
        if (dir == TextDirection.rtl) {
          expect(b.right, lessThanOrEqualTo(text.left + 0.5), reason: 'after the name in reading order: on its left');
        } else {
          expect(b.left, greaterThanOrEqualTo(text.right - 0.5));
        }
      });
    }

    testWidgets('FinHeader: the badge after "To <name>" only when verified', (tester) async {
      await pump(tester, FinBody(children: [FinHeader(title: '10 150 XAF', subtitle: 'To $name', icon: Icons.north_east_rounded)]));
      expect(badge, findsNothing);
      expect(find.text('To $name'), findsOneWidget);
      await pump(tester, FinBody(children: [FinHeader(title: '10 150 XAF', subtitle: 'To $longName', subtitleMark: AccountMark.verified, icon: Icons.north_east_rounded)]), scale: 1.3);
      expect(badge, findsOneWidget);
      expect(tester.widget<Icon>(find.byIcon(Icons.verified)).size, 14);
      expect(find.textContaining(longName, findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
      await pump(tester, FinBody(children: [FinHeader(title: '10 150 XAF', subtitle: 'To $longName', subtitleMark: AccountMark.verified)]), scale: 1.3, dir: TextDirection.rtl);
      expect(badge, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('FinGreeting: the badge after the first name, never without one', (tester) async {
      final DateTime evening = DateTime(2026, 11, 18, 20);
      await pump(tester, FinBody(children: [FinGreeting(firstName: 'Awa', now: evening, mark: AccountMark.verified)]));
      expect(badge, findsOneWidget);
      expect(tester.widget<Icon>(find.byIcon(Icons.verified)).size, 20);
      expect(find.textContaining('Good evening, Awa', findRichText: true), findsOneWidget);
      await pump(tester, FinBody(children: [FinGreeting(firstName: 'Awa', now: evening)]));
      expect(badge, findsNothing);
      expect(find.text('Good evening, Awa'), findsOneWidget);
      await pump(tester, FinBody(children: [FinGreeting(firstName: '  ', now: evening, mark: AccountMark.verified)]));
      expect(badge, findsNothing);
      expect(find.text('Good evening'), findsOneWidget);
      await pump(tester, FinBody(children: [FinGreeting(firstName: longName, now: evening, mark: AccountMark.verified)]), scale: 1.3, dir: TextDirection.rtl);
      expect(badge, findsOneWidget);
      expect(tester.takeException(), isNull);
      // The two-line ellipsis never takes the badge with it: laid out, on screen.
      final Rect b = tester.getRect(badge);
      expect(b.width, greaterThan(0));
      expect(b.left, greaterThanOrEqualTo(0));
      expect(b.right, lessThanOrEqualTo(320));
      final Text greeting = tester.widget<Text>(find.textContaining(longName));
      expect(greeting.maxLines, 2);
      expect(b.right, lessThanOrEqualTo(tester.getRect(find.textContaining(longName)).left + 0.5), reason: 'after the name in reading order: on its left');
    });

    testWidgets('FinScaffold: the title as before without titleTrailing', (tester) async {
      await pump(tester, const FinScaffold(title: name, body: SizedBox()), scaffold: false);
      expect(find.text(name), findsOneWidget);
      expect(badge, findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final TextDirection dir in TextDirection.values) {
      testWidgets('FinScaffold: titleTrailing follows a long title, inside the app bar (${dir.name})', (tester) async {
        await pump(
          tester,
          const FinScaffold(title: longName, subtitle: 'Tontine group', titleTrailing: AccountBadge(mark: AccountMark.verified, size: 18), body: SizedBox()),
          scale: 1.3,
          dir: dir,
          scaffold: false,
        );
        expect(tester.takeException(), isNull);
        expect(badge, findsOneWidget);
        expect(find.text('Tontine group'), findsOneWidget);
        final Rect b = tester.getRect(badge);
        final Rect bar = tester.getRect(find.byType(AppBar));
        expect(b.left, greaterThanOrEqualTo(bar.left));
        expect(b.right, lessThanOrEqualTo(bar.right));
        final Rect text = tester.getRect(find.text(longName));
        if (dir == TextDirection.rtl) {
          expect(b.right, lessThanOrEqualTo(text.left + 0.5));
        } else {
          expect(b.left, greaterThanOrEqualTo(text.right - 0.5));
        }
      });
    }

    testWidgets('finConfirm: the badge on the lines named in marks only', (tester) async {
      bool? answer;
      await pump(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async => answer = await finConfirm(
                title: 'Join this tontine?',
                lines: [('Amount per member, per cycle', '10 000 XAF'), ('Invited by', name)],
                marks: {'Invited by': AccountMark.verified},
                confirmLabel: 'Join',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(badge, findsOneWidget);
      final Rect b = tester.getRect(badge);
      final Rect row = tester.getRect(find.ancestor(of: find.text(name), matching: find.byType(FinRow)));
      expect(b.top, greaterThanOrEqualTo(row.top));
      expect(b.bottom, lessThanOrEqualTo(row.bottom));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(answer, isFalse);
    });
  });
}
