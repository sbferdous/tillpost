import 'dart:math' as math;

/// Fashion colour names the shop uses, as sRGB. The camera picks the nearest by how different two colours
/// look to the eye (CIELAB distance), not raw RGB. Add a shade here and every phone learns it.
const shopColours = <(String, int)>[
  ('White', 0xFFFFFF), ('Off-white', 0xF5F1E6), ('Cream', 0xF3E5C0), ('Ivory', 0xFFFDE8), ('Beige', 0xD9C5A0),
  ('Sand', 0xC8AD7F), ('Khaki', 0xB9A57A), ('Camel', 0xB0824F), ('Tan', 0xC49A6C), ('Light brown', 0xA67B5B),
  ('Brown', 0x7B4A2D), ('Chocolate', 0x4E2A1A), ('Coffee', 0x6F4E37), ('Rust', 0xA2421D), ('Copper', 0xB87333),
  ('Black', 0x111111), ('Charcoal', 0x36393D), ('Dark grey', 0x555A60), ('Grey', 0x8C9096), ('Ash', 0xB2B5B8),
  ('Silver', 0xC9CBCF), ('Light grey', 0xD8DADC),
  ('Red', 0xD0202E), ('Bright red', 0xF0242F), ('Cherry red', 0xB3122A), ('Blood red', 0x8A0B12), ('Maroon', 0x6E1423),
  ('Wine', 0x5E1A2B), ('Burgundy', 0x7A1F33), ('Brick red', 0x9E3B2E), ('Tomato red', 0xE5463A), ('Coral', 0xF2735E),
  ('Salmon', 0xF29A86), ('Peach', 0xF6C3A5), ('Apricot', 0xF4B183), ('Light orange', 0xF9A55A), ('Orange', 0xF2771A),
  ('Burnt orange', 0xC4561D), ('Tangerine', 0xF7891F),
  ('Baby pink', 0xF6CDD6), ('Light pink', 0xF4B6C6), ('Pink', 0xEC7FA6), ('Rose pink', 0xE36A8E), ('Hot pink', 0xEC3A8C),
  ('Magenta', 0xC4227A), ('Fuchsia', 0xD31C8E), ('Rani pink', 0xD11F6E), ('Onion pink', 0xD8A3A0), ('Dusty rose', 0xC28A8C),
  ('Blush', 0xE8B9B0), ('Mauve', 0xB784A7), ('Old rose', 0xB46F75), ('Tea pink', 0xE8B4AE),
  ('Lavender', 0xC8B6E2), ('Lilac', 0xC09FD6), ('Light purple', 0xA88BD0), ('Purple', 0x6E3A9E), ('Violet', 0x7F3FBF),
  ('Plum', 0x6B2E5F), ('Aubergine', 0x472A3F), ('Grape', 0x5B2C6F), ('Orchid', 0xB565A7),
  ('Navy', 0x1A2547), ('Midnight blue', 0x15213B), ('Dark blue', 0x1F3A7A), ('Royal blue', 0x2B4FC4), ('Blue', 0x2F6BD8),
  ('Cobalt', 0x1F4FA8), ('Denim', 0x3E5F8A), ('Steel blue', 0x4A7298), ('Sky blue', 0x86C2EC), ('Light blue', 0xAFD3EE),
  ('Baby blue', 0xC6DFF2), ('Powder blue', 0xB4CDE0), ('Ice blue', 0xD7EAF5), ('Turquoise', 0x2EC4C0), ('Aqua', 0x6FD6D6),
  ('Cyan', 0x22B8D6), ('Teal', 0x1E7F7E), ('Peacock blue', 0x0F6C7E), ('Petrol blue', 0x1B4F5E), ('Firoza', 0x3CB4B4),
  ('Mint', 0xA8E0C4), ('Sea green', 0x3C9D78), ('Light green', 0x92D27A), ('Parrot green', 0x5CB82C), ('Green', 0x2E9A44),
  ('Emerald', 0x1D8B5A), ('Bottle green', 0x0F4D32), ('Dark green', 0x1C4A2A), ('Forest green', 0x285E36),
  ('Olive', 0x707A2E), ('Olive green', 0x5E6B33), ('Army green', 0x4B5320), ('Sage', 0x9CAF88), ('Pista green', 0xB9D48A),
  ('Lime', 0xB6D93A), ('Mehendi green', 0x7C8B30),
  ('Light yellow', 0xF8EB9A), ('Lemon yellow', 0xF6E04B), ('Yellow', 0xF5CC1C), ('Golden yellow', 0xEDB51C),
  ('Mustard', 0xD1A12B), ('Turmeric', 0xD99A1E), ('Gold', 0xC9A23A), ('Antique gold', 0xA88A3E), ('Honey', 0xC98E35),
];

/// The two nearest shop colour names for an sRGB colour, best first.
List<(String name, int rgb)> nearestColours(int r, int g, int b, {int count = 2}) {
  final lab = _lab(r, g, b);
  final scored = [
    for (final c in shopColours) (c, _dist(lab, _lab((c.$2 >> 16) & 0xFF, (c.$2 >> 8) & 0xFF, c.$2 & 0xFF))),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final s in scored.take(count)) s.$1];
}

/// White balance: scale channels so the patch the user says is white reads as neutral grey-white.
(int, int, int) whiteBalanced(int r, int g, int b, (double, double, double)? white) {
  if (white == null) return (r, g, b);
  int f(int v, double w) => (v * 245 / math.max(w, 1)).round().clamp(0, 255);
  return (f(r, white.$1), f(g, white.$2), f(b, white.$3));
}

/// YUV (as Android cameras deliver frames) to sRGB.
(int, int, int) yuvToRgb(double y, double u, double v) {
  final r = y + 1.402 * (v - 128);
  final g = y - 0.344136 * (u - 128) - 0.714136 * (v - 128);
  final b = y + 1.772 * (u - 128);
  return (r.round().clamp(0, 255), g.round().clamp(0, 255), b.round().clamp(0, 255));
}

(double, double, double) _lab(int r, int g, int b) {
  double lin(int c) {
    final s = c / 255;
    return s <= 0.04045 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  final lr = lin(r), lg = lin(g), lb = lin(b);
  final x = (lr * 0.4124 + lg * 0.3576 + lb * 0.1805) / 0.95047;
  final y = lr * 0.2126 + lg * 0.7152 + lb * 0.0722;
  final z = (lr * 0.0193 + lg * 0.1192 + lb * 0.9505) / 1.08883;
  double f(double t) => t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
  return (116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z)));
}

double _dist((double, double, double) a, (double, double, double) b) {
  final dl = a.$1 - b.$1, da = a.$2 - b.$2, db = a.$3 - b.$3;
  return dl * dl + da * da + db * db;
}
