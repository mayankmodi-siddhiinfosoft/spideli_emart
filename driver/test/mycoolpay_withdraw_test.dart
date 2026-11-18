import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:driver/models/withdraw_method_model.dart';
import 'package:driver/models/withdrawal_model.dart';
import 'package:driver/payment/hosted_gateway/mycoolpay_withdraw.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/region_service.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// MyCoolPay as a withdrawal method (APP-SPEC-92 §7): offered only when the
/// admin pays MyCoolPay withdrawals in the driver's region; the operator and
/// the Cameroon number are saved on withdraw_method and copied onto the
/// driver_payouts request.
void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    for (final r in const [
      {'id': 'cm', 'name': 'Cameroun', 'countryCode': 'CM'},
      {'id': 'ga', 'name': 'Gabon', 'countryCode': 'GA'},
    ]) {
      await db.collection('regions').doc(r['id']).set(r);
    }
    await RegionService.ensureLoaded(force: true);
  });

  group('the saved method', () {
    test('round-trips as `mycoolpay` {operator, phoneNumber}, the other methods untouched', () {
      final Map<String, dynamic> stored = {
        'id': 'm1',
        'userId': 'd1',
        'paypal': {'name': 'PayPal', 'email': 'jean@example.com'},
        'stripe': {'name': 'Stripe', 'accountId': 'acct_1'},
        'mycoolpay': {'operator': 'CM_OM', 'phoneNumber': '691234567'},
      };
      final m = WithdrawMethodModel.fromJson(stored);
      expect((m.myCoolPay?.operator, m.myCoolPay?.phoneNumber), ('CM_OM', '691234567'));
      final json = m.toJson();
      expect(json['mycoolpay'], {'operator': 'CM_OM', 'phoneNumber': '691234567'});
      expect(json['paypal'], {'name': 'PayPal', 'email': 'jean@example.com'});
      expect(json['stripe'], {'name': 'Stripe', 'accountId': 'acct_1'});
      expect(json.containsKey('flutterwave') || json.containsKey('razorpay'), isFalse);

      final none = WithdrawMethodModel.fromJson({'id': 'm2', 'userId': 'd1'});
      expect(none.myCoolPay, isNull);
      expect(none.toJson().containsKey('mycoolpay'), isFalse, reason: 'removed: not written');
      expect(MyCoolPayWithdraw.operators, ['MCP', 'CM_MOMO', 'CM_OM']);
    });
  });

  group('the payout request', () {
    test('carries withdrawMethod `mycoolpay` and the saved operator and number', () {
      final paidDate = Timestamp.fromDate(DateTime(2026, 11, 16));
      final r = WithdrawalModel(
        amount: '5000',
        driverID: 'd1',
        paymentStatus: 'Pending',
        paidDate: paidDate,
        id: 'w1',
        note: '',
        withdrawMethod: MyCoolPayWithdrawal.method,
        myCoolPay: MyCoolPayWithdraw(operator: 'MCP', phoneNumber: '677112233'),
      );
      final json = r.toJson();
      expect(json['withdrawMethod'], 'mycoolpay');
      expect(json['mycoolpay'], {'operator': 'MCP', 'phoneNumber': '677112233'});
      final back = WithdrawalModel.fromJson(json);
      expect((back.withdrawMethod, back.myCoolPay?.operator, back.myCoolPay?.phoneNumber, back.amount, back.driverID), ('mycoolpay', 'MCP', '677112233', '5000', 'd1'));

      final stripe = WithdrawalModel(amount: '10', withdrawMethod: 'stripe').toJson();
      expect(stripe.containsKey('mycoolpay'), isFalse, reason: 'the other methods write what they wrote');
      expect(WithdrawalModel.fromJson(stripe).myCoolPay, isNull);
    });
  });

  group('the phone number', () {
    test('a Cameroon mobile number: 6[5789] then 7 digits, +237 / 00237 and spaces accepted', () {
      expect(MyCoolPayWithdrawal.phone('677112233'), '677112233');
      expect(MyCoolPayWithdrawal.phone('+237 677 11 22 33'), '677112233');
      expect(MyCoolPayWithdrawal.phone('00237691234567'), '691234567');
      expect(MyCoolPayWithdrawal.phone('237 655 000 111'), '655000111');
      expect(MyCoolPayWithdrawal.phone(' 6 8 1 2 3 4 5 6 7 '), '681234567');
      for (final bad in ['', null, '622112233', '77112233', '6771122334', '+241 677112233', 'abc']) {
        expect(MyCoolPayWithdrawal.phone(bad), isNull, reason: '$bad');
      }
    });
  });

  group('offered', () {
    test('only with isWithdrawEnabled true', () {
      expect(MyCoolPayWithdrawal.offered({'isEnabled': true, 'isWithdrawEnabled': true, 'regionIds': ['cm']}, 'cm'), isTrue);
      expect(MyCoolPayWithdrawal.offered({'isEnabled': true, 'isWithdrawEnabled': false, 'regionIds': ['cm']}, 'cm'), isFalse);
      expect(MyCoolPayWithdrawal.offered({'isEnabled': true, 'regionIds': ['cm']}, 'cm'), isFalse, reason: 'absent: not offered');
      expect(MyCoolPayWithdrawal.offered({'isEnabled': true, 'isWithdrawEnabled': null, 'regionIds': ['cm']}, 'cm'), isFalse, reason: 'null: not offered');
      expect(MyCoolPayWithdrawal.offered(null, 'cm'), isFalse, reason: 'no settings document');
    });

    test('only in a region where MyCoolPay is offered', () {
      const Map<String, dynamic> listed = {'isWithdrawEnabled': true, 'regionIds': ['cm']};
      expect(MyCoolPayWithdrawal.offered(listed, 'ga'), isFalse, reason: 'not in regionIds');
      expect(MyCoolPayWithdrawal.offered(listed, null), isFalse, reason: 'unknown region');
      expect(MyCoolPayWithdrawal.offered({'isWithdrawEnabled': true, 'regionIds': ['ga']}, 'ga'), isTrue, reason: 'regionIds decide');
      const Map<String, dynamic> anyRegion = {'isWithdrawEnabled': true, 'regionIds': []};
      expect(MyCoolPayWithdrawal.offered(anyRegion, 'cm'), isTrue, reason: 'no regionIds: its country, Cameroon');
      expect(MyCoolPayWithdrawal.offered(anyRegion, 'ga'), isFalse);
    });

    test('read from settings/mycoolpay_settings', () async {
      expect(await MyCoolPayWithdrawal.load('cm'), isFalse, reason: 'no document');
      await db.collection('settings').doc('mycoolpay_settings').set({'isEnabled': true, 'isWithdrawEnabled': true, 'regionIds': ['cm'], 'privateKey': 'never-used'});
      expect(await MyCoolPayWithdrawal.load('cm'), isTrue);
      expect(await MyCoolPayWithdrawal.load('ga'), isFalse);
      await db.collection('settings').doc('mycoolpay_settings').update({'isWithdrawEnabled': false});
      expect(await MyCoolPayWithdrawal.load('cm'), isFalse);
    });
  });
}
