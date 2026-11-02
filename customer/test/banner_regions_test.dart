import 'package:customer/models/banner_model.dart';
import 'package:customer/utils/home_services.dart';
import 'package:customer/utils/region_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Banners per region (client point 82): `regionIds` empty or missing = every
/// region, else only the listed ones; a customer whose region is unknown sees
/// only the every-region banners, as on the website.
void main() {
  group('RegionService.isBannerShown', () {
    test('no regions: shown everywhere, to a customer of unknown region too', () {
      for (final dynamic ids in [null, const [], const ['']]) {
        expect(RegionService.isBannerShown(ids, const ['cm']), isTrue, reason: '$ids');
        expect(RegionService.isBannerShown(ids, const []), isTrue, reason: '$ids');
      }
    });

    test('listed regions: shown in those only', () {
      expect(RegionService.isBannerShown(const ['cm', 'ga'], const ['ga']), isTrue);
      expect(RegionService.isBannerShown(const ['cm'], const ['ga']), isFalse);
    });

    test('any of the customer\'s regions will do', () {
      expect(RegionService.isBannerShown(const ['douala'], const ['cm', 'douala']), isTrue);
    });

    test('a customer of unknown region sees no regional banner - unlike a section', () {
      expect(RegionService.isBannerShown(const ['cm'], const []), isFalse);
      expect(RegionService.isAvailableInAnyRegion(const ['cm'], const []), isTrue);
    });
  });

  group('the banners carry their regions', () {
    test('banner_items: regionIds read, anything else is every region', () {
      expect(BannerModel.fromJson({'id': 'b1', 'regionIds': ['cm', '', 'ga']}).regionIds, ['cm', 'ga']);
      expect(BannerModel.fromJson({'id': 'b1'}).regionIds, isEmpty);
      expect(BannerModel.fromJson({'id': 'b1', 'regionIds': 'cm'}).regionIds, isEmpty);
      expect(BannerModel.fromJson({'id': 'b1', 'regionIds': ['cm']}).toJson()['regionIds'], ['cm']);
    });

    test("the home's own banners: from a map entry; a plain image URL has none", () {
      expect(HomeBanner.parse({'photo': 'https://x/1.png', 'regionIds': ['cm']})!.regionIds, ['cm']);
      expect(HomeBanner.parse('https://x/1.png')!.regionIds, isEmpty);
    });
  });
}
