import 'package:cloud_firestore/cloud_firestore.dart';

class GiftCardsOrderModel {
  String? price;
  Timestamp? expireDate;
  Timestamp? createdDate;
  String? message;
  String? id;
  String? giftId;
  String? giftTitle;
  String? giftCode;
  String? giftPin;
  bool? redeem;
  String? paymentType;
  String? userid;
  bool? isPasswordShow;

  /// Where the card was bought, and that region's currency code (spec F45):
  /// it is redeemed there only. Absent on cards bought before, which are
  /// redeemed anywhere. Written once, at the purchase.
  String? regionId;
  String? currency;

  GiftCardsOrderModel(
      {this.price, this.id, this.expireDate, this.createdDate, this.giftTitle, this.message, this.giftId, this.giftCode, this.giftPin, this.redeem, this.paymentType, this.userid, this.regionId, this.currency});

  GiftCardsOrderModel.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    price = json['price'];
    expireDate = json['expireDate'];
    createdDate = json['createdDate'];
    giftTitle = json['giftTitle'];
    message = json['message'];
    giftId = json['giftId'];
    giftCode = json['giftCode'];
    giftPin = json['giftPin'];
    redeem = json['redeem'];
    paymentType = json['paymentType'];
    userid = json['userid'];
    regionId = _text(json['regionId']);
    currency = _text(json['currency']);
  }

  static String? _text(dynamic value) {
    final String text = (value ?? '').toString().trim();
    return text.isEmpty ? null : text;
  }

  /// Whether a customer in [customerRegionId] may redeem the card: a card
  /// bought in a region only there; one bought before regions, anywhere.
  bool usableIn(String? customerRegionId) => regionId == null || regionId == customerRegionId;

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['id'] = id;
    data['price'] = price;
    data['expireDate'] = expireDate;
    data['createdDate'] = createdDate;
    data['message'] = message;
    data['giftId'] = giftId;
    data['giftTitle'] = giftTitle;
    data['giftCode'] = giftCode;
    data['giftPin'] = giftPin;
    data['redeem'] = redeem;
    data['paymentType'] = paymentType;
    data['userid'] = userid;
    if (regionId != null) data['regionId'] = regionId;
    if (currency != null) data['currency'] = currency;
    return data;
  }
}
