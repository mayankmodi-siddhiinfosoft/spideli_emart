import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:customer/models/onprovider_order_model.dart';

/// Several extra charges on a booking (`extraChargesList`), and older
/// bookings read from their one `extraCharges` / `extraChargesDescription`.
void main() {
  OnProviderOrderModel booking(Map<String, dynamic> fields) => OnProviderOrderModel.fromJson({
    'id': 'b1',
    'createdAt': Timestamp.fromDate(DateTime(2026, 10, 30)),
    'status': 'Order Ongoing',
    'quantity': 1,
    'provider': {'title': 'Plumbing', 'price': '100', 'disPrice': '', 'priceUnit': 'Fixed', 'author': 'p1'},
    ...fields,
  });

  final Timestamp t1 = Timestamp.fromDate(DateTime(2026, 10, 30, 10));
  final Timestamp t2 = Timestamp.fromDate(DateTime(2026, 10, 30, 11));
  Map<String, dynamic> charge(num amount, String description, Timestamp at, {bool paid = false}) => {'amount': amount, 'description': description, 'addedAt': at, 'paid': paid};
  String rows(OnProviderOrderModel b) => b.extraChargeItems.map((e) => '${e.description} ${e.amount} ${e.paid ? 'paid' : 'unpaid'}').join(', ');

  group('an older booking (one charge in the two fields)', () {
    test('its one charge, unpaid until extraPaymentStatus', () {
      final OnProviderOrderModel b = booking({'extraCharges': '1500', 'extraChargesDescription': 'Extra cable', 'extraPaymentStatus': false});
      expect(rows(b), 'Extra cable 1500.0 unpaid');
      expect(b.extraChargesTotal, 1500);
      expect(b.unpaidExtraChargesTotal, 1500);
    });

    test('paid once extraPaymentStatus is true', () {
      final OnProviderOrderModel b = booking({'extraCharges': '1500', 'extraChargesDescription': 'Extra cable', 'extraPaymentStatus': true});
      expect(b.unpaidExtraChargesTotal, 0);
      expect(b.extraChargesTotal, 1500);
    });

    test('no charge: empty, missing or zero', () {
      expect(booking({'extraCharges': ''}).hasExtraCharges, isFalse);
      expect(booking({}).hasExtraCharges, isFalse);
      expect(booking({'extraCharges': '0.0'}).extraChargesTotal, 0);
    });

    test('is written back as it was, with no list', () {
      expect(booking({'extraCharges': '1500'}).toJson().containsKey('extraChargesList'), isFalse);
    });
  });

  group('a booking with extraChargesList', () {
    test('every charge, the total and what is still unpaid', () {
      final OnProviderOrderModel b = booking({
        'extraChargesList': [charge(1500, 'Extra cable', t1, paid: true), charge(500, 'Socket', t2)],
        'extraPaymentStatus': false,
      });
      expect(rows(b), 'Extra cable 1500.0 paid, Socket 500.0 unpaid');
      expect(b.extraChargesTotal, 2000);
      expect(b.unpaidExtraChargesTotal, 500);
    });

    test('the list wins over the older fields', () {
      final OnProviderOrderModel b = booking({'extraCharges': '999', 'extraChargesList': [charge(500, 'Socket', t2)]});
      expect(b.extraChargesTotal, 500);
    });

    test('round-trips through toJson', () {
      final OnProviderOrderModel b = booking({'extraChargesList': [charge(1500, 'Extra cable', t1, paid: true), charge(500, 'Socket', t2)]});
      final OnProviderOrderModel back = booking({'extraChargesList': b.toJson()['extraChargesList']});
      expect(rows(back), rows(b));
      expect(back.extraChargeItems.first.addedAt, t1);
    });

    test('amounts as text are read; empty or non-positive entries are dropped', () {
      final OnProviderOrderModel b = booking({
        'extraChargesList': [{'amount': '250.5', 'description': ' Pipe '}, {'amount': 0, 'description': 'Nothing'}, {'amount': -5}, 'junk'],
      });
      expect(rows(b), 'Pipe 250.5 unpaid');
    });
  });

  group('ExtraCharge.addTo (adding one more)', () {
    final ExtraCharge socket = ExtraCharge(amount: 500, description: 'Socket', addedAt: t2);

    test('after the charges already on the booking, and something is now to pay', () {
      final Map<String, dynamic> update = ExtraCharge.addTo({'extraChargesList': [charge(1500, 'Extra cable', t1, paid: true)], 'extraPaymentStatus': true}, socket);
      expect(update['extraPaymentStatus'], isFalse);
      expect(rows(booking(update)), 'Extra cable 1500.0 paid, Socket 500.0 unpaid');
    });

    test("an older booking's one charge becomes the first of the list, paid state kept", () {
      final Map<String, dynamic> update = ExtraCharge.addTo({'extraCharges': '1500', 'extraChargesDescription': 'Extra cable', 'extraPaymentStatus': true}, socket);
      expect(rows(booking(update)), 'Extra cable 1500.0 paid, Socket 500.0 unpaid');
    });

    test('a booking with no charge yet gets a list of one', () {
      final Map<String, dynamic> update = ExtraCharge.addTo({'extraCharges': ''}, socket);
      expect(update['extraChargesList'], [
        {'amount': 500.0, 'description': 'Socket', 'addedAt': t2, 'paid': false},
      ]);
    });

    test('the update writes only the list and the payment flag', () {
      expect(ExtraCharge.addTo({'status': 'x', 'extraCharges': ''}, socket).keys, unorderedEquals(['extraChargesList', 'extraPaymentStatus']));
    });
  });

  group('ExtraCharge.paidFields (the customer pays, read in the payment transaction)', () {
    final ExtraCharge cable = ExtraCharge(amount: 1500, description: 'Extra cable', addedAt: t1);
    final ExtraCharge socket = ExtraCharge(amount: 500, description: 'Socket', addedAt: t2);
    final Timestamp t3 = Timestamp.fromDate(DateTime(2026, 10, 30, 12));

    test('the charges in the amount are paid, and nothing is left to pay', () {
      final Map<String, dynamic> update = ExtraCharge.paidFields({'extraChargesList': [charge(1500, 'Extra cable', t1), charge(500, 'Socket', t2)], 'extraPaymentStatus': false}, [cable, socket]);
      expect(rows(booking(update)), 'Extra cable 1500.0 paid, Socket 500.0 paid');
      expect(update['extraPaymentStatus'], isTrue);
    });

    test('a charge the worker added while the customer was paying is kept, still to pay', () {
      final Map<String, dynamic> stored = {
        'extraChargesList': [charge(1500, 'Extra cable', t1), charge(500, 'Socket', t2), charge(700, 'Late visit', t3)],
        'extraPaymentStatus': false,
      };
      final Map<String, dynamic> update = ExtraCharge.paidFields(stored, [cable, socket]);
      expect(rows(booking(update)), 'Extra cable 1500.0 paid, Socket 500.0 paid, Late visit 700.0 unpaid');
      expect(update['extraPaymentStatus'], isFalse);
      expect(booking(update).unpaidExtraChargesTotal, 700);
    });

    test('a charge paid before stays paid, and is not paid for twice', () {
      final Map<String, dynamic> update = ExtraCharge.paidFields({'extraChargesList': [charge(1500, 'Extra cable', t1, paid: true), charge(500, 'Socket', t2)]}, [cable.markPaid(), socket]);
      expect(rows(booking(update)), 'Extra cable 1500.0 paid, Socket 500.0 paid');
    });

    test('two identical charges: paying for one marks one', () {
      final Map<String, dynamic> part = {'amount': 1000, 'description': 'Spare part', 'addedAt': null, 'paid': false};
      final Map<String, dynamic> update = ExtraCharge.paidFields({'extraChargesList': [part, part]}, [const ExtraCharge(amount: 1000, description: 'Spare part')]);
      expect(rows(booking(update)), 'Spare part 1000.0 paid, Spare part 1000.0 unpaid');
      expect(update['extraPaymentStatus'], isFalse);
    });

    test("an older booking's one charge is paid in a list of one", () {
      final Map<String, dynamic> update = ExtraCharge.paidFields(
        {'extraCharges': '1500', 'extraChargesDescription': 'Extra cable', 'extraPaymentStatus': false},
        booking({'extraCharges': '1500', 'extraChargesDescription': 'Extra cable', 'extraPaymentStatus': false}).extraChargeItems,
      );
      expect(rows(booking(update)), 'Extra cable 1500.0 paid');
      expect(update['extraPaymentStatus'], isTrue);
    });

    test('a booking with no charges gets no list', () {
      expect(ExtraCharge.paidFields({'extraCharges': ''}, const []), {'extraPaymentStatus': true});
    });
  });

  test('a booking is written back without the charges it was loaded with', () {
    final Map<String, dynamic> json = booking({'extraChargesList': [charge(1500, 'Extra cable', t1)], 'extraPaymentStatus': false}).toJsonWithoutCharges();
    expect(json.keys, isNot(contains('extraChargesList')));
    expect(json.keys, isNot(contains('extraPaymentStatus')));
    expect(json['id'], 'b1');
  });

  test('markPaid keeps the charge and marks it paid', () {
    final ExtraCharge paid = ExtraCharge(amount: 500, description: 'Socket', addedAt: t2).markPaid();
    expect([paid.amount, paid.description, paid.addedAt, paid.paid], [500, 'Socket', t2, true]);
  });
}
