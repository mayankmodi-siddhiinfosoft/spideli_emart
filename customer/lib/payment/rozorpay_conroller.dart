import 'dart:convert';

import 'package:customer/models/payment_model/razorpay_model.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:http/http.dart' as http;

import '../constant/constant.dart';

class RazorPayController {
  /// Creates the Razorpay order of [amount] (major units: rupees) in
  /// [currency], sent in its smallest unit (paise) exactly: 105.50 INR is
  /// 10550 paise, not 106 rupees. Razorpay is offered for INR only
  /// (GatewayCharge, FinanceGateways).
  Future<CreateRazorPayOrderModel?> createOrderRazorPay({required double amount, required RazorPayModel? razorpayModel, String currency = 'INR'}) async {
    final String orderId = DateTime.now().millisecondsSinceEpoch.toString();
    RazorPayModel razorPayData = razorpayModel!;
    print("we Enter In");
    const url = "${Constant.globalUrl}payments/razorpay/createorder";
    print(orderId);
    final response = await http.post(
      Uri.parse(url),
      body: {
        "amount": (amount * 100).round().toString(),
        "receipt_id": orderId,
        "currency": currency,
        "razorpaykey": razorPayData.razorpayKey,
        "razorPaySecret": razorPayData.razorpaySecret,
        "isSandBoxEnabled": razorPayData.isSandboxEnabled.toString(),
      },
    );

    if (response.statusCode == 500) {
      return null;
    } else {
      final data = jsonDecode(response.body);
      print(data);

      return CreateRazorPayOrderModel.fromJson(data);
    }
  }
}
