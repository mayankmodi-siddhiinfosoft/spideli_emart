import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:get/get.dart';

import 'localized_name.dart';

/// F62 (14 Dec 2026): the names of the `services` documents ("Cab Service",
/// "Ecommerce Service", ...), found by their `flag`, which is a section's
/// `serviceTypeFlag`. A section's `serviceType` only holds the English name
/// of its service; the French one is in `services/{id}.names`.
///
/// Read once per run; until then (or when the read fails) the English
/// fallback shows. Read [loaded] inside an Obx to redraw when they arrive.
/// The same file is in the driver, store and provider apps.
abstract final class ServiceNames {
  static final Map<String, _Service> _byFlag = {};
  static Future<void>? _loading;

  /// Bumped each time names arrive.
  static final RxInt loaded = 0.obs;

  /// Reads `services` from [db] once: again after a failed read, or after
  /// one the device's cache answered. Never throws.
  static Future<void> load(FirebaseFirestore db) => _loading ??= _read(db).then((bool done) {
        if (!done) _loading = null;
      });

  /// True when the server answered. Offline, Firestore answers from the
  /// device's cache without an error (with nothing at all the first time),
  /// so the next [load] reads again.
  static Future<bool> _read(FirebaseFirestore db) async {
    try {
      final QuerySnapshot<Map<String, dynamic>> snap = await db.collection('services').get();
      put([for (final QueryDocumentSnapshot<Map<String, dynamic>> d in snap.docs) d.data()]);
      return !snap.metadata.isFromCache;
    } catch (_) {
      return false;
    }
  }

  /// Keeps the services documents [docs] (their data) by flag.
  static void put(Iterable<Map<String, dynamic>> docs) {
    for (final Map<String, dynamic> m in docs) {
      final String flag = (m['flag'] ?? '').toString().trim();
      if (flag.isEmpty) continue;
      _byFlag[flag] = _Service((m['name'] ?? '').toString(), LocalizedName.parse(m['names']));
    }
    loaded.value++;
  }

  /// The service [flag]'s name to show, in the app's language: its French or
  /// English name; [fallback] (the section's English `serviceType`, or a
  /// label typed in the app) while it is unknown.
  static String of(String? flag, {String fallback = ''}) {
    final _Service? service = _byFlag[(flag ?? '').trim()];
    final String shown = service == null ? '' : LocalizedName.of(service.names, service.name);
    return shown.isNotEmpty ? shown : LocalizedName.decode(fallback.trim());
  }

  @visibleForTesting
  static void reset() {
    _byFlag.clear();
    _loading = null;
    loaded.value = 0;
  }
}

class _Service {
  final String name;
  final Map<String, String>? names;

  const _Service(this.name, this.names);
}
