import 'package:flutter/material.dart';

import '../../shared/widgets/business_workspace.dart';
import '../home/offer_categories.dart';
import 'business_listing_page.dart';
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
  Widget build(BuildContext context) => BusinessListingPage(
        title: 'Add Business',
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
                onTap: () => setState(() => _selectedType = type),
              ),
          ],
        ),
      );
}

enum BusinessType {
  service(Icons.celebration_outlined, 'Service Business',
      'Event halls, catering, photography and other event services'),
  hiring(Icons.work_outline_rounded, 'Hiring Business',
      'Employers, Recruiters, Staffing Agencies'),
  rental(Icons.car_rental_rounded, 'Rental Business',
      'Vehicles, equipment, properties and costumes'),
  shop(Icons.storefront_rounded, 'Shop',
      'Jewellery, clinics, gyms and local stores');

  const BusinessType(this.icon, this.title, this.subtitle);
  final IconData icon;
  final String title;
  final String subtitle;
}

class _ShopCategoryScreen extends StatelessWidget {
  const _ShopCategoryScreen();

  @override
  Widget build(BuildContext context) => BusinessListingPage(
        title: 'Shop category',
        step: 'Step 2 of 3',
        content: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final category in offerCategories) ...[
                if (category != offerCategories.first) const Divider(height: 1),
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
            ],
          ),
        ),
      );
}
