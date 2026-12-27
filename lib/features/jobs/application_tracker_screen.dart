import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/hiring_repository.dart';
import '../../shared/media/profile_photo.dart' show resolveProfileImageUrl;
import '../../shared/models/job_post.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_skeleton.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'job_module_header.dart';
import 'matched_job_actions.dart' show MatchedJobInfo;

class ApplicationTrackerScreen extends ConsumerStatefulWidget {
  const ApplicationTrackerScreen({
    super.key,
    this.focusApplicationId,
    this.onGoToProfiles,
    this.now = DateTime.now,
  });

  final String? focusApplicationId;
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

String _dayLabel(DateTime day, DateTime today) {
  if (DateUtils.isSameDay(day, today)) return 'Today';
  if (DateUtils.isSameDay(day, DateUtils.addDaysToDate(today, -1))) {
    return 'Yesterday';
  }
  return DateFormat('d MMM yyyy').format(day);
}

class _ApplicationTrackerScreenState
    extends ConsumerState<ApplicationTrackerScreen>
    with WidgetsBindingObserver {
  List<JobApplication> _applications = [];
  Timer? _refreshTimer;
  int _generation = 0;
  bool _loading = true;
  bool _failed = false;
  bool _old = false;
  bool _showDates = false;
  bool _focused = false;
  DateTime? _from;
  DateTime? _to;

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
    if (state == AppLifecycleState.resumed) _updateDates();
  }

  Future<void> _fetchApplications() async {
    final generation = ++_generation;
    try {
      final applications =
          await ref.read(hiringRepositoryProvider).getMyApplications();
      if (!mounted || generation != _generation) return;
      _applications = applications.where((a) => a.createdAt != null).toList()
        ..sort((a, b) => b.createdAt!.compareTo(a.createdAt!));
      _loading = _failed = false;
      _updateDates();
      _openFocusedApplication();
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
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

  void _openFocusedApplication() {
    final id = widget.focusApplicationId;
    if (_focused || id == null) return;
    final app = _applications.where((a) => a.id == id).firstOrNull;
    if (app == null) return;
    _focused = true;
    _old =
        !DateUtils.isSameDay(app.createdAt!.toLocal(), widget.now().toLocal());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showCompany(app);
    });
  }

  Future<void> _showCompany(JobApplication app) async {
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

  Future<void> _chooseDate(bool from) async {
    final today = DateUtils.dateOnly(widget.now().toLocal());
    final start = DateTime(today.year, today.month - 3);
    final result = await showDatePicker(
      context: context,
      helpText: from ? 'From Date' : 'To Date',
      firstDate: from ? start : _from ?? start,
      lastDate: from ? _to ?? today : today,
      initialDate: from ? _from ?? _to ?? today : _to ?? today,
    );
    if (result == null || !mounted) return;
    setState(() {
      if (from) {
        _from = result;
      } else {
        _to = result;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(widget.now().toLocal());
    final visible = <JobApplication>[];
    final counts = <DateTime, int>{};
    var oldCount = 0;
    var recentCount = 0;
    for (final app in _applications) {
      final day = DateUtils.dateOnly(app.createdAt!.toLocal());
      if (day.isAfter(today) ||
          (_from != null && day.isBefore(_from!)) ||
          (_to != null && day.isAfter(_to!))) {
        continue;
      }
      final old = day.isBefore(today);
      if (old) {
        oldCount++;
      } else {
        recentCount++;
      }
      if (old == _old) {
        visible.add(app);
        counts[day] = (counts[day] ?? 0) + 1;
      }
    }

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: context.gxSuccessInk,
        onRefresh: _fetchApplications,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 20),
          itemCount: visible.isEmpty || _failed ? 2 : visible.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(children: [
                JobModuleHeader(
                  title: 'Applications',
                  subtitle: "Jobs you're interested in",
                  onBell: () async {
                    await openJobInvites(context,
                        onGoToProfiles: widget.onGoToProfiles);
                    if (mounted) await _fetchApplications();
                  },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(children: [
                    Row(children: [
                      _tab('Recent', recentCount, false),
                      const SizedBox(width: 10),
                      _tab('Old', oldCount, true),
                    ]),
                    const SizedBox(height: 12),
                    const _HowItWorks(),
                    const SizedBox(height: 10),
                    _dateFilter(),
                    const SizedBox(height: 8),
                    const _RetentionNotice(),
                    const SizedBox(height: 10),
                  ]),
                ),
              ]);
            }
            if (_failed || visible.isEmpty) return _placeholder();
            final app = visible[index - 1];
            final submitted = app.createdAt!.toLocal();
            final day = DateUtils.dateOnly(submitted);
            final first = index == 1 ||
                !DateUtils.isSameDay(
                  visible[index - 2].createdAt!.toLocal(),
                  day,
                );
            final label = _dayLabel(day, today);
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (first)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 5),
                        decoration: BoxDecoration(
                          color: context.gxSuccessSurface,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text('$label (${counts[day]})',
                            style: TextStyle(
                              color: context.gx.ink,
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            )),
                      ),
                    _ApplicationCard(
                      job: app.jobPost,
                      showDetails: () => _showCompany(app),
                      applied:
                          'Applied $label, ${DateFormat('h:mm a').format(submitted)}',
                    ),
                  ]),
            );
          },
        ),
      ),
    );
  }

  Widget _tab(String label, int count, bool old) {
    final selected = _old == old;
    return Expanded(
      child: Semantics(
        selected: selected,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor:
                selected ? GixbeeTheme.greenAction : context.gx.card,
            foregroundColor: selected ? Colors.white : context.gx.ink,
            shadowColor: Colors.black26,
            side: selected ? null : BorderSide(color: context.gx.border),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            shape: const StadiumBorder(),
          ),
          onPressed: () => setState(() => _old = old),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(label,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 16)),
              Container(
                decoration: BoxDecoration(
                  color: selected ? Colors.white : GixbeeTheme.brandRed,
                  borderRadius: BorderRadius.circular(16),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                child: Text('$count',
                    key: ValueKey('$label-count'),
                    style: TextStyle(
                      color: selected ? GixbeeTheme.brandRed : Colors.white,
                      fontWeight: FontWeight.w800,
                    )),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dateFilter() {
    final filtered = _from != null || _to != null;
    return _Panel(
      child: Column(children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          dense: true,
          leading:
              Icon(Icons.calendar_month_outlined, color: context.gxSuccessInk),
          minLeadingWidth: 0,
          horizontalTitleGap: 10,
          title: const Text('Filter by Date',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          subtitle: !filtered || _showDates
              ? null
              : Text([
                  if (_from != null)
                    'From ${DateFormat.yMMMd().format(_from!)}',
                  if (_to != null) 'To ${DateFormat.yMMMd().format(_to!)}',
                ].join('  ')),
          trailing: Icon(_showDates ? Icons.expand_less : Icons.chevron_right),
          onTap: () => setState(() => _showDates = !_showDates),
        ),
        if (_showDates) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(children: [
              _dateButton('From Date', _from, true),
              const SizedBox(width: 8),
              _dateButton('To Date', _to, false),
            ]),
          ),
          TextButton(
            onPressed:
                filtered ? () => setState(() => _from = _to = null) : null,
            child: const Text('Clear Filter'),
          ),
        ],
      ]),
    );
  }

  Widget _dateButton(String label, DateTime? date, bool from) {
    return Expanded(
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.all(8),
          foregroundColor: context.gxSuccessInk,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        onPressed: () => _chooseDate(from),
        child: Column(children: [
          Text(label),
          if (date != null) Text(DateFormat.yMMMd().format(date)),
        ]),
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
    final filtered = _from != null || _to != null;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(children: [
        Icon(Icons.assignment_outlined, color: context.gxSuccessInk, size: 42),
        const SizedBox(height: 8),
        Text(
          _failed
              ? 'Could not load applications'
              : filtered
                  ? 'No applications match these dates'
                  : _old
                      ? 'No older applications'
                      : 'No applications today',
          textAlign: TextAlign.center,
          style: TextStyle(color: context.gx.ink, fontWeight: FontWeight.w700),
        ),
        if (_failed)
          TextButton(onPressed: _fetchApplications, child: const Text('Retry')),
      ]),
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.gxSuccessSurface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        Icon(Icons.info_outline_rounded, color: context.gxSuccessInk, size: 26),
        const SizedBox(width: 10),
        Expanded(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('How it works',
                style: TextStyle(
                  color: context.gx.ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                )),
            const SizedBox(height: 2),
            Text(
              'Your matching profile is shared with the employer. '
              'They can contact you directly if you share your contact details.',
              style:
                  TextStyle(color: context.gx.ink, fontSize: 13, height: 1.3),
            ),
          ],
        )),
        if (MediaQuery.sizeOf(context).width >= 370) ...[
          const SizedBox(width: 8),
          Icon(Icons.groups_rounded, color: context.gxSuccessInk, size: 32),
        ],
      ]),
    );
  }
}

class _RetentionNotice extends StatelessWidget {
  const _RetentionNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.gx.card2,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Icon(Icons.delete_outline_rounded, size: 17),
        const SizedBox(width: 6),
        Flexible(
            child: Text.rich(
          TextSpan(children: [
            const TextSpan(
                text: 'Applications are automatically removed after '),
            TextSpan(
                text: '3 months.',
                style: TextStyle(
                  color: context.gxSuccessInk,
                  fontWeight: FontWeight.bold,
                )),
          ]),
          style: TextStyle(fontSize: 12, color: context.gx.ink),
        )),
      ]),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.gx.card,
      elevation: 3,
      shadowColor: Colors.black26,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: context.gx.border),
      ),
      child: child,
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
  const _ApplicationCard(
      {required this.job, required this.applied, required this.showDetails});

  final JobPost job;
  final String applied;
  final VoidCallback showDetails;

  @override
  Widget build(BuildContext context) {
    final title = job.position;
    final green = context.gxSuccessInk;
    final colors = context.gx;
    final openings = job.openings;

    return _Panel(
        child: InkWell(
      onTap: showDetails,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: context.gxSuccessSurface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(jobPositionIcon(title, sectorId: job.sectorId),
                  color: green, size: 30),
            ),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                      color: colors.ink,
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                      height: 1.25,
                    )),
                _DetailLine(Icons.business_outlined, job.company),
                _DetailLine(Icons.location_on_outlined, job.companyLocation),
                _DetailLine(Icons.calendar_today_outlined, applied),
              ],
            )),
            Icon(Icons.chevron_right_rounded, color: colors.ink),
          ]),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(
              color: context.gxSuccessSurface,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                if (openings > 0)
                  Text(
                      'Hiring $openings ${openings == 1 ? 'Employee' : 'Employees'}',
                      style: TextStyle(
                          color: green,
                          fontSize: 13,
                          fontWeight: FontWeight.w800)),
                OutlinedButton.icon(
                  onPressed: showDetails,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: green,
                    backgroundColor: colors.card,
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    side: BorderSide(color: green.withValues(alpha: .45)),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    textStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  icon: const Icon(Icons.apartment_rounded, size: 17),
                  label: const Text('Company Details'),
                ),
              ],
            ),
          ),
        ]),
      ),
    ));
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
        Icon(icon, size: 15, color: context.gx.ink),
        const SizedBox(width: 6),
        Expanded(
            child: Text(value,
                style: TextStyle(
                    color: context.gx.ink, fontSize: 13, height: 1.25))),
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
            if (app.status == ApplicationStatus.applied ||
                app.status == ApplicationStatus.interview ||
                app.status == ApplicationStatus.selected)
              TextButton.icon(
                icon: const Icon(Icons.undo_rounded),
                onPressed: () => Navigator.pop(context, true),
                label: const Text('Withdraw application'),
              ),
            if (app.status == ApplicationStatus.withdrawn)
              const Text('Application withdrawn'),
          ],
        ),
      ),
    ),
  );
}
