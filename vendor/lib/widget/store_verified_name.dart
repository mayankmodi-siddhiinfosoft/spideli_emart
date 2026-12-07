import 'package:flutter/material.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/account_status.dart';
import 'package:vendor/utils/verified_store.dart';

/// Builds with a store's mark ([VerifiedStore]): [AccountMark.none] until it
/// is known (no badge while loading or after a failed read), then green,
/// grey or black. The store's own fields or the signed-in owner decide at
/// once, with no read; otherwise one cached `users/{author}` read (an
/// employee looking at its store).
class StoreVerifiedBuilder extends StatefulWidget {
  const StoreVerifiedBuilder({super.key, required this.store, required this.builder});

  final VendorModel? store;
  final Widget Function(BuildContext context, AccountMark mark) builder;

  @override
  State<StoreVerifiedBuilder> createState() => _StoreVerifiedBuilderState();
}

class _StoreVerifiedBuilderState extends State<StoreVerifiedBuilder> {
  AccountMark _mark = AccountMark.none;

  /// The read this state waits for; a newer store replaces it, so a late
  /// answer for an older store is ignored.
  Future<AccountMark>? _pending;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant StoreVerifiedBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Always: the same store object may have been reloaded in place, or the
    // signed-in owner's own flag may have changed. A read already waited for
    // is not started again (the owner's read is shared and kept).
    _resolve();
  }

  void _resolve() {
    final AccountMark? known = VerifiedStore.knownNow(widget.store);
    if (known != null) {
      _pending = null;
      _mark = known;
      return;
    }
    final Future<AccountMark> read = VerifiedStore.owner(widget.store!.author);
    if (identical(read, _pending)) return;
    _mark = AccountMark.none;
    _pending = read;
    read.then((AccountMark value) {
      if (!mounted || !identical(_pending, read)) return;
      setState(() => _mark = value);
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _mark);
}

/// [child] (the store's name `Text`) followed by the store's badge
/// ([StoreVerifiedBuilder], [AccountName]); the name alone while loading.
/// Wrap it in the `Expanded` / `Flexible` the name had.
class StoreVerifiedName extends StatelessWidget {
  const StoreVerifiedName({super.key, required this.store, required this.child, this.size = 16, this.onDark = false});

  final VendorModel? store;
  final Widget child;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    return StoreVerifiedBuilder(
      store: store,
      builder: (context, mark) => AccountName(mark: mark, size: size, onDark: onDark, child: child),
    );
  }
}
