// F87 (APP-SPEC-F87-SEARCH-WITHOUT-ACCENTS), client point 87: every search
// ignores case and accents, as spideli.com does (lower case, NFD, the marks
// U+0300 to U+036F dropped, trimmed), and shows the names as written.
import 'dart:io';

import 'package:customer/controllers/search_controller.dart';
import 'package:customer/models/commodities_model.dart';
import 'package:customer/models/customer_notification_model.dart';
import 'package:customer/models/product_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/utils/commodities_rules.dart';
import 'package:customer/utils/customer_notification_record.dart';
import 'package:customer/utils/home_services.dart';
import 'package:customer/utils/phone_fill.dart';
import 'package:customer/utils/search_text.dart';
import 'package:customer/widget/contact_list_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

VendorModel _store(String id, String title) => VendorModel.fromJson({'id': id, 'title': title});
ProductModel _product(String id, String name, String store) => ProductModel.fromJson({'id': id, 'name': name, 'vendorID': store});

void main() {
  group('the rule', () {
    test('the website\'s examples', () {
      expect(SearchText.fold('Bûche de Noël'), 'buche de noel');
      expect(SearchText.fold('Yaoundé'), 'yaounde');
      expect(SearchText.fold('  ÉCOLE  '), 'ecole');
      expect(SearchText.fold(null), '');
      expect(SearchText.fold('   '), '');
    });

    test('an accent typed as its own mark (NFD) is dropped too', () {
      expect(SearchText.fold('Bu\u0302che'), 'buche');
      expect(SearchText.fold('Yaounde\u0301'), 'yaounde');
    });

    test('as JavaScript\'s normalize("NFD") then /[\\u0300-\\u036f]/ (values from Python\'s unicodedata)', () {
      const Map<String, String> web = {
        'Ñandú': 'nandu',
        'Şişli': 'sisli',
        'İstanbul': 'istanbul',
        'Ærø': 'ærø',
        'Œuf': 'œuf',
        'Straße': 'straße',
        'Ðakar': 'ðakar',
        'Hà Nội': 'ha noi',
        'Mbalmayo-Ébolowa': 'mbalmayo-ebolowa',
        'دواء': 'دواء',
      };
      web.forEach((input, expected) => expect(SearchText.fold(input), expected, reason: input));
    });

    test('contains and any: an empty query matches, a name is never changed', () {
      expect(SearchText.contains('Bûche glacée', 'BUCHE'), isTrue);
      expect(SearchText.contains('Bûche glacée', 'glace'), isTrue);
      expect(SearchText.contains('Bûche glacée', 'noel'), isFalse);
      expect(SearchText.contains(null, ''), isTrue);
      expect(SearchText.any([null, 'Café Noir'], 'cafe'), isTrue);
      expect(SearchText.any(const [], 'x'), isFalse);
    });

    test('the same file in the Customer, Store and Driver apps', () {
      final String mine = File('lib/utils/search_text.dart').readAsStringSync();
      for (final String app in ['vendor', 'driver']) {
        final File other = File('../$app/lib/utils/search_text.dart');
        if (!other.existsSync()) continue;
        expect(other.readAsStringSync(), mine, reason: app);
      }
    });
  });

  group('the searches', () {
    test('the spec\'s test: "buche", "bûche", "BUCHE" find both, shown as written', () {
      final store = _store('v1', 'Pâtisserie Étoile');
      final products = [_product('p1', 'Bûche glacée', 'v1'), _product('p2', 'Buche nature', 'v1'), _product('p3', 'Galette', 'v1')];
      for (final String q in ['buche', 'bûche', 'BUCHE', ' Bûche ']) {
        final found = SearchScreenController.results(q, [store], products);
        expect([for (final p in found.products) p.name], ['Bûche glacée', 'Buche nature'], reason: q);
        expect([for (final s in found.stores) s.title], ['Pâtisserie Étoile'], reason: q);
      }
      expect([for (final s in SearchScreenController.results('patisserie etoile', [store], products).stores) s.title], ['Pâtisserie Étoile']);
      expect(SearchScreenController.results('   ', [store], products).products, isEmpty, reason: 'spaces only: nothing, as an empty box');
    });

    test('services, commodities, contacts and notifications', () {
      expect(HomeServices.matches(SectionModel(name: 'Électronique'), 'electro'), isTrue);
      const ComItem cocoa = ComItem(id: 'a', code: 'CMD-1', kind: 'product', productId: 'p1', productName: 'Café', title: 'Grains séchés', city: 'Yaoundé', description: '');
      expect(ComRules.matches(cocoa, words: 'cafe yaounde'), isTrue);
      expect(ComRules.matches(cocoa, words: 'SECHES'), isTrue);
      expect(contactMatches(const PickedContact(name: 'Hélène Ngono', phone: '677 00 00 00'), 'helene'), isTrue);
      const n = CustomerNotificationModel(id: 'n', title: 'Votre bûche est prête', body: 'Pâtisserie');
      expect(CustomerNotificationRecord.search([n], 'buche patisserie'), [n]);
      expect(CustomerNotificationRecord.search([const CustomerNotificationModel(id: 'o', title: 'Œufs frais')], 'oeufs').length, 1, reason: 'œ written out, as before');
    });
  });
}
