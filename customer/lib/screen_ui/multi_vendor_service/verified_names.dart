/// The green "Verified" badge on the multi-vendor (food / shop) side, the
/// e-commerce home, chats and store subscriptions (client point 111,
/// APP-SPEC-111-VERIFIED-BADGE.md section 4.1). Who is verified:
/// [VerifiedRules]; the reads: [VerifiedLookup] (cached per id for the
/// session). The badge itself: `widget/verified_badge.dart`.
///
/// Unit tested in `test/verified_stores_test.dart`.
library;

import 'package:customer/constant/constant.dart';
import 'package:customer/models/order_pod.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/service/verified_lookup.dart';
import 'package:customer/service/verified_self.dart';
import 'package:customer/utils/verified_rules.dart';
import 'package:customer/widget/verified_badge.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Builds with whether [future] said true: false while it runs, when it says
/// false or fails (never a badge for the absence of data).
class VerifiedBuilder extends StatelessWidget {
  const VerifiedBuilder({super.key, required this.future, required this.builder});

  final Future<bool>? future;
  final Widget Function(BuildContext context, bool verified) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: future,
    builder: (context, snapshot) => builder(context, snapshot.data == true),
  );
}

/// Builds with whether [vendor] is verified ([VerifiedRules.store]): at once
/// when the store document holds its own `isDocumentVerify`, otherwise after
/// its owner is read ([VerifiedLookup.store]). A null store is not verified.
class StoreVerifiedBuilder extends StatelessWidget {
  const StoreVerifiedBuilder({super.key, required this.vendor, required this.builder});

  final VendorModel? vendor;
  final Widget Function(BuildContext context, bool verified) builder;

  @override
  Widget build(BuildContext context) {
    final VendorModel? store = vendor;
    if (store == null) return builder(context, false);
    if (VerifiedRules.storeDecides(store.isDocumentVerify)) return builder(context, store.isDocumentVerify == true);
    return VerifiedBuilder(future: VerifiedLookup.store(store), builder: builder);
  }
}

/// The store of an order or a booking, known by its `vendorID` (else the id
/// of the [snapshot] taken at checkout): read live ([VerifiedLookup.storeById]),
/// never the snapshot's own flag, which is frozen at checkout.
Future<bool> verifiedStoreOf({String? vendorId, VendorModel? snapshot}) {
  final String id = (vendorId ?? '').trim();
  return VerifiedLookup.storeById(id.isNotEmpty ? id : snapshot?.id);
}

/// The store's badge alone, with its gap before it, for a name drawn by a
/// shared widget (`SubUi.row(valueTrailing:)`); nothing when not verified.
class StoreVerifiedBadge extends StatelessWidget {
  const StoreVerifiedBadge({super.key, required this.vendor, this.size = 14});

  final VendorModel? vendor;
  final double size;

  @override
  Widget build(BuildContext context) => StoreVerifiedBuilder(
    vendor: vendor,
    builder: (context, verified) => verified
        ? Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: VerifiedBadge(size: size))
        : const SizedBox.shrink(),
  );
}

/// The proof-of-delivery "Delivery man" ([pod] `deliveredBy`) is verified:
/// he is the order's [driver] and that driver's `isDocumentVerify` says so
/// (the pod map itself holds no flag; the Customer app never writes it).
bool podDeliveryManVerified({OrderPod? pod, UserModel? driver}) {
  final String podId = (pod?.deliveredBy?.id ?? '').trim();
  return podId.isNotEmpty && driver != null && (driver.id ?? '').trim() == podId && VerifiedRules.documents(driver.isDocumentVerify);
}

/// A name that may wrap on several lines, or is centred: [name] in one
/// `Text.rich` with the badge as its last span when [verified], keeping the
/// name's [style], [overflow] and [textAlign]. With [maxLines] the ellipsis
/// would cut a trailing badge span off with the text, so a capped name is a
/// [VerifiedName] instead: the name keeps its lines and ellipsis in its own
/// box and the badge stays whole after it. Not verified: the same `Text` as
/// before.
class VerifiedRichName extends StatelessWidget {
  const VerifiedRichName({
    super.key,
    required this.name,
    required this.verified,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.size = 16,
    this.onDark = false,
  });

  final String name;
  final bool verified;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    if (!verified) return Text(name, textAlign: textAlign, maxLines: maxLines, overflow: overflow, style: style);
    if (maxLines != null) {
      return VerifiedName(
        verified: true,
        size: size,
        onDark: onDark,
        child: Text(name, textAlign: textAlign, maxLines: maxLines, overflow: overflow, style: style),
      );
    }
    return Text.rich(
      TextSpan(children: [TextSpan(text: name), VerifiedBadge.span(size: size, onDark: onDark)]),
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      style: style,
    );
  }
}

/// The signed-in customer's own name with its badge ([VerifiedSelf.customer],
/// kept live for the session): only this name rebuilds when it changes.
/// [rich]: one `Text.rich` ([VerifiedRichName], for a name that may wrap or
/// is centred); otherwise the name keeps its own line and the badge stays
/// visible after it ([VerifiedName]).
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
    final bool verified = VerifiedSelf.customer.value;
    if (rich) {
      return VerifiedRichName(
        name: name,
        verified: verified,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign,
        size: size,
        onDark: onDark,
      );
    }
    return VerifiedName(
      verified: verified,
      size: size,
      onDark: onDark,
      child: Text(name, textAlign: textAlign, maxLines: maxLines, overflow: overflow, style: style),
    );
  });
}

/// Who the other side of a chat is, from the chat's `chatType` (the other
/// side's role): it picks the verified rule of the chat header and inbox.
enum ChatPeer { driver, store, provider, worker, none }

/// The verified rule of a chat's other side, by [ChatPeer].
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

  /// Whether the other side is verified: a driver or provider by its
  /// `users/{receivedId}.isDocumentVerify`; a store by `vendors/{storeId}`
  /// (then its owner when the store holds no flag), or, without a [storeId],
  /// by its owner [receivedId]; a worker by `providers_workers/{receivedId}`.
  /// [receiver]: the driver's, provider's or worker's document the chat
  /// already read (`FireStoreUtils.getUserForChat`, `providers_workers` first,
  /// then `users`): its own flag decides, with no other read. Never verified
  /// for any other chat or an empty id.
  static Future<bool> lookup({String? chatType, String? receivedId, String? storeId, UserModel? receiver}) {
    final ChatPeer peer = peerOf(chatType);
    if (receiver != null && peer != ChatPeer.store && peer != ChatPeer.none) return Future.value(VerifiedRules.documents(receiver.isDocumentVerify));
    switch (peer) {
      case ChatPeer.driver:
      case ChatPeer.provider:
        return VerifiedLookup.documentsOf(receivedId);
      case ChatPeer.store:
        final String id = (storeId ?? '').trim();
        return id.isNotEmpty ? VerifiedLookup.storeById(id) : VerifiedLookup.storeOwner(receivedId);
      case ChatPeer.worker:
        return VerifiedLookup.worker(receivedId);
      case ChatPeer.none:
        return Future.value(false);
    }
  }
}
