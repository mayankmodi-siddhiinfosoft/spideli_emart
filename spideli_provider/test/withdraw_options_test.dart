import 'package:flutter_test/flutter_test.dart';
import 'package:spideliprovider/controller/wallet_controller.dart';
import 'package:spideliprovider/model/withdraw_method_model.dart';

/// The withdraw sheet sends only a method it shows: its default (bank, 0) is
/// replaced by the first option shown, and nothing is sent when none is.
void main() {
  final WithdrawMethodModel all = WithdrawMethodModel(
    id: 'u1',
    flutterWave: FlutterWave(accountNumber: '1', bankCode: '2'),
    paypal: Paypal(email: 'a@b.c'),
    razorpay: RazorpayModel(accountId: 'r'),
    stripe: Stripe(accountId: 's'),
    myCoolPay: MyCoolPayWithdraw(operator: 'CM_OM', phoneNumber: '699009900'),
  );

  test('the options shown, in the sheet order', () {
    expect(WalletController.withdrawOptions(hasBankAccount: true, method: all, myCoolPayOffered: true), [0, 1, 2, 3, 4, 5]);
    // Withdrawals switched off in a gateway's settings hide it (null keeps it, as before).
    expect(
      WalletController.withdrawOptions(hasBankAccount: false, method: all, flutterWaveWithdraw: false, paypalWithdraw: null, razorpayWithdraw: true, stripeWithdraw: false, myCoolPayOffered: false),
      [2, 3],
    );
    // A method model that was never saved shows no gateway.
    expect(WalletController.withdrawOptions(hasBankAccount: false, method: WithdrawMethodModel(stripe: Stripe(accountId: 's')), myCoolPayOffered: true), isEmpty);
  });

  test('only MyCoolPay saved: the sheet picks it, never "bank"', () {
    final List<int> options = WalletController.withdrawOptions(
      hasBankAccount: false,
      method: WithdrawMethodModel(id: 'u1', myCoolPay: MyCoolPayWithdraw(operator: 'CM_MOMO', phoneNumber: '677112233')),
      myCoolPayOffered: true,
    );
    expect(options, [5]);
    expect(WalletController.withdrawSelection(0, options), 5);
  });

  test('a choice shown is kept; with nothing shown there is no choice', () {
    expect(WalletController.withdrawSelection(4, [0, 2, 4]), 4);
    expect(WalletController.withdrawSelection(1, [2, 4]), 2);
    expect(WalletController.withdrawSelection(0, []), isNull);
  });
}
