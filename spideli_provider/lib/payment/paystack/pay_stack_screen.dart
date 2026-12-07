import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/payment/payment_page.dart';
import 'package:spideliprovider/payment/paystack/paystack_url_genrater.dart';
import 'package:spideliprovider/themes/app_them_data.dart';
import 'package:webview_flutter/webview_flutter.dart';

class PayStackScreen extends StatefulWidget {
  final String initialURl;
  final String reference;
  final String amount;
  final String secretKey;
  final String callBackUrl;

  const PayStackScreen({super.key, required this.initialURl, required this.reference, required this.amount, required this.secretKey, required this.callBackUrl});

  @override
  State<PayStackScreen> createState() => _PayStackScreenState();
}

class _PayStackScreenState extends State<PayStackScreen> with PaymentPage<PayStackScreen> {
  @override
  void initState() {
    super.initState();
    openPage();
  }

  @override
  Future<void> loadPage(WebViewController web) => web.loadRequest(Uri.parse(widget.initialURl));

  // Only Paystack's own answer says paid, never its return page.
  @override
  NavigationDecision onNavigation(String url) {
    final String back = '?trxref=${widget.reference}&reference=${widget.reference}';
    if (url == '${widget.callBackUrl}$back' || url == 'https://hello.pstk.xyz/callback' || url == 'https://standard.paystack.co/close') {
      confirmPayment();
    } else if (url.contains('success')) {
      checkPayment();
    } else if (url.contains('failed')) {
      leavePage();
    }
    return NavigationDecision.navigate;
  }

  @override
  Future<PaymentAnswer> askGateway() => PayStackURLGen.transactionState(secretKey: widget.secretKey, reference: widget.reference);

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _showMyDialog();
      },
      child: Scaffold(
        appBar: AppBar(
            backgroundColor: AppThemeData.grey50,
            title: Text("Payment".tr),
            centerTitle: false,
            leading: GestureDetector(
              onTap: () {
                _showMyDialog();
              },
              child: const Icon(
                Icons.arrow_back,
              ),
            )),
        body: pageView(context),
      ),
    );
  }

  Future<void> _showMyDialog() => confirmLeave(question: 'cancelPayment?');
}
