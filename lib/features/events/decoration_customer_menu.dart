part of 'decoration_customer_screen.dart';

String _nonEmpty(Iterable<dynamic> parts) =>
    parts.whereType<String>().where((v) => v.trim().isNotEmpty).join(' · ');

String _tag(DecorItem item) => _nonEmpty([
      item['level'],
      item['category'],
      item['community'] == 'Others'
          ? item['otherCommunity']
          : item['community'],
      item['otherFunctionType'] == 'other'
          ? item['otherFunctionName']
          : DecorationCatalog.functions[item['otherFunctionType']],
    ]);

Widget _price(BuildContext context, DecorItem item) {
  final price = (item['price'] as num).round();
  final list = (item['listPrice'] as num?)?.round() ?? price;
  return Wrap(
      spacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(decorPrice(price),
            style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 17,
                color: context.gxAccentInk)),
        if (list > price)
          Text(decorPrice(list),
              style: const TextStyle(decoration: TextDecoration.lineThrough)),
        if (list > price && item['discountPct'] != null)
          Text('${item['discountPct']}% off'),
        if (item['priceUnit'] case final String unit when unit.isNotEmpty)
          Text(unit),
        if (item['gstTreatment'] case final String gst when gst.isNotEmpty)
          Text('GST ${gst.toLowerCase()}',
              style: TextStyle(fontSize: 12, color: context.gxMutedInk)),
      ]);
}

class _Menu extends ConsumerStatefulWidget {
  const _Menu(this.vendor, this.query);
  final Decorator vendor;
  final DecorSearch query;

  @override
  ConsumerState<_Menu> createState() => _MenuState();
}

class _MenuState extends ConsumerState<_Menu> {
  late Decorator _vendor = widget.vendor;
  late DecorSearch _query = widget.query;
  late bool _services = !_vendor.packages.any((p) => _query.matches(p));
  String _level = 'All';
  bool _busy = false;
  final _selected = <String>{};
  List<DecorItem> get _picked =>
      _vendor.services.where((s) => _selected.contains(s['id'])).toList();

  Future<void> _changeDate() async {
    final day = await _chooseDate(context, _query.day);
    if (day == null || !mounted || day == _query.day) return;
    setState(() => _busy = true);
    try {
      final query = _query.change(day: day);
      final rows = await query.discover(ref.read(eventsRepositoryProvider),
          vendorId: _vendor.id);
      if (!mounted) return;
      final vendor = rows.firstOrNull;
      if (vendor == null) {
        _message(context,
            'No availability for this selection on ${decorDate(day)}. Your original date is unchanged.');
        return;
      }
      setState(() {
        _vendor = vendor;
        _query = query;
        _selected
            .retainWhere((id) => vendor.services.any((s) => s['id'] == id));
      });
    } catch (error) {
      if (mounted) _message(context, eventError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggle(String id) {
    if (!_selected.contains(id) && _selected.length >= 20) {
      return _message(context, 'Choose up to 20 services.');
    }
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _reviewServices() =>
      _open(context, _Interest(_vendor, _query, _picked, customise: true));

  void _detail(DecorItem item) => _open(
      context,
      _Detail(
        _vendor,
        _query,
        item,
        _selected,
        _toggle,
        _reviewServices,
      ));

  Widget _tile(DecorItem item) {
    final id = item['id'] as String;
    final picked = _services && _selected.contains(id);
    return Card(
        color: picked ? context.gxSuccessSurface : null,
        clipBehavior: Clip.antiAlias,
        margin: const EdgeInsets.only(bottom: 12),
        child: InkWell(
            onTap: () => _detail(item),
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_services)
                        _photo(context, decorPhotos(item).firstOrNull,
                            width: 64, height: 72),
                      if (_services) const SizedBox(width: 12),
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            if (!_services)
                              _photo(
                                  context,
                                  decorPhotos(item).firstOrNull ??
                                      _vendor.photos.firstOrNull),
                            if (_tag(item).isNotEmpty)
                              Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(_tag(item),
                                      style: TextStyle(
                                          color: context.gxMutedInk,
                                          fontSize: 13))),
                            Text('${item['name']}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 18)),
                            if (item['description'] case final String desc
                                when desc.isNotEmpty)
                              Text(desc,
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                            _price(context, item),
                            if (!_services) const Text('View package ›'),
                          ])),
                      if (_services)
                        IconButton(
                            tooltip: picked
                                ? 'Remove ${item['name']}'
                                : 'Add ${item['name']}',
                            icon: Icon(
                                picked
                                    ? Icons.check_circle
                                    : Icons.add_circle_outline,
                                color: context.gxAccentInk),
                            onPressed: () => _toggle(id)),
                    ]))));
  }

  @override
  Widget build(BuildContext context) {
    final packages = _vendor.packages
        .where((item) =>
            _query.matches(item, checkBudget: false) &&
            (_level == 'All' || item['level'] == _level))
        .toList();
    final items = _services ? _vendor.services : packages;
    final picked = _picked;
    return Scaffold(
      appBar: AppBar(title: Text(_vendor.name)),
      body: AbsorbPointer(
          absorbing: _busy,
          child: Column(children: [
            ListTile(
                leading: const Icon(Icons.calendar_today_outlined),
                title: Text(decorDate(_query.day)),
                trailing: TextButton(
                    onPressed: _changeDate, child: const Text('Change date'))),
            if (_busy) const LinearProgressIndicator(),
            Expanded(
                child: ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: items.length + 1,
                    itemBuilder: (context, index) {
                      if (index > 0) return _tile(items[index - 1]);
                      return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SegmentedButton<bool>(
                                showSelectedIcon: false,
                                segments: [
                                  const ButtonSegment(
                                      value: false, label: Text('Packages')),
                                  ButtonSegment(
                                      value: true,
                                      label: Text(
                                          'Individual Services (${_vendor.services.length})',
                                          textAlign: TextAlign.center)),
                                ],
                                selected: {_services},
                                onSelectionChanged: (set) =>
                                    setState(() => _services = set.single)),
                            const SizedBox(height: 12),
                            Text(_services
                                ? 'Tap + to combine multiple services in one interest.'
                                : 'Pick one package for your event. See package details for optional extras.'),
                            if (!_services) ...[
                              _title('Package level'),
                              _choices(
                                  _labels(['All', ...DecorationCatalog.levels]),
                                  _level,
                                  (level) => setState(() => _level = level)),
                              ..._subFilters(
                                  _query.category,
                                  _query.choice,
                                  (value) => setState(() =>
                                      _query = _query.change(choice: value))),
                            ],
                            _title(
                                '${items.length} ${_services ? 'services' : 'packages'}'),
                            if (items.isEmpty)
                              Text(_services
                                  ? 'No individual services are listed.'
                                  : 'No packages match these filters.'),
                          ]);
                    })),
          ])),
      bottomNavigationBar: !_services || picked.isEmpty
          ? null
          : _footer(Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                  Row(children: [
                    Expanded(
                        child: Text(
                            '${picked.length} selected · ${decorPrice(decorTotal(picked))}',
                            style:
                                const TextStyle(fontWeight: FontWeight.bold))),
                    TextButton(
                        onPressed:
                            _busy ? null : () => setState(_selected.clear),
                        child: const Text('Clear selection')),
                  ]),
                  FilledButton(
                      onPressed: _busy ? null : _reviewServices,
                      child: const Text('Continue')),
                ])),
    );
  }
}

class _Detail extends StatefulWidget {
  const _Detail(this.vendor, this.query, this.item, this.selection, this.toggle,
      this.continueWithServices);
  final Decorator vendor;
  final DecorSearch query;
  final DecorItem item;
  final Set<String> selection;
  final ValueChanged<String> toggle;
  final VoidCallback continueWithServices;

  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  final _addons = <String>{};
  bool _extras = false;
  DecorItem get item => widget.item;
  bool get _package => item['kind'] == 'PACKAGE';

  void _review(bool customise) {
    _open(
        context,
        _Interest(
            widget.vendor,
            widget.query,
            [
              item,
              for (final addon in widget.vendor.addons)
                if (_addons.contains(addon['id'])) addon,
            ],
            customise: customise));
  }

  List<Widget> _components() {
    final parts = (item['components'] as List? ?? []).whereType<Map>();
    final groups = <String, List<Map>>{};
    for (final part in parts) {
      if ((part['extra'] == true) != _extras) continue;
      (groups[part['category']?.toString() ?? 'Decoration'] ??= []).add(part);
    }
    return [
      if (parts.any((part) => part['extra'] == true)) ...[
        const SizedBox(height: 16),
        SegmentedButton<bool>(segments: const [
          ButtonSegment(value: false, label: Text('Included')),
          ButtonSegment(value: true, label: Text('Add-ons')),
        ], selected: {
          _extras
        }, onSelectionChanged: (set) => setState(() => _extras = set.single)),
        if (_extras)
          const Text(
              'Request these extras under Customise Requirement. The decorator will confirm the additional cost.'),
      ] else if (parts.isNotEmpty)
        _title('Included'),
      for (final group in groups.entries) ...[
        _title(group.key),
        for (final part in group.value)
          ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text('${part['name']}'),
              subtitle: Text(_nonEmpty([
                '${part['quantity']} ${part['unit']}',
                part['placement'],
                part['description'],
                if (_extras && part['extraPrice'] is num)
                  '${decorPrice((part['extraPrice'] as num).round())} / ${part['unit']}',
              ]))),
      ],
      if (widget.vendor.addons.isNotEmpty) ...[
        _title('Optional add-ons'),
        for (final addon in widget.vendor.addons)
          CheckboxListTile(
              title: Text('${addon['name']}'),
              subtitle: _price(context, addon),
              value: _addons.contains(addon['id']),
              onChanged: (checked) {
                if (checked == true && _addons.length >= 19) {
                  return _message(context, 'Choose up to 19 add-ons.');
                }
                setState(() {
                  if (checked == true) {
                    _addons.add(addon['id'] as String);
                  } else {
                    _addons.remove(addon['id']);
                  }
                });
              }),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final photos = decorPhotos(item);
    final picked = widget.selection.contains(item['id']);
    final n = widget.selection.length;
    return Scaffold(
      appBar:
          AppBar(title: Text(_package ? 'Package Details' : 'Service Details')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (photos.length < 2)
          _photo(
              context, photos.firstOrNull ?? widget.vendor.photos.firstOrNull,
              height: 210, fit: BoxFit.contain)
        else
          SizedBox(
              height: 210,
              child: PageView(children: [
                for (final photo in photos)
                  _photo(context, photo, height: 210, fit: BoxFit.contain),
              ])),
        if (photos.length > 1)
          Text('Swipe to see all ${photos.length} photos',
              textAlign: TextAlign.center),
        _title('${item['name']}'),
        Text(_tag(item)),
        _price(context, item),
        const Divider(height: 24),
        if (item['description'] case final String text when text.isNotEmpty)
          Text(text),
        for (final key in [
          'setup',
          'transport',
          'includes',
          'inclusions',
          'extras',
          'policy'
        ])
          if (item[key] != null && item[key].toString().isNotEmpty) ...[
            _title('${key[0].toUpperCase()}${key.substring(1)}'),
            Text(item[key] is List
                ? (item[key] as List).join(' · ')
                : item[key].toString()),
          ],
        if (_package) ..._components(),
      ]),
      bottomNavigationBar: _footer(Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_package) ...[
              FilledButton(
                  onPressed: () => _review(false),
                  child: const Text('Initiate Interest')),
              OutlinedButton(
                  onPressed: () => _review(true),
                  child: const Text('Customise Requirement')),
            ] else ...[
              OutlinedButton(
                  onPressed: () =>
                      setState(() => widget.toggle(item['id'] as String)),
                  child: Text(
                      picked ? 'Added · Tap to remove' : 'Add to selection')),
              if (n > 0)
                FilledButton(
                    onPressed: widget.continueWithServices,
                    child: Text(
                        'Continue with $n ${n == 1 ? 'service' : 'services'}')),
            ],
          ])),
    );
  }
}
