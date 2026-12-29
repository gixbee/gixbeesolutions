part of 'shop_offers_screen.dart';

/// General offers and one-day coupons share a single reward editor. Selecting
/// an existing offer sends its ID so the server can check and snapshot it.
class _OfferEditor extends ConsumerStatefulWidget {
  const _OfferEditor(
      {required this.business,
      required this.isOperator,
      required this.coupon,
      required this.options,
      this.offer,
      this.source});
  final Business business;
  final bool isOperator;
  final bool coupon;
  final _Record? offer;
  final _Record? source;
  final List<_Record> options;

  @override
  ConsumerState<_OfferEditor> createState() => _OfferEditorState();
}

class _OfferEditorState extends ConsumerState<_OfferEditor> {
  final _form = GlobalKey<FormState>();
  final _terms = _Terms();
  final _scroll = ScrollController();
  int _step = 1;
  int _revision = 0;
  String _title = '';
  String _code = '';
  String _quantity = '';
  String? _from;
  String? _until;
  bool _flash = false;
  bool _saving = false;
  bool _existing = false;
  String? _error;
  _Record? _source;
  _Record? _repeat;

  @override
  void initState() {
    super.initState();
    final offer = widget.offer;
    if (offer != null) {
      _terms.load(offer);
      _title = offer['title'] ?? '';
      _code = offer['code'] ?? '';
      _flash = offer['kind'] == 'FLASH';
      _from = offer['validFrom'];
      _until = offer['validUntil'];
    }
    _existing = widget.coupon && widget.options.isNotEmpty;
    _source = widget.source;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _go(int step) {
    FocusScope.of(context).unfocus();
    _scroll.jumpTo(0);
    setState(() {
      _step = step;
      _error = null;
    });
  }

  void _back() {
    if (_step > 1) {
      _go(_step - 1);
    } else {
      Navigator.of(context).pop();
    }
  }

  bool _validate() {
    String? error;
    if (_existing && _source == null) {
      error = 'Select a live offer or create a quick daily offer.';
    } else if (!_existing && _terms.reward == null) {
      error = 'Choose an offer type.';
    } else if (_step == 2 &&
        !_flash &&
        _until != null &&
        _from != null &&
        _until!.compareTo(_from!) < 0) {
      error = 'End date must be on or after the start date.';
    }
    setState(() => _error = error);
    return _form.currentState!.validate() && error == null;
  }

  void _copy(_Record row) => setState(() {
        _terms.load(row);
        _quantity = '${row['claimLimit'] ?? row['total'] ?? ''}';
        _repeat = row;
        _existing = false;
        _source = null;
        _revision++;
        _error = null;
      });

  _Record _body(String status) {
    final source = _existing ? _source : null;
    final repeat = _repeat;
    final same = repeat != null &&
        !_existing &&
        (_Terms()..load(repeat)).summary == _terms.summary;
    final couponTitle = source?['title'] ?? (same ? repeat['title'] : null);
    final title = widget.coupon
        ? couponTitle ??
            (_terms.reward == _Reward.custom
                ? _terms.value('custom_headline')
                : _terms.summary)
        : _title.trim();
    return {
      if (widget.offer != null) 'id': widget.offer!['id'],
      'title': title,
      'kind': _flash ? 'FLASH' : 'NORMAL',
      'status': status,
      if (source != null)
        'offerId': source['id']
      else ...{
        'scenarioType': _terms.reward!.id,
        'terms': _terms.payload,
      },
      if (widget.coupon) ...{
        'claimMode': 'CLAIM',
        'claimLimit': int.tryParse(_quantity),
        if (same) 'repeatFromId': repeat['id'],
      } else ...{
        if (_code.trim().isNotEmpty) 'code': _code.trim(),
        if (!_flash && _from != null) 'validFrom': _from,
        if (!_flash && _until != null) 'validUntil': _until,
      },
    };
  }

  Future<void> _save(String status) async {
    if (_saving || !_validate()) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(businessRepositoryProvider)
          .saveShopOffer(widget.business.id, _body(status));
      if (!mounted) return;
      Navigator.of(context).pop(widget.coupon
          ? 'Coupon published for today'
          : status == 'DRAFT'
              ? 'Saved as draft'
              : 'Offer published');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = apiErrorMessage(e);
        _saving = false;
      });
      ref.invalidate(shopSubscriptionProvider(widget.business.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(shopSubscriptionProvider(widget.business.id));
    final sub = state.value;
    final title = widget.coupon
        ? 'Today’s Coupon'
        : widget.offer == null
            ? 'Create Offer'
            : 'Edit Offer';
    return BusinessWorkspace(
        builder: (context) => PopScope(
              canPop: !_saving && _step == 1,
              onPopInvokedWithResult: (popped, _) {
                if (!popped && !_saving && _step > 1) _back();
              },
              child: Scaffold(
                appBar: AppBar(
                    title: Text(title),
                    leading: IconButton(
                        tooltip: 'Back',
                        icon: const Icon(Icons.arrow_back),
                        onPressed: _saving ? null : _back)),
                body: SafeArea(
                    child: Center(
                        child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: sub == null
                      ? state.hasError
                          ? Center(
                              child: TextButton(
                                  onPressed: () => ref.invalidate(
                                      shopSubscriptionProvider(
                                          widget.business.id)),
                                  child: const Text(
                                      'Could not load your plan. Retry')))
                          : const Center(child: CircularProgressIndicator())
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                              if (!widget.coupon) ...[
                                LinearProgressIndicator(value: _step / 3),
                                Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        18, 12, 18, 0),
                                    child: Text('Step $_step of 3 · ${const [
                                      'Offer type',
                                      'Details',
                                      'Preview'
                                    ][_step - 1]}')),
                              ],
                              Expanded(
                                  child: AbsorbPointer(
                                      absorbing: _saving,
                                      child: SingleChildScrollView(
                                          controller: _scroll,
                                          padding: const EdgeInsets.all(16),
                                          keyboardDismissBehavior:
                                              ScrollViewKeyboardDismissBehavior
                                                  .onDrag,
                                          child: Form(
                                              key: _form,
                                              autovalidateMode: AutovalidateMode
                                                  .onUserInteraction,
                                              child: Column(
                                                  key: ValueKey(
                                                      (_step, _revision)),
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment
                                                          .stretch,
                                                  children: widget.coupon
                                                      ? _couponForm(sub)
                                                      : _offerForm(sub)))))),
                              if (_error != null)
                                Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 16),
                                    child: Text(_error!,
                                        style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .error))),
                              if (_saving) const LinearProgressIndicator(),
                              Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: _buttons(sub)),
                            ]),
                ))),
              ),
            ));
  }

  bool _full(ShopSubscription sub) => widget.coupon
      ? !sub.canPublishBatch
      : sub.fullOffers &&
          widget.offer?['status'] != 'LIVE' &&
          (_flash || _from == null || _from!.compareTo(_today) <= 0);

  Widget _buttons(ShopSubscription sub) {
    if (widget.coupon) {
      return FilledButton(
          onPressed: _saving || _full(sub) ? null : () => _save('LIVE'),
          child: const Text('Publish for Today'));
    }
    if (_step == 3) {
      return Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            OutlinedButton(
                onPressed: _saving ? null : () => _save('DRAFT'),
                child: const Text('Save as Draft')),
            FilledButton(
                onPressed: _saving || _full(sub) ? null : () => _save('LIVE'),
                child: const Text('Publish Offer')),
          ]);
    }
    return Row(children: [
      if (_step > 1) ...[
        OutlinedButton(onPressed: _back, child: const Text('Back')),
        const SizedBox(width: 8),
      ],
      Expanded(
          child: FilledButton(
              onPressed: () {
                if (_validate()) _go(_step + 1);
              },
              child: Text(_step == 1 ? 'Next' : 'Preview'))),
    ]);
  }

  List<Widget> _offerForm(ShopSubscription sub) {
    if (_step == 1) {
      return [
        if (widget.offer != null)
          const Text(
              'Existing coupons keep their original terms. Edits apply to new coupons only.'),
        ..._rewardFields(compact: false),
      ];
    }
    if (_step == 2) {
      return [
        TextFormField(
            initialValue: _title,
            maxLength: 80,
            decoration: const InputDecoration(
                labelText: 'Offer title', hintText: 'Festive season offer'),
            validator: (v) =>
                (v?.trim().length ?? 0) < 3 || (v?.trim().length ?? 0) > 80
                    ? 'Use 3 to 80 characters.'
                    : null,
            onChanged: (v) => _title = v),
        _exclusion(),
        TextFormField(
            initialValue: _code,
            maxLength: 40,
            decoration:
                const InputDecoration(labelText: 'Offer code (optional)'),
            onChanged: (v) => _code = v),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Flash offer'),
            subtitle: const Text('Valid for 12 hours'),
            value: _flash,
            onChanged: (v) => setState(() => _flash = v)),
        if (!_flash) ...[
          _dateField('Valid from', _from, (v) => _from = v),
          _dateField('Valid until', _until, (v) => _until = v),
          const Text(
              'Leave dates blank to keep this offer ongoing until paused. Dates use Indian Standard Time.'),
        ],
      ];
    }
    return [
      const Text('This is how customers will see your offer.'),
      const SizedBox(height: 16),
      _ShopCard(children: [
        Text(widget.business.name,
            style: Theme.of(context).textTheme.titleMedium),
        _OfferInfo(row: {
          ..._body('LIVE'),
          'discount': _terms.summary,
          if (_flash)
            'endsAt': DateTime.now()
                .toUtc()
                .add(const Duration(hours: 12))
                .toIso8601String(),
        }),
        if (_code.trim().isNotEmpty) Text('Code · ${_code.trim()}'),
      ]),
      if (_full(sub))
        _planNotice(widget.business, sub, widget.isOperator,
            'Live offer limit reached. Save a draft or pause an existing offer.'),
    ];
  }

  Widget _dateField(
          String label, String? value, ValueChanged<String?> update) =>
      Row(children: [
        Expanded(
            child: OutlinedButton.icon(
                onPressed: () async {
                  final picked = await showDatePicker(
                      context: context,
                      initialDate:
                          value == null ? _nowIst : DateTime.parse(value),
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100, 12, 31));
                  if (mounted && picked != null) {
                    setState(() {
                      update(_day(picked));
                      _error = null;
                    });
                  }
                },
                icon: const Icon(Icons.event_outlined),
                label: Text(value == null
                    ? '$label (optional)'
                    : '$label · ${_date(value)}'))),
        if (value != null)
          IconButton(
              tooltip: 'Clear $label',
              icon: const Icon(Icons.close),
              onPressed: () => setState(() {
                    update(null);
                    _error = null;
                  })),
      ]);

  List<Widget> _couponForm(ShopSubscription sub) {
    final plan = sub.current;
    final over = (int.tryParse(_quantity) ?? 0) > plan.couponsPerBatch;
    return [
      BusinessSectionHeading(
          icon: Icons.today,
          title: _date(_today),
          subtitle:
              'Coupons expire at midnight IST. Maximum ${plan.couponsPerBatch} per batch.'),
      if (sub.needsRenewal)
        _RenewalNotice(
            shop: widget.business, sub: sub, isOperator: widget.isOperator)
      else if (sub.fullBatches)
        _planNotice(widget.business, sub, widget.isOperator,
            'Daily batch limit reached.'),
      if (plan.repeatYesterday) ...[
        const SizedBox(height: 14),
        if (sub.yesterdayBatches.isEmpty)
          const Text('No coupon setup from yesterday to repeat.')
        else ...[
          Text('Repeat Yesterday’s Setup',
              style: Theme.of(context).textTheme.titleMedium),
          for (final row in sub.yesterdayBatches)
            _Option(
                icon: Icons.history,
                title: "${row['title']} · ${row['claimLimit']}",
                subtitle: _offerSummary(row),
                selected: _repeat?['id'] == row['id'],
                onTap: () => _copy(row)),
          if (_repeat != null)
            const Text(
                'Yesterday’s setup is copied. Check the details before publishing.'),
        ],
      ],
      const SizedBox(height: 14),
      _Choices(
          options: const {
            'existing': 'Existing offer',
            'quick': 'Quick daily offer'
          },
          value: _existing ? 'existing' : 'quick',
          select: (choice) => setState(() {
                _existing = choice == 'existing';
                _repeat = null;
                _error = null;
              })),
      if (_existing) ...[
        if (widget.options.isEmpty)
          const Text(
              'No live offers valid today. Use a quick daily offer instead.'),
        for (final row in widget.options)
          _Option(
              icon: Icons.local_offer_outlined,
              title: row['title'],
              subtitle: _offerSummary(row),
              selected: _source?['id'] == row['id'],
              onTap: () => setState(() {
                    _source = row;
                    _error = null;
                  })),
      ] else ...[
        ..._rewardFields(compact: true),
        if (_terms.reward != null) _exclusion(),
      ],
      const SizedBox(height: 12),
      TextFormField(
          key: const ValueKey('batch-count'),
          initialValue: _quantity,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
              labelText: 'Total coupons for today',
              hintText: '20',
              errorMaxLines: 3),
          validator: (v) => _countError(v, plan.couponsPerBatch),
          onChanged: (v) => setState(() => _quantity = v)),
      if (over)
        _planNotice(widget.business, sub, widget.isOperator,
            '${plan.name} allows up to ${plan.couponsPerBatch} coupons per batch.'),
      const SizedBox(height: 12),
      const BusinessSectionHeading(
          icon: Icons.toll_outlined,
          title: 'Customer claim fee',
          subtitle:
              'Customers pay 2 coins (₹2) per claim. Cancelling at the counter before midnight IST automatically refunds those coins.'),
    ];
  }

  void _select(_Reward choice) => setState(() {
        _terms.select(choice);
        _repeat = null;
        _error = null;
      });

  List<Widget> _rewardFields({required bool compact}) {
    final type = _terms.reward;
    return [
      Text('Offer type', style: Theme.of(context).textTheme.titleMedium),
      if (compact)
        _Choices(
            options: {for (final item in _Reward.values) item.id: item.short},
            value: type?.id ?? '',
            select: (value) => _select(_Reward.parse(value)!))
      else
        for (final item in _Reward.values)
          _Option(
              icon: item.icon,
              title: item.label,
              subtitle: item.example,
              selected: item == type,
              onTap: () => _select(item)),
      if (type != null) ...[
        const SizedBox(height: 12),
        Text('Reward', style: Theme.of(context).textTheme.titleMedium),
        if (type == _Reward.custom) ...[
          _text('custom_headline', 'Headline', 'Buy 1 Get 1', 60),
          _text('custom_summary', 'Reward summary', 'Free eye test with frames',
              100),
        ] else ...[
          if (type == _Reward.voucher)
            _amount('min_spend_inr', 'Minimum spend (₹)', '5000'),
          _amount(
              'reward_value',
              switch (type) {
                _Reward.percent => 'Discount % (1–90)',
                _Reward.voucher => 'Gift voucher amount (₹)',
                _Reward.cashback => 'Cashback amount (₹)',
                _ => 'Discount amount (₹)',
              },
              type == _Reward.percent ? '50' : '500'),
          if (type == _Reward.percent)
            _amount('max_discount_inr', 'Maximum discount (₹)', '1000',
                optional: true)
          else if (type != _Reward.voucher)
            _amount('min_spend_inr', 'Minimum spend (₹)', '2000',
                optional: true),
        ],
      ],
    ];
  }

  Widget _exclusion() => _text('exclusion_note', 'Exclusion note (optional)',
      _exclusionExample(widget.business.shopCategory), 100,
      optional: true);

  Widget _text(String name, String label, String hint, int max,
          {bool optional = false}) =>
      Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TextFormField(
              key: ValueKey(name),
              initialValue: _terms.value(name),
              maxLength: max,
              decoration: InputDecoration(labelText: label, hintText: hint),
              validator: (v) =>
                  !optional && (v ?? '').trim().isEmpty ? 'Enter $label' : null,
              onChanged: (v) => _terms.fields[name] = v));

  Widget _amount(String name, String label, String hint,
          {bool optional = false}) =>
      Padding(
          key: ValueKey((_terms.reward, name)),
          padding: const EdgeInsets.only(top: 10),
          child: TextFormField(
              key: ValueKey(name),
              initialValue: _terms.value(name),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                  labelText: optional ? '$label (optional)' : label,
                  hintText: hint,
                  errorMaxLines: 3),
              validator: (v) {
                final value = v?.trim() ?? '';
                if (optional && value.isEmpty) return null;
                final amount = num.tryParse(value);
                if (amount == null ||
                    amount <= 0 ||
                    !RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(value)) {
                  return 'Enter a positive number with up to two decimal places.';
                }
                if (_terms.reward == _Reward.percent &&
                    name == 'reward_value' &&
                    (amount < 1 || amount > 90)) {
                  return 'Enter a discount between 1% and 90%.';
                }
                return null;
              },
              onChanged: (v) => _terms.fields[name] = v));
}

class _Option extends StatelessWidget {
  const _Option(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.selected,
      required this.onTap});
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: ListTile(
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                  color: selected
                      ? businessAccent(context)
                      : Theme.of(context).colorScheme.outlineVariant)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          selected: selected,
          selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: selected ? const Icon(Icons.check_circle) : null,
          onTap: onTap));
}
