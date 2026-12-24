import 'package:customer/constant/constant.dart';
import 'package:customer/models/onprovider_order_model.dart';
import 'package:customer/models/provider_serivce_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/on_demand_notifier.dart';
import 'package:customer/service/push_message.dart';
import 'package:customer/service/send_notification.dart';
import 'package:customer/utils/on_demand_push.dart';
import 'package:customer/utils/push_tap.dart';
import 'package:customer/utils/push_template_text.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// ONDEMAND-NOTIFICATIONS: the data every on-demand push carries, and where a
/// tapped one takes the customer.
void main() {
  group('OnDemandPush.payload', () {
    test('carries every contract key as a string, sender customer', () {
      final data = OnDemandPush.payload(
        event: OnDemandPush.bookingPlaced,
        orderId: 'o1',
        status: Constant.orderPlaced,
        serviceId: 's1',
        serviceName: 'Plumbing',
        customerId: 'c1',
        providerId: 'p1',
        workerId: 'w1',
      );
      expect(data, {
        'type': 'provider_order',
        'event': 'booking_placed',
        'orderId': 'o1',
        'status': 'Order Placed',
        'serviceId': 's1',
        'serviceName': 'Plumbing',
        'customerId': 'c1',
        'providerId': 'p1',
        'workerId': 'w1',
        'senderRole': 'customer',
      });
    });

    test('never sends nulls, empty or "null" values', () {
      final data = OnDemandPush.payload(event: OnDemandPush.bookingCancelledByCustomer, orderId: 'o1', status: null, serviceId: '', workerId: 'null', providerId: '  ');
      expect(data.keys, unorderedEquals(['type', 'event', 'orderId', 'senderRole']));
      expect(data.values.every((v) => v.isNotEmpty), isTrue);
    });

    test('goes to the provider app unchanged, on its channel', () {
      final data = OnDemandPush.payload(event: OnDemandPush.bookingPlaced, orderId: 'o1');
      final spec = PushChannels.forRecipient(PushRecipient.provider, kind: OnDemandPush.templateBookingPlaced);
      final sent = PushPayload.stringData(data, type: OnDemandPush.templateBookingPlaced, spec: spec);
      expect(sent['type'], 'provider_order');
      expect(sent['event'], 'booking_placed');
      expect(sent['orderId'], 'o1');
      expect(sent['channelId'], '01');
      expect(PushChannels.forRecipient(PushRecipient.worker).androidChannelId, '01');
    });
  });

  group('OnDemandNotifier.payloadFor', () {
    OnProviderOrderModel order({String? workerId, String status = Constant.orderPlaced}) => OnProviderOrderModel(
      id: 'o1',
      authorID: 'c1',
      status: status,
      workerId: workerId,
      provider: ProviderServiceModel(id: 's1', title: 'Cleaning', author: 'p1'),
    );

    test('booking placed: the booking, its service and the parties', () {
      expect(OnDemandNotifier.payloadFor(order(), OnDemandPush.bookingPlaced), {
        'type': 'provider_order',
        'event': 'booking_placed',
        'orderId': 'o1',
        'status': 'Order Placed',
        'serviceId': 's1',
        'serviceName': 'Cleaning',
        'customerId': 'c1',
        'providerId': 'p1',
        'senderRole': 'customer',
      });
    });

    test('cancelled with a worker: status after the action and the worker id', () {
      final data = OnDemandNotifier.payloadFor(order(workerId: 'w1', status: Constant.orderCancelled), OnDemandPush.bookingCancelledByCustomer);
      expect(data['event'], 'booking_cancelled_by_customer');
      expect(data['status'], 'Order Cancelled');
      expect(data['workerId'], 'w1');
    });

    test('payment events', () {
      expect(OnDemandNotifier.payloadFor(order(), OnDemandPush.bookingPaid)['event'], 'booking_paid');
      expect(OnDemandNotifier.payloadFor(order(), OnDemandPush.extraChargesPaid)['event'], 'extra_charges_paid');
    });
  });

  group('tap target', () {
    test('a booking push with an order id opens that booking', () {
      expect(PushTap.targetOf({'type': 'provider_order', 'orderId': 'o1'}), PushTapTarget.onDemandBooking);
      expect(PushTap.targetOf(OnDemandPush.payload(event: OnDemandPush.serviceCompleted, orderId: 'o1')), PushTapTarget.onDemandBooking);
      expect(OnDemandPush.orderIdOf({'type': 'provider_order', 'orderId': ' o1 '}), 'o1');
    });

    test('every contract event is recognised, by event or by an older sender\'s type', () {
      for (final event in OnDemandPush.events) {
        expect(PushTap.targetOf({'event': event, 'orderId': 'o1'}), PushTapTarget.onDemandBooking, reason: event);
        expect(PushTap.targetOf({'type': event, 'orderId': 'o1'}), PushTapTarget.onDemandBooking, reason: event);
      }
    });

    test('a missing or invalid order id opens the bookings list', () {
      expect(PushTap.targetOf({'type': 'provider_order'}), PushTapTarget.onDemandBookings);
      expect(PushTap.targetOf({'type': 'provider_order', 'orderId': ''}), PushTapTarget.onDemandBookings);
      expect(PushTap.targetOf({'type': 'provider_order', 'orderId': 'null'}), PushTapTarget.onDemandBookings);
      expect(PushTap.targetOf({'type': 'provider_order', 'orderId': 'a/b'}), PushTapTarget.onDemandBookings);
      expect(PushTap.targetOf({'type': 'provider_order', 'orderId': null}), PushTapTarget.onDemandBookings);
      expect(PushTap.targetOf({'event': 'provider_accepted', 'orderId': 7}), PushTapTarget.onDemandBooking);
    });

    test('other pushes are not booking pushes', () {
      expect(PushTap.targetOf({'type': 'order_placed', 'orderId': 'o1'}), isNull);
      expect(PushTap.targetOf({'type': 'restaurant_accepted'}), isNull);
      expect(PushTap.targetOf({'type': 'orderChat', 'chatType': 'provider', 'orderId': 'o1'}), PushTapTarget.providerInbox);
      expect(OnDemandPush.isOnDemand(const {}), isFalse);
    });

    test('only the signed-in customer\'s own booking is opened', () {
      expect(OnDemandPush.isOwnBooking(orderAuthorId: 'c1', uid: 'c1'), isTrue);
      expect(OnDemandPush.isOwnBooking(orderAuthorId: 'c2', uid: 'c1'), isFalse);
      expect(OnDemandPush.isOwnBooking(orderAuthorId: '', uid: ''), isFalse);
      expect(OnDemandPush.isOwnBooking(orderAuthorId: 'c1', uid: null), isFalse);
    });

    test('a booking push is shown in the foreground (title / body)', () {
      final text = PushTap.displayText(title: 'Booking accepted', body: 'Your booking was accepted', data: {'type': 'provider_order', 'orderId': 'o1'});
      expect(text?.title, 'Booking accepted');
      expect(text?.body, 'Your booking was accepted');
    });
  });

  test('every push the customer sends uses its Firestore template', () {
    expect(OnDemandPush.templateFor, {
      'booking_placed': 'booking_placed',
      'booking_cancelled_by_customer': 'service_cancelled',
      'booking_paid': 'booking_paid',
      'extra_charges_paid': 'extra_charges_paid',
      'task_comment': 'task_comment',
    });
  });

  // Client report, 15 Dec 2026: a placeholder "setup notification" reached the
  // provider and the customer for a task. Booking and task pushes carry the
  // template's text only, its placeholders filled: no template, no push.
  group('the text of a booking or task push', () {
    OnProviderOrderModel order() => OnProviderOrderModel(
      id: 'o1',
      authorID: 'c1',
      status: Constant.orderPlaced,
      workerId: 'w1',
      author: UserModel(firstName: 'Amina', lastName: 'Bello'),
      provider: ProviderServiceModel(id: 's1', title: 'Cleaning', author: 'p1', authorName: 'Paul Ngono'),
    );

    test('the placeholders: the same names as the provider and worker apps', () {
      expect(OnDemandNotifier.valuesFor(order()), {
        'bookingId': 'o1',
        'orderId': 'o1',
        'serviceName': 'Cleaning',
        'customerName': 'Amina Bello',
        'providerName': 'Paul Ngono',
      });
      expect(OnDemandNotifier.valuesFor(order(), taskTitle: 'Paint the kitchen')['taskTitle'], 'Paint the kitchen');
      expect(OnDemandPush.values(bookingId: 'o1', customerName: ' ', providerName: 'null')['providerName'], '');
    });

    test('the stub of a template the admin has not created is not a template', () {
      expect(PushTemplateText.isSetUp(type: 'task_comment', templateId: '', templateType: '', subject: 'setup notification', message: 'Notification setup is pending'), isFalse);
      expect(PushTemplateText.isSetUp(type: 'task_comment', templateId: 't1', templateType: 'task_comment', subject: '', message: ''), isFalse);
      expect(PushTemplateText.isSetUp(type: 'task_comment', templateId: 't1', templateType: 'task_comment', subject: 'New comment', message: ''), isTrue);
    });

    const String providerToken = 'fcm-token-of-the-provider-0123456789-abcdefghijklmnop';
    const String workerToken = 'fcm-token-of-the-worker-0123456789-abcdefghijklmnopqr';
    late FakeFirebaseFirestore db;
    final List<http.Request> sent = [];
    setUp(() {
      db = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = db;
      sent.clear();
      // A push that gets past the template check goes on to download the
      // service-account key: a request the test sees (no Firebase app here).
      Constant.senderId = 'spideli-870b0';
      Constant.jsonNotificationFileURL = 'https://example.invalid/key.json';
    });
    tearDown(() {
      Constant.senderId = '';
      Constant.jsonNotificationFileURL = '';
    });

    Future<bool> push(String type) {
      return http.runWithClient(
        () => SendNotification.sendFcmMessage(type, providerToken, {'type': 'provider_order'}, recipient: PushRecipient.provider, placeholders: OnDemandNotifier.valuesFor(order()), requireTemplate: true),
        () => MockClient((request) async {
          sent.add(request);
          return http.Response('{}', 500);
        }),
      );
    }

    test('no template: nothing is sent, never the placeholder', () async {
      expect(await push('task_comment'), isFalse);
      expect(sent, isEmpty);
    });

    test('24 Dec 2026: no template, no push for every other type too (store order, table booking, parcel, Finance)', () async {
      for (final String type in const ['order_placed', 'dinein_placed', 'transfer_received', 'parcel_order_placed']) {
        final bool result = await http.runWithClient(
          () => SendNotification.sendFcmMessage(type, providerToken, {'orderId': 'o1'}, recipient: PushRecipient.store),
          () => MockClient((request) async {
            sent.add(request);
            return http.Response('{}', 500);
          }),
        );
        expect(result, isFalse, reason: type);
      }
      expect(sent, isEmpty, reason: 'never the "setup notification" stub');
    });

    test('with a template the push goes out (what the test above would see)', () async {
      await db.collection('dynamic_notification').doc('t1').set({'id': 't1', 'type': 'task_comment', 'subject': 'New comment', 'message': 'On "{taskTitle}".'});
      await push('task_comment');
      expect(sent.map((r) => r.url.toString()), ['https://example.invalid/key.json']);
    });

    group('what the booking and task pushes are given', () {
      final List<Map<String, Object?>> calls = [];
      late Future<bool> Function(String, String, Map<String, dynamic>?, {PushRecipient? recipient, Map<String, String>? placeholders, bool requireTemplate}) realSend;
      setUp(() async {
        calls.clear();
        realSend = OnDemandNotifier.sendPush;
        OnDemandNotifier.sendPush = (type, token, payload, {recipient, placeholders, requireTemplate = false}) async {
          calls.add({'type': type, 'token': token, 'to': recipient, 'values': placeholders, 'requireTemplate': requireTemplate});
          return true;
        };
        await db.collection('users').doc('p1').set({'id': 'p1', 'fcmToken': providerToken});
        await db.collection('providers_workers').doc('w1').set({'id': 'w1', 'fcmToken': workerToken});
      });
      tearDown(() => OnDemandNotifier.sendPush = realSend);

      test("a comment on a task: the provider and the task's worker, each with the task, a template required", () async {
        await OnDemandNotifier.taskComment(order(), taskWorkerId: 'w1', taskTitle: 'Paint the kitchen');
        final Map<String, String> values = OnDemandNotifier.valuesFor(order(), taskTitle: 'Paint the kitchen');
        expect(calls, [
          {'type': 'task_comment', 'token': providerToken, 'to': PushRecipient.provider, 'values': values, 'requireTemplate': true},
          {'type': 'task_comment', 'token': workerToken, 'to': PushRecipient.worker, 'values': values, 'requireTemplate': true},
        ]);
      });

      test('a new booking: the provider, with the booking, a template required', () async {
        await OnDemandNotifier.bookingPlaced(order());
        expect(calls, [
          {'type': 'booking_placed', 'token': providerToken, 'to': PushRecipient.provider, 'values': OnDemandNotifier.valuesFor(order()), 'requireTemplate': true},
        ]);
      });
    });
  });
}
