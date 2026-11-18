// F4: bill payments belong to regions (APP-SPEC-F4-BILLERS-PER-REGION).
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_transfer_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Biller biller(String id, String category, {String? region}) => Biller.fromMap({
        'id': id,
        'name': id,
        'category': category,
        'currency': 'XAF',
        'amountType': 'open',
        'regionId': ?region,
      })!;

  test('a biller is offered only in its own region; one without a region nowhere', () {
    final b = biller('eneo', 'electricity', region: 'yaounde');
    expect(b.regionId, 'yaounde');
    expect(b.offeredIn('yaounde'), isTrue);
    expect(b.offeredIn('india'), isFalse);
    expect(b.offeredIn(null), isFalse, reason: 'no Finance region known');
    expect(b.offeredIn(''), isFalse);
    expect(biller('demo', 'electricity').offeredIn('yaounde'), isFalse, reason: 'the demo biller has no region');
  });

  test('only the categories with a biller in the region, in the settings\' order', () {
    final inRegion = [biller('camwater', 'water', region: 'yaounde'), biller('eneo', 'electricity', region: 'yaounde')];
    expect(Biller.categoriesWith(['electricity', 'water', 'internet'], inRegion), ['electricity', 'water']);
    expect(Biller.categoriesWith(['electricity', 'water'], const []), isEmpty, reason: '"No bill payment is available in your region yet."');
  });

  test('paying a biller of another region says why', () {
    expect(FinanceErrors.messageKey('biller_not_in_region'), 'This biller is not available in your region.');
  });
}
