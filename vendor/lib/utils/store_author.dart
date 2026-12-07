import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/user_model.dart';

/// Who a store save names as the store's owner (`vendors/{id}.author`,
/// `authorName`, `authorProfilePic`).
///
/// The store edit used to set them to the signed-in user on every save, so an
/// employee with the "Store Information's" permission repointed the store to
/// themselves: the owner's My Stores lost it (queried by author), and the
/// green "Verified" badge's owner fallback (client point 111) read the
/// employee's record. Unit tested in `test/verified_store_test.dart`.
abstract final class StoreAuthor {
  /// The save writes the signed-in user as the author: always for a store
  /// being created, and on an existing store only when the signed-in user is
  /// already its author (or it has none yet). Never an employee.
  static bool writesAuthor({required bool creating, required String? currentAuthor, required UserModel? signedIn}) {
    final String me = (signedIn?.id ?? '').trim();
    if (me.isEmpty || signedIn!.role == Constant.userRoleEmployee) return false;
    if (creating) return true;
    final String author = (currentAuthor ?? '').trim();
    return author.isEmpty || author == me;
  }

  /// The signed-in user owns the store whose author is [storeAuthor]: only
  /// they delete its employees and delivery men (spec F30; the website checks
  /// it again).
  static bool owns({required String? storeAuthor, required UserModel? signedIn}) {
    final String me = (signedIn?.id ?? '').trim();
    return me.isNotEmpty && signedIn!.role == Constant.userRoleVendor && (storeAuthor ?? '').trim() == me;
  }
}
