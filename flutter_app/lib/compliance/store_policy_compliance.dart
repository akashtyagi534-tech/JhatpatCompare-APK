import 'dart:math';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

const String kMandatoryLegalDisclaimer =
    'JhatpatCompare is an independent price-comparison utility. We are not affiliated with, endorsed by, or officially connected to any third-party retail or delivery brand. All purchases happen directly on the user\'s chosen store.';

const List<String> kGenericPreferredStoreOptions = [
  'Auto',
  'Quick Store A',
  'Express Mart',
  'Flash Mart',
  'SuperMart',
  'Instant Basket',
  'FoodExpress',
  'DineFast',
];

const Map<String, String> _kBrandToGenericDisplay = {
  'blinkit': 'Quick Store A',
  'grofers': 'Quick Store A',
  'zepto': 'Express Mart',
  'zeptonow': 'Express Mart',
  'flipkart minutes': 'Flash Mart',
  'bigbasket': 'SuperMart',
  'big basket': 'SuperMart',
  'swiggy instamart': 'Instant Basket',
  'instamart': 'Instant Basket',
  'amazon': 'MegaStore',
  'flipkart': 'ValueKart',
  'myntra': 'StyleHub',
  'meesho': 'BudgetBazaar',
  'jiomart': 'FreshMart',
  'ajio': 'TrendPoint',
  'dmart ready': 'DailyMart',
  'dmart': 'DailyMart',
  'croma': 'TechPlaza',
  'reliance digital': 'ElectroMart',
  'swiggy & zomato': 'Food Delivery Stores',
  'swiggy': 'FoodExpress',
  'zomato': 'DineFast',
  'nykaa': 'GlowStore',
  'tata 1mg': 'HealthMart',
  '1mg': 'HealthMart',
  'dominos': 'Pizza Partner',
};

const Map<String, String> _kGenericToBackendKey = {
  'Auto': 'Auto',
  'Quick Store A': 'Blinkit',
  'Express Mart': 'Zepto',
  'Flash Mart': 'Flipkart Minutes',
  'SuperMart': 'BigBasket',
  'Instant Basket': 'Instamart',
  'MegaStore': 'Amazon',
  'ValueKart': 'Flipkart',
  'StyleHub': 'Myntra',
  'BudgetBazaar': 'Meesho',
  'FreshMart': 'JioMart',
  'TrendPoint': 'Ajio',
  'DailyMart': 'DMart',
  'TechPlaza': 'Croma',
  'ElectroMart': 'Reliance Digital',
  'FoodExpress': 'Swiggy',
  'DineFast': 'Zomato',
};

/// Maps raw internal/backend store identifiers to trademark-safe generic labels for UI rendering.
String sanitizeStoreDisplayName(String rawPlatform) {
  final trimmed = rawPlatform.trim();
  if (trimmed.isEmpty) return 'Partner Store';
  final lower = trimmed.toLowerCase();

  final exact = _kBrandToGenericDisplay[lower];
  if (exact != null) return exact;

  // Preserve longer compound matches first
  for (final entry in _kBrandToGenericDisplay.entries) {
    if (lower.contains(entry.key)) {
      return entry.value;
    }
  }
  return trimmed;
}

/// Converts a generic display label back to the internal backend identifier for API parameters.
String toBackendPreferredStoreKey(String storeValue) {
  final trimmed = storeValue.trim();
  if (trimmed.isEmpty) return 'Auto';
  return _kGenericToBackendKey[trimmed] ?? trimmed;
}

/// Replaces any restricted third-party store names inside descriptive UI strings with generic labels.
String sanitizeStoreText(String rawText) {
  if (rawText.isEmpty) return rawText;
  var out = rawText;
  final replacements = <MapEntry<RegExp, String>>[
    MapEntry(RegExp(r'\bflipkart\s+minutes\b', caseSensitive: false), 'Flash Mart'),
    MapEntry(RegExp(r'\bswiggy\s+instamart\b', caseSensitive: false), 'Instant Basket'),
    MapEntry(RegExp(r'\breliance\s+digital\b', caseSensitive: false), 'ElectroMart'),
    MapEntry(RegExp(r'\bdmart\s+ready\b', caseSensitive: false), 'DailyMart'),
    MapEntry(RegExp(r'\btata\s*1mg\b', caseSensitive: false), 'HealthMart'),
    MapEntry(RegExp(r'\bblinkit\b', caseSensitive: false), 'Quick Store A'),
    MapEntry(RegExp(r'\bzepto(?:now)?\b', caseSensitive: false), 'Express Mart'),
    MapEntry(RegExp(r'\bbig\s*basket\b', caseSensitive: false), 'SuperMart'),
    MapEntry(RegExp(r'\binstamart\b', caseSensitive: false), 'Instant Basket'),
    MapEntry(RegExp(r'\bamazon\b', caseSensitive: false), 'MegaStore'),
    MapEntry(RegExp(r'\bflipkart\b', caseSensitive: false), 'ValueKart'),
    MapEntry(RegExp(r'\bmyntra\b', caseSensitive: false), 'StyleHub'),
    MapEntry(RegExp(r'\bmeesho\b', caseSensitive: false), 'BudgetBazaar'),
    MapEntry(RegExp(r'\bjiomart\b', caseSensitive: false), 'FreshMart'),
    MapEntry(RegExp(r'\bajio\b', caseSensitive: false), 'TrendPoint'),
    MapEntry(RegExp(r'\bcroma\b', caseSensitive: false), 'TechPlaza'),
    MapEntry(RegExp(r'\bswiggy\b', caseSensitive: false), 'FoodExpress'),
    MapEntry(RegExp(r'\bzomato\b', caseSensitive: false), 'DineFast'),
    MapEntry(RegExp(r'\bnykaa\b', caseSensitive: false), 'GlowStore'),
  ];
  for (final r in replacements) {
    out = out.replaceAll(r.key, r.value);
  }
  return out;
}

/// Generic vector shopping icon badge with zero third-party logos or trademark lettermarks.
Widget buildGenericStoreBadge(
  String platform,
  Color fallbackColor, {
  double size = 24,
}) {
  final lower = platform.trim().toLowerCase();
  Color bg = fallbackColor;
  Color fg = Colors.white;
  IconData icon = Icons.storefront_rounded;

  if (lower.contains('blinkit') || lower.contains('quick store a')) {
    bg = const Color(0xFF0A1E3D);
    fg = const Color(0xFFF7C948);
    icon = Icons.bolt_rounded;
  } else if (lower.contains('zepto') || lower.contains('express mart')) {
    bg = const Color(0xFF0F766E);
    fg = Colors.white;
    icon = Icons.rocket_launch_rounded;
  } else if (lower.contains('flipkart minutes') || lower.contains('flash mart')) {
    bg = const Color(0xFF1E3A8A);
    fg = const Color(0xFFFDE047);
    icon = Icons.flash_on_rounded;
  } else if (lower.contains('bigbasket') || lower.contains('supermart')) {
    bg = const Color(0xFF15803D);
    fg = Colors.white;
    icon = Icons.shopping_basket_rounded;
  } else if (lower.contains('instamart') || lower.contains('instant basket')) {
    bg = const Color(0xFFB45309);
    fg = Colors.white;
    icon = Icons.local_grocery_store_rounded;
  } else if (lower.contains('amazon') || lower.contains('megastore')) {
    bg = const Color(0xFF1E293B);
    fg = const Color(0xFFF7C948);
    icon = Icons.shopping_cart_rounded;
  } else if (lower.contains('flipkart') || lower.contains('valuekart')) {
    bg = const Color(0xFF1D4ED8);
    fg = Colors.white;
    icon = Icons.shopping_bag_rounded;
  } else if (lower.contains('myntra') ||
      lower.contains('stylehub') ||
      lower.contains('meesho') ||
      lower.contains('budgetbazaar') ||
      lower.contains('ajio') ||
      lower.contains('trendpoint')) {
    bg = const Color(0xFF7E22CE);
    fg = Colors.white;
    icon = Icons.checkroom_rounded;
  } else if (lower.contains('swiggy') ||
      lower.contains('foodexpress') ||
      lower.contains('zomato') ||
      lower.contains('dinefast')) {
    bg = const Color(0xFFC2410C);
    fg = Colors.white;
    icon = Icons.fastfood_rounded;
  } else if (lower.contains('croma') ||
      lower.contains('techplaza') ||
      lower.contains('reliance') ||
      lower.contains('electromart')) {
    bg = const Color(0xFF0F766E);
    fg = Colors.white;
    icon = Icons.devices_rounded;
  } else if (lower.contains('1mg') || lower.contains('healthmart')) {
    bg = const Color(0xFFBE123C);
    fg = Colors.white;
    icon = Icons.local_pharmacy_rounded;
  } else if (lower.contains('jiomart') ||
      lower.contains('freshmart') ||
      lower.contains('dmart') ||
      lower.contains('dailymart')) {
    bg = const Color(0xFF0369A1);
    fg = Colors.white;
    icon = Icons.store_mall_directory_rounded;
  }

  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(max(7, size * 0.24)),
    ),
    child: Icon(
      icon,
      color: fg,
      size: max(13, size * 0.54),
    ),
  );
}

class JhatpatLegalDisclaimerBanner extends StatelessWidget {
  final VoidCallback onOpenPrivacyAndAbout;

  const JhatpatLegalDisclaimerBanner({
    super.key,
    required this.onOpenPrivacyAndAbout,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 16, bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.verified_user_outlined, size: 16, color: Color(0xFF0A1E3D)),
              SizedBox(width: 6),
              Text(
                'Independent Utility Disclaimer',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0A1E3D),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            kMandatoryLegalDisclaimer,
            style: TextStyle(
              fontSize: 11,
              color: Color(0xFF475569),
              height: 1.45,
            ),
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: onOpenPrivacyAndAbout,
            child: const Text(
              'View Privacy Policy, Terms & About →',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF059669),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class PrivacyAndAboutScreen extends StatelessWidget {
  final String baseUrl;
  final String appVersion;

  const PrivacyAndAboutScreen({
    super.key,
    required this.baseUrl,
    required this.appVersion,
  });

  Widget _sectionCard({
    required IconData icon,
    required String title,
    required List<String> paragraphs,
    Color borderColor = const Color(0xFFE2E8F0),
    Color bgColor = Colors.white,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 19, color: const Color(0xFF0A1E3D)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF0A1E3D),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...paragraphs.map(
            (p) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                p,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF334155),
                  height: 1.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FA),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A1E3D),
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'Privacy Policy, Terms & About',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _sectionCard(
            icon: Icons.gavel_rounded,
            title: 'Independent Utility Disclaimer',
            bgColor: const Color(0xFFFFFBEB),
            borderColor: const Color(0xFFFDE68A),
            paragraphs: const [
              kMandatoryLegalDisclaimer,
            ],
          ),
          _sectionCard(
            icon: Icons.lock_outline_rounded,
            title: 'Privacy Policy — Zero Passwords or Card Details Collected',
            paragraphs: const [
              '1. Zero Store Passwords & Zero Payment Collection: JhatpatCompare does NOT collect, request, or store any third-party store login passwords, bank credentials, debit/credit card numbers, CVVs, or UPI PINs. All shopping purchases happen directly on the user\'s chosen store.',
              '2. Offline-First & No Login Required: Core price comparison, Smart Basket optimization, Saved Watchlist, and Price Alert History work locally on your device without mandatory account sign-in.',
              '3. Optional Permissions & Purpose: Pincode or approximate location is used solely to show regional prices; Microphone (only on tap) converts spoken product queries; Camera (only on tap) scans retail barcodes; Notification tokens deliver requested price drop alerts.',
              '4. Data Deletion & Support: Local watchlist/history can be cleared anytime inside the app. Contact support anytime at akashtyagi534@gmail.com.',
            ],
          ),
          _sectionCard(
            icon: Icons.description_outlined,
            title: 'Terms of Service',
            paragraphs: const [
              '1. Informational Comparison: Displayed product rates and delivery estimates help compare options quickly. Final prices, taxes, and delivery charges are confirmed by the destination merchant during checkout.',
              '2. Merchant Fulfillment: JhatpatCompare is not a seller or delivery carrier. Orders, returns, and refunds are governed solely by the chosen merchant store.',
            ],
          ),
          _sectionCard(
            icon: Icons.info_outline_rounded,
            title: 'About JhatpatCompare',
            paragraphs: [
              'Version: v$appVersion',
              'Package: com.jhatpatcompare.jhatpat_compare',
              'Support Email: akashtyagi534@gmail.com',
            ],
          ),
          const SizedBox(height: 6),
          FilledButton.icon(
            onPressed: () {
              final uri = Uri.tryParse('$baseUrl/privacy.html');
              if (uri != null) {
                launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0A1E3D),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: const Text(
              'View Hosted Privacy Policy (privacy.html)',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}
