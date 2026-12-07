// Spideli F33 (APP-SPEC-F33-BADGES.md) on the Finance screens: the badge
// after a member's name (green verified, grey not verified, black deleted),
// the name a record keeps, the line above a tontine with deleted members,
// and the check made again before money is sent or someone is invited.

import 'package:customer/constant/constant.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/service/finance_account_marks.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/verified_self.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/account_status.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// The signed-in customer's own badge (the KYC rule, live): green when
/// verified, grey when not, none while no profile is loaded. Read inside an
/// `Obx`.
AccountMark financeSelfMark() {
  // Read inside an Obx: VerifiedSelf.mark is none until the profile is read.
  final AccountMark mark = VerifiedSelf.mark.value;
  return Constant.userModel == null ? AccountMark.none : mark;
}

/// The name to show for a person a record names: the name it keeps
/// ([saved]); none kept: "Deleted account" for a deleted account, else
/// [fallback].
String financeNameOf(String? saved, AccountMark mark, String fallback) {
  final String name = (saved ?? '').trim();
  if (name.isNotEmpty) return name;
  return mark.isDeleted ? 'Deleted account'.tr : fallback;
}

/// [builder] with the badge of the Finance member [uid] (the KYC rule):
/// [AccountMark.none] while loading, offline, for an empty or demo id, and
/// for the user themself (shown as "You"). One answer per person for the
/// session ([FinanceMarks]).
class FinanceMarkOf extends StatelessWidget {
  final String? uid;
  final Widget Function(BuildContext context, AccountMark mark) builder;

  const FinanceMarkOf({super.key, required this.uid, required this.builder});

  @override
  Widget build(BuildContext context) {
    final String id = (uid ?? '').trim();
    if (!AccountRules.lookable(id) || id == FinanceService.uid) return builder(context, AccountMark.none);
    return FutureBuilder<AccountMark>(
      future: FinanceMarks.of(id),
      initialData: FinanceMarks.known(id),
      builder: (context, snap) => builder(context, snap.data ?? AccountMark.none),
    );
  }
}

/// "1 member's account was deleted" / "3 members' accounts were deleted";
/// null for none.
String? financeDeletedMembersText(int count) {
  if (count <= 0) return null;
  return count == 1 ? "1 member's account was deleted".tr : "@n members' accounts were deleted".trParams({'n': '$count'});
}

/// The line at the top of a tontine with deleted members (F33 section 4.5):
/// the administrators then decide (the admin can suspend it). Nothing
/// without one.
class FinanceDeletedMembersNotice extends StatelessWidget {
  final int count;

  const FinanceDeletedMembersNotice({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    final String? text = financeDeletedMembersText(count);
    if (text == null) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('deleted-members-notice'),
      padding: const EdgeInsets.only(bottom: DsSpace.md),
      child: DsInlineAlert(tone: DsTone.warning, message: text),
    );
  }
}

/// Reads [uid] again before money is sent to them or they are invited (F33
/// section 4.6): true, after saying "This account was deleted", when the
/// account is gone; the caller stops. Offline or refused: false, the action
/// goes on (the server decides).
Future<bool> financeStopIfDeleted(String? uid) async {
  final String id = (uid ?? '').trim();
  if (!AccountRules.lookable(id)) return false;
  ShowToastDialog.showLoader("Please wait...".tr);
  bool deleted = false;
  try {
    deleted = await FinanceMarks.isDeletedNow(id);
  } finally {
    ShowToastDialog.closeLoader();
  }
  if (deleted) ShowToastDialog.showToast('This account was deleted'.tr);
  return deleted;
}

/// F33: money that stays owed to [uids] whatever happens (a tontine payout
/// to approve, a penalty): read again now; when one of them was deleted,
/// [message] warns first and true means the user went on anyway. Not
/// deleted, or not known (offline): true, without a warning.
Future<bool> financeGoOnIfDeleted(Iterable<String?> uids, {required String message, required String confirmLabel, bool loader = true}) async {
  final ids = uids.map((e) => (e ?? '').trim()).where(AccountRules.lookable).toSet();
  if (ids.isEmpty) return true;
  if (loader) ShowToastDialog.showLoader("Please wait...".tr);
  bool deleted = false;
  try {
    for (final String id in ids) {
      if (await FinanceMarks.isDeletedNow(id)) deleted = true;
    }
  } finally {
    if (loader) ShowToastDialog.closeLoader();
  }
  if (!deleted) return true;
  return finConfirm(title: 'This account was deleted'.tr, message: message, confirmLabel: confirmLabel);
}

/// For a FinRow: the badge after a person's name; null for none.
Widget? financeBadge(AccountMark mark) => mark == AccountMark.none ? null : AccountBadge(mark: mark, size: 14);
