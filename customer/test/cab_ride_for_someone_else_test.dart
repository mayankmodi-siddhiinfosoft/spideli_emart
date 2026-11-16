import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/controllers/cab_ride_options.dart';
import 'package:customer/models/cab_order_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// "Book this ride for someone else": the rider's name and number (typed, or
/// filled from the phone's contacts) are required, saved on the ride as
/// `rideFor`, and read back for the ride details, the receipt and the driver.
class _Booking extends GetxController with CabRideOptions {
  @override
  void onStopsChanged() {}
}

void main() {
  late _Booking booking;

  setUp(() => booking = _Booking());

  test('a ride for yourself saves no rider', () {
    final order = CabOrderModel();
    booking.applyRideOptions(order);
    expect(order.rideFor, isNull);
    expect(order.isForSomeoneElse, isFalse);
  });

  test("for someone else, the rider's name and phone number are required", () {
    booking.rideForSomeoneElse.value = true;
    expect(booking.validateRideOptions(), "Please enter the rider's name");
    booking.riderNameController.text = 'Paul Test Rider';
    expect(booking.validateRideOptions(), "Please enter the rider's phone number");
    booking.riderPhoneController.text = '650000303';
    expect(booking.validateRideOptions(), isNull);
    booking.riderEmailController.text = 'not an email';
    expect(booking.validateRideOptions(), 'Please enter a valid email for the rider');
  });

  test('the rider is saved with the country code, and read back for the ride and the receipt', () {
    booking.rideForSomeoneElse.value = true;
    booking.riderNameController.text = '  Paul Test Rider ';
    booking.riderPhoneController.text = '650000303';
    booking.riderCountryCodeController.text = '+237';
    final order = CabOrderModel();
    booking.applyRideOptions(order);
    expect(order.rideFor, {'name': 'Paul Test Rider', 'phone': '+237 650000303', 'email': ''});
    expect(order.isForSomeoneElse, isTrue);
    expect(order.riderName, 'Paul Test Rider');
    expect(order.riderPhone, '+237 650000303');
    expect(order.riderEmail, isNull);
  });

  test('the saved ride carries the rider to the driver app and back', () {
    final order = CabOrderModel.fromJson({
      'id': 'ride1',
      'trigger_delevery': Timestamp.now(),
      'rideFor': {'name': 'Paul Test Rider', 'phone': '+237 650000303', 'email': 'paul@example.test'},
    });
    expect(order.isForSomeoneElse, isTrue);
    expect(order.riderEmail, 'paul@example.test');
    expect(CabOrderModel.fromJson(order.toJson()).rideFor, order.rideFor);
  });

  test('switching it off after typing a rider books the ride for yourself', () {
    booking.rideForSomeoneElse.value = true;
    booking.riderNameController.text = 'Paul Test Rider';
    booking.riderPhoneController.text = '650000303';
    booking.rideForSomeoneElse.value = false;
    expect(booking.validateRideOptions(), isNull);
    final order = CabOrderModel();
    booking.applyRideOptions(order);
    expect(order.rideFor, isNull);
  });
}
