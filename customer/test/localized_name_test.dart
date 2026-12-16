import 'package:customer/models/section_model.dart';
import 'package:customer/models/service_group_model.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/utils/finance_section.dart';
import 'package:customer/utils/home_services.dart';
import 'package:customer/utils/localized_name.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// F62: sections, service groups and services carry `names: {en, fr}` next
/// to the English `name`. French shows names.fr when filled, else names.en,
/// else name; Arabic and other languages show English.
void main() {
  tearDown(() => Get.locale = null);

  group('LocalizedName.of', () {
    const Map<String, String> both = {'en': 'Pharmacy', 'fr': 'Pharmacie'};

    test('French with a French name shows it', () {
      expect(LocalizedName.of(both, 'Pharmacy', language: 'fr'), 'Pharmacie');
    });

    test('English and Arabic show the English name', () {
      expect(LocalizedName.of(both, 'Pharmacy', language: 'en'), 'Pharmacy');
      expect(LocalizedName.of(both, 'Pharmacy', language: 'ar'), 'Pharmacy');
      expect(LocalizedName.of(both, 'Pharmacy', language: 'de'), 'Pharmacy');
    });

    test('a blank or missing French name falls back to the English one', () {
      expect(LocalizedName.of({'en': 'Pharmacy', 'fr': ''}, 'Pharmacy', language: 'fr'), 'Pharmacy');
      expect(LocalizedName.of({'en': 'Pharmacy', 'fr': '   '}, 'Pharmacy', language: 'fr'), 'Pharmacy');
      expect(LocalizedName.of({'en': 'Pharmacy'}, 'Pharmacy', language: 'fr'), 'Pharmacy');
    });

    test('without names (saved before F62) or with a blank English one, name shows', () {
      expect(LocalizedName.of(null, 'Pharmacy', language: 'fr'), 'Pharmacy');
      expect(LocalizedName.of({'en': '', 'fr': ''}, 'Pharmacy', language: 'fr'), 'Pharmacy');
      expect(LocalizedName.of({'en': ' '}, 'Pharmacy', language: 'en'), 'Pharmacy');
      expect(LocalizedName.of(null, null, language: 'en'), '');
    });

    test('names.en wins over a different name', () {
      expect(LocalizedName.of({'en': 'Drugstore', 'fr': ''}, 'Pharmacy', language: 'ar'), 'Drugstore');
    });

    test('the app language is read when not given', () {
      Get.locale = const Locale('fr');
      expect(LocalizedName.of(both, 'Pharmacy'), 'Pharmacie');
      Get.locale = const Locale('ar');
      expect(LocalizedName.of(both, 'Pharmacy'), 'Pharmacy');
      Get.locale = const Locale('fr', 'CA');
      expect(LocalizedName.of(both, 'Pharmacy'), 'Pharmacie');
    });

    test('HTML-escaped names are shown as typed', () {
      expect(LocalizedName.of(null, 'Online Shopping &amp; Restaurant', language: 'en'), 'Online Shopping & Restaurant');
      expect(LocalizedName.of(LocalizedName.parse({'en': 'Transport &amp; Delivery', 'fr': 'Transport &amp; livraison'}), 'x', language: 'fr'), 'Transport & livraison');
    });
  });

  group('LocalizedName.parse', () {
    test('keeps the en and fr texts, trimmed and decoded', () {
      expect(LocalizedName.parse({'en': ' Cab Service ', 'fr': 'Service de taxi', 'ar': 'خدمة', 'x': 1}), {'en': 'Cab Service', 'fr': 'Service de taxi'});
      expect(LocalizedName.parse({'en': 'A &amp; B', 'fr': ''}), {'en': 'A & B', 'fr': ''});
    });

    test('anything but a map is no names; non-text values are dropped', () {
      expect(LocalizedName.parse(null), isNull);
      expect(LocalizedName.parse('Pharmacy'), isNull);
      expect(LocalizedName.parse(['en']), isNull);
      expect(LocalizedName.parse({'en': 3, 'fr': null}), <String, String>{});
    });

    test('decode keeps unknown and out-of-range entities', () {
      expect(LocalizedName.decode('&unknown; &#99999999; &#x41;'), '&unknown; &#99999999; A');
      expect(LocalizedName.decode('Fish & Chips'), 'Fish & Chips');
    });

    test('all lists every non-empty name for the search', () {
      expect(LocalizedName.all({'en': 'Pharmacy', 'fr': 'Pharmacie'}, 'Pharmacy'), ['Pharmacy', 'Pharmacy', 'Pharmacie']);
      expect(LocalizedName.all({'en': '', 'fr': ''}, 'Pharmacy'), ['Pharmacy']);
      expect(LocalizedName.all(null, null), isEmpty);
    });
  });

  group('SectionModel', () {
    test('reads names next to the English name and shows the right one', () {
      final SectionModel s = SectionModel.fromJson({'id': 'ph', 'name': 'Pharmacy', 'names': {'en': 'Pharmacy', 'fr': 'Pharmacie'}});
      expect(s.name, 'Pharmacy');
      Get.locale = const Locale('fr');
      expect(s.displayName, 'Pharmacie');
      Get.locale = const Locale('en');
      expect(s.displayName, 'Pharmacy');
      Get.locale = const Locale('ar');
      expect(s.displayName, 'Pharmacy');
    });

    test('a section saved before F62 shows its name in every language', () {
      final SectionModel s = SectionModel.fromJson({'id': 'old', 'name': 'Restaurants'});
      expect(s.names, isNull);
      for (final String code in ['en', 'fr', 'ar']) {
        Get.locale = Locale(code);
        expect(s.displayName, 'Restaurants');
      }
    });

    test('toJson keeps names, so a copy reads the same', () {
      final SectionModel s = SectionModel.fromJson({'id': 'ph', 'name': 'Pharmacy', 'names': {'en': 'Pharmacy', 'fr': 'Pharmacie'}});
      expect(SectionModel.fromJson(s.toJson()).names, {'en': 'Pharmacy', 'fr': 'Pharmacie'});
      expect(SectionModel.fromJson({'id': 'old', 'name': 'Old'}).toJson().containsKey('names'), isFalse);
    });
  });

  group('ServiceGroupModel', () {
    test('names give the heading; name stays English and decoded', () {
      final ServiceGroupModel g = ServiceGroupModel.fromJson({'name': 'Transport &amp; Delivery', 'names': {'en': 'Transport &amp; Delivery', 'fr': 'Transport et livraison'}}, docId: 'transport');
      expect(g.name, 'Transport & Delivery');
      Get.locale = const Locale('fr');
      expect(g.displayName, 'Transport et livraison');
      Get.locale = const Locale('ar');
      expect(g.displayName, 'Transport & Delivery');
    });

    test('the older per-language name map: English is the name, French shows in French', () {
      final ServiceGroupModel g = ServiceGroupModel.fromJson({'name': {'en': 'Food', 'fr': 'Alimentation', 'ar': 'طعام'}}, docId: 'food');
      expect(g.name, 'Food');
      Get.locale = const Locale('fr');
      expect(g.displayName, 'Alimentation');
      Get.locale = const Locale('ar');
      expect(g.displayName, 'Food', reason: 'Arabic shows English (F62), not an "ar" entry');
    });

    test('names win over the older map in name', () {
      final ServiceGroupModel g = ServiceGroupModel.fromJson({'name': {'en': 'Food', 'fr': 'Ancien'}, 'names': {'en': 'Food', 'fr': 'Nourriture'}}, docId: 'food');
      Get.locale = const Locale('fr');
      expect(g.displayName, 'Nourriture');
    });
  });

  group('the More panel', () {
    final SectionModel pharmacy = SectionModel.fromJson({'id': 'ph', 'name': 'Pharmacy', 'names': {'en': 'Pharmacy', 'fr': 'Pharmacie'}, 'serviceGroup': 'health', 'order': 1});
    final SectionModel cab = SectionModel.fromJson({'id': 'cab', 'name': 'Taxi', 'order': 2});
    final ServiceGroupModel health = ServiceGroupModel.fromJson({'name': 'Health', 'names': {'en': 'Health', 'fr': 'Santé'}, 'order': 1}, docId: 'health');

    test('group headings follow a change of language without reloading', () {
      final List<ServiceGroupView> groups = HomeServices.group([pharmacy, cab], [health]);
      expect(groups.map((g) => g.id), ['health', HomeServices.othersGroupId]);
      Get.locale = const Locale('fr');
      expect(groups.first.title, 'Santé');
      Get.locale = const Locale('en');
      expect(groups.first.title, 'Health');
      expect(groups.last.title, 'Others');
      expect(groups.first.withServices([pharmacy]).title, 'Health');
    });

    test('a group with no name at all is headed by the app\'s "Others"', () {
      final ServiceGroupModel blank = ServiceGroupModel.fromJson({'name': ''}, docId: 'blank');
      expect(ServiceGroupView(id: 'blank', group: blank, services: [cab]).title, 'Others');
    });

    test('the search finds a service by its French or English name in any language', () {
      Get.locale = const Locale('en');
      expect(HomeServices.matches(pharmacy, 'pharmacie'), isTrue);
      Get.locale = const Locale('fr');
      expect(HomeServices.matches(pharmacy, 'pharmacy'), isTrue);
      expect(HomeServices.matches(pharmacy, 'PHARM'), isTrue);
      expect(HomeServices.matches(pharmacy, 'taxi'), isFalse);
      expect(HomeServices.matches(cab, 'tax'), isTrue);
    });

    test('the built-in Finance section keeps its typed name; admin sections show displayName', () {
      final SectionModel builtIn = FinanceSection.builtIn();
      expect(FinanceSection.isBuiltIn(builtIn), isTrue);
      expect(FinanceSection.label(builtIn), 'Spideli Finance');
      Get.locale = const Locale('fr');
      expect(FinanceSection.label(pharmacy), 'Pharmacie');
      final SectionModel adminFinance = SectionModel.fromJson({'id': 'fin', 'name': 'Finance', 'names': {'en': 'Finance', 'fr': 'Finances'}, 'serviceTypeFlag': FinanceSection.flag});
      expect(FinanceSection.isBuiltIn(adminFinance), isFalse);
      expect(FinanceSection.label(adminFinance), 'Finances');
    });

    test('the built-in Finance label is the app\'s own translation; admin names stay English in Arabic', () {
      Get.addTranslations(LocalizationService().keys);
      addTearDown(Get.clearTranslations);
      Get.locale = const Locale('ar');
      final SectionModel builtIn = FinanceSection.builtIn();
      expect(FinanceSection.label(builtIn), 'Spideli المالية');
      expect(HomeServices.matches(builtIn, 'المالية'), isTrue);
      expect(FinanceSection.label(pharmacy), 'Pharmacy');
      expect(HomeServices.matches(pharmacy, 'pharm'), isTrue);
    });
  });
}
