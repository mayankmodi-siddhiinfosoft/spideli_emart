import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/payment/payment_page.dart';
import 'package:webview_flutter/webview_flutter.dart';

class MercadoPagoScreen extends StatefulWidget {
  final String initialURl;

  const MercadoPagoScreen({
    super.key,
    required this.initialURl,
  });

  @override
  State<MercadoPagoScreen> createState() => _MercadoPagoScreenState();
}

class _MercadoPagoScreenState extends State<MercadoPagoScreen> with PaymentPage<MercadoPagoScreen> {
  @override
  void initState() {
    super.initState();
    openPage();
  }

  @override
  Future<void> loadPage(WebViewController web) => web.loadRequest(Uri.parse(widget.initialURl));

  @override
  NavigationDecision onNavigation(String url) {
    final Uri? uri = Uri.tryParse(url);
    if (url.contains('${globalUrl}payment/success')) {
      closePage<bool>(PaymentPage.returnStatus(uri, silent: true));
      return NavigationDecision.prevent;
    }
    if (url.contains('${globalUrl}payment/failure') || url.contains('${globalUrl}payment/pending')) {
      // Pending is not "not paid".
      closePage<bool>(url.contains('${globalUrl}payment/pending') ? null : false);
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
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

  Future<void> _showMyDialog() => confirmLeave(question: 'Are you sure want to cancel payment?');
}
