import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/booking_repository.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';

/// v126 Instant Help "Report / raise a concern" (c18/c20 customer, w11/w12
/// worker): reason chips + optional details, POSTed to /bookings/:id/dispute
/// (persisted server-side with reporter role + timestamp).
Future<void> showReportIssueSheet(
  BuildContext context,
  WidgetRef ref, {
  required String bookingId,
  required bool isWorker,
}) {
  final reasons = isWorker
      ? const [
          'Customer not present',
          'Unsafe situation',
          'Job differs from description',
          'Payment concern',
          'Customer behaviour',
          'Other',
        ]
      : const [
          'Worker did not show up',
          'Work quality concern',
          'Worker behaviour',
          'Overcharging / billing',
          'Worker left mid-job',
          'Safety concern',
          'Other',
        ];

  String? selected;
  var details = '';
  bool submitting = false;
  bool alreadyReported = false;
  String? error;

  return showGxSheet<void>(
    context,
    title: 'Report an issue',
    child: StatefulBuilder(
      builder: (ctx, setSheetState) {
        Future<void> submit() async {
          if (submitting || alreadyReported) return;
          if (selected == null) {
            setSheetState(() => error = 'Please pick a reason.');
            return;
          }
          setSheetState(() {
            submitting = true;
            error = null;
          });
          final reason = details.isEmpty ? selected! : '$selected — $details';
          FocusScope.of(ctx).unfocus();
          try {
            await ref
                .read(bookingRepositoryProvider)
                .reportDispute(bookingId, reason);
            if (ctx.mounted) Navigator.pop(ctx);
            if (context.mounted) {
              showGxSnack(
                  context, 'Report submitted — our team will review it.',
                  type: GxSnackType.success);
            }
          } catch (e) {
            if (ctx.mounted) {
              setSheetState(() {
                submitting = false;
                alreadyReported =
                    e is DioException && e.response?.statusCode == 409;
                error = apiErrorMessage(e,
                    fallback: alreadyReported
                        ? 'A report already exists for this booking. Contact support for further help.'
                        : 'Could not submit your report. Please try again.');
              });
            }
          }
        }

        return SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Tell us what went wrong. Reports are attached to this booking '
              'and reviewed by the Gixbee team.',
              style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: ctx.gx.ink.withValues(alpha: 0.55)),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in reasons)
                  ChoiceChip(
                    label: Text(r,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: selected == r
                                ? ctx.gx.onAccent
                                : ctx.gx.ink.withValues(alpha: 0.75))),
                    selected: selected == r,
                    onSelected: submitting || alreadyReported
                        ? null
                        : (_) => setSheetState(() {
                              selected = r;
                              error = null;
                            }),
                    selectedColor: context.gx.accentSoft,
                    backgroundColor: ctx.gx.card2,
                    side: BorderSide(
                        color: selected == r
                            ? context.gx.accentSoft
                            : ctx.gx.border),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              onChanged: (value) => details = value.trim(),
              readOnly: submitting || alreadyReported,
              maxLines: 3,
              style: TextStyle(color: ctx.gx.ink, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Add details (optional)…',
                hintStyle: TextStyle(color: ctx.gx.ink.withValues(alpha: 0.3)),
                filled: true,
                fillColor: ctx.gx.card2,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: ctx.gx.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: ctx.gx.border),
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (error != null) ...[
              Semantics(
                  liveRegion: true,
                  child: Text(error!,
                      style:
                          TextStyle(color: Theme.of(ctx).colorScheme.error))),
              const SizedBox(height: 12),
            ],
            GxButton(
              label: alreadyReported
                  ? 'Close'
                  : submitting
                      ? 'Submitting…'
                      : 'Submit report',
              onTap: alreadyReported
                  ? () => Navigator.pop(ctx)
                  : submitting
                      ? null
                      : submit,
            ),
            const SizedBox(height: 4),
          ],
        ));
      },
    ),
  );
}
