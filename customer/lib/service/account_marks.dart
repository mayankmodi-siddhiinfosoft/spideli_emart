import 'package:customer/models/vendor_model.dart';
import 'package:customer/utils/account_status.dart';

/// One `Future<AccountMark>` per person or store for the screens (Spideli
/// F33): every build of a list row gets the same Future back, so a
/// `FutureBuilder` keeps its answer instead of starting again. The reads
/// themselves are [AccountStatus]'s (server only, kept for the session).
///
/// An answer of [AccountMark.none] (offline, refused, an empty or demo id) is
/// not kept here: the next build asks [AccountStatus] again, which tries the
/// read again after its own delay. Never "deleted" for a failed read.
abstract final class AccountMarks {
  static final Map<String, Future<AccountMark>> _memo = {};

  /// A customer (KYC rule): a reviewer, the customer of a record.
  static Future<AccountMark> customer(String? uid) => _keep('c/${uid ?? ''}', () => AccountStatus.customer(uid));

  /// A driver, company or provider (`users.isDocumentVerify`).
  static Future<AccountMark> documents(String? uid) => _keep('d/${uid ?? ''}', () => AccountStatus.documents(uid));

  /// A worker (`providers_workers`).
  static Future<AccountMark> worker(String? id) => _keep('w/${id ?? ''}', () => AccountStatus.worker(id));

  /// A store known by its id, read live (`vendors/{id}`, then its owner).
  static Future<AccountMark> storeById(String? id) => _keep('s/${id ?? ''}', () => AccountStatus.storeById(id));

  /// The store of an order or a booking: by its `vendorID`, else the id of
  /// the checkout [snapshot] (never the snapshot's own flag, frozen then).
  static Future<AccountMark> storeOf({String? vendorId, VendorModel? snapshot}) {
    final String id = (vendorId ?? '').trim();
    return storeById(id.isNotEmpty ? id : snapshot?.id);
  }

  /// A store just read from `vendors` (a list, its page): [storeNow] when its
  /// own document settles it, otherwise its owner's profile.
  static Future<AccountMark> store(VendorModel? vendor) {
    if (vendor == null) return Future.value(AccountMark.none);
    final AccountMark? now = storeNow(vendor);
    if (now != null) return Future.value(now);
    return _keep('o/${vendor.author ?? ''}', () => AccountStatus.store({'author': vendor.author}));
  }

  /// The mark a loaded store settles without a read: `ownerDeleted` black,
  /// its own `isDocumentVerify` green or grey. Null: its owner decides.
  static AccountMark? storeNow(VendorModel? vendor) {
    if (vendor == null) return AccountMark.none;
    if (vendor.ownerDeleted) return AccountMark.deleted;
    final bool? flag = vendor.isDocumentVerify;
    if (flag != null) return flag ? AccountMark.verified : AccountMark.unverified;
    return null;
  }

  /// Forgets every Future: with [AccountStatus.reset] (sign-in, sign-out,
  /// tests).
  static void reset() => _memo.clear();

  static Future<AccountMark> _keep(String key, Future<AccountMark> Function() read) {
    final Future<AccountMark>? kept = _memo[key];
    if (kept != null) return kept;
    final Future<AccountMark> future = read();
    _memo[key] = future;
    future.then((mark) {
      if (mark == AccountMark.none && identical(_memo[key], future)) _memo.remove(key);
    }, onError: (Object _) {
      _memo.remove(key);
    });
    return future;
  }
}
