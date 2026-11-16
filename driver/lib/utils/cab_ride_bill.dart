import 'package:driver/constant/constant.dart';
import 'package:driver/models/cab_order_model.dart';
import 'package:driver/models/tax_model.dart';

/// The money of a Cab or Intercity ride, worked out the way the customer's
/// in-ride bill does (Customer app, `calculateTotalAmountAfterAccept`):
///
/// ```
/// total = (subTotal - coupon) + ride taxes on that
///       + platform fee recorded at booking + its taxes
/// ```
///
/// The driver's trip panel, the cash prompt at the end of a trip, the ride
/// details and the wallet credit all read it from here, so the driver collects
/// and is credited what the customer was shown.
abstract final class CabRideBill {
  /// The fare less the coupon.
  static double fareAfterCoupon(CabOrderModel order) => _amount(order.subTotal) - _amount(order.discount);

  /// The ride's taxes (its `taxSetting`) on the fare less the coupon.
  static double rideTax(CabOrderModel order) {
    final String base = fareAfterCoupon(order).toString();
    double tax = 0;
    for (final TaxModel t in order.taxSetting ?? const <TaxModel>[]) {
      tax += Constant.calculateTax(amount: base, taxModel: t);
    }
    return tax;
  }

  /// The platform fee the ride recorded when it was booked; 0 when it has none.
  static double platformFee(CabOrderModel order) {
    final double fee = _amount(order.platformFee);
    return fee > 0 ? fee : 0;
  }

  /// The platform fee's taxes, only together with a fee (as the customer's
  /// `PlatformFeeCharge.recorded`).
  static double platformTax(CabOrderModel order) {
    final double fee = platformFee(order);
    if (fee <= 0) return 0;
    double tax = 0;
    for (final TaxModel t in order.platformTax ?? const <TaxModel>[]) {
      tax += Constant.calculateTax(amount: fee.toString(), taxModel: t);
    }
    return tax;
  }

  /// What the customer owes on the ride.
  static double total(CabOrderModel order) => fareAfterCoupon(order) + rideTax(order) + platformFee(order) + platformTax(order);

  /// What the driver (or the company owner) is credited for a ride paid online
  /// or from the wallet: the fare less the coupon and the ride taxes on that.
  /// The platform fee and its taxes are the platform's.
  static double driverCredit(CabOrderModel order) => fareAfterCoupon(order) + rideTax(order);

  /// On a ride paid in cash, the part of what the driver collected that is the
  /// platform's: the platform fee and its taxes, taken off the driver's wallet.
  /// [total] = [driverCredit] + this, cash or online.
  static double platformShareOfCash(CabOrderModel order) => platformFee(order) + platformTax(order);

  static double _amount(String? value) {
    final double? d = double.tryParse((value ?? '').trim());
    return d == null || !d.isFinite ? 0 : d;
  }
}
