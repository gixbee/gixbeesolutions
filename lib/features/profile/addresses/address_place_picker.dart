import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/utils/location_label.dart';
import '../../../repositories/cities_repository.dart';
import '../../../repositories/worker_repository.dart';
import '../../booking/location_pin_screen.dart';
import '../../jobs/hiring_master_picker.dart';

/// A confirmed pin can have a locality absent from the national gazetteer.
/// Such a locality has no catalogue ID and never grants service coverage.
typedef AddressPlace = ({String? id, String label});

class AddressPlacePicker extends ConsumerStatefulWidget {
  final PinnedLocation? pin;
  final ValueChanged<AddressPlace?> onChanged;
  final ValueChanged<PinnedLocation>? onPin;

  /// Business headquarters use the pin as the sole source of the town.
  /// Saved addresses and job locations still allow a manual override.
  final bool lockToPin;

  const AddressPlacePicker({
    super.key,
    required this.pin,
    required this.onChanged,
    this.onPin,
    this.lockToPin = false,
  });

  @override
  ConsumerState<AddressPlacePicker> createState() => _AddressPlacePickerState();
}

class _AddressPlacePickerState extends ConsumerState<AddressPlacePicker> {
  AddressPlace? _place;
  HiringLocationPick? _suggested;
  int _revision = 0;
  bool _looking = false;
  bool _lookupFailed = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(AddressPlacePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pin != oldWidget.pin) _resolve();
  }

  void _resolve() async {
    final pin = widget.pin;
    final version = ++_revision;
    _place = null;
    _suggested = null;
    _looking = false;
    _lookupFailed = false;
    final locality = pin?.locality?.trim() ?? '';
    final state = pin?.region?.trim() ?? '';
    if (pin == null || locality.isEmpty) return;
    if (state.isEmpty) {
      if (widget.lockToPin) {
        // No state to disambiguate a catalogue ID. Keep the map name only.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && version == _revision) _useMapName(pin);
        });
      }
      return;
    }
    _looking = true;
    Map<String, dynamic>? row;
    try {
      row = await ref.read(citiesRepositoryProvider).resolvePlace(
            locality: locality,
            state: state,
            lat: pin.lat,
            lng: pin.lng,
          );
    } catch (_) {
      if (!mounted || version != _revision) return;
      setState(() {
        _looking = false;
        _lookupFailed = true;
      });
      return;
    }
    if (!mounted || version != _revision) return;
    setState(() => _looking = false);
    if (row != null && row['id'] is String && row['name'] is String) {
      // The resolver verifies the pin's name or alias, state and distance.
      // Its catalogue spelling can differ from the English address.
      final city = englishPlaceName([locality, row['name'] as String]);
      if (city.isEmpty) return;
      _choose((
        id: row['id'] as String,
        label: locationLabel([
          city,
          englishPlaceName([row['districtName'] as String?]),
          englishPlaceName([row['stateName'] as String?, pin.region]),
        ]),
      ));
    } else if (widget.lockToPin) {
      _useMapName(pin);
    }
  }

  void _useMapName(PinnedLocation pin) {
    if (pin.cityLabel.isNotEmpty) _choose((id: null, label: pin.cityLabel));
  }

  void _choose(AddressPlace? place, {HiringLocationPick? suggestion}) {
    setState(() {
      _revision++;
      _looking = false;
      _place = place;
      _suggested = suggestion;
    });
    widget.onChanged(place);
  }

  Future<void> _openMap() async {
    final current = ref.read(selectedLocationProvider);
    final pin = widget.pin;
    final result = await Navigator.of(context).push<PinnedLocation>(
      MaterialPageRoute(
          builder: (_) => LocationPinScreen(
                geocodingLocale: const Locale('en', 'IN'),
                initialLat: pin?.lat ??
                    _suggested?.lat ??
                    current?.lat ??
                    LocationPinScreen.overviewLat,
                initialLng: pin?.lng ??
                    _suggested?.lng ??
                    current?.lng ??
                    LocationPinScreen.overviewLng,
                initialAddress: pin?.address,
              )),
    );
    if (!mounted || result == null) return;
    _choose(null);
    widget.onPin!(result);
  }

  @override
  Widget build(BuildContext context) {
    final pin = widget.pin;
    final label = pin?.cityLabel ?? '';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.onPin != null) ...[
        OutlinedButton.icon(
          icon: const Icon(Icons.pin_drop_outlined),
          onPressed: _openMap,
          label: Text(
              pin == null ? 'Pin exact location on map' : 'Adjust map pin'),
        ),
        const SizedBox(height: 12),
      ],
      Text('City, town or village',
          style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 6),
      if (_looking) const LinearProgressIndicator(),
      if (pin != null && widget.lockToPin) ...[
        InputDecorator(
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.location_on_outlined),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            filled: true,
          ),
          child: Text(_place?.label ??
              (label.isNotEmpty
                  ? label
                  : _looking
                      ? 'Looking up town…'
                      : 'Town unavailable')),
        ),
        if (_lookupFailed)
          TextButton.icon(
            icon: const Icon(Icons.refresh),
            label: const Text('Could not verify this town. Retry'),
            onPressed: () => setState(() {
              _resolve();
            }),
          )
        else if (!_looking && _place == null)
          const Text('Adjust the map pin to identify the town.')
        else
          const Text('The town updates when you adjust the map pin.'),
      ] else
        HiringLocationSearch(
          key: ObjectKey(pin),
          embedded: true,
          placesOnly: true,
          isFarFromPin: (p) =>
              pin != null &&
              p.lat != null &&
              p.lng != null &&
              Geolocator.distanceBetween(pin.lat, pin.lng, p.lat!, p.lng!) >
                  15000,
          selectedId: _place?.id,
          selectedLabel: _place?.label,
          onQueryChanged: () {
            if (_looking) _choose(null);
          },
          onSelectionCleared: () => _choose(null),
          onPick: (p) => _choose((id: p.id, label: p.label), suggestion: p),
        ),
      if (pin != null && !widget.lockToPin && !_looking && _place == null)
        TextButton.icon(
          icon: const Icon(Icons.location_on_outlined),
          label: Text(label.isEmpty
              ? 'Use pinned address without a listed town'
              : 'Use map locality · $label'),
          onPressed: () => _choose(
              (id: null, label: label.isEmpty ? 'Pinned address' : label)),
        ),
    ]);
  }
}
