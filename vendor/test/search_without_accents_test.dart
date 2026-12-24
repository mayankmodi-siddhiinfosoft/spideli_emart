// F87 (APP-SPEC-F87-SEARCH-WITHOUT-ACCENTS), client point 87: the Store app's
// searches ignore case and accents, as spideli.com does. The rule itself is
// tested in customer/test/search_without_accents_test.dart (same file).
import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/app/add_advertisement_screen/advert_store_picker.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/search_text.dart';

void main() {
  test('the rule', () {
    expect(SearchText.fold('Bûche de Noël'), 'buche de noel');
    expect(SearchText.contains('Bûche glacée', 'BUCHE'), isTrue);
    expect(SearchText.contains('Buche nature', 'bûche'), isTrue);
  });

  test('the advert\'s store picker finds "Pâtisserie Étoile" by "patisserie"', () {
    final stores = [VendorModel.fromJson({'id': 'a', 'title': 'Pâtisserie Étoile'}), VendorModel.fromJson({'id': 'b', 'title': 'Boulangerie'})];
    expect([for (final s in AdvertStorePickerSheet.matching(stores, 'patisserie ETOILE')) s.id], ['a']);
    expect(AdvertStorePickerSheet.matching(stores, '  ').length, 2);
  });
}
