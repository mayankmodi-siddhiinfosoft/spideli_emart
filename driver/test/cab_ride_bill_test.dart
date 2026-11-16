import 'package:driver/models/cab_order_model.dart';
import 'package:driver/models/tax_model.dart';
import 'package:driver/utils/cab_ride_bill.dart';
import 'package:flutter_test/flutter_test.dart';

/// A Cab ride's money on the Driver app matches the customer's in-ride bill:
/// (fare - coupon) + its taxes + the platform fee recorded at booking + its taxes.
void main() {
  TaxModel percent(String tax) => TaxModel(title: 'GST', tax: tax, type: 'percentage', enable: true);

  CabOrderModel ride({String subTotal = '100', String discount = '20', String? fee, List<TaxModel>? feeTax}) => CabOrderModel(
        subTotal: subTotal,
        discount: discount,
        taxSetting: [percent('10')],
        platformFee: fee,
        platformTax: feeTax,
      );

  test('the customer owes the fare less the coupon, its taxes and the platform fee with its taxes', () {
    final CabOrderModel order = ride(fee: '2', feeTax: [percent('18')]);
    expect(CabRideBill.fareAfterCoupon(order), 80);
    expect(CabRideBill.rideTax(order), 8);
    expect(CabRideBill.platformFee(order), 2);
    expect(CabRideBill.platformTax(order), closeTo(0.36, 1e-9));
    expect(CabRideBill.total(order), closeTo(90.36, 1e-9));
  });

  test('the driver is credited the fare less the coupon and the taxes on that, never the platform fee', () {
    final CabOrderModel order = ride(fee: '2', feeTax: [percent('18')]);
    // It used to be (100 + 10% of 100) - 20 = 90: 2 more than was collected.
    expect(CabRideBill.driverCredit(order), 88);
  });

  test('cash or online, what the customer pays is the driver\'s credit plus the platform\'s share', () {
    final CabOrderModel order = ride(fee: '2', feeTax: [percent('18')]);
    expect(CabRideBill.platformShareOfCash(order), closeTo(2.36, 1e-9));
    expect(CabRideBill.driverCredit(order) + CabRideBill.platformShareOfCash(order), closeTo(CabRideBill.total(order), 1e-9));
    expect(CabRideBill.platformShareOfCash(ride()), 0);
  });

  test('a ride with no platform fee, or a fee of 0, adds nothing, and no fee tax either', () {
    expect(CabRideBill.total(ride()), 88);
    final CabOrderModel zero = ride(fee: '0.0', feeTax: [percent('18')]);
    expect(CabRideBill.platformTax(zero), 0);
    expect(CabRideBill.total(zero), 88);
  });

  test('a ride written without amounts reads them as 0 instead of throwing', () {
    final CabOrderModel bare = CabOrderModel();
    expect(CabRideBill.total(bare), 0);
    expect(CabRideBill.driverCredit(bare), 0);
  });

  test('a tax turned off is not charged', () {
    final CabOrderModel order = CabOrderModel(subTotal: '100', taxSetting: [TaxModel(tax: '10', type: 'percentage', enable: false)]);
    expect(CabRideBill.total(order), 100);
  });
}
