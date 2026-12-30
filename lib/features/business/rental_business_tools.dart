import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import '../../theme.dart';
import '../booking/location_pin_screen.dart';
import '../events/service_areas_flow_screen.dart';
import '../profile/addresses/address_place_picker.dart';
import 'business_operators_screen.dart';
import 'deleted_businesses_screen.dart';
import 'list_business_type_screen.dart';
import 'shop_gallery_screen.dart';

Future<void> _editAreas(
    BuildContext context, WidgetRef ref, Business business) async {
  final selected = await Navigator.push<Set<String>>(
    context,
    ModuleRoute<Set<String>>.business(
      builder: (_) => ServiceAreasFlowScreen(
        business: business,
        service: 'RENTAL',
        persist: false,
        initialAreaIds: business.rentalAreaIds,
      ),
    ),
  );
  if (!context.mounted || selected == null) return;
  try {
    await ref.read(businessRepositoryProvider).updateBusiness(business.id, {
      'rentalProfile': {'serviceAreaIds': selected.toList()},
    });
    if (!context.mounted) return;
    ref.invalidate(myBusinessesProvider);
    showGxSnack(context, 'Service areas saved', type: GxSnackType.success);
  } catch (e) {
    if (context.mounted) {
      showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
    }
  }
}

class RentalBusinessTools extends ConsumerWidget {
  const RentalBusinessTools({super.key, required this.business});
  final Business business;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (business.type != 'RENTAL' || business.status != 'VERIFIED') {
      return const SizedBox.shrink();
    }
    void open(Widget screen) =>
        Navigator.push(context, ModuleRoute.business(builder: (_) => screen));
    Widget tile(IconData icon, String title, VoidCallback tap) => ListTile(
          leading: Icon(icon, color: businessAccent(context)),
          title: Text(title),
          trailing: const Icon(Icons.chevron_right),
          onTap: tap,
        );
    return Card(
      color: context.gx.card,
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        tile(Icons.map_outlined, 'Service Areas',
            () => _editAreas(context, ref, business)),
        tile(Icons.photo_library_outlined, 'Photos & Gallery',
            () => open(ShopGalleryScreen(business: business))),
        tile(Icons.group_outlined, 'Operators',
            () => open(BusinessOperatorsScreen(business: business))),
        tile(Icons.storefront_outlined, 'Business Profile',
            () => open(_RentalProfile(business))),
        tile(Icons.restore_from_trash_outlined, 'Deleted Business', () async {
          final deleted = await Navigator.push<bool>(
              context,
              ModuleRoute<bool>.business(
                  builder: (_) =>
                      DeletedBusinessesScreen(currentRental: business)));
          if (deleted == true && context.mounted) Navigator.maybePop(context);
        }),
      ]),
    );
  }
}

final _areaNames = FutureProvider.autoDispose<Map<String, String>>((ref) async {
  final geo = await ref.watch(eventsRepositoryProvider).serviceGeography();
  return {
    for (final group in ['states', 'districts'])
      for (final row in (geo[group] as List? ?? const []).whereType<Map>())
        row['id'].toString(): row['name'].toString(),
  };
});

class _RentalProfile extends ConsumerStatefulWidget {
  const _RentalProfile(this.business);
  final Business business;

  @override
  ConsumerState<_RentalProfile> createState() => _RentalProfileState();
}

class _RentalProfileState extends ConsumerState<_RentalProfile> {
  late final _phone = TextEditingController(text: widget.business.phone);
  late final _address = TextEditingController(text: widget.business.address);
  late final _hours = TextEditingController(
      text: widget.business.rentalProfile['openingHours'] as String?);
  PinnedLocation? _pin;
  AddressPlace? _place;
  bool _relocating = false;
  bool _saving = false;

  @override
  void dispose() {
    _phone.dispose();
    _address.dispose();
    _hours.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final pin = _pin;
    final place = _place;
    if (_address.text.trim().isEmpty ||
        !RegExp(r'^(?:91)?[6-9]\d{9}$')
            .hasMatch(_phone.text.replaceAll(RegExp(r'\D'), ''))) {
      showGxSnack(
          context, 'Enter an address and a valid 10-digit mobile number.');
      return;
    }
    if (_relocating &&
        (place == null || widget.business.pinLat != null && pin == null)) {
      showGxSnack(context, 'Confirm the new pickup town and map location.');
      return;
    }
    setState(() => _saving = true);
    try {
      await ref
          .read(businessRepositoryProvider)
          .updateBusiness(widget.business.id, {
        'address': _address.text.trim(),
        'phone': _phone.text.trim(),
        'rentalProfile': {'openingHours': _hours.text.trim()},
        if (_relocating && place != null) ...{
          'locationId': place.id,
          'pinLat': pin?.lat,
          'pinLng': pin?.lng,
          if (pin != null && place.id != null) ...{
            'pinLocality': pin.locality,
            'pinState': pin.region
          },
        },
      });
      if (!mounted) return;
      ref.invalidate(myBusinessesProvider);
      showGxSnack(context, 'Rental profile updated', type: GxSnackType.success);
      Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final business = ref
            .watch(myBusinessesProvider)
            .asData
            ?.value
            .where((b) => b.id == widget.business.id)
            .firstOrNull ??
        widget.business;
    final ids = business.rentalAreaIds;
    final document = business.rentalProfile['documentType']?.toString();
    final track = RentalTrack.fromName(business.rentalTrack);
    return BusinessWorkspace(
        builder: (context) => Scaffold(
              appBar: AppBar(title: const Text('Business Profile')),
              body: Center(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 650),
                      child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            if (track != null)
                              Text(track.label,
                                  style:
                                      Theme.of(context).textTheme.titleLarge),
                            if (business.description?.isNotEmpty == true)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: Text(business.description!),
                              ),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Service areas'),
                              subtitle: Text(ids.isEmpty
                                  ? 'No areas selected'
                                  : ref.watch(_areaNames).when(
                                        data: (names) => ids
                                            .map((id) =>
                                                names[id] ?? 'Unavailable area')
                                            .join(', '),
                                        loading: () => 'Loading…',
                                        error: (_, __) =>
                                            'Unable to load area names',
                                      )),
                              trailing:
                                  const Icon(Icons.edit_location_alt_outlined),
                              onTap: _saving
                                  ? null
                                  : () => _editAreas(context, ref, business),
                            ),
                            if (business.documentUrl != null)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Document on file'),
                                subtitle:
                                    Text(document ?? 'Verification document'),
                                trailing: const Icon(Icons.verified_outlined),
                              ),
                            const SizedBox(height: 12),
                            TextFormField(
                                initialValue: business.name,
                                readOnly: true,
                                decoration: const InputDecoration(
                                    labelText: 'Legal business name',
                                    suffixIcon: Icon(Icons.lock_outline))),
                            const SizedBox(height: 16),
                            TextField(
                                controller: _address,
                                maxLines: 3,
                                readOnly:
                                    business.pinLat != null || _pin != null,
                                decoration: const InputDecoration(
                                    labelText: 'Pickup / yard address')),
                            CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Change town or map pin'),
                                value: _relocating,
                                onChanged: _saving
                                    ? null
                                    : (v) => setState(() {
                                          _relocating = v == true;
                                          if (_pin != null) {
                                            _address.text =
                                                business.address ?? '';
                                          }
                                          _pin = null;
                                          _place = null;
                                        })),
                            if (_relocating)
                              AddressPlacePicker(
                                pin: _pin,
                                lockToPin: true,
                                onChanged: (value) =>
                                    setState(() => _place = value),
                                onPin: (pin) => setState(() {
                                  _pin = pin;
                                  _address.text = pin.address;
                                  _place = null;
                                }),
                              ),
                            const SizedBox(height: 12),
                            TextField(
                                controller: _phone,
                                keyboardType: TextInputType.phone,
                                decoration:
                                    const InputDecoration(labelText: 'Phone')),
                            const SizedBox(height: 16),
                            TextField(
                                controller: _hours,
                                maxLength: 120,
                                decoration: const InputDecoration(
                                    labelText: 'Opening hours')),
                            FilledButton(
                                onPressed: _saving ? null : _save,
                                child:
                                    Text(_saving ? 'Saving…' : 'Save profile')),
                            const SizedBox(height: 24),
                          ]))),
            ));
  }
}
