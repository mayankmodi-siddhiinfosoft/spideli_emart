/// The standard PDF fonts only write Latin-1. French uses a few characters just
/// outside it (’ œ …): each is written its nearest way, so a French receipt
/// neither shows "?" inside a word nor falls back to English. Anything else
/// (Arabic...) is left as it is for the caller.
String pdfLatin1(String text) {
  const Map<String, String> nearest = {
    '\u2018': "'",
    '\u2019': "'",
    '\u201C': '"',
    '\u201D': '"',
    '\u2026': '...',
    '\u2013': '-',
    '\u2014': '-',
    '\u0152': 'OE',
    '\u0153': 'oe',
    '\u202F': ' ',
  };
  return text.replaceAllMapped(RegExp('[${nearest.keys.join()}]'), (m) => nearest[m[0]]!);
}
