import 'package:gixbee/services/journey_tracker.dart';

class RecordingJourneyTracker implements JourneyTracker {
  final calls =
      <({String module, String event, String? selection, bool failed})>[];

  @override
  void track(String module, String event,
      {String? selection, bool failed = false}) {
    calls.add(
        (module: module, event: event, selection: selection, failed: failed));
  }
}
