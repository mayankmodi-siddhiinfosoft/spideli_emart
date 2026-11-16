import 'package:customer/controllers/cab_ride_options.dart';
import 'package:customer/controllers/cab_traffic_fare.dart';
import 'package:customer/models/vehicle_type.dart';
import 'package:customer/screen_ui/cab_service_screens/widget/cab_ride_options_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// The booking's routing and fare members are never reached here.
class _Booking extends GetxController with CabRideOptions, CabTrafficFare {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  testWidgets('the vehicle step shows no traffic note, and no GetX error screen, before a vehicle is chosen', (tester) async {
    await tester.pumpWidget(GetMaterialApp(home: Scaffold(body: CabTrafficNotes(controller: _Booking(), vehicleType: VehicleType()))));
    expect(tester.takeException(), isNull);
    expect(find.byType(SizedBox), findsWidgets);
    expect(find.byType(Column), findsNothing);
  });
}
