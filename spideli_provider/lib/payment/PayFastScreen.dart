// ignore_for_file: file_names

import 'package:flutter/material.dart';
import 'package:spideliprovider/model/payment_model/pay_fast_model.dart';
import 'package:spideliprovider/payment/payment_page.dart';
import 'package:webview_flutter/webview_flutter.dart';

class PayFastScreen extends StatefulWidget {
  final String htmlData;
  final PayFastModel payFastSettingData;

  const PayFastScreen({super.key, required this.htmlData, required this.payFastSettingData});

  @override
  State<PayFastScreen> createState() => _PayFastScreenState();
}

class _PayFastScreenState extends State<PayFastScreen> with PaymentPage<PayFastScreen> {
  @override
  void initState() {
    super.initState();
    openPage();
  }

  @override
  Future<void> loadPage(WebViewController web) => web.loadHtmlString(widget.htmlData);

  // PayFast's form is posted to it: its address alone opens nothing.
  @override
  bool reloadsFromStart(Uri address) => address.path == '/eng/process';

  @override
  NavigationDecision onNavigation(String url) {
    if (url == widget.payFastSettingData.returnUrl) {
      closePage<bool>(true);
    } else if (url == widget.payFastSettingData.notifyUrl) {
      closePage<bool>(false);
    } else if (url == widget.payFastSettingData.cancelUrl) {
      _showMyDialog();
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
          leading: GestureDetector(
            onTap: () {
              _showMyDialog();
            },
            child: const Icon(
              Icons.arrow_back,
            ),
          ),
        ),
        body: pageView(context),
      ),
    );
  }

  Future<void> _showMyDialog() => confirmLeave(question: 'cancelPayment?', leave: 'Exit', stay: 'Continue Payment');
}
