import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/assign_worker_controller.dart';
import 'package:spideliprovider/controller/chat_controller.dart';
import 'package:spideliprovider/controller/worker_document_review_controller.dart';
import 'package:spideliprovider/controller/worker_verification_controller.dart';
import 'package:spideliprovider/lang/app_en.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/model/document_model.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/model/worker_verification.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/task_job_service.dart';
import 'package:spideliprovider/services/worker_document_push.dart';
import 'package:spideliprovider/services/worker_verification_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/add_worker/add_or_update_worker.dart';
import 'package:spideliprovider/ui/booking_list/task_job_section.dart';
import 'package:spideliprovider/ui/worker/worker_document_review_screen.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/utils/verified_rules.dart';

/// Client point 111 in the Provider app: the green badge after the provider's
/// own name and after every verified worker's name (the flag AND the
/// documents status this app computes), and the per-document reads of the
/// workers' `documents_verify` records the new rules require.
void main() {
  late FakeFirebaseFirestore db;
  const String img = 'https://firebasestorage.googleapis.com/v0/b/x/o/workerDocument%2Fw1%2Ff.jpg?alt=media&token=t';

  Map<String, dynamic> entry(String id, String status, {String front = img}) => {'documentId': id, 'frontImage': front, 'backImage': '', 'status': status};

  final List<DocumentType> types = [DocumentType(id: 'id', title: 'ID card')];

  Map<String, UploadedDocument> uploads(String? status) => status == null ? {} : WorkerVerificationRules.uploadsFrom([entry('id', status)]);

  /// The maps compared by value ([UploadedDocument] has no ==).
  Map<String, Map<String, Map<String, dynamic>>> plain(Map<String, Map<String, UploadedDocument>> m) =>
      m.map((worker, docs) => MapEntry(worker, docs.map((id, d) => MapEntry(id, d.toJson()))));

  Future<void> flush() async {
    for (int i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
  });

  group('the provider\'s own name', () {
    test('verified only when users/{uid}.isDocumentVerify is a real true', () {
      expect(VerifiedRules.documents(User.fromJson({'id': 'p1', 'isDocumentVerify': true}).isDocumentVerify), isTrue);
      expect(VerifiedRules.documents(User.fromJson({'id': 'p1', 'isDocumentVerify': false}).isDocumentVerify), isFalse);
      expect(VerifiedRules.documents(User.fromJson({'id': 'p1'}).isDocumentVerify), isFalse);
      expect(VerifiedRules.documents(User.fromJson({'id': 'p1', 'isDocumentVerify': 'true'}).isDocumentVerify), isFalse);
      // isAutoVerify is never the badge.
      expect(VerifiedRules.documents(User.fromJson({'id': 'p1', 'isAutoVerify': true}).isDocumentVerify), isFalse);
    });

    test('the flag is still never written back by toJson', () {
      expect(User(id: 'p1', isDocumentVerify: true).toJson().containsKey('isDocumentVerify'), isFalse);
    });
  });

  group('workers: the flag and the overall status must both say verified', () {
    WorkerVerificationController list({String? status, bool? flag, bool? verificationOn = true, List<User>? live, bool loading = false, bool failed = false}) {
      final v = WorkerVerificationController();
      v.isLoading.value = loading;
      v.loadFailed.value = failed;
      v.types.value = types;
      v.verificationRequired.value = verificationOn;
      v.uploads.value = {'w1': uploads(status)};
      v.workers.value = live ?? [User(id: 'w1', isDocumentVerify: flag)];
      return v;
    }

    test('each overall status', () {
      final User w = User(id: 'w1', isDocumentVerify: true);
      final verified = list(status: 'approved', flag: true);
      expect(verified.stateOf(w), WorkerOverallStatus.verified);
      expect(verified.verifiedBadgeOf(w), isTrue);

      final pending = list(status: 'uploaded', flag: true);
      expect(pending.stateOf(w), WorkerOverallStatus.pending);
      expect(pending.verifiedBadgeOf(w), isFalse);

      final action = list(status: 'rejected', flag: true);
      expect(action.stateOf(w), WorkerOverallStatus.actionRequired);
      expect(action.verifiedBadgeOf(w), isFalse);

      final none = list(flag: true);
      expect(none.stateOf(w), WorkerOverallStatus.notSubmitted);
      expect(none.verifiedBadgeOf(w), isFalse);
    });

    test('documents approved but the flag false or absent: no badge', () {
      expect(list(status: 'approved', flag: false).verifiedBadgeOf(User(id: 'w1', isDocumentVerify: false)), isFalse);
      expect(list(status: 'approved').verifiedBadgeOf(User(id: 'w1')), isFalse);
    });

    test('verification switched off: the flag decides (the status says Verified too)', () {
      final v = list(flag: true, verificationOn: false);
      expect(v.stateOf(User(id: 'w1', isDocumentVerify: true)), WorkerOverallStatus.verified);
      expect(v.verifiedBadgeOf(User(id: 'w1', isDocumentVerify: true)), isTrue);
      expect(list(flag: false, verificationOn: false).verifiedBadgeOf(User(id: 'w1', isDocumentVerify: false)), isFalse);
    });

    test('the live record wins over the list\'s one-off copy', () {
      final v = list(status: 'approved', live: [User(id: 'w1', isDocumentVerify: true)]);
      expect(v.verifiedBadgeOf(User(id: 'w1', isDocumentVerify: false)), isTrue);
      final lowered = list(status: 'approved', live: [User(id: 'w1', isDocumentVerify: false)]);
      expect(lowered.verifiedBadgeOf(User(id: 'w1', isDocumentVerify: true)), isFalse);
      // Not followed (yet): the copy's own flag.
      final notLive = list(status: 'approved', live: const []);
      expect(notLive.verifiedBadgeOf(User(id: 'w1', isDocumentVerify: true)), isTrue);
    });

    test('the list: never while the types are loading or could not be read', () {
      final User w = User(id: 'w1', isDocumentVerify: true);
      expect(list(status: 'approved', flag: true).verifiedBadgeOf(w), isTrue);
      expect(list(status: 'approved', flag: true, loading: true).verifiedBadgeOf(w), isFalse);
      expect(list(status: 'approved', flag: true, failed: true).verifiedBadgeOf(w), isFalse);
      // No types yet: the status would follow the flag alone.
      final empty = list(flag: true, loading: true)..types.value = [];
      expect(empty.stateOf(w), WorkerOverallStatus.verified);
      expect(empty.verifiedBadgeOf(w), isFalse);
      final unread = list(flag: true, failed: true)..types.value = [];
      expect(unread.verifiedBadgeOf(w), isFalse);
    });

    test('the review screen: never while loading or for another provider\'s worker', () {
      WorkerDocumentReviewController review({String? status, bool? flag, bool loading = false, bool notYours = false, bool typesFailed = false, bool notRecord = false}) {
        final c = WorkerDocumentReviewController('w1');
        c.isLoading.value = loading;
        c.notYourWorker.value = notYours;
        c.typesLoadFailed.value = typesFailed;
        c.notWorkerRecord.value = notRecord;
        c.types.value = types;
        c.verificationRequired.value = true;
        c.uploads.value = uploads(status);
        c.worker.value = User(id: 'w1', isDocumentVerify: flag);
        return c;
      }

      expect(review(status: 'approved', flag: true).verifiedBadge, isTrue);
      expect(review(status: 'uploaded', flag: true).verifiedBadge, isFalse);
      expect(review(status: 'rejected', flag: true).verifiedBadge, isFalse);
      expect(review(flag: true).verifiedBadge, isFalse);
      expect(review(status: 'approved', flag: false).verifiedBadge, isFalse);
      expect(review(status: 'approved', flag: true, loading: true).verifiedBadge, isFalse);
      expect(review(status: 'approved', flag: true, notYours: true).verifiedBadge, isFalse);
      // The required types could not be read: the body is an error, no badge.
      expect(review(status: 'approved', flag: true, typesFailed: true).verifiedBadge, isFalse);
      final unread = review(flag: true, typesFailed: true)..types.value = [];
      expect(unread.state, WorkerOverallStatus.verified);
      expect(unread.verifiedBadge, isFalse);
      expect(review(status: 'approved', flag: true, notRecord: true).verifiedBadge, isFalse);
      final noWorker = review(status: 'approved', flag: true)..worker.value = null;
      expect(noWorker.verifiedBadge, isFalse);
    });

    test('the assign list: only an assignable (status known and verified) worker with the flag', () {
      final a = AssignWorkerController();
      a.refusals.value = <String, WorkerAssignmentRefusal?>{'w1': null, 'w2': WorkerAssignmentRefusal.pendingReview, 'w3': WorkerAssignmentRefusal.rejected};
      expect(a.verifiedBadgeOf(User(id: 'w1', isDocumentVerify: true)), isTrue);
      expect(a.verifiedBadgeOf(User(id: 'w1', isDocumentVerify: false)), isFalse);
      expect(a.verifiedBadgeOf(User(id: 'w1')), isFalse);
      expect(a.verifiedBadgeOf(User(id: 'w2', isDocumentVerify: true)), isFalse);
      expect(a.verifiedBadgeOf(User(id: 'w3', isDocumentVerify: true)), isFalse);
      // Not computed yet (unknown): no badge.
      expect(a.verifiedBadgeOf(User(id: 'w4', isDocumentVerify: true)), isFalse);
    });

    test('the chat header: a verified worker only, never a customer', () {
      expect(ChatController.verifiedWorker(User(id: 'w1', role: 'worker', providerId: 'p1', isDocumentVerify: true)), isTrue);
      expect(ChatController.verifiedWorker(User(id: 'w1', role: 'worker', providerId: 'p1', isDocumentVerify: false)), isFalse);
      expect(ChatController.verifiedWorker(User(id: 'c1', role: 'customer', providerId: 'p1', isDocumentVerify: true)), isFalse);
      expect(ChatController.verifiedWorker(User(id: 'c1', isDocumentVerify: true)), isFalse);
      expect(ChatController.verifiedWorker(null), isFalse);
    });
  });

  group('documents_verify read one document at a time', () {
    final Map<String, Map<String, dynamic>> seeded = {
      'w1': {'id': 'w1', 'type': 'worker', 'documents': [entry('id', 'uploaded'), entry('cv', 'approved')]},
      // Another holder's record reads as no upload, as before.
      'w2': {'id': 'w2', 'type': 'driver', 'documents': [entry('id', 'approved')]},
      // A legacy record without a type is the worker's.
      'w4': {'id': 'w4', 'documents': [entry('id', 'rejected')]},
    };

    Future<void> seed() async {
      for (final e in seeded.entries) {
        await db.collection('documents_verify').doc(e.key).set(e.value);
      }
    }

    test('uploadsStream gives the map the whereIn query gave, then follows every record', () async {
      await seed();
      final List<Map<String, Map<String, UploadedDocument>>> maps = [];
      final sub = WorkerVerificationService.uploadsStream(['w1', 'w2', 'w3', 'w4']).listen(maps.add);
      await flush();
      expect(maps, isNotEmpty);
      // What the query answered: the existing records only, each parsed.
      final expected = {for (final id in ['w1', 'w2', 'w4']) id: WorkerVerificationRules.uploadsFromRecord(seeded[id])};
      expect(plain(maps.last), plain(expected));
      expect(maps.last['w1']!['id']!.status, 'uploaded');
      expect(maps.last['w2'], isEmpty);
      expect(maps.last.containsKey('w3'), isFalse);

      await db.collection('documents_verify').doc('w3').set({'id': 'w3', 'type': 'worker', 'documents': [entry('id', 'uploaded')]});
      await flush();
      expect(maps.last.keys.toSet(), {'w1', 'w2', 'w3', 'w4'});

      await db.collection('documents_verify').doc('w1').update({'documents': [entry('id', 'approved')]});
      await flush();
      expect(maps.last['w1']!.keys.toSet(), {'id'});
      expect(maps.last['w1']!['id']!.status, 'approved');
      await sub.cancel();
    });

    test('uploadsStream: no id gives an empty map; ids that cannot name a document are skipped', () async {
      await seed();
      expect(await WorkerVerificationService.uploadsStream(const []).first, isEmpty);
      final List<Map<String, Map<String, UploadedDocument>>> maps = [];
      final sub = WorkerVerificationService.uploadsStream(['', 'a/b', 'w1', 'w1']).listen(maps.add);
      await flush();
      expect(maps.last.keys.toSet(), {'w1'});
      await sub.cancel();
    });

    test('the assign list\'s records: the same map, more than 30 workers, missing records absent', () async {
      final List<String> ids = [for (int i = 0; i < 35; i++) 'w$i'];
      for (int i = 0; i < 35; i += 2) {
        await db.collection('documents_verify').doc('w$i').set({'id': 'w$i', 'type': 'worker', 'documents': [entry('id', 'uploaded')]});
      }
      final records = await WorkerVerificationService.recordsOf([...ids, '', 'x/y']);
      expect(records.keys.toSet(), {for (int i = 0; i < 35; i += 2) 'w$i'});
      expect(records['w34'], {'id': 'w34', 'type': 'worker', 'documents': [entry('id', 'uploaded')]});
      expect(await WorkerVerificationService.recordsOf(const []), isEmpty);
    });
  });

  group('review() re-reads the required types from the server', () {
    Future<void> seedWorker({required bool flag}) async {
      await db.collection('documents').doc('id').set({'type': 'worker', 'enable': true, 'title': 'ID card'});
      // Added by the admin after the screen loaded its list.
      await db.collection('documents').doc('cv').set({'type': 'worker', 'enable': true, 'title': 'CV'});
      await db.collection('documents').doc('drv').set({'type': 'driver', 'enable': true, 'title': 'Licence'});
      await db.collection('documents').doc('off').set({'type': 'worker', 'enable': false, 'title': 'Old'});
      await db.collection(WORKERS).doc('w1').set({'id': 'w1', 'providerId': 'p1', 'isDocumentVerify': flag});
      await db.collection('documents_verify').doc('w1').set({'id': 'w1', 'type': 'worker', 'documents': [entry('id', 'uploaded')]});
    }

    setUp(() => MyAppState.currentUser = User(id: 'p1', firstName: 'Paul'));
    tearDown(() => MyAppState.currentUser = null);

    test('the plan gets the server\'s required types, not the screen\'s', () async {
      await seedWorker(flag: false);
      List<String> seen = const [];
      final result = await WorkerVerificationService.review(
        workerId: 'w1',
        action: WorkerReviewAction.approve,
        plan: (serverTypes, stored, flag, reviewerId, at) {
          seen = serverTypes.map((t) => t.id).toList();
          return WorkerVerificationRules.approve(types: serverTypes, stored: stored, documentId: 'id', reviewerId: reviewerId, at: at, currentFlag: flag);
        },
      );
      await flush();
      expect(result.ok, isTrue);
      expect(seen.toSet(), {'id', 'cv'});
      expect(result.outcome.missing.map((t) => t.id).toList(), ['cv']);
      expect((await db.collection(WORKERS).doc('w1').get()).data()!['isDocumentVerify'], isFalse);
    });

    test('a stale list on the review screen cannot keep a worker verified', () async {
      await seedWorker(flag: true);
      final c = WorkerDocumentReviewController('w1');
      // The screen's cached list still has only the ID card.
      c.types.value = types;
      // With that list alone the flag would stay true.
      expect(
        WorkerVerificationRules.approve(types: types, stored: [entry('id', 'uploaded')], documentId: 'id', reviewerId: 'p1', at: Timestamp.now(), currentFlag: true).setVerified,
        isNull,
      );
      final result = await c.approve(types.single);
      await flush();
      expect(result.ok, isTrue);
      expect(result.outcome.setVerified, isFalse);
      final record = (await db.collection('documents_verify').doc('w1').get()).data()!;
      expect((record['documents'] as List).single['status'], 'approved');
      expect((await db.collection(WORKERS).doc('w1').get()).data()!['isDocumentVerify'], isFalse);
    });

    test('every server type approved: the worker becomes verified', () async {
      await seedWorker(flag: false);
      await db.collection('documents').doc('cv').delete();
      final c = WorkerDocumentReviewController('w1');
      c.types.value = [...types, DocumentType(id: 'cv', title: 'CV')];
      final result = await c.approve(types.single);
      await flush();
      expect(result.outcome.setVerified, isTrue);
      expect((await db.collection(WORKERS).doc('w1').get()).data()!['isDocumentVerify'], isTrue);
    });
  });

  group('screens', () {
    // Client point 111 green and F33 grey share the icon: told apart by key.
    final Finder green = find.byKey(const ValueKey('verified-badge'));
    final Finder grey = find.byKey(const ValueKey('unverified-badge'));
    Widget host(Widget home) => ChangeNotifierProvider(
          create: (_) => DarkThemeProvider(),
          child: GetMaterialApp(
            debugShowCheckedModeBanner: false,
            theme: DsTheme.light(),
            translationsKeys: const {'en_US': enUS},
            locale: const Locale('en', 'US'),
            builder: EasyLoading.init(),
            home: home,
          ),
        );

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> phone(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      // The worker form shows the salary in the region currency (a global the app loads at start).
      currencyData = CurrencyModel(code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
      addTearDown(() => currencyData = null);
    }

    testWidgets('worker edit screen: the name with the badge and a Documents entry', (tester) async {
      await phone(tester);
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const AddOrUpdateWorkerScreen(), arguments: {'User': User(id: 'w1', firstName: 'Sam', lastName: 'Painter', isDocumentVerify: true), 'verified': true});
      await settle(tester);
      expect(find.textContaining('Sam Painter'), findsOneWidget);
      expect(find.byIcon(Icons.verified), findsOneWidget);
      expect(find.text('Documents'), findsOneWidget);
      await tester.tap(find.text('Documents'));
      await settle(tester);
      expect(find.byType(WorkerDocumentReviewScreen), findsOneWidget);
    });

    testWidgets('worker edit screen: back from Documents, the badge follows the review (lowered)', (tester) async {
      await phone(tester);
      // The provider rejected a document there: the flag is now false.
      await db.collection(WORKERS).doc('w1').set({'id': 'w1', 'firstName': 'Sam', 'lastName': 'Painter', 'isDocumentVerify': false});
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const AddOrUpdateWorkerScreen(), arguments: {'User': User(id: 'w1', firstName: 'Sam', lastName: 'Painter', isDocumentVerify: true), 'verified': true});
      await settle(tester);
      expect(find.byIcon(Icons.verified), findsOneWidget);
      await tester.tap(find.text('Documents'));
      await settle(tester);
      Get.back();
      await settle(tester);
      expect(find.byType(WorkerDocumentReviewScreen), findsNothing);
      expect(find.textContaining('Sam Painter'), findsOneWidget);
      expect(green, findsNothing);
      expect(grey, findsOneWidget, reason: 'F33: known and not verified');
    });

    testWidgets('worker edit screen: back from Documents, the badge follows the review (raised)', (tester) async {
      await phone(tester);
      // Every required document approved there: the flag is now true.
      await db.collection(Setting).doc(WorkerVerificationRules.settingsDocument).set({WorkerVerificationRules.settingsField: true});
      await db.collection('documents').doc('id').set({'type': 'worker', 'enable': true, 'title': 'ID card'});
      await db.collection(WORKERS).doc('w1').set({'id': 'w1', 'firstName': 'Sam', 'lastName': 'Painter', 'isDocumentVerify': true});
      await db.collection('documents_verify').doc('w1').set({'id': 'w1', 'type': 'worker', 'documents': [entry('id', 'approved')]});
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const AddOrUpdateWorkerScreen(), arguments: {'User': User(id: 'w1', firstName: 'Sam', lastName: 'Painter', isDocumentVerify: false), 'verified': false});
      await settle(tester);
      expect(green, findsNothing);
      expect(grey, findsOneWidget);
      await tester.tap(find.text('Documents'));
      await settle(tester);
      Get.back();
      await settle(tester);
      expect(find.byType(WorkerDocumentReviewScreen), findsNothing);
      expect(green, findsOneWidget);
      expect(grey, findsNothing);
    });

    testWidgets('worker edit screen: the list says not verified, so no badge even with the flag', (tester) async {
      await phone(tester);
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const AddOrUpdateWorkerScreen(), arguments: {'User': User(id: 'w1', firstName: 'Sam', lastName: 'Painter', isDocumentVerify: true), 'verified': false});
      await settle(tester);
      expect(find.textContaining('Sam Painter'), findsOneWidget);
      expect(green, findsNothing);
      expect(grey, findsOneWidget);
    });

    testWidgets('adding a worker: no name row, no Documents entry', (tester) async {
      await phone(tester);
      await tester.pumpWidget(host(const Scaffold(body: SizedBox())));
      Get.to(() => const AddOrUpdateWorkerScreen());
      await settle(tester);
      expect(find.text('Documents'), findsNothing);
      expect(find.byIcon(Icons.verified), findsNothing);
    });

    Map<String, dynamic> job() => {
          'id': 'b1',
          'status': 'Order Ongoing',
          'createdAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
          'quantity': 1,
          'provider': {'id': 's1', 'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Hourly', 'author': 'p1'},
          'payment_method': '',
          'paymentStatus': true,
          TaskJob.hasTasks: true,
          TaskJob.taskPayment: TaskJob.payPerTask,
          TaskJob.tasksTotal: 300.0,
          TaskJob.tasksCount: 2,
          TaskJob.tasksDone: 0,
          TaskJob.tasksPaid: 0.0,
        };

    testWidgets('task chips: the badge after a verified worker only, from the one cached read', (tester) async {
      await phone(tester);
      final ref = db.collection('provider_orders').doc('b1');
      await ref.set(job());
      await ref.collection(TaskJob.tasks).doc('a').set(const BookingTask(id: 'a', title: 'Walls', price: 100, workerId: 'vt-yes').toJson());
      await ref.collection(TaskJob.tasks).doc('b').set(const BookingTask(id: 'b', title: 'Doors', price: 200, order: 1, workerId: 'vt-no').toJson());
      await db.collection(WORKERS).doc('vt-yes').set({'id': 'vt-yes', 'firstName': 'Vera', 'lastName': 'Verified', 'isDocumentVerify': true});
      await db.collection(WORKERS).doc('vt-no').set({'id': 'vt-no', 'firstName': 'Nico', 'lastName': 'Pending', 'isDocumentVerify': false});
      await tester.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: TaskJobSection(order: OnProviderOrderModel.fromJson(job()))))));
      await settle(tester);
      expect(find.text('Vera Verified'), findsOneWidget);
      expect(find.text('Nico Pending'), findsOneWidget);
      expect(green, findsOneWidget);
      expect(grey, findsOneWidget, reason: 'F33: Nico is not verified');
      expect(await TaskJobService.workerName('vt-yes'), 'Vera Verified');
      expect((await TaskJobService.worker('vt-no'))?.isDocumentVerify, isFalse);
    });
  });
}
