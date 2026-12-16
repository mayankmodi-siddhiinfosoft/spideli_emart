import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/parcel_dispatch_service.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/region_service.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

/// Name sweep 24: the region an intercity / intercountry parcel ends in is
/// that of the receiver's delivery zone (`receiverZoneId`, an id), not the
/// region whose NAME equals the destination city: the admin may rename a
/// region, and the parcel then went to every region of the country.
void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    FireStoreUtils.fireStore = db;
    ParcelDispatchService.clearCache();
    // Three regions of Cameroon; the admin renamed "Douala" to "Littoral".
    for (final Map<String, dynamic> region in const [
      {'id': 'r_douala', 'name': 'Littoral', 'countryCode': 'CM'},
      {'id': 'r_yaounde', 'name': 'Yaoundé', 'countryCode': 'CM'},
      {'id': 'r_bafoussam', 'name': 'Bafoussam', 'countryCode': 'CM'},
    ]) {
      await db.collection('regions').doc(region['id'] as String).set(region);
    }
    // Zone ids are distinct per case: RegionService keeps a zone's region
    // for the session.
    await db.collection('zone').doc('z_akwa').set({'id': 'z_akwa', 'name': 'Akwa', 'regionIds': ['r_douala']});
    await db.collection('zone').doc('z_legacy').set({'id': 'z_legacy', 'name': 'Bonapriso', 'regionId': 'r_douala'});
    await db.collection('zone').doc('z_shared').set({'id': 'z_shared', 'name': 'Edea', 'regionIds': ['r_douala', 'r_yaounde']});
    await db.collection('zone').doc('z_orphan').set({'id': 'z_orphan', 'name': 'Kribi', 'regionIds': ['r_deleted']});
    await RegionService.ensureLoaded(force: true);
  });

  /// A parcel from Bafoussam to Douala, as the customer app books it.
  Map<String, dynamic> parcel({String? receiverZoneId, String city = 'Douala', String? pickupPointId}) => {
        'regionId': 'r_bafoussam',
        'scope': 'intercity',
        'destination': {'city': city, 'country': 'Cameroon', 'countryCode': 'CM'},
        'receiverZoneId': ?receiverZoneId,
        'destinationPickupPointId': ?pickupPointId,
      };

  UserModel driverIn(String regionId) => UserModel(id: 'driver_$regionId', regionId: regionId);

  group('a parcel to Douala, whose region the admin renamed', () {
    test("ends in the region of the receiver's zone", () async {
      expect(await ParcelDispatchService.destinationRegionIds(parcel(receiverZoneId: 'z_akwa')), {'r_douala'});
      // A zone that names its region the older way (`regionId`).
      expect(await ParcelDispatchService.destinationRegionIds(parcel(receiverZoneId: 'z_legacy')), {'r_douala'});
    });

    test("is offered to that region's drivers, not to every region of the country", () async {
      final Map<String, dynamic> data = parcel(receiverZoneId: 'z_akwa');
      expect(await ParcelDispatchService.isOutOfDriverRegion(data, driver: driverIn('r_douala')), isFalse);
      expect(await ParcelDispatchService.isOutOfDriverRegion(data, driver: driverIn('r_yaounde')), isTrue);
      expect(await ParcelDispatchService.isOutOfDriverRegion(data, driver: driverIn('r_bafoussam')), isFalse, reason: 'its origin region');
    });

    test('the parsed order passes its receiver zone too', () async {
      final ParcelOrderModel order = ParcelOrderModel(receiverZoneId: 'z_akwa')
        ..regionId = 'r_bafoussam'
        ..scope = 'intercity'
        ..destination = {'city': 'Douala', 'country': 'Cameroon', 'countryCode': 'CM'};
      expect(await ParcelDispatchService.isOrderOutOfDriverRegion(order, driver: driverIn('r_yaounde')), isTrue);
      expect(await ParcelDispatchService.isOrderOutOfDriverRegion(order, driver: driverIn('r_douala')), isFalse);
    });
  });

  group('no zone naming one known region: the city, then the country, as before', () {
    test('an order saved without a receiver zone', () async {
      expect(await ParcelDispatchService.destinationRegionIds(parcel(city: 'Yaoundé')), {'r_yaounde'});
      // The renamed region: every region of the country, as before.
      expect(await ParcelDispatchService.destinationRegionIds(parcel()), {'r_douala', 'r_yaounde', 'r_bafoussam'});
    });

    test('a zone shared by two regions, one gone, or one not there', () async {
      for (final String zone in const ['z_shared', 'z_orphan', 'z_missing']) {
        expect(await ParcelDispatchService.destinationRegionIds(parcel(receiverZoneId: zone, city: 'Yaoundé')), {'r_yaounde'}, reason: zone);
      }
    });
  });

  test('the destination pickup point still decides first', () async {
    await db.collection('pickup_points').doc('pp_mvan').set({'id': 'pp_mvan', 'regionId': 'r_yaounde'});
    expect(await ParcelDispatchService.destinationRegionIds(parcel(receiverZoneId: 'z_akwa', pickupPointId: 'pp_mvan')), {'r_yaounde'});
  });
}
