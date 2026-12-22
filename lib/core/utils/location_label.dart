/// Some geocoders return a comma-separated locality as well as its parts.
/// Keep the first spelling of each complete part, including on saved labels.
String locationLabel(Iterable<String?> parts) {
  final seen = <String>{};
  return parts
      .whereType<String>()
      .expand((part) => part.split(','))
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty && seen.add(part.toLowerCase()))
      .join(', ');
}

// Common Latin transliteration marks in Indian place names. These are for
// display only. The resolver needs the original name to match exact aliases.
const _romanLetters = {
  'ā': 'a',
  'ī': 'i',
  'ū': 'u',
  'ē': 'e',
  'ō': 'o',
  'ḍ': 'd',
  'ḥ': 'h',
  'ḷ': 'l',
  'ḻ': 'l',
  'ṁ': 'm',
  'ṃ': 'm',
  'ṅ': 'n',
  'ñ': 'n',
  'ṇ': 'n',
  'ṉ': 'n',
  'ṛ': 'r',
  'ṟ': 'r',
  'ś': 's',
  'ṣ': 's',
  'ṭ': 't',
};
final _englishName = RegExp(r"^[A-Za-z0-9 .&'()-]+$");
final _letter = RegExp('[A-Za-z]');
final _aliasSeparator = RegExp(r'[()/|]');
final _combiningMarks = RegExp(r'[\u0300-\u036f]');
final _nonAscii = RegExp(r'[^\x00-\x7f]');

/// Use the structured component, without an appended district or state.
/// If no English alias was returned, preserve the original for exact lookup.
String? geocodedPlaceName(Iterable<String?> values) {
  final names = values
      .whereType<String>()
      .map((name) => name.split(',').first.trim())
      .where((name) => name.isNotEmpty);
  final alias = englishPlaceName(names, foldMarks: false);
  return alias.isEmpty ? names.firstOrNull : alias;
}

/// Prefer an intact English spelling over an accented transliteration.
/// Never piece together a name by deleting characters from another script.
/// Use [foldMarks] only for display, never to invent an alias for lookup.
String englishPlaceName(Iterable<String?> choices, {bool foldMarks = true}) {
  var romanized = '';
  for (final raw in choices.whereType<String>()) {
    final name = raw.trim().replaceAll('’', "'");
    if (_englishName.hasMatch(name) && _letter.hasMatch(name)) return name;
    for (final part in name.split(_aliasSeparator)) {
      final text = part.trim();
      if (!_letter.hasMatch(text)) continue;
      if (_englishName.hasMatch(text)) return text;
      if (!foldMarks || romanized.isNotEmpty) continue;
      final plain = text
          .replaceAll(_combiningMarks, '')
          .replaceAllMapped(_nonAscii, (match) {
        final ch = match[0]!;
        final base = _romanLetters[ch.toLowerCase()];
        if (base == null) return ch;
        return ch == ch.toUpperCase() ? base.toUpperCase() : base;
      });
      if (_englishName.hasMatch(plain)) romanized = plain;
    }
  }
  return romanized;
}
