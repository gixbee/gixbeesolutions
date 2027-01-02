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
      required this.initialHistory,
      required this.onHistoryChanged,
      required this.shop,
      required this.sub,
      required this.isOperator,
      required this.busy,
      required this.onRedeem,
      required this.onCancel});
  final bool initialHistory;
  final ValueChanged<bool> onHistoryChanged;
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
  late bool _history = widget.initialHistory;
  String? _dateFilter;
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
        initialDate:
            _dateFilter == null ? _nowIst : DateTime.parse(_dateFilter!),
        firstDate: DateTime(2000),
        lastDate: _nowIst,
        currentDate: _nowIst);
    if (!mounted || picked == null) return;
    setState(() => _dateFilter = _day(picked) == _today ? null : _day(picked));
  }

  void _clear() {
    _search.clear();
    _query = _scenario = _status = '';
  }

  void _switchMode(bool history) {
    if (history == _history) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _history = history;
      _dateFilter = null;
      _clear();
    });
    widget.onHistoryChanged(history);
  }

  bool _matches(_Record row, String date) {
    if (row['serviceDate'] != date) return false;
    // At the counter a search also finds codes already redeemed or cancelled.
    if (!_history && _query.isEmpty) return row['status'] == 'ACTIVE';
    if (_status.isNotEmpty && row['status'] != _status) return false;
    if (_scenario.isNotEmpty && row['scenarioType'] != _scenario) return false;
    return _query.isEmpty ||
        ['customerName', 'phoneLast4', 'code']
            .any((key) => '${row[key] ?? ''}'.toLowerCase().contains(_query));
  }

  @override
  Widget build(BuildContext context) {
    final date = _dateFilter ?? _today;
    final sub = widget.sub;
    final plan = sub.current;
    final filtered = widget.rows.where((row) => _matches(row, date)).toList();
    final ready = !_history && _query.isEmpty;
    return _ShopList(
      name: 'taken-$_history-$date',
      rows: filtered,
      empty: _query.isNotEmpty
          ? 'No matching coupon. Check the GX code, name or last four digits.'
          : _history
              ? 'No coupon history for these filters.'
              : 'No coupons awaiting redemption. Customer coupons will appear here once claimed.',
      item: (row) => _claim(row, plan),
      header: [
        _OfferTabs(
          labels: const ['Redeem', 'History'],
          margin: EdgeInsets.zero,
          selected: _history ? 1 : 0,
          onSelect: (index) => _switchMode(index == 1),
        ),
        TextField(
            key: const PageStorageKey('claim-search'),
            controller: _search,
            autocorrect: false,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                labelText: 'GX code, name or last 4 digits',
                helperText: _history
                    ? 'Find completed or previous coupons.'
                    : 'Ask the customer for their GX code.',
                helperMaxLines: 2,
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
        if (!plan.canManageCoupons)
          _planNotice(widget.shop, sub, widget.isOperator,
              'Coupon history is read-only on ${plan.name}. Upgrade to redeem or cancel coupons.'),
        if (_history) ...[
          Row(children: [
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.event_outlined),
                    label: Text(_date(date)))),
            const SizedBox(width: 8),
            ChoiceChip(
                label: const Text('Today'),
                selected: _dateFilter == null,
                onSelected: (_) => setState(() => _dateFilter = null)),
          ]),
          if (_dateFilter != null)
            Text('History for ${_date(date)} is read-only.'),
          ExpansionTile(
              key: const PageStorageKey('claim-filters'),
              tilePadding: EdgeInsets.zero,
              title: const Text('More filters'),
              leading: const Icon(Icons.tune),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Status', style: Theme.of(context).textTheme.titleSmall),
                _Choices(
                    key: const PageStorageKey('claim-status'),
                    options: const {'': 'All', ..._claimStatus},
                    value: _status,
                    select: (value) => setState(() => _status = value)),
                Text('Offer type',
                    style: Theme.of(context).textTheme.titleSmall),
                _Choices(
                    key: const PageStorageKey('claim-type'),
                    options: {
                      '': 'All',
                      for (final type in _Reward.values) type.id: type.short
                    },
                    value: _scenario,
                    select: (value) => setState(() => _scenario = value)),
                TextButton(
                    onPressed: () => setState(_clear),
                    child: const Text('Clear')),
              ]),
          if (!widget.isOperator && plan.operatorSummary)
            ExpansionTile(
                key: const PageStorageKey('operator-summary'),
                tilePadding: EdgeInsets.zero,
                title: const Text('Operator-wise summary'),
                subtitle: const Text('All-time coupon activity'),
                leading: const Icon(Icons.groups_outlined),
                children: [_summary()]),
        ],
        Text(
            '${filtered.length} ${ready ? "awaiting redemption" : "matching coupons"}',
            style: Theme.of(context).textTheme.labelLarge),
      ],
    );
  }

  Widget _claim(_Record row, ShopPlan plan) {
    final status = row['status'];
    final active = status == 'ACTIVE' && row['serviceDate'] == _today;
    final phone = '${row['phoneLast4'] ?? ''}';
    final reason = _reasons[row['cancelReason']];
    final refunded = row['coinsRefunded'] as int? ?? 0;
    final handled = row['handledBy'];
    return _ShopCard(children: [
      Wrap(
          spacing: 12,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text("${row['code']}",
                style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: businessAccent(context),
                    letterSpacing: 1)),
            _Badge(
                active ? 'Ready to redeem' : _claimStatus[status] ?? 'Expired'),
          ]),
      Wrap(spacing: 8, runSpacing: 4, children: [
        Text("${row['customerName'] ?? 'Customer'}",
            style: Theme.of(context).textTheme.titleMedium),
        if (phone.length == 4) Text('•••• $phone'),
      ]),
      Text('${row['offerTitle']}',
          style: const TextStyle(fontWeight: FontWeight.w700)),
      for (final key in ['offerSummary', 'exclusionNote'])
        if ('${row[key] ?? ''}'.isNotEmpty && row[key] != row['offerTitle'])
          Text('${row[key]}'),
      Text("Claimed ${_time(row['claimedAt'])} IST",
          style: Theme.of(context).textTheme.bodySmall),
      if (status == 'CANCELLED' || status == 'REDEEMED')
        Text([
          '${_claimStatus[status]} at ${_time(row['redeemedAt'] ?? row['cancelledAt'])} IST',
          if (handled != null) 'by $handled',
          if (reason != null) reason,
          if (refunded > 0) '$refunded coins refunded',
        ].join(' · ')),
      if (status == 'EXPIRED')
        Text('Expired ${_time(row['endsAt'])} IST · no refund'),
      if (active && plan.canManageCoupons)
        Wrap(spacing: 8, runSpacing: 6, children: [
          if (plan.redeem)
            FilledButton(
                onPressed: widget.busy ? null : () => widget.onRedeem(row),
                child: const Text('Redeem coupon')),
          if (plan.cancel)
            OutlinedButton(
                onPressed: widget.busy ? null : () => _cancel(row),
                style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error),
                child: const Text('Cancel')),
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
