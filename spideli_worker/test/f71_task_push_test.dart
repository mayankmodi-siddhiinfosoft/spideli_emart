import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/lang/app_en.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/currency_model.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/model/provider_service_model.dart';
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/services/push_message.dart';
import 'package:spideliworker/services/send_notification.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:spideliworker/ui/booking_list/job_actions.dart';
import 'package:spideliworker/ui/booking_list/task_detail_screen.dart';
import 'package:spideliworker/ui/booking_list/task_job_section.dart';
import 'package:spideliworker/utils/dark_theme_provider.dart';
import 'package:spideliworker/utils/task_job_rules.dart';
import 'package:spideliworker/utils/transaction_guard.dart';
import 'package:spideliworker/widgets/order_ui.dart';

/// Client point 71 (23 Dec 2026): a worker starting or completing a task sent
/// "configurer les notifications / La configuration des notifications est en
/// attente" to the provider and the customer. Each task event now has its own
/// template, names the task, the booking number and (completed) the price,
/// never reaches the worker who acted, and opens the job's Tasks section.
void main() {
  /// A real booking id is a 20-character Firestore id; the apps show its last 8.
  const String bookingId = 'AbCdEfGhIjKlMnOpQrSt';
  const String customerToken = 'fcm-token-of-the-customer-0123456789-abcdefghijklmnopqrstuvwxyz';
  const String providerToken = 'fcm-token-of-the-provider-0123456789-abcdefghijklmnopqrstuvwxyz';
  const String otherWorkerToken = 'fcm-token-of-another-worker-0123456789-abcdefghijklmnopqrstuvw';

  OnProviderOrderModel order({String id = bookingId, String? workerId = 'w1'}) => OnProviderOrderModel(
        id: id,
        authorID: 'c1',
        status: 'Order Ongoing',
        workerId: workerId,
        provider: ProviderServiceModel(id: 's1', title: 'Home painting', author: 'p1', authorName: 'Paul Ngono'),
        author: User(firstName: 'Amina', lastName: 'Bello'),
      );

  late FakeFirebaseFirestore db;
  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.firestore = db;
    currencyData = CurrencyModel(symbol: 'FCFA', decimal: 0, symbolatright: true);
    await db.collection('users').doc('c1').set({'id': 'c1', 'fcmToken': customerToken});
    await db.collection('users').doc('p1').set({'id': 'p1', 'fcmToken': providerToken});
    await db.collection('providers_workers').doc('w3').set({'id': 'w3', 'fcmToken': otherWorkerToken});
  });
  tearDown(() => currencyData = null);

  group('who is told, and what with', () {
    final List<Map<String, Object?>> calls = [];
    late Future<bool> Function(String, String, Map<String, dynamic>?, {PushRecipient recipient, String? customerId, Map<String, String> values}) realSend;
    late String? Function() realWorker;
    setUp(() {
      calls.clear();
      realSend = JobActions.sendPush;
      realWorker = JobActions.signedInWorkerId;
      JobActions.signedInWorkerId = () => 'w1';
      JobActions.sendPush = (type, token, payload, {recipient = PushRecipient.customer, customerId, values = const {}}) async {
        calls.add({'type': type, 'token': token, 'to': recipient, 'event': payload?['event'], 'values': values});
        return true;
      };
    });
    tearDown(() {
      JobActions.sendPush = realSend;
      JobActions.signedInWorkerId = realWorker;
    });

    Future<void> settle() async {
      for (int i = 0; i < 30; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('a worker starting a task tells the customer and the provider, not the worker', () async {
      JobActions.notifyTask(order(), OnDemandEvent.taskStarted, toProvider: true, taskTitle: 'Paint the kitchen', taskPrice: 12000);
      await settle();
      expect(calls.map((c) => c['to']), [PushRecipient.customer, PushRecipient.provider]);
      expect(calls.map((c) => c['token']), [customerToken, providerToken]);
      expect(calls.map((c) => c['type']).toSet(), {'task_started'}, reason: 'the template of the same name');
      expect(calls.map((c) => c['event']).toSet(), {'task_started'});
      expect(OnDemandEvent.taskStarted, TaskJob.eventTaskStarted);
    });

    test('task_done carries the title, the booking number the apps show and the price', () async {
      JobActions.notifyTask(order(), OnDemandEvent.taskDone, toProvider: true, taskTitle: 'Paint the kitchen', taskPrice: 12000);
      await settle();
      expect(calls, hasLength(2));
      for (final Map<String, Object?> call in calls) {
        final Map<String, String> values = call['values'] as Map<String, String>;
        expect(values['taskTitle'], 'Paint the kitchen');
        expect('#${values['bookingId']}', shortBookingId(bookingId), reason: 'the number on the Booking ID line');
        expect(values['orderId'], bookingId);
        expect(values['taskPrice'], '12000 FCFA');
      }
    });

    test("a comment tells the task's other worker too, never the worker who wrote it", () async {
      JobActions.notifyTask(order(), OnDemandEvent.taskComment, toProvider: true, taskTitle: 'Walls', taskWorkerId: 'w3');
      await settle();
      expect(calls.map((c) => c['to']), [PushRecipient.customer, PushRecipient.provider, PushRecipient.worker]);
      expect(calls.last['token'], otherWorkerToken);

      calls.clear();
      // Their own task, or one without a worker on their own job: no worker push.
      JobActions.notifyTask(order(), OnDemandEvent.taskComment, toProvider: true, taskTitle: 'Walls', taskWorkerId: 'w1');
      JobActions.notifyTask(order(), OnDemandEvent.taskComment, toProvider: true, taskTitle: 'Walls');
      await settle();
      expect(calls.map((c) => c['to']).where((to) => to == PushRecipient.worker), isEmpty);
    });

    testWidgets('"Start task" on the task screen sends task_started, after the write', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      SharedPreferences.setMockInitialValues({});
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      TransactionGuard.uid = () => 'w1';
      final Future<bool> Function() realProbe = NetworkMonitor.probe;
      NetworkMonitor.probe = () async => true;
      addTearDown(() => NetworkMonitor.probe = realProbe);
      MyAppState.currentUser = User(id: 'w1');
      addTearDown(() => MyAppState.currentUser = null);
      final Map<String, dynamic> job = {
        'id': 'b1',
        'status': 'Order Ongoing',
        'workerId': 'w1',
        'authorID': 'c1',
        'quantity': 1,
        'provider': {'id': 's1', 'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Hourly', 'author': 'p1', 'reviewsCount': 0, 'reviewsSum': 0},
        TaskJob.hasTasks: true,
        TaskJob.taskPayment: TaskJob.payAtEnd,
        TaskJob.tasksTotal: 100.0,
        TaskJob.tasksCount: 1,
      };
      await tester.runAsync(() async {
        await db.collection('provider_orders').doc('b1').set(job);
        await db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('a').set(const BookingTask(id: 'a', title: 'Walls', price: 100).toJson());
      });
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => DarkThemeProvider(),
        child: GetMaterialApp(theme: DsTheme.light(), translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), home: TaskDetailScreen(order: OnProviderOrderModel.fromJson(job), taskId: 'a')),
      ));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(calls, isEmpty);
      await tester.tap(find.text('Start task'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      final DocumentSnapshot<Map<String, dynamic>> task = await tester.runAsync(() => db.collection('provider_orders').doc('b1').collection(TaskJob.tasks).doc('a').get()) as DocumentSnapshot<Map<String, dynamic>>;
      expect(task.data()!['status'], BookingTask.inProgress);
      expect(calls.map((c) => '${c['type']} -> ${c['to']}'), ['task_started -> ${PushRecipient.customer}', 'task_started -> ${PushRecipient.provider}']);
      final Map<String, String> values = calls.first['values'] as Map<String, String>;
      expect(values['taskTitle'], 'Walls');
      expect(values['taskPrice'], '100 FCFA');
    });
  });

  // The text comes only from the admin's template: none, no push (never the
  // "La configuration des notifications est en attente" stub).
  group('the template', () {
    final List<http.Request> sent = [];
    setUp(() {
      sent.clear();
      // A push that passes the template check downloads the service-account
      // key next: a request the test sees (no Firebase app here).
      senderId = 'spideli-870b0';
      jsonNotificationFileURL = 'https://example.invalid/key.json';
    });
    tearDown(() {
      senderId = '';
      jsonNotificationFileURL = '';
    });

    Future<bool> push(String type, String token, {PushRecipient recipient = PushRecipient.customer, String? customerId, Map<String, String> values = const {}}) => http.runWithClient(
          () => SendNotification.sendFcmMessage(type, token, JobActions.pushData(order(), type), recipient: recipient, customerId: customerId, values: values),
          () => MockClient((request) async {
            sent.add(request);
            return http.Response('{}', 500);
          }),
        );

    Future<List<Map<String, dynamic>>> records() async => [for (final d in (await db.collection('users').doc('c1').collection('notifications').get()).docs) d.data()];

    Future<void> template(String type, String subject, String message) => db.collection('dynamic_notification').doc('t-$type').set({'id': 't-$type', 'type': type, 'subject': subject, 'message': message});

    test('task_started without its template: nothing to anyone, nothing recorded; with it, the push goes out', () async {
      expect(await push('task_started', customerToken, customerId: 'c1'), isFalse);
      expect(await push('task_started', providerToken, recipient: PushRecipient.provider), isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(sent, isEmpty);
      expect(await records(), isEmpty);

      await template('task_started', 'Task started', 'Task started: {taskTitle} – booking #{bookingId}');
      await push('task_started', providerToken, recipient: PushRecipient.provider, values: JobActions.pushValues(order(), taskTitle: 'Walls'));
      expect(sent.map((r) => r.url.toString()), ['https://example.invalid/key.json']);
    });

    test("task_done: the customer's text names the task, the booking number and the price", () async {
      await template('task_done', 'Task completed', 'Task completed: {taskTitle} – booking #{bookingId} ({taskPrice})');
      // No usable token: only the Notification Center entry, the push's text.
      await push('task_done', '', customerId: 'c1', values: JobActions.pushValues(order(), taskTitle: 'Paint the kitchen', taskPrice: 12000));
      await Future<void>.delayed(Duration.zero);
      final Map<String, dynamic> record = (await records()).single;
      expect(record['title'], 'Task completed');
      expect(record['body'], 'Task completed: Paint the kitchen – booking #MnOpQrSt (12000 FCFA)');
    });
  });

  group('a received task push', () {
    test('task_started is an on-demand push that opens the job, at its Tasks section', () {
      final Map<String, String> data = JobActions.pushData(order(id: 'b1'), OnDemandEvent.taskStarted);
      expect(data['event'], 'task_started');
      expect(pushRouteFor(data), PushRoute.booking);
      expect(pushRouteFor({'type': 'task_started', 'orderId': 'b1'}), PushRoute.booking);
      expect(isTaskPush(data), isTrue);
      expect(isTaskPush(JobActions.pushData(order(id: 'b1'), OnDemandEvent.serviceCompleted)), isFalse);
      for (final String event in const ['task_added', 'task_started', 'task_done', 'task_comment', 'task_payment_due']) {
        expect(isTaskPush({'type': 'provider_order', 'event': event, 'orderId': 'b1'}), isTrue, reason: event);
        expect(OnDemandEvent.all, contains(event));
      }
    });

    test("a worker who does a task on another worker's job opens the job, not the job list", () {
      expect(jobTapTarget(orderId: 'b1', orderExists: true, orderWorkerId: 'w2', currentWorkerId: 'w1', doesATask: true), JobTapTarget.details);
      expect(jobTapTarget(orderId: 'b1', orderExists: true, orderWorkerId: 'w2', currentWorkerId: 'w1'), JobTapTarget.jobList, reason: 'reassigned, no task of theirs');
    });
  });

  group('the Tasks section of a job opened from a task push', () {
    Future<double> scrolledTo(WidgetTester tester, {required bool focus}) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
      MyAppState.currentUser = User(id: 'w1');
      addTearDown(() => MyAppState.currentUser = null);
      final ScrollController scroll = ScrollController();
      final OnProviderOrderModel job = OnProviderOrderModel.fromJson({
        'id': 'b1',
        'status': 'Order Ongoing',
        'workerId': 'w1',
        'quantity': 1,
        'provider': {'id': 's1', 'title': 'Painting', 'price': '100', 'disPrice': '0', 'priceUnit': 'Hourly', 'author': 'p1', 'reviewsCount': 0, 'reviewsSum': 0},
        TaskJob.hasTasks: true,
        TaskJob.tasksCount: 1,
      });
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => DarkThemeProvider(),
        child: GetMaterialApp(
          theme: DsTheme.light(),
          translationsKeys: const {'en_US': enUS},
          locale: const Locale('en', 'US'),
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              // The cards above the section on the job screen.
              child: Column(children: [const SizedBox(height: 1500), TaskJobSection(order: job, focus: focus), const SizedBox(height: 1500)]),
            ),
          ),
        ),
      ));
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return scroll.offset;
    }

    testWidgets('it scrolls into view', (tester) async {
      expect(await scrolledTo(tester, focus: true), greaterThan(1000));
      expect(tester.getTopLeft(find.text('Tasks').first).dy, lessThan(844));
    });

    testWidgets('a job opened otherwise stays at the top', (tester) async {
      expect(await scrolledTo(tester, focus: false), 0);
    });
  });
}
