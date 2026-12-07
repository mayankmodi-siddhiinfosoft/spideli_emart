import 'dart:convert';
import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:vendor/constant/constant.dart';

/// The login to the store panel of an account that was just deleted (spec
/// F30, step 5). Without a token: the panel only cleans up the login of an
/// account whose profile is already gone, and refuses any other.
abstract final class PanelLogin {
  static const Duration limit = Duration(seconds: 20);

  @visibleForTesting
  static http.Client Function() client = http.Client.new;

  /// Never throws: the account is gone whatever the panel answers.
  static Future<void> remove(String uuid) async {
    final String url = Constant.storeUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    if (url.isEmpty || uuid.trim().isEmpty) return;
    final http.Client c = client();
    try {
      final http.Response r = await c
          .post(
            Uri.parse('$url/api/delete-user'),
            headers: const {'Accept': 'application/json', 'Content-Type': 'application/json'},
            body: jsonEncode({'uuid': uuid.trim()}),
          )
          .timeout(limit);
      log('panel login: ${r.statusCode}');
    } catch (e) {
      log('panel login: ${e.runtimeType}');
    } finally {
      c.close();
    }
  }
}
