import '../../shared/widgets/business_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/cities_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';

/// State label used to group serviceable cities. Empty states become Other.
String serviceAreaState(CityEntry city) {
  final state = city.state.trim();
  return state.isEmpty ? 'Other' : state;
}

/// Cities grouped by state, both levels sorted for the owner picker.
Map<String, List<CityEntry>> serviceAreasByState(List<CityEntry> cities) {
  final grouped = <String, List<CityEntry>>{};
  for (final city in cities) {
    grouped.putIfAbsent(serviceAreaState(city), () => []).add(city);
  }
  for (final list in grouped.values) {
    list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }
  final keys = grouped.keys.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return {for (final key in keys) key: grouped[key]!};
}

/// States that already contain one of the saved service-area city ids.
Set<String> statesForSelectedCities(List<CityEntry> cities, Set<String> ids) {
  return {
    for (final city in cities)
      if (ids.contains(city.id)) serviceAreaState(city),
  };
}

/// One state or district from the India location master.
class ServiceGeo {
  const ServiceGeo({
    required this.id,
    required this.name,
    required this.stateName,
  });
  final String id;
  final String name;
  final String stateName;
}

/// Whole states are stored as one state id. A partial state stores only the
/// chosen district ids, so an owner can cover every city without a cap.
List<String> compactServiceAreaIds({
  required List<ServiceGeo> states,
  required List<ServiceGeo> districts,
  required Set<String> stateNames,
  required Set<String> districtIds,
}) {
  final saved = <String>[];
  final ordered = [...states]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  for (final state in ordered) {
    if (!stateNames.contains(state.name)) continue;
    final inState = districts
        .where((district) => district.stateName == state.name)
        .toList();
    if (inState.isEmpty ||
        inState.every((district) => districtIds.contains(district.id))) {
      saved.add(state.id);
    } else {
      saved.addAll(inState
          .where((district) => districtIds.contains(district.id))
          .map((district) => district.id));
    }
  }
  return saved;
}

/// Three-step service areas over every active state and district.
/// A whole state is saved as that state, so the owner can serve all of India.
class ServiceAreasFlowScreen extends ConsumerStatefulWidget {
  const ServiceAreasFlowScreen({
    super.key,
    required this.business,
    required this.service,
    this.persist = true,
    this.initialAreaIds = const {},
  });

  final Business business;
  final String service;

  /// When false, the selection is returned to the caller instead of writing
  /// the catalogue. Used while the catalogue form still has unsaved edits.
  final bool persist;
  final Set<String> initialAreaIds;

  @override
  ConsumerState<ServiceAreasFlowScreen> createState() =>
      _ServiceAreasFlowScreenState();
}

class _ServiceAreasFlowScreenState
    extends ConsumerState<ServiceAreasFlowScreen> {
  int _step = 0;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  int _revision = 0;
  Map<String, dynamic> _catalogue = const {};
  List<ServiceGeo> _stateRows = const [];
  List<ServiceGeo> _districts = const [];
  final _selected = <String>{};
  final _states = <String>{};
  String _query = '';
  final _search = TextEditingController();
  bool get _makeup => widget.service == 'MAKEUP';
  ServiceGeo? _registered;
  String? _activeState;

  @override
  void initState() {
    super.initState();
    _selected.addAll(widget.initialAreaIds);
    _open();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      Map? registered;
      if (widget.persist || _makeup) {
        final result = await ref
            .read(eventsRepositoryProvider)
            .catalogue(widget.business.id, widget.service);
        if (!mounted) return;
        if (_makeup) registered = result['registeredArea'] as Map?;
        final catalogue =
            Map<String, dynamic>.from(result['catalogue'] as Map? ?? {});
        _revision = (result['revision'] as num?)?.toInt() ?? 0;
        _catalogue = catalogue;
        _selected
          ..clear()
          ..addAll((catalogue['serviceAreaIds'] as List? ?? [])
              .map((id) => id.toString())
              .where((id) => id.isNotEmpty));
      }
      if (!widget.persist) {
        _selected
          ..clear()
          ..addAll(widget.initialAreaIds);
      }
      final geography =
          await ref.read(eventsRepositoryProvider).serviceGeography();
      if (!mounted) return;
      final states = _places(geography['states']);
      final districts = _places(geography['districts']);
      if (_makeup) {
        // A state without districts cannot satisfy makeup's coverage rule.
        final available = districts.map((d) => d.stateName).toSet();
        states.removeWhere((state) => !available.contains(state.name));
        _registered = null;
        final area = registered;
        if (area != null && area['districtId'] != null) {
          final home =
              districts.where((d) => d.id == area['districtId']).firstOrNull;
          if (home == null ||
              !states.any(
                  (s) => s.id == area['stateId'] && s.name == home.stateName)) {
            throw StateError('Registered district is unavailable.');
          }
          _registered = home;
          _selected.add(home.id);
        }
      }
      _applySaved(states, districts);
      setState(() {
        _stateRows = states;
        _districts = districts;
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = eventError(error);
          _loading = false;
        });
      }
    }
  }

  List<ServiceGeo> _places(Object? raw) {
    final rows = raw is List ? raw : const [];
    return [
      for (final row in rows)
        if (row is Map)
          ServiceGeo(
            id: '${row['id'] ?? ''}',
            name: '${row['name'] ?? ''}'.trim(),
            stateName: '${row['stateName'] ?? row['name'] ?? ''}'.trim(),
          ),
    ].where((place) => place.id.isNotEmpty && place.name.isNotEmpty).toList();
  }

  void _applySaved(List<ServiceGeo> states, List<ServiceGeo> districts) {
    final saved = {..._selected};
    final stateById = {for (final state in states) state.id: state};
    final districtById = {
      for (final district in districts) district.id: district
    };
    _states.clear();
    _selected.clear();
    for (final id in saved) {
      final state = stateById[id];
      if (state != null) {
        _states.add(state.name);
        _selected.addAll(districts
            .where((district) => district.stateName == state.name)
            .map((district) => district.id));
        continue;
      }
      final district = districtById[id];
      if (district != null) {
        _states.add(district.stateName);
        _selected.add(district.id);
      }
    }
  }

  List<ServiceGeo> _districtsIn(String state) =>
      _districts.where((district) => district.stateName == state).toList();

  bool get _everywhere =>
      _stateRows.isNotEmpty &&
      _stateRows.every((state) => _states.contains(state.name)) &&
      _districts.every((district) => _selected.contains(district.id));

  void _toggleEverywhere(bool on) {
    setState(() {
      if (!on) {
        _states.clear();
        _selected.clear();
        final home = _registered;
        if (home != null) {
          _states.add(home.stateName);
          _selected.add(home.id);
        }
        return;
      }
      _states.addAll(_stateRows.map((state) => state.name));
      _selected.addAll(_districts.map((district) => district.id));
    });
  }

  void _toggleState(String state, bool on) {
    if (!on && _registered?.stateName == state) return;
    setState(() {
      if (on) {
        _states.add(state);
        return;
      }
      _states.remove(state);
      _selected.removeAll(_districtsIn(state).map((district) => district.id));
    });
  }

  void _toggleAllInState(String state, bool on) {
    setState(() {
      final ids = _districtsIn(state).map((district) => district.id);
      if (on) {
        _states.add(state);
        _selected.addAll(ids);
      } else {
        _selected.removeAll(ids.where((id) => id != _registered?.id));
      }
    });
  }

  void _toggleCity(String id, bool on) {
    if (!on && id == _registered?.id) return;
    setState(() {
      if (on) {
        _selected.add(id);
      } else {
        _selected.remove(id);
      }
    });
  }

  void _moveTo(int step, {String? state}) {
    if (_makeup) {
      FocusScope.of(context).unfocus();
      _search.clear();
      _query = '';
      if (step == 1) {
        _activeState = state ??
            (_states.contains(_activeState) ? _activeState : _states.first);
      }
    }
    setState(() => _step = step);
  }

  void _continue() {
    if (_step == 0 && _states.isEmpty) {
      showGxSnack(context, 'Select at least one state.');
      return;
    }
    if (_makeup && _step > 0) {
      final covered = {
        for (final district in _districts)
          if (_selected.contains(district.id)) district.stateName,
      };
      final missing = _states.difference(covered).firstOrNull;
      if (missing != null) {
        _moveTo(1, state: missing);
        showGxSnack(context, 'Select at least one district in $missing.');
        return;
      }
    }
    if (_step < 2) {
      _moveTo(_step + 1);
    } else {
      _save();
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final ids = compactServiceAreaIds(
      states: _stateRows,
      districts: _districts,
      stateNames: _states,
      districtIds: _selected,
    );
    if (!widget.persist) {
      Navigator.pop(context, ids.toSet());
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(eventsRepositoryProvider).saveCatalogue(
        widget.business.id,
        widget.service,
        _revision,
        {
          ..._catalogue,
          'items': _catalogue['items'] ?? const [],
          'photos': _catalogue['photos'] ?? const [],
          'serviceAreaIds': ids,
        },
      );
      if (!mounted) return;
      showGxSnack(context, 'Service areas saved');
      Navigator.pop(context, ids.toSet());
    } catch (error) {
      if (mounted) showGxSnack(context, eventError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final screen = Scaffold(
      appBar: AppBar(
        title: const Text('Service Areas'),
        actions: [
          if (_makeup && _step == 0)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Skip'),
            ),
        ],
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: _busy
              ? null
              : () {
                  if (_step == 0) {
                    Navigator.pop(context);
                  } else {
                    _moveTo(_step - 1);
                  }
                },
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? GxNetworkError(
                  error: _error,
                  title: 'Service areas unavailable',
                  onRetry: _open,
                )
              : _body(),
    );
    if (!_makeup) return screen;
    return PopScope(
      canPop: !_busy && _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy && _step > 0) _moveTo(_step - 1);
      },
      child: screen,
    );
  }

  Widget _body() {
    final titles = [
      'Select states',
      _makeup ? 'Select districts' : 'Select cities',
      'Review'
    ];
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Text('Step ${_step + 1} of 3 · ${titles[_step]}',
            style: TextStyle(
              color: context.gx.ink.withValues(alpha: 0.65),
              fontWeight: FontWeight.w700,
            )),
      ),
      Expanded(
        child: switch (_step) {
          0 => _statesStep(),
          1 => _citiesStep(),
          _ => _makeup ? _makeupReview() : _reviewStep(),
        },
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: GxButton(
          label: _step == 2
              ? (widget.persist ? 'Save Service Areas' : 'Use these areas')
              : 'Continue',
          loading: _busy,
          onTap: _busy ? null : _continue,
        ),
      ),
    ]);
  }

  Widget _searchBox(String hint) => TextField(
        controller: _search,
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search),
        ),
        onChanged: (value) => setState(() => _query = value),
      );

  Widget _statesStep() {
    if (_stateRows.isEmpty) {
      return const Center(child: Text('No states are available yet.'));
    }
    final rows = [..._stateRows]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final query = _makeup ? _query.trim().toLowerCase() : '';
    final unit = _makeup ? 'districts' : 'cities';
    return ListView(
      key: _makeup ? const ValueKey('states') : null,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
      children: [
        if (_makeup) ...[
          Icon(Icons.location_on_outlined,
              color: businessAccent(context), size: 44),
          const Text('Where do you provide your services?',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Text(
              _makeup
                  ? 'Select states where you accept bookings. You can add multiple states.'
                  : 'Choose the states you serve. This is your business, so you can cover every state.',
              textAlign: _makeup ? TextAlign.center : null,
              style: TextStyle(color: context.gx.ink.withValues(alpha: 0.7))),
        ),
        if (_makeup) _searchBox('Search states'),
        CheckboxListTile(
          value: _everywhere,
          title: Text('All states and $unit',
              style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle:
              Text('${_stateRows.length} states · ${_districts.length} $unit'),
          onChanged: (on) => _toggleEverywhere(on ?? false),
        ),
        for (final state
            in rows.where((s) => s.name.toLowerCase().contains(query)))
          CheckboxListTile(
            value: _states.contains(state.name),
            title: Text(state.name,
                style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(() {
              if (state.name == _registered?.stateName) {
                return 'Registered state';
              }
              final count = _districtsIn(state.name).length;
              if (_makeup) {
                return '$count ${count == 1 ? 'district' : 'districts'}';
              }
              return count == 0
                  ? 'Whole state'
                  : '$count ${count == 1 ? 'city' : 'cities'}';
            }()),
            onChanged: state.name == _registered?.stateName
                ? null
                : (on) => _toggleState(state.name, on ?? false),
          ),
      ],
    );
  }

  Widget _citiesStep() {
    final query = _query.trim().toLowerCase();
    final states = _makeup
        ? [_activeState!]
        : (_states.toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())));
    return ListView(
      key: _makeup ? ValueKey(_activeState) : null,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        if (_makeup) ...[
          Wrap(spacing: 6, children: [
            for (final state in _states)
              ChoiceChip(
                label: Text(state),
                selected: state == _activeState,
                onSelected: (_) => _moveTo(1, state: state),
              ),
          ]),
          const SizedBox(height: 8),
        ],
        Text(
            _makeup
                ? 'Select districts where you accept bookings.'
                : 'Select the cities where you accept bookings, or take the whole state.',
            style: TextStyle(color: context.gx.ink.withValues(alpha: 0.7))),
        const SizedBox(height: 10),
        _searchBox(_makeup ? 'Search districts' : 'Search cities'),
        const SizedBox(height: 12),
        for (final state in states) ...[
          Text(state,
              style: TextStyle(
                  color: context.gx.ink,
                  fontWeight: FontWeight.w900,
                  fontSize: 16)),
          const SizedBox(height: 6),
          if (_districtsIn(state).isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text('Selecting this state covers the whole state.'),
            )
          else ...[
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _districtsIn(state)
                  .every((district) => _selected.contains(district.id)),
              title: Text(
                  _makeup ? 'All districts in $state' : 'All cities in $state'),
              onChanged: (on) => _toggleAllInState(state, on ?? false),
            ),
            for (final city in ([..._districtsIn(state)]..sort((a, b) =>
                a.name.toLowerCase().compareTo(b.name.toLowerCase()))))
              if (query.isEmpty || city.name.toLowerCase().contains(query))
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _selected.contains(city.id),
                  title: Text(city.name),
                  subtitle: city.id == _registered?.id
                      ? const Text('Registered district')
                      : null,
                  onChanged: city.id == _registered?.id
                      ? null
                      : (on) => _toggleCity(city.id, on ?? false),
                ),
          ],
        ],
      ],
    );
  }

  Widget _makeupReview() => ListView(
        key: const ValueKey('review'),
        padding: const EdgeInsets.all(16),
        children: [
          Icon(Icons.location_on_outlined,
              color: businessAccent(context), size: 44),
          const Text('Review your service areas',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(height: 12),
          for (final state in _states)
            Card(
                child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                          child: Text(state,
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold))),
                      TextButton.icon(
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit'),
                        onPressed:
                            _busy ? null : () => _moveTo(1, state: state),
                      ),
                    ]),
                    Wrap(spacing: 8, children: [
                      for (final district in _districtsIn(state))
                        if (_selected.contains(district.id))
                          Chip(
                            avatar: district.id == _registered?.id
                                ? const Icon(Icons.lock_outline,
                                    semanticLabel: 'Registered district')
                                : null,
                            label: Text(district.name),
                          ),
                    ]),
                  ]),
            )),
          const SizedBox(height: 12),
          const Text(
              'You can add or remove states and districts later from your dashboard.'),
        ],
      );

  Widget _reviewStep() {
    final states = _states.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final any = states.any((state) =>
        _districtsIn(state).isEmpty ||
        _districtsIn(state).any((city) => _selected.contains(city.id)));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Review your service areas',
            style: TextStyle(
                color: context.gx.ink,
                fontWeight: FontWeight.w900,
                fontSize: 18)),
        const SizedBox(height: 8),
        Text(
          'You can change this later. A whole state means you serve every city there.',
          style: TextStyle(color: context.gx.ink.withValues(alpha: 0.7)),
        ),
        const SizedBox(height: 16),
        if (!any)
          const Text('No cities selected. Saving clears your service areas.'),
        for (final state in states) ...[
          if (_districtsIn(state).isEmpty ||
              _districtsIn(state)
                  .any((city) => _selected.contains(city.id))) ...[
            Text(state, style: const TextStyle(fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            if (_districtsIn(state).isEmpty ||
                _districtsIn(state)
                    .every((city) => _selected.contains(city.id)))
              const Padding(
                padding: EdgeInsets.only(bottom: 14),
                child: Text('All cities'),
              )
            else
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final city in _districtsIn(state))
                  if (_selected.contains(city.id))
                    Chip(
                      label: Text(city.name),
                      onDeleted: () => _toggleCity(city.id, false),
                    ),
              ]),
            const SizedBox(height: 14),
          ],
        ],
      ],
    );
  }
}
