part of 'shop_offers_screen.dart';

/// One form for walk-ins and daily batches. Linked offers are snapshotted by
/// the server. Repeats keep their source only while the benefit is unchanged.
class _OfferEditor extends ConsumerStatefulWidget {
  const _OfferEditor({
    required this.business,
    required this.isOperator,
    this.coupon = false,
    this.offer,
    this.source,
    this.repeat,
    this.linked = false,
  });
  final Business business;
  final bool isOperator;
  final bool coupon;
  final _Record? offer;
  final _Record? source;
  final _Record? repeat;
  final bool linked;

  @override
  ConsumerState<_OfferEditor> createState() => _OfferEditorState();
}

class _OfferEditorState extends ConsumerState<_OfferEditor> {
  final _form = GlobalKey<FormState>();
  final _terms = _Terms();
  late bool _coupon =
      widget.coupon || widget.source != null || widget.repeat != null;
  late bool _flash = widget.offer?['kind'] == 'FLASH';
  late String _title = widget.offer?['title'] ?? '';
  late String _code = widget.offer?['code'] ?? '';
  String _quantity = '';
  String? _from;
  String? _until;
  bool _editRepeat = false;
  bool _saving = false;
  String? _error;

  bool get _new =>
      widget.offer == null && widget.source == null && widget.repeat == null;
  bool get _review =>
      widget.source != null || widget.repeat != null && !_editRepeat;
  late final _OfferState? _original =
      widget.offer == null ? null : _offerState(widget.offer!, _today);
  bool get _renew => _original == _OfferState.expired;
  bool get _paused => _original == _OfferState.inactive;
  bool get _draft => _original == _OfferState.draft;
  bool get _custom => _terms.reward == _Reward.custom;
  String get _termsNote => _terms.value('exclusion_note');

  @override
  void initState() {
    super.initState();
    final row = widget.offer ?? widget.repeat ?? widget.source;
    if (row != null) _terms.load(row);
    if (widget.repeat case final repeat?) {
      _quantity = '${repeat['claimLimit'] ?? repeat['total'] ?? ''}';
    }
    if (!_renew) {
      _from = widget.offer?['validFrom'];
      _until = widget.offer?['validUntil'];
    }
  }

  bool get _sameRepeat {
    final row = widget.repeat;
    if (row == null) return false;
    final old = _Terms()..load(row);
    return _terms.reward == old.reward &&
        _terms.summary == old.summary &&
        _normalizedOfferText(_termsNote) ==
            _normalizedOfferText(old.value('exclusion_note'));
  }

  String get _displayTitle {
    if (widget.source != null) return widget.source!['title'];
    if (_sameRepeat && widget.repeat?['title'] != null) {
      return widget.repeat!['title'];
    }
    if (_custom) {
      final headline = _terms.value('custom_headline');
      if (headline != widget.offer?['terms']?['custom_headline'] ||
          _title.trim().isEmpty) {
        return headline;
      }
    }
    if (!_coupon && _title.trim().isNotEmpty) return _title.trim();
    return _terms.summary;
  }

  String? get _dateError {
    if (_coupon || _flash || _until == null) return null;
    if (_from != null && _until!.compareTo(_from!) < 0) {
      return 'End date must be on or after the start date.';
    }
    if (_until!.compareTo(_today) < 0) {
      return 'Choose an end date of today or later.';
    }
    return null;
  }

  bool _full(ShopSubscription sub) {
    if (_coupon) {
      return !sub.canPublishBatch ||
          (widget.repeat != null && !sub.current.repeatYesterday);
    }
    if (_paused || _original == _OfferState.active) return false;
    return sub.fullOffers &&
        (_flash || _from == null || _from!.compareTo(_today) <= 0);
  }

  void _change(VoidCallback update) => setState(() {
        update();
        _error = null;
      });

  _Record _body(String status) => {
        if (widget.offer != null) 'id': widget.offer!['id'],
        'title': _displayTitle,
        'kind': !_coupon && _flash ? 'FLASH' : 'NORMAL',
        'status': status,
        if (widget.source != null)
          'offerId': widget.source!['id']
        else ...{
          'scenarioType': _terms.reward!.id,
          'terms': _terms.payload,
        },
        if (_coupon) ...{
          'claimMode': 'CLAIM',
          'claimLimit': int.parse(_quantity.trim()),
          if (_sameRepeat) 'repeatFromId': widget.repeat!['id'],
        } else ...{
          if (_code.trim().isNotEmpty) 'code': _code.trim(),
          if (!_flash && _from != null) 'validFrom': _from,
          if (!_flash && _until != null) 'validUntil': _until,
        },
      };

  Future<void> _save(String status) async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final valid = _form.currentState!.validate();
    String? error = _dateError;
    if (widget.source == null && _terms.reward == null) {
      error = 'Choose an offer type.';
    } else if (widget.source == null &&
        _custom &&
        _terms.benefit.isEmpty &&
        _terms.value('custom_summary').isNotEmpty) {
      error = 'Describe the customer benefit separately from the terms.';
    } else if (!_review &&
        _terms.valid &&
        !_coupon &&
        (_displayTitle.length < 3 || _displayTitle.length > 80)) {
      error = 'Use 3 to 80 characters for the offer title.';
    }
    if (!valid || error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref
          .read(businessRepositoryProvider)
          .saveShopOffer(widget.business.id, _body(status));
      if (!mounted) return;
      final message = switch (status) {
        'DRAFT' => 'Saved as draft',
        'PAUSED' => 'Changes saved · offer remains off',
        _ when _coupon => 'Coupon published for today',
        _ when widget.offer != null => 'Offer saved',
        _ => 'Offer published',
      };
      Navigator.of(context).pop((coupon: _coupon, message: message));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = apiErrorMessage(e);
        _saving = false;
      });
      ref.invalidate(shopSubscriptionProvider(widget.business.id));
    }
  }

  String get _heading {
    if (widget.source != null) return 'Use as daily coupon';
    if (widget.repeat != null) return 'Repeat coupon for today';
    if (_renew) return 'Renew offer';
    return widget.offer == null ? 'Create offer' : 'Edit offer';
  }

  String get _action {
    if (_coupon) return 'Publish coupon';
    if (_renew) return 'Publish renewed offer';
    return _new || _draft ? 'Publish offer' : 'Save changes';
  }

  @override
  Widget build(BuildContext context) {
    final provider = shopSubscriptionProvider(widget.business.id);
    final state = ref.watch(provider);
    final sub = state.value;
    return BusinessWorkspace(
        builder: (context) => PopScope(
              canPop: !_saving,
              child: Scaffold(
                appBar: AppBar(title: Text(_heading)),
                body: SafeArea(
                    child: Center(
                        child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: sub == null
                      ? state.hasError
                          ? Center(
                              child: TextButton(
                                  onPressed: () => ref.invalidate(provider),
                                  child: const Text(
                                      'Could not load your plan. Retry')))
                          : const Center(child: CircularProgressIndicator())
                      : _composer(context, sub),
                ))),
              ),
            ));
  }

  Widget _composer(BuildContext context, ShopSubscription sub) {
    final full = _full(sub);
    final max = sub.current.couponsPerBatch;
    final over = _coupon && (int.tryParse(_quantity) ?? 0) > max;
    final preview = !_review &&
        _terms.valid &&
        _dateError == null &&
        (_coupon
            ? _countError(_quantity, max) == null
            : _displayTitle.length >= 3);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
          child: AbsorbPointer(
        absorbing: _saving,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Form(
            key: _form,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_new) ...[
                    _modes(context),
                    const SizedBox(height: 14),
                  ],
                  if (widget.business.status != 'VERIFIED')
                    const _ShopCard(children: [
                      Text(
                          'Verification pending. Offers will appear to customers after approval.')
                    ]),
                  if (widget.linked)
                    const _ShopCard(children: [
                      Text(
                          'Today’s published coupons keep their original terms.')
                    ]),
                  if (_coupon && sub.needsRenewal)
                    _RenewalNotice(
                        shop: widget.business,
                        sub: sub,
                        isOperator: widget.isOperator)
                  else if (full || over)
                    _planNotice(
                        widget.business,
                        sub,
                        widget.isOperator,
                        !_coupon
                            ? 'Live offer limit reached. Save a draft or pause an existing offer.'
                            : sub.current.dailyBatches == 0
                                ? 'Upgrade to publish daily coupons.'
                                : sub.fullBatches
                                    ? 'Daily batch limit reached.'
                                    : over
                                        ? '${sub.current.name} allows up to $max coupons per batch.'
                                        : 'Your plan does not include repeating yesterday’s setup.'),
                  if (_review) _preview(context),
                  _ShopCard(children: [
                    if (!_review) ..._rewardFields(),
                    if (_coupon) ...[
                      TextFormField(
                        key: const ValueKey('batch-count'),
                        initialValue: _quantity,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                            labelText: 'Coupon quantity',
                            hintText: 'e.g., 20',
                            helperText: max > 0 ? 'Up to $max per batch' : null,
                            errorMaxLines: 3),
                        validator: (v) => _countError(v, max),
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        onChanged: (v) => _change(() => _quantity = v),
                      ),
                      const Row(children: [
                        Icon(Icons.schedule, size: 17),
                        SizedBox(width: 6),
                        Expanded(
                            child: Text('Valid until 11:59 PM today (IST)')),
                      ]),
                      if (!_review) _conditions(),
                    ],
                  ]),
                  if (widget.repeat != null && _review)
                    OutlinedButton.icon(
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => _change(() => _editRepeat = true),
                        label: const Text('Edit offer details')),
                  if (!_coupon) _optional(),
                  if (preview) _preview(context),
                ]),
          ),
        ),
      )),
      if (_error != null)
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error))),
      if (_saving) const LinearProgressIndicator(),
      Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FilledButton(
                onPressed: _saving || full
                    ? null
                    : () => _save(_paused ? 'PAUSED' : 'LIVE'),
                child: Text(_action)),
            if (!_coupon && (_new || _draft))
              TextButton(
                  onPressed: _saving ? null : () => _save('DRAFT'),
                  child: const Text('Save as draft')),
          ])),
    ]);
  }

  Widget _modes(BuildContext context) {
    final green = businessAccent(context);
    Widget option(bool coupon, IconData icon, String title, String hint) {
      final selected = _coupon == coupon;
      return Expanded(
          child: Semantics(
        selected: selected,
        child: OutlinedButton(
          onPressed: () {
            if (selected) return;
            FocusScope.of(context).unfocus();
            _change(() => _coupon = coupon);
          },
          style: OutlinedButton.styleFrom(
              backgroundColor: selected
                  ? Theme.of(context).colorScheme.primaryContainer
                  : Theme.of(context).colorScheme.surface,
              side: BorderSide(
                  color: selected
                      ? green
                      : Theme.of(context).colorScheme.outlineVariant),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon),
            const SizedBox(height: 6),
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(hint,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12)),
          ]),
        ),
      ));
    }

    return IntrinsicHeight(
        child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
          option(false, Icons.local_offer_outlined, 'Walk-in offer',
              'Visit directly'),
          option(true, Icons.confirmation_number_outlined, 'Daily coupon',
              'Limited quantity today'),
        ]));
  }

  Widget _preview(BuildContext context) {
    final linked = widget.source != null;
    final title = _displayTitle;
    final detail =
        linked && !_custom ? _offerSummary(widget.source!) : _terms.benefit;
    final green = businessAccent(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primaryContainer,
          border: Border.all(color: green.withValues(alpha: .26)),
          borderRadius: BorderRadius.circular(16)),
      padding: const EdgeInsets.all(14),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Text(
                !_review
                    ? 'Preview'
                    : linked
                        ? 'Selected walk-in offer'
                        : 'Copied from yesterday',
                style: TextStyle(color: green, fontWeight: FontWeight.w600)),
            Text(title,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            if (detail.isNotEmpty &&
                _normalizedOfferText(detail) != _normalizedOfferText(title))
              Text(detail,
                  style: TextStyle(color: green, fontWeight: FontWeight.w600)),
            if (_termsNote.isNotEmpty) Text(_termsNote),
            if (_review)
              Text(linked
                  ? 'Listed as a daily coupon instead of a walk-in offer today.'
                  : 'A new batch for today. Previous customer claims are not copied.')
            else if (_coupon)
              Text(
                  '${_quantity.trim()} ${int.tryParse(_quantity) == 1 ? 'coupon' : 'coupons'} · Valid until 11:59 PM today (IST)')
            else
              Text(_flash ? 'Valid for 12 hours' : _validity(_from, _until)),
          ]),
    );
  }

  Widget _optional() => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: ExpansionTile(
          maintainState: true,
          initiallyExpanded: _title.isNotEmpty ||
              _termsNote.isNotEmpty ||
              _from != null ||
              _until != null,
          title: Text(
              _custom ? 'Dates & conditions' : 'Title, dates & conditions',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: const Text('Optional'),
          childrenPadding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
          children: [
            if (!_custom)
              TextFormField(
                key: const ValueKey('title'),
                initialValue: _title,
                maxLength: 80,
                decoration: const InputDecoration(
                    labelText: 'Offer title',
                    hintText: 'Generated automatically if blank'),
                onChanged: (v) => _change(() => _title = v),
              ),
            _conditions(),
            if (widget.offer?['code']?.toString().isNotEmpty == true)
              TextFormField(
                  initialValue: _code,
                  maxLength: 40,
                  decoration:
                      const InputDecoration(labelText: 'Offer code (optional)'),
                  onChanged: (v) => _change(() => _code = v)),
            if (widget.offer?['kind'] == 'FLASH')
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Flash offer'),
                  subtitle: const Text('Valid for 12 hours'),
                  value: _flash,
                  onChanged: (v) => _change(() => _flash = v)),
            if (!_flash) ...[
              _dateField('Starts', _from, (v) => _from = v),
              _dateField('Ends', _until, (v) => _until = v),
              const Text(
                  'Leave blank to keep this offer active until you turn it off. Dates use IST.'),
            ],
          ],
        ),
      );

  Widget _dateField(
          String label, String? value, ValueChanged<String?> update) =>
      Row(children: [
        Expanded(
            child: OutlinedButton.icon(
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
              currentDate: _nowIst,
              initialDate: value == null ? _nowIst : DateTime.parse(value),
              firstDate: DateTime(2000),
              lastDate: DateTime(2100, 12, 31),
            );
            if (mounted && picked != null) _change(() => update(_day(picked)));
          },
          icon: const Icon(Icons.event_outlined),
          label: Text(
              value == null ? '$label (optional)' : '$label · ${_date(value)}'),
        )),
        if (value != null)
          IconButton(
              tooltip: 'Clear $label',
              icon: const Icon(Icons.close),
              onPressed: () => _change(() => update(null))),
      ]);

  List<Widget> _rewardFields() {
    final type = _terms.reward;
    return [
      DropdownButtonFormField<_Reward>(
        key: const ValueKey('offer-type'),
        initialValue: type,
        isExpanded: true,
        isDense: false,
        itemHeight: null,
        decoration: const InputDecoration(
            labelText: 'Offer type',
            floatingLabelBehavior: FloatingLabelBehavior.always),
        hint: const Text('Choose offer type'),
        items: [
          for (final item in _Reward.values)
            DropdownMenuItem(value: item, child: Text(item.label)),
        ],
        onChanged: (item) {
          if (item != null) _change(() => _terms.select(item));
        },
      ),
      if (type == _Reward.custom) ...[
        _text('custom_headline', 'Offer title', 'Buy 1 Get 1', 60),
        _text('custom_summary', 'What does the customer get?',
            'Free eye test with frames', 100),
      ] else if (type != null) ...[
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
          _amount('max_discount_inr', 'Maximum discount (₹) (optional)', '1000')
        else if (type != _Reward.voucher)
          _amount('min_spend_inr', 'Minimum spend (₹) (optional)', '2000'),
      ],
    ];
  }

  Widget _conditions() => _text(
      'exclusion_note',
      'Terms & conditions (optional)',
      _exclusionExample(widget.business.shopCategory),
      100,
      optional: true);

  Widget _text(String key, String label, String hint, int max,
          {bool optional = false}) =>
      Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextFormField(
            key: ValueKey(key),
            initialValue: _terms.fields[key],
            maxLength: max,
            maxLines: optional ? 2 : 1,
            decoration: InputDecoration(labelText: label, hintText: hint),
            validator: (v) =>
                !optional && (v ?? '').trim().isEmpty ? 'Enter $label' : null,
            onChanged: (v) => _change(() => _terms.fields[key] = v),
          ));

  Widget _amount(String key, String label, String hint) => Padding(
      key: ValueKey((_terms.reward, key)),
      padding: const EdgeInsets.only(top: 8),
      child: TextFormField(
        key: ValueKey(key),
        initialValue: _terms.fields[key],
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration:
            InputDecoration(labelText: label, hintText: hint, errorMaxLines: 3),
        validator: (v) => _terms.amountError(key),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        onChanged: (v) => _change(() => _terms.fields[key] = v),
      ));
}
