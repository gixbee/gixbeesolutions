part of 'makeup_customer_selection.dart';

final _serviceDefs = {
  for (final entry in makeupServiceDefinitions) entry.id: entry
};

String _description(MakeupItem item) {
  final description = (item['description'] as String? ?? '').trim();
  return description.isEmpty
      ? _serviceDefs[item['categoryId']]?.blurb ?? ''
      : description;
}

Widget _tag(BuildContext context, String label, Color color) => Container(
      decoration: BoxDecoration(
          color: color.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(9)),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );

Widget _photo(BuildContext context, MakeupItem item, {bool thumb = false}) {
  final urls = (item['photos'] as List? ?? const [])
      .whereType<String>()
      .map(resolveProfileImageUrl)
      .whereType<String>()
      .toList();
  final fallback = DecoratedBox(
    decoration: const BoxDecoration(
        gradient: LinearGradient(
      colors: [Color(0xffffe4ed), Color(0xfff9a8d4)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    )),
    child: Center(
        child: Text(_serviceDefs[item['categoryId']]?.emoji ?? '💄',
            style: TextStyle(fontSize: thumb ? 30 : 48))),
  );
  Widget image(int index) => Image.network(urls[index],
      cacheWidth:
          thumb ? (68 * MediaQuery.devicePixelRatioOf(context)).ceil() : null,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => fallback);
  return ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: SizedBox(
      width: thumb ? 68 : double.infinity,
      height: thumb ? 78 : 172,
      child: urls.isEmpty
          ? fallback
          : thumb || urls.length == 1
              ? image(0)
              : PageView.builder(
                  itemCount: urls.length,
                  itemBuilder: (_, index) => Stack(
                        fit: StackFit.expand,
                        children: [
                          image(index),
                          Positioned(
                              right: 10,
                              bottom: 10,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius: BorderRadius.circular(12)),
                                child: Text('${index + 1}/${urls.length}',
                                    style:
                                        const TextStyle(color: Colors.white)),
                              )),
                        ],
                      )),
    ),
  );
}

Widget _price(BuildContext context, MakeupItem item) {
  final price = (item['price'] as num).round();
  final list = (item['listPrice'] as num?)?.round() ?? price;
  final gst = switch (item['gstTreatment']) {
    'Additional' => 'GST additional (as applicable)',
    'Included' => 'GST included in price',
    _ => '',
  };
  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Wrap(
        spacing: 6,
        runSpacing: 3,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (list > price)
            Text(makeupPrice(list),
                style: TextStyle(
                    decoration: TextDecoration.lineThrough,
                    color: context.gxMutedInk)),
          Text(makeupPrice(price),
              style: TextStyle(
                  color: makeupAccent(context),
                  fontWeight: FontWeight.w900,
                  fontSize: 16)),
          if (item['discountPct'] case final num pct
              when pct > 0 && list > price)
            _tag(context, '−$pct%', makeupAccent(context)),
          if (item['priceUnit'] case final String unit when unit.isNotEmpty)
            Text(unit,
                style: TextStyle(color: context.gxMutedInk, fontSize: 12)),
        ]),
    if (gst.isNotEmpty)
      Text(gst, style: TextStyle(fontSize: 12, color: context.gxMutedInk)),
  ]);
}

Widget _panel(BuildContext context, List<Widget> children) => Container(
      decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.gx.border)),
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: children),
    );

class _Detail extends StatelessWidget {
  const _Detail(this.item, this.review);
  final MakeupItem item;
  final ValueChanged<bool> review;

  List<Widget> _inclusions(BuildContext context) {
    final draft = MakeupPackageDraft(initial: item);
    final groups =
        draft.current == null ? <String, List<String>>{} : draft.includedGroups;
    final count = groups.values.fold<int>(0, (n, labels) => n + labels.length);
    final extras = (item['extraAddons'] as List? ?? const []).whereType<Map>();
    final flags = (item['addonFlags'] as List? ?? const [])
        .map((id) => MakeupPackageCatalog.flags[id])
        .whereType<String>();
    return [
      if (count > 0) ...[
        _label(context, 'Included in package ($count)'),
        for (final group in groups.entries)
          _panel(context, [
            Text(MakeupPackageCatalog.groups[group.key]!,
                style: TextStyle(
                    color: makeupHeading(context),
                    fontWeight: FontWeight.w700)),
            for (final label in group.value) Text('• $label'),
          ]),
      ] else if (item['includes'] case final String text
          when text.isNotEmpty) ...[
        _label(context, 'Included in package'),
        _panel(context, [Text(text)]),
      ],
      _label(context, 'Optional add-ons (${extras.length})'),
      if (extras.isEmpty)
        const Text('No extra add-ons.')
      else
        _panel(context, [
          for (final extra in extras)
            Text(
                '• ${extra['label']} — ${makeupPrice((extra['price'] as num).round())}'),
        ]),
      if (flags.isNotEmpty) ...[
        _label(context, 'Extra charges'),
        _panel(context, [for (final label in flags) Text('• $label')]),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final package = item['kind'] == 'PACKAGE';
    final description = _description(item);
    return _page(
        context,
        package ? 'Package' : 'Service',
        [
          _photo(context, item),
          const SizedBox(height: 16),
          Text(item['name'],
              style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: makeupHeading(context))),
          if (package)
            Text(
                [
                  item['level'],
                  MakeupPackageCatalog.categories[item['packageCategory']],
                  item['gender'] == 'male' ? 'Men' : 'Women',
                  if (_eventLabels(item).isNotEmpty) _eventLabels(item),
                ].whereType<String>().join(' · '),
                style: TextStyle(color: context.gxMutedInk)),
          if (description.isNotEmpty)
            Text(description, style: TextStyle(color: context.gxMutedInk)),
          const SizedBox(height: 14),
          _panel(context, [
            const Text('Price', style: TextStyle(fontWeight: FontWeight.w700)),
            _price(context, item),
            if (item['setupIncluded'] case final String value)
              Text('Setup · $value'),
            if (item['transport'] case final String value)
              Text('Transport · $value'),
          ]),
          if (package) ..._inclusions(context),
        ],
        footer: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (package)
                MakeupAction(
                    label: 'Customise Requirement',
                    outlined: true,
                    onPressed: () => review(true)),
              MakeupAction(
                  label:
                      package ? 'Initiate Interest' : 'Add and send interest',
                  onPressed: () => review(false)),
            ]));
  }
}

class _Interest extends ConsumerStatefulWidget {
  const _Interest(this.studio, this.query, this.items,
      {required this.customise});
  final MakeupStudio studio;
  final MakeupSearch query;
  final List<MakeupItem> items;
  final bool customise;

  @override
  ConsumerState<_Interest> createState() => _InterestState();
}

class _InterestState extends ConsumerState<_Interest> {
  // A retry after losing the response must not create a second interest.
  final _requestId = const Uuid().v4();
  final _form = GlobalKey<FormState>();
  String _notes = '';
  bool _sending = false;
  String? _sentId;

  Future<void> _send() async {
    if (_sending || _sentId != null || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      final request = widget.query.request(
        requestId: _requestId,
        studio: widget.studio,
        items: widget.items,
        notes: _notes,
        customise: widget.customise,
      );
      final result = await ref.read(eventsRepositoryProvider).create(request);
      if (mounted) setState(() => _sentId = result['id'] as String);
    } catch (error) {
      if (mounted) _message(context, eventError(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _line(String name, Widget value) => Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(name, style: TextStyle(color: context.gxMutedInk)),
            value
          ]);

  @override
  Widget build(BuildContext context) {
    final services = widget.items.first['kind'] == 'ITEM';
    final done = _sentId != null;
    // Keep the form mounted even when a long service list puts the note
    // outside the viewport. The fixed footer can be pressed at any time.
    return PopScope(
        canPop: !_sending,
        child: _page(
            context,
            done ? 'Interest Sent' : 'Send Interest',
            [
              Form(
                  key: _form,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (done) ...[
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                                color: context.gxSuccessSurface,
                                borderRadius: BorderRadius.circular(14)),
                            child: Text(
                                'Interest sent. The studio will contact you on Gixbee.',
                                style: TextStyle(
                                    color: context.gxSuccessInk,
                                    fontWeight: FontWeight.w800)),
                          ),
                          const SizedBox(height: 14),
                          MakeupAction(
                              label: 'View Interest Details',
                              onPressed: () => _open(context,
                                  EventPlanDetailScreen(planId: _sentId!))),
                          const SizedBox(height: 8),
                          MakeupAction(
                              label: 'View My Interests',
                              outlined: true,
                              onPressed: () => _open(
                                  context,
                                  const EventPlansScreen(
                                      interestService: 'MAKEUP'))),
                          const SizedBox(height: 16),
                        ],
                        _panel(context, [
                          _line('Studio', Text(widget.studio.name)),
                          _line('Date', Text(makeupDate(widget.query.day))),
                          _line(
                              'Location', Text(widget.query.city.displayName)),
                        ]),
                        for (final item in widget.items)
                          _panel(context, [
                            _line(item['name'], _price(context, item)),
                            if (services)
                              Text(item['audience'] == 'men' ? 'Men' : 'Women',
                                  style: TextStyle(color: context.gxMutedInk)),
                          ]),
                        if (services)
                          _panel(context, [
                            _line(
                                'Estimated total',
                                Text(makeupPrice(makeupTotal(widget.items)),
                                    style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                        color: makeupAccent(context)))),
                          ]),
                        if (done && _notes.isNotEmpty)
                          _panel(context, [
                            const Text('Requirements',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                            Text(_notes)
                          ])
                        else if (!done && (widget.customise || services))
                          TextFormField(
                            minLines: 3,
                            maxLines: 6,
                            maxLength: 400,
                            enabled: !_sending,
                            onChanged: (value) => _notes = value.trim(),
                            autovalidateMode:
                                AutovalidateMode.onUserInteraction,
                            validator: (value) => widget.customise &&
                                    (value == null || value.trim().isEmpty)
                                ? 'Type your custom requirements'
                                : null,
                            decoration: InputDecoration(
                              labelText: widget.customise
                                  ? 'Requirements *'
                                  : 'Notes (optional)',
                              hintText: widget.customise
                                  ? 'Type your custom requirements'
                                  : 'Venue, timing, or anything the studio should know',
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14)),
                            ),
                          ),
                      ])),
            ],
            footer: done
                ? null
                : MakeupAction(
                    label: _sending ? 'Sending…' : 'Send Interest',
                    onPressed: _sending ? null : _send)));
  }
}
