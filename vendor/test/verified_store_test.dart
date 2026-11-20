import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/models/driver_document_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/store_author.dart';
import 'package:vendor/utils/verified_store.dart';
import 'package:vendor/widget/store_verified_name.dart';

/// Every call fails, as a read the rules refuse or a phone offline would.
class _FailingFirestore extends Fake implements FirebaseFirestore {
  /// How many reads were started.
  int calls = 0;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    calls++;
    throw StateError('permission-denied');
  }
}

/// The green "Verified" badge on the Store app's own store and the owner's
/// own name (client point 111): the store rule with its owner fallback and
/// session cache ([VerifiedStore]), the store-name widget, the documents
/// upload that keeps the admin's review keys, and the store-save author rule.
void main() {
  late FakeFirebaseFirestore db;

  final UserModel owner = UserModel(id: 'o1', role: 'vendor', isDocumentVerify: true);
  final UserModel ownerPending = UserModel(id: 'o1', role: 'vendor', isDocumentVerify: false);
  final UserModel employee = UserModel(id: 'e1', role: 'employee', isDocumentVerify: false);

  VendorModel store({bool? flag, String? author = 'o1'}) => VendorModel(id: 's1', author: author)..isDocumentVerify = flag;

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    VerifiedStore.reset();
    Constant.userModel = null;
  });

  tearDown(() {
    Constant.userModel = null;
    VerifiedStore.reset();
  });

  group('the owner\'s own name', () {
    test('a store owner whose documents the admin approved', () {
      expect(VerifiedStore.ownName(owner), isTrue);
      expect(VerifiedStore.ownName(ownerPending), isFalse);
    });

    test('never an employee, never isAutoVerify, never without a profile', () {
      expect(VerifiedStore.ownName(UserModel(id: 'e1', role: 'employee', isDocumentVerify: true)), isFalse);
      expect(VerifiedStore.ownName(UserModel(id: 'o1', role: 'vendor', isDocumentVerify: false, isAutoVerify: true)), isFalse);
      expect(VerifiedStore.ownName(UserModel(role: 'vendor', isDocumentVerify: true)), isFalse, reason: 'no id: not loaded');
      expect(VerifiedStore.ownName(UserModel(id: 'o1', role: 'vendor')), isFalse);
      expect(VerifiedStore.ownName(null), isFalse);
    });
  });

  group('the store rule', () {
    test('the store\'s own flag decides, with no read', () async {
      // The owner's record says the opposite: it must not be read.
      await db.collection('users').doc('o1').set({'isDocumentVerify': false});
      expect(VerifiedStore.known(store(flag: true), signedIn: employee), isTrue);
      expect(await VerifiedStore.of(store(flag: true), signedIn: employee), isTrue);
      await db.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(VerifiedStore.known(store(flag: false), signedIn: employee), isFalse);
      expect(await VerifiedStore.of(store(flag: false), signedIn: employee), isFalse);
      expect(VerifiedStore.ownerIfRead('o1'), isNull, reason: 'the owner was never read');
    });

    test('no flag on the store, the owner signed in: the owner\'s own flag, no read', () async {
      // No users document at all: a read would answer false.
      expect(VerifiedStore.known(store(), signedIn: owner), isTrue);
      expect(await VerifiedStore.of(store(), signedIn: owner), isTrue);
      expect(VerifiedStore.known(store(), signedIn: ownerPending), isFalse);
      expect(VerifiedStore.ownerIfRead('o1'), isNull);
    });

    test('the signed-in user defaults to Constant.userModel', () {
      Constant.userModel = owner;
      expect(VerifiedStore.known(store()), isTrue);
      Constant.userModel = ownerPending;
      expect(VerifiedStore.known(store()), isFalse);
      Constant.userModel = employee;
      expect(VerifiedStore.known(store()), isNull);
    });

    test('no flag on the store, an employee signed in: the owner is read', () async {
      await db.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(VerifiedStore.known(store(), signedIn: employee), isNull);
      expect(await VerifiedStore.of(store(), signedIn: employee), isTrue);

      await db.collection('users').doc('o2').set({'isDocumentVerify': false});
      expect(await VerifiedStore.of(store(author: 'o2'), signedIn: employee), isFalse);
    });

    test('another vendor account is not the owner: the owner is read', () async {
      final UserModel otherVendor = UserModel(id: 'o9', role: 'vendor', isDocumentVerify: true);
      expect(VerifiedStore.known(store(), signedIn: otherVendor), isNull);
      expect(await VerifiedStore.of(store(), signedIn: otherVendor), isFalse, reason: 'users/o1 does not exist');
    });

    test('no store, or no author: no badge', () async {
      expect(VerifiedStore.known(null, signedIn: owner), isFalse);
      expect(VerifiedStore.known(store(author: null), signedIn: owner), isFalse);
      expect(VerifiedStore.known(store(author: '  '), signedIn: owner), isFalse);
      expect(await VerifiedStore.of(null), isFalse);
      expect(await VerifiedStore.owner(''), isFalse);
      expect(await VerifiedStore.owner(null), isFalse);
    });
  });

  group('the cached owner read', () {
    test('read once for the session; a later change is not re-read', () async {
      await db.collection('users').doc('o1').set({'isDocumentVerify': true});
      expect(await VerifiedStore.owner('o1'), isTrue);
      expect(VerifiedStore.ownerIfRead('o1'), isTrue);
      await db.collection('users').doc('o1').set({'isDocumentVerify': false});
      expect(await VerifiedStore.owner('o1'), isTrue);
      VerifiedStore.reset();
      expect(VerifiedStore.ownerIfRead('o1'), isNull);
      expect(await VerifiedStore.owner('o1'), isFalse);
    });

    test('concurrent callers share one read', () async {
      await db.collection('users').doc('o1').set({'isDocumentVerify': true});
      final Future<bool> a = VerifiedStore.owner('o1');
      final Future<bool> b = VerifiedStore.owner(' o1 ');
      expect(identical(a, b), isTrue);
      expect(await a, isTrue);
    });

    test('only a real true; a missing document or field is not verified', () async {
      await db.collection('users').doc('a').set({'isDocumentVerify': 'true'});
      await db.collection('users').doc('b').set({'isDocumentVerify': 1});
      await db.collection('users').doc('c').set({'firstName': 'Awa'});
      expect(await VerifiedStore.owner('a'), isFalse);
      expect(await VerifiedStore.owner('b'), isFalse);
      expect(await VerifiedStore.owner('c'), isFalse);
      expect(await VerifiedStore.owner('missing'), isFalse);
      expect(VerifiedStore.ownerIfRead('missing'), isFalse, reason: 'a document that does not exist is an answer');
    });

    test('a failed read answers false, is not kept as an answer, and is retried after 30 s', () async {
      DateTime clock = DateTime(2026, 11, 18, 10);
      VerifiedStore.now = () => clock;
      final failing = _FailingFirestore();
      FireStoreUtils.fireStore = failing;
      final Future<bool> first = VerifiedStore.owner('o1');
      expect(await first, isFalse);
      expect(VerifiedStore.ownerIfRead('o1'), isNull);
      expect(failing.calls, 1);

      await db.collection('users').doc('o1').set({'isDocumentVerify': true});
      FireStoreUtils.fireStore = db;
      // Within 30 s: the same failed answer, no new read.
      clock = clock.add(const Duration(seconds: 29));
      expect(identical(VerifiedStore.owner('o1'), first), isTrue);
      expect(await VerifiedStore.owner('o1'), isFalse);
      // Then one new read.
      clock = clock.add(const Duration(seconds: 1));
      expect(await VerifiedStore.owner('o1'), isTrue);
      expect(VerifiedStore.ownerIfRead('o1'), isTrue);
    });

    test('the retry guard is per owner', () async {
      VerifiedStore.now = () => DateTime(2026, 11, 18, 10);
      final failing = _FailingFirestore();
      FireStoreUtils.fireStore = failing;
      expect(await VerifiedStore.owner('o1'), isFalse);
      expect(await VerifiedStore.owner('o2'), isFalse);
      expect(await VerifiedStore.owner('o1'), isFalse);
      expect(failing.calls, 2);
    });
  });

  group('the store name widget', () {
    Widget host(Widget child) => GetMaterialApp(
      debugShowCheckedModeBanner: false,
      theme: DsTheme.light(),
      translationsKeys: const {'en_US': enUS},
      locale: const Locale('en', 'US'),
      home: Scaffold(body: Center(child: child)),
    );
    const Text name = Text('Chez Awa', maxLines: 1, overflow: TextOverflow.ellipsis);
    final Finder badge = find.byIcon(Icons.verified);

    testWidgets('the store\'s flag: the badge on the first frame, or none', (tester) async {
      Constant.userModel = employee;
      await tester.pumpWidget(host(StoreVerifiedName(store: store(flag: true), child: name)));
      expect(badge, findsOneWidget);
      await tester.pumpWidget(host(StoreVerifiedName(store: store(flag: false), child: name)));
      expect(badge, findsNothing);
      expect(find.text('Chez Awa'), findsOneWidget);
    });

    testWidgets('no store: the name alone', (tester) async {
      await tester.pumpWidget(host(const StoreVerifiedName(store: null, child: name)));
      expect(badge, findsNothing);
      expect(find.text('Chez Awa'), findsOneWidget);
    });

    testWidgets('an employee on an older store: the badge once the owner is read', (tester) async {
      Constant.userModel = employee;
      await tester.runAsync(() => db.collection('users').doc('o1').set({'isDocumentVerify': true}));
      await tester.pumpWidget(host(StoreVerifiedName(store: store(), child: name)));
      expect(badge, findsNothing, reason: 'never while loading');
      await tester.runAsync(() => VerifiedStore.owner('o1'));
      await tester.pump();
      expect(badge, findsOneWidget);
    });

    testWidgets('an owner read already made: the badge on the first frame', (tester) async {
      Constant.userModel = employee;
      await tester.runAsync(() async {
        await db.collection('users').doc('o1').set({'isDocumentVerify': true});
        await VerifiedStore.owner('o1');
      });
      await tester.pumpWidget(host(StoreVerifiedName(store: store(), child: name)));
      expect(badge, findsOneWidget);
    });

    testWidgets('a failed owner read: rebuilds do not read again within 30 s', (tester) async {
      Constant.userModel = employee;
      DateTime clock = DateTime(2026, 11, 18, 10);
      VerifiedStore.now = () => clock;
      final failing = _FailingFirestore();
      FireStoreUtils.fireStore = failing;
      await tester.pumpWidget(host(StoreVerifiedName(store: store(), child: name)));
      await tester.pump();
      expect(failing.calls, 1);
      for (int i = 0; i < 5; i++) {
        await tester.pumpWidget(host(StoreVerifiedName(store: store(), child: name)));
        await tester.pump();
      }
      expect(failing.calls, 1);
      expect(badge, findsNothing);
      clock = clock.add(const Duration(seconds: 30));
      await tester.pumpWidget(host(StoreVerifiedName(store: store(), child: name)));
      await tester.pump();
      expect(failing.calls, 2);
      expect(badge, findsNothing);
    });

    testWidgets('the same store object reloaded in place is followed', (tester) async {
      Constant.userModel = employee;
      final VendorModel s = store(flag: false);
      await tester.pumpWidget(host(StoreVerifiedName(store: s, child: name)));
      expect(badge, findsNothing);
      s.isDocumentVerify = true;
      await tester.pumpWidget(host(StoreVerifiedName(store: s, child: name)));
      expect(badge, findsOneWidget);
    });
  });

  group('documents upload keeps the admin\'s review', () {
    final Timestamp reviewed = Timestamp.fromDate(DateTime(2026, 11, 10));
    final Timestamp expires = Timestamp.fromDate(DateTime(2028, 1, 1));
    Map<String, dynamic> approved() => {
      'documentId': 'd1',
      'status': 'approved',
      'frontImage': 'https://x/front1.jpg',
      'number': 'CM-123',
      'expireAt': expires,
      'reviewedAt': reviewed,
      'reviewedBy': 'admin',
    };
    Map<String, dynamic> rejected() => {
      'documentId': 'd2',
      'status': 'rejected',
      'frontImage': 'https://x/front2.jpg',
      'backImage': 'https://x/back2.jpg',
      'rejectReason': 'Blurry',
      'rejectionReason': 'Blurry',
      'reason': 'Blurry',
      'reviewedAt': reviewed,
      'number': 'P-9',
    };

    test('an entry comes back identical, extra keys and absent backImage included', () {
      expect(Documents.fromJson(approved()).toJson(), equals(approved()));
      expect(Documents.fromJson(rejected()).toJson(), equals(rejected()));
      final Map<String, dynamic> record = {'id': 'o1', 'type': 'vendor', 'documents': [approved(), rejected()]};
      expect(DriverDocumentModel.fromJson(record).toJson(), equals(record));
    });

    test('a new entry writes its four keys', () {
      expect(Documents(documentId: 'd3', status: 'uploaded', frontImage: 'f', backImage: '').toJson(), {'documentId': 'd3', 'status': 'uploaded', 'frontImage': 'f', 'backImage': ''});
    });

    test('a new upload clears the previous review, keeping the other keys', () {
      final Documents d = Documents.fromJson(rejected())
        ..status = 'uploaded'
        ..clearReview();
      expect(d.toJson(), {'documentId': 'd2', 'status': 'uploaded', 'frontImage': 'https://x/front2.jpg', 'backImage': 'https://x/back2.jpg', 'number': 'P-9'});
    });

    test('re-uploading a rejected document: the approved entry is untouched', () async {
      await db.collection('documents_verify').doc('o1').set({'id': 'o1', 'type': 'vendor', 'documents': [approved(), rejected()]});
      final Documents again = Documents.fromJson(rejected())
        ..frontImage = 'https://x/front2b.jpg'
        ..status = 'uploaded'
        ..clearReview();
      expect(await FireStoreUtils.uploadDriverDocument(again, uid: 'o1'), isTrue);

      final Map<String, dynamic> stored = (await db.collection('documents_verify').doc('o1').get()).data()!;
      expect(stored['id'], 'o1');
      expect(stored['type'], 'vendor');
      final List<dynamic> list = stored['documents'];
      expect(list, hasLength(2));
      expect(list[0], equals(approved()), reason: 'the approved entry, extra keys included, is identical');
      expect(list[1], {'documentId': 'd2', 'status': 'uploaded', 'frontImage': 'https://x/front2b.jpg', 'backImage': 'https://x/back2.jpg', 'number': 'P-9'});
    });

    test('a document uploaded for the first time is added after the others', () async {
      await db.collection('documents_verify').doc('o1').set({'id': 'o1', 'type': 'vendor', 'documents': [approved()]});
      final Documents fresh = Documents(documentId: 'd3', status: 'uploaded', frontImage: 'https://x/f3.jpg', backImage: '');
      expect(await FireStoreUtils.uploadDriverDocument(fresh, uid: 'o1'), isTrue);
      final List<dynamic> list = (await db.collection('documents_verify').doc('o1').get()).data()!['documents'];
      expect(list, hasLength(2));
      expect(list[0], equals(approved()));
      expect(list[1], fresh.toJson());
    });

    test('no record yet: one is created with the entry', () async {
      final Documents fresh = Documents(documentId: 'd1', status: 'uploaded', frontImage: 'f', backImage: 'b');
      expect(await FireStoreUtils.uploadDriverDocument(fresh, uid: 'o1'), isTrue);
      expect((await db.collection('documents_verify').doc('o1').get()).data(), {
        'id': 'o1',
        'type': 'vendor',
        'documents': [
          {'documentId': 'd1', 'status': 'uploaded', 'frontImage': 'f', 'backImage': 'b'},
        ],
      });
    });

    test('an entry without a document id is not written', () async {
      expect(await FireStoreUtils.uploadDriverDocument(Documents(status: 'uploaded', frontImage: 'f'), uid: 'o1'), isFalse);
      expect((await db.collection('documents_verify').doc('o1').get()).exists, isFalse);
    });

    test('withEntry keeps the stored entries as stored', () {
      final List<dynamic> stored = [approved(), rejected()];
      final List<dynamic> out = DriverDocumentModel.withEntry(stored, Documents(documentId: 'd2', status: 'uploaded', frontImage: 'n'));
      expect(identical(out[0], stored[0]), isTrue);
      expect(out[1], {'documentId': 'd2', 'status': 'uploaded', 'frontImage': 'n'});
      expect(stored[1], equals(rejected()), reason: 'the stored list is not changed in place');
      expect(DriverDocumentModel.withEntry(null, Documents(documentId: 'd1')), [
        {'documentId': 'd1'},
      ]);
    });
  });

  group('who a store save names as the author', () {
    test('a store being created: the signed-in owner', () {
      expect(StoreAuthor.writesAuthor(creating: true, currentAuthor: null, signedIn: owner), isTrue);
    });

    test('editing: the owner stays the owner', () {
      expect(StoreAuthor.writesAuthor(creating: false, currentAuthor: 'o1', signedIn: owner), isTrue);
      expect(StoreAuthor.writesAuthor(creating: false, currentAuthor: null, signedIn: owner), isTrue, reason: 'an older store without an author');
      expect(StoreAuthor.writesAuthor(creating: false, currentAuthor: 'o2', signedIn: owner), isFalse);
    });

    test('never an employee', () {
      expect(StoreAuthor.writesAuthor(creating: false, currentAuthor: 'o1', signedIn: employee), isFalse);
      expect(StoreAuthor.writesAuthor(creating: false, currentAuthor: null, signedIn: employee), isFalse);
      expect(StoreAuthor.writesAuthor(creating: true, currentAuthor: null, signedIn: employee), isFalse);
    });

    test('no signed-in profile: nothing is written', () {
      expect(StoreAuthor.writesAuthor(creating: true, currentAuthor: null, signedIn: null), isFalse);
      expect(StoreAuthor.writesAuthor(creating: true, currentAuthor: null, signedIn: UserModel(role: 'vendor')), isFalse);
    });
  });
}
