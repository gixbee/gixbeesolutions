import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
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
import '../home/offer_categories.dart';
import '../profile/addresses/address_place_picker.dart';
import 'business_listing_page.dart';
import 'business_registration_tracking.dart';
import 'hiring_listing.dart' show hiringReviewNote;
import 'list_business_type_screen.dart';

/// Collects the listing details required for the selected business type.
class ListBusinessDetailsScreen extends ConsumerStatefulWidget {
  final BusinessType type;
  final ServiceCategory? serviceCategory;
  final String? shopCategory;
  final Business? existing;
  final RentalTrack? rentalTrack;

  const ListBusinessDetailsScreen({
    super.key,
    required this.type,
    this.serviceCategory,
    this.shopCategory,
    this.existing,
    this.rentalTrack,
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
  final _hoursCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();

  // Dynamic field for specific type requirements
  final _specialtyCtrl = TextEditingController();

  PinnedLocation? _pin;
  AddressPlace? _place;
  bool _changeLocation = false;
  bool _isSubmitting = false;

  bool _uploadingDoc = false;
  String? _docUrl;
  String? _proofType;
  RentalTrack? get _track =>
      widget.rentalTrack ?? RentalTrack.fromName(widget.existing?.rentalTrack);

  Future<XFile?> _pickRentalProof() async {
    final selection = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpeg', 'jpg', 'png', 'webp', 'pdf'],
      withData: true,
    );
    final file = selection?.files.single;
    if (file == null) return null;
    if (file.size > 5 * 1024 * 1024 || file.bytes == null) {
      if (mounted) showGxSnack(context, 'Choose a readable file up to 5 MB.');
      return null;
    }
    return XFile.fromData(file.bytes!, name: file.name);
  }

  Future<void> _pickDocument() async {
    final messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(businessRepositoryProvider);
    try {
      final x = _track != null
          ? await _pickRentalProof()
          : await ImagePicker().pickImage(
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
    _proofType = existing.rentalProfile['documentType'] as String?;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _phoneCtrl.dispose();
    _hoursCtrl.dispose();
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
    if (widget.type == BusinessType.shop && existing == null) {
      final name = _nameCtrl.text.trim();
      if (name.length < 3 || name.length > 80) {
        showGxSnack(
            context, 'Enter a business name between 3 and 80 characters.');
        return;
      }
      if (!RegExp(r'^(?:91)?[6-9]\d{9}$').hasMatch(phoneDigits)) {
        showGxSnack(context, 'Enter a valid 10-digit Indian mobile number.');
        return;
      }
      if (place?.id == null) {
        showGxSnack(context,
            'Choose a listed town so your shop appears in district offers.');
        return;
      }
    }
    if (_nameCtrl.text.trim().isEmpty || _addressCtrl.text.trim().isEmpty) {
      showGxSnack(context, 'Please fill all required fields');
      return;
    }
    if (phoneDigits.length < 10 || phoneDigits.length > 15) {
      showGxSnack(context, 'Enter a valid 10-digit business phone number');
      return;
    }
    if (_track != null) {
      if (_nameCtrl.text.trim().length < 2 || _descCtrl.text.trim().isEmpty) {
        showGxSnack(context, 'Enter a company name and a brief description.');
        return;
      }
      if (!RegExp(r'^(?:91)?[6-9]\d{9}$').hasMatch(phoneDigits)) {
        showGxSnack(context, 'Enter a valid 10-digit mobile number.');
        return;
      }
      if (_docUrl == null || _proofType == null) {
        showGxSnack(context, 'Choose a document type and attach your proof.');
        return;
      }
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
              if (widget.type != BusinessType.rental ||
                  existing.specialty != null)
                'specialty': _specialtyCtrl.text,
              if (_track != null) 'rentalProfile': {'documentType': _proofType},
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
            : _track?.name ?? _specialtyCtrl.text,
        rentalProfile: _track != null ? {'documentType': _proofType} : const {},
        phone: phone,
        openingHours:
            widget.type == BusinessType.shop ? _hoursCtrl.text.trim() : null,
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

      await _journey.submit(() => repository.registerBusiness(business));

      if (!mounted) return;
      if (widget.type == BusinessType.shop) {
        Navigator.of(context).pop(true);
        return;
      }
      await _showSuccessSheet();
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

  Future<void> _showSuccessSheet() async {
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
                child: const Text('View my businesses',
                    textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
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
    final registeringShop = shop && widget.existing == null;
    final category = widget.serviceCategory;
    final existing = widget.existing;
    final track = _track;
    final note = hiringReviewNote(existing?.hiringProfile);
    return BusinessListingPage(
      title: existing == null ? 'Business Details' : 'Correct business details',
      useSurfaceBackground: category != null,
      step: existing != null
          ? (shop || type == BusinessType.rental ? type.title : 'Hall service')
          : shop || track != null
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
              title: track?.label ??
                  category?.label ??
                  (shop && widget.shopCategory != null
                      ? 'Shop · ${shopCategoryLabel(widget.shopCategory!)}'
                      : type.title),
              subtitle: 'Fields marked * are required.',
            ),
          if (track != null && existing == null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.swap_horiz),
                onPressed: _isSubmitting || _uploadingDoc
                    ? null
                    : () => Navigator.pop(context),
                label: const Text('Change track'),
              ),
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
                inputFormatters: registeringShop
                    ? [LengthLimitingTextInputFormatter(80)]
                    : null,
                hint: registeringShop
                    ? 'Enter registered business name'
                    : category == null
                        ? null
                        : 'e.g. ${category.nameExample}',
                help: category == null
                    ? null
                    : 'Enter the business name customers will see on Gixbee. Your GST or legal name is used only for verification.',
              ),
              _field(
                controller: _descCtrl,
                label:
                    track == null ? 'Brief Description' : 'Brief Description *',
                icon: Icons.info_outline,
                maxLines: 3,
                inputFormatters: registeringShop
                    ? [LengthLimitingTextInputFormatter(300)]
                    : null,
                hint: registeringShop
                    ? 'Tell customers about your business'
                    : category == null
                        ? null
                        : 'Tell us about your business, services and facilities.',
              ),
              if (!shop && type != BusinessType.rental)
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
                hint: registeringShop ? '+91 98765 43210' : null,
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
                hint: registeringShop ? 'Street and locality' : null,
                inputFormatters: registeringShop
                    ? [LengthLimitingTextInputFormatter(300)]
                    : null,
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
                if (registeringShop) ...[
                  const _FieldLabel('District *', emphasize: false),
                  const Text(
                      'Choose your town to set the district for Offers Near You.'),
                ],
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
                if (registeringShop && pin != null)
                  TextButton.icon(
                    onPressed: () => setState(() {
                      _pin = null;
                      _place = null;
                    }),
                    icon: const Icon(Icons.search),
                    label: const Text('Choose a listed town instead'),
                  ),
                if (pin == null && !registeringShop)
                  Text(
                    existing?.pinLat != null
                        ? 'Confirm the new headquarters on the map.'
                        : '* Choose a town from the suggestions or confirm the map locality.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
              if (registeringShop)
                _field(
                  controller: _hoursCtrl,
                  label: 'Opening hours (optional)',
                  hint: 'e.g. Mon–Sat, 9 AM – 6 PM',
                  icon: Icons.schedule_outlined,
                  inputFormatters: [LengthLimitingTextInputFormatter(80)],
                ),
            ],
          ),
          _FormSection(
            title: track == null
                ? 'Documents (optional)'
                : 'Verification document *',
            children: [
              if (track != null) ...[
                const Text(
                    'Choose one type of proof to upload. This document stays private.'),
                for (final proof in track.documents)
                  ChoiceChip(
                    label: Text(proof, softWrap: true),
                    selected: _proofType == proof,
                    onSelected: _uploadingDoc || _isSubmitting
                        ? null
                        : (_) => setState(() {
                              if (_proofType != proof) _docUrl = null;
                              _proofType = proof;
                            }),
                  ),
              ],
              OutlinedButton(
                onPressed: _uploadingDoc ||
                        _isSubmitting ||
                        (track != null && _proofType == null)
                    ? null
                    : _pickDocument,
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
                              : track == null
                                  ? 'Upload registration or tax ID'
                                  : 'Attach proof',
                      textAlign: TextAlign.center,
                    ),
                    Text(
                        track == null
                            ? 'JPG or PNG up to 5 MB'
                            : 'PDF, JPG, PNG or WebP up to 5 MB',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              if (track != null && _docUrl != null)
                TextButton.icon(
                  onPressed: _uploadingDoc || _isSubmitting
                      ? null
                      : () => setState(() => _docUrl = null),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove document'),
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
