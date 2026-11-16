import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/models/vehicle_type.dart';
import 'package:customer/models/parcel_order_model.dart';
import 'package:customer/models/parcel_shipping_models.dart';
import 'package:customer/screen_ui/parcel_service/parcel_shipping_widgets.dart';
import 'package:customer/service/traffic_pricing_service.dart';
import 'package:customer/utils/parcel_bill.dart';
import 'package:customer/utils/parcel_pricing.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/traffic_pricing_rules.dart';
import 'package:customer/widget/traffic_price_note.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

void main() {
  const TrafficMultiplier busy = TrafficMultiplier(1.2, TrafficReasons.busyHour);
  final TrafficPricingSettings on = TrafficPricingSettings.fromJson({
    'enabled': true,
    'services': ['parcel'],
    'capPercent': 30,
  });

  group('Cab: the price per minute of a vehicle type', () {
    VehicleType type(Object? prices) => VehicleType.fromJson({'id': 'v', 'delivery_charges_per_km': 50, 'pricePerMinute': prices});

    test('one figure per region; a region missing is 0', () {
      final v = type({'r1': 20, 'r2': 0});
      expect(v.perMinuteIn('r1'), 20);
      expect(v.perMinuteIn('r2'), 0);
      expect(v.perMinuteIn('r3'), 0);
      expect(v.perMinuteIn(null), 0);
    });

    test('a vehicle type without the field charges no time', () {
      final v = VehicleType.fromJson({'id': 'v'});
      expect(v.pricePerMinute, isNull);
      expect(v.perMinuteIn('r1'), 0);
      expect(v.toJson().containsKey('pricePerMinute'), isFalse);
    });

    test('it travels with the ride', () {
      expect(type({'r1': 20}).toJson()['pricePerMinute'], {'r1': 20});
    });
  });

  group('Parcel: a delivery company, as on the website', () {
    const ParcelRateCard card = ParcelRateCard(baseCharge: 100, perKmCharge: 10, perKgCharge: 5, minimumCharge: 200);

    test('no minutes and no multiplier: today\'s price', () {
      expect(ParcelPricing.rateCardPrice(card: card, distanceKm: 5, chargeableKg: 3), 200); // 165, at least the minimum
      expect(ParcelPricing.rateCardPrice(card: const ParcelRateCard(baseCharge: 300, perKmCharge: 10, perKgCharge: 5), distanceKm: 5, chargeableKg: 3), 365);
    });

    test('max((base + km x perKm + minutes x perMinute) x multiplier + kg x perKg, minimum)', () {
      // (100 + 50 + 40) x 1.2 + 15 = 243
      expect(ParcelPricing.rateCardPrice(card: card, distanceKm: 5, chargeableKg: 3, minutes: 20, perMinute: 2, multiplier: busy), 243);
      // Below the minimum: the minimum.
      expect(ParcelPricing.rateCardPrice(card: const ParcelRateCard(baseCharge: 100, perKmCharge: 10, perKgCharge: 5, minimumCharge: 300), distanceKm: 5, chargeableKg: 3, minutes: 20, perMinute: 2, multiplier: busy), 300);
    });

    test('the weight charge is outside the multiplier', () {
      final double light = ParcelPricing.rateCardPrice(card: const ParcelRateCard(perKmCharge: 10, perKgCharge: 5), distanceKm: 10, chargeableKg: 0, multiplier: busy)!;
      final double heavy = ParcelPricing.rateCardPrice(card: const ParcelRateCard(perKmCharge: 10, perKgCharge: 5), distanceKm: 10, chargeableKg: 10, multiplier: busy)!;
      expect(heavy - light, 50);
    });

    test('the company\'s price per minute, else the region\'s; 0 is none', () {
      ParcelQuote? quote(ParcelRateCard c, RegionParcelPricing r) => ParcelPricing.carrierQuote(
        scope: ParcelScope.city,
        card: c,
        distanceKm: 5,
        actualKg: 3,
        pickupMethod: ParcelMethod.home,
        deliveryMethod: ParcelMethod.home,
        region: r,
        traffic: const ParcelTraffic(minutes: 20, distanceKm: 5),
      );
      const flat = ParcelRateCard(baseCharge: 300);
      expect(quote(flat, const RegionParcelPricing(perMinuteCharge: 2))!.carrierPrice, 340);
      expect(quote(const ParcelRateCard(baseCharge: 300, perMinuteCharge: 3), const RegionParcelPricing(perMinuteCharge: 2))!.carrierPrice, 360);
      expect(quote(const ParcelRateCard(baseCharge: 300, perMinuteCharge: 0), const RegionParcelPricing(perMinuteCharge: 2))!.carrierPrice, 300);
      expect(quote(flat, const RegionParcelPricing())!.carrierPrice, 300);
    });

    test('options and the fixed charges stay as they are', () {
      final q = ParcelPricing.carrierQuote(
        scope: ParcelScope.intercity,
        card: const ParcelRateCard(baseCharge: 300, homePickupCharge: 50, homeDeliveryCharge: 70),
        distanceKm: 5,
        actualKg: 3,
        pickupMethod: ParcelMethod.home,
        deliveryMethod: ParcelMethod.home,
        region: const RegionParcelPricing(intercityFixedTax: 500, perMinuteCharge: 2),
        traffic: const ParcelTraffic(minutes: 20, multiplier: busy, distanceKm: 5, settings: TrafficPricingSettings(enabled: true, services: {'parcel'})),
      )!;
      expect(q.carrierPrice, 408); // (300 + 40) x 1.2
      expect(q.options, 120);
      expect(q.fixedTax, 500);
      expect(q.total, 408 + 120 + 500);
    });

    test('the commission is a percentage of the new price', () {
      final q = ParcelPricing.carrierQuote(
        scope: ParcelScope.city,
        card: const ParcelRateCard(baseCharge: 300),
        distanceKm: 5,
        actualKg: 3,
        pickupMethod: ParcelMethod.home,
        deliveryMethod: ParcelMethod.home,
        region: const RegionParcelPricing(perMinuteCharge: 2),
        traffic: const ParcelTraffic(minutes: 20, multiplier: busy, distanceKm: 5),
      )!;
      final withCommission = ParcelPricing.withExtraCommission(q, type: 'Percent', value: 10);
      expect(withCommission.commission, 40.8);
      expect(withCommission.trafficPricing, isNotNull);
    });
  });

  group('Parcel: the Spideli drivers price', () {
    test('no minutes and no multiplier: distance x band, exactly as today', () {
      expect(ParcelPricing.defaultCarriage(distance: 3.3333, charge: 100), 3.3333 * 100);
    });

    test('(km x rate + minutes x perMinute) x multiplier, in whole units', () {
      // (3.3333 x 100 + 20 x 2) x 1.2 = 447.996 -> 448
      expect(ParcelPricing.defaultCarriage(distance: 3.3333, charge: 100, minutes: 20, perMinute: 2, multiplier: busy), 448);
    });

    test('Google gave no minutes: no time part, the multiplier still applies', () {
      expect(ParcelPricing.defaultCarriage(distance: 10, charge: 100, minutes: null, perMinute: 2, multiplier: busy), 1200);
      expect(ParcelPricing.defaultCarriage(distance: 10, charge: 100, minutes: null, perMinute: 2), 1000);
    });

    ParcelQuote? quote(ParcelTraffic traffic, {RegionParcelPricing region = const RegionParcelPricing(perMinuteCharge: 2)}) {
      const band = ParcelBand<String>(source: 'b', minKg: 0, maxKg: 10, charge: 100);
      return ParcelPricing.defaultQuote<String>(
        scope: ParcelScope.city,
        distance: 10,
        actualKg: 3,
        pickupMethod: ParcelMethod.home,
        deliveryMethod: ParcelMethod.home,
        bands: const [band],
        region: region,
        traffic: traffic,
      );
    }

    test('the order records how the price was reached', () {
      final q = quote(ParcelTraffic(minutes: 20, multiplier: busy, distanceKm: 10, settings: on))!;
      expect(q.carrierPrice, 1248);
      expect(q.trafficPricing, {
        'distanceKm': 10.0,
        'estimatedMinutes': 20,
        'actualMinutes': null,
        'perKm': 100.0,
        'perMinute': 2.0,
        'multiplier': 1.2,
        'multiplierReason': 'busy_hour',
        'capPercent': null,
        'estimate': 1248.0,
        'final': 1248.0,
        'trafficCharge': 248.0,
      });
    });

    test('the Spideli drivers charge is what the traffic added to distance x band', () {
      final q = quote(const ParcelTraffic(minutes: 20, distanceKm: 10))!; // 1000 + 40
      expect(q.carrierPrice, 1040);
      expect(q.trafficPricing!['trafficCharge'], 40.0);
    });

    test('a price per minute alone records it, with Google\'s answer missing', () {
      final block = quote(const ParcelTraffic(minutes: null, distanceKm: 10))!.trafficPricing!;
      expect(block['estimatedMinutes'], isNull);
      expect(block['multiplier'], 1.0);
      expect(block['estimate'], 1000.0);
    });

    test('traffic pricing on alone records it, without minutes', () {
      final block = quote(ParcelTraffic(minutes: 20, distanceKm: 10, settings: on), region: const RegionParcelPricing())!.trafficPricing!;
      expect(block['estimatedMinutes'], isNull);
      expect(block['perMinute'], 0.0);
    });

    test('neither: no block, and the price is today\'s', () {
      final q = quote(const ParcelTraffic(distanceKm: 10), region: const RegionParcelPricing())!;
      expect(q.trafficPricing, isNull);
      expect(q.carrierPrice, 1000);
    });
  });

  group('Parcel: the traffic charge on the bill', () {
    ParcelQuote carrier(ParcelRateCard card, {int? minutes = 20, TrafficMultiplier multiplier = busy}) => ParcelPricing.carrierQuote(
      scope: ParcelScope.city,
      card: card,
      distanceKm: 5,
      actualKg: 3,
      pickupMethod: ParcelMethod.home,
      deliveryMethod: ParcelMethod.home,
      region: const RegionParcelPricing(perMinuteCharge: 2),
      traffic: ParcelTraffic(minutes: minutes, multiplier: multiplier, distanceKm: 5),
    )!;

    test('a delivery company: the price with traffic less the price without', () {
      final q = carrier(const ParcelRateCard(baseCharge: 100, perKmCharge: 10, perKgCharge: 5));
      expect(q.carrierPrice, 243); // (100 + 50 + 40) x 1.2 + 15
      expect(q.trafficPricing!['trafficCharge'], 78.0); // 243 - 165
    });

    test('a minimum price the traffic does not pass: no charge', () {
      final q = carrier(const ParcelRateCard(baseCharge: 100, perKmCharge: 10, perKgCharge: 5, minimumCharge: 300));
      expect(q.carrierPrice, 300);
      expect(q.trafficPricing!['trafficCharge'], 0.0);
    });

    test('a minimum price the traffic does pass: only what is above it', () {
      final q = carrier(const ParcelRateCard(baseCharge: 100, perKmCharge: 10, perKgCharge: 5, minimumCharge: 200));
      expect(q.carrierPrice, 243);
      expect(q.trafficPricing!['trafficCharge'], 43.0);
    });

    test('the bill shows the charge on its own line and still adds up', () {
      final lines = ParcelBill.lines(subTotal: 208, trafficCharge: 95.08, discount: 0, total: 208);
      expect(lines.first.label, 'Subtotal');
      expect(lines.first.amount, closeTo(112.92, 0.001));
      expect(lines[1].label, 'Traffic charge');
      expect(lines[1].amount, 95.08);
      expect(lines.first.amount + lines[1].amount, closeTo(208, 0.001));
      expect(lines.last.amount, 208);
    });

    test('with no charge the bill has no such line', () {
      final lines = ParcelBill.lines(subTotal: 208, discount: 0, total: 208);
      expect(lines.first.amount, 208);
      expect(lines.any((l) => l.label == 'Traffic charge'), isFalse);
    });

    test('the shipping card and the receipt list the carrier price without the traffic', () {
      final lines = ParcelLabels.breakdownLines({'carrierPrice': 308, 'commission': 20}, trafficCharge: 95.084);
      expect(lines[0].key, 'Carrier price');
      expect(lines[0].value, closeTo(212.92, 0.001));
      expect(lines[1].key, 'Traffic charge');
      expect(lines[1].value, 95.08);
      expect(lines[2].key, 'Commission');
      expect(lines.fold<double>(0, (a, e) => a + e.value), closeTo(328, 0.001));
    });

    test('in a currency without decimals the lines add up too', () {
      final lines = ParcelLabels.breakdownLines({'carrierPrice': 2318}, trafficCharge: 499.5, decimals: 0);
      expect(lines[1].value, 500);
      expect(lines[0].value + lines[1].value, 2318);
    });

    test('with no charge the shipping lines are as they always were', () {
      final lines = ParcelLabels.breakdownLines({'carrierPrice': 308});
      expect(lines.map((l) => l.key), ['Carrier price']);
      expect(lines.first.value, 308);
    });

    test('an order reads its charge; a price the admin set by hand holds no traffic', () {
      const Map<String, dynamic> block = {'trafficCharge': 500, 'final': 2318};
      expect(ParcelOrderModel.fromJson({'id': 'p1', 'trafficPricing': block}).trafficChargeAmount, 500);
      expect(ParcelOrderModel.fromJson({'id': 'p1', 'manualPrice': 900, 'trafficPricing': block}).trafficChargeAmount, 0);
      expect(ParcelOrderModel.fromJson({'id': 'p1'}).trafficChargeAmount, 0);
    });

    test('the "Traffic charge" line is in both language files', () {
      expect(enUS.containsKey('Traffic charge'), isTrue);
      expect(arAR.containsKey('Traffic charge'), isTrue);
    });
  });

  group('Parcel: every carrier is priced in its own region', () {
    DeliveryCarrierModel carrier(String id, Map<String, dynamic> pricing) => DeliveryCarrierModel.fromJson(id, {'name': id, 'publish': true, 'regionIds': pricing.keys.toList(), 'regionPricing': pricing});

    test('the multiplier and the minutes of the region the carrier serves', () {
      final offers = ParcelCarrierOption.carrierOffers(
        carriers: [
          carrier('a', {
            'r1': {'baseCharge': 100, 'perMinuteCharge': 1},
          }),
          carrier('b', {
            'r2': {'baseCharge': 100},
          }),
        ],
        candidates: const ['r1', 'r2'],
        regionPricing: const {'r2': RegionParcelPricing(perMinuteCharge: 2)},
        scope: ParcelScope.city,
        distanceKm: 5,
        actualKg: 1,
        pickupMethod: ParcelMethod.home,
        deliveryMethod: ParcelMethod.home,
        trafficFor: (region) => ParcelTraffic(minutes: 10, multiplier: region == 'r1' ? busy : TrafficMultiplier.none, distanceKm: 5),
      );
      final a = offers.firstWhere((o) => o.carrier!.id == 'a');
      final b = offers.firstWhere((o) => o.carrier!.id == 'b');
      expect(a.quote.carrierPrice, 132); // (100 + 10) x 1.2
      expect(b.quote.carrierPrice, 120); // 100 + 20
    });

    test('with no traffic given the offers are today\'s', () {
      final offers = ParcelCarrierOption.carrierOffers(
        carriers: [
          carrier('a', {
            'r1': {'baseCharge': 100, 'perMinuteCharge': 1},
          }),
        ],
        candidates: const ['r1'],
        scope: ParcelScope.city,
        distanceKm: 5,
        actualKg: 1,
        pickupMethod: ParcelMethod.home,
        deliveryMethod: ParcelMethod.home,
      );
      expect(offers.single.quote.carrierPrice, 100);
    });
  });

  group('Delivery: settings/DeliveryCharge', () {
    const Map<String, dynamic> settings = {
      'delivery_charges_per_km': 10,
      'minimum_delivery_charges': 50,
      'minimum_delivery_charges_within_km': 5,
      'per_minute_charge': 2,
      'regions': {
        'own': {'delivery_charges_per_km': 20, 'per_minute_charge': 3},
        'zero': {'per_minute_charge': 0},
        'none': {'delivery_charges_per_km': 30},
      },
    };

    test('the region\'s own price per minute, else the global one', () {
      expect(RegionService.deliveryChargeFrom(settings, 'own')!.perMinuteCharge, 3);
      expect(RegionService.deliveryChargeFrom(settings, 'zero')!.perMinuteCharge, 0);
      expect(RegionService.deliveryChargeFrom(settings, 'none')!.perMinuteCharge, 2);
      expect(RegionService.deliveryChargeFrom(settings, 'other')!.perMinuteCharge, 2);
      expect(RegionService.deliveryChargeFrom(settings, null)!.perMinuteCharge, 2);
    });

    test('settings saved before it existed have none', () {
      final c = RegionService.deliveryChargeFrom({'delivery_charges_per_km': 10}, null)!;
      expect(c.perMinuteCharge, isNull);
      expect(trafficAmount(c.perMinuteCharge), 0);
      expect(c.toJson().containsKey('per_minute_charge'), isFalse);
    });

    test('(distance part as today + minutes x per minute) x multiplier', () {
      expect(TrafficPricingRules.price(distancePart: 50, minutes: 18, perMinute: 2, multiplier: busy), 103.2);
      expect(TrafficPricingRules.price(distancePart: 50, minutes: 18, perMinute: 0), 50);
    });
  });

  group('The Routes API request', () {
    test('as the website sends it', () {
      final body = TrafficPricingService.routeRequest(origin: const LatLng(3.8, 11.5), destination: const LatLng(4.0, 9.7));
      expect(body, {
        'origin': {
          'location': {
            'latLng': {'latitude': 3.8, 'longitude': 11.5},
          },
        },
        'destination': {
          'location': {
            'latLng': {'latitude': 4.0, 'longitude': 9.7},
          },
        },
        'travelMode': 'DRIVE',
        'routingPreference': 'TRAFFIC_AWARE',
      });
    });

    test('a ride\'s stops go through as intermediates', () {
      final body = TrafficPricingService.routeRequest(origin: const LatLng(1, 1), destination: const LatLng(3, 3), stops: const [LatLng(2, 2)]);
      expect(body['intermediates'], [
        {
          'location': {
            'latLng': {'latitude': 2.0, 'longitude': 2.0},
          },
        },
      ]);
    });
  });

  group('What the customer reads', () {
    setUp(() {
      Get.addTranslations({'en_US': enUS, 'ar_AR': arAR});
      Get.locale = const Locale('en', 'US');
    });

    test('the spec\'s example', () {
      expect(TrafficPriceNote.quote(minutes: 18, perMinute: 20, multiplier: busy), 'Includes 18 min of travel time with traffic · Busy time ×1.2');
    });

    test('a busy zone reads as a busy area', () {
      expect(TrafficPriceNote.quote(minutes: null, perMinute: 0, multiplier: const TrafficMultiplier(1.25, TrafficReasons.busyZone)), 'Busy area ×1.25');
    });

    test('no minutes charged, or none known: not mentioned', () {
      expect(TrafficPriceNote.quote(minutes: 18, perMinute: 0, multiplier: TrafficMultiplier.none), isNull);
      expect(TrafficPriceNote.quote(minutes: null, perMinute: 20, multiplier: TrafficMultiplier.none), isNull);
    });

    test('an order shows what it recorded', () {
      expect(TrafficPriceNote.ofOrder(null), isNull);
      expect(TrafficPriceNote.ofOrder({'perMinute': 20, 'estimatedMinutes': 18, 'actualMinutes': null, 'multiplier': 1.2, 'multiplierReason': 'busy_hour'}), 'Includes 18 min of travel time with traffic · Busy time ×1.2');
      expect(TrafficPriceNote.ofOrder({'perMinute': 0, 'estimatedMinutes': null, 'actualMinutes': null, 'multiplier': 1.0, 'multiplierReason': null}), isNull);
    });

    test('a finished ride shows its real minutes', () {
      expect(TrafficPriceNote.ofOrder({'perMinute': 20, 'estimatedMinutes': 18, 'actualMinutes': 25, 'multiplier': 1.0, 'multiplierReason': null}), 'Includes 25 min of travel time');
    });

    test('a ride paid before the end shows the minutes its price holds, not the real ones', () {
      expect(TrafficPriceNote.ofOrder({'perMinute': 20, 'estimatedMinutes': 18, 'actualMinutes': 30, 'finalFollowsTrip': false, 'multiplier': 1.0, 'multiplierReason': null}), 'Includes 18 min of travel time with traffic');
      expect(TrafficPriceNote.ofOrder({'perMinute': 20, 'estimatedMinutes': 18, 'actualMinutes': 30, 'finalFollowsTrip': true, 'multiplier': 1.0, 'multiplierReason': null}), 'Includes 30 min of travel time');
    });

    test('a Cab fare says it follows the real trip time', () {
      expect(TrafficPriceNote.cabFinal(perMinute: 0, capPercent: 30), isNull);
      expect(TrafficPriceNote.cabFinal(perMinute: 20, capPercent: 30), 'The final price follows the real trip time, up to 30% above this estimate.');
      expect(TrafficPriceNote.cabFinal(perMinute: 20, capPercent: null), 'The final price follows the real trip time.');
    });

    test('every line is in both language files', () {
      const keys = ['traffic_includes_minutes', 'traffic_includes_real_minutes', 'traffic_busy_time', 'traffic_busy_area', 'traffic_final_follows', 'traffic_final_follows_cap', 'traffic_pay_at_end'];
      for (final key in keys) {
        expect(enUS.containsKey(key), isTrue, reason: key);
        expect(arAR.containsKey(key), isTrue, reason: key);
      }
    });
  });
}
