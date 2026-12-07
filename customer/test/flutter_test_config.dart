import 'dart:async';

import 'package:customer/utils/transaction_guard.dart';

/// Every test starts online, without a request to the real server.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  NetworkMonitor.probe = () async => true;
  await testMain();
}
