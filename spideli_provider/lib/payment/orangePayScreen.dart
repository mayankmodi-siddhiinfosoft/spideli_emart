// ignore_for_file: must_be_immutable

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:spideliprovider/model/payment_model/orange_money.dart';
import 'package:spideliprovider/payment/payment_page.dart';
import 'package:webview_flutter/webview_flutter.dart';

class OrangeMoneyScreen extends StatefulWidget {
  String initialURl;
  OrangeMoney orangePay;
  String accessToken = '';
  String payToken = '';
  String orderId = '';
  String amount = '';

  OrangeMoneyScreen({
    super.key,
    required this.initialURl,
    required this.orangePay,
    required this.accessToken,
    required this.payToken,
    required this.orderId,
    required this.amount,
  });

  @override
  State<OrangeMoneyScreen> createState() => _OrangeMoneyScreenState();
}

class _OrangeMoneyScreenState extends State<OrangeMoneyScreen> with PaymentPage<OrangeMoneyScreen> {
  @override
  void initState() {
    super.initState();
    openPage(clearCache: true);
    pollPayment(const Duration(seconds: 3));
  }

  @override
  Future<void> loadPage(WebViewController web) => web.loadRequest(Uri.parse(widget.initialURl));

  @override
  Future<PaymentAnswer> askGateway() async => answerOf(await _transactionStatus());

  /// INITIATED: the customer has not confirmed yet. PENDING: confirmed, its
  /// result is not known yet.
  static PaymentAnswer answerOf(String status) => switch (status) {
        'SUCCESS' => PaymentAnswer.paid,
        'FAILED' || 'CANCELLED' || 'EXPIRED' => PaymentAnswer.notPaid,
        'INITIATED' => PaymentAnswer.open,
        _ => PaymentAnswer.unknown,
      };

  Future<String> _transactionStatus() async {
    final String apiUrl = widget.orangePay.isSandbox == true
        ? 'https://api.orange.com/orange-money-webpay/dev/v1/transactionstatus'
        : 'https://api.orange.com/orange-money-webpay/cm/v1/transactionstatus';
    final response = await http
        .post(
          Uri.parse(apiUrl),
          headers: {'Authorization': 'Bearer ${widget.accessToken}', 'Content-Type': 'application/json', 'Accept': 'application/json'},
          body: json.encode({"order_id": widget.orderId, "amount": widget.amount, "pay_token": widget.payToken}),
        )
        .timeout(PaymentPage.askLimit);
    return response.statusCode == 201 ? '${jsonDecode(response.body)['status'] ?? ''}' : '';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _showMyDialog();
      },
      child: Scaffold(
        appBar: AppBar(
            backgroundColor: Colors.black,
            centerTitle: false,
            leading: GestureDetector(
              onTap: () {
                _showMyDialog();
              },
              child: const Icon(
                Icons.arrow_back,
                color: Colors.white,
              ),
            )),
        body: pageView(context),
      ),
    );
  }

  Future<void> _showMyDialog() => confirmLeave(question: 'cancelPayment?');
}
