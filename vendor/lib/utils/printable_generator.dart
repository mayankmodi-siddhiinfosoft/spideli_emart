import 'dart:convert' show latin1;
import 'dart:typed_data' show Uint8List;

import 'package:esc_pos_utils/esc_pos_utils.dart';

import 'pdf_latin1.dart';

/// The Bluetooth ticket's generator: esc_pos_utils 1.1.0's, with two fixes.
///
/// Characters: the printer writes Latin-1 only, and esc_pos_utils encodes
/// every text with `latin1.encode`, which throws on anything else: a ticket
/// with a "₹" or "€" price, or an Arabic or emoji name, was never printed
/// (17 Dec 2026). Here such a character is written as "?" ([printable]).
///
/// Rows: esc_pos_utils cuts a column's text at the column's width and makes
/// the rest a next row, whose bytes it then drops, so what did not fit was
/// never printed (an address, a long product name, the order id). Here each
/// column's text is cut into lines that fit it, and the row is printed line
/// by line ([row]).
class PrintableGenerator extends Generator {
  PrintableGenerator(this.paperSize, CapabilityProfile profile, {super.spaceBetweenRows}) : super(paperSize, profile);

  /// The paper the ticket is printed on (esc_pos_utils keeps its own private).
  final PaperSize paperSize;

  /// Characters in a line of the global font ([setGlobalFont]), as
  /// esc_pos_utils counts them; null while none is set.
  int? _globalCharsPerLine;

  /// [text] as the printer can write it: French ’ œ … their nearest way
  /// ([pdfLatin1]), "•" as "." (esc_pos_utils itself did so), the characters
  /// that are not seen (zero-width spaces and joiners, direction marks, emoji
  /// variation selectors...) left out, and any other character outside
  /// Latin-1 as "?".
  static String printable(String text) {
    final StringBuffer out = StringBuffer();
    for (final int rune in pdfLatin1(text).replaceAll('\u2022', '.').runes) {
      if (_unseen(rune)) continue;
      out.writeCharCode(rune <= 0xFF ? rune : 0x3F);
    }
    return out.toString();
  }

  /// Unicode's default-ignorable code points: no glyph is drawn for them.
  static bool _unseen(int r) =>
      r == 0x00AD ||
      r == 0x034F ||
      r == 0x061C ||
      (r >= 0x115F && r <= 0x1160) ||
      (r >= 0x17B4 && r <= 0x17B5) ||
      (r >= 0x180B && r <= 0x180F) ||
      (r >= 0x200B && r <= 0x200F) ||
      (r >= 0x202A && r <= 0x202E) ||
      (r >= 0x2060 && r <= 0x206F) ||
      r == 0x3164 ||
      (r >= 0xFE00 && r <= 0xFE0F) ||
      r == 0xFEFF ||
      r == 0xFFA0 ||
      (r >= 0xFFF0 && r <= 0xFFF8) ||
      (r >= 0x1BCA0 && r <= 0x1BCA3) ||
      (r >= 0x1D173 && r <= 0x1D17A) ||
      (r >= 0xE0000 && r <= 0xE0FFF);

  @override
  List<int> text(String text, {PosStyles styles = const PosStyles(), int linesAfter = 0, bool containsChinese = false, int? maxCharsPerLine}) =>
      super.text(containsChinese ? text : printable(text), styles: styles, linesAfter: linesAfter, containsChinese: containsChinese, maxCharsPerLine: maxCharsPerLine);

  /// The row with nothing lost: each column's text in lines that fit the
  /// column (cut at a space when the line has one), printed one row a line.
  /// A row with a Chinese (Kanji) column is cut by esc_pos_utils, as before.
  @override
  List<int> row(List<PosColumn> cols) {
    if (cols.any((PosColumn col) => col.containsChinese)) {
      return super.row([
        for (final PosColumn col in cols) col.containsChinese || col.textEncoded != null ? col : PosColumn(text: printable(col.text), width: col.width, styles: col.styles),
      ]);
    }
    final List<List<String>> lines = [];
    int colInd = 0;
    for (final PosColumn col in cols) {
      final Uint8List? encoded = col.textEncoded;
      lines.add(_lines(encoded != null ? latin1.decode(encoded) : printable(col.text), _capacity(col, colInd)));
      colInd += col.width;
    }
    final int count = lines.fold(1, (int n, List<String> l) => l.length > n ? l.length : n);
    final List<int> bytes = [];
    for (int k = 0; k < count; k++) {
      bytes.addAll(super.row([
        for (int i = 0; i < cols.length; i++)
          _column(cols[i], k < lines[i].length ? lines[i][k] : ''),
      ]));
    }
    return bytes;
  }

  /// [col] with [line] for its text, encoded as [col]'s was.
  static PosColumn _column(PosColumn col, String line) => col.textEncoded != null
      ? PosColumn(textEncoded: latin1.encode(line), width: col.width, styles: col.styles)
      : PosColumn(text: line, width: col.width, styles: col.styles);

  /// How many characters [Generator.row] prints in [col], the columns before
  /// it [colInd] wide: its own formula (esc_pos_utils 1.1.0), so that no line
  /// is ever cut again there.
  int _capacity(PosColumn col, int colInd) {
    final int width = paperSize.width;
    double position(int ind) => ind == 0 ? 0 : (width * ind / 12 - 1);
    final double charWidth = (width / _charsPerLine(col.styles)) * col.styles.width.value;
    final double fromPos = position(colInd);
    final double toPos = position(colInd + col.width) - spaceBetweenRows;
    return ((toPos - fromPos) / charWidth).floor();
  }

  /// Characters in a line of [styles]' font. Without a font of its own, the
  /// global font's, else font A's: esc_pos_utils takes the last font printed,
  /// which is font A unless a text was printed in font B (a line counted for
  /// font A is the shorter one, so it fits in font B too).
  int _charsPerLine(PosStyles styles) => styles.fontType != null ? _maxCharsPerLine(styles.fontType!) : (_globalCharsPerLine ?? _maxCharsPerLine(PosFontType.fontA));

  int _maxCharsPerLine(PosFontType font) {
    if (paperSize == PaperSize.mm58) return font == PosFontType.fontA ? 32 : 42;
    return font == PosFontType.fontA ? 48 : 64;
  }

  @override
  List<int> setGlobalFont(PosFontType? font, {int? maxCharsPerLine}) {
    if (font != null) _globalCharsPerLine = maxCharsPerLine ?? _maxCharsPerLine(font);
    return super.setGlobalFont(font, maxCharsPerLine: maxCharsPerLine);
  }

  static final RegExp _lineBreak = RegExp(r'\r\n|\r|\n');

  /// [text] in lines of at most [capacity] characters: a line break starts a
  /// new line, and a line too long is cut at its last space that leaves it
  /// short enough (in the middle of a word longer than a line), not at the
  /// space French puts before ":", ";", "!", "?" and "»", nor in the spaces a
  /// text starts with (its first line was empty). When not one character
  /// fits, nothing is printed: esc_pos_utils would move the whole text to a
  /// next row, and again, without end.
  static List<String> _lines(String text, int capacity) {
    if (capacity < 1) return const [''];
    final List<String> lines = [];
    for (String rest in text.split(_lineBreak)) {
      final int first = lines.length;
      while (rest.length > capacity) {
        // The spaces the text starts with: no cut there.
        final int lead = rest.length - rest.trimLeft().length;
        int space = rest.lastIndexOf(' ', capacity);
        while (space > lead && space + 1 < rest.length && ':;!?»'.contains(rest[space + 1])) {
          space = rest.lastIndexOf(' ', space - 1);
        }
        final int end = space > lead ? space : capacity;
        lines.add(rest.substring(0, end).trimRight());
        rest = rest.substring(end).trimLeft();
      }
      if (rest.isNotEmpty || lines.length == first) lines.add(rest);
    }
    return lines;
  }
}
