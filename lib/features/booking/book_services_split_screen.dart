import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/advertisement_repository.dart';
import '../../theme.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../events/event_plan_create_screen.dart';
import '../events/event_plans_screen.dart';
import '../events/event_service_browser.dart';
import '../events/event_service_art.dart';
import '../events/hall_customer_search_screen.dart';
import '../events/hall_customer_ui.dart';
import '../../repositories/events_repository.dart';
import '../../shared/widgets/dribbble_background.dart';
import '../../shared/widgets/gx_action_grid.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../home/advertisement_card.dart';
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

class BookServicesSplitScreen extends StatelessWidget {
  const BookServicesSplitScreen(
      {super.key, this.initialEventType, this.initialService});

  /// Optional event-type label (e.g. 'Wedding') to pre-select — used by the
  /// home screen's Popular Events strip.
  final String? initialEventType;
  final String? initialService;

  @override
  Widget build(BuildContext context) {
    if (initialService == 'Hall') return _hallSearch(initialEventType);
    // Popular Events and non-hall package shortcuts already carry a selection.
    if (initialEventType != null || initialService != null) {
      return _EventPlanner(
          initialEventType: initialEventType, initialService: initialService);
    }
    return const HallPage(
      title: 'Plan an Event',
      actions: [HallBookingsButton()],
      body: _EventHub(),
    );
  }
}

HallCustomerSearchScreen _hallSearch(String? eventType) =>
    HallCustomerSearchScreen(
      eventType: eventType ?? 'Baptism',
      date: DateTime.now().add(const Duration(days: 7)),
      guests: 200,
    );

class _EventHub extends StatelessWidget {
  const _EventHub();

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.fromLTRB(15, 18, 15, 25),
        children: [
          Text('Event services',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontSize: 23,
                  letterSpacing: -.5,
                  fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text('Choose a service for your next event.',
              style: TextStyle(color: hallMuted, fontSize: 13)),
          const SizedBox(height: 16),
          const _FindHallCard(),
          const SizedBox(height: 16),
          const GxActionGrid(gap: 12, children: [
            _ServiceCard(_Service.catering),
            _ServiceCard(_Service.photography),
            _ServiceCard(_Service.decoration),
            _ServiceCard(_Service.makeup),
          ]),
          const SizedBox(height: 20),
          Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text('Rental services',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontSize: 19, fontWeight: FontWeight.bold)),
                const Text('Coming soon',
                    style: TextStyle(
                        color: hallMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600)),
              ]),
          const SizedBox(height: 10),
          const HallPanel(
              padding: EdgeInsets.zero,
              child: Column(children: [
                _ServiceCard(_Service.equipment),
                Divider(height: 1),
                _ServiceCard(_Service.transport),
              ])),
          Consumer(builder: (context, ref, _) {
            // Only display an actual, current campaign for this audience.
            final ad = ref.watch(homeAdvertisementsProvider).firstOrNull;
            if (ad == null) return const SizedBox.shrink();
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 20),
                  Text('Advertisements',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontSize: 19, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 10),
                  AdvertisementCard(
                      key: ValueKey(ad.viewId),
                      ad: ad,
                      events: ref.watch(advertisementEventsProvider)),
                ]);
          }),
          const SizedBox(height: 14),
          TextButton.icon(
            onPressed: () => Navigator.push(context,
                MaterialPageRoute<void>(builder: (_) => const _EventPlanner())),
            icon: const Icon(Icons.checklist_rounded),
            label: const Text('Plan multiple services'),
          ),
        ],
      );
}

class _FindHallCard extends StatelessWidget {
  const _FindHallCard();

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF075C32);
    final white = context.gx.onAccent;
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 370;
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 21;
    final copy = Padding(
      padding: EdgeInsets.fromLTRB(compact ? 13 : 16, 15, 9, 15),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 7,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                  color: white.withValues(alpha: .1),
                  border: Border.all(color: white.withValues(alpha: .16)),
                  borderRadius: BorderRadius.circular(9)),
              child:
                  Icon(Icons.account_balance_outlined, color: white, size: 21),
            ),
            Text('Halls & Convention Centres',
                style: TextStyle(
                    color: white,
                    fontSize: compact ? 17 : 19,
                    height: 1.16,
                    letterSpacing: -.4,
                    fontWeight: FontWeight.w700)),
            Text('Auditoriums, banquet halls & outdoor venues',
                style: TextStyle(
                    color: white.withValues(alpha: .9),
                    fontSize: 12,
                    height: 1.35)),
            Container(
              margin: const EdgeInsets.only(top: 5),
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
              decoration: BoxDecoration(
                  color: white, borderRadius: BorderRadius.circular(9)),
              child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    Flexible(
                        child: Text('Find a hall',
                            style: TextStyle(
                                color: green,
                                fontSize: 12,
                                fontWeight: FontWeight.w800))),
                    Icon(Icons.chevron_right_rounded, color: green, size: 16),
                  ]),
            ),
          ]),
    );
    const photo = EventServiceArt('hall');
    return Material(
      color: green,
      elevation: 4,
      shadowColor: green.withValues(alpha: .25),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(context,
            MaterialPageRoute<void>(builder: (_) => _hallSearch(null))),
        child: largeText
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const SizedBox(height: 128, child: photo),
                copy,
              ])
            : IntrinsicHeight(
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                    Expanded(flex: 58, child: copy),
                    const Expanded(
                        flex: 42, child: SizedBox(height: 174, child: photo)),
                  ])),
      ),
    );
  }
}

enum _Service {
  catering('Catering', 'Menus & food service', 'catering',
      ['Event menus', 'Buffet & table service', 'Guest-based packages']),
  photography('Photography', 'Photo & video', 'photography', [
    'Wedding photography',
    'Event videography',
    'Portrait & album packages'
  ]),
  decoration('Decoration', 'Stages & floral décor', 'decoration', [
    'Stage & venue decoration',
    'Floral arrangements',
    'Lighting & event themes'
  ]),
  makeup('Makeup & Beauty', 'Bridal & event styling', 'makeup',
      ['Bridal makeup', 'Hair styling', 'Event grooming']),
  equipment('Event equipment', 'Chairs, tents, lighting & sound', 'rental',
      ['Chairs & tables', 'Tents & stages', 'Lights & sound systems']),
  transport('Event transport', 'Cars & traveller rentals', null,
      ['Wedding cars', 'Guest transport', 'Traveller rentals']);

  const _Service(this.title, this.subtitle, this.art, this.items);
  final String title, subtitle;
  final String? art;
  final List<String> items;

  Widget image(BuildContext context, {double size = 30}) => art != null
      ? EventServiceArt(art!)
      : ColoredBox(
          color: context.gx.card2,
          child: Icon(Icons.directions_car_outlined,
              size: size, color: context.gxAccentInk));
}

class _ServiceCard extends StatelessWidget {
  const _ServiceCard(this.service);
  final _Service service;

  @override
  Widget build(BuildContext context) {
    void open() => Navigator.push(context,
        MaterialPageRoute<void>(builder: (_) => _ServicePreview(service)));
    final title = Text(service.title,
        style: const TextStyle(
            fontSize: 15,
            height: 1.25,
            fontWeight: FontWeight.w700,
            letterSpacing: -.15));
    final subtitle = Text(service.subtitle,
        style: const TextStyle(fontSize: 12, height: 1.32, color: hallMuted));
    if (service == _Service.equipment || service == _Service.transport) {
      return InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(spacing: 12, children: [
              ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox.square(
                      dimension: 60, child: service.image(context))),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 5,
                      children: [title, subtitle])),
              Icon(Icons.chevron_right_rounded,
                  size: 20, color: context.gxAccentInk),
            ]),
          ));
    }
    return HallPanel(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: open,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: 99, child: service.image(context)),
          Padding(
            padding: const EdgeInsets.all(11),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  title,
                  subtitle,
                  Row(children: [
                    const Expanded(
                        child: Text('Coming soon',
                            style: TextStyle(
                                color: hallMuted,
                                fontSize: 10,
                                fontWeight: FontWeight.w600))),
                    Icon(Icons.chevron_right_rounded,
                        size: 16, color: context.gxAccentInk),
                  ]),
                ]),
          ),
        ]),
      ),
    );
  }
}

class _ServicePreview extends StatelessWidget {
  const _ServicePreview(this.service);
  final _Service service;

  @override
  Widget build(BuildContext context) => HallPage(
        title: service.title,
        body: Builder(
            builder: (context) =>
                ListView(padding: const EdgeInsets.all(16), children: [
                  ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(
                          height: service.art == null ? 145 : 215,
                          child: service.image(context, size: 68))),
                  const SizedBox(height: 16),
                  const Align(
                      alignment: Alignment.centerLeft,
                      child: HallBadge('Coming soon', muted: true)),
                  Text(service.title,
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  Text(service.subtitle,
                      style: const TextStyle(color: hallMuted)),
                  const SizedBox(height: 16),
                  HallPanel(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 10,
                          children: [
                        Text('Services planned',
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold)),
                        for (final item in service.items)
                          Row(spacing: 10, children: [
                            Icon(Icons.check_rounded,
                                size: 18, color: context.gxAccentInk),
                            Expanded(child: Text(item)),
                          ]),
                      ])),
                  const SizedBox(height: 16),
                  const Text(
                      'This category is a preview. Search, provider selection and booking will be added in its dedicated workflow.',
                      style: TextStyle(color: hallMuted)),
                ])),
        footer: HallFooter(
          onPressed: () => Navigator.pop(context),
          label: 'Back to event services',
        ),
      );
}

class _EventPlanner extends StatefulWidget {
  const _EventPlanner({this.initialEventType, this.initialService});
  final String? initialEventType;
  final String? initialService;

  @override
  State<_EventPlanner> createState() => _EventPlannerState();
}

class _EventPlannerState extends State<_EventPlanner> {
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
        builder: (_) => const [
          'HALL',
          'PHOTOGRAPHY',
          'CATERING',
          'DECORATION',
          'MAKEUP'
        ].contains(service)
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
