import 'dart:convert';

import 'package:driver/models/payment_model/razorpay_model.dart';
import 'package:driver/payment/create_razor_pay_order_model.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constant/constant.dart';

class RazorPayController {
  Future<CreateRazorPayOrderModel?> createOrderRazorPay({required double amount, required RazorPayModel? razorpayModel}) async {
    final String orderId = DateTime.now().millisecondsSinceEpoch.toString();
    RazorPayModel razorPayData = razorpayModel!;
    const url = "${Constant.globalUrl}payments/razorpay/createorder";
    // Null without an answer too: only the order is made here, nothing is paid.
    try {
      final response = await http
          .post(
            Uri.parse(url),
            body: {
              "amount": (amount.round() * 100).toString(),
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
