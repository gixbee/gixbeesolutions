/// Shared service IDs link customer selections to published salon rates.
typedef MakeupServiceDefinition = ({
  String id,
  String name,
  String blurb,
  String emoji,
  String audience,
  int price
});
const makeupServiceDefinitions = <MakeupServiceDefinition>[
  (
    id: "ind_w_haircut",
    name: "Haircut or trim",
    blurb: "Basic shaping, layering, or split-end cleanup.",
    emoji: "💇‍♀️",
    audience: "women",
    price: 500
  ),
  (
    id: "ind_w_wash",
    name: "Hair wash and blow-dry",
    blurb: "Shampoo, conditioning, and simple heat styling.",
    emoji: "💨",
    audience: "women",
    price: 500
  ),
  (
    id: "ind_w_spa",
    name: "Hair spa",
    blurb: "Deep-conditioning mask and steam for dry or frizzy hair.",
    emoji: "🧴",
    audience: "women",
    price: 1100
  ),
  (
    id: "ind_w_colour",
    name: "Hair colouring or root touch-up",
    blurb: "Grey coverage or a single-tone global colour.",
    emoji: "🎨",
    audience: "women",
    price: 1200
  ),
  (
    id: "ind_w_threading",
    name: "Eyebrow or upper-lip threading",
    blurb: "Quick hair removal and brow shaping.",
    emoji: "🪷",
    audience: "women",
    price: 50
  ),
  (
    id: "ind_w_facial",
    name: "Facial or cleanup",
    blurb: "Deep cleansing, exfoliation, and glow mask for the face.",
    emoji: "✨",
    audience: "women",
    price: 600
  ),
  (
    id: "ind_w_detan",
    name: "Bleach or de-tan (face and neck)",
    blurb: "Quick brightening treatment for sun tan.",
    emoji: "🌿",
    audience: "women",
    price: 500
  ),
  (
    id: "ind_w_wax",
    name: "Waxing (single zone)",
    blurb: "Underarms, half/full arms, or half/full legs.",
    emoji: "🕯️",
    audience: "women",
    price: 250
  ),
  (
    id: "ind_w_mani",
    name: "Manicure or pedicure",
    blurb: "Nail shaping, cuticle care, scrub, and polish.",
    emoji: "💅",
    audience: "women",
    price: 900
  ),
  (
    id: "ind_w_massage",
    name: "Head massage (oil champi)",
    blurb: "Standalone scalp massage with warm oil.",
    emoji: "💆",
    audience: "women",
    price: 500
  ),
  (
    id: "ind_m_haircut",
    name: "Haircut",
    blurb: "Scissor cut, fade, or regular trim.",
    emoji: "💇‍♂️",
    audience: "men",
    price: 300
  ),
  (
    id: "ind_m_beard",
    name: "Beard trim or shaping",
    blurb: "Line-up, fading, or length cleanup.",
    emoji: "✂️",
    audience: "men",
    price: 180
  ),
  (
    id: "ind_m_shave",
    name: "Clean shave",
    blurb: "Traditional razor shave with hot towel and aftershave.",
    emoji: "🪒",
    audience: "men",
    price: 150
  ),
  (
    id: "ind_m_wash",
    name: "Hair wash and styling",
    blurb: "Shampoo, blow-dry, and gel or wax set.",
    emoji: "💈",
    audience: "men",
    price: 350
  ),
  (
    id: "ind_m_colour",
    name: "Hair or beard colouring",
    blurb: "Grey coverage or natural black/brown dye.",
    emoji: "🎨",
    audience: "men",
    price: 500
  ),
  (
    id: "ind_m_spa",
    name: "Hair spa",
    blurb: "Scalp cleansing and conditioning treatment.",
    emoji: "🧴",
    audience: "men",
    price: 850
  ),
  (
    id: "ind_m_facial",
    name: "Facial or cleanup",
    blurb: "Oil control, blackhead removal, and basic hydration.",
    emoji: "🧖‍♂️",
    audience: "men",
    price: 600
  ),
  (
    id: "ind_m_detan",
    name: "De-tan (face and neck)",
    blurb: "Tan removal pack after sun exposure.",
    emoji: "🌿",
    audience: "men",
    price: 500
  ),
  (
    id: "ind_m_massage",
    name: "Head massage (oil champi)",
    blurb: "Relaxing oil massage for scalp and shoulders.",
    emoji: "💆",
    audience: "men",
    price: 400
  ),
  (
    id: "ind_m_mani",
    name: "Manicure or pedicure",
    blurb: "Basic nail trim, buffing, and heel/hand cleanup.",
    emoji: "💅",
    audience: "men",
    price: 800
  ),
];
