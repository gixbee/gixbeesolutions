import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import 'photography_customer_flow_screen.dart';
import 'photography_offer_preview.dart';
import 'photography_owner_pricing.dart';
import 'photography_package_wizard_screen.dart';
import 'photography_service_wizard_screen.dart';

typedef _Item = Map<String, dynamic>;

/// The catalogue remains the source of truth after every successful write.
/// Retain only the selected ID so the detail page always shows the saved row.
class PhotographyOfferings extends StatefulWidget {
  const PhotographyOfferings({
    super.key,
    required this.business,
    this.photos = const [],
    required this.items,
    required this.packages,
    required this.busy,
    required this.onSave,
    required this.onReload,
  });
  final Business business;
  final List<String> photos;
  final List<Map<String, dynamic>> items;
  final bool? packages;
  final bool busy;
  final Future<bool> Function(Map<String, dynamic>) onSave;
  final Future<void> Function() onReload;
  @override
  State<PhotographyOfferings> createState() => _PhotographyOfferingsState();
}

class _PhotographyOfferingsState extends State<PhotographyOfferings> {
  late bool _packages = widget.packages ?? true;
  String _status = 'all';
  String _search = '';
  String? _selected;
  String get _noun => _packages ? 'package' : 'service';

  void _back() => setState(() => _selected = null);
  void _select(_Item offer) => setState(() => _selected = offer['id']);
  Future<void> _edit([_Item? item, int? section]) async {
    await Navigator.push(
      context,
      ModuleRoute.business(
        builder: (_) => _packages
            ? PhotographyPackageWizardScreen(
                package: item,
                section: section,
                onSave: widget.onSave,
              )
            : PhotographyServiceWizardScreen(
                otherCategories: {
                  for (final row in widget.items)
                    if (row['kind'] == 'ITEM' &&
                        row['id'] != item?['id'] &&
                        row['category'] is String &&
                        PhotographyOwnerPrice.status(row) != 'archived')
                      row['category'] as String,
                },
                service: item,
                section: section,
                onSave: widget.onSave,
              ),
      ),
    );
  }

  Future<void> _archive(_Item item) async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Archive $_noun?'),
        content: Text(
          '“${item['name']}” will be hidden from new customers. Existing bookings keep their saved details.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Archive'),
          ),
        ],
      ),
    );
    if (answer == true && mounted) await _statusChange(item, 'archived');
  }

  Future<void> _statusChange(_Item item, String status) async {
    if (widget.busy) return;
    if (status == 'active' && PhotographyOwnerPrice.status(item) == 'draft') {
      final issue = PhotographyOwnerPrice.validate(item);
      if (issue != null) {
        showGxSnack(context, issue);
        return;
      }
    }
    await widget.onSave({
      ...item,
      'ownerStatus': status,
      'active': status == 'active',
    });
  }

  Future<void> _duplicate(_Item item) async {
    if (widget.items.length >= 150) {
      showGxSnack(context, 'Your catalogue already contains 150 offerings.');
      return;
    }
    final id = const Uuid().v4();
    final base = (item['name'] as String).characters.take(143);
    final ok = await widget.onSave({
      ...item,
      'id': id,
      'name': '$base (copy)',
      'active': false,
      'ownerStatus': 'draft',
    });
    if (ok && mounted) {
      setState(() {
        _selected = id;
        _status = 'draft';
        _search = '';
      });
    }
  }

  Future<void> _preview(_Item item, {bool pdf = false}) async {
    final studio = widget.business;
    await Navigator.push(
      context,
      ModuleRoute.business(
        builder: (_) => pdf
            ? PhotographyOfferPreview(business: studio, offer: item)
            : PhotographyCustomerDetailScreen(
                vendor: {
                  'businessId': studio.id,
                  'name': studio.name,
                  'catalogue': {'photos': widget.photos},
                },
                item: item,
                cityId: studio.cityId ?? '',
                eventType: '',
                date: DateTime.now(),
                guests: 1,
                location: studio.address ?? '',
                need: _packages ? 'wedding' : 'event',
                preview: true,
              ),
      ),
    );
  }

  Future<void> _price(_Item item) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _PriceEditor(offer: item, save: widget.onSave),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected =
        widget.items.where((i) => i['id'] == _selected).firstOrNull;
    return PopScope(
      canPop: !widget.busy && selected == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !widget.busy) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            selected != null
                ? 'Manage $_noun'
                : _packages
                    ? 'Wedding packages'
                    : 'Individual services',
          ),
          leading: selected == null ? null : BackButton(onPressed: _back),
          actions: [
            if (selected == null)
              IconButton(
                tooltip: 'Reload saved catalogue',
                onPressed: widget.busy ? null : widget.onReload,
                icon: const Icon(Icons.refresh),
              ),
          ],
        ),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: widget.busy,
            child: Column(
              children: [
                if (widget.busy) const LinearProgressIndicator(),
                Expanded(
                  child: selected == null ? _catalogue() : _manage(selected),
                ),
                if (selected == null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed:
                            widget.items.length >= 150 ? null : () => _edit(),
                        icon: const Icon(Icons.add),
                        label: Text(
                          _packages
                              ? 'Add wedding package'
                              : 'Add individual service',
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _catalogue() {
    final all = widget.items.where(
      (i) => (i['kind'] == 'PACKAGE') == _packages,
    );
    final matches = PhotographyOwnerPrice.visible(
      widget.items,
      packages: _packages,
      status: _status,
      search: _search,
    );
    final active = all.where((i) => i['active'] != false).length;
    final total =
        all.where((i) => PhotographyOwnerPrice.status(i) != 'archived').length;
    final filtering = _search.trim().isNotEmpty || _status != 'all';
    final empty = filtering || total > 0;
    return RefreshIndicator(
      onRefresh: widget.onReload,
      child: ListView(
        key: const ValueKey('photography-catalogue'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.packages == null) ...[
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: true, label: Text('Packages')),
                ButtonSegment(value: false, label: Text('Services')),
              ],
              selected: {_packages},
              onSelectionChanged: (v) => setState(() {
                _packages = v.single;
                _status = 'all';
                _search = '';
              }),
            ),
            const SizedBox(height: 14),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  '${matches.length} $_noun${matches.length == 1 ? '' : 's'}${filtering ? '' : ' · $active active'}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: DropdownButtonFormField<String>(
                  key: ValueKey((_packages, _status)),
                  initialValue: _status,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                  items: [
                    for (final e in {
                      'all': 'All ${_noun}s',
                      'active': 'Active',
                      'paused': 'Paused',
                      'draft': 'Draft',
                      'archived': 'Archived',
                    }.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: Text(
                          e.value,
                          style: const TextStyle(fontSize: 14),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (s) {
                    if (s != null) setState(() => _status = s);
                  },
                ),
              ),
            ],
          ),
          if (total > 3 || _search.isNotEmpty) ...[
            const SizedBox(height: 12),
            TextFormField(
              key: ValueKey(_packages),
              initialValue: _search,
              onChanged: (v) => setState(() => _search = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search ${_noun}s',
              ),
            ),
          ],
          if (matches.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Column(
                children: [
                  Icon(
                    _packages
                        ? Icons.camera_alt_outlined
                        : Icons.photo_library_outlined,
                    size: 48,
                    color: businessAccent(context),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    empty
                        ? 'No matching ${_noun}s'
                        : _packages
                            ? 'No wedding packages yet'
                            : 'No individual services yet',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 18,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    empty
                        ? 'Change the status or search.'
                        : _packages
                            ? 'Add your first wedding package.'
                            : 'Add the services customers can book.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          for (final offer in matches) ...[
            const SizedBox(height: 12),
            _offerCard(offer, manage: false),
          ],
        ],
      ),
    );
  }

  Widget _toggle(_Item item, String status) {
    final active = status == 'active';
    final color = active
        ? businessAccent(context)
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final current = active || status == 'paused';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (current)
          Semantics(
            label: 'Visible to customers, ${item['name']}',
            child: Switch(
              value: active,
              onChanged: (v) => _statusChange(item, v ? 'active' : 'paused'),
            ),
          ),
        Text(
          switch (status) {
            'active' => 'Active',
            'paused' => 'Paused',
            'draft' => 'Draft',
            _ => 'Archived',
          },
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 13,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _offerCard(_Item item, {required bool manage}) {
    final status = PhotographyOwnerPrice.status(item);
    final draft = status == 'draft', archived = status == 'archived';
    final current = !draft && !archived;
    final functions = item['functions'] as List? ?? const [];
    final title = item['name'] as String;
    final sub = _packages
        ? [
            if (item['packageLevel'] != null) item['packageLevel'],
            '${functions.length} function${functions.length == 1 ? '' : 's'}',
          ].join(' · ')
        : item['category'] ?? 'Photography';
    final accent = businessAccent(context);
    return Card(
      key: ValueKey(item['id']),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Row(
              spacing: 10,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .09),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    _packages
                        ? Icons.camera_alt_outlined
                        : Icons.image_outlined,
                    color: accent,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(sub, style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                if (!current)
                  _toggle(item, status)
                else
                  PopupMenuButton<String>(
                    tooltip: 'PDF options for $title',
                    onSelected: (_) => _preview(item, pdf: true),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'pdf',
                        child: Text('Preview & download PDF'),
                      ),
                    ],
                  ),
              ],
            ),
            const Divider(height: 1),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      draft ? 'Draft price' : 'Customer price',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    Text(
                      PhotographyOwnerPrice.money(item['price']),
                      style: TextStyle(
                        color: accent,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if ((item['discountPct'] ?? 0) > 0)
                      Text(
                        '${item['discountPct']}% discount',
                        style: TextStyle(fontSize: 12, color: accent),
                      ),
                  ],
                ),
                if (current) _toggle(item, status),
                if (!manage)
                  OutlinedButton(
                    onPressed: () => _select(item),
                    child: Text(draft ? 'Finish setup' : 'Manage'),
                  )
                else if (!archived)
                  OutlinedButton(
                    onPressed: () => _price(item),
                    child: const Text('Edit price'),
                  ),
              ],
            ),
            if (manage) ...[
              if (status != 'active')
                Text(switch (status) {
                  'paused' => 'Paused. Existing bookings remain unchanged.',
                  'draft' => 'Review the details before publishing.',
                  _ => 'Archived. This is hidden from new customers.',
                }),
              if (!current)
                FilledButton(
                  onPressed: () => _statusChange(item, 'active'),
                  child: Text(
                    archived ? 'Restore & publish' : 'Publish $_noun',
                  ),
                ),
              if (draft)
                OutlinedButton(
                  onPressed: () => _edit(item),
                  child: const Text('Continue guided setup'),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _manage(_Item item) {
    final sections = _packages ? photoPackageSections : photoServiceSections;
    final archived = PhotographyOwnerPrice.status(item) == 'archived';
    final accent = businessAccent(context);
    Widget row(
      String title,
      IconData icon,
      VoidCallback action, {
      String? subtitle,
      bool danger = false,
    }) =>
        ListTile(
          leading: Icon(
            icon,
            color: danger ? Theme.of(context).colorScheme.error : accent,
          ),
          title: Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: danger ? Theme.of(context).colorScheme.error : null,
            ),
          ),
          subtitle: subtitle == null || subtitle.isEmpty
              ? null
              : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right, size: 20),
          onTap: action,
        );
    return ListView(
      key: ValueKey(_selected),
      padding: const EdgeInsets.all(16),
      children: [
        _offerCard(item, manage: true),
        const SizedBox(height: 20),
        const Text(
          'Edit details',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (index, section) in sections.indexed) ...[
                if (index > 0) const Divider(height: 1, indent: 54),
                row(
                  section.$1,
                  section.$2,
                  () => _edit(item, index),
                  subtitle: photoSectionSummary(item, index),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'More',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              row(
                'Preview customer details',
                Icons.visibility_outlined,
                () => _preview(item),
                subtitle: archived || item['active'] == false
                    ? 'Private preview'
                    : 'View the information customers see',
              ),
              if (_packages)
                row(
                  'Duplicate as draft',
                  Icons.copy_outlined,
                  () => _duplicate(item),
                  subtitle: 'Reuse this package without changing the original',
                ),
              if (!archived)
                row(
                  'Archive $_noun',
                  Icons.archive_outlined,
                  () => _archive(item),
                  danger: true,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PriceEditor extends StatefulWidget {
  const _PriceEditor({required this.offer, required this.save});
  final _Item offer;
  final Future<bool> Function(_Item) save;
  @override
  State<_PriceEditor> createState() => _PriceEditorState();
}

class _PriceEditorState extends State<_PriceEditor> {
  late final _price = TextEditingController(
    text: '${widget.offer['listPrice'] ?? widget.offer['price']}',
  );
  late final _discount = TextEditingController(
    text: '${widget.offer['discountPct'] ?? 0}',
  );
  int? get _base => int.tryParse(_price.text.trim());
  int? get _pct =>
      _discount.text.trim().isEmpty ? 0 : int.tryParse(_discount.text.trim());
  int? get _amount => PhotographyOwnerPrice.discounted(_base ?? 0, _pct ?? -1);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _price.dispose();
    _discount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final amount = _amount;
    if (amount == null || amount < 1) {
      setState(
        () => _error =
            'Enter a price of ₹1–₹1,00,00,000 and a discount of 0–90%. The final price must be at least ₹1.',
      );
      return;
    }
    setState(() => _saving = true);
    final saved = await widget.save({
      ...widget.offer,
      'price': amount,
      'listPrice': _base,
      'discountPct': _pct,
    });
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() {
        _saving = false;
        _error =
            'Could not save the new price. Try again or reload the catalogue.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            18,
            0,
            18,
            MediaQuery.viewInsetsOf(context).bottom + 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Text('Edit price', style: Theme.of(context).textTheme.titleLarge),
              Text(widget.offer['name']),
              for (final (label, ctrl) in [
                ('List price including GST (₹)', _price),
                ('Discount (%)', _discount),
              ])
                TextField(
                  controller: ctrl,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: label),
                  onChanged: (_) => setState(() => _error = null),
                ),
              Text(
                'Customer price  ${_amount == null ? '—' : PhotographyOwnerPrice.money(_amount)}',
                style: TextStyle(
                  color: businessAccent(context),
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Text('Existing bookings keep their agreed price.'),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save price'),
              ),
            ],
          ),
        ),
      );
}
