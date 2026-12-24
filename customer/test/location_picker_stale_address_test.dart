import 'dart:async';

import 'package:customer/widget/place_picker/location_controller.dart';
import 'package:customer/widget/place_picker/selected_location_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// The map picker hands back the confirmed position's own address, never
/// an earlier one (client point 68, 23 Dec 2026): a confirm made before the
/// moved map's address came back handed back the previous place's address
/// and country, and Carpool's own-country rule took that country.
void main() {
  const LatLng douala = LatLng(4.0511, 9.7679);
  const LatLng lagos = LatLng(6.5244, 3.3792);
  final Future<List<Placemark>> Function(double, double) realGeocoder = LocationController.placemarksAt;
  late Map<LatLng, Completer<List<Placemark>>> answers;

  setUp(() {
    answers = {};
    LocationController.placemarksAt = (lat, lng) => answers.putIfAbsent(LatLng(lat, lng), Completer<List<Placemark>>.new).future;
  });
  tearDown(() {
    LocationController.placemarksAt = realGeocoder;
    Get.reset();
  });

  Placemark place(String city, String iso) => Placemark(locality: city, isoCountryCode: iso, country: iso);

  /// The picker as a page over home; the future of what it hands back.
  Future<(LocationController, Future<dynamic>)> openPicker(WidgetTester tester) async {
    await tester.pumpWidget(const GetMaterialApp(home: Scaffold(body: Text('home'))));
    final LocationController c = LocationController();
    final Future<dynamic> result = Get.to(() => const Scaffold(body: Text('picker')))!;
    await tester.pumpAndSettle();
    // The address of where the map opened: Douala, Cameroon.
    c.selectedLocation.value = douala;
    final Future<void> first = c.getAddressFromLatLng(douala);
    answers[douala]!.complete([place('Douala', 'CM')]);
    await first;
    return (c, result);
  }

  testWidgets('moved to Lagos and confirmed before its address came: Lagos\'s address (NG), not Douala\'s', (tester) async {
    final (LocationController c, Future<dynamic> result) = await openPicker(tester);
    c.onMapMoved(const CameraPosition(target: lagos));
    final Future<void> confirming = c.confirmLocation();
    await tester.pump();
    expect(answers.containsKey(lagos), isTrue, reason: 'the confirmed position is looked up');
    answers[lagos]!.complete([place('Lagos', 'NG')]);
    await confirming;
    await tester.pumpAndSettle();
    final SelectedLocationModel value = await result as SelectedLocationModel;
    expect(value.latLng, lagos);
    expect(value.address?.isoCountryCode, 'NG');
  });

  testWidgets('the moved map\'s address cannot be found: no address (the country is found again later), not Douala\'s', (tester) async {
    final (LocationController c, Future<dynamic> result) = await openPicker(tester);
    c.onMapMoved(const CameraPosition(target: lagos));
    final Future<void> confirming = c.confirmLocation();
    await tester.pump();
    answers[lagos]!.completeError(Exception('no geocoder'));
    await confirming;
    await tester.pumpAndSettle();
    final SelectedLocationModel value = await result as SelectedLocationModel;
    expect(value.latLng, lagos);
    expect(value.address, isNull);
  });

  testWidgets('an answer for a place the map has left arrives late: not kept', (tester) async {
    final (LocationController c, Future<dynamic> result) = await openPicker(tester);
    const LatLng yaounde = LatLng(3.8480, 11.5021);
    c.onMapMoved(const CameraPosition(target: yaounde));
    final Future<void> slow = c.getAddressFromLatLng(yaounde);
    c.onMapMoved(const CameraPosition(target: lagos));
    final Future<void> quick = c.getAddressFromLatLng(lagos);
    answers[lagos]!.complete([place('Lagos', 'NG')]);
    await quick;
    answers[yaounde]!.complete([place('Yaoundé', 'CM')]);
    await slow;
    expect(c.address.value, contains('Lagos'));
    await c.confirmLocation();
    await tester.pumpAndSettle();
    final SelectedLocationModel value = await result as SelectedLocationModel;
    expect(value.address?.isoCountryCode, 'NG');
  });

  testWidgets('the address already found for the position: handed back at once, as before', (tester) async {
    final (LocationController c, Future<dynamic> result) = await openPicker(tester);
    final int lookups = answers.length;
    await c.confirmLocation();
    await tester.pumpAndSettle();
    final SelectedLocationModel value = await result as SelectedLocationModel;
    expect(answers.length, lookups, reason: 'no second lookup');
    expect(value.latLng, douala);
    expect(value.address?.isoCountryCode, 'CM');
  });
}
