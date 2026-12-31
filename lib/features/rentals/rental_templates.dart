// Template names and specifications from Gixbee Rental Services Final Flow 5.
// The business enters its own rates, stock, compliance and location.
typedef RentalTemplate = ({
  String group,
  String name,
  String variant,
  int? seats
});
const equipmentGroups = {
  'power_generators': 'Power & Generators',
  'pumps_washers': 'Pumps & Pressure Washers',
  'sound_mike_lighting': 'Sound, Mike & Lighting',
  'event_furniture_pandal': 'Event Furniture & Pandal',
  'construction_tools': 'Construction & Power Tools',
  'cooling_utilities': 'Cooling & Event Utilities',
};
const vehicleGroups = {
  'hatchbacks': 'Hatchbacks',
  'sedans': 'Sedans',
  'muvs_mpvs': 'MUVs & MPVs',
  'suvs': 'Compact & Full-Size SUVs',
  'ev_cars': 'Electric Cars & EV MPVs',
  'luxury_wedding': 'Luxury & Wedding Cars',
  'tempo_travellers': 'Force Tempo Travellers',
  'force_urbania': 'Force Urbania Vans',
  'tourist_buses': 'Tourist Mini Buses & Coaches',
};
const rentalSearchAliases = {
  'power_generators': 'dg genset generator',
  'cooling_utilities': 'ac a/c air conditioner airconditioner cooling air coolers',
  'sound_mike_lighting': 'mic microphone sound mike pa',
  'pumps_washers': 'water pressure pump booster dewatering',
  'construction_tools': 'drill drilling kit hammer tools',
  'event_furniture_pandal': 'chairs tables furniture tent pandal',
};

Iterable<RentalTemplate> searchRentalTemplates(String query,
    {String? track, String? group}) {
  final words = query.toLowerCase().trim().split(RegExp(r'\s+'));
  return rentalTemplates.where((t) {
    if (group != null && group != t.group) return false;
    if (track == 'vehicle' && !vehicleGroups.containsKey(t.group)) return false;
    if (track == 'equipment' && !equipmentGroups.containsKey(t.group)) {
      return false;
    }
    final text =
        '${t.name} ${t.variant} ${vehicleGroups[t.group] ?? equipmentGroups[t.group]} ${rentalSearchAliases[t.group] ?? ''}'
            .toLowerCase();
    return words.every(text.contains);
  });
}

// Bulk hire also includes hose rolls and accessories outside event furniture.
const bulkRentalTemplates = {
  "Changeover Switch & Armoured Cable Set",
  "Power Distribution Board & Earthing Kit",
  "Suction & Delivery Hose Roll Set",
  "LED Canopy & Fairy Light String Set",
  "Molded Plastic Chair (Arm / Armless)",
  "Banquet Chair with Cover & Bow",
  "VIP Throne / Bride-Groom Sofa Set",
  "Folding Rectangular Dining Table (6 × 2.5 ft)",
  "Round Banquet Table (8-Seater)",
  "High Cocktail / Standing Table",
  "Stainless Buffet Counter Module",
  "Podium / Lectern & Welcome Desk",
  "Rain Sidewall / Green Net Tarpaulin",
  "Event Aisle / Tent Carpet Roll",
  "Event Waste Bin Pair (100 L)",
  "MS H-Frame Scaffolding Bay Set",
  "Shuttering Plate & Acrow Prop Set",
  "Aluminium Extension Ladder (24 ft)",
  "High-Velocity Farrata / Pedestal Fan",
  "Exhaust Fan Frame Unit (24-inch)",
  "Mobile Hot/Cold Water Dispenser",
  "Insulated Ice Box / Chiller Chest (100 L)",
};

const rentalTemplates = <RentalTemplate>[
  (
    group: 'power_generators',
    name: "5 kVA Portable Petrol / Inverter Genset",
    variant: "5 kVA · Single-phase",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "10 kVA Portable Silent Genset",
    variant: "10 kVA · Single-phase",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "15 kVA Silent DG Set",
    variant: "15 kVA · Acoustic Canopy",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "25 kVA Silent DG Set",
    variant: "25 kVA · 3-Phase Acoustic",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "30 kVA / 40 kVA Silent DG Set",
    variant: "40 kVA · 3-Phase 415V",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "62.5 kVA Silent DG Set",
    variant: "62.5 kVA · 3-Phase 415V",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "82.5 kVA Silent DG Set",
    variant: "82.5 kVA (66 kW) · 3-Phase 415V",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "100 kVA / 125 kVA Silent DG Set",
    variant: "125 kVA · 3-Phase 415V",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "160 kVA / 200 kVA Silent DG Set",
    variant: "200 kVA · 3-Phase 415V",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "250 kVA Silent DG Set",
    variant: "250 kVA · Hour-Meter Tracked",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "320 kVA / 380 kVA Silent DG Set",
    variant: "380 kVA · 3-Phase 415V",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "500 kVA Silent DG Set",
    variant: "500 kVA (400 kWe) · Acoustic",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "Portable LED Tower Light Mast",
    variant: "4 × 400W LED · Telescopic Mast",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "Changeover Switch & Armoured Cable Set",
    variant: "250A / 50m 4-Core",
    seats: null
  ),
  (
    group: 'power_generators',
    name: "Power Distribution Board & Earthing Kit",
    variant: "Event/Site DB + Rod",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "1 HP Monoblock Transfer Water Pump",
    variant: "1 HP · Transfer",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "Automatic Water Pressure Booster Pump (0.5 / 1 HP)",
    variant: "0.5 / 1 HP · Booster",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "2 HP Dewatering Water Pump",
    variant: "2 HP · Dewatering",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "3 HP Submersible Dewatering Pump",
    variant: "3 HP · Submersible",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "5 HP / 7.5 HP Heavy Dewatering Pump",
    variant: "5 / 7.5 HP · Heavy",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "6 HP Self-Priming Sludge / Mud Pump",
    variant: "6 HP · Sludge / mud",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "Petrol Engine Water Pump (3 HP / 5 HP)",
    variant: "3 / 5 HP · Petrol",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "140 bar Compact Electric Pressure Washer",
    variant: "140 bar · Electric",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "180 bar Commercial Electric Pressure Washer",
    variant: "180 bar · Electric",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "250 bar Petrol High-Pressure Washer",
    variant: "250 bar · Petrol",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "Tank Cleaning Wet Vacuum & Jet Kit",
    variant: "Wet vacuum + jet",
    seats: null
  ),
  (
    group: 'pumps_washers',
    name: "Suction & Delivery Hose Roll Set",
    variant: "3 inch × 30m w/ Couplings",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "Corded Vocal Mike + Stand Set",
    variant: "Corded vocal + stand",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "Wireless Dual UHF Mike Set",
    variant: "Dual UHF wireless",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "Single Wireless Collar / Lapel Mike",
    variant: "Collar / lapel wireless",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "Podium / Gooseneck Conference Mike",
    variant: "Gooseneck conference",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "Portable Battery PA Trolley Speaker",
    variant: "Battery PA trolley",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "Active PA Speaker Pair (1,000W RMS)",
    variant: "1,000W RMS pair",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "Dual 18-inch Subwoofer Bass Pair",
    variant: "Dual 18-inch subs",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "12-Channel Audio Mixer + Amplifier",
    variant: "12-ch mixer + amp",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "Stage LED Par Light Pack (8 Units)",
    variant: "8 × LED par",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "Stage Warm Focus / Spotlight Pair",
    variant: "Warm focus pair",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "DJ Controller & Moving-Head Light Pair",
    variant: "DJ + moving heads",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "LED Canopy & Fairy Light String Set",
    variant: "Canopy fairy lights",
    seats: null
  ),
  (
    group: 'sound_mike_lighting',
    name: "Full HD Projector + Tripod Screen Set",
    variant: "HD projector + screen",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Molded Plastic Chair (Arm / Armless)",
    variant: "Arm / armless",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Banquet Chair with Cover & Bow",
    variant: "With cover & bow",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "VIP Throne / Bride-Groom Sofa Set",
    variant: "Bride-groom sofa",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Folding Rectangular Dining Table (6 × 2.5 ft)",
    variant: "6 × 2.5 ft",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Round Banquet Table (8-Seater)",
    variant: "5 ft round",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "High Cocktail / Standing Table",
    variant: "Cocktail / standing",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Stainless Buffet Counter Module",
    variant: "8 ft module",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Podium / Lectern & Welcome Desk",
    variant: "Podium + welcome desk",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Modular Event Stage / Mandap Deck",
    variant: "16 × 12 ft deck",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Waterproof Pagoda / Shamiyana Tent",
    variant: "20 × 30 ft",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Rain Sidewall / Green Net Tarpaulin",
    variant: "20 × 30 ft",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Event Aisle / Tent Carpet Roll",
    variant: "6 × 50 ft",
    seats: null
  ),
  (
    group: 'event_furniture_pandal',
    name: "Event Waste Bin Pair (100 L)",
    variant: "100 L pair",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Corded Impact Drilling Kit (13 mm)",
    variant: "13 mm + bit box",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Cordless Drill / Driver Kit (18V / 20V)",
    variant: "18V / 20V · 2 batteries",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Drum Concrete Mixer (1-Bag)",
    variant: "1-bag drum mixer",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Concrete Needle Vibrator",
    variant: "Needle vibrator",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Plate Compactor (90 kg)",
    variant: "90 kg plate",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Earth Rammer (Jumping Jack)",
    variant: "Jumping jack",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Demolition Breaker Hammer (16 kg)",
    variant: "16 kg breaker",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Rotary Hammer Drill (SDS-Max)",
    variant: "SDS-Max rotary",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Concrete Core Cutting Machine",
    variant: "Core cutting",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Bar Bending / Rebar Cutting Machine",
    variant: "Bar bend / cut",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Inverter Arc Welding Machine (300A)",
    variant: "300A inverter",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Tile / Masonry / Groove Cutter (14-inch)",
    variant: "14-inch cutter",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "MS H-Frame Scaffolding Bay Set",
    variant: "2m × 1.5m bay",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Shuttering Plate & Acrow Prop Set",
    variant: "Shuttering set",
    seats: null
  ),
  (
    group: 'construction_tools',
    name: "Aluminium Extension Ladder (24 ft)",
    variant: "24 ft ladder",
    seats: null
  ),
  (
    group: 'cooling_utilities',
    name: "Room / Window Air Cooler (50–70 L)",
    variant: "50–70 L",
    seats: null
  ),
  (
    group: 'cooling_utilities',
    name: "Jumbo Desert Air Cooler (100L)",
    variant: "100 L desert",
    seats: null
  ),
  (
    group: 'cooling_utilities',
    name: "Pedestal Mist / Fog Fan (26-inch)",
    variant: "26-inch mist fan",
    seats: null
  ),
  (
    group: 'cooling_utilities',
    name: "High-Velocity Farrata / Pedestal Fan",
    variant: "Farrata / pedestal",
    seats: null
  ),
  (
    group: 'cooling_utilities',
    name: "Portable Spot AC (1 Ton)",
    variant: "1 Ton spot AC",
    seats: null
  ),
  (
    group: 'cooling_utilities',
    name: "Portable Tower AC (2 Ton)",
    variant: "2 Ton tower AC",
    seats: null
  ),
  (
    group: 'cooling_utilities',
    name: "Temporary Split AC Pack (1.5 Ton)",
    variant: "1.5 Ton split pack",
    seats: null
  ),
  (
    group: 'cooling_utilities',
    name: "Exhaust Fan Frame Unit (24-inch)",
    variant: "24-inch exhaust",
    seats: null
  ),
  (
    group: 'cooling_utilities',
    name: "Mobile Hot/Cold Water Dispenser",
    variant: "Hot/cold dispenser",
    seats: null
  ),
  (
    group: 'cooling_utilities',
    name: "Insulated Ice Box / Chiller Chest (100 L)",
    variant: "100 L ice box",
    seats: null
  ),
  (
    group: 'hatchbacks',
    name: "Maruti Suzuki Alto K10",
    variant:
        "4+D (5 total) · Petrol / CNG · Compact town errands & budget self-drive",
    seats: 4
  ),
  (
    group: 'hatchbacks',
    name: "Maruti Suzuki WagonR / Tour H3",
    variant:
        "4+D (5 total) · Petrol / CNG · Tall cabin, easy senior entry, city taxi workhorse",
    seats: 4
  ),
  (
    group: 'hatchbacks',
    name: "Maruti Suzuki Swift",
    variant: "4+D (5 total) · Petrol / CNG · Short local runs & self-drive",
    seats: 4
  ),
  (
    group: 'hatchbacks',
    name: "Maruti Suzuki Baleno / Toyota Glanza",
    variant:
        "4+D (5 total) · Petrol / CNG · Spacious rear legroom for airport drops",
    seats: 4
  ),
  (
    group: 'hatchbacks',
    name: "Hyundai Grand i10 Nios",
    variant:
        "4+D (5 total) · Petrol / CNG · City errands & short-radius rentals",
    seats: 4
  ),
  (
    group: 'hatchbacks',
    name: "Hyundai i20",
    variant: "4+D (5 total) · Petrol · Premium hatchback self-drive",
    seats: 4
  ),
  (
    group: 'hatchbacks',
    name: "Tata Tiago / Altroz",
    variant:
        "4+D (5 total) · Petrol / CNG · Highway-ready hatchback self-drive",
    seats: 4
  ),
  (
    group: 'sedans',
    name: "Maruti Suzuki Dzire / Tour S",
    variant:
        "4+D (5 total) · Petrol / CNG · India's #1 airport & city taxi sedan",
    seats: 4
  ),
  (
    group: 'sedans',
    name: "Toyota Etios",
    variant:
        "4+D (5 total) · Diesel / Petrol · Classic fleet sedan with deep boot for suitcases",
    seats: 4
  ),
  (
    group: 'sedans',
    name: "Hyundai Aura",
    variant: "4+D (5 total) · Petrol / CNG · City & intercity budget sedan",
    seats: 4
  ),
  (
    group: 'sedans',
    name: "Honda Amaze",
    variant: "4+D (5 total) · Petrol · Compact sedan with wide boot",
    seats: 4
  ),
  (
    group: 'sedans',
    name: "Honda City",
    variant:
        "4+D (5 total) · Petrol / Hybrid · Executive business & wedding guest drops",
    seats: 4
  ),
  (
    group: 'sedans',
    name: "Volkswagen Virtus / Skoda Slavia",
    variant: "4+D (5 total) · Petrol · Highway executive sedan",
    seats: 4
  ),
  (
    group: 'sedans',
    name: "Toyota Camry Hybrid",
    variant:
        "4+D (5 total) · Strong Hybrid · Chauffeur-driven corporate & VIP transfers",
    seats: 4
  ),
  (
    group: 'muvs_mpvs',
    name: "Renault Triber (6+D)",
    variant: "6+D (7 total) · Petrol · Budget modular 3-row family car",
    seats: 6
  ),
  (
    group: 'muvs_mpvs',
    name: "Maruti Suzuki Ertiga / Tour M (6+D)",
    variant:
        "6+D (7 total) · Petrol / CNG · Most-booked Kerala & pan-India family MUV",
    seats: 6
  ),
  (
    group: 'muvs_mpvs',
    name: "Toyota Rumion (6+D)",
    variant: "6+D (7 total) · Petrol / CNG · Fleet-friendly Ertiga twin",
    seats: 6
  ),
  (
    group: 'muvs_mpvs',
    name: "Maruti Suzuki XL6 (5+D Captain)",
    variant: "5+D (6 total) · Petrol / CNG · Comfortable family highway trips",
    seats: 5
  ),
  (
    group: 'muvs_mpvs',
    name: "Kia Carens / Carens Clavis (6+D)",
    variant:
        "6+D (7 total) · Petrol / Diesel · Spacious 3-row family & airport MPV",
    seats: 6
  ),
  (
    group: 'muvs_mpvs',
    name: "Mahindra Marazzo (7+D)",
    variant: "7+D (8 total) · Diesel · Quiet highway people-mover",
    seats: 7
  ),
  (
    group: 'muvs_mpvs',
    name: "Toyota Innova Crysta (6+D Captain)",
    variant:
        "6+D (7 total) · Diesel · Gold-standard outstation & hill-station workhorse",
    seats: 6
  ),
  (
    group: 'muvs_mpvs',
    name: "Toyota Innova Crysta (7+D Bench)",
    variant:
        "7+D (8 total) · Diesel · Gold-standard outstation & Sabarimala groups",
    seats: 7
  ),
  (
    group: 'muvs_mpvs',
    name: "Toyota Innova Hycross / Invicto (6+D)",
    variant: "6+D (7 total) · Strong Hybrid · Long-distance chauffeur comfort",
    seats: 6
  ),
  (
    group: 'muvs_mpvs',
    name: "Mahindra Bolero Neo Plus (8+D)",
    variant:
        "8+D (9 total) · Diesel · Rugged rural & high-range people carrier",
    seats: 8
  ),
  (
    group: 'suvs',
    name: "Tata Punch / Hyundai Exter",
    variant:
        "4+D (5 total) · Petrol / CNG · High-clearance compact city crossover",
    seats: 4
  ),
  (
    group: 'suvs',
    name: "Maruti Suzuki Brezza / Fronx",
    variant: "4+D (5 total) · Petrol / CNG · Easy town & highway self-drive",
    seats: 4
  ),
  (
    group: 'suvs',
    name: "Tata Nexon",
    variant: "4+D (5 total) · Petrol / Diesel · Popular self-drive compact SUV",
    seats: 4
  ),
  (
    group: 'suvs',
    name: "Hyundai Creta / Kia Seltos",
    variant:
        "4+D (5 total) · Petrol / Diesel · Top mid-size SUV for family & business trips",
    seats: 4
  ),
  (
    group: 'suvs',
    name: "Mahindra Thar 3-Door (3+D)",
    variant: "3+D (4 total) · Diesel / Petrol · Leisure & hill-trip self-drive",
    seats: 3
  ),
  (
    group: 'suvs',
    name: "Mahindra Thar Roxx 5-Door (4+D)",
    variant: "4+D (5 total) · Diesel / Petrol · Leisure & hill-trip self-drive",
    seats: 4
  ),
  (
    group: 'suvs',
    name: "Mahindra Scorpio Classic / Scorpio-N (6+D)",
    variant: "6+D (7 total) · Diesel · Tough rural, wedding & hill-station SUV",
    seats: 6
  ),
  (
    group: 'suvs',
    name: "Mahindra XUV700 / Tata Safari (6+D)",
    variant: "6+D (7 total) · Diesel / Petrol · Executive 3-row highway SUV",
    seats: 6
  ),
  (
    group: 'suvs',
    name: "Toyota Fortuner / Legender (6+D)",
    variant: "6+D (7 total) · Diesel · VIP convoy, wedding & corporate travel",
    seats: 6
  ),
  (
    group: 'ev_cars',
    name: "Tata Tigor EV / Xpres-T EV",
    variant: "4+D (5 total) · Electric · Quiet city & airport fleet sedan",
    seats: 4
  ),
  (
    group: 'ev_cars',
    name: "Tata Punch EV / Nexon EV",
    variant: "4+D (5 total) · Electric · Local & short-intercity EV rental",
    seats: 4
  ),
  (
    group: 'ev_cars',
    name: "MG Windsor EV",
    variant:
        "4+D (5 total) · Electric · Lounge-style rear legroom for city chauffeur rides",
    seats: 4
  ),
  (
    group: 'ev_cars',
    name: "Kia Carens Clavis EV (6+D)",
    variant: "6+D (7 total) · Electric · 3-row electric family MPV",
    seats: 6
  ),
  (
    group: 'ev_cars',
    name: "BYD eMAX 7 (6+D)",
    variant:
        "6+D (7 total) · Electric · Chauffeur-driven corporate & airport EV MPV",
    seats: 6
  ),
  (
    group: 'ev_cars',
    name: "Mahindra XEV 9S (6+D)",
    variant: "6+D (7 total) · Electric · Long-range 3-row electric SUV",
    seats: 6
  ),
  (
    group: 'luxury_wedding',
    name: "Mercedes-Benz E-Class / BMW 5 Series / Audi A6",
    variant:
        "4+D (5 total) · Petrol / Diesel · Bridal car & CXO airport transfers",
    seats: 4
  ),
  (
    group: 'luxury_wedding',
    name: "Mercedes-Benz S-Class / BMW i7",
    variant:
        "4+D (5 total) · Hybrid / Electric · Flagship wedding & VIP chauffeur car",
    seats: 4
  ),
  (
    group: 'luxury_wedding',
    name: "Kia Carnival Limousine (6+D)",
    variant: "6+D (7 total) · Diesel · Executive lounge MPV",
    seats: 6
  ),
  (
    group: 'luxury_wedding',
    name: "Toyota Vellfire / MG M9 EV (6+D)",
    variant:
        "6+D (7 total) · Hybrid / Electric · Ultra-luxury bridal & celebrity van",
    seats: 6
  ),
  (
    group: 'luxury_wedding',
    name: "Mercedes-Benz V-Class (6+D)",
    variant: "6+D (7 total) · Diesel · VIP group lounge van",
    seats: 6
  ),
  (
    group: 'tempo_travellers',
    name: "Force Traveller 3050WB (9+D Luxury)",
    variant: "9+D (10 total) · Diesel · Tight town roads & small family trips",
    seats: 9
  ),
  (
    group: 'tempo_travellers',
    name: "Force Traveller 3350WB (12+D AC)",
    variant:
        "12+D (13 total) · Diesel · Most popular Kerala family & wedding van",
    seats: 12
  ),
  (
    group: 'tempo_travellers',
    name: "Force Traveller 3350WB (14+D AC)",
    variant:
        "14+D (15 total) · Diesel · Most popular Kerala family & wedding van",
    seats: 14
  ),
  (
    group: 'tempo_travellers',
    name: "Force Traveller 3700WB (17+D AC)",
    variant:
        "17+D (18 total) · Diesel / CNG · Medium tour groups & parish outings",
    seats: 17
  ),
  (
    group: 'tempo_travellers',
    name: "Force Traveller 4020WB (20+D AC)",
    variant:
        "20+D (21 total) · Diesel / CNG · Large wedding & pilgrimage groups",
    seats: 20
  ),
  (
    group: 'tempo_travellers',
    name: "Force Traveller 26 (26+D AC)",
    variant:
        "26+D (27 total) · Diesel · High-capacity short/medium group shuttle",
    seats: 26
  ),
  (
    group: 'force_urbania',
    name: "Force Urbania 3350WB (9+D / 10 Total)",
    variant: "9+D (10 total) · Diesel · Monocoque car-like comfort",
    seats: 9
  ),
  (
    group: 'force_urbania',
    name: "Force Urbania 3615WB (12+D / 13 Total)",
    variant: "12+D (13 total) · Diesel · Best balance of legroom & luggage",
    seats: 12
  ),
  (
    group: 'force_urbania',
    name: "Force Urbania 4400WB (16+D / 17 Total)",
    variant:
        "16+D (17 total) · Diesel · Premium group tours & corporate retreats",
    seats: 16
  ),
  (
    group: 'tourist_buses',
    name: "Executive Mini Bus / Benz Mini Glider (22+D)",
    variant: "22+D (23 total) · Diesel · Weddings & hill-station tours",
    seats: 22
  ),
  (
    group: 'tourist_buses',
    name: "Tourist Coach 2+2 AC (32+D)",
    variant: "32+D (33 total) · Diesel · School, parish & office outings",
    seats: 32
  ),
  (
    group: 'tourist_buses',
    name: "BharatBenz Tourist Bus 2+2 AC (35+D)",
    variant:
        "35+D (36 total) · Diesel · Kerala's go-to mid-size luxury tour bus",
    seats: 35
  ),
  (
    group: 'tourist_buses',
    name: "BharatBenz / Benz Glider 2+2 AC (45+D)",
    variant:
        "45+D (46 total) · Diesel · Large wedding convoys & Sabarimala groups",
    seats: 45
  ),
  (
    group: 'tourist_buses',
    name: "Volvo B8R / 9600 Semi-Sleeper AC (45+D)",
    variant: "45+D (46 total) · Diesel · Long-distance interstate tours",
    seats: 45
  ),
  (
    group: 'tourist_buses',
    name: "Ashok Leyland / Standard Air Bus 2+3 (49+D)",
    variant: "49+D (50 total) · Diesel · Lowest cost per head for large events",
    seats: 49
  ),
];
