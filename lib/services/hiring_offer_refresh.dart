import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

/// A hint for mounted candidate screens. Eligibility comes from the API.
/// A null requestId signals a reconnect or a change to an application.
class HiringOfferRefresh {
  HiringOfferRefresh({this.requestId, this.closed = false});

  final String? requestId;
  final bool closed;
  final _age = Stopwatch()..start();
}

final hiringOfferRefreshProvider =
    StateProvider.autoDispose<HiringOfferRefresh?>((_) => null);

void refreshHiringOffers(WidgetRef ref,
    {String? requestId, bool closed = false}) {
  if (!ref.exists(hiringOfferRefreshProvider)) return;
  final notifier = ref.read(hiringOfferRefreshProvider.notifier);
  final last = notifier.state;
  // FCM and Socket.IO may announce the same publication together. Never
  // suppress a closure, a different offer, or a reconnect behind an offer.
  if (requestId != null &&
      !closed &&
      last != null &&
      last.requestId == requestId &&
      !last.closed &&
      last._age.elapsed < const Duration(seconds: 2)) {
    return;
  }
  notifier.state = HiringOfferRefresh(requestId: requestId, closed: closed);
}
