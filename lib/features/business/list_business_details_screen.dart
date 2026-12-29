import '../../shared/widgets/module_route.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../repositories/auth_repository.dart';
import '../../repositories/business_repository.dart';
import '../../services/journey_tracker.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../booking/location_pin_screen.dart';
import '../profile/addresses/address_place_picker.dart';
import 'business_listing_page.dart';
import 'business_registration_tracking.dart';
import 'hiring_listing.dart' show hiringReviewNote;
import 'list_business_type_screen.dart';
import 'shop_owner_dashboard.dart';

/// Collects the listing details required for the selected business type.
class ListBusinessDetailsScreen extends ConsumerStatefulWidget {
  final BusinessType type;
  final ServiceCategory? serviceCategory;
  final String? shopCategory;
  final Business? existing;

  const ListBusinessDetailsScreen({
    super.key,
    required this.type,
    this.serviceCategory,
    this.shopCategory,
    this.existing,
  }) : assert((type == BusinessType.service && existing == null) ==
            (serviceCategory != null));

  @override
  ConsumerState<ListBusinessDetailsScreen> createState() =>
      _ListBusinessDetailsScreenState();
}

class _ListBusinessDetailsScreenState
    extends ConsumerState<ListBusinessDetailsScreen> {
  late final _journey =
      BusinessRegistrationTracking(ref.read(journeyTrackerProvider));
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();

  // Dynamic field for specific type requirements
  final _specialtyCtrl = TextEditingController();

  PinnedLocation? _pin;
  AddressPlace? _place;
  bool _changeLocation = false;
  bool _isSubmitting = false;

  bool _uploadingDoc = false;
  String? _docUrl;

  Future<void> _pickDocument() async {
    final messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(businessRepositoryProvider);
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (!mounted || x == null) return;
      _journey.startDetails();
      setState(() => _uploadingDoc = true);
      final bytes = await x.readAsBytes();
      final url = await _journey
          .upload(() => repository.uploadVerificationDocument(bytes, x.name));
      if (!mounted) return;
      setState(() {
        _docUrl = url;
        _uploadingDoc = false;
      });
      messenger.showSnackBar(
          gxSnackBar('Document uploaded', type: GxSnackType.success));
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingDoc = false);
      messenger.showSnackBar(
          gxSnackBar('Document upload failed: $e', type: GxSnackType.error));
    }
  }

  @override
  void initState() {
    super.initState();
    _journey.detailsViewed();
    final existing = widget.existing;
    if (existing == null) {
      _phoneCtrl.text = ref.read(currentUserProvider).value?.phone ?? '';
      return;
    }
    _nameCtrl.text = existing.name;
    _descCtrl.text = existing.description ?? '';
    _specialtyCtrl.text = existing.specialty ?? '';
    _addressCtrl.text = existing.address ?? '';
    _phoneCtrl.text = existing.phone ?? '';
    _docUrl = existing.documentUrl;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _specialtyCtrl.dispose();
    super.dispose();
  }

  void _submit() async {
    if (_isSubmitting || _uploadingDoc) return;
    final existing = widget.existing;
    final category = widget.serviceCategory;
    final pin = _pin;
    final place = _place;
    if (_changeLocation && existing?.pinLat != null && pin == null) {
      showGxSnack(context, 'Confirm the new headquarters on the map');
      return;
    }
    if (pin != null && (place == null || _addressCtrl.text != pin.address)) {
      showGxSnack(context, 'Confirm the town for the current map pin');
      return;
    }
    if ((existing == null || _changeLocation) && place == null) {
      showGxSnack(context, 'Choose a town or confirm the map locality');
      return;
    }
    final phoneDigits = _phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
    if (_nameCtrl.text.trim().isEmpty || _addressCtrl.text.trim().isEmpty) {
      showGxSnack(context, 'Please fill all required fields');
      return;
    }
    if (phoneDigits.length < 10 || phoneDigits.length > 15) {
      showGxSnack(context, 'Enter a valid 10-digit business phone number');
      return;
    }
    if (existing == null &&
        widget.type == BusinessType.service &&
        category == null) {
      showGxSnack(context, 'Go back and select a service category.');
      return;
    }

    _journey.detailsSubmitted();
    setState(() => _isSubmitting = true);

    try {
      final repository = ref.read(businessRepositoryProvider);
      final phone = phoneDigits.length == 10 ? phoneDigits : '+$phoneDigits';
      var address = _addressCtrl.text.trim();
      if (pin == null &&
          place != null &&
          place.id != null &&
          !address
              .toLowerCase()
              .contains(place.label.split(',').first.toLowerCase())) {
        address = '$address, ${place.label}';
      }
      if (existing != null) {
        // Only patch registration fields, preserving the original service mix.
        await _journey.submit(() => repository.updateBusiness(existing.id, {
              'resubmitVerification': true,
              'name': _nameCtrl.text.trim(),
              'description': _descCtrl.text,
              'specialty': _specialtyCtrl.text,
              'phone': phone,
              if (pin != null || address != existing.address)
                'address': address,
              if (_docUrl != existing.documentUrl) 'documentUrl': _docUrl,
              if (place != null &&
                  (place.id != existing.locationId || pin != null)) ...{
                'locationId': place.id,
                'pinLat': pin?.lat,
                'pinLng': pin?.lng,
                if (pin != null && place.id != null) ...{
                  'pinLocality': pin.locality,
                  'pinState': pin.region,
                },
              },
            }));
        if (!mounted) return;
        ref.invalidate(myBusinessesProvider);
        showGxSnack(context, 'Business resubmitted for verification.',
            type: GxSnackType.success);
        Navigator.of(context).pop();
        return;
      }
      final business = Business(
        id: '', // Backend generates this
        name: _nameCtrl.text.trim(),
        type: widget.type.name.toUpperCase(),
        description: _descCtrl.text,
        specialty: widget.type == BusinessType.shop
            ? (widget.shopCategory ?? '')
            : _specialtyCtrl.text,
        phone: phone,
        address: address,
        documentUrl: _docUrl,
        serviceType: category?.serviceType,
        eventServices: [if (category != null) category.id],
        locationId: place?.id,
        pinLat: pin?.lat,
        pinLng: pin?.lng,
        pinLocality: pin?.locality,
        pinState: pin?.region,
        ownerId: '', // Backend extracts this from JWT
        status: 'PENDING',
        hiringProfile: widget.type == BusinessType.shop
            ? {'shopCategory': widget.shopCategory}
            : null,
      );

      final created =
          await _journey.submit(() => repository.registerBusiness(business));

      if (!mounted) return;
      await _showSuccessSheet(
        shop: widget.type == BusinessType.shop ? created : null,
      );
    } catch (e) {
      if (!mounted) return;
      String msg = 'Could not save the business. Please try again.';
      if (e is DioException) {
        final data = e.response?.data;
        if (data is Map && data['message'] != null) {
          msg = data['message'].toString();
        }
      }
      showGxSnack(context, msg, type: GxSnackType.error);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _showSuccessSheet({Business? shop}) async {
    await showGxSheet<void>(
      context,
      child: BusinessWorkspace(
        builder: (context) => SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Icon(Icons.check_circle_rounded,
                  color: businessAccent(context), size: 52),
              Text(
                'Application Submitted',
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const Text(
                'Your business profile is under review. You can check its status in List My Business.',
                textAlign: TextAlign.center,
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                    shop == null ? 'View my businesses' : 'View shop dashboard',
                    textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (shop != null) {
      ref.invalidate(myBusinessesProvider);
      Navigator.pushReplacement(
        context,
        ModuleRoute.business(builder: (_) => ShopOwnerDashboard(business: shop)),
      );
      return;
    }
    // Signal success to the type picker. It may itself be the entry route.
    final navigator = Navigator.of(context);
    if (widget.serviceCategory != null && navigator.canPop()) navigator.pop();
    if (navigator.canPop()) navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.type;
    final pin = _pin;
    final shop = type == BusinessType.shop;
    final category = widget.serviceCategory;
    final existing = widget.existing;
    final note = hiringReviewNote(existing?.hiringProfile);
    return BusinessListingPage(
      title: existing == null ? 'Business Details' : 'Correct business details',
      useSurfaceBackground: category != null,
      step: existing != null
          ? 'Hall service'
          : shop
              ? 'Step 3 of 3'
              : 'Step 2 of 2',
      actionLabel:
          existing == null ? 'Submit Application' : 'Resubmit verification',
      busy: _isSubmitting,
      onContinue: _uploadingDoc ? null : _submit,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          if (existing != null)
            BusinessSectionHeading(
              icon: Icons.rate_review_outlined,
              title: existing.status == 'REJECTED'
                  ? 'Verification rejected'
                  : 'Changes requested',
              subtitle: note.isEmpty
                  ? 'Review your details and submit them again.'
                  : note,
            )
          else
            BusinessSectionHeading(
              icon: type.icon,
              titlePrefix: category == null ? null : '${type.title} – ',
              title: category?.label ??
                  (shop && widget.shopCategory != null
                      ? 'Shop · ${widget.shopCategory}'
                      : type.title),
              subtitle: 'Fields marked * are required.',
            ),
          _FormSection(
            title: category == null
                ? 'Business information'
                : 'Business Information',
            highlightTitle: category != null,
            children: [
              _field(
                controller: _nameCtrl,
                label: 'Business / Company Name *',
                icon: Icons.business_rounded,
                hint: category == null ? null : 'e.g. ${category.nameExample}',
                help: category == null
                    ? null
                    : 'Enter the business name customers will see on Gixbee. Your GST or legal name is used only for verification.',
              ),
              _field(
                controller: _descCtrl,
                label: 'Brief Description',
                icon: Icons.info_outline,
                maxLines: 3,
                hint: category == null
                    ? null
                    : 'Tell us about your business, services and facilities.',
              ),
              if (!shop)
                _field(
                  controller: _specialtyCtrl,
                  label: switch (type) {
                    BusinessType.rental => 'Types of assets you rent out',
                    BusinessType.hiring => 'Industries you hire for',
                    _ => 'Specialties',
                  },
                  icon: Icons.category_outlined,
                  hint: category == null
                      ? null
                      : 'e.g. ${category.specialtiesExample}',
                ),
            ],
          ),
          _FormSection(
            title: 'Contact',
            children: [
              _field(
                controller: _phoneCtrl,
                label: 'Business Phone Number *',
                icon: Icons.phone_outlined,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s\-()]')),
                  LengthLimitingTextInputFormatter(18),
                ],
              ),
              _field(
                controller: _addressCtrl,
                label: 'Headquarters / Main Address *',
                icon: Icons.location_on_outlined,
                maxLines: 4,
                readOnly: pin != null || existing?.pinLat != null,
              ),
              if (existing != null)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Change town or map pin'),
                  value: _changeLocation,
                  onChanged: (value) => setState(() {
                    _journey.startDetails();
                    if (_pin != null) {
                      _addressCtrl.text = existing.address ?? '';
                    }
                    _changeLocation = value == true;
                    _place = null;
                    _pin = null;
                  }),
                ),
              if (existing == null || _changeLocation) ...[
                AddressPlacePicker(
                  pin: pin,
                  lockToPin: true,
                  onChanged: (value) {
                    if (pin != _pin) return;
                    _journey.startDetails();
                    setState(() => _place = value);
                  },
                  onPin: (pin) => setState(() {
                    _pin = pin;
                    _place = null;
                    _addressCtrl.text = pin.address;
                  }),
                ),
                if (pin == null)
                  Text(
                    existing?.pinLat != null
                        ? 'Confirm the new headquarters on the map.'
                        : '* Choose a town from the suggestions or confirm the map locality.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ],
          ),
          _FormSection(
            title: 'Documents (optional)',
            children: [
              OutlinedButton(
                onPressed:
                    _uploadingDoc || _isSubmitting ? null : _pickDocument,
                style:
                    OutlinedButton.styleFrom(padding: const EdgeInsets.all(16)),
                child: Column(
                  spacing: 8,
                  children: [
                    if (_uploadingDoc)
                      const SizedBox.square(
                        dimension: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    else
                      Icon(
                        _docUrl != null
                            ? Icons.check_circle_rounded
                            : Icons.upload_file_rounded,
                        size: 28,
                      ),
                    Text(
                      _uploadingDoc
                          ? 'Uploading…'
                          : _docUrl != null
                              ? 'Document uploaded — tap to replace'
                              : 'Upload registration or tax ID',
                      textAlign: TextAlign.center,
                    ),
                    Text('JPG or PNG up to 5 MB',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? hint,
    String? help,
    int maxLines = 1,
    bool readOnly = false,
    TextInputType keyboardType = TextInputType.text,
    List<TextInputFormatter>? inputFormatters,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          ExcludeSemantics(
              child: _FieldLabel(label,
                  emphasize: widget.serviceCategory != null)),
          Semantics(
            label: label,
            child: TextField(
              controller: controller,
              readOnly: readOnly,
              onChanged: (_) => _journey.startDetails(),
              keyboardType:
                  maxLines > 1 ? TextInputType.multiline : keyboardType,
              inputFormatters: inputFormatters,
              minLines: maxLines > 1 ? 2 : 1,
              maxLines: maxLines,
              decoration: InputDecoration(
                prefixIcon: Icon(icon),
                prefixIconColor: widget.serviceCategory == null
                    ? null
                    : businessAccent(context),
                hintText: hint,
                hintMaxLines: 3,
              ),
            ),
          ),
          if (help != null)
            Text(help, style: Theme.of(context).textTheme.bodySmall),
        ],
      );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label, {required this.emphasize});

  final String label;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.titleSmall;
    if (!emphasize) return Text(label, style: style);
    final required = label.endsWith('*');
    return Text.rich(
      TextSpan(
        text: required ? label.substring(0, label.length - 1) : label,
        children: [
          if (required)
            TextSpan(
                text: '*', style: TextStyle(color: theme.colorScheme.error)),
        ],
      ),
      style: style?.copyWith(fontWeight: FontWeight.w800),
    );
  }
}

class _FormSection extends StatelessWidget {
  const _FormSection(
      {required this.title,
      required this.children,
      this.highlightTitle = false});

  final String title;
  final List<Widget> children;
  final bool highlightTitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Semantics(
      header: true,
      child: Text(title,
          style: theme.textTheme.titleMedium?.copyWith(
            color: businessAccent(context),
            fontWeight: FontWeight.w800,
          )),
    );
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: highlightTitle ? Clip.antiAlias : Clip.none,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (highlightTitle)
            ColoredBox(
              color: theme.colorScheme.primaryContainer,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                child: heading,
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, highlightTitle ? 10 : 16, 16, 16),
            child: Column(
              spacing: 16,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [if (!highlightTitle) heading, ...children],
            ),
          ),
        ],
      ),
    );
  }
}
