import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhatpat_compare/compliance/store_policy_compliance.dart';
import 'package:jhatpat_compare/l10n/language_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Store Policy & Trademark Sanitization', () {
    test('sanitizeStoreDisplayName converts all third-party brand names to generic labels', () {
      const restricted = [
        'Blinkit',
        'Zepto',
        'Flipkart Minutes',
        'BigBasket',
        'Instamart',
        'Swiggy Instamart',
        'Amazon',
        'Flipkart',
        'Myntra',
        'Meesho',
        'Swiggy',
        'Zomato',
        'JioMart',
        'Ajio',
      ];
      for (final brand in restricted) {
        final sanitized = sanitizeStoreDisplayName(brand);
        final lower = sanitized.toLowerCase();
        expect(lower.contains('blinkit'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('zepto'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('bigbasket'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('instamart'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('amazon'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('flipkart'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('myntra'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('meesho'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('swiggy'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('zomato'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('jiomart'), isFalse, reason: 'Failed for $brand');
        expect(lower.contains('ajio'), isFalse, reason: 'Failed for $brand');
      }
    });

    test('sanitizeStoreText strips third-party brand mentions from arbitrary titles/descriptions', () {
      const raw = 'Best price on Blinkit vs Zepto, Amazon and Flipkart with BigBasket delivery';
      final cleaned = sanitizeStoreText(raw);
      expect(cleaned.toLowerCase().contains('blinkit'), isFalse);
      expect(cleaned.toLowerCase().contains('zepto'), isFalse);
      expect(cleaned.toLowerCase().contains('amazon'), isFalse);
      expect(cleaned.toLowerCase().contains('flipkart'), isFalse);
      expect(cleaned.toLowerCase().contains('bigbasket'), isFalse);
      expect(cleaned.contains('Quick Store A'), isTrue);
      expect(cleaned.contains('Express Mart'), isTrue);
      expect(cleaned.contains('MegaStore'), isTrue);
      expect(cleaned.contains('ValueKart'), isTrue);
      expect(cleaned.contains('SuperMart'), isTrue);
    });

    test('kGenericPreferredStoreOptions contains no third-party trademarks', () {
      for (final opt in kGenericPreferredStoreOptions) {
        final low = opt.toLowerCase();
        for (final banned in ['blinkit', 'zepto', 'flipkart', 'bigbasket', 'instamart', 'swiggy', 'zomato', 'amazon', 'myntra']) {
          expect(low.contains(banned), isFalse);
        }
      }
      expect(toBackendPreferredStoreKey('Quick Store A'), equals('Blinkit'));
      expect(toBackendPreferredStoreKey('Auto'), equals('Auto'));
    });

    test('LanguageProvider searching_stores across all 8 languages has no restricted brand names', () async {
      SharedPreferences.setMockInitialValues({});
      final lp = LanguageProvider.instance;
      for (final lang in LanguageProvider.supportedLanguages) {
        await lp.setLanguage(lang.code);
        final s = lp.t('searching_stores');
        expect(s.isNotEmpty, isTrue);
        final low = s.toLowerCase();
        expect(low.contains('blinkit'), isFalse, reason: 'Language ${lang.code} leaked Blinkit');
        expect(low.contains('zepto'), isFalse, reason: 'Language ${lang.code} leaked Zepto');
        expect(low.contains('bigbasket'), isFalse, reason: 'Language ${lang.code} leaked BigBasket');
      }
    });
  });

  group('UI Compliance Widgets', () {
    testWidgets('buildGenericStoreBadge uses generic vector Icon with no brand text', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                buildGenericStoreBadge('Blinkit', Colors.amber, size: 32),
                buildGenericStoreBadge('Amazon', Colors.black, size: 32),
                buildGenericStoreBadge('Flipkart', Colors.blue, size: 32),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(Icon), findsNWidgets(3));
      expect(find.textContaining('blinkit'), findsNothing);
      expect(find.textContaining('zepto'), findsNothing);
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('JhatpatLegalDisclaimerBanner renders mandatory disclaimer text', (tester) async {
      bool tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JhatpatLegalDisclaimerBanner(
              onOpenPrivacyAndAbout: () => tapped = true,
            ),
          ),
        ),
      );
      expect(find.text(kMandatoryLegalDisclaimer), findsOneWidget);
      await tester.tap(find.textContaining('View Privacy Policy'));
      expect(tapped, isTrue);
    });

    testWidgets('PrivacyAndAboutScreen renders disclaimer and zero password/card disclosure', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: PrivacyAndAboutScreen(
            baseUrl: 'https://jhatpatcompare.onrender.com',
            appVersion: '3.1.167',
          ),
        ),
      );
      expect(find.text(kMandatoryLegalDisclaimer), findsOneWidget);
      expect(find.textContaining('does NOT collect, request, or store any third-party store login passwords'), findsOneWidget);
      await tester.scrollUntilVisible(find.textContaining('Version: v3.1.167'), 200);
      expect(find.textContaining('Version: v3.1.167'), findsOneWidget);
    });
  });
}
