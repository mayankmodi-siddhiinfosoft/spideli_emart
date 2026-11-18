import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/models/currency_model.dart';
import 'package:vendor/models/region_model.dart';
import 'package:vendor/models/withdraw_method_model.dart';
import 'package:vendor/models/withdrawal_model.dart';
import 'package:vendor/payment/hosted_gateway/mycoolpay_withdrawal.dart';
import 'package:vendor/utils/region_service.dart';

/// MyCoolPay as a withdrawal method (#92, spec section 7): the store saves an
/// operator and a Cameroon number, the payout request carries them, and the
/// admin pays it. Offered only when the admin switched it on for withdrawals
/// and MyCoolPay is offered in the store's region.
void main() {
  setUp(() => RegionService.seedForTest(
        regions: [
          RegionModel(id: 'cm', name: 'Cameroun', countryCode: 'CM', currencyId: 'xaf'),
          RegionModel(id: 'dla', name: 'Douala', countryCode: 'CM', currencyId: 'xaf'),
          RegionModel(id: 'ga', name: 'Gabon', countryCode: 'GA', currencyId: 'xaf'),
        ],
        currencies: {'xaf': CurrencyModel(id: 'xaf', code: 'XAF', symbol: 'FCFA', decimalDigits: 0)},
      ));
  tearDown(() => RegionService.seedForTest());

  group('the saved method (withdraw_method)', () {
    test('mycoolpay {operator, phoneNumber} round-trips, the other methods untouched', () {
      final json = {
        'id': 'w1',
        'userId': 'u1',
        'vendorID': 'v1',
        'paypal': {'name': 'PayPal', 'email': 'a@b.c'},
        'mycoolpay': {'operator': 'CM_OM', 'phoneNumber': '699009900'},
      };
      final m = WithdrawMethodModel.fromJson(json);
      expect((m.myCoolPay?.operator, m.myCoolPay?.phoneNumber), ('CM_OM', '699009900'));
      expect(m.paypal?.email, 'a@b.c');
      final out = m.toJson();
      expect(out['mycoolpay'], {'operator': 'CM_OM', 'phoneNumber': '699009900'});
      expect(out['paypal'], {'name': 'PayPal', 'email': 'a@b.c'});
      expect(out.containsKey('stripe'), isFalse);
    });

    test('no mycoolpay key without the method; removing it removes the key', () {
      final m = WithdrawMethodModel.fromJson({'id': 'w1', 'userId': 'u1', 'stripe': {'name': 'Stripe', 'accountId': 'acc_1'}});
      expect(m.myCoolPay, isNull);
      expect(m.toJson().containsKey('mycoolpay'), isFalse);
      m.myCoolPay = MyCoolPayWithdraw(operator: 'MCP', phoneNumber: '677112233');
      expect(m.toJson()['mycoolpay'], {'operator': 'MCP', 'phoneNumber': '677112233'});
      m.myCoolPay = null;
      expect(m.toJson().containsKey('mycoolpay'), isFalse);
      expect(m.toJson()['stripe'], {'name': 'Stripe', 'accountId': 'acc_1'});
    });

    test('the three operators and their names', () {
      expect(MyCoolPayWithdraw.operators, ['MCP', 'CM_MOMO', 'CM_OM']);
      expect(MyCoolPayWithdraw.labelOf('MCP'), 'MyCoolPay wallet');
      expect(MyCoolPayWithdraw.labelOf('CM_MOMO'), 'MTN Mobile Money');
      expect(MyCoolPayWithdraw.labelOf('CM_OM'), 'Orange Money');
    });
  });

  group('the payout request (payouts)', () {
    test('withdrawMethod mycoolpay with the operator and number round-trips', () {
      final r = WithdrawalModel(
        amount: '5000',
        id: 'p1',
        vendorID: 'v1',
        paymentStatus: 'Pending',
        paidDate: Timestamp(1, 0),
        note: 'n',
        withdrawMethod: MyCoolPayWithdrawal.method,
        myCoolPay: MyCoolPayWithdraw(operator: 'CM_MOMO', phoneNumber: '677112233'),
      );
      final json = r.toJson();
      expect(json['withdrawMethod'], 'mycoolpay');
      expect(json['mycoolpay'], {'operator': 'CM_MOMO', 'phoneNumber': '677112233'});
      final back = WithdrawalModel.fromJson(json);
      expect((back.withdrawMethod, back.myCoolPay?.operator, back.myCoolPay?.phoneNumber), ('mycoolpay', 'CM_MOMO', '677112233'));
    });

    test('another method writes no mycoolpay key', () {
      final json = WithdrawalModel(amount: '10', id: 'p2', withdrawMethod: 'stripe').toJson();
      expect(json.containsKey('mycoolpay'), isFalse);
      expect(WithdrawalModel.fromJson(json).myCoolPay, isNull);
    });
  });

  test('the phone: 9 digits starting 6[5789], with +237 / 00237 and spaces accepted', () {
    expect(MyCoolPayWithdrawal.phone('677112233'), '677112233');
    expect(MyCoolPayWithdrawal.phone('+237 677 11 22 33'), '677112233');
    expect(MyCoolPayWithdrawal.phone('00237699009900'), '699009900');
    expect(MyCoolPayWithdrawal.phone(' 655 00 00 00 '), '655000000');
    expect(MyCoolPayWithdrawal.phone('687000000'), '687000000');
    expect(MyCoolPayWithdrawal.phone('612345678'), isNull, reason: '61 is not a mobile prefix');
    expect(MyCoolPayWithdrawal.phone('77112233'), isNull, reason: '8 digits');
    expect(MyCoolPayWithdrawal.phone('6771122334'), isNull, reason: '10 digits');
    expect(MyCoolPayWithdrawal.phone('+241 677112233'), isNull, reason: 'not Cameroon');
    expect(MyCoolPayWithdrawal.phone(''), isNull);
    expect(MyCoolPayWithdrawal.phone(null), isNull);
  });

  group('offered', () {
    const live = {'isEnabled': true, 'currency': 'XAF', 'paymentMode': 'paylink', 'publicKey': 'pk', 'privateKey': 'sk'};

    test('only when isWithdrawEnabled is true (false or absent: not offered)', () {
      expect(MyCoolPayWithdrawal.offered({...live, 'isWithdrawEnabled': true}, const ['cm'], 'cm'), isTrue);
      expect(MyCoolPayWithdrawal.offered({...live, 'isWithdrawEnabled': false}, const ['cm'], 'cm'), isFalse);
      expect(MyCoolPayWithdrawal.offered(live, const ['cm'], 'cm'), isFalse, reason: 'absent');
      expect(MyCoolPayWithdrawal.offered({...live, 'isWithdrawEnabled': null}, const ['cm'], 'cm'), isFalse, reason: 'null');
      expect(MyCoolPayWithdrawal.offered(const {}, const ['cm'], 'cm'), isFalse, reason: 'no settings document');
      expect(MyCoolPayWithdrawal.offered(null, const ['cm'], 'cm'), isFalse);
    });

    test('only in a region where MyCoolPay is offered', () {
      final on = {...live, 'isWithdrawEnabled': true};
      expect(MyCoolPayWithdrawal.offered(on, const ['cm'], 'dla'), isFalse, reason: 'regionIds names the regions');
      expect(MyCoolPayWithdrawal.offered(on, const ['cm', 'dla'], 'dla'), isTrue);
      expect(MyCoolPayWithdrawal.offered(on, const <String>[], 'dla'), isTrue, reason: 'no list: every region of Cameroon');
      expect(MyCoolPayWithdrawal.offered(on, null, 'ga'), isFalse, reason: 'no list: Cameroon only');
      expect(MyCoolPayWithdrawal.offered(on, const ['cm'], null), isFalse, reason: 'unknown region');
      expect(MyCoolPayWithdrawal.offered(on, const <String>[], 'no-such-region'), isFalse);
    });

    test('withdrawals do not depend on the payment switch', () {
      expect(MyCoolPayWithdrawal.offered({'isEnabled': false, 'isWithdrawEnabled': true}, const ['cm'], 'cm'), isTrue);
    });
  });
}
