import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';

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

  test('a booking is written back without its extra charges', () {
    final Map<String, dynamic> json = booking({'extraChargesList': [charge(1500, 'Extra cable', t1)], 'extraPaymentStatus': false}).toJsonWithoutCharges();
    expect(json.keys, isNot(contains('extraChargesList')));
    expect(json.keys, isNot(contains('extraPaymentStatus')));
  });

  test('markPaid keeps the charge and marks it paid', () {
    final ExtraCharge paid = ExtraCharge(amount: 500, description: 'Socket', addedAt: t2).markPaid();
    expect([paid.amount, paid.description, paid.addedAt, paid.paid], [500, 'Socket', t2, true]);
  });
}
