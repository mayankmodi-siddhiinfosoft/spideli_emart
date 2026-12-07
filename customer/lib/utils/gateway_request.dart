import 'dart:developer';

import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:get/get.dart';

/// The steps of a checkout before a payment gateway takes the money (spec F27).
abstract final class GatewayRequest {
  /// Whether the server can be reached. Tells the customer when not.
  static Future<bool> online() async {
    try {
      await TransactionGuard.requireOnline();
      return true;
    } catch (e) {
      TransactionGuard.show(e);
      return false;
    }
  }

  /// Whether a payment of [scope] may start: online, and no earlier attempt of
  /// it is still to be confirmed or saved. Tells the customer when not.
  /// [paidOnly]: only a payment a gateway already took (the guard itself knows
  /// the earlier attempts of a payment sent through it). [oneAtATime]: every
  /// payment of [scope] already taken, not only the last one's.
  static Future<bool> ready(String scope, {bool paidOnly = false, bool oneAtATime = false}) async {
    try {
      await TransactionGuard.requireOnline();
      final String? id = AttemptIds.open(scope);
      bool earlier(PendingTransaction p) =>
          p.scope == scope ? !paidOnly : (oneAtATime ? p.scope.startsWith('$scope|') : id != null && p.scope == '$scope|$id');
      for (final PendingTransaction p in TransactionGuard.pending.where(earlier)) {
        await TransactionGuard.settlePending();
        if (TransactionGuard.pending.contains(p)) throw UnconfirmedException(paid: p.paid);
        // It went through: the guard has just said so.
        if (p.paid || id == null || AttemptIds.open(scope) != id) return false;
      }
      return true;
    } catch (e) {
      ShowToastDialog.closeLoader();
      TransactionGuard.show(e);
      return false;
    }
  }

  /// A request to a gateway that takes no money by itself (opens its checkout):
  /// its answer, or null once the loader is closed and the customer told (an
  /// answer of null is a refusal). [failed] takes the message instead and
  /// returns true when it did.
  static Future<T?> send<T extends Object>(Future<T?> Function() request, {String refused = 'Something went wrong, please contact admin.', bool Function(String message)? failed}) async {
    try {
      return await TransactionGuard.gateway<T?>(request) ?? (throw StateError('refused'));
    } catch (e) {
      log('gateway request: $e');
      ShowToastDialog.closeLoader();
      if (failed == null || !failed(TransactionGuard.messageOf(e) ?? refused)) TransactionGuard.show(e, refused: refused);
      return null;
    }
  }

  /// Whether a payment page closed as paid ([PaymentPage]: true, false, or null
  /// when it is not known, which is never called failed). Tells the customer.
  static bool paid(Object? answer, {String paid = 'Payment Successful!!', String? notPaid = 'Payment UnSuccessful!!'}) {
    if (answer == true) {
      ShowToastDialog.showToast(paid.tr);
    } else if (answer == null) {
      TransactionGuard.show(const UnconfirmedException());
    } else if (notPaid != null) {
      ShowToastDialog.showToast(notPaid.tr);
    }
    return answer == true;
  }

  /// PayPal reports a payment just before it closes its own page: [step] runs
  /// once it is closed, so that is not taken for the customer leaving.
  static Future<void> afterPage(Future<void> Function() step) => Future<void>.delayed(const Duration(milliseconds: 50), step);

  /// Whether [error] is PayPal's answer that never came, when the payment was
  /// being made: it may have been. The customer is told, and the PayPal page
  /// (which can ask again) stays.
  static bool payPalUnanswered(Object? error) {
    final Object? message = error is Map ? error['message'] : null;
    if (message == null || message is String) return false;
    TransactionGuard.show(const UnconfirmedException());
    return true;
  }
}
