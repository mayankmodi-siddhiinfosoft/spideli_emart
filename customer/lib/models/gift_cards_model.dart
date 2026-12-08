
import 'package:cloud_firestore/cloud_firestore.dart';

class GiftCardsModel {
  Timestamp? createdAt;
  String? image;
  String? expiryDay;
  String? id;
  String? message;
  String? title;
  bool? isEnable;

  /// The regions where the admin offers the card (spec F45). Empty: every
  /// region (the cards made before regions were chosen).
  List<String> regionIds = const [];

  GiftCardsModel({this.createdAt, this.image, this.expiryDay, this.id, this.message, this.title, this.isEnable, this.regionIds = const []});

  /// Whether a customer in [regionId] is offered the card. A card for some
  /// regions only is not offered while the customer's region is unknown.
  bool offeredIn(String? regionId) => regionIds.isEmpty || (regionId != null && regionIds.contains(regionId));

  GiftCardsModel.fromJson(Map<String, dynamic> json) {
    createdAt = json['createdAt'];
    image = json['image'];
    expiryDay = json['expiryDay'];
    id = json['id'];
    message = json['message'];
    title = json['title'];
    isEnable = json['isEnable'];
    final dynamic regions = json['regionIds'];
    regionIds = regions is Iterable ? [for (final r in regions) if (r != null && '$r'.trim().isNotEmpty) '$r'.trim()] : const [];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['createdAt'] = createdAt;
    data['image'] = image;
    data['expiryDay'] = expiryDay;
    data['id'] = id;
    data['message'] = message;
    data['title'] = title;
    data['isEnable'] = isEnable;
    if (regionIds.isNotEmpty) data['regionIds'] = regionIds;
    return data;
  }
}
