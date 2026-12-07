// Spideli F33 in the Worker app: which badge (green, grey, black) shows
// after a person's name, from the shared core (account_status.dart) and this
// app's own rules (VerifiedRules: a worker's flag AND the documents status
// shown on the same screen).

import 'package:get/get.dart';
import 'package:spideliworker/constant/show_toast_dialog.dart';
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/model/worker_verification_status.dart';
import 'package:spideliworker/utils/account_status.dart';
import 'package:spideliworker/utils/verified_rules.dart';

abstract final class AccountMarks {
  /// One Future per person for the lists (a live list rebuilds often). An
  /// answer of [AccountMark.none] (offline, refused) is not kept, so the next
  /// build asks again ([AccountStatus] retries after its own delay).
  static final Map<String, Future<AccountMark>> _memo = {};

  /// A customer (KYC rule), from a booking, a review or a chat.
  static Future<AccountMark> customer(String? uid) => _once('customer', uid, AccountStatus.customer);

  /// A provider, driver or store owner (`isDocumentVerify`).
  static Future<AccountMark> documents(String? uid) => _once('documents', uid, AccountStatus.documents);

  /// A worker (`providers_workers/{id}`), from a booking or a task.
  static Future<AccountMark> worker(String? id) => _once('worker', id, AccountStatus.worker);

  static Future<AccountMark> _once(String kind, String? id, Future<AccountMark> Function(String?) read) {
    final String key = '$kind/${(id ?? '').trim()}';
    final Future<AccountMark>? known = _memo[key];
    if (known != null) return known;
    final Future<AccountMark> future = read(id);
    _memo[key] = future;
    future.then((mark) {
      if (mark == AccountMark.none && identical(_memo[key], future)) _memo.remove(key);
    });
    return future;
  }

  /// A worker's mark where this app computes its documents status
  /// ([overall]): green only when the flag and the status both say verified
  /// (the badge never contradicts the status on the same screen), grey
  /// otherwise. Pass [known] false while loading: no badge.
  static AccountMark workerRule({required bool known, Object? flag, WorkerOverallStatus? overall}) =>
      known ? AccountMark.flag(VerifiedRules.worker(flag: flag, overall: overall)) : AccountMark.none;

  /// The signed-in worker's own name (Profile): once the live listeners
  /// answered ([loaded]), green when the live flag AND the computed status
  /// both say verified, grey otherwise. Before that, green from the last
  /// read flag ([userFlag]) only; nothing else while loading.
  static AccountMark own({required bool loaded, bool? liveFlag, required WorkerOverallStatus overall, bool? userFlag}) {
    if (loaded) return AccountMark.flag(VerifiedRules.worker(flag: liveFlag, overall: overall));
    return VerifiedRules.worker(flag: userFlag) ? AccountMark.verified : AccountMark.none;
  }

  /// The worker's provider ("My Provider"): green or grey from its record;
  /// none until read.
  static AccountMark provider(User? provider) =>
      provider == null || provider.id.trim().isEmpty ? AccountMark.none : AccountMark.flag(VerifiedRules.documents(provider.isDocumentVerify));

  /// Whether [user] (read by `getChatUser`) is a worker: workers carry their
  /// provider's id and are not customers.
  static bool isWorker(User user) => user.role != 'customer' && (user.providerId ?? '').trim().isNotEmpty;

  /// The other person of a chat. [found]: their record as the chat read it
  /// (`users`, else `providers_workers`); null or empty when none was found,
  /// then both are asked: deleted only when neither exists.
  static Future<AccountMark> chatPartner(String? id, {User? found}) async {
    final String key = (id ?? '').trim();
    if (key == 'admin' || !AccountRules.lookable(key)) return AccountMark.none;
    if (found != null && found.id.trim().isNotEmpty) {
      if (isWorker(found)) return worker(key);
      // The worker's own provider: its documents decide.
      return found.role == 'provider' ? documents(key) : customer(key);
    }
    final AccountMark asUser = await customer(key);
    if (asUser != AccountMark.deleted) return asUser;
    return worker(key);
  }

  /// The saved [name], or "Deleted account" when none was saved and the
  /// account is gone.
  static String nameOr(String? name, AccountMark mark) {
    final String saved = (name ?? '').trim();
    return saved.isEmpty && mark.isDeleted ? 'Deleted account'.tr : saved;
  }

  /// Before sending money or inviting: a fresh read. Deleted: the
  /// message "This account was deleted" and true (stop). Unknown: false (go
  /// on, the server decides).
  static Future<bool> refuseDeleted(String? id, {String collection = AccountStatus.users}) async {
    final bool? gone = await AccountStatus.isDeletedNow(id, collection: collection);
    final String key = (id ?? '').trim();
    _memo.removeWhere((k, _) => k.endsWith('/$key'));
    if (gone != true) return false;
    ShowToastDialog.showToast('This account was deleted'.tr);
    return true;
  }

  /// Forgets every answer, here and in [AccountStatus]: on sign-in,
  /// sign-out, a session ended because the profile is gone, and in tests, so
  /// one person's marks never carry to the next account.
  static void reset() {
    _memo.clear();
    AccountStatus.reset();
  }

  /// Resets whenever the signed-in account changes (sign-in, sign-out, a
  /// session ended), whichever screen did it. Started once in `main`.
  static void followSignIn(Stream<String?> uids) {
    String? last;
    bool first = true;
    uids.listen((uid) {
      if (first || uid != last) reset();
      first = false;
      last = uid;
    }, onError: (Object _) {});
  }
}
