import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'decoration_catalog.dart';
import 'decoration_customer_model.dart' show decorPrice;
import 'event_service_browser.dart' show eventPhoto;

class DecorationHub extends StatefulWidget {
  const DecorationHub(
      {super.key,
      required this.items,
      required this.onCreate,
      required this.onEdit,
      required this.onDelete});
  final List<Map<String, dynamic>> items;
  final ValueChanged<bool> onCreate;
  final ValueChanged<int> onEdit, onDelete;

  @override
  State<DecorationHub> createState() => _DecorationHubState();
}

class _DecorationHubState extends State<DecorationHub>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  bool _packages = true;
  String _query = '';
  String? _category, _level;
  bool? _active;

  bool _matches(Map<String, dynamic> item) {
    if ((item['kind'] == 'PACKAGE') != _packages) return false;
    if (_active != null && _active != (item['active'] != false)) return false;
    if (_packages && _level != null && item['level'] != _level) return false;
    if (_packages &&
        _category != null &&
        item['packageCategory'] != _category) {
      return false;
    }
    return [
      item['name'],
      item['category'],
      item['community'],
      item['otherFunctionName'],
      DecorationCatalog.functions[item['otherFunctionType']]
    ].whereType<String>().join(' ').toLowerCase().contains(_query);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final packages =
        widget.items.where((item) => item['kind'] == 'PACKAGE').length;
    final results = widget.items.indexed.where((entry) => _matches(entry.$2));
    final count = _packages ? packages : widget.items.length - packages;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
              value: true,
              label: Text('Packages ($packages)', textAlign: TextAlign.center)),
          ButtonSegment(
              value: false,
              label: Text(
                  'Individual Services (${widget.items.length - packages})',
                  textAlign: TextAlign.center)),
        ],
        selected: {_packages},
        onSelectionChanged: (selection) => setState(() {
          _packages = selection.single;
          _active = null;
          _query = '';
        }),
      ),
      const SizedBox(height: 16),
      if (count > 0) ...[
        TextField(
          key: ValueKey(_packages),
          decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              labelText: _packages ? 'Search packages' : 'Search services'),
          onChanged: (value) =>
              setState(() => _query = value.trim().toLowerCase()),
        ),
        Wrap(spacing: 6, children: [
          for (final (value, label) in const [
            (null, 'All'),
            (true, 'Live'),
            (false, 'Draft')
          ])
            ChoiceChip(
                label: Text(label),
                selected: _active == value,
                onSelected: (_) => setState(() => _active = value)),
        ]),
        if (_packages) ...[
          Wrap(spacing: 6, children: [
            for (final category in DecorationCatalog.categories.entries)
              FilterChip(
                  label: Text(category.value, overflow: TextOverflow.ellipsis),
                  selected: _category == category.key,
                  onSelected: (selected) => setState(
                      () => _category = selected ? category.key : null)),
          ]),
          Wrap(spacing: 6, children: [
            for (final level in DecorationCatalog.levels)
              FilterChip(
                  label: Text(level),
                  selected: _level == level,
                  onSelected: (selected) =>
                      setState(() => _level = selected ? level : null)),
          ]),
        ],
        const SizedBox(height: 8),
      ],
      if (results.isEmpty)
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Column(children: [
              Icon(
                  _packages
                      ? Icons.inventory_2_outlined
                      : Icons.celebration_outlined,
                  size: 42,
                  color: businessAccent(context)),
              const SizedBox(height: 8),
              Text(
                  count > 0
                      ? 'No listings match your filters.'
                      : _packages
                          ? 'No packages yet'
                          : 'No individual services yet',
                  style: Theme.of(context).textTheme.titleMedium),
            ])),
      GxButton(
          label: _packages ? 'Create Package' : 'Add Individual Service',
          icon: Icons.add,
          onTap: widget.items.length >= 150
              ? null
              : () => widget.onCreate(_packages)),
      if (widget.items.length >= 150)
        const Text('Catalogue limit reached (150 listings).'),
      const SizedBox(height: 12),
      for (final (index, item) in results) _card(context, index, item),
      const Divider(height: 26),
    ]);
  }

  Widget _card(BuildContext context, int index, Map<String, dynamic> item) {
    final live = item['active'] != false;
    final name = item['name']?.toString() ?? 'Untitled';
    final cover = (item['photos'] as List?)?.whereType<String>().firstOrNull;
    final components =
        (item['components'] as List? ?? const []).whereType<Map>();
    final extra = components.where((entry) => entry['extra'] == true).length;
    final pricing = [
      if (item['price'] case final num price) decorPrice(price.round()),
      if (item['priceUnit'] != null) item['priceUnit'],
      if ((item['discountPct'] ?? 0) != 0) '${item['discountPct']}% off',
    ].join(' · ');
    final details = [
      if (item['addon'] == true) 'Optional add-on',
      item['level'],
      item['category'],
      item['community'] == 'Others'
          ? item['otherCommunity']
          : item['community'],
      item['otherFunctionType'] == 'other'
          ? item['otherFunctionName']
          : DecorationCatalog.functions[item['otherFunctionType']],
    ].whereType<String>().where((part) => part.isNotEmpty).join(' · ');
    final theme = Theme.of(context).textTheme;
    final green = businessAccent(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (eventPhoto(cover, width: 72, height: 72)
                  case final photo?) ...[
                photo,
                const SizedBox(width: 12),
              ],
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(live ? 'Live' : 'Draft',
                        style: theme.labelLarge
                            ?.copyWith(color: live ? green : context.gx.ink)),
                    Text(name,
                        style: theme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold)),
                    if (details.isNotEmpty) Text(details),
                  ])),
            ]),
            if (components.isNotEmpty)
              Text('${components.length - extra} included · $extra extra'),
            if (pricing.isNotEmpty)
              Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(pricing,
                      style: theme.titleMedium?.copyWith(color: green))),
            const Divider(),
            Wrap(alignment: WrapAlignment.spaceBetween, children: [
              TextButton.icon(
                  onPressed: () => widget.onEdit(index),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit')),
              if (live)
                IconButton(
                    tooltip: 'Copy listing details',
                    icon: const Icon(Icons.copy_outlined),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(
                          text: [name, details, pricing, item['description']]
                              .whereType<String>()
                              .where((line) => line.isNotEmpty)
                              .join('\n')));
                      if (context.mounted) {
                        showGxSnack(context, 'Listing details copied');
                      }
                    }),
              TextButton.icon(
                  onPressed: () => widget.onDelete(index),
                  style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete')),
            ]),
          ])),
    );
  }
}
