/// One wallet movement per order and purpose, whatever the number of tries.
///
/// A delivery's completion pays several people (the driver, the customer's
/// cashback, the referrer). It can fail half-way and be retried, and the
/// Driver and Store apps can both complete a self-delivery order. Each
/// payment therefore has a deterministic `wallet` row id (e.g.
/// `cashback_<orderId>`); the row and the user's `wallet_amount` are written
/// in ONE transaction that first checks the row does not exist (here with the
/// order's status: `StoreOrderTransaction`).
abstract final class WalletOnce {
  /// The `wallet` row ids shared with the Store app.
  static String cashbackRowId(String orderId) => 'cashback_$orderId';
  static String driverRowId(String orderId) => 'driver_$orderId';
  static String referralRowId(String orderId) => 'referral_$orderId';
}
