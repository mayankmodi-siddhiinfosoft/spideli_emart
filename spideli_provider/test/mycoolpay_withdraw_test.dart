import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/payment_model/hosted_gateway_settings.dart';
import 'package:spideliprovider/model/withdrawHistoryModel.dart';
import 'package:spideliprovider/model/withdraw_method_model.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_direct.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateways.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/region_service.dart';

/// MyCoolPay as a withdrawal method (APP-SPEC-92 §7): the operator and the
/// number saved on withdraw_method, copied onto the payout request, and
/// offered only when the admin allows it in the provider's region. The admin
/// pays it; the app never calls MyCoolPay for a payout.
void main() {
  group('the saved method (withdraw_method)', () {
    test('mycoolpay {operator, phoneNumber} round-trips, the other methods unchanged', () {
      final m = WithdrawMethodModel.fromJson({
        'id': 'u1',
        'userId': 'u1',
        'stripe': {'name': 'Stripe', 'accountId': 'acc_1'},
        'mycoolpay': {'operator': 'CM_OM', 'phoneNumber': '699009900'},
      });
      expect(m.myCoolPay?.operator, 'CM_OM');
      expect(m.myCoolPay?.phoneNumber, '699009900');
      expect(m.stripe?.accountId, 'acc_1');
      final json = m.toJson();
      expect(json['mycoolpay'], {'operator': 'CM_OM', 'phoneNumber': '699009900'});
      expect(json['stripe'], {'name': 'Stripe', 'accountId': 'acc_1'});
      expect(WithdrawMethodModel.fromJson(json).toJson(), json);
    });

    test('no mycoolpay map when it is not set up, or removed', () {
      final m = WithdrawMethodModel.fromJson({'id': 'u1', 'userId': 'u1', 'paypal': {'name': 'PayPal', 'email': 'a@b.c'}});
      expect(m.myCoolPay, isNull);
      expect(m.toJson().containsKey('mycoolpay'), isFalse);
      m.myCoolPay = MyCoolPayWithdraw(operator: 'MCP', phoneNumber: '677112233');
      expect(m.toJson()['mycoolpay'], {'operator': 'MCP', 'phoneNumber': '677112233'});
      m.myCoolPay = null;
      expect(m.toJson().containsKey('mycoolpay'), isFalse);
      expect(m.toJson()['paypal'], {'name': 'PayPal', 'email': 'a@b.c'});
    });

    test('the three operators MyCoolPay pays to', () {
      expect(MyCoolPayWithdraw.operators, ['MCP', 'CM_MOMO', 'CM_OM']);
    });
  });

  group('the payout request (payouts)', () {
    WithdrawHistoryModel request(String method, {Map<String, dynamic>? myCoolPay}) => WithdrawHistoryModel(
          amount: 5000.0,
          vendorID: 'u1',
          paymentStatus: 'Pending',
          paidDate: Timestamp.fromMillisecondsSinceEpoch(0),
          id: 'p1',
          note: 'n',
          role: 'provider',
          withdrawMethod: method,
          myCoolPay: myCoolPay,
        );

    test('withdrawMethod mycoolpay carries the saved operator and number', () {
      final saved = MyCoolPayWithdraw(operator: 'CM_MOMO', phoneNumber: '677112233');
      final json = request('mycoolpay', myCoolPay: saved.toJson()).toJson();
      expect(json['withdrawMethod'], 'mycoolpay');
      expect(json['mycoolpay'], {'operator': 'CM_MOMO', 'phoneNumber': '677112233'});
      final back = WithdrawHistoryModel.fromJson(json);
      expect(back.myCoolPay, {'operator': 'CM_MOMO', 'phoneNumber': '677112233'});
      expect(back.withdrawMethodLabel, 'MyCoolPay');
    });

    test('the other methods write exactly what they wrote before', () {
      final json = request('stripe').toJson();
      expect(json.keys.toSet(), {'amount', 'id', 'paidDate', 'paymentStatus', 'vendorID', 'note', 'adminNote', 'role', 'withdrawMethod'});
      expect(WithdrawHistoryModel.fromJson(json).myCoolPay, isNull);
      expect(WithdrawHistoryModel.fromJson(json).withdrawMethodLabel, 'stripe');
    });
  });

  test('the number: a Cameroon mobile (6[5789] and 7 digits), +237 / 00237 and spaces accepted', () {
    expect(DirectHostedPaymentBackend.cameroonPhone('677112233'), '677112233');
    expect(DirectHostedPaymentBackend.cameroonPhone('+237 677 11 22 33'), '677112233');
    expect(DirectHostedPaymentBackend.cameroonPhone('00237699009900'), '699009900');
    expect(DirectHostedPaymentBackend.cameroonPhone('237 655 00 00 00'), '655000000');
    expect(DirectHostedPaymentBackend.cameroonPhone('689000000'), '689000000');
    for (final bad in ['', null, '622112233', '67711223', '6771122334', '+33 677112233', '777112233', 'abc']) {
      expect(DirectHostedPaymentBackend.cameroonPhone(bad), isNull, reason: '$bad');
    }
  });

  group('offered for a withdrawal', () {
    final HostedGateway mcp = HostedGateways.of(HostedGateways.myCoolPay)!;
    late FakeFirebaseFirestore db;

    Future<bool> offered(Map<String, dynamic>? settings, String? regionId) async {
      final ref = db.collection(Setting).doc('mycoolpay_settings');
      if (settings == null) {
        await ref.delete();
      } else {
        await ref.set(settings);
      }
      final Map<String, HostedGatewaySettings> hosted = await FireStoreUtils.getHostedGatewaySettings();
      return RegionService.isHostedWithdrawOffered(mcp, hosted[mcp.method], regionId);
    }

    setUp(() async {
      db = FakeFirebaseFirestore();
      FireStoreUtils.firestore = db;
      for (final r in const [('cm', 'CM'), ('dla', 'CM'), ('ga', 'GA')]) {
        await db.collection(RegionService.regionsCollection).doc(r.$1).set({'id': r.$1, 'name': r.$1, 'countryCode': r.$2});
      }
      await RegionService.ensureLoaded(force: true);
    });

    test('only when isWithdrawEnabled is true (false, null or absent: not offered)', () async {
      expect(await offered({'isEnabled': true, 'isWithdrawEnabled': true}, 'cm'), isTrue);
      expect(await offered({'isEnabled': true, 'isWithdrawEnabled': false}, 'cm'), isFalse);
      expect(await offered({'isEnabled': true, 'isWithdrawEnabled': null}, 'cm'), isFalse);
      expect(await offered({'isEnabled': true}, 'cm'), isFalse);
      expect(await offered(null, 'cm'), isFalse, reason: 'no settings document');
    });

    test('only where MyCoolPay is offered: its regionIds, else Cameroon; never for an unknown region', () async {
      final on = {'isEnabled': true, 'isWithdrawEnabled': true};
      expect(await offered(on, 'dla'), isTrue);
      expect(await offered(on, 'ga'), isFalse, reason: 'outside Cameroon');
      expect(await offered(on, null), isFalse, reason: 'unknown region');
      final listed = {
        ...on,
        'regionIds': ['dla'],
      };
      expect(await offered(listed, 'dla'), isTrue);
      expect(await offered(listed, 'cm'), isFalse, reason: 'not listed');
    });

    test('the private key is not needed, and not kept', () async {
      await db.collection(Setting).doc('mycoolpay_settings').set({'isEnabled': true, 'isWithdrawEnabled': true, 'privateKey': 'priv', 'callbackToken': 't'});
      final HostedGatewaySettings s = (await FireStoreUtils.getHostedGatewaySettings())[mcp.method]!;
      expect(s.fields.containsKey('privateKey'), isFalse);
      expect(s.fields.containsKey('callbackToken'), isFalse);
      expect(s.fields['isWithdrawEnabled'], isTrue);
      expect(RegionService.isHostedWithdrawOffered(mcp, s, 'cm'), isTrue);
    });
  });
}
