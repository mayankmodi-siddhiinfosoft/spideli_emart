/// The badge after a name on the multi-vendor (food / shop) side, the
/// e-commerce home, chats and store subscriptions: green (client point 111),
/// grey (not verified) or black (the account was deleted, Spideli F33). The
/// reads: [AccountMarks] / [AccountStatus] (server, cached per id for the
/// session). The badge itself: [AccountBadge].
///
/// Unit tested in `test/verified_stores_test.dart`.
library;

import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/service/account_marks.dart';
import 'package:customer/service/verified_self.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/deleted_account.dart';
import 'package:customer/utils/verified_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

export 'package:customer/service/account_marks.dart';
export 'package:customer/utils/account_status.dart' show AccountMark, AccountBadge, AccountName, FutureAccountName, FutureAccountBadge;
export 'package:customer/widget/verified_badge.dart' show StoreAccountName;

/// Builds with the mark [future] answers: [AccountMark.none] while it runs
/// or when it fails (never a badge for the absence of data).
class MarkBuilder extends StatelessWidget {
  const MarkBuilder({super.key, required this.future, required this.builder});

  final Future<AccountMark>? future;
  final Widget Function(BuildContext context, AccountMark mark) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder<AccountMark>(
    future: future,
    builder: (context, snapshot) => builder(context, snapshot.data ?? AccountMark.none),
  );
}

/// Builds with [vendor]'s mark: at once when the store document settles it
/// ([AccountMarks.storeNow]: `ownerDeleted` black, its own flag green or
/// grey), otherwise once its owner is read. A null store: none.
class StoreMarkBuilder extends StatelessWidget {
  const StoreMarkBuilder({super.key, required this.vendor, required this.builder});

  final VendorModel? vendor;
  final Widget Function(BuildContext context, AccountMark mark) builder;

  @override
  Widget build(BuildContext context) {
    final AccountMark? now = AccountMarks.storeNow(vendor);
    if (now != null) return builder(context, now);
    return MarkBuilder(future: AccountMarks.store(vendor), builder: builder);
  }
}

/// The store of an order or a booking, known by its `vendorID` (else the id
/// of the [snapshot] taken at checkout): read live ([AccountMarks.storeOf]),
/// never the snapshot's own flag, which is frozen at checkout. A store whose
/// document or owner is gone: deleted.
Future<AccountMark> storeMarkOf({String? vendorId, VendorModel? snapshot}) => AccountMarks.storeOf(vendorId: vendorId, snapshot: snapshot);

/// [mark]'s badge alone, with its gap before it, for a name drawn by a shared
/// widget (`SubUi.row(valueTrailing:)`); nothing (no gap) for none.
class GapBadge extends StatelessWidget {
  const GapBadge({super.key, required this.mark, this.size = 14, this.onDark = false});

  final AccountMark mark;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => mark == AccountMark.none
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsetsDirectional.only(start: 4),
          child: AccountBadge(mark: mark, size: size, onDark: onDark),
        );
}

/// The store's badge alone, with its gap ([GapBadge]).
class StoreVerifiedBadge extends StatelessWidget {
  const StoreVerifiedBadge({super.key, required this.vendor, this.size = 14});

  final VendorModel? vendor;
  final double size;

  @override
  Widget build(BuildContext context) => StoreMarkBuilder(
    vendor: vendor,
    builder: (context, mark) => GapBadge(mark: mark, size: size),
  );
}

/// A name that may wrap on several lines, or is centred: [name] in one
/// `Text.rich` with the badge as its last span ([mark] not none), keeping the
/// name's [style], [overflow] and [textAlign]. With [maxLines] the ellipsis
/// would cut a trailing badge span off with the text, so a capped name is an
/// [AccountName] instead: the name keeps its lines and ellipsis in its own box
/// and the badge stays whole after it. No mark: the same `Text` as before.
class MarkedRichName extends StatelessWidget {
  const MarkedRichName({
    super.key,
    required this.name,
    required this.mark,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.size = 16,
    this.onDark = false,
  });

  final String name;
  final AccountMark mark;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    if (mark == AccountMark.none) return Text(name, textAlign: textAlign, maxLines: maxLines, overflow: overflow, style: style);
    if (maxLines != null) {
      return AccountName(
        mark: mark,
        size: size,
        onDark: onDark,
        child: Text(name, textAlign: textAlign, maxLines: maxLines, overflow: overflow, style: style),
      );
    }
    return Text.rich(
      TextSpan(children: [TextSpan(text: name), AccountBadge.span(mark, size: size, onDark: onDark)]),
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      style: style,
    );
  }
}

/// A reviewer's name (a customer, F33): the name the review kept, then the
/// customer's badge read from the server: green, grey, or black once the
/// account was deleted. No name kept and the account deleted: "Deleted
/// account". One line, the badge whole after it.
class ReviewerName extends StatelessWidget {
  const ReviewerName({super.key, required this.customerId, required this.savedName, this.style, this.size = 16});

  final String? customerId;
  final String? savedName;
  final TextStyle? style;
  final double size;

  @override
  Widget build(BuildContext context) => MarkBuilder(
    future: AccountMarks.customer(customerId),
    builder: (context, mark) {
      final String kept = (savedName ?? '').trim();
      final String name = kept.isEmpty || kept == 'null' ? (mark.isDeleted ? DeletedAccount.label : '') : kept;
      return AccountName(
        mark: mark,
        size: size,
        child: Text(name, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
    },
  );
}

/// The signed-in customer's own name with its badge ([VerifiedSelf.mark]:
/// green or grey, nothing until the profile is loaded; kept live for the
/// session): only this name rebuilds when it changes. [rich]: one
/// `Text.rich` ([MarkedRichName], for a name that may wrap or is centred);
/// otherwise the name keeps its own line and the badge stays visible after it
/// ([AccountName]).
class SelfVerifiedName extends StatelessWidget {
  const SelfVerifiedName({
    super.key,
    required this.name,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.size = 16,
    this.onDark = false,
    this.rich = true,
  });

  final String name;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final double size;
  final bool onDark;
  final bool rich;

  @override
  Widget build(BuildContext context) => Obx(() {
    final AccountMark mark = VerifiedSelf.mark.value;
    if (rich) {
      return MarkedRichName(
        name: name,
        mark: mark,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign,
        size: size,
        onDark: onDark,
      );
    }
    return AccountName(
      mark: mark,
      size: size,
      onDark: onDark,
      child: Text(name, textAlign: textAlign, maxLines: maxLines, overflow: overflow, style: style),
    );
  });
}

/// Who the other side of a chat is, from the chat's `chatType` (the other
/// side's role): it picks the verified rule of the chat header and inbox.
enum ChatPeer { driver, store, provider, worker, none }

/// The badge of a chat's other side, by [ChatPeer].
abstract final class ChatVerified {
  /// [chatType] (`Constant.userRoleDriver`, `userRoleVendor`, ...; compared
  /// trimmed, lower-case; "store" and "restaurant" are a store too, as in
  /// `StoreChatPushPlan`). Anything else, a customer included, is [ChatPeer.none].
  static ChatPeer peerOf(String? chatType) {
    final String type = (chatType ?? '').trim().toLowerCase();
    if (type == Constant.userRoleDriver) return ChatPeer.driver;
    if (type == Constant.userRoleVendor || type == 'store' || type == 'restaurant') return ChatPeer.store;
    if (type == Constant.userRoleProvider) return ChatPeer.provider;
    if (type == Constant.userRoleWorker) return ChatPeer.worker;
    return ChatPeer.none;
  }

  /// The other side's mark (F33): a driver or provider by its
  /// `users/{receivedId}`; a store by `vendors/{storeId}` (then its owner
  /// when the store holds no flag), or, without a [storeId], by its owner
  /// [receivedId]; a worker by `providers_workers/{receivedId}`. A profile
  /// that is gone: deleted. [receiver]: the driver's, provider's or worker's
  /// document the chat already read (`FireStoreUtils.getUserForChat`): it
  /// exists, so its own flags decide (`isDeleted` black), with no other read. None for any other
  /// chat, an empty id, or a read that failed.
  static Future<AccountMark> mark({String? chatType, String? receivedId, String? storeId, UserModel? receiver}) {
    final ChatPeer peer = peerOf(chatType);
    if (receiver != null && peer != ChatPeer.store && peer != ChatPeer.none) {
      // A profile the admin marked deleted is a deleted account.
      if (receiver.isDeleted) return Future.value(AccountMark.deleted);
      return Future.value(VerifiedRules.documents(receiver.isDocumentVerify) ? AccountMark.verified : AccountMark.unverified);
    }
    switch (peer) {
      case ChatPeer.driver:
      case ChatPeer.provider:
        return AccountMarks.documents(receivedId);
      case ChatPeer.store:
        final String id = (storeId ?? '').trim();
        return id.isNotEmpty ? AccountMarks.storeById(id) : AccountMarks.documents(receivedId);
      case ChatPeer.worker:
        return AccountMarks.worker(receivedId);
      case ChatPeer.none:
        return Future.value(AccountMark.none);
    }
  }
}
