import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/controller/add_product_controller.dart';

/// The product form's price preview (emulator test of 8 Dec 2026): with no
/// reduced price (0) it showed "0 FCFA" as the price and the normal price
/// struck through, while customers pay the normal price.
void main() {
  test('no reduced price: the normal price, not struck through', () {
    final AddProductController form = AddProductController();
    form.regularPrice.value = 300000;
    form.discountPrice.value = 0;
    expect(form.previewPrice, 300000);
    expect(form.previewStrikesRegular, isFalse);
  });

  test('a reduced price is the price, the normal one struck through beside it', () {
    final AddProductController form = AddProductController();
    form.regularPrice.value = 300000;
    form.discountPrice.value = 250000;
    expect(form.previewPrice, 250000);
    expect(form.previewStrikesRegular, isTrue);
  });
}
