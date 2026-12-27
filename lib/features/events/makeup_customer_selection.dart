import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../repositories/events_repository.dart';
import '../../shared/media/profile_photo.dart';
import '../../theme.dart';
import 'event_plan_detail_screen.dart';
import 'event_plans_screen.dart';
import 'makeup_customer_model.dart';
import 'makeup_customer_widgets.dart';
import 'makeup_package_catalog.dart';
import 'makeup_package_draft.dart';
import 'makeup_service_catalog.dart';

part 'makeup_customer_selection_details.dart';

const _pink = Color(0xffdb2777);

void _open(BuildContext context, Widget screen) {
  Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen));
}

void _message(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Widget _page(BuildContext context, String title, List<Widget> content,
    {Widget? footer}) {
  const width = BoxConstraints(maxWidth: 680);
  return Scaffold(
    appBar: AppBar(
      title: Text(title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              color: makeupHeading(context),
              fontSize: 16,
              fontWeight: FontWeight.w800)),
      centerTitle: true,
      foregroundColor: makeupHeading(context),
    ),
    body: SafeArea(
      top: false,
      bottom: footer == null,
      child: Center(
        child: ConstrainedBox(
          constraints: width,
          child: ListView(
            key: ValueKey(title),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: content,
          ),
        ),
      ),
    ),
    bottomNavigationBar: footer == null
        ? null
        : SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                    constraints: width,
                    child: SizedBox(width: double.infinity, child: footer))),
          ),
  );
}

Widget _label(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 8),
    child: Text(label,
        style: TextStyle(
            color: makeupHeading(context),
            fontSize: 14,
            fontWeight: FontWeight.w800)));

String _eventLabels(MakeupItem item) {
  final names = MakeupPackageCatalog.events[item['gender']] ?? {};
  final ids = (item['eventsCovered'] as List? ?? []).whereType<String>();
  return ids.map((id) => names[id]).whereType<String>().join(', ');
}

class MakeupCustomerSelectionScreen extends ConsumerStatefulWidget {
  const MakeupCustomerSelectionScreen(
      {super.key, required this.studio, required this.query});
  final MakeupStudio studio;
  final MakeupSearch query;

  @override
  ConsumerState<MakeupCustomerSelectionScreen> createState() =>
      _SelectionState();
}

class _SelectionState extends ConsumerState<MakeupCustomerSelectionScreen> {
  late MakeupSearch _query = widget.query;
  late MakeupStudio _studio = widget.studio;
  late bool _individual = _query.individual;
  late String _category =
      _query.individual ? 'wedding_related' : _query.category;
  late String _gender = _query.gender;
  String _level = 'All';
  bool _loading = false;
  // A studio may publish multiple variants of a service. A customer picks
  // one variant per service category, including when changing audiences.
  late final _selected = <String, String>{
    if (widget.query.individual)
      for (final row in widget.query.selectedServices(widget.studio))
        row['categoryId'] as String: row['id'] as String,
  };

  List<MakeupItem> get _picked => _studio.services
      .where((s) => _selected[s['categoryId']] == s['id'])
      .toList();

  // The menu lets customers browse beyond the search budget, while wedding
  // packages must still cover all the requested ceremonies.
  bool _matches(MakeupItem item) {
    if (item['gender'] != _query.gender ||
        item['packageCategory'] != _category ||
        (_level != 'All' && item['level'] != _level)) {
      return false;
    }
    if (_category != 'wedding_related' || _query.category != _category) {
      return true;
    }
    final covered = item['eventsCovered'] as List? ?? [];
    return _query.events.every(covered.contains);
  }

  Future<void> _changeDay() async {
    final day = await pickMakeupDay(context, _query.day);
    if (!mounted || day == null || DateUtils.isSameDay(day, _query.day)) return;
    setState(() => _loading = true);
    try {
      final query = _query.changeDay(day);
      final studio =
          await query.studioFor(ref.read(eventsRepositoryProvider), _studio.id);
      if (!mounted) return;
      if (studio == null) {
        _message(context,
            'Studio unavailable on ${makeupDate(day)}. Your date is unchanged.');
        return;
      }
      final previous = {for (final item in _picked) item['id']: item['price']};
      setState(() {
        _studio = studio;
        _query = query;
        _selected.removeWhere((category, id) => !studio.services
            .any((item) => item['categoryId'] == category && item['id'] == id));
      });
      if (_selected.length != previous.length ||
          _picked.any((s) => s['price'] != previous[s['id']])) {
        _message(context,
            'Services or prices changed. Please review your selections.');
      }
    } catch (error) {
      if (mounted) _message(context, eventError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _choose(MakeupItem item, {bool remove = false}) {
    final category = item['categoryId'] as String;
    setState(() {
      if (remove) {
        _selected.remove(category);
      } else {
        _selected[category] = item['id'] as String;
      }
    });
  }

  void _review(List<MakeupItem> items, {bool customise = false}) {
    _open(context, _Interest(_studio, _query, items, customise: customise));
  }

  void _detail(MakeupItem item) {
    _open(
        context,
        _Detail(item, (customise) {
          if (item['kind'] == 'PACKAGE') {
            _review([item], customise: customise);
          } else {
            _choose(item);
            _review(_picked);
          }
        }));
  }

  Widget _tab(bool services, String label) {
    final active = _individual == services;
    return Expanded(
      flex: services ? 3 : 2,
      child: Semantics(
        selected: active,
        button: true,
        child: InkWell(
          onTap: () => setState(() => _individual = services),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
            decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(
                        color: active ? _pink : context.gx.border,
                        width: active ? 3 : 1))),
            child: Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: active ? makeupAccent(context) : context.gxMutedInk,
                    fontWeight: FontWeight.w800)),
          ),
        ),
      ),
    );
  }

  Widget _date() => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(
            color: _pink.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(14)),
        child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Confirm your event date',
                    style: TextStyle(color: context.gxMutedInk, fontSize: 12)),
                Text(makeupDate(_query.day),
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: makeupHeading(context))),
              ]),
              TextButton(
                  onPressed: _changeDay,
                  child: Text('Change date',
                      style: TextStyle(color: makeupAccent(context)))),
            ]),
      );

  List<Widget> _filters() {
    if (_individual) {
      return [
        const SizedBox(height: 14),
        Row(spacing: 8, children: [
          for (final choice in const {'female': 'Women', 'male': 'Men'}.entries)
            Expanded(
                child: Semantics(
                    selected: _gender == choice.key,
                    child: OutlinedButton(
                      onPressed: () => setState(() => _gender = choice.key),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _gender == choice.key
                            ? const Color(0xff2563eb)
                            : null,
                        foregroundColor:
                            _gender == choice.key ? Colors.white : null,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: Text(choice.value),
                    ))),
        ]),
      ];
    }
    return [
      _label(context, 'Package category'),
      IntrinsicHeight(
          child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
            for (final entry in MakeupPackageCatalog.categories.entries)
              Expanded(
                  child: MakeupChoice(
                title: entry.value,
                subtitle: entry.key == 'wedding_related'
                    ? 'Event packages'
                    : 'Studio packages',
                selected: _category == entry.key,
                onTap: () => setState(() => _category = entry.key),
              )),
          ])),
      _label(context, 'Package level'),
      Wrap(spacing: 6, children: [
        for (final level in const ['All', ...MakeupPackageCatalog.levels])
          ChoiceChip(
              label: Text(level),
              showCheckmark: false,
              selected: _level == level,
              selectedColor: _pink,
              labelStyle: TextStyle(
                  color:
                      _level == level ? Colors.white : makeupHeading(context),
                  fontWeight: FontWeight.bold),
              onSelected: (_) => setState(() => _level = level)),
      ]),
    ];
  }

  Widget _item(MakeupItem item) {
    final id = item['id'] as String;
    final picked = _individual && _selected[item['categoryId']] == id;
    final events = _eventLabels(item);
    final description = _description(item);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      color: picked
          ? _pink.withValues(alpha: .08)
          : Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: picked ? _pink : context.gx.border)),
      clipBehavior: Clip.antiAlias,
      child: Row(children: [
        if (_individual)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: IconButton.filled(
              tooltip:
                  picked ? 'Remove ${item['name']}' : 'Add ${item['name']}',
              onPressed: () => _choose(item, remove: picked),
              style: IconButton.styleFrom(
                  backgroundColor:
                      picked ? _pink : _pink.withValues(alpha: .10),
                  foregroundColor:
                      picked ? Colors.white : makeupAccent(context),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12))),
              icon: Icon(picked ? Icons.check : Icons.add),
            ),
          ),
        Expanded(
            child: InkWell(
                onTap: () => _detail(item),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!_individual) ...[
                          _photo(context, item, thumb: true),
                          const SizedBox(width: 10)
                        ],
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 4,
                                children: [
                              if (!_individual)
                                Wrap(spacing: 6, runSpacing: 4, children: [
                                  if (item['level'] case final String level)
                                    _tag(context, level, context.gxInfoInk),
                                  _tag(
                                      context,
                                      MakeupPackageCatalog
                                          .categories[_category]!,
                                      makeupHeading(context)),
                                ]),
                              Row(children: [
                                if (_serviceDefs[item['categoryId']]
                                    case final service?)
                                  Text('${service.emoji} '),
                                Expanded(
                                    child: Text(item['name'],
                                        style: TextStyle(
                                            color: makeupHeading(context),
                                            fontWeight: FontWeight.w800,
                                            fontSize: 16))),
                              ]),
                              if (!_individual || description.isNotEmpty)
                                Text(
                                    _individual
                                        ? description
                                        : [
                                            _query.gender == 'male'
                                                ? 'Men'
                                                : 'Women',
                                            if (events.isNotEmpty)
                                              events
                                            else
                                              'Studio package',
                                          ].join(' · '),
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: context.gxMutedInk)),
                              _price(context, item),
                            ])),
                      ]),
                ))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final audience = _gender == 'male' ? 'men' : 'women';
    final items = (_individual
            ? _studio.services.where((s) => s['audience'] == audience)
            : _studio.packages.where(_matches))
        .toList();
    final picked = _picked;
    final serviceLabel = picked.isEmpty
        ? 'Individual Services (${_studio.services.length})'
        : 'Individual Services · ${picked.length} selected';
    final kind = _individual ? 'service' : 'package';
    return AbsorbPointer(
        absorbing: _loading,
        child: _page(
          context,
          _studio.name,
          [
            IntrinsicHeight(
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                  _tab(false, 'Packages'),
                  _tab(true, serviceLabel),
                ])),
            _date(),
            if (_loading) const LinearProgressIndicator(color: _pink),
            ..._filters(),
            _label(context,
                '${items.length} $kind${items.length == 1 ? '' : 's'}'),
            if (items.isEmpty)
              Text(_individual
                  ? 'No services available for this selection.'
                  : 'No package in this category for the selected search.'),
            for (final item in items) _item(item),
          ],
          footer: !_individual || picked.isEmpty
              ? null
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                      Text(
                          '${picked.length} selected · ${makeupPrice(makeupTotal(picked))}',
                          style: TextStyle(
                              color: makeupHeading(context),
                              fontWeight: FontWeight.w800)),
                      MakeupAction(
                          label: 'Continue',
                          onPressed: _loading ? null : () => _review(picked)),
                    ]),
        ));
  }
}
