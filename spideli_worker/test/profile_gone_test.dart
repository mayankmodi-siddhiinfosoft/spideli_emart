import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spideliworker/controller/verification_controller.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/utils/profile_gone.dart';

/// Spec F30 in the Worker app: a worker their provider deleted is signed out,
/// and their profile is never created again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeFirebaseFirestore db;
  late List<String> steps;
  final worker = FireStoreUtils.getWorkerCurrentUser;

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    MyAppState.currentUser = User(id: 'w1', providerId: 'p1');
    steps = [];
    ProfileGone.signOut = () async => steps.add('signOut');
    ProfileGone.openLogin = () => steps.add('login');
    ProfileGone.toast = (text) => steps.add(text);
    ProfileGone.signInGone = () async => false;
  });

  tearDown(() => MyAppState.currentUser = null);

  test('a profile deleted while the app is open signs out, once', () async {
    await db.doc('providers_workers/w1').set({'id': 'w1', 'providerId': 'p1', 'active': true});
    final VerificationController c = VerificationController();
    await c.load();
    await settle();
    expect(steps, isEmpty);

    await db.doc('providers_workers/w1').delete();
    await settle();
    expect(steps, ['signOut', 'login', ProfileGone.text]);
    expect(MyAppState.currentUser, isNull);
    expect((await db.doc('providers_workers/w1').get()).exists, isFalse);
    c.onClose();
  });

  test('a sign-out that fails still opens the login', () async {
    ProfileGone.signOut = () async => throw StateError('offline');
    await ProfileGone.leave(tell: false);
    expect(steps, ['login']);
    expect(MyAppState.currentUser, isNull);
  });

  test('a refused read signs out only when the sign-in is gone', () async {
    await ProfileGone.leaveIfSignInGone();
    expect(steps, isEmpty);
    ProfileGone.signInGone = () async => null;
    await ProfileGone.leaveIfSignInGone();
    expect(steps, isEmpty);
    ProfileGone.signInGone = () async => true;
    await ProfileGone.leaveIfSignInGone();
    expect(steps, ['signOut', 'login', ProfileGone.text]);
  });

  test('a log out is not a deleted account', () async {
    ProfileGone.signInGone = () async => true;
    MyAppState.currentUser = null;
    await ProfileGone.leaveIfSignInGone();
    expect(steps, isEmpty);
  });

  test('saving the worker (online, photo) never creates a deleted profile again', () async {
    await expectLater(FireStoreUtils.updateCurrentUser(User(id: 'w1', online: true)), throwsA(anything));
    expect((await db.doc('providers_workers/w1').get()).exists, isFalse);

    await db.doc('providers_workers/w1').set({'id': 'w1', 'regionId': 'cm', 'fcmToken': 't'});
    await FireStoreUtils.updateCurrentUser(User(id: 'w1', online: true));
    final Map<String, dynamic> saved = (await db.doc('providers_workers/w1').get()).data()!;
    expect(saved['online'], isTrue);
    expect(saved['regionId'], 'cm');
    expect(saved['fcmToken'], 't');
  });

  test('a missing profile reads as none', () async => expect(await worker('w1'), isNull));
}
