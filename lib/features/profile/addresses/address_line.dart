import '../../../core/utils/location_label.dart';

/// Builds a single saved-address line from the complete-address form.
/// Empty parts are skipped so "house, city" stays clean when landmark/PIN
/// are omitted.
String composeAddressLine({
  required String house,
  String landmark = '',
  String area = '',
  String city = '',
  String pincode = '',
}) {
  return locationLabel([house, landmark, area, city, pincode]);
}

/// Append [city] onto [address] when it is not already present.
String ensureCityInAddress(String address, String city) {
  return locationLabel([address, city]);
}
