import 'package:customer/utils/customer_notification_record.dart';
import 'package:customer/utils/push_tap.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Travel's notices (APP-SPEC-TR-TRAVEL 3.6; design
/// .qa/specs/TRAVEL-DESIGN.md T-D10): a tap with a usable `bookingId` opens
/// the ticket, else My bus tickets; checked after Commodities and before the
/// on-demand bookings. The server saves every Travel notice itself, so the
/// app never records a second copy. The payload is not trusted: an id
/// Firestore refuses is no id.
void main() {
  const List<String> types = ['tr_ticket_booked', 'tr_ticket_changed', 'tr_departure_cancelled'];

  group('where a tap goes (T-D10)', () {
    test('a booking id opens the ticket, else My bus tickets', () {
      for (final String type in types) {
        expect(PushTap.targetOf({'type': type, 'bookingId': 'TRV-ABC234'}), PushTapTarget.travelTicket, reason: type);
        expect(PushTap.targetOf({'type': type, 'bookingId': ' TRV-ABC234 '}), PushTapTarget.travelTicket, reason: 'trimmed');
        expect(PushTap.targetOf({'type': type}), PushTapTarget.travelTickets, reason: type);
        expect(PushTap.targetOf({'type': type, 'bookingId': 'null'}), PushTapTarget.travelTickets, reason: type);
      }
      expect(PushTap.docId({'bookingId': ' TRV-ABC234 '}, 'bookingId'), 'TRV-ABC234');
      expect(PushTap.travelTypes, types.toSet());
    });

    test('bad ids: the list, never a ticket that cannot load', () {
      for (final String bad in ['tr_bookings/TRV-ABC234', '../users/x', '.', '..', '__name__', '']) {
        expect(PushTap.targetOf({'type': 'tr_ticket_booked', 'bookingId': bad}), PushTapTarget.travelTickets, reason: bad);
      }
    });

    test('checked before the on-demand bookings; other types are left as they were', () {
      expect(PushTap.targetOf({'type': 'tr_ticket_changed', 'event': 'provider_accepted', 'orderId': 'o1', 'bookingId': 'TRV-ABC234'}), PushTapTarget.travelTicket);
      expect(PushTap.targetOf({'type': 'tr_unknown', 'bookingId': 'TRV-ABC234'}), isNull);
      expect(PushTap.targetOf({'type': 'TR_TICKET_BOOKED', 'bookingId': 'TRV-ABC234'}), isNull, reason: 'types are matched as the server writes them');
      expect(PushTap.targetOf({'bookingId': 'TRV-ABC234'}), isNull, reason: 'an id alone opens nothing');
      expect(PushTap.targetOf({'type': 'com_item_published', 'itemId': 'cmi_1'}), PushTapTarget.commoditiesItem);
      expect(PushTap.targetOf({'type': 'provider_order', 'orderId': 'o1'}), PushTapTarget.onDemandBooking);
      expect(PushTap.targetOf({'type': 're_rent_late', 'rentId': 'r1'}), PushTapTarget.rent);
    });
  });

  group('the server saves the notices (spec 3.6): no second copy', () {
    test('never recorded by the app, with or without a notificationId', () {
      for (final String type in [...types, 'tr_something_new']) {
        expect(CustomerNotificationRecord.needsFallback({'type': type}), isFalse, reason: type);
        expect(CustomerNotificationRecord.needsFallback({'type': type, 'notificationId': 'n1'}), isFalse, reason: type);
      }
    });

    test('other pushes as before: recorded only without a notificationId', () {
      expect(CustomerNotificationRecord.needsFallback({'type': 'restaurant_accepted'}), isTrue);
      expect(CustomerNotificationRecord.needsFallback({'type': 'travel'}), isTrue);
      expect(CustomerNotificationRecord.needsFallback({'type': 'com_item_status'}), isFalse);
      expect(CustomerNotificationRecord.needsFallback({'type': 'restaurant_accepted', 'notificationId': 'abc'}), isFalse);
    });
  });
}
