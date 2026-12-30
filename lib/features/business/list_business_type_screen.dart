import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../services/journey_tracker.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/module_route.dart';
import '../../theme.dart';
import '../home/offer_categories.dart';
import 'business_listing_page.dart';
import 'business_transfer_screen.dart';
import 'deleted_businesses_screen.dart';
import 'hiring_employer_type_screen.dart';
import 'list_business_details_screen.dart';
import 'shop_category_icon.dart';

/// Choose the business type before opening its listing form.
class ListBusinessTypeScreen extends ConsumerStatefulWidget {
  const ListBusinessTypeScreen({super.key, this.isEntry = false});

  /// The dashboard itself hosts the picker for first-time registrations.
  final bool isEntry;

  @override
  ConsumerState<ListBusinessTypeScreen> createState() =>
      _ListBusinessTypeScreenState();
}

class _ListBusinessTypeScreenState
    extends ConsumerState<ListBusinessTypeScreen> {
  BusinessType? _selectedType;

  Future<void> _proceed() async {
    final type = _selectedType;
    if (type == null) return;
    final created = await Navigator.push<bool>(
      context,
      ModuleRoute<bool>.business(
        builder: (_) => switch (type) {
          BusinessType.service => const _ServiceCategoryScreen(),
          BusinessType.hiring => const HiringEmployerTypeScreen(),
          BusinessType.shop => const _ShopCategoryScreen(),
          BusinessType.rental => const _RentalTrackScreen(),
        },
      ),
    );
    if (!mounted || created != true) return;
    if (widget.isEntry) {
      ref.invalidate(myBusinessesProvider);
    } else if (Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => BusinessListingPage(
        title: 'Add Business',
        physics: widget.isEntry ? const AlwaysScrollableScrollPhysics() : null,
        actionLabel: 'Continue',
        onContinue: _selectedType == null ? null : _proceed,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            const BusinessSectionHeading(
              icon: Icons.storefront_outlined,
              title: 'Choose your business type',
              subtitle: 'Select the closest match for your business.',
            ),
            for (final type in BusinessType.values)
              BusinessChoiceCard(
                icon: type.icon,
                title: type.title,
                subtitle: type.subtitle,
                isSelected: _selectedType == type,
                onTap: () {
                  if (_selectedType == type) return;
                  setState(() => _selectedType = type);
                  ref.read(journeyTrackerProvider).track(
                      'business', 'category_selected',
                      selection: type.name.toUpperCase());
                },
              ),
            if (widget.isEntry)
              TextButton.icon(
                icon: const Icon(Icons.swap_horiz_rounded),
                label: const Text('Ownership transfers'),
                onPressed: () => Navigator.push(
                    context,
                    ModuleRoute.business(
                        builder: (_) => const BusinessTransferScreen())),
              ),
            TextButton.icon(
              icon: const Icon(Icons.restore_from_trash_outlined),
              label: const Text('Deleted businesses'),
              onPressed: () => Navigator.push(
                  context,
                  ModuleRoute.business(
                      builder: (_) => const DeletedBusinessesScreen())),
            ),
          ],
        ),
      );
}

enum BusinessType {
  service(Icons.celebration_outlined, 'Service Business',
      'Event halls, catering, photography and other event services'),
  hiring(Icons.work_outline_rounded, 'Hiring Business',
      'Hire employees for your own business or organisation'),
  rental(Icons.car_rental_rounded, 'Rental Business',
      'Equipment, events, cars and traveller fleets'),
  shop(Icons.storefront_rounded, 'Shop',
      'Jewellery, clinics, gyms and local stores');

  const BusinessType(this.icon, this.title, this.subtitle);
  final IconData icon;
  final String title;
  final String subtitle;
}

enum RentalTrack {
  equipment(
    'Equipment & Event Rentals',
    'Generators, water pumps, pressure washers, sound systems, furniture, tools and coolers',
    Icons.construction_outlined,
    ['GST / Trade Licence', 'Owner ID & Yard Address Proof'],
  ),
  vehicle(
    'Car & Traveller Rentals',
    'Cars, SUVs, electric vehicles, Tempo Travellers, Urbania and tourist buses',
    Icons.directions_car_outlined,
    [
      'Tourist / Taxi Permit or Rent-a-Cab Licence',
      'Commercial RC & Insurance',
      'Owner ID & Office Address Proof'
    ],
  );

  const RentalTrack(this.label, this.subtitle, this.icon, this.documents);
  final String label;
  final String subtitle;
  final IconData icon;
  final List<String> documents;

  static RentalTrack? fromName(String? value) =>
      values.where((track) => track.name == value).firstOrNull;
}

class _RentalTrackScreen extends StatefulWidget {
  const _RentalTrackScreen();

  @override
  State<_RentalTrackScreen> createState() => _RentalTrackScreenState();
}

class _RentalTrackScreenState extends State<_RentalTrackScreen> {
  RentalTrack? _track;

  Future<void> _continue() async {
    final created = await Navigator.push<bool>(
      context,
      ModuleRoute<bool>.business(
        builder: (_) => ListBusinessDetailsScreen(
          type: BusinessType.rental,
          rentalTrack: _track,
        ),
      ),
    );
    if (mounted && created == true) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => BusinessListingPage(
        title: 'Rental Business',
        step: 'Step 2 of 3',
        actionLabel: 'Continue',
        onContinue: _track == null ? null : _continue,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            const BusinessSectionHeading(
              icon: Icons.category_outlined,
              title: 'Choose rental track',
              subtitle:
                  'Choose the categories for individual items later in your rental dashboard.',
            ),
            for (final track in RentalTrack.values)
              BusinessChoiceCard(
                icon: track.icon,
                title: track.label,
                subtitle: track.subtitle,
                isSelected: _track == track,
                onTap: () => setState(() => _track = track),
              ),
          ],
        ),
      );
}

enum ServiceCategory {
  hall(
      'Hall',
      'Convention centres, reception halls',
      Icons.account_balance_rounded,
      'St. Mary Convention Hall',
      'AC hall, parking, stage'),
  catering(
      'Catering',
      'Food service for events & functions',
      Icons.restaurant_rounded,
      'Green Leaf Catering',
      'Buffets, live counters, desserts'),
  photography(
      'Photography',
      'Wedding, events, portrait studios',
      Icons.camera_alt_rounded,
      'Focus Studio',
      'Portraits, candid photography, video'),
  decoration(
      'Decoration',
      'Wedding & event decoration services',
      Icons.auto_awesome_rounded,
      'Bloom Event Decor',
      'Floral arches, stage design, lighting'),
  makeup(
      'Makeup & Beauty Service',
      'Bridal makeup, beauty & grooming services',
      Icons.face_3_outlined,
      'Glow Beauty Studio',
      'Bridal makeup, hair styling, grooming');

  const ServiceCategory(this.label, this.subtitle, this.icon, this.nameExample,
      this.specialtiesExample);

  final String label;
  final String subtitle;
  final IconData icon;
  final String nameExample;
  final String specialtiesExample;

  String get id => name.toUpperCase();

  // MAKEUP is stored in eventServices only. The API's serviceType enum
  // supports the other four categories.
  String? get serviceType => this == makeup ? null : id;
}

class _ServiceCategoryScreen extends ConsumerStatefulWidget {
  const _ServiceCategoryScreen();

  @override
  ConsumerState<_ServiceCategoryScreen> createState() =>
      _ServiceCategoryScreenState();
}

class _ServiceCategoryScreenState
    extends ConsumerState<_ServiceCategoryScreen> {
  ServiceCategory? _selected;

  void _select(ServiceCategory category) {
    if (category == _selected) return;
    setState(() => _selected = category);
    ref
        .read(journeyTrackerProvider)
        .track('business', 'category_selected', selection: category.id);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    return BusinessListingPage(
      title: 'Add Business',
      useSurfaceBackground: true,
      actionLabel: 'Continue',
      onContinue: selected == null
          ? null
          : () => Navigator.push(
                context,
                ModuleRoute.business(
                  builder: (_) => ListBusinessDetailsScreen(
                    type: BusinessType.service,
                    serviceCategory: selected,
                  ),
                ),
              ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          const BusinessSectionHeading(
            icon: Icons.storefront_outlined,
            title: 'Service Business',
            subtitle: 'Select the type of service you provide.',
          ),
          for (final category in ServiceCategory.values)
            BusinessChoiceCard(
              icon: category.icon,
              title: category.label,
              subtitle: category.subtitle,
              isSelected: selected == category,
              onTap: () => _select(category),
            ),
        ],
      ),
    );
  }
}

class _ShopCategoryScreen extends ConsumerWidget {
  const _ShopCategoryScreen();

  void _openCategory(
      BuildContext context, WidgetRef ref, OfferCategory category) {
    ref
        .read(journeyTrackerProvider)
        .track('business', 'category_selected', selection: category.id);
    Navigator.push(
      context,
      ModuleRoute.business(
        builder: (_) => ListBusinessDetailsScreen(
          type: BusinessType.shop,
          shopCategory: category.id,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => BusinessWorkspace(
        builder: (context) {
          final compact = MediaQuery.sizeOf(context).width < 360;
          final inset = compact ? 12.0 : 16.0;
          return Scaffold(
            backgroundColor: context.gx.card,
            body: Column(
              children: [
                const _ShopCategoryHeader(),
                Expanded(
                  child: SafeArea(
                    top: false,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: ListView.separated(
                        padding: EdgeInsets.fromLTRB(inset, 2, inset, 16),
                        itemCount: offerCategories.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (context, index) {
                          final category = offerCategories[index];
                          return _ShopCategoryRow(
                            label: category.id,
                            compact: compact,
                            onTap: () => _openCategory(context, ref, category),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
}

class _ShopCategoryHeader extends StatelessWidget {
  const _ShopCategoryHeader();

  @override
  Widget build(BuildContext context) {
    final gx = context.gx;
    final text = Theme.of(context).textTheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light
          .copyWith(statusBarColor: Colors.transparent),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF006013), Color(0xFF009510)],
          ),
        ),
        child: CustomPaint(
          painter: const _ShopHeaderCurve(),
          child: Column(
            children: [
              SafeArea(
                bottom: false,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 10, 16, 12),
                    child: Row(
                      children: [
                        BackButton(color: gx.onAccent),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                header: true,
                                child: Text('Shop Category',
                                    style: text.headlineSmall?.copyWith(
                                      color: gx.onAccent,
                                      fontWeight: FontWeight.w800,
                                    )),
                              ),
                              Text('Step 2 of 3',
                                  style: text.titleMedium?.copyWith(
                                    color: gx.onAccent,
                                    fontWeight: FontWeight.w500,
                                  )),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Container(
                height: 16,
                decoration: BoxDecoration(
                  color: gx.card,
                  borderRadius: const BorderRadius.vertical(
                      top: Radius.elliptical(20, 16)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShopHeaderCurve extends CustomPainter {
  const _ShopHeaderCurve();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    // Keep the bright edge below the step text when the title wraps.
    final h = size.height.clamp(0.0, 112.0);
    final curve = Path()
      ..moveTo(w * .26, h)
      ..quadraticBezierTo(w * .76, h * .84, w, h * .32);
    const highlight = LinearGradient(
      colors: [Color(0xFF86E100), Color(0xFF3FC500)],
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(0, size.height - h);
    canvas.drawPath(
      curve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.square
        ..strokeWidth = 9
        ..shader = highlight.createShader(curve.getBounds()),
    );
    curve.lineTo(w, h);
    canvas.drawPath(curve, Paint()..color = const Color(0xFF4CC600));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShopHeaderCurve oldDelegate) => false;
}

class _ShopCategoryRow extends StatelessWidget {
  const _ShopCategoryRow(
      {required this.label, required this.compact, required this.onTap});

  final String label;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final gx = context.gx;
    final green = context.gxIsLight ? const Color(0xFF087714) : gx.accentSoft;
    final border = Color.alphaBlend(green.withValues(alpha: .2), gx.border);
    return Material(
      color: gx.card,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        onTap: onTap,
        child: Semantics(
          button: true,
          child: Padding(
            padding:
                EdgeInsets.symmetric(horizontal: compact ? 7 : 10, vertical: 5),
            child: Row(
              children: [
                Container(
                  width: compact ? 42 : 52,
                  height: 40,
                  decoration: BoxDecoration(
                    color:
                        context.gxIsLight ? const Color(0xFFE2FBE3) : gx.card2,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: ShopCategoryIcon(category: label, color: green),
                ),
                Container(
                  margin: EdgeInsets.only(
                      left: compact ? 6 : 8, right: compact ? 9 : 14),
                  width: 1,
                  height: 24,
                  color: border,
                ),
                Expanded(
                  child: Text(label,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontSize: compact ? 18 : 19,
                            fontWeight: FontWeight.w700,
                            color: context.gxIsLight
                                ? const Color(0xFF0A2B16)
                                : gx.ink,
                          )),
                ),
                Icon(Icons.chevron_right_rounded,
                    color: green, size: compact ? 26 : 30),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
