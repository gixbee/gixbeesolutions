import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/hiring_repository.dart';
import '../../services/hiring_offer_refresh.dart';
import '../../shared/media/profile_photo.dart' show resolveProfileImageUrl;
import '../../shared/models/job_post.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_skeleton.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'application_actions.dart';
import 'application_date_filter.dart';
import 'application_invitations.dart';
import 'hiring_progress_screen.dart';
import 'job_module_header.dart';
import 'job_requirements.dart' show PublishedJobInfo;
import 'matched_job_actions.dart' show MatchedJobInfo;

class ApplicationTrackerScreen extends ConsumerStatefulWidget {
  const ApplicationTrackerScreen({
    super.key,
    this.focusApplicationId,
    this.showInvitations = false,
    this.focusInvitationJobId,
    this.onGoToProfiles,
    this.now = DateTime.now,
  });

  final String? focusApplicationId;
  final bool showInvitations;
  final String? focusInvitationJobId;
  final VoidCallback? onGoToProfiles;
  final DateTime Function() now;

  @override
  ConsumerState<ApplicationTrackerScreen> createState() =>
      _ApplicationTrackerScreenState();
}

// Match the server's calendar-month retention, including short final months.
// Tab boundaries and picker dates, in contrast, use the device's local day.
DateTime _expiresAt(DateTime submitted) {
  final utc = submitted.toUtc();
  final target = DateTime.utc(utc.year, utc.month + 3);
  return DateTime.utc(
    target.year,
    target.month,
    min(utc.day, DateUtils.getDaysInMonth(target.year, target.month)),
    utc.hour,
    utc.minute,
    utc.second,
    utc.millisecond,
    utc.microsecond,
  );
}

enum _Tab {
  all('All'),
  recent('Recent'),
  old('Old');

  const _Tab(this.label);
  final String label;
}

class _ApplicationTrackerScreenState
    extends ConsumerState<ApplicationTrackerScreen>
    with WidgetsBindingObserver {
  List<JobApplication> _applications = [];
  Timer? _refreshTimer;
  int _generation = 0;
  bool _loading = true;
  bool _failed = false;
  _Tab _tab = _Tab.all;
  ApplicationDateFilter _filter = const ApplicationDateFilter();
  final _cardTime = DateFormat('MMM d, h:mm a');
  late bool _invitationsOpen = widget.showInvitations;
  late String? _invitationJobId = widget.focusInvitationJobId;
  late String? _focusApplicationId = widget.focusApplicationId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fetchApplications();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _updateDates();
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    if (_invitationsOpen) ref.invalidate(pendingJobInvitationsProvider);
    await _fetchApplications();
  }

  void _toggleInvitations() {
    setState(() {
      _invitationsOpen = !_invitationsOpen;
      _invitationJobId = null;
    });
  }

  void _onApplied() {
    setState(() {
      _invitationsOpen = false;
      _focusApplicationId = null;
      _tab = _Tab.all;
      _filter = const ApplicationDateFilter();
    });
  }

  Future<void> _fetchApplications() async {
    final generation = ++_generation;
    try {
      final applications =
          await ref.read(hiringRepositoryProvider).getMyApplications();
      if (!mounted || generation != _generation) return;
      _applications = applications.where((a) => a.createdAt != null).toList()
        ..sort((a, b) => b.createdAt!.compareTo(a.createdAt!));
      // An older invitation notification can point to an already submitted job.
      if (_invitationJobId != null) {
        for (final app in _applications) {
          if (app.jobPost.requestId == null &&
              app.jobPost.id == _invitationJobId) {
            _focusApplicationId = app.id;
            _invitationJobId = null;
            _invitationsOpen = false;
            break;
          }
        }
      }
      _loading = _failed = false;
      _updateDates();
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  // Show the committed result while the full Applications list refreshes.
  void _confirmShare(JobApplication app, Map<String, dynamic> result) {
    if (!mounted) return;
    final index = _applications.indexOf(app);
    if (index < 0) return;
    final updated = app.confirmContactShare(result);
    if (updated != null) setState(() => _applications[index] = updated);
  }

  // Reclassify at midnight and remove expired cards even when this tab stays open.
  void _updateDates() {
    _refreshTimer?.cancel();
    final now = widget.now().toLocal();
    var next = DateTime(now.year, now.month, now.day + 1);
    setState(() {
      _applications.removeWhere((app) {
        final expiry = _expiresAt(app.createdAt!);
        if (!expiry.isAfter(now)) return true;
        if (expiry.isBefore(next)) next = expiry;
        return false;
      });
    });
    _refreshTimer = Timer(next.difference(now), _updateDates);
  }

  Future<void> _openApplication(JobApplication app) async {
    if (app.jobPost.requestId != null) {
      await showHiringApplicationDetails(context, app.id);
      if (mounted) await _fetchApplications();
      return;
    }
    final withdraw = await _companyDetails(context, app);
    if (!mounted || withdraw != true) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Withdraw application?'),
        content: Text(
            'You will no longer be considered for ${app.jobPost.position}. '
            'This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Withdraw',
                style: TextStyle(color: GixbeeTheme.brandRed)),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await ref.read(hiringRepositoryProvider).withdrawApplication(app.id);
      if (!mounted) return;
      showGxSnack(context, 'Application withdrawn', type: GxSnackType.success);
      await _fetchApplications();
    } catch (_) {
      if (mounted) {
        showGxSnack(context, 'Could not withdraw application',
            type: GxSnackType.error);
      }
    }
  }

  Future<void> _chooseFilter(DateTime today) async {
    final selection = await _filter.choose(context, today);
    if (!mounted || selection == null) return;
    setState(() {
      _filter = selection;
      final range = selection.range(today);
      // Don't leave a past-only range on Recent or Today on Old.
      if (range != null &&
          ((_tab == _Tab.recent && range.end.isBefore(today)) ||
              (_tab == _Tab.old && !range.start.isBefore(today)))) {
        _tab = _Tab.all;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(hiringOfferRefreshProvider, (_, hint) {
      if (hint != null) unawaited(_fetchApplications());
    });
    final today = DateUtils.dateOnly(widget.now().toLocal());
    final range = _filter.range(today);
    final visible = <JobApplication>[];
    var recent = 0;
    var old = 0;
    for (final app in _applications) {
      final day = DateUtils.dateOnly(app.createdAt!.toLocal());
      if (day.isAfter(range?.end ?? today) ||
          (range != null && day.isBefore(range.start))) {
        continue;
      }
      final isOld = day.isBefore(today);
      if (isOld) {
        old++;
      } else {
        recent++;
      }
      if (_tab == _Tab.all || (_tab == _Tab.old) == isOld) visible.add(app);
    }

    // Put a deep-linked card in the first lazily built slot, even when it
    // would be pages down. Keep the underlying history and counts unchanged.
    final focus = _focusApplicationId;
    if (focus != null && _tab == _Tab.all && !_filter.isActive) {
      final index = visible.indexWhere((app) => app.id == focus);
      if (index > 0) visible.insert(0, visible.removeAt(index));
    }

    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: RefreshIndicator(
            color: context.gxSuccessInk,
            onRefresh: _refresh,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                    child: JobModuleHeader(
                  title: 'Applications',
                  subtitle: 'Your job applications',
                  onBell: _toggleInvitations,
                )),
                if (_invitationsOpen && !_loading)
                  ApplicationInvitations(
                    applications: _applications,
                    focusJobId: _invitationJobId,
                    onClose: _toggleInvitations,
                    onApplied: _onApplied,
                    onGoToProfiles: widget.onGoToProfiles,
                  ),
                SliverToBoxAdapter(child: _header(today, recent, old)),
                if (_failed || visible.isEmpty)
                  SliverToBoxAdapter(child: _placeholder())
                else
                  SliverList.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final app = visible[index];
                      return _ApplicationCard(
                        key: ValueKey(app.id),
                        application: app,
                        highlighted: app.id == focus,
                        cardTime: _cardTime,
                        onShared: (result) => _confirmShare(app, result),
                        showDetails: () => _openApplication(app),
                        onRefresh: _fetchApplications,
                      );
                    },
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 20)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(DateTime today, int recent, int old) {
    final colors = context.gx;
    return Column(children: [
      if (!_loading &&
          !_failed &&
          _focusApplicationId != null &&
          !_applications.any((app) => app.id == _focusApplicationId))
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          child: Text('This application is no longer available.'),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Column(children: [
          Material(
            color: colors.card,
            shape: StadiumBorder(side: BorderSide(color: colors.border)),
            clipBehavior: Clip.antiAlias,
            child: Row(children: [
              _tabButton(_Tab.all, recent + old),
              _tabButton(_Tab.recent, recent),
              _tabButton(_Tab.old, old),
            ]),
          ),
          const SizedBox(height: 10),
          Material(
            color: colors.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: colors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              minLeadingWidth: 0,
              horizontalTitleGap: 10,
              leading: Icon(Icons.calendar_month_outlined, color: colors.ink),
              title: Text('Filter by Date',
                  style: TextStyle(
                    color: colors.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  )),
              subtitle: _filter.isActive
                  ? Text(_filter.label,
                      style: TextStyle(color: context.gxSuccessInk))
                  : null,
              trailing: Icon(Icons.chevron_right_rounded, color: colors.ink),
              onTap: () => _chooseFilter(today),
            ),
          ),
        ]),
      ),
    ]);
  }

  Widget _tabButton(_Tab tab, int count) {
    final selected = tab == _tab;
    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        child: Ink(
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            color: selected ? GixbeeTheme.greenAction : Colors.transparent,
          ),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => setState(() => _tab = tab),
            child: Container(
              constraints: const BoxConstraints(minHeight: 46),
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 8),
              alignment: Alignment.center,
              child: Text(
                '${tab.label} ($count)',
                key: ValueKey('${tab.label}-count'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: selected ? Colors.white : context.gx.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _placeholder() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: GxSkeleton(width: double.infinity, height: 160),
      );
    }
    final empty = switch (_tab) {
      _Tab.all => 'No applications yet',
      _Tab.recent => 'No applications today',
      _Tab.old => 'No older applications',
    };
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(children: [
        Icon(Icons.assignment_outlined, color: context.gxSuccessInk, size: 42),
        const SizedBox(height: 8),
        Text(
          _failed
              ? 'Could not load applications'
              : _filter.isActive
                  ? 'No applications match these dates'
                  : empty,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.gx.ink, fontWeight: FontWeight.w700),
        ),
        if (_failed)
          TextButton(onPressed: _fetchApplications, child: const Text('Retry')),
      ]),
    );
  }
}

String _value(String? text, String fallback) =>
    text == null || text.trim().isEmpty ? fallback : text.trim();

extension on JobPost {
  String get companyLocation =>
      _value(businessLocation, _value(location, 'Location unavailable'));
}

class _ApplicationCard extends StatelessWidget {
  const _ApplicationCard({
    super.key,
    required this.application,
    required this.cardTime,
    required this.onShared,
    required this.showDetails,
    required this.highlighted,
    required this.onRefresh,
  });

  final JobApplication application;
  final DateFormat cardTime;
  final ValueChanged<Map<String, dynamic>> onShared;
  final VoidCallback showDetails;
  final bool highlighted;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final job = application.jobPost;
    final status = application.candidateStatus;
    final colors = context.gx;
    final pay = job.publishedPay;
    final location = job.location.trim().isNotEmpty
        ? job.location
        : job.publishedWorkModes.contains('REMOTE')
            ? 'Remote'
            : 'Location unavailable';
    final (icon, ink, surface) = switch (status) {
      CandidateApplicationStatus.underReview => (
          Icons.schedule_rounded,
          context.gxWarningInk,
          context.gxIsLight ? const Color(0xFFFFF1C8) : const Color(0xFF492F17),
        ),
      CandidateApplicationStatus.shortlisted => (
          Icons.check_circle_outline_rounded,
          context.gxSuccessInk,
          context.gxSuccessSurface,
        ),
      CandidateApplicationStatus.rejected => (
          Icons.close_rounded,
          Theme.of(context).colorScheme.error,
          context.gxIsLight ? const Color(0xFFFFE9E8) : const Color(0xFF482327),
        ),
    };

    return Material(
      key: highlighted ? ValueKey('application-${application.id}') : null,
      color: highlighted ? context.gxSuccessSurface : colors.card,
      shape: highlighted
          ? RoundedRectangleBorder(
              side: BorderSide(color: context.gxSuccessInk),
              borderRadius: BorderRadius.circular(16),
            )
          : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          selected: highlighted,
          hint:
              job.requestId == null ? 'Company Details' : 'Application details',
          child: InkWell(
            onTap: showDetails,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Text(job.position,
                          style: TextStyle(
                            fontSize: 18,
                            height: 1.2,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.3,
                            color: colors.ink,
                          )),
                      DecoratedBox(
                        decoration: BoxDecoration(
                            color: surface,
                            borderRadius: BorderRadius.circular(24)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(icon, color: ink, size: 17),
                            const SizedBox(width: 4),
                            Flexible(
                                child: Text(status.label,
                                    style: TextStyle(
                                      color: ink,
                                      fontSize: 13,
                                      height: 1.2,
                                      fontWeight: FontWeight.w700,
                                    ))),
                          ]),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  _DetailLine(Icons.business_outlined, job.company),
                  _DetailLine(Icons.payments_outlined,
                      pay.isEmpty ? 'Pay not specified' : pay),
                  _DetailLine(Icons.location_on_outlined, location),
                  _DetailLine(Icons.calendar_today_outlined,
                      cardTime.format(application.createdAt!.toLocal())),
                  if (status != CandidateApplicationStatus.underReview)
                    _DecisionNotice(
                      shortlisted:
                          status == CandidateApplicationStatus.shortlisted,
                      ink: ink,
                      surface: surface,
                    ),
                ],
              ),
            ),
          ),
        ),
        if (application.contactSharedAt case final sharedAt?)
          _ContactSharedBanner(cardTime.format(sharedAt.toLocal())),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
          child: ApplicationActions(
              application: application,
              onShared: onShared,
              promptForContact: highlighted,
              onRefresh: onRefresh),
        ),
        Divider(indent: 18, endIndent: 18, height: 1, color: colors.border),
      ]),
    );
  }
}

class _ContactSharedBanner extends StatelessWidget {
  const _ContactSharedBanner(this.time);
  final String time;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    final surface =
        context.gxIsLight ? const Color(0xFFDEFADE) : context.gxSuccessSurface;
    final divider = Container(
      margin: const EdgeInsets.symmetric(horizontal: 8),
      height: 21,
      width: 1,
      color: green.withValues(alpha: .25),
    );
    final label = Text('Contact Number Shared',
        style: TextStyle(
            color: green,
            fontWeight: FontWeight.w800,
            fontSize: 13,
            height: 1.25));
    final timestamp = Text(time,
        style: TextStyle(
            color: context.gx.ink, fontSize: 12, fontWeight: FontWeight.w500));

    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.fromLTRB(18, 8, 18, 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: green.withValues(alpha: .12)),
        ),
        child: Row(children: [
          Stack(children: [
            Icon(Icons.call_outlined, size: 24, color: green),
            Positioned(
                right: 0,
                top: 0,
                child: ColoredBox(
                    color: surface,
                    child: Icon(Icons.check_circle_rounded,
                        size: 12, color: green))),
          ]),
          divider,
          Expanded(child: LayoutBuilder(builder: (context, constraints) {
            if (constraints.maxWidth <
                MediaQuery.textScalerOf(context).scale(260)) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [label, const SizedBox(height: 2), timestamp],
              );
            }
            return Row(children: [
              Expanded(flex: 3, child: label),
              divider,
              Flexible(flex: 2, child: timestamp),
            ]);
          })),
        ]),
      ),
    );
  }
}

class _DecisionNotice extends StatelessWidget {
  const _DecisionNotice({
    required this.shortlisted,
    required this.ink,
    required this.surface,
  });
  final bool shortlisted;
  final Color ink;
  final Color surface;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: surface, borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(
            shortlisted
                ? Icons.check_circle_outline_rounded
                : Icons.highlight_off_rounded,
            color: ink,
            size: 24),
        const SizedBox(width: 10),
        Expanded(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                shortlisted
                    ? 'You have been shortlisted!'
                    : 'Your application was not selected for this job.',
                style: TextStyle(
                    fontWeight: FontWeight.w800, color: context.gx.ink)),
            const SizedBox(height: 2),
            Text(
                shortlisted
                    ? 'The employer may contact you about the next steps.'
                    : 'Keep exploring other opportunities on Gixbee.',
                style: TextStyle(color: context.gx.ink, height: 1.3)),
          ],
        )),
      ]),
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine(this.icon, this.value);
  final IconData icon;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(children: [
        Icon(icon, size: 17, color: context.gxMutedInk),
        const SizedBox(width: 10),
        Expanded(
            child: Text(value,
                style: TextStyle(
                    color: context.gx.ink, fontSize: 14, height: 1.3))),
      ]),
    );
  }
}

Future<bool?> _companyDetails(BuildContext context, JobApplication app) {
  final job = app.jobPost;
  final logo = resolveProfileImageUrl(job.businessLogoUrl);
  final placeholder =
      Icon(Icons.apartment_rounded, color: context.gxSuccessInk, size: 38);
  return showGxSheet<bool>(
    context,
    title: 'Company Details',
    child: SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox.square(
                  dimension: 56,
                  child: logo == null
                      ? placeholder
                      : Image.network(
                          logo,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => placeholder,
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(job.company,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: context.gx.ink,
                        fontSize: 18,
                      ))),
            ]),
            const SizedBox(height: 10),
            _DetailLine(Icons.category_outlined,
                _value(job.businessCategory, 'Category unavailable')),
            _DetailLine(Icons.location_on_outlined, job.companyLocation),
            const Divider(height: 28),
            Text(
                _value(job.businessDescription,
                    'No company description available.'),
                style: TextStyle(color: context.gx.ink, height: 1.45)),
            const Divider(height: 28),
            Text('Application for ${job.position}',
                style: TextStyle(
                    color: context.gx.ink, fontWeight: FontWeight.bold)),
            Text(app.candidateStatus.label),
            if (app.status == ApplicationStatus.applied ||
                app.status == ApplicationStatus.interview ||
                app.status == ApplicationStatus.selected)
              TextButton.icon(
                icon: const Icon(Icons.undo_rounded),
                onPressed: () => Navigator.pop(context, true),
                label: const Text('Withdraw application'),
              ),
          ],
        ),
      ),
    ),
  );
}
