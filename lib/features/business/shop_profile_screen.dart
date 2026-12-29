import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../booking/location_pin_screen.dart';
import '../profile/addresses/address_place_picker.dart';
import '../profile/support_tickets_screen.dart';
import 'deleted_businesses_screen.dart';
import 'shop_category_icon.dart';

final _profile = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>(
        (ref, id) => ref.watch(businessRepositoryProvider).shopProfile(id));

class ShopProfileScreen extends ConsumerWidget {
  const ShopProfileScreen(
      {super.key, required this.business, this.isOperator = false});

  final Business business;
  final bool isOperator;

  Future<void> _edit(
      BuildContext context, WidgetRef ref, Map<String, dynamic> data,
      {bool billing = false}) async {
    final saved = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) =>
            _EditProfile(id: business.id, data: data, billing: billing));
    if (!context.mounted || saved != true) return;
    ref.invalidate(_profile(business.id));
    ref.invalidate(myBusinessesProvider);
    showGxSnack(context,
        billing ? 'Billing details saved' : 'Shop contact and hours saved',
        type: GxSnackType.success);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = _profile(business.id);
    return BusinessWorkspace(
      builder: (context) => Scaffold(
        appBar: AppBar(title: const Text('Business Profile')),
        body: SafeArea(
          child: ref.watch(provider).when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => GxNetworkError(
                    error: error, onRetry: () => ref.invalidate(provider)),
                data: (data) {
                  final canEdit = data['canEdit'] == true && !isOperator;
                  final category = data['category'] as String? ??
                      business.shopCategory ??
                      'Shop';
                  final name = data['name'] as String? ?? business.name;
                  final theme = Theme.of(context);
                  return Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: RefreshIndicator(
                          onRefresh: () => ref.refresh(provider.future),
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(16),
                            children: [
                              Center(
                                  child: CircleAvatar(
                                      radius: 36,
                                      backgroundColor:
                                          theme.colorScheme.primaryContainer,
                                      child: ShopCategoryIcon(
                                          category: category,
                                          color: businessAccent(context)))),
                              const SizedBox(height: 12),
                              Text(name,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.titleLarge),
                              Center(child: Chip(label: Text(category))),
                              Card(
                                  child: Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            _detail('Registered name', name,
                                                locked: true),
                                            _detail('Category', category),
                                            _detail('Address', data['address']),
                                            _detail('Phone', data['phone']),
                                            _detail('Opening hours',
                                                data['openingHours']),
                                            if (canEdit)
                                              OutlinedButton.icon(
                                                  onPressed: () =>
                                                      _edit(context, ref, data),
                                                  icon: const Icon(
                                                      Icons.edit_outlined),
                                                  label: const Text(
                                                      'Edit contact & hours')),
                                          ]))),
                              const SizedBox(height: 12),
                              Text('Billing & legal',
                                  style: theme.textTheme.titleMedium),
                              Card(
                                  child: Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            if (canEdit) ...[
                                              _detail('GSTIN', data['gstin']),
                                              OutlinedButton.icon(
                                                  onPressed: () => _edit(
                                                      context, ref, data,
                                                      billing: true),
                                                  icon: const Icon(Icons
                                                      .receipt_long_outlined),
                                                  label: const Text(
                                                      'Edit billing')),
                                            ] else
                                              const Text(
                                                  'Only the owner can view or edit billing and legal details.'),
                                          ]))),
                              const SizedBox(height: 12),
                              const Text(
                                  'Your registered business name is locked. For a legal name change, contact Gixbee Support through Help.'),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                  icon: const Icon(Icons.help_outline),
                                  label: const Text('Help'),
                                  onPressed: () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                          builder: (_) =>
                                              const SupportTicketsScreen()))),
                              if (canEdit && data['verified'] == true)
                                DeleteShopButton(business: business),
                            ],
                          ),
                        ),
                      ));
                },
              ),
        ),
      ),
    );
  }

  Widget _detail(String label, String? value, {bool locked = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 4, child: Text(label)),
        const SizedBox(width: 10),
        Expanded(
            flex: 6,
            child: Text(value?.isNotEmpty == true ? value! : 'Not added',
                textAlign: TextAlign.end,
                style: const TextStyle(fontWeight: FontWeight.w600))),
        if (locked)
          const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(Icons.lock_outline, size: 18)),
      ]));
}

class _EditProfile extends ConsumerStatefulWidget {
  const _EditProfile(
      {required this.id, required this.data, required this.billing});
  final String id;
  final Map<String, dynamic> data;
  final bool billing;

  @override
  ConsumerState<_EditProfile> createState() => _EditProfileState();
}

class _EditProfileState extends ConsumerState<_EditProfile> {
  final _form = GlobalKey<FormState>();
  late String _phone = (widget.data['phone'] as String? ?? '')
      .replaceFirst(RegExp(r'^\+91\s*'), '');
  late String _hours = widget.data['openingHours'] as String? ?? '';
  late String _gstin = widget.data['gstin'] as String? ?? '';
  PinnedLocation? _pin;
  AddressPlace? _place;
  bool _changeAddress = false;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final pin = _pin;
    final place = _place;
    if (_changeAddress && (pin == null || place == null)) {
      setState(() => _error = 'Confirm the new address and town on the map.');
      return;
    }
    final fields = widget.billing
        ? <String, dynamic>{'gstin': _gstin.trim().toUpperCase()}
        : <String, dynamic>{
            'phone': _phone.trim(),
            'openingHours': _hours.trim(),
            if (_changeAddress && pin != null && place != null) ...{
              'address': pin.address,
              'pinLat': pin.lat,
              'pinLng': pin.lng,
              'locationId': place.id,
              if (place.id != null) ...{
                'pinLocality': pin.locality,
                'pinState': pin.region
              },
            },
          };
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(businessRepositoryProvider)
          .updateShopProfile(widget.id, fields);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = apiErrorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pin = _pin;
    return PopScope(
      canPop: !_saving,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            20, 16, 20, MediaQuery.viewInsetsOf(context).bottom + 24),
        child: Form(
            key: _form,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Expanded(
                      child: Text(
                          widget.billing
                              ? 'Edit billing'
                              : 'Edit contact & hours',
                          style: Theme.of(context).textTheme.titleLarge)),
                  IconButton(
                      onPressed: _saving ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close)),
                ]),
                const SizedBox(height: 12),
                if (widget.billing)
                  TextFormField(
                      initialValue: _gstin,
                      maxLength: 15,
                      enabled: !_saving,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                          labelText: 'GSTIN (optional)',
                          helperText: 'Leave blank to remove your GSTIN.'),
                      onChanged: (value) => _gstin = value,
                      validator: (value) => value == null ||
                              value.trim().isEmpty ||
                              RegExp(r'^[a-zA-Z0-9]{15}$')
                                  .hasMatch(value.trim())
                          ? null
                          : 'Enter 15 letters and numbers.')
                else ...[
                  Text('Address',
                      style: Theme.of(context).textTheme.labelLarge),
                  Text(pin?.address ?? widget.data['address'] ?? 'Not added'),
                  CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Change shop address on map'),
                      value: _changeAddress,
                      onChanged: _saving
                          ? null
                          : (checked) => setState(() {
                                _changeAddress = checked ?? false;
                                _pin = null;
                                _place = null;
                                _error = null;
                              })),
                  if (_changeAddress)
                    AddressPlacePicker(
                        pin: pin,
                        lockToPin: true,
                        onChanged: (place) {
                          if (pin == _pin && mounted) {
                            setState(() => _place = place);
                          }
                        },
                        onPin: (value) => setState(() {
                              _pin = value;
                              _place = null;
                            })),
                  const SizedBox(height: 12),
                  TextFormField(
                      initialValue: _phone,
                      enabled: !_saving,
                      keyboardType: TextInputType.phone,
                      maxLength: 10,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                          labelText: 'Phone', prefixText: '+91 '),
                      onChanged: (value) => _phone = value,
                      validator: (value) =>
                          RegExp(r'^\d{10}$').hasMatch(value ?? '')
                              ? null
                              : 'Enter a 10-digit phone number.'),
                  TextFormField(
                      initialValue: _hours,
                      maxLength: 120,
                      enabled: !_saving,
                      decoration: const InputDecoration(
                          labelText: 'Opening hours',
                          hintText: 'Mon–Sat, 9 am to 6 pm'),
                      onChanged: (value) => _hours = value,
                      validator: (value) => (value ?? '').trim().isEmpty
                          ? 'Enter opening hours.'
                          : null),
                ],
                if (_error != null)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error))),
                FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Save')),
              ],
            )),
      ),
    );
  }
}
