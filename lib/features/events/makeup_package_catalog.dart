/// The package catalogue keeps service IDs stable across edits. Salon menu
/// entries override the indicative range only when a published rate exists.
class MakeupPackageService {
  const MakeupPackageService(
    this.id,
    this.label,
    this.min,
    this.max, {
    this.gender,
    this.femaleRate,
    this.maleRate,
  });

  final String id, label;
  final int min, max;
  final String? gender, femaleRate, maleRate;

  int rate(String gender, Map<String, int> salonRates) {
    final salonId = gender == 'female' ? femaleRate : maleRate;
    return salonRates[salonId] ?? ((min + max + 10) ~/ 20) * 10;
  }
}

abstract final class MakeupPackageCatalog {
  static const categories = {
    'wedding_related': 'Wedding & Related',
    'beauty_grooming': 'Beauty & Grooming',
  };
  static const levels = ['Basic', 'Standard', 'Premium'];
  static const events = {
    'female': {
      'bride_wedding': 'Bride — Wedding',
      'bride_engagement': 'Bride — Engagement',
      'bride_reception': 'Bride — Reception',
      'bride_haldi_mehendi_sangeet': 'Bride — Haldi / Mehendi / Sangeet',
      'female_family_guest': 'Family / Bridesmaid / Guest',
    },
    'male': {
      'groom_wedding': 'Groom — Wedding',
      'groom_engagement': 'Groom — Engagement',
      'groom_reception': 'Groom — Reception',
      'groom_haldi_sangeet': 'Groom — Haldi / Sangeet',
      'male_family_guest': 'Family / Guest',
    },
  };
  static const flags = {
    'gst_extra': 'GST applicable',
    'home_visit_travel_extra': 'Venue travel charges extra',
  };
  static const groups = {
    'makeup_draping': 'Makeup & Draping',
    'hair_styling': 'Hair & Styling',
    'beard_shave': 'Beard & Shave',
    'skin_facial': 'Skin & Facial',
    'hair_removal': 'Hair Removal',
    'hands_feet_massage': 'Hands, Feet & Massage',
    'priced_extras': 'Long hair & wax upgrade',
  };

  static Map<String, List<MakeupPackageService>> visibleServices(
      String category, String gender,
      {bool extras = false}) {
    final visible = <String, List<MakeupPackageService>>{};
    for (final group in _services.entries) {
      if (group.key == 'priced_extras' && !extras) continue;
      if (group.key == 'makeup_draping' && category != 'wedding_related') {
        continue;
      }
      final items = group.value
          .where(
              (service) => service.gender == null || service.gender == gender)
          .toList();
      if (items.isNotEmpty) visible[group.key] = items;
    }
    return visible;
  }

  static const _services = {
    'makeup_draping': [
      MakeupPackageService(
          'mk_classic_bridal', 'Classic bridal makeup', 4500, 6500,
          gender: 'female'),
      MakeupPackageService('mk_hd_bridal', 'HD bridal makeup', 8000, 12000,
          gender: 'female'),
      MakeupPackageService('mk_airbrush_bridal',
          'Airbrush / glass-skin bridal makeup', 15000, 22000,
          gender: 'female'),
      MakeupPackageService(
          'mk_event_soft_glam', 'Event / guest makeup', 1500, 5000,
          gender: 'female'),
      MakeupPackageService('mk_lashes', 'Eyelashes', 500, 1000,
          gender: 'female'),
      MakeupPackageService(
          'mk_draping', 'Saree / manthrakodi draping', 800, 1500,
          gender: 'female'),
      MakeupPackageService('mk_trial', 'Bridal trial session', 1500, 3000,
          gender: 'female'),
      MakeupPackageService(
          'mk_groom_light', 'Light oil-control groom base', 1000, 1500,
          gender: 'male'),
      MakeupPackageService(
          'mk_groom_hd', 'Camera-ready / HD groom makeup', 2500, 4000,
          gender: 'male'),
    ],
    'hair_styling': [
      MakeupPackageService('hr_cut_f', 'Haircut or trim', 450, 900,
          gender: 'female', femaleRate: 'ind_w_haircut'),
      MakeupPackageService('hr_cut_m', 'Haircut', 200, 500,
          gender: 'male', maleRate: 'ind_m_haircut'),
      MakeupPackageService(
          'hr_wash_blowdry_f', 'Hair wash and blow-dry', 350, 850,
          gender: 'female', femaleRate: 'ind_w_wash'),
      MakeupPackageService('hr_wash_style_m', 'Hair wash and styling', 250, 500,
          gender: 'male', maleRate: 'ind_m_wash'),
      MakeupPackageService(
          'hr_event_style_f', 'Bridal / event hairstyling', 1500, 3500,
          gender: 'female'),
      MakeupPackageService('hr_spa_f', 'Hair spa', 850, 1500,
          gender: 'female', femaleRate: 'ind_w_spa'),
      MakeupPackageService('hr_spa_m', 'Hair spa', 700, 1100,
          gender: 'male', maleRate: 'ind_m_spa'),
      MakeupPackageService(
          'hr_colour_f', 'Hair colouring or root touch-up', 900, 3000,
          gender: 'female', femaleRate: 'ind_w_colour'),
      MakeupPackageService('hr_colour_m', 'Hair or beard colouring', 400, 1200,
          gender: 'male', maleRate: 'ind_m_colour'),
    ],
    'beard_shave': [
      MakeupPackageService('bd_trim', 'Beard trim or shaping', 150, 250,
          gender: 'male', maleRate: 'ind_m_beard'),
      MakeupPackageService('bd_shave', 'Clean shave', 120, 220,
          gender: 'male', maleRate: 'ind_m_shave'),
    ],
    'skin_facial': [
      MakeupPackageService('sk_cleanup', 'Basic cleanup', 500, 600,
          femaleRate: 'ind_w_facial', maleRate: 'ind_m_facial'),
      MakeupPackageService(
          'sk_facial_fruit_pearl', 'Fruit or pearl facial', 900, 1200),
      MakeupPackageService(
          'sk_facial_gold', 'Gold or specialized facial', 1800, 2500),
      MakeupPackageService(
          'sk_bleach_detan', 'Bleach or de-tan (face and neck)', 350, 500,
          femaleRate: 'ind_w_detan', maleRate: 'ind_m_detan'),
    ],
    'hair_removal': [
      MakeupPackageService(
          'rm_threading', 'Eyebrow or upper-lip threading', 30, 130,
          gender: 'female', femaleRate: 'ind_w_threading'),
      MakeupPackageService('rm_wax_underarms', 'Waxing — underarms', 200, 250,
          gender: 'female', femaleRate: 'ind_w_wax'),
      MakeupPackageService('rm_wax_half_arms', 'Waxing — half arms', 350, 450,
          gender: 'female'),
      MakeupPackageService('rm_wax_full_arms', 'Waxing — full arms', 600, 750,
          gender: 'female'),
      MakeupPackageService('rm_wax_half_legs', 'Waxing — half legs', 450, 550,
          gender: 'female'),
      MakeupPackageService('rm_wax_full_legs', 'Waxing — full legs', 800, 950,
          gender: 'female'),
    ],
    'hands_feet_massage': [
      MakeupPackageService('hf_manicure', 'Manicure', 800, 1300,
          femaleRate: 'ind_w_mani', maleRate: 'ind_m_mani'),
      MakeupPackageService('hf_pedicure', 'Pedicure', 900, 1600,
          femaleRate: 'ind_w_mani', maleRate: 'ind_m_mani'),
      MakeupPackageService('hf_champi', 'Head massage (oil champi)', 350, 650,
          femaleRate: 'ind_w_massage', maleRate: 'ind_m_massage'),
    ],
    'priced_extras': [
      MakeupPackageService('long_hair_extra', 'Long hair extra', 0, 0),
      MakeupPackageService(
          'rica_wax_upgrade', 'Rica / chocolate wax upgrade', 0, 0,
          gender: 'female'),
    ],
  };

  static const presets = <(String, String, String), (String, List<String>)>{
    ('wedding_related', 'female', 'Basic'): (
      'Classic Bridal Basic',
      ['mk_classic_bridal', 'hr_event_style_f', 'mk_draping', 'rm_threading']
    ),
    ('wedding_related', 'female', 'Standard'): (
      'HD Bridal Standard',
      [
        'mk_hd_bridal',
        'hr_event_style_f',
        'mk_lashes',
        'mk_draping',
        'sk_cleanup',
        'sk_bleach_detan',
        'hf_manicure',
        'hf_pedicure'
      ]
    ),
    ('wedding_related', 'female', 'Premium'): (
      'Airbrush Bridal Premium',
      [
        'mk_airbrush_bridal',
        'mk_trial',
        'hr_event_style_f',
        'mk_lashes',
        'mk_draping',
        'sk_facial_gold',
        'rm_wax_full_arms',
        'rm_wax_full_legs',
        'rm_wax_underarms',
        'hr_spa_f',
        'hf_manicure',
        'hf_pedicure'
      ]
    ),
    ('wedding_related', 'male', 'Basic'): (
      'Groom Basic',
      ['hr_cut_m', 'bd_trim', 'hr_wash_style_m', 'mk_groom_light']
    ),
    ('wedding_related', 'male', 'Standard'): (
      'Groom Standard',
      [
        'hr_cut_m',
        'bd_trim',
        'mk_groom_hd',
        'hr_wash_style_m',
        'sk_facial_fruit_pearl',
        'sk_bleach_detan'
      ]
    ),
    ('wedding_related', 'male', 'Premium'): (
      'Groom Complete Premium',
      [
        'hr_cut_m',
        'bd_trim',
        'mk_groom_hd',
        'hr_wash_style_m',
        'hr_spa_m',
        'sk_facial_gold',
        'sk_bleach_detan',
        'hf_manicure',
        'hf_pedicure'
      ]
    ),
    ('beauty_grooming', 'female', 'Basic'): (
      'Everyday Fresh-Up Basic',
      ['sk_cleanup', 'sk_bleach_detan', 'rm_threading']
    ),
    ('beauty_grooming', 'female', 'Standard'): (
      'Care & Glow Standard',
      [
        'sk_facial_fruit_pearl',
        'rm_wax_full_arms',
        'rm_wax_underarms',
        'rm_wax_half_legs',
        'rm_threading',
        'hr_wash_blowdry_f'
      ]
    ),
    ('beauty_grooming', 'female', 'Premium'): (
      'Full Pamper Premium',
      [
        'sk_facial_gold',
        'sk_bleach_detan',
        'rm_wax_full_arms',
        'rm_wax_full_legs',
        'rm_wax_underarms',
        'hr_spa_f',
        'hf_manicure',
        'hf_pedicure',
        'rm_threading'
      ]
    ),
    ('beauty_grooming', 'male', 'Basic'): (
      'Quick Groom Basic',
      ['hr_cut_m', 'bd_trim', 'hr_wash_style_m']
    ),
    ('beauty_grooming', 'male', 'Standard'): (
      'Groom & Facial Standard',
      [
        'hr_cut_m',
        'bd_trim',
        'sk_facial_fruit_pearl',
        'sk_bleach_detan',
        'hf_champi'
      ]
    ),
    ('beauty_grooming', 'male', 'Premium'): (
      'Complete Groom Premium',
      [
        'hr_cut_m',
        'bd_trim',
        'sk_facial_gold',
        'sk_bleach_detan',
        'hr_spa_m',
        'hf_champi',
        'hf_manicure',
        'hf_pedicure'
      ]
    ),
  };
}
