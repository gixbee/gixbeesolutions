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
