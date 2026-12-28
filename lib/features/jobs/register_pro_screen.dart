import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/auth_repository.dart';
import '../../repositories/talent_repository.dart';
import '../../repositories/worker_repository.dart';
import '../../services/journey_tracker.dart';
import '../../shared/media/profile_photo.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../auth/login_screen.dart';
import '../home/home_location_picker_screen.dart';
import '../worker/go_live_screen.dart';
import '../worker/go_live_services.dart';
import '../worker/worker_instant_eligibility.dart';
import 'pro_job_steps.dart';
import 'pro_registration_ui.dart';
import 'pro_skill_provider.dart';
import 'pro_skill_taxonomy.dart';
import 'pro_verification.dart';

enum _Page {
  landing(0, 'Earn Hourly'),
  profile(1, 'Your Profile'),
  picker(2, 'Select Job'),
  editor(2, 'Set Skills & Rate'),
  jobs(3, 'Jobs & Rates'),
  verify(4, 'Verification'),
  review(0, 'Application Status'),
  live(0, 'Go Live');

  const _Page(this.step, this.title);
  final int step;
  final String title;
}

class RegisterProScreen extends ConsumerStatefulWidget {
  const RegisterProScreen(
      {super.key, this.editJobs = false, this.resubmitJobId});
  final bool editJobs;
  final String? resubmitJobId;

  @override
  ConsumerState<RegisterProScreen> createState() => _RegisterProScreenState();
}

class _RegisterProScreenState extends ConsumerState<RegisterProScreen>
    with WidgetsBindingObserver {
  final _name = TextEditingController();
  final _bio = TextEditingController();
  final _jobs = <ProJob>[];
  final _savedJobs = <ProJob>[];
  Record? _savedProfile;
  bool _rateUpdated = false;
  final _identities = <String, ProDocument>{};
  _Page _page = _Page.landing;
  bool _loading = true;
  bool _busy = false;
  bool _started = false;
  bool _showErrors = false;
  bool _submitted = false;
  bool _aadhaarVerified = false;
  bool _aadhaar = true;
  String _status = '';
  String _location = '';
  String? _error, _photo, _alternative, _reason;
  String? _revision;
  List<GoLiveService> _reviewJobs = const [];
  bool get _singleJob => widget.resubmitJobId != null;
  ProTrade? _choice;
  ProJob? _draft;
  String? get _method => _aadhaar ? 'AADHAAR' : _alternative;
  Record get _profileValues => (
        _name.text.trim(),
        _location,
        _bio.text.trim(),
        _photo,
        _method,
        _identities[_method]?.id,
      );
  // A price update is already saved. Keep Continue for any other drafts.
  bool get _canFinishEdit =>
      _rateUpdated &&
      _savedProfile == _profileValues &&
      listEquals(_jobs, _savedJobs);
  bool get _validIdentity =>
      (_aadhaar && _aadhaarVerified) || _identities.containsKey(_method);
  bool get _validProfile =>
      _name.text.trim().isNotEmpty &&
      _name.text.trim().runes.length <= 100 &&
      _location.isNotEmpty &&
      _location.runes.length <= 500 &&
      _bio.text.trim().runes.length <= 250;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _track('registration_viewed');
    _load(edit: widget.editJobs);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _page == _Page.review &&
        !_loading &&
        !_busy) {
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  void _track(String event, {String? selection, bool failed = false}) {
    ref
        .read(journeyTrackerProvider)
        .track('earn_hourly', event, selection: selection, failed: failed);
  }

  void _changed() {
    if (!_started) {
      _started = true;
      _track('details_started');
    }
    if (_showErrors) setState(() {});
  }

  void _message(String text) =>
      showGxSnack(context, text, type: GxSnackType.error);

  Future<void> _load({bool edit = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data =
          await ref.read(talentRepositoryProvider).getProRegistration();
      if (!mounted) return;
      _status = data['professionalStatus'] as String? ?? 'NOT_STARTED';
      _submitted = data['submitted'] == true;
      _revision = data['revision'] as String?;
      _reason = data['rejectionReason'] as String?;
      final saved =
          (data['professionalSkills'] as List? ?? []).whereType<Map>().toList();
      _reviewJobs = GoLiveService.fromDashboard({'serviceJobs': saved});
      if (_singleJob) {
        final target =
            saved.where((job) => job['id'] == widget.resubmitJobId).firstOrNull;
        if (target == null ||
            target['status'] != 'DOCUMENTS_REQUIRED' ||
            _revision == null) {
          _error = 'This request has changed. Go back and refresh your jobs.';
          return;
        }
        _jobs.clear();
        await _restoreJobs([target]);
        if (!mounted) return;
        _draft = _jobs.single;
        _page = _Page.editor;
        return;
      }
      // A pending shell created by the worker dashboard is not an application.
      if (!edit && _status == 'VERIFIED') {
        _name.text = (data['fullName'] as String? ?? '').trim();
        _photo = data['photoUrl'] as String?;
        ref.invalidate(goLiveDashboardProvider);
        ref.invalidate(workerShellDashboardProvider);
        _page = _Page.live;
      } else if (!edit &&
          (_submitted ||
              _status == 'REJECTED' ||
              (_status == 'PENDING' && saved.isNotEmpty))) {
        _page = _Page.review;
      } else {
        final user = ref.read(currentUserProvider).value;
        _name.text = (data['fullName'] as String? ?? user?.name ?? '').trim();
        _location = (data['location'] as String? ??
                ref.read(selectedLocationProvider)?.address ??
                '')
            .trim();
        _bio.text = (data['bio'] as String? ?? '').trim();
        _photo =
            firstNonEmptyPhoto([data['photoUrl'] as String?, user?.avatar]);
        _aadhaarVerified = data['aadhaarVerified'] == true;
        final type = data['identityType'] as String?;
        _alternative = alternativeProIds.containsKey(type) ? type : null;
        _aadhaar = _alternative == null;
        _identities.clear();
        final id = data['identityDocumentId'] as String?;
        if (type != null && id != null) {
          _identities[type] = ProDocument(id: id, name: 'Saved ID proof');
        }
        _jobs.clear();
        if (saved.isNotEmpty) {
          await _restoreJobs(saved);
          if (!mounted) return;
        }
        _savedJobs
          ..clear()
          ..addAll(_jobs);
        _savedProfile = _profileValues;
        _rateUpdated = false;
        _page = edit
            ? _jobs.isNotEmpty &&
                    (_validProfile ||
                        _jobs.any((job) => job.approvedId != null))
                ? _Page.jobs
                : _Page.profile
            : _Page.landing;
      }
    } catch (e) {
      if (!mounted) return;
      _track('registration_viewed', failed: true);
      _error = apiErrorMessage(e,
          fallback: 'Could not load your professional profile. Please retry.');
      _retryEdit = edit;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _retryEdit = false;

  Future<void> _restoreJobs(List<Map> saved) async {
    final trades = await ref.refresh(proTradesProvider.future);
    if (!mounted) return;
    final active = {for (final trade in trades) trade.name: trade};
    final restored = await Future.wait(saved.map((entry) async {
      final name = entry['name'] as String;
      final trade = active[name];
      final options = trade == null
          ? <ProSkill>[]
          : await ref.refresh(subSkillsProvider(name).future);
      final data = restoreProSkills(entry, options);
      final ids = (entry['documentIds'] as List? ?? []).whereType<String>();
      final rate = num.tryParse('${entry['hourlyRate']}') ?? 0;
      return (
        bio: data.bio,
        job: ProJob(
          trade: trade ?? ProTrade(name, Icons.warning_amber_rounded),
          approvedId:
              entry['status'] == 'APPROVED' ? entry['id'] as String? : null,
          hourlyRate: rate.toInt(),
          skills: data.skills,
          general: trade != null &&
              options.isEmpty &&
              (entry['subSkillIds'] as List? ?? []).isEmpty,
          documents: [
            for (final (i, id) in ids.indexed)
              ProDocument(id: id, name: 'Saved document ${i + 1}'),
          ],
        )
      );
    }));
    if (!mounted) return;
    for (final item in restored) {
      // Only legacy jobs supply a fallback. A submitted bio may be intentionally blank.
      if (!_submitted && _bio.text.isEmpty) _bio.text = item.bio;
      _jobs.add(item.job);
    }
  }

  void _go(_Page next) {
    FocusScope.of(context).unfocus();
    setState(() => _page = next);
  }

  _Page? get _previous => switch (_page) {
        _Page.profile => _submitted || widget.editJobs ? null : _Page.landing,
        _Page.picker => _jobs.isEmpty ? _Page.profile : _Page.jobs,
        _Page.editor when _singleJob => null,
        _Page.editor => _jobs.any((j) => j.trade.name == _draft!.trade.name)
            ? _Page.jobs
            : _Page.picker,
        _Page.jobs => _Page.profile,
        _Page.verify => _Page.jobs,
        _ => null,
      };

  void _back() {
    final previous = _previous;
    if (previous != null) {
      _go(previous);
    } else {
      Navigator.maybePop(context);
    }
  }

  Future<void> _selectLocation() async {
    final picked = await Navigator.push<HomePickedLocation>(context,
        MaterialPageRoute(builder: (_) => const HomeLocationPickerScreen()));
    if (!mounted || picked == null) return;
    _changed();
    setState(() => _location = picked.address.trim());
  }

  Future<void> _photoPicker() async {
    try {
      final bytes = await pickWhatsAppProfilePhoto(context);
      if (bytes == null || !mounted) return;
      setState(() => _busy = true);
      final url = await ref
          .read(talentRepositoryProvider)
          .uploadImage(bytes, 'profile.jpg');
      if (mounted) {
        _changed();
        setState(() => _photo = url);
      }
    } catch (e) {
      if (mounted) {
        _message(
            apiErrorMessage(e, fallback: 'Photo upload failed. Please retry.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<ProDocument?> _upload() async {
    if (_busy) return null;
    setState(() => _busy = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'pdf'],
        withData: true,
      );
      if (result == null || !mounted) return null;
      final file = result.files.single;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
        _message('Choose a readable document up to 5 MB.');
        return null;
      }
      final id = await ref
          .read(talentRepositoryProvider)
          .uploadProDocument(bytes, file.name);
      return ProDocument(id: id, name: file.name);
    } catch (e) {
      if (mounted) {
        _message(apiErrorMessage(e,
            fallback: 'Could not upload the document. Try again.'));
      }
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _uploadId() async {
    final type = _method;
    if (type == null) return;
    final document = await _upload();
    if (mounted && document != null) {
      setState(() => _identities[type] = document);
    }
  }

  void _updateDraft(ProJob job) {
    final before = _draft!;
    for (final skill in job.skills) {
      if (!before.skills.any((s) => s.id == skill.id)) {
        _track('skill_added', selection: skill.id);
      }
    }
    if (job.general && !before.general) {
      _track('skill_added', selection: job.trade.name);
    }
    _changed();
    setState(() => _draft = job);
  }

  void _saveJob() {
    if (_busy) return;
    final job = _draft!;
    // Compare to the server snapshot. Reopening a staged skills or document
    // change must not turn it into a rate-only edit.
    if (!_singleJob && job.approvedId != null && job.rateValid) {
      final saved =
          _savedJobs.indexWhere((j) => j.approvedId == job.approvedId);
      if (saved >= 0 && job.sameRequirements(_savedJobs[saved])) {
        _updateRate(job, saved);
        return;
      }
    }
    final options = ref.read(subSkillsProvider(job.trade.name)).asData?.value;
    if (options == null || !job.valid || !job.matches(options)) {
      _message(!job.rateValid
          ? 'Choose a rate from ₹100 to ₹500.'
          : 'Select a current service skill or accept general requests for this job.');
      return;
    }
    if (_singleJob) {
      _resubmit(job);
      return;
    }
    final index = _jobs.indexWhere((j) => j.trade.name == job.trade.name);
    if (index < 0) {
      _jobs.add(job);
    } else {
      _jobs[index] = job;
    }
    _go(_Page.jobs);
  }

  Future<void> _updateRate(ProJob job, int saved) async {
    final index = _jobs.indexWhere((j) => j.approvedId == job.approvedId);
    if (_savedJobs[saved].hourlyRate != job.hourlyRate) {
      setState(() => _busy = true);
      try {
        final revision = await ref
            .read(talentRepositoryProvider)
            .updateProJobRate(job.approvedId!, _revision, job.hourlyRate);
        if (!mounted) return;
        _revision = revision;
        _savedJobs[saved] = job;
        ref.invalidate(talentProfileProvider);
        ref.invalidate(goLiveDashboardProvider);
        ref.invalidate(workerShellDashboardProvider);
        ref.invalidate(workersProvider);
        ref.invalidate(nearbyWorkersProvider);
        showGxSnack(context, 'Job details updated successfully.',
            type: GxSnackType.success);
      } catch (e) {
        if (mounted) {
          _message(apiErrorMessage(e,
              fallback: 'Could not update the hourly charge. Please retry.'));
        }
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    _jobs[index] = _savedJobs[saved];
    _rateUpdated = true;
    _go(_Page.jobs);
  }

  Future<void> _resubmit(ProJob job) async {
    if (_busy) return;
    final original = _jobs.single.documents.map((d) => d.id).toSet();
    if (!job.documents.any((d) => !original.contains(d.id))) {
      _message('Upload a new supporting document for this job.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(talentRepositoryProvider)
          .resubmitProJob(widget.resubmitJobId!, _revision!, job.toJson());
      if (!mounted) return;
      ref.invalidate(talentProfileProvider);
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        _message(apiErrorMessage(e,
            fallback: 'Could not resubmit this job. Please retry.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editDocuments(String id) async {
    await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) => RegisterProScreen(resubmitJobId: id)));
    if (mounted) await _load();
  }

  // Catalogue labels can change while an application is open. Never replace
  // a selected master ID with a similarly named task or a general request.
  Future<bool> _checkMappings() async {
    final trades = await ref.refresh(proTradesProvider.future);
    if (!mounted) return false;
    final active = trades.map((trade) => trade.name).toSet();
    for (final job in _jobs) {
      if (!active.contains(job.trade.name)) {
        _go(_Page.jobs);
        _message(
            '${job.trade.displayName} is no longer available. Remove it before submitting.');
        return false;
      }
    }
    final results = await Future.wait(_jobs
        .map((job) => ref.refresh(subSkillsProvider(job.trade.name).future)));
    if (!mounted) return false;
    for (final (i, job) in _jobs.indexed) {
      final options = results[i];
      if (job.valid && job.matches(options)) continue;
      final ids = job.skills.map((s) => s.id).toSet();
      _draft = job.copyWith(
        skills: options.where((s) => ids.contains(s.id)).toList(),
        general: job.general && options.isEmpty,
      );
      _go(_Page.editor);
      _message('Review the skills and rate for ${job.trade.displayName}.');
      return false;
    }
    return true;
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!_validProfile) {
      _showErrors = true;
      _go(_Page.profile);
      return;
    }
    if (_jobs.isEmpty) {
      _go(_Page.picker);
      return;
    }
    if (!_validIdentity) {
      _message('Choose your ID and upload a document for review.');
      return;
    }
    setState(() => _busy = true);
    try {
      if (!await _checkMappings() || !mounted) return;
      final status =
          await ref.read(talentRepositoryProvider).submitProRegistration({
        if (_revision != null) 'revision': _revision,
        'fullName': _name.text.trim(),
        'location': _location,
        'bio': _bio.text.trim(),
        'photoUrl': _photo,
        'identityType': _method,
        'identityDocumentId': _identities[_method]?.id,
        'professionalSkills': _jobs.map((job) => job.toJson()).toList(),
      });
      if (!mounted) return;
      _track('registration_submitted');
      ref.invalidate(talentProfileProvider);
      if (status == 'VERIFIED') {
        if (widget.editJobs) {
          Navigator.pop(context, true);
        } else {
          await _load();
        }
        return;
      }
      _status = status;
      _submitted = true;
      _reason = null;
      _reviewJobs = const [];
      clearWorkerAvailabilitySessionStateWidget(ref);
      ref.invalidate(currentUserProvider);
      _go(_Page.review);
      if (_revision != null) await _load();
    } catch (e) {
      if (!mounted) return;
      _track('registration_submitted', failed: true);
      _message(apiErrorMessage(e,
          fallback:
              'Could not submit your profile. Your changes are still here. Please retry.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _advance() {
    switch (_page) {
      case _Page.landing:
        _go(_Page.profile);
      case _Page.profile:
        if (!_validProfile) {
          setState(() => _showErrors = true);
          return;
        }
        _changed();
        _choice = null;
        _go(_jobs.isEmpty ? _Page.picker : _Page.jobs);
      case _Page.picker:
        if (_choice == null) {
          _message('Select a job to continue.');
          return;
        }
        _draft = ProJob(trade: _choice!);
        _go(_Page.editor);
      case _Page.editor:
        _saveJob();
      case _Page.jobs:
        if (_canFinishEdit) {
          if (widget.editJobs) {
            Navigator.pop(context, true);
          } else {
            _load();
          }
          return;
        }
        if (_jobs.isEmpty) {
          _choice = null;
          _go(_Page.picker);
          return;
        }
        for (final job in _jobs) {
          if (!job.valid) {
            _draft = job;
            _go(_Page.editor);
            _message(
                'Review the skills and hourly rate for ${job.trade.displayName}.');
            return;
          }
        }
        _go(_Page.verify);
      case _Page.verify:
        _submit();
      case _Page.review:
        _load(edit: _status == 'REJECTED');
      case _Page.live:
        return;
    }
  }

  Widget _content() => switch (_page) {
        _Page.landing => const ProLanding(),
        _Page.profile => ProProfileDetails(
            name: _name,
            bio: _bio,
            location: _location,
            photo: _photo,
            onPhoto: _photoPicker,
            onLocation: _selectLocation,
            onChanged: _changed,
            showErrors: _showErrors,
          ),
        _Page.picker => ProJobPicker(
            existing: _jobs.map((job) => job.trade.name).toSet(),
            selected: _choice,
            onSelect: (trade) {
              _track('add_skill_clicked', selection: trade.name);
              setState(() => _choice = trade);
            },
          ),
        _Page.editor =>
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_singleJob) ...[
              const Text('Additional documents required',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
              const SizedBox(height: 6),
              Text(_reviewJobs
                      .singleWhere((j) => j.id == widget.resubmitJobId)
                      .reviewNote ??
                  'Upload the requested document for this job.'),
              const SizedBox(height: 14),
            ],
            ProJobEditor(
              job: _draft!,
              onChanged: _updateDraft,
              onUpload: _upload,
              uploading: _busy,
            ),
          ]),
        _Page.jobs => ProJobsSummary(
            jobs: _jobs,
            onAdd: () {
              _choice = null;
              _go(_Page.picker);
            },
            onEdit: (job) {
              _draft = job;
              _go(_Page.editor);
            },
            onDelete: (job) => setState(() {
              _jobs.remove(job);
              _choice = null;
            }),
          ),
        _Page.verify => ProVerification(
            aadhaar: _aadhaar,
            aadhaarVerified: _aadhaarVerified,
            alternative: _alternative,
            document: _identities[_method],
            onMethod: (value) => setState(() => _aadhaar = value),
            onAlternative: (value) => setState(() => _alternative = value),
            onUpload: _uploadId,
            onRemove: () => setState(() => _identities.remove(_method)),
            resubmitting: _submitted || _status == 'VERIFIED',
          ),
        _Page.review => Column(children: [
            ProReviewStatus(status: _status, reason: _reason),
            const SizedBox(height: 16),
            for (final job in _reviewJobs)
              GoLiveServiceCard(
                job: job,
                onToggle: null,
                onResubmit:
                    job.needsDocuments ? () => _editDocuments(job.id!) : null,
              ),
          ]),
        _Page.live => const SizedBox.shrink(),
      };

  Widget _header() {
    final landing = _page == _Page.landing;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 16, 4),
      child: Row(children: [
        BackButton(onPressed: _busy ? () {} : _back),
        if (landing) ...[
          Text('G',
              style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: context.gxSuccessInk,
                  fontSize: 36,
                  height: 1)),
          const SizedBox(width: 5),
          const Expanded(
              child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text('Gixbee',
                      style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 27,
                          letterSpacing: -.8)))),
          const SizedBox(width: 8),
          DecoratedBox(
            decoration: BoxDecoration(
                color: context.gxSuccessSurface,
                borderRadius: BorderRadius.circular(20)),
            child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                child: Text('Earn Hourly',
                    style: TextStyle(
                        color: context.gxSuccessInk,
                        fontWeight: FontWeight.w800))),
          ),
        ] else
          Expanded(
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Register as Pro',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 21)),
              Text(
                  _page.step == 0
                      ? _page.title
                      : 'Step ${_page.step} of 4 – ${_page.title}',
                  style: TextStyle(color: context.gxMutedInk)),
            ],
          )),
      ]),
    );
  }

  Widget _footer() {
    final (label, icon) = switch (_page) {
      _Page.landing => ('Register as Pro', Icons.arrow_forward_rounded),
      _Page.editor when _singleJob => ('Resubmit Documents', Icons.upload_file),
      _Page.editor when _draft?.approvedId != null => (
          'Update Job',
          Icons.check_rounded
        ),
      _Page.editor => ('Save Job', Icons.check_rounded),
      _Page.jobs when _canFinishEdit => ('Done', Icons.check_rounded),
      _Page.verify => ('Verify & Continue', Icons.verified_user_outlined),
      _Page.review => _status == 'REJECTED'
          ? ('Update application', Icons.edit_outlined)
          : ('Refresh status', Icons.refresh),
      _ => ('Continue', Icons.arrow_forward_rounded),
    };
    final showBack =
        _page == _Page.verify || _page == _Page.editor || _page == _Page.jobs;
    final wide = MediaQuery.sizeOf(context).width >
        MediaQuery.textScalerOf(context).scale(360);
    final green = context.gxSuccessInk;
    final showLogin = _page == _Page.landing &&
        ref.watch(currentUserProvider).asData?.value == null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (_busy) const LinearProgressIndicator(),
        if (_page == _Page.review && _status != 'REJECTED')
          TextButton(
              onPressed: () => _load(edit: true),
              child: const Text('Edit application')),
        Row(children: [
          if (showBack && wide) ...[
            OutlinedButton.icon(
                onPressed: _busy ? null : _back,
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 50),
                    foregroundColor: context.gx.ink,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14))),
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
                label: const Text('Back')),
            const SizedBox(width: 10),
          ],
          Expanded(
              child: FilledButton(
            onPressed: _busy ? null : _advance,
            style: FilledButton.styleFrom(
              backgroundColor: green,
              foregroundColor: context.gx.card,
              minimumSize: const Size(0, 52),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Flexible(
                  child: Text(label,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 17))),
              const SizedBox(width: 8),
              Icon(icon, size: 22),
            ]),
          )),
        ]),
        if (showLogin)
          Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.center,
              children: [
                const Text('Already have an account?'),
                TextButton(
                    onPressed: () => Navigator.push(context,
                        MaterialPageRoute(builder: (_) => const LoginScreen())),
                    child: const Text('Login')),
              ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loading && _error == null && _page == _Page.live) {
      return GoLiveScreen(proName: _name.text, proPhoto: _photo);
    }
    final isRoot = _previous == null || _loading || _error != null;
    final compact = MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom <
        380;
    return PopScope(
      canPop: !_busy && isRoot,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_busy && !isRoot) _back();
      },
      child: Scaffold(
        backgroundColor: context.gx.card,
        body: SafeArea(
            child: Center(
                child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: Column(children: [
                            Text(_error!, textAlign: TextAlign.center),
                            FilledButton(
                                onPressed: () => _load(edit: _retryEdit),
                                child: const Text('Retry')),
                            TextButton(
                                onPressed: () => Navigator.maybePop(context),
                                child: const Text('Back')),
                          ])))
                  : Column(children: [
                      if (!compact) _header(),
                      Expanded(
                          child: AbsorbPointer(
                        absorbing: _busy,
                        child: SingleChildScrollView(
                          key: ValueKey(_page),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (compact) _header(),
                                if (_page.step > 0)
                                  ProProgress(step: _page.step),
                                Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        18, 10, 18, 22),
                                    child: _content()),
                                if (compact) _footer(),
                              ]),
                        ),
                      )),
                      if (!compact) _footer(),
                    ]),
        ))),
      ),
    );
  }
}
