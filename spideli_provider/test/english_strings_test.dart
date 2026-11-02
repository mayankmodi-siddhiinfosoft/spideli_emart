import 'dart:convert';
import 'dart:io';

import 'package:spideliprovider/lang/app_en.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every word the app shows through `.tr` is in its English file, so no
/// screen shows a bare key and every language can be made from English.
/// Only plain string literals count: a string built with `$` (or read from
/// data) is not a key of the file.
void main() {
  test('every .tr string in lib/ is in the English language file', () {
    final Set<String> missing = <String>{};
    for (final File file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final String path = file.path.replaceAll(r'\', '/');
      if (!path.endsWith('.dart') || path.startsWith('lib/lang/')) continue;
      missing.addAll(trKeysIn(file.readAsStringSync()).where((key) => !enUS.containsKey(key)));
    }
    if (missing.isNotEmpty) {
      // The keys exactly, for whoever adds them to lib/lang/app_en.dart.
      File('build/missing_english_strings.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(missing.toList()..sort()));
    }
    expect(missing, isEmpty, reason: 'Missing from lib/lang/app_en.dart:\n${missing.join('\n')}');
  });

  test('the strings are read the way Dart reads them', () {
    expect(trKeysIn(r'''Text('Done'.tr), "It's on".tr, 'Say \"hi\"'.tr, 'Expires in @time'.trParams({})'''), ['Done', "It's on", 'Say "hi"', 'Expires in @time']);
    // Built with $: not a key - but a key inside its ${} is one.
    expect(trKeysIn(r'''Text('Hello $name'.tr), Text('${'Reason'.tr}: $why')'''), ['Reason']);
    expect(trKeysIn(r'''"Fee (${a == "P" ? "%" : sym})".tr, '${x ?? ''} ${y ?? ''}'.tr'''), isEmpty);
    // Adjacent literals are one string; raw and triple-quoted ones are read too.
    expect(trKeysIn("Text('First part '\n    'second part'.tr), r'C:\\raw'.tr, '''Two\nlines'''.tr"), ['First part second part', r'C:\raw', 'Two\nlines']);
    expect(trKeysIn("// Text('Old'.tr)\n/* 'Gone'.tr */ Text(''.tr)"), isEmpty);
  });
}

/// The string literals of [source] that are translated (`.tr`, `.trParams`,
/// ...), read the way Dart reads them: escapes, interpolation (with strings
/// nested in it), raw and triple-quoted strings, adjacent literals, comments.
List<String> trKeysIn(String source) => (_TrScanner(source)..code()).keys;

final RegExp _trCall = RegExp(r'\.(?:trPluralParams|trParams|trPlural|trArgs|tr)(?![A-Za-z0-9_])');

class _TrScanner {
  _TrScanner(this.s);

  final String s;
  final List<String> keys = <String>[];
  int i = 0;

  bool _at(String text) => s.startsWith(text, i);

  bool _quote(int at) => at < s.length && (s[at] == "'" || s[at] == '"');

  /// A string literal starts at [i]: a quote, or `r` and a quote that is not
  /// the end of an identifier.
  bool _stringStarts() {
    if (_quote(i)) return true;
    if ((s[i] == 'r' || s[i] == 'R') && _quote(i + 1)) return i == 0 || !RegExp(r'[A-Za-z0-9_$]').hasMatch(s[i - 1]);
    return false;
  }

  void _skipComment() {
    if (_at('//')) {
      final int end = s.indexOf('\n', i);
      i = end < 0 ? s.length : end;
    } else {
      final int end = s.indexOf('*/', i + 2);
      i = end < 0 ? s.length : end + 2;
    }
  }

  /// Code to the end, or to the `}` closing an interpolation.
  void code({bool interpolation = false}) {
    int depth = 0;
    while (i < s.length) {
      if (_at('//') || _at('/*')) {
        _skipComment();
      } else if (_stringStarts()) {
        _strings();
      } else {
        final String c = s[i++];
        if (c == '{') depth++;
        if (c == '}') {
          if (interpolation && depth == 0) return;
          depth--;
        }
      }
    }
  }

  /// Adjacent string literals at [i] (one string to Dart), and the key they
  /// make when a translation call follows them.
  void _strings() {
    final StringBuffer text = StringBuffer();
    bool plain = true;
    while (true) {
      final (String content, bool literal) = _string();
      text.write(content);
      plain = plain && literal;
      final int after = i;
      while (i < s.length) {
        if (s[i].trim().isEmpty) {
          i++;
        } else if (_at('//') || _at('/*')) {
          _skipComment();
        } else {
          break;
        }
      }
      if (i < s.length && _stringStarts()) continue;
      if (plain && text.isNotEmpty && _trCall.matchAsPrefix(s, i) != null) keys.add(text.toString());
      i = after;
      return;
    }
  }

  /// One string literal at [i]: its text, and whether it is plain (no
  /// interpolation, and closed).
  (String, bool) _string() {
    final bool raw = s[i] == 'r' || s[i] == 'R';
    if (raw) i++;
    final String quote = s[i];
    final String close = _at(quote * 3) ? quote * 3 : quote;
    i += close.length;
    final StringBuffer out = StringBuffer();
    bool plain = true;
    while (i < s.length) {
      if (_at(close)) {
        i += close.length;
        return (out.toString(), plain);
      }
      final String c = s[i];
      if (close.length == 1 && c == '\n') return (out.toString(), false);
      if (!raw && c == r'\' && i + 1 < s.length) {
        final Match? hex = RegExp(r'u\{([0-9A-Fa-f]+)\}|u([0-9A-Fa-f]{4})|x([0-9A-Fa-f]{2})').matchAsPrefix(s, i + 1);
        if (hex != null) {
          out.writeCharCode(int.parse(hex.group(1) ?? hex.group(2) ?? hex.group(3)!, radix: 16));
          i = hex.end;
          continue;
        }
        final String e = s[i + 1];
        out.write(switch (e) {
          'n' => '\n',
          't' => '\t',
          'r' => '\r',
          'b' => '\b',
          'f' => '\f',
          'v' => '\v',
          _ => e,
        });
        i += 2;
        continue;
      }
      if (!raw && c == r'$') {
        plain = false;
        i++;
        if (i < s.length && s[i] == '{') {
          i++;
          code(interpolation: true);
        }
        continue;
      }
      out.write(c);
      i++;
    }
    return (out.toString(), false);
  }
}
