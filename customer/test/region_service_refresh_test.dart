import 'package:customer/models/region_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/region_service.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regions added while the app runs (23 Dec 2026: the regions and currencies
/// were read once per app start, so a region the admin added was unknown
/// until a restart). No listener: a lookup of a region not held reads again
/// (at most every 5 minutes), and so does the app coming back to the front
/// 30 minutes after the last read.
void main() {
  late FakeFirebaseFirestore db;
  late DateTime clock;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    clock = DateTime(2026, 12, 23, 10);
    RegionService.now = () => clock;
    await db.doc('currencies/xaf').set({'id': 'xaf', 'code': 'XAF', 'symbol': 'FCFA', 'decimal_degits': 0, 'isActive': true});
    await db.doc('regions/yde').set({'id': 'yde', 'name': 'Yaounde', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true});
  });

  tearDown(() => RegionService.now = DateTime.now);

  Future<void> settle(WidgetTester tester) => tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));

  List<String?> published() => RegionService.publishedRegions.map((r) => r.id).toList();

  testWidgets('a region added after the first read is found on its first lookup', (tester) async {
    await tester.runAsync(() => RegionService.ensureLoaded(force: true));
    await tester.runAsync(() => db.doc('regions/dla').set({'id': 'dla', 'name': 'Douala', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true}));

    RegionService.regionById('dla');
    await settle(tester);

    final RegionModel? douala = RegionService.regionById('dla');
    expect(douala?.name, 'Douala');
    expect(RegionService.currencyForRegion('dla')?.code, 'XAF');
  });

  testWidgets('a region still missing is read again at most every 5 minutes', (tester) async {
    await tester.runAsync(() => RegionService.ensureLoaded(force: true));
    clock = clock.add(const Duration(minutes: 10));
    expect(RegionService.regionById('gone'), isNull); // reads again
    await settle(tester);
    await tester.runAsync(() => db.doc('regions/kri').set({'id': 'kri', 'name': 'Kribi', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true}));

    clock = clock.add(const Duration(minutes: 2));
    expect(RegionService.regionById('gone'), isNull); // too soon: no read
    await settle(tester);
    expect(published(), isNot(contains('kri')));

    clock = clock.add(const Duration(minutes: 4));
    expect(RegionService.regionById('kri'), isNull); // 6 minutes after: reads
    await settle(tester);
    expect(RegionService.regionById('kri')?.name, 'Kribi');
  });

  testWidgets('back in front: read again only 30 minutes after the last read', (tester) async {
    await tester.runAsync(() => RegionService.ensureLoaded(force: true));
    await tester.runAsync(() => db.doc('regions/bfs').set({'id': 'bfs', 'name': 'Bafoussam', 'countryCode': 'CM', 'currencyId': 'xaf', 'publish': true}));

    clock = clock.add(const Duration(minutes: 20));
    RegionService.refreshIfStale();
    await settle(tester);
    expect(published(), isNot(contains('bfs')));

    clock = clock.add(const Duration(minutes: 11));
    RegionService.refreshIfStale();
    await settle(tester);
    expect(published(), contains('bfs'));
  });

  testWidgets('regions seeded by a test are never replaced by a read on a miss', (tester) async {
    await tester.runAsync(() => RegionService.ensureLoaded(force: true));
    RegionService.seedForTest(regions: [RegionModel(id: 'only', name: 'Only', publish: true)]);
    clock = clock.add(const Duration(hours: 1));
    expect(RegionService.regionById('yde'), isNull);
    await settle(tester);
    expect(published(), ['only']);
  });
}
