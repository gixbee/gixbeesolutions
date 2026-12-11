import '../../shared/widgets/business_workspace.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../repositories/auth_repository.dart';
import '../../repositories/business_repository.dart';
import '../../repositories/cities_repository.dart';
import '../../repositories/matching_repository.dart';
import '../../repositories/worker_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_city_field.dart';
import '../../shared/widgets/gx_glass_card.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_text_field.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../booking/location_pin_screen.dart';
import '../jobs/hiring_master_picker.dart';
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
  bool _citySeeded = false;
  PinnedLocation? _pin;

  /// Town picked from the all-India location master (non-hiring businesses).
  HiringLocationPick? _place;
  final _cityCtrl = TextEditingController();
  final _cityFocus = FocusNode();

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
      final url =
          await ref.read(businessRepositoryProvider).uploadVerificationDocument(bytes, x.name);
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
    _cityCtrl.dispose();
    _cityFocus.dispose();
    super.dispose();
  }

  String get _title {
    switch (widget.type) {
      case BusinessType.service:
        return 'Service Business';
      case BusinessType.hiring:
        return 'Hiring Business';
      case BusinessType.rental:
        return 'Rental Business';
      case BusinessType.shop:
        return 'Shop';
    }
  }

  String get _typePill {
    switch (widget.type) {
      case BusinessType.service:
        return 'SERVICE';
      case BusinessType.hiring:
        return 'HIRING';
      case BusinessType.rental:
        return 'RENTAL';
      case BusinessType.shop:
        return 'SHOP';
    }
  }

  String get _specialtyLabel {
    switch (widget.type) {
      case BusinessType.service:
        return 'Service Categories (e.g. Plumbing, IT)';
      case BusinessType.hiring:
        return 'Industries you hire for';
      case BusinessType.rental:
        return 'Types of assets you rent out';
      case BusinessType.shop:
        return 'Shop category';
    }
  }

  IconData get _heroIcon {
    switch (widget.type) {
      case BusinessType.service:
        return Icons.plumbing_rounded;
      case BusinessType.hiring:
        return Icons.work_outline_rounded;
      case BusinessType.rental:
        return Icons.car_rental_rounded;
      case BusinessType.shop:
        return Icons.storefront_rounded;
    }
  }

  void _submit() async {
    final phoneDigits = _phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
    if (_nameCtrl.text.trim().isEmpty ||
        _addressCtrl.text.trim().isEmpty ||
        _cityCtrl.text.trim().isEmpty) {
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
      final hiring = widget.type == BusinessType.hiring;
      final place = hiring ? null : _place;
      if (!hiring && place == null) {
        setState(() => _isSubmitting = false);
        showGxSnack(
          context,
          'Choose the business city or town from the list',
          type: GxSnackType.error,
        );
        return;
      }
      final typedCity = _cityCtrl.text.trim();
      List<CityEntry> cities = const [];
      if (hiring) {
        try {
          cities = await ref.read(citiesProvider.future);
        } catch (_) {}
      }
      if (!mounted) return;
      final pin = _pin;
      final city = !hiring
          ? null
          : matchExactCity(cities, typedCity) ??
              (pin != null && typedCity == pin.cityLabel
                  ? matchPinnedCity(
                      cities,
                      localityLabel: pin.cityLabel,
                      address: pin.address,
                      region: pin.region,
                    )
                  : null);
      var address = _addressCtrl.text.trim();
      final cityLabel = city?.displayName ?? typedCity;
      if (city != null && typedCity == pin?.cityLabel) {
        _cityCtrl.text = cityLabel;
      }
      final typedName = typedCity.split(',').first.trim().toLowerCase();
      final cityInAddress = city != null &&
          address.split(',').map(canonicalizeCityQuery).contains(
                canonicalizeCityQuery(city.name),
              );
      if (!address.toLowerCase().contains(typedName) &&
          !cityInAddress &&
          (city == null ||
              !address.toLowerCase().contains(city.name.toLowerCase()))) {
        address = '$address, $cityLabel';
      }

      final business = Business(
        id: '', // Backend generates this
        name: _nameCtrl.text.trim(),
        type: widget.type.name.toUpperCase(),
        description: _descCtrl.text,
        specialty: widget.type == BusinessType.shop
            ? (widget.shopCategory ?? '')
            : _specialtyCtrl.text,
        phone: phoneDigits.length == 10 ? phoneDigits : '+$phoneDigits',
        address: address,
        documentUrl: _docUrl,
        serviceType:
            widget.type == BusinessType.service && ['HALL', 'CATERING', 'DECORATION', 'PHOTOGRAPHY'].contains(_serviceType) ? _serviceType : null,
        eventServices: widget.type == BusinessType.service && _serviceType != null ? [_serviceType!] : const [],
        cityId: city?.id,
        locationId: place?.id,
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

  /// Glass success sheet. After dismiss, drop the type/details routes so
  /// the owner lands on List My Business (the dashboard they added from).
  Future<void> _showSuccessSheet({Business? shop}) async {
    final cs = Theme.of(context).colorScheme;
    await showGxSheet<void>(
      context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.green.withValues(alpha: 0.12),
            ),
            child:
                const Icon(Icons.check_circle, color: Colors.green, size: 52),
          ),
          const SizedBox(height: 18),
          Text(
            'Application Submitted',
            style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 20,
                color: context.gx.ink),
          ),
          const SizedBox(height: 8),
          Text(
            'Your business profile is under review. Our team will contact you within 24 hours to verify your details.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: cs.onSurfaceVariant,
              height: 1.5,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 22),
          GxButton(
            label: 'View my businesses',
            // Pops the sheet; then we drop the type/details routes so the
            // owner lands on the dashboard (or home if they never opened it).
            onTap: () => Navigator.of(context).pop(),
            gradient: businessActionGradient,
            accent: businessAccent(context),
            height: 52,
          ),
        ],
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
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Column(
          children: [
            _header(context),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 8),

                    // ── INFO BANNER (neutral bento, primary-tint icon) ──
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color:
                            cs.surfaceContainerHighest.withValues(alpha: 0.3),
                        border: Border.all(
                            color: cs.outlineVariant.withValues(alpha: 0.2)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: businessAccent(context).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child:
                                Icon(_heroIcon, color: businessAccent(context), size: 24),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Registering as a $_title',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Tell us about your organization so we can verify and list you.',
                                  style: TextStyle(
                                    color: cs.onSurfaceVariant,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 22),

                    // ── GLASS SECTION: BUSINESS INFO ──
                    _sectionLabel(context, 'BUSINESS INFO'),
                    GxGlassCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildTextField(
                            controller: _nameCtrl,
                            label: 'Business / Company Name *',
                            icon: Icons.business_rounded,
                          ),
                          if (widget.type == BusinessType.service) ...[
                            const SizedBox(height: 14),
                            Text(
                              'SERVICE CATEGORY *',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.1,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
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
                          const SizedBox(height: 14),
                          _buildTextField(
                            controller: _descCtrl,
                            label: 'Brief Description',
                            icon: Icons.info_outline,
                            maxLines: 3,
                          ),
                          const SizedBox(height: 14),
                          _buildTextField(
                            controller: _specialtyCtrl,
                            label: _specialtyLabel,
                            icon: Icons.category_outlined,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 22),

                    // ── GLASS SECTION: CONTACT ──
                    _sectionLabel(context, 'CONTACT'),
                    GxGlassCard(
                      child: Column(
                        children: [
                          _buildTextField(
                            controller: _phoneCtrl,
                            label: 'Business Phone Number *',
                            icon: Icons.phone_outlined,
                            keyboardType: TextInputType.phone,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                  RegExp(r'[0-9+\s\-()]')),
                              LengthLimitingTextInputFormatter(18),
                            ],
                          ),
                          const SizedBox(height: 14),
                          _buildTextField(
                            controller: _addressCtrl,
                            label: 'Headquarters / Main Address *',
                            icon: Icons.location_on_outlined,
                            maxLines: 2,
                          ),
                          const SizedBox(height: 14),
                          _cityField(context),
                        ],
                      ),
                    ),

                    const SizedBox(height: 22),

                    // ── GLASS SECTION: DOCUMENTS ──
                    _sectionLabel(context, 'DOCUMENTS'),
                    GxGlassCard(
                      padding: EdgeInsets.zero,
                      child: GxPressable(
                        onTap: _uploadingDoc ? null : _pickDocument,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 22),
                          child: Center(
                            child: Column(
                              children: [
                                if (_uploadingDoc)
                                  const SizedBox(
                                    width: 30,
                                    height: 30,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        valueColor: AlwaysStoppedAnimation(
                                            businessActionGreen)),
                                  )
                                else
                                  Icon(
                                      _docUrl != null
                                          ? Icons.check_circle_rounded
                                          : Icons.upload_file_rounded,
                                      size: 30,
                                      color: _docUrl != null
                                          ? GixbeeTheme.accentGreen
                                          : businessActionGreen),
                                const SizedBox(height: 8),
                                Text(
                                  _uploadingDoc
                                      ? 'Uploading…'
                                      : _docUrl != null
                                          ? 'Document uploaded — tap to replace'
                                          : 'Upload Registration or Tax ID (Optional)',
                                  style: TextStyle(
                                      color: _docUrl != null
                                          ? GixbeeTheme.accentGreen
                                          : businessActionGreen,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'JPG or PNG up to 5MB',
                                  style: TextStyle(
                                      color: cs.onSurfaceVariant,
                                      fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),

      // ── STICKY BOTTOM CTA (single gradient on this screen) ──
      bottomNavigationBar: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          border: Border(
            top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.1)),
          ),
        ),
        child: SafeArea(
          child: GxButton(
            label: 'Submit Application',
            onTap: _isSubmitting ? null : _submit,
            loading: _isSubmitting,
            gradient: businessActionGradient,
            accent: businessAccent(context),
            height: 56,
            radius: 16,
            fontSize: 16,
          ),
        ),
      ),
    );
  }

  // ── Neutral header (no gradient — surgical orange) ──────────────────────
  Widget _header(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        children: [
          GxPressable(
            onTap: () => Navigator.pop(context),
            child: Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: context.gx.ink.withValues(alpha: 0.06),
                shape: BoxShape.circle,
                border:
                    Border.all(color: context.gx.ink.withValues(alpha: 0.10)),
              ),
              child: Icon(Icons.arrow_back_rounded,
                  color: context.gx.ink, size: 18),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Business Details',
                    style: TextStyle(
                        color: context.gx.ink,
                        fontSize: 19,
                        fontWeight: FontWeight.w900)),
                Text('Step 2 of 2 — almost there',
                    style: TextStyle(
                        color: cs.onSurfaceVariant, fontSize: 11)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: businessAccent(context).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: businessAccent(context).withValues(alpha: 0.3)),
            ),
            child: Text(_typePill,
                style: TextStyle(
                    color: businessAccent(context),
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8)),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(BuildContext context, String text) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }

  Future<void> _pickOnMap() async {
    if (_isSubmitting) return;
    final loc = ref.read(selectedLocationProvider);
    final current = ref.read(currentCityProvider);
    final selected = matchExactCity(
      ref.read(citiesProvider).value ?? const <CityEntry>[],
      _cityCtrl.text,
    );
    final result = await Navigator.push<PinnedLocation>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPinScreen(
          initialLat: _pin?.lat ?? _place?.lat ?? loc?.lat ?? selected?.lat ?? current?.lat ?? 8.5241,
          initialLng: _pin?.lng ?? _place?.lng ?? loc?.lng ?? selected?.lng ?? current?.lng ?? 76.9366,
          initialAddress: _addressCtrl.text.trim().isEmpty
              ? null
              : _addressCtrl.text.trim(),
        ),
      ),
    );
    if (result == null || !mounted) return;
    if (widget.type != BusinessType.hiring) {
      setState(() {
        _pin = result;
        _addressCtrl.text = result.address.trim();
      });
      final place = await _findPlace(result.cityLabel, result.region);
      if (!mounted) return;
      if (place != null) {
        _setPlace(place);
      } else {
        setState(() {
          _place = null;
          _cityCtrl.clear();
        });
        showGxSnack(context, 'Search and pick the business city or town from the list');
      }
      return;
    }
    final live = ref.read(citiesProvider).value ?? const <CityEntry>[];
    final matched = matchPinnedCity(
      live,
      localityLabel: result.cityLabel,
      address: result.address,
      region: result.region,
    );
    setState(() {
      _pin = result;
      _cityCtrl.text = matched?.displayName ?? result.cityLabel;
      _addressCtrl.text = result.address.trim();
    });
  }

  void _setPlace(HiringLocationPick? place) {
    setState(() {
      _place = place;
      _cityCtrl.text = place == null ? '' : '${place.name}, ${place.stateName}';
    });
  }

  /// The one town in [state] whose name or alias is exactly [name], if any.
  Future<HiringLocationPick?> _findPlace(String name, String? state) async {
    final query = name.trim();
    if (query.length < 2) return null;
    String norm(Object? s) {
      final v = (s ?? '').toString().trim().toLowerCase();
      return v == 'keralam' ? 'kerala' : v;
    }

    try {
      final rows =
          await ref.read(matchingRepositoryProvider).searchHiringLocations(query);
      final wantState = norm(state);
      final hits = rows
          .where((r) =>
              r['kind'] == 'PLACE' &&
              r['lat'] != null &&
              (r['matchKind'] == 'EXACT' || r['matchKind'] == 'ALIAS') &&
              (wantState.isEmpty || norm(r['stateName']) == wantState))
          .toList();
      if (hits.length != 1) return null;
      final r = hits.single;
      return HiringLocationPick(
        id: '${r['id']}',
        name: '${r['name'] ?? ''}',
        districtName: '${r['districtName'] ?? ''}',
        stateName: '${r['stateName'] ?? ''}',
        lat: (r['lat'] as num?)?.toDouble(),
        lng: (r['lng'] as num?)?.toDouble(),
        needsConfirmation: false,
      );
    } catch (_) {
      return null;
    }
  }

  Widget _cityField(BuildContext context) {
    final hiring = widget.type == BusinessType.hiring;
    final citiesAsync = ref.watch(citiesProvider);
    final cities = citiesAsync.value ?? const <CityEntry>[];
    if (!_citySeeded && cities.isNotEmpty) {
      _citySeeded = true;
      final loc = ref.read(selectedLocationProvider);
      final city = resolveLiveCity(
        cities,
        ref.read(currentCityProvider),
        lat: loc?.lat,
        lng: loc?.lng,
      );
      if (city != null && hiring) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _pin == null && _cityCtrl.text.trim().isEmpty) {
            _cityCtrl.text = city.displayName;
          }
        });
      } else if (city != null) {
        _findPlace(city.name, city.state).then((place) {
          if (mounted && place != null && _pin == null && _place == null) {
            _setPlace(place);
          }
        });
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hiring)
          GxCityField(
            cities: cities,
            controller: _cityCtrl,
            focusNode: _cityFocus,
            label: 'City *',
            hint: 'Search any city — Trivandrum or Thiruvananthapuram',
            enabled: !_isSubmitting,
            loading: false,
          )
        else ...[
          Text(
            'City or town *',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: context.gx.ink,
            ),
          ),
          const SizedBox(height: 6),
          HiringLocationSearch(
            embedded: true,
            placesOnly: true,
            selectedId: _place?.id,
            selectedLabel: _place?.label,
            onPick: _setPlace,
            onSelectionCleared: () => _setPlace(null),
          ),
        ],
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _isSubmitting ? null : _pickOnMap,
          icon: Icon(
            _pin == null
                ? Icons.add_location_alt_outlined
                : Icons.edit_location_alt_outlined,
            size: 18,
          ),
          label: Text(
            _pin == null ? 'Pick city on map' : 'Location pinned · tap to change',
          ),
        ),
      ],
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    int maxLines = 1,
    TextInputType keyboardType = TextInputType.text,
    List<TextInputFormatter>? inputFormatters,
  }) {
    return GxTextField(
      controller: controller,
      label: label,
      prefixIcon: icon,
      maxLines: maxLines,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      accent: businessAccent(context),
    );
  }
}
