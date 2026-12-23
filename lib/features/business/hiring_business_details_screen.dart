import '../../shared/widgets/module_route.dart';
import '../profile/addresses/address_place_picker.dart';
import '../../shared/widgets/business_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/config/app_config.dart';
import '../../repositories/auth_repository.dart';
import '../../repositories/business_repository.dart';
import '../../services/journey_tracker.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_text_field.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../booking/location_pin_screen.dart';
import 'business_registration_tracking.dart';
import 'hiring_business_verification_screen.dart';
import 'hiring_listing.dart';

/// Hiring Business Details — same chrome as service/rental listing, hiring fields only.
class HiringBusinessDetailsScreen extends ConsumerStatefulWidget {
  final HiringEmployerKind employerKind;

  const HiringBusinessDetailsScreen({super.key, required this.employerKind});

  @override
  ConsumerState<HiringBusinessDetailsScreen> createState() =>
      _HiringBusinessDetailsScreenState();
}

class _HiringBusinessDetailsScreenState
    extends ConsumerState<HiringBusinessDetailsScreen> {
  late final _journey =
      BusinessRegistrationTracking(ref.read(journeyTrackerProvider));
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  late final _employerTypeCtrl =
      TextEditingController(text: widget.employerKind.label);

  final Set<String> _industries = {};
  String? _companySize;
  PinnedLocation? _pin;
  AddressPlace? _place;
  String? _logoUrl;
  bool _uploadingLogo = false;
  bool _phoneVerified = false;

  @override
  void initState() {
    super.initState();
    if (!widget.employerKind.enabled) return;
    _journey.detailsViewed();
    final existing = ref.read(currentUserProvider).value?.phone;
    if (existing != null && existing.isNotEmpty) {
      _phoneCtrl.text = existing;
      _phoneVerified = true;
    }
    _phoneCtrl.addListener(_syncPhoneVerified);
  }

  void _syncPhoneVerified() {
    final userPhone = ref.read(currentUserProvider).value?.phone ?? '';
    final match = sameHiringPhone(_phoneCtrl.text, userPhone);
    if (match != _phoneVerified && match) {
      setState(() => _phoneVerified = true);
    } else if (!match && _phoneVerified) {
      setState(() => _phoneVerified = false);
    }
  }

  @override
  void dispose() {
    _phoneCtrl.removeListener(_syncPhoneVerified);
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _employerTypeCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickLogo() async {
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        imageQuality: 85,
      );
      if (!mounted || x == null) return;
      _journey.startDetails();
      setState(() => _uploadingLogo = true);
      final bytes = await x.readAsBytes();
      if (bytes.length > 5 * 1024 * 1024) {
        if (!mounted) return;
        setState(() => _uploadingLogo = false);
        showGxSnack(context, 'Logo must be 5MB or smaller',
            type: GxSnackType.error);
        return;
      }
      final url =
          await ref.read(businessRepositoryProvider).uploadImage(bytes, x.name);
      if (!mounted) return;
      setState(() {
        _logoUrl = url;
        _uploadingLogo = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingLogo = false);
      showGxSnack(context, 'Logo upload failed: $e', type: GxSnackType.error);
    }
  }

  Future<void> _verifyPhone() async {
    final digits = _phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 10) {
      showGxSnack(context, 'Enter a valid 10-digit business phone number');
      return;
    }
    final phone = hiringOtpPhone(_phoneCtrl.text);
    final otpCtrl = TextEditingController();
    try {
      final devOtp =
          await ref.read(authRepositoryProvider).signInWithPhone(phone);
      if (!mounted) return;
      if (devOtp != null) {
        otpCtrl.text = devOtp;
        showGxSnack(context, 'Dev OTP: $devOtp',
            type: GxSnackType.success, duration: const Duration(seconds: 6));
      }
      final ok = await showGxSheet<bool>(
        context,
        title: 'Verify Number',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Enter the 6-digit code sent to $phone',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 14),
            GxTextField(
              controller: otpCtrl,
              label: 'OTP',
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(AppConfig.otpLength),
              ],
              accent: businessAccent(context),
            ),
            const SizedBox(height: 16),
            GxButton(
              label: 'Verify',
              onTap: () => Navigator.pop(context, true),
              gradient: businessActionGradient,
              accent: businessAccent(context),
              height: 48,
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      await ref.read(authRepositoryProvider).confirmOtp(
            phoneNumber: phone,
            token: otpCtrl.text.trim(),
          );
      if (!mounted) return;
      setState(() => _phoneVerified = true);
      showGxSnack(context, 'Phone verified', type: GxSnackType.success);
    } catch (e) {
      if (!mounted) return;
      showGxSnack(context, 'Could not verify number. Try again.',
          type: GxSnackType.error);
    } finally {
      otpCtrl.dispose();
    }
  }

  void _continue() {
    ref.read(journeyTrackerProvider).track('business', 'verification_clicked');
    final pin = _pin;
    final place = _place;
    if (pin != null && (place == null || _addressCtrl.text != pin.address)) {
      showGxSnack(context, 'Confirm the town for the current map pin');
      return;
    }
    if (place == null) {
      showGxSnack(context, 'Choose a town or confirm the map locality');
      return;
    }
    final phoneDigits = _phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
    if (_nameCtrl.text.trim().isEmpty || _addressCtrl.text.trim().isEmpty) {
      showGxSnack(context, 'Please fill all required fields');
      return;
    }
    if (_industries.isEmpty) {
      showGxSnack(context, 'Select at least one industry');
      return;
    }
    if (phoneDigits.length < 10 || phoneDigits.length > 15) {
      showGxSnack(context, 'Enter a valid 10-digit business phone number');
      return;
    }
    if (!_phoneVerified) {
      showGxSnack(context, 'Verify your business phone number');
      return;
    }
    if (pin == null) {
      showGxSnack(context, 'Pin the exact business location on the map');
      return;
    }
    final email = _emailCtrl.text.trim();
    if (email.isNotEmpty && !email.contains('@')) {
      showGxSnack(context, 'Enter a valid business email, or leave it blank');
      return;
    }

    final draft = HiringListingDraft(
      employerKind: widget.employerKind,
      name: _nameCtrl.text.trim(),
      industries: _industries.toList(),
      companySize: _companySize,
      description: _descCtrl.text.trim(),
      logoUrl: _logoUrl,
      phone: phoneDigits.length == 10 ? phoneDigits : '+$phoneDigits',
      phoneVerified: _phoneVerified,
      email: email,
      address: pin.address.trim(),
      city: place.label,
      locationId: place.id,
      lat: pin.lat,
      lng: pin.lng,
      pinLabel: pin.locality,
      pinState: pin.region,
      pinSub: pin.address,
    );

    _journey.detailsSubmitted();
    Navigator.push(
      context,
      ModuleRoute.business(
        builder: (_) => HiringBusinessVerificationScreen(draft: draft),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pin = _pin;
    final kind = widget.employerKind;
    if (!kind.enabled) return const HiringUnavailableScreen();

    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Column(
          children: [
            _header(context),
            Expanded(
              child: SingleChildScrollView(
                primary: true,
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 8),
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
                              color: businessAccent(context)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Icon(Icons.work_outline_rounded,
                                color: businessAccent(context), size: 24),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  kind.detailsTitle,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  kind.detailsSubtitle,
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
                    _sectionLabel(context, 'BUSINESS INFO'),
                    _sectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _field(
                            controller: _nameCtrl,
                            label: 'Business / Company Name *',
                            icon: Icons.business_rounded,
                          ),
                          const SizedBox(height: 14),
                          GxTextField(
                            controller: _employerTypeCtrl,
                            label: 'Employer Type *',
                            prefixIcon: Icons.badge_outlined,
                            readOnly: true,
                            enabled: false,
                            accent: businessAccent(context),
                            blur: false,
                          ),
                          const SizedBox(height: 14),
                          Text(
                            kind.industryLabel.toUpperCase(),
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
                              for (final industry in hiringIndustryOptions)
                                FilterChip(
                                  label: Text(industry),
                                  selected: _industries.contains(industry),
                                  onSelected: (on) => setState(() {
                                    _journey.startDetails();
                                    if (on) {
                                      _industries.add(industry);
                                    } else {
                                      _industries.remove(industry);
                                    }
                                  }),
                                ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'COMPANY SIZE',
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
                              for (final size in hiringCompanySizes)
                                ChoiceChip(
                                  label: Text(size),
                                  selected: _companySize == size,
                                  onSelected: (_) {
                                    _journey.startDetails();
                                    setState(() => _companySize = size);
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          _field(
                            controller: _descCtrl,
                            label: 'Brief Description',
                            icon: Icons.info_outline,
                            maxLines: 3,
                          ),
                          const SizedBox(height: 14),
                          GxPressable(
                            onTap: _uploadingLogo ? null : _pickLogo,
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                    color: cs.outlineVariant
                                        .withValues(alpha: 0.4)),
                              ),
                              child: Column(
                                children: [
                                  if (_uploadingLogo)
                                    const SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                          valueColor: AlwaysStoppedAnimation(
                                              businessActionGreen)),
                                    )
                                  else
                                    Icon(
                                      _logoUrl != null
                                          ? Icons.check_circle_rounded
                                          : Icons.add_photo_alternate_outlined,
                                      color: _logoUrl != null
                                          ? GixbeeTheme.accentGreen
                                          : businessActionGreen,
                                    ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _logoUrl != null
                                        ? 'Logo uploaded — tap to replace'
                                        : 'Company Logo (optional)',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                      color: _logoUrl != null
                                          ? GixbeeTheme.accentGreen
                                          : businessActionGreen,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    _sectionLabel(context, 'CONTACT'),
                    _sectionCard(
                      child: Column(
                        children: [
                          GxTextField(
                            controller: _phoneCtrl,
                            onChanged: (_) => _journey.startDetails(),
                            label: 'Business Phone Number *',
                            prefixIcon: Icons.phone_outlined,
                            keyboardType: TextInputType.phone,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                  RegExp(r'[0-9+\s\-()]')),
                              LengthLimitingTextInputFormatter(18),
                            ],
                            accent: businessAccent(context),
                            blur: false,
                            suffix: _phoneVerified
                                ? const Text(
                                    'OTP Verified ✓',
                                    style: TextStyle(
                                      color: GixbeeTheme.accentGreen,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 11,
                                    ),
                                  )
                                : GxPressable(
                                    onTap: _verifyPhone,
                                    child: Text(
                                      'Verify Number',
                                      style: TextStyle(
                                        color: businessAccent(context),
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                          ),
                          const SizedBox(height: 14),
                          _field(
                            controller: _emailCtrl,
                            label: 'Business Email',
                            icon: Icons.mail_outline_rounded,
                            keyboardType: TextInputType.emailAddress,
                            hint: 'e.g. hr@company.com',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    _sectionLabel(context, 'LOCATION'),
                    _sectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _field(
                            controller: _addressCtrl,
                            label: 'Headquarters / Main Address *',
                            icon: Icons.location_on_outlined,
                            maxLines: 2,
                            readOnly: pin != null,
                          ),
                          const SizedBox(height: 14),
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
                        ],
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
            label: 'Continue to Verification',
            icon: Icons.arrow_forward_rounded,
            onTap: _continue,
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
                Text('Step 2 of 2',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: businessAccent(context).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                  color: businessAccent(context).withValues(alpha: 0.3)),
            ),
            child: Text('HIRING',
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

  Widget _sectionCard({required Widget child}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.2)),
      ),
      child: child,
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

  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    int maxLines = 1,
    bool readOnly = false,
    TextInputType keyboardType = TextInputType.text,
    String? hint,
  }) {
    return GxTextField(
      controller: controller,
      readOnly: readOnly,
      onChanged: (_) => _journey.startDetails(),
      label: label,
      hint: hint,
      prefixIcon: icon,
      maxLines: maxLines,
      keyboardType: keyboardType,
      accent: businessAccent(context),
      blur: false,
    );
  }
}
