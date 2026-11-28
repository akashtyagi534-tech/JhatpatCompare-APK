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

const String kDefaultTestBannerAdUnitId =
    'ca-app-pub-3940256099942544/6300978111';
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
  Map<String, dynamic> _adsConfig = {
    'ads_enabled': true,
    'admob_banner_id': kDefaultTestBannerAdUnitId,
    'admob_interstitial_id': kDefaultTestInterstitialAdUnitId,
    'interstitial_search_interval': 3,
    'show_ad_before_voucher': true,
    'show_ad_before_share': true,
  };
  Map<String, dynamic> _walletData = {};
  InterstitialAd? _interstitialAd;
  bool _isLoadingAd = false;
  int _searchCount = 0;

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

    await Future.wait([
      _refreshAppConfig(),
      _refreshAdsConfig(),
    ]);
    _loadInterstitialAd();
    await _refreshWallet();
  }

  Future<void> _refreshAppConfig() async {
    try {
      final res = await http
          .get(Uri.parse('$kBaseUrl/api/config'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        setState(() {
          _appConfig = jsonDecode(res.body) as Map<String, dynamic>;
        });
      }
    } catch (_) {}
  }

  Future<void> _refreshAdsConfig() async {
    try {
      final res = await http
          .get(Uri.parse('$kBaseUrl/api/ads/config'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _adsConfig = decoded;
        });
        if (decoded['ads_enabled'] != true) {
          _interstitialAd?.dispose();
          _interstitialAd = null;
        } else {
          _loadInterstitialAd();
        }
      }
    } catch (_) {}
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

  bool get _adsEnabled => (_adsConfig['ads_enabled'] ?? true) == true;

  void _loadInterstitialAd() {
    if (!_adsEnabled || _isLoadingAd) return;
    _isLoadingAd = true;
    final configured = (_adsConfig['admob_interstitial_id'] ?? _appConfig['admob_interstitial_id'] ?? '')
        .toString()
        .trim();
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

  void _maybeShowInterstitial({VoidCallback? onComplete}) {
    if (!_adsEnabled) {
      onComplete?.call();
      return;
    }
    if (_interstitialAd != null) {
      final ad = _interstitialAd!;
      _interstitialAd = null;
      ad.fullScreenContentCallback = FullScreenContentCallback(
        onAdDismissedFullScreenContent: (InterstitialAd dismissed) {
          dismissed.dispose();
          _loadInterstitialAd();
          onComplete?.call();
        },
        onAdFailedToShowFullScreenContent: (InterstitialAd failed, AdError _) {
          failed.dispose();
          _loadInterstitialAd();
          onComplete?.call();
        },
      );
      ad.show();
    } else {
      _loadInterstitialAd();
      onComplete?.call();
    }
  }

  void _handleProductSearchCompleted() {
    if (!_adsEnabled) return;
    _searchCount += 1;
    final interval = ((_adsConfig['interstitial_search_interval'] ?? 3) as num).toInt();
    final safeInterval = interval > 0 ? interval : 3;
    if (_searchCount % safeInterval == 0) {
      _maybeShowInterstitial();
    } else if (_interstitialAd == null) {
      _loadInterstitialAd();
    }
  }

  void _handleBeforeVoucherOpen(VoidCallback proceed) {
    final showBeforeVoucher = (_adsConfig['show_ad_before_voucher'] ?? true) == true;
    if (_adsEnabled && showBeforeVoucher) {
      _maybeShowInterstitial(onComplete: proceed);
    } else {
      proceed();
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
    final showAd = _adsEnabled &&
        ((_adsConfig['show_ad_before_share'] ?? _appConfig['show_ad_before_share'] ?? true) == true);
    if (showAd) {
      _maybeShowInterstitial(onComplete: () => _creditAdShareAndOpenSheet());
    } else {
      _creditAdShareAndOpenSheet();
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      CompareHomeTab(
        adsConfig: _adsConfig,
        onSearchCompleted: _handleProductSearchCompleted,
        onOpenAdmin: () => setState(() => _selectedIndex = 3),
      ),
      VoucherStoreTab(
        onBeforeVoucherOpen: _handleBeforeVoucherOpen,
      ),
      ReferralWalletTab(
        deviceId: _deviceId,
        appConfig: _appConfig,
        walletData: _walletData,
        onShareAndEarn: _triggerShareWithInterstitialAd,
        onRefreshWallet: _refreshWallet,
      ),
      AdminPanelTab(
        onConfigUpdated: () async {
          await Future.wait([
            _refreshAppConfig(),
            _refreshAdsConfig(),
            _refreshWallet(),
          ]);
        },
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
          NavigationDestination(
            icon: Icon(Icons.admin_panel_settings_outlined),
            selectedIcon: Icon(Icons.admin_panel_settings, color: Color(0xFF047857)),
            label: 'Admin',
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
  final Map<String, dynamic> adsConfig;
  final VoidCallback onSearchCompleted;
  final VoidCallback onOpenAdmin;

  const CompareHomeTab({
    super.key,
    required this.adsConfig,
    required this.onSearchCompleted,
    required this.onOpenAdmin,
  });

  @override
  State<CompareHomeTab> createState() => _CompareHomeTabState();
}

class _CompareHomeTabState extends State<CompareHomeTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _pinCtrl = TextEditingController(text: '482001');

  String _activeSlot = 'morning';
  String _istTimeLabel = '';
  String _feedHeadline = '';
  String _feedSlotLabel = '';
  List<dynamic> _trendingItems = [];
  bool _trendingLoading = true;

  String _selectedCategory = 'all';
  bool _loading = true;
  bool _locating = false;
  String? _error;
  List<dynamic> _results = [];
  BannerAd? _bannerAd;
  bool _bannerLoaded = false;
  String _loadedBannerUnitId = '';

  static const List<Map<String, String>> _categories = [
    {'id': 'all', 'label': 'All'},
    {'id': 'grocery', 'label': 'Grocery & Daily'},
    {'id': 'fashion', 'label': 'Fashion & Clothes'},
    {'id': 'electronics', 'label': 'Electronics & Home'},
  ];

  static const Map<String, Map<String, dynamic>> _timeSlots = {
    'morning': {
      'short': 'Morning ☀️',
      'label': 'Morning Essentials ☀️',
      'headline': '🔥 Trending Now for Morning · Deals Near You',
      'defaultQuery': 'Amul Milk 500ml',
      'chips': [
        {'label': 'Milk', 'query': 'Amul Milk 500ml', 'cat': 'grocery'},
        {'label': 'Bread', 'query': 'White Bread 400g', 'cat': 'grocery'},
        {'label': 'Eggs', 'query': 'Farm Fresh Eggs 12 pcs', 'cat': 'grocery'},
        {'label': 'Butter', 'query': 'Amul Butter 100g', 'cat': 'grocery'},
        {'label': 'Tea/Coffee', 'query': 'Tata Tea Gold 250g', 'cat': 'grocery'},
        {'label': 'Poha', 'query': 'Thick Poha 500g', 'cat': 'grocery'},
        {'label': 'Fruits', 'query': 'Fresh Fruits Shimla Apples', 'cat': 'grocery'},
      ],
    },
    'afternoon': {
      'short': 'Lunch 🍛',
      'label': 'Lunch & Kitchen Staples 🍛',
      'headline': '🍛 Best Lunch Deals Near You',
      'defaultQuery': 'Toor Dal 1kg',
      'chips': [
        {'label': 'Dal', 'query': 'Toor Dal 1kg', 'cat': 'grocery'},
        {'label': 'Basmati Rice', 'query': 'Basmati Rice 1kg', 'cat': 'grocery'},
        {'label': 'Atta', 'query': 'Aashirvaad Atta 5kg', 'cat': 'grocery'},
        {'label': 'Cooking Oil', 'query': 'Fortune Cooking Oil 1L', 'cat': 'grocery'},
        {'label': 'Paneer', 'query': 'Fresh Paneer 200g', 'cat': 'grocery'},
        {'label': 'Curd', 'query': 'Amul Dahi Curd 400g', 'cat': 'grocery'},
        {'label': 'Cold Drinks', 'query': 'Cold Drinks Coca Cola', 'cat': 'grocery'},
      ],
    },
    'evening': {
      'short': 'Evening ☕',
      'label': 'Evening Cravings ☕',
      'headline': '🔥 Trending Now for Evening Snacks',
      'defaultQuery': 'Maggi Noodles',
      'chips': [
        {'label': 'Snacks', 'query': 'Potato Chips Snacks', 'cat': 'grocery'},
        {'label': 'Biscuits', 'query': 'Butter Biscuits', 'cat': 'grocery'},
        {'label': 'Maggi', 'query': 'Maggi Noodles', 'cat': 'grocery'},
        {'label': 'Namkeen', 'query': 'Haldiram Namkeen Bhujia', 'cat': 'grocery'},
        {'label': 'Tea', 'query': 'Tata Tea Gold 250g', 'cat': 'grocery'},
        {'label': 'Samosa/Frozen', 'query': 'Frozen Samosa Snacks', 'cat': 'grocery'},
      ],
    },
    'night': {
      'short': 'Dinner 🌙',
      'label': 'Dinner & Late Night Essentials 🌙',
      'headline': '🌙 Dinner & Late Night Deals Near You',
      'defaultQuery': 'Fresh Paneer 200g',
      'chips': [
        {'label': 'Atta', 'query': 'Aashirvaad Atta 5kg', 'cat': 'grocery'},
        {'label': 'Rice', 'query': 'Basmati Rice 1kg', 'cat': 'grocery'},
        {'label': 'Dal', 'query': 'Toor Dal 1kg', 'cat': 'grocery'},
        {'label': 'Paneer', 'query': 'Fresh Paneer 200g', 'cat': 'grocery'},
        {'label': 'Ice Cream', 'query': 'Vanilla Ice Cream', 'cat': 'grocery'},
        {'label': 'Chocolates', 'query': 'Dairy Milk Chocolates', 'cat': 'grocery'},
        {'label': 'Ready-to-Eat', 'query': 'Ready to Eat Dal Makhani', 'cat': 'grocery'},
      ],
    },
  };

  static const List<String> _slotOrder = ['morning', 'afternoon', 'evening', 'night'];

  String _detectIstSlot() {
    final ist = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final mins = ist.hour * 60 + ist.minute;
    if (mins >= 300 && mins < 690) return 'morning';
    if (mins >= 690 && mins < 990) return 'afternoon';
    if (mins >= 990 && mins < 1170) return 'evening';
    return 'night';
  }

  String _formatCurrentIst() {
    final ist = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final h12 = ist.hour % 12 == 0 ? 12 : ist.hour % 12;
    final ampm = ist.hour >= 12 ? 'PM' : 'AM';
    final mm = ist.minute.toString().padLeft(2, '0');
    return '$h12:$mm $ampm IST';
  }

  List<Map<String, String>> get _activeQuickChips {
    final slotCfg = _timeSlots[_activeSlot] ?? _timeSlots['morning']!;
    final raw = slotCfg['chips'] as List<dynamic>;
    return raw.map((e) => Map<String, String>.from(e as Map)).toList();
  }

  @override
  void initState() {
    super.initState();
    _activeSlot = _detectIstSlot();
    _istTimeLabel = _formatCurrentIst();
    final slotCfg = _timeSlots[_activeSlot]!;
    _feedSlotLabel = slotCfg['label'].toString();
    _feedHeadline = '${slotCfg['headline']} (Pincode 482001)';
    _searchCtrl.text = slotCfg['defaultQuery'].toString();
    _syncBannerAd();
    _loadSavedPincodeAndCompare();
  }

  @override
  void didUpdateWidget(covariant CompareHomeTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldEnabled = (oldWidget.adsConfig['ads_enabled'] ?? true) == true;
    final newEnabled = (widget.adsConfig['ads_enabled'] ?? true) == true;
    final oldBanner = (oldWidget.adsConfig['admob_banner_id'] ?? '').toString().trim();
    final newBanner = (widget.adsConfig['admob_banner_id'] ?? '').toString().trim();
    if (oldEnabled != newEnabled || oldBanner != newBanner) {
      _syncBannerAd();
    }
  }

  void _syncBannerAd() {
    final enabled = (widget.adsConfig['ads_enabled'] ?? true) == true;
    if (!enabled) {
      _bannerAd?.dispose();
      _bannerAd = null;
      _loadedBannerUnitId = '';
      if (mounted && _bannerLoaded) {
        setState(() => _bannerLoaded = false);
      }
      return;
    }

    final configured = (widget.adsConfig['admob_banner_id'] ?? '').toString().trim();
    final unitId = configured.isNotEmpty ? configured : kDefaultTestBannerAdUnitId;
    if (_bannerAd != null && _loadedBannerUnitId == unitId) {
      return;
    }

    _bannerAd?.dispose();
    _bannerAd = null;
    _loadedBannerUnitId = unitId;
    if (mounted && _bannerLoaded) {
      setState(() => _bannerLoaded = false);
    }

    try {
      final ad = BannerAd(
        adUnitId: unitId,
        size: AdSize.banner,
        request: const AdRequest(),
        listener: BannerAdListener(
          onAdLoaded: (Ad loadedAd) {
            if (!mounted) {
              loadedAd.dispose();
              return;
            }
            setState(() {
              _bannerAd = loadedAd as BannerAd;
              _bannerLoaded = true;
            });
          },
          onAdFailedToLoad: (Ad failedAd, LoadAdError _) {
            failedAd.dispose();
            if (mounted) {
              setState(() {
                _bannerAd = null;
                _bannerLoaded = false;
              });
            }
          },
        ),
      );
      ad.load();
    } catch (_) {
      _bannerAd = null;
      _bannerLoaded = false;
    }
  }

  @override
  void dispose() {
    _bannerAd?.dispose();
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
    await Future.wait([
      _fetchTrendingFeed(slot: 'auto'),
      _runCompare(countForAd: false),
    ]);
  }

  Future<void> _fetchTrendingFeed({String slot = 'auto'}) async {
    final pin = RegExp(r'^\d{6}$').hasMatch(_pinCtrl.text.trim()) ? _pinCtrl.text.trim() : '482001';
    if (mounted) setState(() => _trendingLoading = true);
    try {
      final uri = Uri.parse('$kBaseUrl/api/trending-feed').replace(
        queryParameters: {'pincode': pin, 'slot': slot},
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200 && mounted) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _activeSlot = (decoded['slot'] ?? _activeSlot).toString();
          _feedSlotLabel = (decoded['label'] ?? _feedSlotLabel).toString();
          _feedHeadline = (decoded['headline'] ?? _feedHeadline).toString();
          _istTimeLabel = (decoded['ist_time'] ?? _formatCurrentIst()).toString();
          _trendingItems = (decoded['items'] as List<dynamic>? ?? []);
        });
      }
    } catch (_) {
      // Retain local IST slot fallback seamlessly
      if (mounted) {
        final slotCfg = _timeSlots[_activeSlot] ?? _timeSlots['morning']!;
        setState(() {
          _feedSlotLabel = slotCfg['label'].toString();
          _feedHeadline = '${slotCfg['headline']} (Pincode $pin)';
        });
      }
    } finally {
      if (mounted) setState(() => _trendingLoading = false);
    }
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
        await Future.wait([
          _fetchTrendingFeed(slot: _activeSlot),
          _runCompare(),
        ]);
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

  Future<void> _runCompare({bool countForAd = true}) async {
    final pin = _pinCtrl.text.trim();
    if (RegExp(r'^\d{6}$').hasMatch(pin)) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jhatpat_pincode', pin);
    }

    final slotCfg = _timeSlots[_activeSlot] ?? _timeSlots['morning']!;
    final fallbackQuery = slotCfg['defaultQuery'].toString();

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final uri = Uri.parse('$kBaseUrl/api/compare').replace(
        queryParameters: {
          'q': _searchCtrl.text.trim().isEmpty ? fallbackQuery : _searchCtrl.text.trim(),
          'pincode': RegExp(r'^\d{6}$').hasMatch(pin) ? pin : '482001',
          'category': _selectedCategory,
        },
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() => _results = (decoded['results'] as List<dynamic>? ?? []));
        if (countForAd) {
          widget.onSearchCompleted();
        }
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

  IconData _categoryIcon(String category) {
    switch (category.toLowerCase()) {
      case 'fashion':
        return Icons.checkroom_outlined;
      case 'electronics':
        return Icons.devices_outlined;
      case 'grocery':
        return Icons.local_grocery_store_outlined;
      default:
        return Icons.shopping_bag_outlined;
    }
  }

  Widget _buildProductThumb(String imageUrl, Color brandColor, double size, {String category = ''}) {
    final fallbackIcon = _categoryIcon(category);
    if (imageUrl.isEmpty) {
      return Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Icon(fallbackIcon, color: brandColor, size: size * 0.45),
      );
    }
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: CachedNetworkImage(
        imageUrl: imageUrl,
        fit: BoxFit.contain,
        placeholder: (_, __) => const Center(
          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
        errorWidget: (_, __, ___) => Center(
          child: Icon(fallbackIcon, color: brandColor, size: size * 0.45),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic>? cheapest =
        _results.isNotEmpty ? (_results.first as Map<String, dynamic>) : null;
    final List<dynamic> otherDeals = _results.length > 1 ? _results.sublist(1) : [];
    final String activePin =
        RegExp(r'^\d{6}$').hasMatch(_pinCtrl.text.trim()) ? _pinCtrl.text.trim() : '482001';
    final List<Map<String, String>> chips = _activeQuickChips;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 12,
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Image.asset('assets/logo.png', fit: BoxFit.contain),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'JhatpatCompare',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  ),
                  Text(
                    'Grocery · Fashion · Electronics',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  ),
                ],
              ),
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
          IconButton(
            tooltip: 'Admin Login',
            onPressed: widget.onOpenAdmin,
            icon: const Icon(Icons.admin_panel_settings_outlined, color: Color(0xFF0F172A)),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([
            _fetchTrendingFeed(slot: _activeSlot),
            _runCompare(),
          ]);
        },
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
                      hintText: 'Search milk, dal, maggi, paneer, ice cream...',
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
                    onSubmitted: (_) {
                      _fetchTrendingFeed(slot: _activeSlot);
                      _runCompare();
                    },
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

            // Time-of-Day Smart Feed Banner Card
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.schedule, size: 15, color: Color(0xFF059669)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '$_feedSlotLabel · $_istTimeLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _feedHeadline.isNotEmpty
                        ? _feedHeadline
                        : '🔥 Trending Now · Best Deals Near You (Pincode $activePin)',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Time Slot Switcher
                  SizedBox(
                    height: 34,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _slotOrder.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (_, idx) {
                        final slotId = _slotOrder[idx];
                        final slotCfg = _timeSlots[slotId]!;
                        final isSelected = _activeSlot == slotId;
                        return ChoiceChip(
                          label: Text(slotCfg['short'].toString()),
                          selected: isSelected,
                          selectedColor: const Color(0xFF0F172A),
                          backgroundColor: const Color(0xFFF1F5F9),
                          labelStyle: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isSelected ? Colors.white : const Color(0xFF334155),
                          ),
                          onSelected: (_) {
                            setState(() {
                              _activeSlot = slotId;
                              _selectedCategory = 'grocery';
                              _searchCtrl.text = slotCfg['defaultQuery'].toString();
                            });
                            _fetchTrendingFeed(slot: slotId);
                            _runCompare();
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Time-of-Day Quick Search Chips
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: chips.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (ctx, i) {
                        final chip = chips[i];
                        final active = _searchCtrl.text.trim().toLowerCase() == chip['query']!.toLowerCase();
                        return ActionChip(
                          label: Text(
                            chip['label']!,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: active ? Colors.white : const Color(0xFF0F172A),
                            ),
                          ),
                          backgroundColor: active ? const Color(0xFF059669) : const Color(0xFFF8FAFC),
                          side: BorderSide(
                            color: active ? const Color(0xFF059669) : const Color(0xFFE2E8F0),
                          ),
                          onPressed: () {
                            _searchCtrl.text = chip['query']!;
                            setState(() => _selectedCategory = chip['cat']!);
                            _runCompare();
                          },
                        );
                      },
                    ),
                  ),
                  if (_trendingItems.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 162,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _trendingItems.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 10),
                        itemBuilder: (_, idx) {
                          final item = _trendingItems[idx] as Map<String, dynamic>;
                          final imgUrl = (item['image_url'] ?? '').toString();
                          final colorHex = (item['brand_color'] ?? '#059669').toString();
                          final brandColor = parseHexColor(colorHex);
                          final isSelected = _searchCtrl.text.trim().toLowerCase() ==
                              (item['query'] ?? '').toString().toLowerCase();
                          return InkWell(
                            onTap: () {
                              _searchCtrl.text = (item['query'] ?? '').toString();
                              setState(() => _selectedCategory = (item['category'] ?? 'grocery').toString());
                              _runCompare();
                            },
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              width: 138,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: isSelected ? const Color(0xFFECFDF5) : Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isSelected ? const Color(0xFF059669) : const Color(0xFFE2E8F0),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Center(
                                    child: _buildProductThumb(
                                      imgUrl,
                                      brandColor,
                                      66,
                                      category: (item['category'] ?? 'grocery').toString(),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    (item['label'] ?? item['product_name'] ?? '').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${item['cheapest_platform']} · ${item['delivery_time']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                                  ),
                                  const Spacer(),
                                  Row(
                                    children: [
                                      Text(
                                        '₹${item['cheapest_price']}',
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF059669),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '₹${item['mrp']}',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          color: Color(0xFF94A3B8),
                                          decoration: TextDecoration.lineThrough,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ] else if (_trendingLoading) ...[
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(color: Color(0xFF059669)),
                  ],
                ],
              ),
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
                          category: (cheapest['category'] ?? '').toString(),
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
                      _buildProductThumb(
                        (item['image_url'] ?? '').toString(),
                        color,
                        62,
                        category: (item['category'] ?? '').toString(),
                      ),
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
      bottomNavigationBar: ((widget.adsConfig['ads_enabled'] ?? true) == true &&
              _bannerLoaded &&
              _bannerAd != null)
          ? Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: _bannerAd!.size.height.toDouble(),
                  child: Center(
                    child: SizedBox(
                      width: _bannerAd!.size.width.toDouble(),
                      height: _bannerAd!.size.height.toDouble(),
                      child: AdWidget(ad: _bannerAd!),
                    ),
                  ),
                ),
              ),
            )
          : null,
    );
  }
}

// ---------------------------------------------------------------------------
// TAB 2: CHEAPEST-FIRST RAZORPAY VOUCHER STORE
// ---------------------------------------------------------------------------
class VoucherStoreTab extends StatefulWidget {
  final void Function(VoidCallback proceed) onBeforeVoucherOpen;

  const VoucherStoreTab({super.key, required this.onBeforeVoucherOpen});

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
                          onPressed: _activeVoucherId == id
                              ? null
                              : () => widget.onBeforeVoucherOpen(() => _startVoucherPurchase(id)),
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

// ---------------------------------------------------------------------------
// TAB 4: IN-APP MASTER ADMIN PANEL (Password-Protected + First-Time Setup)
// ---------------------------------------------------------------------------
class AdminPanelTab extends StatefulWidget {
  final Future<void> Function() onConfigUpdated;

  const AdminPanelTab({super.key, required this.onConfigUpdated});

  @override
  State<AdminPanelTab> createState() => _AdminPanelTabState();
}

class _AdminPanelTabState extends State<AdminPanelTab> {
  final TextEditingController _userCtrl = TextEditingController(text: 'admin');
  final TextEditingController _passCtrl = TextEditingController();
  final TextEditingController _confirmPassCtrl = TextEditingController();

  // Marketplace & Markup controllers
  final TextEditingController _rapidKeyCtrl = TextEditingController();
  final TextEditingController _cuelinksPubCtrl = TextEditingController();
  final TextEditingController _cuelinksKeyCtrl = TextEditingController();
  final TextEditingController _markupValCtrl = TextEditingController(text: '0');
  final TextEditingController _mrpExtraCtrl = TextEditingController(text: '0');

  // Payments & Ads controllers
  final TextEditingController _rzpKeyIdCtrl = TextEditingController();
  final TextEditingController _rzpSecretCtrl = TextEditingController();
  final TextEditingController _voucherCommCtrl = TextEditingController(text: '2');
  final TextEditingController _woohooKeyCtrl = TextEditingController();
  final TextEditingController _xoxodayKeyCtrl = TextEditingController();
  final TextEditingController _gyftrKeyCtrl = TextEditingController();
  final TextEditingController _admobAppIdCtrl = TextEditingController();
  final TextEditingController _admobBannerIdCtrl = TextEditingController();
  final TextEditingController _admobIdCtrl = TextEditingController();
  final TextEditingController _webAdsenseClientCtrl = TextEditingController();
  final TextEditingController _webAdsenseSlotCtrl = TextEditingController();
  final TextEditingController _sponsorTitleCtrl = TextEditingController();
  final TextEditingController _sponsorImgCtrl = TextEditingController();
  final TextEditingController _sponsorClickCtrl = TextEditingController();
  final TextEditingController _adRewardCtrl = TextEditingController(text: '2');
  final TextEditingController _refBonusCtrl = TextEditingController(text: '10');
  final TextEditingController _minWithdrawCtrl = TextEditingController(text: '500');
  final TextEditingController _minRefOrdersCtrl = TextEditingController(text: '1');

  // Add Voucher controllers
  final TextEditingController _vBrandCtrl = TextEditingController();
  final TextEditingController _vTitleCtrl = TextEditingController();
  final TextEditingController _vActualCtrl = TextEditingController();
  final TextEditingController _vCostCtrl = TextEditingController();
  final TextEditingController _vSellCtrl = TextEditingController();
  final TextEditingController _vCodeCtrl = TextEditingController();

  bool _checkingStatus = true;
  bool _needsSetup = false;
  bool _obscurePass = true;
  bool _busy = false;
  String? _authHeader;
  String? _errorMsg;
  int _sectionIndex = 0;

  Map<String, dynamic> _config = {};
  List<dynamic> _stores = [];
  List<dynamic> _vouchers = [];
  List<dynamic> _users = [];
  List<dynamic> _withdrawals = [];

  // Toggle states synced from _config
  String _markupType = 'flat';
  bool _enableRapidApi = true;
  bool _enableCustomFeed = false;
  bool _razorpayEnabled = false;
  bool _woohooEnabled = false;
  bool _xoxodayEnabled = false;
  bool _gyftrEnabled = false;
  bool _cheapestRouting = true;
  String _voucherCommType = 'fixed_inr';
  bool _adsEnabled = true;
  bool _customSponsorEnabled = false;
  bool _showAdBeforeShare = true;
  bool _requireRefOrder = true;
  String _newVoucherProvider = 'manual';

  @override
  void initState() {
    super.initState();
    _checkAdminStatus();
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _confirmPassCtrl.dispose();
    _rapidKeyCtrl.dispose();
    _cuelinksPubCtrl.dispose();
    _cuelinksKeyCtrl.dispose();
    _markupValCtrl.dispose();
    _mrpExtraCtrl.dispose();
    _rzpKeyIdCtrl.dispose();
    _rzpSecretCtrl.dispose();
    _voucherCommCtrl.dispose();
    _woohooKeyCtrl.dispose();
    _xoxodayKeyCtrl.dispose();
    _gyftrKeyCtrl.dispose();
    _admobAppIdCtrl.dispose();
    _admobBannerIdCtrl.dispose();
    _admobIdCtrl.dispose();
    _webAdsenseClientCtrl.dispose();
    _webAdsenseSlotCtrl.dispose();
    _sponsorTitleCtrl.dispose();
    _sponsorImgCtrl.dispose();
    _sponsorClickCtrl.dispose();
    _adRewardCtrl.dispose();
    _refBonusCtrl.dispose();
    _minWithdrawCtrl.dispose();
    _minRefOrdersCtrl.dispose();
    _vBrandCtrl.dispose();
    _vTitleCtrl.dispose();
    _vActualCtrl.dispose();
    _vCostCtrl.dispose();
    _vSellCtrl.dispose();
    _vCodeCtrl.dispose();
    super.dispose();
  }

  String _makeBasicHeader(String username, String password) {
    final encoded = base64Encode(utf8.encode('$username:$password'));
    return 'Basic $encoded';
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _checkAdminStatus() async {
    setState(() {
      _checkingStatus = true;
      _errorMsg = null;
    });
    try {
      final res = await http
          .get(Uri.parse('$kBaseUrl/api/admin/status'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final expectedUser = (data['username'] ?? 'admin').toString();
        if (mounted) {
          setState(() {
            _needsSetup = data['needs_setup'] == true;
            _userCtrl.text = expectedUser;
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _errorMsg = 'Backend connect nahi ho paya. Internet check karke Retry tap karein.';
        });
      }
    } finally {
      if (mounted) setState(() => _checkingStatus = false);
    }
  }

  Future<void> _completeFirstTimeSetup() async {
    final pw = _passCtrl.text.trim();
    final confirm = _confirmPassCtrl.text.trim();
    if (pw.length < 6) {
      setState(() => _errorMsg = 'Password kam se kam 6 characters ka hona chahiye.');
      return;
    }
    if (pw != confirm) {
      setState(() => _errorMsg = 'Dono passwords match nahi kar rahe.');
      return;
    }
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      final res = await http
          .post(
            Uri.parse('$kBaseUrl/api/admin/setup'),
            body: {'password': pw},
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final header = _makeBasicHeader(_userCtrl.text.trim(), pw);
        if (mounted) {
          setState(() {
            _needsSetup = false;
            _authHeader = header;
          });
        }
        await _loadOverview(header);
        _showSnack('Master Admin password set! Panel unlocked.');
      } else {
        final err = jsonDecode(res.body);
        setState(() => _errorMsg = (err['detail'] ?? 'Setup failed').toString());
      }
    } catch (_) {
      setState(() => _errorMsg = 'Network error. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loginAdmin() async {
    final user = _userCtrl.text.trim().isEmpty ? 'admin' : _userCtrl.text.trim();
    final pw = _passCtrl.text.trim();
    if (pw.isEmpty) {
      setState(() => _errorMsg = 'ADMIN_PASSWORD enter karein.');
      return;
    }
    setState(() {
      _busy = true;
      _errorMsg = null;
    });

    try {
      final loginRes = await http
          .post(
            Uri.parse('$kBaseUrl/api/admin/login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'username': user, 'password': pw}),
          )
          .timeout(const Duration(seconds: 12));

      if (loginRes.statusCode == 200) {
        final decoded = jsonDecode(loginRes.body) as Map<String, dynamic>;
        final token = (decoded['token'] ?? '').toString().trim();
        final header = token.isNotEmpty ? 'Bearer $token' : _makeBasicHeader(user, pw);
        final ok = await _loadOverview(header);
        if (mounted) {
          setState(() {
            _busy = false;
            if (ok) {
              _authHeader = header;
            }
          });
        }
        return;
      }

      if (loginRes.statusCode == 404) {
        // Backward compatibility if Railway is still rolling out /api/admin/login
        final fallbackHeader = _makeBasicHeader(user, pw);
        final ok = await _loadOverview(fallbackHeader);
        if (mounted) {
          setState(() {
            _busy = false;
            if (ok) _authHeader = fallbackHeader;
          });
        }
        return;
      }

      String detail = 'Galat Admin Password.';
      try {
        final err = jsonDecode(loginRes.body);
        if (err['detail'] != null) detail = err['detail'].toString();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _busy = false;
          _errorMsg = detail;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _errorMsg = 'Railway backend se connect nahi ho paya. Internet check karein.';
        });
      }
    }
  }

  Future<bool> _loadOverview(String authHeader) async {
    try {
      final res = await http
          .get(
            Uri.parse('$kBaseUrl/api/admin/overview'),
            headers: {'Authorization': authHeader},
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final cfg = (data['config'] as Map<String, dynamic>?) ?? {};
        if (!mounted) return true;
        setState(() {
          _config = cfg;
          _stores = (data['stores'] as List<dynamic>?) ?? [];
          _vouchers = (data['vouchers'] as List<dynamic>?) ?? [];
          _users = (data['users'] as List<dynamic>?) ?? [];
          _withdrawals = (data['withdrawals'] as List<dynamic>?) ?? [];

          _markupType = (cfg['markup_type'] ?? 'flat').toString();
          _markupValCtrl.text = (cfg['markup_value'] ?? 0).toString();
          _mrpExtraCtrl.text = (cfg['fake_mrp_extra'] ?? 0).toString();
          _cuelinksPubCtrl.text = (cfg['cuelinks_pub_id'] ?? '').toString();
          _enableRapidApi = cfg['enable_rapidapi_scraper'] == true;
          _enableCustomFeed = cfg['enable_custom_json_feed'] == true;

          _razorpayEnabled = cfg['razorpay_enabled'] == true;
          _rzpKeyIdCtrl.text = (cfg['razorpay_key_id'] ?? '').toString();
          _woohooEnabled = cfg['woohoo_enabled'] == true;
          _xoxodayEnabled = cfg['xoxoday_enabled'] == true;
          _gyftrEnabled = cfg['gyftr_enabled'] == true;
          _cheapestRouting = cfg['cheapest_voucher_routing'] == true;
          _voucherCommType = (cfg['voucher_commission_type'] ?? 'fixed_inr').toString();
          _voucherCommCtrl.text = (cfg['voucher_commission_value'] ?? 2).toString();

          _adsEnabled = (cfg['ads_enabled'] ?? true) == true;
          _admobAppIdCtrl.text = (cfg['admob_app_id'] ?? '').toString();
          _admobBannerIdCtrl.text = (cfg['admob_banner_id'] ?? '').toString();
          _admobIdCtrl.text = (cfg['admob_interstitial_id'] ?? '').toString();
          _webAdsenseClientCtrl.text = (cfg['web_adsense_client_id'] ?? '').toString();
          _webAdsenseSlotCtrl.text = (cfg['web_adsense_slot_id'] ?? '').toString();
          _customSponsorEnabled = cfg['custom_sponsor_enabled'] == true;
          _sponsorTitleCtrl.text = (cfg['custom_sponsor_title'] ?? '').toString();
          _sponsorImgCtrl.text = (cfg['custom_sponsor_image_url'] ?? '').toString();
          _sponsorClickCtrl.text = (cfg['custom_sponsor_click_url'] ?? '').toString();
          _showAdBeforeShare = cfg['show_ad_before_share'] == true;
          _adRewardCtrl.text = (cfg['reward_per_ad_share'] ?? 2).toString();
          _refBonusCtrl.text = (cfg['referral_bonus'] ?? 10).toString();
          _minWithdrawCtrl.text = (cfg['min_withdrawal_amount'] ?? 500).toString();
          _requireRefOrder = cfg['require_referred_friend_order'] == true;
          _minRefOrdersCtrl.text = (cfg['min_referred_orders'] ?? 1).toString();
          _errorMsg = null;
        });
        return true;
      } else if (res.statusCode == 401) {
        if (mounted) setState(() => _errorMsg = 'Galat username ya password.');
        return false;
      } else {
        if (mounted) setState(() => _errorMsg = 'Server error (${res.statusCode}).');
        return false;
      }
    } catch (_) {
      if (mounted) setState(() => _errorMsg = 'Server connect nahi ho paya.');
      return false;
    }
  }

  Future<void> _postAdminJson(String path, Map<String, dynamic> payload, String successMsg) async {
    final auth = _authHeader;
    if (auth == null) return;
    setState(() => _busy = true);
    try {
      final res = await http
          .post(
            Uri.parse('$kBaseUrl$path'),
            headers: {
              'Authorization': auth,
              'Content-Type': 'application/json',
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        await _loadOverview(auth);
        await widget.onConfigUpdated();
        _showSnack(successMsg);
      } else {
        String detail = 'Action failed (${res.statusCode})';
        try {
          final err = jsonDecode(res.body);
          if (err['detail'] != null) detail = err['detail'].toString();
        } catch (_) {}
        _showSnack(detail);
      }
    } catch (_) {
      _showSnack('Network error. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildChoiceRow(
    String label,
    List<MapEntry<String, String>> options,
    String current,
    ValueChanged<String> onSelected,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: options.map((opt) {
            final selected = opt.key == current;
            return ChoiceChip(
              label: Text(opt.value),
              selected: selected,
              selectedColor: const Color(0xFFD1FAE5),
              onSelected: (_) => onSelected(opt.key),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildField(TextEditingController ctrl, String label, {bool obscure = false, TextInputType? type}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: ctrl,
        obscureText: obscure,
        keyboardType: type,
        decoration: InputDecoration(
          labelText: label,
          filled: true,
          fillColor: Colors.white,
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }

  Widget _buildAuthView() {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Master Admin Panel', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _checkAdminStatus,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _checkingStatus
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: const Color(0xFFD1FAE5),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.admin_panel_settings, color: Color(0xFF047857)),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _needsSetup ? 'One-Time Admin Setup' : 'Admin Login Required',
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                                ),
                                Text(
                                  _needsSetup
                                      ? 'Apna Master Admin password set karein (kam se kam 6 letters)'
                                      : 'Scrapers, Vouchers, AdMob aur UPI payouts control karein',
                                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      TextField(
                        controller: _userCtrl,
                        enabled: !_needsSetup,
                        decoration: InputDecoration(
                          labelText: 'Admin Username',
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _passCtrl,
                        obscureText: _obscurePass,
                        decoration: InputDecoration(
                          labelText: _needsSetup ? 'New Master Password' : 'Admin Password',
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          suffixIcon: IconButton(
                            onPressed: () => setState(() => _obscurePass = !_obscurePass),
                            icon: Icon(_obscurePass ? Icons.visibility : Icons.visibility_off),
                          ),
                        ),
                      ),
                      if (_needsSetup) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: _confirmPassCtrl,
                          obscureText: _obscurePass,
                          decoration: InputDecoration(
                            labelText: 'Confirm Master Password',
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ],
                      if (_errorMsg != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFFECACA)),
                          ),
                          child: Text(
                            _errorMsg!,
                            style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C), fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _busy ? null : (_needsSetup ? _completeFirstTimeSetup : _loginAdmin),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: Icon(_needsSetup ? Icons.verified_user : Icons.lock_open),
                        label: Text(
                          _busy
                              ? 'Please wait...'
                              : _needsSetup
                                  ? 'Create Password & Unlock Admin'
                                  : 'Unlock Admin Panel',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildScrapersSection() {
    final secrets = (_config['secrets'] as Map<String, dynamic>?) ?? {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable Unified RapidAPI Scraper', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          value: _enableRapidApi,
          onChanged: (v) => setState(() => _enableRapidApi = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable Custom JSON Feed', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          value: _enableCustomFeed,
          onChanged: (v) => setState(() => _enableCustomFeed = v),
        ),
        const SizedBox(height: 8),
        _buildField(_cuelinksPubCtrl, 'Cuelinks Publisher ID (Affiliate Links)'),
        _buildField(
          _rapidKeyCtrl,
          'Update RapidAPI Key (Status: ${secrets['rapidapi'] ?? 'none'})',
          obscure: true,
        ),
        _buildField(
          _cuelinksKeyCtrl,
          'Update Cuelinks API Key (Status: ${secrets['cuelinks'] ?? 'none'})',
          obscure: true,
        ),
        _buildChoiceRow(
          'Price Markup Mode',
          const [MapEntry('flat', 'Flat ₹ Add'), MapEntry('percent', 'Percent % Add')],
          _markupType,
          (v) => setState(() => _markupType = v),
        ),
        const SizedBox(height: 10),
        _buildField(_markupValCtrl, 'Dynamic Markup Value (0 = Live Rate)', type: TextInputType.number),
        _buildField(_mrpExtraCtrl, 'Extra MRP Strikethrough Buffer (₹)', type: TextInputType.number),
        FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  await _postAdminJson(
                    '/api/admin/settings/marketplace',
                    {
                      'cuelinks_pub_id': _cuelinksPubCtrl.text.trim(),
                      'rapidapi_key': _rapidKeyCtrl.text.trim(),
                      'cuelinks_api_key': _cuelinksKeyCtrl.text.trim(),
                      'markup_type': _markupType,
                      'markup_value': double.tryParse(_markupValCtrl.text.trim()) ?? 0.0,
                      'fake_mrp_extra': double.tryParse(_mrpExtraCtrl.text.trim()) ?? 0.0,
                      'enable_rapidapi_scraper': _enableRapidApi,
                      'enable_custom_json_feed': _enableCustomFeed,
                    },
                    'Marketplace & markup settings saved!',
                  );
                  _rapidKeyCtrl.clear();
                  _cuelinksKeyCtrl.clear();
                },
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF059669),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text('Save Marketplace Settings', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }

  Widget _buildStoresSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _stores.map((raw) {
        final s = raw as Map<String, dynamic>;
        final id = (s['id'] as num).toInt();
        final active = s['is_active'] == true;
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: SwitchListTile(
            title: Text(
              (s['name'] ?? '').toString(),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            subtitle: Text(
              '${s['category']} · ETA: ${s['eta_label']} · Markup: ₹${s['store_markup']}',
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
            value: active,
            onChanged: _busy
                ? null
                : (val) => _postAdminJson(
                      '/api/admin/stores/$id',
                      {'is_active': val},
                      '${s['name']} ${val ? 'enabled' : 'disabled'}.',
                    ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildPaymentsAndAdsSection() {
    final secrets = (_config['secrets'] as Map<String, dynamic>?) ?? {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Razorpay & Voucher Providers', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable Razorpay Checkout', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          value: _razorpayEnabled,
          onChanged: (v) => setState(() => _razorpayEnabled = v),
        ),
        _buildField(_rzpKeyIdCtrl, 'RAZORPAY_KEY_ID (rzp_live_...)'),
        _buildField(_rzpSecretCtrl, 'RAZORPAY_KEY_SECRET (Status: ${secrets['razorpay'] ?? 'none'})', obscure: true),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Cheapest Voucher Auto-Routing', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          value: _cheapestRouting,
          onChanged: (v) => setState(() => _cheapestRouting = v),
        ),
        _buildChoiceRow(
          'Voucher Commission Type',
          const [MapEntry('fixed_inr', 'Fixed ₹'), MapEntry('percentage', 'Percent %')],
          _voucherCommType,
          (v) => setState(() => _voucherCommType = v),
        ),
        const SizedBox(height: 10),
        _buildField(_voucherCommCtrl, 'Voucher Commission Value', type: TextInputType.number),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable Woohoo / Qwikcilver', style: TextStyle(fontSize: 13)),
          value: _woohooEnabled,
          onChanged: (v) => setState(() => _woohooEnabled = v),
        ),
        _buildField(_woohooKeyCtrl, 'Woohoo API Key (Status: ${secrets['woohoo'] ?? 'none'})', obscure: true),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable Xoxoday Plum', style: TextStyle(fontSize: 13)),
          value: _xoxodayEnabled,
          onChanged: (v) => setState(() => _xoxodayEnabled = v),
        ),
        _buildField(_xoxodayKeyCtrl, 'Xoxoday API Key (Status: ${secrets['xoxoday'] ?? 'none'})', obscure: true),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable GyFTR', style: TextStyle(fontSize: 13)),
          value: _gyftrEnabled,
          onChanged: (v) => setState(() => _gyftrEnabled = v),
        ),
        _buildField(_gyftrKeyCtrl, 'GyFTR API Key (Status: ${secrets['gyftr'] ?? 'none'})', obscure: true),
        FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  await _postAdminJson(
                    '/api/admin/settings/payments',
                    {
                      'razorpay_enabled': _razorpayEnabled,
                      'razorpay_key_id': _rzpKeyIdCtrl.text.trim(),
                      'razorpay_key_secret': _rzpSecretCtrl.text.trim(),
                      'woohoo_enabled': _woohooEnabled,
                      'woohoo_api_key': _woohooKeyCtrl.text.trim(),
                      'xoxoday_enabled': _xoxodayEnabled,
                      'xoxoday_api_key': _xoxodayKeyCtrl.text.trim(),
                      'gyftr_enabled': _gyftrEnabled,
                      'gyftr_api_key': _gyftrKeyCtrl.text.trim(),
                      'cheapest_voucher_routing': _cheapestRouting,
                      'voucher_commission_type': _voucherCommType,
                      'voucher_commission_value': double.tryParse(_voucherCommCtrl.text.trim()) ?? 2.0,
                    },
                    'Payment & voucher settings saved!',
                  );
                  _rzpSecretCtrl.clear();
                  _woohooKeyCtrl.clear();
                  _xoxodayKeyCtrl.clear();
                  _gyftrKeyCtrl.clear();
                },
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF059669),
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text('Save Payment & Voucher APIs', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        const Divider(height: 32),
        const Text('Ad Management (AdMob & Web Ads)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text(
          'Toggle ads ON/OFF and update Ad Unit IDs live without rebuilding the APK.',
          style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            'Enable Ads: ${_adsEnabled ? 'ON' : 'OFF'}',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          subtitle: const Text('Master switch for Android AdMob + Web Ads', style: TextStyle(fontSize: 12)),
          value: _adsEnabled,
          onChanged: (v) => setState(() => _adsEnabled = v),
        ),
        _buildField(_admobAppIdCtrl, 'AdMob App ID (ca-app-pub-...~...)'),
        _buildField(_admobBannerIdCtrl, 'AdMob Banner Ad Unit ID (Home Bottom)'),
        _buildField(_admobIdCtrl, 'AdMob Interstitial Ad Unit ID (Every 3rd Search / Voucher)'),
        _buildField(_webAdsenseClientCtrl, 'Web AdSense Client ID (ca-pub-...)'),
        _buildField(_webAdsenseSlotCtrl, 'Web AdSense Slot ID'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable Custom Sponsor Banner (Web)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          value: _customSponsorEnabled,
          onChanged: (v) => setState(() => _customSponsorEnabled = v),
        ),
        _buildField(_sponsorTitleCtrl, 'Custom Sponsor Title (Optional)'),
        _buildField(_sponsorImgCtrl, 'Custom Sponsor Banner Image URL'),
        _buildField(_sponsorClickCtrl, 'Custom Sponsor Click URL (https://...)'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show AdMob Ad Before Share', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          value: _showAdBeforeShare,
          onChanged: (v) => setState(() => _showAdBeforeShare = v),
        ),
        FilledButton(
          onPressed: _busy
              ? null
              : () => _postAdminJson(
                    '/api/admin/settings/ads',
                    {
                      'ads_enabled': _adsEnabled,
                      'admob_app_id': _admobAppIdCtrl.text.trim(),
                      'admob_banner_id': _admobBannerIdCtrl.text.trim(),
                      'admob_interstitial_id': _admobIdCtrl.text.trim(),
                      'web_adsense_client_id': _webAdsenseClientCtrl.text.trim(),
                      'web_adsense_slot_id': _webAdsenseSlotCtrl.text.trim(),
                      'custom_sponsor_enabled': _customSponsorEnabled,
                      'custom_sponsor_title': _sponsorTitleCtrl.text.trim(),
                      'custom_sponsor_image_url': _sponsorImgCtrl.text.trim(),
                      'custom_sponsor_click_url': _sponsorClickCtrl.text.trim(),
                      'show_ad_before_share': _showAdBeforeShare,
                    },
                    'Ad Management settings saved live!',
                  ),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF059669),
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text('Save Ad Management Settings', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        const Divider(height: 32),
        const Text('Referral Payout Rules', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        _buildField(_adRewardCtrl, 'Reward Per Ad Share (₹)', type: TextInputType.number),
        _buildField(_refBonusCtrl, 'Friend Referral Bonus (₹)', type: TextInputType.number),
        _buildField(_minWithdrawCtrl, 'Min UPI Withdrawal Amount (₹)', type: TextInputType.number),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Require Referred Friend Order to Withdraw', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          value: _requireRefOrder,
          onChanged: (v) => setState(() => _requireRefOrder = v),
        ),
        _buildField(_minRefOrdersCtrl, 'Min Referred Friend Orders', type: TextInputType.number),
        FilledButton(
          onPressed: _busy
              ? null
              : () => _postAdminJson(
                    '/api/admin/settings/referrals',
                    {
                      'admob_interstitial_id': _admobIdCtrl.text.trim(),
                      'show_ad_before_share': _showAdBeforeShare,
                      'reward_per_ad_share': double.tryParse(_adRewardCtrl.text.trim()) ?? 2.0,
                      'referral_bonus': double.tryParse(_refBonusCtrl.text.trim()) ?? 10.0,
                      'min_withdrawal_amount': double.tryParse(_minWithdrawCtrl.text.trim()) ?? 500.0,
                      'require_referred_friend_order': _requireRefOrder,
                      'min_referred_orders': int.tryParse(_minRefOrdersCtrl.text.trim()) ?? 1,
                    },
                    'Referral payout rules saved!',
                  ),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF0F172A),
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text('Save Referral Payout Rules', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }

  Widget _buildVouchersSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Add New Voucher', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        _buildField(_vBrandCtrl, 'Brand (e.g. Blinkit, Amazon, Zepto)'),
        _buildField(_vTitleCtrl, 'Title (e.g. ₹500 Gift Card)'),
        _buildChoiceRow(
          'Provider',
          const [
            MapEntry('manual', 'Manual'),
            MapEntry('woohoo', 'Woohoo'),
            MapEntry('xoxoday', 'Xoxoday'),
            MapEntry('gyftr', 'GyFTR'),
          ],
          _newVoucherProvider,
          (v) => setState(() => _newVoucherProvider = v),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _buildField(_vActualCtrl, 'MRP ₹', type: TextInputType.number)),
            const SizedBox(width: 8),
            Expanded(child: _buildField(_vCostCtrl, 'Cost ₹', type: TextInputType.number)),
            const SizedBox(width: 8),
            Expanded(child: _buildField(_vSellCtrl, 'Sell ₹', type: TextInputType.number)),
          ],
        ),
        _buildField(_vCodeCtrl, 'Secret Coupon Code'),
        FilledButton.icon(
          onPressed: _busy
              ? null
              : () async {
                  if (_vBrandCtrl.text.trim().isEmpty ||
                      _vTitleCtrl.text.trim().isEmpty ||
                      _vCodeCtrl.text.trim().isEmpty) {
                    _showSnack('Brand, Title aur Secret Code zaroori hai.');
                    return;
                  }
                  await _postAdminJson(
                    '/api/admin/vouchers',
                    {
                      'brand': _vBrandCtrl.text.trim(),
                      'title': _vTitleCtrl.text.trim(),
                      'provider': _newVoucherProvider,
                      'actual_value': double.tryParse(_vActualCtrl.text.trim()) ?? 100.0,
                      'provider_cost': double.tryParse(_vCostCtrl.text.trim()) ?? 90.0,
                      'selling_price': double.tryParse(_vSellCtrl.text.trim()) ?? 95.0,
                      'coupon_code': _vCodeCtrl.text.trim(),
                    },
                    'New voucher added!',
                  );
                  _vBrandCtrl.clear();
                  _vTitleCtrl.clear();
                  _vActualCtrl.clear();
                  _vCostCtrl.clear();
                  _vSellCtrl.clear();
                  _vCodeCtrl.clear();
                },
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF059669),
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: const Icon(Icons.add),
          label: const Text('Add Voucher to Store', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        const Divider(height: 28),
        Text('Voucher Inventory (${_vouchers.length})', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        ..._vouchers.map((raw) {
          final v = raw as Map<String, dynamic>;
          final sold = v['is_sold'] == true;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${v['brand']} · ${v['title']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                      const SizedBox(height: 3),
                      Text(
                        'MRP ₹${v['actual_value']} · Sell ₹${v['selling_price']} · Code: ${v['coupon_code']}',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                Text(
                  sold ? 'SOLD' : 'LIVE',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 11,
                    color: sold ? const Color(0xFFDC2626) : const Color(0xFF059669),
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildPayoutsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('UPI Withdrawal Requests (${_withdrawals.length})', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (_withdrawals.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('Abhi koi UPI withdrawal request nahi aayi hai.', style: TextStyle(color: Color(0xFF64748B))),
          )
        else
          ..._withdrawals.map((raw) {
            final w = raw as Map<String, dynamic>;
            final id = (w['id'] as num).toInt();
            final status = (w['status'] ?? 'Pending').toString();
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('₹${w['amount']} · ${w['upi_id']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                      Text(
                        status,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          color: status == 'Approved'
                              ? const Color(0xFF059669)
                              : status == 'Rejected'
                                  ? const Color(0xFFDC2626)
                                  : const Color(0xFFD97706),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text('Device: ${w['device_id']}', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                  if (status == 'Pending') ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: _busy
                                ? null
                                : () => _postAdminJson('/api/admin/withdraw/$id', {'status': 'Approved'}, 'Withdrawal approved!'),
                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                            child: const Text('Approve'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            onPressed: _busy
                                ? null
                                : () => _postAdminJson('/api/admin/withdraw/$id', {'status': 'Rejected'}, 'Withdrawal rejected & refunded.'),
                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
                            child: const Text('Reject & Refund'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            );
          }),
        const Divider(height: 28),
        Text('User Wallets (${_users.length})', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (_users.isEmpty)
          const Text('No registered wallets yet.', style: TextStyle(color: Color(0xFF64748B)))
        else
          ..._users.map((raw) {
            final u = raw as Map<String, dynamic>;
            final id = (u['id'] as num).toInt();
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${u['device_id']} · Code: ${u['referral_code']}',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                        const SizedBox(height: 2),
                        Text(
                          'Bal: ₹${u['balance']} · Shares: ${u['ad_share_count']} · Orders: ${u['referred_orders_count']}',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _postAdminJson('/api/admin/users/$id/verify-order', {}, '+1 Verified Order added!'),
                    child: const Text('+1 Order'),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_authHeader == null) {
      return _buildAuthView();
    }

    const tabs = ['Scrapers', 'Stores', 'Payments & Ads', 'Vouchers', 'Payouts'];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Master Admin Panel', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
        actions: [
          IconButton(
            tooltip: 'Open Web Admin',
            onPressed: () {
              final uri = Uri.tryParse('$kBaseUrl/admin');
              if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
            },
            icon: const Icon(Icons.open_in_new),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _busy ? null : () => _loadOverview(_authHeader!),
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Lock Admin',
            onPressed: () {
              setState(() {
                _authHeader = null;
                _passCtrl.clear();
              });
            },
            icon: const Icon(Icons.lock_outline),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List.generate(tabs.length, (idx) {
                  final selected = idx == _sectionIndex;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(tabs[idx]),
                      selected: selected,
                      selectedColor: const Color(0xFFD1FAE5),
                      onSelected: (_) => setState(() => _sectionIndex = idx),
                    ),
                  );
                }),
              ),
            ),
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2, color: Color(0xFF059669)),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _loadOverview(_authHeader!),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_sectionIndex == 0) _buildScrapersSection(),
                  if (_sectionIndex == 1) _buildStoresSection(),
                  if (_sectionIndex == 2) _buildPaymentsAndAdsSection(),
                  if (_sectionIndex == 3) _buildVouchersSection(),
                  if (_sectionIndex == 4) _buildPayoutsSection(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
