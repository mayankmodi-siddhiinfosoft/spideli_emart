import 'dart:convert';
import 'dart:developer';

import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/models/payment_model/hosted_gateway_settings.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateway_direct.dart';
import 'package:vendor/payment/hosted_gateway/hosted_gateways.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/preferences.dart';
import 'package:vendor/utils/region_service.dart';

/// MyCoolPay as a withdrawal method (#92, spec section 7). The store saves an
/// operator and a Cameroon number; the admin pays it from a server with the
/// private key. The app never calls MyCoolPay's payout API.
abstract final class MyCoolPayWithdrawal {
  /// The `withdrawMethod` of a MyCoolPay payout request.
  static const String method = 'mycoolpay';

  static HostedGateway get gateway => HostedGateways.of(HostedGateways.myCoolPay)!;

  /// The 9-digit number of a Cameroon MTN / Orange / MyCoolPay account
  /// (6[5789] then 7 digits; +237, 00237 and spaces accepted), else null.
  static String? phone(String? input) => DirectHostedPaymentBackend.cameroonPhone(input);

  /// Offered when the admin switched MyCoolPay withdrawals on
  /// (`isWithdrawEnabled: true`; absent is off) and MyCoolPay is offered in
  /// the store's [regionId], by the hosted gateways' rule
  /// ([RegionService.isHostedGatewayOffered]).
  static bool offered(Map<String, dynamic>? settings, dynamic regionIds, String? regionId) {
    if (settings == null || settings.isEmpty) return false;
    final HostedGatewaySettings s = HostedGatewaySettings.fromJson(settings);
    final Object? on = s.fields['isWithdrawEnabled'];
    if (!(on == true || (on is String && on.toLowerCase() == 'true'))) return false;
    return RegionService.isHostedGatewayOffered(gateway, s.countryCode, regionIds, regionId);
  }

  /// Reads settings/mycoolpay_settings (refreshing the hosted gateways'
  /// cache, as FireStoreUtils.getPaymentSettingsData does) and tells whether
  /// MyCoolPay withdrawals are offered to the store. Uses the cache when the
  /// document cannot be read.
  static Future<bool> load() async {
    final HostedGateway g = gateway;
    Map<String, dynamic>? data;
    dynamic regionIds;
    try {
      final doc = await FireStoreUtils.fireStore.collection(CollectionName.settings).doc(g.settingsDoc).get();
      data = doc.exists ? doc.data() : null;
      regionIds = data?['regionIds'];
      RegionService.rememberGatewayRegions(g.prefsKey, regionIds);
      await Preferences.setString(g.prefsKey, data == null ? '' : jsonEncode(HostedGatewaySettings.fromJson(data, doc: g.settingsDoc).toJson()));
    } catch (e) {
      log('MyCoolPayWithdrawal settings: $e');
      try {
        final String stored = Preferences.getString(g.prefsKey);
        data = stored.trim().isEmpty ? null : Map<String, dynamic>.from(jsonDecode(stored) as Map);
      } catch (_) {
        data = null;
      }
      regionIds = RegionService.rememberedGatewayRegions(g.prefsKey);
    }
    try {
      await RegionService.ensureLoaded();
    } catch (e) {
      log('MyCoolPayWithdrawal regions: $e');
    }
    return offered(data, regionIds, RegionService.storeRegionId);
  }
}
