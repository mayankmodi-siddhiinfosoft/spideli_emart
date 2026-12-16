// APP-SPEC-F11-PHASE3-PARTNER-FUNDS: funds, securities, IPOs and stock
// collections of finance partners, as the app reads them.
import 'package:customer/utils/finance_intel_rules.dart';
import 'package:customer/utils/finance_investment_rules.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime? _d(dynamic v) => v is DateTime ? v : null;

void main() {
  final InvestmentConfig region = InvestmentConfig.parse({
    'currencies': ['XAF'],
    'paymentMethods': ['wallet'],
    'riskDisclosure': 'Risky',
    'commission': {'subscriptionPercent': 2, 'redemptionPercent': 1.5},
  })!;
  Fund fund([Map<String, dynamic> extra = const {}]) => Fund.fromMap({
        'id': 'fp',
        'name': 'Partner growth',
        'manager': 'Fedhen Capital',
        'assetClass': 'equity',
        'currency': 'XAF',
        'minInvestment': 5000,
        'fees': {'subscriptionPercent': 1, 'redemptionPercent': 1},
        'navPerUnit': 1000,
        'termsVersion': 1,
        'status': 'open',
        ...extra,
      }, _d);

  group('a fund\'s commission rate (§3.1-3.3)', () {
    test("the fund's own rates win over the region's", () {
      final f = fund({'partnerId': 'fedhen', 'partnerName': 'Fedhen Capital', 'commission': {'subscriptionPercent': 5, 'redemptionPercent': 3}});
      expect((f.subscriptionCommissionPercent(region), f.redemptionCommissionPercent(region)), (5.0, 3.0));
      // 10,000 at the 1 % fee: 100; 5 % of the 9,900 left: 495.
      final e = InvestmentCalculator.subscription(f, 10000, commissionPercent: f.subscriptionCommissionPercent(region));
      expect((e.fee, e.commission, e.net), (100, 495, 9405));
      expect(InvestmentCalculator.redemption(f, 5000, commissionPercent: f.redemptionCommissionPercent(region)).commission, 149, reason: '3 % of 4,950');
    });

    test("no own rate (absent, empty, not a number): the region's, as the rules read it", () {
      for (final extra in <Map<String, dynamic>>[
        {},
        {'commission': <String, dynamic>{}},
        {'commission': {'subscriptionPercent': '5', 'redemptionPercent': null}},
        {'commission': 'none'},
        {'commission': null},
      ]) {
        final f = fund(extra);
        expect((f.subscriptionCommissionPercent(region), f.redemptionCommissionPercent(region)), (2.0, 1.5), reason: '$extra');
      }
    });

    test('one side only: the other side is the region\'s', () {
      final f = fund({'commission': {'subscriptionPercent': 4}});
      expect((f.subscriptionCommissionPercent(region), f.redemptionCommissionPercent(region)), (4.0, 1.5));
    });

    test('an own rate of 0 means no commission; above 99 is held to 99 (fComPct)', () {
      expect(fund({'commission': {'subscriptionPercent': 0}}).subscriptionCommissionPercent(region), 0.0);
      expect(fund({'commission': {'subscriptionPercent': -3}}).subscriptionCommissionPercent(region), 0.0);
      expect(fund({'commission': {'subscriptionPercent': 150}}).subscriptionCommissionPercent(region), 99.0);
      expect(fund({'commission': {'subscriptionPercent': double.infinity}}).subscriptionCommissionPercent(region), 99.0, reason: 'fComPct caps +infinity too');
      expect(fund({'commission': {'subscriptionPercent': double.nan}}).subscriptionCommissionPercent(region), 0.0);
    });
  });

  group('who manages or published it (§3.4)', () {
    test('a fund: "Managed by" the partner, else its manager', () {
      expect(fund({'partnerName': 'Fedhen Capital', 'manager': 'Old name'}).managedBy, 'Fedhen Capital');
      expect(fund().managedBy, 'Fedhen Capital');
      expect(fund({'manager': ''}).managedBy, '');
    });

    final DateTime at = DateTime(2026, 12, 14);
    test("a partner's security, IPO and collection carry the partner, and show without a source", () {
      final s = MarketSecurity.fromMap({'id': 's1', 'type': 'stock', 'symbol': 'FED', 'name': 'Fedhen', 'price': 1200, 'published': true, 'updatedAt': at, 'partnerId': 'fedhen', 'partnerName': 'Fedhen Capital'}, _d)!;
      expect((s.partnerName, s.source), ('Fedhen Capital', 'Fedhen Capital'));
      final i = IpoListing.fromMap({'id': 'i1', 'company': 'Fedhen SA', 'status': 'upcoming', 'published': true, 'updatedAt': at, 'partnerName': 'Fedhen Capital'}, _d)!;
      expect((i.partnerName, i.source), ('Fedhen Capital', 'Fedhen Capital'));
      final c = StockCollection.fromMap({'id': 'c1', 'title': 'Fedhen picks', 'securityIds': ['s1'], 'published': true, 'partnerName': 'Fedhen Capital'})!;
      expect(c.partnerName, 'Fedhen Capital');
    });

    test("the admin's own: no partner, and still hidden without a source", () {
      expect(MarketSecurity.fromMap({'id': 's2', 'type': 'stock', 'symbol': 'SPX', 'name': 'Index', 'price': 1, 'published': true, 'updatedAt': at}, _d), isNull);
      final s = MarketSecurity.fromMap({'id': 's3', 'type': 'stock', 'symbol': 'BIC', 'name': 'Bicec', 'price': 1, 'published': true, 'updatedAt': at, 'source': 'BVMAC'}, _d)!;
      expect((s.partnerName, s.source), ('', 'BVMAC'));
    });
  });
}
