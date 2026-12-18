import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../theme.dart';
import '../../shared/widgets/access_guard.dart';
import '../../services/location_service.dart';
import '../../services/journey_tracker.dart';
import '../../services/location_bootstrap.dart';
import '../../repositories/auth_repository.dart'; // currentUserProvider
import '../booking/book_services_split_screen.dart';
import 'home_location_picker_screen.dart';
import '../jobs/find_job_module.dart';
import '../business/business_unit_dashboard.dart';
import '../../shared/widgets/dribbble_background.dart';
import '../../shared/widgets/gx_action_grid.dart';
import '../../shared/widgets/gx_pressable.dart';
import 'home_sections.dart';
import 'todays_offers_screen.dart';
import '../jobs/register_pro_screen.dart';
import '../worker/go_live_screen.dart';
import '../booking/instant_help_screen.dart';
import '../rentals/rentals_catalog_screen.dart';
import 'active_booking_card.dart';
import '../../core/main_tab_provider.dart';
import '../../shared/widgets/gx_profile_avatar.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: context.gx.bg,
      body: DribbbleBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 48),
            children: [
              _locationBar(context, ref),
              const ActiveBookingCard(),
              _browseHelp(context),
              _servicesQuad(context, ref),
              _businessButton(context),
              _secRow(context, "Today's Offers",
                  onTap: () => _go(context, const TodaysOffersScreen())),
              const DealsStrip(),
              const EventPackagesStrip(),
              _secRow(context, 'Popular Events',
                  onTap: () => _go(context, const BookServicesSplitScreen())),
              const PopularEventsStrip(),
              const CollegeBanner(),
            ],
          ),
        ),
      ),
    );
  }

  void _go(BuildContext context, Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  Widget _locationBar(BuildContext context, WidgetRef ref) {
    final address = ref.watch(currentAddressProvider);
    final user = ref.watch(currentUserProvider).value;
    final location = Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _pickLocation(context, ref),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
            Icon(Icons.location_on_rounded,
                color: context.gxAccentInk, size: 18),
            const SizedBox(width: 5),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(address,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14,
                          height: 1.25,
                          fontWeight: FontWeight.w800,
                          color: context.gx.ink)),
                  Text('Change location',
                      style:
                          TextStyle(fontSize: 12, color: context.gxMutedInk)),
                ],
              ),
            ),
            Icon(Icons.expand_more_rounded,
                size: 18, color: context.gxMutedInk),
          ]),
        ),
      ),
    );
    final stack = MediaQuery.sizeOf(context).width < 350 ||
        MediaQuery.textScalerOf(context).scale(14) > 17;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 10, 10),
      child: Column(children: [
        Row(children: [
          // Keep the brand mark at its designed size like the avatar.
          ShaderMask(
            shaderCallback: (bounds) =>
                const LinearGradient(colors: GixbeeTheme.brandGradient)
                    .createShader(bounds),
            child: const Text.rich(
              TextSpan(text: 'gixbee', children: [
                TextSpan(text: '®', style: TextStyle(fontSize: 11)),
              ]),
              semanticsLabel: 'Gixbee',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w900,
                letterSpacing: -1,
                color: Colors.white,
              ),
            ),
          ),
          if (stack)
            const Spacer()
          else ...[
            Container(
                width: 1,
                height: 28,
                margin: const EdgeInsets.symmetric(horizontal: 12),
                color: context.gx.border),
            Expanded(child: location),
          ],
          IconButton(
            tooltip: 'Open profile',
            onPressed: () => ref.read(mainTabIndexProvider.notifier).state = 3,
            padding: const EdgeInsets.all(6),
            icon: GxProfileAvatar(
              name: user?.name ?? 'G',
              imageUrl: user?.avatar,
              size: 36,
              fontSize: 14,
              colors: context.gxActionGradient,
            ),
          ),
        ]),
        if (stack) location,
      ]),
    );
  }

  Future<void> _pickLocation(BuildContext context, WidgetRef ref) async {
    final location = await Navigator.push<HomePickedLocation>(
      context,
      MaterialPageRoute(builder: (_) => const HomeLocationPickerScreen()),
    );
    if (context.mounted && location != null) {
      // Preserve both the service city and the geographic master place.
      await applyLocation(
        ref,
        address: location.address,
        lat: location.lat,
        lng: location.lng,
        city: location.city,
        locationId: location.locationId,
      );
    }
  }

  Widget _browseHelp(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Semantics(
        button: true,
        child: GxPressable(
          onTap: () => _go(context, const AccessGuard(
              scope: 'instant_help', child: InstantHelpScreen())),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: context.gxActionGradient),
              borderRadius: BorderRadius.circular(16),
            ),
            padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
            child: Row(children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: context.gx.onAccent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(9),
                  child: Icon(Icons.bolt_rounded, color: context.gx.onAccent),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Browse Instant Help',
                          style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 17,
                              color: context.gx.onAccent)),
                      const SizedBox(height: 2),
                      Text('Request a local professional',
                          style: TextStyle(
                              fontSize: 12, color: context.gx.onAccent)),
                    ]),
              ),
              Icon(Icons.arrow_forward_rounded,
                  color: context.gx.onAccent, size: 21),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _servicesQuad(BuildContext context, WidgetRef ref) {
    final cards = <_QuadData>[
      _QuadData(
        title: 'Find a Job',
        tag: 'Full-time & gigs',
        icon: Icons.work_outline_rounded,
        accent: context.gxSuccessInk,
        onTap: () => _go(context, const AccessGuard(
            scope: 'find_job', child: FindJobModule())),
      ),
      _QuadData(
        title: 'Earn Hourly',
        tag: 'Local hourly work',
        icon: Icons.schedule_rounded,
        accent: context.gxWarningInk,
        // Registered pros go straight to the Go Live dashboard; only new
        // users see the onboarding wizard. Without this, every login forced
        // the full register + verify flow again (hasWorkerProfile fix pairs
        // with this on the backend).
        onTap: () {
          if (!allowModuleAccess(context, ref, 'earn_hourly')) return;
          ref.read(journeyTrackerProvider).track('earn_hourly', 'entered');
          final user = ref.read(currentUserProvider).value;
          _go(
            context,
            AccessGuard(
              scope: 'earn_hourly',
              child: (user?.isWorker ?? false)
                  ? const GoLiveScreen()
                  : const RegisterProScreen(),
            ),
          );
        },
      ),
      _QuadData(
        title: 'Plan an Event',
        tag: 'Venues, catering & more',
        icon: Icons.calendar_month_rounded,
        accent: GixbeeTheme.accentPink,
        onTap: () => _go(context, const BookServicesSplitScreen()),
      ),
      _QuadData(
        title: 'Rentals',
        tag: 'Tools, gear & supplies',
        icon: Icons.handyman_rounded,
        accent: context.gxInfoInk,
        onTap: () => _go(context, const RentalsCatalogScreen()),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: GxActionGrid(children: [
        for (final c in cards) _quadCard(context, c),
      ]),
    );
  }

  Widget _quadCard(BuildContext context, _QuadData d) {
    return Semantics(
      button: true,
      child: GxPressable(
        onTap: d.onTap,
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: context.gx.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.gx.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: d.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(d.icon, color: d.accent, size: 21),
              ),
              const SizedBox(height: 12),
              Text(d.title,
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                      color: context.gx.ink)),
              const SizedBox(height: 4),
              Text(d.tag,
                  style: TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      fontWeight: FontWeight.w500,
                      color: context.gxMutedInk)),
            ],
          ),
        ),
      ),
    );
  }

  // ── Gixbee for Business ──────────────────────────────────────────────────
  Widget _businessButton(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 9),
      child: GxPressable(
        onTap: () => _go(context, const AccessGuard(
            scope: 'business', child: BusinessUnitDashboard())),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            color: context.gx.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.gx.border),
          ),
          child: Semantics(
            button: true,
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: context.gxAccentInk.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(Icons.storefront_rounded,
                      color: context.gxAccentInk, size: 19),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Gixbee for Business',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: context.gx.ink)),
                      const SizedBox(height: 2),
                      Text('List a shop or hire staff',
                          style: TextStyle(
                              fontSize: 12, color: context.gxMutedInk)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded,
                    color: context.gxMutedInk, size: 22),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _secRow(BuildContext context, String title,
      {required VoidCallback onTap}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 10, 4),
      child: Row(children: [
        Expanded(
          child: Semantics(
              header: true,
              child: Text(title,
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: context.gx.ink))),
        ),
        TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
              foregroundColor: context.gxAccentInk,
              padding: const EdgeInsets.symmetric(horizontal: 8)),
          child: Text('View all',
              semanticsLabel: 'View all $title',
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }
}

class _QuadData {
  final String title;
  final String tag;
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;

  _QuadData({
    required this.title,
    required this.tag,
    required this.icon,
    required this.accent,
    required this.onTap,
  });
}
