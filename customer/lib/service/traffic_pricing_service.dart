import 'dart:convert';
import 'dart:developer';

import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/parcel_pricing.dart';
import 'package:customer/utils/region_local_time.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/traffic_pricing_rules.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

/// What traffic pricing reads (client point 103, spec section 4.4; the rules are
/// [TrafficPricingRules]): the region's settings, the busy multiplier where and
/// when the customer books, and the minutes with traffic from Google's Routes
/// API, the same way as the website.
abstract final class TrafficPricingService {
  /// The Routes API. A local test build points it at a stand-in.
  static const String _routesUrl = String.fromEnvironment('ROUTES_API_URL', defaultValue: 'https://routes.googleapis.com/directions/v2:computeRoutes');

  /// How long a region's settings and a route's minutes are kept: one booking
  /// reads them once, and the admin's changes arrive within this time.
  static const Duration _fresh = Duration(minutes: 2);

  static final Map<String, ({DateTime at, TrafficPricingSettings value})> _settings = {};
  static final Map<String, ({DateTime at, int? value})> _minutes = {};

  /// `regions/{regionId}.trafficPricing`; off when the region is unknown, or
  /// cannot be read and was never read before.
  static Future<TrafficPricingSettings> settings(String? regionId) async {
    final String id = (regionId ?? '').trim();
    if (id.isEmpty) return TrafficPricingSettings.off;
    final kept = _settings[id];
    if (kept != null && DateTime.now().difference(kept.at) < _fresh) return kept.value;
    try {
      final doc = await FireStoreUtils.fireStore.collection(CollectionName.regions).doc(id).get();
      final TrafficPricingSettings value = TrafficPricingSettings.fromJson(doc.data()?['trafficPricing']);
      _settings[id] = (at: DateTime.now(), value: value);
      return value;
    } catch (e) {
      log('traffic pricing of $id not read: $e');
      return kept?.value ?? TrafficPricingSettings.off;
    }
  }

  /// The multiplier of [service] for a booking now, in [regionId]'s local time,
  /// with the pickup at [latitude], [longitude] (the sender for Parcel, the
  /// store for Delivery).
  static TrafficMultiplier multiplierAt({required TrafficPricingSettings settings, required String service, required String? regionId, required double? latitude, required double? longitude}) {
    if (!settings.appliesTo(service)) return TrafficMultiplier.none;
    final time = RegionLocalTime.of(RegionService.regionById(regionId)?.countryCode, DateTime.now());
    return TrafficPricingRules.multiplier(
      settings: settings,
      service: service,
      weekday: time.weekday,
      minuteOfDay: time.minuteOfDay,
      inZone: (zoneId) => _inZone(zoneId, latitude, longitude),
    );
  }

  static bool _inZone(String zoneId, double? latitude, double? longitude) {
    if (latitude == null || longitude == null || (latitude == 0 && longitude == 0)) return false;
    final area = RegionService.zoneById(zoneId)?.area;
    return area != null && area.isNotEmpty && Constant.isPointInPolygon(LatLng(latitude, longitude), area);
  }

  /// The region a point is priced in: the customer's own when it serves the
  /// point, else the most specific one there, else the customer's. Null = none.
  static String? regionAtPoint(double? latitude, double? longitude) {
    final List<String> candidates = ParcelPricing.orderRegionCandidates(
      senderZones: RegionService.zoneRegionListsAt(latitude, longitude),
      allZones: RegionService.publishedZoneRegionLists,
      exists: (id) => RegionService.regionById(id) != null,
      customerRegion: RegionService.customerRegionId,
    );
    return candidates.isEmpty ? null : candidates.first;
  }

  /// The minutes with traffic from [origin] to [destination] through [stops].
  /// Null when Google gives none (the API is off, an error, no route): there is
  /// then no time part in the price.
  static Future<int?> minutes({required LatLng origin, required LatLng destination, List<LatLng> stops = const []}) async {
    final String key = [origin, ...stops, destination].map((p) => '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}').join(';');
    final kept = _minutes[key];
    if (kept != null && DateTime.now().difference(kept.at) < _fresh) return kept.value;
    int? value;
    try {
      final response = await http
          .post(
            Uri.parse(_routesUrl),
            headers: {'Content-Type': 'application/json', 'X-Goog-Api-Key': Constant.mapAPIKey, 'X-Goog-FieldMask': 'routes.duration'},
            body: jsonEncode(routeRequest(origin: origin, destination: destination, stops: stops)),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        value = TrafficPricingRules.minutesFromRoutes(jsonDecode(response.body));
      } else {
        log('Routes API answered ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      log('Routes API not reached: $e');
    }
    _minutes[key] = (at: DateTime.now(), value: value);
    return value;
  }

  /// [minutes] between two points, for the callers working in plain numbers.
  /// Null without both points.
  static Future<int?> minutesBetween(double? fromLatitude, double? fromLongitude, double? toLatitude, double? toLongitude) async {
    if (fromLatitude == null || fromLongitude == null || toLatitude == null || toLongitude == null) return null;
    if ((fromLatitude == 0 && fromLongitude == 0) || (toLatitude == 0 && toLongitude == 0)) return null;
    return minutes(origin: LatLng(fromLatitude, fromLongitude), destination: LatLng(toLatitude, toLongitude));
  }

  /// The body of a `computeRoutes` request, as the website sends it.
  static Map<String, dynamic> routeRequest({required LatLng origin, required LatLng destination, List<LatLng> stops = const []}) {
    Map<String, dynamic> place(LatLng p) => {
      'location': {
        'latLng': {'latitude': p.latitude, 'longitude': p.longitude},
      },
    };
    return {
      'origin': place(origin),
      'destination': place(destination),
      if (stops.isNotEmpty) 'intermediates': stops.map(place).toList(),
      'travelMode': 'DRIVE',
      'routingPreference': 'TRAFFIC_AWARE',
    };
  }
}
