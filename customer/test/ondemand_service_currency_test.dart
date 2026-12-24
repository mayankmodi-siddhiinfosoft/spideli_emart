import 'package:customer/constant/constant.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/region_model.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/region_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// An On Demand service's price (23 Dec 2026): a service with no region of
/// its own showed the global currency ("$ 10000.00") on the home while its
/// booking, which takes the provider's region, showed FCFA. Without a region
/// of its own it now takes the customer's region's currency.
void main() {
  final CurrencyModel usd = CurrencyModel(id: 'usd', code: 'USD', symbol: r'$', decimal: 2, symbolatright: false);
  final CurrencyModel xaf = CurrencyModel(id: 'xaf', code: 'XAF', symbol: 'FCFA', decimal: 0, symbolatright: true);
  final CurrencyModel eur = CurrencyModel(id: 'eur', code: 'EUR', symbol: '€', decimal: 2, symbolatright: true);
  CurrencyModel? globalBefore;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Preferences.initPref();
    globalBefore = Constant.currencyModel;
    Constant.currencyModel = usd;
    RegionService.seedForTest(
      regions: [
        RegionModel(id: 'dla', name: 'Douala', countryCode: 'CM', currencyId: 'xaf'),
        RegionModel(id: 'par', name: 'Paris', countryCode: 'FR', currencyId: 'eur'),
      ],
      currencies: {'xaf': xaf, 'eur': eur, 'usd': usd},
    );
  });

  tearDown(() {
    Constant.currencyModel = globalBefore;
    RegionService.seedForTest();
  });

  String price(String? regionId) => Constant.amountShow(amount: '10000', currency: RegionService.currencyForService(regionId: regionId));

  test('no region on the service, the customer in Douala: FCFA, not "\$ 10000.00"', () async {
    await RegionService.setSelectedRegion('dla');
    expect(price(null), '10000 FCFA');
  });

  test('the service\'s own region still decides first', () async {
    await RegionService.setSelectedRegion('dla');
    expect(price('par'), '10000.00 €');
  });

  test('neither the service\'s region nor the customer\'s known: the global currency, as before', () {
    expect(price(null), r'$ 10000.00');
  });
}
