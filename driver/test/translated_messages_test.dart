import 'dart:io';

import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:flutter_test/flutter_test.dart';

/// A toast, a loader or a snackbar shows the text it is given. The loader and
/// the snackbar do not translate it, and the toast translates only a text that
/// is a key as it stands (`message.tr`), never a sentence built with `$`. So a
/// text written in the call itself is translated there: `'Saved'.tr`, or
/// `'Order @id is ready'.trParams({'id': id})` for a sentence with values.
void main() {
  test('every toast, loader and snackbar text written in lib/ is translated', () {
    final List<String> found = <String>[];
    for (final File file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final String path = file.path.replaceAll(r'\', '/');
      if (!path.endsWith('.dart') || path.startsWith('lib/lang/')) continue;
      for (final UntranslatedText t in untranslatedMessages(file.readAsStringSync())) {
        found.add('$path:${t.line}: ${t.call}(${t.text}) - ${t.why}');
      }
    }
    expect(found, isEmpty, reason: 'Translate these where they are shown (.tr, .trParams or .trArgs):\n${found.join('\n')}');
  });

  test('a message a service throws or gives a screen is a key of the three languages', () {
    // A thrown text is shown as thrown, through `.tr` (TransactionGuard.show,
    // `e.tr`), and so are the parcel service's reasons and refusals
    // (ParcelNextActions, onLegacyPickup): each must be a key, or French and
    // Arabic show the English. A text with `$` or translated where it is
    // thrown is not read here.
    final RegExp thrown = RegExp(r'''\bthrow\s+(?:'([^'\\$]*)'|"([^"\\$]*)")\s*;''');
    final RegExp parcelMessage = RegExp(r'''(?:\breturn|=>|ParcelNextActions\(\[[^\]]*\],)\s*(?:'([^'\\$]* [^'\\$]*)'|"([^"\\$]* [^"\\$]*)")''');
    const Map<String, Map<String, String>> languages = {'en': enUS, 'fr': trFR, 'ar': lnAr};
    final List<String> missing = <String>[];
    int read = 0;
    void check(String path, String text) {
      read++;
      languages.forEach((code, map) {
        if (!map.containsKey(text)) missing.add('$path: "$text" is not in app_$code.dart');
      });
    }

    for (final File file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final String path = file.path.replaceAll(r'\', '/');
      if (!path.endsWith('.dart') || path.startsWith('lib/lang/')) continue;
      final String source = file.readAsStringSync();
      for (final RegExpMatch m in thrown.allMatches(source)) {
        check(path, m[1] ?? m[2]!);
      }
      if (path == 'lib/services/parcel_tracking_service.dart') {
        for (final RegExpMatch m in parcelMessage.allMatches(source)) {
          check(path, m[1] ?? m[2]!);
        }
      }
    }
    expect(read, greaterThan(20), reason: 'the messages were found');
    expect(missing, isEmpty, reason: missing.join('\n'));
  });

  test('the check reads the calls the way Dart does', () {
    List<String> texts(String source) => [for (final UntranslatedText t in untranslatedMessages(source)) t.text];

    // A plain text, in either quote, raw or triple-quoted, and pieces joined to a key.
    expect(texts(r'''ShowToastDialog.showToast("Saved"); ShowToastDialog.showToast('Done', position: p); ShowToastDialog.showLoader(r'Wait');'''), ['Saved', 'Done', 'Wait']);
    expect(texts("ShowToastDialog.showToast('''Two\nlines''')"), ['Two\nlines']);
    expect(texts(r'''ShowToastDialog.showToast("Saved".tr + " now")'''), [' now']);
    // Each branch of a choice is a text of its own; a translated group covers its branches.
    expect(texts(r'''ShowToastDialog.showToast(ok ? 'Saved' : 'Failed'.tr); ShowToastDialog.showToast(error ?? 'Failed')'''), ['Saved', 'Failed']);
    expect(texts(r'''ShowToastDialog.showToast((ok ? 'Saved' : 'Failed').tr)'''), isEmpty);
    // A sentence built with $ is never a key, even with .tr after it.
    expect(texts(r'''ShowToastDialog.showToast("Error: $e"); ShowToastDialog.showToast('Paid ${x.amount} now'.tr)'''), [r'Error: $e', r'Paid ${...} now']);
    // The snackbar's title and message both count.
    expect(texts(r'''Get.snackbar('Title', 'Message'.tr, duration: d); Get.snackbar('Title'.tr, "Body")'''), ['Title', 'Body']);
    // Translated texts, values, texts given to another function, and texts
    // with no word in them are fine.
    expect(
      texts(r'''
        ShowToastDialog.showToast("Saved".tr);
        ShowToastDialog.showToast('Order @id is ready'.trParams({'id': id}));
        ShowToastDialog.showToast('Hi %s'.trArgs([name]));
        ShowToastDialog.showToast(message);
        ShowToastDialog.showToast(e.toString());
        ShowToastDialog.showToast("$e");
        ShowToastDialog.showToast(reason(e, fallback: 'Failed'));
        ShowToastDialog.showToast('${'Reason'.tr}: $why');
        ShowToastDialog.showLoader("Please wait".tr);
        ShowToastDialog.closeLoader();
      '''),
      isEmpty,
    );
    // Comments and other strings are not calls.
    expect(texts(r'''// ShowToastDialog.showToast("Old")
        /* ShowToastDialog.showToast("Gone") */ final s = 'ShowToastDialog.showToast("Text")';'''), isEmpty);
    // The line of the text is given.
    expect(untranslatedMessages('\n\nShowToastDialog.showToast(\n  "Saved",\n)').single.line, 4);
  });
}

/// A text written in a toast, loader or snackbar call that the screen would
/// show untranslated.
class UntranslatedText {
  final String call;
  final String text;
  final int line;
  final String why;

  const UntranslatedText(this.call, this.text, this.line, this.why);
}

/// The calls that show their argument (the first one; a snackbar's first two).
const Map<String, int> _shown = {'ShowToastDialog.showToast': 1, 'ShowToastDialog.showLoader': 1, 'Get.snackbar': 2};

const Set<String> _translations = {'tr', 'trParams', 'trArgs', 'trPlural', 'trPluralParams'};

/// The texts of [source] given to a toast, a loader or a snackbar without a
/// translation, or translated after being built with `$`.
List<UntranslatedText> untranslatedMessages(String source) {
  final List<_Token> tokens = _Lexer(source).tokens();
  final List<UntranslatedText> found = <UntranslatedText>[];
  for (int k = 0; k + 3 < tokens.length; k++) {
    if (tokens[k].kind != _Kind.word || tokens[k + 1].text != '.' || tokens[k + 2].kind != _Kind.word || tokens[k + 3].text != '(') continue;
    final String call = '${tokens[k].text}.${tokens[k + 2].text}';
    final int? count = _shown[call];
    if (count == null) continue;
    final int open = k + 3;
    final int close = _closing(tokens, open);
    int positional = 0;
    for (final List<int> arg in _arguments(tokens, open, close)) {
      if (arg.isEmpty) continue;
      final bool named = arg.length > 1 && tokens[arg.first].kind == _Kind.word && tokens[arg[1]].text == ':';
      if (named) continue;
      if (positional++ >= count) break;
      found.addAll(_untranslatedIn(tokens, arg.first, arg.last, call));
    }
    k = close;
  }
  return found;
}

/// The texts of the argument tokens [from]..[to] the screen shows as they are:
/// those not given to another call, list or map, with no translation after
/// them or after the brackets around them.
List<UntranslatedText> _untranslatedIn(List<_Token> tokens, int from, int to, String call) {
  final List<UntranslatedText> found = <UntranslatedText>[];
  // Open brackets: the index of each, and whether its texts are shown (a
  // grouping parenthesis) or given to something else (a call, a list, a map).
  final List<(int, bool)> open = <(int, bool)>[];
  for (int i = from; i <= to; i++) {
    final _Token t = tokens[i];
    if (t.text == '(' || t.text == '[' || t.text == '{') {
      final _Token? before = i > from ? tokens[i - 1] : null;
      final bool grouping = t.text == '(' && (before == null || !(before.kind == _Kind.word || before.kind == _Kind.text || const {')', ']', '>', '!'}.contains(before.text)));
      open.add((i, grouping));
    } else if (t.text == ')' || t.text == ']' || t.text == '}') {
      if (open.isNotEmpty) open.removeLast();
    } else if (t.kind == _Kind.text && t.words && open.every((b) => b.$2)) {
      final bool translated = _translatedAfter(tokens, i) || open.any((b) => _translatedAfter(tokens, _closing(tokens, b.$1)));
      if (!translated) {
        found.add(UntranslatedText(call, t.text, t.line, 'not translated'));
      } else if (t.built && _translatedAfter(tokens, i)) {
        found.add(UntranslatedText(call, t.text, t.line, r'built with $, so no key matches it: use @names and .trParams'));
      }
    }
  }
  return found;
}

bool _translatedAfter(List<_Token> tokens, int i) =>
    i + 2 < tokens.length && tokens[i + 1].text == '.' && tokens[i + 2].kind == _Kind.word && _translations.contains(tokens[i + 2].text);

/// The index of the bracket closing the one at [open] (the last token when
/// the source ends first).
int _closing(List<_Token> tokens, int open) {
  int depth = 0;
  for (int i = open; i < tokens.length; i++) {
    final String s = tokens[i].text;
    if (tokens[i].kind != _Kind.punctuation) continue;
    if (s == '(' || s == '[' || s == '{') depth++;
    if (s == ')' || s == ']' || s == '}') {
      depth--;
      if (depth == 0) return i;
    }
  }
  return tokens.length - 1;
}

/// The token indexes of each argument between [open] and [close].
List<List<int>> _arguments(List<_Token> tokens, int open, int close) {
  final List<List<int>> args = <List<int>>[<int>[]];
  int depth = 0;
  for (int i = open + 1; i < close; i++) {
    final _Token t = tokens[i];
    if (t.kind == _Kind.punctuation) {
      if (t.text == '(' || t.text == '[' || t.text == '{') depth++;
      if (t.text == ')' || t.text == ']' || t.text == '}') depth--;
      if (t.text == ',' && depth == 0) {
        args.add(<int>[]);
        continue;
      }
    }
    args.last.add(i);
  }
  return args;
}

enum _Kind { word, text, punctuation }

class _Token {
  final _Kind kind;

  /// The word, the punctuation, or the string's text (each `${...}` shown so).
  final String text;
  final int line;

  /// A string with `$` in it.
  final bool built;

  /// A string with a letter outside its `$` parts.
  final bool words;

  const _Token(this.kind, this.text, this.line, {this.built = false, this.words = false});
}

/// Dart source as words, strings (adjacent literals are one, as in Dart) and
/// punctuation, without comments.
class _Lexer {
  _Lexer(this.s) {
    for (int at = 0; at < s.length; at++) {
      if (s.codeUnitAt(at) == 0x0A) _lineStarts.add(at + 1);
    }
  }

  final String s;
  final List<int> _lineStarts = <int>[0];
  int i = 0;

  int _line(int at) {
    int low = 0;
    int high = _lineStarts.length - 1;
    while (low < high) {
      final int mid = (low + high + 1) ~/ 2;
      if (_lineStarts[mid] <= at) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low + 1;
  }

  bool _at(String text) => s.startsWith(text, i);

  bool _quote(int at) => at < s.length && (s[at] == "'" || s[at] == '"');

  static bool _wordChar(int c) => (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c == 0x24;

  bool _stringStarts() {
    if (_quote(i)) return true;
    if ((s[i] == 'r' || s[i] == 'R') && _quote(i + 1)) return i == 0 || !_wordChar(s.codeUnitAt(i - 1));
    return false;
  }

  /// Skips spaces and comments; false at the end.
  bool _skip() {
    while (i < s.length) {
      if (s[i].trim().isEmpty) {
        i++;
      } else if (_at('//')) {
        final int end = s.indexOf('\n', i);
        i = end < 0 ? s.length : end;
      } else if (_at('/*')) {
        int depth = 0;
        while (i < s.length) {
          if (_at('/*')) {
            depth++;
            i += 2;
          } else if (_at('*/')) {
            depth--;
            i += 2;
            if (depth == 0) break;
          } else {
            i++;
          }
        }
      } else {
        return true;
      }
    }
    return false;
  }

  List<_Token> tokens() {
    final List<_Token> out = <_Token>[];
    while (_skip()) {
      final int start = i;
      if (_stringStarts()) {
        final StringBuffer shown = StringBuffer();
        final StringBuffer written = StringBuffer();
        bool built = false;
        while (true) {
          built = _string(shown, written) || built;
          final int after = i;
          if (_skip() && _stringStarts()) continue;
          i = after;
          break;
        }
        final bool words = RegExp('[A-Za-z]').hasMatch(written.toString());
        out.add(_Token(_Kind.text, shown.toString(), _line(start), built: built, words: words));
      } else if (_wordChar(s.codeUnitAt(i))) {
        while (i < s.length && _wordChar(s.codeUnitAt(i))) {
          i++;
        }
        out.add(_Token(_Kind.word, s.substring(start, i), _line(start)));
      } else {
        out.add(_Token(_Kind.punctuation, s[i++], _line(start)));
      }
    }
    return out;
  }

  /// One string literal at [i]: its text goes to [shown] (each `$` part as
  /// written) and, without its `$` parts, to [written]. Whether it has `$`.
  bool _string(StringBuffer shown, StringBuffer written) {
    final bool raw = s[i] == 'r' || s[i] == 'R';
    if (raw) i++;
    final String quote = s[i];
    final String close = _at(quote * 3) ? quote * 3 : quote;
    i += close.length;
    bool built = false;
    while (i < s.length) {
      if (_at(close)) {
        i += close.length;
        return built;
      }
      final String c = s[i];
      if (close.length == 1 && c == '\n') return built;
      if (!raw && c == r'\' && i + 1 < s.length) {
        final String e = switch (s[i + 1]) {
          'n' => '\n',
          't' => '\t',
          final String other => other,
        };
        shown.write(e);
        written.write(e);
        i += 2;
        continue;
      }
      if (!raw && c == r'$' && i + 1 < s.length) {
        built = true;
        i++;
        if (s[i] == '{') {
          shown.write(r'${...}');
          _interpolation();
        } else {
          final int start = i;
          while (i < s.length && _wordChar(s.codeUnitAt(i)) && s[i] != r'$') {
            i++;
          }
          shown.write('\$${s.substring(start, i)}');
        }
        continue;
      }
      shown.write(c);
      written.write(c);
      i++;
    }
    return built;
  }

  /// Skips `{...}` of an interpolation at [i], strings and comments in it.
  void _interpolation() {
    int depth = 0;
    while (i < s.length) {
      if (_at('//') || _at('/*')) {
        _skip();
        continue;
      }
      if (_stringStarts()) {
        _string(StringBuffer(), StringBuffer());
        continue;
      }
      final String c = s[i++];
      if (c == '{') depth++;
      if (c == '}' && --depth == 0) return;
    }
  }
}
