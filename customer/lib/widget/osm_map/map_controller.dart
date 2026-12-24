import 'package:customer/constant/constant.dart';
import 'package:customer/utils/address_format.dart';
import 'package:customer/widget/place_picker/location_controller.dart';
import 'dart:convert';
import 'package:customer/widget/osm_map/place_model.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import '../../utils/utils.dart';
import 'package:latlong2/latlong.dart';

class OSMMapController extends GetxController {
  OSMMapController({this.askLocation = true});

  /// False (a guest's "Set from map"): the map opens without asking for the
  /// location permission, on the last place set or Yaoundé, and moves to the
  /// device's position only when the permission was already given.
  final bool askLocation;

  final mapController = MapController();
  // Store only one picked place instead of multiple
  var pickedPlace = Rxn<PlaceModel>(); // Use Rxn to hold a nullable value
  var searchResults = [].obs;

  Future<void> searchPlace(String query) async {
    if (query.length < 3) {
      searchResults.clear();
      return;
    }

    final url = Uri.parse(
        'https://nominatim.openstreetmap.org/search?q=$query&format=json&addressdetails=1&limit=10');

    final response = await http.get(url, headers: {
      'User-Agent': 'FlutterMapApp/1.0 (menil.siddhiinfosoft@gmail.com)',
    });

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      searchResults.value = data;
    }
  }

  void selectSearchResult(Map<String, dynamic> place) {
    final lat = double.parse(place['lat']);
    final lon = double.parse(place['lon']);
    // Nominatim's own text; cleaned like every other address (report 02#18).
    final String address = displayAddress(place['display_name'], fallback: 'Unknown location');

    // Store only the selected place
    pickedPlace.value = PlaceModel(
      coordinates: LatLng(lat, lon),
      address: address,
    );
    searchResults.clear();
  }

  void addLatLngOnly(LatLng coords) async {
    final address = await _getAddressFromLatLng(coords);
    pickedPlace.value = PlaceModel(coordinates: coords, address: address);
  }

  Future<String> _getAddressFromLatLng(LatLng coords) async {
    final url = Uri.parse(
        'https://nominatim.openstreetmap.org/reverse?lat=${coords.latitude}&lon=${coords.longitude}&format=json');

    final response = await http.get(url, headers: {
      'User-Agent': 'FlutterMapApp/1.0 (menil.siddhiinfosoft@gmail.com)',
    });

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      return displayAddress(data['display_name'], fallback: 'Unknown location');
    } else {
      return 'Unknown location';
    }
  }

  void clearAll() {
    pickedPlace.value = null; // Clear the selected place
  }

  @override
  void onInit() {
    // TODO: implement onInit
    super.onInit();
    if (!askLocation) {
      _openWithoutAsking();
      return;
    }
    getCurrentLocation();
  }

  /// Where the map opens without the device's position: the place last set,
  /// else Yaoundé (the Google picker's fallback).
  static LatLng knownStart() {
    final double? lat = Constant.selectedLocation.location?.latitude;
    final double? lng = Constant.selectedLocation.location?.longitude;
    if (lat != null && lng != null && !(lat == 0 && lng == 0)) return LatLng(lat, lng);
    return LatLng(LocationController.fallbackCenter.latitude, LocationController.fallbackCenter.longitude);
  }

  Future<void> _openWithoutAsking() async {
    // Set at once, so the map's first frame is already there.
    pickedPlace.value = PlaceModel(coordinates: knownStart(), address: '');
    try {
      final LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.always || permission == LocationPermission.whileInUse) {
        await getCurrentLocation();
        return;
      }
    } catch (_) {
      // No position service: stay on the known place.
    }
    try {
      addLatLngOnly(pickedPlace.value!.coordinates);
    } catch (_) {}
  }

  Future<void> getCurrentLocation() async {
    Position? location = await Utils.getCurrentLocation();
    LatLng latlng =
        LatLng(location?.latitude ?? 0.0, location?.longitude ?? 0.0);
    addLatLngOnly(
        LatLng(location?.latitude ?? 0.0, location?.longitude ?? 0.0));
    mapController.move(latlng, mapController.camera.zoom);
  }
}
