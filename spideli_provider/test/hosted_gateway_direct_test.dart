import 'dart:convert';
import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/payment_model/hosted_gateway_settings.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_direct.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateway_service.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateways.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/region_service.dart';

/// The hosted gateways called from the app with their settings' keys, like
/// the other gateways: what is sent to each provider, and what counts as paid.
void main() {
  late List<http.Request> sent;

  /// The ids given to the next payments; the usual one when there are none.
  List<String> ids = [];
  setUp(() => ids = []);

  /// [restarted]: the app's next run, which finds what the last one kept.
  DirectHostedPaymentBackend backend(Map<String, Map<String, dynamic>> settings, http.Response Function(http.Request r) answer, {bool restarted = false}) {
    sent = [];
    if (!restarted) SharedPreferences.setMockInitialValues({});
    return DirectHostedPaymentBackend(
      client: MockClient((r) async {
        sent.add(r);
        return answer(r);
      }),
      settingsOf: (gateway, regionId) async => HostedGatewaySettings.fromJson(settings[gateway.method] ?? {}),
      newId: () => ids.isEmpty ? 'Ab12Cd34Ef56Gh78Ij90' : ids.removeAt(0),
    );
  }

  http.Response json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  Map<String, dynamic> request(String gateway, {num amount = 5000, String currency = 'XAF', String? phone}) => {
        'gateway': gateway,
        'amount': amount,
        'currency': currency,
        'regionId': 'cm',
        'purpose': {'kind': 'order'},
        'lang': 'fr',
        'customer': {'name': 'Awa', 'phone': ?phone, 'email': 'awa@example.com'},
      };

  group('MyCoolPay', () {
    const settings = {'myCoolPay': {'enable': true, 'publicKey': 'pub-1', 'privateKey': 'priv-1'}};

    test('a paylink with the public key in the path, our id as app_transaction_ref; the private key never sent', () async {
      final b = backend(settings, (r) => json({'status': 'success', 'transaction_ref': 'MCP-1', 'payment_url': 'https://my-coolpay.com/payment/checkout/MCP-1'}, 201));
      final start = await b.start(request('myCoolPay', phone: '+237 699 00 99 00'));
      expect(start.checkoutUrl, 'https://my-coolpay.com/payment/checkout/MCP-1');
      expect(start.paymentId, 'Ab12Cd34Ef56Gh78Ij90');
      expect(sent.single.url.toString(), 'https://my-coolpay.com/api/pub-1/paylink?pid=Ab12Cd34Ef56Gh78Ij90');
      final body = jsonDecode(sent.single.body) as Map;
      expect(body['transaction_amount'], 5000);
      expect(body['app_transaction_ref'], 'Ab12Cd34Ef56Gh78Ij90');
      expect(body['customer_phone_number'], '699009900');
      expect(sent.single.body.contains('priv-1'), isFalse);
      expect(sent.single.headers.values.any((v) => v.contains('priv-1')), isFalse);
    });

    test('the status: SUCCESS for the amount is paid; less is not; CREATED is still open', () async {
      var answer = {'transaction_status': 'CREATED', 'transaction_amount': 5000, 'transaction_currency': 'XAF'};
      final b = backend(settings, (r) => r.url.path.endsWith('/paylink') ? json({'status': 'success', 'transaction_ref': 'MCP-1', 'payment_url': 'https://x/MCP-1'}, 201) : json(answer));
      final id = (await b.start(request('myCoolPay'))).paymentId;
      expect(await b.status(id), HostedPaymentState.pending);
      expect(sent.last.url.toString(), 'https://my-coolpay.com/api/pub-1/checkStatus/MCP-1');
      answer = {'transaction_status': 'SUCCESS', 'transaction_amount': 4000, 'transaction_currency': 'XAF'};
      expect(await b.status(id), HostedPaymentState.mismatch, reason: 'paid for less: not paid');
      final b2 = backend(settings, (r) => r.url.path.endsWith('/paylink') ? json({'status': 'success', 'transaction_ref': 'MCP-2', 'payment_url': 'https://x/MCP-2'}, 201) : json({'transaction_status': 'SUCCESS', 'transaction_amount': 5000, 'transaction_currency': 'XAF'}));
      expect(await b2.status((await b2.start(request('myCoolPay'))).paymentId), HostedPaymentState.paid);
    });

    test('#92: paid only for this payment (app_transaction_ref), in the settings\' currency', () async {
      final b = backend(settings, (r) => r.url.path.endsWith('/paylink')
          ? json({'status': 'success', 'transaction_ref': 'MCP-1', 'payment_url': 'https://x/MCP-1'}, 201)
          : json({'transaction_status': 'SUCCESS', 'transaction_amount': 5000, 'transaction_currency': 'XAF', 'app_transaction_ref': 'someone-else'}));
      expect(await b.status((await b.start(request('myCoolPay'))).paymentId), HostedPaymentState.mismatch);
      final eur = backend({'myCoolPay': {'isEnabled': true, 'publicKey': 'pub-1', 'currency': 'EUR'}}, (r) => json({'status': 'success', 'transaction_ref': 'MCP-2', 'payment_url': 'https://x/MCP-2'}));
      expect((await eur.start(request('myCoolPay', currency: 'EUR'))).checkoutUrl, 'https://x/MCP-2');
      await expectLater(eur.start(request('myCoolPay')), throwsA(isA<HostedPaymentException>().having((e) => e.reason, 'reason', 'bad_currency')));
    });

    test('#92: the return link is the folder of the success / cancel / failure links', () async {
      final b = backend({'myCoolPay': {'isEnabled': true, 'publicKey': 'pub-1', 'successUrl': 'https://spideli.com/mycoolpay/return/success'}}, (r) => json({'status': 'success', 'transaction_ref': 'MCP-1', 'payment_url': 'https://x/MCP-1'}));
      expect((await b.start(request('myCoolPay'))).returnUrl, 'https://spideli.com/mycoolpay/return/');
      final bare = backend({'myCoolPay': {'isEnabled': true, 'publicKey': 'pub-1'}}, (r) => json({'status': 'success', 'transaction_ref': 'MCP-1', 'payment_url': 'https://x/MCP-1'}));
      expect((await bare.start(request('myCoolPay'))).returnUrl, DirectHostedPaymentBackend.myCoolPayReturn);
    });

    test('#92 direct mobile money: the number, the SMS code when asked, then the status', () async {
      const payin = {'myCoolPay': {'isEnabled': true, 'publicKey': 'pub-1', 'paymentMode': 'payin'}};
      final b = backend(payin, (r) {
        if (r.url.path.endsWith('/payin')) return json({'status': 'success', 'transaction_ref': 'MCP-9', 'action': 'REQUIRE_OTP'});
        if (r.url.path.endsWith('/payin/authorize')) return json({'status': 'success', 'action': 'PENDING', 'ussd': '#150*50#'});
        return json({'transaction_status': 'SUCCESS', 'transaction_amount': 5000, 'transaction_currency': 'XAF', 'app_transaction_ref': 'Ab12Cd34Ef56Gh78Ij90'});
      });
      expect(await b.payinMode('myCoolPay', 'cm'), isTrue);
      expect(await backend(settings, (r) => json({})).payinMode('myCoolPay', 'cm'), isFalse, reason: 'paylink by default');
      await expectLater(b.startPayin(request('myCoolPay')), throwsA(isA<HostedPaymentException>().having((e) => e.reason, 'reason', 'bad_phone')));
      final p = await b.startPayin(request('myCoolPay', phone: '+237 677 11 22 33'));
      expect((p.needsCode, p.paymentId), (true, 'Ab12Cd34Ef56Gh78Ij90'));
      expect(sent.last.url.toString(), 'https://my-coolpay.com/api/pub-1/payin');
      final body = jsonDecode(sent.last.body) as Map;
      expect((body['customer_phone_number'], body['app_transaction_ref'], body['transaction_currency']), ('677112233', 'Ab12Cd34Ef56Gh78Ij90', 'XAF'));
      final a = await b.authorizePayin(p.paymentId, ' 123456 ');
      expect((a.action, a.ussd), ('PENDING', '#150*50#'));
      expect(jsonDecode(sent.last.body), {'transaction_ref': 'MCP-9', 'code': '123456'});
      expect(await b.status(p.paymentId), HostedPaymentState.paid);
      expect(sent.last.url.toString(), 'https://my-coolpay.com/api/pub-1/checkStatus/MCP-9');
    });

    test('CANCELED and FAILED are not paid', () async {
      for (final w in ['CANCELED', 'FAILED']) {
        final b = backend(settings, (r) => r.url.path.endsWith('/paylink') ? json({'status': 'success', 'transaction_ref': 'R', 'payment_url': 'https://x/R'}, 201) : json({'transaction_status': w}));
        final s = await b.status((await b.start(request('myCoolPay'))).paymentId);
        expect(s == HostedPaymentState.cancelled || s == HostedPaymentState.failed, isTrue, reason: w);
      }
    });
  });

  group('MyPVIT', () {
    const settings = {
      'myPvit': {
        'enable': true,
        'accountCode': 'ACC_TEST1',
        'password': 'pw',
        'secretCode': 'SEC1',
        'linkCode': 'LNK1',
        'statusCode': 'STA1',
        'callbackCode': 'CB1',
        'successRedirectCode': 'OK1',
        'failedRedirectCode': 'KO1',
      },
    };

    test('renews the secret, opens a payment link with the account codes, reads the status with the secret (website down)', () async {
      final b = backend(settings, (r) {
        if (r.url.host == 'spideli.com') return json({}, 503);
        if (r.url.path.endsWith('/renew-secret')) return json({'secret': 'sk_1', 'expires_in': 3600});
        if (r.url.path.endsWith('/link')) return json({'url': 'https://checkout.mypvit.pro/PAY001', 'status': 'PENDING'});
        return json({'status': 'SUCCESS', 'amount': 5000});
      });
      final start = await b.start(request('myPvit'));
      expect(start.checkoutUrl, 'https://checkout.mypvit.pro/PAY001');
      final link = sent.firstWhere((r) => r.url.path.endsWith('/link'));
      expect(link.url.toString(), 'https://api.mypvit.pro/LNK1/link');
      expect(link.headers['X-Secret'], 'sk_1');
      final body = jsonDecode(link.body) as Map;
      expect(body['reference'], 'Ab12Cd34Ef56Gh78Ij90');
      expect(body['merchant_operation_account_code'], 'ACC_TEST1');
      expect(body['callback_url_code'], 'CB1');
      expect(await b.status(start.paymentId), HostedPaymentState.paid);
      expect(sent.last.url.queryParameters, {'transactionId': 'PAY001', 'accountOperationCode': 'ACC_TEST1', 'transactionOperation': 'PAYMENT'});
    });

    test('a refused secret is renewed once and the call sent again; a transaction not found yet is open', () async {
      int renewals = 0;
      final b = backend({'myPvit': {...settings['myPvit']!, 'accountCode': 'ACC_TEST2'}}, (r) {
        if (r.url.host == 'spideli.com') throw Exception('no network');
        if (r.url.path.endsWith('/renew-secret')) return json({'secret': 'sk_${++renewals}', 'expires_in': 3600});
        if (r.headers['X-Secret'] == 'sk_1') return json({'message': 'expired'}, 401);
        if (r.url.path.endsWith('/link')) return json({'url': 'https://checkout.mypvit.pro/PAY002'});
        return json({'message': 'TRANSACTION_NOT_FOUND'}, 404);
      });
      final start = await b.start(request('myPvit'));
      expect(renewals, 2);
      expect(await b.status(start.paymentId), HostedPaymentState.pending);
    });

    test('#92: the operator\'s fees, the callback format, the return link and only this payment\'s reference', () async {
      final own = {
        'myPvit': {...settings['myPvit']!, 'isEnabled': true, 'operatorOwnerCharge': 'CUSTOMER', 'successUrl': 'https://spideli.com/mypvit/return/success'},
      };
      var status = {'status': 'SUCCESS', 'amount': 5000, 'merchantReferenceId': 'someone-else'};
      final b = backend(own, (r) {
        if (r.url.host == 'spideli.com') return json({}, 500);
        if (r.url.path.endsWith('/renew-secret')) return json({'secret': 'sk_1', 'expires_in': 3600});
        if (r.url.path.endsWith('/link')) return json({'url': 'https://checkout.mypvit.pro/PV123', 'reference_id': 'PV123', 'status': 'SUCCESS'});
        return json(status);
      });
      final start = await b.start(request('myPvit'));
      expect(start.returnUrl, 'https://spideli.com/mypvit/return/');
      final link = sent.firstWhere((r) => r.url.path.endsWith('/link'));
      expect((jsonDecode(link.body) as Map)['operator_owner_charge'], 'CUSTOMER');
      expect(link.headers['X-Callback-MediaType'], 'application/json');
      expect(await b.status(start.paymentId), HostedPaymentState.mismatch, reason: 'paid for another reference');
      status = {'status': 'SUCCESS', 'amount': 5000, 'merchantReferenceId': 'Ab12Cd34Ef56Gh78Ij90'};
      final again = await b.start(request('myPvit'));
      expect(await b.status(again.paymentId), HostedPaymentState.paid);
      b.ended(again.paymentId, HostedPaymentState.paid);
      status = {'status': 'AMBIGUOUS', 'amount': 5000};
      final open = await b.start(request('myPvit'));
      expect(await b.status(open.paymentId), HostedPaymentState.pending);
    });
  });

  group('MyPVIT, confirmed by the website (#92 section 4b)', () {
    const settings = {
      'myPvit': {'enable': true, 'accountCode': 'ACC_T', 'password': 'pw', 'secretCode': 'S', 'linkCode': 'L', 'statusCode': 'T', 'callbackCode': 'C', 'successRedirectCode': 'O', 'failedRedirectCode': 'K'},
    };

    test('paid only when the website verified it, for the amount; PVit is not asked', () async {
      Map<String, dynamic> site = {'reference': 'Ab12Cd34Ef56Gh78Ij90', 'status': '', 'amount': null, 'verified': false};
      final b = backend(settings, (r) {
        if (r.url.host == 'spideli.com') return json(site);
        if (r.url.path.endsWith('/renew-secret')) return json({'secret': 'sk', 'expires_in': 3600});
        if (r.url.path.endsWith('/link')) return json({'url': 'https://checkout.mypvit.pro/PAY901'});
        fail('PVit asked for the status: ${r.url}');
      });
      final id = (await b.start(request('myPvit'))).paymentId;
      expect(await b.status(id), HostedPaymentState.pending, reason: 'no record yet');
      expect(sent.last.url.toString(), 'https://spideli.com/mypvit/status/Ab12Cd34Ef56Gh78Ij90');
      expect(sent.last.headers.containsKey('X-Secret'), isFalse, reason: 'the website needs no key');
      site = {'reference': 'Ab12Cd34Ef56Gh78Ij90', 'status': 'SUCCESS', 'amount': 5000, 'verified': false};
      expect(await b.status(id), HostedPaymentState.pending, reason: 'a callback not confirmed yet is not a proof');
      site = {'reference': 'Ab12Cd34Ef56Gh78Ij90', 'status': 'SUCCESS', 'amount': 4000, 'verified': true};
      expect(await b.status(id), HostedPaymentState.mismatch, reason: 'paid for less');
      final again = await b.start(request('myPvit'));
      site = {'reference': 'Ab12Cd34Ef56Gh78Ij90', 'status': 'SUCCESS', 'amount': 5000, 'verified': true};
      expect(await b.status(again.paymentId), HostedPaymentState.paid);
    });

    test('a failure it confirmed is failed; another reference is ignored and PVit asked', () async {
      Map<String, dynamic> site = {'reference': 'Ab12Cd34Ef56Gh78Ij90', 'status': 'FAILED', 'amount': 5000, 'verified': true};
      bool askedPvit = false;
      final b = backend(settings, (r) {
        if (r.url.host == 'spideli.com') return json(site);
        if (r.url.path.endsWith('/renew-secret')) return json({'secret': 'sk', 'expires_in': 3600});
        if (r.url.path.endsWith('/link')) return json({'url': 'https://checkout.mypvit.pro/PAY902'});
        askedPvit = true;
        return json({'status': 'PENDING'});
      });
      final id = (await b.start(request('myPvit'))).paymentId;
      expect(await b.status(id), HostedPaymentState.failed);
      final other = await b.start(request('myPvit'));
      site = {'reference': 'SOMEONE-ELSE', 'status': 'SUCCESS', 'amount': 5000, 'verified': true};
      expect(await b.status(other.paymentId), HostedPaymentState.pending);
      expect(askedPvit, isTrue);
    });
  });

  group('Sebpay', () {
    test('#92: a checkout session on the live host, back to the website\'s Cameroun page, with the callback', () async {
      final b = backend({
        'sebpayCm': {'enable': true, 'publicKey': 'pk_live_a', 'secretKey': 'sk_live_b', 'callbackUrl': 'https://spideli.com/sebpay/cm/callback/TOKEN'},
      }, (r) => json({'success': true, 'data': {'id': 'cs_1', 'checkout_url': 'https://pay/cs_1'}}, 201));
      final start = await b.start(request('sebpayCm', phone: '699009900'));
      expect(sent.single.url.toString(), 'https://newapi.sebpay.africa/api/v1/checkout/sessions');
      expect(sent.single.headers['X-Public-Key'], 'pk_live_a');
      expect(sent.single.headers['X-Secret-Key'], 'sk_live_b');
      final body = jsonDecode(sent.single.body) as Map;
      expect(body['amount'], 5000);
      expect(body['currency'], 'XAF');
      expect(body['external_reference'], 'Ab12Cd34Ef56Gh78Ij90');
      expect(body['customer_phone'], '237699009900');
      expect(body['redirect_url'], 'https://spideli.com/sebpay/cm/return', reason: 'Sebpay adds checkout_session_id');
      expect(body['callback_url'], 'https://spideli.com/sebpay/cm/callback/TOKEN');
      expect(start.returnUrl, 'https://spideli.com/sebpay/cm/return');
    });

    test('#92: the key picks the host (pk_test_ sandbox, pk_live_ live); Guinée in GNF back to its own page', () async {
      final t = backend({'sebpayGn': {'enable': true, 'publicKey': 'pk_test_x', 'secretKey': 'sk_test_y'}}, (r) => json({'success': true, 'data': {'id': 'cs_2', 'checkout_url': 'https://pay/cs_2'}}, 201));
      final gn = await t.start(request('sebpayGn', amount: 75000, currency: 'GNF'));
      expect(sent.single.url.toString(), 'https://api.sandbox.sebpay.bj/api/v1/checkout/sessions', reason: 'a test key, even with the switch off');
      expect((jsonDecode(sent.single.body) as Map)['currency'], 'GNF');
      expect(gn.returnUrl, 'https://spideli.com/sebpay/gn/return');
      final l = backend({'sebpayCm': {'enable': true, 'isSandbox': true, 'publicKey': 'pk_live_x', 'secretKey': 'sk_live_y'}}, (r) => json({'success': true, 'data': {'id': 'cs_3', 'checkout_url': 'https://pay/cs_3'}}, 201));
      await l.start(request('sebpayCm'));
      expect(sent.single.url.host, 'newapi.sebpay.africa', reason: 'a live key never goes to the sandbox');
      final o = backend({'sebpayCm': {'enable': true, 'isSandbox': true, 'publicKey': 'pk', 'secretKey': 'sk'}}, (r) => json({'success': true, 'data': {'id': 'cs_4', 'checkout_url': 'https://pay/cs_4'}}, 201));
      await o.start(request('sebpayCm'));
      expect(sent.single.url.host, 'api.sandbox.sebpay.bj', reason: 'an older key without prefix follows the switch');
    });

    test('only an approved transaction for the amount is paid', () async {
      var data = {'status': 'open', 'transaction_status': 'rejected', 'amount': 5000, 'currency': 'XAF'};
      final b = backend({'sebpayCm': {'enable': true, 'publicKey': 'pk', 'secretKey': 'sk'}}, (r) => r.method == 'POST' ? json({'success': true, 'data': {'id': 'cs_1', 'checkout_url': 'https://pay/cs_1'}}, 201) : json({'success': true, 'data': data}));
      final id = (await b.start(request('sebpayCm'))).paymentId;
      expect(await b.status(id), HostedPaymentState.pending, reason: 'a rejected try leaves the session open');
      data = {'status': 'expired', 'transaction_status': 'pending'};
      expect(await b.status(id), HostedPaymentState.expired);
      data = {'status': 'completed', 'transaction_status': 'approved', 'amount': 5000, 'currency': 'XAF'};
      expect(await b.status(id), HostedPaymentState.paid);
      expect(await b.status(id), HostedPaymentState.paid, reason: 'paid stays paid');
    });
  });

  group('the settings document, read with the country rule (the default)', () {
    setUp(() async {
      final db = FakeFirebaseFirestore();
      FireStoreUtils.firestore = db;
      for (final r in const [('cm', 'CM'), ('ga', 'GA')]) {
        await db.collection(RegionService.regionsCollection).doc(r.$1).set({'id': r.$1, 'name': r.$1, 'countryCode': r.$2});
      }
      await RegionService.ensureLoaded(force: true);
      await db.collection(Setting).doc('mycoolpay_settings').set({'enable': true, 'publicKey': 'pub-fs', 'privateKey': 'priv-fs'});
    });

    DirectHostedPaymentBackend firestoreBackend() {
      sent = [];
      return DirectHostedPaymentBackend(
        client: MockClient((r) async {
          sent.add(r);
          return json({'status': 'success', 'transaction_ref': 'MCP-9', 'payment_url': 'https://x/MCP-9'}, 201);
        }),
        newId: () => 'Ab12Cd34Ef56Gh78Ij90',
      );
    }

    test('the key the admin panel wrote is the one sent, in the gateway\'s country', () async {
      final settings = await DirectHostedPaymentBackend.settingsFromFirestore(HostedGateways.of(HostedGateways.myCoolPay)!, 'cm');
      expect(settings.enable, isTrue);
      expect(settings.text('publicKey'), 'pub-fs');
      await firestoreBackend().start(request('myCoolPay'));
      expect(sent.single.url.toString(), 'https://my-coolpay.com/api/pub-fs/paylink?pid=Ab12Cd34Ef56Gh78Ij90');
    });

    test('outside its country or for an unknown region it is refused, nothing is sent', () async {
      final b = firestoreBackend();
      Future<String> reason(String? regionId) async {
        try {
          await b.start({...request('myCoolPay'), 'regionId': regionId});
          return 'opened';
        } on HostedPaymentException catch (e) {
          return e.reason;
        }
      }

      expect(await reason('ga'), 'gateway_not_in_region');
      expect(await reason(null), 'region_unknown');
      expect(await reason('nowhere'), 'gateway_not_in_region');
      expect(sent, isEmpty);
    });
  });

  group('F27: a payment whose answer was lost', () {
    const paylink = {'myCoolPay': {'enable': true, 'publicKey': 'pub-1'}};
    const payin = {'myCoolPay': {'isEnabled': true, 'publicKey': 'pub-1', 'paymentMode': 'payin'}};
    const phone = '+237 677 11 22 33';

    test('a page never answered is asked for again under the same id', () async {
      bool down = true;
      final b = backend(paylink, (r) {
        if (down) throw Exception('connection reset');
        return json({'status': 'success', 'transaction_ref': 'MCP-1', 'payment_url': 'https://x/MCP-1'});
      });
      await expectLater(b.start(request('myCoolPay')), throwsA(isA<HostedPaymentException>().having((e) => e.reason, 'reason', 'gateway_unreachable')));
      down = false;
      ids = ['another'];
      expect((await b.start(request('myCoolPay'))).paymentId, 'Ab12Cd34Ef56Gh78Ij90');
      expect(sent.map((r) => (jsonDecode(r.body) as Map)['app_transaction_ref']).toSet(), {'Ab12Cd34Ef56Gh78Ij90'});
    });

    test('its id refused as used: a new one, since no page of it was shown', () async {
      int n = 0;
      final b = backend(paylink, (r) => switch (n++) {
            0 => throw Exception('connection reset'),
            1 => json({'status': 'error', 'message': 'duplicate'}, 400),
            _ => json({'status': 'success', 'transaction_ref': 'MCP-2', 'payment_url': 'https://x/MCP-2'}),
          });
      await expectLater(b.start(request('myCoolPay')), throwsA(isA<HostedPaymentException>()));
      ids = ['another'];
      expect((await b.start(request('myCoolPay'))).paymentId, 'another');
    });

    test('a result not known is asked about, never paid a second time, the app killed meanwhile included; no key is stored', () async {
      String word = 'PENDING';
      bool down = false;
      http.Response answer(http.Request r) {
        if (down) throw Exception('no network');
        return r.url.path.endsWith('/paylink')
            ? json({'status': 'success', 'transaction_ref': 'MCP-1', 'payment_url': 'https://x/MCP-1'})
            : json({'transaction_status': word, 'transaction_amount': 5000, 'transaction_currency': 'XAF'});
      }

      final first = await backend(paylink, answer).start(request('myCoolPay'));
      ids = ['another'];
      final String stored = (await SharedPreferences.getInstance()).getString(DirectHostedPaymentBackend.storeKey)!;
      expect(stored, contains(first.paymentId));
      expect(stored.contains('pub-1'), isFalse);

      final b = backend(paylink, answer, restarted: true);
      down = true;
      await expectLater(b.start(request('myCoolPay')), throwsA(isA<HostedPaymentException>()), reason: 'cannot be asked: nothing is paid');
      down = false;
      final same = await b.start(request('myCoolPay'));
      expect((same.paymentId, same.checkoutUrl, same.paid), (first.paymentId, 'https://x/MCP-1', false), reason: 'still open: its page again');
      word = 'SUCCESS';
      final done = await b.start(request('myCoolPay'));
      expect((done.paymentId, done.paid), (first.paymentId, true), reason: 'paid meanwhile: nothing left to pay');
      expect(sent.where((r) => r.url.path.endsWith('/paylink')), isEmpty);
      b.ended(done.paymentId, HostedPaymentState.paid);
      expect((await b.start(request('myCoolPay'))).paymentId, 'another', reason: 'the next purchase is a new payment');
    });

    test('a page the user left unpaid gives way to a new one, unless it was paid after all', () async {
      String word = 'PENDING';
      final b = backend(paylink, (r) => r.url.path.endsWith('/paylink')
          ? json({'status': 'success', 'transaction_ref': 'MCP-1', 'payment_url': 'https://x/MCP-1'})
          : json({'transaction_status': word, 'transaction_amount': 5000, 'transaction_currency': 'XAF'}));
      final first = await b.start(request('myCoolPay'));
      b.ended(first.paymentId, HostedPaymentState.cancelled);
      ids = ['second', 'third'];
      final second = await b.start(request('myCoolPay'));
      expect(second.paymentId, 'second');
      b.ended(second.paymentId, HostedPaymentState.cancelled);
      word = 'SUCCESS';
      final done = await b.start(request('myCoolPay'));
      expect((done.paymentId, done.paid), ('second', true));
    });

    test('direct mobile money: the lost request is followed under its id, and a retry goes on with it', () async {
      bool lost = true;
      Map<String, dynamic>? state;
      final b = backend(payin, (r) {
        if (r.url.path.endsWith('/payin')) {
          if (lost) throw Exception('connection reset');
          return json({'status': 'success', 'transaction_ref': 'MCP-9', 'action': 'PENDING', 'ussd': '#150*50#'});
        }
        return state == null ? json({'status': 'error'}, 404) : json(state!);
      });
      final p = await b.startPayin(request('myCoolPay', phone: phone));
      expect((p.paymentId, p.action), ('Ab12Cd34Ef56Gh78Ij90', 'PENDING'));
      await expectLater(b.status(p.paymentId), throwsA(isA<HostedPaymentException>()), reason: 'not known, so never "cancelled"');
      lost = false;
      ids = ['another'];
      expect((await b.startPayin(request('myCoolPay', phone: phone))).paymentId, p.paymentId);
      expect(sent.where((r) => r.url.path.endsWith('/payin')), hasLength(1), reason: 'no second request on the phone');
      state = {'transaction_status': 'SUCCESS', 'transaction_amount': 5000, 'transaction_currency': 'XAF', 'app_transaction_ref': p.paymentId};
      expect(await b.status(p.paymentId), HostedPaymentState.paid);
      // Another number is another payment.
      expect((await b.startPayin(request('myCoolPay', phone: '+237 699 00 99 00'))).paymentId, 'another');
    });

    test('a request that never left the phone is not followed', () async {
      final b = backend(payin, (r) => throw const SocketException('Failed host lookup: \'my-coolpay.com\''));
      await expectLater(b.startPayin(request('myCoolPay', phone: phone)), throwsA(isA<HostedPaymentException>().having((e) => e.reason, 'reason', 'gateway_unreachable')));
      await expectLater(b.status('Ab12Cd34Ef56Gh78Ij90'), throwsA(isA<HostedPaymentException>().having((e) => e.reason, 'reason', 'payment_not_found')));
    });

    test('forgotten after 24 hours', () async {
      http.Response answer(http.Request r) => json({'status': 'success', 'transaction_ref': 'MCP-1', 'payment_url': 'https://x/MCP-1'});
      await backend(paylink, answer).start(request('myCoolPay'));
      final DateTime later = DateTime.now().add(const Duration(hours: 25));
      TransactionGuard.now = () => later;
      addTearDown(() => TransactionGuard.now = DateTime.now);
      ids = ['another'];
      expect((await backend(paylink, answer, restarted: true).start(request('myCoolPay'))).paymentId, 'another');
    });
  });

  group('refusals before anything is sent', () {
    test('switched off or outside its country, missing keys, wrong currency or a part amount', () async {
      final b = backend({'myCoolPay': {'enable': true}}, (r) => json({}));
      Future<String> reason(Map<String, dynamic> r) async {
        try {
          await b.start(r);
          return 'opened';
        } on HostedPaymentException catch (e) {
          return e.reason;
        }
      }

      expect(await reason(request('myPvit')), 'gateway_not_in_region', reason: 'no settings: off');
      expect(await reason(request('myCoolPay')), 'gateway_not_configured', reason: 'no public key');
      expect(await reason(request('myCoolPay', currency: 'GNF')), 'bad_currency');
      expect(await reason(request('myCoolPay', amount: 10.5)), 'bad_amount');
      expect(sent, isEmpty);
    });

    test('an unknown payment is refused, not read', () async {
      final b = backend({}, (r) => json({}));
      expect(() => b.status('nope'), throwsA(isA<HostedPaymentException>()));
    });
  });

  group('PI-SPI (#92, the BCEAO sandbox only from the apps)', () {
    const alias = '3f2b8c1e-9a4d-4e6f-8b2a-1c5d7e9f0a3b';
    const settings = {
      'pispi': {
        'enable': true,
        'isSandbox': true,
        'apiUrl': 'https://sandbox.api.pi-bceao.com/piz/v1/',
        'tokenUrl': 'https://auth.example.com/oauth2/token',
        'clientId': 'client-1',
        'clientSecret': 'secret-1',
        'apiKey': 'key-1',
        'payeAlias': 'a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d',
      },
    };
    Map<String, dynamic> pay({String? a = alias, num amount = 5000}) =>
        {...request('pispi', amount: amount, currency: 'XOF'), 'customer': {'name': 'Awa', 'alias': ?a}};

    test('a token, then a payment request (category 521) to the customer\'s alias, then its status', () async {
      Map<String, dynamic> status = {'statut': 'ENVOYE', 'montant': 5000};
      final b = backend(settings, (r) {
        if (r.url.host == 'auth.example.com') return json({'access_token': 'tok-1', 'token_type': 'Bearer', 'expires_in': 3600});
        if (r.method == 'POST') return json({'statut': 'ENVOYE', 'txId': 'Ab12Cd34Ef56Gh78Ij90', 'endToEndId': 'E2E1'});
        return json(status);
      });
      expect(await b.payinMode('pispi', 'sn'), isTrue, reason: 'never a payment page');
      final p = await b.startPayin(pay(a: '  3F2B8C1E-9A4D-4E6F-8B2A-1C5D7E9F0A3B '));
      expect(p.paymentId, 'Ab12Cd34Ef56Gh78Ij90');
      expect(p.needsCode, isFalse);
      final token = sent.first;
      expect(token.url.toString(), 'https://auth.example.com/oauth2/token');
      expect(token.bodyFields, {'grant_type': 'client_credentials', 'client_id': 'client-1', 'client_secret': 'secret-1', 'scope': 'piz/demande_paiement.write piz/demande_paiement.read'});
      final req = sent[1];
      expect(req.url.toString(), 'https://sandbox.api.pi-bceao.com/piz/v1/demandes-paiements');
      expect(req.headers['Authorization'], 'Bearer tok-1');
      expect(req.headers['x-api-key'], 'key-1');
      final body = jsonDecode(req.body) as Map;
      expect(body['txId'], 'Ab12Cd34Ef56Gh78Ij90');
      expect(body['categorie'], '521');
      expect(body['confirmation'], false);
      expect(body['payeurAlias'], alias, reason: 'trimmed, lower case');
      expect(body['payeAlias'], 'a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d');
      expect(body['montant'], 5000);
      final deadline = DateTime.parse(body['dateLimitePaiement'] as String);
      expect(deadline.isUtc, isTrue);
      expect(deadline.difference(DateTime.now().toUtc()).inSeconds, inInclusiveRange(140, 151), reason: 'under 3 minutes');
      expect(await b.status(p.paymentId), HostedPaymentState.pending);
      expect(sent.last.url.toString(), 'https://sandbox.api.pi-bceao.com/piz/v1/demandes-paiements/Ab12Cd34Ef56Gh78Ij90');
      expect(sent.where((r) => r.url.host == 'auth.example.com'), hasLength(1), reason: 'the token is reused while it lasts');
      status = {'statut': 'IRREVOCABLE', 'montant': 4000};
      expect(await b.status(p.paymentId), HostedPaymentState.mismatch, reason: 'paid for less');
      final again = await b.startPayin(pay());
      status = {'statut': 'IRREVOCABLE', 'montant': 5000};
      expect(await b.status(again.paymentId), HostedPaymentState.paid);
      b.ended(again.paymentId, HostedPaymentState.paid);
      final refused = await b.startPayin(pay());
      status = {'statut': 'REJETE', 'statutRaison': 'AB05'};
      expect(await b.status(refused.paymentId), HostedPaymentState.failed, reason: 'refused or expired');
    });

    test('a wrong alias is refused before and by PI-SPI (BE23); another refusal is the gateway\'s', () async {
      String reasonCode = 'BE23';
      final b = backend(settings, (r) {
        if (r.url.host == 'auth.example.com') return json({'access_token': 'tok', 'expires_in': 3600});
        return json({'statut': 'REJETE', 'statutRaison': reasonCode});
      });
      Future<String> reason(Map<String, dynamic> req) async {
        try {
          await b.startPayin(req);
          return 'sent';
        } on HostedPaymentException catch (e) {
          return e.reason;
        }
      }

      expect(await reason(pay(a: 'not-an-alias')), 'bad_alias');
      expect(await reason(pay(a: null)), 'bad_alias');
      expect(sent, isEmpty, reason: 'nothing sent for a malformed alias');
      expect(await reason(pay()), 'alias_not_found', reason: 'BE23: well formed, unknown to PI-SPI');
      reasonCode = 'DU03';
      expect(await reason(pay()), 'gateway_refused');
      expect(await reason({...pay(), 'currency': 'XAF'}), 'bad_currency');
    });

    test('a request whose answer was lost is followed under its own id, never forgotten or sent twice', () async {
      int posts = 0;
      String mode = 'timeout';
      Map<String, dynamic> status = {'statut': 'IRREVOCABLE', 'montant': 5000};
      final b = backend(settings, (r) {
        if (r.url.host == 'auth.example.com') return json({'access_token': 'tok', 'expires_in': 3600});
        if (r.method == 'POST') {
          posts++;
          if (mode == 'timeout') throw Exception('connection reset');
          if (mode == '502') return json({'message': 'bad gateway'}, 502);
          return http.Response('<html>ok</html>', 200);
        }
        return json(status);
      });
      for (final m in ['timeout', '502', 'html']) {
        mode = m;
        final p = await b.startPayin(pay());
        expect(p.action, 'PENDING', reason: m);
        expect(await b.status(p.paymentId), HostedPaymentState.paid, reason: '$m: accepted in the bank app, still counted');
        b.ended(p.paymentId, HostedPaymentState.paid);
      }
      expect(posts, 3, reason: 'one request each, never re-sent');
      status = {};
      final lost = await b.startPayin(pay());
      final notYet = backend(settings, (r) => r.url.host == 'auth.example.com' ? json({'access_token': 'tok', 'expires_in': 3600}) : (r.method == 'POST' ? json({'statut': 'ENVOYE'}) : json({'message': 'not found'}, 404)));
      final open = await notYet.startPayin(pay());
      expect(await notYet.status(open.paymentId), HostedPaymentState.pending, reason: 'not found before its deadline: may be on its way');
      expect(lost.paymentId, isNotEmpty);
    });

    test('a token refused before its time is renewed once', () async {
      int tokens = 0;
      // Its own client: tokens are kept per client for the whole run.
      final b = backend({'pispi': {...settings['pispi']!, 'clientId': 'client-renew'}}, (r) {
        if (r.url.host == 'auth.example.com') return json({'access_token': 'tok-${++tokens}', 'expires_in': 3600});
        if (r.method == 'POST') return json({'statut': 'ENVOYE'});
        if (r.headers['Authorization'] == 'Bearer tok-1') return json({'message': 'expired'}, 401);
        return json({'statut': 'IRREVOCABLE', 'montant': 5000});
      });
      final p = await b.startPayin(pay(a: '9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d'));
      expect(await b.status(p.paymentId), HostedPaymentState.paid);
      expect(tokens, 2);
    });

    test('a token refused when the request is sent: sent once more under the same id, with a new token', () async {
      int tokens = 0;
      final List<String> ids = [];
      final b = backend({'pispi': {...settings['pispi']!, 'clientId': 'client-renew-post'}}, (r) {
        if (r.url.host == 'auth.example.com') return json({'access_token': 'tok-${++tokens}', 'expires_in': 3600});
        if (r.method == 'POST') {
          ids.add(jsonDecode(r.body)['txId'] as String);
          if (r.headers['Authorization'] == 'Bearer tok-1') return json({'message': 'expired'}, 401);
          return json({'statut': 'ENVOYE'});
        }
        return json({'statut': 'ENVOYE'});
      });
      final p = await b.startPayin(pay(a: '1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d'));
      expect(tokens, 2);
      expect(ids, [p.paymentId, p.paymentId]);
      expect(p.action, 'PENDING');
    });

    test('never outside the sandbox, never without its keys; never the mTLS key or certificate', () async {
      final live = HostedGatewaySettings.fromJson({...settings['pispi']!, 'isSandbox': false, 'mtlsCert': 'CERT', 'mtlsKey': 'KEY'}, doc: 'pispi_settings');
      expect(live.enable, isFalse, reason: 'production needs the mTLS certificate: a server only');
      expect(live.toJson().containsKey('mtlsKey') || live.toJson().containsKey('mtlsCert'), isFalse);
      expect(HostedGatewaySettings.fromJson(live.toJson()).enable, isFalse, reason: 'stays off in the cached copy');
      final sandbox = HostedGatewaySettings.fromJson({...settings['pispi']!, 'gateway': 'pispi', 'isEnabled': true}, doc: 'pispi_settings');
      expect(sandbox.enable, isTrue);
      expect(HostedGatewaySettings.fromJson(sandbox.toJson()).enable, isTrue);
      final b = backend({'pispi': {...settings['pispi']!, 'isSandbox': false}}, (r) => json({}));
      await expectLater(b.startPayin(pay()), throwsA(isA<HostedPaymentException>().having((e) => e.reason, 'reason', 'gateway_not_configured')));
      final noKey = backend({'pispi': {...settings['pispi']!, 'apiKey': ''}}, (r) => json({}));
      await expectLater(noKey.startPayin(pay()), throwsA(isA<HostedPaymentException>().having((e) => e.reason, 'reason', 'gateway_not_configured')));
      expect(sent, isEmpty);
    });
  });
}
