import 'dart:io';

import 'package:customer/utils/product_service_commission.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Admin Product & Service Commission (client point 87): paid by the store
/// or provider out of their earnings. Placing an order records the rule;
/// crediting the earnings works out the amount and takes it, once.
void main() {
  Map<String, dynamic> config(Object? commission, {String type = 'percentage', bool enable = true}) => {'enable': enable, 'type': type, 'commission': commission};

  group('which rate applies', () {
    test('a level that is missing, off or empty sets none', () {
      expect(ProductServiceCommission.fromConfig(null), isNull);
      expect(ProductServiceCommission.fromConfig('nonsense'), isNull);
      expect(ProductServiceCommission.fromConfig(config(5, enable: false)), isNull);
      expect(ProductServiceCommission.fromConfig(config(0)), isNull);
      expect(ProductServiceCommission.fromConfig({'type': 'fixed', 'commission': 5}), isNull);
    });

    test('the type and value read as the current commission stores them', () {
      expect(ProductServiceCommission.fromConfig(config('7.5'))!.value, 7.5);
      expect(ProductServiceCommission.fromConfig(config(7, type: 'Percent'))!.type, ProductServiceCommission.percentage);
      expect(ProductServiceCommission.fromConfig(config(7, type: 'fixed'))!.type, ProductServiceCommission.fixed);
    });

    Map<String, dynamic> on = const {'isEnabled': true};

    test("the store's or provider's own wins over the section's", () {
      expect(ProductServiceCommission.resolve(master: on, own: config(5), section: config(9))!.value, 5);
      expect(ProductServiceCommission.resolve(master: on, own: config(5, enable: false), section: config(9))!.value, 9);
      expect(ProductServiceCommission.resolve(master: on, section: config(9))!.value, 9);
      expect(ProductServiceCommission.resolve(master: on), isNull);
    });

    test('the master switch: off, or a missing document, is none', () {
      expect(ProductServiceCommission.resolve(master: {'isEnabled': false}, own: config(5)), isNull);
      expect(ProductServiceCommission.resolve(master: null, own: config(5)), isNull);
      expect(ProductServiceCommission.resolve(master: const <String, dynamic>{}, own: config(5)), isNull);
      expect(ProductServiceCommission.resolve(master: on, own: config(5))!.value, 5);
    });

    test('what a panel writes when it is switched off reads as off', () {
      expect(ProductServiceCommission.fromConfig({'enable': false, 'type': null, 'commission': 0}), isNull);
    });
  });

  group('the amount', () {
    const percent = ProductServiceCommission(ProductServiceCommission.percentage, 5);
    const fixed = ProductServiceCommission(ProductServiceCommission.fixed, 15);

    test('a percentage of the base; a fixed amount for each item ordered', () {
      expect(percent.amountOn(200), 10);
      expect(percent.amountOn(200, items: 3), 10, reason: 'the count is for a fixed amount');
      expect(fixed.amountOn(200), 15);
      expect(fixed.amountOn(200, items: 3), 45);
    });

    test('never more than the base, never below zero', () {
      expect(fixed.amountOn(20, items: 3), 20);
      expect(fixed.amountOn(-5), 0);
      expect(percent.amountOn(-20), 0);
    });

    test('rounded to cents', () {
      expect(const ProductServiceCommission(ProductServiceCommission.percentage, 7.5).amountOn(33.33), 2.5);
      expect(percent.amountOn(9090.90909), 454.55);
    });

    test("a store's base leaves out the current commission the prices include", () {
      expect(ProductServiceCommission.storeBase(subTotal: 110, discount: 0, adminCommission: 10), closeTo(100, 0.001));
      expect(ProductServiceCommission.storeBase(subTotal: 110, discount: 10, adminCommission: 10), closeTo(90, 0.001));
      expect(ProductServiceCommission.storeBase(subTotal: 110, discount: 10), 100);
    });

    test('each item ordered: the quantities of a store order', () {
      expect(ProductServiceCommission.storeItems({
        'products': [
          {'quantity': 2},
          {'quantity': '3'},
          {'quantity': null},
        ],
      }), 5);
      expect(ProductServiceCommission.storeItems(null), 0);
      expect(ProductServiceCommission.storeItems({'products': 'bad'}), 0);
    });

    test('each service ordered: its quantity, 1 for an hourly booking', () {
      expect(ProductServiceCommission.bookingItems({'quantity': 3, 'provider': {'priceUnit': 'Fixed'}}), 3);
      expect(ProductServiceCommission.bookingItems({'quantity': 2.5, 'provider': {'priceUnit': 'Hourly'}}), 1);
    });
  });

  group('on the order', () {
    const percent = ProductServiceCommission(ProductServiceCommission.percentage, 5);
    const fixed = ProductServiceCommission(ProductServiceCommission.fixed, 15);

    test('placing it records the rule, never an amount', () {
      final fields = ProductServiceCommission.orderFields(percent);
      expect(fields, {'productServiceCommissionType': 'percentage', 'productServiceCommissionValue': 5.0});
      expect(ProductServiceCommission.rateOf(fields)!.value, 5);
      expect(ProductServiceCommission.amountOf(fields), 0);
    });

    test('with none: null and 0', () {
      final fields = ProductServiceCommission.orderFields(null);
      expect(fields, {'productServiceCommissionType': null, 'productServiceCommissionValue': 0.0});
      expect(ProductServiceCommission.rateOf(fields), isNull);
    });

    test('crediting takes what the rule comes to on what it credits', () {
      final order = ProductServiceCommission.orderFields(percent);
      expect(ProductServiceCommission.dueOn(order, base: 200, items: 2), 10);
      expect(ProductServiceCommission.dueOn(ProductServiceCommission.orderFields(fixed), base: 200, items: 2), 30);
    });

    test('above 0 on the order, it was taken: a panel got there first, or a retry', () {
      final order = {...ProductServiceCommission.orderFields(percent), 'productServiceCommission': 10};
      expect(ProductServiceCommission.dueOn(order, base: 200, items: 2), 0);
    });

    test('an order that records no rule is not charged', () {
      expect(ProductServiceCommission.dueOn({'id': 'o1'}, base: 200, items: 2), 0);
      expect(ProductServiceCommission.dueOn(ProductServiceCommission.orderFields(null), base: 200, items: 2), 0);
      expect(ProductServiceCommission.dueOn(null, base: 200, items: 2), 0);
    });

    test("a task job's tasks: a percentage of their price; a fixed amount adds nothing", () {
      expect(ProductServiceCommission.dueOnTasks(ProductServiceCommission.orderFields(percent), tasksPrice: 300), 15);
      expect(ProductServiceCommission.dueOnTasks(ProductServiceCommission.orderFields(fixed), tasksPrice: 300), 0);
      expect(ProductServiceCommission.dueOnTasks(ProductServiceCommission.orderFields(null), tasksPrice: 300), 0);
    });
  });

  group('the wallet row', () {
    test('the fields the panels and apps read, with a row id a retry finds', () {
      final row = ProductServiceCommission.walletRow(orderId: 'o1', userId: 'u1', amount: 10, transactionUser: 'vendor', date: 'now');
      expect(row, {
        'id': 'pscommission_o1',
        'amount': 10.0,
        'isTopUp': false,
        'order_id': 'o1',
        'user_id': 'u1',
        'transactionUser': 'vendor',
        'payment_method': 'Wallet',
        'payment_status': 'success',
        'date': 'now',
        'note': 'Admin Product & Service Commission Deducted',
      });
    });

    test('a provider row carries the service type; an adjustment has its own id', () {
      final row = ProductServiceCommission.walletRow(orderId: 'o1', userId: 'u1', amount: 10, transactionUser: 'provider', date: 'now', serviceType: 'ondemand-service', suffix: 'tasks');
      expect(row['serviceType'], 'ondemand-service');
      expect(row['id'], 'pscommission_tasks_o1');
    });

    test('a negative amount gives it back', () {
      final row = ProductServiceCommission.walletRow(orderId: 'o1', userId: 'u1', amount: -4, transactionUser: 'provider', date: 'now');
      expect(row['amount'], 4);
      expect(row['isTopUp'], isTrue);
      expect(row['note'], 'Admin Product & Service Commission refund');
    });
  });

  group('the mirrored copies', () {
    final String here = File('lib/utils/product_service_commission.dart').readAsStringSync();
    for (final String copy in const ['../vendor/lib/utils', '../driver/lib/services', '../spideli_provider/lib/utils', '../spideli_worker/lib/utils']) {
      test('$copy is identical', () {
        expect(File('$copy/product_service_commission.dart').readAsStringSync(), here);
      });
    }
    final String rules = File('lib/utils/task_job_rules.dart').readAsStringSync();
    for (final String copy in const ['../spideli_provider/lib/utils', '../spideli_worker/lib/utils']) {
      test('$copy task rules are identical', () {
        expect(File('$copy/task_job_rules.dart').readAsStringSync(), rules);
      });
    }
  });
}
