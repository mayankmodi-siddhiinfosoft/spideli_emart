import 'package:vendor/models/admin_commission_model.dart';
import 'package:vendor/utils/localized_name.dart';
import 'package:vendor/models/platform_fee_model.dart';

class SectionModel {
  String? referralAmount;
  String? serviceType;
  String? color;
  /// The English name. Comparisons and stored copies (users.sectionNames)
  /// use it; screens show [displayName] (F62).
  String? name;

  /// F62: `{en, fr}` from the admin; null on sections saved before F62.
  Map<String, String>? names;
  String? sectionImage;
  String? markerIcon;
  String? id;
  bool? isActive;
  bool? dineInActive;
  bool? isProductDetails;
  String? serviceTypeFlag;
  String? delivery_charge;
  String? rideType;
  String? theme;
  int? nearByRadius;
  AdminCommission? adminCommision;
  PlatformFeeModel? platformFee;
  bool? packagingChargeEnable;

  /// `is_delivery_charge_customization` (bug point 60): products carry their
  /// own delivery charge, so the store's own delivery charge card is hidden
  /// and saved as 0. Read-only: never written back by [toJson].
  bool isDeliveryChargeCustomization = false;

  /// Regions this section/service is offered in. Empty = every region.
  List<String> regionIds = [];

  SectionModel({
    this.referralAmount,
    this.serviceType,
    this.color,
    this.name,
    this.names,
    this.sectionImage,
    this.markerIcon,
    this.id,
    this.isActive,
    this.theme,
    this.adminCommision,
    this.dineInActive,
    this.delivery_charge,
    this.nearByRadius,
    this.isProductDetails,
    this.serviceTypeFlag,
    this.rideType,
    this.platformFee,
    this.packagingChargeEnable,
  });

  SectionModel.fromJson(Map<String, dynamic> json) {
    referralAmount = json['referralAmount'] ?? '';
    serviceType = json['serviceType'] ?? '';
    color = json['color'];
    name = json['name'];
    names = LocalizedName.parse(json['names']);
    sectionImage = json['sectionImage'];
    markerIcon = json['markerIcon'];
    id = json['id'];
    adminCommision = json.containsKey('adminCommision') ? AdminCommission.fromJson(json['adminCommision']) : null;
    isActive = json['isActive'];
    theme = json['theme'] ?? "theme_2";
    dineInActive = json['dine_in_active'] ?? false;
    isProductDetails = json['is_product_details'] ?? false;
    serviceTypeFlag = json['serviceTypeFlag'] ?? '';
    delivery_charge = json['delivery_charge'] ?? '';
    rideType = json['rideType'] ?? 'ride';

    // 👇 Safe parsing for number (handles NaN, double, int)
    final rawRadius = json['nearByRadius'];
    if (rawRadius == null || rawRadius is! num || rawRadius.isNaN) {
      nearByRadius = 5000;
    } else {
      nearByRadius = rawRadius.toInt();
    }
    // A section without one has no fee. This threw, the section was then not read
    // at all, and a store's credit left the current commission in.
    platformFee = json['platformFee'] is Map ? PlatformFeeModel.fromJson(Map<String, dynamic>.from(json['platformFee'] as Map)) : null;
    packagingChargeEnable = json['packagingChargeEnable'] ?? false;
    final dynamic customDelivery = json['is_delivery_charge_customization'];
    isDeliveryChargeCustomization = customDelivery == true || (customDelivery is String && customDelivery.trim().toLowerCase() == 'true');
    regionIds = json['regionIds'] is Iterable ? (json['regionIds'] as Iterable).map((e) => e.toString()).where((e) => e.isNotEmpty).toList() : [];
  }

  /// The name to show, in the app's language (F62): French when the app is
  /// in French and the admin gave one, else English. Worked out when read,
  /// so it follows a change of language.
  String get displayName => LocalizedName.of(names, name);

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['referralAmount'] = referralAmount;
    data['serviceType'] = serviceType;
    data['color'] = color;
    data['name'] = name;
    if (names != null) data['names'] = names;
    data['sectionImage'] = sectionImage;
    data['markerIcon'] = markerIcon;
    data['rideType'] = rideType;
    data['theme'] = theme;
    if (adminCommision != null) {
      data['adminCommision'] = adminCommision!.toJson();
    }
    data['id'] = id;
    data['isActive'] = isActive;
    data['dine_in_active'] = dineInActive;
    data['is_product_details'] = isProductDetails;
    data['serviceTypeFlag'] = serviceTypeFlag;
    data['delivery_charge'] = delivery_charge;
    data['nearByRadius'] = nearByRadius;

    if (platformFee?.enable == true) {
      data['platformFee'] = platformFee?.toJson();
    }
    data['packagingChargeEnable'] = packagingChargeEnable;

    return data;
  }
}
