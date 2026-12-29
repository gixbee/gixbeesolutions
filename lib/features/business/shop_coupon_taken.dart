part of 'shop_offers_screen.dart';

const _reasons = {
  'product_not_liked': 'Product not liked',
  'size_stock_unavailable': 'Size / stock unavailable',
  'other': 'Other',
};

const _claimStatus = {
  'ACTIVE': 'Claimed',
  'REDEEMED': 'Redeemed',
  'CANCELLED': 'Cancelled',
  'EXPIRED': 'Expired',
};

class _CouponTaken extends ConsumerStatefulWidget {
  const _CouponTaken(
      {required this.rows,
      required this.shop,
      required this.sub,
      required this.isOperator,
      required this.busy,
      required this.onRedeem,
      required this.onCancel});
  final List<_Record> rows;
  final Business shop;
  final ShopSubscription sub;
  final bool isOperator;
  final bool busy;
  final ValueChanged<_Record> onRedeem;
  final void Function(_Record row, String reason) onCancel;

  @override
  ConsumerState<_CouponTaken> createState() => _CouponTakenState();
}

class _CouponTakenState extends ConsumerState<_CouponTaken> {
  String? _history;
  String _status = '';
  String _scenario = '';
  String _query = '';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
        context: context,
        initialDate: _history == null ? _nowIst : DateTime.parse(_history!),
        firstDate: DateTime(2000),
        lastDate: _nowIst,
        currentDate: _nowIst);
    if (!mounted || picked == null) return;
    setState(() => _history = _day(picked) == _today ? null : _day(picked));
  }

  bool _matches(_Record row, String date) {
    if (row['serviceDate'] != date) return false;
    if (_status.isNotEmpty && row['status'] != _status) return false;
    if (_scenario.isNotEmpty && row['scenarioType'] != _scenario) return false;
    return _query.isEmpty ||
        [
          'customerName',
          'phoneLast4',
          'code'
        ].any((field) => '${row[field] ?? ''}'.toLowerCase().contains(_query));
  }

  @override
  Widget build(BuildContext context) {
    final date = _history ?? _today;
    final sub = widget.sub;
    final plan = sub.current;
    final filtered = widget.rows.where((row) => _matches(row, date)).toList();
    return _ShopList(
      name: 'taken-$date',
      rows: filtered,
      empty: 'No coupons match these filters.',
      item: (row) => _claim(row, plan),
      header: [
        if (!plan.canManageCoupons)
          _planNotice(widget.shop, sub, widget.isOperator,
              'Coupon history is read-only on ${plan.name}. Upgrade to redeem or cancel coupons.'),
        if (!widget.isOperator && plan.operatorSummary)
          ExpansionTile(
              title: const Text('Operator-wise summary'),
              subtitle: const Text('All-time coupon activity'),
              leading: const Icon(Icons.groups_outlined),
              children: [_summary()]),
        Row(children: [
          Expanded(
              child: OutlinedButton.icon(
                  onPressed: _pickDate,
                  icon: const Icon(Icons.event_outlined),
                  label: Text(_date(date)))),
          const SizedBox(width: 8),
          ChoiceChip(
              label: const Text('Today'),
              selected: _history == null,
              onSelected: (_) => setState(() => _history = null)),
        ]),
        if (_history != null) Text('History for ${_date(date)} is read-only.'),
        TextField(
            controller: _search,
            decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                labelText: 'Search coupons',
                hintText: 'Name, last 4 digits or GX code',
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.clear),
                        onPressed: () => setState(() {
                              _search.clear();
                              _query = '';
                            }))),
            onChanged: (s) => setState(() => _query = s.toLowerCase().trim())),
        Text('Status', style: Theme.of(context).textTheme.titleSmall),
        _Choices(
            options: const {'': 'All', ..._claimStatus},
            value: _status,
            select: (value) => setState(() => _status = value)),
        Text('Offer type', style: Theme.of(context).textTheme.titleSmall),
        _Choices(
            options: {
              '': 'All',
              for (final type in _Reward.values) type.id: type.short
            },
            value: _scenario,
            select: (value) => setState(() => _scenario = value)),
      ],
    );
  }

  Widget _claim(_Record row, ShopPlan plan) {
    final status = row['status'];
    final active = status == 'ACTIVE';
    final phone = '${row['phoneLast4'] ?? ''}';
    final reason = _reasons[row['cancelReason']];
    final refunded = row['coinsRefunded'] as int? ?? 0;
    final handled = row['handledBy'];
    return _ShopCard(children: [
      Wrap(spacing: 8, runSpacing: 4, children: [
        Text("${row['customerName'] ?? 'Customer'}",
            style: Theme.of(context).textTheme.titleMedium),
        if (phone.length == 4) Text('•••• $phone'),
        _Badge(_claimStatus[status] ?? 'Expired'),
      ]),
      Text("${row['code']} · Claimed ${_time(row['claimedAt'])} IST"),
      Text('${row['offerTitle']}',
          style: const TextStyle(fontWeight: FontWeight.w700)),
      for (final key in ['offerSummary', 'exclusionNote'])
        if ('${row[key] ?? ''}'.isNotEmpty) Text('${row[key]}'),
      if (status == 'CANCELLED' || status == 'REDEEMED')
        Text([
          '${_claimStatus[status]} at ${_time(row['redeemedAt'] ?? row['cancelledAt'])} IST',
          if (handled != null) 'by $handled',
          if (reason != null) reason,
          if (refunded > 0) '$refunded coins refunded',
        ].join(' · ')),
      if (status == 'EXPIRED')
        Text('Expired ${_time(row['endsAt'])} IST · no refund'),
      if (_history == null && active && plan.canManageCoupons)
        Wrap(spacing: 8, runSpacing: 6, children: [
          if (plan.redeem)
            FilledButton.tonal(
                onPressed: widget.busy ? null : () => widget.onRedeem(row),
                child: const Text('Mark Redeemed')),
          if (plan.cancel)
            OutlinedButton(
                onPressed: widget.busy ? null : () => _cancel(row),
                child: const Text('Cancel Coupon')),
        ]),
    ]);
  }

  Future<void> _cancel(_Record row) async {
    String? selected;
    final charged = row['coinsCharged'] as int? ?? 0;
    final reason = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => SafeArea(
                child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('Cancel Coupon?',
                              style: Theme.of(context).textTheme.titleLarge),
                          Text(
                              "Coupon ${row['code']} will no longer be valid. This cannot be undone."),
                          if (charged > 0)
                            Text(
                                'The customer will receive a refund of $charged coins.'),
                          const SizedBox(height: 14),
                          Text('Reason (optional)',
                              style: Theme.of(context).textTheme.titleMedium),
                          for (final option in _reasons.entries)
                            ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(option.value),
                                selected: selected == option.key,
                                leading: Icon(selected == option.key
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_off),
                                onTap: () => update(() => selected =
                                    selected == option.key
                                        ? null
                                        : option.key)),
                          FilledButton(
                              onPressed: () =>
                                  Navigator.pop(context, selected ?? 'other'),
                              child: const Text('Confirm cancellation')),
                          TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Back')),
                        ])))));
    if (mounted && reason != null) widget.onCancel(row, reason);
  }

  Widget _summary() => Consumer(builder: (context, ref, _) {
        final provider = _shopRows((widget.shop.id, _Section.operators));
        return ref.watch(provider).when(
            loading: () => const LinearProgressIndicator(),
            error: (_, __) => TextButton(
                onPressed: () => ref.invalidate(provider),
                child: const Text('Retry summary')),
            data: (rows) => Column(children: [
                  if (rows.isEmpty)
                    const ListTile(title: Text('No coupon activity yet')),
                  for (final row in rows)
                    ListTile(
                        title: Text("${row['name'] ?? 'Operator'}"),
                        subtitle: Text(
                            "${row['redeemed']} redeemed · ${row['cancelled']} cancelled")),
                ]));
      });
}
