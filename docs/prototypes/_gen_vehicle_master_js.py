#!/usr/bin/env python3
"""Generate _rental_vehicle_master.js from structured Car & Traveller catalog."""
from __future__ import annotations

import json
from pathlib import Path

DIR = Path(__file__).resolve().parent
OUT = DIR / "_rental_vehicle_master.js"

VEHICLE_SUBCATEGORIES = [
    {"slug": "hatchbacks", "label": "Hatchbacks", "seatRange": "4+D (5 total)", "icon": "🚗",
     "examples": "Alto K10, Swift, i20, Tiago"},
    {"slug": "sedans", "label": "Sedans", "seatRange": "4+D (5 total)", "icon": "🚙",
     "examples": "Dzire, Etios, Honda City, Camry Hybrid"},
    {"slug": "muvs_mpvs", "label": "MUVs & MPVs", "seatRange": "5+D to 8+D (6–9 total)", "icon": "👨‍👩‍👧‍👦",
     "examples": "Ertiga, Innova Crysta, Carens, XL6"},
    {"slug": "suvs", "label": "Compact & Full-Size SUVs", "seatRange": "3+D to 6+D (4–7 total)", "icon": "🛻",
     "examples": "Creta, Nexon, Thar, Fortuner"},
    {"slug": "ev_cars", "label": "Electric Cars & EV MPVs", "seatRange": "4+D to 6+D (5–7 total)", "icon": "⚡",
     "examples": "Nexon EV, Windsor EV, Carens Clavis EV"},
    {"slug": "luxury_wedding", "label": "Luxury & Wedding Cars", "seatRange": "4+D to 7+D (5–8 total)", "icon": "💍",
     "examples": "E-Class, S-Class, Vellfire, V-Class"},
    {"slug": "tempo_travellers", "label": "Force Tempo Travellers", "seatRange": "9+D to 26+D (10–27 total)", "icon": "🚐",
     "examples": "3050WB 9+D, 3350WB Maharaja, 4020WB 20+D"},
    {"slug": "force_urbania", "label": "Force Urbania Vans", "seatRange": "9+D to 16+D (10–17 total)", "icon": "🚐",
     "examples": "3350WB, 3615WB, 4400WB 16+D (17 total)"},
    {"slug": "tourist_buses", "label": "Tourist Mini Buses & Coaches", "seatRange": "21+D to 50+D (22–51 total)", "icon": "🚌",
     "examples": "Mini Glider, BharatBenz, Volvo multi-axle"},
]

# use_case per vehicle name (from product spec)
USE_CASES: dict[str, str] = {
    "Maruti Suzuki Alto K10": "Compact town errands & budget self-drive",
    "Maruti Suzuki WagonR / Tour H3": "Tall cabin, easy senior entry, city taxi workhorse",
    "Maruti Suzuki Swift": "Short local runs & self-drive",
    "Maruti Suzuki Baleno / Toyota Glanza": "Spacious rear legroom for airport drops",
    "Hyundai Grand i10 Nios": "City errands & short-radius rentals",
    "Hyundai i20": "Premium hatchback self-drive",
    "Tata Tiago / Altroz": "Highway-ready hatchback self-drive",
    "Maruti Suzuki Dzire / Tour S": "India's #1 airport & city taxi sedan",
    "Toyota Etios": "Classic fleet sedan with deep boot for suitcases",
    "Hyundai Aura": "City & intercity budget sedan",
    "Honda Amaze": "Compact sedan with wide boot",
    "Honda City": "Executive business & wedding guest drops",
    "Volkswagen Virtus / Skoda Slavia": "Highway executive sedan",
    "Toyota Camry Hybrid": "Chauffeur-driven corporate & VIP transfers",
    "Renault Triber (6+D)": "Budget modular 3-row family car",
    "Maruti Suzuki Ertiga / Tour M (6+D)": "Most-booked Kerala & pan-India family MUV",
    "Toyota Rumion (6+D)": "Fleet-friendly Ertiga twin",
    "Maruti Suzuki XL6 (5+D Captain)": "Comfortable family highway trips",
    "Kia Carens / Carens Clavis (6+D)": "Spacious 3-row family & airport MPV",
    "Mahindra Marazzo (7+D)": "Quiet highway people-mover",
    "Toyota Innova Crysta (6+D Captain)": "Gold-standard outstation & hill-station workhorse",
    "Toyota Innova Crysta (7+D Bench)": "Gold-standard outstation & Sabarimala groups",
    "Toyota Innova Hycross / Invicto (6+D)": "Long-distance chauffeur comfort",
    "Mahindra Bolero Neo Plus (8+D)": "Rugged rural & high-range people carrier",
    "Tata Punch / Hyundai Exter": "High-clearance compact city crossover",
    "Maruti Suzuki Brezza / Fronx": "Easy town & highway self-drive",
    "Tata Nexon": "Popular self-drive compact SUV",
    "Hyundai Creta / Kia Seltos": "Top mid-size SUV for family & business trips",
    "Mahindra Thar 3-Door (3+D)": "Leisure & hill-trip self-drive",
    "Mahindra Thar Roxx 5-Door (4+D)": "Leisure & hill-trip self-drive",
    "Mahindra Scorpio Classic / Scorpio-N (6+D)": "Tough rural, wedding & hill-station SUV",
    "Mahindra XUV700 / Tata Safari (6+D)": "Executive 3-row highway SUV",
    "Toyota Fortuner / Legender (6+D)": "VIP convoy, wedding & corporate travel",
    "Tata Tigor EV / Xpres-T EV": "Quiet city & airport fleet sedan",
    "Tata Punch EV / Nexon EV": "Local & short-intercity EV rental",
    "MG Windsor EV": "Lounge-style rear legroom for city chauffeur rides",
    "Kia Carens Clavis EV (6+D)": "3-row electric family MPV",
    "BYD eMAX 7 (6+D)": "Chauffeur-driven corporate & airport EV MPV",
    "Mahindra XEV 9S (6+D)": "Long-range 3-row electric SUV",
    "Mercedes-Benz E-Class / BMW 5 Series / Audi A6": "Bridal car & CXO airport transfers",
    "Mercedes-Benz S-Class / BMW i7": "Flagship wedding & VIP chauffeur car",
    "Kia Carnival Limousine (6+D)": "Executive lounge MPV",
    "Toyota Vellfire / MG M9 EV (6+D)": "Ultra-luxury bridal & celebrity van",
    "Mercedes-Benz V-Class (6+D)": "VIP group lounge van",
    "Force Traveller 3050WB (9+D Luxury)": "Tight town roads & small family trips",
    "Force Traveller 3350WB (12+D AC)": "Most popular Kerala family & wedding van",
    "Force Traveller 3350WB (14+D AC)": "Most popular Kerala family & wedding van",
    "Force Traveller 3700WB (17+D AC)": "Medium tour groups & parish outings",
    "Force Traveller 4020WB (20+D AC)": "Large wedding & pilgrimage groups",
    "Force Traveller 26 (26+D AC)": "High-capacity short/medium group shuttle",
    "Force Urbania 3350WB (9+D / 10 Total)": "Monocoque car-like comfort",
    "Force Urbania 3615WB (12+D / 13 Total)": "Best balance of legroom & luggage",
    "Force Urbania 4400WB (16+D / 17 Total)": "Premium group tours & corporate retreats",
    "Executive Mini Bus / Benz Mini Glider (22+D)": "Weddings & hill-station tours",
    "Tourist Coach 2+2 AC (32+D)": "School, parish & office outings",
    "BharatBenz Tourist Bus 2+2 AC (35+D)": "Kerala's go-to mid-size luxury tour bus",
    "BharatBenz / Benz Glider 2+2 AC (45+D)": "Large wedding convoys & Sabarimala groups",
    "Volvo B8R / 9600 Semi-Sleeper AC (45+D)": "Long-distance interstate tours",
    "Ashok Leyland / Standard Air Bus 2+3 (49+D)": "Lowest cost per head for large events",
}

VEHICLE_MASTER_CATALOG: dict[str, list[dict]] = {
    "hatchbacks": [
        {"name": "Maruti Suzuki Alto K10", "passenger_seats": 4, "fuel": "Petrol / CNG", "pkg_4h_40km": 1000, "pkg_8h_80km": 1600, "per_day": 1600, "extra_km": 12, "extra_hr": 120, "driver_batta": 400, "night_halt": 350},
        {"name": "Maruti Suzuki WagonR / Tour H3", "passenger_seats": 4, "fuel": "Petrol / CNG", "pkg_4h_40km": 1100, "pkg_8h_80km": 1800, "per_day": 1800, "extra_km": 13, "extra_hr": 130, "driver_batta": 400, "night_halt": 350},
        {"name": "Maruti Suzuki Swift", "passenger_seats": 4, "fuel": "Petrol / CNG", "pkg_4h_40km": 1200, "pkg_8h_80km": 1900, "per_day": 1900, "extra_km": 14, "extra_hr": 140, "driver_batta": 400, "night_halt": 350},
        {"name": "Maruti Suzuki Baleno / Toyota Glanza", "passenger_seats": 4, "fuel": "Petrol / CNG", "pkg_4h_40km": 1350, "pkg_8h_80km": 2100, "per_day": 2100, "extra_km": 15, "extra_hr": 150, "driver_batta": 450, "night_halt": 400},
        {"name": "Hyundai Grand i10 Nios", "passenger_seats": 4, "fuel": "Petrol / CNG", "pkg_4h_40km": 1200, "pkg_8h_80km": 1900, "per_day": 1900, "extra_km": 14, "extra_hr": 140, "driver_batta": 400, "night_halt": 350},
        {"name": "Hyundai i20", "passenger_seats": 4, "fuel": "Petrol", "pkg_4h_40km": 1400, "pkg_8h_80km": 2200, "per_day": 2200, "extra_km": 15, "extra_hr": 160, "driver_batta": 450, "night_halt": 400},
        {"name": "Tata Tiago / Altroz", "passenger_seats": 4, "fuel": "Petrol / CNG", "pkg_4h_40km": 1250, "pkg_8h_80km": 2000, "per_day": 2000, "extra_km": 14, "extra_hr": 150, "driver_batta": 400, "night_halt": 350},
    ],
    "sedans": [
        {"name": "Maruti Suzuki Dzire / Tour S", "passenger_seats": 4, "fuel": "Petrol / CNG", "pkg_4h_40km": 1600, "pkg_8h_80km": 2500, "per_day": 2500, "extra_km": 17, "extra_hr": 180, "driver_batta": 500, "night_halt": 400},
        {"name": "Toyota Etios", "passenger_seats": 4, "fuel": "Diesel / Petrol", "pkg_4h_40km": 1600, "pkg_8h_80km": 2500, "per_day": 2500, "extra_km": 17, "extra_hr": 180, "driver_batta": 500, "night_halt": 400},
        {"name": "Hyundai Aura", "passenger_seats": 4, "fuel": "Petrol / CNG", "pkg_4h_40km": 1600, "pkg_8h_80km": 2500, "per_day": 2500, "extra_km": 17, "extra_hr": 180, "driver_batta": 500, "night_halt": 400},
        {"name": "Honda Amaze", "passenger_seats": 4, "fuel": "Petrol", "pkg_4h_40km": 1650, "pkg_8h_80km": 2600, "per_day": 2600, "extra_km": 17, "extra_hr": 180, "driver_batta": 500, "night_halt": 400},
        {"name": "Honda City", "passenger_seats": 4, "fuel": "Petrol / Hybrid", "pkg_4h_40km": 2100, "pkg_8h_80km": 3400, "per_day": 3400, "extra_km": 21, "extra_hr": 240, "driver_batta": 500, "night_halt": 500},
        {"name": "Volkswagen Virtus / Skoda Slavia", "passenger_seats": 4, "fuel": "Petrol", "pkg_4h_40km": 2200, "pkg_8h_80km": 3500, "per_day": 3500, "extra_km": 22, "extra_hr": 250, "driver_batta": 500, "night_halt": 500},
        {"name": "Toyota Camry Hybrid", "passenger_seats": 4, "fuel": "Strong Hybrid", "pkg_4h_40km": 4800, "pkg_8h_80km": 7500, "per_day": 7500, "extra_km": 45, "extra_hr": 500, "driver_batta": 700, "night_halt": 700},
    ],
    "muvs_mpvs": [
        {"name": "Renault Triber (6+D)", "passenger_seats": 6, "fuel": "Petrol", "pkg_4h_40km": 1700, "pkg_8h_80km": 2600, "per_day": 2600, "extra_km": 17, "extra_hr": 190, "driver_batta": 500, "night_halt": 400},
        {"name": "Maruti Suzuki Ertiga / Tour M (6+D)", "passenger_seats": 6, "fuel": "Petrol / CNG", "pkg_4h_40km": 1900, "pkg_8h_80km": 2800, "per_day": 2800, "extra_km": 18, "extra_hr": 200, "driver_batta": 500, "night_halt": 400},
        {"name": "Toyota Rumion (6+D)", "passenger_seats": 6, "fuel": "Petrol / CNG", "pkg_4h_40km": 1900, "pkg_8h_80km": 2800, "per_day": 2800, "extra_km": 18, "extra_hr": 200, "driver_batta": 500, "night_halt": 400},
        {"name": "Maruti Suzuki XL6 (5+D Captain)", "passenger_seats": 5, "fuel": "Petrol / CNG", "pkg_4h_40km": 2000, "pkg_8h_80km": 3000, "per_day": 3000, "extra_km": 19, "extra_hr": 210, "driver_batta": 500, "night_halt": 450},
        {"name": "Kia Carens / Carens Clavis (6+D)", "passenger_seats": 6, "fuel": "Petrol / Diesel", "pkg_4h_40km": 2100, "pkg_8h_80km": 3200, "per_day": 3200, "extra_km": 20, "extra_hr": 220, "driver_batta": 500, "night_halt": 450},
        {"name": "Mahindra Marazzo (7+D)", "passenger_seats": 7, "fuel": "Diesel", "pkg_4h_40km": 2100, "pkg_8h_80km": 3200, "per_day": 3200, "extra_km": 20, "extra_hr": 220, "driver_batta": 500, "night_halt": 450},
        {"name": "Toyota Innova Crysta (6+D Captain)", "passenger_seats": 6, "fuel": "Diesel", "pkg_4h_40km": 2200, "pkg_8h_80km": 3500, "per_day": 3500, "extra_km": 23, "extra_hr": 250, "driver_batta": 500, "night_halt": 500},
        {"name": "Toyota Innova Crysta (7+D Bench)", "passenger_seats": 7, "fuel": "Diesel", "pkg_4h_40km": 2200, "pkg_8h_80km": 3500, "per_day": 3500, "extra_km": 23, "extra_hr": 250, "driver_batta": 500, "night_halt": 500},
        {"name": "Toyota Innova Hycross / Invicto (6+D)", "passenger_seats": 6, "fuel": "Strong Hybrid", "pkg_4h_40km": 2600, "pkg_8h_80km": 4100, "per_day": 4100, "extra_km": 26, "extra_hr": 300, "driver_batta": 550, "night_halt": 550},
        {"name": "Mahindra Bolero Neo Plus (8+D)", "passenger_seats": 8, "fuel": "Diesel", "pkg_4h_40km": 2100, "pkg_8h_80km": 3300, "per_day": 3300, "extra_km": 21, "extra_hr": 230, "driver_batta": 500, "night_halt": 500},
    ],
    "suvs": [
        {"name": "Tata Punch / Hyundai Exter", "passenger_seats": 4, "fuel": "Petrol / CNG", "pkg_4h_40km": 1400, "pkg_8h_80km": 2200, "per_day": 2200, "extra_km": 15, "extra_hr": 160, "driver_batta": 450, "night_halt": 400},
        {"name": "Maruti Suzuki Brezza / Fronx", "passenger_seats": 4, "fuel": "Petrol / CNG", "pkg_4h_40km": 1650, "pkg_8h_80km": 2600, "per_day": 2600, "extra_km": 17, "extra_hr": 180, "driver_batta": 500, "night_halt": 400},
        {"name": "Tata Nexon", "passenger_seats": 4, "fuel": "Petrol / Diesel", "pkg_4h_40km": 1650, "pkg_8h_80km": 2600, "per_day": 2600, "extra_km": 17, "extra_hr": 180, "driver_batta": 500, "night_halt": 400},
        {"name": "Hyundai Creta / Kia Seltos", "passenger_seats": 4, "fuel": "Petrol / Diesel", "pkg_4h_40km": 2000, "pkg_8h_80km": 3200, "per_day": 3200, "extra_km": 20, "extra_hr": 220, "driver_batta": 500, "night_halt": 450},
        {"name": "Mahindra Thar 3-Door (3+D)", "passenger_seats": 3, "fuel": "Diesel / Petrol", "pkg_4h_40km": 2200, "pkg_8h_80km": 3500, "per_day": 3500, "extra_km": 22, "extra_hr": 250, "driver_batta": 500, "night_halt": 500},
        {"name": "Mahindra Thar Roxx 5-Door (4+D)", "passenger_seats": 4, "fuel": "Diesel / Petrol", "pkg_4h_40km": 2500, "pkg_8h_80km": 3900, "per_day": 3900, "extra_km": 24, "extra_hr": 280, "driver_batta": 550, "night_halt": 500},
        {"name": "Mahindra Scorpio Classic / Scorpio-N (6+D)", "passenger_seats": 6, "fuel": "Diesel", "pkg_4h_40km": 2300, "pkg_8h_80km": 3600, "per_day": 3600, "extra_km": 23, "extra_hr": 260, "driver_batta": 500, "night_halt": 500},
        {"name": "Mahindra XUV700 / Tata Safari (6+D)", "passenger_seats": 6, "fuel": "Diesel / Petrol", "pkg_4h_40km": 2600, "pkg_8h_80km": 4100, "per_day": 4100, "extra_km": 26, "extra_hr": 300, "driver_batta": 550, "night_halt": 550},
        {"name": "Toyota Fortuner / Legender (6+D)", "passenger_seats": 6, "fuel": "Diesel", "pkg_4h_40km": 4500, "pkg_8h_80km": 7200, "per_day": 7200, "extra_km": 42, "extra_hr": 480, "driver_batta": 700, "night_halt": 700},
    ],
    "ev_cars": [
        {"name": "Tata Tigor EV / Xpres-T EV", "passenger_seats": 4, "fuel": "Electric", "pkg_4h_40km": 1500, "pkg_8h_80km": 2400, "per_day": 2400, "extra_km": 15, "extra_hr": 170, "driver_batta": 500, "night_halt": 400},
        {"name": "Tata Punch EV / Nexon EV", "passenger_seats": 4, "fuel": "Electric", "pkg_4h_40km": 1700, "pkg_8h_80km": 2700, "per_day": 2700, "extra_km": 16, "extra_hr": 190, "driver_batta": 500, "night_halt": 400},
        {"name": "MG Windsor EV", "passenger_seats": 4, "fuel": "Electric", "pkg_4h_40km": 1900, "pkg_8h_80km": 3000, "per_day": 3000, "extra_km": 18, "extra_hr": 210, "driver_batta": 500, "night_halt": 450},
        {"name": "Kia Carens Clavis EV (6+D)", "passenger_seats": 6, "fuel": "Electric", "pkg_4h_40km": 2300, "pkg_8h_80km": 3600, "per_day": 3600, "extra_km": 21, "extra_hr": 250, "driver_batta": 550, "night_halt": 500},
        {"name": "BYD eMAX 7 (6+D)", "passenger_seats": 6, "fuel": "Electric", "pkg_4h_40km": 2800, "pkg_8h_80km": 4400, "per_day": 4400, "extra_km": 26, "extra_hr": 300, "driver_batta": 600, "night_halt": 550},
        {"name": "Mahindra XEV 9S (6+D)", "passenger_seats": 6, "fuel": "Electric", "pkg_4h_40km": 2500, "pkg_8h_80km": 3900, "per_day": 3900, "extra_km": 23, "extra_hr": 270, "driver_batta": 550, "night_halt": 500},
    ],
    "luxury_wedding": [
        {"name": "Mercedes-Benz E-Class / BMW 5 Series / Audi A6", "passenger_seats": 4, "fuel": "Petrol / Diesel", "pkg_4h_40km": 6500, "pkg_8h_80km": 10500, "per_day": 10500, "extra_km": 65, "extra_hr": 750, "driver_batta": 800, "night_halt": 800},
        {"name": "Mercedes-Benz S-Class / BMW i7", "passenger_seats": 4, "fuel": "Hybrid / Electric", "pkg_4h_40km": 12000, "pkg_8h_80km": 19000, "per_day": 19000, "extra_km": 110, "extra_hr": 1200, "driver_batta": 1000, "night_halt": 1000},
        {"name": "Kia Carnival Limousine (6+D)", "passenger_seats": 6, "fuel": "Diesel", "pkg_4h_40km": 5500, "pkg_8h_80km": 8800, "per_day": 8800, "extra_km": 52, "extra_hr": 600, "driver_batta": 750, "night_halt": 750},
        {"name": "Toyota Vellfire / MG M9 EV (6+D)", "passenger_seats": 6, "fuel": "Hybrid / Electric", "pkg_4h_40km": 11500, "pkg_8h_80km": 18000, "per_day": 18000, "extra_km": 100, "extra_hr": 1100, "driver_batta": 1000, "night_halt": 1000},
        {"name": "Mercedes-Benz V-Class (6+D)", "passenger_seats": 6, "fuel": "Diesel", "pkg_4h_40km": 9500, "pkg_8h_80km": 15000, "per_day": 15000, "extra_km": 85, "extra_hr": 950, "driver_batta": 900, "night_halt": 900},
    ],
    "tempo_travellers": [
        {"name": "Force Traveller 3050WB (9+D Luxury)", "passenger_seats": 9, "fuel": "Diesel", "pkg_4h_40km": 2600, "pkg_8h_80km": 4200, "per_day": 4200, "extra_km": 20, "extra_hr": 280, "driver_batta": 600, "night_halt": 600},
        {"name": "Force Traveller 3350WB (12+D AC)", "passenger_seats": 12, "fuel": "Diesel", "pkg_4h_40km": 2800, "pkg_8h_80km": 4500, "per_day": 4500, "extra_km": 20, "extra_hr": 300, "driver_batta": 600, "night_halt": 600},
        {"name": "Force Traveller 3350WB (14+D AC)", "passenger_seats": 14, "fuel": "Diesel", "pkg_4h_40km": 3100, "pkg_8h_80km": 4900, "per_day": 4900, "extra_km": 22, "extra_hr": 320, "driver_batta": 650, "night_halt": 650},
        {"name": "Force Traveller 3700WB (17+D AC)", "passenger_seats": 17, "fuel": "Diesel / CNG", "pkg_4h_40km": 3400, "pkg_8h_80km": 5400, "per_day": 5400, "extra_km": 24, "extra_hr": 350, "driver_batta": 700, "night_halt": 700},
        {"name": "Force Traveller 4020WB (20+D AC)", "passenger_seats": 20, "fuel": "Diesel / CNG", "pkg_4h_40km": 3800, "pkg_8h_80km": 6000, "per_day": 6000, "extra_km": 26, "extra_hr": 400, "driver_batta": 750, "night_halt": 750},
        {"name": "Force Traveller 26 (26+D AC)", "passenger_seats": 26, "fuel": "Diesel", "pkg_4h_40km": 4200, "pkg_8h_80km": 6800, "per_day": 6800, "extra_km": 28, "extra_hr": 450, "driver_batta": 800, "night_halt": 800},
    ],
    "force_urbania": [
        {"name": "Force Urbania 3350WB (9+D / 10 Total)", "passenger_seats": 9, "fuel": "Diesel", "pkg_4h_40km": 4200, "pkg_8h_80km": 6500, "per_day": 6500, "extra_km": 32, "extra_hr": 450, "driver_batta": 700, "night_halt": 700},
        {"name": "Force Urbania 3615WB (12+D / 13 Total)", "passenger_seats": 12, "fuel": "Diesel", "pkg_4h_40km": 4800, "pkg_8h_80km": 7500, "per_day": 7500, "extra_km": 35, "extra_hr": 500, "driver_batta": 750, "night_halt": 750},
        {"name": "Force Urbania 4400WB (16+D / 17 Total)", "passenger_seats": 16, "fuel": "Diesel", "pkg_4h_40km": 5500, "pkg_8h_80km": 8800, "per_day": 8800, "extra_km": 40, "extra_hr": 550, "driver_batta": 800, "night_halt": 800},
    ],
    "tourist_buses": [
        {"name": "Executive Mini Bus / Benz Mini Glider (22+D)", "passenger_seats": 22, "fuel": "Diesel", "pkg_4h_40km": 5800, "pkg_8h_80km": 9000, "per_day": 9000, "extra_km": 42, "extra_hr": 600, "driver_batta": 800, "night_halt": 800},
        {"name": "Tourist Coach 2+2 AC (32+D)", "passenger_seats": 32, "fuel": "Diesel", "pkg_4h_40km": 6500, "pkg_8h_80km": 10000, "per_day": 10000, "extra_km": 48, "extra_hr": 700, "driver_batta": 900, "night_halt": 900},
        {"name": "BharatBenz Tourist Bus 2+2 AC (35+D)", "passenger_seats": 35, "fuel": "Diesel", "pkg_4h_40km": 7800, "pkg_8h_80km": 12500, "per_day": 12500, "extra_km": 55, "extra_hr": 800, "driver_batta": 900, "night_halt": 900},
        {"name": "BharatBenz / Benz Glider 2+2 AC (45+D)", "passenger_seats": 45, "fuel": "Diesel", "pkg_4h_40km": 10500, "pkg_8h_80km": 17000, "per_day": 17000, "extra_km": 70, "extra_hr": 1000, "driver_batta": 1000, "night_halt": 1000},
        {"name": "Volvo B8R / 9600 Semi-Sleeper AC (45+D)", "passenger_seats": 45, "fuel": "Diesel", "pkg_4h_40km": 11000, "pkg_8h_80km": 17000, "per_day": 17000, "extra_km": 70, "extra_hr": 1000, "driver_batta": 1000, "night_halt": 1000},
        {"name": "Ashok Leyland / Standard Air Bus 2+3 (49+D)", "passenger_seats": 49, "fuel": "Diesel", "pkg_4h_40km": 8200, "pkg_8h_80km": 12500, "per_day": 12500, "extra_km": 58, "extra_hr": 850, "driver_batta": 1000, "night_halt": 1000},
    ],
}


def buffer_for(passenger_seats: int, sub: str) -> int:
    if sub in ("tempo_travellers", "force_urbania", "tourist_buses") or passenger_seats >= 9:
        return 90
    return 60


def deposit_for(sub: str, passenger_seats: int) -> int:
    if sub == "luxury_wedding":
        return 25000
    if sub == "tourist_buses":
        return 15000
    if sub in ("tempo_travellers", "force_urbania"):
        return 5000
    if passenger_seats >= 6:
        return 3000
    return 2000


def build_templates() -> list[dict]:
    out: list[dict] = []
    for sub, rows in VEHICLE_MASTER_CATALOG.items():
        for v in rows:
            ps = v["passenger_seats"]
            uc = USE_CASES.get(v["name"], "")
            spec = f"{ps}+D ({ps + 1} total) · {v['fuel']}" + (f" · {uc}" if uc else "")
            out.append({
                "category_slug": "car_rentals",
                "vehicle_subcategory": sub,
                "name": v["name"],
                "spec": spec,
                "passenger_seats": ps,
                "fuel_type": v["fuel"],
                "use_case": uc,
                "rental_mode": "with_driver",
                "black_plate_confirmed": True,
                "pkg_4h_40km_inr": v["pkg_4h_40km"],
                "pkg_8h_80km_inr": v["pkg_8h_80km"],
                "per_day_inr": v["per_day"],
                "extra_km_rate_inr": v["extra_km"],
                "extra_hr_rate_inr": v["extra_hr"],
                "driver_batta_inr": v["driver_batta"],
                "night_halt_inr": v["night_halt"],
                "tolls_note": "Tolls, parking & interstate permit extra",
                "buffer_minutes": buffer_for(ps, sub),
                "total_qty": 1,
                "hourly_rate": 0,
                "half_day_rate": 0,
                "full_day_rate": 0,
                "full_day_hours": 8,
                "per_unit_per_day": 0,
                "overtime_rate": 0,
                "min_billing_mode": "min_hours",
                "min_hours": 4,
                "fuel_policy": "Not applicable",
                "operator_policy": "Self-operated",
                "delivery_policy": "Quoted by distance",
                "deposit_inr": deposit_for(sub, ps),
            })
    return out


def main() -> None:
    templates = build_templates()
    lines = [
        "/** Car & Traveller master catalog — generated by _gen_vehicle_master_js.py */",
        "const VEHICLE_SUBCATEGORIES = " + json.dumps(VEHICLE_SUBCATEGORIES, indent=2) + ";",
        "",
        "function vehicleSubcategory(slug) {",
        "  return VEHICLE_SUBCATEGORIES.find(function (s) { return s.slug === slug; }) || null;",
        "}",
        "",
        "function vehicleSeatLabel(passengerSeats) {",
        "  const ps = num(passengerSeats);",
        "  if (!ps) return '';",
        "  return ps + ' passengers + driver (' + (ps + 1) + ' total)';",
        "}",
        "",
        "function vehicleVariantSpec(t) {",
        "  const ps = num(t.passenger_seats);",
        "  const seat = ps ? (ps + '+D (' + (ps + 1) + ' total)') : '';",
        "  const parts = [seat, t.fuel_type || t.fuel, t.use_case].filter(Boolean);",
        "  return parts.join(' · ');",
        "}",
        "",
        "const VEHICLE_MASTER_CATALOG = " + json.dumps(VEHICLE_MASTER_CATALOG, indent=2) + ";",
        "",
        "const CAR_RENTALS_MASTER_ITEMS = " + json.dumps(templates, indent=2) + ";",
        "",
        "MASTER_ITEMS_BY_CATEGORY.car_rentals = CAR_RENTALS_MASTER_ITEMS;",
        "",
        "function masterListForWizard(slug, vehicleSubSlug) {",
        "  const all = MASTER_ITEMS_BY_CATEGORY[slug] || [];",
        "  if (slug === 'car_rentals' && vehicleSubSlug) {",
        "    return all.filter(function (m) { return m.vehicle_subcategory === vehicleSubSlug; });",
        "  }",
        "  return all;",
        "}",
    ]
    OUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"wrote {OUT.name} ({len(templates)} vehicles)")


if __name__ == "__main__":
    main()