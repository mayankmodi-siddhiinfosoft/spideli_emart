import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/cart_controller.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The cart's bill: the total starts at 0 while it is worked out, and a wallet
/// order at 0 takes no money, so a bill that fails must never be paid.
void main() {
  late FakeFirebaseFirestore db;

  CartController cart({bool withAddress = true, DeliveryCharge? storeCharge}) {
    final CartController controller = CartController();
    controller.selectedFoodType.value = 'Delivery';
    controller.selectedPaymentMethod.value = 'wallet';
    controller.vendorModel.value = VendorModel(id: 'v1', latitude: 4.05, longitude: 9.7, deliveryCharge: storeCharge);
    controller.userModel.value = UserModel(id: 'u1', walletAmount: 100000);
    if (withAddress) controller.selectedAddress.value = ShippingAddress(location: UserLocation(latitude: 4.05, longitude: 9.7));
    return controller;
  }

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    Constant.sectionConstantModel = SectionModel(id: 's1');
    cartItem.clear();
    cartItem.add(CartProductModel(id: 'p1', name: 'Rice', price: '1100', discountPrice: '0', quantity: 2, extrasPrice: '0'));
  });

  tearDown(cartItem.clear);

  test('a store with no delivery setup still has its bill: the products, no delivery', () async {
    final CartController controller = cart();
    await controller.calculatePrice();
    expect(controller.billWorkedOut, isTrue);
    expect(controller.deliveryCharges.value, 0);
    expect(controller.totalAmount.value, 2200);
  });

  test('a store\'s delivery setup is charged as ever', () async {
    final CartController controller = cart(storeCharge: DeliveryCharge(minimumDeliveryChargesWithinKm: 5, minimumDeliveryCharges: 500, deliveryChargesPerKm: 100, vendorCanModify: true));
    await controller.calculatePrice();
    expect(controller.deliveryCharges.value, 500);
    expect(controller.totalAmount.value, 2700);
  });

  test('a delivery past the minimum distance never costs less than the minimum delivery charge', () async {
    // 500 up to 5 km, then 50 per km: a 5.56 km delivery used to cost 278.
    final CartController controller = cart(storeCharge: DeliveryCharge(minimumDeliveryChargesWithinKm: 5, minimumDeliveryCharges: 500, deliveryChargesPerKm: 50, vendorCanModify: true));
    controller.selectedAddress.value = ShippingAddress(location: UserLocation(latitude: 4.10, longitude: 9.70));
    await controller.calculatePrice();
    expect(controller.totalDistance.value, greaterThan(5));
    expect(controller.deliveryCharges.value, 500);
    expect(controller.totalAmount.value, 2700);
  });

  test('the platform\'s delivery charge has the same floor when stores may not set their own', () async {
    final CartController controller = cart();
    controller.selectedAddress.value = ShippingAddress(location: UserLocation(latitude: 4.10, longitude: 9.70));
    controller.deliveryChargeModel.value = DeliveryCharge(minimumDeliveryChargesWithinKm: 5, minimumDeliveryCharges: 500, deliveryChargesPerKm: 50, vendorCanModify: false);
    await controller.calculatePrice();
    expect(controller.deliveryCharges.value, 500);
  });

  test('a delivery has no traffic charge: a price per minute set by the admin is not added (rides only)', () async {
    final CartController controller = cart();
    controller.selectedAddress.value = ShippingAddress(location: UserLocation(latitude: 4.10, longitude: 9.70));
    controller.deliveryChargeModel.value = DeliveryCharge.fromJson({'minimum_delivery_charges_within_km': 1, 'minimum_delivery_charges': 200, 'delivery_charges_per_km': 100, 'vendor_can_modify': false, 'per_minute_charge': 25});
    expect(controller.deliveryChargeModel.value.perMinuteCharge, 25);
    await controller.calculatePrice();
    expect(controller.totalDistance.value, greaterThan(1));
    expect(controller.deliveryCharges.value, closeTo(controller.totalDistance.value * 100, 0.01));
  });

  test('an e-commerce section with no delivery charge set still has its bill: delivery free', () async {
    // Found on the emulator, 7 Dec 2026: the admin's empty charge ('') failed
    // the whole bill, every total showed 0 and the order could not be paid.
    for (final String? charge in const ['', '  ', null]) {
      Constant.sectionConstantModel = SectionModel(id: 's1', serviceType: 'Ecommerce Service', serviceTypeFlag: 'ecommerce-service', deliveryCharge: charge);
      final CartController controller = cart();
      await controller.calculatePrice();
      expect(controller.billWorkedOut, isTrue, reason: '"$charge"');
      expect(controller.deliveryCharges.value, 0, reason: '"$charge"');
      expect(controller.totalAmount.value, 2200, reason: '"$charge"');
    }
  });

  test("an e-commerce section's flat delivery charge is charged", () async {
    Constant.sectionConstantModel = SectionModel(id: 's1', serviceType: 'Ecommerce Service', serviceTypeFlag: 'ecommerce-service', deliveryCharge: '1000');
    final CartController controller = cart();
    await controller.calculatePrice();
    expect(controller.billWorkedOut, isTrue);
    expect(controller.deliveryCharges.value, 1000);
    expect(controller.totalAmount.value, 3200);
  });

  test("the service's code decides e-commerce, never its name (the admin can rename it, F62)", () async {
    // Renamed: still e-commerce, still the section's flat charge.
    Constant.sectionConstantModel = SectionModel(id: 's1', serviceType: 'Online Shop', serviceTypeFlag: 'ecommerce-service', deliveryCharge: '1000');
    CartController controller = cart();
    await controller.calculatePrice();
    expect(controller.deliveryCharges.value, 1000);
    // The name alone: a delivery section, charged as a store (none set up: free).
    Constant.sectionConstantModel = SectionModel(id: 's1', serviceType: 'Ecommerce Service', serviceTypeFlag: 'delivery-service', deliveryCharge: '1000');
    controller = cart();
    await controller.calculatePrice();
    expect(controller.deliveryCharges.value, 0);
    expect(controller.totalAmount.value, 2200);
  });

  test('a bill that fails is not worked out, and says so', () async {
    final CartController controller = cart(withAddress: false);
    await controller.calculatePrice();
    expect(controller.billWorkedOut, isFalse);
    expect(controller.totalAmount.value, 0);
  });

  test('an order of the same cart to another address, time, or with other notes, tip or coupon is another one (F27)', () async {
    final CartController controller = cart();
    final List<String> seen = [controller.how];
    void changed(void Function() change) {
      change();
      expect(seen, isNot(contains(controller.how)));
      seen.add(controller.how);
    }

    expect(cart().how, seen.single, reason: 'the same order');
    changed(() => controller.selectedAddress.value = ShippingAddress(id: 'home', location: UserLocation(latitude: 4.05, longitude: 9.7)));
    changed(() => controller.selectedAddress.value = ShippingAddress(id: 'home', location: UserLocation(latitude: 4.06, longitude: 9.7)));
    changed(() => controller.deliveryType.value = 'schedule');
    changed(() => controller.scheduleDateTime.value = DateTime(2026, 12, 24, 18));
    changed(() => controller.reMarkController.value.text = 'No onions');
    changed(() => controller.deliveryTips.value = 100);
    changed(() => controller.selectedCouponModel.value = CouponModel(id: 'c1'));
    changed(() => controller.selectedPaymentMethod.value = 'cod');
  });

  testWidgets('an order on a failed bill is refused: nothing is saved, no money moves', (tester) async {
    await tester.pumpWidget(GetMaterialApp(translationsKeys: const {'en_US': enUS}, locale: const Locale('en', 'US'), builder: EasyLoading.init(), home: const Scaffold()));
    final CartController controller = cart(withAddress: false);
    await tester.runAsync(() async {
      await controller.calculatePrice();
      controller.isOrderPlaced.value = true;
      await controller.placeOrder();
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(CartController.billFailedMessage), findsOneWidget);
    expect(controller.isOrderPlaced.value, isFalse, reason: 'Pay Now works again');
    expect((await tester.runAsync(() => db.collection('vendor_orders').get()))!.docs, isEmpty);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    Get.reset();
  });
}
