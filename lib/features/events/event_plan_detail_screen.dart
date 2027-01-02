import '../../shared/widgets/module_route.dart';
import '../../shared/widgets/business_workspace.dart';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../repositories/events_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_text_field.dart';
import '../../theme.dart';
import 'decoration_customer_model.dart' show decorRequirements;
import 'makeup_customer_model.dart' show makeupRequestDate, makeupRequirements;
import 'makeup_customer_review.dart';
import 'event_quote_milestones.dart';
import 'photography_discussion.dart';
import '../business/business_unit_dashboard.dart';

class EventPlanDetailScreen extends ConsumerStatefulWidget {
  const EventPlanDetailScreen({super.key, required this.planId, this.business});
  final String planId;
  final Business? business;
  @override
  ConsumerState<EventPlanDetailScreen> createState() =>
      _EventPlanDetailScreenState();
}

class _EventPlanDetailScreenState extends ConsumerState<EventPlanDetailScreen> {
  Map<String, dynamic>? _plan;
  bool _vendorAccessDenied = false;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final plan =
          await ref.read(eventsRepositoryProvider).detail(widget.planId);
      if (mounted) {
        setState(() {
          _plan = plan;
          _vendorAccessDenied = false;
          _error = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      final body = e is DioException ? e.response?.data : null;
      setState(() {
        _vendorAccessDenied = body is Map &&
            body['code'] == 'ACCESS_RESTRICTED' && body['scope'] == 'business';
        _error = eventError(e);
      });
    }
  }

  Future<void> _mutate(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
      await _refresh();
    } catch (e) {
      if (mounted) showGxSnack(context, eventError(e));
      await _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                title: Text(title),
                content: SingleChildScrollView(child: Text(message)),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Go back')),
                  TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Confirm'))
                ],
              )) ??
      false;

  Future<void> _action(Map<String, dynamic> quote, String action, String title,
      String message) async {
    if (_busy || !await _confirm(title, message) || !mounted) return;
    await _mutate(() => ref.read(eventsRepositoryProvider).action(
        quote['id'] as String, action, {'updatedAt': quote['updatedAt']}));
  }

  Future<void> _offer(String service,
      {Map<Object?, Object?>? hallEnquiry}) async {
    final business = widget.business;
    if (_busy || business == null) return;
    final result = await composeEventQuote(
        context, service, _plan?['serviceRequest'] as Map?);
    if (result == null || !mounted) return;
    await _mutate(
        () => ref.read(eventsRepositoryProvider).offer(widget.planId, {
              ...result,
              'businessId': business.id,
              'serviceType': service,
              if (hallEnquiry != null) ...{
                'hallEnquiryId': hallEnquiry['id'],
                'hallId': hallEnquiry['assignedHallId'],
              },
            }));
  }

  Future<void> _requestCancellation(Map<String, dynamic> quote) async {
    final result = await Navigator.push<Map<String, dynamic>>(
        context,
        MaterialPageRoute(
            builder: (_) => BusinessWorkspace(
                  enabled: widget.business != null,
                  builder: (_) => EventCancellationForm(
                    total: num.tryParse('${quote['amount']}') ?? 0,
                  ),
                )));
    if (result == null || !mounted) return;
    await _mutate(() => ref.read(eventsRepositoryProvider).action(
        quote['id'] as String,
        'request-cancel',
        {...result, 'updatedAt': quote['updatedAt']}));
  }

  Widget _button(String label, VoidCallback action) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: GxButton(
          label: label,
          filled: false,
          accent: GixbeeTheme.accentPink,
          onTap: _busy ? null : action));

  Future<void> _reviewMakeup(String quoteId) async {
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => MakeupReviewSheet(quoteId: quoteId),
    );
    if (sent == true && mounted) {
      showGxSnack(context, 'Thank you for reviewing this studio.');
      await _refresh();
    }
  }

  Widget _quote(Map<String, dynamic> quote, bool customer) {
    final status = quote['status'] as String;
    final offered = status == 'OFFERED' && quote['expired'] != true;
    final requestedByMe = quote['cancellationRequestedByMe'] == true;
    final myPayment =
        quote[customer ? 'customerPaidAt' : 'vendorReceivedAt'] != null;
    final myCompletion =
        quote[customer ? 'customerCompletedAt' : 'vendorCompletedAt'] != null;
    final myRefund =
        quote[customer ? 'customerRefundReceivedAt' : 'vendorRefundSentAt'] !=
            null;
    final label = eventServices[quote['serviceType']] ?? quote['serviceType'];
    final price = eventMoney(quote['amount']);
    const labels = {
      'OFFERED': 'Quote available',
      'DECLINED': 'Declined / withdrawn',
      'EXPIRED': 'Expired',
      'CONFIRMED': 'Confirmed',
      'COMPLETED': 'Completed',
      'CANCEL_REQUESTED': 'Cancellation awaiting agreement',
      'CANCELLED': 'Cancelled'
    };
    return Card(
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$label · ${quote['businessName']}',
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text('$price total',
                style: TextStyle(
                    fontSize: 21,
                    color: context.gx.ink,
                    fontWeight: FontWeight.w800)),
            Text(quote['expired'] == true
                ? 'Quote expired'
                : labels[status] ?? status),
            if (offered) Text('Valid until ${eventDate(quote['expiresAt'])}'),
            if (customer && status == 'COMPLETED' && quote['serviceType'] == 'MAKEUP') ...[
              if (quote['makeupReview'] case final Map review)
                Text('Your rating: ${review['stars']}/5')
              else if (quote['canReviewMakeup'] == true)
                _button('Review this studio', () => _reviewMakeup(quote['id'])),
            ],
            const SizedBox(height: 12),
            const Text('Included',
                style: TextStyle(fontWeight: FontWeight.w700)),
            Text('${quote['inclusions']}'),
            const SizedBox(height: 10),
            const Text('Cancellation terms',
                style: TextStyle(fontWeight: FontWeight.w700)),
            Text('${quote['cancellationTerms']}'),
            if (customer && quote['vendorPhone'] != null) ...[
              const SizedBox(height: 12),
              SelectableText('Vendor contact: ${quote['vendorPhone']}'),
            ],
            if (offered) ...[
              if (customer)
                _button(
                    'Accept quote · $price',
                    () => _action(quote, 'accept', 'Confirm this vendor?',
                        '$label from ${quote['businessName']}\nTotal: $price\n\nIncluded: ${quote['inclusions']}\n\nCancellation: ${quote['cancellationTerms']}\n\nThis confirms the service for your event schedule. Arrange payment directly with the vendor.')),
              _button(
                  customer ? 'Decline quote' : 'Withdraw quote',
                  () => _action(
                      quote,
                      'decline',
                      customer ? 'Decline this quote?' : 'Withdraw this quote?',
                      'This quote will no longer be available for confirmation.')),
            ],
            if (status == 'CONFIRMED' || status == 'COMPLETED') ...[
              const Divider(height: 28),
              EventQuoteMilestones(
                key: ValueKey('milestones-${quote['id']}'),
                quoteId: quote['id'] as String,
                customer: customer,
                status: status,
                 service: quote['serviceType']?.toString() ?? '',
                onChanged: () {
                  _refresh();
                },
              ),
              const SizedBox(height: 12),
              const Text('Direct payment',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              Text(
                  'Customer: ${quote['customerPaidAt'] == null ? 'payment not acknowledged' : 'marked paid'}'),
              Text(
                  'Vendor: ${quote['vendorReceivedAt'] == null ? 'receipt not acknowledged' : 'confirmed receipt'}'),
              const SizedBox(height: 10),
              Text(
                  'Service completed: customer ${quote['customerCompletedAt'] == null ? 'pending' : 'confirmed'}, '
                  'vendor ${quote['vendorCompletedAt'] == null ? 'pending' : 'confirmed'}'),
              if (status == 'CONFIRMED') ...[
                if (!myPayment)
                  _button(
                      customer
                          ? 'I paid the full amount'
                          : 'I received the full amount',
                      () => _action(
                          quote,
                          'payment',
                          'Confirm direct payment?',
                          customer
                              ? 'Confirm only after you have paid $price directly to the vendor. This button records your acknowledgement; it does not transfer money.'
                              : 'Confirm only after you have received $price from the customer. This records your acknowledgement.')),
                if (!myCompletion &&
                    !(DateTime.tryParse('${_plan!['startTime']}')
                            ?.isAfter(DateTime.now()) ??
                        true))
                  _button(
                      'Confirm service completed',
                      () => _action(quote, 'complete', 'Service completed?',
                          'Confirm that the agreed $label service has been delivered. The booking closes when both parties confirm service completion and full payment.')),
                _button(
                    'Request cancellation', () => _requestCancellation(quote)),
              ],
            ],
            if (status == 'CANCEL_REQUESTED' || status == 'CANCELLED') ...[
              const Divider(height: 28),
              Text('Reason: ${quote['cancellationReason']}'),
              Text(
                  'Proposed refund: ${eventMoney(quote['cancellationRefund'])}'),
              if (status == 'CANCEL_REQUESTED') ...[
                Text(requestedByMe
                    ? 'Waiting for the other participant. The booking remains reserved.'
                    : 'Review the proposal. The booking remains reserved until cancellation is accepted.'),
                if (!requestedByMe) ...[
                  _button(
                      'Accept cancellation',
                      () => _action(
                          quote,
                          'accept-cancel',
                          'Accept cancellation?',
                          'The service will be cancelled. Agreed refund: ${eventMoney(quote['cancellationRefund'])}, paid directly by the vendor to the customer.')),
                  _button(
                      'Keep booking confirmed',
                      () => _action(
                          quote,
                          'reject-cancel',
                          'Reject cancellation proposal?',
                          'The booking returns to confirmed. Contact the other participant to agree on the next step.')),
                ],
              ],
              if (status == 'CANCELLED' &&
                  (num.tryParse('${quote['cancellationRefund']}') ?? 0) >
                      0) ...[
                Text(
                    'Refund sent: ${quote['vendorRefundSentAt'] == null ? 'pending' : 'acknowledged'}'),
                Text(
                    'Refund received: ${quote['customerRefundReceivedAt'] == null ? 'pending' : 'acknowledged'}'),
                if (!myRefund)
                  _button(
                      customer ? 'I received the refund' : 'I sent the refund',
                      () => _action(quote, 'refund', 'Confirm refund?',
                          'Confirm only after ${customer ? 'receiving' : 'sending'} ${eventMoney(quote['cancellationRefund'])} directly. This button does not transfer money.')),
              ],
            ],
          ]),
        ));
  }

  @override
  Widget build(BuildContext context) {
    if (_vendorAccessDenied || widget.business != null || _plan?['isCustomer'] == false) {
      ref.listen(userAccessProvider.select((s) => s.allows('business')),
          (_, allowed) {
        if (allowed) _refresh();
      });
      if (!ref.watch(userAccessProvider.select((s) => s.allows('business')))) {
        return const RestrictedAccessScreen(scope: 'business');
      }
    }
    return BusinessWorkspace(
        enabled: widget.business != null, builder: _buildWorkspace);
  }

  Widget _buildWorkspace(BuildContext context) {
    final plan = _plan;
    final customer = plan?['isCustomer'] == true;
    final quotes = (plan?['quotes'] as List? ?? [])
        .map((q) => Map<String, dynamic>.from(q as Map))
        .where((q) =>
            customer ||
            widget.business == null ||
            q['businessId'] == widget.business!.id)
        .toList();
    final services =
        (plan?['services'] as List? ?? []).map((s) => s.toString()).toList();
    final request = plan?['serviceRequest'] as Map?;
    final makeupDay = makeupRequestDate(request);
    final declined = plan?['makeupDeclined'] == true ||
        plan?['photographyDeclined'] == true;
    final deadline = plan?[makeupDay == null ? 'startTime' : 'endTime'];
    final discussion = plan?['photographyDiscussion'] as Map?;
    final active = plan != null &&
        !declined &&
        plan['cancelledAt'] == null &&
        (DateTime.tryParse('$deadline')?.isAfter(DateTime.now()) ??
            false);
    final business = widget.business;
    final supported = {
      ...?business?.eventServices,
      if (business?.serviceType != null) business!.serviceType!
    };
    final hallEnquiry = (plan?['hallEnquiries'] as List? ?? [])
        .whereType<Map>()
        .where((item) => item['businessId'] == business?.id)
        .firstOrNull;
    final canQuoteHall = hallEnquiry == null ||
        (hallEnquiry['assignedHallId'] != null &&
            const ['ASSIGNED', 'QUOTE_OFFERED']
                .contains(hallEnquiry['status']));
    final hallStart = hallEnquiry?['proposedStartAt'];
    final hallEnd = hallEnquiry?['proposedEndAt'];
    final hallName = hallEnquiry?['hallName'];
    final reschedule = request?['rescheduleRequest'];
    final requestedDay = active &&
            plan['isCustomer'] == false &&
            request?['kind'] == 'HALL' &&
            reschedule is Map &&
            quotes.any((q) => q['serviceType'] == 'HALL' && q['status'] == 'CONFIRMED')
        ? DateFormat('yyyy-MM-dd', 'en_US').tryParseStrict('${reschedule['date']}')
        : null;
    return Scaffold(
      appBar: AppBar(
          title: Text(plan?['eventType']?.toString() ?? 'Event'),
          actions: [
            IconButton(
                onPressed: _busy ? null : _refresh,
                icon: const Icon(Icons.refresh))
          ]),
      body: plan == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!),
                      TextButton(
                          onPressed: _refresh, child: const Text('Try again'))
                    ]))
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(padding: const EdgeInsets.all(20), children: [
                if (_busy) const LinearProgressIndicator(),
                if (_error != null)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(_error!)),
                Text(makeupDay ??
                    '${eventDate(plan['startTime'])} – ${eventDate(plan['endTime'])}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text('${eventGuests(plan['guestCount'])} · ${plan['location']}'),
                if (request != null) ...[
                  const SizedBox(height: 12),
                  if (request['providerName'] case final String name)
                    Text(name),
                  if (request['kind'] == 'HALL')
                    Text(
                        '${request['hallName']} · ${request['slot']} · ${request['withAc'] == true ? 'With AC' : 'Without AC'}')
                  else
                    for (final line
                        in (request['items'] as List? ?? []).whereType<Map>())
                      Text(
                          '${line['item']['name']} · ${eventMoney(line['unitPrice'])}${request['kind'] == 'CATERING' ? ' / plate' : ''}'),
                  Text('Requested estimate ${eventMoney(request['estimate'])}'),
                  for (final requirement
                      in decorRequirements(request, plan['notes'] ?? ''))
                    Text(requirement),
                  if (makeupRequirements(request) case final requirements?)
                    Text('Requirements: $requirements'),
                ],
                if (plan['cancelledAt'] != null) const Text('Event cancelled'),
                if (discussion != null)
                  _button(
                    customer ? 'Message photographer' : 'Message customer',
                    () => openPhotographyDiscussion(
                      context,
                      discussion,
                      fallbackName: customer ? 'Photographer' : 'Customer',
                    ),
                  ),
                if ('${plan['notes'] ?? ''}'.isNotEmpty)
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text('${plan['notes']}')),
                if (requestedDay != null)
                  Container(
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: businessAccent(context).withValues(alpha: .09),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.event_repeat_outlined, color: businessAccent(context), size: 20),
                      const SizedBox(width: 8),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Pending date change · ${DateFormat('d MMM yyyy', 'en_US').format(requestedDay)}',
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        const Text('The current booking is still active. Contact the customer to discuss the requested date.'),
                      ])),
                    ]),
                  ),
                if (!customer && plan['customerContact'] is Map) ...[
                  const SizedBox(height: 12),
                  SelectableText(
                      'Customer: ${plan['customerContact']['name'] ?? ''}\n${plan['customerContact']['phoneNumber'] ?? ''}'),
                ],
                const SizedBox(height: 16),
                Wrap(
                    spacing: 8,
                    children: services
                        .map((s) => Chip(label: Text(eventServices[s] ?? s)))
                        .toList()),
                if (customer)
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text('${quotes.where((q) => [
                                'CONFIRMED',
                                'COMPLETED'
                              ].contains(q['status'])).length}/${services.length} services confirmed. '
                          'Each service has its own vendor, price and cancellation terms.')),
                if (!customer && business != null && active) ...[
                  if (hallStart != null && hallEnd != null)
                    Text(
                        'Assigned hall slot: ${eventDate(hallStart)} – ${eventDate(hallEnd)}'),
                  const SizedBox(height: 12),
                  const Text('Send or update a quote',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  for (final service in services.where(supported.contains))
                    if (!quotes.any((q) =>
                        q['serviceType'] == service &&
                        [
                          'CONFIRMED',
                          'COMPLETED',
                          'CANCEL_REQUESTED',
                          'CANCELLED'
                        ].contains(q['status'])))
                      if (service == 'HALL' && !canQuoteHall)
                        const Text(
                            'Open Hall enquiries to review and assign a hall before quoting.')
                      else
                        _button(
                          service == 'HALL' && hallName is String
                              ? 'Quote for $hallName'
                              : 'Quote for ${eventServices[service] ?? service}',
                          () => _offer(service,
                              hallEnquiry:
                                  service == 'HALL' ? hallEnquiry : null),
                        ),
                ],
                if (!customer && business == null && active)
                  _button(
                      'Open my business to send a quote',
                      () => Navigator.push(
                          context,
                          ModuleRoute.business(
                              builder: (_) => const BusinessUnitDashboard()))),
                const SizedBox(height: 20),
                Text(
                    customer
                        ? 'Vendor quotes and bookings'
                        : 'Your quotes and bookings',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                if (declined)
                  const Text('The studio declined this request.')
                else if (quotes.isEmpty && makeupDay != null && active)
                  const Text('Waiting for the studio to send a quote.')
                else if (quotes.isEmpty && makeupDay != null)
                  const Text('This request is closed.')
                else if (quotes.isEmpty)
                  const Text(
                      'No quotes yet. Matching businesses can review the enquiry and send their price and terms.'),
                ...quotes.map((q) => _quote(q, customer)),
                if (customer &&
                    !declined &&
                    (makeupDay == null || active) &&
                    plan['cancelledAt'] == null &&
                    !quotes.any((q) => [
                          'CONFIRMED',
                          'COMPLETED',
                          'CANCEL_REQUESTED'
                        ].contains(q['status'])))
                  _button('Cancel event enquiry', () async {
                    if (await _confirm('Cancel this event enquiry?',
                            'Open quotes will be closed. Previously agreed refunds remain recorded.') &&
                        mounted) {
                      await _mutate(() => ref
                          .read(eventsRepositoryProvider)
                          .cancel(widget.planId));
                    }
                  }),
              ])),
    );
  }
}

Future<Map<String, dynamic>?> composeEventQuote(
    BuildContext context, String service, Map? request) =>
    Navigator.push<Map<String, dynamic>>(
        context,
        ModuleRoute.business(
            builder: (_) => BusinessWorkspace(
                  builder: (_) => _QuoteForm(service: service, request: request),
                )));

class _QuoteForm extends StatefulWidget {
  const _QuoteForm({required this.service, this.request});
  final String service;
  final Map? request;
  @override
  State<_QuoteForm> createState() => _QuoteFormState();
}

class _QuoteFormState extends State<_QuoteForm> {
  final _key = GlobalKey<FormState>();
  late final _price = TextEditingController(
      text: widget.request?['estimate']?.toString() ?? '');
  late final _scope = TextEditingController(
      text: widget.service == 'HALL'
          ? (widget.request?['hallName']?.toString() ?? '')
          : ((widget.request?['items'] as List?) ?? [])
              .whereType<Map>()
              .map((line) => line['item']['name'])
              .join(', '));
  final _terms = TextEditingController();
  @override
  void dispose() {
    _price.dispose();
    _scope.dispose();
    _terms.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Quote · ${eventServices[widget.service]}')),
        body: Form(
            key: _key,
            child: ListView(padding: const EdgeInsets.all(20), children: [
              if (makeupRequestDate(widget.request) case final day?) ...[
                Text('Makeup on $day. Include all applicable charges. Your quote expires in 24 hours or at the end of that day (IST), whichever comes first. Updating replaces your previous open quote.'),
                if (makeupRequirements(widget.request) case final requirements?)
                  Text('Requirements: $requirements'),
              ] else
                const Text(
                    'Quote for the full event schedule and guest count. Include all applicable charges. Quotes expire after 24 hours or when the event starts, whichever is earlier. Updating replaces your previous open quote.'),
              const SizedBox(height: 20),
              GxTextField(
                  controller: _price,
                  label: 'Total price (₹)',
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  validator: (v) {
                    final n = double.tryParse(v ?? '');
                    return n == null || !n.isFinite || n <= 0 || n > 999999999
                        ? 'Enter a valid positive total'
                        : null;
                  }),
              const SizedBox(height: 16),
              GxTextField(
                  controller: _scope,
                  label: 'Everything included',
                  maxLines: 5,
                  maxLength: 5000,
                  validator: (v) => v == null || v.trim().isEmpty
                      ? 'Describe the service, capacity and inclusions'
                      : null),
              const SizedBox(height: 16),
              GxTextField(
                  controller: _terms,
                  label: 'Payment and cancellation terms',
                  maxLines: 5,
                  maxLength: 5000,
                  hint:
                      'Payment timing, cancellation deadlines and refund conditions',
                  validator: (v) => v == null || v.trim().isEmpty
                      ? 'Provide payment and cancellation terms'
                      : null),
              const SizedBox(height: 24),
              GxButton(
                  label: 'Send quote',
                  onTap: () {
                    if (_key.currentState!.validate()) {
                      Navigator.pop(context, <String, dynamic>{
                        'amount': double.parse(_price.text),
                        'inclusions': _scope.text.trim(),
                        'cancellationTerms': _terms.text.trim()
                      });
                    }
                  }),
            ])),
      );
}

class EventCancellationForm extends StatefulWidget {
  const EventCancellationForm({super.key, required this.total});
  final num total;
  @override
  State<EventCancellationForm> createState() => _CancellationFormState();
}

class _CancellationFormState extends State<EventCancellationForm> {
  final _key = GlobalKey<FormState>();
  final _reason = TextEditingController();
  final _refund = TextEditingController(text: '0');
  @override
  void dispose() {
    _reason.dispose();
    _refund.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Request cancellation')),
        body: Form(
            key: _key,
            child: ListView(padding: const EdgeInsets.all(20), children: [
              const Text(
                  'Use the agreed cancellation terms. The other participant must accept the proposal. The booking stays confirmed until agreement, and any refund is paid directly by the vendor.'),
              const SizedBox(height: 20),
              GxTextField(
                  controller: _reason,
                  label: 'Reason',
                  maxLines: 4,
                  maxLength: 2000,
                  validator: (v) => v == null || v.trim().isEmpty
                      ? 'Enter a cancellation reason'
                      : null),
              const SizedBox(height: 16),
              GxTextField(
                  controller: _refund,
                  label: 'Proposed refund to customer (₹)',
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  validator: (v) {
                    final n = double.tryParse(v ?? '');
                    return n == null || !n.isFinite || n < 0 || n > widget.total
                        ? 'Enter a refund from ₹0 to ${eventMoney(widget.total)}'
                        : null;
                  }),
              const SizedBox(height: 24),
              GxButton(
                  label: 'Send cancellation proposal',
                  onTap: () {
                    if (_key.currentState!.validate()) {
                      Navigator.pop(context, <String, dynamic>{
                        'reason': _reason.text.trim(),
                        'refundAmount': double.parse(_refund.text)
                      });
                    }
                  }),
            ])),
      );
}
