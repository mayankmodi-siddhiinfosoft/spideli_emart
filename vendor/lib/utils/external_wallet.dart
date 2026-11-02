import 'package:get/get.dart';

/// The toast shown when Razorpay hands a payment to an external wallet app
/// (Paytm, PhonePe ...): one sentence with the wallet's name in it, so it
/// never ends in a bare "via".
class ExternalWallet {
  ExternalWallet._();

  static String processingMessage(String? walletName) {
    final String name = walletName?.trim() ?? '';
    return name.isEmpty ? 'Payment processing...'.tr : 'Payment processing via @wallet'.trParams({'wallet': name});
  }
}
