import '../../shared/widgets/business_workspace.dart';
import 'package:flutter/material.dart';
import '../../shared/widgets/dribbble_background.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../theme.dart';
import '../home/offer_categories.dart';
import 'hiring_employer_type_screen.dart';
import 'list_business_details_screen.dart';

/// Choose the business type before opening its listing form.
class ListBusinessTypeScreen extends StatefulWidget {
  const ListBusinessTypeScreen({super.key});

  @override
  State<ListBusinessTypeScreen> createState() => _ListBusinessTypeScreenState();
}

class _ListBusinessTypeScreenState extends State<ListBusinessTypeScreen> {
  BusinessType? _selectedType;

  void _proceed() {
    if (_selectedType == null) return;
    if (_selectedType == BusinessType.hiring) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => const HiringEmployerTypeScreen(),
        ),
      );
      return;
    }
    if (_selectedType == BusinessType.shop) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const _ShopCategoryScreen()),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ListBusinessDetailsScreen(type: _selectedType!),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      body: DribbbleBackground(
        child: SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: _header(context)),
              SliverToBoxAdapter(child: _heroCard(context)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
                  child: Text(
                    'BUSINESS TYPE',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    _TypeCard(
                      type: BusinessType.service,
                      icon: Icons.plumbing_rounded,
                      title: 'Service Business',
                      subtitle: 'Agencies, Salons, Workshops, Clinics',
                      isSelected: _selectedType == BusinessType.service,
                      onTap: () => setState(
                          () => _selectedType = BusinessType.service),
                    ),
                    _TypeCard(
                      type: BusinessType.hiring,
                      icon: Icons.work_outline_rounded,
                      title: 'Hiring Business',
                      subtitle: 'Employers, Recruiters, Staffing Agencies',
                      isSelected: _selectedType == BusinessType.hiring,
                      onTap: () =>
                          setState(() => _selectedType = BusinessType.hiring),
                    ),
                    _TypeCard(
                      type: BusinessType.rental,
                      icon: Icons.car_rental_rounded,
                      title: 'Rental Business',
                      subtitle: 'Vehicles, Equipment, Properties, Costumes',
                      isSelected: _selectedType == BusinessType.rental,
                      onTap: () =>
                          setState(() => _selectedType = BusinessType.rental),
                    ),
                    _TypeCard(
                      type: BusinessType.shop,
                      icon: Icons.storefront_rounded,
                      title: 'Shop',
                      subtitle: 'Jewellery, clinics, gyms, and local stores',
                      isSelected: _selectedType == BusinessType.shop,
                      onTap: () =>
                          setState(() => _selectedType = BusinessType.shop),
                    ),
                  ]),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
            ],
          ),
        ),
      ),

      // ── STICKY BOTTOM CTA (single gradient on this screen) ──
      bottomNavigationBar: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          border: Border(
            top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.1)),
          ),
        ),
        child: SafeArea(
          child: GxButton(
            label: 'Continue',
            icon: Icons.arrow_forward_rounded,
            onTap: _selectedType != null ? _proceed : null,
            gradient: businessActionGradient,
            accent: businessActionGreen,
            height: 56,
            radius: 16,
            fontSize: 16,
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 16, 0),
        child: Row(children: [
          const BackButton(),
          Expanded(
            child: Text('Add Business', style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w800)),
          ),
        ]),
      );

  Widget _heroCard(BuildContext context) => const Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: BusinessSectionHeading(
          icon: Icons.storefront_outlined,
          title: 'Choose your business type',
          subtitle: 'Select the type that best describes the business you want to list.',
        ),
      );
}

enum BusinessType { service, hiring, rental, shop }

class _ShopCategoryScreen extends StatelessWidget {
  const _ShopCategoryScreen();

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Shop category')),
      body: ListView(
        children: [
          for (final category in offerCategories)
            ListTile(
              title: Text(category.chip),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ListBusinessDetailsScreen(
                    type: BusinessType.shop,
                    shopCategory: category.id,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bento-style selectable type card (Gixbee 2026): squircle icon block in
/// primary tint when selected, neutral otherwise; check ring on the right.
class _TypeCard extends StatelessWidget {
  final BusinessType type;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool isSelected;
  final VoidCallback onTap;

  const _TypeCard({
    required this.type,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: GxPressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: isSelected
                ? businessAccent(context).withValues(alpha: 0.08)
                : cs.surfaceContainerHighest.withValues(alpha: 0.3),
            border: Border.all(
              color: isSelected
                  ? businessAccent(context)
                  : cs.outlineVariant.withValues(alpha: 0.2),
              width: isSelected ? 1.6 : 1,
            ),
          ),
          child: Row(
            children: [
              // Squircle icon block (primary tint when selected — no gradient)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: isSelected
                      ? businessAccent(context).withValues(alpha: 0.16)
                      : cs.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(
                  icon,
                  size: 26,
                  color: isSelected
                      ? businessAccent(context)
                      : cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                        color: isSelected
                            ? businessAccent(context)
                            : cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected
                      ? businessAccent(context)
                      : Colors.transparent,
                  border: Border.all(
                    color: isSelected
                        ? businessAccent(context)
                        : cs.outlineVariant.withValues(alpha: 0.5),
                    width: 2,
                  ),
                ),
                child: isSelected
                    ? Icon(Icons.check_rounded,
                        size: 16, color: context.gx.onAccent)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
