import 'package:customer/utils/traffic_pricing_rules.dart';

class VehicleType {
  String? shortDescription;
  String? vehicleIcon;
  String? name;
  String? description;
  String? id;
  bool? isActive;
  String? capacity;
  String? supportedVehicle;
  num? delivery_charges_per_km;
  num? minimum_delivery_charges;
  num? minimum_delivery_charges_within_km;

  /// `pricePerMinute`: `{ "<regionId>": number }` (client point 103). A region
  /// missing from it charges no time.
  Map<String, dynamic>? pricePerMinute;

  VehicleType(
      {this.shortDescription,
      this.vehicleIcon,
      this.name,
      this.description,
      this.id,
      this.isActive,
      this.capacity,
      this.delivery_charges_per_km,
      this.minimum_delivery_charges,
      this.minimum_delivery_charges_within_km,
      this.pricePerMinute,
      this.supportedVehicle});

  VehicleType.fromJson(Map<String, dynamic> json) {
    shortDescription = json['short_description'];
    vehicleIcon = json['vehicle_icon'];
    name = json['name'];
    description = json['description'];
    id = json['id'];
    isActive = json['isActive'];
    capacity = json['capacity'];
    delivery_charges_per_km = json['delivery_charges_per_km'] ?? 0.0;
    minimum_delivery_charges = json['minimum_delivery_charges'] ?? 0.0;
    minimum_delivery_charges_within_km = json['minimum_delivery_charges_within_km'] ?? 0.0;
    supportedVehicle = json['supported_vehicle'];
    pricePerMinute = json['pricePerMinute'] is Map ? Map<String, dynamic>.from(json['pricePerMinute'] as Map) : null;
  }

  /// The price per minute in [regionId], 0 when it has none.
  double perMinuteIn(String? regionId) => regionId == null ? 0 : trafficAmount(pricePerMinute?[regionId]);

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['short_description'] = shortDescription;
    data['vehicle_icon'] = vehicleIcon;
    data['name'] = name;
    data['description'] = description;
    data['id'] = id;
    data['isActive'] = isActive;
    data['capacity'] = capacity;
    data['supported_vehicle'] = supportedVehicle;
    data['delivery_charges_per_km'] = delivery_charges_per_km;
    data['minimum_delivery_charges'] = minimum_delivery_charges;
    data['minimum_delivery_charges_within_km'] = minimum_delivery_charges_within_km;
    if (pricePerMinute != null) data['pricePerMinute'] = pricePerMinute;
    return data;
  }
}
