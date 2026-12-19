import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/business_repository.dart';
import '../../services/journey_tracker.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../repositories/events_repository.dart';
import '../../repositories/hall_repository.dart';
import '../notifications/notifications_screen.dart';
import '../profile/profile_subscreens.dart';
import '../hall_owner/hall_calendar_screen.dart';
import '../hall_owner/hall_manage_screen.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../../shared/widgets/gx_empty.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_skeleton.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../jobs/post_job_screen.dart';
import '../billing/platform_plans_screen.dart';
import '../rentals/owner_rentals_screen.dart';
import '../events/event_plans_screen.dart';
import '../events/event_service_catalogue_screen.dart';
import '../events/photography_owner_calendar_screen.dart';
import '../events/service_areas_flow_screen.dart';
import 'event_business_settings_screen.dart';
import 'hiring_pipeline_screen.dart';
import 'hire_employee_screen.dart';
import 'hiring_application_status_screen.dart';
import 'hiring_business_verification_screen.dart';
import 'hiring_listing.dart';
import 'hiring_requests_screen.dart';
import 'recommended_candidates_screen.dart';
import 'list_business_type_screen.dart';
import 'shop_offers_screen.dart';
import 'business_operators_screen.dart';
import 'business_transfer_screen.dart';
import '../../repositories/matching_repository.dart';
import '../hall_owner/hall_entry.dart';
import '../hall_owner/hall_access.dart';
import '../hall_owner/hall_enquiries_inbox_screen.dart';

export '../../repositories/business_repository.dart' show myBusinessesProvider;

class BusinessUnitDashboard extends ConsumerStatefulWidget {
  const BusinessUnitDashboard({super.key}) : hiringOnly = false;
  const BusinessUnitDashboard.hiring({super.key}) : hiringOnly = true;

  final bool hiringOnly;

  @override
  ConsumerState<BusinessUnitDashboard> createState() =>
      _BusinessUnitDashboardState();
}

class _BusinessUnitDashboardState extends ConsumerState<BusinessUnitDashboard> {
  @override
  void initState() {
    super.initState();
    if (!widget.hiringOnly) {
      ref.read(journeyTrackerProvider).track('business', 'entered');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.hiringOnly) {
      ref.listen(myBusinessesProvider, (_, next) {
        if (!next.isLoading && !next.hasValue && next.hasError) {
          ref.read(journeyTrackerProvider)
              .track('business', 'entered', failed: true);
        }
      });
    }
    return BusinessWorkspace(builder: _buildWorkspace);
  }

  Widget _buildWorkspace(BuildContext context) {
    final provider = widget.hiringOnly ? hiringBusinessesProvider : myBusinessesProvider;
    final businesses = ref.watch(provider);
    final unread = ref.watch(hasUnreadNotificationsProvider).value == true;
    final green = businessAccent(context);
    Future<void> open(Widget page) =>
        Navigator.push<void>(context, MaterialPageRoute(builder: (_) => page));
    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        backgroundColor: context.gx.card,
        surfaceTintColor: Colors.transparent,
        titleSpacing: Navigator.of(context).canPop() ? 0 : 16,
        title: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(widget.hiringOnly ? 'Hire Service' : 'Gixbee',
                style: const TextStyle(fontWeight: FontWeight.w900))),
        actions: [
          IconButton(
            tooltip: unread ? 'Unread notifications' : 'Notifications',
            icon: Badge(
                isLabelVisible: unread,
                child: const Icon(Icons.notifications_none)),
            onPressed: () => open(const NotificationsScreen()),
          ),
          if (!widget.hiringOnly)
            IconButton(
              tooltip: 'Operator access',
              icon: const Icon(Icons.badge_outlined),
              onPressed: () => open(const AccessGuard(
                  scope: 'business', child: OperatorAccessScreen())),
            ),
          IconButton(
            tooltip: 'Help and support',
            icon: const Icon(Icons.help_outline),
            onPressed: () => open(const HelpSupportScreen()),
          ),
        ],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.alphaBlend(green.withValues(alpha: 0.13), context.gx.bg),
              context.gx.bg,
            ],
          ),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: RefreshIndicator(
              onRefresh: () {
                ref.invalidate(notificationsProvider);
                return ref.refresh(provider.future);
              },
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (!widget.hiringOnly)
                    SliverToBoxAdapter(
                      child: _BusinessHero(
                        onTransfers: () => open(const AccessGuard(
                            scope: 'business', child: BusinessTransferScreen())),
                      ),
                    ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    sliver: businesses.when(
                      loading: () => SliverList.builder(
                        itemCount: 3,
                        itemBuilder: (_, __) => const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: GxSkeleton(
                              width: double.infinity, height: 146, radius: 22),
                        ),
                      ),
                      error: (_, __) => const SliverToBoxAdapter(
                        child: GxEmptyState(
                          icon: Icons.storefront_outlined,
                          title: 'Couldn’t load your businesses',
                          message: 'Pull down to refresh.',
                        ),
                      ),
                      data: (items) => items.isEmpty
                          ? SliverToBoxAdapter(
                              child: GxEmptyState(
                                icon: Icons.storefront_outlined,
                                title: widget.hiringOnly
                                    ? 'No verified hiring businesses'
                                    : 'No businesses yet',
                                message: widget.hiringOnly
                                    ? 'Hire Service requires a verified direct employer listing.'
                                    : 'Add a business to manage it here.',
                              ),
                            )
                          : SliverList.builder(
                              itemCount: items.length,
                              itemBuilder: (_, index) => _BusinessCard(
                                key: ValueKey(items[index].id),
                                business: items[index],
                                hiringOnly: widget.hiringOnly,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: !widget.hiringOnly && businesses.hasValue
          ? SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: Center(
                  heightFactor: 1,
                  child: FilledButton.icon(
                    onPressed: () async {
                      await open(const AccessGuard(
                          scope: 'business', child: ListBusinessTypeScreen()));
                      if (context.mounted) ref.invalidate(myBusinessesProvider);
                    },
                    icon: const Icon(Icons.add_rounded, size: 24),
                    label: const Text('Add Business'),
                    style: FilledButton.styleFrom(
                      backgroundColor: businessActionGreen,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(220, 52),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 30, vertical: 12),
                      textStyle: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            )
          : null,
    );
  }
}

class _BusinessHero extends StatelessWidget {
  const _BusinessHero({required this.onTransfers});

  final VoidCallback onTransfers;

  @override
  Widget build(BuildContext context) {
    final green = businessAccent(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(19, 15, 17, 17),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'List My Business',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: green, fontWeight: FontWeight.w900, height: 1.1),
                ),
                if (MediaQuery.textScalerOf(context).scale(16) <= 20) ...[
                  const SizedBox(height: 6),
                  const Text(
                      'Manage your businesses, hiring, and bookings in one place.'),
                ],
                TextButton.icon(
                  style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(vertical: 8)),
                  icon: const Icon(Icons.swap_horiz_rounded, size: 20),
                  label: const Text('Ownership transfers'),
                  onPressed: onTransfers,
                ),
              ],
            ),
          ),
          if (MediaQuery.sizeOf(context).width >= 330 &&
              MediaQuery.textScalerOf(context).scale(16) <= 24)
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Image.asset(
                  'assets/images/business_storefront.webp',
                  width: (MediaQuery.sizeOf(context).width * 0.24)
                      .clamp(74.0, 108.0),
                  height: 90,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) =>
                      Icon(Icons.storefront_rounded, size: 48, color: green),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

typedef _Action = ({IconData icon, String label, VoidCallback run, int count});

class _BusinessCard extends ConsumerWidget {
  const _BusinessCard({super.key, required this.business, required this.hiringOnly});

  final Business business;
  final bool hiringOnly;
  bool get _verified => business.status == 'VERIFIED';
  bool get _isHiring => business.type == 'HIRING';
  bool get _hiringUnavailable => _isHiring && !business.hiringEnabled;
  bool get _hallLocked => business.offersHall && !_verified;
  bool get _cateringLocked =>
      business.type == 'SERVICE' && _offers('CATERING') && !_verified;
  bool _offers(String service) =>
      business.serviceType == service ||
      business.eventServices.contains(service);

  (IconData, String) get _identity =>
      switch ((business.type, business.serviceType)) {
        ('HIRING', _) => (Icons.handshake_outlined, 'For Hire'),
        ('RENTAL', _) => (Icons.inventory_2_outlined, 'Rental Business'),
        ('SHOP', _) => (
            Icons.storefront_outlined,
            business.shopCategory ?? 'Shop'
          ),
        (_, 'HALL') => (Icons.account_balance_outlined, 'Marriage Hall'),
        (_, 'CATERING') => (Icons.restaurant_outlined, 'Catering Service'),
        (_, 'PHOTOGRAPHY') => (Icons.camera_alt_outlined, 'Photography Studio'),
        (_, 'DECORATION') => (Icons.celebration_outlined, 'Decoration Service'),
        _ => (Icons.event_available_outlined, 'Event Service'),
      };

  _Action _action(IconData icon, String label, VoidCallback run,
          {int count = 0}) =>
      (icon: icon, label: label, run: run, count: count);

  Future<void> _open(BuildContext context, WidgetRef ref, Widget page,
      {bool hiring = false}) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
          builder: (_) => AccessGuard(
              scope: hiring ? 'hire_service' : 'business',
              child: BusinessWorkspace(
                  builder: (_) => hiring
                      ? page
                      : HallAccessScreen.guard(business, page)))),
    );
    if (context.mounted) {
      ref.invalidate(hiringOnly ? hiringBusinessesProvider : myBusinessesProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (actions, menu) = _actions(context, ref);
    final (icon, subtitle) = _identity;
    final green = businessAccent(context);
    final address = business.address?.trim() ?? '';
    final specialty = business.specialty?.trim() ?? '';
    final note = hiringReviewNote(business.hiringProfile);
    final status = _StatusChip(
      status: _isHiring && business.status == 'PENDING'
          ? 'UNDER_REVIEW'
          : business.status,
    );
    final location = Tooltip(
      message: address,
      child: Row(
        children: [
          Icon(Icons.location_on_outlined,
              size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Expanded(
              child: Text(
            address,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          )),
        ],
      ),
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: context.gx.card,
      surfaceTintColor: Colors.transparent,
      elevation: 2,
      shadowColor: green.withValues(alpha: 0.22),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: green.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: green.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(icon, size: 28, color: green),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(business.name,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(
                                  fontWeight: FontWeight.w900, height: 1.16)),
                      const SizedBox(height: 3),
                      Text(subtitle,
                          style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant)),
                      if (specialty.isNotEmpty &&
                          (business.type == 'SERVICE' ||
                              business.type == 'RENTAL'))
                        Tooltip(
                          message: specialty,
                          child: Text(specialty,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall),
                        ),
                    ],
                  ),
                ),
                if (menu.isNotEmpty)
                  PopupMenuButton<int>(
                    tooltip: 'More actions for ${business.name}',
                    icon: const Icon(Icons.more_vert),
                    onSelected: (index) => menu[index].run(),
                    itemBuilder: (_) => [
                      for (var i = 0; i < menu.length; i++)
                        PopupMenuItem(value: i, child: Text(menu[i].label)),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (address.isEmpty)
              status
            else
              LayoutBuilder(builder: (context, constraints) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(12) / 12;
                if (constraints.maxWidth < 300 * textScale) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [status, location],
                  );
                }
                return Row(
                  spacing: 10,
                  children: [status, Expanded(child: location)],
                );
              }),
            if (_hiringUnavailable) ...[
              const SizedBox(height: 10),
              const Text(directHiringNotice),
            ] else if (_isHiring && business.status == 'NEEDS_CHANGES') ...[
              const SizedBox(height: 10),
              Text(note.isEmpty
                  ? 'Business registration document needs review.'
                  : note),
            ],
            if (_hallLocked) ...[
              const SizedBox(height: 12),
              HallVerificationNotice(business: business),
            ] else if (_cateringLocked) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.gx.card2,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Icon(Icons.lock_outline_rounded, size: 18, color: green),
                    Expanded(
                      child: Text(
                        'Packages, calendar and requests are available after your '
                        'business is verified.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (!_hallLocked && (business.status == 'REJECTED' ||
                (!_isHiring && business.status == 'NEEDS_CHANGES'))) ...[
              const SizedBox(height: 10),
              Text(note.isEmpty
                  ? 'Contact support to review your business documents.'
                  : note),
              TextButton.icon(
                icon: const Icon(Icons.support_agent_outlined),
                label: const Text('Contact support'),
                onPressed: () => _open(context, ref, const HelpSupportScreen()),
              ),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 14),
              LayoutBuilder(builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
                final widthPerButton =
                    (constraints.maxWidth - (actions.length - 1) * 6) /
                        actions.length;
                final stacked = widthPerButton < 84 * scale || scale > 1.3;
                final compact =
                    !stacked && widthPerButton < (_isHiring ? 145 : 98) * scale;
                final buttons = [
                  for (var i = 0; i < actions.length; i++)
                    _BusinessActionButton(
                      action: actions[i],
                      primary: i == actions.length - 1,
                      compact: compact,
                      inlineBadge: stacked,
                    ),
                ];
                return stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 6,
                        children: buttons)
                    : IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 6,
                          children: [
                            for (final button in buttons)
                              Expanded(child: button)
                          ],
                        ),
                      );
              }),
            ],
          ],
        ),
      ),
    );
  }

  (List<_Action>, List<_Action>) _actions(BuildContext context, WidgetRef ref) {
    if (_hallLocked || _cateringLocked || _hiringUnavailable) {
      return (const [], const []);
    }
    void open(Widget page) => _open(context, ref, page);
    void hire(Widget page) => _open(context, ref, page, hiring: true);
    final operators = _action(Icons.group_outlined, 'Operators',
        () => open(BusinessOperatorsScreen(business: business)));
    final menu = <_Action>[
      if (_verified && !hiringOnly) ...[
        _action(Icons.workspace_premium_outlined, 'Plans & billing',
            () => open(PlatformPlansScreen(family: business.type))),
        _action(
          Icons.swap_horiz_rounded,
          'Transfer ownership',
          () => open(BusinessTransferScreen(business: business)),
        ),
      ],
    ];
    final manage = _action(
        Icons.settings_outlined, 'Manage', () => _showMenu(context, menu));
    final pending = business.pendingActionCount;

    switch (business.type) {
      case 'HIRING':
        final status = _action(
            Icons.assignment_outlined,
            'Hire Employee Status',
            () => hire(HiringRequestsScreen(businessId: business.id)),
            count: pending);
        if (_verified) {
          menu.addAll([
            _action(Icons.post_add_outlined, 'Post on board',
                () => hire(PostJobScreen(businessId: business.id))),
            _action(Icons.people_outline, 'Board applications',
                () => _openClassicCandidates(context, ref, business.id)),
            _action(
                Icons.recommend_outlined,
                'Recommended candidates',
                () =>
                    hire(RecommendedCandidatesScreen(businessId: business.id))),
          ]);
        }
        return (
          [
            if (_verified) ...[
              _action(Icons.bolt_outlined, 'Hire Employee',
                  () => hire(HireEmployeeScreen(businessId: business.id))),
              status,
              if (!hiringOnly) operators,
            ] else ...[
              if (business.status == 'NEEDS_CHANGES')
                _action(
                    Icons.edit_outlined,
                    'Update & Resubmit',
                    () => open(
                          HiringBusinessVerificationScreen(
                              draft: HiringListingDraft.fromBusiness(business)),
                        ))
              else
                _action(
                    Icons.fact_check_outlined,
                    'View application',
                    () => open(
                        HiringApplicationStatusScreen(business: business))),
            ],
          ],
          menu
        );
      case 'RENTAL':
        menu.add(operators);
        return (
          [
            _action(Icons.grid_view_outlined, 'Items',
                () => open(OwnerRentalsScreen(businessId: business.id))),
            _action(
                Icons.inbox_outlined,
                'Requests',
                () => open(OwnerRentalsScreen(
                    businessId: business.id, showRequests: true)),
                count: pending),
            manage,
          ],
          menu
        );
      case 'SHOP':
        return (
          [
            operators,
            _action(Icons.local_offer_outlined, 'Offers & enquiries',
                () => open(ShopOffersScreen(business: business)))
          ],
          menu
        );
    }

    menu.add(_action(Icons.tune, 'Services & contact',
        () => open(EventBusinessSettingsScreen(business: business))));
    // Keep the main buttons tied to the primary service while making every
    // additional service available, including halls on older mixed listings.
    final primaryHall = business.serviceType == 'HALL' ||
        (business.serviceType == null && business.offersHall);
    final hasOtherServices =
        business.eventServices.any((service) => service != 'HALL');
    menu.addAll([
      if (primaryHall) ...[
        _action(Icons.celebration_outlined, 'Event quotes',
            () => open(EventPlansScreen(business: business))),
        if (hasOtherServices)
          _action(Icons.calendar_month_outlined, 'Service calendar',
              () => _openServiceCalendar(context, ref)),
      ] else if (_offers('HALL')) ...[
        _action(Icons.account_balance_outlined, 'Manage halls',
            () => open(HallEntry(business: business))),
        _action(Icons.calendar_month_outlined, 'Hall calendar',
            () => _openHallCalendar(context, ref)),
        _action(Icons.inbox_outlined, 'Hall enquiries',
            () => open(HallEnquiriesInboxScreen(business: business))),
      ],
      if (!primaryHall || hasOtherServices) ...[
        operators,
        _action(
            Icons.event_note_outlined,
            'Booking register',
            () =>
                open(EventPlansScreen(business: business, bookingsOnly: true))),
      ],
      for (final service in const ['CATERING', 'PHOTOGRAPHY', 'DECORATION'])
        if (_offers(service)) ...[
          _action(
              Icons.list_alt_outlined,
              switch (service) {
                'CATERING' => 'Menu & packages',
                'DECORATION' => 'Decoration catalogue',
                _ => 'Photography catalogue',
              },
              () => open(EventServiceCatalogueScreen(
                  business: business, service: service))),
          if (service != 'DECORATION')
            _action(
                Icons.map_outlined,
                service == 'CATERING'
                    ? 'Catering service areas'
                    : 'Photography service areas',
                () => open(ServiceAreasFlowScreen(
                    business: business, service: service))),
        ],
    ]);
    if (primaryHall) {
      return (
        [
          _action(Icons.calendar_month_outlined, 'Calendar',
              () => _openHallCalendar(context, ref)),
          _action(Icons.inbox_outlined, 'Requests',
              () => open(HallEnquiriesInboxScreen(business: business)),
              count: pending),
          _action(Icons.settings_outlined, 'Manage',
              () => open(HallEntry(business: business))),
        ],
        menu
      );
    }
    return (
      [
        _action(Icons.calendar_month_outlined, 'Calendar',
            () => _openServiceCalendar(context, ref)),
        _action(Icons.inbox_outlined, 'Requests',
            () => open(EventPlansScreen(business: business)),
            count: pending),
        manage,
      ],
      menu
    );
  }

  Future<void> _showMenu(BuildContext context, List<_Action> actions) async {
    final selected = await showGxSheet<_Action>(
      context,
      title: 'Manage ${business.name}',
      child: BusinessWorkspace(
        builder: (sheetContext) => ListView(
          shrinkWrap: true,
          children: [
            for (final action in actions)
              ListTile(
                leading: Icon(action.icon, color: businessAccent(sheetContext)),
                title: Text(action.label),
                onTap: () => Navigator.pop(sheetContext, action),
              ),
          ],
        ),
      ),
    );
    if (context.mounted) selected?.run();
  }

  Future<void> _openHallCalendar(BuildContext context, WidgetRef ref) async {
    if (!_verified || !business.offersHall) return;
    try {
      final halls =
          await ref.read(hallRepositoryProvider).listHalls(business.id);
      if (!context.mounted) return;
      if (halls.isEmpty) {
        await _open(context, ref, HallEntry(business: business));
        return;
      }
      final hall = halls.length == 1
          ? halls.single
          : await showGxSheet<Map<String, dynamic>>(
              context,
              title: 'Choose a hall',
              child: ListView(shrinkWrap: true, children: [
                for (final hall in halls)
                  ListTile(
                      title: Text(hall['name']?.toString() ?? 'Hall'),
                      onTap: () => Navigator.pop(context, hall)),
              ]),
            );
      if (!context.mounted || hall == null) return;
      final id = hall['id'];
      if (id is! String || id.isEmpty) return;
      if (hall['packageSaved'] != true) {
        await _open(
            context, ref, HallManageScreen(business: business, hallId: id));
        return;
      }
      await _open(
          context, ref, HallCalendarScreen(business: business, hallId: id));
    } catch (_) {
      if (context.mounted) {
        showGxSnack(context, 'Could not open the hall calendar.',
            type: GxSnackType.error);
      }
    }
  }

  Future<void> _openServiceCalendar(BuildContext context, WidgetRef ref) async {
    final services = [
      if (_offers('CATERING')) 'CATERING',
      if (_offers('PHOTOGRAPHY')) 'PHOTOGRAPHY',
    ];
    if (services.isEmpty) {
      await _manageOfflineDays(context, ref, business);
      return;
    }
    final service = services.length == 1
        ? services.single
        : await showGxSheet<String>(
            context,
            title: 'Choose a calendar',
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final entry in services)
                ListTile(
                    title: Text(entry == 'CATERING'
                        ? 'Catering calendar'
                        : 'Photography calendar'),
                    onTap: () => Navigator.pop(context, entry)),
            ]),
          );
    if (!context.mounted || service == null) return;
    await _open(
        context,
        ref,
        service == 'CATERING'
            ? CateringOwnerCalendarScreen(business: business)
            : PhotographyOwnerCalendarScreen(business: business));
  }

  /// Classic job-board applications — pick a real job id (never `all`).
  Future<void> _openClassicCandidates(
      BuildContext context, WidgetRef ref, String businessId) async {
    if (!allowModuleAccess(context, ref, 'hire_service')) return;
    try {
      final jobs = await ref
          .read(matchingRepositoryProvider)
          .listMyJobPosts(businessId: businessId);
      if (!context.mounted) return;
      if (jobs.isEmpty) {
        showGxSnack(
          context,
          'No board posts yet — use Post on board first.',
          type: GxSnackType.error,
        );
        return;
      }
      if (jobs.length == 1) {
        final j = jobs.first;
        await Navigator.push(
          context,
          ModuleRoute.hireService(
            builder: (_) => HiringPipelineScreen(
              jobId: j['id'].toString(),
              jobTitle: '${j['title'] ?? 'Job'}',
            ),
          ),
        );
        return;
      }
      final picked = await showGxSheet<Map<String, dynamic>>(
        context,
        title: 'Select job post',
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final j in jobs)
              ListTile(
                title: Text('${j['title'] ?? 'Job'}'),
                subtitle:
                    Text('${j['jobType'] ?? ''} · ${j['location'] ?? ''}'),
                onTap: () => Navigator.pop(context, j),
              ),
          ],
        ),
      );
      if (picked == null || !context.mounted) return;
      await Navigator.push(
        context,
        ModuleRoute.hireService(
          builder: (_) => HiringPipelineScreen(
            jobId: picked['id'].toString(),
            jobTitle: '${picked['title'] ?? 'Job'}',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      showGxSnack(context, 'Could not load posts: $e', type: GxSnackType.error);
    }
  }

  /// Service calendar: add offline days or remove an existing blocked day.
  Future<void> _manageOfflineDays(
      BuildContext context, WidgetRef ref, Business biz) async {
    final action = await showGxSheet<String>(
      context,
      title: 'Unit calendar',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            biz.offlineDays.isEmpty
                ? 'No offline days marked.'
                : '${biz.offlineDays.length} offline day(s) marked.',
            style: TextStyle(
              fontSize: 13,
              color: context.gx.ink.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 14),
          GxButton(
            label: 'Mark a day offline',
            accent: businessAccent(context),
            gradient: businessActionGradient,
            onTap: () => Navigator.pop(context, 'add'),
          ),
          if (biz.offlineDays.isNotEmpty) ...[
            const SizedBox(height: 10),
            GxButton(
              label: 'Remove an offline day',
              filled: false,
              accent: businessAccent(context),
              onTap: () => Navigator.pop(context, 'remove'),
            ),
          ],
        ],
      ),
    );
    if (action == null || !context.mounted) return;
    if (action == 'add') {
      await _addOfflineDay(context, ref, biz);
    } else if (action == 'remove') {
      await _removeOfflineDay(context, ref, biz);
    }
  }

  Future<void> _addOfflineDay(
      BuildContext context, WidgetRef ref, Business biz) async {
    final picked = await showGxCalendar(
      context,
      title: 'Mark a day offline',
      blockedDays: biz.offlineDays.toSet(),
      accent: businessAccent(context),
      accentGradient: businessActionGradient,
    );
    if (picked == null) return;
    try {
      await ref
          .read(eventsRepositoryProvider)
          .setUnavailable(biz.id, picked, blocked: true);
      ref.invalidate(myBusinessesProvider);
      if (context.mounted) {
        showGxSnack(
          context,
          'Marked ${picked.day}/${picked.month}/${picked.year} as offline',
          type: GxSnackType.success,
        );
      }
    } catch (_) {
      if (context.mounted) {
        showGxSnack(context, 'Could not update calendar',
            type: GxSnackType.error);
      }
    }
  }

  Future<void> _removeOfflineDay(
      BuildContext context, WidgetRef ref, Business biz) async {
    final days = [...biz.offlineDays]..sort();
    final picked = await showGxSheet<DateTime>(
      context,
      title: 'Remove offline day',
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final d in days)
            ListTile(
              title: Text('${d.day}/${d.month}/${d.year}'),
              trailing: const Icon(Icons.delete_outline),
              onTap: () => Navigator.pop(context, d),
            ),
        ],
      ),
    );
    if (picked == null || !context.mounted) return;
    try {
      await ref
          .read(eventsRepositoryProvider)
          .setUnavailable(biz.id, picked, blocked: false);
      ref.invalidate(myBusinessesProvider);
      if (context.mounted) {
        showGxSnack(
          context,
          'Removed ${picked.day}/${picked.month}/${picked.year}',
          type: GxSnackType.success,
        );
      }
    } catch (_) {
      if (context.mounted) {
        showGxSnack(context, 'Could not update calendar',
            type: GxSnackType.error);
      }
    }
  }
}

/// Status pill reflecting the real verification state.
class _StatusChip extends StatelessWidget {
  final String status;
  const _StatusChip({required this.status});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final amber = dark ? const Color(0xFFFFD16D) : const Color(0xFF784200);
    final red = dark ? const Color(0xFFFFAEA9) : const Color(0xFFAA2520);
    final (color, icon, label) = switch (status) {
      'VERIFIED' => (businessAccent(context), Icons.check_circle, 'Verified'),
      'REJECTED' => (red, Icons.cancel_outlined, 'REJECTED'),
      'UNDER_REVIEW' => (amber, Icons.schedule_rounded, 'UNDER REVIEW'),
      'NEEDS_CHANGES' => (amber, Icons.edit_note_rounded, 'NEEDS CHANGES'),
      _ => (amber, Icons.schedule_rounded, 'PENDING'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 4),
          Flexible(
              child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: color,
            ),
          )),
        ],
      ),
    );
  }
}

class _BusinessActionButton extends StatelessWidget {
  const _BusinessActionButton(
      {required this.action,
      required this.primary,
      required this.compact,
      required this.inlineBadge});
  final _Action action;
  final bool primary;
  final bool compact;
  final bool inlineBadge;

  @override
  Widget build(BuildContext context) {
    final green = businessAccent(context);
    final icon = Icon(action.icon, size: 17);
    final label = Text(action.label, textAlign: TextAlign.center);
    final content = compact
        ? Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 3,
            children: [icon, label])
        : Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 6,
            children: [
                icon,
                Flexible(child: label),
                if (inlineBadge && action.count > 0)
                  Badge.count(count: action.count),
              ]);
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(13));
    final padding =
        EdgeInsets.symmetric(horizontal: compact ? 4 : 8, vertical: 6);
    final textStyle = Theme.of(context)
        .textTheme
        .labelLarge
        ?.copyWith(fontSize: 12, fontWeight: FontWeight.w800, height: 1.15);
    final size = Size(0, compact ? 64 : 48);
    final button = primary
        ? FilledButton(
            onPressed: action.run,
            style: FilledButton.styleFrom(
              backgroundColor: businessActionGreen,
              foregroundColor: Colors.white,
              minimumSize: size,
              padding: padding,
              shape: shape,
              textStyle: textStyle,
            ),
            child: content,
          )
        : OutlinedButton(
            onPressed: action.run,
            style: OutlinedButton.styleFrom(
              foregroundColor: green,
              side: BorderSide(color: green.withValues(alpha: 0.35)),
              minimumSize: size,
              padding: padding,
              shape: shape,
              textStyle: textStyle,
            ),
            child: content,
          );
    if (action.count <= 0 || inlineBadge) return button;
    return Stack(
      clipBehavior: Clip.none,
      fit: StackFit.passthrough,
      children: [
        button,
        PositionedDirectional(
          top: -10,
          end: 4,
          child: IgnorePointer(
            child: Badge.count(count: action.count),
          ),
        ),
      ],
    );
  }
}
