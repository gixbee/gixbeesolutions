import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/events_repository.dart';
import '../../repositories/business_repository.dart';
import '../business/service_subscription_screen.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import 'event_service_browser.dart';
import 'makeup_package_catalog.dart';
import 'makeup_package_price.dart';
import 'makeup_package_wizard_screen.dart';
import 'makeup_service_wizard.dart';

class MakeupHub extends ConsumerStatefulWidget {
  const MakeupHub({super.key, required this.business});
  final Business business;
  @override
  ConsumerState<MakeupHub> createState() => _MakeupHubState();
}

class _MakeupHubState extends ConsumerState<MakeupHub> {
  final _search = TextEditingController();
  bool _packages = true, _loading = true, _saving = false;
  String? _level, _category, _error;
  Map<String, dynamic> _catalogue = {};
  int _revision = 0;
  List<Map<String, dynamic>> get _items =>
      List<Map<String, dynamic>>.from(_catalogue['items'] ?? []);
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _apply(Map<String, dynamic> response) {
    _catalogue = Map<String, dynamic>.from(response['catalogue'] ?? {});
    _revision = (response['revision'] as num?)?.toInt() ?? 0;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await ref
          .read(eventsRepositoryProvider)
          .catalogue(widget.business.id, 'MAKEUP');
      if (mounted) _apply(response);
    } catch (e) {
      _error = eventError(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _write(List<Map<String, dynamic>> items) async {
    if (_saving) throw StateError('A save is already in progress');
    setState(() => _saving = true);
    try {
      final result = await ref.read(eventsRepositoryProvider).saveCatalogue(
          widget.business.id, 'MAKEUP', _revision, {
        ..._catalogue,
        'photos': _catalogue['photos'] ?? [],
        'items': items
      });
      if (mounted) {
        ref.invalidate(serviceSubscriptionProvider(widget.business.id));
        _apply(result);
      }
    } catch (error) {
      if (mounted) await handleServiceRestriction(context, ref, widget.business, error);
      rethrow;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _reset() {
    _search.clear();
    _level = null;
    _category = null;
  }

  Future<void> _edit([Map<String, dynamic>? original]) async {
    if (_packages && original == null &&
        !await allowServiceFeature(context, ref, widget.business, ServiceFeature.packages)) return;
    if (!mounted) return;
    final items = _items;
    Future<void> save(Map<String, dynamic> entry) async {
      final next = [...items];
      if (original == null) {
        next.add(entry);
      } else {
        next[items.indexWhere((item) => item['id'] == original['id'])] = entry;
      }
      await _write(next);
    }

    final result = await Navigator.push<bool>(
        context,
        ModuleRoute.business(
            builder: (_) => _packages
                ? MakeupPackageWizardScreen(
                    business: widget.business,
                    initial: original,
                    items: items,
                    canActivate: original?['active'] == false
                        ? () => allowServiceFeature(context, ref, widget.business,
                            ServiceFeature.packages)
                        : null,
                    onSave: save)
                : MakeupServiceWizard(initial: original, onSave: save)));
    if (mounted && result == true) setState(_reset);
  }

  Future<void> _remove(Map<String, dynamic> item) async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Delete package?'),
                content: Text('Remove “${item["name"]}” from your packages?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Delete')),
                ]));
    if (!mounted || yes != true) return;
    try {
      await _write(_items..removeWhere((row) => row['id'] == item['id']));
      if (mounted) showGxSnack(context, 'Package deleted');
    } catch (e) {
      if (mounted) showGxSnack(context, eventError(e));
    }
  }

  String _tags(Map<String, dynamic> item) {
    final gender = item['gender'];
    final events = MakeupPackageCatalog.events[gender] ?? {};
    return [
      if (item['level'] != null) item['level'],
      if (gender != null) gender == 'male' ? 'Men' : 'Women',
      if (item['audience'] != null) item['audience'] == 'men' ? 'Men' : 'Women',
      for (final id in item['eventsCovered'] ?? [])
        if (events[id] != null) events[id],
      if (item['priceUnit'] != null) item['priceUnit'],
    ].join(' • ');
  }

  Widget _card(BuildContext context, Map<String, dynamic> item) {
    final photo = (item['photos'] as List?)?.firstOrNull?.toString();
    final live = item['active'] != false;
    final summary =
        (_packages ? item['includes'] : item['description'])?.toString() ?? '';
    final theme = Theme.of(context);
    return Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: eventPhoto(photo, width: 56, height: 60) ??
                            Container(
                                width: 52,
                                height: 52,
                                color: theme.colorScheme.primaryContainer,
                                child: Icon(
                                    _packages
                                        ? Icons.inventory_2_outlined
                                        : Icons.brush_outlined,
                                    color: businessAccent(context)))),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(item['name'] ?? '',
                              style: theme.textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold)),
                          if (_packages) Text(item['category'] ?? ''),
                          Text(_tags(item)),
                        ])),
                  ]),
                  if (summary.isNotEmpty)
                    Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(summary,
                            maxLines: 3, overflow: TextOverflow.ellipsis)),
                  const Divider(),
                  Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(makeupMoney((item['price'] as num?)?.round() ?? 0),
                            style: theme.textTheme.titleMedium?.copyWith(
                                color: businessAccent(context),
                                fontWeight: FontWeight.w800)),
                        if ((item['discountPct'] ?? 0) > 0)
                          Text('${item["discountPct"]}% off'),
                        Text(live ? 'Published' : 'Draft',
                            style: TextStyle(
                                color: live
                                    ? businessAccent(context)
                                    : theme.hintColor)),
                      ]),
                  Wrap(alignment: WrapAlignment.end, children: [
                    TextButton.icon(
                        onPressed: _saving ? null : () => _edit(item),
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit')),
                    if (_packages)
                      TextButton.icon(
                          onPressed: _saving ? null : () => _remove(item),
                          style: TextButton.styleFrom(
                              foregroundColor: theme.colorScheme.error),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Delete')),
                  ])
                ])));
  }

  Widget _list(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final rows =
        _items.where((i) => (i['kind'] == 'PACKAGE') == _packages).toList();
    final matches = rows.where((i) {
      if (_level != null && i['level'] != _level) return false;
      if (_category != null && i['packageCategory'] != _category) return false;
      return [
        i['name'],
        i['category'],
        i['includes'],
        i['description'],
        _tags(i)
      ].join(' ').toLowerCase().contains(query);
    }).toList();
    return RefreshIndicator(
        onRefresh: _load,
        child: ListView.builder(
            padding: const EdgeInsets.all(14),
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: matches.length + 1,
            itemBuilder: (context, index) {
              if (index > 0) return _card(context, matches[index - 1]);
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: true, label: Text('Packages')),
                          ButtonSegment(
                              value: false,
                              label: Text('Individual Services',
                                  textAlign: TextAlign.center)),
                        ],
                        selected: {_packages},
                        onSelectionChanged: (values) => setState(() {
                              _packages = values.single;
                              _reset();
                            })),
                    const SizedBox(height: 14),
                    if (rows.isNotEmpty) ...[
                      TextField(
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                              hintText: _packages
                                  ? 'Search packages'
                                  : 'Search services',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: query.isEmpty
                                  ? null
                                  : IconButton(
                                      onPressed: () => setState(_search.clear),
                                      icon: const Icon(Icons.close)))),
                      if (_packages) ...[
                        _filterRow([
                          for (final level in [
                            null,
                            ...MakeupPackageCatalog.levels
                          ])
                            ChoiceChip(
                                showCheckmark: false,
                                label: Text(level ?? 'All levels'),
                                selected: level == _level,
                                onSelected: (_) =>
                                    setState(() => _level = level))
                        ]),
                        _filterRow([
                          for (final category in [
                            null,
                            ...MakeupPackageCatalog.categories.keys
                          ])
                            ChoiceChip(
                                showCheckmark: false,
                                label: Text(
                                    MakeupPackageCatalog.categories[category] ??
                                        'All categories'),
                                selected: category == _category,
                                onSelected: (_) =>
                                    setState(() => _category = category))
                        ]),
                      ],
                      Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                                '${matches.length} of ${rows.length} ${_packages ? "packages" : "services"}'),
                            if (query.isNotEmpty ||
                                _category != null ||
                                _level != null)
                              TextButton(
                                  onPressed: () => setState(_reset),
                                  child: const Text('Clear filters')),
                          ]),
                      const SizedBox(height: 10),
                    ],
                    if (matches.isEmpty)
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 36),
                          child: Text(
                              rows.isNotEmpty
                                  ? 'No results. Try clearing your filters.'
                                  : _packages
                                      ? 'Create your first makeup or grooming package.'
                                      : 'Add your first individual service and set your price.',
                              textAlign: TextAlign.center)),
                  ]);
            }));
  }

  Widget _filterRow(List<Widget> choices) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final choice in choices)
          Padding(padding: const EdgeInsets.only(right: 6), child: choice)
      ]));

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
      builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Packages & Services'), actions: [
            IconButton(
                onPressed: _loading || _saving ? null : _load,
                icon: const Icon(Icons.refresh),
                tooltip: 'Reload')
          ]),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? ListView(padding: const EdgeInsets.all(18), children: [
                      Text(_error!),
                      TextButton(onPressed: _load, child: const Text('Retry'))
                    ])
                  : SafeArea(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                          if (_saving) const LinearProgressIndicator(),
                          Expanded(
                              child: AbsorbPointer(
                                  absorbing: _saving, child: _list(context))),
                          Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                              child: FilledButton.icon(
                                  onPressed: _saving ? null : () => _edit(),
                                  icon: const Icon(Icons.add),
                                  label: Text(_packages
                                      ? 'Create Package'
                                      : 'Add Individual Service'))),
                        ]))));
}
