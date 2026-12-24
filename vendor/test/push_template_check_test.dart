// 24 Dec 2026: the Store app never pushes the "setup notification" stub that
// getNotificationContent answers when the admin has no template.

import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/constant/send_notification.dart';
import 'package:vendor/models/notification_model.dart';

void main() {
  test('the stub is no template; a real one with text is', () {
    final NotificationModel stub = NotificationModel(id: '', message: 'Notification setup is pending', subject: 'setup notification', type: '');
    expect(SendNotification.hasTemplate('order_accepted', stub), isFalse);
    expect(SendNotification.hasTemplate('order_accepted', NotificationModel(id: 't1', type: 'order_accepted', subject: 'Accepted', message: 'Your order is accepted.')), isTrue);
    expect(SendNotification.hasTemplate('order_accepted', NotificationModel(id: '', type: 'order_accepted', subject: '', message: 'Your order is accepted.')), isTrue);
    expect(SendNotification.hasTemplate('order_accepted', NotificationModel(id: 't1', type: 'order_accepted', subject: ' ', message: '')), isFalse, reason: 'no text: an empty push');
  });
}
