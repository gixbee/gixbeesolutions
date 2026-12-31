#!/usr/bin/env python3
"""Generate _rental_equipment_master.js — frozen v6 EQUIPMENT_MASTER_FINAL (78 items)."""
from __future__ import annotations

import json
from pathlib import Path

DIR = Path(__file__).resolve().parent
OUT = DIR / "_rental_equipment_master.js"

VEHICLE_KEYS = [
    "rental_mode", "black_plate_confirmed", "pkg_4h_40km_inr", "pkg_8h_80km_inr", "per_day_inr",
    "extra_km_rate_inr", "extra_hr_rate_inr", "driver_batta_inr", "night_halt_inr", "tolls_note",
]


def tpl(
    cat: str,
    name: str,
    spec: str,
    *,
    hr: int = 0,
    h4: int = 0,
    full: int = 0,
    full_h: int = 8,
    ot: int = 0,
    min_mode: str = "min_hours",
    min_h: int = 4,
    buf: int = 60,
    dep: int = 0,
    per_day: int = 0,
    qty: int = 1,
) -> dict:
    o = {
        "category_slug": cat,
        "name": name,
        "spec": spec,
        "hourly_rate": hr,
        "half_day_rate": h4,
        "full_day_rate": full,
        "full_day_hours": full_h,
        "per_unit_per_day": per_day,
        "overtime_rate": ot,
        "min_billing_mode": min_mode if (hr or h4 or full) else "none",
        "min_hours": min_h if min_mode == "min_hours" else 0,
        "buffer_minutes": buf,
        "deposit_inr": dep,
        "total_qty": qty,
        "fuel_policy": "Not applicable" if cat != "power_generators" else "Customer fuel / metered",
        "operator_policy": "Self-operated",
        "delivery_policy": "Quoted by distance",
        "rental_mode": "with_driver",
        "black_plate_confirmed": False,
        "pkg_4h_40km_inr": 0,
        "pkg_8h_80km_inr": 0,
        "per_day_inr": 0,
        "extra_km_rate_inr": 0,
        "driver_batta_inr": 0,
        "tolls_note": "Transport quoted by distance",
    }
    if per_day and not hr and not h4 and not full:
        o["min_billing_mode"] = "none"
        o["min_hours"] = 0
    return o


def catalog() -> dict[str, list[dict]]:
    PG, PW, SM, EF, CT, CU = (
        "power_generators",
        "pumps_washers",
        "sound_mike_lighting",
        "event_furniture_pandal",
        "construction_tools",
        "cooling_utilities",
    )
    return {
        PG: [
            tpl(PG, "5 kVA Portable Petrol / Inverter Genset", "5 kVA · Single-phase", hr=300, h4=950, full=1600, ot=350, buf=45, dep=1500),
            tpl(PG, "10 kVA Portable Silent Genset", "10 kVA · Single-phase", hr=450, h4=1400, full=2400, ot=500, dep=2000),
            tpl(PG, "15 kVA Silent DG Set", "15 kVA · Acoustic Canopy", hr=550, h4=1700, full=2800, ot=600, dep=2500),
            tpl(PG, "25 kVA Silent DG Set", "25 kVA · 3-Phase Acoustic", hr=750, h4=2200, full=3600, ot=850, dep=3000),
            tpl(PG, "30 kVA / 40 kVA Silent DG Set", "40 kVA · 3-Phase 415V", hr=900, h4=2700, full=4500, ot=1000, dep=3500),
            tpl(PG, "62.5 kVA Silent DG Set", "62.5 kVA · 3-Phase 415V", hr=1150, h4=3800, full=6500, ot=1300, dep=4000),
            tpl(PG, "82.5 kVA Silent DG Set", "82.5 kVA (66 kW) · 3-Phase 415V", hr=1400, h4=4600, full=8000, ot=1550, dep=4500),
            tpl(PG, "100 kVA / 125 kVA Silent DG Set", "125 kVA · 3-Phase 415V", hr=1850, h4=6800, full=12000, ot=2000, dep=5000),
            tpl(PG, "160 kVA / 200 kVA Silent DG Set", "200 kVA · 3-Phase 415V", hr=2200, h4=8200, full=14500, ot=2400, min_mode="min_half_day", buf=90, dep=7000),
            tpl(PG, "250 kVA Silent DG Set", "250 kVA · Hour-Meter Tracked", hr=2600, h4=9500, full=16500, ot=2800, min_mode="min_half_day", buf=90, dep=8000),
            tpl(PG, "320 kVA / 380 kVA Silent DG Set", "380 kVA · 3-Phase 415V", hr=3400, h4=13500, full=25000, full_h=12, ot=3600, min_mode="min_half_day", buf=90, dep=12000),
            tpl(PG, "500 kVA Silent DG Set", "500 kVA (400 kWe) · Acoustic", hr=4200, h4=16500, full=30000, full_h=12, ot=4500, min_mode="min_half_day", buf=90, dep=15000),
            tpl(PG, "Portable LED Tower Light Mast", "4 × 400W LED · Telescopic Mast", hr=450, h4=1400, full=2400, ot=500, dep=2000),
            tpl(PG, "Changeover Switch & Armoured Cable Set", "250A / 50m 4-Core", per_day=1400, buf=45, dep=1500),
            tpl(PG, "Power Distribution Board & Earthing Kit", "Event/Site DB + Rod", per_day=900, buf=45, dep=1000),
        ],
        PW: [
            tpl(PW, "1 HP Monoblock Transfer Water Pump", "1 HP · Transfer", hr=180, h4=600, full=1000, ot=200, buf=45, dep=500),
            tpl(PW, "Automatic Water Pressure Booster Pump (0.5 / 1 HP)", "0.5 / 1 HP · Booster", hr=220, h4=700, full=1200, ot=250, buf=45, dep=1000),
            tpl(PW, "2 HP Dewatering Water Pump", "2 HP · Dewatering", hr=250, h4=900, full=1600, ot=300, dep=1000),
            tpl(PW, "3 HP Submersible Dewatering Pump", "3 HP · Submersible", hr=300, h4=1000, full=1700, ot=350, dep=1000),
            tpl(PW, "5 HP / 7.5 HP Heavy Dewatering Pump", "5 / 7.5 HP · Heavy", hr=600, h4=1950, full=3400, ot=650, dep=2000),
            tpl(PW, "6 HP Self-Priming Sludge / Mud Pump", "6 HP · Sludge / mud", hr=450, h4=1500, full=2500, ot=500, dep=1500),
            tpl(PW, "Petrol Engine Water Pump (3 HP / 5 HP)", "3 / 5 HP · Petrol", hr=350, h4=1150, full=1950, ot=400, dep=1500),
            tpl(PW, "140 bar Compact Electric Pressure Washer", "140 bar · Electric", hr=220, h4=750, full=1300, ot=250, buf=45, dep=1000),
            tpl(PW, "180 bar Commercial Electric Pressure Washer", "180 bar · Electric", hr=300, h4=1050, full=1850, ot=350, dep=1500),
            tpl(PW, "250 bar Petrol High-Pressure Washer", "250 bar · Petrol", hr=550, h4=1800, full=3200, ot=600, dep=2500),
            tpl(PW, "Tank Cleaning Wet Vacuum & Jet Kit", "Wet vacuum + jet", hr=300, h4=1000, full=1750, ot=350, dep=1500),
            tpl(PW, "Suction & Delivery Hose Roll Set", "3 inch × 30m w/ Couplings", per_day=350, buf=30, dep=500),
        ],
        SM: [
            tpl(SM, "Corded Vocal Mike + Stand Set", "Corded vocal + stand", hr=150, h4=450, full=750, ot=200, buf=45, dep=500),
            tpl(SM, "Wireless Dual UHF Mike Set", "Dual UHF wireless", hr=350, h4=1100, full=1800, ot=400, buf=45, dep=1500),
            tpl(SM, "Single Wireless Collar / Lapel Mike", "Collar / lapel wireless", hr=220, h4=650, full=1100, ot=250, buf=45, dep=800),
            tpl(SM, "Podium / Gooseneck Conference Mike", "Gooseneck conference", hr=200, h4=600, full=1000, ot=250, buf=45, dep=800),
            tpl(SM, "Portable Battery PA Trolley Speaker", "Battery PA trolley", hr=300, h4=950, full=1600, ot=350, buf=45, dep=1000),
            tpl(SM, "Active PA Speaker Pair (1,000W RMS)", "1,000W RMS pair", hr=550, h4=1800, full=3000, ot=600, dep=2000),
            tpl(SM, "Dual 18-inch Subwoofer Bass Pair", "Dual 18-inch subs", hr=650, h4=2100, full=3600, ot=700, min_mode="min_half_day", dep=2500),
            tpl(SM, "12-Channel Audio Mixer + Amplifier", "12-ch mixer + amp", hr=400, h4=1300, full=2200, ot=450, dep=2000),
            tpl(SM, "Stage LED Par Light Pack (8 Units)", "8 × LED par", hr=450, h4=1400, full=2400, ot=500, min_mode="min_half_day", dep=1500),
            tpl(SM, "Stage Warm Focus / Spotlight Pair", "Warm focus pair", hr=300, h4=950, full=1600, ot=350, buf=45, dep=1000),
            tpl(SM, "DJ Controller & Moving-Head Light Pair", "DJ + moving heads", hr=700, h4=2200, full=3800, ot=750, min_mode="min_half_day", dep=3000),
            tpl(SM, "LED Canopy & Fairy Light String Set", "Canopy fairy lights", per_day=1200, buf=45, dep=1000),
            tpl(SM, "Full HD Projector + Tripod Screen Set", "HD projector + screen", hr=450, h4=1400, full=2300, ot=500, buf=45, dep=2000),
        ],
        EF: [
            tpl(EF, "Molded Plastic Chair (Arm / Armless)", "Arm / armless", per_day=20, qty=300, buf=60, dep=1000),
            tpl(EF, "Banquet Chair with Cover & Bow", "With cover & bow", per_day=40, qty=200, buf=60, dep=2000),
            tpl(EF, "VIP Throne / Bride-Groom Sofa Set", "Bride-groom sofa", per_day=3500, qty=2, buf=60, dep=2000),
            tpl(EF, "Folding Rectangular Dining Table (6 × 2.5 ft)", "6 × 2.5 ft", per_day=100, qty=40, buf=60, dep=1500),
            tpl(EF, "Round Banquet Table (8-Seater)", "5 ft round", per_day=250, qty=25, buf=60, dep=1500),
            tpl(EF, "High Cocktail / Standing Table", "Cocktail / standing", per_day=220, qty=20, buf=60, dep=1000),
            tpl(EF, "Stainless Buffet Counter Module", "8 ft module", per_day=900, qty=8, buf=60, dep=2000),
            tpl(EF, "Podium / Lectern & Welcome Desk", "Podium + welcome desk", per_day=650, qty=4, buf=45, dep=1000),
            tpl(EF, "Modular Event Stage / Mandap Deck", "16 × 12 ft deck", full=10000, full_h=12, min_mode="none", buf=120, dep=3000),
            tpl(EF, "Waterproof Pagoda / Shamiyana Tent", "20 × 30 ft", full=8000, full_h=12, min_mode="none", buf=120, dep=3000),
            tpl(EF, "Rain Sidewall / Green Net Tarpaulin", "20 × 30 ft", per_day=500, qty=10, buf=60, dep=800),
            tpl(EF, "Event Aisle / Tent Carpet Roll", "6 × 50 ft", per_day=450, qty=12, buf=60, dep=1000),
            tpl(EF, "Event Waste Bin Pair (100 L)", "100 L pair", per_day=250, qty=10, buf=45, dep=500),
        ],
        CT: [
            tpl(CT, "Corded Impact Drilling Kit (13 mm)", "13 mm + bit box", hr=150, h4=450, full=750, ot=180, buf=30, dep=600),
            tpl(CT, "Cordless Drill / Driver Kit (18V / 20V)", "18V / 20V · 2 batteries", hr=180, h4=550, full=900, ot=200, buf=30, dep=800),
            tpl(CT, "Drum Concrete Mixer (1-Bag)", "1-bag drum mixer", hr=400, h4=1400, full=2500, ot=450, dep=2500),
            tpl(CT, "Concrete Needle Vibrator", "Needle vibrator", hr=220, h4=700, full=1200, ot=250, buf=45, dep=1000),
            tpl(CT, "Plate Compactor (90 kg)", "90 kg plate", hr=300, h4=950, full=1650, ot=350, dep=1500),
            tpl(CT, "Earth Rammer (Jumping Jack)", "Jumping jack", hr=350, h4=1100, full=1900, ot=400, dep=1500),
            tpl(CT, "Demolition Breaker Hammer (16 kg)", "16 kg breaker", hr=250, h4=800, full=1400, ot=300, buf=45, dep=1500),
            tpl(CT, "Rotary Hammer Drill (SDS-Max)", "SDS-Max rotary", hr=200, h4=650, full=1100, ot=240, buf=45, dep=1000),
            tpl(CT, "Concrete Core Cutting Machine", "Core cutting", hr=350, h4=1150, full=2000, ot=400, buf=45, dep=2000),
            tpl(CT, "Bar Bending / Rebar Cutting Machine", "Bar bend / cut", hr=400, h4=1350, full=2400, ot=450, dep=2500),
            tpl(CT, "Inverter Arc Welding Machine (300A)", "300A inverter", hr=220, h4=700, full=1200, ot=250, buf=45, dep=1500),
            tpl(CT, "Tile / Masonry / Groove Cutter (14-inch)", "14-inch cutter", hr=220, h4=700, full=1200, ot=250, buf=45, dep=1000),
            tpl(CT, "MS H-Frame Scaffolding Bay Set", "2m × 1.5m bay", per_day=120, qty=40, buf=60, dep=2000),
            tpl(CT, "Shuttering Plate & Acrow Prop Set", "Shuttering set", per_day=80, qty=60, buf=60, dep=2000),
            tpl(CT, "Aluminium Extension Ladder (24 ft)", "24 ft ladder", per_day=300, qty=6, buf=45, dep=1000),
        ],
        CU: [
            tpl(CU, "Room / Window Air Cooler (50–70 L)", "50–70 L", hr=180, h4=550, full=900, ot=200, buf=45, dep=600),
            tpl(CU, "Jumbo Desert Air Cooler (100L)", "100 L desert", hr=300, h4=950, full=1500, ot=350, dep=1000),
            tpl(CU, "Pedestal Mist / Fog Fan (26-inch)", "26-inch mist fan", hr=250, h4=750, full=1620, ot=300, dep=1000),
            tpl(CU, "High-Velocity Farrata / Pedestal Fan", "Farrata / pedestal", per_day=300, qty=12, buf=45, dep=500),
            tpl(CU, "Portable Spot AC (1 Ton)", "1 Ton spot AC", h4=1200, full=2000, ot=300, min_mode="min_half_day", buf=90, dep=2000),
            tpl(CU, "Portable Tower AC (2 Ton)", "2 Ton tower AC", h4=1800, full=3000, ot=450, min_mode="min_half_day", buf=90, dep=3000),
            tpl(CU, "Temporary Split AC Pack (1.5 Ton)", "1.5 Ton split pack", full=2200, full_h=12, min_mode="none", buf=120, dep=3500),
            tpl(CU, "Exhaust Fan Frame Unit (24-inch)", "24-inch exhaust", per_day=400, qty=6, buf=45, dep=500),
            tpl(CU, "Mobile Hot/Cold Water Dispenser", "Hot/cold dispenser", per_day=350, qty=8, buf=45, dep=500),
            tpl(CU, "Insulated Ice Box / Chiller Chest (100 L)", "100 L ice box", per_day=450, qty=6, buf=45, dep=800),
        ],
    }


def main() -> None:
    cat = catalog()
    total = sum(len(v) for v in cat.values())
    assert total == 78, f"expected 78 items, got {total}"
    lines = [
        "/** Equipment master — frozen v6 EQUIPMENT_MASTER_FINAL (78 items). Generated by _gen_equipment_master_js.py */",
    ]
    for slug, items in cat.items():
        lines.append(f"MASTER_ITEMS_BY_CATEGORY.{slug} = {json.dumps(items, indent=2)};")
    OUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"wrote {OUT.name} ({total} items)")


if __name__ == "__main__":
    main()