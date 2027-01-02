import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../repositories/events_repository.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../../shared/widgets/gx_network_error.dart';
import 'event_plan_detail_screen.dart';
import 'event_quote_commerce.dart';
import 'hall_booking_review_screen.dart';
import 'hall_customer_flow_screen.dart' show hallMoney;
import 'hall_customer_model.dart';
import 'hall_customer_search_screen.dart';
import 'hall_customer_ui.dart';

typedef _Json = Map<String, dynamic>;

enum _Stage {
  waiting('Awaiting owner response'),
  offered('Quote received'),
  confirmed('Confirmed'),
  cancelling('Cancellation requested'),
  declined('Declined'),
  expired('Expired'),
  cancelled('Cancelled'),
  completed('Completed');

  const _Stage(this.label);
  final String label;
}

num _amount(Object? value) => num.tryParse('$value') ?? 0;

DateTime _ist(Object? value) =>
    DateTime.parse('$value').toUtc().add(const Duration(hours: 5, minutes: 30));
String _date(DateTime date) => DateFormat('d MMM yyyy', 'en_US').format(date);
String _clock(DateTime date) => DateFormat('h:mm a', 'en_US').format(date);
String _deadline(Object? instant) =>
    '${_date(_ist(instant))}, ${_clock(_ist(instant))} IST';

/// Both endpoints include the same small hall summary. Only the detail endpoint
/// supplies a full quote, required to review terms and submit versioned actions.
class _Booking {
  _Booking(this.plan) {
    final summary = plan['hallQuote'] as Map?;
    final detail = (plan['quotes'] as List? ?? const [])
        .whereType<Map>()
        .where(
          (q) =>
              q['serviceType'] == 'HALL' &&
              (summary == null || q['id'] == summary['id']) &&
              (plan['targetBusinessId'] == null ||
                  q['businessId'] == plan['targetBusinessId']),
        )
        .firstOrNull;
    quote = detail ?? summary ?? const {};
    stage = _stage();
  }

  final _Json plan;
  late final Map quote;
  late final _Stage stage;
  Map get request => plan['serviceRequest'] as Map;
  Map get payment => request['payment'] as Map? ?? const {};
  Map get advance => plan['hallAdvance'] as Map? ?? const {};
  String get id => plan['id'] as String;
  String get hall => request['hallName'] ?? 'Hall';
  String get business => quote['businessName'] ?? request['providerName'] ?? '';
  String get event => plan['eventType'];
  DateTime get start => _ist(plan['startTime']);
  DateTime get end => _ist(plan['endTime']);
  String get time => '${_clock(start)} – ${_clock(end)} IST';
  String get option => request['spaceType'] == 'outdoor'
      ? 'Outdoor space'
      : request['withAc'] == true
          ? 'With AC'
          : 'Without AC';
  num get rent => _amount(quote['amount'] ?? request['estimate']);
  num get deposit {
    if (advance['amount'] != null) return _amount(advance['amount']);
    final value = const ['percent', 'pct'].contains(payment['advanceType'])
        ? (rent * _amount(payment['advancePct']) / 100).round()
        : _amount(payment['advanceFixed']);
    return value.clamp(0, rent);
  }

  bool get confirmed => stage == _Stage.confirmed;
  DateTime? get requestedDate {
    final day = (request['rescheduleRequest'] as Map?)?['date'];
    return day is String && confirmed && !history
        ? DateTime.tryParse(day)
        : null;
  }

  bool get paid =>
      quote['customerPaidAt'] != null && quote['vendorReceivedAt'] != null;
  bool get verified => advance['completedAt'] != null || paid;
  bool get reported =>
      !verified &&
      (advance['reportStatus'] == 'REPORTED' ||
          advance['customerAcknowledgedAt'] != null ||
          quote['customerPaidAt'] != null);
  bool get disputed =>
      advance['disputed'] == true || advance['reportStatus'] == 'CONTESTED';
  bool get needsAdvance =>
      confirmed && advance['id'] != null && !verified && !reported;
  bool get history => switch (stage) {
        _Stage.confirmed =>
          !DateTime.parse(plan['endTime']).isAfter(DateTime.now()),
        _Stage.waiting || _Stage.offered || _Stage.cancelling => false,
        _ => true,
      };
  bool get needsAction =>
      stage == _Stage.offered ||
      needsAdvance ||
      (stage == _Stage.cancelling &&
          quote['cancellationRequestedByMe'] == false);
  bool get waiting =>
      stage == _Stage.waiting || stage == _Stage.cancelling || reported;
  String get status => requestedDate != null
      ? 'Reschedule requested'
      : confirmed && reported
          ? 'Payment reported'
          : stage.label;
  DateTime get priority =>
      DateTime.tryParse(
          '${stage == _Stage.offered ? quote['expiresAt'] : advance['dueAt']}') ??
      DateTime.parse(plan['startTime']);

  _Stage _stage() {
    final status = plan['hallStatus'];
    final q = quote['status'];
    if (plan['cancelledAt'] != null ||
        status == 'CANCELLED' ||
        q == 'CANCELLED') {
      return _Stage.cancelled;
    }
    if (q == 'COMPLETED' || _amount(plan['completedServices']) > 0) {
      return _Stage.completed;
    }
    if (q == 'CANCEL_REQUESTED') return _Stage.cancelling;
    if (q == 'CONFIRMED' || _amount(plan['confirmedServices']) > 0) {
      return _Stage.confirmed;
    }
    if (status == 'OWNER_DECLINED' ||
        status == 'QUOTE_DECLINED' ||
        q == 'DECLINED') {
      return _Stage.declined;
    }
    if (status == 'QUOTE_EXPIRED' ||
        q == 'EXPIRED' ||
        quote['expired'] == true ||
        !DateTime.parse(plan['startTime']).isAfter(DateTime.now())) {
      return _Stage.expired;
    }
    if (q == 'OFFERED' || _amount(plan['offeredServices']) > 0) {
      return _Stage.offered;
    }
    return _Stage.waiting;
  }

  String get message => switch (stage) {
        _Stage.waiting =>
          'Your request is waiting for the hall. No payment is due yet.',
        _Stage.offered => quote['expiresAt'] != null
            ? 'Review the quote by ${_deadline(quote['expiresAt'])}.'
            : 'Review the hall’s quote.',
        _Stage.cancelling =>
          'Your reservation remains in place until both sides agree to cancel.',
        _Stage.confirmed when disputed =>
          'Check the payment report with the hall before paying again.',
        _Stage.confirmed when reported =>
          'Waiting for the hall to verify your payment. Do not pay again.',
        _Stage.confirmed when needsAdvance => advance['dueAt'] == null
            ? 'Arrange the advance directly with the hall.'
            : 'Advance due ${_deadline(advance['dueAt'])}.',
        _Stage.confirmed when requestedDate != null =>
          'You requested ${_date(requestedDate!)}. Your original date is still confirmed.',
        _Stage.confirmed => 'Your booking is confirmed.',
        _Stage.completed => 'Your event is complete.',
        _Stage.declined =>
          'The request was declined. You can find another hall or date.',
        _Stage.expired => 'The request or quote has expired.',
        _Stage.cancelled => 'This request or booking was cancelled.',
      };
}

bool _isHall(_Json plan) =>
    (plan['serviceRequest'] as Map?)?['kind'] == 'HALL' &&
    plan['isCustomer'] != false;

final _bookings = FutureProvider.autoDispose((ref) async {
  final rows = await ref.watch(eventsRepositoryProvider).plans();
  return rows.where(_isHall).map(_Booking.new).toList();
});

final _booking =
    FutureProvider.autoDispose.family<_Booking, String>((ref, id) async {
  final plan = await ref.watch(eventsRepositoryProvider).detail(id);
  if (plan['id'] != id || !_isHall(plan)) {
    throw const FormatException('Hall request unavailable.');
  }
  return _Booking(plan);
});

Future<void> _search(BuildContext context, [_Booking? booking]) async {
  await Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) => HallCustomerSearchScreen(
                date: HallCustomerModel.today(),
                eventType: booking?.event ?? '',
                guests: booking?.plan['guestCount'] ?? 100,
              )));
}

class HallBookingsScreen extends ConsumerWidget {
  const HallBookingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> refresh() async {
      await ref
          .refresh(_bookings.future)
          .then<void>((_) {}, onError: (Object _) {});
    }

    Future<void> open(_Booking item) async {
      await Navigator.push(
          context,
          MaterialPageRoute<void>(
              builder: (_) => HallBookingDetailsScreen(planId: item.id)));
      if (context.mounted) ref.invalidate(_bookings);
    }

    return HallPage(
        title: 'My hall bookings',
        body: ref.watch(_bookings).when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => GxNetworkError(
                  error: error, onRetry: refresh, accent: hallGreen),
              data: (rows) {
                final actions = <_Booking>[],
                    waiting = <_Booking>[],
                    confirmed = <_Booking>[],
                    history = <_Booking>[];
                for (final item in rows) {
                  final group = item.history
                      ? history
                      : item.needsAction
                          ? actions
                          : item.waiting
                              ? waiting
                              : confirmed;
                  group.add(item);
                }
                actions.sort((a, b) => a.priority.compareTo(b.priority));
                confirmed.sort((a, b) => a.start.compareTo(b.start));
                final empty = rows.length == history.length;
                final stats = {
                  'In progress': actions.length + waiting.length,
                  'Upcoming': confirmed.length,
                  'History': history.length
                };
                return RefreshIndicator(
                    onRefresh: refresh,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      children: [
                        HallPanel(
                            child: Row(children: [
                          for (final stat in stats.entries)
                            Expanded(
                                child: Column(children: [
                              Text('${stat.value}',
                                  style: const TextStyle(
                                      fontSize: 24,
                                      color: hallGreen,
                                      fontWeight: FontWeight.w800)),
                              Text(stat.key,
                                  style: const TextStyle(
                                      color: hallMuted, fontSize: 13),
                                  textAlign: TextAlign.center),
                            ])),
                        ])),
                        const SizedBox(height: 12),
                        Row(children: [
                          const Expanded(
                              child: Text('Upcoming & pending',
                                  style: TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w800))),
                          TextButton(
                              onPressed: refresh, child: const Text('Refresh')),
                        ]),
                        for (final group in {
                          'Action required': actions,
                          'Waiting for the hall': waiting,
                          'Confirmed events': confirmed
                        }.entries)
                          if (group.value.isNotEmpty) ...[
                            Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 10),
                                child: Text(
                                    '${group.key} (${group.value.length})',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: hallMuted))),
                            for (final item in group.value)
                              _BookingCard(item, () => open(item)),
                          ],
                        if (empty)
                          HallPanel(
                              child: Column(spacing: 12, children: [
                            const Icon(Icons.event_available_outlined,
                                color: hallGreen, size: 42),
                            const Text('No upcoming bookings',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 18)),
                            const Text(
                                'Find a hall, select your preferred date and package, and send your request.',
                                textAlign: TextAlign.center),
                            FilledButton(
                                onPressed: () async {
                                  await _search(context);
                                  if (context.mounted) {
                                    ref.invalidate(_bookings);
                                  }
                                },
                                child: const Text('Find a hall')),
                          ])),
                        if (history.isNotEmpty)
                          ExpansionTile(
                            key: ValueKey(empty),
                            initiallyExpanded: empty,
                            title: Text('Booking history (${history.length})'),
                            tilePadding: EdgeInsets.zero,
                            children: [
                              for (final item in history)
                                _BookingCard(item, () => open(item))
                            ],
                          ),
                      ],
                    ));
              },
            ));
  }
}

class _BookingHeader extends StatelessWidget {
  const _BookingHeader(this.item, {this.details = false});
  final _Booking item;
  final bool details;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final description = [item.business, if (details) item.plan['location']]
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .join(' · ');
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                HallBadge(item.status, muted: item.history),
                Tooltip(
                    message: item.id,
                    child: Text('#${item.id.split('-').first.toUpperCase()}',
                        style: theme.bodySmall)),
              ]),
          Text(item.hall, style: theme.titleLarge),
          if (description.isNotEmpty)
            Text(description, style: const TextStyle(color: hallMuted)),
        ]);
  }
}

class _BookingCard extends StatelessWidget {
  const _BookingCard(this.item, this.open);
  final _Booking item;
  final VoidCallback open;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final due = item.needsAdvance && !item.history;
    return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: HallPanel(
            padding: EdgeInsets.zero,
            child: InkWell(
              onTap: open,
              child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      _BookingHeader(item),
                      Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_date(item.start), style: theme.titleMedium),
                            Text('${item.event} · ${item.time}'),
                          ]),
                      if (!item.history)
                        _Notice(item.message, attention: item.needsAction),
                      Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          runSpacing: 8,
                          spacing: 8,
                          children: [
                            Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Hall rent', style: theme.bodySmall),
                                  Text(hallMoney(item.rent),
                                      style: theme.titleMedium),
                                ]),
                            if (due)
                              FilledButton.icon(
                                  onPressed: open,
                                  iconAlignment: IconAlignment.end,
                                  icon: const Icon(Icons.chevron_right),
                                  label: const Text('Payment details'))
                            else
                              OutlinedButton.icon(
                                  onPressed: open,
                                  iconAlignment: IconAlignment.end,
                                  icon: const Icon(Icons.chevron_right),
                                  label: const Text('View booking')),
                          ]),
                    ],
                  )),
            )));
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text, {this.attention = false});
  final String text;
  final bool attention;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: attention ? const Color(0xFFFFF4DB) : hallTint),
        child: Text(text,
            style: TextStyle(
                fontSize: 13,
                color: attention ? const Color(0xFF7E4800) : hallInk,
                fontWeight: FontWeight.w600)),
      );
}

class HallBookingDetailsScreen extends ConsumerStatefulWidget {
  const HallBookingDetailsScreen({super.key, required this.planId});
  final String planId;

  @override
  ConsumerState<HallBookingDetailsScreen> createState() =>
      _HallBookingDetailsScreenState();
}

class _HallBookingDetailsScreenState
    extends ConsumerState<HallBookingDetailsScreen> {
  bool _busy = false;

  void _refresh() {
    if (mounted) ref.invalidate(_booking(widget.planId));
  }

  Future<void> _mutate(_Booking item, String action) async {
    if (_busy) return;
    final q = item.quote;
    _Json? proposal;
    if (action == 'request-reschedule') {
      final date = await Navigator.push<DateTime>(
          context, MaterialPageRoute(builder: (_) => _RescheduleScreen(item)));
      if (!mounted || date == null) return;
      proposal = {
        'requestedDate': DateFormat('yyyy-MM-dd', 'en_US').format(date)
      };
    } else if (action == 'request-cancel') {
      proposal = await Navigator.push<_Json>(
          context,
          MaterialPageRoute(
              builder: (_) => EventCancellationForm(total: item.rent)));
      if (!mounted || proposal == null) return;
    } else {
      final (title, message) = switch (action) {
        'accept' => (
            'Accept quote?',
            'Confirm ${item.hall} for ${hallMoney(item.rent)} on ${_date(item.start)}?\n\n${q['inclusions']}\n\nCancellation terms\n${q['cancellationTerms']}\n\nYou pay the hall directly.'
          ),
        'decline' => (
            'Decline quote?',
            'This quote will no longer be available for confirmation.'
          ),
        'withdraw-reschedule' || 'withdraw-cancel' => (
            'Withdraw change request?',
            'Keep your booking for ${item.hall} on ${_date(item.start)} and withdraw the pending request?'
          ),
        _ => (
            'Withdraw request?',
            'Withdraw your request for ${item.hall} on ${_date(item.start)}?'
          ),
      };
      final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                scrollable: true,
                title: Text(title),
                content: Text(message),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Go back')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Confirm')),
                ],
              ));
      if (!mounted || ok != true) return;
    }
    setState(() => _busy = true);
    try {
      final repo = ref.read(eventsRepositoryProvider);
      if (action == 'withdraw') {
        await repo.cancel(item.id);
      } else {
        await repo.action(
            q['id'], action, {...?proposal, 'updatedAt': q['updatedAt']});
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(apiErrorMessage(error))));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _refresh();
      }
    }
  }

  Future<void> _more() async {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => EventPlanDetailScreen(planId: widget.planId)));
    _refresh();
  }

  Future<void> _payment(_Booking item) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Direct payment · ${hallMoney(item.deposit)}',
                  style: Theme.of(context).textTheme.titleMedium),
              EventPaymentPanel(
                  quoteId: item.quote['id'],
                  milestoneId: item.advance['id'],
                  customer: true,
                  status: item.quote['status'],
                  amount: item.advance['amount'],
                  onChanged: _refresh),
            ],
          )),
    );
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final details = ref.watch(_booking(widget.planId));
    return HallPage(
        title: 'Booking details',
        actions: [
          IconButton(
              onPressed: _busy || details.isLoading ? null : _refresh,
              tooltip: 'Refresh status',
              icon: const Icon(Icons.refresh)),
        ],
        body: details.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => GxNetworkError(
              error: error, onRetry: _refresh, accent: hallGreen),
          data: (item) => AbsorbPointer(
              absorbing: _busy || details.isLoading,
              child: ListView(
                key: ValueKey((item.stage, item.requestedDate)),
                padding: const EdgeInsets.all(16),
                children: [
                  if (_busy || details.isLoading)
                    const LinearProgressIndicator(),
                  HallPanel(
                      child: Column(
                          spacing: 12,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                        _BookingHeader(item, details: true),
                        if (!item.history) _Tracker(item),
                        _Notice(item.message, attention: item.needsAction),
                      ])),
                  if (item.stage == _Stage.offered &&
                      item.quote['updatedAt'] != null)
                    _Section('Hall quote · ${hallMoney(item.rent)}', [
                      Text('${item.quote['inclusions']}'),
                      Text(
                          'Cancellation terms\n${item.quote['cancellationTerms']}'),
                      FilledButton(
                          onPressed: () => _mutate(item, 'accept'),
                          child: const Text('Accept quote')),
                      OutlinedButton(
                          onPressed: () => _mutate(item, 'decline'),
                          child: const Text('Decline quote')),
                    ]),
                  if (item.requestedDate case final day?)
                    _Section('Requested change', [
                      HallFact('Requested date', _date(day)),
                      HallFact('Confirmed date', _date(item.start)),
                      const Text(
                          'Contact the hall to agree on the change and any charges.'),
                      OutlinedButton(
                          onPressed: () => _mutate(item, 'withdraw-reschedule'),
                          child: const Text('Withdraw change request')),
                    ]),
                  if (item.confirmed && !item.history && !item.paid)
                    _PaymentAction(item, () => _payment(item)),
                  if (item.stage == _Stage.cancelling)
                    _Section('Cancellation requested', [
                      Text('${item.quote['cancellationReason'] ?? ''}'),
                      HallFact('Proposed refund',
                          hallMoney(_amount(item.quote['cancellationRefund']))),
                      if (item.quote['cancellationRequestedByMe'] == false)
                        FilledButton(
                            onPressed: _more,
                            child: const Text('Review proposal'))
                      else ...[
                        const Text(
                            'Waiting for the hall to review your request.'),
                        if (item.quote['cancellationRequestedByMe'] == true)
                          OutlinedButton(
                              onPressed: () => _mutate(item, 'withdraw-cancel'),
                              child: const Text('Withdraw change request')),
                      ],
                    ]),
                  _EventInformation(item),
                  _PaymentSummary(item),
                  if (item.request['venueSnapshot'] is Map)
                    _VenueSnapshot(item.request['venueSnapshot']),
                  for (final reschedule in [false, true])
                    if (item.request[
                        reschedule ? 'rescheduleRules' : 'cancelRules'] is List)
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: _policy(item, reschedule)),
                  if (item.quote['id'] != null || item.stage == _Stage.waiting)
                    _Section('Manage booking', [
                      if (item.stage == _Stage.waiting)
                        OutlinedButton(
                            onPressed: () => _mutate(item, 'withdraw'),
                            child: const Text('Withdraw request')),
                      if (item.confirmed &&
                          !item.history &&
                          item.requestedDate == null) ...[
                        if (DateTime.parse(item.plan['startTime'])
                                .isAfter(DateTime.now()) &&
                            item.request['hallId'] != null)
                          OutlinedButton(
                              onPressed: () =>
                                  _mutate(item, 'request-reschedule'),
                              child: const Text('Request reschedule')),
                        OutlinedButton(
                            onPressed: () => _mutate(item, 'request-cancel'),
                            child: const Text('Request cancellation')),
                      ],
                      if (item.quote['id'] != null)
                        OutlinedButton(
                            onPressed: _more,
                            child: const Text('Quote & payment records')),
                      if (item.quote['vendorPhone'] != null &&
                          (!item.confirmed || item.paid || item.history))
                        _Contact(item),
                    ]),
                  const SizedBox(height: 16),
                  if (item.history)
                    OutlinedButton(
                        onPressed: () => _search(context, item),
                        child: const Text('Find another hall'))
                  else
                    OutlinedButton(
                        onPressed: _refresh,
                        child: const Text('Refresh status')),
                ],
              )),
        ));
  }
}

Widget _policy(_Booking item, bool reschedule) => HallPolicyPanel(
      package: item.request,
      reschedule: reschedule,
      rent: item.rent.round(),
      advance: item.deposit.round(),
    );

class _Section extends StatelessWidget {
  const _Section(this.title, this.children);
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: HallPanel(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              ...children,
            ]),
      ));
}

class _Tracker extends StatelessWidget {
  const _Tracker(this.item);
  final _Booking item;

  @override
  Widget build(BuildContext context) {
    final steps = {
      'Request sent': true,
      'Quote': item.quote.isNotEmpty,
      'Confirmed': item.confirmed || item.stage == _Stage.cancelling,
      if (item.advance.isNotEmpty)
        (item.reported ? 'Verifying advance' : 'Advance'): item.verified,
    };
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final step in steps.entries)
        Expanded(
            child: Column(spacing: 5, children: [
          Icon(step.value ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 20, color: step.value ? hallGreen : hallMuted),
          Text(step.key,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                  color: step.value ? hallGreen : hallMuted)),
        ])),
    ]);
  }
}

class _Contact extends StatelessWidget {
  const _Contact(this.item);
  final _Booking item;

  @override
  Widget build(BuildContext context) {
    final number =
        '${item.quote['vendorPhone'] ?? ''}'.replaceAll(RegExp(r'[\s()-]'), '');
    if (!RegExp(r'^\+?\d{8,15}$').hasMatch(number)) {
      return const SizedBox.shrink();
    }
    final phone =
        RegExp(r'^[6-9]\d{9}$').hasMatch(number) ? '+91$number' : number;
    return OutlinedButton.icon(
        icon: const Icon(Icons.phone_outlined),
        label: const Text('Call hall'),
        onPressed: () async {
          try {
            if (await launchUrl(Uri(scheme: 'tel', path: phone))) return;
          } catch (_) {
            /* Devices without a dialler can still show the number. */
          }
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Call the hall at $phone')));
          }
        });
  }
}

class _PaymentAction extends StatelessWidget {
  const _PaymentAction(this.item, this.showReport);
  final _Booking item;
  final VoidCallback showReport;

  @override
  Widget build(BuildContext context) {
    final days = item.payment['fullDueDays'];
    final amount = item.rent - (item.verified ? item.deposit : 0);
    final title = item.disputed
        ? 'Payment under review'
        : item.reported
            ? 'Waiting for payment verification'
            : item.needsAdvance
                ? 'Pay the advance'
                : item.verified
                    ? 'Balance to arrange with the hall'
                    : 'Arrange payment with the hall';
    return _Section(title, [
      if (!item.reported && !item.disputed)
        Text(hallMoney(item.needsAdvance ? item.deposit : amount),
            style: Theme.of(context).textTheme.titleLarge),
      if (item.advance['reportedAt'] != null)
        Text('Reported ${_deadline(item.advance['reportedAt'])}'),
      if (!item.needsAdvance && !item.reported && days is int && amount > 0)
        Text(
            'Full payment due ${_date(item.start.subtract(Duration(days: days)))}'),
      if (item.advance['reportStatus'] == 'REJECTED')
        const Text(
            'The hall rejected the last payment report. Check the details before submitting another report.'),
      const Text(
          'Payments are made directly to the hall. Only report money you have already paid.'),
      _Contact(item),
      if (item.advance['id'] != null)
        FilledButton(
            onPressed: showReport,
            child: Text(item.needsAdvance && !item.disputed
                ? 'Report advance paid'
                : 'Payment reports & receipts')),
    ]);
  }
}

class _EventInformation extends StatelessWidget {
  const _EventInformation(this.item);
  final _Booking item;

  @override
  Widget build(BuildContext context) {
    final request = item.request;
    return _Section('Event details', [
      HallFact('Event', item.event),
      HallFact('Date', _date(item.start)),
      HallFact('Time', item.time),
      HallFact('Guests', '${item.plan['guestCount']}'),
      HallFact('Package', item.option),
      if (request['withAc'] == true && request['acUsage'] != null)
        _Notice(request['acUsage'] == 'full'
            ? 'AC for the full slot'
            : 'AC for ${request['acHours']} hours${request['acTiming'] == 'fixed' ? ' · ${request['acFrom']} – ${request['acTo']}' : ''}'),
    ]);
  }
}

class _PaymentSummary extends StatelessWidget {
  const _PaymentSummary(this.item);
  final _Booking item;
  @override
  Widget build(BuildContext context) {
    final original = item.history && !item.confirmed;
    return _Section(original ? 'Original booking amount' : 'Payment summary', [
      HallFact('Hall rent · GST incl.', hallMoney(item.rent)),
      if (item.advance.isNotEmpty || item.payment.isNotEmpty) ...[
        HallFact(
            original
                ? 'Original advance'
                : item.verified
                    ? 'Advance confirmed'
                    : item.reported
                        ? 'Advance reported'
                        : 'Required advance',
            hallMoney(item.deposit)),
        if (!original)
          HallFact(
              'Balance after advance', hallMoney(item.rent - item.deposit)),
      ],
      if (item.paid) const _Notice('Full payment confirmed.'),
      if (item.stage == _Stage.cancelled)
        const Text('Arrange any agreed refund directly with the hall.'),
    ]);
  }
}

class _VenueSnapshot extends StatelessWidget {
  const _VenueSnapshot(this.venue);
  final Map venue;
  @override
  Widget build(BuildContext context) {
    final amenities = (venue['amenities'] as List? ?? const [])
        .whereType<String>()
        .join(' · ');
    return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: HallPanel(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Hall details at time of request'),
              expandedAlignment: Alignment.centerLeft,
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              childrenPadding: const EdgeInsets.only(bottom: 14),
              children: [
                if (venue['seat'] != null)
                  HallFact('Seating capacity', '${venue['seat']} guests'),
                if (venue['dine'] != null)
                  HallFact('Dining capacity', '${venue['dine']} guests'),
                if (amenities.isNotEmpty) Text(amenities),
                const Text(
                    'Contact the hall to confirm any changes to amenities.'),
              ]),
        ));
  }
}

/// Check the original package before proposing a date. The request does not
/// move the reservation or release the confirmed slot.
class _RescheduleScreen extends ConsumerStatefulWidget {
  const _RescheduleScreen(this.item);
  final _Booking item;

  @override
  ConsumerState<_RescheduleScreen> createState() => _RescheduleState();
}

class _RescheduleState extends ConsumerState<_RescheduleScreen> {
  DateTime? _day;
  String? _issue;
  num? _price;
  bool _checking = false;

  Future<void> _pick() async {
    final item = widget.item;
    final today = HallCustomerModel.today();
    final date = await showGxCalendar(
      context,
      title: 'Requested date',
      firstDate: today,
      lastDate: DateTime(today.year + 3, today.month, today.day),
      blockedDays: {
        DateTime(item.start.year, item.start.month, item.start.day)
      },
      initialDate: _day ?? today,
      accent: hallGreen,
      accentGradient: const [hallGreen, hallGreen],
    );
    if (!mounted || date == null) return;
    setState(() {
      _day = date;
      _checking = true;
      _price = null;
      _issue = null;
    });
    try {
      final detail = await ref.read(eventsRepositoryProvider).hallDetails(
          item.request['hallId'],
          DateFormat('yyyy-MM-dd', 'en_US').format(date));
      if (!mounted) return;
      final issue = HallCustomerModel.eligibilityIssue(detail,
          date: date, guests: item.plan['guestCount'], event: item.event);
      final slot = HallCustomerModel.availableSlots(detail,
              ac: item.request['withAc'] == true ? 'ac' : 'noac')
          .where((s) =>
              (item.request['slotId'] == null
                  ? s['label'] == item.request['slot']
                  : s['slotId'] == item.request['slotId']) &&
              (item.request['withAc'] != true ||
                  const ['acUsage', 'acHours', 'acTiming', 'acFrom', 'acTo']
                      .every((key) =>
                          item.request[key] == null ||
                          item.request[key] == s[key])) &&
              _clock(_ist(s['start'])) == _clock(item.start) &&
              _clock(_ist(s['end'])) == _clock(item.end))
          .firstOrNull;
      _issue = issue ??
          (slot == null
              ? 'The same time and package are unavailable on this date.'
              : null);
      _price = slot?['price'];
    } catch (error) {
      _issue = apiErrorMessage(error);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final rules =
        (item.request['rescheduleRules'] as List? ?? const []).whereType<Map>();
    final today = HallCustomerModel.today();
    final days = DateTime.utc(item.start.year, item.start.month, item.start.day)
        .difference(DateTime.utc(today.year, today.month, today.day))
        .inDays;
    final tier = rules
        .where((r) =>
            r['minDaysBeforeEvent'] is int &&
            days >= r['minDaysBeforeEvent'] &&
            (r['maxDaysBeforeEvent'] == null ||
                (r['maxDaysBeforeEvent'] is int &&
                    days <= r['maxDaysBeforeEvent'])))
        .firstOrNull;
    return HallPage(
        title: 'Reschedule booking',
        body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            children: [
              _Section(item.hall, [
                HallFact('Current date', _date(item.start)),
                HallFact('Time & package', '${item.time} · ${item.option}'),
              ]),
              _Section('Choose a new date', [
                OutlinedButton.icon(
                    onPressed: _checking ? null : _pick,
                    icon: const Icon(Icons.calendar_today_outlined),
                    label:
                        Text(_day == null ? 'Requested date' : _date(_day!))),
                if (_checking)
                  const LinearProgressIndicator()
                else if (_issue != null)
                  _Notice(_issue!, attention: true)
                else if (_price != null)
                  _Notice(
                      'The same time is available. Current hall rent is ${hallMoney(_price!)}.'),
                if (tier != null)
                  Text(
                      'The rescheduling policy lists a ${tier['deductionPercent']}% deduction for a change requested today.'),
                const Text(
                    'Your original date stays confirmed. The new date is not reserved until you agree on the change with the hall.'),
                if (_price != null && _issue == null)
                  FilledButton(
                      onPressed: () => Navigator.pop(context, _day),
                      child: const Text('Send reschedule request')),
                if (item.quote['vendorPhone'] != null) _Contact(item),
              ]),
              if (rules.isNotEmpty)
                Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _policy(item, true)),
            ]));
  }
}
