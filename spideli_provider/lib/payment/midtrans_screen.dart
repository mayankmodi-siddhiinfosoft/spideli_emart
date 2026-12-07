import 'dart:io';

import 'package:flutter/material.dart';
import 'package:spideliprovider/payment/payment_page.dart';
import 'package:webview_flutter/webview_flutter.dart';

class MidtransScreen extends StatefulWidget {
  final String initialURl;

  const MidtransScreen({super.key, required this.initialURl});

  @override
  State<MidtransScreen> createState() => _MidtransScreenState();
}

class _MidtransScreenState extends State<MidtransScreen> with PaymentPage<MidtransScreen> {
  @override
  void initState() {
    super.initState();
    openPage(clearCache: true);
  }

  @override
  Future<void> loadPage(WebViewController web) => web.loadRequest(Uri.parse(widget.initialURl));

  @override
  NavigationDecision onNavigation(String url) {
    if (Platform.isIOS) {
      if (url.contains('/success')) {
        closePage<bool>(true);
      } else if (url.contains('/failed')) {
        closePage<bool>(false);
      }
    } else {
      closePage<bool>(Uri.tryParse(url)?.queryParameters['merchant_order_id'] != null);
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
