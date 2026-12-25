import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import 'event_service_browser.dart';
import 'makeup_package_price.dart';

typedef _Service = ({
  String id,
  String name,
  String blurb,
  String emoji,
  String audience,
  int price
});
const _services = <_Service>[
  (
    id: "ind_w_haircut",
    name: "Haircut or trim",
    blurb: "Basic shaping, layering, or split-end cleanup.",
    emoji: "💇‍♀️",
    audience: "women",
    price: 500
  ),
  (
    id: "ind_w_wash",
    name: "Hair wash and blow-dry",
    blurb: "Shampoo, conditioning, and simple heat styling.",
    emoji: "💨",
    audience: "women",
    price: 500
  ),
  (
    id: "ind_w_spa",
    name: "Hair spa",
    blurb: "Deep-conditioning mask and steam for dry or frizzy hair.",
    emoji: "🧴",
    audience: "women",
    price: 1100
  ),
  (
    id: "ind_w_colour",
    name: "Hair colouring or root touch-up",
    blurb: "Grey coverage or a single-tone global colour.",
    emoji: "🎨",
    audience: "women",
    price: 1200
  ),
  (
    id: "ind_w_threading",
    name: "Eyebrow or upper-lip threading",
    blurb: "Quick hair removal and brow shaping.",
    emoji: "🪷",
    audience: "women",
    price: 50
  ),
  (
    id: "ind_w_facial",
    name: "Facial or cleanup",
    blurb: "Deep cleansing, exfoliation, and glow mask for the face.",
    emoji: "✨",
    audience: "women",
    price: 600
  ),
  (
    id: "ind_w_detan",
    name: "Bleach or de-tan (face and neck)",
    blurb: "Quick brightening treatment for sun tan.",
    emoji: "🌿",
    audience: "women",
    price: 500
  ),
  (
    id: "ind_w_wax",
    name: "Waxing (single zone)",
    blurb: "Underarms, half/full arms, or half/full legs.",
    emoji: "🕯️",
    audience: "women",
    price: 250
  ),
  (
    id: "ind_w_mani",
    name: "Manicure or pedicure",
    blurb: "Nail shaping, cuticle care, scrub, and polish.",
    emoji: "💅",
    audience: "women",
    price: 900
  ),
  (
    id: "ind_w_massage",
    name: "Head massage (oil champi)",
    blurb: "Standalone scalp massage with warm oil.",
    emoji: "💆",
    audience: "women",
    price: 500
  ),
  (
    id: "ind_m_haircut",
    name: "Haircut",
    blurb: "Scissor cut, fade, or regular trim.",
    emoji: "💇‍♂️",
    audience: "men",
    price: 300
  ),
  (
    id: "ind_m_beard",
    name: "Beard trim or shaping",
    blurb: "Line-up, fading, or length cleanup.",
    emoji: "✂️",
    audience: "men",
    price: 180
  ),
  (
    id: "ind_m_shave",
    name: "Clean shave",
    blurb: "Traditional razor shave with hot towel and aftershave.",
    emoji: "🪒",
    audience: "men",
    price: 150
  ),
  (
    id: "ind_m_wash",
    name: "Hair wash and styling",
    blurb: "Shampoo, blow-dry, and gel or wax set.",
    emoji: "💈",
    audience: "men",
    price: 350
  ),
  (
    id: "ind_m_colour",
    name: "Hair or beard colouring",
    blurb: "Grey coverage or natural black/brown dye.",
    emoji: "🎨",
    audience: "men",
    price: 500
  ),
  (
    id: "ind_m_spa",
    name: "Hair spa",
    blurb: "Scalp cleansing and conditioning treatment.",
    emoji: "🧴",
    audience: "men",
    price: 850
  ),
  (
    id: "ind_m_facial",
    name: "Facial or cleanup",
    blurb: "Oil control, blackhead removal, and basic hydration.",
    emoji: "🧖‍♂️",
    audience: "men",
    price: 600
  ),
  (
    id: "ind_m_detan",
    name: "De-tan (face and neck)",
    blurb: "Tan removal pack after sun exposure.",
    emoji: "🌿",
    audience: "men",
    price: 500
  ),
  (
    id: "ind_m_massage",
    name: "Head massage (oil champi)",
    blurb: "Relaxing oil massage for scalp and shoulders.",
    emoji: "💆",
    audience: "men",
    price: 400
  ),
  (
    id: "ind_m_mani",
    name: "Manicure or pedicure",
    blurb: "Basic nail trim, buffing, and heel/hand cleanup.",
    emoji: "💅",
    audience: "men",
    price: 800
  ),
];
const _units = [
  'Per Bride',
  'Per Event',
  'Per Person',
  'Per Session',
  'Per Hour',
  'Custom Quotation'
];

class MakeupServiceWizard extends ConsumerStatefulWidget {
  const MakeupServiceWizard({super.key, this.initial, required this.onSave});
  final Map<String, dynamic>? initial;
  final Future<void> Function(Map<String, dynamic>) onSave;
  @override
  ConsumerState<MakeupServiceWizard> createState() =>
      _MakeupServiceWizardState();
}

class _MakeupServiceWizardState extends ConsumerState<MakeupServiceWizard> {
  final _form = GlobalKey<FormState>();
  final _search = TextEditingController();
  late final _description =
      TextEditingController(text: widget.initial?['description']);
  late final _price = MakeupPrice(initial: widget.initial);
  late final _photos = List<String>.from(widget.initial?['photos'] ?? []);
  late _Service? _selected =
      _services.where((s) => s.id == widget.initial?['categoryId']).firstOrNull;
  late String _audience = _selected?.audience ?? 'women';
  late String _unit = widget.initial?['priceUnit'] ?? 'Per Session';
  late String _setup = widget.initial?['setupIncluded'] ?? 'Included';
  late String _transport = widget.initial?['transport'] ?? 'Extra';
  late int _step = widget.initial == null ? 0 : 1;
  bool _busy = false;

  @override
  void dispose() {
    _description.dispose();
    _search.dispose();
    super.dispose();
  }

  void _choose(_Service s) {
    setState(() {
      if (_selected?.id != s.id) {
        if (_price.listPrice == 0 || _price.listPrice == _selected?.price) {
          _price.listPrice = s.price;
        }
        _photos.clear();
      }
      _selected = s;
    });
  }

  Future<void> _photo() async {
    if (_busy || _photos.length >= 3) return;
    setState(() => _busy = true);
    try {
      final picked = await ImagePicker()
          .pickImage(source: ImageSource.gallery, maxWidth: 1600);
      if (picked == null || !mounted) return;
      final repo = ref.read(businessRepositoryProvider);
      final path =
          await repo.uploadImage(await picked.readAsBytes(), picked.name);
      if (mounted) _photos.add(path);
    } catch (e) {
      if (mounted) showGxSnack(context, eventError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(bool draft) async {
    if (_busy) return;
    final service = _selected!;
    setState(() => _busy = true);
    try {
      await widget.onSave({
        'id': widget.initial?['id'] ?? const Uuid().v4(),
        'kind': 'ITEM',
        'makeupVersion': 1,
        'categoryId': service.id,
        'category': service.name,
        'name': service.name,
        'audience': service.audience,
        'description': _description.text.trim(),
        'photos': List.of(_photos),
        'priceUnit': _unit,
        'setupIncluded': _setup,
        'transport': _transport,
        'active': !draft,
        'addon': false,
        ..._price.fields,
      });
      if (!mounted) return;
      showGxSnack(context, draft ? 'Draft saved' : 'Service published');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showGxSnack(context, eventError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _next() {
    if (_step == 1) {
      if (!_form.currentState!.validate()) return;
      if (_photos.length != 3) {
        showGxSnack(context, 'Add all three sample photos before previewing.');
        return;
      }
    }
    if (_step == 3) {
      _save(false);
      return;
    }
    setState(() => _step++);
  }

  Widget _picker() {
    final query = _search.text.trim().toLowerCase();
    final results = _services.where((s) =>
        s.audience == _audience &&
        '${s.name} ${s.blurb}'.toLowerCase().contains(query));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'women', label: Text('Women')),
            ButtonSegment(value: 'men', label: Text('Men')),
          ],
          selected: {
            _audience
          },
          onSelectionChanged: (values) => setState(() {
                _audience = values.single;
                _search.clear();
              })),
      const SizedBox(height: 12),
      TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search), hintText: 'Search services')),
      const SizedBox(height: 8),
      if (results.isEmpty) const Text('No services found. Try another search.'),
      for (final s in results)
        Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              selected: _selected == s,
              selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
              leading: Text(s.emoji, style: const TextStyle(fontSize: 22)),
              title: Text(s.name),
              subtitle: Text(s.blurb),
              trailing: Icon(_selected == s
                  ? Icons.check_circle
                  : Icons.radio_button_unchecked),
              onTap: () => _choose(s),
            )),
    ]);
  }

  Widget _samples({bool editable = false}) => Row(children: [
        for (int i = 0; i < 3; i++)
          Expanded(
              child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: AspectRatio(
                      aspectRatio: .85,
                      child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: i < _photos.length
                              ? Stack(fit: StackFit.expand, children: [
                                  eventPhoto(_photos[i]) ??
                                      const Icon(
                                          Icons.image_not_supported_outlined),
                                  if (editable)
                                    Align(
                                        alignment: Alignment.topRight,
                                        child: IconButton.filledTonal(
                                            tooltip: 'Remove photo ${i + 1}',
                                            onPressed: () => setState(
                                                () => _photos.removeAt(i)),
                                            icon: const Icon(Icons.close))),
                                ])
                              : OutlinedButton(
                                  onPressed: _photo,
                                  child: const Icon(Icons.add_a_photo_outlined,
                                      semanticLabel: 'Add photo')))))),
      ]);
  Widget _details() => Form(
      key: _form,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_selected!.name),
            subtitle: Text(_selected!.blurb),
            trailing: TextButton(
                onPressed: () => setState(() => _step = 0),
                child: const Text('Change'))),
        TextFormField(
            controller: _description,
            maxLength: 500,
            maxLines: 3,
            decoration:
                const InputDecoration(labelText: 'Description (optional)')),
        const Text('Sample photos * • Add 3 photos'),
        const SizedBox(height: 6),
        _samples(editable: true),
        const SizedBox(height: 16),
        MakeupPriceFields(
            price: _price,
            amountLabel: 'Price (₹) *',
            unit: DropdownButtonFormField<String>(
                initialValue: _unit,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Price unit'),
                items: [
                  for (final unit in _units)
                    DropdownMenuItem(value: unit, child: Text(unit))
                ],
                onChanged: (value) => _unit = value!)),
      ]));
  Widget _chips(String title, String value, ValueChanged<String> onChanged) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 16),
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        Wrap(spacing: 6, children: [
          for (final choice in ['Included', 'Extra', 'Not applicable'])
            ChoiceChip(
                label: Text(choice),
                selected: choice == value,
                onSelected: (_) => setState(() => onChanged(choice)))
        ])
      ]);
  Widget _review(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_step == 2) _samples(),
            const SizedBox(height: 12),
            Text(_selected!.name,
                style: Theme.of(context).textTheme.titleLarge),
            Text('${_audience == "women" ? "Women" : "Men"} • $_unit'),
            if (_description.text.trim().isNotEmpty)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(_description.text.trim())),
            MakeupPriceSummary(price: _price),
            if (_step == 3) ...[
              _chips('Setup', _setup, (v) => _setup = v),
              _chips('Transport', _transport, (v) => _transport = v),
            ]
          ])));
  @override
  Widget build(BuildContext context) => BusinessWorkspace(
      builder: (context) => PopScope(
          canPop: !_busy && _step == 0,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && !_busy && _step > 0) setState(() => _step--);
          },
          child: Scaffold(
              appBar: AppBar(
                  title: Text(
                      widget.initial == null ? 'Add Service' : 'Edit Service')),
              body: SafeArea(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    if (_busy)
                      const LinearProgressIndicator()
                    else
                      LinearProgressIndicator(value: (_step + 1) / 4),
                    Expanded(
                        child: AbsorbPointer(
                            absorbing: _busy,
                            child: ListView(
                                key: ValueKey(_step),
                                padding: const EdgeInsets.all(16),
                                children: [
                                  Text('Step ${_step + 1} of 4',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge),
                                  Text(
                                      [
                                        'Choose a service',
                                        'Service details',
                                        'Customer preview',
                                        'Publish service'
                                      ][_step],
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineSmall),
                                  const SizedBox(height: 12),
                                  switch (_step) {
                                    0 => _picker(),
                                    1 => _details(),
                                    _ => _review(context)
                                  }
                                ]))),
                    Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_step == 3)
                                OutlinedButton(
                                    onPressed: _busy ? null : () => _save(true),
                                    child: const Text('Save draft')),
                              FilledButton(
                                  onPressed:
                                      _busy || _selected?.audience != _audience
                                          ? null
                                          : _next,
                                  child: Text([
                                    'Continue',
                                    'Preview',
                                    'Continue',
                                    'Publish service'
                                  ][_step])),
                            ]))
                  ])))));
}
