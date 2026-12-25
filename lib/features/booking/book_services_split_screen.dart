import 'package:flutter/material.dart';
import '../../theme.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../events/event_plan_create_screen.dart';
import '../events/event_plans_screen.dart';
import '../events/event_service_browser.dart';
import '../../repositories/events_repository.dart';
import '../../shared/widgets/dribbble_background.dart';
import '../../shared/widgets/gx_action_grid.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../home/offer_categories.dart';
import '../home/shop_directory_screen.dart';
import '../home/todays_offers_screen.dart';

/// Both the Home shortcuts and the event form must offer the same choices.
const eventTypes = [
  (label: 'Wedding', icon: Icons.favorite_rounded),
  (label: 'Birthday', icon: Icons.cake_rounded),
  (label: 'Corporate', icon: Icons.business_center_rounded),
  (label: 'Housewarming', icon: Icons.home_rounded),
  (label: 'Engagement', icon: Icons.diamond_rounded),
  (label: 'Baptism', icon: Icons.water_drop_outlined),
  (label: 'Memorial', icon: Icons.local_florist_outlined),
  (label: 'Other', icon: Icons.celebration_rounded),
];

class BookServicesSplitScreen extends StatefulWidget {
  const BookServicesSplitScreen(
      {super.key, this.initialEventType, this.initialService});

  /// Optional event-type label (e.g. 'Wedding') to pre-select — used by the
  /// home screen's Popular Events strip.
  final String? initialEventType;
  final String? initialService;

  @override
  State<BookServicesSplitScreen> createState() =>
      _BookServicesSplitScreenState();
}

class _BookServicesSplitScreenState extends State<BookServicesSplitScreen> {
  int _eventTypeIndex = 0;

  @override
  void initState() {
    super.initState();
    final service = widget.initialService;
    if (service != null && _services.any((s) => s.label == service)) {
      _selectedServices.add(service);
    }
    final initial = widget.initialEventType;
    if (initial != null) {
      final i = eventTypes.indexWhere((e) => e.label == initial);
      if (i >= 0) _eventTypeIndex = i;
    }
  }

  final Set<String> _selectedServices = {};
  DateTime? _eventDate;
  int _guests = 100;

  static const _services = [
    (
      label: 'Hall',
      icon: Icons.location_city_rounded,
      color: Color(0xFF8B5CF6)
    ),
    (
      label: 'Catering',
      icon: Icons.restaurant_rounded,
      color: Color(0xFFFF8C00)
    ),
    (
      label: 'Decor',
      icon: Icons.auto_awesome_rounded,
      color: Color(0xFFEC4899)
    ),
    (
      label: 'Photography',
      icon: Icons.photo_camera_rounded,
      color: Color(0xFF3B82F6)
    ),
    (
      label: 'Music / DJ',
      icon: Icons.music_note_rounded,
      color: Color(0xFF10B981)
    ),
    (label: 'Makeup', icon: Icons.brush_rounded, color: Color(0xFFF59E0B)),
    (
      label: 'Mehendi',
      icon: Icons.front_hand_rounded,
      color: Color(0xFFE8173A)
    ),
    (label: 'Invitations', icon: Icons.mail_rounded, color: Color(0xFF6366F1)),
  ];

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showGxCalendar(
      context,
      title: 'Event date',
      initialDate: _eventDate ?? now.add(const Duration(days: 7)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
      accent: GixbeeTheme.accentPink,
      accentGradient: const [GixbeeTheme.accentPink, Color(0xFFBE185D)],
    );
    if (picked != null) setState(() => _eventDate = picked);
  }

  void _findPros() {
    if (_selectedServices.isEmpty) {
      showGxSnack(context, 'Select at least one service to continue');
      return;
    }
    if (_eventDate == null) {
      showGxSnack(context, 'Choose your event date');
      return;
    }
    final services = eventServices.entries
        .where((entry) => _selectedServices.contains(entry.value))
        .map((entry) => entry.key)
        .toList();
    final service = services.singleOrNull;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            const ['HALL', 'PHOTOGRAPHY', 'CATERING', 'DECORATION', 'MAKEUP']
                .contains(service)
                ? EventServiceBrowser(
                    service: service!,
                    eventType: eventTypes[_eventTypeIndex].label,
                    date: _eventDate!,
                    guests: _guests,
                  )
                : EventPlanCreateScreen(
                    eventType: eventTypes[_eventTypeIndex].label,
                    date: _eventDate!,
                    guests: _guests,
                    services: services,
                  ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.gx.bg,
      body: DribbbleBackground(
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: _hero(context)),
                    SliverToBoxAdapter(
                        child: _sectionTitle(context, 'Event type')),
                    SliverToBoxAdapter(child: _eventTypeChips(context)),
                    SliverToBoxAdapter(
                        child: _sectionTitle(context, 'Services you need')),
                    SliverToBoxAdapter(child: _serviceGrid(context)),
                    SliverToBoxAdapter(
                        child: _sectionTitle(context, 'Event details')),
                    SliverToBoxAdapter(child: _detailsCard(context)),
                    SliverToBoxAdapter(
                        child: _sectionTitle(context, 'Shops & services')),
                    SliverToBoxAdapter(child: _shopGrid(context)),
                    const SliverToBoxAdapter(child: SizedBox(height: 16)),
                  ],
                ),
              ),
              _bottomCta(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _shopGrid(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(spacing: 8, children: [
        for (final category in offerCategories)
          ActionChip(
            label: Text(category.id),
            backgroundColor: context.gx.card,
            onPressed: () {
              final screen = category.isDirectory
                  ? ShopDirectoryScreen(category: category)
                  : TodaysOffersScreen(initialCategory: category.id);
              Navigator.push(
                  context, MaterialPageRoute(builder: (_) => screen));
            },
          ),
      ]),
    );
  }

  Widget _hero(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 12, 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const BackButton(),
          Flexible(
              child: TextButton.icon(
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const EventPlansScreen())),
            icon: const Icon(Icons.calendar_month_outlined, size: 20),
            label: const Text('My events'),
          )),
        ]),
        Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Text('Plan an Event',
              style: TextStyle(
                  color: context.gx.ink,
                  fontSize: 24,
                  fontWeight: FontWeight.w900)),
        ),
      ]),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
      child: Semantics(
          header: true,
          child: Text(title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ))),
    );
  }

  Widget _eventTypeChips(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(spacing: 8, runSpacing: 4, children: [
        for (int i = 0; i < eventTypes.length; i++)
          ChoiceChip(
            selected: _eventTypeIndex == i,
            showCheckmark: false,
            avatar: Icon(
                _eventTypeIndex == i ? Icons.check : eventTypes[i].icon,
                size: 16,
                color: _eventTypeIndex == i
                    ? context.gxAccentInk
                    : context.gxMutedInk),
            label: Text(eventTypes[i].label),
            selectedColor: context.gxAccentInk.withValues(alpha: 0.12),
            labelStyle: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: _eventTypeIndex == i
                    ? context.gxAccentInk
                    : context.gx.ink),
            onSelected: (_) => setState(() => _eventTypeIndex = i),
          ),
      ]),
    );
  }

  Widget _serviceGrid(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GxActionGrid(
        minTileWidth: 120,
        maxColumns: 4,
        children: [
          for (final service in _services) _serviceCard(context, service)
        ],
      ),
    );
  }

  Widget _serviceCard(BuildContext context,
      ({String label, IconData icon, Color color}) service) {
    final selected = _selectedServices.contains(service.label);
    return Semantics(
      button: true,
      selected: selected,
      child: GxPressable(
        onTap: () => setState(() {
          if (selected) {
            _selectedServices.remove(service.label);
          } else {
            _selectedServices.add(service.label);
          }
        }),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            color: selected
                ? Color.alphaBlend(context.gxAccentInk.withValues(alpha: 0.08),
                    context.gx.card)
                : context.gx.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? context.gxAccentInk : context.gx.border,
              width: 1.5,
            ),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Stack(alignment: Alignment.center, children: [
              Center(child: Icon(service.icon, size: 23, color: service.color)),
              if (selected)
                Align(
                    alignment: Alignment.centerRight,
                    child: Icon(Icons.check_circle_rounded,
                        size: 18, color: context.gxAccentInk)),
            ]),
            const SizedBox(height: 7),
            Text(service.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: selected ? context.gxAccentInk : context.gx.ink)),
          ]),
        ),
      ),
    );
  }

  Widget _detailsCard(BuildContext context) {
    final date = _eventDate;
    return Card(
      color: context.gx.card,
      elevation: 0,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: context.gx.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        ListTile(
          onTap: _pickDate,
          leading:
              Icon(Icons.calendar_month_outlined, color: context.gxAccentInk),
          title: const Text('Event date'),
          subtitle: Text(
              date == null
                  ? 'Pick a date'
                  : MaterialLocalizations.of(context).formatFullDate(date),
              style: TextStyle(color: context.gxMutedInk)),
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
        Divider(height: 1, color: context.gx.border),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.groups_outlined, color: context.gxAccentInk),
                const SizedBox(width: 16),
                const Flexible(child: Text('Guests')),
              ]),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _stepBtn(Icons.remove_rounded, 'Fewer guests', -50),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('$_guests',
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w800)),
                ),
                _stepBtn(Icons.add_rounded, 'More guests', 50),
              ]),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _stepBtn(IconData icon, String label, int delta) {
    final next = (_guests + delta).clamp(10, 5000).toInt();
    return IconButton(
      tooltip: label,
      icon: Icon(icon),
      color: context.gxAccentInk,
      onPressed: next == _guests ? null : () => setState(() => _guests = next),
    );
  }

  Widget _bottomCta(BuildContext context) {
    final count = _selectedServices.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: FilledButton(
        onPressed: _findPros,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        child: Text(
            count == 0
                ? 'Review my event'
                : 'Review event · $count service${count == 1 ? '' : 's'} selected',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
      ),
    );
  }
}
