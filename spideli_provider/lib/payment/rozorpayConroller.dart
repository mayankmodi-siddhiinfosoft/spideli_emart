import 'dart:convert';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/payment_model/razorpay_model.dart';
import 'package:spideliprovider/payment/createRazorPayOrderModel.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class RazorPayController {
  Future<CreateRazorPayOrderModel?> createOrderRazorPay({required int amount, required RazorPayModel? razorpayModel}) async {
    final String orderId = DateTime.now().millisecondsSinceEpoch.toString();
    RazorPayModel razorPayData = razorpayModel!;
    const url = "${globalUrl}payments/razorpay/createorder";
    // Null without an answer too: only the order is made here, nothing is paid.
    try {
      final response = await http
          .post(
            Uri.parse(url),
            body: {
              "amount": (amount * 100).toString(),
              "receipt_id": orderId,
              "currency": "INR",
              "razorpaykey": razorPayData.razorpayKey,
              "razorPaySecret": razorPayData.razorpaySecret,
              "isSandBoxEnabled": razorPayData.isSandboxEnabled.toString(),
            },
          )
          .timeout(TransactionGuard.gatewayLimit);
      if (response.statusCode >= 500) return null;
      return CreateRazorPayOrderModel.fromJson(jsonDecode(response.body));
    } catch (e) {
      debugPrint('razorpay order: ${e.runtimeType}');
      return null;
    }
  }
}
