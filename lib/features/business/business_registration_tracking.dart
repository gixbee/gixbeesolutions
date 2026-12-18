import '../../services/journey_tracker.dart';

/// The hiring form has a separate verification route. The other business
/// types upload documents and submit for review on the details page itself.
class BusinessRegistrationTracking {
  BusinessRegistrationTracking(this._tracker);

  final JourneyTracker _tracker;
  bool _started = false;

  void detailsViewed() => _tracker.track('business', 'details_viewed');

  // Only user changes trigger this. Prefilling an existing record or phone
  // number must not look like an edit, and field values never leave the form.
  void startDetails() {
    if (_started) return;
    _started = true;
    _tracker.track('business', 'details_started');
  }

  void detailsSubmitted() => _tracker.track('business', 'details_submitted');

  Future<String> upload(Future<String> Function() send) {
    _tracker.track('business', 'upload_started');
    return _result('documents_uploaded', send);
  }

  Future<T> submit<T>(Future<T> Function() send) =>
      _result('verification_submitted', send);

  // Track just the repository call. A cancelled file picker, validation
  // error, or a failed route transition is not a failed API request.
  Future<T> _result<T>(String event, Future<T> Function() send) async {
    try {
      final result = await send();
      _tracker.track('business', event);
      return result;
    } catch (_) {
      _tracker.track('business', event, failed: true);
      rethrow;
    }
  }
}
