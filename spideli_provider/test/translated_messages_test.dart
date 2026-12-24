import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A toast or a snackbar shows its message to the user, so the text given to
/// one is translated where it is shown: `'Saved'.tr`, or a whole sentence with
/// its values, `'Order @id is ready'.trParams({'id': id})`.
///
/// ShowToastDialog.showToast also translates what it is given, which is why a
/// plain English text passed to it went unnoticed: when the language files had
/// no such key (or the text was built with `$`, which is never a key), the toast
/// was English in French and in Arabic.
void main() {
  test('every toast and snackbar message in lib/ is translated', () {
    final List<String> found = [
      for (final File file in Directory('lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') && !file.path.replaceAll(r'\', '/').startsWith('lib/lang/'))
          for (final String problem in untranslatedMessagesIn(file.readAsStringSync())) '${file.path.replaceAll(r'\', '/')}:$problem',
    ];
    expect(found, isEmpty, reason: 'Add .tr (or .trParams for a sentence with values), and the key to lib/lang/app_*.dart:\n${found.join('\n')}');
  });

  group('the check reads the calls the way Dart does', () {
    List<String> check(String code) => untranslatedMessagesIn(code).map((p) => p.substring(p.indexOf(' ') + 1)).toList();

    test('a plain text without .tr is caught, in each call and each quote', () {
      expect(check('ShowToastDialog.showToast("Saved");'), ['"Saved" is not translated']);
      expect(check("Get.snackbar('Title', 'Message'.tr);"), ['"Title" is not translated']);
      expect(check("EasyLoading.showToast(r'Done');"), ['"Done" is not translated']);
      expect(check("ShowToastDialog.showToast('''Two\nlines''');"), ['"Two\nlines" is not translated']);
      expect(check("ShowToastDialog.showToast('First part '\n  'second part');"), ['"First part second part" is not translated']);
    });

    test('a translated text passes, directly or through its parentheses', () {
      expect(check("ShowToastDialog.showToast('Saved'.tr);"), isEmpty);
      expect(check("ShowToastDialog.showToast('Order @id is ready'.trParams({'id': id}));"), isEmpty);
      expect(check("ShowToastDialog.showToast('Hi {0}'.trArgs([name]));"), isEmpty);
      expect(check("ShowToastDialog.showToast((ok ? 'Saved' : 'Not saved').tr);"), isEmpty);
      expect(check("Get.snackbar('Title'.tr, 'Message'.tr, snackPosition: SnackPosition.BOTTOM);"), isEmpty);
    });

    test('each side of a choice counts', () {
      expect(check("ShowToastDialog.showToast(ok ? 'Updated' : 'Added');"), ['"Updated" is not translated', '"Added" is not translated']);
      expect(check("ShowToastDialog.showToast(ok ? 'Updated' : 'Added'.tr);"), ['"Updated" is not translated']);
      expect(check("ShowToastDialog.showToast(message ?? 'Failed');"), ['"Failed" is not translated']);
    });

    test(r'a text built with $ is never a key', () {
      expect(check(r'ShowToastDialog.showToast("Error while logging out: $e".tr);'), [r'"Error while logging out: $e" is built with $: use .trParams']);
      expect(check(r'ShowToastDialog.showToast("Error: ${e.toString()}");'), [r'"Error: ${e.toString()}" is not translated']);
      // Its words come from a translated part: nothing English is left.
      expect(check(r"ShowToastDialog.showToast('${'Error: '.tr}$e');"), isEmpty);
      expect(check(r"ShowToastDialog.showToast('${'Error: '}$e');"), ['"Error: " is not translated']);
      expect(check(r"ShowToastDialog.showToast('$a: ${b.c}');"), isEmpty);
    });

    test('a value, a call and what is not a message are left alone', () {
      expect(check('ShowToastDialog.showToast(message);'), isEmpty);
      expect(check("ShowToastDialog.showToast(refusal('gateway_unreachable', gateway));"), isEmpty);
      expect(check("ShowToastDialog.showToast(names['saved']!);"), isEmpty);
      expect(check("ShowToastDialog.showToast('Saved'.tr, position: EasyLoadingToastPosition.bottom);"), isEmpty);
      expect(check("Get.snackbar('Title'.tr, 'Message'.tr, messageText: Text('Raw'));"), isEmpty);
      expect(check("ShowToastDialog.showLoader('Please wait');"), isEmpty);
      expect(check("ShowToastDialog.showToast('', position: p);"), isEmpty);
    });

    test('comments and texts that only mention a call are not calls', () {
      expect(check('// ShowToastDialog.showToast("Saved");\n/* Get.snackbar("A", "B"); */'), isEmpty);
      expect(check("final String s = 'ShowToastDialog.showToast(\"Saved\")';"), isEmpty);
      expect(check('MyShowToastDialog.showToast("Saved");'), isEmpty);
    });

    test('the line is given', () {
      expect(untranslatedMessagesIn('void f() {\n\n  ShowToastDialog.showToast("Saved");\n}'), ['3: "Saved" is not translated']);
    });
  });
}

/// The calls that show their positional arguments to the user as they are.
final RegExp _messageCall = RegExp(r'(?<![A-Za-z0-9_$.])(?:ShowToastDialog\.showToast|Get\.snackbar|EasyLoading\.showToast)\s*\(');

/// A translation applied to what comes before it.
final RegExp _translation = RegExp(r'[!?]?\.(?:trPluralParams|trParams|trPlural|trArgs|tr)(?![A-Za-z0-9_$])');

/// The messages of [source] that are not translated where they are shown, as
/// `line: problem`.
List<String> untranslatedMessagesIn(String source) => _MessageScanner(source).scan();

/// A string literal (or adjacent literals, which Dart reads as one).
class _Literal {
  _Literal(this.start, this.text, this.words, {required this.built, required this.translated});

  final int start;

  /// Its source, as written.
  final String text;

  /// What it says outside its `${}` and `$name` parts.
  final String words;

  /// Built with `$`.
  final bool built;

  bool translated;
}

class _MessageScanner {
  _MessageScanner(this.s);

  final String s;
  final List<String> problems = [];

  int _line(int at) => '\n'.allMatches(s.substring(0, at)).length + 1;

  List<String> scan() {
    int i = 0;
    while (i < s.length) {
      final int? skipped = _skipCommentOrString(i);
      if (skipped != null) {
        i = skipped;
        continue;
      }
      final Match? call = _messageCall.matchAsPrefix(s, i);
      if (call != null && (i == 0 || !RegExp(r'[A-Za-z0-9_$.]').hasMatch(s[i - 1]))) {
        i = _arguments(call.end - 1);
        continue;
      }
      i++;
    }
    return problems;
  }

  bool _quote(int at) => at < s.length && (s[at] == "'" || s[at] == '"');

  bool _stringStarts(int at) {
    if (_quote(at)) return true;
    return (s[at] == 'r' || s[at] == 'R') && _quote(at + 1) && (at == 0 || !RegExp(r'[A-Za-z0-9_$]').hasMatch(s[at - 1]));
  }

  /// The end of a comment or a string starting at [at], else null.
  int? _skipCommentOrString(int at) {
    if (s.startsWith('//', at)) {
      final int end = s.indexOf('\n', at);
      return end < 0 ? s.length : end;
    }
    if (s.startsWith('/*', at)) {
      final int end = s.indexOf('*/', at + 2);
      return end < 0 ? s.length : end + 2;
    }
    if (_stringStarts(at)) return _string(at).$1;
    return null;
  }

  /// Whitespace and comments from [at].
  int _blank(int at) {
    while (at < s.length) {
      if (s[at].trim().isEmpty) {
        at++;
      } else if (s.startsWith('//', at) || s.startsWith('/*', at)) {
        at = _skipCommentOrString(at)!;
      } else {
        break;
      }
    }
    return at;
  }

  /// One string literal at [at]: where it ends, its words outside `$`, the
  /// code ranges of its `${}` parts, and whether it has any `$` part.
  (int, String, List<(int, int)>, bool) _string(int at) {
    final bool raw = s[at] == 'r' || s[at] == 'R';
    if (raw) at++;
    final String quote = s[at];
    final String close = s.startsWith(quote * 3, at) ? quote * 3 : quote;
    at += close.length;
    final StringBuffer words = StringBuffer();
    final List<(int, int)> parts = [];
    bool built = false;
    while (at < s.length) {
      if (s.startsWith(close, at)) return (at + close.length, words.toString(), parts, built);
      final String c = s[at];
      if (close.length == 1 && c == '\n') break;
      if (!raw && c == r'\' && at + 1 < s.length) {
        final String e = s[at + 1];
        words.write(switch (e) {
          'n' => '\n',
          't' => '\t',
          _ => e,
        });
        at += 2;
        continue;
      }
      if (!raw && c == r'$') {
        built = true;
        if (at + 1 < s.length && s[at + 1] == '{') {
          final int start = at + 2;
          at = _closing(start, '}');
          parts.add((start, at));
          at++;
        } else {
          at++;
          while (at < s.length && RegExp(r'[A-Za-z0-9_]').hasMatch(s[at])) {
            at++;
          }
        }
        words.write(' ');
        continue;
      }
      words.write(c);
      at++;
    }
    return (at, words.toString(), parts, built);
  }

  /// The index of the bracket [close] that ends the code starting at [at].
  int _closing(int at, String close) {
    while (at < s.length) {
      final int? skipped = _skipCommentOrString(at);
      if (skipped != null) {
        at = skipped;
        continue;
      }
      final String c = s[at];
      if (c == close) return at;
      if (c == '(') at = _closing(at + 1, ')');
      if (c == '[') at = _closing(at + 1, ']');
      if (c == '{') at = _closing(at + 1, '}');
      at++;
    }
    return s.length;
  }

  /// Checks the arguments of the call whose `(` is at [open]; returns the
  /// index after its `)`.
  int _arguments(int open) {
    final int end = _closing(open + 1, ')');
    int start = open + 1;
    int at = start;
    while (at <= end) {
      if (at == end || s[at] == ',') {
        final String argument = s.substring(start, at);
        // Named arguments (position:, messageText:...) are options or widgets.
        if (argument.trim().isNotEmpty && !RegExp(r'^\s*[A-Za-z_$][A-Za-z0-9_$]*\s*:(?!:)').hasMatch(argument)) _expression(start, at);
        start = at + 1;
        at++;
        continue;
      }
      final int? skipped = _skipCommentOrString(at);
      if (skipped != null) {
        at = skipped;
        continue;
      }
      final String c = s[at];
      if (c == '(') at = _closing(at + 1, ')');
      if (c == '[') at = _closing(at + 1, ']');
      if (c == '{') at = _closing(at + 1, '}');
      at++;
    }
    return end + 1;
  }

  /// The texts the expression from [start] to [end] shows: its string
  /// literals, alone or in parentheses, but not those given to another call
  /// or put in a list, a map or a closure.
  void _expression(int start, int end) {
    final List<List<_Literal>> groups = [[]];
    int at = start;
    while (at < end) {
      if (s.startsWith('//', at) || s.startsWith('/*', at)) {
        at = _skipCommentOrString(at)!;
        continue;
      }
      if (_stringStarts(at)) {
        final int literalStart = at;
        final StringBuffer words = StringBuffer();
        bool built = false;
        int after = at;
        // Adjacent literals are one string.
        while (true) {
          final (int stop, String text, List<(int, int)> parts, bool dollar) = _string(at);
          words.write(text);
          built = built || dollar;
          for (final (int from, int to) in parts) {
            _expression(from, to);
          }
          after = stop;
          final int next = _blank(stop);
          if (next < end && _stringStarts(next)) {
            at = next;
            continue;
          }
          break;
        }
        final bool translated = _translation.matchAsPrefix(s, _blank(after)) != null;
        groups.last.add(_Literal(literalStart, s.substring(literalStart, after), words.toString(), built: built, translated: translated));
        at = after;
        continue;
      }
      final String c = s[at];
      if (c == '(') {
        final String before = s.substring(start, at).trimRight();
        final bool call = before.isNotEmpty && RegExp(r'[A-Za-z0-9_$)\]>]$').hasMatch(before);
        if (call) {
          at = _closing(at + 1, ')') + 1;
        } else {
          groups.add([]);
          at++;
        }
        continue;
      }
      if (c == ')' && groups.length > 1) {
        final List<_Literal> group = groups.removeLast();
        if (_translation.matchAsPrefix(s, _blank(at + 1)) != null) {
          for (final _Literal literal in group) {
            literal.translated = true;
          }
        }
        groups.last.addAll(group);
        at++;
        continue;
      }
      if (c == '[') {
        at = _closing(at + 1, ']') + 1;
        continue;
      }
      if (c == '{') {
        at = _closing(at + 1, '}') + 1;
        continue;
      }
      at++;
    }
    for (final List<_Literal> group in groups) {
      for (final _Literal literal in group) {
        final bool words = RegExp(r'[A-Za-z]{2,}').hasMatch(literal.words);
        // A text built with $ is quoted as written.
        final String text = literal.built ? literal.text.replaceFirst(RegExp('^[rR]?(\'{1,3}|"{1,3})'), '').replaceFirst(RegExp('(\'{1,3}|"{1,3})\$'), '') : literal.words;
        if (literal.translated && literal.built) {
          problems.add('${_line(literal.start)}: "$text" is built with \$: use .trParams');
        } else if (!literal.translated && words) {
          problems.add('${_line(literal.start)}: "$text" is not translated');
        }
      }
    }
  }
}
