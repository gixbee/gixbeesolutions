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
import '../home/offer_categories.dart';
import '../billing/platform_plans_screen.dart';
import '../rentals/owner_rentals_screen.dart';
import '../events/decoration_dashboard.dart';
import '../events/makeup_dashboard.dart';
import '../events/makeup_calendar_screen.dart';
import '../events/makeup_requests.dart';
import '../events/event_plans_screen.dart';
import '../events/event_service_catalogue_screen.dart';
import '../events/photography_owner_calendar_screen.dart';
import '../events/photography_dashboard.dart';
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
import 'list_business_details_screen.dart';
import 'deleted_businesses_screen.dart';
import 'shop_owner_dashboard.dart';
import 'shop_profile_screen.dart';
import 'shop_subscription_screen.dart';
import 'service_subscription_screen.dart';
import 'shop_gallery_screen.dart';
import 'business_operators_screen.dart';
import 'business_activity.dart';
import 'business_thumbnail.dart';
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

  BusinessTab _tab = BusinessTab.all;
  final _responding = <String>{};
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _respond(String id, bool accept) async {
    if (_responding.contains(id)) return;
    setState(() => _responding.add(id));
    await respondToInvitation(context, ref, id, accept);
    if (mounted) setState(() => _responding.remove(id));
  }

  Future<void> _refresh() async {
    ref.invalidate(notificationsProvider);
    // Both requests start together. The list renders errors per source so an
    // outage cannot be mistaken for an account with no business activity.
    try {
      await Future.wait<Object>([
        if (widget.hiringOnly)
          ref.refresh(hiringBusinessesProvider.future)
        else ...[
          ref.refresh(myBusinessesProvider.future),
          ref.refresh(myOperatorAccessProvider.future),
        ],
      ]);
    } catch (_) {
      // The failed provider exposes the retry state below.
    }
  }

  Future<void> _open(Widget page) =>
      Navigator.push<void>(context, MaterialPageRoute(builder: (_) => page));

  Future<void> _addBusiness() async {
    final addedShop = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => const AccessGuard(
            scope: 'business', child: ListBusinessTypeScreen()),
      ),
    );
    if (!mounted) return;
    if (addedShop == true) {
      _search.clear();
      setState(() => _tab = BusinessTab.all);
    }
    invalidateBusinessAccess(ref);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.hiringOnly) {
      ref.listen(myBusinessesProvider, (_, next) {
        if (!next.isLoading && !next.hasValue && next.hasError) {
          ref
              .read(journeyTrackerProvider)
              .track('business', 'entered', failed: true);
        }
      });
    }
    return BusinessWorkspace(builder: _buildWorkspace);
  }

  Widget _buildWorkspace(BuildContext context) {
    final hiring = widget.hiringOnly;
    final owners =
        ref.watch(hiring ? hiringBusinessesProvider : myBusinessesProvider);
    final access = hiring ? null : ref.watch(myOperatorAccessProvider);
    final waiting = (!owners.hasValue && owners.isLoading) ||
        (access != null && !access.hasValue && access.isLoading);
    final failed = owners.hasError || access?.hasError == true;
    final activity = BusinessActivity(
      owners.hasError ? const [] : owners.value ?? const [],
      access?.hasError == true ? const [] : access?.value ?? const [],
    );
    // Fall back to All when the last record in the selected tab disappears.
    if (!waiting && !activity.tabs.contains(_tab)) _tab = BusinessTab.all;
    if (!hiring && !waiting && !failed && activity.isEmpty) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: const ListBusinessTypeScreen(isEntry: true),
      );
    }
    final unread = ref.watch(hasUnreadNotificationsProvider).value == true;
    final green = businessAccent(context);
    final displayTabs = !hiring && !waiting && !activity.isEmpty;
    final selection = _tab;
    final showOwned =
        selection != BusinessTab.operator && activity.owned.isNotEmpty;
    final hasShops = !hiring && activity.owned.any((b) => b.type == 'SHOP');
    final shopsOnly = hasShops &&
        activity.owned.every((b) => b.type == 'SHOP') &&
        activity.active.isEmpty &&
        activity.pending.isEmpty;
    final query = _search.text.trim().toLowerCase();
    final owned = !hasShops || query.isEmpty
        ? activity.owned
        : activity.owned.where((business) {
            final category = business.shopCategory ?? business.specialty ?? '';
            return '${business.name} ${business.type} $category ${shopCategoryLabel(category)}'
                .toLowerCase()
                .contains(query);
          }).toList();
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        backgroundColor: context.gx.card,
        surfaceTintColor: Colors.transparent,
        // Balance the two trailing buttons so the logo scales down in place.
        leadingWidth: hiring ? null : 2 * kMinInteractiveDimension,
        leading: hiring
            ? null
            : Align(
                alignment: AlignmentDirectional.centerStart,
                child: canPop ? const BackButton() : null,
              ),
        titleSpacing: hiring && !canPop ? 16 : 0,
        centerTitle: hiring ? null : true,
        title: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(hiring ? 'Hire Service' : 'Gixbee',
                style: TextStyle(
                    color: hiring ? null : green,
                    fontWeight: FontWeight.w900))),
        actions: [
          IconButton(
            tooltip: unread ? 'Unread notifications' : 'Notifications',
            icon: Badge(
                isLabelVisible: unread,
                child: const Icon(Icons.notifications_none)),
            onPressed: () => _open(const NotificationsScreen()),
          ),
          IconButton(
            tooltip: 'Help and support',
            icon: const Icon(Icons.help_outline),
            onPressed: () => _open(const HelpSupportScreen()),
          ),
        ],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.alphaBlend(green.withValues(alpha: 0.05), context.gx.bg),
              context.gx.card,
            ],
          ),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: CustomScrollView(
                key: ValueKey(selection),
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  if (!hiring && !shopsOnly)
                    const SliverToBoxAdapter(child: _BusinessHero()),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    sliver: SliverMainAxisGroup(slivers: [
                      if (displayTabs && !shopsOnly)
                        SliverToBoxAdapter(
                          child: BusinessTabs(
                            activity: activity,
                            selected: selection,
                            onSelect: (tab) => setState(() => _tab = tab),
                          ),
                        ),
                      if (waiting)
                        SliverList.builder(
                          itemCount: 3,
                          itemBuilder: (_, __) => const Padding(
                            padding: EdgeInsets.only(bottom: 12),
                            child: GxSkeleton(
                                width: double.infinity,
                                height: 146,
                                radius: 22),
                          ),
                        )
                      else ...[
                        if (failed)
                          SliverToBoxAdapter(
                            child: GxEmptyState(
                              icon: Icons.refresh,
                              title: owners.hasError
                                  ? 'Couldn’t load your businesses'
                                  : 'Couldn’t load operator access',
                              message: 'Pull down to refresh.',
                            ),
                          ),
                        if (hiring && activity.isEmpty && !failed)
                          const SliverToBoxAdapter(
                            child: GxEmptyState(
                              icon: Icons.storefront_outlined,
                              title: 'No verified hiring businesses',
                              message:
                                  'Hire Service requires a verified direct employer listing.',
                            ),
                          ),
                        if (selection != BusinessTab.owned &&
                            activity.pending.isNotEmpty)
                          OperatorRequests(
                              invitations: activity.pending,
                              responding: _responding,
                              onRespond: _respond),
                        if (showOwned) ...[
                          if (!hiring)
                            SliverToBoxAdapter(
                              child: ActivityHeading(
                                icon: Icons.storefront_outlined,
                                title:
                                    'My Businesses (${activity.owned.length})',
                                trailing: IconButton(
                                  tooltip: 'Ownership transfers',
                                  icon: const Icon(Icons.swap_horiz_rounded),
                                  onPressed: () => _open(const AccessGuard(
                                      scope: 'business',
                                      child: BusinessTransferScreen())),
                                ),
                              ),
                            ),
                          if (hasShops)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: TextField(
                                  controller: _search,
                                  onChanged: (_) => setState(() {}),
                                  decoration: InputDecoration(
                                    hintText: 'Search my businesses',
                                    prefixIcon: const Icon(Icons.search_rounded),
                                    suffixIcon: _search.text.isEmpty
                                        ? null
                                        : IconButton(
                                            tooltip: 'Clear search',
                                            icon: const Icon(Icons.close),
                                            onPressed: () =>
                                                setState(_search.clear),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          if (owned.isEmpty)
                            const SliverToBoxAdapter(
                              child: Center(
                                  child: Text('No matching businesses.')),
                            ),
                          SliverList.builder(
                            itemCount: owned.length,
                            itemBuilder: (_, index) => _BusinessCard(
                              key: ValueKey(owned[index].id),
                              business: owned[index],
                              hiringOnly: hiring,
                            ),
                          ),
                          if (hasShops)
                            SliverToBoxAdapter(
                              child: Center(
                                child: TextButton.icon(
                                  onPressed: () =>
                                      _open(const DeletedBusinessesScreen()),
                                  icon: const Icon(Icons.delete_outline_rounded),
                                  label: const Text('Deleted businesses'),
                                ),
                              ),
                            ),
                        ],
                        if (selection != BusinessTab.owned &&
                            activity.active.isNotEmpty) ...[
                          SliverToBoxAdapter(
                            child: ActivityHeading(
                              icon: Icons.groups_outlined,
                              title:
                                  '${selection == BusinessTab.operator ? "Accepted Operator Businesses" : "Operator Businesses"} (${activity.active.length})',
                            ),
                          ),
                          SliverList.builder(
                            itemCount: activity.active.length,
                            itemBuilder: (_, index) => OperatorBusinessCard(
                              grants: activity.active[index],
                            ),
                          ),
                        ],
                        if (showOwned && !hiring && !shopsOnly)
                          const SliverFillRemaining(
                            hasScrollBody: false,
                            child: Center(child: AddMoreBusinesses()),
                          ),
                      ]
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: !hiring && !waiting
          ? SafeArea(
              top: false,
              child: Center(
                heightFactor: 1,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 680),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _addBusiness,
                    icon: const Icon(Icons.add_rounded, size: 26),
                    label: const Text('Add Business'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 52),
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
  const _BusinessHero();

  @override
  Widget build(BuildContext context) {
    final green = businessAccent(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 16, 12),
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
                  height: 76,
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
  const _BusinessCard(
      {super.key, required this.business, required this.hiringOnly});

  final Business business;
  final bool hiringOnly;
  bool get _verified => business.status == 'VERIFIED';
  bool get _isHiring => business.type == 'HIRING';
  bool get _hiringUnavailable => _isHiring && !business.hiringEnabled;
  bool get _hallLocked => business.offersHall && !_verified;
  bool get _serviceLocked =>
      business.type == 'SERVICE' &&
      (_offers('CATERING') || _offers('DECORATION') || _offers('MAKEUP')) &&
      !_verified;
  bool _offers(String service) =>
      business.serviceType == service ||
      business.eventServices.contains(service);

  (IconData, String) get _identity =>
      switch ((business.type, business.serviceType)) {
        ('HIRING', _) => (Icons.handshake_outlined, 'For Hire'),
        ('RENTAL', _) => (Icons.inventory_2_outlined, 'Rental Business'),
        ('SHOP', _) => (
            Icons.storefront_outlined,
            shopCategoryLabel(
                business.shopCategory ?? business.specialty ?? 'Shop')
          ),
        (_, 'HALL') => (Icons.account_balance_outlined, 'Marriage Hall'),
        (_, 'CATERING') => (Icons.restaurant_outlined, 'Catering Service'),
        (_, 'PHOTOGRAPHY') => (Icons.camera_alt_outlined, 'Photography Studio'),
        (_, 'DECORATION') => (Icons.celebration_outlined, 'Decoration Service'),
        ('SERVICE', _) when _offers('MAKEUP') =>
          (Icons.brush_outlined, 'Makeup & Beauty Service'),
        _ => (Icons.event_available_outlined, 'Event Service'),
      };

  _Action _action(IconData icon, String label, VoidCallback run,
          {int count = 0}) =>
      (icon: icon, label: label, run: run, count: count);

  Future<void> _open(BuildContext context, WidgetRef ref, Widget page,
      {bool hiring = false}) async {
    await Navigator.push<Object?>(
      context,
      MaterialPageRoute<Object?>(
          builder: (_) => AccessGuard(
              scope: hiring ? 'hire_service' : 'business',
              child: BusinessWorkspace(
                  builder: (_) =>
                      hiring ? page : HallAccessScreen.guard(business, page)))),
    );
    if (context.mounted) {
      ref.invalidate(
          hiringOnly ? hiringBusinessesProvider : myBusinessesProvider);
    }
  }

  Widget _summary(BuildContext context, List<_Action> menu) {
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final largeText = scale > 1.3;
    final (icon, subtitle) = _identity;
    final address = business.address?.trim() ?? '';
    final specialty = RentalTrack.fromName(business.rentalTrack)?.label ??
        business.specialty?.trim() ?? '';
    final status = _StatusChip(
      status: switch ((business.type, business.status)) {
        ('SHOP', 'PENDING') => 'PENDING_VERIFICATION',
        ('HIRING', 'PENDING') => 'UNDER_REVIEW',
        _ => business.status,
      },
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
            maxLines: largeText ? null : 2,
            overflow: largeText ? TextOverflow.visible : TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          )),
        ],
      ),
    );
    final heading = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(business.name,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w900, height: 1.16)),
              const SizedBox(height: 3),
              Text(subtitle,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
              if (specialty.isNotEmpty &&
                  (business.type == 'SERVICE' || business.type == 'RENTAL'))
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
    );
    return LayoutBuilder(builder: (context, constraints) {
      // Keep the address alongside the photo when it has enough room.
      final inline = !hiringOnly && constraints.maxWidth >= 74 + 216 * scale;
      final stackMetadata = business.type == 'SHOP'
          ? constraints.maxWidth - (inline ? 74 : 0) < 360 * scale
          : !inline && constraints.maxWidth < 300 * scale;
      final metadata = address.isEmpty
          ? status
          : stackMetadata
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [status, location],
                )
              : Row(
                  spacing: 8,
                  children: [status, Expanded(child: location)],
                );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: hiringOnly ? 10 : 6,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: hiringOnly ? 11 : 10,
            children: [
              BusinessThumbnail(
                coverImageUrl: hiringOnly ? null : business.coverImageUrl,
                shopCategory:
                    business.type == 'SHOP' ? business.shopCategory : null,
                icon: icon,
                size: inline ? 64 : 54,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [heading, if (inline) metadata],
                ),
              ),
            ],
          ),
          if (!inline) metadata,
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (actions, menu) = _actions(context, ref);
    final green = businessAccent(context);
    final note = hiringReviewNote(business.hiringProfile);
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
            _summary(context, menu),
            if (business.type == 'SHOP') ...[
              if (business.description?.trim().isNotEmpty == true) ...[
                const SizedBox(height: 8),
                Text(business.description!.trim()),
              ],
              if (business.status == 'PENDING') ...[
                const SizedBox(height: 8),
                const Text('Application submitted · awaiting verification.'),
              ],
            ],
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
            ] else if (business.type == 'RENTAL' && business.status == 'PENDING') ...[
              const SizedBox(height: 12),
              const Text('Your rental business is under review. Your dashboard will open after verification.'),
            ] else if (_serviceLocked) ...[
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
            if (!_hallLocked &&
                (business.status == 'REJECTED' ||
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
              SizedBox(height: hiringOnly ? 14 : 8),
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
    if (_hallLocked || _serviceLocked || _hiringUnavailable) {
      return (const [], const []);
    }
    void open(Widget page) => _open(context, ref, page);
    void hire(Widget page) => _open(context, ref, page, hiring: true);
    final operators = _action(Icons.group_outlined, 'Operators',
        () => open(BusinessOperatorsScreen(business: business)));
    final menu = <_Action>[
      if (_verified && !hiringOnly) ...[
        if (business.type == 'SERVICE')
          _action(Icons.workspace_premium_outlined, 'Service plans',
              () => open(ServiceSubscriptionScreen(business: business)))
        else if (business.type != 'SHOP')
          _action(Icons.workspace_premium_outlined, 'Plans & billing',
              () => open(PlatformPlansScreen(family: business.type))),
        _action(
          Icons.swap_horiz_rounded,
          'Transfer ownership',
          () => open(BusinessTransferScreen(business: business)),
        ),
      ],
    ];
    final primaryDecoration = business.type == 'SERVICE' &&
        business.serviceType == 'DECORATION';
    final primaryPhoto = business.type == 'SERVICE' &&
        (business.serviceType == 'PHOTOGRAPHY' ||
            (business.serviceType == null &&
                business.eventServices.length == 1 && _offers('PHOTOGRAPHY')));
    final primaryMakeup = business.type == 'SERVICE' &&
        (business.serviceType == null || business.serviceType == 'MAKEUP') &&
        _offers('MAKEUP') && !business.offersHall;
    final manage = _action(Icons.settings_outlined, 'Manage', () {
      if (primaryPhoto) {
        open(PhotographyDashboard(business: business));
      } else if (primaryMakeup) {
        open(MakeupDashboard(business: business));
      } else if (primaryDecoration) {
        open(DecorationDashboard(business: business));
      } else {
        _showMenu(context, menu);
      }
    });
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
        if (!_verified) {
          return ([
            if (business.status == 'REJECTED' || business.status == 'NEEDS_CHANGES')
              _action(Icons.edit_outlined, 'Correct details', () => open(
                ListBusinessDetailsScreen(type: BusinessType.rental, existing: business))),
          ], const []);
        }
        menu.add(operators);
        return (
          [
            _action(Icons.grid_view_outlined, 'Dashboard',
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
        final dashboard = _action(Icons.dashboard_outlined, 'Dashboard',
            () => open(ShopOwnerDashboard(business: business)));
        return (
          [
            _action(Icons.workspace_premium_outlined, 'Plans',
                () => open(ShopSubscriptionScreen(business: business))),
            operators,
            dashboard,
          ],
          [
            dashboard,
            _action(Icons.storefront_outlined, 'Business Profile',
                () => open(ShopProfileScreen(business: business))),
            _action(Icons.photo_library_outlined, 'Shop gallery',
                () => open(ShopGalleryScreen(business: business))),
            ...menu,
          ]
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
      if (_offers('MAKEUP') && !primaryMakeup)
        _action(Icons.brush_outlined, 'Makeup & Beauty dashboard',
            () => open(MakeupDashboard(business: business))),
      if (_offers('PHOTOGRAPHY') && !primaryPhoto)
        _action(Icons.camera_alt_outlined, 'Photography dashboard',
            () => open(PhotographyDashboard(business: business))),
      if (primaryPhoto && business.eventServices.any((s) => s != 'PHOTOGRAPHY'))
        _action(Icons.event_note_outlined, 'All event requests',
            () => open(EventPlansScreen(business: business))),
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
          _action(
              Icons.map_outlined,
              switch (service) {
                'CATERING' => 'Catering service areas',
                'DECORATION' => 'Decoration service areas',
                _ => 'Photography service areas',
              },
              () => open(ServiceAreasFlowScreen(
                  business: business, service: service))),
          if (service == 'DECORATION' && !primaryDecoration)
            _action(Icons.celebration_outlined, 'Decoration dashboard',
                () => open(DecorationDashboard(business: business))),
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
            () => open(primaryMakeup
                ? MakeupRequests(business: business)
                : primaryPhoto
                    ? PhotographyBookingsScreen(business: business)
                    : EventPlansScreen(business: business)),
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
      if (halls.length > 1 && halls.any((h) => h['packageSaved'] == true)) {
        await _open(context, ref, HallCalendarScreen.all(business: business));
        return;
      }
      if (halls.length > 1) {
        await _open(context, ref, HallEntry(business: business));
        return;
      }
      final hall = halls.single;
      final id = hall['id'];
      if (id is! String || id.isEmpty) return;
      if (hall['packageSaved'] != true) {
        await _open(
            context, ref, HallManageScreen(business: business, hallId: id));
        return;
      }
      await _open(context, ref,
          HallCalendarScreen(business: business, hallId: id));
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
      if (_offers('DECORATION')) 'DECORATION',
      if (_offers('MAKEUP')) 'MAKEUP',
    ];
    if (services.isEmpty) {
      if (!await allowServiceFeature(context, ref, business, ServiceFeature.offlineCalendar) ||
          !context.mounted) {
        return;
      }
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
                    title: Text(switch (entry) {
                      'CATERING' => 'Catering calendar',
                      'DECORATION' => 'Decoration calendar',
                      'MAKEUP' => 'Makeup & Beauty calendar',
                      _ => 'Photography calendar',
                    }),
                    onTap: () => Navigator.pop(context, entry)),
            ]),
          );
    if (!context.mounted || service == null) return;
    await _open(
        context,
        ref,
        ServiceCalendarGate(
          business: business,
          child: switch (service) {
            'MAKEUP' => MakeupCalendarScreen(business: business),
            'CATERING' => CateringOwnerCalendarScreen(business: business),
            'PHOTOGRAPHY' => studioCalendarPage(business),
            _ => PhotographyOwnerCalendarScreen(
                business: business, service: service),
          },
        ));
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
    } catch (error) {
      if (context.mounted && await handleServiceRestriction(context, ref, biz, error)) return;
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
    } catch (error) {
      if (context.mounted && await handleServiceRestriction(context, ref, biz, error)) return;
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
      'PENDING_VERIFICATION' =>
        (amber, Icons.schedule_rounded, 'Pending verification'),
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
