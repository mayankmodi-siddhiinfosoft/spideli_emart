import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/services/firebase_helper.dart';

/// The provider's management zone, `users/{uid}.regionId` (client point 114,
/// APP-SPEC-114 §8). Chosen at sign-up and changed on the profile; a change is
/// carried to every service (`providers_services.author == uid`) and worker
/// (`providers_workers.providerId == uid`) of the provider, as the provider
/// panel does. New and edited services and workers take the provider's zone
/// when they are written (`FireStoreUtils.currentProviderRegionId`).
abstract final class ProviderRegion {
  /// Writes per batch, well under Firestore's 500 (the provider's own
  /// document goes with the last one).
  static const int batchSize = 400;

  static FirebaseFirestore get _db => FireStoreUtils.firestore;

  /// Sets [regionId] on provider [uid], their services and their workers, in
  /// batches of at most [batchSize] writes. The provider's own document is
  /// written with the last batch, so a failure part-way leaves the old zone on
  /// the account and saving again finishes the job; a service or worker
  /// already in [regionId] is not written again. Only `regionId` is written.
  /// Throws when a read or a batch fails.
  static Future<void> change(String uid, String regionId) async {
    if (uid.isEmpty || regionId.isEmpty) return;
    final List<QuerySnapshot<Map<String, dynamic>>> found = await Future.wait([
      _db.collection(PROVIDERS_SERVICES).where('author', isEqualTo: uid).get(),
      _db.collection(WORKERS).where('providerId', isEqualTo: uid).get(),
    ]);
    final List<DocumentReference<Map<String, dynamic>>> stale = [
      for (final QuerySnapshot<Map<String, dynamic>> snapshot in found)
        for (final QueryDocumentSnapshot<Map<String, dynamic>> doc in snapshot.docs)
          if (doc.data()['regionId']?.toString() != regionId) doc.reference,
    ];
    final DocumentReference<Map<String, dynamic>> user = _db.collection(USERS).doc(uid);
    int start = 0;
    do {
      final int end = start + batchSize < stale.length ? start + batchSize : stale.length;
      final WriteBatch batch = _db.batch();
      for (final DocumentReference<Map<String, dynamic>> ref in stale.sublist(start, end)) {
        batch.update(ref, {'regionId': regionId});
      }
      // `update`: a deleted profile (spec F30) is not created again.
      if (end == stale.length) batch.update(user, {'regionId': regionId});
      await batch.commit();
      start = end;
    } while (start < stale.length);
  }
}
