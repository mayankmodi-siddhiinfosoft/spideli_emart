import 'package:flutter/material.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/verified_store.dart';
import 'package:vendor/widget/verified_badge.dart';

/// Builds a store's name with the store rule ([VerifiedStore]) settled:
/// [builder] gets `verified` false until the answer is known (no badge while
/// loading or after a failed read), then the answer. The store's own flag or
/// the signed-in owner decides at once, with no read; otherwise one cached
/// `users/{author}` read (an employee looking at its store).
class StoreVerifiedBuilder extends StatefulWidget {
  const StoreVerifiedBuilder({super.key, required this.store, required this.builder});

  final VendorModel? store;
  final Widget Function(BuildContext context, bool verified) builder;

  @override
  State<StoreVerifiedBuilder> createState() => _StoreVerifiedBuilderState();
}

class _StoreVerifiedBuilderState extends State<StoreVerifiedBuilder> {
  bool _verified = false;

  /// The read this state waits for; a newer store replaces it, so a late
  /// answer for an older store is ignored.
  Future<bool>? _pending;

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
    // is not started again ([VerifiedStore.owner] hands back the same one,
    // a failed one too until its retry time).
    _resolve();
  }

  void _resolve() {
    final bool? known = VerifiedStore.known(widget.store) ?? VerifiedStore.ownerIfRead(widget.store!.author);
    if (known != null) {
      _pending = null;
      _verified = known;
      return;
    }
    final Future<bool> read = VerifiedStore.owner(widget.store!.author);
    if (identical(read, _pending)) return;
    _verified = false;
    _pending = read;
    read.then((bool value) {
      if (!mounted || !identical(_pending, read)) return;
      setState(() => _verified = value);
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _verified);
}

/// [child] (the store's name `Text`) followed by the green badge when the
/// store is verified ([StoreVerifiedBuilder], [VerifiedName]); the name
/// unchanged otherwise. Wrap it in the `Expanded` / `Flexible` the name had.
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
      builder: (context, verified) => VerifiedName(verified: verified, size: size, onDark: onDark, child: child),
    );
  }
}
