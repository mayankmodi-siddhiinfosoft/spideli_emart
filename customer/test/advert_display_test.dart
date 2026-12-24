// Client point #113 (.qa/specs/APP-SPEC-113-ADVERT-PAYMENT.md 3.5, Q1):
// customers see adverts as the website shows them: approved, paid, not
// paused, within their dates, by priority "1", "2", "3", then N/A or none.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/models/advertisement_model.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/advert_display_rules.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final DateTime now = DateTime(2026, 12, 23, 12);

  Map<String, dynamic> ad(String id, {String status = 'approved', bool? paid = true, bool? paused, String? priority = 'N/A', DateTime? start, DateTime? end}) => {
        'id': id,
        'vendorId': 's1',
        'status': status,
        'paymentStatus': paid,
        'isPaused': paused,
        'priority': priority,
        'startDate': Timestamp.fromDate(start ?? DateTime(2026, 12, 20)),
        'endDate': Timestamp.fromDate(end ?? DateTime(2026, 12, 30, 23, 59, 59)),
      }..removeWhere((k, v) => v == null);

  AdvertisementModel m(Map<String, dynamic> d) => AdvertisementModel.fromJson(d);

  test('only approved, paid, not paused, within the dates', () {
    expect(AdvertDisplay.shows(m(ad('a')), now), isTrue);
    expect(AdvertDisplay.shows(m(ad('a', paused: false)), now), isTrue);
    expect(AdvertDisplay.shows(m(ad('a', paid: false)), now), isFalse);
    expect(AdvertDisplay.shows(m(ad('a', paid: null)), now), isFalse);
    expect(AdvertDisplay.shows(m(ad('a', status: 'pending')), now), isFalse);
    expect(AdvertDisplay.shows(m(ad('a', status: 'updated')), now), isFalse);
    expect(AdvertDisplay.shows(m(ad('a', paused: true)), now), isFalse);
    expect(AdvertDisplay.shows(m(ad('a', start: DateTime(2026, 12, 24))), now), isFalse);
    expect(AdvertDisplay.shows(m(ad('a', end: DateTime(2026, 12, 23, 11))), now), isFalse);
  });

  test('by priority 1, 2, 3, then N/A or none, in their order otherwise', () {
    final List<AdvertisementModel> list = AdvertDisplay.shown([
      m(ad('na1')),
      m(ad('p3', priority: '3')),
      m(ad('none', priority: null)),
      m(ad('p1', priority: '1')),
      m(ad('na2', priority: 'N/A')),
      m(ad('p2', priority: '2')),
      m(ad('p1b', priority: '1')),
      m(ad('unpaid', priority: '1', paid: false)),
    ], now);
    expect(list.map((a) => a.id), ['p1', 'p1b', 'p2', 'p3', 'na1', 'none', 'na2']);
    expect(AdvertDisplay.rank(' 2 '), 2);
    expect(AdvertDisplay.rank('9'), 4);
  });

  test('getAllAdvertisement: an advert without a priority shows too', () async {
    final FakeFirebaseFirestore db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    final DateTime start = DateTime.now().subtract(const Duration(days: 1));
    final DateTime end = DateTime.now().add(const Duration(days: 5));
    await db.doc('advertisements/none').set(ad('none', priority: null, start: start, end: end));
    await db.doc('advertisements/p2').set(ad('p2', priority: '2', start: start, end: end));
    await db.doc('advertisements/pending').set(ad('pending', status: 'pending', start: start, end: end));
    await db.doc('advertisements/unpaid').set(ad('unpaid', paid: false, start: start, end: end));
    await db.doc('advertisements/paused').set(ad('paused', paused: true, start: start, end: end));
    await db.doc('advertisements/ended').set(ad('ended', start: DateTime(2026, 1, 1), end: DateTime(2026, 1, 2)));
    final List<AdvertisementModel> list = await FireStoreUtils.getAllAdvertisement();
    expect(list.map((a) => a.id), ['p2', 'none']);
  });
}
