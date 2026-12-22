/// Decoration choices shared by catalogue editors and customer search.
class DecorationModule {
  const DecorationModule(this.id, this.name, this.emoji, this.scope, this.items,
      {this.subtitle = '', this.audience = ''});

  final String id, name, emoji, scope, subtitle;
  final List<String> items;

  // Community key for wedding groups, occasion key for function groups.
  final String audience;
}

abstract final class DecorationCatalog {
  static const categories = {
    'wedding': 'Wedding & Related Functions',
    'other': 'Other Functions',
  };
  static const functions = {
    'birthday': 'Birthday',
    'baptism': 'Baptism / Christening',
    'housewarming': 'Housewarming',
    'corporate': 'Corporate / Inauguration',
    'other': 'Other function',
  };
  static const levels = ['Basic', 'Standard', 'Premium'];
  static const communities = ['Hindu', 'Muslim', 'Christian', 'Others'];
  static const units = [
    'Per Event',
    'Per Set',
    'Per Unit',
    'Per Item',
    'Per Hour',
    'Custom Quotation'
  ];
  static const gstTreatments = ['Included', 'Additional', 'Not Applicable'];
  static const charges = ['Included', 'Extra', 'Not applicable'];

  static final services = List<DecorationModule>.unmodifiable(
    ['w06', 'o01', 'w01', 'w03', 'o03', 'w04', 'w11', 'w08']
        .map((id) => _modules.singleWhere((module) => module.id == id)),
  );

  static List<DecorationModule> modulesFor({
    required String packageCategory,
    String community = '',
    String otherFunctionType = '',
  }) {
    final wedding = packageCategory == 'wedding';
    if (!wedding && packageCategory != 'other') return const [];
    return _modules.where((module) {
      switch (module.scope) {
        case 'community':
          return wedding && module.audience == community.toLowerCase();
        case 'function':
          // Corporate packages have a dedicated stage instead of the generic one.
          if (wedding || otherFunctionType.isEmpty) return false;
          return module.audience == otherFunctionType ||
              (module.audience == 'all' && otherFunctionType != 'corporate');
        default:
          // These weddings already include their own seating groups.
          return module.id != 'w05' ||
              !wedding ||
              (community != 'Christian' && community != 'Muslim');
      }
    }).toList(growable: false);
  }

  static const _modules = [
    DecorationModule('h01', 'Stage / Mandapam', '🎪', 'community',
        ['Traditional Mandapam', 'Floral Mandapam', 'Wooden Mandapam'],
        audience: 'hindu'),
    DecorationModule('h02', 'Traditional Ritual Decoration', '🪔', 'community',
        ['Pooja Area Setup', 'Homam / Havan Setup', 'Kalash Arrangement'],
        audience: 'hindu'),
    DecorationModule(
        'h03',
        'Nilavilakku Decoration',
        '🪔',
        'community',
        [
          'Brass Nilavilakku',
          'Traditional Lamp Arrangement',
          'Decorative Lamp Setup'
        ],
        audience: 'hindu'),
    DecorationModule(
        'h04',
        'Traditional Entrance Decoration',
        '🚪',
        'community',
        ['Banana Stem Decoration', 'Thoranam', 'Traditional Welcome Arch'],
        audience: 'hindu'),
    DecorationModule('h05', 'Pookalam & Rangoli', '🌸', 'community',
        ['Pookalam', 'Floral Rangoli', 'Kolam'],
        audience: 'hindu'),
    DecorationModule('c01', 'Stage / Wedding Backdrop', '🎪', 'community',
        ['Wedding Stage', 'Floral Stage', 'Couple Backdrop'],
        audience: 'christian'),
    DecorationModule(
        'c02',
        'Church Decoration',
        '⛪',
        'community',
        [
          'Altar Floral Decoration',
          'Church Aisle Decoration',
          'Church Entrance Arch'
        ],
        audience: 'christian'),
    DecorationModule(
        'c03',
        'Church Seating Decoration',
        '🪑',
        'community',
        [
          'Pew / Bench Floral Decoration',
          'Reserved Family Seating',
          'Chair Decoration'
        ],
        audience: 'christian'),
    DecorationModule(
        'c04',
        'Wedding Ceremony Decoration',
        '✝️',
        'community',
        [
          'Ceremony Backdrop',
          'Cross Backdrop (if requested)',
          'Prayer Area Decoration'
        ],
        audience: 'christian'),
    DecorationModule('c05', 'Church Floral Decoration', '💐', 'community',
        ['White Rose Arrangement', 'Lily Arrangement', 'Orchid Arrangement'],
        audience: 'christian'),
    DecorationModule('m01', 'Stage / Nikah Stage', '🎪', 'community',
        ['Nikah Stage', 'Floral Nikah Stage', 'Traditional Nikah Backdrop'],
        audience: 'muslim'),
    DecorationModule('m02', 'Nikah Ceremony Decoration', '📜', 'community',
        ['Nikah Seating Setup', 'Nikah Signing Table', 'Ceremony Area Setup'],
        audience: 'muslim'),
    DecorationModule(
        'm03',
        'Nikah Backdrop Decoration',
        '🖼️',
        'community',
        [
          'Floral Nikah Backdrop',
          'Fabric Backdrop',
          'Personalised Nikah Backdrop'
        ],
        audience: 'muslim'),
    DecorationModule(
        'm04',
        'Family Seating Decoration',
        '🪑',
        'community',
        [
          'Family Seating Setup',
          'Separate Seating Arrangement (if requested)',
          'VIP Family Seating'
        ],
        audience: 'muslim'),
    DecorationModule(
        'm05',
        'Nikah Welcome Decoration',
        '🚪',
        'community',
        [
          'Nikah Welcome Board',
          'Personalised Nikah Signage',
          'Ceremony Welcome Setup'
        ],
        audience: 'muslim'),
    DecorationModule('o01', 'Stage & Backdrop', '🎪', 'function',
        ['Function Stage Setup', 'Floral Backdrop', 'Theme Backdrop'],
        audience: 'all', subtitle: 'Stage & backdrop for any function'),
    DecorationModule(
        'o02',
        'Baptism & Christening',
        '⛪',
        'function',
        [
          'Baptism Altar / Font Florals',
          'Church or Hall Aisle Decor',
          'Welcome Arch (Christening)'
        ],
        audience: 'baptism'),
    DecorationModule('o03', 'Birthday & Celebration', '🎈', 'function',
        ['Balloon Arch', 'Balloon Ceiling / Garland', 'Theme Props & Backdrop'],
        audience: 'birthday', subtitle: 'Balloon arch & theme décor'),
    DecorationModule(
        'o04',
        'Housewarming & Traditional',
        '🏠',
        'function',
        [
          'Traditional Entrance (Thoranam)',
          'Pooja / Lamp Corner',
          'Nilavilakku Setup'
        ],
        audience: 'housewarming'),
    DecorationModule('o05', 'Corporate & Inauguration', '🏢', 'function',
        ['Brand Backdrop', 'Registration Desk Florals', 'Podium / Stage Trim'],
        audience: 'corporate'),
    DecorationModule('w01', 'Entrance & Welcome', '🚪', 'common',
        ['Floral Welcome Arch', 'Grand Entrance', 'Welcome Board'],
        subtitle: 'Welcome arch & boards'),
    DecorationModule('w02', 'Pathway Decoration', '🛤️', 'common',
        ['Floral Pathway', 'Flower Carpet', 'Petal Decoration']),
    DecorationModule('w03', 'Floral Decoration', '💐', 'common',
        ['Rose Decoration', 'Jasmine Decoration', 'Orchid Decoration'],
        subtitle: 'Backdrops, walls & event florals'),
    DecorationModule('w04', 'Lighting & Sound', '💡', 'common',
        ['Decorative Lighting', 'Stage Lighting', 'Sound System'],
        subtitle: 'Decorative & stage lighting'),
    DecorationModule('w05', 'General Seating & Furniture', '🪑', 'common',
        ['Couple Sofa', 'Guest Chairs', 'VIP Seating']),
    DecorationModule(
        'w06',
        'Car Decoration',
        '🚗',
        'common',
        [
          'Wedding Car Floral Decoration',
          'Ribbon Decoration',
          'Car Bonnet Floral'
        ],
        subtitle: 'Car floral, ribbon & bonnet'),
    DecorationModule('w08', 'Special Effects', '✨', 'common',
        ['Flower Shower', 'Cold Pyro', 'Confetti'],
        subtitle: 'Confetti, flower shower & effects'),
    DecorationModule('w09', 'Ceiling & Hanging Decoration', '🎀', 'common',
        ['Floral Ceiling', 'Hanging Flowers', 'Fabric Draping']),
    DecorationModule('w10', 'Dining & Table Decoration', '🍽️', 'common', [
      'Table Centrepieces',
      'Dining Area Decoration',
      'Buffet Counter Decoration'
    ]),
    DecorationModule(
        'w11',
        'Photo, Booth & Displays',
        '🤳',
        'common',
        [
          'Selfie Booth / Photo Booth',
          'Couple & Family Photo Display',
          'Direction & Hashtag Board'
        ],
        subtitle: 'Booth, displays & signage'),
    DecorationModule('w12', 'Outdoor & Venue Decoration', '🌳', 'common', [
      'Garden Decoration',
      'Lawn Decoration',
      'Building Exterior Decoration'
    ]),
  ];
}
