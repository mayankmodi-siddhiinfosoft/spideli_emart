import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:spideliprovider/payment/payment_page.dart';
import 'package:spideliprovider/payment/xenditModel.dart';
import 'package:webview_flutter/webview_flutter.dart';

class XenditScreen extends StatefulWidget {
  final String initialURl;
  final String transId;
  final String apiKey;

  const XenditScreen({super.key, required this.initialURl, required this.transId, required this.apiKey});

  @override
  State<XenditScreen> createState() => _XenditScreenState();
}

class _XenditScreenState extends State<XenditScreen> with PaymentPage<XenditScreen> {
  @override
  void initState() {
    super.initState();
    openPage(clearCache: true);
    pollPayment(const Duration(seconds: 4));
  }

  @override
  Future<void> loadPage(WebViewController web) => web.loadRequest(Uri.parse(widget.initialURl));

  @override
  Future<PaymentAnswer> askGateway() async => switch ((await checkStatus(paymentId: widget.transId)).status) {
        'PAID' || 'SETTLED' => PaymentAnswer.paid,
        'FAILED' || 'EXPIRED' => PaymentAnswer.notPaid,
        'PENDING' => PaymentAnswer.open,
        _ => PaymentAnswer.unknown,
      };

  Future<XenditModel> checkStatus({required String paymentId}) async {
    final response = await http.get(
      Uri.parse('https://api.xendit.co/v2/invoices/$paymentId'),
      headers: {'Content-Type': 'application/json', 'Authorization': generateBasicAuthHeader(widget.apiKey)},
    ).timeout(PaymentPage.askLimit);
    return response.statusCode == 200 ? XenditModel.fromJson(jsonDecode(response.body)) : XenditModel();
  }

  String generateBasicAuthHeader(String apiKey) => 'Basic ${base64Encode(utf8.encode('$apiKey:'))}';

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
