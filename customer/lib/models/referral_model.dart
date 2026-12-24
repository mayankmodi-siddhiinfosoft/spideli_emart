class ReferralModel {
  String? id;
  String? referralCode;
  String? referralBy;

  ReferralModel({this.id,this.referralCode, this.referralBy});

  /// Read as text, so a code another system saved as a number is read
  /// instead of throwing (client point 72: the page showed the code "null").
  ReferralModel.fromJson(Map<String, dynamic> json) {
    id = json['id']?.toString();
    referralCode = json['referralCode']?.toString();
    referralBy = json['referralBy']?.toString();
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['id'] = id;
    data['referralCode'] = referralCode;
    data['referralBy'] = referralBy;
    return data;
  }
}
