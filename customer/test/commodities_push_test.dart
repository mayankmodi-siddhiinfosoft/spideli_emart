import 'package:customer/utils/customer_notification_record.dart';
import 'package:customer/utils/push_tap.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Commodities' notices (APP-SPEC-CO-COMMODITIES section 3.7; design
/// .qa/specs/COMMODITIES-DESIGN.md D11): a tap on a deal's notice opens My
/// deals, on a post's notice the post, else the list it belongs to; the
/// server saves every one of them itself, so the app never records a second
/// copy. The payload is not trusted: an id holding a '/' is no id.
void main() {
  const List<String> types = ['com_item_published', 'com_item_refused', 'com_item_status', 'com_deal_to_pay', 'com_deal_paid', 'com_new_interest'];

  group('where a tap goes (D11)', () {
    test('a deal id opens My deals, else a post id the post', () {
      for (final String type in types) {
        expect(PushTap.targetOf({'type': type, 'dealId': 'cmdd_1', 'itemId': 'cmi_1'}), PushTapTarget.commoditiesDeals, reason: type);
        expect(PushTap.targetOf({'type': type, 'itemId': 'cmi_1'}), PushTapTarget.commoditiesItem, reason: type);
      }
    });

    test('without a usable id: My deals for a deal\'s notice, My posts for a post\'s', () {
      final Map<String, PushTapTarget?> lists = {
        for (final String type in types) type: PushTap.targetOf({'type': type, 'itemId': 'a/b', 'dealId': 'null'}),
      };
      expect(lists, {
        'com_item_published': PushTapTarget.commoditiesPosts,
        'com_item_refused': PushTapTarget.commoditiesPosts,
        'com_item_status': PushTapTarget.commoditiesPosts,
        'com_deal_to_pay': PushTapTarget.commoditiesDeals,
        'com_deal_paid': PushTapTarget.commoditiesDeals,
        'com_new_interest': PushTapTarget.commoditiesPosts,
      });
      expect(PushTap.targetOf({'type': 'com_deal_paid', 'dealId': '../users/x'}), PushTapTarget.commoditiesDeals);
      expect(PushTap.targetOf({'type': 'com_item_status', 'itemId': ' cmi_9 '}), PushTapTarget.commoditiesItem, reason: 'trimmed');
    });

    test('checked before the on-demand bookings; other types are left as they were', () {
      expect(PushTap.targetOf({'type': 'com_deal_to_pay', 'event': 'provider_accepted', 'orderId': 'o1', 'dealId': 'cmdd_1'}), PushTapTarget.commoditiesDeals);
      expect(PushTap.targetOf({'type': 'com_unknown', 'itemId': 'cmi_1'}), isNull);
      expect(PushTap.targetOf({'type': 'COM_DEAL_PAID', 'dealId': 'cmdd_1'}), isNull, reason: 'types are matched as the server writes them');
      expect(PushTap.targetOf({'type': 'provider_order', 'orderId': 'o1'}), PushTapTarget.onDemandBooking);
      expect(PushTap.targetOf({'type': 're_rent_late', 'rentId': 'r1'}), PushTapTarget.rent);
      expect(PushTap.targetOf({'itemId': 'cmi_1'}), isNull, reason: 'an id alone opens nothing');
    });

    test('an id from the payload: trimmed, never one holding a slash', () {
      expect(PushTap.docId({'itemId': ' cmi_1 '}, 'itemId'), 'cmi_1');
      expect(PushTap.docId({'itemId': 'com_items/cmi_1'}, 'itemId'), '');
      expect(PushTap.docId({'itemId': null}, 'itemId'), '');
      expect(PushTap.docId({'itemId': 'null'}, 'itemId'), '');
      expect(PushTap.docId(const {}, 'dealId'), '');
      expect(PushTap.commoditiesTypes, types.toSet());
    });

    test('an id Firestore refuses is no id: the list opens, not a post that cannot load', () {
      for (final String bad in ['.', '..', '__name__', '___x___']) {
        expect(PushTap.isDocId(bad), isFalse, reason: bad);
        expect(PushTap.docId({'itemId': bad}, 'itemId'), '', reason: bad);
        expect(PushTap.targetOf({'type': 'com_item_published', 'itemId': bad}), PushTapTarget.commoditiesPosts, reason: bad);
        expect(PushTap.targetOf({'type': 'com_deal_to_pay', 'dealId': bad, 'itemId': bad}), PushTapTarget.commoditiesDeals, reason: bad);
      }
      for (final String ok in ['cmi_1766000000000_ab12cd', 'cmdd_1', '_x_', '__', '.x', 'a..b', '__x']) {
        expect(PushTap.isDocId(ok), isTrue, reason: ok);
      }
      expect(PushTap.isDocId(''), isFalse);
    });
  });

  group('the server saves the notices (spec 3.7): no second copy', () {
    test('never recorded by the app, with or without a notificationId', () {
      for (final String type in types) {
        expect(CustomerNotificationRecord.needsFallback({'type': type}), isFalse, reason: type);
        expect(CustomerNotificationRecord.needsFallback({'type': type, 'notificationId': 'n1'}), isFalse, reason: type);
      }
    });

    test('other pushes as before: recorded only without a notificationId', () {
      expect(CustomerNotificationRecord.needsFallback({'type': 'restaurant_accepted'}), isTrue);
      expect(CustomerNotificationRecord.needsFallback({'type': 'com_other'}), isTrue);
      expect(CustomerNotificationRecord.needsFallback({'type': 'restaurant_accepted', 'notificationId': 'abc'}), isFalse);
    });
  });
}
