// F87 (APP-SPEC-F87-SEARCH-WITHOUT-ACCENTS, 24 Dec 2026), client point 87:
// every search compares text as spideli.com does, so "bûche", "buche" and
// "BUCHE" find the same items. Names are still shown as written.
//
// Shared file: identical in customer, vendor and driver
// (lib/utils/search_text.dart); edit one, copy it to the others.

/// Text as a search compares it.
class SearchText {
  SearchText._();

  /// The website's rule: lower case, then the accents removed (Unicode NFD,
  /// then the combining marks U+0300 to U+036F dropped), then trimmed:
  /// "Bûche de Noël" -> "buche de noel". A letter typed with its accent as
  /// one character ("é") and one typed as a letter plus a combining accent
  /// ("e" + U+0301) both become "e". Letters that are not a letter plus an
  /// accent (ø, æ, œ, ß, đ, ł) stay as they are, as on the website.
  static String fold(String? text) {
    if (text == null || text.isEmpty) return '';
    final String lower = text.toLowerCase();
    if (!_needsFolding(lower)) return lower.trim();
    final Map<int, String> base = _base;
    final StringBuffer out = StringBuffer();
    for (final int r in lower.runes) {
      if (r >= 0x300 && r <= 0x36f) continue;
      out.write(base[r] ?? String.fromCharCode(r));
    }
    return out.toString().trim();
  }

  /// Whether [text] contains [query], both [fold]ed. An empty query (or one
  /// of spaces only) matches everything.
  static bool contains(String? text, String? query) {
    final String q = fold(query);
    return q.isEmpty || fold(text).contains(q);
  }

  /// Whether any of [texts] contains [query] ([contains]).
  static bool any(Iterable<String?> texts, String? query) {
    final String q = fold(query);
    return q.isEmpty || texts.any((t) => fold(t).contains(q));
  }

  static bool _needsFolding(String s) {
    for (int i = 0; i < s.length; i++) {
      if (s.codeUnitAt(i) >= 0xc0) return true;
    }
    return false;
  }

  /// Each lower-case Latin letter with accents (Latin-1, Latin Extended-A
  /// and -B, Latin Extended Additional) and the letter it decomposes to,
  /// generated from Unicode's NFD data: the same letter in both lists.
  static const String _accented =
      'àáâãäåçèéêëìíîïñòóôõöùúûüýÿāăąćĉċčďēĕėęěĝğġģĥĩīĭįĵķĺļľńņňōŏő'
      'ŕŗřśŝşšţťũūŭůűųŵŷźżžơưǎǐǒǔǖǘǚǜǟǡǧǩǫǭǰǵǹǻȁȃȅȇȉȋȍȏȑȓȕȗșțȟȧȩȫȭȯ'
      'ȱȳḁḃḅḇḉḋḍḏḑḓḕḗḙḛḝḟḡḣḥḧḩḫḭḯḱḳḵḷḹḻḽḿṁṃṅṇṉṋṍṏṑṓṕṗṙṛṝṟṡṣṥṧṩṫṭṯṱṳ'
      'ṵṷṹṻṽṿẁẃẅẇẉẋẍẏẑẓẕẖẗẘẙạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộớờởỡợụủứừử'
      'ữựỳỵỷỹ';
  static const String _plain =
      'aaaaaaceeeeiiiinooooouuuuyyaaaccccdeeeeegggghiiiijklllnnnooo'
      'rrrssssttuuuuuuwyzzzouaiouuuuuaagkoojgnaaaeeiioorruusthaeooo'
      'oyabbbcdddddeeeeefghhhhhiikkkllllmmmnnnnoooopprrrrsssssttttu'
      'uuuuvvwwwwwxxyzzzhtwyaaaaaaaaaaaaeeeeeeeeiioooooooooooouuuuu'
      'uuyyyy';

  static final Map<int, String> _base = () {
    final List<int> from = _accented.runes.toList();
    final List<int> to = _plain.runes.toList();
    assert(from.length == to.length);
    return {for (int i = 0; i < from.length; i++) from[i]: String.fromCharCode(to[i])};
  }();
}
