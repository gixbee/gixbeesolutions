import '../../shared/widgets/business_workspace.dart';
import '../../theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/events_repository.dart';
import '../../repositories/hall_enquiry_repository.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import 'hall_access.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../events/event_plan_detail_screen.dart';

/// Business-level inbox (owner). When [hallId] is set, shows assigned-only
/// list (operators see readOnly).
class HallEnquiriesInboxScreen extends HallAccessScreen {
  const HallEnquiriesInboxScreen({
    super.key,
    required super.business,
    this.hallId,
    this.operatorHallName,
  }) : assert(operatorHallName == null || hallId != null);
  final String? hallId;
  final String? operatorHallName;

  @override
  String? get operatorHallId => operatorHallName == null ? null : hallId;

  @override
  Widget buildVerified(Business current) =>
      _HallEnquiriesInbox(business: current, hallId: hallId, operatorHallName: operatorHallName);
}

class _HallEnquiriesInbox extends ConsumerStatefulWidget {
  const _HallEnquiriesInbox({
    required this.business,
    this.hallId,
    this.operatorHallName,
  }) : assert(operatorHallName == null || hallId != null);
  final Business business;
  final String? hallId;
  final String? operatorHallName;

  @override
  ConsumerState<_HallEnquiriesInbox> createState() =>
      _HallEnquiriesInboxScreenState();
}

class _HallEnquiriesInboxScreenState
    extends ConsumerState<_HallEnquiriesInbox> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  int _loadId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loadId = ++_loadId;
    try {
      final repo = ref.read(hallEnquiryRepositoryProvider);
      final items = widget.hallId == null
          ? await repo.listBusiness(widget.business.id)
          : await repo.listForHall(widget.business.id, widget.hallId!);
      if (!mounted || loadId != _loadId) return;
      setState(() {
        _items = widget.operatorHallName == null
            ? items
            : items
                .where((row) => row['assignedHallId'] == widget.hallId &&
                    row['businessId'] == widget.business.id)
                .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted || loadId != _loadId) return;
      setState(() {
        _items = [];
        _loading = false;
      });
      showGxSnack(context, apiErrorMessage(e, fallback: 'Could not load hall enquiries.'),
          type: GxSnackType.error);
    }
  }

  Future<void> _approve(String id) async {
    try {
      await ref
          .read(hallEnquiryRepositoryProvider)
          .approve(widget.business.id, id);
      _load();
    } catch (e) {
      if (!mounted) return;
      showGxSnack(context, apiErrorMessage(e, fallback: 'Could not accept this request.'),
          type: GxSnackType.error);
    }
  }

  Future<void> _decline(String id) async {
    try {
      await ref
          .read(hallEnquiryRepositoryProvider)
          .decline(widget.business.id, id);
      _load();
    } catch (e) {
      if (!mounted) return;
      showGxSnack(context, apiErrorMessage(e, fallback: 'Could not reject this request.'),
          type: GxSnackType.error);
    }
  }

  Future<void> _assign(Map<String, dynamic> e) async {
    final halls = (await ref
            .read(hallRepositoryProvider)
            .listHalls(widget.business.id))
        .where((hall) =>
            e['requestedHallId'] == null || hall['id'] == e['requestedHallId'])
        .toList();
    final ready = halls.where((h) => h['packageSaved'] == true).toList();
    if (!mounted) return;
    if (ready.isEmpty) {
      showGxSnack(context, 'Save a package on a hall first',
          type: GxSnackType.error);
      return;
    }
    final hallId = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          for (final h in ready)
            ListTile(
              title: Text((h['name'] as String?) ?? 'Hall'),
              onTap: () => Navigator.pop(ctx, h['id'] as String),
            ),
        ],
      ),
    );
    if (hallId == null) return;
    final start = DateTime.tryParse(e['startTime']?.toString() ?? '') ??
        DateTime.now().add(const Duration(days: 14));
    final end = DateTime.tryParse(e['endTime']?.toString() ?? '') ??
        start.add(const Duration(hours: 5));
    try {
      await ref.read(hallEnquiryRepositoryProvider).assignHall(
            businessId: widget.business.id,
            enquiryId: e['id'] as String,
            hallId: hallId,
            proposedStart: start,
            proposedEnd: end,
          );
      if (!mounted) return;
      showGxSnack(context, 'Hall assigned');
      await _openQuote(e['eventPlanId'] as String);
    } catch (err) {
      if (!mounted) return;
      showGxSnack(
        context,
        apiErrorMessage(err, fallback: 'Could not assign this hall.'),
        type: GxSnackType.error,
      );
    }
  }

  Future<void> _openQuote(String planId) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => HallAccessScreen.guard(
        widget.business,
        EventPlanDetailScreen(planId: planId, business: widget.business),
      ),
    ));
    if (mounted) await _load();
  }

  String _statusLabel(String status) => switch (status) {
        'PENDING_OWNER' => 'New request',
        'OWNER_APPROVED' => 'Approved · Assign hall',
        'ASSIGNED' => 'Hall assigned',
        'QUOTE_OFFERED' => 'Quote sent',
        'OWNER_DECLINED' => 'Declined',
        _ => status.replaceAll('_', ' ').toLowerCase(),
      };

  Color _statusColor(BuildContext context, String status) => switch (status) {
        'PENDING_OWNER' => context.gxWarningInk,
        'OWNER_APPROVED' || 'ASSIGNED' || 'QUOTE_OFFERED' => businessAccent(context),
        'OWNER_DECLINED' => Theme.of(context).colorScheme.error,
        _ => context.gxMutedInk,
      };

  Widget _detailRow(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: context.gxMutedInk),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text,
                  style: TextStyle(color: context.gxMutedInk, fontSize: 13))),
        ]),
      );

  Widget _requestCard(BuildContext context, Map<String, dynamic> e, bool hallScoped) {
    final status = e['status']?.toString() ?? '';
    final readOnly = widget.operatorHallName != null || e['readOnly'] == true;
    final unassigned = e['assignedHallId'] == null;
    final id = e['id'] as String;
    final planId = e['eventPlanId'] as String;
    final canOpenQuote = !readOnly &&
        !unassigned &&
        const ['ASSIGNED', 'QUOTE_OFFERED'].contains(status);
    final tz = e['venueTimezone']?.toString() ?? 'Asia/Kolkata';
    final color = _statusColor(context, status);
    return Card(
      margin: const EdgeInsets.only(bottom: 13),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(e['eventType']?.toString() ?? 'Event booking',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(25)),
              child: Text(_statusLabel(status),
                  style: TextStyle(
                      fontSize: 11, color: color, fontWeight: FontWeight.w800)),
            ),
          ]),
          const SizedBox(height: 12),
          _detailRow(Icons.event, 'Start: ${eventDate(e['startTime'])}'),
          _detailRow(Icons.group_outlined,
              '${e['guestCount'] ?? '?'} guests · Times in $tz'),
          if (e['requestedHallName'] != null)
            _detailRow(
                Icons.apartment, 'Requested hall: ${e['requestedHallName']}'),
          if (e['hallName'] != null)
            _detailRow(
                Icons.meeting_room_outlined, 'Assigned hall: ${e['hallName']}'),
          if (unassigned && !hallScoped)
            Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text('This enquiry has not been assigned to a hall.',
                    style: TextStyle(color: context.gxWarningInk, fontWeight: FontWeight.w700))),
          if (readOnly)
            const Text(
                'View-only access · Package and approval changes require owner access.',
                style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
          if (!readOnly && !hallScoped) ...[
            const Divider(height: 22),
            if (status == 'PENDING_OWNER')
              Row(children: [
                Expanded(
                    child: OutlinedButton.icon(
                  icon: const Icon(Icons.close),
                  onPressed: () => _decline(id),
                  label: const Text('Reject'),
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                )),
                const SizedBox(width: 10),
                Expanded(
                    child: FilledButton.icon(
                  icon: const Icon(Icons.check),
                  onPressed: () => _approve(id),
                  label: const Text('Accept Request'),
                )),
              ]),
            if (const ['OWNER_APPROVED', 'ASSIGNED', 'QUOTE_OFFERED']
                .contains(status))
              SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.meeting_room_outlined),
                    label: Text(unassigned ? 'Assign a hall' : 'Reassign hall'),
                    onPressed: () => _assign(e),
                  )),
            if (canOpenQuote)
              SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('Open quote / booking details'),
                    onPressed: () => _openQuote(planId),
                  )),
          ] else if (canOpenQuote)
            TextButton.icon(
              icon: const Icon(Icons.description_outlined),
              label: const Text('View quote'),
              onPressed: () => _openQuote(planId),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final hallScoped = widget.hallId != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(hallScoped ? 'Hall booking requests' : 'Hall enquiries'),
        actions: [
          IconButton(
            tooltip: 'Refresh requests',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  BusinessSectionHeading(
                    icon: Icons.inbox_outlined,
                    title: widget.operatorHallName ?? widget.business.name,
                    subtitle: '${_items.length} requests',
                  ),
                  const SizedBox(height: 16),
                  if (_items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                          child:
                              Text('No enquiries yet. Pull down to refresh.')),
                    ),
                  for (final item in _items) _requestCard(context, item, hallScoped),
                ],
              ),
            ),
    );
  }
}
