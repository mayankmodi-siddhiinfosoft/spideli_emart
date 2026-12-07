// ignore_for_file: subtype_of_sealed_class
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/dash_board_controller.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/driver_sign_in.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

class _Meta extends Fake implements SnapshotMetadata {
  @override
  final bool isFromCache;

  _Meta(this.isFromCache);
}

class _MissingSnap extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final SnapshotMetadata metadata;

  _MissingSnap({required bool fromCache}) : metadata = _Meta(fromCache);

  @override
  bool get exists => false;

  @override
  Map<String, dynamic>? data() => null;
}

/// Known missing in the phone's cache; the server cannot be reached.
class _CachedMissingDb extends Fake implements FirebaseFirestore {
  final List<GetOptions?> reads = [];

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _Collection(this);
}

class _Collection extends Fake implements CollectionReference<Map<String, dynamic>> {
  final _CachedMissingDb db;

  _Collection(this.db);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _Doc(db);
}

class _Doc extends Fake implements DocumentReference<Map<String, dynamic>> {
  final _CachedMissingDb db;

  _Doc(this.db);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    db.reads.add(options);
    if (options?.source == Source.server) throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    return _MissingSnap(fromCache: true);
  }
}

/// Spec F30: a deleted profile is never written again (a merge `set`
/// re-created it as a stub), and "missing" is taken from the server only.
void main() {
  late FakeFirebaseFirestore db;

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    Constant.userModel = null;
  });

  group('a save of a profile that no longer exists', () {
    test('updateUser writes nothing and says so', () async {
      expect(await FireStoreUtils.updateUser(UserModel(id: 'gone', role: 'driver', firstName: 'A')), isFalse);
      expect((await db.doc('users/gone').get()).exists, isFalse);
    });

    test('updateUserFields writes nothing and says so', () async {
      expect(await FireStoreUtils.updateUserFields('gone', {'inProgressOrderID': FieldValue.arrayRemove(['o1'])}), isFalse);
      expect((await db.doc('users/gone').get()).exists, isFalse);
    });

    test('a new account is still created', () async {
      expect(await FireStoreUtils.updateUser(UserModel(id: 'new', role: 'driver', firstName: 'A'), isNew: true), isTrue);
      expect((await db.doc('users/new').get()).data()?['firstName'], 'A');
    });
  });

  group('a save of an existing profile', () {
    test('updateUser merges as before: nested keys it does not know are kept', () async {
      await db.doc('users/d1').set({
        'role': 'driver',
        'firstName': 'A',
        'regionId': 'r1',
        'vehicleDetails': {
          's1': {'vehicleId': 'v1', 'panelOnly': 'x'}
        },
      });
      final bool saved = await FireStoreUtils.updateUser(UserModel(id: 'd1', role: 'driver', firstName: 'B', vehicleDetails: {
        's1': {'vehicleId': 'v2'}
      }));
      expect(saved, isTrue);
      final Map<String, dynamic> data = (await db.doc('users/d1').get()).data()!;
      expect(data['firstName'], 'B');
      expect(data['regionId'], 'r1');
      expect(data['vehicleDetails'], {
        's1': {'vehicleId': 'v2', 'panelOnly': 'x'}
      });
    });

    test('updateUserFields replaces only the fields given', () async {
      await db.doc('users/d1').set({'role': 'driver', 'inProgressOrderID': ['o1', 'o2'], 'firstName': 'A'});
      expect(await FireStoreUtils.updateUserFields('d1', {'inProgressOrderID': FieldValue.arrayRemove(['o1'])}), isTrue);
      final Map<String, dynamic> data = (await db.doc('users/d1').get()).data()!;
      expect(data['inProgressOrderID'], ['o2']);
      expect(data['firstName'], 'A');
    });

    test('mergePaths: maps key by key, anything else whole', () {
      final FieldValue sentinel = FieldValue.delete();
      expect(
        FireStoreUtils.mergePaths({
          'a': 1,
          'm': {
            'x': {'y': 2},
            'e': <String, dynamic>{},
            'l': [1, 2],
          },
          'd': sentinel,
        }),
        {
          'a': 1,
          'm.x.y': 2,
          'm.e': <String, dynamic>{},
          'm.l': [1, 2],
          'd': sentinel,
        },
      );
      // A name a dotted path cannot hold stays whole.
      expect(FireStoreUtils.mergePaths({'m': {'a.b': 1}}).keys.single, FieldPath(const ['m', 'a.b']));
    });
  });

  group('missing, from the phone only', () {
    test("a dashboard's listener skips it and keeps the session", () {
      expect(DriverSessions.endIfGone(_MissingSnap(fromCache: true)), isTrue);
    });

    test('a profile that is there is shown', () async {
      await db.doc('users/d1').set({'role': 'driver'});
      expect(DriverSessions.endIfGone(await db.doc('users/d1').get()), isFalse);
    });

    test('at launch: asked of the server, and no answer keeps the session', () async {
      final _CachedMissingDb cached = _CachedMissingDb();
      FireStoreUtils.fireStore = cached;
      final AccountResult result = await DriverSignIn.open('d1', atLaunch: true);
      expect(result.outcome, AccountOutcome.unreachable);
      expect(cached.reads.map((o) => o?.source), [null, Source.server]);
    });
  });
}
