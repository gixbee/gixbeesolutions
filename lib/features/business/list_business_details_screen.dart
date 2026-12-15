import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../repositories/auth_repository.dart';
import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../booking/location_pin_screen.dart';
import '../profile/addresses/address_place_picker.dart';
import 'business_listing_page.dart';
import 'list_business_type_screen.dart';
import 'shop_offers_screen.dart';

/// Collects the listing details required for the selected business type.
class ListBusinessDetailsScreen extends ConsumerStatefulWidget {
  final BusinessType type;
  final String? shopCategory;

  const ListBusinessDetailsScreen({
    super.key,
    required this.type,
    this.shopCategory,
  });

  @override
  ConsumerState<ListBusinessDetailsScreen> createState() =>
      _ListBusinessDetailsScreenState();
}

class _ListBusinessDetailsScreenState
    extends ConsumerState<ListBusinessDetailsScreen> {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();

  // Dynamic field for specific type requirements
  final _specialtyCtrl = TextEditingController();

  /// SERVICE subtype — maps to backend Business.serviceType enum.
  static const _serviceTypes = [
    ('HALL', 'Hall'),
    ('CATERING', 'Catering'),
    ('DECORATION', 'Decoration'),
    ('PHOTOGRAPHY', 'Photography'),
    ('DJ', 'Music / DJ'),
    ('MAKEUP', 'Makeup'),
    ('MEHENDI', 'Mehendi'),
    ('INVITATIONS', 'Invitations'),
  ];
  String? _serviceType;
  PinnedLocation? _pin;
  AddressPlace? _place;
  bool _isSubmitting = false;

  // ── Optional registration/tax-ID document upload (image_picker → /uploads/image) ──
  bool _uploadingDoc = false;
  String? _docUrl;

  Future<void> _pickDocument() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (x == null) return;
      setState(() => _uploadingDoc = true);
      final bytes = await x.readAsBytes();
      final url = await ref
          .read(businessRepositoryProvider)
          .uploadVerificationDocument(bytes, x.name);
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
    final existing = ref.read(currentUserProvider).value?.phone;
    if (existing != null && existing.isNotEmpty) {
      _phoneCtrl.text = existing;
    }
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
    if (_place == null) {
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
    if (widget.type == BusinessType.service && _serviceType == null) {
      showGxSnack(context, 'Select a service category (Hall, Catering, …)');
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final place = _place!;
      final address = _addressCtrl.text.trim();
      final business = Business(
        id: '', // Backend generates this
        name: _nameCtrl.text.trim(),
        type: widget.type.name.toUpperCase(),
        description: _descCtrl.text,
        specialty: widget.type == BusinessType.shop
            ? (widget.shopCategory ?? '')
            : _specialtyCtrl.text,
        phone: phoneDigits.length == 10 ? phoneDigits : '+$phoneDigits',
        address: place.id == null ||
                address
                    .toLowerCase()
                    .contains(place.label.split(',').first.toLowerCase())
            ? address
            : '$address, ${place.label}',
        documentUrl: _docUrl,
        serviceType: widget.type == BusinessType.service &&
                ['HALL', 'CATERING', 'DECORATION', 'PHOTOGRAPHY']
                    .contains(_serviceType)
            ? _serviceType
            : null,
        eventServices:
            widget.type == BusinessType.service && _serviceType != null
                ? [_serviceType!]
                : const [],
        locationId: place.id,
        pinLat: _pin?.lat,
        pinLng: _pin?.lng,
        ownerId: '', // Backend extracts this from JWT
        status: 'PENDING',
        hiringProfile: widget.type == BusinessType.shop
            ? {'shopCategory': widget.shopCategory}
            : null,
      );

      final created =
          await ref.read(businessRepositoryProvider).registerBusiness(business);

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
                    shop == null ? 'View my businesses' : 'View shop offers',
                    textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (shop != null) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => ShopOffersScreen(business: shop)),
      );
      return;
    }
    // Details + type picker sit on top of List My Business. Two pops land
    // on that dashboard; if the stack is shallower, stop at the first route.
    Navigator.of(context).pop();
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.type;
    final shop = type == BusinessType.shop;
    return BusinessListingPage(
      title: 'Business Details',
      step: shop ? 'Step 3 of 3' : 'Step 2 of 2',
      actionLabel: 'Submit Application',
      busy: _isSubmitting,
      onContinue: _uploadingDoc ? null : _submit,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          BusinessSectionHeading(
            icon: type.icon,
            title: shop && widget.shopCategory != null
                ? 'Shop · ${widget.shopCategory}'
                : type.title,
            subtitle: 'Fields marked * are required.',
          ),
          _FormSection(
            title: 'Business information',
            children: [
              _field(
                controller: _nameCtrl,
                label: 'Business / Company Name *',
                icon: Icons.business_rounded,
              ),
              if (type == BusinessType.service)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    const _FieldLabel('Service category *'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final (value, label) in _serviceTypes)
                          ChoiceChip(
                            label: Text(label),
                            selected: _serviceType == value,
                            onSelected: (_) =>
                                setState(() => _serviceType = value),
                          ),
                      ],
                    ),
                  ],
                ),
              _field(
                controller: _descCtrl,
                label: 'Brief Description',
                icon: Icons.info_outline,
                maxLines: 3,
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
              ),
              AddressPlacePicker(
                pin: _pin,
                onChanged: (value) => setState(() => _place = value),
                onPin: (pin) => setState(() {
                  _pin = pin;
                  _place = null;
                  _addressCtrl.text = pin.address;
                }),
              ),
              if (_place == null)
                Text(
                  '* Choose a town from the suggestions or confirm the map locality.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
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
    int maxLines = 1,
    TextInputType keyboardType = TextInputType.text,
    List<TextInputFormatter>? inputFormatters,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          ExcludeSemantics(child: _FieldLabel(label)),
          Semantics(
            label: label,
            child: TextField(
              controller: controller,
              keyboardType:
                  maxLines > 1 ? TextInputType.multiline : keyboardType,
              inputFormatters: inputFormatters,
              minLines: maxLines > 1 ? 2 : 1,
              maxLines: maxLines,
              decoration: InputDecoration(prefixIcon: Icon(icon)),
            ),
          ),
        ],
      );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) =>
      Text(label, style: Theme.of(context).textTheme.titleSmall);
}

class _FormSection extends StatelessWidget {
  const _FormSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            spacing: 16,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: businessAccent(context),
                          fontWeight: FontWeight.w800,
                        )),
              ),
              ...children,
            ],
          ),
        ),
      );
}
