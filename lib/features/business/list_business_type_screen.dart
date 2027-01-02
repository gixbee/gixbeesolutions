import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../services/journey_tracker.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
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
    if (type == BusinessType.shop) {
      showGxSnack(context, 'Application submitted · pending verification',
          type: GxSnackType.success);
    }
    if (widget.isEntry) {
      ref.invalidate(myBusinessesProvider);
    } else if (Navigator.canPop(context)) {
      Navigator.pop(context, type == BusinessType.shop);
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
      'Jewellery, clinics, hospitals, gyms and local stores');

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

class _ShopCategoryScreen extends ConsumerStatefulWidget {
  const _ShopCategoryScreen();

  @override
  ConsumerState<_ShopCategoryScreen> createState() =>
      _ShopCategoryScreenState();
}

class _ShopCategoryScreenState extends ConsumerState<_ShopCategoryScreen> {
  // Registration order only. Customer offers include other categories.
  static final _categories = const [
    'Hospitals',
    'Dental',
    'Fitness',
    'Labs',
    'Opticals',
    'Jewellery',
    'Textiles',
    'Study Abroad',
    'Tailoring',
    'Medical',
    'Hardware',
    'Furniture',
    'Paint',
    'Auto',
  ].map(shopCategory).toList(growable: false);

  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _openCategory(OfferCategory category) async {
    FocusScope.of(context).unfocus();
    ref
        .read(journeyTrackerProvider)
        .track('business', 'category_selected', selection: category.id);
    final created = await Navigator.push<bool>(
      context,
      ModuleRoute<bool>.business(
        builder: (_) => ListBusinessDetailsScreen(
          type: BusinessType.shop,
          shopCategory: category.id,
        ),
      ),
    );
    if (mounted && created == true) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
        builder: (context) {
          final gx = context.gx;
          return Scaffold(
            backgroundColor:
                context.gxIsLight ? Color.lerp(gx.card, gx.bg, .35) : gx.bg,
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _ShopCategoryHeader(),
                Expanded(
                  child: SafeArea(
                    top: false,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: _categoryList(context),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );

  Widget _categoryList(BuildContext context) {
    final inset = MediaQuery.sizeOf(context).width < 360 ? 12.0 : 16.0;
    final green = context.gxIsLight ? _shopGreen : context.gx.accentSoft;
    return ValueListenableBuilder(
      valueListenable: _search,
      builder: (context, value, _) {
        final query = value.text.trim().toLowerCase();
        final matches = _categories.where((category) =>
            shopCategoryLabel(category.id).toLowerCase().contains(query) ||
            category.id.toLowerCase().contains(query));
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(inset, 14, inset, 24),
          children: [
            TextField(
              controller: _search,
              cursorColor: green,
              textInputAction: TextInputAction.search,
              style: Theme.of(context).textTheme.bodyMedium,
              decoration: InputDecoration(
                hintText: 'Search categories',
                hintStyle:
                    TextStyle(color: context.gxMutedInk.withValues(alpha: .85)),
                prefixIcon: Icon(Icons.search_rounded, color: green, size: 20),
                prefixIconConstraints:
                    const BoxConstraints(minWidth: 36, minHeight: 48),
                suffixIcon: value.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: _search.clear,
                      ),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
            const SizedBox(height: 12),
            if (matches.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: Text('No matching categories.')),
              ),
            for (final category in matches)
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: _ShopCategoryRow(
                  id: category.id,
                  color: green,
                  onTap: () => _openCategory(category),
                ),
              ),
          ],
        );
      },
    );
  }
}

const _shopGreen = Color(0xFF2C673E);

class _ShopCategoryHeader extends StatelessWidget {
  const _ShopCategoryHeader();

  @override
  Widget build(BuildContext context) {
    final foreground = context.gx.onAccent;
    final text = Theme.of(context).textTheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light
          .copyWith(statusBarColor: Colors.transparent),
      child: Material(
        color: _shopGreen,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
        child: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 16, 14),
                child: Row(
                  children: [
                    BackButton(color: foreground),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 3,
                        children: [
                          Semantics(
                            header: true,
                            child: Text('Shop Category',
                                style: text.titleLarge?.copyWith(
                                  fontSize: 21,
                                  height: 1.2,
                                  color: foreground,
                                  fontWeight: FontWeight.w700,
                                )),
                          ),
                          Text('Step 2 of 3',
                              style: text.bodyMedium?.copyWith(
                                fontSize: 13,
                                color: foreground.withValues(alpha: .88),
                              )),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShopCategoryRow extends StatelessWidget {
  const _ShopCategoryRow({
    required this.id,
    required this.color,
    required this.onTap,
  });

  final String id;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final gx = context.gx;
    return Material(
      color: gx.card,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: gx.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        onTap: onTap,
        child: Semantics(
          button: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: gx.card2,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ShopCategoryIcon.outlined(category: id, color: color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(shopCategoryLabel(id),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          )),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, color: color, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
