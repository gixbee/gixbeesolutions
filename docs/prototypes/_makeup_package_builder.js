/** Create / Edit Package builder. Package Level keys: basic, standard, premium. */

const MU_PACKAGE_LEVEL_IDS = ['basic', 'standard', 'premium'];
const MU_PACKAGE_LEVEL_LABELS = { basic: 'Basic', standard: 'Standard', premium: 'Premium' };
const MU_BUILDER_SALON_ID = 'salon_demo';

const MU_PACKAGE_BUILDER_CATALOG = {
  currency: 'INR',
  region_defaults: 'Thiruvalla, Kerala',
  bundle_discount_default_pct: 18,
  package_level_options: [
    { id: 'basic', label: 'Basic', sort_order: 1 },
    { id: 'standard', label: 'Standard', sort_order: 2 },
    { id: 'premium', label: 'Premium', sort_order: 3 },
  ],
  events_by_gender: {
    female: [
      { id: 'bride_wedding', label: 'Bride — Wedding' },
      { id: 'bride_engagement', label: 'Bride — Engagement' },
      { id: 'bride_reception', label: 'Bride — Reception' },
      { id: 'bride_haldi_mehendi_sangeet', label: 'Bride — Haldi / Mehendi / Sangeet' },
      { id: 'female_family_guest', label: 'Family / Bridesmaid / Guest' },
    ],
    male: [
      { id: 'groom_wedding', label: 'Groom — Wedding' },
      { id: 'groom_engagement', label: 'Groom — Engagement' },
      { id: 'groom_reception', label: 'Groom — Reception' },
      { id: 'groom_haldi_sangeet', label: 'Groom — Haldi / Sangeet' },
      { id: 'male_family_guest', label: 'Family / Guest' },
    ],
  },
  addon_flags: [
    { id: 'gst_extra', label: 'GST applicable' },
    { id: 'home_visit_travel_extra', label: 'Venue travel charges extra' },
  ],
  priced_extras: [
    { id: 'long_hair_extra', label: 'Long hair extra', genders: ['female', 'male'] },
    { id: 'rica_wax_upgrade', label: 'Rica / chocolate wax upgrade', genders: ['female'] },
  ],
  categories: [
    {
      id: 'makeup_draping',
      label: 'Makeup & Draping',
      sections: ['wedding_related'],
      genders: ['female', 'male'],
      services: [
        { id: 'mk_classic_bridal', label: 'Classic bridal makeup', genders: ['female'], min_inr: 4500, max_inr: 6500 },
        { id: 'mk_hd_bridal', label: 'HD bridal makeup', genders: ['female'], min_inr: 8000, max_inr: 12000 },
        { id: 'mk_airbrush_bridal', label: 'Airbrush / glass-skin bridal makeup', genders: ['female'], min_inr: 15000, max_inr: 22000 },
        { id: 'mk_event_soft_glam', label: 'Event / guest makeup', genders: ['female'], min_inr: 1500, max_inr: 5000 },
        { id: 'mk_lashes', label: 'Eyelashes', genders: ['female'], min_inr: 500, max_inr: 1000 },
        { id: 'mk_draping', label: 'Saree / manthrakodi draping', genders: ['female'], min_inr: 800, max_inr: 1500 },
        { id: 'mk_trial', label: 'Bridal trial session', genders: ['female'], min_inr: 1500, max_inr: 3000 },
        { id: 'mk_groom_light', label: 'Light oil-control groom base', genders: ['male'], min_inr: 1000, max_inr: 1500 },
        { id: 'mk_groom_hd', label: 'Camera-ready / HD groom makeup', genders: ['male'], min_inr: 2500, max_inr: 4000 },
      ],
    },
    {
      id: 'hair_styling',
      label: 'Hair & Styling',
      sections: ['wedding_related', 'beauty_grooming'],
      genders: ['female', 'male'],
      services: [
        { id: 'hr_cut_f', label: 'Haircut or trim', genders: ['female'], min_inr: 450, max_inr: 900 },
        { id: 'hr_cut_m', label: 'Haircut', genders: ['male'], min_inr: 200, max_inr: 500 },
        { id: 'hr_wash_blowdry_f', label: 'Hair wash and blow-dry', genders: ['female'], min_inr: 350, max_inr: 850 },
        { id: 'hr_wash_style_m', label: 'Hair wash and styling', genders: ['male'], min_inr: 250, max_inr: 500 },
        { id: 'hr_event_style_f', label: 'Bridal / event hairstyling', genders: ['female'], min_inr: 1500, max_inr: 3500 },
        { id: 'hr_spa_f', label: 'Hair spa', genders: ['female'], min_inr: 850, max_inr: 1500, suggested_flag: 'long_hair_extra' },
        { id: 'hr_spa_m', label: 'Hair spa', genders: ['male'], min_inr: 700, max_inr: 1100 },
        { id: 'hr_colour_f', label: 'Hair colouring or root touch-up', genders: ['female'], min_inr: 900, max_inr: 3000, suggested_flag: 'long_hair_extra' },
        { id: 'hr_colour_m', label: 'Hair or beard colouring', genders: ['male'], min_inr: 400, max_inr: 1200 },
      ],
    },
    {
      id: 'beard_shave',
      label: 'Beard & Shave',
      sections: ['wedding_related', 'beauty_grooming'],
      genders: ['male'],
      services: [
        { id: 'bd_trim', label: 'Beard trim or shaping', genders: ['male'], min_inr: 150, max_inr: 250 },
        { id: 'bd_shave', label: 'Clean shave', genders: ['male'], min_inr: 120, max_inr: 220 },
      ],
    },
    {
      id: 'skin_facial',
      label: 'Skin & Facial',
      sections: ['wedding_related', 'beauty_grooming'],
      genders: ['female', 'male'],
      services: [
        { id: 'sk_cleanup', label: 'Basic cleanup', genders: ['female', 'male'], min_inr: 500, max_inr: 600 },
        { id: 'sk_facial_fruit_pearl', label: 'Fruit or pearl facial', genders: ['female', 'male'], min_inr: 900, max_inr: 1200 },
        { id: 'sk_facial_gold', label: 'Gold or specialized facial', genders: ['female', 'male'], min_inr: 1800, max_inr: 2500 },
        { id: 'sk_bleach_detan', label: 'Bleach or de-tan (face and neck)', genders: ['female', 'male'], min_inr: 350, max_inr: 500 },
      ],
    },
    {
      id: 'hair_removal',
      label: 'Hair Removal',
      sections: ['wedding_related', 'beauty_grooming'],
      genders: ['female'],
      services: [
        { id: 'rm_threading', label: 'Eyebrow or upper-lip threading', genders: ['female'], min_inr: 30, max_inr: 130 },
        { id: 'rm_wax_underarms', label: 'Waxing — underarms', genders: ['female'], min_inr: 200, max_inr: 250, suggested_flag: 'rica_wax_upgrade' },
        { id: 'rm_wax_half_arms', label: 'Waxing — half arms', genders: ['female'], min_inr: 350, max_inr: 450, suggested_flag: 'rica_wax_upgrade' },
        { id: 'rm_wax_full_arms', label: 'Waxing — full arms', genders: ['female'], min_inr: 600, max_inr: 750, suggested_flag: 'rica_wax_upgrade' },
        { id: 'rm_wax_half_legs', label: 'Waxing — half legs', genders: ['female'], min_inr: 450, max_inr: 550, suggested_flag: 'rica_wax_upgrade' },
        { id: 'rm_wax_full_legs', label: 'Waxing — full legs', genders: ['female'], min_inr: 800, max_inr: 950, suggested_flag: 'rica_wax_upgrade' },
      ],
    },
    {
      id: 'hands_feet_massage',
      label: 'Hands, Feet & Massage',
      sections: ['wedding_related', 'beauty_grooming'],
      genders: ['female', 'male'],
      services: [
        { id: 'hf_manicure', label: 'Manicure', genders: ['female', 'male'], min_inr: 800, max_inr: 1300 },
        { id: 'hf_pedicure', label: 'Pedicure', genders: ['female', 'male'], min_inr: 900, max_inr: 1600 },
        { id: 'hf_champi', label: 'Head massage (oil champi)', genders: ['female', 'male'], min_inr: 350, max_inr: 650 },
      ],
    },
  ],
  starter_presets_by_package_level: {
    wedding_related: {
      female: {
        basic: {
          default_name: 'Classic Bridal Basic',
          service_ids: ['mk_classic_bridal', 'hr_event_style_f', 'mk_draping', 'rm_threading'],
        },
        standard: {
          default_name: 'HD Bridal Standard',
          service_ids: ['mk_hd_bridal', 'hr_event_style_f', 'mk_lashes', 'mk_draping', 'sk_cleanup', 'sk_bleach_detan', 'hf_manicure', 'hf_pedicure'],
        },
        premium: {
          default_name: 'Airbrush Bridal Premium',
          service_ids: ['mk_airbrush_bridal', 'mk_trial', 'hr_event_style_f', 'mk_lashes', 'mk_draping', 'sk_facial_gold', 'rm_wax_full_arms', 'rm_wax_full_legs', 'rm_wax_underarms', 'hr_spa_f', 'hf_manicure', 'hf_pedicure'],
        },
      },
      male: {
        basic: {
          default_name: 'Groom Basic',
          service_ids: ['hr_cut_m', 'bd_trim', 'hr_wash_style_m', 'mk_groom_light'],
        },
        standard: {
          default_name: 'Groom Standard',
          service_ids: ['hr_cut_m', 'bd_trim', 'mk_groom_hd', 'hr_wash_style_m', 'sk_facial_fruit_pearl', 'sk_bleach_detan'],
        },
        premium: {
          default_name: 'Groom Complete Premium',
          service_ids: ['hr_cut_m', 'bd_trim', 'mk_groom_hd', 'hr_wash_style_m', 'hr_spa_m', 'sk_facial_gold', 'sk_bleach_detan', 'hf_manicure', 'hf_pedicure'],
        },
      },
    },
    beauty_grooming: {
      female: {
        basic: {
          default_name: 'Everyday Fresh-Up Basic',
          service_ids: ['sk_cleanup', 'sk_bleach_detan', 'rm_threading'],
        },
        standard: {
          default_name: 'Care & Glow Standard',
          service_ids: ['sk_facial_fruit_pearl', 'rm_wax_full_arms', 'rm_wax_underarms', 'rm_wax_half_legs', 'rm_threading', 'hr_wash_blowdry_f'],
        },
        premium: {
          default_name: 'Full Pamper Premium',
          service_ids: ['sk_facial_gold', 'sk_bleach_detan', 'rm_wax_full_arms', 'rm_wax_full_legs', 'rm_wax_underarms', 'hr_spa_f', 'hf_manicure', 'hf_pedicure', 'rm_threading'],
        },
      },
      male: {
        basic: {
          default_name: 'Quick Groom Basic',
          service_ids: ['hr_cut_m', 'bd_trim', 'hr_wash_style_m'],
        },
        standard: {
          default_name: 'Groom & Facial Standard',
          service_ids: ['hr_cut_m', 'bd_trim', 'sk_facial_fruit_pearl', 'sk_bleach_detan', 'hf_champi'],
        },
        premium: {
          default_name: 'Complete Groom Premium',
          service_ids: ['hr_cut_m', 'bd_trim', 'sk_facial_gold', 'sk_bleach_detan', 'hr_spa_m', 'hf_champi', 'hf_manicure', 'hf_pedicure'],
        },
      },
    },
  },
};

const MU_BUILDER_SALON_RATE_IDS = {
  hr_cut_f: { female: 'ind_w_haircut' },
  hr_cut_m: { male: 'ind_m_haircut' },
  hr_wash_blowdry_f: { female: 'ind_w_wash' },
  hr_wash_style_m: { male: 'ind_m_wash' },
  hr_spa_f: { female: 'ind_w_spa' },
  hr_spa_m: { male: 'ind_m_spa' },
  hr_colour_f: { female: 'ind_w_colour' },
  hr_colour_m: { male: 'ind_m_colour' },
  bd_trim: { male: 'ind_m_beard' },
  bd_shave: { male: 'ind_m_shave' },
  sk_cleanup: { female: 'ind_w_facial', male: 'ind_m_facial' },
  sk_bleach_detan: { female: 'ind_w_detan', male: 'ind_m_detan' },
  rm_threading: { female: 'ind_w_threading' },
  rm_wax_underarms: { female: 'ind_w_wax' },
  hf_manicure: { female: 'ind_w_mani', male: 'ind_m_mani' },
  hf_pedicure: { female: 'ind_w_mani', male: 'ind_m_mani' },
  hf_champi: { female: 'ind_w_massage', male: 'ind_m_massage' },
};

let muPkgBuilder = {
  editId: null,
  draft: null,
  openCategoryId: null,
  customFormCategoryId: null,
  errors: {},
};

function muEmptyPackageLevel() {
  return {
    enabled: false,
    initialized: false,
    package_name: '',
    included_service_ids: [],
    custom_services: [],
    extra_addons: [],
    addon_flags: [],
    package_price_inr: 0,
    offerEnabled: false,
    discountPercent: '',
    gstTreatment: 'Included',
  };
}

function muNewPackageGroupDraft() {
  return {
    salon_id: MU_BUILDER_SALON_ID,
    section: null,
    gender: null,
    events_covered: [],
    active_package_level: 'basic',
    package_levels: {
      basic: muEmptyPackageLevel(),
      standard: muEmptyPackageLevel(),
      premium: muEmptyPackageLevel(),
    },
    status: 'live',
  };
}

function muFindPackageGroup(id) {
  return ((store.makeupMenu && store.makeupMenu.packageGroups) || []).find(function (g) {
    return g.id === id;
  });
}

function muFindBuilderService(serviceId) {
  const cats = MU_PACKAGE_BUILDER_CATALOG.categories;
  for (let i = 0; i < cats.length; i++) {
    const hit = cats[i].services.find(function (s) {
      return s.id === serviceId;
    });
    if (hit) return { category: cats[i], service: hit };
  }
  return null;
}

function muRoundNearest10(n) {
  return Math.round(+n / 10) * 10;
}

function muSalonSavedRate(serviceId, gender) {
  const map = MU_BUILDER_SALON_RATE_IDS[serviceId];
  const salonId = map && gender ? map[gender] : null;
  if (!salonId || !store.makeupMenu) return 0;
  const row = (store.makeupMenu.individualServices || []).find(function (s) {
    return s && s.categoryId === salonId && +s.price > 0 && s.status !== 'draft';
  });
  return row ? Math.round(+row.price) : 0;
}

function muBuilderUnitPrice(service, gender) {
  const salon = muSalonSavedRate(service.id, gender);
  if (salon > 0) return { amount: salon, source: 'salon' };
  const mid = muRoundNearest10((+service.min_inr + +service.max_inr) / 2);
  return { amount: mid, source: 'default' };
}

function muBuilderVisibleCategories(draft) {
  if (!draft || !draft.section || !draft.gender) return [];
  return MU_PACKAGE_BUILDER_CATALOG.categories.filter(function (cat) {
    if (cat.sections.indexOf(draft.section) < 0) return false;
    if (cat.genders.indexOf(draft.gender) < 0) return false;
    if (draft.section === 'beauty_grooming' && cat.id === 'makeup_draping') return false;
    return true;
  });
}

function muBuilderVisibleServices(cat, gender) {
  return (cat.services || []).filter(function (s) {
    return s.genders.indexOf(gender) >= 0;
  });
}

function muActivePackageLevel(draft) {
  return draft.package_levels[draft.active_package_level] || draft.package_levels.basic;
}

function muBuilderLevelTotals(draft, levelId) {
  const level = draft.package_levels[levelId];
  let total = 0;
  (level.included_service_ids || []).forEach(function (id) {
    const hit = muFindBuilderService(id);
    if (!hit) return;
    total += muBuilderUnitPrice(hit.service, draft.gender).amount;
  });
  (level.custom_services || []).forEach(function (c) {
    total += Math.max(0, Math.round(+c.price_inr || 0));
  });
  const suggested = total > 0 ? Math.round((total * 0.82) / 50) * 50 : 0;
  return { single_services_total_inr: total, suggested_package_price_inr: suggested };
}

function muRecalcPackageLevelPrice(draft, levelId, forceSuggested) {
  const level = draft.package_levels[levelId];
  const totals = muBuilderLevelTotals(draft, levelId);
  const price = Math.round(+level.package_price_inr || 0);
  const untouched = !price || price === level._last_suggested;
  if (forceSuggested || untouched) {
    level.package_price_inr = totals.suggested_package_price_inr;
  }
  level._last_suggested = totals.suggested_package_price_inr;
  return totals;
}

function muRecalcEnabledPackageLevels(draft) {
  MU_PACKAGE_LEVEL_IDS.forEach(function (id) {
    if (draft.package_levels[id].enabled || draft.package_levels[id].initialized) {
      const totals = muBuilderLevelTotals(draft, id);
      const level = draft.package_levels[id];
      if (!(+level.package_price_inr > 0) || level.package_price_inr === level._last_suggested) {
        level.package_price_inr = totals.suggested_package_price_inr;
      }
      level._last_suggested = totals.suggested_package_price_inr;
    }
  });
}

function muBuilderPreset(draft, levelId) {
  const bySection = MU_PACKAGE_BUILDER_CATALOG.starter_presets_by_package_level[draft.section];
  const byGender = bySection && bySection[draft.gender];
  return byGender ? byGender[levelId] : null;
}

function muApplySuggestedFlags(level) {
  (level.included_service_ids || []).forEach(function (id) {
    const hit = muFindBuilderService(id);
    const flag = hit && hit.service.suggested_flag;
    const stillAFlag = MU_PACKAGE_BUILDER_CATALOG.addon_flags.some(function (row) {
      return row.id === flag;
    });
    if (flag && stillAFlag && level.addon_flags.indexOf(flag) < 0) level.addon_flags.push(flag);
  });
}

function muInitPackageLevel(draft, levelId) {
  const level = draft.package_levels[levelId];
  if (!level || level.initialized) return;
  if (!draft.section || !draft.gender) return;
  const preset = muBuilderPreset(draft, levelId);
  if (!preset) return;
  level.package_name = preset.default_name;
  level.included_service_ids = preset.service_ids.slice();
  level.custom_services = [];
  level.addon_flags = [];
  muApplySuggestedFlags(level);
  const totals = muBuilderLevelTotals(draft, levelId);
  level.package_price_inr = totals.suggested_package_price_inr;
  level._last_suggested = totals.suggested_package_price_inr;
  level.initialized = true;
}

function muPackageLevelHasWork(draft) {
  if ((draft.events_covered || []).length) return true;
  return MU_PACKAGE_LEVEL_IDS.some(function (id) {
    const level = draft.package_levels[id];
    return (
      level.initialized ||
      (level.included_service_ids || []).length ||
      (level.custom_services || []).length ||
      +level.package_price_inr > 0
    );
  });
}

function muResetPackageLevels(draft) {
  MU_PACKAGE_LEVEL_IDS.forEach(function (id) {
    draft.package_levels[id] = muEmptyPackageLevel();
  });
}

function muStripMakeupServices(draft) {
  MU_PACKAGE_LEVEL_IDS.forEach(function (id) {
    const level = draft.package_levels[id];
    level.included_service_ids = (level.included_service_ids || []).filter(function (sid) {
      return String(sid).indexOf('mk_') !== 0;
    });
    level.custom_services = (level.custom_services || []).filter(function (c) {
      return c.category_id !== 'makeup_draping';
    });
    level.extra_addons = (level.extra_addons || []).filter(function (item) {
      return String(item.service_id || '').indexOf('mk_') !== 0 && item.category_id !== 'makeup_draping';
    });
  });
}

function muBuildPackageGroupPayload(draft) {
  const package_levels = {};
  MU_PACKAGE_LEVEL_IDS.forEach(function (id) {
    const level = draft.package_levels[id];
    if (!level.enabled) {
      package_levels[id] = { enabled: false, package_level: id };
      return;
    }
    const totals = muBuilderLevelTotals(draft, id);
    package_levels[id] = {
      enabled: true,
      package_level: id,
      package_name: String(level.package_name || '').trim(),
      included_service_ids: (level.included_service_ids || []).slice(),
      custom_services: (level.custom_services || []).map(function (c) {
        return {
          id: c.id,
          category_id: c.category_id,
          label: c.label,
          price_inr: Math.round(+c.price_inr || 0),
        };
      }),
      extra_addons: (level.extra_addons || []).map(function (item) {
        return {
          id: item.id,
          service_id: item.service_id || '',
          category_id: item.category_id,
          label: item.label,
          price_inr: Math.round(+item.price_inr || 0),
        };
      }),
      addon_flags: (level.addon_flags || []).slice(),
      single_services_total_inr: totals.single_services_total_inr,
      package_price_inr: Math.round(+level.package_price_inr || 0),
      offer_enabled: !!level.offerEnabled,
      discount_percent: level.offerEnabled ? Math.round(+level.discountPercent || 0) : 0,
      gst_treatment: level.gstTreatment || 'Included',
    };
  });
  return {
    salon_id: draft.salon_id || MU_BUILDER_SALON_ID,
    section: draft.section,
    gender: draft.gender,
    events_covered: draft.section === 'wedding_related' ? (draft.events_covered || []).slice() : [],
    package_levels: package_levels,
  };
}

function muValidatePackageLevel(draft, levelId, opts) {
  const level = draft.package_levels[levelId];
  const errors = {};
  const requirePrice = !opts || opts.requirePrice !== false;
  if (!level.enabled) return errors;
  if (String(level.package_name || '').trim().length < 2) errors.package_name = 'Enter a package name (at least 2 characters).';
  if ((level.included_service_ids || []).length + (level.custom_services || []).length < 1) {
    errors.services = 'Select at least one service.';
  }
  if (requirePrice && (!level.priceTyped || !(Math.round(+level.package_price_inr || 0) > 0))) {
    errors.package_price_inr = 'Enter the package amount.';
  }
  if (requirePrice && level.offerEnabled) {
    const pct = Math.round(+level.discountPercent || 0);
    if (!(pct >= 1 && pct <= 90)) errors.discountPercent = 'Discount must be 1–90%.';
  }
  return errors;
}

function muValidatePackageGroup(draft) {
  const errors = {};
  if (draft.section !== 'wedding_related' && draft.section !== 'beauty_grooming') {
    errors.section = 'Choose Wedding & Related or Beauty & Grooming.';
  }
  if (draft.gender !== 'female' && draft.gender !== 'male') errors.gender = 'Choose Female or Male.';
  if (draft.section === 'wedding_related' && !(draft.events_covered || []).length) {
    errors.events_covered = 'Select at least one event.';
  }
  const enabled = MU_PACKAGE_LEVEL_IDS.filter(function (id) {
    return draft.package_levels[id].enabled;
  });
  if (!enabled.length) errors.package_levels = 'Turn on at least one Package Level.';
  let firstFail = null;
  enabled.forEach(function (id) {
    const levelErrors = muValidatePackageLevel(draft, id);
    if (Object.keys(levelErrors).length) {
      errors[id] = levelErrors;
      if (!firstFail) firstFail = id;
    }
  });
  return { errors: errors, firstFail: firstFail, ok: !Object.keys(errors).length };
}

function muPackageEventsText(group) {
  if (!group || group.section !== 'wedding_related') return 'Events covered: none';
  const options = (MU_PACKAGE_BUILDER_CATALOG.events_by_gender[group.gender] || []);
  const labels = (group.events_covered || []).map(function (id) {
    const hit = options.find(function (ev) {
      return ev.id === id;
    });
    return hit ? hit.label : id;
  });
  return labels.length ? 'Events covered: ' + labels.join(', ') : 'Events covered: none';
}

function muGroupTitle(group) {
  const enabled = MU_PACKAGE_LEVEL_IDS.map(function (id) {
    return group.package_levels[id];
  }).filter(function (level) {
    return level && level.enabled && level.package_name;
  });
  return (enabled[0] && enabled[0].package_name) || 'Package';
}

function muGroupEnabledSummary(group) {
  return MU_PACKAGE_LEVEL_IDS.filter(function (id) {
    return group.package_levels[id] && group.package_levels[id].enabled;
  })
    .map(function (id) {
      const level = group.package_levels[id];
      return MU_PACKAGE_LEVEL_LABELS[id] + ' ' + inr(level.package_price_inr);
    })
    .join(' · ');
}

function renderDecorPkgFilters() {
  const host = el('muPkgFilters');
  if (!host) return;
  const allowed = ['all'].concat(MU_PACKAGE_LEVEL_IDS);
  if (allowed.indexOf(store.makeupMenu.pkgFilter) < 0) store.makeupMenu.pkgFilter = 'all';
  const filters = [{ id: 'all', label: 'All Package Levels' }].concat(
    MU_PACKAGE_LEVEL_IDS.map(function (id) {
      return { id: id, label: MU_PACKAGE_LEVEL_LABELS[id] };
    })
  );
  host.innerHTML = filters
    .map(function (f) {
      return (
        '<button type="button"' +
        (store.makeupMenu.pkgFilter === f.id ? ' class="on"' : '') +
        ' data-dec-f="' +
        esc(f.id) +
        '">' +
        esc(f.label) +
        '</button>'
      );
    })
    .join('');
  host.querySelectorAll('[data-dec-f]').forEach(function (btn) {
    btn.onclick = function () {
      store.makeupMenu.pkgFilter = btn.getAttribute('data-dec-f');
      saveStore();
      renderDecorPkgFilters();
      renderDecorPackageList();
    };
  });
}

function renderDecorPkgCategoryFilters() {
  const row = el('muPkgCategoryFilters');
  if (!row) return;
  const sel = store.makeupMenu.pkgCategoryFilter || 'all';
  const ids = [
    { id: 'wedding_related', title: 'Wedding & Related', sub: 'Bride or groom events', icon: '💍' },
    { id: 'beauty_grooming', title: 'Beauty & Grooming', sub: 'Salon packages', icon: '💇' },
  ];
  row.innerHTML =
    '<div class="mu-pkg-ev-grid mu-hub-cat-row" role="group" aria-label="Package category">' +
    ids
      .map(function (ui) {
        const on = sel === ui.id;
        return (
          '<button type="button" class="mu-pkg-ev-card' +
          (on ? ' on' : '') +
          '" data-dec-ev="' +
          esc(ui.id) +
          '"><span class="mu-pkg-ev-chk" aria-hidden="true">' +
          (on ? '✓' : '') +
          '</span><span class="mu-pkg-ev-ico" aria-hidden="true">' +
          ui.icon +
          '</span><b>' +
          esc(ui.title) +
          '</b><small>' +
          esc(ui.sub) +
          '</small></button>'
        );
      })
      .join('') +
    '</div>';
  row.querySelectorAll('[data-dec-ev]').forEach(function (btn) {
    btn.onclick = function () {
      const id = btn.getAttribute('data-dec-ev');
      const cur = store.makeupMenu.pkgCategoryFilter || 'all';
      store.makeupMenu.pkgCategoryFilter = cur === id ? 'all' : id;
      saveStore();
      renderDecorPkgCategoryFilters();
      renderDecorPackageList();
    };
  });
}

function renderDecorPackageList() {
  const q = (el('muPkgSearch') && el('muPkgSearch').value ? el('muPkgSearch').value : '').trim().toLowerCase();
  const filter = store.makeupMenu.pkgFilter || 'all';
  let sectionFilter = store.makeupMenu.pkgCategoryFilter || 'all';
  if (sectionFilter === 'wedding') sectionFilter = 'wedding_related';
  if (sectionFilter === 'beauty') sectionFilter = 'beauty_grooming';
  let list = ((store.makeupMenu && store.makeupMenu.packageGroups) || []).slice();
  if (filter !== 'all') {
    list = list.filter(function (g) {
      return g.package_levels && g.package_levels[filter] && g.package_levels[filter].enabled;
    });
  }
  if (sectionFilter !== 'all') {
    list = list.filter(function (g) {
      return g.section === sectionFilter;
    });
  }
  if (q) {
    list = list.filter(function (g) {
      const genderLabel = g.gender === 'male' ? 'men' : 'women';
      return (
        muGroupTitle(g).toLowerCase().indexOf(q) >= 0 ||
        muGroupEnabledSummary(g).toLowerCase().indexOf(q) >= 0 ||
        genderLabel.indexOf(q) >= 0 ||
        muPackageEventsText(g).toLowerCase().indexOf(q) >= 0
      );
    });
  }
  const host = el('muPkgList');
  const stickyPkgCta = el('muHubPkgSticky');
  if (stickyPkgCta) stickyPkgCta.hidden = false;
  if (!host) return;
  el('muHubStat').textContent = list.length + ' package' + (list.length === 1 ? '' : 's');
  if (!list.length) {
    const total = ((store.makeupMenu && store.makeupMenu.packageGroups) || []).length;
    const filtered = total > 0 && (filter !== 'all' || sectionFilter !== 'all' || q);
    host.innerHTML =
      '<div class="mu-empty"><div class="mu-empty-ico">' +
      (filtered ? '🔍' : '💄') +
      '</div><b>' +
      (filtered ? 'No packages match these filters' : 'Create your first package') +
      '</b><p class="sub">' +
      (filtered
        ? 'Try another Package Level or category.'
        : 'Choose Female or Male, pick services, and set one package price. Use + Create Package below.') +
      '</p>' +
      (filtered ? '<button type="button" class="mu-empty-cta" data-mu-clear-filters>Clear filters</button>' : '') +
      '</div>';
    const clear = host.querySelector('[data-mu-clear-filters]');
    if (clear) {
      clear.onclick = function () {
        store.makeupMenu.pkgFilter = 'all';
        store.makeupMenu.pkgCategoryFilter = 'all';
        if (el('muPkgSearch')) el('muPkgSearch').value = '';
        saveStore();
        renderDecorPkgFilters();
        renderDecorPkgCategoryFilters();
        renderDecorPackageList();
      };
    }
    return;
  }
  host.innerHTML = list
    .map(function (g) {
      const sectionLabel = g.section === 'beauty_grooming' ? 'Beauty & Grooming' : 'Wedding & Related';
      const genderLabel = g.gender === 'male' ? 'Men' : 'Women';
      const eventText = muPackageEventsText(g);
      return (
        '<article class="mu-pkg-card" data-dec-pkg="' +
        esc(g.id) +
        '"><div class="mu-pkg-thumb">💄</div><div><div class="mu-pkg-chips"><span class="mu-pkg-ev-chip">' +
        esc(sectionLabel) +
        '</span>' +
        MU_PACKAGE_LEVEL_IDS.filter(function (id) {
          return g.package_levels[id] && g.package_levels[id].enabled;
        })
          .map(function (id) {
            return (
              '<span class="mu-pkg-level ' +
              id +
              '">' +
              esc(MU_PACKAGE_LEVEL_LABELS[id] + ' ' + inr(g.package_levels[id].package_price_inr)) +
              '</span>'
            );
          })
          .join('') +
        '</div><b>' +
        esc(muGroupTitle(g)) +
        '</b><p class="mu-pkg-gender">' +
        esc(genderLabel) +
        '</p><p class="mu-pkg-events">' +
        esc(eventText) +
        '</p><p class="sub">' +
        esc(muGroupEnabledSummary(g) || 'No Package Level on') +
        '</p><div class="mu-pkg-meta"><span class="mu-pill ' +
        (g.status === 'draft' ? 'draft' : 'live') +
        '">' +
        (g.status === 'draft' ? 'Draft' : 'Live') +
        '</span></div><div class="mu-card-actions"><button type="button" data-dec-edit="' +
        esc(g.id) +
        '">Edit</button><button type="button" data-dec-del="' +
        esc(g.id) +
        '">Delete</button></div></div></article>'
      );
    })
    .join('');
  host.querySelectorAll('[data-dec-edit]').forEach(function (btn) {
    btn.onclick = function (e) {
      e.stopPropagation();
      startDecorPackageWizard(btn.getAttribute('data-dec-edit'));
    };
  });
  host.querySelectorAll('[data-dec-del]').forEach(function (btn) {
    btn.onclick = function (e) {
      e.stopPropagation();
      const id = btn.getAttribute('data-dec-del');
      if (!confirm('Delete this package?')) return;
      store.makeupMenu.packageGroups = store.makeupMenu.packageGroups.filter(function (x) {
        return x.id !== id;
      });
      saveStore();
      renderDecorPackageList();
      toast('Package deleted');
    };
  });
}

function muApplyPackageSection(next) {
  const d = muPkgBuilder.draft;
  if (!d || d.section === next) return;
  const prev = d.section;
  d.section = next;
  if (prev === 'wedding_related' && next === 'beauty_grooming') {
    d.events_covered = [];
    muStripMakeupServices(d);
    muRecalcEnabledPackageLevels(d);
  }
  if (next === 'beauty_grooming') d.events_covered = [];
  muPkgBuilder.openCategoryId = null;
}

function renderPackageCategoryPick() {
  const d = muPkgBuilder.draft;
  const grid = el('muPkgCatPickGrid');
  if (!grid || !d) return;
  const cards = [
    { id: 'wedding_related', icon: '💍', title: 'Wedding & Related', sub: 'Bride / groom · wedding, engagement, reception' },
    { id: 'beauty_grooming', icon: '💇', title: 'Beauty & Grooming', sub: 'Hair, skin, beard, waxing and salon packages' },
  ];
  grid.innerHTML = cards
    .map(function (card) {
      const on = d.section === card.id;
      return (
        '<button type="button" class="mu-pkg-ev-card' +
        (on ? ' on' : '') +
        '" data-mu-cat-pick="' +
        card.id +
        '"><span class="mu-pkg-ev-chk" aria-hidden="true">' +
        (on ? '✓' : '') +
        '</span><span class="mu-pkg-ev-ico" aria-hidden="true">' +
        card.icon +
        '</span><b>' +
        esc(card.title) +
        '</b><small>' +
        esc(card.sub) +
        '</small></button>'
      );
    })
    .join('');
  grid.querySelectorAll('[data-mu-cat-pick]').forEach(function (btn) {
    btn.onclick = function () {
      muApplyPackageSection(btn.getAttribute('data-mu-cat-pick'));
      if (el('muPkgCatPickErr')) el('muPkgCatPickErr').hidden = true;
      renderPackageCategoryPick();
    };
  });
}

function startDecorPackageWizard(editId) {
  muPkgBuilder.editId = editId || null;
  muPkgBuilder.openCategoryId = null;
  muPkgBuilder.customFormCategoryId = null;
  muPkgBuilder.errors = {};
  const src = editId ? muFindPackageGroup(editId) : null;
  muPkgBuilder.draft = src ? JSON.parse(JSON.stringify(src)) : muNewPackageGroupDraft();
  MU_PACKAGE_LEVEL_IDS.forEach(function (id) {
    const level = muPkgBuilder.draft.package_levels[id];
    if (level && !level.extra_addons) level.extra_addons = [];
    if (editId && level && Math.round(+level.package_price_inr || 0) > 0) level.priceTyped = true;
  });
  if (el('muPkgBuilderTitle')) el('muPkgBuilderTitle').textContent = editId ? 'Edit Package' : 'Create Package';
  if (editId) {
    renderPackageBuilder();
    show('muPkgBuilder');
    return;
  }
  renderPackageCategoryPick();
  show('muPkgCatPick');
}

function muBuilderMaybeInitActive() {
  const d = muPkgBuilder.draft;
  if (!d || !d.section || !d.gender) return;
  muInitPackageLevel(d, d.active_package_level);
}

function renderPackageBuilder() {
  const d = muPkgBuilder.draft;
  const body = el('muPkgBuilderBody');
  const bar = el('muPkgBuilderBar');
  if (!d || !body || !bar) return;
  muBuilderMaybeInitActive();
  const errors = muPkgBuilder.errors || {};
  const levelId = d.active_package_level;
  const level = muActivePackageLevel(d);
  const events = d.gender ? MU_PACKAGE_BUILDER_CATALOG.events_by_gender[d.gender] : [];
  const cats = muBuilderVisibleCategories(d);
  if (!muPkgBuilder.openCategoryId && cats[0]) muPkgBuilder.openCategoryId = cats[0].id;

  const sectionLabel = d.section === 'beauty_grooming' ? 'Beauty & Grooming' : 'Wedding & Related';
  let html = '';
  html +=
    '<div class="mu-ban" id="muBSection"><span class="mu-ban-ico" aria-hidden="true">' +
    (d.section === 'beauty_grooming' ? '💇' : '💍') +
    '</span><b>' +
    esc(d.section ? sectionLabel : 'Choose category') +
    '</b><button type="button" class="mu-wiz-edit-btn" id="muBChangeSection"><span aria-hidden="true">✎</span> Edit category</button></div>';
  if (errors.section) html += '<p class="mu-b-err pad">' + esc(errors.section) + '</p>';

  html += '<div class="mu-b-sec" id="muBGender"><p class="mu-b-h">Gender</p><div class="mu-b-toggle">';
  html +=
    '<button type="button" data-mu-gender="female"' + (d.gender === 'female' ? ' class="on"' : '') + '>Female</button>';
  html += '<button type="button" data-mu-gender="male"' + (d.gender === 'male' ? ' class="on"' : '') + '>Male</button></div>';
  if (errors.gender) html += '<p class="mu-b-err">' + esc(errors.gender) + '</p>';
  html += '</div>';

  if (d.section === 'wedding_related' && d.gender) {
    html += '<div class="mu-b-sec" id="muBEvents"><p class="mu-b-h">Events covered</p><div class="mu-b-chips">';
    events.forEach(function (ev) {
      const on = (d.events_covered || []).indexOf(ev.id) >= 0;
      html +=
        '<button type="button" class="mu-b-chip' +
        (on ? ' on' : '') +
        '" data-mu-event="' +
        esc(ev.id) +
        '">' +
        esc(ev.label) +
        '</button>';
    });
    html += '</div>';
    if (errors.events_covered) html += '<p class="mu-b-err">' + esc(errors.events_covered) + '</p>';
    html += '</div>';
  }

  html += '<div class="mu-b-sec" id="muBLevels"><p class="mu-b-h">Package Level</p><div class="mu-b-level-toggles">';
  MU_PACKAGE_LEVEL_IDS.forEach(function (id) {
    const lv = d.package_levels[id];
    html +=
      '<div class="mu-b-level-row' +
      (levelId === id && lv.enabled ? ' on' : '') +
      '"><button type="button" class="mu-b-level-name" data-mu-level="' +
      id +
      '">' +
      MU_PACKAGE_LEVEL_LABELS[id] +
      '</button><label class="mu-b-sw"><input type="checkbox" data-mu-level-toggle="' +
      id +
      '"' +
      (lv.enabled ? ' checked' : '') +
      ' aria-label="' +
      MU_PACKAGE_LEVEL_LABELS[id] +
      '"><span></span></label></div>';
  });
  html += '</div>';
  if (errors.package_levels) html += '<p class="mu-b-err">' + esc(errors.package_levels) + '</p>';
  html += '</div>';

  if (d.section && d.gender && level.enabled) {
    const levelErrors = errors[levelId] || {};
    html += '<div class="mu-b-sec" id="muBName"><p class="mu-b-h">Package name</p>';
    html +=
      '<input id="muBPackageName" value="' +
      esc(level.package_name || '') +
      '" placeholder="Package name" style="width:100%;padding:12px;border:1.5px solid var(--line);border-radius:12px;font:inherit">';
    if (levelErrors.package_name) html += '<p class="mu-b-err">' + esc(levelErrors.package_name) + '</p>';
    html += '</div>';

    cats.forEach(function (cat) {
      const services = muBuilderVisibleServices(cat, d.gender);
      const selectedCount =
        services.filter(function (s) {
          return (level.included_service_ids || []).indexOf(s.id) >= 0;
        }).length +
        (level.custom_services || []).filter(function (c) {
          return c.category_id === cat.id;
        }).length;
      const open = muPkgBuilder.openCategoryId === cat.id;
      html += '<details class="mu-b-acc" data-mu-cat="' + esc(cat.id) + '"' + (open ? ' open' : '') + '>';
      html +=
        '<summary><span>' +
        esc(cat.label) +
        '</span><span>' +
        selectedCount +
        ' selected</span></summary>';
      services.forEach(function (svc) {
        const checked = (level.included_service_ids || []).indexOf(svc.id) >= 0;
        html +=
          '<label class="mu-b-svc"><input type="checkbox" data-mu-svc="' +
          esc(svc.id) +
          '"' +
          (checked ? ' checked' : '') +
          '><span><b>' +
          esc(svc.label) +
          '</b></span></label>';
      });
      (level.custom_services || [])
        .filter(function (c) {
          return c.category_id === cat.id;
        })
        .forEach(function (c) {
          html +=
            '<div class="mu-b-svc"><span></span><span style="flex:1"><b>' +
            esc(c.label) +
            '</b></span><button type="button" class="mu-link" data-mu-del-custom="' +
            esc(c.id) +
            '">Remove</button></div>';
        });
      html += '<div class="mu-b-custom">';
      if (muPkgBuilder.customFormCategoryId === cat.id) {
        html +=
          '<input id="muBCustomLabel" placeholder="Custom service name" style="width:100%;padding:10px;border:1.5px solid var(--line);border-radius:10px;font:inherit">';
        html +=
          '<button type="button" class="btn btn-mu" id="muBCustomAdd" data-mu-custom-cat="' +
          esc(cat.id) +
          '" style="width:100%;margin-top:8px">Add</button>';
      } else {
        html +=
          '<button type="button" class="mu-link" data-mu-custom-open="' +
          esc(cat.id) +
          '">+ Add custom service</button>';
      }
      html += '</div></details>';
    });
    if ((errors[levelId] || {}).services) {
      html += '<p class="mu-b-err pad" id="muBServicesErr">' + esc(errors[levelId].services) + '</p>';
    }

  } else if (!d.section || !d.gender) {
    html += '<p class="sub pad" style="margin:12px 0">Choose a section and gender to load Package Level presets and services.</p>';
  } else {
    html += '<p class="sub pad" style="margin:12px 0">Turn on at least one Package Level to choose services.</p>';
  }

  body.innerHTML = html;

  let barHtml = '';
  if (d.section && d.gender && level.enabled && (levelId === 'basic' || levelId === 'standard')) {
    barHtml += '<div class="mu-b-actions">';
    barHtml += '<button type="button" class="btn btn-ghost" id="muBCopyNext">Save &amp; Copy to Next Package Level</button>';
    barHtml += '<button type="button" class="btn btn-mu" id="muBNextAddons">Next: Extra add-ons →</button></div>';
  } else {
    barHtml += '<button type="button" class="btn btn-mu" id="muBNextAddons" style="width:100%">Next: Extra add-ons →</button>';
  }
  bar.innerHTML = barHtml;
  bindPackageBuilderUi();
}

function muSyncBuilderNameAndPrice() {
  const d = muPkgBuilder.draft;
  const level = muActivePackageLevel(d);
  if (el('muBPackageName')) level.package_name = el('muBPackageName').value;
  if (el('muBPackagePrice')) level.package_price_inr = Math.round(+el('muBPackagePrice').value || 0);
}

function muClearBuilderErrors() {
  muPkgBuilder.errors = {};
}

function bindPackageBuilderUi() {
  const d = muPkgBuilder.draft;
  const body = el('muPkgBuilderBody');
  if (el('muBChangeSection')) {
    el('muBChangeSection').onclick = function () {
      muClearBuilderErrors();
      muSyncBuilderNameAndPrice();
      renderPackageCategoryPick();
      show('muPkgCatPick');
    };
  }
  body.querySelectorAll('[data-mu-gender]').forEach(function (btn) {
    btn.onclick = function () {
      muClearBuilderErrors();
      muSyncBuilderNameAndPrice();
      const next = btn.getAttribute('data-mu-gender');
      if (d.gender === next) return;
      if (d.gender && muPackageLevelHasWork(d)) {
        if (!confirm('Switching gender will reset selected events and services. Continue?')) return;
        d.events_covered = [];
        muResetPackageLevels(d);
      }
      d.gender = next;
      muPkgBuilder.openCategoryId = null;
      renderPackageBuilder();
    };
  });
  body.querySelectorAll('[data-mu-event]').forEach(function (btn) {
    btn.onclick = function () {
      muClearBuilderErrors();
      muSyncBuilderNameAndPrice();
      const id = btn.getAttribute('data-mu-event');
      const i = d.events_covered.indexOf(id);
      if (i >= 0) d.events_covered.splice(i, 1);
      else d.events_covered.push(id);
      renderPackageBuilder();
    };
  });
  body.querySelectorAll('[data-mu-level]').forEach(function (btn) {
    btn.onclick = function () {
      muClearBuilderErrors();
      muSyncBuilderNameAndPrice();
      const id = btn.getAttribute('data-mu-level');
      d.active_package_level = id;
      renderPackageBuilder();
    };
  });
  body.querySelectorAll('[data-mu-level-toggle]').forEach(function (input) {
    input.onchange = function () {
      muClearBuilderErrors();
      muSyncBuilderNameAndPrice();
      const id = input.getAttribute('data-mu-level-toggle');
      const lv = d.package_levels[id];
      lv.enabled = !!input.checked;
      if (lv.enabled) {
        d.active_package_level = id;
        muInitPackageLevel(d, id);
      } else if (d.active_package_level === id) {
        const nextOn = MU_PACKAGE_LEVEL_IDS.find(function (other) {
          return d.package_levels[other] && d.package_levels[other].enabled;
        });
        if (nextOn) d.active_package_level = nextOn;
      }
      renderPackageBuilder();
    };
  });
  if (el('muBPackageName')) {
    el('muBPackageName').oninput = function () {
      muClearBuilderErrors();
      muActivePackageLevel(d).package_name = el('muBPackageName').value;
    };
  }
  body.querySelectorAll('details.mu-b-acc').forEach(function (det) {
    det.addEventListener('toggle', function () {
      if (det.open) muPkgBuilder.openCategoryId = det.getAttribute('data-mu-cat');
    });
  });
  body.querySelectorAll('[data-mu-svc]').forEach(function (box) {
    box.onchange = function () {
      muClearBuilderErrors();
      muSyncBuilderNameAndPrice();
      const level = muActivePackageLevel(d);
      const id = box.getAttribute('data-mu-svc');
      const i = level.included_service_ids.indexOf(id);
      if (box.checked && i < 0) level.included_service_ids.push(id);
      if (!box.checked && i >= 0) level.included_service_ids.splice(i, 1);
      if (box.checked) {
        level.extra_addons = (level.extra_addons || []).filter(function (item) {
          return item.service_id !== id;
        });
      }
      muApplySuggestedFlags(level);
      muRecalcPackageLevelPrice(d, d.active_package_level, false);
      renderPackageBuilder();
    };
  });
  body.querySelectorAll('[data-mu-custom-open]').forEach(function (btn) {
    btn.onclick = function () {
      muSyncBuilderNameAndPrice();
      muPkgBuilder.customFormCategoryId = btn.getAttribute('data-mu-custom-open');
      muPkgBuilder.openCategoryId = muPkgBuilder.customFormCategoryId;
      renderPackageBuilder();
    };
  });
  if (el('muBCustomAdd')) {
    el('muBCustomAdd').onclick = function () {
      muSyncBuilderNameAndPrice();
      const label = (el('muBCustomLabel').value || '').trim();
      if (label.length < 2) {
        toast('Enter a custom service name.');
        return;
      }
      muActivePackageLevel(d).custom_services.push({
        id: uid('csvc'),
        category_id: el('muBCustomAdd').getAttribute('data-mu-custom-cat'),
        label: label,
        price_inr: 0,
      });
      muPkgBuilder.customFormCategoryId = null;
      muRecalcPackageLevelPrice(d, d.active_package_level, false);
      renderPackageBuilder();
    };
  }
  body.querySelectorAll('[data-mu-del-custom]').forEach(function (btn) {
    btn.onclick = function () {
      muSyncBuilderNameAndPrice();
      const id = btn.getAttribute('data-mu-del-custom');
      const level = muActivePackageLevel(d);
      level.custom_services = level.custom_services.filter(function (c) {
        return c.id !== id;
      });
      muRecalcPackageLevelPrice(d, d.active_package_level, false);
      renderPackageBuilder();
    };
  });
  if (el('muBPackagePrice')) {
    el('muBPackagePrice').oninput = function () {
      muClearBuilderErrors();
      muActivePackageLevel(d).package_price_inr = Math.round(+el('muBPackagePrice').value || 0);
    };
  }
  if (el('muBCopyNext')) {
    el('muBCopyNext').onclick = function () {
      muSyncBuilderNameAndPrice();
      const currentId = d.active_package_level;
      const levelErrors = muValidatePackageLevel(
        Object.assign({}, d, {
          package_levels: d.package_levels,
        }),
        currentId,
        { requirePrice: false }
      );
      const level = d.package_levels[currentId];
      if (!level.enabled) {
        toast('Turn on this Package Level before copying.');
        return;
      }
      if (Object.keys(levelErrors).length) {
        muPkgBuilder.errors = {};
        muPkgBuilder.errors[currentId] = levelErrors;
        renderPackageBuilder();
        const errNode = el('muBName') || el('muBServicesErr');
        if (errNode) errNode.scrollIntoView({ block: 'center' });
        return;
      }
      const nextId = currentId === 'basic' ? 'standard' : 'premium';
      const next = d.package_levels[nextId];
      const preset = muBuilderPreset(d, nextId);
      const merged = [];
      (level.included_service_ids || [])
        .concat(next.included_service_ids || [])
        .concat((preset && preset.service_ids) || [])
        .forEach(function (id) {
          if (merged.indexOf(id) < 0) merged.push(id);
        });
      const customMerged = [];
      (next.custom_services || []).concat(level.custom_services || []).forEach(function (item) {
        const exists = customMerged.some(function (c) {
          return c.id === item.id || (c.category_id === item.category_id && c.label === item.label);
        });
        if (!exists) customMerged.push(JSON.parse(JSON.stringify(item)));
      });
      const flagMerged = (next.addon_flags || []).slice();
      (level.addon_flags || []).forEach(function (flag) {
        if (flagMerged.indexOf(flag) < 0) flagMerged.push(flag);
      });
      next.enabled = true;
      next.initialized = true;
      next.included_service_ids = merged;
      next.custom_services = customMerged;
      const addonMerged = (next.extra_addons || []).slice();
      (level.extra_addons || []).forEach(function (item) {
        const exists = addonMerged.some(function (row) {
          return (item.service_id && row.service_id === item.service_id) || (!item.service_id && row.label === item.label);
        });
        if (!exists) addonMerged.push(JSON.parse(JSON.stringify(item)));
      });
      next.extra_addons = addonMerged.filter(function (item) {
        return !item.service_id || merged.indexOf(item.service_id) < 0;
      });
      next.addon_flags = flagMerged;
      if (!String(next.package_name || '').trim()) {
        next.package_name = (preset && preset.default_name) || level.package_name;
      }
      muApplySuggestedFlags(next);
      d.active_package_level = nextId;
      muRecalcPackageLevelPrice(d, nextId, true);
      muPkgBuilder.errors = {};
      renderPackageBuilder();
      toast('Copied to ' + MU_PACKAGE_LEVEL_LABELS[nextId]);
    };
  }
  if (el('muBNextAddons')) {
    el('muBNextAddons').onclick = function () {
      muSyncBuilderNameAndPrice();
      if (!d.section || !d.gender) {
        toast('Choose gender before extra add-ons.');
        return;
      }
      const enabled = MU_PACKAGE_LEVEL_IDS.filter(function (id) {
        return d.package_levels[id] && d.package_levels[id].enabled;
      });
      if (!enabled.length) {
        muPkgBuilder.errors = { package_levels: 'Select at least one Package Level.' };
        renderPackageBuilder();
        toast('Select at least one Package Level.');
        return;
      }
      if (enabled.indexOf(d.active_package_level) < 0) d.active_package_level = enabled[0];
      renderPackageAddons();
      show('muPkgAddons');
    };
  }
}

function muFindExtraAddon(level, serviceId) {
  return (level.extra_addons || []).find(function (item) {
    return item.service_id === serviceId;
  });
}

function renderPackageAddons() {
  const d = muPkgBuilder.draft;
  const body = el('muPkgAddonsBody');
  const bar = el('muPkgAddonsBar');
  if (!d || !body || !bar) return;
  const level = muActivePackageLevel(d);
  if (!level.extra_addons) level.extra_addons = [];
  level.addon_flags = (level.addon_flags || []).filter(function (id) {
    return MU_PACKAGE_BUILDER_CATALOG.addon_flags.some(function (flag) {
      return flag.id === id;
    });
  });
  const cats = muBuilderVisibleCategories(d);
  let html = '<p class="sub pad" style="margin:12px 0 4px">Optional extras for ' +
    esc(MU_PACKAGE_LEVEL_LABELS[d.active_package_level]) +
    '. These are not inside the package price. Set one price for each extra.</p>';
  cats.forEach(function (cat) {
    const services = muBuilderVisibleServices(cat, d.gender).filter(function (svc) {
      return (level.included_service_ids || []).indexOf(svc.id) < 0;
    });
    const custom = level.extra_addons.filter(function (item) {
      return !item.service_id && item.category_id === cat.id;
    });
    const selected =
      services.filter(function (svc) {
        return !!muFindExtraAddon(level, svc.id);
      }).length + custom.length;
    html += '<details class="mu-b-acc" open><summary><span>' + esc(cat.label) + '</span><span>' + selected + ' selected</span></summary>';
    services.forEach(function (svc) {
      const extra = muFindExtraAddon(level, svc.id);
      html +=
        '<label class="mu-b-svc"><input type="checkbox" data-mu-addon="' +
        esc(svc.id) +
        '"' +
        (extra ? ' checked' : '') +
        '><span><b>' +
        esc(svc.label) +
        '</b></span></label>';
      if (extra) {
        html +=
          '<div class="mu-addon-price"><span class="sub">Extra price ₹</span><input type="number" min="0" inputmode="numeric" data-mu-addon-price="' +
          esc(svc.id) +
          '" value="' +
          (extra.price_inr || '') +
          '"></div>';
      }
    });
    custom.forEach(function (item) {
      html +=
        '<div class="mu-b-svc"><span></span><span style="flex:1"><b>' +
        esc(item.label) +
        '</b></span><button type="button" class="mu-link" data-mu-del-addon="' +
        esc(item.id) +
        '">Remove</button></div>';
      html +=
        '<div class="mu-addon-price"><span class="sub">Extra price ₹</span><input type="number" min="0" inputmode="numeric" data-mu-addon-price-id="' +
        esc(item.id) +
        '" value="' +
        (item.price_inr || '') +
        '"></div>';
    });
    html +=
      '<div class="mu-b-custom"><button type="button" class="mu-link" data-mu-addon-custom="' +
      esc(cat.id) +
      '">+ Add custom add-on</button></div></details>';
  });
  const pricedExtras = (MU_PACKAGE_BUILDER_CATALOG.priced_extras || []).filter(function (item) {
    return item.genders.indexOf(d.gender) >= 0;
  });
  if (pricedExtras.length) {
    const pricedSelected = pricedExtras.filter(function (item) {
      return !!muFindExtraAddon(level, item.id);
    }).length;
    html += '<details class="mu-b-acc" open><summary><span>Long hair &amp; wax upgrade</span><span>' + pricedSelected + ' selected</span></summary>';
    pricedExtras.forEach(function (item) {
      const extra = muFindExtraAddon(level, item.id);
      html +=
        '<label class="mu-b-svc"><input type="checkbox" data-mu-addon="' +
        esc(item.id) +
        '"' +
        (extra ? ' checked' : '') +
        '><span><b>' +
        esc(item.label) +
        '</b></span></label>';
      if (extra) {
        html +=
          '<div class="mu-addon-price"><span class="sub">Amount ₹</span><input type="number" min="0" inputmode="numeric" data-mu-addon-price="' +
          esc(item.id) +
          '" value="' +
          (extra.price_inr || '') +
          '" placeholder="Type amount"></div>';
      }
    });
    html += '</details>';
  }
  if (muPkgBuilder.addonCustomCategoryId) {
    html +=
      '<div class="mu-b-sec"><p class="mu-b-h">Custom add-on</p><input id="muAddonCustomLabel" placeholder="Add-on name" style="width:100%;padding:12px;border:1.5px solid var(--line);border-radius:12px;font:inherit"><input id="muAddonCustomPrice" type="number" min="0" inputmode="numeric" placeholder="Extra price ₹" style="width:100%;margin-top:8px;padding:12px;border:1.5px solid var(--line);border-radius:12px;font:inherit"><button type="button" class="btn btn-mu" id="muAddonCustomAdd" style="width:100%;margin-top:8px">Add</button></div>';
  }
  html += '<div class="mu-b-sec" id="muBFlags"><p class="mu-b-h">Extra charges</p><div class="mu-b-chips">';
  MU_PACKAGE_BUILDER_CATALOG.addon_flags.forEach(function (flag) {
    const on = (level.addon_flags || []).indexOf(flag.id) >= 0;
    html +=
      '<button type="button" class="mu-b-chip' +
      (on ? ' on' : '') +
      '" data-mu-flag="' +
      esc(flag.id) +
      '">' +
      esc(flag.label) +
      '</button>';
  });
  html += '</div></div>';
  if (muPkgBuilder.addonError) html += '<p class="mu-b-err pad" id="muAddonErr">' + esc(muPkgBuilder.addonError) + '</p>';
  body.innerHTML = html;
  bar.innerHTML = '<button type="button" class="btn btn-mu" id="muAddonNextPrice" style="width:100%">Next: Package price →</button>';
  bindPackageAddonsUi();
}

function muSyncAddonPrices() {
  const level = muActivePackageLevel(muPkgBuilder.draft);
  document.querySelectorAll('[data-mu-addon-price]').forEach(function (input) {
    const extra = muFindExtraAddon(level, input.getAttribute('data-mu-addon-price'));
    if (extra) extra.price_inr = Math.round(+input.value || 0);
  });
  document.querySelectorAll('[data-mu-addon-price-id]').forEach(function (input) {
    const extra = (level.extra_addons || []).find(function (item) {
      return item.id === input.getAttribute('data-mu-addon-price-id');
    });
    if (extra) extra.price_inr = Math.round(+input.value || 0);
  });
}

function bindPackageAddonsUi() {
  const d = muPkgBuilder.draft;
  const level = muActivePackageLevel(d);
  const body = el('muPkgAddonsBody');
  body.querySelectorAll('[data-mu-addon]').forEach(function (box) {
    box.onchange = function () {
      muSyncAddonPrices();
      const id = box.getAttribute('data-mu-addon');
      const hit = muFindBuilderService(id);
      const priced = (MU_PACKAGE_BUILDER_CATALOG.priced_extras || []).find(function (item) {
        return item.id === id;
      });
      if (box.checked) {
        if (!muFindExtraAddon(level, id)) {
          const unit = priced ? 0 : hit ? muBuilderUnitPrice(hit.service, d.gender).amount : 0;
          level.extra_addons.push({
            id: uid('addon'),
            service_id: id,
            category_id: priced ? 'priced_extras' : hit ? hit.category.id : '',
            label: priced ? priced.label : hit ? hit.service.label : id,
            price_inr: unit,
          });
        }
      } else {
        level.extra_addons = level.extra_addons.filter(function (item) {
          return item.service_id !== id;
        });
      }
      muPkgBuilder.addonError = '';
      renderPackageAddons();
    };
  });
  body.querySelectorAll('[data-mu-addon-price], [data-mu-addon-price-id]').forEach(function (input) {
    input.oninput = function () {
      muSyncAddonPrices();
    };
  });
  body.querySelectorAll('[data-mu-addon-custom]').forEach(function (btn) {
    btn.onclick = function () {
      muSyncAddonPrices();
      muPkgBuilder.addonCustomCategoryId = btn.getAttribute('data-mu-addon-custom');
      renderPackageAddons();
    };
  });
  if (el('muAddonCustomAdd')) {
    el('muAddonCustomAdd').onclick = function () {
      const label = (el('muAddonCustomLabel').value || '').trim();
      const price = Math.round(+el('muAddonCustomPrice').value || 0);
      if (label.length < 2 || !(price > 0)) {
        toast('Enter an add-on name and one price.');
        return;
      }
      level.extra_addons.push({
        id: uid('addon'),
        service_id: '',
        category_id: muPkgBuilder.addonCustomCategoryId,
        label: label,
        price_inr: price,
      });
      muPkgBuilder.addonCustomCategoryId = null;
      renderPackageAddons();
    };
  }
  body.querySelectorAll('[data-mu-del-addon]').forEach(function (btn) {
    btn.onclick = function () {
      muSyncAddonPrices();
      const id = btn.getAttribute('data-mu-del-addon');
      level.extra_addons = level.extra_addons.filter(function (item) {
        return item.id !== id;
      });
      renderPackageAddons();
    };
  });
  body.querySelectorAll('[data-mu-flag]').forEach(function (btn) {
    btn.onclick = function () {
      muSyncAddonPrices();
      const id = btn.getAttribute('data-mu-flag');
      const i = level.addon_flags.indexOf(id);
      if (i >= 0) level.addon_flags.splice(i, 1);
      else level.addon_flags.push(id);
      renderPackageAddons();
    };
  });
  if (el('muAddonNextPrice')) {
    el('muAddonNextPrice').onclick = function () {
      muSyncAddonPrices();
      const badAddon = (level.extra_addons || []).some(function (item) {
        return !(Math.round(+item.price_inr || 0) > 0);
      });
      if (badAddon) {
        muPkgBuilder.addonError = 'Enter one price for each extra add-on.';
        renderPackageAddons();
        return;
      }
      muPkgBuilder.addonError = '';
      renderPackagePrice();
      show('muPkgStep4');
    };
  }
}

function muLevelOfferPrice(level) {
  const base = Math.round(+level.package_price_inr || 0);
  const pct = level.offerEnabled ? Math.min(90, Math.max(0, Math.round(+level.discountPercent || 0))) : 0;
  const offer = pct ? Math.round(base * (1 - pct / 100)) : base;
  return { base: base, pct: pct, offer: offer };
}

function muPackagePriceFieldValue(level) {
  if (!level || !level.priceTyped) return '';
  const n = Math.round(+level.package_price_inr || 0);
  return n > 0 ? String(n) : '';
}

function muSyncPackagePriceUi() {
  const d = muPkgBuilder.draft;
  if (!d || !el('muPkgListPrice')) return;
  const level = muActivePackageLevel(d);
  const raw = el('muPkgListPrice').value;
  if (raw === '') {
    level.package_price_inr = 0;
    level.priceTyped = false;
  } else {
    level.package_price_inr = Math.round(+raw || 0);
    level.priceTyped = level.package_price_inr > 0;
  }
  if (el('muOfferOn')) level.offerEnabled = !!el('muOfferOn').checked;
  if (el('muOfferPct')) level.discountPercent = el('muOfferPct').value;
  const gstOn = el('muPkgGstIncluded');
  if (gstOn) {
    if (gstOn.checked) level.gstTreatment = 'Included';
    else {
      const picked = document.querySelector('input[name="muPkgGstMode"]:checked');
      level.gstTreatment = picked && picked.value === 'Not Applicable' ? 'Not Applicable' : 'Additional';
    }
  }
}

function muPackageCategoryEmoji(categoryId) {
  const map = {
    makeup_draping: '💄',
    hair_styling: '💇‍♀️',
    beard_shave: '✂️',
    skin_facial: '✨',
    hair_removal: '🕯️',
    hands_feet_massage: '💅',
    priced_extras: '➕',
  };
  return map[categoryId] || '✨';
}

function muPackagePreviewSummary(draft, levelId) {
  const section = draft.section === 'beauty_grooming' ? 'Beauty & Grooming' : 'Wedding & Related';
  const parts = [MU_PACKAGE_LEVEL_LABELS[levelId], section];
  if (draft.section === 'wedding_related') {
    const options = MU_PACKAGE_BUILDER_CATALOG.events_by_gender[draft.gender] || [];
    (draft.events_covered || []).forEach(function (id) {
      const hit = options.find(function (ev) {
        return ev.id === id;
      });
      parts.push(hit ? hit.label : id);
    });
  }
  return parts.join(' · ');
}

function muPaintPackagePriceSummary() {
  const d = muPkgBuilder.draft;
  if (!d) return;
  const level = muActivePackageLevel(d);
  const host = el('muTierPreview');
  const live = el('muOfferLivePreview');
  const gstLive = el('muPkgGstLivePreview');
  if (!host) return;
  const priced = muLevelOfferPrice(level);
  const shown = level.priceTyped ? priced.base : 0;
  if (live) {
    if (!level.offerEnabled) {
      live.hidden = true;
      live.innerHTML = '';
    } else if (!shown) {
      live.hidden = false;
      live.innerHTML = '<p class="sub" style="margin:0">Enter the package amount above first.</p>';
    } else if (!priced.pct) {
      live.hidden = false;
      live.innerHTML = '<p class="sub" style="margin:0">Type discount % — original and offer price will show here.</p>';
    } else {
      live.hidden = false;
      live.innerHTML =
        '<p class="lbl">Customer sees</p><div class="mu-offer-price"><s>' +
        inr(priced.base) +
        '</s><b>' +
        inr(priced.offer) +
        '</b><span class="mu-off">-' +
        priced.pct +
        '%</span></div>';
    }
  }
  if (gstLive) {
    if (typeof muGstShowsOnCustomerPreview === 'function' && !muGstShowsOnCustomerPreview(level.gstTreatment)) {
      gstLive.hidden = true;
      gstLive.innerHTML = '';
    } else {
      gstLive.hidden = false;
      gstLive.innerHTML =
        '<p class="lbl" style="margin:0 0 8px">Customer sees (GST)</p>' +
        (typeof muGstPreviewHtml === 'function' ? muGstPreviewHtml(level.gstTreatment || 'Included') : '');
    }
  }
  if (!shown) {
    host.innerHTML = '<p class="sub">Enter the package amount above.</p>';
    return;
  }
  host.innerHTML =
    '<p class="lbl" style="margin:0 0 8px">Summary</p><div class="dec-tier-row"><span>' +
    esc(MU_PACKAGE_LEVEL_LABELS[d.active_package_level]) +
    ' package</span><span class="mu-offer-price">' +
    (priced.pct
      ? '<s>' + inr(priced.base) + '</s> <b>' + inr(priced.offer) + '</b> <span class="mu-off">-' + priced.pct + '%</span>'
      : '<b>' + inr(priced.base) + '</b>') +
    '</span></div>';
}

function muGoPackagePreview() {
  const d = muPkgBuilder.draft;
  muSyncPackagePriceUi();
  const result = muValidatePackageGroup(d);
  muPkgBuilder.errors = result.errors;
  if (!result.ok) {
    if (result.firstFail) {
      d.active_package_level = result.firstFail;
      const levelErrors = result.errors[result.firstFail] || {};
      if (levelErrors.package_price_inr || levelErrors.discountPercent) {
        renderPackagePrice();
        toast('Check the highlighted fields.');
        return;
      }
    }
    publishPackageBuilder('live');
    return;
  }
  renderPackagePreview();
  show('muPkgStep5');
}

function renderPackagePrice() {
  const d = muPkgBuilder.draft;
  if (!d || !el('muPkgListPrice')) return;
  if (!d.package_levels[d.active_package_level] || !d.package_levels[d.active_package_level].enabled) {
    const firstOn = MU_PACKAGE_LEVEL_IDS.find(function (id) {
      return d.package_levels[id] && d.package_levels[id].enabled;
    });
    if (firstOn) d.active_package_level = firstOn;
  }
  const levelId = d.active_package_level;
  const level = muActivePackageLevel(d);
  if (!level.gstTreatment) level.gstTreatment = 'Included';
  const errors = (muPkgBuilder.errors && muPkgBuilder.errors[levelId]) || {};
  const levelLabel = MU_PACKAGE_LEVEL_LABELS[levelId] || 'Standard';
  if (el('muPkgPriceIntro')) {
    el('muPkgPriceIntro').textContent =
      'Price for this ' + levelLabel + ' package. Add a separate package card for each level (Basic, Standard, Premium).';
  }
  if (el('muPkgPriceLabel')) el('muPkgPriceLabel').textContent = levelLabel + ' package amount (₹) *';
  el('muPkgListPrice').value = muPackagePriceFieldValue(level);
  el('muPkgListPrice').placeholder = '40,000';
  if (el('muOfferOn')) el('muOfferOn').checked = !!level.offerEnabled;
  if (el('muOfferFields')) el('muOfferFields').hidden = !level.offerEnabled;
  if (el('muOfferPct')) el('muOfferPct').value = level.discountPercent === '' || level.discountPercent == null ? '' : level.discountPercent;
  if (el('muPkgGstIncluded')) el('muPkgGstIncluded').checked = level.gstTreatment === 'Included';
  if (el('muPkgGstExtraOpts')) el('muPkgGstExtraOpts').hidden = level.gstTreatment === 'Included';
  const mode = level.gstTreatment === 'Not Applicable' ? 'Not Applicable' : 'Additional';
  document.querySelectorAll('input[name="muPkgGstMode"]').forEach(function (r) {
    r.checked = r.value === mode;
  });
  const priceErr = el('muPkgPriceErr');
  if (priceErr) {
    priceErr.hidden = !errors.package_price_inr;
    priceErr.textContent = errors.package_price_inr || '';
  }
  const offerErr = el('muPkgOfferErr');
  if (offerErr) {
    offerErr.hidden = !errors.discountPercent;
    offerErr.textContent = errors.discountPercent || '';
  }
  const enabled = MU_PACKAGE_LEVEL_IDS.filter(function (id) {
    return d.package_levels[id] && d.package_levels[id].enabled;
  });
  const levelHost = el('muPkgPriceLevels');
  if (levelHost) {
    if (enabled.length < 2) {
      levelHost.hidden = true;
      levelHost.innerHTML = '';
    } else {
      levelHost.hidden = false;
      let html = '<div class="mu-b-levels">';
      enabled.forEach(function (id) {
        const lv = d.package_levels[id];
        html +=
          '<button type="button" class="mu-b-level' +
          (levelId === id ? ' on' : '') +
          '" data-mu-price-level="' +
          id +
          '"><b>' +
          MU_PACKAGE_LEVEL_LABELS[id] +
          '</b><small class="on">' +
          (lv.priceTyped && lv.package_price_inr ? esc(inr(lv.package_price_inr)) : 'Set price') +
          '</small></button>';
      });
      html += '</div>';
      levelHost.innerHTML = html;
      levelHost.querySelectorAll('[data-mu-price-level]').forEach(function (btn) {
        btn.onclick = function () {
          muSyncPackagePriceUi();
          d.active_package_level = btn.getAttribute('data-mu-price-level');
          renderPackagePrice();
        };
      });
    }
  }
  muPaintPackagePriceSummary();
}

function muPreviewIncludedGroups(level) {
  const groups = [];
  const byCat = {};
  (level.included_service_ids || []).forEach(function (sid) {
    const hit = muFindBuilderService(sid);
    const catId = hit ? hit.category.id : 'other';
    if (!byCat[catId]) {
      byCat[catId] = {
        id: catId,
        title: hit ? hit.category.label : 'Included',
        emoji: muPackageCategoryEmoji(catId),
        items: [],
      };
      groups.push(byCat[catId]);
    }
    byCat[catId].items.push(hit ? hit.service.label : sid);
  });
  (level.custom_services || []).forEach(function (c) {
    const catId = c.category_id || 'other';
    if (!byCat[catId]) {
      const cat = MU_PACKAGE_BUILDER_CATALOG.categories.find(function (row) {
        return row.id === catId;
      });
      byCat[catId] = {
        id: catId,
        title: cat ? cat.label : 'Custom',
        emoji: muPackageCategoryEmoji(catId),
        items: [],
      };
      groups.push(byCat[catId]);
    }
    byCat[catId].items.push(c.label);
  });
  return groups;
}

function renderPackagePreview() {
  const d = muPkgBuilder.draft;
  const body = el('muPkgPreviewBody');
  if (!d || !body) return;
  let html = '';
  MU_PACKAGE_LEVEL_IDS.forEach(function (id) {
    const level = d.package_levels[id];
    if (!level.enabled) return;
    const priced = muLevelOfferPrice(level);
    const includedCount = (level.included_service_ids || []).length + (level.custom_services || []).length;
    const extras = level.extra_addons || [];
    html += '<div class="mu-preview-hero">🎀</div>';
    html += '<h2 style="margin:8px 0;font-size:18px;color:var(--mu-navy)">' + esc(level.package_name || 'Package') + '</h2>';
    html +=
      '<div class="mu-pkg-chips" style="margin:8px 0"><span class="mu-pkg-level ' +
      id +
      '">' +
      esc(MU_PACKAGE_LEVEL_LABELS[id]) +
      '</span></div>';
    html += '<p class="sub">' + esc(muPackagePreviewSummary(d, id)) + '</p>';
    html +=
      '<div class="mu-preview-price">' +
      (priced.pct
        ? '<s>' + inr(priced.base) + '</s> <b>' + inr(priced.offer) + '</b> <span class="mu-off">-' + priced.pct + '%</span>'
        : '<b>' + inr(priced.base) + '</b>') +
      '</div>';
    if (typeof muGstListingHtml === 'function') html += muGstListingHtml(level.gstTreatment);
    html +=
      '<p class="mu-sec-h">Package price</p><div class="dec-tier-row"><span>' +
      esc(MU_PACKAGE_LEVEL_LABELS[id]) +
      '</span><span class="mu-offer-price">' +
      (priced.pct
        ? '<s>' + inr(priced.base) + '</s> <b>' + inr(priced.offer) + '</b> <span class="mu-off">-' + priced.pct + '%</span>'
        : '<b>' + inr(priced.base) + '</b>') +
      '</span></div>';
    html += '<p class="mu-sec-h">Included in package (' + includedCount + ')</p>';
    const groups = muPreviewIncludedGroups(level);
    if (!groups.length) html += '<p class="sub" style="margin:0 0 12px">No included items yet.</p>';
    groups.forEach(function (grp) {
      html +=
        '<div class="mu-preview-cat"><p class="mu-preview-cat-h"><span aria-hidden="true">' +
        grp.emoji +
        '</span> ' +
        esc(grp.title) +
        '</p><ul class="dec-ul">';
      grp.items.forEach(function (label) {
        html += '<li>' + esc(label) + '</li>';
      });
      html += '</ul></div>';
    });
    html += '<p class="mu-sec-h">Optional add-ons (' + extras.length + ')</p>';
    if (!extras.length) {
      html += '<p class="sub" style="margin:0 0 16px">No extra add-ons.</p>';
    } else {
      html += '<div class="mu-preview-cat"><ul class="dec-ul">';
      extras.forEach(function (item) {
        html += '<li>' + esc(item.label) + ' — ' + inr(item.price_inr) + '</li>';
      });
      html += '</ul></div>';
    }
  });
  body.innerHTML = html;
}

function publishPackageBuilder(status) {
  const d = muPkgBuilder.draft;
  const saveStatus = status === 'draft' ? 'draft' : 'live';
  muSyncBuilderNameAndPrice();
  if (el('muPkgStep4') && el('muPkgStep4').classList.contains('on')) muSyncPackagePriceUi();
  if (el('muPkgAddons') && el('muPkgAddons').classList.contains('on')) muSyncAddonPrices();
  const badAddon = MU_PACKAGE_LEVEL_IDS.some(function (id) {
    const level = d.package_levels[id];
    if (!level.enabled) return false;
    return (level.extra_addons || []).some(function (item) {
      return !(Math.round(+item.price_inr || 0) > 0);
    });
  });
  if (badAddon) {
    muPkgBuilder.addonError = 'Enter one price for each extra add-on.';
    renderPackageAddons();
    show('muPkgAddons');
    toast('Check the highlighted fields.');
    return;
  }
  muPkgBuilder.addonError = '';
  if (d.section === 'beauty_grooming') d.events_covered = [];
  const result = muValidatePackageGroup(d);
  muPkgBuilder.errors = result.errors;
  if (saveStatus !== 'draft' && !result.ok) {
    if (result.firstFail) d.active_package_level = result.firstFail;
    renderPackageBuilder();
    show('muPkgBuilder');
    const levelErrors = (result.firstFail && result.errors[result.firstFail]) || {};
    if (result.errors.section) {
      renderPackageCategoryPick();
      if (el('muPkgCatPickErr')) el('muPkgCatPickErr').hidden = false;
      show('muPkgCatPick');
      toast('Check the highlighted fields.');
      return;
    }
    const target =
      (result.errors.section && el('muBSection')) ||
      (result.errors.gender && el('muBGender')) ||
      (result.errors.events_covered && el('muBEvents')) ||
      (result.errors.package_levels && el('muBLevels')) ||
      (levelErrors.package_name && el('muBName')) ||
      (levelErrors.services && el('muBServicesErr')) ||
      (levelErrors.package_price_inr && el('muBPackagePrice')) ||
      el('muBName') ||
      el('muBServicesErr');
    const priceFail = result.firstFail && result.errors[result.firstFail] && (result.errors[result.firstFail].package_price_inr || result.errors[result.firstFail].discountPercent);
    if (priceFail) {
      renderPackagePrice();
      show('muPkgStep4');
      toast('Check the highlighted fields.');
      return;
    }
    if (target && target.scrollIntoView) target.scrollIntoView({ block: 'center' });
    toast('Check the highlighted fields.');
    return;
  }
  const payload = muBuildPackageGroupPayload(d);
  const saved = JSON.parse(JSON.stringify(d));
  saved.payload = payload;
  saved.status = saveStatus;
  if (!saved.id) saved.id = uid('pgrp');
  if (!store.makeupMenu.packageGroups) store.makeupMenu.packageGroups = [];
  const i = store.makeupMenu.packageGroups.findIndex(function (g) {
    return g.id === saved.id;
  });
  if (i >= 0) store.makeupMenu.packageGroups[i] = saved;
  else store.makeupMenu.packageGroups.unshift(saved);
  saveStore();
  makeupMenuOpenHub();
  toast(saveStatus === 'draft' ? 'Draft saved' : muPkgBuilder.editId ? 'Package updated' : 'Package published');
}

function bindMakeupPackageUi() {
  bindClick('muAddPackageBtn', function () {
    startDecorPackageWizard(null);
  });
  bindClick('muTabPackages', function () {
    store.makeupMenu.hubTab = 'packages';
    renderMakeupHub();
  });
  bindClick('muTabServices', function () {
    store.makeupMenu.hubTab = 'services';
    renderMakeupHub();
  });
  bindClick('muPkgCatPickBack', function () {
    makeupMenuOpenHub();
  });
  bindClick('muPkgCatPickNext', function () {
    const d = muPkgBuilder.draft;
    if (!d || (d.section !== 'wedding_related' && d.section !== 'beauty_grooming')) {
      if (el('muPkgCatPickErr')) el('muPkgCatPickErr').hidden = false;
      return;
    }
    if (el('muPkgBuilderTitle')) {
      el('muPkgBuilderTitle').textContent = muPkgBuilder.editId ? 'Edit Package' : 'Create Package';
    }
    renderPackageBuilder();
    show('muPkgBuilder');
  });
  bindClick('muPkgBuilderBack', function () {
    renderPackageCategoryPick();
    show('muPkgCatPick');
  });
  bindClick('muPkgAddonsBack', function () {
    muSyncAddonPrices();
    renderPackageBuilder();
    show('muPkgBuilder');
  });
  bindClick('muPkgStep4Back', function () {
    muSyncPackagePriceUi();
    renderPackageAddons();
    show('muPkgAddons');
  });
  bindClick('muPkgStep4Back2', function () {
    muSyncPackagePriceUi();
    renderPackageAddons();
    show('muPkgAddons');
  });
  bindClick('muPkgStep4Next', muGoPackagePreview);
  bindOnInput('muPkgListPrice', function () {
    muSyncPackagePriceUi();
    muPaintPackagePriceSummary();
  });
  bindOnInput('muOfferPct', function () {
    muSyncPackagePriceUi();
    muPaintPackagePriceSummary();
  });
  if (el('muOfferOn')) {
    el('muOfferOn').onchange = function () {
      muSyncPackagePriceUi();
      renderPackagePrice();
    };
  }
  if (el('muPkgGstIncluded')) {
    el('muPkgGstIncluded').onchange = function () {
      muSyncPackagePriceUi();
      renderPackagePrice();
    };
  }
  document.querySelectorAll('input[name="muPkgGstMode"]').forEach(function (r) {
    r.onchange = function () {
      muSyncPackagePriceUi();
      muPaintPackagePriceSummary();
    };
  });
  bindClick('muPkgStep5Back', function () {
    renderPackagePrice();
    show('muPkgStep4');
  });
  bindClick('muPkgPublish', function () {
    publishPackageBuilder('live');
  });
  bindClick('muPkgSaveDraft', function () {
    publishPackageBuilder('draft');
  });
  bindClick('muPkgSuccessDone', function () {
    makeupMenuOpenHub();
  });
  bindClick('muHubBack', function () {
    show('photoDash');
  });
}
