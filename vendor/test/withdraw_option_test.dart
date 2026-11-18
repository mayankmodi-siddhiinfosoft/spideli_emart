import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/controller/wallet_controller.dart';
import 'package:vendor/models/payment_model/stripe_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/withdraw_method_model.dart';

/// The withdraw sheet opens on an option it shows, and sends only one it
/// shows: a store whose only method is MyCoolPay never asks for "bank" with no
/// bank details.
void main() {
  tearDown(() => Constant.userModel = null);

  test('the selection stays when shown, else moves to the first one shown', () {
    expect(WalletController.withdrawSelection(0, [0, 2, 5]), 0);
    expect(WalletController.withdrawSelection(2, [0, 2, 5]), 2);
    expect(WalletController.withdrawSelection(0, [5]), 5);
    expect(WalletController.withdrawSelection(4, [1, 3]), 1);
    expect(WalletController.withdrawSelection(0, []), isNull);
  });

  test('only MyCoolPay set up: bank is not an option, MyCoolPay is', () {
    Constant.userModel = UserModel();
    final c = WalletController();
    c.withdrawMethodModel.value = WithdrawMethodModel(myCoolPay: MyCoolPayWithdraw(operator: 'CM_OM', phoneNumber: '677112233'));
    c.myCoolPayWithdrawOffered.value = true;
    expect(c.visibleWithdrawOptions(), [5]);
    expect(WalletController.withdrawSelection(c.selectedValue.value, c.visibleWithdrawOptions()), 5);
    // Switched off for withdrawals: nothing to request.
    c.myCoolPayWithdrawOffered.value = false;
    expect(c.visibleWithdrawOptions(), isEmpty);
  });

  test('every method shows as the sheet shows it', () {
    Constant.userModel = UserModel()..userBankDetails = UserBankDetails(accountNumber: '123');
    final c = WalletController();
    c.withdrawMethodModel.value = WithdrawMethodModel(stripe: Stripe(accountId: 'acct'), paypal: Paypal(email: 'a@b.c'));
    expect(c.visibleWithdrawOptions(), [0, 2, 4]);
    // Stripe switched off for withdrawals by the admin.
    c.stripeSettingData.value = StripeModel(isWithdrawEnabled: false);
    expect(c.visibleWithdrawOptions(), [0, 2]);
  });
}
