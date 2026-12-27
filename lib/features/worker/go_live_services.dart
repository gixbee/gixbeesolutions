import 'package:flutter/material.dart';

import '../../theme.dart';
import '../jobs/pro_skill_provider.dart';
import '../jobs/pro_skill_taxonomy.dart';

/// Approval, admin availability and the worker's selection are separate gates.
/// An unknown status is deliberately read-only until a fresh review arrives.
class GoLiveService {
  const GoLiveService({
    required this.name,
    required this.status,
    required this.selected,
    this.enabled = true,
    this.id,
    this.hourlyRate,
    this.reviewNote,
    this.icon,
  });

  final String? id;
  final String name;
  final String status;
  final bool selected;
  final bool enabled;
  final int? hourlyRate;
  final String? reviewNote;
  final String? icon;

  bool get approved => status == 'APPROVED';
  bool get canActivate => approved && enabled;
  bool get active => canActivate && selected;
  bool get needsDocuments => status == 'DOCUMENTS_REQUIRED';

  static int? _readHourlyRate(Object? value) {
    final rate = value is num ? value : num.tryParse('$value');
    return rate != null && rate > 0 && rate % 1 == 0 ? rate.toInt() : null;
  }

  static bool hasExplicitSelection(Map<String, dynamic> dashboard) =>
      dashboard['serviceJobs'] is List || dashboard['disabledSkills'] is List;

  static List<GoLiveService> fromDashboard(Map<String, dynamic> dashboard,
      {Set<String>? selected}) {
    final disabled = (dashboard['disabledSkills'] as List?)
        ?.whereType<String>()
        .map((name) => name.trim().toLowerCase())
        .toSet();
    bool restricted(String name) =>
        disabled?.contains(name.trim().toLowerCase()) == true;
    final jobs = dashboard['serviceJobs'];
    if (jobs is List) {
      return [
        for (final job in jobs.whereType<Map>())
          if (job['id'] is String && job['name'] is String)
            GoLiveService(
              id: job['id'],
              name: job['name'],
              status: job['status'] ?? 'PENDING',
              hourlyRate: _readHourlyRate(job['hourlyRate']),
              enabled: job['enabled'] != false && !restricted(job['name']),
              selected:
                  selected?.contains(job['name']) ?? job['active'] == true,
              reviewNote: (job['reviewNote'] as String?)?.trim(),
              icon: job['icon'],
            ),
      ];
    }
    // Legacy profiles now receive effective activeSkills. Only servers that
    // omit disabledSkills use the prior convention of [] meaning "all".
    final active = (dashboard['activeSkills'] as List?) ?? const [];
    return [
      for (final name
          in (dashboard['skills'] as List? ?? []).whereType<String>())
        GoLiveService(
          name: name,
          status: 'APPROVED',
          enabled: !restricted(name),
          selected: selected?.contains(name) ??
              ((disabled == null && active.isEmpty) || active.contains(name)),
        ),
    ];
  }
}

class GoLiveServiceCard extends StatelessWidget {
  const GoLiveServiceCard({
    super.key,
    required this.job,
    required this.onToggle,
    required this.onResubmit,
  });

  final GoLiveService job;
  final VoidCallback? onToggle;
  final VoidCallback? onResubmit;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    final (label, color) = switch (job.status) {
      'APPROVED' => ('Approved', green),
      'DOCUMENTS_REQUIRED' => (
          'Additional documents required',
          context.gxWarningInk
        ),
      'REJECTED' => ('Rejected', Theme.of(context).colorScheme.error),
      _ => ('Verification in Progress', context.gxInfoInk),
    };
    final showNote = job.needsDocuments || job.status == 'REJECTED';
    final note = job.reviewNote;
    final title = tradeDisplayName(job.name);
    final restricted = !job.enabled;
    final (background, border) = switch (job) {
      GoLiveService(enabled: false) => (
          Color.alphaBlend(Colors.red.withValues(alpha: .08), context.gx.card),
          Colors.red.withValues(alpha: .36),
        ),
      GoLiveService(needsDocuments: true) => (
          Color.alphaBlend(
              Colors.amber.withValues(alpha: .08), context.gx.card),
          Colors.amber.shade700,
        ),
      _ => (context.gx.card, job.active ? green : context.gx.border),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding:
          EdgeInsets.symmetric(horizontal: 12, vertical: restricted ? 10 : 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: border, width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: job.canActivate
                      ? context.gxSuccessSurface
                      : context.gx.border,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: job.icon == 'directions_car_rounded'
                    ? CustomPaint(
                        size: const Size.square(26),
                        painter: _SteeringWheel(
                            job.canActivate ? green : context.gxMutedInk),
                      )
                    : Icon(
                        job.icon == 'spa_rounded'
                            ? Icons.content_cut_rounded
                            : proTradeIcon(job.icon),
                        color: job.canActivate ? green : context.gxMutedInk,
                        size: 26,
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            color: context.gx.ink,
                            fontSize: 17,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    if (restricted) const _TemporaryRestrictionBadge(),
                    if (!restricted || !job.approved)
                      Text(label,
                          style: TextStyle(
                              color: color,
                              fontSize: 13,
                              fontWeight: FontWeight.w700)),
                    if (job.canActivate && job.hourlyRate != null)
                      Container(
                        margin: const EdgeInsets.only(top: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 2),
                        decoration: BoxDecoration(
                          color: context.gxSuccessSurface,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(
                          '₹${job.hourlyRate} / hour',
                          style: TextStyle(
                              color: green,
                              fontSize: 14,
                              fontWeight: FontWeight.w800),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 82),
                child: Column(
                  children: [
                    Semantics(
                      label: 'Activate $title',
                      child: Switch(
                        key: ValueKey('activate-${job.id ?? job.name}'),
                        value: job.active,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        activeTrackColor: green,
                        trackColor: restricted
                            ? const WidgetStatePropertyAll(Color(0xFF9398A2))
                            : null,
                        trackOutlineColor: restricted
                            ? const WidgetStatePropertyAll(Colors.transparent)
                            : null,
                        thumbColor: restricted
                            ? const WidgetStatePropertyAll(Colors.white)
                            : null,
                        onChanged: job.canActivate && onToggle != null
                            ? (_) => onToggle!()
                            : null,
                      ),
                    ),
                    Text(
                        restricted
                            ? 'Disabled'
                            : job.active
                                ? 'Active'
                                : 'Inactive',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: job.active ? green : context.gxMutedInk)),
                  ],
                ),
              ),
            ],
          ),
          if (restricted)
            Padding(
              padding: const EdgeInsets.only(left: 52, top: 6),
              child: Text(
                'This service has been temporarily disabled by Gixbee. '
                'You will be notified once it is re-enabled.',
                style:
                    TextStyle(fontSize: 13, height: 1.4, color: context.gx.ink),
              ),
            ),
          if (showNote && note != null && note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(note, style: TextStyle(color: context.gx.ink)),
            ),
          if (job.needsDocuments) ...[
            const SizedBox(height: 8),
            Text('Please upload the required documents for verification.',
                style: TextStyle(fontSize: 13, color: context.gxMutedInk)),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                foregroundColor: green,
                backgroundColor: context.gx.card,
                side: BorderSide(color: green),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.upload_rounded, size: 20),
              label: const Text('Edit & Resubmit Documents',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w700)),
              onPressed: onResubmit,
            ),
          ],
        ],
      ),
    );
  }
}

class _TemporaryRestrictionBadge extends StatelessWidget {
  const _TemporaryRestrictionBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.red.shade800,
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.block_rounded, size: 15, color: Colors.white),
          SizedBox(width: 5),
          Flexible(
            child: Text('Temporarily Disabled',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

class _SteeringWheel extends CustomPainter {
  const _SteeringWheel(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8;
    final center = size.center(Offset.zero);
    canvas.drawCircle(center, 11.5, pen);
    canvas.drawCircle(center, 3.5, pen);
    canvas.drawLine(center.translate(-11, -1), center.translate(-3, -1), pen);
    canvas.drawLine(center.translate(11, -1), center.translate(3, -1), pen);
    canvas.drawLine(center.translate(0, 3), center.translate(0, 11), pen);
  }

  @override
  bool shouldRepaint(_SteeringWheel oldDelegate) => color != oldDelegate.color;
}
