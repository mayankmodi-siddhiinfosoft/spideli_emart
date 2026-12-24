import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

/// F68 (APP-SPEC-F68-CARPOOL-DEPARTURE-SERVED, 23 Dec 2026): when Spideli
/// serves a carpool place, and in which region ([CpRules.servedRegion]), on
/// the shapes of the live data the spec read (zones, regions and the Carpool
/// section of 23 Dec 2026). The service reads them in
/// test/carpool_service_test.dart ("a carpool place is served (F68)").
void main() {
  // The live ids (as in parcel_carrier_regions_test.dart). Cameroun is not
  // published; "Worldwide" still names a region that no longer exists.
  const String cameroun = '0UJDCiTISC58T7WhEAjg';
  const String yde = 'RANln1qefPEoOuqlT0vy';
  const String dla = 'CVt7YJrgyGILT0nGgBxp';
  const String india = 'EBLZwaumlTp4N81ar85J';
  const String deleted = 'FTngBVrRNngciHsCzXnA';

  const CpPoint yaounde = CpPoint(name: 'Yaoundé', latitude: 3.848, longitude: 11.502);
  const CpPoint douala = CpPoint(name: 'Douala', latitude: 4.0511, longitude: 9.7679);
  const CpPoint edea = CpPoint(name: 'Edéa', latitude: 3.8, longitude: 10.1333);
  const CpPoint libreville = CpPoint(name: 'Libreville', latitude: 0.4162, longitude: 9.4673);
  const CpPoint ahmedabad = CpPoint(name: 'Ahmedabad', latitude: 23.0225, longitude: 72.5714);
  const CpPoint bafoussam = CpPoint(name: 'Bafoussam', latitude: 5.4781, longitude: 10.4176);

  /// A square of ±[d] degrees around [lat], [lng].
  List<(double, double)> square(double lat, double lng, double d) => [(lat - d, lng - d), (lat - d, lng + d), (lat + d, lng + d), (lat + d, lng - d)];

  // zone/{id} as on live: Yaounde (regionId Yaounde-Cameroun, regionIds
  // [Yaounde-Cameroun, Cameroun]), Douala (regionId Cameroun, regionIds
  // [Cameroun, Douala-Cameroun]), Worldwide (almost the whole map: regionId
  // the missing region, regionIds [it, India]), and India's city zone.
  final CpZoneInfo yaoundeZone = CpZoneInfo(id: 'z_yde', area: square(3.848, 11.502, 0.3), regionId: yde, regionIds: const [yde, cameroun]);
  final CpZoneInfo doualaZone = CpZoneInfo(id: 'z_dla', area: square(4.0511, 9.7679, 0.3), regionId: cameroun, regionIds: const [cameroun, dla]);
  const CpZoneInfo worldwide = CpZoneInfo(id: 'z_world', area: [(-60, -170), (-60, 170), (75, 170), (75, -170)], regionId: deleted, regionIds: [deleted, india]);
  final CpZoneInfo ahmedabadZone = CpZoneInfo(id: 'z_amd', area: square(23.0225, 72.5714, 0.3), regionId: india, regionIds: const [india]);
  final List<CpZoneInfo> liveZones = [yaoundeZone, doualaZone, worldwide, ahmedabadZone];
  CpZoneInfo unpublished(CpZoneInfo z) => CpZoneInfo(id: z.id, publish: false, area: z.area, regionId: z.regionId, regionIds: z.regionIds);

  // regions/{id}: the deleted one is not there.
  const List<CpRegionInfo> liveRegions = [
    CpRegionInfo(id: cameroun, publish: false, currency: 'XAF', countryCode: 'CM'),
    CpRegionInfo(id: yde, currency: 'XAF', countryCode: 'CM'),
    CpRegionInfo(id: dla, currency: 'XAF', countryCode: 'CM'),
    CpRegionInfo(id: india, currency: 'INR', countryCode: 'IN'),
  ];

  // The section "Spideli Covoiturage" (carpool-service, active).
  const List<String> liveSection = [dla, india, yde];

  ({String regionId, String currency})? served(
    CpPoint at, {
    List<CpZoneInfo>? zones,
    List<CpRegionInfo> regions = liveRegions,
    List<String> section = liveSection,
    bool active = true,
    String? customer,
  }) => CpRules.servedRegion(at, zones: zones ?? liveZones, regions: regions, sectionRegionIds: section, sectionActive: active, customerRegion: customer);

  const ({String regionId, String currency}) inYde = (regionId: yde, currency: 'XAF');
  const ({String regionId, String currency}) inDla = (regionId: dla, currency: 'XAF');
  const ({String regionId, String currency}) inIndia = (regionId: india, currency: 'INR');

  test('5.1 Yaoundé, inside Yaounde (Yaounde-Cameroun) and Worldwide ([missing id, India]): Yaounde-Cameroun in XAF, whichever zone is read first', () {
    expect(served(yaounde), inYde);
    expect(served(yaounde.withCountry('CM')), inYde);
    // 16-21 Dec: with the start's country not known, Worldwide read before the
    // city's zone gave India (both regions served by one zone; first read first).
    expect(served(yaounde, zones: [worldwide, ahmedabadZone, doualaZone, yaoundeZone]), inYde);
    expect(served(yaounde.withCountry('CM'), zones: [worldwide, yaoundeZone]), inYde);
    // The customer stands elsewhere (Douala-Cameroun, or India by an account
    // read there): their region is not one of Yaoundé's.
    expect(served(yaounde.withCountry('CM'), customer: dla), inYde);
    expect(served(yaounde.withCountry('CM'), customer: india), inYde);
  });

  test('5.2 Douala, whose zone has regionId Cameroun (unpublished) and regionIds [Cameroun, Douala-Cameroun]: Douala-Cameroun', () {
    expect(served(douala), inDla);
    expect(served(douala.withCountry('CM'), zones: [worldwide, doualaZone, yaoundeZone]), inDla);
    expect(served(douala, zones: [worldwide, doualaZone]), inDla);
    // Never Cameroun, its regionId: not published, nor in the section.
    expect(served(douala, section: const [cameroun]), isNull);
    // A zone naming its region in regionId only (regionIds empty) serves it too.
    final CpZoneInfo regionIdOnly = CpZoneInfo(id: 'z_dla', area: doualaZone.area, regionId: dla, regionIds: const []);
    expect(served(douala, zones: [regionIdOnly]), inDla);
  });

  test('5.3 Libreville, in no zone of a carpool region: not served (the start\'s country, Gabon, drops India of "Worldwide")', () {
    expect(served(libreville.withCountry('GA')), isNull);
    expect(served(libreville.withCountry('GA'), customer: dla), isNull, reason: 'never the customer\'s region of another place');
    // Our guard needs the place's country: without it the spec's rule finds
    // India through "Worldwide" (published, India a carpool region). The form
    // and the service geocode the start first (CarpoolService.withCountry).
    expect(served(libreville), inIndia);
    // With "Worldwide" unpublished (5.4) Libreville is in no published zone.
    expect(served(libreville, zones: [yaoundeZone, doualaZone, unpublished(worldwide), ahmedabadZone]), isNull);
  });

  test('5.4 Worldwide unpublished, or gone: the same results', () {
    for (final List<CpZoneInfo> zones in [
      [yaoundeZone, doualaZone, unpublished(worldwide), ahmedabadZone],
      [unpublished(worldwide), doualaZone, yaoundeZone],
      [yaoundeZone, doualaZone, ahmedabadZone],
    ]) {
      expect(served(yaounde, zones: zones), inYde);
      expect(served(yaounde.withCountry('CM'), zones: zones), inYde);
      expect(served(douala, zones: zones), inDla);
      expect(served(libreville.withCountry('GA'), zones: zones), isNull);
      expect(served(edea, zones: zones), isNull);
    }
  });

  test('outside every published zone: not served, never the customer\'s region nor their shipping requests\' (removed 23 Dec)', () {
    final List<CpZoneInfo> cities = [yaoundeZone, doualaZone];
    // Edéa (Cameroon) between the two cities: 16-21 Dec gave the customer's
    // region, or the section's region of their country.
    expect(served(edea, zones: cities), isNull);
    expect(served(edea.withCountry('CM'), zones: cities, customer: dla), isNull);
    expect(served(edea, zones: cities, customer: yde, section: const []), isNull);
    // Inside "Worldwide" only, with Cameroon known: India is of another country.
    expect(served(edea.withCountry('CM')), isNull);
    expect(served(edea.withCountry('CM'), customer: dla), isNull);
  });

  test('a region linked to the zone only through its zoneIds', () {
    const String bfs = 'bfs_region';
    final CpZoneInfo bafoussamZone = CpZoneInfo(id: 'z_bfs', area: square(5.4781, 10.4176, 0.3));
    const CpRegionInfo bafoussamRegion = CpRegionInfo(id: bfs, currency: 'XAF', countryCode: 'CM', zoneIds: ['z_bfs']);
    final List<CpZoneInfo> zones = [...liveZones, bafoussamZone];
    const List<CpRegionInfo> regions = [...liveRegions, bafoussamRegion];
    expect(served(bafoussam.withCountry('CM'), zones: zones, regions: regions, section: const [...liveSection, bfs]), (regionId: bfs, currency: 'XAF'));
    expect(served(bafoussam, zones: zones, regions: regions, section: const [...liveSection, bfs], customer: dla), (regionId: bfs, currency: 'XAF'));
    // Only while it qualifies: in the section, published, and the zone published.
    expect(served(bafoussam.withCountry('CM'), zones: zones, regions: regions), isNull);
    expect(served(bafoussam.withCountry('CM'), zones: zones, regions: const [...liveRegions, CpRegionInfo(id: bfs, publish: false, currency: 'XAF', zoneIds: ['z_bfs'])], section: const [bfs]), isNull);
    expect(served(bafoussam.withCountry('CM'), zones: [...liveZones, unpublished(bafoussamZone)], regions: regions, section: const [bfs]), isNull);
    // Yaounde-Cameroun naming Yaounde's zone as well changes nothing.
    expect(served(yaounde, regions: const [...liveRegions, CpRegionInfo(id: yde, currency: 'XAF', countryCode: 'CM', zoneIds: ['z_yde'])]), inYde);
  });

  // A "Centre" region whose zone (±2°) holds Yaoundé's.
  const String centre = 'centre_region';
  final CpZoneInfo centreZone = CpZoneInfo(id: 'z_centre', area: square(4, 11.5, 2), regionIds: const [centre]);
  const List<CpRegionInfo> withCentre = [...liveRegions, CpRegionInfo(id: centre, currency: 'XAF', countryCode: 'CM')];
  const List<String> sectionWithCentre = [...liveSection, centre];

  test('the customer\'s current region first when it qualifies there', () {
    final List<CpZoneInfo> zones = [centreZone, yaoundeZone, doualaZone, worldwide];
    expect(served(yaounde, zones: zones, regions: withCentre, section: sectionWithCentre, customer: centre), (regionId: centre, currency: 'XAF'));
    expect(served(yaounde, zones: zones, regions: withCentre, section: sectionWithCentre, customer: yde), inYde);
    expect(served(douala, customer: dla), inDla);
    // Cameroun, theirs and published, in the same zone as Yaounde-Cameroun.
    final List<CpRegionInfo> camerounOn = [for (final CpRegionInfo r in liveRegions) r.id == cameroun ? const CpRegionInfo(id: cameroun, currency: 'XAF', countryCode: 'CM') : r];
    expect(served(yaounde, regions: camerounOn, section: const [...liveSection, cameroun], customer: cameroun), (regionId: cameroun, currency: 'XAF'));
    // Not when it does not qualify there: not the place's (Douala-Cameroun in
    // Yaoundé), not in the section, or of another country than the start's.
    expect(served(yaounde, zones: zones, regions: withCentre, section: sectionWithCentre, customer: dla), inYde);
    expect(served(yaounde, zones: zones, regions: withCentre, customer: centre), inYde);
    expect(served(yaounde.withCountry('CM'), customer: india), inYde);
    // The spec's rule alone takes India for a customer resolved to India,
    // through "Worldwide", when the start's country is not known.
    expect(served(yaounde, customer: india), inIndia);
  });

  test('else the region of the smallest zone containing the place; on a tie, the region served by the fewest zones, then the smaller id', () {
    expect(served(yaounde, zones: [centreZone, yaoundeZone], regions: withCentre, section: sectionWithCentre), inYde);
    expect(served(yaounde, zones: [yaoundeZone, centreZone], regions: withCentre, section: sectionWithCentre), inYde);
    // Smallest first even when its region is served by more zones: 16-21 Dec
    // took Centre (one zone) over Yaounde-Cameroun (two).
    final CpZoneInfo mbalmayo = CpZoneInfo(id: 'z_mbm', area: square(3.52, 11.5, 0.1), regionIds: const [yde]);
    expect(served(yaounde, zones: [centreZone, yaoundeZone, mbalmayo], regions: withCentre, section: sectionWithCentre), inYde);
    // Outside the small zone, inside Centre's: Centre.
    expect(served(const CpPoint(latitude: 4.5, longitude: 12.4), zones: [centreZone, yaoundeZone], regions: withCentre, section: sectionWithCentre), (regionId: centre, currency: 'XAF'));
    // One zone, two regions: the one served by the fewest zones (Cameroun is in two).
    final List<CpRegionInfo> camerounOn = [for (final CpRegionInfo r in liveRegions) r.id == cameroun ? const CpRegionInfo(id: cameroun, currency: 'XAF', countryCode: 'CM') : r];
    expect(served(yaounde, regions: camerounOn, section: const [...liveSection, cameroun]), inYde);
    expect(served(douala, regions: camerounOn, section: const [...liveSection, cameroun]), inDla);
    // The same polygon twice, each region in one zone: the smaller id, whatever the order.
    const CpRegionInfo a = CpRegionInfo(id: 'a_region', currency: 'XAF');
    const CpRegionInfo b = CpRegionInfo(id: 'b_region', currency: 'XAF');
    final CpZoneInfo za = CpZoneInfo(id: 'z_a', area: square(3.848, 11.502, 0.3), regionIds: const ['a_region']);
    final CpZoneInfo zb = CpZoneInfo(id: 'z_b', area: square(3.848, 11.502, 0.3), regionIds: const ['b_region']);
    for (final List<CpZoneInfo> zones in [
      [za, zb],
      [zb, za],
    ]) {
      expect(served(yaounde, zones: zones, regions: const [a, b], section: const [])?.regionId, 'a_region');
    }
  });

  test('a +91 number in Yaoundé: Yaounde-Cameroun (the rule never reads the phone number nor the locale)', () {
    // The service gives the rule the place's own country only; the customer
    // with an Indian number and an Indian locale has no current region in
    // Yaoundé (the zones there name several).
    expect(served(yaounde), inYde, reason: 'the place\'s country not found');
    expect(served(yaounde.withCountry('CM')), inYde);
    expect(served(yaounde, zones: [worldwide, yaoundeZone]), inYde);
  });

  test('our guard: with the place\'s own country known, a region of another country never qualifies; a region with no country is kept', () {
    expect(served(edea.withCountry('CM')), isNull);
    expect(served(edea), inIndia, reason: 'the spec\'s rule: India through "Worldwide"');
    expect(served(ahmedabad.withCountry('IN')), inIndia);
    expect(served(ahmedabad), inIndia);
    // Lagos (Nigeria): no Nigerian region; "Worldwide" gives no Indian ride.
    expect(served(const CpPoint(latitude: 6.5244, longitude: 3.3792, countryCode: 'NG')), isNull);
    // A place claiming another country than its zone's regions (the form's
    // country is the one checked): refused; with "Worldwide" there, India.
    expect(served(yaounde.withCountry('IN'), zones: [yaoundeZone, doualaZone]), isNull);
    expect(served(yaounde.withCountry('IN')), inIndia);
    // Regions with no country code: nothing to compare.
    final List<CpRegionInfo> noCountry = [for (final CpRegionInfo r in liveRegions) CpRegionInfo(id: r.id, publish: r.publish, currency: r.currency)];
    expect(served(edea.withCountry('CM'), regions: noCountry), inIndia);
    expect(served(yaounde.withCountry('IN'), regions: noCountry), inYde);
  });

  test('the Carpool section: only its regions (none named: every region), and only while active', () {
    expect(served(yaounde, section: const [dla]), isNull);
    expect(served(yaounde, section: const [dla], customer: dla), isNull);
    expect(served(yaounde, section: const []), inYde);
    expect(served(douala, section: const ['  $dla ']), inDla);
    expect(served(yaounde, active: false), isNull);
    expect(served(douala, active: false, customer: dla), isNull);
  });

  test('a region without a currency: refused, as before (never another region in its place)', () {
    final List<CpRegionInfo> ydeNoCurrency = [for (final CpRegionInfo r in liveRegions) r.id == yde ? const CpRegionInfo(id: yde, currency: ' ', countryCode: 'CM') : r];
    expect(served(yaounde, regions: ydeNoCurrency), isNull);
    expect(served(yaounde, regions: [for (final CpRegionInfo r in liveRegions) r.id == yde ? const CpRegionInfo(id: yde, currency: ' xaf ', countryCode: 'CM') : r]), inYde);
  });

  test('a place with no position, or at 0, 0: not served', () {
    expect(served(const CpPoint(name: 'Somewhere')), isNull);
    expect(served(const CpPoint(latitude: 0, longitude: 0)), isNull);
  });

  test('the refusal\'s key is the form\'s English text; a country is read as an ISO code', () {
    expect(CpRules.noStartRegionKey, "Spideli does not serve the place where the ride starts yet.");
    expect([CpRules.isoCountry(' cm '), CpRules.isoCountry('CMR'), CpRules.isoCountry(null), CpRules.isoCountry('c1')], ['CM', '', '', '']);
    // A country that is not an ISO code is no country: no guard.
    expect(served(edea.withCountry('Cameroon')), inIndia);
  });

  test('the zones\' areas and the inside test', () {
    // 1° × 1° on the equator: 111.19 km × 111.19 km; at 60° half as wide.
    expect(CpRules.zoneAreaKm2(const [(0, 0), (0, 1), (1, 1), (1, 0)]), closeTo(12364, 2));
    expect(CpRules.zoneAreaKm2(const [(1, 0), (1, 1), (0, 1), (0, 0)]), closeTo(12364, 2), reason: 'either way round');
    expect(CpRules.zoneAreaKm2(const [(60, 0), (60, 1), (61, 1), (61, 0)]), closeTo(12364 * 0.4924, 15));
    expect(CpRules.zoneAreaKm2(const [(0, 0), (0, 1)]), 0);
    expect(CpRules.zoneAreaKm2(worldwide.area), greaterThan(CpRules.zoneAreaKm2(yaoundeZone.area) * 1000));
    // The same answer as Constant.isPointInPolygon, which places the customer.
    final List<(double, double)> shape = [(3.5, 11.2), (3.6, 11.9), (4.2, 11.8), (4.0, 11.5), (4.3, 11.1)];
    final List<GeoPoint> geo = [for (final (double lat, double lng) in shape) GeoPoint(lat, lng)];
    for (double lat = 3.4; lat <= 4.4; lat += 0.05) {
      for (double lng = 11.0; lng <= 12.0; lng += 0.05) {
        expect(CpRules.inArea(lat, lng, shape), Constant.isPointInPolygon(LatLng(lat, lng), geo), reason: '$lat, $lng');
      }
    }
  });
}
