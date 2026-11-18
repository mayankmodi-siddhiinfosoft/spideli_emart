// The withdraw sheet sends only an option the driver sees: it opens on the
// first one shown when the current one (by default 0, the bank) is not.
import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/wallet_controller.dart';
import 'package:driver/models/payment_model/paypal_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/models/withdraw_method_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  UserModel? userBefore;
  setUp(() => userBefore = Constant.userModel);
  tearDown(() => Constant.userModel = userBefore);

  test('withdrawChoice keeps a shown option, else takes the first shown', () {
    expect(WalletController.withdrawChoice(0, [0, 2]), 0);
    expect(WalletController.withdrawChoice(0, [5]), 5, reason: 'MyCoolPay only: not the hidden bank');
    expect(WalletController.withdrawChoice(4, [1, 2]), 1);
    expect(WalletController.withdrawChoice(2, [1, 2]), 2);
    expect(WalletController.withdrawChoice(0, const []), isNull);
  });

  test('visibleWithdrawOptions: the sheet\'s rules, MyCoolPay only when offered', () {
    Constant.userModel = UserModel(id: 'd1');
    final c = WalletController();
    c.withdrawMethodModel.value = WithdrawMethodModel(myCoolPay: MyCoolPayWithdraw(operator: 'CM_OM', phoneNumber: '691234567'));
    expect(c.visibleWithdrawOptions(), isEmpty, reason: 'MyCoolPay saved but not offered');
    c.myCoolPayWithdrawOffered.value = true;
    expect(c.visibleWithdrawOptions(), [5]);
    expect(WalletController.withdrawChoice(c.selectedValue.value, c.visibleWithdrawOptions()), 5);

    // The old methods: a null isWithdrawEnabled still counts as on.
    c.withdrawMethodModel.value.paypal = Paypal(name: 'PayPal', email: 'jean@example.com');
    expect(c.visibleWithdrawOptions(), [2, 5]);
    c.payPalModel.value = PayPalModel(isWithdrawEnabled: false);
    expect(c.visibleWithdrawOptions(), [5]);

    Constant.userModel = UserModel(id: 'd1')..userBankDetails = UserBankDetails(accountNumber: '123');
    expect(c.visibleWithdrawOptions(), [0, 5]);
  });
}
