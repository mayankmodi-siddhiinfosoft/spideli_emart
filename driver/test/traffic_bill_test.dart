import 'package:driver/models/order_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/utils/traffic_bill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the traffic charge of an order: its own figure, else from the distance part, else none', () {
    expect(TrafficBill.chargeOf(null), 0);
    expect(TrafficBill.chargeOf({'trafficCharge': 291.4}), 291.4);
    expect(TrafficBill.chargeOf({'trafficCharge': '291.4'}), 291.4);
    expect(TrafficBill.chargeOf({'final': 457, 'distancePart': 165.6}), closeTo(291.4, 0.001));
    expect(TrafficBill.chargeOf({'final': 457}), 0);
  });

  test('the bill rows add up to the price, whatever the currency shows', () {
    final two = TrafficBill.split(457, 291.4, decimals: 2);
    expect(two.charge, 291.4);
    expect(two.base + two.charge, closeTo(457, 0.001));
    final none = TrafficBill.split(456.875, 291.5, decimals: 0);
    expect(none.charge, 292);
    expect((none.base + none.charge).round(), 457);
    expect(TrafficBill.split(100, 0), (base: 100.0, charge: 0.0));
    expect(TrafficBill.split(0, 40), (base: 0.0, charge: 0.0));
  });

  group('a parcel order', () {
    const Map<String, dynamic> block = {'trafficCharge': 500, 'final': 2318};

    test('reads what the traffic added, and never writes it back', () {
      final ParcelOrderModel order = ParcelOrderModel.fromJson({'id': 'p1', 'subTotal': '2318', 'trafficPricing': block});
      expect(order.trafficChargeAmount, 500);
      expect(order.toJson().containsKey('trafficPricing'), isFalse);
    });

    test('a price the admin set by hand holds no traffic', () {
      expect(ParcelOrderModel.fromJson({'id': 'p1', 'manualPrice': 900, 'trafficPricing': block}).trafficChargeAmount, 0);
    });

    test('an order without the block has no charge', () {
      expect(ParcelOrderModel.fromJson({'id': 'p1'}).trafficChargeAmount, 0);
    });
  });

  group('a delivery order', () {
    const Map<String, dynamic> base = {'id': 'o1', 'deliveryCharge': '5799', 'tip_amount': '0'};

    test('reads what the traffic added, and never writes it back', () {
      final OrderModel order = OrderModel.fromJson({...base, 'trafficPricing': {'trafficCharge': 200}});
      expect(TrafficBill.chargeOf(order.trafficPricing), 200);
      expect(order.toJson().containsKey('trafficPricing'), isFalse);
    });

    test('an order without the block has no charge', () {
      expect(TrafficBill.chargeOf(OrderModel.fromJson(base).trafficPricing), 0);
    });
  });
}
