import 'package:spideliprovider/model/cancellation_info.dart';
import 'package:spideliprovider/utils/product_service_commission.dart';

/// What a provider's credit for a booking really came to.
class ProviderCreditNet {
  const ProviderCreditNet({this.credit = 0, this.adminCommission = 0, this.productService = 0});

  final double credit;
  final double adminCommission;
  final double productService;

  /// What taking it back does to the balance: the credit goes, the commissions return.
  double get balanceChange => adminCommission + productService - credit;
}

/// A customer who cancels after Accept is refunded by their own app, which may
/// not move the provider's balance (`walletSameOrPayer` in the rules). The
/// provider credited at Accept gives it back here instead, once, on opening the
/// app or their wallet. Pure, so it is unit tested; the writes are
/// `FireStoreUtils.reverseCancelledCredits`.
abstract final class ProviderCreditReversal {
  /// On the booking, written with the reversal. A panel that takes the credit
  /// back itself sets it too, or the provider is debited twice.
  static const String marker = 'providerCreditReversed';

  static const String rowSuffix = 'reversal';

  static String creditRowId(String orderId) => 'providerreversal_$orderId';

  static String adminRowId(String orderId) => 'providerreversal_admin_$orderId';

  /// Earlier cancellations stay as they are: taking money back for them is the
  /// admin's decision, not something a provider should find after an update.
  static final DateTime since = DateTime.utc(2026, 11, 3);

  static bool isDue(Map<String, dynamic> booking) {
    if (booking['status'] != 'Order Cancelled' || booking['providerCredited'] != true || booking[marker] == true) return false;
    // Only the customer's cancellation: an admin's is the panel's to settle.
    if (booking['cancelledBy'] != 'customer') return false;
    final DateTime? at = CancellationInfo.parseAt(booking['cancelledAt'])?.toDate();
    return at != null && !at.isBefore(since);
  }

  /// What [rows] (the booking's `wallet` rows) really moved on the provider's
  /// balance. Customer builds before 3 Nov 2026 also wrote rows for the provider
  /// that moved nothing: those say `wallet`, the real ones `Wallet`.
  static ProviderCreditNet netOf(Iterable<Map<String, dynamic>> rows, String providerId) {
    double credit = 0;
    double admin = 0;
    double productService = 0;
    for (final Map<String, dynamic> row in rows) {
      if (row['transactionUser'] != 'provider' || row['user_id'] != providerId || row['payment_method'] != 'Wallet') continue;
      final double amount = double.tryParse('${row['amount'] ?? ''}') ?? 0;
      final double signed = row['isTopUp'] == true ? amount : -amount;
      final String note = '${row['note'] ?? ''}';
      if (note == ProductServiceCommission.deductedNote || note == ProductServiceCommission.refundNote) {
        productService -= signed;
      } else if (note.startsWith('Admin commission')) {
        admin -= signed;
      } else {
        credit += signed;
      }
    }
    return ProviderCreditNet(credit: credit < 0 ? 0 : credit, adminCommission: admin < 0 ? 0 : admin, productService: productService < 0 ? 0 : productService);
  }
}
