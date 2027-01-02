import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../repositories/auth_repository.dart';
import '../../repositories/events_repository.dart';
import 'event_plan_create_screen.dart';
import 'hall_bookings_screen.dart';
import 'hall_customer_flow_screen.dart';
import 'hall_customer_model.dart';
import 'hall_customer_ui.dart';

/// Hall customer review from the reference HTML: shows the exact selected slot,
/// price and advance terms before an enquiry is submitted. No payment occurs here.
class HallBookingReviewScreen extends ConsumerStatefulWidget {
  const HallBookingReviewScreen({
    super.key,
    required this.hall,
    required this.selection,
    required this.eventType,
    required this.eventDate,
    required this.guests,
    this.slot,
    this.fromResults = false,
  });

  final Map<String, dynamic> hall;
  final EventServiceSelection selection;
  final String eventType;
  final DateTime eventDate;
  final int guests;
  final Map<String, dynamic>? slot;
  final bool fromResults;

  @override
  ConsumerState<HallBookingReviewScreen> createState() =>
      _HallBookingReviewScreenState();
}

class _HallBookingReviewScreenState
    extends ConsumerState<HallBookingReviewScreen> {
  final _requestId = const Uuid().v4();
  late final _notes =
      TextEditingController(text: widget.selection.requirements);
  late final _area = TextEditingController(
      text: widget.selection.address ?? widget.hall['location']?.toString());
  late final bool _needsArea = _area.text.trim().isEmpty;
  bool _sending = false;
  bool _acknowledged = false;
  bool _stale = false;

  Map get _package => widget.hall['package'] as Map? ?? const {};
  Map get _payment => _package['payment'] as Map? ?? const {};
  int get _rent =>
      (widget.selection.request['expectedEstimate'] as num?)?.round() ?? 0;
  int get _advance {
    final raw = ['percent', 'pct'].contains(_payment['advanceType'])
        ? _rent * (_payment['advancePct'] as num? ?? 0) / 100
        : _payment['advanceFixed'] as num? ?? 0;
    return raw.round().clamp(0, _rent);
  }

  @override
  void dispose() {
    _area.dispose();
    _notes.dispose();
    super.dispose();
  }

  bool _stillAvailable(Map<String, dynamic> fresh) {
    final selected = widget.selection;
    if (fresh['businessId'] != selected.businessId ||
        fresh['hallId'] != selected.request['hallId'] ||
        (fresh['cityId'] != null && fresh['cityId'] != selected.cityId) ||
        HallCustomerModel.eligibilityIssue(fresh,
                date: widget.eventDate,
                guests: widget.guests,
                event: widget.eventType) !=
            null) {
      return false;
    }
    // Compare the terms actually presented, ignoring unrelated catalogue edits.
    final latest = fresh['package'] as Map? ?? const {};
    for (final field in const [
      'payment',
      'prices',
      'deductionBasis',
      'cancelRules',
      'rescheduleRules',
      'cancelPolicyNote',
      'reschedulePolicyNote'
    ]) {
      if (jsonEncode(_package[field]) != jsonEncode(latest[field])) {
        return false;
      }
    }
    return HallCustomerModel.availableSlots(fresh).any((row) =>
        row['slotId'] == selected.request['slotId'] &&
        row['withAc'] == selected.request['withAc'] &&
        row['price'] == _rent &&
        DateTime.parse(row['start']).isAtSameMomentAs(selected.start!) &&
        DateTime.parse(row['end']).isAtSameMomentAs(selected.end!) &&
        (widget.slot == null ||
            !['acHours', 'acUsage', 'acTiming', 'acFrom', 'acTo']
                .any((key) => row[key] != widget.slot![key])));
  }

  Future<void> _send() async {
    if (_sending || _stale) return;
    final from = widget.selection.start, to = widget.selection.end;
    final venue = _area.text.trim();
    if (from == null ||
        to == null ||
        !from.isAfter(DateTime.now()) ||
        !to.isAfter(from) ||
        to.difference(from) > const Duration(days: 14) ||
        venue.isEmpty ||
        venue.length > 2000 ||
        _notes.text.length > 5000) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Choose a future slot, valid venue and request notes.')));
      return;
    }
    setState(() => _sending = true);
    try {
      final repo = ref.read(eventsRepositoryProvider);
      final fresh = await repo.hallDetails(
          widget.selection.request['hallId'] as String,
          DateFormat('yyyy-MM-dd', 'en_US').format(widget.eventDate));
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (!_stillAvailable(fresh)) {
        setState(() => _stale = true);
        return;
      }
      final response = await repo.create({
        'clientRequestId': _requestId,
        'targetBusinessId': widget.selection.businessId,
        'cityId': widget.selection.cityId,
        'eventType': widget.eventType,
        'guestCount': widget.guests,
        'location': venue,
        'notes': _notes.text.trim(),
        'startTime': from.toUtc().toIso8601String(),
        'endTime': to.toUtc().toIso8601String(),
        'services': const ['HALL'],
        'serviceRequest': widget.selection.request,
      });
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final success = MaterialPageRoute<void>(
          builder: (_) => _HallRequestSentScreen(
              planId: response['id'] as String,
              hall: widget.hall,
              date: widget.eventDate,
              fromResults: widget.fromResults,
              event: widget.eventType));
      final nav = Navigator.of(context);
      if (widget.fromResults) {
        nav.pushAndRemoveUntil(
            success, (r) => r.settings.name == '/halls/results' || r.isFirst);
      } else {
        nav.pushReplacement(success);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(eventError(e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider).asData?.value;
    final slot = widget.slot ??
        {
          'start': widget.selection.start?.toIso8601String(),
          'end': widget.selection.end?.toIso8601String(),
          'withAc': widget.selection.request['withAc'],
        };
    final ac = slot['withAc'] == true;
    final dueDays = _payment['fullDueDays'] as int?;
    final base = slot['basePrice'] as num? ?? _rent;
    final label = slot['label']?.toString() ?? '';
    void back() => Navigator.maybePop(context);
    return PopScope(
        canPop: !_sending,
        child: HallPage(
          title: 'Review booking',
          footer: Column(mainAxisSize: MainAxisSize.min, children: [
            if (!_stale && _advance > 0)
              CheckboxListTile(
                title: Text(
                    'I understand the ${hallMoney(_advance)} advance is payable directly to the hall after confirmation.',
                    style: const TextStyle(fontSize: 13)),
                value: _acknowledged,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: _sending
                    ? null
                    : (value) => setState(() => _acknowledged = value == true),
              ),
            HallFooter(
              label: _sending
                  ? 'Sending…'
                  : _stale
                      ? 'Review available packages'
                      : 'Send booking request',
              onPressed: _sending || (!_acknowledged && _advance > 0 && !_stale)
                  ? null
                  : _stale
                      ? back
                      : _send,
              summary: _stale
                  ? const Text(
                      'The slot, price or terms changed. Choose your package again.',
                      style: TextStyle(color: Color(0xFFA23A14)))
                  : null,
            )
          ]),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(15, 18, 15, 24),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              const HallSteps(3),
              const SizedBox(height: 18),
              HallPanel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    HallVenueMini(widget.hall),
                    const Divider(height: 24),
                    Row(children: [
                      const Expanded(child: _Heading('Event details')),
                      TextButton(
                          onPressed: _sending ? null : back,
                          child: const Text('Change')),
                    ]),
                    HallFact('Event', widget.eventType),
                    HallFact(
                        'Date',
                        DateFormat('EEE, d MMM yyyy', 'en_US')
                            .format(widget.eventDate)),
                    HallFact(
                        label.isEmpty ? 'Time' : label, hallSlotTime(slot)),
                    HallFact('Guests', '${widget.guests}'),
                    HallFact('Package', hallOptionName(widget.hall, ac)),
                    if (ac && widget.slot != null)
                      Text(hallAcSummary(slot),
                          style:
                              const TextStyle(color: hallGreen, fontSize: 13)),
                    if (_needsArea)
                      TextField(
                          controller: _area,
                          maxLength: 2000,
                          enabled: !_sending,
                          decoration: const InputDecoration(
                              labelText: 'Event venue / area')),
                  ])),
              const SizedBox(height: 12),
              HallPanel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    const _Heading('Price & payment'),
                    const SizedBox(height: 8),
                    if (base > _rent) ...[
                      HallFact('Original price', hallMoney(base)),
                      HallFact(
                          (slot['discountPercent'] ?? 0) > 0
                              ? 'Discount (${slot['discountPercent']}%)'
                              : 'Discount',
                          '−${hallMoney(base - _rent)}'),
                    ],
                    HallFact('Hall rent · GST incl.', hallMoney(_rent)),
                    const Divider(),
                    HallFact(
                        _payment['advanceType'] == 'percent'
                            ? 'Advance (${_payment['advancePct']}%)'
                            : 'Advance to hall',
                        hallMoney(_advance)),
                    HallFact('Remaining balance', hallMoney(_rent - _advance)),
                    if (dueDays != null && _advance < _rent)
                      Text(
                          dueDays == 0
                              ? 'Balance due on the event date.'
                              : 'Balance due $dueDays days before the event.',
                          style:
                              const TextStyle(color: hallMuted, fontSize: 13)),
                  ])),
              const SizedBox(height: 12),
              HallPanel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    HallFact(
                        'Optional extra hour', hallExtraHour(_package, ac)),
                    const Text(
                        'Extra time needs hall approval. Catering and decoration are separate unless agreed with the hall.',
                        style: TextStyle(color: hallMuted, fontSize: 13)),
                  ])),
              const SizedBox(height: 12),
              for (final reschedule in [false, true]) ...[
                HallPolicyPanel(
                    package: _package,
                    reschedule: reschedule,
                    rent: _rent,
                    advance: _advance),
                const SizedBox(height: 10),
              ],
              HallPanel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    const _Heading('Your contact'),
                    if (user != null) ...[
                      if (user.name?.trim().isNotEmpty == true)
                        HallFact('Name', user.name!),
                      HallFact('Phone', user.phone),
                    ] else
                      const Text(
                          'Your registered account will be used for this request.'),
                    const SizedBox(height: 8),
                    TextField(
                        controller: _notes,
                        enabled: !_sending,
                        maxLength: 5000,
                        minLines: 1,
                        maxLines: 4,
                        decoration: const InputDecoration(
                            labelText: 'Note for the hall (optional)',
                            counterText: '')),
                  ])),
              const SizedBox(height: 12),
              const HallPanel(
                  color: hallTint,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 7,
                      children: [
                        _Heading('What happens next?'),
                        Text(
                            'Sending a request does not reserve the slot. Review the hall’s quote in Bookings before confirming. No payment is taken now.'),
                      ])),
            ],
          ),
        ));
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.title);
  final String title;
  @override
  Widget build(BuildContext context) =>
      Text(title, style: Theme.of(context).textTheme.titleMedium);
}

/// Uses the live package during review and the saved terms after sending.
class HallPolicyPanel extends StatelessWidget {
  const HallPolicyPanel(
      {super.key,
      required this.package,
      required this.reschedule,
      required this.rent,
      required this.advance});
  final Map package;
  final bool reschedule;
  final int rent, advance;

  @override
  Widget build(BuildContext context) {
    final key = reschedule ? 'reschedule' : 'cancel';
    final rows = (package['${key}Rules'] as List? ?? const []).whereType<Map>();
    final note = package['${key}PolicyNote']?.toString().trim() ?? '';
    final total = package['deductionBasis'] == 'TOTAL_QUOTE';
    final basis = total ? rent : advance;
    return HallPanel(
        padding: EdgeInsets.zero,
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          leading: Icon(
              reschedule ? Icons.event_repeat : Icons.event_busy_outlined,
              color: hallGreen),
          title: _Heading(
              reschedule ? 'Rescheduling policy' : 'Cancellation policy'),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (rows.isNotEmpty) ...[
              Text(
                  'Deductions use the ${total ? 'total quote' : 'advance'} of ${hallMoney(basis)}.'),
              for (final row in rows)
                if (row['deductionPercent'] is num)
                  HallFact(_range(row),
                      '${row['deductionPercent']}% · ${hallMoney((basis * (row['deductionPercent'] as num) / 100).round())}'),
            ],
            if (note.isNotEmpty) Text(note),
            if (rows.isEmpty && note.isEmpty)
              const Text('Confirm these terms with the hall before booking.'),
          ],
        ));
  }

  String _range(Map row) {
    final min = row['minDaysBeforeEvent'] ?? 0, max = row['maxDaysBeforeEvent'];
    if (min == 0 && max == 0) return 'Event day';
    return '${max == null ? '$min+' : min == max ? '$min' : '$min–$max'} days before';
  }
}

class _HallRequestSentScreen extends StatelessWidget {
  const _HallRequestSentScreen(
      {required this.planId,
      required this.hall,
      required this.date,
      required this.fromResults,
      required this.event});
  final String planId, event;
  final Map<String, dynamic> hall;
  final DateTime date;
  final bool fromResults;

  @override
  Widget build(BuildContext context) => HallPage(
        title: 'Request sent',
        body: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 26),
            children: [
              const CircleAvatar(
                  radius: 36,
                  backgroundColor: hallTint,
                  child: Icon(Icons.check_rounded, size: 42, color: hallGreen)),
              const SizedBox(height: 16),
              Text('Booking request sent',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              const Center(child: HallBadge('Awaiting owner response')),
              const SizedBox(height: 20),
              HallPanel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    HallVenueMini(hall),
                    const Divider(height: 24),
                    HallFact('Event', event),
                    HallFact('Date',
                        DateFormat('EEE, d MMM yyyy', 'en_US').format(date)),
                    const SizedBox(height: 10),
                    SelectableText('Request ID\n$planId',
                        style: const TextStyle(color: hallMuted, fontSize: 13)),
                  ])),
              const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                      'Your booking is pending. Review the hall’s quote in Bookings before confirming.',
                      textAlign: TextAlign.center)),
              FilledButton(
                  onPressed: () => Navigator.pushReplacement(
                      context,
                      MaterialPageRoute<void>(
                          builder: (_) =>
                              HallBookingDetailsScreen(planId: planId))),
                  child: const Text('Track this request')),
              if (fromResults)
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Back to search results')),
            ]),
      );
}
