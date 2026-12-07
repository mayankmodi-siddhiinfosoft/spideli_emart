import 'dart:convert';

import 'package:customer/models/payment_model/pay_fast_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/payment/payment_page.dart';
import 'package:customer/payment/paystack/pay_stack_url_model.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class PayStackURLGen {
  /// The checkout's page; null when Paystack refused or did not answer (no
  /// page was opened: nothing can have been paid).
  static Future payStackURLGen({required String amount, required String secretKey, required String currency, required UserModel userModel}) async {
    try {
      final response = await http
          .post(
            Uri.parse('https://api.paystack.co/transaction/initialize'),
            body: {"email": userModel.email, "amount": amount, "currency": currency},
            headers: {"Authorization": "Bearer $secretKey"},
          )
          .timeout(TransactionGuard.gatewayLimit);
      // Not logged: the body carries the transaction access_code.
      final data = jsonDecode(response.body);
      if (data["status"] != true) return null;
      return PayStackUrlModel.fromJson(data);
    } catch (e) {
      debugPrint('paystack checkout: ${e.runtimeType}');
      return null;
    }
  }

  /// Whether a `/transaction/verify` answer is a paid transaction. Its top
  /// `status` only says the API call worked: it is true for a cancelled or
  /// abandoned checkout too, so paid means the transaction's own status.
  static bool isPaid(dynamic data) => stateOf(data) == PaymentAnswer.paid;

  /// What a `/transaction/verify` answer says; unknown when it is not one, or
  /// while the payment is under way.
  static PaymentAnswer stateOf(dynamic data) {
    final transaction = data is Map ? data["data"] : null;
    if (data is! Map || data["status"] != true || transaction is! Map) return PaymentAnswer.unknown;
    return switch (transaction["status"]) {
      "success" => PaymentAnswer.paid,
      "failed" || "reversed" => PaymentAnswer.notPaid,
      // Opened and not paid.
      "abandoned" => PaymentAnswer.open,
      _ => PaymentAnswer.unknown,
    };
  }

  /// Asks Paystack for the transaction's state; throws without an answer.
  static Future<PaymentAnswer> transactionState({required String reference, required String secretKey}) async {
    final response = await http.get(
      Uri.parse("https://api.paystack.co/transaction/verify/$reference"),
      headers: {"Authorization": "Bearer $secretKey"},
    ).timeout(PaymentPage.askLimit);
    // Not logged: the body carries the reusable card authorization_code.
    return stateOf(jsonDecode(response.body));
  }

  /// True paid, false not paid, null not known.
  static Future<bool?> verifyTransaction({
    required String reference,
    required String secretKey,
    required String amount,
  }) async {
    try {
      return switch (await transactionState(reference: reference, secretKey: secretKey)) {
        PaymentAnswer.paid => true,
        PaymentAnswer.notPaid || PaymentAnswer.open => false,
        PaymentAnswer.unknown => null,
      };
    } catch (e) {
      debugPrint('paystack verify: ${e.runtimeType}');
      return null;
    }
  }

  /// PayFast's page. Without an answer, a page that posts the same form: the
  /// web view then loads it, or shows its own "Try again".
  static Future<String> getPayHTML({required String amount, required PayFastModel payFastSettingData, required UserModel userModel}) async {
    final String newUrl = 'https://${payFastSettingData.isSandbox == false ? "www" : "sandbox"}.payfast.co.za/eng/process';
    final Map<String, dynamic> body = {
      'merchant_id': payFastSettingData.merchantId,
      'merchant_key': payFastSettingData.merchantKey,
      'amount': amount,
      'item_name': "goRide online payment",
      'return_url': payFastSettingData.returnUrl,
      'cancel_url': payFastSettingData.cancelUrl,
      'notify_url': payFastSettingData.notifyUrl,
      'name_first': userModel.firstName,
      'name_last': userModel.lastName,
      'email_address': userModel.email,
    };
    try {
      final response = await http.post(Uri.parse(newUrl), body: body).timeout(TransactionGuard.gatewayLimit);
      // Not logged: the page can echo the posted form (merchant key, payer's name and email).
      if (response.statusCode < 500 && response.body.isNotEmpty) return response.body;
    } catch (e) {
      debugPrint('payfast: ${e.runtimeType}');
    }
    return formPage(newUrl, body);
  }

  @visibleForTesting
  static String formPage(String url, Map<String, dynamic> fields) {
    const HtmlEscape escape = HtmlEscape();
    return '<!doctype html><html><body onload="document.forms[0].submit()"><form method="post" action="${escape.convert(url)}">'
        '${[for (final f in fields.entries) '<input type="hidden" name="${escape.convert(f.key)}" value="${escape.convert('${f.value ?? ''}')}">'].join()}'
        '</form></body></html>';
  }
}
