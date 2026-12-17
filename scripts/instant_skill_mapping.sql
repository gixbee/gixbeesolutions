-- Run after azure_seed_masters.sql, azure_pro_tables.sql and cache_versions.sql.
-- The array stores immutable master entry IDs, never labels or text parsed from a bio.
BEGIN;

ALTER TABLE professional_skills ADD COLUMN IF NOT EXISTS "subSkillIds" uuid[]
  NOT NULL DEFAULT '{}' CHECK (cardinality("subSkillIds") <= 6);
ALTER TABLE bookings ADD COLUMN IF NOT EXISTS "subSkillIds" uuid[]
  NOT NULL DEFAULT '{}' CHECK (cardinality("subSkillIds") <= 6);

CREATE INDEX IF NOT EXISTS "IDX_professional_skills_talent_trade"
  ON professional_skills ("talentProfileId", name);

-- Seed only on the upgrade that introduces ordering. A subsequent deploy must
-- never overwrite an admin edit, reactivate a retired option or fill a free slot.
DO $migration$
DECLARE
  trade record;
  item record;
BEGIN
  IF EXISTS (SELECT FROM pg_attribute WHERE attrelid = 'master_entries'::regclass
             AND attname = 'skillOrder' AND NOT attisdropped) THEN
    RETURN;
  END IF;
  ALTER TABLE master_entries ADD COLUMN "skillOrder" smallint;

  -- Keep the existing trade keys used in worker profiles and live availability.
  FOR trade IN SELECT * FROM (VALUES
    ('Electrician', 'bolt_rounded', 1),
    ('Plumber', 'plumbing_rounded', 2),
    ('Driver', 'directions_car_rounded', 3),
    ('Cleaner', 'cleaning_services_rounded', 4),
    ('Cook', 'restaurant_rounded', 5),
    ('Security', 'security_rounded', 6),
    ('Carpenter', 'handyman_rounded', 7),
    ('Appliance Technician', 'local_laundry_service_rounded', 8),
    ('Beautician', 'spa_rounded', 9),
    ('Nurse', 'medical_services_rounded', 10)
  ) AS t(label, icon, position) LOOP
    UPDATE master_entries
       SET "skillOrder" = trade.position,
           "isActive" = "isActive" OR (label IN ('Appliance Technician', 'Beautician')
                AND value = '' AND icon IS NOT DISTINCT FROM trade.icon AND "createdAt" = "updatedAt")
     WHERE type = 'PRO_TRADE' AND label = trade.label;
    IF NOT FOUND THEN
      INSERT INTO master_entries(type, label, value, icon, "skillOrder")
      VALUES ('PRO_TRADE', trade.label, '', trade.icon, trade.position);
    END IF;
  END LOOP;

  -- Retire the superseded factory defaults only. Preserve IDs, custom descriptions
  -- and admin-created skills, including the other categories absent from the mockups.
  UPDATE master_entries SET "isActive" = false, "updatedAt" = now()
   WHERE type = 'PRO_SUB_SKILL' AND "isActive" AND value = label AND (
     (category = 'Electrician' AND label IN (
       'Wiring & rewiring', 'Switch & socket repair', 'Fan installation', 'Light fitting', 'MCB / fuse box', 'Inverter & battery')) OR
     (category = 'Plumber' AND label IN (
       'Pipe leaking / dripping', 'Burst pipe emergency', 'Wall / ceiling leakage', 'Joint / fitting leak', 'Drain & blockage', 'Toilet repair', 'Tap & faucet', 'Water supply')) OR
     (category = 'Driver' AND label IN (
       'Personal driver (hourly)', 'Outstation trips', 'Two-wheeler delivery', 'Goods transport', 'Airport pickup / drop')) OR
     (category = 'Cleaner' AND label IN (
       'Home deep cleaning', 'Bathroom cleaning', 'Kitchen cleaning', 'Office cleaning', 'Move-in / move-out', 'Water tank cleaning', 'Well cleaning')) OR
     (category = 'Carpenter' AND label IN (
       'Door & window fitting', 'Modular kitchen', 'Bed & wardrobe', 'Custom woodwork')) OR
     (category = 'Appliance Technician' AND label IN (
       'Fridge', 'TV repair', 'Water purifier')) OR
     (category = 'Beautician' AND label IN (
       'Haircut & styling', 'Facial & cleanup', 'Mehendi', 'Bridal makeup', 'Waxing & threading')) OR
     (category = 'Nurse' AND label IN (
       'Elderly care', 'Patient bedside care', 'Injection & dressing', 'Post-surgery care', 'Baby care'))
   );

  -- Keep the most recently maintained entries if a legacy category exceeds six.
  -- Deactivate surplus and duplicate rows without deleting their history.
  WITH numbered AS (
    SELECT id, category, "updatedAt",
           row_number() OVER (PARTITION BY category, lower(trim(label)) ORDER BY "updatedAt" DESC, id) AS dup
      FROM master_entries WHERE type = 'PRO_SUB_SKILL' AND "isActive"
       AND lower(trim(label)) NOT IN ('', 'other')
  ), valid AS (
    SELECT id, row_number() OVER (PARTITION BY category ORDER BY "updatedAt" DESC, id) AS n
    FROM numbered WHERE dup = 1
  )
  UPDATE master_entries m SET "isActive" = false, "updatedAt" = now()
   WHERE type = 'PRO_SUB_SKILL' AND "isActive"
     AND NOT EXISTS (SELECT FROM valid WHERE valid.id = m.id AND valid.n <= 6);

  FOR item IN SELECT * FROM (VALUES
    ('Electrician', 1, 'Fan', 'Install / not working / noise'),
    ('Electrician', 2, 'Light', 'Tubelight, bulb, fittings'),
    ('Electrician', 3, 'Switches & sockets', 'Loose switch, new point'),
    ('Electrician', 4, 'MCB / fuse / meter', 'Trip, short, board issues'),
    ('Electrician', 5, 'Wiring / no power', 'Room dark, short circuit'),
    ('Electrician', 6, 'Water pump / motor', 'Motor / pump electrical'),
    ('Plumber', 1, 'Drain blockage', 'Drain stuck / smell'),
    ('Plumber', 2, 'Leakage', 'Pipe / tap / wall leak'),
    ('Plumber', 3, 'Taps & washbasin', 'Drip / replace / basin'),
    ('Plumber', 4, 'Toilet & flush', 'Flush / WC issues'),
    ('Plumber', 5, 'Bathroom fitting', 'Shower, mixer, fittings'),
    ('Plumber', 6, 'Pipeline / water line', 'Line damage / extend'),
    ('Driver', 1, 'Car / SUV / MUV – Manual', 'Your light vehicle, manual'),
    ('Driver', 2, 'Car / SUV / MUV – Automatic', 'Your light vehicle, automatic'),
    ('Driver', 3, 'Van / Tempo Traveller', 'Group / staff van'),
    ('Driver', 4, 'Pickup / mini truck', 'Ace / Dost / small goods'),
    ('Driver', 5, 'Lorry / truck', 'Your heavy vehicle'),
    ('Driver', 6, 'Bus / mini-bus', 'School / staff bus'),
    ('Cleaner', 1, 'Bathroom', 'Bathroom cleaning'),
    ('Cleaner', 2, 'Kitchen', 'Kitchen cleaning'),
    ('Cleaner', 3, 'Full home', 'Entire house'),
    ('Cleaner', 4, 'Sofa & carpet', 'Furniture / carpet'),
    ('Cleaner', 5, 'Water tank', 'Tank cleaning'),
    ('Cleaner', 6, 'Office & shop', 'Office / shop'),
    ('Cook', 1, 'Home meals (veg)', 'Veg cooking at home'),
    ('Cook', 2, 'Home meals (non-veg / mixed)', 'Non-veg / mixed kitchen'),
    ('Cook', 3, 'Party / guests cooking', 'Guests / function cooking'),
    ('Cook', 4, 'Breakfast / tiffin', 'Morning / tiffin help'),
    ('Cook', 5, 'Special diet cooking', 'Patient / custom diet'),
    ('Cook', 6, 'Bulk / large family cooking', 'Large quantity cooking'),
    ('Security', 1, 'House / residential security', 'Home / visitor watch'),
    ('Security', 2, 'Marriage / wedding', 'Wedding security'),
    ('Security', 3, 'Funeral / ceremony', 'Ceremony security'),
    ('Security', 4, 'Shop / office', 'Shop / office duty'),
    ('Security', 5, 'Night / overnight watch', 'Night watch'),
    ('Security', 6, 'Event / crowd control', 'Crowd / event'),
    ('Carpenter', 1, 'Door repair / fitting', 'Door / hinges'),
    ('Carpenter', 2, 'Window repair / fitting', 'Window / shutter'),
    ('Carpenter', 3, 'Furniture repair', 'Chair / table / bed'),
    ('Carpenter', 4, 'Shelves & racks', 'Shelf / rack'),
    ('Carpenter', 5, 'Wardrobe / cupboard', 'Cupboard repair'),
    ('Carpenter', 6, 'Kitchen cabinet / modular', 'Kitchen cabinet'),
    ('Appliance Technician', 1, 'Air conditioner (AC)', 'Cooling / service / repair'),
    ('Appliance Technician', 2, 'Refrigerator', 'Cooling / fault'),
    ('Appliance Technician', 3, 'Washing machine', 'Start / drain / spin'),
    ('Appliance Technician', 4, 'Microwave oven', 'Heating / fault'),
    ('Appliance Technician', 5, 'Gas stove', 'Burner / ignition'),
    ('Appliance Technician', 6, 'Chimney', 'Suction / repair'),
    ('Beautician', 1, 'Saree draping / fitting', 'Saree help today'),
    ('Beautician', 2, 'Hair styling', 'Same-day hair'),
    ('Beautician', 3, 'Threading / cleanup', 'Quick cleanup'),
    ('Beautician', 4, 'Party / casual makeup', 'Same-day party makeup'),
    ('Beautician', 5, 'Facial', 'Facial / cleanup at home'),
    ('Beautician', 6, 'Mehndi / henna', 'Simple / same-day mehndi'),
    ('Nurse', 1, 'Home nursing / patient care', 'Patient care at home'),
    ('Nurse', 2, 'Injection / medication support', 'As prescribed only'),
    ('Nurse', 3, 'Wound dressing & basic care', 'Dressing / basic care'),
    ('Nurse', 4, 'Elder care (nurse support)', 'Elder support at home'),
    ('Nurse', 5, 'Vitals check (BP / sugar)', 'BP / sugar check'),
    ('Nurse', 6, 'Office / workplace health support', 'Office first support')
  ) AS s(category, position, label, detail) ORDER BY s.category, s.position LOOP
    UPDATE master_entries
       SET "skillOrder" = item.position,
           value = CASE WHEN value IN (label, '') THEN item.detail ELSE value END
     WHERE type = 'PRO_SUB_SKILL' AND category = item.category
       AND lower(trim(label)) = lower(item.label);
    IF NOT FOUND AND (SELECT count(*) FROM master_entries WHERE type = 'PRO_SUB_SKILL'
                       AND category = item.category AND "isActive") < 6 THEN
      INSERT INTO master_entries(type, category, label, value, "skillOrder")
      VALUES ('PRO_SUB_SKILL', item.category, item.label, item.detail, item.position);
    END IF;
  END LOOP;

  UPDATE cache_versions SET version = version + 1, "updatedAt" = now() WHERE domain = 'service_master';
END $migration$;

COMMIT;
