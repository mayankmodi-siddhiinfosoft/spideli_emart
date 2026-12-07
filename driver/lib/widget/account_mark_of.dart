// Spideli F33 in the Driver app: the badge after a name that comes from a
// record (an order, a ride, a parcel, a rental, a chat, a review), looked up
// with AccountStatus (lib/utils/account_status.dart).
//
// Each widget keeps its own Future in its State: a rebuild of the list never
// starts a new read, and AccountStatus shares one read per person for the
// session.

import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/utils/account_status.dart';
import 'package:driver/utils/driver_verified_badge.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Which rule gives the person's green or grey (F33 section 3).
enum AccountKind {
  /// A customer: Finance KYC (`AccountStatus.customer`).
  customer,

  /// A driver, a company, a provider or a store owner: `isDocumentVerify`.
  documents,

  /// A store, by its `vendors` id (`AccountStatus.storeById`).
  store,
}

/// The read for [id] under [kind].
Future<AccountMark> accountMarkOf(AccountKind kind, String? id) => switch (kind) {
  AccountKind.customer => AccountStatus.customer(id),
  AccountKind.documents => AccountStatus.documents(id),
  AccountKind.store => AccountStatus.storeById(id),
};

/// The name saved in a record; none saved and the account is deleted:
/// "Deleted account".
String recordName(String? saved, AccountMark mark) {
  final String name = (saved ?? '').trim();
  return name.isEmpty && mark.isDeleted ? 'Deleted account'.tr : (saved ?? '');
}

/// Before money goes to [id] (F33 section 4.6): reads the profile again, now.
/// Deleted: says "This account was deleted" through [say] (a toast by
/// default) and answers true, so the caller stops. Unknown (offline,
/// refused): false, the action goes on and the server decides.
Future<bool> stopIfDeletedNow(String? id, {void Function(String message)? say}) async {
  if (await AccountStatus.isDeletedNow(id) != true) return false;
  (say ?? ShowToastDialog.showToast)('This account was deleted'.tr);
  return true;
}

/// Builds with the mark of [id] ([AccountMark.none] until it is known).
class AccountMarkOf extends StatefulWidget {
  const AccountMarkOf({super.key, required this.id, this.kind = AccountKind.customer, required this.builder});

  final String? id;
  final AccountKind kind;
  final Widget Function(BuildContext context, AccountMark mark) builder;

  @override
  State<AccountMarkOf> createState() => _AccountMarkOfState();
}

class _AccountMarkOfState extends State<AccountMarkOf> {
  late Future<AccountMark> _future = accountMarkOf(widget.kind, widget.id);

  @override
  void didUpdateWidget(covariant AccountMarkOf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.kind != widget.kind) _future = accountMarkOf(widget.kind, widget.id);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<AccountMark>(
    future: _future,
    builder: (context, snapshot) => widget.builder(context, snapshot.data ?? AccountMark.none),
  );
}

/// A name from a record followed by its badge: the saved [name] (or
/// "Deleted account" when none was saved and the account is gone). The text
/// keeps [maxLines] and its ellipsis; put this where the name's `Text` was
/// (inside the same `Expanded` / `Flexible`).
class RecordName extends StatelessWidget {
  const RecordName({
    super.key,
    required this.id,
    required this.name,
    this.kind = AccountKind.customer,
    this.style,
    this.maxLines = 1,
    this.size = 16,
    this.onDark = false,
    this.textAlign,
  });

  final String? id;
  final String? name;
  final AccountKind kind;
  final TextStyle? style;
  final int maxLines;
  final double size;
  final bool onDark;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => AccountMarkOf(
    id: id,
    kind: kind,
    builder: (context, mark) => AccountName(
      mark: mark,
      size: size,
      onDark: onDark,
      child: Text(recordName(name, mark), maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style, textAlign: textAlign),
    ),
  );
}

/// The badge of [id] alone (nothing until it is known).
class RecordBadge extends StatelessWidget {
  const RecordBadge({super.key, required this.id, this.kind = AccountKind.customer, this.size = 16, this.onDark = false});

  final String? id;
  final AccountKind kind;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => AccountMarkOf(
    id: id,
    kind: kind,
    builder: (context, mark) => AccountBadge(mark: mark, size: size, onDark: onDark),
  );
}

/// [child] (a chat, call or send money button) only while the account of
/// [id] is not known to be deleted (F33 section 4.4). Shown while loading or
/// offline: never hidden because of a lost connection.
class UnlessDeleted extends StatelessWidget {
  const UnlessDeleted({super.key, required this.id, this.kind = AccountKind.customer, required this.child, this.replacement = const SizedBox.shrink()});

  final String? id;
  final AccountKind kind;
  final Widget child;
  final Widget replacement;

  @override
  Widget build(BuildContext context) => AccountMarkOf(
    id: id,
    kind: kind,
    builder: (context, mark) => mark.isDeleted ? replacement : child,
  );
}

/// A driver of the company's own lists, read already: the documents rule of
/// the loaded profile (as the "Verified" chip next to it), black when the
/// server says the account is deleted.
class CompanyDriverName extends StatelessWidget {
  const CompanyDriverName({super.key, required this.driver, this.label, this.style, this.maxLines = 1, this.size = 16});

  final UserModel driver;

  /// The text shown, when it is more than the name ("Driver: Ana").
  final String? label;
  final TextStyle? style;
  final int maxLines;
  final double size;

  @override
  Widget build(BuildContext context) => AccountMarkOf(
    id: driver.id,
    kind: AccountKind.documents,
    builder: (context, server) => AccountName(
      mark: DriverVerifiedBadge.listed(driver, server),
      size: size,
      child: Text(label ?? driver.fullName(), maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style),
    ),
  );
}

/// The badge alone of a driver of the company's own lists ([CompanyDriverName]).
class CompanyDriverBadge extends StatelessWidget {
  const CompanyDriverBadge({super.key, required this.driver, this.size = 16});

  final UserModel driver;
  final double size;

  @override
  Widget build(BuildContext context) => AccountMarkOf(
    id: driver.id,
    kind: AccountKind.documents,
    builder: (context, server) => AccountBadge(mark: DriverVerifiedBadge.listed(driver, server), size: size),
  );
}
