import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/traffic_pricing_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The line under a price that follows the traffic (client point 103), e.g.
/// "Includes 18 min of travel time with traffic · Busy time ×1.2". Nothing when
/// the price has neither a time part nor a multiplier.
class TrafficPriceNote extends StatelessWidget {
  final String? text;

  const TrafficPriceNote(this.text, {super.key});

  /// Before booking: [minutes] with traffic, charged at [perMinute].
  static String? quote({required int? minutes, required double perMinute, required TrafficMultiplier multiplier}) =>
      _join(minutes: perMinute > 0 && minutes != null && minutes > 0 ? minutes : null, withTraffic: true, multiplier: multiplier.value, reason: multiplier.reason);

  /// An order's `trafficPricing`: the real minutes once a Cab ride has them,
  /// unless its price did not follow them (`finalFollowsTrip: false`, a ride
  /// paid before the trip ended keeps the price paid): then the estimated
  /// minutes that price holds.
  static String? ofOrder(Map<String, dynamic>? block) {
    if (block == null) return null;
    final bool charged = trafficAmount(block['perMinute']) > 0;
    final int actual = block['finalFollowsTrip'] == false ? 0 : trafficAmount(block['actualMinutes']).round();
    final int estimated = trafficAmount(block['estimatedMinutes']).round();
    return _join(
      minutes: !charged ? null : (actual > 0 ? actual : (estimated > 0 ? estimated : null)),
      withTraffic: actual <= 0,
      multiplier: trafficAmount(block['multiplier']),
      reason: block['multiplierReason']?.toString(),
    );
  }

  /// A Cab fare before booking: it follows the real trip time, up to the cap.
  static String? cabFinal({required double perMinute, required double? capPercent}) {
    if (perMinute <= 0) return null;
    return capPercent == null ? "traffic_final_follows".tr : "traffic_final_follows_cap".trParams({'percent': TrafficPricingRules.multiplierLabel(capPercent)});
  }

  static String? _join({required int? minutes, required bool withTraffic, required double multiplier, required String? reason}) {
    final List<String> parts = [
      if (minutes != null) (withTraffic ? "traffic_includes_minutes" : "traffic_includes_real_minutes").trParams({'minutes': '$minutes'}),
      if (multiplier > 1) (reason == TrafficReasons.busyZone ? "traffic_busy_area" : "traffic_busy_time").trParams({'multiplier': TrafficPricingRules.multiplierLabel(multiplier)}),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final String? line = text;
    if (line == null || line.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.traffic_outlined, size: 16, color: context.dsColors.textSecondary),
          const DsGap(DsSpace.xs),
          Expanded(child: Text(line, style: context.dsText.caption.copyWith(color: context.dsColors.textSecondary))),
        ],
      ),
    );
  }
}
