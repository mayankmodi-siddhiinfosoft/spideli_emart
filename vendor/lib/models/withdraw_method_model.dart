class WithdrawMethodModel {
  String? id;
  String? userId;

  /// The store this method pays out to. Payouts and wallets are per store, so
  /// each store keeps its own method. Absent on methods saved before a vendor
  /// could own several stores; those belong to the whole account.
  String? vendorID;
  FlutterWave? flutterWave;
  Paypal? paypal;
  RazorpayModel? razorpay;
  Stripe? stripe;

  /// MyCoolPay (#92): the operator and Cameroon number the admin pays.
  MyCoolPayWithdraw? myCoolPay;

  WithdrawMethodModel({this.id, this.userId, this.vendorID, this.flutterWave, this.stripe, this.razorpay, this.paypal, this.myCoolPay});

  WithdrawMethodModel.fromJson(Map<String, dynamic> json) {
    id = json['id'] ?? "";
    userId = json['userId'] ?? "";
    vendorID = json['vendorID'];
    flutterWave = json['flutterwave'] != null ? FlutterWave.fromJson(json['flutterwave']) : null;
    stripe = json['stripe'] != null ? Stripe.fromJson(json['stripe']) : null;
    razorpay = json['razorpay'] != null ? RazorpayModel.fromJson(json['razorpay']) : null;
    paypal = json['paypal'] != null ? Paypal.fromJson(json['paypal']) : null;
    myCoolPay = json['mycoolpay'] is Map ? MyCoolPayWithdraw.fromJson(Map<String, dynamic>.from(json['mycoolpay'] as Map)) : null;
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['id'] = id;
    data['userId'] = userId;
    if (vendorID != null) {
      data['vendorID'] = vendorID;
    }
    if (flutterWave != null) {
      data['flutterwave'] = flutterWave!.toJson();
    }
    if (razorpay != null) {
      data['razorpay'] = razorpay!.toJson();
    }
    if (paypal != null) {
      data['paypal'] = paypal!.toJson();
    }
    if (stripe != null) {
      data['stripe'] = stripe!.toJson();
    }
    if (myCoolPay != null) {
      data['mycoolpay'] = myCoolPay!.toJson();
    }
    return data;
  }
}

class FlutterWave {
  String? name;
  String? accountNumber;
  String? bankCode;

  FlutterWave({this.name, this.accountNumber, this.bankCode});

  FlutterWave.fromJson(Map<String, dynamic> json) {
    name = json['name'] ?? "FlutterWave";
    accountNumber = json['accountNumber'];
    bankCode = json['bankCode'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['name'] = name;
    data['accountNumber'] = accountNumber;
    data['bankCode'] = bankCode;
    return data;
  }
}

class Stripe {
  String? name;
  String? accountId;

  Stripe({this.name, this.accountId});

  Stripe.fromJson(Map<String, dynamic> json) {
    name = json['name'] ?? "Stripe";
    accountId = json['accountId'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['name'] = name;
    data['accountId'] = accountId;
    return data;
  }
}

class RazorpayModel {
  String? accountId;
  String? name;

  RazorpayModel({this.name, this.accountId});

  RazorpayModel.fromJson(Map<String, dynamic> json) {
    accountId = json['accountId'];
    name = json['name'] ?? "RazorPay";
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['accountId'] = accountId;
    data['name'] = name;
    return data;
  }
}

class Paypal {
  String? name;
  String? email;

  Paypal({this.name, this.email});

  Paypal.fromJson(Map<String, dynamic> json) {
    name = json['name'] ?? "PayPal";
    email = json['email'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['name'] = name;
    data['email'] = email;
    return data;
  }
}

/// A MyCoolPay payout (#92): where the admin sends the money. The app only
/// stores it; the payout itself is made by a server with the private key.
class MyCoolPayWithdraw {
  /// `MCP` (MyCoolPay wallet), `CM_MOMO` (MTN Mobile Money), `CM_OM` (Orange Money).
  static const List<String> operators = ['MCP', 'CM_MOMO', 'CM_OM'];

  /// The operator's name as shown to the store.
  static String labelOf(String? operator) => switch (operator) {
        'CM_MOMO' => 'MTN Mobile Money',
        'CM_OM' => 'Orange Money',
        _ => 'MyCoolPay wallet',
      };

  String? operator;

  /// The 9-digit Cameroon number, without +237.
  String? phoneNumber;

  MyCoolPayWithdraw({this.operator, this.phoneNumber});

  MyCoolPayWithdraw.fromJson(Map<String, dynamic> json) {
    operator = json['operator']?.toString();
    phoneNumber = json['phoneNumber']?.toString();
  }

  Map<String, dynamic> toJson() => {'operator': operator, 'phoneNumber': phoneNumber};
}
