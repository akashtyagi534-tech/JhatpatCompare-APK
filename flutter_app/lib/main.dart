import 'dart:convert';
import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:http/http.dart' as http;
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

// Dynamically injected by GitHub Actions:
// https://github.com/akashtyagi534-tech/JhatpatCompare-APK
const String kBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://jhatpatcompare-apk-production.up.railway.app',
);

const String kDefaultTestInterstitialAdUnitId =
    'ca-app-pub-3940256099942544/1033173712';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const JhatpatCompareApp());
  Future.microtask(() async {
    try {
      await MobileAds.instance.initialize();
    } catch (_) {}
  });
}

Color parseHexColor(String? hex, {Color fallback = const Color(0xFF059669)}) {
  if (hex == null || hex.isEmpty) return fallback;
  final clean = hex.replaceFirst('#', '');
  if (clean.length != 6) return fallback;
  final parsed = int.tryParse('FF$clean', radix: 16);
  return parsed != null ? Color(parsed) : fallback;
}

class JhatpatCompareApp extends StatelessWidget {
  const JhatpatCompareApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'JhatpatCompare',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF059669),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFFAFAFB),
        useMaterial3: true,
      ),
      home: const MainHomeScreen(),
    );
  }
}

class MainHomeScreen extends StatefulWidget {
  const MainHomeScreen({super.key});

  @override
  State<MainHomeScreen> createState() => _MainHomeScreenState();
}

class _MainHomeScreenState extends State<MainHomeScreen> {
  int _selectedIndex = 0;
  String _deviceId = '';
  Map<String, dynamic> _appConfig = {};
  Map<String, dynamic> _walletData = {};
  InterstitialAd? _interstitialAd;
  bool _isLoadingAd = false;

  @override
  void initState() {
    super.initState();
    _initZeroLoginSession();
  }

  @override
  void dispose() {
    _interstitialAd?.dispose();
    super.dispose();
  }

  Future<void> _initZeroLoginSession() async {
    final prefs = await SharedPreferences.getInstance();
    String? savedId = prefs.getString('jhatpat_device_id');
    if (savedId == null || savedId.isEmpty) {
      savedId = 'JHP${100000 + Random().nextInt(900000)}';
      await prefs.setString('jhatpat_device_id', savedId);
    }
    if (!mounted) return;
    setState(() => _deviceId = savedId!);

    try {
      final res = await http
          .get(Uri.parse('$kBaseUrl/api/config'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        _appConfig = jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (_) {}

    _loadInterstitialAd();
    await _refreshWallet();
  }

  Future<Map<String, dynamic>?> _refreshWallet([String? applyCode]) async {
    if (_deviceId.isEmpty) return null;
    try {
      final res = await http
          .post(
            Uri.parse('$kBaseUrl/api/wallet/register'),
            body: {
              'device_id': _deviceId,
              if (applyCode != null && applyCode.trim().isNotEmpty)
                'apply_ref_code': applyCode.trim(),
            },
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        if (mounted) setState(() => _walletData = decoded);
        return decoded;
      }
    } catch (_) {}
    return null;
  }

  void _loadInterstitialAd() {
    if (_isLoadingAd) return;
    _isLoadingAd = true;
    final configured = (_appConfig['admob_interstitial_id'] ?? '').toString().trim();
    final adUnitId = configured.isNotEmpty ? configured : kDefaultTestInterstitialAdUnitId;

    try {
      InterstitialAd.load(
        adUnitId: adUnitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (InterstitialAd ad) {
            _isLoadingAd = false;
            _interstitialAd?.dispose();
            _interstitialAd = ad;
          },
          onAdFailedToLoad: (_) {
            _isLoadingAd = false;
            _interstitialAd = null;
          },
        ),
      );
    } catch (_) {
      _isLoadingAd = false;
      _interstitialAd = null;
    }
  }

  Future<void> _creditAdShareAndOpenSheet() async {
    try {
      final res = await http.post(
        Uri.parse('$kBaseUrl/api/wallet/ad-share-reward'),
        body: {'device_id': _deviceId},
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        await _refreshWallet();
        if (mounted && data['message'] != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(data['message'].toString())),
          );
        }
      }
    } catch (_) {}

    final refCode = (_walletData['referral_code'] ?? 'JHPBONUS').toString();
    final reward = (_walletData['reward_per_ad_share'] ?? _appConfig['reward_per_ad_share'] ?? 2).toString();
    final shareText =
        'Blinkit, Zepto, BigBasket, Flipkart Minutes, Amazon, Flipkart, Myntra & Meesho prices ek jagah compare karo — JhatpatCompare par! '
        'Mera code $refCode use karo aur ₹$reward har share par kamao.\n$kBaseUrl';
    await Share.share(shareText, subject: 'JhatpatCompare — Cheapest Deals Across 8 Stores');
  }

  void _triggerShareWithInterstitialAd() {
    final showAd = (_appConfig['show_ad_before_share'] ?? true) == true;
    if (showAd && _interstitialAd != null) {
      final ad = _interstitialAd!;
      _interstitialAd = null;
      ad.fullScreenContentCallback = FullScreenContentCallback(
        onAdDismissedFullScreenContent: (InterstitialAd dismissed) {
          dismissed.dispose();
          _loadInterstitialAd();
          _creditAdShareAndOpenSheet();
        },
        onAdFailedToShowFullScreenContent: (InterstitialAd failed, AdError _) {
          failed.dispose();
          _loadInterstitialAd();
          _creditAdShareAndOpenSheet();
        },
      );
      ad.show();
    } else {
      if (showAd) _loadInterstitialAd();
      _creditAdShareAndOpenSheet();
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      const CompareHomeTab(),
      const VoucherStoreTab(),
      ReferralWalletTab(
        deviceId: _deviceId,
        appConfig: _appConfig,
        walletData: _walletData,
        onShareAndEarn: _triggerShareWithInterstitialAd,
        onRefreshWallet: _refreshWallet,
      ),
    ];

    return Scaffold(
      body: IndexedStack(index: _selectedIndex, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        backgroundColor: Colors.white,
        indicatorColor: const Color(0xFFD1FAE5),
        onDestinationSelected: (idx) => setState(() => _selectedIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.search_outlined),
            selectedIcon: Icon(Icons.search, color: Color(0xFF047857)),
            label: 'Compare',
          ),
          NavigationDestination(
            icon: Icon(Icons.card_giftcard_outlined),
            selectedIcon: Icon(Icons.card_giftcard, color: Color(0xFF047857)),
            label: 'Vouchers',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet, color: Color(0xFF047857)),
            label: 'Refer & Earn',
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// IN-APP CHECKOUT WEBVIEW (Persistent Cookies + DOM Storage for OTP Login)
// ---------------------------------------------------------------------------
class InAppCheckoutScreen extends StatefulWidget {
  final String title;
  final String url;

  const InAppCheckoutScreen({super.key, required this.title, required this.url});

  @override
  State<InAppCheckoutScreen> createState() => _InAppCheckoutScreenState();
}

class _InAppCheckoutScreenState extends State<InAppCheckoutScreen> {
  late final WebViewController _controller;
  int _progress = 0;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onNavigationRequest: (NavigationRequest req) {
            final uri = Uri.tryParse(req.url);
            if (uri != null && uri.scheme != 'http' && uri.scheme != 'https') {
              launchUrl(uri, mode: LaunchMode.externalApplication);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.url));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(widget.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            tooltip: 'Back',
            onPressed: () async {
              if (await _controller.canGoBack()) {
                await _controller.goBack();
              }
            },
            icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          ),
          IconButton(
            tooltip: 'Reload',
            onPressed: () => _controller.reload(),
            icon: const Icon(Icons.refresh, size: 20),
          ),
          IconButton(
            tooltip: 'Open External',
            onPressed: () {
              final uri = Uri.tryParse(widget.url);
              if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
            },
            icon: const Icon(Icons.open_in_new, size: 20),
          ),
        ],
        bottom: _progress < 100
            ? PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(
                  value: _progress / 100,
                  color: const Color(0xFF059669),
                  backgroundColor: const Color(0xFFE2E8F0),
                ),
              )
            : null,
      ),
      body: WebViewWidget(controller: _controller),
    );
  }
}

// ---------------------------------------------------------------------------
// TAB 1: ALL-IN-ONE ZERO-LOGIN COMPARE HOME
// ---------------------------------------------------------------------------
class CompareHomeTab extends StatefulWidget {
  const CompareHomeTab({super.key});

  @override
  State<CompareHomeTab> createState() => _CompareHomeTabState();
}

class _CompareHomeTabState extends State<CompareHomeTab> {
  final TextEditingController _searchCtrl = TextEditingController(text: 'Amul Milk 500ml');
  final TextEditingController _pinCtrl = TextEditingController(text: '482001');

  String _selectedCategory = 'all';
  bool _loading = true;
  bool _locating = false;
  String? _error;
  List<dynamic> _results = [];

  static const List<Map<String, String>> _categories = [
    {'id': 'all', 'label': 'All'},
    {'id': 'grocery', 'label': 'Grocery & Daily'},
    {'id': 'fashion', 'label': 'Fashion & Clothes'},
    {'id': 'electronics', 'label': 'Electronics & Home'},
  ];

  static const List<Map<String, String>> _quickChips = [
    {'label': 'Milk', 'query': 'Amul Milk 500ml', 'cat': 'grocery'},
    {'label': 'Atta', 'query': 'Aashirvaad Atta 5kg', 'cat': 'grocery'},
    {'label': 'Oil', 'query': 'Fortune Oil 1L', 'cat': 'grocery'},
    {'label': "Men's T-Shirt", 'query': "Men's T-Shirt", 'cat': 'fashion'},
    {'label': 'Kurta', 'query': 'Cotton Kurta', 'cat': 'fashion'},
    {'label': 'Sneakers', 'query': 'Running Sneakers', 'cat': 'fashion'},
    {'label': 'Earbuds', 'query': 'Wireless Earbuds', 'cat': 'electronics'},
  ];

  @override
  void initState() {
    super.initState();
    _loadSavedPincodeAndCompare();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSavedPincodeAndCompare() async {
    final prefs = await SharedPreferences.getInstance();
    final savedPin = prefs.getString('jhatpat_pincode');
    if (savedPin != null && RegExp(r'^\d{6}$').hasMatch(savedPin)) {
      _pinCtrl.text = savedPin;
    }
    await _runCompare();
  }

  Future<void> _detectGpsPincode() async {
    setState(() => _locating = true);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Please enable GPS location services.')),
          );
        }
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Location permission denied. Enter pincode manually.')),
          );
        }
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.low),
      );
      final placemarks = await placemarkFromCoordinates(pos.latitude, pos.longitude);
      final pin = placemarks.isNotEmpty ? (placemarks.first.postalCode ?? '').trim() : '';
      if (RegExp(r'^\d{6}$').hasMatch(pin)) {
        _pinCtrl.text = pin;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('jhatpat_pincode', pin);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Auto-detected pincode: $pin')),
          );
        }
        await _runCompare();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not detect GPS pincode. Enter manually.')),
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _runCompare() async {
    final pin = _pinCtrl.text.trim();
    if (RegExp(r'^\d{6}$').hasMatch(pin)) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jhatpat_pincode', pin);
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final uri = Uri.parse('$kBaseUrl/api/compare').replace(
        queryParameters: {
          'q': _searchCtrl.text.trim().isEmpty ? 'Amul Milk 500ml' : _searchCtrl.text.trim(),
          'pincode': RegExp(r'^\d{6}$').hasMatch(pin) ? pin : '482001',
          'category': _selectedCategory,
        },
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() => _results = (decoded['results'] as List<dynamic>? ?? []));
      } else {
        setState(() => _error = 'Server returned ${res.statusCode}. Check Railway URL.');
      }
    } catch (_) {
      setState(() => _error = 'Unable to connect to JhatpatCompare backend.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openInAppCheckout(Map<String, dynamic> item) {
    final url = (item['affiliate_url'] ?? '').toString();
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => InAppCheckoutScreen(
          title: '${item['platform']} · Secure Checkout',
          url: url,
        ),
      ),
    );
  }

  Widget _buildProductThumb(String imageUrl, Color brandColor, double size) {
    if (imageUrl.isEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: brandColor.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(Icons.shopping_bag_outlined, color: brandColor, size: size * 0.45),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: CachedNetworkImage(
        imageUrl: imageUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        placeholder: (_, __) => Container(
          width: size,
          height: size,
          color: const Color(0xFFF1F5F9),
          child: const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
        ),
        errorWidget: (_, __, ___) => Container(
          width: size,
          height: size,
          color: brandColor.withValues(alpha: 0.14),
          child: Icon(Icons.storefront_outlined, color: brandColor, size: size * 0.45),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic>? cheapest =
        _results.isNotEmpty ? (_results.first as Map<String, dynamic>) : null;
    final List<dynamic> otherDeals = _results.length > 1 ? _results.sublist(1) : [];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset('assets/logo.png', width: 32, height: 32, fit: BoxFit.cover),
            ),
            const SizedBox(width: 10),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'JhatpatCompare',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                ),
                Text(
                  'Grocery · Fashion · Electronics',
                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: _locating ? null : _detectGpsPincode,
            icon: _locating
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.my_location, size: 16, color: Color(0xFF059669)),
            label: Text(
              _pinCtrl.text.isEmpty ? 'Locate' : _pinCtrl.text,
              style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _runCompare,
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            // Search + Pincode Row
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _searchCtrl,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _runCompare(),
                    decoration: InputDecoration(
                      hintText: 'Search milk, kurta, shoes, earbuds...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 90,
                  child: TextField(
                    controller: _pinCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    onSubmitted: (_) => _runCompare(),
                    decoration: InputDecoration(
                      hintText: 'Pin',
                      counterText: '',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: _runCompare,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Icon(Icons.search),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Category Filter Pills
            SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _categories.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (ctx, i) {
                  final cat = _categories[i];
                  final selected = _selectedCategory == cat['id'];
                  return ChoiceChip(
                    label: Text(cat['label']!),
                    selected: selected,
                    selectedColor: const Color(0xFF059669),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: selected ? Colors.white : const Color(0xFF334155),
                    ),
                    onSelected: (_) {
                      setState(() => _selectedCategory = cat['id']!);
                      _runCompare();
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 10),

            // Quick Search Chips
            SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _quickChips.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (ctx, i) {
                  final chip = _quickChips[i];
                  return ActionChip(
                    label: Text(chip['label']!, style: const TextStyle(fontSize: 12)),
                    backgroundColor: Colors.white,
                    onPressed: () {
                      _searchCtrl.text = chip['query']!;
                      setState(() => _selectedCategory = chip['cat']!);
                      _runCompare();
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 14),

            if (_loading) const LinearProgressIndicator(color: Color(0xFF059669)),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!, style: const TextStyle(color: Color(0xFFDC2626))),
              ),

            // Big Green "Cheapest Deal — Save ₹X" Hero Card
            if (!_loading && cheapest != null) ...[
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF065F46),
                  borderRadius: BorderRadius.circular(18),
                ),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Cheapest Deal — Save ₹${cheapest['cheapest_save_amount'] ?? cheapest['savings']}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        Text(
                          '${cheapest['platform']} · ${cheapest['delivery_time']}',
                          style: const TextStyle(color: Color(0xFFD1FAE5), fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        _buildProductThumb(
                          (cheapest['image_url'] ?? '').toString(),
                          parseHexColor(cheapest['brand_color']?.toString()),
                          78,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                (cheapest['product_name'] ?? '').toString(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Text(
                                    '₹${cheapest['mrp']}',
                                    style: const TextStyle(
                                      color: Color(0xFFA7F3D0),
                                      decoration: TextDecoration.lineThrough,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '₹${cheapest['selling_price']}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 24,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: FilledButton(
                        onPressed: () => _openInAppCheckout(cheapest),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF065F46),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: Text(
                          'Buy Now on ${cheapest['platform']}',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Remaining Store Comparisons
            if (!_loading && otherDeals.isNotEmpty) ...[
              const Text(
                'More Store Offers',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
              ),
              const SizedBox(height: 10),
              ...otherDeals.map((raw) {
                final item = raw as Map<String, dynamic>;
                final color = parseHexColor(item['brand_color']?.toString());
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      _buildProductThumb((item['image_url'] ?? '').toString(), color, 62),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${item['platform']} · ${item['delivery_time']}',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              (item['product_name'] ?? '').toString(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Text(
                                  '₹${item['mrp']}',
                                  style: const TextStyle(
                                    decoration: TextDecoration.lineThrough,
                                    fontSize: 12,
                                    color: Color(0xFF94A3B8),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '₹${item['selling_price']}',
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () => _openInAppCheckout(item),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF0F172A),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        child: const Text('Buy Now', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// TAB 2: CHEAPEST-FIRST RAZORPAY VOUCHER STORE
// ---------------------------------------------------------------------------
class VoucherStoreTab extends StatefulWidget {
  const VoucherStoreTab({super.key});

  @override
  State<VoucherStoreTab> createState() => _VoucherStoreTabState();
}

class _VoucherStoreTabState extends State<VoucherStoreTab> {
  late final Razorpay _razorpay;
  List<dynamic> _vouchers = [];
  bool _loading = true;
  int? _activeVoucherId;

  @override
  void initState() {
    super.initState();
    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _handlePaymentSuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _handlePaymentError);
    _loadVouchers();
  }

  @override
  void dispose() {
    _razorpay.clear();
    super.dispose();
  }

  Future<void> _loadVouchers() async {
    setState(() => _loading = true);
    try {
      final res = await http.get(Uri.parse('$kBaseUrl/api/vouchers')).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          setState(() => _vouchers = (decoded['vouchers'] as List<dynamic>? ?? []));
        } else if (decoded is List) {
          setState(() => _vouchers = decoded);
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _startVoucherPurchase(int voucherId) async {
    setState(() => _activeVoucherId = voucherId);
    try {
      final orderRes = await http.post(Uri.parse('$kBaseUrl/api/vouchers/create-order/$voucherId'));
      if (orderRes.statusCode != 200) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not initiate voucher checkout.')),
          );
        }
        setState(() => _activeVoucherId = null);
        return;
      }

      final orderData = jsonDecode(orderRes.body) as Map<String, dynamic>;
      if (orderData['mode'] == 'razorpay') {
        final options = {
          'key': orderData['key_id'],
          'amount': orderData['amount_paise'],
          'currency': 'INR',
          'name': 'JhatpatCompare',
          'description': '${orderData['brand']} — ${orderData['title']}',
          'order_id': orderData['order_id'],
          'theme': {'color': '#059669'},
        };
        _razorpay.open(options);
      } else {
        await _verifyAndUnlock(voucherId);
      }
    } catch (_) {
      setState(() => _activeVoucherId = null);
    }
  }

  Future<void> _handlePaymentSuccess(PaymentSuccessResponse response) async {
    final id = _activeVoucherId;
    if (id == null) return;
    await _verifyAndUnlock(
      id,
      orderId: response.orderId,
      paymentId: response.paymentId,
      signature: response.signature,
    );
  }

  void _handlePaymentError(PaymentFailureResponse response) {
    setState(() => _activeVoucherId = null);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Payment cancelled or failed: ${response.message ?? 'Try again'}')),
    );
  }

  Future<void> _verifyAndUnlock(
    int voucherId, {
    String? orderId,
    String? paymentId,
    String? signature,
  }) async {
    try {
      final res = await http.post(
        Uri.parse('$kBaseUrl/api/vouchers/verify-and-unlock/$voucherId'),
        body: {
          if (orderId != null) 'razorpay_order_id': orderId,
          if (paymentId != null) 'razorpay_payment_id': paymentId,
          if (signature != null) 'razorpay_signature': signature,
        },
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final code = (data['coupon_code'] ?? '').toString();
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Voucher Unlocked!'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${data['brand']} — ${data['title']}'),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    code,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 1.4),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: code));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Voucher code copied!')),
                  );
                },
                child: const Text('Copy Code'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Done'),
              ),
            ],
          ),
        );
        await _loadVouchers();
      }
    } finally {
      if (mounted) setState(() => _activeVoucherId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Cheapest Brand Vouchers', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          IconButton(onPressed: _loadVouchers, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF059669)))
          : RefreshIndicator(
              onRefresh: _loadVouchers,
              child: ListView.separated(
                padding: const EdgeInsets.all(14),
                itemCount: _vouchers.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (ctx, i) {
                  final v = _vouchers[i] as Map<String, dynamic>;
                  final id = v['id'] as int;
                  final mrp = (v['actual_value'] as num).toDouble();
                  final sell = (v['selling_price'] as num).toDouble();
                  final save = (mrp - sell).clamp(0, mrp);

                  return Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.card_giftcard, color: Color(0xFF059669)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${v['brand']} · Face Value ₹${mrp.toStringAsFixed(0)}',
                                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                (v['title'] ?? '').toString(),
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Save ₹${save.toStringAsFixed(0)} · Instant code delivery',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF047857),
                                ),
                              ),
                            ],
                          ),
                        ),
                        FilledButton(
                          onPressed: _activeVoucherId == id ? null : () => _startVoucherPurchase(id),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF059669),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          child: Text(_activeVoucherId == id ? '...' : 'Buy ₹${sell.toStringAsFixed(0)}'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// TAB 3: ZERO-LOGIN AUTO-WALLET, ADMOB SHARE & EARN ₹2 + TERMS
// ---------------------------------------------------------------------------
class ReferralWalletTab extends StatefulWidget {
  final String deviceId;
  final Map<String, dynamic> appConfig;
  final Map<String, dynamic> walletData;
  final VoidCallback onShareAndEarn;
  final Future<Map<String, dynamic>?> Function([String?]) onRefreshWallet;

  const ReferralWalletTab({
    super.key,
    required this.deviceId,
    required this.appConfig,
    required this.walletData,
    required this.onShareAndEarn,
    required this.onRefreshWallet,
  });

  @override
  State<ReferralWalletTab> createState() => _ReferralWalletTabState();
}

class _ReferralWalletTabState extends State<ReferralWalletTab> {
  final TextEditingController _upiCtrl = TextEditingController();
  final TextEditingController _friendCodeCtrl = TextEditingController();
  bool _withdrawing = false;
  bool _applying = false;

  @override
  void dispose() {
    _upiCtrl.dispose();
    _friendCodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitWithdraw() async {
    final upi = _upiCtrl.text.trim();
    if (!RegExp(r'^[a-zA-Z0-9._-]{2,64}@[a-zA-Z0-9.-]{2,32}$').hasMatch(upi)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid UPI ID (e.g. name@okaxis)')),
      );
      return;
    }

    setState(() => _withdrawing = true);
    try {
      final res = await http.post(
        Uri.parse('$kBaseUrl/api/wallet/withdraw'),
        body: {'device_id': widget.deviceId, 'upi_id': upi},
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (!mounted) return;
      if (res.statusCode == 200) {
        _upiCtrl.clear();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text((body['message'] ?? 'Withdrawal requested!').toString())),
        );
        await widget.onRefreshWallet();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text((body['detail'] ?? 'Unable to withdraw').toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _withdrawing = false);
    }
  }

  Future<void> _applyCode() async {
    final code = _friendCodeCtrl.text.trim();
    if (code.isEmpty) return;
    setState(() => _applying = true);
    try {
      final updated = await widget.onRefreshWallet(code);
      if (!mounted || updated == null) return;
      final msg = updated['referral_error'] ?? updated['referral_message'];
      if (msg != null) {
        if (updated['referral_error'] == null) _friendCodeCtrl.clear();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg.toString())));
      }
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final balance = ((widget.walletData['balance'] ?? 0) as num).toDouble();
    final minLimit = ((widget.walletData['min_withdrawal_amount'] ??
            widget.appConfig['min_withdrawal_amount'] ??
            500) as num)
        .toDouble();
    final adReward = ((widget.walletData['reward_per_ad_share'] ??
            widget.appConfig['reward_per_ad_share'] ??
            2) as num)
        .toDouble();
    final requireOrder = (widget.walletData['require_referred_friend_order'] ??
            widget.appConfig['require_referred_friend_order'] ??
            true) ==
        true;
    final minOrders = ((widget.walletData['min_referred_orders'] ??
            widget.appConfig['min_referred_orders'] ??
            1) as num)
        .toInt();
    final verifiedOrders = ((widget.walletData['referred_orders_count'] ?? 0) as num).toInt();
    final refCode = (widget.walletData['referral_code'] ?? '...').toString();
    final canWithdraw = balance >= minLimit && (!requireOrder || verifiedOrders >= minOrders);
    final withdrawals = (widget.walletData['withdrawals'] as List<dynamic>? ?? []);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Refer & Earn Wallet', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: RefreshIndicator(
        onRefresh: () => widget.onRefreshWallet(),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Balance Card
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Auto-Wallet Balance (No Login Needed)',
                      style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text('₹${balance.toStringAsFixed(2)}',
                          style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900)),
                      const SizedBox(width: 8),
                      Text('/ ₹${minLimit.toStringAsFixed(0)}',
                          style: const TextStyle(fontSize: 14, color: Color(0xFF64748B))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      minHeight: 8,
                      value: (balance / (minLimit > 0 ? minLimit : 500)).clamp(0.0, 1.0),
                      color: const Color(0xFF059669),
                      backgroundColor: const Color(0xFFE2E8F0),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Verified Friend Orders: $verifiedOrders / $minOrders',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                      ),
                      InkWell(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: refCode));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Copied referral code: $refCode')),
                          );
                        },
                        child: Text(
                          'Code: $refCode',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF047857),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Big Share & Earn ₹2 AdMob Interstitial CTA
            FilledButton.icon(
              onPressed: widget.onShareAndEarn,
              icon: const Icon(Icons.share),
              label: Text(
                'Share & Earn ₹${adReward.toStringAsFixed(0)}',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF059669),
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 18),

            // How It Works & Terms Card (Synced with Admin Panel)
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('How It Works & Terms',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                  const SizedBox(height: 8),
                  Text('1. Tap "Share & Earn ₹${adReward.toStringAsFixed(0)}" to watch a quick ad & share JhatpatCompare — ₹${adReward.toStringAsFixed(0)} credits instantly.',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF475569), height: 1.5)),
                  const SizedBox(height: 4),
                  Text('2. Minimum UPI withdrawal threshold is ₹${minLimit.toStringAsFixed(0)}.',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF475569), height: 1.5)),
                  if (requireOrder) ...[
                    const SizedBox(height: 4),
                    Text('3. Complete at least $minOrders referred friend order to unlock UPI payouts.',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF475569), height: 1.5)),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),

            // UPI Withdrawal Form
            const Text('Withdraw to UPI', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            TextField(
              controller: _upiCtrl,
              enabled: canWithdraw,
              decoration: InputDecoration(
                labelText: 'Enter UPI ID (e.g. yourname@okaxis)',
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: canWithdraw && !_withdrawing ? _submitWithdraw : null,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(
                _withdrawing
                    ? 'Submitting...'
                    : canWithdraw
                        ? 'Withdraw ₹${balance.toStringAsFixed(2)} via UPI'
                        : balance < minLimit
                            ? 'Reach ₹${minLimit.toStringAsFixed(0)} to Unlock UPI'
                            : 'Need $minOrders Referred Friend Order to Unlock',
              ),
            ),
            const Divider(height: 32),

            // Apply Friend's Code
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _friendCodeCtrl,
                    enabled: widget.walletData['referred_by'] == null,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: widget.walletData['referred_by'] != null
                          ? 'Applied: ${widget.walletData['referred_by']}'
                          : "Friend's Referral Code",
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: widget.walletData['referred_by'] == null && !_applying ? _applyCode : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(_applying ? '...' : 'Apply'),
                ),
              ],
            ),

            if (withdrawals.isNotEmpty) ...[
              const SizedBox(height: 22),
              const Text('Withdrawal History', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              ...withdrawals.map((raw) {
                final w = raw as Map<String, dynamic>;
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: ListTile(
                    title: Text('${w['upi_id']} · ₹${w['amount']}'),
                    trailing: Text(
                      (w['status'] ?? 'Pending').toString(),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }
}
