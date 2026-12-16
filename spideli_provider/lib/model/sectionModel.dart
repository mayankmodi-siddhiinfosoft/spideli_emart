import 'package:spideliprovider/model/admin_commission_model.dart';
import 'package:spideliprovider/utils/localized_name.dart';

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
  String? id;
  bool? isActive;
  bool? dineInActive;
  String? serviceTypeFlag;
  String? delivery_charge;
  int? nearByRadius;
  AdminCommissionModel? adminCommision;

  SectionModel(
      {this.referralAmount,
        this.serviceType,
        this.color,
        this.name,
        this.names,
        this.sectionImage,
        this.id,
        this.isActive,
        this.adminCommision,
        this.dineInActive,
        this.delivery_charge,
        this.nearByRadius,
        this.serviceTypeFlag});

  SectionModel.fromJson(Map<String, dynamic> json) {
    referralAmount = json['referralAmount'] ?? '';
    serviceType = json['serviceType'] ?? '';
    color = json['color'];
    name = json['name'];
    names = LocalizedName.parse(json['names']);
    sectionImage = json['sectionImage'];
    id = json['id'];
    adminCommision = json.containsKey('adminCommision') ? AdminCommissionModel.fromJson(json['adminCommision']) : null;
    isActive = json['isActive'];
    dineInActive = json['dine_in_active'] ?? false;
    serviceTypeFlag = json['serviceTypeFlag'] ?? '';
    delivery_charge = json['delivery_charge'] ?? '';
    // Stored as a number or as text; a text default here failed the sign-in.
    final rawRadius = json['nearByRadius'];
    nearByRadius = rawRadius is num && rawRadius.isFinite ? rawRadius.toInt() : int.tryParse(rawRadius?.toString() ?? '') ?? 50000;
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
    if (adminCommision != null) {
      data['adminCommision'] = adminCommision!.toJson();
    }
    data['id'] = id;
    data['isActive'] = isActive;
    data['dine_in_active'] = dineInActive;
    data['serviceTypeFlag'] = serviceTypeFlag;
    data['delivery_charge'] = delivery_charge;
    data['nearByRadius'] = nearByRadius;
    return data;
  }
}