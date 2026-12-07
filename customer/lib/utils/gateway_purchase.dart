import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:uuid/uuid.dart';

/// A one-off purchase (a subscription) and the documents that record it.
class GatewayPurchase {
  /// The intended purchase (spec F27): a retry of it has the same one, the
  /// payment method it is retried with included.
  final String scope;

  /// What it is, as a translation key.
  final String label;

  /// What recording the purchase writes, worked out before the money moves.
  /// The first one CREATES its document; [idOf] gives the ids, the same on
  /// every attempt.
  final Future<List<GuardWrite>> Function(String paymentMethod, String Function(String name) idOf) writes;

  const GatewayPurchase({required this.scope, required this.writes, this.label = 'Subscription'});

  /// This purchase's id, the same on every attempt.
  String get id => AttemptIds.of(scope, const Uuid().v4);

  /// Saves a purchase a gateway was paid for: once, kept on the device until
  /// it is saved.
  Future<void> record(List<GuardWrite> writes, String paymentMethod) =>
      TransactionGuard.record(scope: scope, id: id, label: label, guard: writes.first.path, writes: writes);

  /// The writes as part of a wallet payment.
  static List<WalletOrderWrite> walletWrites(List<GuardWrite> writes) => [
        for (final w in writes) w.op == 'update' ? WalletOrderWrite.update(_ref(w), w.data) : WalletOrderWrite.setKnownFields(_ref(w), w.data),
      ];

  static DocumentReference<Map<String, dynamic>> _ref(GuardWrite w) => FireStoreUtils.fireStore.doc(w.path);
}
