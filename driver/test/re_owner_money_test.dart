import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spideli Real Estate (module spec 2): an amount in its currency's decimals
/// when the region's currency is not known to the app.
void main() {
  test('whole numbers for XAF, XOF, GNF and RWF, 2 decimals otherwise', () {
    expect(reOwnerMoney(175000, regionId: 'reg_none', currency: 'XAF'), '175,000 XAF');
    expect(reOwnerMoney(1234.5, regionId: 'reg_none', currency: 'EUR'), '1,234.50 EUR');
    expect(reOwnerMoney(1234.5, regionId: 'reg_none', currency: ''), '1,234.5', reason: 'no currency: as typed');
  });
}
