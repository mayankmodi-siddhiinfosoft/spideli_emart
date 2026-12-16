// Spec F52: whether checkout asks for the Attached Document. It was decided
// by the section's service code OR by its service's English name
// (`serviceType`), which the admin can rename: a section of another kind
// took the attachment step when its service was called "Ecommerce Service"
// or "Multivendor Delivery Service". The code (`serviceTypeFlag`) now
// decides; the name only for a section saved without a code.
// (lib/utils/order_attachment.dart is the same file in the store app.)
import 'package:customer/models/section_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/order_attachment.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

AttachmentMode _mode(Map<String, dynamic> section) => OrderAttachmentRules.modeOf(section);

void main() {
  group('a section saved with its service code', () {
    test('the code decides, whatever the service is called', () {
      expect(_mode({'serviceTypeFlag': 'ecommerce-service', 'serviceType': 'Pharmacie en ligne', 'orderAttachment': 'required'}), AttachmentMode.required);
      expect(_mode({'serviceTypeFlag': 'delivery-service', 'serviceType': 'Food Delivery'}), AttachmentMode.optional);
      expect(_mode({'serviceTypeFlag': 'delivery-service', 'serviceType': 'Multivendor Delivery Service', 'orderAttachment': 'off'}), AttachmentMode.off);
    });

    test('another kind of section never asks, even when its service is called like one that does', () {
      expect(_mode({'serviceTypeFlag': 'parcel_delivery', 'serviceType': 'Ecommerce Service', 'orderAttachment': 'required'}), AttachmentMode.off);
      expect(_mode({'serviceTypeFlag': 'cab-service', 'serviceType': 'Multivendor Delivery Service'}), AttachmentMode.off);
      expect(_mode({'serviceTypeFlag': 'ondemand-service', 'serviceType': ' ecommerce service ', 'orderAttachment': 'optional'}), AttachmentMode.off);
      expect(OrderAttachmentRules.takesOne(serviceTypeFlag: 'rental-service', serviceType: 'Ecommerce Service'), isFalse);
    });

    test('the code is read without its spaces, in any case', () {
      expect(_mode({'serviceTypeFlag': ' Ecommerce-Service ', 'orderAttachment': 'required'}), AttachmentMode.required);
      expect(_mode({'serviceTypeFlag': 'DELIVERY-SERVICE', 'serviceType': 'Multivendor Delivery Service'}), AttachmentMode.optional);
    });
  });

  group('a section saved without a code: its service name, as before', () {
    test('missing, empty or not text', () {
      expect(_mode({'serviceType': 'Ecommerce Service', 'orderAttachment': 'required'}), AttachmentMode.required);
      expect(_mode({'serviceType': 'Multivendor Delivery Service'}), AttachmentMode.optional);
      expect(_mode({'serviceTypeFlag': '', 'serviceType': ' multivendor delivery service '}), AttachmentMode.optional);
      expect(_mode({'serviceTypeFlag': '  ', 'serviceType': 'Ecommerce Service', 'orderAttachment': 'off'}), AttachmentMode.off);
      expect(_mode({'serviceTypeFlag': null, 'serviceType': 'Cab Service', 'orderAttachment': 'required'}), AttachmentMode.off);
      expect(_mode({'serviceTypeFlag': 42, 'serviceType': 'Ecommerce Service'}), AttachmentMode.optional);
      expect(_mode(const {}), AttachmentMode.off);
    });

    test('the same through the section model (the cart\'s last known section)', () {
      final SectionModel old = SectionModel.fromJson({'id': 's_old', 'serviceType': 'Ecommerce Service', 'orderAttachment': 'required'});
      expect(old.serviceTypeFlag, '');
      expect(_mode(old.toJson()), AttachmentMode.required);
      final SectionModel parcel = SectionModel.fromJson({'id': 's_parcel', 'serviceTypeFlag': 'parcel_delivery', 'serviceType': 'Ecommerce Service', 'orderAttachment': 'required'});
      expect(_mode(parcel.toJson()), AttachmentMode.off);
    });
  });

  test('the cart reads each section as saved', () async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    await db.doc('sections/rental').set({'serviceTypeFlag': 'rental-service', 'serviceType': 'Ecommerce Service', 'orderAttachment': 'required'});
    await db.doc('sections/pharmacy').set({'serviceTypeFlag': 'ecommerce-service', 'serviceType': 'Pharmacy', 'orderAttachment': 'required'});
    await db.doc('sections/old').set({'serviceType': 'Multivendor Delivery Service'});
    expect(await FireStoreUtils.getSectionAttachmentMode('rental'), AttachmentMode.off);
    expect(await FireStoreUtils.getSectionAttachmentMode('pharmacy'), AttachmentMode.required);
    expect(await FireStoreUtils.getSectionAttachmentMode('old'), AttachmentMode.optional);
  });
}
