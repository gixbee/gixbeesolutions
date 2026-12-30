/** Master rental catalog — strict per category (equipment + vehicle templates loaded from generated files). */
const MASTER_ITEMS_BY_CATEGORY = {
  power_generators: [],
  pumps_washers: [],
  sound_mike_lighting: [],
  event_furniture_pandal: [],
  construction_tools: [],
  cooling_utilities: [],
  car_rentals: [],
};
/* equipment: _rental_equipment_master.js | vehicles: _rental_vehicle_master.js */

function masterList(slug) { return MASTER_ITEMS_BY_CATEGORY[slug] || []; }
function masterByName(slug, name) { return masterList(slug).filter(function (m) { return m.name === name; })[0] || null; }
function itemFromMaster(template, idx) {
  const cat = template.category_slug;
  const accent = ACCENTS[idx % ACCENTS.length];
  const base = {
    id: 'item_' + cat.slice(0, 4) + '_' + idx + '_' + Date.now().toString(36).slice(-4),
    category: cat, name: template.name, variant_spec: template.spec, status: 'available', photo_label: template.name, accent_color: accent,
  };
  ['total_qty', 'hourly_rate', 'half_day_rate', 'full_day_rate', 'full_day_hours', 'per_unit_per_day', 'overtime_rate', 'min_billing_mode', 'min_hours', 'buffer_minutes', 'fuel_policy', 'operator_policy', 'delivery_policy', 'deposit_inr', 'rental_mode', 'black_plate_confirmed', 'pkg_4h_40km_inr', 'pkg_8h_80km_inr', 'per_day_inr', 'extra_km_rate_inr', 'extra_hr_rate_inr', 'driver_batta_inr', 'night_halt_inr', 'tolls_note', 'vehicle_subcategory', 'passenger_seats', 'fuel_type', 'use_case'].forEach(function (k) { if (template[k] !== undefined) base[k] = template[k]; });
  if (template.passenger_seats && !base.variant_spec) base.variant_spec = typeof vehicleVariantSpec === 'function' ? vehicleVariantSpec(template) : template.spec;
  return base;
}
function itemsFromMasterNames(slug, names) {
  return names.map(function (name, i) {
    const t = masterByName(slug, name);
    return t ? itemFromMaster(t, i) : null;
  }).filter(Boolean);
}

function masterItemStableId(prefix, name) {
  const slug = String(name || '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '_')
    .replace(/^_|_$/g, '')
    .slice(0, 48);
  return prefix + (slug || 'item');
}

function mergeMasterItemsIntoBusiness(biz, slugs, idPrefix) {
  if (!biz || !Array.isArray(biz.items)) return false;
  let dirty = false;
  slugs.forEach(function (slug) {
    masterList(slug).forEach(function (t, i) {
      if (biz.items.some(function (it) { return it.name === t.name; })) return;
      const item = itemFromMaster(t, i);
      item.id = masterItemStableId(idPrefix, t.name);
      biz.items.push(item);
      dirty = true;
    });
  });
  return dirty;
}