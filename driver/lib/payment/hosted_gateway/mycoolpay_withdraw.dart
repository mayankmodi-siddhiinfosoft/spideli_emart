import 'package:driver/constant/collection_name.dart';
import 'package:driver/models/payment_model/hosted_gateway_settings.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateway_direct.dart';
import 'package:driver/payment/hosted_gateway/hosted_gateways.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/region_service.dart';
import 'package:flutter/foundation.dart';

/// MyCoolPay as a withdrawal method (APP-SPEC-92 §7). The admin pays it from
/// the server with the private key; the app only offers it, saves the
/// operator and number, and puts them on the payout request.
abstract final class MyCoolPayWithdrawal {
  /// The `withdrawMethod` of a MyCoolPay payout request.
  static const String method = 'mycoolpay';

  /// Offered when `settings/mycoolpay_settings` has `isWithdrawEnabled: true`
  /// (null or absent: not offered) and MyCoolPay is offered in [regionId]
  /// (the hosted gateways' region rule: [RegionService.isHostedGatewayOffered]).
  static bool offered(Map<String, dynamic>? settings, String? regionId) {
    if (settings == null) return false;
    final HostedGatewaySettings s = HostedGatewaySettings.fromJson(settings);
    if (s.fields['isWithdrawEnabled'] != true) return false;
    final HostedGateway? g = HostedGateways.of(HostedGateways.myCoolPay);
    return g != null && RegionService.isHostedGatewayOffered(g, s.countryCode, settings['regionIds'], regionId);
  }

  /// Reads `settings/mycoolpay_settings` like the withdrawal screens read the
  /// other methods' settings; unreadable means not offered.
  static Future<bool> load(String? regionId) async {
    try {
      final doc = await FireStoreUtils.fireStore.collection(CollectionName.settings).doc(HostedGateways.of(HostedGateways.myCoolPay)!.settingsDoc).get();
      return offered(doc.data(), regionId);
    } catch (e) {
      debugPrint('mycoolpay_settings: $e');
      return false;
    }
  }

  /// The 9-digit Cameroon number (6[5789] then 7 digits), from what the
  /// driver typed (+237 / 00237 and spaces accepted); null when it is not one.
  static String? phone(String? typed) => DirectHostedPaymentBackend.cameroonPhone(typed);
}
