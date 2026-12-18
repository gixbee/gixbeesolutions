import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/config/app_config.dart';
import '../../repositories/auth_repository.dart'; // currentUserProvider
import '../../repositories/talent_repository.dart';
import '../../repositories/worker_repository.dart';
import '../../services/journey_tracker.dart';
import '../../shared/widgets/dribbble_background.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_skeleton.dart';
import '../../shared/widgets/gx_text_field.dart';
import '../../theme.dart';
import '../worker/go_live_screen.dart';
import '../../shared/media/profile_photo.dart';
import 'pro_skill_provider.dart';
import 'pro_skill_taxonomy.dart';

/// "Register as Pro" / Earn Hourly — full multi-step onboarding wizard.
///
/// Step 1 Profile  — photo upload + short bio
/// Step 2 Skills   — trade categories with sub-skill checkboxes + base rate
/// Step 3 Verify   — professional review status + certificate upload
/// Step 4 Review   — summary → submit → Go Live
///
/// Gixbee 2026 design: neutral header, progress dots, glass cards, bento
/// trade cards, surgical orange (single gradient = the final CTA).
/// Public constructor unchanged — `const RegisterProScreen()` is used by
/// home_screen, profile_screen and talent_profile_screen.
class RegisterProScreen extends ConsumerStatefulWidget {
  final int initialStep;
  final bool isEditingSkills;

  const RegisterProScreen({
    super.key,
    this.initialStep = 0,
    this.isEditingSkills = false,
  });

  @override
  ConsumerState<RegisterProScreen> createState() => _RegisterProScreenState();
}

class _RegisterProScreenState extends ConsumerState<RegisterProScreen> {
  bool _detailsStarted = false;

  void _startDetails() {
    if (_detailsStarted) return;
    _detailsStarted = true;
    ref.read(journeyTrackerProvider).track('earn_hourly', 'details_started');
  }

  int _step = 0;
  bool _isLoading = true;
  bool _isSubmitting = false;
  bool _uploadingPhoto = false;
  bool _uploadingCert = false;

  String? _professionalStatus;
  String? _photoUrl;
  final List<String> _certificates = [];
  bool _profileLoadFailed = false;

  final _bioCtrl = TextEditingController();

  /// trade name -> specific hourly rate override
  final Map<String, TextEditingController> _tradeRateCtrls = {};

  /// Master IDs are independent of the current display label. A present key
  /// with an empty map opts into general requests for an unmapped trade.
  final Map<String, Map<String, ProSkill>> _selected = {};
  final Set<String> _unmappedTrades = {};

  /// trade name -> is expanded
  final Set<String> _expandedTrades = {};

  /// trade name -> skill ID (for previously saved skills so we can delete them)
  final Map<String, String> _savedSkillIds = {};

  @override
  void initState() {
    super.initState();
    _step = widget.initialStep;
    // Home / Edit Profile already store the photo on the user. Show it
    // immediately so step 1 does not look like a blank "upload again".
    _photoUrl = firstNonEmptyPhoto([
      ref.read(currentUserProvider).value?.avatar,
    ]);
    _fetchProfile();
  }

  @override
  void dispose() {
    _bioCtrl.dispose();
    for (final ctrl in _tradeRateCtrls.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  String _fullUrl(String path) =>
      path.startsWith('http') ? path : '${AppConfig.baseUrl}$path';

  Future<void> _fetchProfile() async {
    final tracker = ref.read(journeyTrackerProvider);
    tracker.track('earn_hourly', 'registration_viewed');
    try {
      final profile = await ref.read(talentRepositoryProvider).getProfile();
      if (!mounted) return;
      final trades = await ref.refresh(proTradesProvider.future);
      if (!mounted) return;
      final activeNames = trades.map((trade) => trade.name).toSet();
      final saved = (profile['professionalSkills'] as List? ?? const [])
          .whereType<Map>()
          .where((entry) => activeNames.contains(entry['name']));
      // Restore only active mappings, in parallel and only for saved trades.
      final restored = await Future.wait(saved.map((entry) async {
        final name = entry['name'] as String;
        final options = await ref.refresh(subSkillsProvider(name).future);
        final general = options.isEmpty &&
            (entry['subSkillIds'] as List? ?? const []).isEmpty;
        return (
          name: name,
          entry: entry,
          data: restoreProSkills(entry, options),
          general: general
        );
      }));
      if (!mounted) return;

      final userMap = profile['user'];
      final nestedAvatar = userMap is Map
          ? (userMap['profileImageUrl'] ?? userMap['avatar']) as String?
          : null;
      setState(() {
        _photoUrl = firstNonEmptyPhoto([
          profile['photoUrl'] as String?,
          nestedAvatar,
          _photoUrl,
          ref.read(currentUserProvider).value?.avatar,
        ]);
        _certificates
          ..clear()
          ..addAll((profile['certificates'] as List? ?? []).cast<String>());
        for (final item in restored) {
          final name = item.name;
          if (item.entry['id'] != null) {
            _savedSkillIds[name] = item.entry['id'].toString();
          }
          final skills = item.data.skills;
          if (skills.isEmpty && !item.general) {
            _unmappedTrades.add(name);
          } else {
            _selected[name] = {for (final skill in skills) skill.id: skill};
          }
          _expandedTrades.add(name);
          _tradeRateCtrls[name] = TextEditingController(
              text: item.entry['hourlyRate']?.toString() ?? '');
          if (_bioCtrl.text.isEmpty) _bioCtrl.text = item.data.bio;
        }
        _isLoading = false;
      });
      final status =
          await ref.read(talentRepositoryProvider).getVerificationStatus();
      if (!mounted) return;
      // Older APIs called the professional status "status". Neither field
      // represents an independent identity verification.
      setState(() {
        _professionalStatus =
            (status['professionalStatus'] ?? status['status']) as String?;
      });
    } catch (_) {
      // Do not let a failed read turn an edit into a blank profile.
      // The independent verification lookup may fail after loading succeeds.
      if (!mounted || !_isLoading) return;
      tracker.track('earn_hourly', 'registration_viewed', failed: true);
      setState(() {
        _profileLoadFailed = true;
        _isLoading = false;
      });
    }
  }

  bool get _isVerified => _professionalStatus == 'VERIFIED';

  bool get _hasSkillSelection => _selected.isNotEmpty;

  /// Trades with selected tasks but no valid hourly rate (> 0) — the rate is
  /// MANDATORY per selected trade. (Client bug: a Carpenter with tasks ticked
  /// and ₹0 rate sailed through to review; the profile then advertised ₹0/hr
  /// and the customer-side "Suggested ₹X" averaged zeros.)
  List<String> get _tradesMissingRate => _selected.keys.where((t) {
        final txt = _tradeRateCtrls[t]?.text.trim() ?? '';
        final rate = double.tryParse(txt) ?? 0;
        return !rate.isFinite || rate <= 0;
      }).toList();

  bool get _canAdvance {
    switch (_step) {
      case 1:
        return _hasSkillSelection;
      default:
        return true;
    }
  }

  // ── Photo + certificate uploads (image_picker → /uploads/image) ──────────
  Future<void> _pickPhoto() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final jpeg = await pickWhatsAppProfilePhoto(context);
      if (!mounted || jpeg == null) return;
      _startDetails();
      setState(() => _uploadingPhoto = true);
      final url = await ref
          .read(talentRepositoryProvider)
          .uploadImage(jpeg, 'profile.jpg');
      if (!mounted) return;
      setState(() {
        _photoUrl = url;
        _uploadingPhoto = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingPhoto = false);
      messenger.showSnackBar(
          gxSnackBar('Photo upload failed: $e', type: GxSnackType.error));
    }
  }

  Future<void> _addCertificate() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (!mounted || x == null) return;
      _startDetails();
      setState(() => _uploadingCert = true);
      final bytes = await x.readAsBytes();
      final url =
          await ref.read(talentRepositoryProvider).uploadImage(bytes, x.name);
      if (!mounted) return;
      setState(() {
        _certificates.add(url);
        _uploadingCert = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingCert = false);
      messenger.showSnackBar(
          gxSnackBar('Certificate upload failed: $e', type: GxSnackType.error));
    }
  }

  void _toggleSub(String trade, ProSkill sub) {
    if (_isSubmitting) return;
    setState(() {
      final skills = _selected.putIfAbsent(trade, () => {});
      if (skills.containsKey(sub.id)) {
        skills.remove(sub.id);
      } else if (skills.length < maxProSkills) {
        skills[sub.id] = sub;
        _unmappedTrades.remove(trade);
        ref
            .read(journeyTrackerProvider)
            .track('earn_hourly', 'skill_added', selection: sub.id);
      }
      if (skills.isEmpty) _selected.remove(trade);
    });
  }

  void _toggleGeneral(String trade, bool selected) {
    if (_isSubmitting) return;
    setState(() {
      if (selected) {
        _selected[trade] = {};
        _unmappedTrades.remove(trade);
        ref
            .read(journeyTrackerProvider)
            .track('earn_hourly', 'skill_added', selection: trade);
      } else {
        _selected.remove(trade);
      }
    });
  }

  /// Check every selection before writing any part of a multi-trade profile.
  /// A remap must never silently switch a worker to category-wide matching.
  Future<bool> _checkMappings() async {
    final trades = await ref.refresh(proTradesProvider.future);
    if (!mounted) return false;
    final activeNames = trades.map((trade) => trade.name).toSet();
    final retired = _selected.keys.toSet().difference(activeNames);
    if (retired.isNotEmpty) {
      setState(() {
        _step = 1;
        for (final name in retired) {
          _selected.remove(name);
          // Keep the historical professional skill. An admin retiring a
          // trade is different from the worker explicitly removing it.
          _savedSkillIds.remove(name);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(gxSnackBar(
        '${retired.map(tradeDisplayName).join(', ')} no longer available. Review your trades.',
        type: GxSnackType.error,
      ));
      return false;
    }
    final changes = <String, Map<String, ProSkill>>{};
    await Future.wait(_selected.entries.map((entry) async {
      final current = await ref.refresh(subSkillsProvider(entry.key).future);
      final valid = {
        for (final skill in current)
          if (entry.value.containsKey(skill.id)) skill.id: skill,
      };
      final changed = entry.value.isEmpty
          ? current.isNotEmpty
          : entry.value.values.any((s) => valid[s.id]?.label != s.label);
      if (changed) changes[entry.key] = valid;
    }));
    if (!mounted) return false;
    if (changes.isEmpty) return true;
    setState(() {
      _step = 1;
      for (final entry in changes.entries) {
        _expandedTrades.add(entry.key);
        if (entry.value.isEmpty) {
          _selected.remove(entry.key);
          if (_savedSkillIds.containsKey(entry.key)) {
            _unmappedTrades.add(entry.key);
          }
        } else {
          _selected[entry.key] = entry.value;
        }
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(gxSnackBar(
      'Skills changed for ${changes.keys.map(tradeDisplayName).join(', ')}. Review your selection.',
      type: GxSnackType.error,
    ));
    return false;
  }

  /// Advance / submit with rate validation. Leaving the skills step (or
  /// saving in edit mode) requires every selected trade to carry a rate —
  /// missing ones are auto-expanded and named so the fix is one glance away.
  void _advanceOrSubmit(bool isLast) {
    if (_step == 1 || widget.isEditingSkills) {
      if (_unmappedTrades.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(gxSnackBar(
          'Choose current skills or remove ${_unmappedTrades.map(tradeDisplayName).join(', ')}.',
          type: GxSnackType.error,
        ));
        return;
      }
      final missing = _tradesMissingRate;
      if (missing.isNotEmpty) {
        setState(() => _expandedTrades.addAll(missing));
        ScaffoldMessenger.of(context).showSnackBar(gxSnackBar(
          'Set an hourly rate for: ${missing.map(tradeDisplayName).join(', ')}',
          type: GxSnackType.error,
        ));
        return;
      }
    }
    if (isLast) {
      _submit();
    } else {
      setState(() => _step++);
    }
  }

  Future<void> _submit() async {
    if (!_hasSkillSelection || _unmappedTrades.isNotEmpty) {
      setState(() => _step = 1);
      return;
    }
    // Defense in depth — the review step can be reached with stale state if
    // rates were cleared after passing the skills gate.
    final missing = _tradesMissingRate;
    if (missing.isNotEmpty) {
      setState(() {
        _step = 1;
        _expandedTrades.addAll(missing);
      });
      ScaffoldMessenger.of(context).showSnackBar(gxSnackBar(
        'Set an hourly rate for: ${missing.map(tradeDisplayName).join(', ')}',
        type: GxSnackType.error,
      ));
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final editingExisting = _savedSkillIds.isNotEmpty ||
        (ref.read(currentUserProvider).value?.isWorker ?? false);
    final tracker = ref.read(journeyTrackerProvider);
    setState(() => _isSubmitting = true);
    try {
      if (!await _checkMappings()) {
        if (mounted) setState(() => _isSubmitting = false);
        return;
      }
      final repo = ref.read(talentRepositoryProvider);
      await repo.updateProfile({
        'photoUrl': _photoUrl,
        'certificates': _certificates,
      });
      final bio = _bioCtrl.text.trim();

      // Save mapped IDs separately so punctuation in a bio or label cannot
      // change the tasks a professional is eligible for.
      for (final entry in _selected.entries) {
        final rate = double.parse(_tradeRateCtrls[entry.key]!.text.trim());
        await repo.addOrUpdateSkill(
          entry.key,
          rate,
          bio,
          {},
          subSkillIds: entry.value.keys.toList(),
        );
      }
      for (final saved in _savedSkillIds.entries) {
        if (!_selected.containsKey(saved.key)) {
          await repo.removeSkill(saved.value);
        }
      }

      // Go Live activation remains per trade. Dispatch intersects these
      // active trades with the professional's mapped IDs.
      final workerRepo = ref.read(workerRepositoryProvider);
      final tradeSkills = _selected.keys.toList();
      // Representative profile rate — this was HARDCODED 0.0, so every
      // wizard-registered pro advertised ₹0/hr on worker cards and dragged
      // the customer-side "Suggested ₹X" average down to zero. Use the
      // average of the per-trade rates the pro actually entered.
      final rates = tradeSkills
          .map((t) =>
              double.tryParse(_tradeRateCtrls[t]?.text.trim() ?? '') ?? 0)
          .where((r) => r > 0)
          .toList();
      final profileRate = rates.isEmpty
          ? 0.0
          : (rates.reduce((a, b) => a + b) / rates.length).roundToDouble();
      await workerRepo.registerWorker(
        skills: tradeSkills,
        hourlyRate: profileRate,
        bio: bio,
      );
    } catch (e) {
      tracker.track('earn_hourly', 'registration_submitted', failed: true);
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      messenger.showSnackBar(
          gxSnackBar('Could not save: $e', type: GxSnackType.error));
      return;
    }
    tracker.track('earn_hourly', 'registration_submitted');
    if (!mounted) return;

    // Refresh both the user and an existing Go Live screen before returning
    // so the registration prompt cannot reappear with stale profile data.
    ref.invalidate(currentUserProvider);
    ref.invalidate(goLiveDashboardProvider);
    ref.invalidate(talentProfileProvider);
    try {
      await ref.read(currentUserProvider.future);
    } catch (_) {}

    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if ((editingExisting || widget.isEditingSkills) &&
        Navigator.of(context).canPop()) {
      Navigator.of(context).pop(true);
    } else {
      _goLive();
    }
  }

  void _goLive() {
    // Replace the wizard so back returns Home, not the just-finished form.
    Navigator.pushReplacement(
      context,
      ModuleRoute.earnHourly(builder: (_) => const GoLiveScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      body: DribbbleBackground(
        child: SafeArea(
          child: Column(
            children: [
              _header(cs),
              if (!widget.isEditingSkills) _progress(cs),
              Expanded(
                child: _isLoading
                    ? _skeleton()
                    : _profileLoadFailed
                        ? Center(
                            child: TextButton.icon(
                              onPressed: () {
                                setState(() {
                                  _isLoading = true;
                                  _profileLoadFailed = false;
                                });
                                _fetchProfile();
                              },
                              icon: const Icon(Icons.refresh),
                              label: const Text(
                                  'Could not load your skills. Retry'),
                            ),
                          )
                        : SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                            child: _stepBody(cs),
                          ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar:
          _isLoading || _profileLoadFailed ? null : _bottomBar(cs),
    );
  }

  // ── Header ────────────────────────────────────────────────────────────────
  Widget _header(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          GxPressable(
            onTap: () => (_step == 0 || widget.isEditingSkills)
                ? Navigator.pop(context)
                : setState(() => _step--),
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
                Text(
                    widget.isEditingSkills
                        ? 'Edit Services & Skills'
                        : 'Register as Pro',
                    style: TextStyle(
                        color: context.gx.ink,
                        fontSize: 19,
                        fontWeight: FontWeight.w900)),
                if (!widget.isEditingSkills)
                  Text(_stepTitle,
                      style:
                          TextStyle(color: cs.onSurfaceVariant, fontSize: 11)),
              ],
            ),
          ),
          if (_isVerified)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: GixbeeTheme.accentGreen.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                    color: GixbeeTheme.accentGreen.withValues(alpha: 0.4)),
              ),
              child: Text('PRO APPROVED',
                  style: TextStyle(
                      color: GixbeeTheme.accentGreen,
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8)),
            ),
        ],
      ),
    );
  }

  String get _stepTitle {
    switch (_step) {
      case 0:
        return 'Step 1 of 4 — Your profile';
      case 1:
        return 'Step 2 of 4 — Your skills';
      case 2:
        return 'Step 3 of 4 — Verification';
      default:
        return 'Step 4 of 4 — Review & submit';
    }
  }

  // ── Progress dots ───────────────────────────────────────────────────────
  Widget _progress(ColorScheme cs) {
    const labels = ['Profile', 'Skills', 'Verify', 'Go Live'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Row(
        children: List.generate(labels.length, (i) {
          final done = i < _step;
          final active = i == _step;
          return Expanded(
            child: Row(
              children: [
                Column(
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: (done || active)
                            ? GixbeeTheme.accentGold
                            : context.gx.ink.withValues(alpha: 0.08),
                      ),
                      alignment: Alignment.center,
                      child: done
                          ? Icon(Icons.check_rounded,
                              size: 13, color: context.gx.onAccent)
                          : Text('${i + 1}',
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: active
                                      ? context.gx.onAccent
                                      : cs.onSurfaceVariant)),
                    ),
                    const SizedBox(height: 4),
                    Text(labels[i],
                        style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.3,
                            color: active
                                ? GixbeeTheme.accentGold
                                : cs.onSurfaceVariant)),
                  ],
                ),
                if (i < labels.length - 1)
                  Expanded(
                    child: Container(
                      height: 2,
                      margin:
                          const EdgeInsets.only(bottom: 16, left: 2, right: 2),
                      color: done
                          ? GixbeeTheme.accentGold
                          : context.gx.ink.withValues(alpha: 0.08),
                    ),
                  ),
              ],
            ),
          );
        }),
      ),
    );
  }

  Widget _stepBody(ColorScheme cs) {
    switch (_step) {
      case 0:
        return _stepProfile(cs);
      case 1:
        return _stepSkills(cs);
      case 2:
        return _stepVerify(cs);
      default:
        return _stepReview(cs);
    }
  }

  // ── STEP 1: Profile ───────────────────────────────────────────────────────
  Widget _stepProfile(ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: GxPressable(
            onTap: _uploadingPhoto ? null : _pickPhoto,
            child: Stack(
              children: [
                Container(
                  width: 104,
                  height: 104,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: GixbeeTheme.accentGold.withValues(alpha: 0.12),
                    border: Border.all(
                        color: GixbeeTheme.accentGold.withValues(alpha: 0.4),
                        width: 2),
                    image: (_photoUrl != null && _photoUrl!.isNotEmpty)
                        ? DecorationImage(
                            image: NetworkImage(_fullUrl(_photoUrl!)),
                            fit: BoxFit.cover)
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: _uploadingPhoto
                      ? const CircularProgressIndicator(
                          color: GixbeeTheme.accentGold, strokeWidth: 2)
                      : (_photoUrl == null || _photoUrl!.isEmpty)
                          ? const Icon(Icons.person_rounded,
                              size: 48, color: GixbeeTheme.accentGold)
                          : null,
                ),
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.all(7),
                    decoration: const BoxDecoration(
                      color: GixbeeTheme.accentGold,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.camera_alt_rounded,
                        size: 16, color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Center(
          child: Text(registerProPhotoHint(_photoUrl),
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
        ),
        const SizedBox(height: 24),
        _label(cs, 'ABOUT YOU'),
        GxTextField(
          controller: _bioCtrl,
          onChanged: (_) => _startDetails(),
          accent: GixbeeTheme.accentGold,
          maxLines: 4,
          hint: 'Tell customers about your experience and what you do best…',
        ),
        const SizedBox(height: 8),
        Text('This appears on your public profile when you apply for jobs.',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11)),
      ],
    );
  }

  // ── STEP 2: Skills ──────────────────────────────────────────────────────
  Widget _stepSkills(ColorScheme cs) {
    final selectedFlat = <MapEntry<String, ProSkill>>[];
    for (final e in _selected.entries) {
      for (final sub in e.value.values) {
        selectedFlat.add(MapEntry(e.key, sub));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label(cs, 'SELECT YOUR SKILLS'),
        Text(
            'Choose the skills you offer in each trade. You can receive '
            'requests matching your skills and general requests for that trade.',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11)),
        // Upsert transparency (client question: "why does registration have
        // pre-ticked data?") — when an existing profile prefilled the wizard,
        // say so, instead of letting it look like defaults for a new user.
        if (_savedSkillIds.isNotEmpty && !widget.isEditingSkills) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: GixbeeTheme.accentGold.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: GixbeeTheme.accentGold.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                const Icon(Icons.history_rounded,
                    size: 16, color: GixbeeTheme.accentGold),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Your saved skills and rates are pre-filled — submitting '
                    'updates your existing profile.',
                    style: TextStyle(
                        fontSize: 11, height: 1.4, color: cs.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (selectedFlat.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in selectedFlat)
                InputChip(
                  label: Text('${tradeDisplayName(e.key)}: ${e.value.label}',
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w600)),
                  onDeleted: () => _toggleSub(e.key, e.value),
                  deleteIconColor: GixbeeTheme.accentGold,
                  backgroundColor:
                      GixbeeTheme.accentGold.withValues(alpha: 0.10),
                  side: BorderSide(
                      color: GixbeeTheme.accentGold.withValues(alpha: 0.35)),
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        ref.watch(proTradesProvider).when(
              data: (trades) => trades.isEmpty
                  ? const Text('There are no active trades right now.')
                  : Column(
                      children: trades.map((t) => _tradeCard(cs, t)).toList(),
                    ),
              loading: () => const Center(
                child: Padding(
                  padding: EdgeInsets.all(32.0),
                  child:
                      CircularProgressIndicator(color: GixbeeTheme.accentGold),
                ),
              ),
              error: (_, __) => TextButton.icon(
                onPressed: () => ref.invalidate(proTradesProvider),
                icon: const Icon(Icons.refresh),
                label: const Text('Could not load trades. Retry'),
              ),
            ),
      ],
    );
  }

  Widget _tradeCard(ColorScheme cs, ProTrade trade) {
    final selected = _selected[trade.name] ?? const <String, ProSkill>{};
    final count = selected.length;
    final active = _selected.containsKey(trade.name);

    _tradeRateCtrls.putIfAbsent(trade.name, () => TextEditingController());
    final rateCtrl = _tradeRateCtrls[trade.name]!;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: active
                ? GixbeeTheme.accentGold.withValues(alpha: 0.4)
                : cs.outlineVariant.withValues(alpha: 0.2),
          ),
        ),
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: ValueKey(trade.name),
            initiallyExpanded: _expandedTrades.contains(trade.name),
            onExpansionChanged: (expanded) {
              if (expanded) {
                ref.read(journeyTrackerProvider).track(
                    'earn_hourly', 'add_skill_clicked',
                    selection: trade.name);
              }
              setState(() {
                if (expanded) {
                  _expandedTrades.add(trade.name);
                } else {
                  _expandedTrades.remove(trade.name);
                }
              });
            },
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            leading: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: active
                    ? GixbeeTheme.accentGold.withValues(alpha: 0.16)
                    : context.gx.ink.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(trade.icon,
                  size: 20,
                  color: active ? GixbeeTheme.accentGold : cs.onSurfaceVariant),
            ),
            title: Text(trade.displayName,
                style:
                    const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
            subtitle: Text(
                !active
                    ? 'Tap to choose skills'
                    : count == 0
                        ? 'General requests only'
                        : '$count selected',
                style: TextStyle(
                    fontSize: 11,
                    color:
                        active ? GixbeeTheme.accentGold : cs.onSurfaceVariant)),
            children: [
              if (active)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: GxTextField(
                    controller: rateCtrl,
                    label: '${trade.displayName} Hourly Rate (₹)',
                    keyboardType: TextInputType.number,
                    prefixIcon: Icons.currency_rupee_rounded,
                    hint: 'e.g. 300',
                    onChanged: (_) => _startDetails(),
                  ),
                ),
              if (_unmappedTrades.contains(trade.name))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                      'Your previous skills are no longer available. '
                      'Select current skills or remove this trade.'),
                  subtitle: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () =>
                          setState(() => _unmappedTrades.remove(trade.name)),
                      child: const Text('Remove trade'),
                    ),
                  ),
                ),
              if (active || _expandedTrades.contains(trade.name))
                Consumer(
                  builder: (context, ref, _) {
                    ref.listen(subSkillsProvider(trade.name), (_, options) {
                      if (options.hasError &&
                          !options.isLoading &&
                          !_isSubmitting) {
                        ref.read(journeyTrackerProvider).track(
                            'earn_hourly', 'add_skill_clicked',
                            selection: trade.name, failed: true);
                      }
                    });
                    final asyncSubSkills =
                        ref.watch(subSkillsProvider(trade.name));
                    return asyncSubSkills.when(
                      data: (subSkills) {
                        if (subSkills.isEmpty) {
                          return CheckboxListTile(
                            value: active && selected.isEmpty,
                            onChanged: _isSubmitting
                                ? null
                                : (value) =>
                                    _toggleGeneral(trade.name, value == true),
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Accept general requests'),
                            subtitle: const Text(
                              'This trade has no listed skills. You can receive requests marked “Other” only.',
                            ),
                          );
                        }
                        return Column(
                          children: [
                            for (final skill in subSkills)
                              CheckboxListTile(
                                key: ValueKey(skill.id),
                                value: selected.containsKey(skill.id),
                                onChanged: _isSubmitting
                                    ? null
                                    : (_) => _toggleSub(trade.name, skill),
                                activeColor: GixbeeTheme.accentGold,
                                checkColor: context.gx.onAccent,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                contentPadding: EdgeInsets.zero,
                                title: Text(skill.label,
                                    style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600)),
                                subtitle: skill.description.isEmpty
                                    ? null
                                    : Text(skill.description,
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: cs.onSurfaceVariant)),
                              ),
                          ],
                        );
                      },
                      loading: () => const Padding(
                        padding: EdgeInsets.all(16.0),
                        child: CircularProgressIndicator(
                            color: GixbeeTheme.accentGold),
                      ),
                      error: (_, __) => TextButton.icon(
                        onPressed: () =>
                            ref.invalidate(subSkillsProvider(trade.name)),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Could not load skills. Retry'),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ── STEP 3: Verify ──────────────────────────────────────────────────────
  Widget _stepVerify(ColorScheme cs) {
    final (title, detail) = switch (_professionalStatus) {
      'VERIFIED' => (
          'Professional profile approved',
          'Your professional profile has passed manual review.',
        ),
      'REJECTED' => (
          'Professional profile rejected',
          'Contact support for help with your application.',
        ),
      'PENDING' => (
          'Review in progress',
          'Gixbee is reviewing your professional profile.',
        ),
      'NOT_STARTED' => (
          'Professional profile review',
          'Submit your profile for review before going live.',
        ),
      _ => (
          'Review status unavailable',
          'Check your status in Go Live before accepting work.',
        ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label(cs, 'PROFESSIONAL REVIEW'),
        Material(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(16),
          child: ListTile(
            leading: Icon(
              _isVerified ? Icons.verified_rounded : Icons.fact_check_outlined,
              color:
                  _isVerified ? GixbeeTheme.accentGreen : cs.onSurfaceVariant,
            ),
            title: Text(title,
                style:
                    const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
            subtitle: Text(detail,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
          ),
        ),
        const SizedBox(height: 24),
        _label(cs, 'CERTIFICATES & DOCUMENTS'),
        Text(
            'Upload certificates or licenses that support your professional profile.',
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            ..._certificates.asMap().entries.map((e) => _certThumb(cs, e.key)),
            _addCertTile(cs),
          ],
        ),
      ],
    );
  }

  Widget _certThumb(ColorScheme cs, int index) {
    final url = _fullUrl(_certificates[index]);
    return SizedBox(
      width: 96,
      height: 96,
      child: Stack(
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border:
                  Border.all(color: cs.outlineVariant.withValues(alpha: 0.3)),
              image:
                  DecorationImage(image: NetworkImage(url), fit: BoxFit.cover),
            ),
          ),
          Positioned(
            top: 2,
            right: 2,
            child: GxPressable(
              onTap: () => setState(() => _certificates.removeAt(index)),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(
                    color: Colors.black54, shape: BoxShape.circle),
                child: const Icon(Icons.close_rounded,
                    size: 14, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _addCertTile(ColorScheme cs) {
    return GxPressable(
      onTap: _uploadingCert ? null : _addCertificate,
      child: Container(
        width: 96,
        height: 96,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.25)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _uploadingCert
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: GixbeeTheme.accentGold))
                : Icon(Icons.add_photo_alternate_outlined,
                    size: 26, color: GixbeeTheme.accentGold),
            const SizedBox(height: 4),
            Text(_uploadingCert ? 'Uploading' : 'Add',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 10)),
          ],
        ),
      ),
    );
  }

  // ── STEP 4: Review ──────────────────────────────────────────────────────
  Widget _stepReview(ColorScheme cs) {
    final selectedTrades = _selected.entries;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: GixbeeTheme.accentGold.withValues(alpha: 0.12),
                image: (_photoUrl != null && _photoUrl!.isNotEmpty)
                    ? DecorationImage(
                        image: NetworkImage(_fullUrl(_photoUrl!)),
                        fit: BoxFit.cover)
                    : null,
              ),
              alignment: Alignment.center,
              child: (_photoUrl == null || _photoUrl!.isEmpty)
                  ? const Icon(Icons.person_rounded,
                      size: 30, color: GixbeeTheme.accentGold)
                  : null,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Custom rates per trade',
                      style: const TextStyle(
                          fontWeight: FontWeight.w900, fontSize: 16)),
                  const SizedBox(height: 2),
                  Text(
                      '${selectedTrades.length} trade(s) · '
                      '${_certificates.length} document(s)',
                      style:
                          TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
        if (_bioCtrl.text.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          _label(cs, 'ABOUT'),
          Text(_bioCtrl.text.trim(),
              style: TextStyle(color: cs.onSurface, fontSize: 13, height: 1.5)),
        ],
        const SizedBox(height: 18),
        _label(cs, 'SKILLS'),
        ...selectedTrades.map((e) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tradeDisplayName(e.key),
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 13)),
                  const SizedBox(height: 6),
                  if (e.value.isEmpty) const Text('General requests only'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: e.value.values
                        .map((s) => Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: GixbeeTheme.accentGold
                                    .withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                    color: GixbeeTheme.accentGold
                                        .withValues(alpha: 0.3)),
                              ),
                              child: Text(s.label,
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: GixbeeTheme.accentGold)),
                            ))
                        .toList(),
                  ),
                ],
              ),
            )),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: GixbeeTheme.accentGold.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
                color: GixbeeTheme.accentGold.withValues(alpha: 0.25)),
          ),
          child: Row(
            children: [
              const Icon(Icons.info_outline_rounded,
                  size: 18, color: GixbeeTheme.accentGold),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                    'Submit your profile and skills for review. You can go live '
                    'once your profile is approved and you meet the Go Live requirements.',
                    style: TextStyle(
                        color: cs.onSurfaceVariant, fontSize: 11, height: 1.4)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Bottom bar ──────────────────────────────────────────────────────────
  Widget _bottomBar(ColorScheme cs) {
    final isLast = _step == 3 || widget.isEditingSkills;
    final enabled = _canAdvance && !_isSubmitting;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(
          top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.1)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            if (_step > 0 && !widget.isEditingSkills) ...[
              Expanded(
                child: GxButton(
                  label: 'Back',
                  filled: false,
                  accent: context.gx.ink,
                  height: 52,
                  onTap: _isSubmitting ? null : () => setState(() => _step--),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              flex: 2,
              child: GxButton(
                // v106: Earn Hourly uses the gold accent.
                label: widget.isEditingSkills
                    ? 'Save & Return'
                    : isLast
                        ? (_savedSkillIds.isNotEmpty
                            ? 'Save skills'
                            : 'Submit for review')
                        : 'Continue',
                icon: (isLast || widget.isEditingSkills)
                    ? Icons.check_rounded
                    : Icons.arrow_forward_rounded,
                gradient: const [GixbeeTheme.accentGold, Color(0xFFB45309)],
                accent: GixbeeTheme.accentGold,
                height: 52,
                loading: _isSubmitting,
                onTap: enabled ? () => _advanceOrSubmit(isLast) : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Shared bits ────────────────────────────────────────────────────────
  Widget _label(ColorScheme cs, String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 8),
      child: Text(text,
          style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
              color: cs.onSurfaceVariant)),
    );
  }

  Widget _skeleton() {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: const [
        Center(child: GxSkeleton(width: 104, height: 104, radius: 52)),
        SizedBox(height: 24),
        GxSkeleton(width: 120, height: 14, radius: 7),
        SizedBox(height: 10),
        GxSkeleton(width: double.infinity, height: 96, radius: 14),
        SizedBox(height: 20),
        GxSkeleton(width: double.infinity, height: 64, radius: 16),
        SizedBox(height: 12),
        GxSkeleton(width: double.infinity, height: 64, radius: 16),
      ],
    );
  }
}
