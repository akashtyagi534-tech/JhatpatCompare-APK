import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

const List<String> kPreferredStoreOptions = [
  'Auto',
  'Blinkit',
  'Zepto',
  'Flipkart Minutes',
  'BigBasket',
  'Instamart',
  'Swiggy',
  'Zomato',
];

// Dynamically injected by GitHub Actions:
// https://github.com/akashtyagi534-tech/JhatpatCompare-APK
const String kBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://jhatpatcompare-apk-production.up.railway.app',
);

const String kCurrentAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '2.0.0',
);

const String kAppMode = String.fromEnvironment(
  'APP_MODE',
  defaultValue: 'client',
);

const String kDefaultPlayStoreUrl =
    'https://play.google.com/store/apps/details?id=com.jhatpatcompare.jhatpat_compare';
const String kDefaultClientApkUrl =
    'https://github.com/akashtyagi534-tech/JhatpatCompare-APK/releases/latest/download/JhatpatCompare-Client-arm64.apk';
const String kDefaultAdminApkUrl =
    'https://github.com/akashtyagi534-tech/JhatpatCompare-APK/releases/latest/download/JhatpatAdmin-Panel-arm64.apk';

const String kDefaultLiveAdmobAppId =
    'ca-app-pub-8854269216923512~1132551909';
const String kDefaultLiveBannerAdUnitId =
    'ca-app-pub-8854269216923512/2521655195';
const String kDefaultLiveInterstitialAdUnitId =
    'ca-app-pub-8854269216923512/2653196333';
const String kDefaultLiveAppOpenAdUnitId =
    'ca-app-pub-8854269216923512/3451593487';

// Official Google Android Test Ad Unit IDs (automatic fallback on Error Code 3 / No-Fill before Play Store listing)
const String kGoogleTestBannerAdUnitId =
    'ca-app-pub-3940256099942544/6300978111';
const String kGoogleTestInterstitialAdUnitId =
    'ca-app-pub-3940256099942544/1033173712';
const String kGoogleTestAppOpenAdUnitId =
    'ca-app-pub-3940256099942544/9257395921';

class AdMobStatusLogger {
  AdMobStatusLogger._();
  static bool _sdkInitialized = false;
  static bool get initialized => _sdkInitialized;
  static Future<void>? _initFuture;
  static final List<String> logs = <String>[];
  static String bannerStatus = 'Pending initialization';
  static String interstitialStatus = 'Pending initialization';
  static String appOpenStatus = 'Pending initialization';

  static void log(String message) {
    final ts = DateTime.now().toIso8601String().substring(11, 19);
    final entry = '[$ts] $message';
    logs.insert(0, entry);
    if (logs.length > 40) {
      logs.removeLast();
    }
    debugPrint('[JhatpatAdMob] $entry');
  }

  static Future<void> ensureInitialized() {
    if (_sdkInitialized) return Future.value();
    _initFuture ??= _doInitialize();
    return _initFuture!;
  }

  static Future<void> _doInitialize() async {
    try {
      await MobileAds.instance
          .initialize()
          .timeout(const Duration(seconds: 4));
      await MobileAds.instance.updateRequestConfiguration(
        RequestConfiguration(
          testDeviceIds: const <String>['EMULATOR', 'TEST_DEVICE_ID'],
        ),
      );
      _sdkInitialized = true;
      log('Google MobileAds SDK initialized & testDeviceIds registered.');
    } catch (e) {
      log('MobileAds initialize warning: $e');
    }
  }
}

const Map<String, String> kLiveNoCacheHeaders = {
  'Cache-Control': 'no-cache, no-store, must-revalidate',
  'Pragma': 'no-cache',
};

Future<http.Response> liveApiGet(
  String path, {
  Map<String, String>? query,
  Map<String, String>? headers,
  Duration timeout = const Duration(seconds: 10),
}) {
  final params = <String, String>{
    ...?query,
    '_ts': DateTime.now().millisecondsSinceEpoch.toString(),
  };
  final uri = Uri.parse('$kBaseUrl$path').replace(queryParameters: params);
  final mergedHeaders = <String, String>{
    ...kLiveNoCacheHeaders,
    ...?headers,
  };
  return http.get(uri, headers: mergedHeaders).timeout(timeout);
}

bool isVersionOlder(String current, String latest) {
  List<int> parseSemVer(String raw) {
    final cleaned = raw.trim().split('+').first.split('-').first;
    final parts = cleaned.split('.');
    return List<int>.generate(
      3,
      (i) => i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
    );
  }

  final cur = parseSemVer(current);
  final lat = parseSemVer(latest);
  for (int i = 0; i < 3; i++) {
    if (cur[i] < lat[i]) return true;
    if (cur[i] > lat[i]) return false;
  }
  return false;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AdMobStatusLogger.ensureInitialized();
  runApp(const JhatpatCompareApp());
}

Color parseHexColor(String? hex, {Color fallback = const Color(0xFF059669)}) {
  if (hex == null || hex.isEmpty) return fallback;
  final clean = hex.replaceFirst('#', '');
  if (clean.length != 6) return fallback;
  final parsed = int.tryParse('FF$clean', radix: 16);
  return parsed != null ? Color(parsed) : fallback;
}

class JhatpatOtaUpdater {
  JhatpatOtaUpdater._();
  static const MethodChannel _channel = MethodChannel('com.jhatpatcompare/updater');

  static Future<void> runUpdateFlow(
    BuildContext context, {
    required String latestVersion,
    required bool forceUpdate,
    required String playStoreUrl,
    required String apkUrl,
  }) async {
    // 1) Try native Google Play Store In-App Update first
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability == UpdateAvailability.updateAvailable) {
        if (forceUpdate && info.immediateUpdateAllowed) {
          await InAppUpdate.performImmediateUpdate();
          return;
        } else if (info.flexibleUpdateAllowed) {
          final res = await InAppUpdate.startFlexibleUpdate();
          if (res == AppUpdateResult.success) {
            await InAppUpdate.completeFlexibleUpdate();
            return;
          }
        }
      }
    } catch (_) {}

    // 2) Direct APK In-App Download & Native Android Package Installer
    final targetApkUrl = apkUrl.trim().isNotEmpty
        ? apkUrl.trim()
        : (kAppMode == 'admin' ? kDefaultAdminApkUrl : kDefaultClientApkUrl);
    if (!context.mounted) return;
    if (Platform.isAndroid && (targetApkUrl.startsWith('http://') || targetApkUrl.startsWith('https://'))) {
      final ok = await _downloadAndInstallApk(context, targetApkUrl, latestVersion);
      if (ok) return;
    }

    // 3) External browser fallback
    final fallbackUrl = targetApkUrl.startsWith('http') ? targetApkUrl : playStoreUrl;
    final uri = Uri.tryParse(fallbackUrl);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  static Future<bool> _downloadAndInstallApk(
    BuildContext context,
    String apkUrl,
    String latestVersion,
  ) async {
    String? apkPath;
    try {
      apkPath = await _channel.invokeMethod<String>('getUpdateApkPath');
    } catch (_) {
      return false;
    }
    if (apkPath == null || apkPath.isEmpty || !context.mounted) return false;

    final progressNotifier = ValueNotifier<double>(0.0);
    final statusNotifier = ValueNotifier<String>('Connecting to update server...');
    bool cancelled = false;
    final client = http.Client();
    IOSink? sink;
    bool dialogOpen = true;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              const Icon(Icons.downloading_rounded, color: Color(0xFF059669)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Updating to v$latestVersion',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          content: ValueListenableBuilder<double>(
            valueListenable: progressNotifier,
            builder: (_, val, __) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(
                  value: val > 0 ? val : null,
                  color: const Color(0xFF059669),
                  backgroundColor: const Color(0xFFE2E8F0),
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<String>(
                  valueListenable: statusNotifier,
                  builder: (_, msg, __) => Text(
                    msg,
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                cancelled = true;
                client.close();
                if (dialogOpen && ctx.mounted) {
                  dialogOpen = false;
                  Navigator.of(ctx).pop();
                }
              },
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    ).then((_) => dialogOpen = false);

    try {
      final req = http.Request('GET', Uri.parse(apkUrl));
      final resp = await client.send(req).timeout(const Duration(seconds: 25));
      if (resp.statusCode != 200) {
        throw Exception('HTTP ${resp.statusCode}');
      }
      final contentLen = resp.contentLength ?? 0;
      final outFile = File(apkPath);
      if (await outFile.exists()) {
        await outFile.delete();
      }
      sink = outFile.openWrite();
      int received = 0;
      await for (final chunk in resp.stream) {
        if (cancelled) break;
        sink.add(chunk);
        received += chunk.length;
        if (contentLen > 0) {
          final pct = (received / contentLen).clamp(0.0, 1.0);
          progressNotifier.value = pct;
          final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
          final mbTotal = (contentLen / (1024 * 1024)).toStringAsFixed(1);
          statusNotifier.value = 'Downloading APK... ${(pct * 100).round()}% ($mbDone / $mbTotal MB)';
        } else {
          final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
          statusNotifier.value = 'Downloading APK... $mbDone MB';
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      client.close();

      if (dialogOpen && context.mounted) {
        dialogOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (cancelled || received < 200000) {
        return cancelled;
      }

      final installStatus = await _channel.invokeMethod<String>('installApk', {'path': apkPath});
      if (installStatus == 'NEEDS_PERMISSION' && context.mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Allow App Installs', style: TextStyle(fontWeight: FontWeight.w800)),
            content: const Text(
              'Please allow "Install unknown apps" for JhatpatCompare in Android Settings, then tap Install Now.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Later')),
              FilledButton(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  await _channel.invokeMethod<String>('installApk', {'path': apkPath});
                },
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                child: const Text('Install Now'),
              ),
            ],
          ),
        );
      }
      return true;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      client.close();
      if (dialogOpen && context.mounted) {
        dialogOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
      return false;
    } finally {
      progressNotifier.dispose();
      statusNotifier.dispose();
    }
  }
}

// ---------------------------------------------------------------------------
// LIVE ADMOB APP OPEN AD MANAGER (After 2.5s Splash + 4-Hour Resume Cooldown)
// ---------------------------------------------------------------------------
class JhatpatAppOpenAdManager {
  JhatpatAppOpenAdManager._();
  static final JhatpatAppOpenAdManager instance = JhatpatAppOpenAdManager._();

  static const String _kLastShownPrefKey = 'jhatpat_last_app_open_ms';
  static const Duration _kMaxAdAge = Duration(hours: 4);

  AppOpenAd? _appOpenAd;
  DateTime? _loadedAt;
  bool _isLoading = false;
  bool _isShowing = false;
  bool _adsEnabled = true;
  String _adUnitId = kDefaultLiveAppOpenAdUnitId;
  int _cooldownHours = 4;

  void updateSettings(Map<String, dynamic> settings) {
    final enabled = (settings['enable_ads'] ?? settings['ads_enabled'] ?? true) == true;
    final configured = (settings['admob_app_open_id'] ?? '').toString().trim();
    final nextUnitId = configured.isNotEmpty ? configured : kDefaultLiveAppOpenAdUnitId;
    final hours = ((settings['app_open_cooldown_hours'] ?? 4) as num).toInt();

    final unitChanged = nextUnitId != _adUnitId;
    _adsEnabled = enabled;
    _adUnitId = nextUnitId;
    _cooldownHours = hours > 0 ? hours : 4;

    if (!_adsEnabled) {
      _appOpenAd?.dispose();
      _appOpenAd = null;
      _loadedAt = null;
      AdMobStatusLogger.appOpenStatus = 'Disabled by Admin';
      return;
    }

    if (unitChanged) {
      _appOpenAd?.dispose();
      _appOpenAd = null;
      _loadedAt = null;
    }

    if (_appOpenAd == null && !_isLoading) {
      _loadAd();
    }
  }

  Future<void> preload() async {
    await AdMobStatusLogger.ensureInitialized();
    try {
      http.Response res = await liveApiGet('/api/settings', timeout: const Duration(seconds: 6));
      if (res.statusCode != 200) {
        res = await liveApiGet('/api/ads/config', timeout: const Duration(seconds: 6));
      }
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        updateSettings(decoded);
        return;
      }
    } catch (_) {}
    if (_adsEnabled && _appOpenAd == null && !_isLoading) {
      _loadAd();
    }
  }

  Future<void> _loadAd({bool useTestFallback = false}) async {
    if (!_adsEnabled || (_isLoading && !useTestFallback)) return;
    _isLoading = true;
    await AdMobStatusLogger.ensureInitialized();
    final activeUnit = useTestFallback ? kGoogleTestAppOpenAdUnitId : _adUnitId;
    try {
      AppOpenAd.load(
        adUnitId: activeUnit,
        request: const AdRequest(),
        adLoadCallback: AppOpenAdLoadCallback(
          onAdLoaded: (AppOpenAd ad) {
            _isLoading = false;
            _appOpenAd?.dispose();
            _appOpenAd = ad;
            _loadedAt = DateTime.now();
            AdMobStatusLogger.appOpenStatus =
                useTestFallback ? 'Loaded (Test Fallback)' : 'Loaded (Live)';
            AdMobStatusLogger.log('AppOpenAd loaded (${AdMobStatusLogger.appOpenStatus})');
          },
          onAdFailedToLoad: (LoadAdError err) {
            AdMobStatusLogger.log(
              'AppOpenAd failed (${err.code}: ${err.message}) on $activeUnit',
            );
            if (!useTestFallback && activeUnit != kGoogleTestAppOpenAdUnitId) {
              AdMobStatusLogger.appOpenStatus =
                  'Live code ${err.code} -> retrying Test AppOpenAd';
              _loadAd(useTestFallback: true);
              return;
            }
            _isLoading = false;
            _appOpenAd = null;
            _loadedAt = null;
            AdMobStatusLogger.appOpenStatus = 'No Fill (${err.code})';
          },
        ),
      );
    } catch (e) {
      _isLoading = false;
      _appOpenAd = null;
      _loadedAt = null;
      AdMobStatusLogger.log('AppOpenAd exception: $e');
    }
  }

  bool get _hasFreshAd {
    if (_appOpenAd == null || _loadedAt == null) return false;
    return DateTime.now().difference(_loadedAt!) < _kMaxAdAge;
  }

  Future<void> showAfterSplashIfReady() async {
    if (!_adsEnabled || _isShowing) return;
    if (!_hasFreshAd) {
      _appOpenAd?.dispose();
      _appOpenAd = null;
      _loadAd();
      return;
    }
    await _presentAd();
  }

  Future<void> showOnResumeIfEligible() async {
    if (!_adsEnabled || _isShowing) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastMs = prefs.getInt(_kLastShownPrefKey) ?? 0;
      final cooldownMs = _cooldownHours * 60 * 60 * 1000;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (lastMs > 0 && (nowMs - lastMs) < cooldownMs) {
        return;
      }
    } catch (_) {}

    if (!_hasFreshAd) {
      _appOpenAd?.dispose();
      _appOpenAd = null;
      _loadAd();
      return;
    }
    await _presentAd();
  }

  Future<void> _presentAd() async {
    final ad = _appOpenAd;
    if (ad == null || _isShowing) return;
    _isShowing = true;
    _appOpenAd = null;
    _loadedAt = null;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kLastShownPrefKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (AppOpenAd dismissed) {
        _isShowing = false;
        dismissed.dispose();
        _loadAd();
      },
      onAdFailedToShowFullScreenContent: (AppOpenAd failed, AdError _) {
        _isShowing = false;
        failed.dispose();
        _loadAd();
      },
    );

    try {
      ad.show();
    } catch (_) {
      _isShowing = false;
      ad.dispose();
      _loadAd();
    }
  }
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
      home: const JhatpatSplashScreen(),
    );
  }
}

// ---------------------------------------------------------------------------
// PREMIUM 2.5-SECOND ANIMATED LAUNCH SPLASH SCREEN
// ---------------------------------------------------------------------------
class JhatpatSplashScreen extends StatefulWidget {
  const JhatpatSplashScreen({super.key});

  @override
  State<JhatpatSplashScreen> createState() => _JhatpatSplashScreenState();
}

class _JhatpatSplashScreenState extends State<JhatpatSplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnim;
  late final Animation<double> _fadeAnim;
  late final Animation<Offset> _slideAnim;
  Timer? _navTimer;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
      ),
    );
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );
    _scaleAnim = Tween<double>(begin: 0.72, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutBack),
    );
    _fadeAnim = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.8, curve: Curves.easeOut),
    );
    _slideAnim = Tween<Offset>(
      begin: const Offset(0, 0.18),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    );

    _controller.forward();
    JhatpatAppOpenAdManager.instance.preload();
    _navTimer = Timer(const Duration(milliseconds: 2500), () {
      if (!mounted) return;
      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.dark,
        ),
      );
      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 420),
          pageBuilder: (_, __, ___) =>
              kAppMode == 'admin' ? const AdminAppShellScreen() : const MainHomeScreen(),
          transitionsBuilder: (_, animation, __, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      );
      if (kAppMode != 'admin') {
        Future.delayed(const Duration(milliseconds: 220), () {
          JhatpatAppOpenAdManager.instance.showAfterSplashIfReady();
        });
      }
    });
  }

  @override
  void dispose() {
    _navTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF024126),
              Color(0xFF05633B),
              Color(0xFF0B7C4B),
            ],
          ),
        ),
        child: Stack(
          children: [
            // Subtle glowing lightning background accent patterns
            Positioned.fill(
              child: CustomPaint(painter: _SplashLightningPainter()),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
                child: Column(
                  children: [
                    const Spacer(flex: 3),
                    FadeTransition(
                      opacity: _fadeAnim,
                      child: ScaleTransition(
                        scale: _scaleAnim,
                        child: Container(
                          width: 146,
                          height: 146,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(32),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF84FF2E).withOpacity(0.28),
                                blurRadius: 38,
                                spreadRadius: 4,
                              ),
                              BoxShadow(
                                color: Colors.black.withOpacity(0.35),
                                blurRadius: 24,
                                offset: const Offset(0, 12),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(32),
                            child: Image.asset(
                              'assets/logo.png',
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),
                    FadeTransition(
                      opacity: _fadeAnim,
                      child: SlideTransition(
                        position: _slideAnim,
                        child: Column(
                          children: [
                            ShaderMask(
                              shaderCallback: (bounds) => const LinearGradient(
                                colors: [
                                  Color(0xFFFFFFFF),
                                  Color(0xFFFFF3B0),
                                  Color(0xFFFACC15),
                                ],
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                              ).createShader(bounds),
                              child: const Text(
                                'JHATPAT COMPARE',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 27,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.8,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              "India's Fastest Smart Compare App ⚡",
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFD1FAE5),
                                letterSpacing: 0.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(flex: 3),
                    FadeTransition(
                      opacity: _fadeAnim,
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.6,
                              valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFFDE047)),
                              backgroundColor: Color(0x33FFFFFF),
                            ),
                          ),
                          SizedBox(height: 14),
                          Text(
                            'Designed with Speed 🚀',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFA7F3D0),
                              letterSpacing: 0.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SplashLightningPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final glowPaint = Paint()
      ..color = const Color(0xFFBEF264).withOpacity(0.07)
      ..style = PaintingStyle.fill;

    canvas.drawCircle(Offset(size.width * 0.5, size.height * 0.42), size.width * 0.42, glowPaint);

    final boltPaint = Paint()
      ..color = const Color(0xFFD9F99D).withOpacity(0.09)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeJoin = StrokeJoin.round;

    Path makeBolt(double cx, double cy, double s) {
      return Path()
        ..moveTo(cx + 0.12 * s, cy - 0.5 * s)
        ..lineTo(cx - 0.32 * s, cy + 0.05 * s)
        ..lineTo(cx + 0.02 * s, cy + 0.05 * s)
        ..lineTo(cx - 0.14 * s, cy + 0.52 * s)
        ..lineTo(cx + 0.34 * s, cy - 0.06 * s)
        ..lineTo(cx + 0.0 * s, cy - 0.06 * s)
        ..close();
    }

    canvas.drawPath(makeBolt(size.width * 0.16, size.height * 0.22, 68), boltPaint);
    canvas.drawPath(makeBolt(size.width * 0.85, size.height * 0.26, 84), boltPaint);
    canvas.drawPath(makeBolt(size.width * 0.82, size.height * 0.76, 62), boltPaint);
    canvas.drawPath(makeBolt(size.width * 0.18, size.height * 0.72, 54), boltPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class AdminAppShellScreen extends StatefulWidget {
  const AdminAppShellScreen({super.key});

  @override
  State<AdminAppShellScreen> createState() => _AdminAppShellScreenState();
}

class _AdminAppShellScreenState extends State<AdminAppShellScreen> {
  @override
  void initState() {
    super.initState();
    JhatpatNotificationService.instance.init(
      baseUrl: kBaseUrl,
      deviceId: 'JHP_ADMIN_PANEL',
      onUpdateNotificationTap: _checkAdminAppUpdate,
    );
    _checkAdminAppUpdate();
  }

  Future<void> _checkAdminAppUpdate() async {
    try {
      final res = await liveApiGet(
        '/api/app/version',
        query: {'app_mode': 'admin'},
        timeout: const Duration(seconds: 8),
      );
      if (res.statusCode != 200 || !mounted) return;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final latestVer = (data['latest_app_version'] ?? '').toString().trim();
      final force = data['force_update'] == true;
      final apkUrl = (data['apk_download_url'] ?? kDefaultAdminApkUrl).toString().trim();
      final playUrl = (data['play_store_url'] ?? kDefaultPlayStoreUrl).toString().trim();
      final msg = (data['update_message'] ?? 'A new version of Jhatpat Admin is available.').toString().trim();
      if (latestVer.isNotEmpty && isVersionOlder(kCurrentAppVersion, latestVer) && mounted) {
        await JhatpatNotificationService.instance.showAppUpdateNotification(
          latestVersion: latestVer,
          message: msg,
        );
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          barrierDismissible: !force,
          builder: (ctx) => AlertDialog(
            title: const Text('Jhatpat Admin Update Available', style: TextStyle(fontWeight: FontWeight.w800)),
            content: Text('Installed v$kCurrentAppVersion → Latest v$latestVer\n\n$msg'),
            actions: [
              if (!force) TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Later')),
              FilledButton(
                onPressed: () async {
                  if (!force && ctx.mounted) Navigator.of(ctx).pop();
                  await JhatpatOtaUpdater.runUpdateFlow(
                    context,
                    latestVersion: latestVer,
                    forceUpdate: force,
                    playStoreUrl: playUrl,
                    apkUrl: apkUrl,
                  );
                },
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                child: const Text('Update Now'),
              ),
            ],
          ),
        );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return AdminPanelTab(onConfigUpdated: () async {});
  }
}

class MainHomeScreen extends StatefulWidget {
  const MainHomeScreen({super.key});

  @override
  State<MainHomeScreen> createState() => _MainHomeScreenState();
}

class _MainHomeScreenState extends State<MainHomeScreen> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  String _deviceId = '';
  bool _isHindi = false;
  String? _authToken;
  Map<String, dynamic>? _authUser;
  String _preferredStore = 'Auto';
  String _pincode = '482001';
  int _cachedTotalSaved = 0;
  bool _initialAuthPromptShown = false;
  List<Map<String, dynamic>> _basketItems = [];
  List<Map<String, dynamic>> _wishlist = [];
  int _unreadDealsCount = 0;
  Map<String, dynamic> _appConfig = {};
  Map<String, dynamic> _adsConfig = {
    'enable_ads': true,
    'ads_enabled': true,
    'admob_app_id': kDefaultLiveAdmobAppId,
    'admob_banner_id': kDefaultLiveBannerAdUnitId,
    'admob_interstitial_id': kDefaultLiveInterstitialAdUnitId,
    'admob_app_open_id': kDefaultLiveAppOpenAdUnitId,
    'interstitial_search_interval': 3,
    'show_ad_before_voucher': true,
    'show_ad_before_share': true,
    'app_open_cooldown_hours': 4,
  };
  Map<String, dynamic> _walletData = {};
  BannerAd? _bannerAd;
  bool _bannerLoaded = false;
  String _loadedBannerUnitId = '';
  InterstitialAd? _interstitialAd;
  bool _isLoadingAd = false;
  int _searchCount = 0;
  int _liveSyncTick = 0;
  bool _checkingUpdate = false;
  bool _updateDialogOpen = false;
  String _dismissedUpdateVersion = '';
  bool _dismissedBannerForSession = false;
  String? _availableUpdateVersion;
  String _availableUpdateMessage = '';
  String _availableApkUrl = '';
  String _availablePlayStoreUrl = kDefaultPlayStoreUrl;
  bool _availableForceUpdate = false;
  Timer? _updatePollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initZeroLoginSession();
    _updatePollTimer = Timer.periodic(const Duration(minutes: 30), (_) {
      _checkForAppUpdates();
    });
  }

  @override
  void dispose() {
    _updatePollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _bannerAd?.dispose();
    _interstitialAd?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncLiveBackendState();
      JhatpatAppOpenAdManager.instance.showOnResumeIfEligible();
    }
  }

  Future<void> _syncLiveBackendState() async {
    await Future.wait([
      _refreshAppConfig(),
      _refreshAdsConfig(),
      _refreshWallet(),
      _fetchUnreadDealsCount(),
    ]);
    if (mounted) {
      setState(() => _liveSyncTick += 1);
    }
    await _checkForAppUpdates();
  }

  Future<void> _initZeroLoginSession() async {
    final prefs = await SharedPreferences.getInstance();
    String? savedId = prefs.getString('jhatpat_device_id');
    if (savedId == null || savedId.isEmpty) {
      savedId = 'JHP${100000 + Random().nextInt(900000)}';
      await prefs.setString('jhatpat_device_id', savedId);
    }
    final savedPin = prefs.getString('jhatpat_pincode');
    final savedLang = prefs.getBool('jhatpat_is_hindi') ?? false;
    final savedPrefStore = prefs.getString('jhatpat_preferred_store') ?? 'Auto';
    final savedTotalSaved = prefs.getInt('jhatpat_total_saved') ?? 0;
    final savedToken = prefs.getString('jhatpat_auth_token');
    final savedWishlistRaw = prefs.getString('jhatpat_wishlist');
    List<Map<String, dynamic>> parsedWishlist = [];
    if (savedWishlistRaw != null && savedWishlistRaw.isNotEmpty) {
      try {
        parsedWishlist = (jsonDecode(savedWishlistRaw) as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _deviceId = savedId!;
      _isHindi = savedLang;
      _preferredStore = savedPrefStore.isNotEmpty ? savedPrefStore : 'Auto';
      _cachedTotalSaved = savedTotalSaved;
      if (savedPin != null && RegExp(r'^\d{6}$').hasMatch(savedPin)) {
        _pincode = savedPin;
      }
      _authToken = (savedToken != null && savedToken.isNotEmpty) ? savedToken : null;
      _wishlist = parsedWishlist;
    });

    JhatpatNotificationService.instance.init(
      baseUrl: kBaseUrl,
      deviceId: savedId,
      pincode: _pincode,
      onUpdateNotificationTap: () {
        _checkForAppUpdates(userInitiated: true);
      },
    );

    if (_authToken != null) {
      await _restoreAuthSession(_authToken!);
    }

    // Show optional Login / Create Account screen right after Splash if not signed in
    if (mounted && _authToken == null && !_initialAuthPromptShown) {
      _initialAuthPromptShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _authToken == null) {
          _openCloudAuth();
        }
      });
    }

    await Future.wait([
      _refreshAppConfig(),
      _refreshAdsConfig(),
      _fetchUnreadDealsCount(),
    ]);
    _syncBannerAd();
    _loadInterstitialAd();
    await _refreshWallet();
    await _checkForAppUpdates();
  }

  Future<void> _restoreAuthSession(String token) async {
    try {
      final res = await http.get(
        Uri.parse('$kBaseUrl/api/auth/me'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final user = data['user'] != null ? Map<String, dynamic>.from(data['user'] as Map) : null;
        if (user != null) {
          final serverPref = (user['preferred_store'] ?? '').toString().trim();
          setState(() {
            _authUser = user;
            if (serverPref.isNotEmpty) _preferredStore = serverPref;
          });
        }
      } else if (res.statusCode == 401) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('jhatpat_auth_token');
        if (mounted) {
          setState(() {
            _authToken = null;
            _authUser = null;
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _fetchUnreadDealsCount() async {
    try {
      final res = await liveApiGet('/api/notifications', timeout: const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final list = (data['notifications'] as List<dynamic>? ?? []);
        setState(() => _unreadDealsCount = list.length);
      }
    } catch (_) {}
  }

  Future<void> _toggleLanguage() async {
    final next = !_isHindi;
    setState(() => _isHindi = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('jhatpat_is_hindi', next);
  }

  Future<void> _setPreferredStore(String store, {bool syncServer = true}) async {
    final normalized = store.trim().isEmpty ? 'Auto' : store.trim();
    setState(() => _preferredStore = normalized);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('jhatpat_preferred_store', normalized);
    if (syncServer) {
      try {
        await http.post(
          Uri.parse('$kBaseUrl/api/auth/preferred-store'),
          headers: {
            'Content-Type': 'application/json',
            if (_authToken != null) 'Authorization': 'Bearer $_authToken',
          },
          body: jsonEncode({
            'device_id': _deviceId,
            'preferred_store': normalized == 'Auto' ? '' : normalized,
          }),
        ).timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
  }

  Future<void> _trackSavingAndLearnStore(num saveAmount, String storeName) async {
    if (storeName.trim().isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final countsRaw = prefs.getString('jhatpat_store_clicks');
        final counts = countsRaw != null
            ? Map<String, dynamic>.from(jsonDecode(countsRaw) as Map)
            : <String, dynamic>{};
        counts[storeName] = ((counts[storeName] ?? 0) as num).toInt() + 1;
        await prefs.setString('jhatpat_store_clicks', jsonEncode(counts));
        if (_preferredStore == 'Auto' && ((counts[storeName] as num).toInt() >= 2)) {
          _setPreferredStore(storeName);
        }
      } catch (_) {}
    }
    if (saveAmount <= 0 || _deviceId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final nextLocalSaved = _cachedTotalSaved + saveAmount.round();
      await prefs.setInt('jhatpat_total_saved', nextLocalSaved);
      if (mounted) {
        setState(() => _cachedTotalSaved = nextLocalSaved);
      }
    } catch (_) {}
    try {
      await http.post(
        Uri.parse('$kBaseUrl/api/wallet/track-saving'),
        headers: {
          'Content-Type': 'application/json',
          if (_authToken != null) 'Authorization': 'Bearer $_authToken',
        },
        body: jsonEncode({
          'device_id': _deviceId,
          'saved_amount': saveAmount.round(),
          'platform': storeName,
        }),
      ).timeout(const Duration(seconds: 8));
      await _refreshWallet();
    } catch (_) {}
  }

  Future<void> _toggleWishlistItem(Map<String, dynamic> item) async {
    final name = (item['product_name'] ?? '').toString().trim();
    if (name.isEmpty) return;
    final next = _wishlist.map((e) => Map<String, dynamic>.from(e)).toList();
    final idx = next.indexWhere((e) => (e['product_name'] ?? '').toString().toLowerCase() == name.toLowerCase());
    if (idx >= 0) {
      next.removeAt(idx);
    } else {
      next.insert(0, {
        'product_name': name,
        'query': name,
        'saved_price': item['selling_price'] ?? 0,
        'platform': item['platform'] ?? '',
        'image_url': item['canonical_image_url'] ?? item['image_url'] ?? '',
      });
    }
    setState(() => _wishlist = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('jhatpat_wishlist', jsonEncode(next));
  }

  Future<void> _openCloudAuth() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CloudAuthScreen(
          baseUrl: kBaseUrl,
          deviceId: _deviceId,
          preferredStore: _preferredStore,
          isHindi: _isHindi,
          onAuthenticated: (token, user) async {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('jhatpat_auth_token', token);
            final serverPref = (user['preferred_store'] ?? '').toString().trim();
            if (mounted) {
              setState(() {
                _authToken = token;
                _authUser = user;
                if (serverPref.isNotEmpty) _preferredStore = serverPref;
              });
            }
            await _refreshWallet();
          },
        ),
      ),
    );
  }

  Future<void> _logoutCloudAuth() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('jhatpat_auth_token');
    if (mounted) {
      setState(() {
        _authToken = null;
        _authUser = null;
      });
    }
    await _refreshWallet();
  }

  void _openAdminScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AdminPanelTab(
          onConfigUpdated: () async {
            await Future.wait([
              _refreshAppConfig(),
              _refreshAdsConfig(),
              _refreshWallet(),
              _fetchUnreadDealsCount(),
            ]);
            if (mounted) {
              setState(() => _liveSyncTick += 1);
            }
          },
        ),
      ),
    );
  }

  Future<void> _refreshAppConfig() async {
    try {
      final res = await liveApiGet('/api/config', timeout: const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        setState(() {
          _appConfig = jsonDecode(res.body) as Map<String, dynamic>;
        });
      }
    } catch (_) {}
  }

  Future<void> _refreshAdsConfig() async {
    try {
      http.Response res = await liveApiGet('/api/settings', timeout: const Duration(seconds: 8));
      if (res.statusCode != 200) {
        res = await liveApiGet('/api/ads/config', timeout: const Duration(seconds: 8));
      }
      if (res.statusCode == 200 && mounted) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _adsConfig = decoded;
        });
        JhatpatAppOpenAdManager.instance.updateSettings(decoded);
        _syncBannerAd();
        if (!_adsEnabled) {
          _interstitialAd?.dispose();
          _interstitialAd = null;
        } else {
          _loadInterstitialAd();
        }
      }
    } catch (_) {}
  }

  Future<void> _syncBannerAd({bool useTestFallback = false}) async {
    if (!_adsEnabled) {
      _bannerAd?.dispose();
      _bannerAd = null;
      _loadedBannerUnitId = '';
      AdMobStatusLogger.bannerStatus = 'Disabled by Admin';
      if (mounted && _bannerLoaded) {
        setState(() => _bannerLoaded = false);
      }
      return;
    }

    await AdMobStatusLogger.ensureInitialized();
    final configured = (_adsConfig['admob_banner_id'] ?? _appConfig['admob_banner_id'] ?? '')
        .toString()
        .trim();
    final primaryUnitId = configured.isNotEmpty ? configured : kDefaultLiveBannerAdUnitId;
    final unitId = useTestFallback ? kGoogleTestBannerAdUnitId : primaryUnitId;
    if (!useTestFallback && _bannerAd != null && _loadedBannerUnitId == unitId && _bannerLoaded) {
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
            AdMobStatusLogger.bannerStatus =
                useTestFallback ? 'Loaded (Test Fallback)' : 'Loaded (Live)';
            AdMobStatusLogger.log('BannerAd loaded (${AdMobStatusLogger.bannerStatus})');
            setState(() {
              _bannerAd = loadedAd as BannerAd;
              _bannerLoaded = true;
            });
          },
          onAdFailedToLoad: (Ad failedAd, LoadAdError err) {
            failedAd.dispose();
            AdMobStatusLogger.log(
              'BannerAd failed (${err.code}: ${err.message}) on $unitId',
            );
            if (!useTestFallback && unitId != kGoogleTestBannerAdUnitId) {
              AdMobStatusLogger.bannerStatus =
                  'Live code ${err.code} -> retrying Test Banner';
              _syncBannerAd(useTestFallback: true);
              return;
            }
            AdMobStatusLogger.bannerStatus = 'House Promo Fallback (code ${err.code})';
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
    } catch (e) {
      _bannerAd = null;
      _bannerLoaded = false;
      AdMobStatusLogger.log('BannerAd exception: $e');
    }
  }

  Future<void> _checkForAppUpdates({bool userInitiated = false}) async {
    if (_checkingUpdate || !mounted) return;
    _checkingUpdate = true;
    try {
      String latestVersion = kCurrentAppVersion;
      bool forceUpdate = false;
      String playStoreUrl = kDefaultPlayStoreUrl;
      String apkDownloadUrl = kAppMode == 'admin' ? kDefaultAdminApkUrl : kDefaultClientApkUrl;
      String updateMessage =
          'A new version of JhatpatCompare is available with faster price sync and better deals.';

      try {
        final res = await liveApiGet(
          '/api/app/version',
          query: {'app_mode': kAppMode},
          timeout: const Duration(seconds: 8),
        );
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final remoteVer = (data['latest_app_version'] ?? '').toString().trim();
          if (remoteVer.isNotEmpty) latestVersion = remoteVer;
          forceUpdate = data['force_update'] == true;
          final remoteUrl = (data['play_store_url'] ?? '').toString().trim();
          if (remoteUrl.startsWith('http://') || remoteUrl.startsWith('https://')) {
            playStoreUrl = remoteUrl;
          }
          final remoteApk = (data['apk_download_url'] ?? '').toString().trim();
          if (remoteApk.startsWith('http://') || remoteApk.startsWith('https://')) {
            apkDownloadUrl = remoteApk;
          }
          final remoteMsg = (data['update_message'] ?? '').toString().trim();
          if (remoteMsg.isNotEmpty) updateMessage = remoteMsg;
        }
      } catch (_) {}

      final hasBackendUpdate = isVersionOlder(kCurrentAppVersion, latestVersion);
      if (hasBackendUpdate && mounted) {
        setState(() {
          _availableUpdateVersion = latestVersion;
          _availableUpdateMessage = updateMessage;
          _availableApkUrl = apkDownloadUrl;
          _availablePlayStoreUrl = playStoreUrl;
          _availableForceUpdate = forceUpdate;
        });
        await JhatpatNotificationService.instance.showAppUpdateNotification(
          latestVersion: latestVersion,
          message: updateMessage,
        );
      } else if (mounted && _availableUpdateVersion != null) {
        setState(() {
          _availableUpdateVersion = null;
        });
      }

      // 1) Try native Google Play In-App Update (Immediate / Flexible)
      if (!hasBackendUpdate || userInitiated) {
        try {
          final info = await InAppUpdate.checkForUpdate();
          if (info.updateAvailability == UpdateAvailability.updateAvailable) {
            if (forceUpdate && info.immediateUpdateAllowed) {
              await InAppUpdate.performImmediateUpdate();
              return;
            } else if (info.flexibleUpdateAllowed) {
              final result = await InAppUpdate.startFlexibleUpdate();
              if (result == AppUpdateResult.success) {
                await InAppUpdate.completeFlexibleUpdate();
                return;
              }
            }
          }
        } catch (_) {
          // Sideloaded APK or non-Play install: gracefully fall back to backend version popup + OTA APK
        }
      }

      // 2) Backend / GitHub Release Version Control popup with Later or Update Now
      if (!mounted) return;
      if (hasBackendUpdate &&
          !_updateDialogOpen &&
          (userInitiated || forceUpdate || _dismissedUpdateVersion != latestVersion)) {
        await _showUpdateAvailableDialog(
          latestVersion: latestVersion,
          forceUpdate: forceUpdate,
          playStoreUrl: playStoreUrl,
          apkDownloadUrl: apkDownloadUrl,
          updateMessage: updateMessage,
        );
      } else if (userInitiated && !hasBackendUpdate && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('JhatpatCompare v$kCurrentAppVersion is already up to date!')),
        );
      }
    } finally {
      _checkingUpdate = false;
    }
  }

  Future<void> _showUpdateAvailableDialog({
    required String latestVersion,
    required bool forceUpdate,
    required String playStoreUrl,
    required String apkDownloadUrl,
    required String updateMessage,
  }) async {
    if (!mounted || _updateDialogOpen) return;
    _updateDialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: !forceUpdate,
        builder: (ctx) => PopScope(
          canPop: !forceUpdate,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD1FAE5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.system_update, color: Color(0xFF047857)),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'App Update Available',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Text(
                    'Installed v$kCurrentAppVersion  →  Latest v$latestVersion',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  updateMessage,
                  style: const TextStyle(fontSize: 13, color: Color(0xFF475569), height: 1.45),
                ),
                const SizedBox(height: 10),
                Text(
                  forceUpdate
                      ? 'This update is required to continue using JhatpatCompare.'
                      : 'Choose "Update Now" to install right away, or tap "Later" to update whenever you want.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: forceUpdate ? const Color(0xFFB45309) : const Color(0xFF047857),
                  ),
                ),
              ],
            ),
            actions: [
              if (!forceUpdate)
                TextButton(
                  onPressed: () {
                    setState(() => _dismissedUpdateVersion = latestVersion);
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('Later'),
                ),
              FilledButton.icon(
                onPressed: () async {
                  if (!forceUpdate && ctx.mounted) {
                    Navigator.of(ctx).pop();
                  }
                  await JhatpatOtaUpdater.runUpdateFlow(
                    context,
                    latestVersion: latestVersion,
                    forceUpdate: forceUpdate,
                    playStoreUrl: playStoreUrl,
                    apkUrl: apkDownloadUrl,
                  );
                },
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Update Now', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      );
    } finally {
      _updateDialogOpen = false;
    }
  }

  Future<Map<String, dynamic>?> _refreshWallet([String? applyCode]) async {
    if (_deviceId.isEmpty) return null;
    try {
      final res = await http
          .post(
            Uri.parse('$kBaseUrl/api/wallet/register'),
            headers: {
              if (_authToken != null && _authToken!.isNotEmpty)
                'Authorization': 'Bearer $_authToken',
            },
            body: {
              'device_id': _deviceId,
              if (applyCode != null && applyCode.trim().isNotEmpty)
                'apply_ref_code': applyCode.trim(),
            },
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final serverSaved = ((decoded['total_money_saved'] ?? 0) as num).round();
        if (serverSaved > _cachedTotalSaved) {
          _cachedTotalSaved = serverSaved;
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setInt('jhatpat_total_saved', serverSaved);
          } catch (_) {}
        }
        if (mounted) setState(() => _walletData = decoded);
        return decoded;
      }
    } catch (_) {}
    return null;
  }

  bool get _adsEnabled => (_adsConfig['enable_ads'] ?? _adsConfig['ads_enabled'] ?? true) == true;

  Future<void> _loadInterstitialAd({bool useTestFallback = false}) async {
    if (!_adsEnabled || (_isLoadingAd && !useTestFallback)) return;
    _isLoadingAd = true;
    await AdMobStatusLogger.ensureInitialized();
    final configured = (_adsConfig['admob_interstitial_id'] ?? _appConfig['admob_interstitial_id'] ?? '')
        .toString()
        .trim();
    final primaryUnitId =
        configured.isNotEmpty ? configured : kDefaultLiveInterstitialAdUnitId;
    final adUnitId =
        useTestFallback ? kGoogleTestInterstitialAdUnitId : primaryUnitId;

    try {
      InterstitialAd.load(
        adUnitId: adUnitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (InterstitialAd ad) {
            _isLoadingAd = false;
            _interstitialAd?.dispose();
            _interstitialAd = ad;
            AdMobStatusLogger.interstitialStatus =
                useTestFallback ? 'Loaded (Test Fallback)' : 'Loaded (Live)';
            AdMobStatusLogger.log(
              'InterstitialAd loaded (${AdMobStatusLogger.interstitialStatus})',
            );
          },
          onAdFailedToLoad: (LoadAdError err) {
            AdMobStatusLogger.log(
              'InterstitialAd failed (${err.code}: ${err.message}) on $adUnitId',
            );
            if (!useTestFallback && adUnitId != kGoogleTestInterstitialAdUnitId) {
              AdMobStatusLogger.interstitialStatus =
                  'Live code ${err.code} -> retrying Test Interstitial';
              _loadInterstitialAd(useTestFallback: true);
              return;
            }
            _isLoadingAd = false;
            _interstitialAd = null;
            AdMobStatusLogger.interstitialStatus = 'No Fill (${err.code})';
          },
        ),
      );
    } catch (e) {
      _isLoadingAd = false;
      _interstitialAd = null;
      AdMobStatusLogger.log('InterstitialAd exception: $e');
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
        headers: {
          if (_authToken != null && _authToken!.isNotEmpty)
            'Authorization': 'Bearer $_authToken',
        },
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
    final serverSaved = ((_walletData['total_money_saved'] ?? _authUser?['total_money_saved'] ?? 0) as num).round();
    final totalSaved = serverSaved > _cachedTotalSaved ? serverSaved : _cachedTotalSaved;
    final pages = [
      CompareHomeTab(
        adsConfig: _adsConfig,
        liveSyncTick: _liveSyncTick,
        deviceId: _deviceId,
        authToken: _authToken,
        authUser: _authUser,
        isHindi: _isHindi,
        preferredStore: _preferredStore,
        totalSaved: totalSaved,
        unreadDealsCount: _unreadDealsCount,
        wishlist: _wishlist,
        onToggleLanguage: _toggleLanguage,
        onPreferredStoreChanged: (s) => _setPreferredStore(s),
        onOpenAuth: _openCloudAuth,
        onOpenAdmin: _openAdminScreen,
        onSearchCompleted: _handleProductSearchCompleted,
        onPincodeChanged: (pin) async {
          setState(() => _pincode = pin);
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('jhatpat_pincode', pin);
        },
        onToggleWishlist: _toggleWishlistItem,
        onTrackSaving: _trackSavingAndLearnStore,
        onRewardClaimed: () => _refreshWallet(),
        availableUpdateVersion: _availableUpdateVersion,
        availableUpdateMessage: _availableUpdateMessage,
        dismissedUpdateBanner: _dismissedBannerForSession,
        onUpdateNow: () {
          if (_availableUpdateVersion != null) {
            _showUpdateAvailableDialog(
              latestVersion: _availableUpdateVersion!,
              forceUpdate: _availableForceUpdate,
              playStoreUrl: _availablePlayStoreUrl,
              apkDownloadUrl: _availableApkUrl,
              updateMessage: _availableUpdateMessage,
            );
          } else {
            _checkForAppUpdates(userInitiated: true);
          }
        },
        onDismissUpdateBanner: () => setState(() => _dismissedBannerForSession = true),
        onAddItemToBasket: (query) {
          final clean = query.trim();
          if (clean.isEmpty) return;
          final next = _basketItems.map((e) => Map<String, dynamic>.from(e)).toList();
          final idx = next.indexWhere((e) => (e['query'] ?? '').toString().toLowerCase() == clean.toLowerCase());
          if (idx >= 0) {
            next[idx]['qty'] = ((next[idx]['qty'] ?? 1) as num).toInt() + 1;
          } else {
            next.add({'query': clean, 'qty': 1});
          }
          setState(() {
            _basketItems = next;
          });
        },
        onSendItemsToBasket: (items) {
          setState(() {
            _basketItems = items;
            _selectedIndex = 1;
          });
        },
      ),
      SmartBasketTab(
        baseUrl: kBaseUrl,
        pincode: _pincode,
        isHindi: _isHindi,
        items: _basketItems,
        onItemsChanged: (next) => setState(() => _basketItems = next),
        onOpenCheckout: (title, url) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => InAppCheckoutScreen(title: title, url: url),
            ),
          );
        },
        onTrackSaving: _trackSavingAndLearnStore,
      ),
      VoucherStoreTab(
        liveSyncTick: _liveSyncTick,
        onBeforeVoucherOpen: _handleBeforeVoucherOpen,
      ),
      ReferralWalletTab(
        deviceId: _deviceId,
        authToken: _authToken,
        authUser: _authUser,
        isHindi: _isHindi,
        preferredStore: _preferredStore,
        wishlist: _wishlist,
        appConfig: _appConfig,
        walletData: _walletData,
        onShareAndEarn: _triggerShareWithInterstitialAd,
        onRefreshWallet: _refreshWallet,
        onOpenAuth: _openCloudAuth,
        onLogout: _logoutCloudAuth,
        onPreferredStoreChanged: (s) => _setPreferredStore(s),
        onOpenAdmin: _openAdminScreen,
        availableUpdateVersion: _availableUpdateVersion,
        onCheckForUpdates: () => _checkForAppUpdates(userInitiated: true),
      ),
    ];

    final bool showGlobalBanner =
        _adsEnabled && _bannerLoaded && _bannerAd != null;

    return Scaffold(
      body: IndexedStack(index: _selectedIndex, children: pages),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showGlobalBanner)
            Container(
              width: double.infinity,
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              padding: const EdgeInsets.symmetric(vertical: 4),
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
            )
          else if (_adsEnabled)
            InkWell(
              onTap: () => setState(() => _selectedIndex = 2),
              child: Container(
                width: double.infinity,
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF065F46), Color(0xFF047857)],
                  ),
                  border: Border(top: BorderSide(color: Color(0xFF10B981))),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFACC15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'AD',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _isHindi
                            ? '⚡ झटपट वाउचर स्टोर: Blinkit, Zepto और Swiggy गिफ्ट कार्ड्स पर तुरंत डिस्काउंट पाएं!'
                            : '⚡ Jhatpat Voucher Deals: Instant savings on Blinkit, Zepto & Swiggy Gift Cards!',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: Color(0xFFA7F3D0), size: 18),
                  ],
                ),
              ),
            ),
          NavigationBar(
            selectedIndex: _selectedIndex,
            backgroundColor: Colors.white,
            indicatorColor: const Color(0xFFD1FAE5),
            onDestinationSelected: (idx) => setState(() => _selectedIndex = idx),
            destinations: [
              NavigationDestination(
                icon: const Icon(Icons.home_outlined),
                selectedIcon: const Icon(Icons.home_rounded, color: Color(0xFF047857)),
                label: _isHindi ? 'होम' : 'Home',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: _basketItems.isNotEmpty,
                  label: Text('${_basketItems.length}'),
                  child: const Icon(Icons.shopping_basket_outlined),
                ),
                selectedIcon: const Icon(Icons.shopping_basket, color: Color(0xFF047857)),
                label: _isHindi ? 'बास्केट' : 'Smart Basket',
              ),
              NavigationDestination(
                icon: const Icon(Icons.card_giftcard_outlined),
                selectedIcon: const Icon(Icons.card_giftcard, color: Color(0xFF047857)),
                label: _isHindi ? 'वाउचर' : 'Vouchers',
              ),
              NavigationDestination(
                icon: const Icon(Icons.person_outline_rounded),
                selectedIcon: const Icon(Icons.person_rounded, color: Color(0xFF047857)),
                label: _isHindi ? 'बचत & प्रोफ़ाइल' : 'Profile',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// DEDICATED SINGLE-PRODUCT DIRECT MATCH & INSTANT BUY SCREEN
// (Eliminates 10-Item Store Search Grid Confusion — Shows ONLY That Exact Product & Rate)
// ---------------------------------------------------------------------------
class SingleProductDirectBuyScreen extends StatelessWidget {
  final Map<String, dynamic> item;
  final String canonicalImageUrl;
  final String pincode;
  final void Function(String title)? onAddToBasket;

  const SingleProductDirectBuyScreen({
    super.key,
    required this.item,
    required this.canonicalImageUrl,
    this.pincode = '482001',
    this.onAddToBasket,
  });

  void _proceedToStoreCheckout(BuildContext context) {
    final url = (item['affiliate_url'] ?? '').toString().trim();
    final platform = (item['platform'] ?? 'Store').toString();
    final prodTitle = (item['product_name'] ?? 'Product').toString();
    final packSize = (item['pack_size'] ?? '1 Pack').toString();
    final sellingNum = ((item['selling_price'] ?? 0) as num).round();
    final sellingPrice = sellingNum > 0 ? sellingNum.toString() : (item['selling_price'] ?? 0).toString();
    final mrp = (item['mrp'] ?? 0).toString();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => InAppCheckoutScreen(
          title: '$platform · ₹$sellingPrice ($packSize)',
          url: url,
          productTitle: prodTitle,
          packSize: packSize,
          matchedPrice: sellingPrice,
          mrpPrice: mrp,
          platform: platform,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final platform = (item['platform'] ?? 'Store').toString();
    final prodTitle = (item['product_name'] ?? 'Verified Single Product').toString();
    final rawPack = (item['pack_size'] ?? '').toString().trim();
    final packMatch = RegExp(
      r'\b(\d+(?:\.\d+)?\s*(?:kg|g|gm|ml|l|ltr|gb|tb|pcs|pc|pack|can|cans))\b',
      caseSensitive: false,
    ).firstMatch(prodTitle);
    final packSize = rawPack.isNotEmpty ? rawPack : (packMatch?.group(1) ?? '1 Unit');
    final sellingNum = ((item['selling_price'] ?? 0) as num).round();
    final mrpNum = ((item['mrp'] ?? sellingNum) as num).round();
    final saveNum = max(0, mrpNum - sellingNum);
    final savePct = mrpNum > 0 ? max(1, ((saveNum / mrpNum) * 100).round()) : 10;
    final eta = (item['delivery_time'] ?? '10–15 mins').toString();
    final imgUrl = canonicalImageUrl.isNotEmpty
        ? canonicalImageUrl
        : (item['canonical_image_url'] ?? item['image_url'] ?? '').toString();

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FA),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A1E3D),
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$platform · Direct Product Match',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white),
            ),
            const Text(
              'Only This Exact Product • 100% Same Rate',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFFF7C948)),
            ),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0A1E3D).withValues(alpha: 0.06),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              children: [
                // Store & Pincode Badge Row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFDF2),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0xFFF7D774)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.verified_rounded, size: 15, color: Color(0xFF059669)),
                          const SizedBox(width: 5),
                          Text(
                            '$platform • $eta',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0A1E3D),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Pin: $pincode',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // Product Image Box (Single Product Only)
                Container(
                  width: 155,
                  height: 155,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: imgUrl.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: imgUrl,
                          fit: BoxFit.contain,
                          errorWidget: (_, __, ___) => const Icon(
                            Icons.shopping_bag_outlined,
                            size: 56,
                            color: Color(0xFF0A1E3D),
                          ),
                        )
                      : const Icon(
                          Icons.shopping_bag_outlined,
                          size: 56,
                          color: Color(0xFF0A1E3D),
                        ),
                ),
                const SizedBox(height: 14),
                // Exact Single Product Title
                Text(
                  prodTitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF0A1E3D),
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 8),
                // Exact Single-Unit Pack Size Pill
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Exact Pack Size: $packSize (Single Unit)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF334155),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                // Exact Matched Price Box
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF6EE7B7), width: 1.5),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'MATCHED PRICE ON ${platform.toUpperCase()}',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF047857),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                '₹$sellingNum',
                                style: const TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF047857),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'MRP ₹$mrpNum',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF64748B),
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF047857),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Save ₹$saveNum ($savePct%)',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // Zero-Confusion Explanation Banner
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.bolt_rounded, color: Color(0xFFD97706), size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Direct Single-Product Match: Store par 10 alag-alag items me confuse hone ki zaroorat nahi hai. Neeche "Buy Now" dabayein — seedha yahi $packSize pack ₹$sellingNum rate ke saath highlight hoga.',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF334155),
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          child: Row(
            children: [
              if (onAddToBasket != null) ...[
                SizedBox(
                  height: 50,
                  child: OutlinedButton(
                    onPressed: () {
                      onAddToBasket!(prodTitle);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Added "$prodTitle" to Smart Basket')),
                      );
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0A1E3D),
                      side: const BorderSide(color: Color(0xFF0A1E3D), width: 1.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    child: const Text(
                      '+ Basket',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: SizedBox(
                  height: 50,
                  child: FilledButton.icon(
                    onPressed: () => _proceedToStoreCheckout(context),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0A1E3D),
                      foregroundColor: const Color(0xFFF7C948),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: const Icon(Icons.shopping_bag_rounded, size: 18),
                    label: Text(
                      'Buy Now on $platform • ₹$sellingNum',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// IN-APP CHECKOUT WEBVIEW (Persistent Cookies + Exact Product & Price Filter Bar)
// ---------------------------------------------------------------------------
class InAppCheckoutScreen extends StatefulWidget {
  final String title;
  final String url;
  final String? productTitle;
  final String? packSize;
  final String? matchedPrice;
  final String? mrpPrice;
  final String? platform;

  const InAppCheckoutScreen({
    super.key,
    required this.title,
    required this.url,
    this.productTitle,
    this.packSize,
    this.matchedPrice,
    this.mrpPrice,
    this.platform,
  });

  @override
  State<InAppCheckoutScreen> createState() => _InAppCheckoutScreenState();
}

class _InAppCheckoutScreenState extends State<InAppCheckoutScreen> {
  WebViewController? _controller;
  int _progress = 0;
  bool _hasValidUrl = false;

  void _highlightExactProductMatch() {
    final ctrl = _controller;
    if (ctrl == null) return;
    final targetPrice = (widget.matchedPrice ?? '').trim();
    final targetPack = (widget.packSize ?? '').trim().toLowerCase();
    if (targetPrice.isEmpty && targetPack.isEmpty) return;
    final priceLit = jsonEncode('₹$targetPrice');
    final packLit = jsonEncode(targetPack);
    final js = '''
      (function() {
        try {
          var priceToken = $priceLit;
          var packToken = $packLit;
          var cards = document.querySelectorAll('a, div[role="button"], article, li');
          for (var i = 0; i < cards.length; i++) {
            var txt = (cards[i].innerText || "").toLowerCase();
            if (txt.indexOf(priceToken.toLowerCase()) !== -1 && (!packToken || txt.indexOf(packToken) !== -1)) {
              cards[i].style.outline = "3px solid #059669";
              cards[i].style.borderRadius = "12px";
              cards[i].scrollIntoView({behavior: "smooth", block: "center"});
              break;
            }
          }
        } catch (e) {}
      })();
    ''';
    ctrl.runJavaScript(js);
  }

  @override
  void initState() {
    super.initState();
    final initialUri = Uri.tryParse(widget.url.trim());
    _hasValidUrl = initialUri != null && (initialUri.scheme == 'http' || initialUri.scheme == 'https');
    if (_hasValidUrl && initialUri != null) {
      _controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.white)
        ..setNavigationDelegate(
          NavigationDelegate(
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            onPageFinished: (_) {
              _highlightExactProductMatch();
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
        ..loadRequest(
          initialUri,
          headers: kLiveNoCacheHeaders,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasMatchedInfo = (widget.productTitle ?? '').isNotEmpty && (widget.matchedPrice ?? '').isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A1E3D),
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(
          widget.title,
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.white),
        ),
        actions: [
          IconButton(
            tooltip: 'Back',
            onPressed: () async {
              final ctrl = _controller;
              if (ctrl != null && await ctrl.canGoBack()) {
                await ctrl.goBack();
              }
            },
            icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          ),
          IconButton(
            tooltip: 'Reload',
            onPressed: () => _controller?.reload(),
            icon: const Icon(Icons.refresh, size: 20),
          ),
          IconButton(
            tooltip: 'Open in Store App',
            onPressed: () {
              final uri = Uri.tryParse(widget.url);
              if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
                launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
            icon: const Icon(Icons.open_in_new, size: 20),
          ),
        ],
        bottom: _hasValidUrl && _progress < 100
            ? PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(
                  value: _progress / 100,
                  color: const Color(0xFFF7C948),
                  backgroundColor: const Color(0xFF1E3A8A),
                ),
              )
            : null,
      ),
      body: _hasValidUrl && _controller != null
          ? WebViewWidget(controller: _controller!)
          : const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Store link unavailable for this item. Please go back and try another store.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: Color(0xFF475569)),
                ),
              ),
            ),
      bottomNavigationBar: hasMatchedInfo
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: const BoxDecoration(
                  color: Color(0xFF0A1E3D),
                  border: Border(top: BorderSide(color: Color(0xFFF7C948), width: 1.5)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${widget.productTitle} (${widget.packSize ?? '1 Pack'})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'Jhatpat Matched Price: ₹${widget.matchedPrice} on ${widget.platform ?? 'Store'}',
                            style: const TextStyle(
                              color: Color(0xFFF7C948),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        final uri = Uri.tryParse(widget.url);
                        if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFF7C948),
                        foregroundColor: const Color(0xFF0A1E3D),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      child: const Text(
                        'Open App →',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}

// ---------------------------------------------------------------------------
// TAB 1: ALL-IN-ONE ZERO-LOGIN COMPARE HOME
// ---------------------------------------------------------------------------
class CompareHomeTab extends StatefulWidget {
  final Map<String, dynamic> adsConfig;
  final int liveSyncTick;
  final String deviceId;
  final String? authToken;
  final Map<String, dynamic>? authUser;
  final bool isHindi;
  final String preferredStore;
  final int totalSaved;
  final int unreadDealsCount;
  final List<Map<String, dynamic>> wishlist;
  final VoidCallback onToggleLanguage;
  final ValueChanged<String> onPreferredStoreChanged;
  final VoidCallback onOpenAuth;
  final VoidCallback onOpenAdmin;
  final VoidCallback onSearchCompleted;
  final ValueChanged<String> onPincodeChanged;
  final ValueChanged<Map<String, dynamic>> onToggleWishlist;
  final void Function(num savingAmount, String storeName) onTrackSaving;
  final VoidCallback onRewardClaimed;
  final String? availableUpdateVersion;
  final String availableUpdateMessage;
  final bool dismissedUpdateBanner;
  final VoidCallback onUpdateNow;
  final VoidCallback onDismissUpdateBanner;
  final ValueChanged<String> onAddItemToBasket;
  final ValueChanged<List<Map<String, dynamic>>> onSendItemsToBasket;

  const CompareHomeTab({
    super.key,
    required this.adsConfig,
    required this.liveSyncTick,
    required this.deviceId,
    required this.authToken,
    required this.authUser,
    required this.isHindi,
    required this.preferredStore,
    required this.totalSaved,
    required this.unreadDealsCount,
    required this.wishlist,
    required this.onToggleLanguage,
    required this.onPreferredStoreChanged,
    required this.onOpenAuth,
    required this.onOpenAdmin,
    required this.onSearchCompleted,
    required this.onPincodeChanged,
    required this.onToggleWishlist,
    required this.onTrackSaving,
    required this.onRewardClaimed,
    this.availableUpdateVersion,
    this.availableUpdateMessage = '',
    this.dismissedUpdateBanner = false,
    required this.onUpdateNow,
    required this.onDismissUpdateBanner,
    required this.onAddItemToBasket,
    required this.onSendItemsToBasket,
  });

  void onAddToBasket(String query) {
    final clean = query.trim();
    if (clean.isEmpty) return;
    onAddItemToBasket(clean);
  }

  @override
  State<CompareHomeTab> createState() => _CompareHomeTabState();
}

class _CompareHomeTabState extends State<CompareHomeTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _pinCtrl = TextEditingController(text: '482001');
  final FocusNode _searchFocus = FocusNode();
  final stt.SpeechToText _speech = stt.SpeechToText();
  final ImagePicker _imagePicker = ImagePicker();

  String _activeSlot = 'morning';
  String _istTimeLabel = '';
  String _feedHeadline = '';
  String _feedSlotLabel = '';
  List<dynamic> _trendingItems = [];
  bool _trendingLoading = true;

  String _selectedCategory = 'all';
  bool _loading = true;
  bool _locating = false;
  bool _listeningVoice = false;
  bool _scanningList = false;
  bool _isOfflineCache = false;
  String? _error;
  List<dynamic> _results = [];
  String _canonicalImageUrl = '';
  List<Map<String, dynamic>> _activeCoupons = [];
  List<String> _recentSearches = [];
  List<Map<String, dynamic>> _lastBasket = [];
  String _detectedCity = '';
  bool _noExactMatch = false;
  String _noMatchMessage = '';
  List<Map<String, dynamic>> _suggestedProducts = [];
  List<Map<String, dynamic>> _foodQuickLinks = [];
  List<Map<String, dynamic>> _autocompleteSuggestions = [];
  bool _showSuggestions = false;
  Timer? _suggestDebounce;

  static const List<Map<String, String>> _categories = [
    {'id': 'all', 'label': 'All'},
    {'id': 'grocery', 'label': 'Grocery & Daily'},
    {'id': 'food', 'label': 'Food & Dining 🍔'},
    {'id': 'fashion', 'label': 'Fashion & Clothes'},
    {'id': 'electronics', 'label': 'Electronics & Home'},
  ];

  static const List<Map<String, String>> _foodQuickChips = [
    {'label': 'Biryani', 'query': 'Hyderabadi Chicken Biryani', 'cat': 'food'},
    {'label': 'Pizza', 'query': 'Margherita Cheese Pizza', 'cat': 'food'},
    {'label': 'Burger', 'query': 'Crispy Veg Burger Meal', 'cat': 'food'},
    {'label': 'Masala Dosa', 'query': 'South Indian Masala Dosa', 'cat': 'food'},
    {'label': 'Paneer Butter Masala', 'query': 'Paneer Butter Masala', 'cat': 'food'},
    {'label': 'Momos', 'query': 'Veg Steamed Momos', 'cat': 'food'},
    {'label': 'Butter Chicken', 'query': 'Butter Chicken Naan', 'cat': 'food'},
  ];

  bool _isLikelyFoodText(String raw) {
    return RegExp(
      r'\b(biryani|pizza|burger|dosa|idli|momos?|paneer|butter chicken|thali|noodles|chowmein|manchurian|pasta|shawarma|sandwich|swiggy|zomato|food)\b',
      caseSensitive: false,
    ).hasMatch(raw.trim());
  }

  static const List<Map<String, String>> _localSuggestionCatalog = [
    {'title': 'Hyderabadi Chicken Biryani', 'search_query': 'Hyderabadi Chicken Biryani', 'category': 'food', 'brand': 'Swiggy & Zomato', 'variant': 'Full Plate', 'aliases': 'biryani chicken biryani hyderabadi food swiggy zomato'},
    {'title': 'Veg Dum Biryani', 'search_query': 'Veg Dum Biryani', 'category': 'food', 'brand': 'Swiggy & Zomato', 'variant': 'Full Plate', 'aliases': 'biryani veg biryani dum biryani food swiggy zomato'},
    {'title': 'Margherita Cheese Pizza', 'search_query': 'Margherita Cheese Pizza', 'category': 'food', 'brand': 'Swiggy & Zomato', 'variant': 'Regular / Medium', 'aliases': 'pizza margherita cheese pizza dominos food swiggy zomato'},
    {'title': 'Crispy Veg Burger Meal', 'search_query': 'Crispy Veg Burger', 'category': 'food', 'brand': 'Swiggy & Zomato', 'variant': 'Burger & Fries', 'aliases': 'burger mcdonalds burger king food swiggy zomato'},
    {'title': 'Paneer Butter Masala', 'search_query': 'Paneer Butter Masala', 'category': 'food', 'brand': 'Swiggy & Zomato', 'variant': 'Main Course', 'aliases': 'paneer butter masala curry dinner food swiggy zomato'},
    {'title': 'South Indian Masala Dosa', 'search_query': 'Masala Dosa', 'category': 'food', 'brand': 'Swiggy & Zomato', 'variant': 'With Sambar & Chutney', 'aliases': 'dosa masala dosa idli south indian food swiggy zomato'},
    {'title': 'Veg Steamed Momos (8 pcs)', 'search_query': 'Veg Steamed Momos', 'category': 'food', 'brand': 'Swiggy & Zomato', 'variant': '8 pcs', 'aliases': 'momos momo dumplings snacks food swiggy zomato'},
    {'title': 'Apple iPhone 13 (128GB)', 'search_query': 'Apple iPhone 13 128GB', 'category': 'electronics', 'brand': 'Apple', 'variant': '128GB', 'aliases': 'iphone apple mobile phone smartphone'},
    {'title': 'Apple iPhone 14 (128GB)', 'search_query': 'Apple iPhone 14 128GB', 'category': 'electronics', 'brand': 'Apple', 'variant': '128GB', 'aliases': 'iphone apple mobile phone smartphone'},
    {'title': 'Apple iPhone 15 (128GB)', 'search_query': 'Apple iPhone 15 128GB', 'category': 'electronics', 'brand': 'Apple', 'variant': '128GB', 'aliases': 'iphone apple mobile phone smartphone'},
    {'title': 'Apple iPhone 16 (128GB)', 'search_query': 'Apple iPhone 16 128GB', 'category': 'electronics', 'brand': 'Apple', 'variant': '128GB', 'aliases': 'iphone apple mobile phone smartphone'},
    {'title': 'Redmi 13C 5G (6GB, 128GB)', 'search_query': 'Redmi 13C 5G 6GB 128GB', 'category': 'electronics', 'brand': 'Redmi', 'variant': '6GB, 128GB', 'aliases': 'redmi xiaomi mi mobile phone smartphone 5g'},
    {'title': 'Redmi Note 13 5G (6GB, 128GB)', 'search_query': 'Redmi Note 13 5G 6GB 128GB', 'category': 'electronics', 'brand': 'Redmi', 'variant': '6GB, 128GB', 'aliases': 'redmi note xiaomi mobile phone smartphone 5g'},
    {'title': 'vivo T4x 5G (8GB, 128GB)', 'search_query': 'vivo T4x 5G 8GB 128GB', 'category': 'electronics', 'brand': 'vivo', 'variant': '8GB, 128GB', 'aliases': 'vivo t4x mobile phone smartphone 5g'},
    {'title': 'Samsung Galaxy S23 (8GB, 128GB)', 'search_query': 'Samsung Galaxy S23 8GB 128GB', 'category': 'electronics', 'brand': 'Samsung', 'variant': '8GB, 128GB', 'aliases': 'samsung galaxy s23 mobile phone smartphone android'},
    {'title': 'Samsung Galaxy M35 5G (6GB, 128GB)', 'search_query': 'Samsung Galaxy M35 5G 6GB 128GB', 'category': 'electronics', 'brand': 'Samsung', 'variant': '6GB, 128GB', 'aliases': 'samsung galaxy m35 mobile phone smartphone'},
    {'title': 'OnePlus Nord CE 4 Lite 5G (8GB, 128GB)', 'search_query': 'OnePlus Nord CE 4 Lite 5G 128GB', 'category': 'electronics', 'brand': 'OnePlus', 'variant': '8GB, 128GB', 'aliases': 'oneplus nord mobile phone smartphone 5g'},
    {'title': 'Realme Narzo 70x 5G (6GB, 128GB)', 'search_query': 'Realme Narzo 70x 5G 128GB', 'category': 'electronics', 'brand': 'Realme', 'variant': '6GB, 128GB', 'aliases': 'realme narzo mobile phone smartphone 5g'},
    {'title': 'boAt Airdopes 141 ANC TWS Earbuds', 'search_query': 'boAt Airdopes 141 ANC Earbuds', 'category': 'electronics', 'brand': 'boAt', 'variant': 'ANC 42H', 'aliases': 'earbuds boat airdopes tws bluetooth headphones'},
    {'title': 'OnePlus Nord Buds 2r TWS Earbuds', 'search_query': 'OnePlus Nord Buds 2r Earbuds', 'category': 'electronics', 'brand': 'OnePlus', 'variant': '38H Playback', 'aliases': 'earbuds oneplus buds tws bluetooth'},
    {'title': 'Amul Taaza Toned Milk 1L', 'search_query': 'Amul Taaza Toned Milk 1L', 'category': 'grocery', 'brand': 'Amul', 'variant': '1L', 'aliases': 'milk amul taaza toned doodh dairy'},
    {'title': 'Amul Taaza Toned Milk 500ml', 'search_query': 'Amul Taaza Toned Milk 500ml', 'category': 'grocery', 'brand': 'Amul', 'variant': '500ml', 'aliases': 'milk amul taaza toned doodh dairy'},
    {'title': 'Amul Gold Full Cream Milk 1L', 'search_query': 'Amul Gold Full Cream Milk 1L', 'category': 'grocery', 'brand': 'Amul', 'variant': '1L', 'aliases': 'milk amul gold full cream doodh'},
    {'title': 'Aashirvaad Shudh Chakki Atta 5kg', 'search_query': 'Aashirvaad Shudh Chakki Atta 5kg', 'category': 'grocery', 'brand': 'Aashirvaad', 'variant': '5kg', 'aliases': 'atta aashirvaad wheat flour chakki'},
    {'title': 'Aashirvaad Shudh Chakki Atta 10kg', 'search_query': 'Aashirvaad Shudh Chakki Atta 10kg', 'category': 'grocery', 'brand': 'Aashirvaad', 'variant': '10kg', 'aliases': 'atta aashirvaad wheat flour chakki'},
    {'title': 'Fortune Chakki Fresh Atta 5kg', 'search_query': 'Fortune Chakki Fresh Atta 5kg', 'category': 'grocery', 'brand': 'Fortune', 'variant': '5kg', 'aliases': 'atta fortune wheat flour chakki'},
    {'title': 'Royal Gala Apple 1kg', 'search_query': 'Royal Gala Apple 1kg', 'category': 'grocery', 'brand': 'Fresh Produce', 'variant': '1kg', 'aliases': 'apple apples royal gala fruit fruits'},
    {'title': 'Shimla Red Apple 1kg', 'search_query': 'Shimla Red Apple 1kg', 'category': 'grocery', 'brand': 'Fresh Produce', 'variant': '1kg', 'aliases': 'apple apples shimla fruit fruits'},
    {'title': 'Harvest Gold White Bread 400g', 'search_query': 'Harvest Gold White Bread 400g', 'category': 'grocery', 'brand': 'Harvest Gold', 'variant': '400g', 'aliases': 'bread white bread harvest gold'},
    {'title': 'Farm Fresh White Eggs 12 pcs', 'search_query': 'Farm Fresh White Eggs 12 pcs', 'category': 'grocery', 'brand': 'Farm Fresh', 'variant': '12 pcs', 'aliases': 'eggs egg white eggs tray'},
    {'title': 'Amul Pasteurised Butter 100g', 'search_query': 'Amul Pasteurised Butter 100g', 'category': 'grocery', 'brand': 'Amul', 'variant': '100g', 'aliases': 'butter amul butter salted'},
    {'title': 'Tata Tea Gold Assam Leaf Tea 250g', 'search_query': 'Tata Tea Gold 250g', 'category': 'grocery', 'brand': 'Tata Tea', 'variant': '250g', 'aliases': 'tea coffee chai tata tea'},
    {'title': 'Tata Sampann Thick Poha 500g', 'search_query': 'Tata Sampann Thick Poha 500g', 'category': 'grocery', 'brand': 'Tata Sampann', 'variant': '500g', 'aliases': 'poha thick poha flattened rice'},
    {'title': 'Tata Sampann Unpolished Toor Dal 1kg', 'search_query': 'Tata Sampann Toor Dal 1kg', 'category': 'grocery', 'brand': 'Tata Sampann', 'variant': '1kg', 'aliases': 'dal toor dal arhar lentils'},
    {'title': 'India Gate Classic Basmati Rice 1kg', 'search_query': 'India Gate Classic Basmati Rice 1kg', 'category': 'grocery', 'brand': 'India Gate', 'variant': '1kg', 'aliases': 'rice basmati india gate chawal'},
    {'title': 'Fortune Sunlite Refined Sunflower Oil 1L', 'search_query': 'Fortune Sunlite Sunflower Oil 1L', 'category': 'grocery', 'brand': 'Fortune', 'variant': '1L', 'aliases': 'oil cooking oil sunflower fortune'},
    {'title': 'Amul Malai Fresh Paneer 200g', 'search_query': 'Amul Malai Fresh Paneer 200g', 'category': 'grocery', 'brand': 'Amul', 'variant': '200g', 'aliases': 'paneer fresh paneer malai'},
    {'title': 'Amul Masti Fresh Pouch Dahi Curd 400g', 'search_query': 'Amul Masti Dahi Curd 400g', 'category': 'grocery', 'brand': 'Amul', 'variant': '400g', 'aliases': 'curd dahi yogurt amul masti'},
    {'title': 'Coca-Cola Original Soft Drink 750ml', 'search_query': 'Coca Cola Soft Drink 750ml', 'category': 'grocery', 'brand': 'Coca-Cola', 'variant': '750ml', 'aliases': 'cold drinks coca cola coke soft drink'},
    {'title': 'Maggi 2-Minute Masala Noodles (Pack of 4)', 'search_query': 'Maggi 2-Minute Masala Noodles Pack of 4', 'category': 'grocery', 'brand': 'Maggi', 'variant': 'Pack of 4', 'aliases': 'maggi noodles snacks'},
    {'title': 'Cadbury Dairy Milk Silk Chocolate 150g', 'search_query': 'Cadbury Dairy Milk Silk Chocolate 150g', 'category': 'grocery', 'brand': 'Cadbury', 'variant': '150g', 'aliases': 'chocolate dairy milk cadbury silk'},
    {'title': "U.S. Polo Assn. Cotton Slim Fit Men's T-Shirt", 'search_query': 'US Polo Cotton Slim Fit Mens T-Shirt', 'category': 'fashion', 'brand': 'U.S. Polo Assn.', 'variant': 'Slim Fit Cotton', 'aliases': 't-shirt tshirt shirt polo clothes'},
    {'title': 'Campus Mesh Cushion Running Sneakers', 'search_query': 'Campus Mesh Running Sneakers Shoes', 'category': 'fashion', 'brand': 'Campus', 'variant': 'Mesh Cushion', 'aliases': 'sneakers shoes running shoes footwear'},
  ];

  static const Map<String, Map<String, dynamic>> _timeSlots = {
    'morning': {
      'short': 'Morning ☀️',
      'label': 'Morning Essentials ☀️',
      'headline': '🔥 Trending Now for Morning · Deals Near You',
      'defaultQuery': 'Amul Taaza Toned Milk 500ml',
      'chips': [
        {'label': 'Milk', 'query': 'Amul Taaza Toned Milk 500ml', 'cat': 'grocery'},
        {'label': 'Bread', 'query': 'Harvest Gold White Bread 400g', 'cat': 'grocery'},
        {'label': 'Eggs', 'query': 'Farm Fresh White Eggs 12 pcs', 'cat': 'grocery'},
        {'label': 'Butter', 'query': 'Amul Pasteurised Butter 100g', 'cat': 'grocery'},
        {'label': 'Tea/Coffee', 'query': 'Tata Tea Gold 250g', 'cat': 'grocery'},
        {'label': 'Poha', 'query': 'Tata Sampann Thick Poha 500g', 'cat': 'grocery'},
        {'label': 'Fruits', 'query': 'Shimla Red Apple 1kg', 'cat': 'grocery'},
      ],
    },
    'afternoon': {
      'short': 'Lunch 🍛',
      'label': 'Lunch & Kitchen Staples 🍛',
      'headline': '🍛 Best Lunch Deals Near You',
      'defaultQuery': 'Tata Sampann Toor Dal 1kg',
      'chips': [
        {'label': 'Dal', 'query': 'Tata Sampann Toor Dal 1kg', 'cat': 'grocery'},
        {'label': 'Basmati Rice', 'query': 'India Gate Classic Basmati Rice 1kg', 'cat': 'grocery'},
        {'label': 'Atta', 'query': 'Aashirvaad Shudh Chakki Atta 5kg', 'cat': 'grocery'},
        {'label': 'Cooking Oil', 'query': 'Fortune Sunlite Sunflower Oil 1L', 'cat': 'grocery'},
        {'label': 'Paneer', 'query': 'Amul Malai Fresh Paneer 200g', 'cat': 'grocery'},
        {'label': 'Curd', 'query': 'Amul Masti Dahi Curd 400g', 'cat': 'grocery'},
        {'label': 'Cold Drinks', 'query': 'Coca Cola Soft Drink 750ml', 'cat': 'grocery'},
      ],
    },
    'evening': {
      'short': 'Evening ☕',
      'label': 'Evening Cravings ☕',
      'headline': '🔥 Trending Now for Evening Snacks',
      'defaultQuery': 'Maggi 2-Minute Masala Noodles Pack of 4',
      'chips': [
        {'label': 'Snacks', 'query': 'Lays Magic Masala Potato Chips 90g', 'cat': 'grocery'},
        {'label': 'Biscuits', 'query': 'Britannia Good Day Butter Biscuits 200g', 'cat': 'grocery'},
        {'label': 'Maggi', 'query': 'Maggi 2-Minute Masala Noodles Pack of 4', 'cat': 'grocery'},
        {'label': 'Namkeen', 'query': 'Haldiram Aloo Bhujia Namkeen 400g', 'cat': 'grocery'},
        {'label': 'Tea', 'query': 'Tata Tea Gold 250g', 'cat': 'grocery'},
        {'label': 'Samosa/Frozen', 'query': 'McCain Crispy Punjabi Samosa 360g', 'cat': 'grocery'},
      ],
    },
    'night': {
      'short': 'Dinner 🌙',
      'label': 'Dinner & Late Night Essentials 🌙',
      'headline': '🌙 Dinner & Late Night Deals Near You',
      'defaultQuery': 'Amul Malai Fresh Paneer 200g',
      'chips': [
        {'label': 'Atta', 'query': 'Aashirvaad Shudh Chakki Atta 5kg', 'cat': 'grocery'},
        {'label': 'Rice', 'query': 'India Gate Classic Basmati Rice 1kg', 'cat': 'grocery'},
        {'label': 'Dal', 'query': 'Tata Sampann Toor Dal 1kg', 'cat': 'grocery'},
        {'label': 'Paneer', 'query': 'Amul Malai Fresh Paneer 200g', 'cat': 'grocery'},
        {'label': 'Ice Cream', 'query': 'Amul Vanilla Ice Cream 750ml', 'cat': 'grocery'},
        {'label': 'Chocolates', 'query': 'Cadbury Dairy Milk Silk Chocolate 150g', 'cat': 'grocery'},
        {'label': 'Ready-to-Eat', 'query': 'MTR Ready to Eat Dal Makhani 300g', 'cat': 'grocery'},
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
    _loadSavedPincodeAndCompare();
  }

  @override
  void didUpdateWidget(covariant CompareHomeTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.liveSyncTick != widget.liveSyncTick ||
        oldWidget.preferredStore != widget.preferredStore) {
      _fetchTrendingFeed(slot: _activeSlot);
      _runCompare(countForAd: false);
    }
  }

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    _searchFocus.dispose();
    _searchCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _filterLocalSuggestions(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.length < 2) return [];
    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final List<Map<String, dynamic>> matches = [];

    for (final entry in _localSuggestionCatalog) {
      final title = (entry['title'] ?? '').toLowerCase();
      final brand = (entry['brand'] ?? '').toLowerCase();
      final aliases = (entry['aliases'] ?? '').toLowerCase();
      final haystack = '$title $brand $aliases';
      int score = 0;
      if (title == q) {
        score = 100;
      } else if (title.startsWith(q)) {
        score = 70;
      } else if (title.contains(q)) {
        score = 50;
      } else if (aliases.contains(q)) {
        score = 35;
      } else if (tokens.every((t) => haystack.contains(t))) {
        score = 28;
      }
      if (score > 0) {
        matches.add({...entry, '_score': score});
      }
    }
    matches.sort((a, b) => (b['_score'] as int).compareTo(a['_score'] as int));
    return matches.take(7).toList();
  }

  void _onSearchTextChanged(String value) {
    final trimmed = value.trim();
    if (trimmed.length < 2) {
      _suggestDebounce?.cancel();
      setState(() {
        _autocompleteSuggestions = [];
        _showSuggestions = false;
      });
      return;
    }

    final local = _filterLocalSuggestions(trimmed);
    setState(() {
      _autocompleteSuggestions = local;
      _showSuggestions = local.isNotEmpty;
    });

    _suggestDebounce?.cancel();
    _suggestDebounce = Timer(const Duration(milliseconds: 180), () async {
      try {
        final res = await liveApiGet(
          '/api/suggestions',
          query: {'q': trimmed, 'category': _selectedCategory, 'limit': '7'},
          timeout: const Duration(seconds: 6),
        );
        if (res.statusCode == 200 && mounted) {
          final decoded = jsonDecode(res.body) as Map<String, dynamic>;
          final remote = (decoded['suggestions'] as List<dynamic>? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          if (remote.isNotEmpty && _searchFocus.hasFocus) {
            setState(() {
              _autocompleteSuggestions = remote;
              _showSuggestions = true;
            });
          }
        }
      } catch (_) {
        // Retain instant local matches
      }
    });
  }

  void _selectSuggestion(Map<String, dynamic> suggestion) {
    final title = (suggestion['title'] ?? '').toString();
    final searchQuery = (suggestion['search_query'] ?? title).toString();
    final cat = (suggestion['category'] ?? 'all').toString();
    _searchCtrl.text = title;
    _searchFocus.unfocus();
    setState(() {
      _showSuggestions = false;
      if (_selectedCategory != 'all' && _selectedCategory != cat) {
        _selectedCategory = cat;
      }
    });
    _runCompare(overrideQuery: searchQuery);
  }

  Future<void> _loadSavedPincodeAndCompare() async {
    final prefs = await SharedPreferences.getInstance();
    final savedPin = prefs.getString('jhatpat_pincode');
    if (savedPin != null && RegExp(r'^\d{6}$').hasMatch(savedPin)) {
      _pinCtrl.text = savedPin;
      widget.onPincodeChanged(savedPin);
    }
    final savedRecent = prefs.getStringList('jhatpat_recent_searches') ?? [];
    final savedLastBasketRaw = prefs.getString('jhatpat_last_basket');
    List<Map<String, dynamic>> parsedLastBasket = [];
    if (savedLastBasketRaw != null && savedLastBasketRaw.isNotEmpty) {
      try {
        parsedLastBasket = (jsonDecode(savedLastBasketRaw) as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _recentSearches = savedRecent;
        _lastBasket = parsedLastBasket;
      });
    }
    await Future.wait([
      _fetchTrendingFeed(slot: 'auto'),
      _runCompare(countForAd: false),
    ]);
  }

  void _showPermissionSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(
          label: widget.isHindi ? 'सेटिंग्स खोलें' : 'Open Settings',
          textColor: const Color(0xFF34D399),
          onPressed: () {
            Geolocator.openAppSettings();
          },
        ),
      ),
    );
  }

  Future<void> _shareDealOnWhatsApp(Map<String, dynamic> item) async {
    final name = (item['product_name'] ?? 'Product').toString();
    final store = (item['platform'] ?? 'Store').toString();
    final price = item['selling_price'] ?? '';
    final save = item['cheapest_save_amount'] ?? item['savings'] ?? 0;
    final link = (item['affiliate_url'] ?? kBaseUrl).toString();
    final text = widget.isHindi
        ? '🔥 *$name* सबसे सस्ता *$store* पर सिर्फ *₹$price* में (बचत ₹$save)!\nअभी JhatpatCompare पर देखें: $link'
        : '🔥 *$name* is cheapest on *$store* at *₹$price* (Save ₹$save)!\nCompare live on JhatpatCompare: $link';
    final encoded = Uri.encodeComponent(text);
    final waUri = Uri.parse('whatsapp://send?text=$encoded');
    try {
      if (await canLaunchUrl(waUri)) {
        await launchUrl(waUri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {}
    await Share.share(text);
  }

  Future<void> _toggleVoiceSearch() async {
    if (_listeningVoice) {
      await _speech.stop();
      if (mounted) setState(() => _listeningVoice = false);
      return;
    }
    try {
      final available = await _speech.initialize();
      if (!available) {
        _showPermissionSnackBar(
          widget.isHindi
              ? 'माइक अनुमति आवश्यक है। कृपया सेटिंग्स में अनुमति दें।'
              : 'Microphone permission required for voice search.',
        );
        return;
      }
      setState(() => _listeningVoice = true);
      await _speech.listen(
        localeId: widget.isHindi ? 'hi_IN' : 'en_IN',
        onResult: (result) {
          final spoken = result.recognizedWords.trim();
          if (spoken.isNotEmpty && mounted) {
            _searchCtrl.text = spoken;
            if (result.finalResult) {
              setState(() => _listeningVoice = false);
              _runCompare(overrideQuery: spoken);
            }
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _listeningVoice = false);
      _showPermissionSnackBar(
        widget.isHindi
            ? 'वॉइस सर्च के लिए माइक अनुमति दें।'
            : 'Please grant Microphone permission in Settings.',
      );
    }
  }

  Future<void> _openBarcodeScanner() async {
    final result = await Navigator.of(context).push<Map<String, String>>(
      MaterialPageRoute(
        builder: (_) => BarcodeScannerScreen(
          baseUrl: kBaseUrl,
          isHindi: widget.isHindi,
        ),
      ),
    );
    if (result != null && (result['query'] ?? '').isNotEmpty && mounted) {
      _searchCtrl.text = result['query']!;
      setState(() => _selectedCategory = result['category'] ?? 'grocery');
      _runCompare(overrideQuery: result['query']!);
    }
  }

  Future<void> _scanGroceryListPhoto() async {
    try {
      final XFile? file = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 78,
        maxWidth: 1280,
      );
      if (file == null) return;
      setState(() => _scanningList = true);
      final bytes = await File(file.path).readAsBytes();
      final res = await http
          .post(
            Uri.parse('$kBaseUrl/api/scan-list'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'image_base64': base64Encode(bytes),
              'mime_type': 'image/jpeg',
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final detected = (data['items'] as List<dynamic>? ?? [])
            .map((e) => {
                  'query': ((e as Map)['query'] ?? e['name'] ?? '').toString(),
                  'qty': ((e['qty'] ?? 1) as num).toInt(),
                })
            .where((e) => (e['query'] as String).isNotEmpty)
            .toList();
        if (detected.isNotEmpty) {
          widget.onSendItemsToBasket(detected);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Scanned ${detected.length} items into Smart Basket!')),
          );
        }
      }
    } catch (_) {
      _showPermissionSnackBar(
        widget.isHindi
            ? 'फोटो स्कैन करने के लिए कैमरा/गैलरी अनुमति आवश्यक है।'
            : 'Camera/Gallery permission required to scan grocery list photo.',
      );
    } finally {
      if (mounted) setState(() => _scanningList = false);
    }
  }

  Future<void> _fetchTrendingFeed({String slot = 'auto'}) async {
    final pin = RegExp(r'^\d{6}$').hasMatch(_pinCtrl.text.trim()) ? _pinCtrl.text.trim() : '482001';
    if (mounted) setState(() => _trendingLoading = true);
    try {
      final res = await liveApiGet(
        '/api/trending-feed',
        query: {'pincode': pin, 'slot': slot},
        timeout: const Duration(seconds: 10),
      );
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
        _showPermissionSnackBar(
          widget.isHindi
              ? 'कृपया GPS लोकेशन सर्विस चालू करें।'
              : 'Please enable GPS location services.',
        );
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        _showPermissionSnackBar(
          widget.isHindi
              ? 'लोकेशन अनुमति अस्वीकृत। सेटिंग्स में अनुमति दें या पिनकोड टाइप करें।'
              : 'Location permission denied. Tap Open Settings or enter pincode manually.',
        );
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.low),
      );
      String pin = '';
      String city = '';
      try {
        final rev = await liveApiGet(
          '/api/location/reverse',
          query: {'lat': pos.latitude.toString(), 'lng': pos.longitude.toString()},
          timeout: const Duration(seconds: 8),
        );
        if (rev.statusCode == 200) {
          final locData = jsonDecode(rev.body) as Map<String, dynamic>;
          pin = (locData['pincode'] ?? '').toString().trim();
          city = (locData['city'] ?? locData['area'] ?? '').toString().trim();
        }
      } catch (_) {}
      if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
        final placemarks = await placemarkFromCoordinates(pos.latitude, pos.longitude);
        pin = placemarks.isNotEmpty ? (placemarks.first.postalCode ?? '').trim() : '';
        if (city.isEmpty && placemarks.isNotEmpty) {
          city = (placemarks.first.locality ?? placemarks.first.subAdministrativeArea ?? '').trim();
        }
      }
      if (RegExp(r'^\d{6}$').hasMatch(pin)) {
        _pinCtrl.text = pin;
        widget.onPincodeChanged(pin);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('jhatpat_pincode', pin);
        if (mounted) {
          setState(() => _detectedCity = city);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Location detected: ${city.isNotEmpty ? '$city ($pin)' : pin}')),
          );
        }
        await Future.wait([
          _fetchTrendingFeed(slot: _activeSlot),
          _runCompare(),
        ]);
      }
    } catch (_) {
      _showPermissionSnackBar(
        widget.isHindi
            ? 'GPS पिनकोड नहीं मिला। कृपया पिनकोड दर्ज करें।'
            : 'Could not detect GPS pincode. Enter manually.',
      );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _saveRecentSearch(String query) async {
    final clean = query.trim();
    if (clean.length < 2) return;
    final next = [
      clean,
      ..._recentSearches.where((e) => e.toLowerCase() != clean.toLowerCase()),
    ].take(8).toList();
    if (mounted) setState(() => _recentSearches = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('jhatpat_recent_searches', next);
  }

  Future<void> _runCompare({bool countForAd = true, String? overrideQuery}) async {
    final pin = _pinCtrl.text.trim();
    final safePin = RegExp(r'^\d{6}$').hasMatch(pin) ? pin : '482001';
    if (RegExp(r'^\d{6}$').hasMatch(pin)) {
      widget.onPincodeChanged(pin);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jhatpat_pincode', pin);
    }

    final slotCfg = _timeSlots[_activeSlot] ?? _timeSlots['morning']!;
    final fallbackQuery = slotCfg['defaultQuery'].toString();
    final activeQuery = (overrideQuery != null && overrideQuery.trim().isNotEmpty)
        ? overrideQuery.trim()
        : (_searchCtrl.text.trim().isEmpty ? fallbackQuery : _searchCtrl.text.trim());
    _saveRecentSearch(activeQuery);

    setState(() {
      _loading = true;
      _error = null;
      _isOfflineCache = false;
      _showSuggestions = false;
    });

    try {
      final queryParams = <String, String>{
        'q': activeQuery,
        'pincode': safePin,
        'category': _selectedCategory,
        if (widget.preferredStore != 'Auto' && widget.preferredStore.isNotEmpty)
          'preferred_store': widget.preferredStore,
      };
      final res = await liveApiGet(
        '/api/compare',
        query: queryParams,
        timeout: const Duration(seconds: 12),
      );
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final rawResults = (decoded['results'] as List<dynamic>? ?? []);
        final canonicalImg = (decoded['canonical_image_url'] ?? '').toString().trim();
        final rawCoupons = (decoded['active_coupons'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        final rawSuggestions = (decoded['suggested_products'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        final rawFoodLinks = (decoded['food_quick_links'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();

        // Check wishlist price drop and trigger local alert
        if (rawResults.isNotEmpty) {
          final top = rawResults.first as Map<String, dynamic>;
          final topPrice = (top['selling_price'] ?? 0) as num;
          final topName = (top['product_name'] ?? '').toString().toLowerCase();
          for (final w in widget.wishlist) {
            final wName = (w['product_name'] ?? '').toString().toLowerCase();
            final wPrice = (w['saved_price'] ?? 0) as num;
            if (wName.isNotEmpty &&
                (topName.contains(wName) || wName.contains(topName)) &&
                topPrice > 0 &&
                wPrice > topPrice) {
              JhatpatNotificationService.instance.showPriceDropAlert(
                productName: (top['product_name'] ?? '').toString(),
                oldPrice: wPrice,
                newPrice: topPrice,
                storeName: (top['platform'] ?? '').toString(),
              );
            }
          }
          // Cache for fast offline fallback
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('jhatpat_last_compare_cache', res.body);
          } catch (_) {}
        }

        setState(() {
          _results = rawResults;
          _canonicalImageUrl = canonicalImg;
          _activeCoupons = rawCoupons;
          _noExactMatch = decoded['no_exact_match'] == true;
          _noMatchMessage = (decoded['message'] ?? '').toString();
          _suggestedProducts = rawSuggestions;
          _foodQuickLinks = rawFoodLinks;
        });
        if (countForAd && _results.isNotEmpty) {
          widget.onSearchCompleted();
        }
      } else {
        setState(() => _error = 'Server returned ${res.statusCode}. Check Railway URL.');
      }
    } catch (_) {
      // Offline cache fallback
      try {
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString('jhatpat_last_compare_cache');
        if (cached != null && cached.isNotEmpty) {
          final decoded = jsonDecode(cached) as Map<String, dynamic>;
          setState(() {
            _results = (decoded['results'] as List<dynamic>? ?? []);
            _canonicalImageUrl = (decoded['canonical_image_url'] ?? '').toString();
            _isOfflineCache = true;
            _error = null;
          });
          return;
        }
      } catch (_) {}
      setState(() => _error = 'Unable to connect to JhatpatCompare backend.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openInAppCheckout(Map<String, dynamic> item) {
    final url = (item['affiliate_url'] ?? '').toString();
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    final platform = (item['platform'] ?? '').toString();
    final saveAmt = (item['cheapest_save_amount'] ?? item['savings'] ?? 0) as num;
    widget.onTrackSaving(saveAmt, platform);
    final activePin =
        RegExp(r'^\d{6}$').hasMatch(_pinCtrl.text.trim()) ? _pinCtrl.text.trim() : '482001';
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SingleProductDirectBuyScreen(
          item: item,
          canonicalImageUrl: _canonicalImageUrl,
          pincode: activePin,
          onAddToBasket: (title) => widget.onAddToBasket(title),
        ),
      ),
    );
  }

  IconData _categoryIcon(String category) {
    switch (category.toLowerCase()) {
      case 'food':
        return Icons.restaurant_outlined;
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

  Widget _buildStoreBadge(String platform, Color fallbackColor, {double size = 22}) {
    final lower = platform.trim().toLowerCase();
    if (lower == 'flipkart minutes') {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF2874F0), Color(0xFF1D4ED8)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFFFFE500), width: 1.5),
        ),
        child: Icon(Icons.bolt_rounded, color: const Color(0xFFFFE500), size: size * 0.72),
      );
    }

    Color bg = fallbackColor;
    Color fg = Colors.white;
    String glyph = platform.length >= 2 ? platform.substring(0, 2).toUpperCase() : platform.toUpperCase();

    if (lower == 'blinkit') {
      bg = const Color(0xFFF8CB46);
      fg = const Color(0xFF0F172A);
      glyph = 'BL';
    } else if (lower == 'zepto') {
      bg = const Color(0xFF5B21B6);
      fg = Colors.white;
      glyph = 'Z';
    } else if (lower == 'bigbasket') {
      bg = const Color(0xFF65A30D);
      fg = Colors.white;
      glyph = 'bb';
    } else if (lower == 'instamart') {
      bg = const Color(0xFFFC8019);
      fg = Colors.white;
      glyph = 'IM';
    } else if (lower == 'amazon') {
      bg = const Color(0xFF111827);
      fg = const Color(0xFFFF9900);
      glyph = 'a';
    } else if (lower == 'flipkart') {
      bg = const Color(0xFF2874F0);
      fg = const Color(0xFFFFE500);
      glyph = 'f';
    } else if (lower == 'myntra') {
      bg = const Color(0xFFE11D48);
      fg = Colors.white;
      glyph = 'M';
    } else if (lower == 'meesho') {
      bg = const Color(0xFF9333EA);
      fg = Colors.white;
      glyph = 'm';
    } else if (lower == 'swiggy') {
      bg = const Color(0xFFFC8019);
      fg = Colors.white;
      glyph = 'SW';
    } else if (lower == 'zomato') {
      bg = const Color(0xFFE23744);
      fg = Colors.white;
      glyph = 'Z';
    }

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        glyph,
        style: TextStyle(
          color: fg,
          fontSize: size * 0.44,
          fontWeight: FontWeight.w900,
          height: 1,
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
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset(
                'assets/logo.png',
                width: 38,
                height: 38,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'JhatpatCompare ⚡',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
        actions: [
          InkWell(
            onTap: widget.onToggleLanguage,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: Text(
                widget.isHindi ? 'EN' : 'हिं',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF047857),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Deal Alerts',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => DealsNotificationsScreen(
                    baseUrl: kBaseUrl,
                    isHindi: widget.isHindi,
                    onSearchDeal: (q) {
                      _searchCtrl.text = q;
                      _runCompare(overrideQuery: q);
                    },
                    onTriggerUpdate: widget.onUpdateNow,
                  ),
                ),
              );
            },
            icon: Badge(
              isLabelVisible: widget.unreadDealsCount > 0,
              label: Text('${widget.unreadDealsCount}'),
              child: const Icon(Icons.notifications_none_rounded, color: Color(0xFF0F172A)),
            ),
          ),
          IconButton(
            tooltip: widget.authUser != null ? 'Cloud Account Synced' : 'Sign In (Zero-OTP)',
            onPressed: widget.onOpenAuth,
            icon: Icon(
              widget.authUser != null ? Icons.verified_user_rounded : Icons.account_circle_outlined,
              color: widget.authUser != null ? const Color(0xFF059669) : const Color(0xFF0F172A),
            ),
          ),
          if (kAppMode == 'admin')
            IconButton(
              tooltip: 'Admin Panel',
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
            if (widget.availableUpdateVersion != null && !widget.dismissedUpdateBanner) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0A1E3D), Color(0xFF1E3A8A)],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFF7C948), width: 1.3),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.system_update_rounded, color: Color(0xFFF7C948), size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.isHindi
                                ? 'नया ऐप अपडेट उपलब्ध है (v${widget.availableUpdateVersion})'
                                : 'New App Update Available (v${widget.availableUpdateVersion})',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (widget.availableUpdateMessage.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        widget.availableUpdateMessage,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 11.5),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: widget.onDismissUpdateBanner,
                          style: TextButton.styleFrom(foregroundColor: const Color(0xFFCBD5E1)),
                          child: Text(widget.isHindi ? 'बाद में (Later)' : 'Later'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: widget.onUpdateNow,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFF7C948),
                            foregroundColor: const Color(0xFF0A1E3D),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: Text(
                            widget.isHindi ? 'अभी अपडेट करें' : 'Update Now',
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            // Compact Location + Preferred Store Personalization Strip
            Row(
              children: [
                InkWell(
                  onTap: _locating ? null : _detectGpsPincode,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _locating
                            ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.my_location, size: 14, color: Color(0xFF059669)),
                        const SizedBox(width: 5),
                        Text(
                          _detectedCity.isNotEmpty ? '$_detectedCity • $activePin' : 'Pin: $activePin',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        isDense: true,
                        value: kPreferredStoreOptions.contains(widget.preferredStore)
                            ? widget.preferredStore
                            : 'Auto',
                        items: kPreferredStoreOptions.map((st) {
                          return DropdownMenuItem<String>(
                            value: st,
                            child: Text(
                              st == 'Auto'
                                  ? (widget.isHindi ? 'पसंदीदा स्टोर: ऑटो' : 'Usual Store: Auto')
                                  : '★ $st',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          );
                        }).toList(),
                        onChanged: (v) {
                          if (v != null) widget.onPreferredStoreChanged(v);
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Single Unified Smart Search Bar (Voice + Barcode + Scan List Photo)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    focusNode: _searchFocus,
                    textInputAction: TextInputAction.search,
                    onChanged: _onSearchTextChanged,
                    onTap: () {
                      if (_searchCtrl.text.trim().length >= 2) {
                        _onSearchTextChanged(_searchCtrl.text);
                      }
                    },
                    onSubmitted: (_) {
                      _searchFocus.unfocus();
                      _runCompare();
                    },
                    decoration: InputDecoration(
                      hintText: widget.isHindi
                          ? 'अमूल पनीर, आटा, iPhone 15 या बिरयानी खोजें...'
                          : 'Search Amul Paneer 200g, iPhone 15, Biryani...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: widget.isHindi ? 'बोलकर खोजें' : 'Voice Search',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              _listeningVoice ? Icons.mic : Icons.mic_none_rounded,
                              size: 20,
                              color: _listeningVoice ? const Color(0xFFDC2626) : const Color(0xFF059669),
                            ),
                            onPressed: _toggleVoiceSearch,
                          ),
                          IconButton(
                            tooltip: widget.isHindi ? 'बारकोड स्कैन करें' : 'Scan Barcode',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.qr_code_scanner_rounded, size: 19, color: Color(0xFF334155)),
                            onPressed: _openBarcodeScanner,
                          ),
                          IconButton(
                            tooltip: widget.isHindi ? 'लिस्ट फोटो स्कैन करें' : 'Scan Grocery List',
                            visualDensity: VisualDensity.compact,
                            icon: _scanningList
                                ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.document_scanner_outlined, size: 19, color: Color(0xFF334155)),
                            onPressed: _scanningList ? null : _scanGroceryListPhoto,
                          ),
                        ],
                      ),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: () {
                      _searchFocus.unfocus();
                      _runCompare();
                    },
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

            if (_isOfflineCache) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'Showing fast offline cached prices. Pull down to refresh live deals.',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF92400E)),
                ),
              ),
            ],

            if (_recentSearches.isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 30,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _recentSearches.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, idx) {
                    final q = _recentSearches[idx];
                    return ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(q, style: const TextStyle(fontSize: 11)),
                      onPressed: () {
                        _searchCtrl.text = q;
                        _runCompare(overrideQuery: q);
                      },
                    );
                  },
                ),
              ),
            ],

            // 1-Tap Repeat Last Basket + Total Savings Meter + Daily Scratch Card
            if (_lastBasket.isNotEmpty) ...[
              const SizedBox(height: 10),
              InkWell(
                onTap: () => widget.onSendItemsToBasket(_lastBasket),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.replay_rounded, color: Color(0xFF047857), size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.isHindi
                              ? 'पिछली बास्केट (${_lastBasket.length} आइटम) की आज की कीमत देखें'
                              : "Check Today's Price on Last Basket (${_lastBasket.length} items)",
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF065F46),
                          ),
                        ),
                      ),
                      const Icon(Icons.chevron_right, color: Color(0xFF047857)),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.savings_rounded, color: Color(0xFF059669), size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.isHindi
                                ? 'कुल बचत: ₹${widget.totalSaved}'
                                : 'Your Total Savings: ₹${widget.totalSaved}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Share Savings',
                          onPressed: () {
                            Share.share(
                              'I have saved ₹${widget.totalSaved} on groceries & food using JhatpatCompare! Try it now: $kBaseUrl',
                            );
                          },
                          icon: const Icon(Icons.share, size: 17, color: Color(0xFF059669)),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DailyScratchCardWidget(
              baseUrl: kBaseUrl,
              deviceId: widget.deviceId,
              authToken: widget.authToken,
              isHindi: widget.isHindi,
              onRewardClaimed: widget.onRewardClaimed,
            ),

            // Live Exact-Model Autocomplete Dropdown
            if (_showSuggestions && _autocompleteSuggestions.isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x1A0F172A),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: const BoxDecoration(
                        color: Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.vertical(top: Radius.circular(13)),
                        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: const Text(
                        'Select exact product / variant',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ),
                    ..._autocompleteSuggestions.map((s) {
                      final cat = (s['category'] ?? 'grocery').toString();
                      return InkWell(
                        onTap: () => _selectSuggestion(s),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: const BoxDecoration(
                            border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
                          ),
                          child: Row(
                            children: [
                              Icon(_categoryIcon(cat), size: 18, color: const Color(0xFF475569)),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      (s['title'] ?? '').toString(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    Text(
                                      '${s['brand'] ?? ''} · ${s['variant'] ?? ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(Icons.north_west, size: 15, color: Color(0xFF059669)),
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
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
                                  Row(
                                    children: [
                                      _buildStoreBadge(
                                        (item['cheapest_platform'] ?? '').toString(),
                                        brandColor,
                                        size: 16,
                                      ),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: Text(
                                          '${item['cheapest_platform']} • ${item['delivery_time']}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                                        ),
                                      ),
                                    ],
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
                      final nextId = cat['id']!;
                      setState(() => _selectedCategory = nextId);
                      if (nextId == 'food' && !_isLikelyFoodText(_searchCtrl.text)) {
                        _searchCtrl.text = 'Biryani';
                        _runCompare(overrideQuery: 'Biryani');
                      } else {
                        _runCompare();
                      }
                    },
                  );
                },
              ),
            ),
            if (_selectedCategory == 'food') ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _foodQuickChips.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (ctx, i) {
                    final chip = _foodQuickChips[i];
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
                      backgroundColor: active ? const Color(0xFFFC8019) : const Color(0xFFFFF7ED),
                      side: BorderSide(
                        color: active ? const Color(0xFFFC8019) : const Color(0xFFFED7AA),
                      ),
                      onPressed: () {
                        _searchCtrl.text = chip['query']!;
                        setState(() => _selectedCategory = 'food');
                        _runCompare(overrideQuery: chip['query']!);
                      },
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 14),

            if (_loading) const LinearProgressIndicator(color: Color(0xFF059669)),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!, style: const TextStyle(color: Color(0xFFDC2626))),
              ),

            // No Exact Product Match / Food Direct Links Card (Never show fake prices)
            if (!_loading && _error == null && _results.isEmpty) ...[
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: _foodQuickLinks.isNotEmpty
                            ? const Color(0xFFFFF7ED)
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        _foodQuickLinks.isNotEmpty
                            ? Icons.restaurant_rounded
                            : Icons.search_off_rounded,
                        color: _foodQuickLinks.isNotEmpty
                            ? const Color(0xFFEA580C)
                            : const Color(0xFF475569),
                        size: 26,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _foodQuickLinks.isNotEmpty
                          ? 'Compare on Swiggy & Zomato'
                          : 'No exact product match found',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _noMatchMessage.isNotEmpty
                          ? _noMatchMessage
                          : (_noExactMatch
                              ? 'No exact product match found. Please select a valid product from suggestions.'
                              : 'No exact product match found. Please select a valid product from suggestions.'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13, color: Color(0xFF475569), height: 1.4),
                    ),
                    if (_foodQuickLinks.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        alignment: WrapAlignment.center,
                        children: _foodQuickLinks.map((link) {
                          final platform = (link['platform'] ?? 'Order').toString();
                          final cta = (link['cta_label'] ?? 'Order on $platform').toString();
                          final color = parseHexColor(link['brand_color']?.toString());
                          return FilledButton.icon(
                            onPressed: () => _openInAppCheckout({
                              'platform': platform,
                              'affiliate_url': link['affiliate_url'],
                            }),
                            style: FilledButton.styleFrom(
                              backgroundColor: color,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            icon: _buildStoreBadge(platform, color, size: 18),
                            label: Text(cta, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          );
                        }).toList(),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: (_suggestedProducts.isNotEmpty
                              ? _suggestedProducts
                              : _localSuggestionCatalog
                                  .where((e) =>
                                      e['title'] == 'Apple iPhone 15 (128GB)' ||
                                      e['title'] == 'Redmi 13C 5G (6GB, 128GB)' ||
                                      e['title'] == 'Amul Taaza Toned Milk 1L' ||
                                      e['title'] == 'Aashirvaad Shudh Chakki Atta 5kg')
                                  .map((e) => Map<String, dynamic>.from(e))
                                  .toList())
                          .map((s) {
                        return ActionChip(
                          label: Text(
                            (s['title'] ?? '').toString(),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF065F46),
                            ),
                          ),
                          backgroundColor: const Color(0xFFECFDF5),
                          side: const BorderSide(color: Color(0xFFA7F3D0)),
                          onPressed: () => _selectSuggestion(s),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Sleek & Compact "BEST DEAL • Save ₹X" Winner Card (Locked Canonical Product Image)
            if (!_loading && cheapest != null) ...[
              Builder(builder: (context) {
                final heroImg = _canonicalImageUrl.isNotEmpty
                    ? _canonicalImageUrl
                    : (cheapest['canonical_image_url'] ?? cheapest['image_url'] ?? '').toString();
                final rawTitle = (cheapest['product_name'] ?? '').toString();
                final packMatch = RegExp(
                  r'\b(\d+(?:\.\d+)?\s*(?:kg|g|gm|ml|l|ltr|gb|tb|pcs|pc|pack|can|cans))\b',
                  caseSensitive: false,
                ).firstMatch(rawTitle);
                final heroPackSize = (cheapest['pack_size'] ?? '').toString().trim().isNotEmpty
                    ? (cheapest['pack_size']).toString().trim()
                    : (packMatch?.group(1) ?? '1 Unit');
                final isWishlisted = widget.wishlist.any(
                  (w) =>
                      (w['product_name'] ?? '').toString().toLowerCase() ==
                      rawTitle.toLowerCase(),
                );
                final isPreferredWinner = cheapest['is_preferred_store'] == true ||
                    (widget.preferredStore != 'Auto' &&
                        (cheapest['platform'] ?? '').toString().toLowerCase() ==
                            widget.preferredStore.toLowerCase());
                return Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF065F46), Color(0xFF047857)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF065F46).withValues(alpha: 0.18),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'BEST DEAL • Save ₹${cheapest['cheapest_save_amount'] ?? cheapest['savings']}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                              if (isPreferredWinner)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF59E0B),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    '★ Usual Store',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 10.5,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                tooltip: 'Track Price Drop',
                                onPressed: () => widget.onToggleWishlist(cheapest),
                                icon: Icon(
                                  isWishlisted ? Icons.favorite : Icons.favorite_border,
                                  color: isWishlisted ? const Color(0xFFFCA5A5) : Colors.white,
                                  size: 19,
                                ),
                              ),
                              const SizedBox(width: 4),
                              InkWell(
                                onTap: () => _shareDealOnWhatsApp(cheapest),
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: Colors.white24),
                                  ),
                                  child: const Icon(Icons.share_outlined, color: Colors.white, size: 15),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _buildProductThumb(
                            heroImg,
                            parseHexColor(cheapest['brand_color']?.toString()),
                            74,
                            category: (cheapest['category'] ?? '').toString(),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    _buildStoreBadge(
                                      (cheapest['platform'] ?? '').toString(),
                                      parseHexColor(cheapest['brand_color']?.toString()),
                                      size: 18,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        '${cheapest['platform']} • ${cheapest['delivery_time']}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Color(0xFFD1FAE5),
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  rawTitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    height: 1.2,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        heroPackSize,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        '₹${cheapest['selling_price']}',
                                        style: const TextStyle(
                                          color: Color(0xFF065F46),
                                          fontSize: 16,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '₹${cheapest['mrp']}',
                                      style: const TextStyle(
                                        color: Color(0xFFA7F3D0),
                                        decoration: TextDecoration.lineThrough,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 40,
                              child: FilledButton(
                                onPressed: () => _openInAppCheckout(cheapest),
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: const Color(0xFF065F46),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                child: Text(
                                  (cheapest['category'] == 'food')
                                      ? 'Order on ${cheapest['platform']}'
                                      : 'Buy Cheapest (${cheapest['platform']})',
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 40,
                            child: OutlinedButton(
                              onPressed: () {
                                widget.onAddToBasket(rawTitle);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Added "$rawTitle" to Smart Basket'),
                                    duration: const Duration(seconds: 2),
                                  ),
                                );
                              },
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: const BorderSide(color: Colors.white54),
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              child: const Text(
                                '+ ADD',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
              if (_activeCoupons.isNotEmpty) ...[
                const SizedBox(height: 10),
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _activeCoupons.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final c = _activeCoupons[i];
                      final code = (c['code'] ?? '').toString();
                      return ActionChip(
                        avatar: const Icon(Icons.local_offer_outlined, size: 15, color: Color(0xFF047857)),
                        label: Text(
                          '${c['platform']}: $code (${c['title'] ?? c['discount_label'] ?? ''})',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                        ),
                        backgroundColor: const Color(0xFFECFDF5),
                        side: const BorderSide(color: Color(0xFFA7F3D0)),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: code));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Copied coupon code: $code')),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 16),
            ],

            // Server-Driven Sponsor Banner (Controlled Live from Admin Panel)
            if (!_loading &&
                (widget.adsConfig['ads_enabled'] ?? true) == true &&
                widget.adsConfig['custom_sponsor_enabled'] == true &&
                (widget.adsConfig['custom_sponsor_image_url'] ?? '')
                    .toString()
                    .trim()
                    .startsWith('http')) ...[
              InkWell(
                onTap: () {
                  final click =
                      (widget.adsConfig['custom_sponsor_click_url'] ?? '').toString().trim();
                  final uri = Uri.tryParse(click);
                  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
                    launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            ((widget.adsConfig['custom_sponsor_title'] ?? '').toString().trim().isNotEmpty)
                                ? widget.adsConfig['custom_sponsor_title'].toString().trim()
                                : 'Sponsored Offer',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const Text(
                            'SPONSORED',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF64748B),
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: double.infinity,
                          height: 120,
                          color: const Color(0xFFF8FAFC),
                          padding: const EdgeInsets.all(4),
                          child: CachedNetworkImage(
                            imageUrl:
                                widget.adsConfig['custom_sponsor_image_url'].toString().trim(),
                            fit: BoxFit.contain,
                            errorWidget: (_, __, ___) => const Center(
                              child: Icon(Icons.campaign_outlined, color: Color(0xFF64748B)),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Zepto/Blinkit-Style 2-Column Quick-Commerce Store Comparison Grid
            if (!_loading && otherDeals.isNotEmpty) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    widget.isHindi ? 'अन्य स्टोर ऑफर्स (लाइव तुलना)' : 'Compare Store Prices',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                  Text(
                    '${otherDeals.length} stores',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: otherDeals.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: 238,
                ),
                itemBuilder: (context, idx) {
                  final item = otherDeals[idx] as Map<String, dynamic>;
                  final color = parseHexColor(item['brand_color']?.toString());
                  final unifiedImg = _canonicalImageUrl.isNotEmpty
                      ? _canonicalImageUrl
                      : (item['canonical_image_url'] ?? item['image_url'] ?? '').toString();
                  final rawTitle = (item['product_name'] ?? '').toString();
                  final packMatch = RegExp(
                    r'\b(\d+(?:\.\d+)?\s*(?:kg|g|gm|ml|l|ltr|gb|tb|pcs|pc|pack|can|cans))\b',
                    caseSensitive: false,
                  ).firstMatch(rawTitle);
                  final packSizeTag = (item['pack_size'] ?? '').toString().trim().isNotEmpty
                      ? (item['pack_size']).toString().trim()
                      : (packMatch?.group(1) ?? '1 Unit');
                  final isPreferredRow = item['is_preferred_store'] == true ||
                      (widget.preferredStore != 'Auto' &&
                          (item['platform'] ?? '').toString().toLowerCase() ==
                              widget.preferredStore.toLowerCase());
                  return Container(
                    decoration: BoxDecoration(
                      color: isPreferredRow ? const Color(0xFFFFFBEB) : Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isPreferredRow ? const Color(0xFFF59E0B) : const Color(0xFFE2E8F0),
                        width: isPreferredRow ? 1.5 : 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.04),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Top Row: Store Badge + ETA + Prominent Top-Right Share Icon
                        Row(
                          children: [
                            _buildStoreBadge(
                              (item['platform'] ?? '').toString(),
                              color,
                              size: 18,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    (item['platform'] ?? '').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  Text(
                                    (item['delivery_time'] ?? '10 mins').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            InkWell(
                              onTap: () => _shareDealOnWhatsApp(item),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                ),
                                child: Icon(
                                  Icons.share_outlined,
                                  size: 14,
                                  color: color,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        // Centered Locked Canonical Product Image
                        Center(
                          child: _buildProductThumb(
                            unifiedImg,
                            color,
                            68,
                            category: (item['category'] ?? '').toString(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // Product Title (2 lines max)
                        Text(
                          rawTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1E293B),
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 4),
                        // Clear Pack Size Tag (e.g. "250 ml")
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            packSizeTag,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                        const Spacer(),
                        // Bottom Row: Bold Green Price Badge + Strikethrough MRP + Clean Outline "COMPARE / ADD" Pill Button
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFECFDF5),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: const Color(0xFFA7F3D0)),
                                    ),
                                    child: Text(
                                      '₹${item['selling_price']}',
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFF047857),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    'MRP ₹${item['mrp']}',
                                    style: const TextStyle(
                                      decoration: TextDecoration.lineThrough,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF94A3B8),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 4),
                            OutlinedButton(
                              onPressed: () => _openInAppCheckout(item),
                              onLongPress: () {
                                widget.onAddToBasket(rawTitle);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Added "$rawTitle" to Smart Basket'),
                                    duration: const Duration(seconds: 2),
                                  ),
                                );
                              },
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF047857),
                                backgroundColor: Colors.white,
                                side: const BorderSide(color: Color(0xFF059669), width: 1.2),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                minimumSize: const Size(0, 30),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              child: const Text(
                                'COMPARE / ADD',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.1,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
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
  final int liveSyncTick;
  final void Function(VoidCallback proceed) onBeforeVoucherOpen;

  const VoucherStoreTab({
    super.key,
    required this.liveSyncTick,
    required this.onBeforeVoucherOpen,
  });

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
  void didUpdateWidget(covariant VoucherStoreTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.liveSyncTick != widget.liveSyncTick) {
      _loadVouchers();
    }
  }

  @override
  void dispose() {
    _razorpay.clear();
    super.dispose();
  }

  Future<void> _loadVouchers() async {
    setState(() => _loading = true);
    try {
      final res = await liveApiGet('/api/vouchers', timeout: const Duration(seconds: 10));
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
  final String? authToken;
  final Map<String, dynamic>? authUser;
  final bool isHindi;
  final String preferredStore;
  final List<Map<String, dynamic>> wishlist;
  final Map<String, dynamic> appConfig;
  final Map<String, dynamic> walletData;
  final VoidCallback onShareAndEarn;
  final Future<Map<String, dynamic>?> Function([String?]) onRefreshWallet;
  final VoidCallback onOpenAuth;
  final VoidCallback onLogout;
  final ValueChanged<String> onPreferredStoreChanged;
  final VoidCallback onOpenAdmin;
  final String? availableUpdateVersion;
  final VoidCallback onCheckForUpdates;

  const ReferralWalletTab({
    super.key,
    required this.deviceId,
    required this.authToken,
    required this.authUser,
    required this.isHindi,
    required this.preferredStore,
    required this.wishlist,
    required this.appConfig,
    required this.walletData,
    required this.onShareAndEarn,
    required this.onRefreshWallet,
    required this.onOpenAuth,
    required this.onLogout,
    required this.onPreferredStoreChanged,
    required this.onOpenAdmin,
    this.availableUpdateVersion,
    required this.onCheckForUpdates,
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
        headers: {
          if (widget.authToken != null && widget.authToken!.isNotEmpty)
            'Authorization': 'Bearer ${widget.authToken}',
        },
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
    final totalSaved = ((widget.walletData['total_money_saved'] ?? widget.authUser?['total_money_saved'] ?? 0) as num).round();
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
        title: Text(
          widget.isHindi ? 'प्रोफ़ाइल, बचत और वॉलेट' : 'Profile & Savings',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          if (kAppMode == 'admin')
            IconButton(
              tooltip: 'Master Admin Panel',
              onPressed: widget.onOpenAdmin,
              icon: const Icon(Icons.admin_panel_settings_outlined),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => widget.onRefreshWallet(),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Cloud Account Sync Card (Zero-OTP Mobile+Password / Google)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: widget.authUser != null ? const Color(0xFFECFDF5) : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: widget.authUser != null ? const Color(0xFF6EE7B7) : const Color(0xFFE2E8F0),
                ),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: const Color(0xFF059669),
                    foregroundColor: Colors.white,
                    child: Icon(widget.authUser != null ? Icons.verified_user : Icons.person),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.authUser != null
                              ? '${widget.authUser!['full_name'] ?? 'Member'} (${widget.authUser!['mobile_number'] ?? ''})'
                              : (widget.isHindi ? 'क्लाउड वॉलेट सिंक करें' : 'Sync Your Wallet & Savings'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                        ),
                        Text(
                          widget.authUser != null
                              ? (widget.isHindi ? 'वॉलेट और पसंदीदा स्टोर क्लाउड पर सेव हैं' : 'Cloud-synced across devices')
                              : (widget.isHindi ? 'बिना OTP मोबाइल + पासवर्ड या Google से लॉगिन करें' : 'Zero-OTP Mobile + Password or Google Login'),
                          style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                        ),
                      ],
                    ),
                  ),
                  if (widget.authUser != null)
                    TextButton(onPressed: widget.onLogout, child: const Text('Sign Out'))
                  else
                    FilledButton(
                      onPressed: widget.onOpenAuth,
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                      child: Text(widget.isHindi ? 'लॉगिन' : 'Sign In'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Total Money Saved Meter + Preferred Store Selector
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF065F46),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.isHindi ? 'आपकी कुल बचत' : 'Lifetime Money Saved',
                          style: const TextStyle(color: Color(0xFFA7F3D0), fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '₹$totalSaved',
                          style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () {
                      Share.share('I have saved ₹$totalSaved with JhatpatCompare! Compare Blinkit, Zepto, Swiggy & Zomato: $kBaseUrl');
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF065F46),
                    ),
                    icon: const Icon(Icons.share, size: 16),
                    label: Text(widget.isHindi ? 'शेयर' : 'Share'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.isHindi ? 'मेरा पसंदीदा स्टोर (प्रोडक्ट फोटो व बैज)' : 'My Preferred Store',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: kPreferredStoreOptions.map((st) {
                      final active = widget.preferredStore == st;
                      return ChoiceChip(
                        label: Text(st, style: const TextStyle(fontSize: 11)),
                        selected: active,
                        selectedColor: const Color(0xFFD1FAE5),
                        onSelected: (_) => widget.onPreferredStoreChanged(st),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            if (widget.wishlist.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${widget.isHindi ? 'प्राइस ड्रॉप विशलिस्ट' : 'Tracked Wishlist'} (${widget.wishlist.length})',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    ...widget.wishlist.take(5).map((w) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  (w['product_name'] ?? '').toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ),
                              Text(
                                '₹${w['saved_price'] ?? 0} · ${w['platform'] ?? ''}',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF059669)),
                              ),
                            ],
                          ),
                        )),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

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
                  Text(
                      widget.authUser != null
                          ? 'Cloud-Synced Wallet Balance'
                          : 'Auto-Wallet Balance (No Login Needed)',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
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
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: widget.availableUpdateVersion != null
                      ? const Color(0xFFF59E0B)
                      : const Color(0xFFE2E8F0),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    widget.availableUpdateVersion != null
                        ? Icons.system_update_rounded
                        : Icons.verified_outlined,
                    color: widget.availableUpdateVersion != null
                        ? const Color(0xFFD97706)
                        : const Color(0xFF059669),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.availableUpdateVersion != null
                              ? 'Update Available: v${widget.availableUpdateVersion}'
                              : 'App Version: v$kCurrentAppVersion',
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          widget.availableUpdateVersion != null
                              ? 'Tap "Update Now" to install the latest release'
                              : 'Auto-checks GitHub Releases & Play Store',
                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    onPressed: widget.onCheckForUpdates,
                    style: FilledButton.styleFrom(
                      backgroundColor: widget.availableUpdateVersion != null
                          ? const Color(0xFFD97706)
                          : const Color(0xFF059669),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    child: Text(
                      widget.availableUpdateVersion != null ? 'Update Now' : 'Check Update',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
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
  final TextEditingController _admobAppOpenIdCtrl = TextEditingController();
  final TextEditingController _webAdsenseClientCtrl = TextEditingController();
  final TextEditingController _webAdsenseSlotCtrl = TextEditingController();
  final TextEditingController _sponsorTitleCtrl = TextEditingController();
  final TextEditingController _sponsorImgCtrl = TextEditingController();
  final TextEditingController _sponsorClickCtrl = TextEditingController();
  final TextEditingController _adRewardCtrl = TextEditingController(text: '2');
  final TextEditingController _refBonusCtrl = TextEditingController(text: '10');
  final TextEditingController _minWithdrawCtrl = TextEditingController(text: '500');
  final TextEditingController _minRefOrdersCtrl = TextEditingController(text: '1');

  // App Version Control controllers
  final TextEditingController _latestVersionCtrl = TextEditingController(text: '2.0.0');
  final TextEditingController _playStoreUrlCtrl = TextEditingController(text: kDefaultPlayStoreUrl);
  final TextEditingController _apkDownloadUrlCtrl = TextEditingController(text: kDefaultClientApkUrl);
  final TextEditingController _updateMsgCtrl = TextEditingController();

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
  List<dynamic> _leads = [];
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
  bool _forceUpdate = false;
  bool _autoSyncGithub = true;
  bool _notifyUsersOnVersionSave = true;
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
    _admobAppOpenIdCtrl.dispose();
    _webAdsenseClientCtrl.dispose();
    _webAdsenseSlotCtrl.dispose();
    _sponsorTitleCtrl.dispose();
    _sponsorImgCtrl.dispose();
    _sponsorClickCtrl.dispose();
    _adRewardCtrl.dispose();
    _refBonusCtrl.dispose();
    _minWithdrawCtrl.dispose();
    _minRefOrdersCtrl.dispose();
    _latestVersionCtrl.dispose();
    _playStoreUrlCtrl.dispose();
    _apkDownloadUrlCtrl.dispose();
    _updateMsgCtrl.dispose();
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
      final res = await liveApiGet('/api/admin/status', timeout: const Duration(seconds: 10));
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
      final res = await liveApiGet(
        '/api/admin/overview',
        headers: {'Authorization': authHeader},
        timeout: const Duration(seconds: 12),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final cfg = (data['config'] as Map<String, dynamic>?) ?? {};
        if (!mounted) return true;
        setState(() {
          _config = cfg;
          _stores = (data['stores'] as List<dynamic>?) ?? [];
          _vouchers = (data['vouchers'] as List<dynamic>?) ?? [];
          _users = (data['users'] as List<dynamic>?) ?? [];
          _leads = (data['leads'] as List<dynamic>?) ?? [];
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

          _adsEnabled = (cfg['enable_ads'] ?? cfg['ads_enabled'] ?? true) == true;
          _admobAppIdCtrl.text = (cfg['admob_app_id'] ?? kDefaultLiveAdmobAppId).toString();
          _admobBannerIdCtrl.text = (cfg['admob_banner_id'] ?? kDefaultLiveBannerAdUnitId).toString();
          _admobIdCtrl.text = (cfg['admob_interstitial_id'] ?? kDefaultLiveInterstitialAdUnitId).toString();
          _admobAppOpenIdCtrl.text = (cfg['admob_app_open_id'] ?? kDefaultLiveAppOpenAdUnitId).toString();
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
          _latestVersionCtrl.text = (cfg['latest_app_version'] ?? kCurrentAppVersion).toString();
          _forceUpdate = cfg['force_update'] == true;
          _autoSyncGithub = (cfg['auto_sync_github_releases'] ?? true) == true;
          _playStoreUrlCtrl.text = (cfg['play_store_url'] ?? kDefaultPlayStoreUrl).toString();
          _apkDownloadUrlCtrl.text = (cfg['apk_download_url'] ?? kDefaultClientApkUrl).toString();
          _updateMsgCtrl.text = (cfg['update_message'] ?? '').toString();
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
        _buildField(_admobBannerIdCtrl, 'AdMob Banner Ad Unit ID (Bottom Bar)'),
        _buildField(_admobIdCtrl, 'AdMob Interstitial Ad Unit ID (Every 3rd Search / Voucher)'),
        _buildField(_admobAppOpenIdCtrl, 'AdMob App Open Ad Unit ID (After Splash & 4h Resume)'),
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
                      'enable_ads': _adsEnabled,
                      'ads_enabled': _adsEnabled,
                      'admob_app_id': _admobAppIdCtrl.text.trim(),
                      'admob_banner_id': _admobBannerIdCtrl.text.trim(),
                      'admob_interstitial_id': _admobIdCtrl.text.trim(),
                      'admob_app_open_id': _admobAppOpenIdCtrl.text.trim(),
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
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'AdMob Live Diagnostics & Fallback Status',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                  ),
                  TextButton(
                    onPressed: () => setState(() {}),
                    child: const Text('Refresh Status', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
              Text('SDK Initialized: ${AdMobStatusLogger.initialized ? "YES" : "PENDING"}',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF334155))),
              Text('Banner Ad: ${AdMobStatusLogger.bannerStatus}',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF047857), fontWeight: FontWeight.w600)),
              Text('Interstitial Ad: ${AdMobStatusLogger.interstitialStatus}',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF047857), fontWeight: FontWeight.w600)),
              Text('App Open Ad: ${AdMobStatusLogger.appOpenStatus}',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF047857), fontWeight: FontWeight.w600)),
              if (AdMobStatusLogger.logs.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  AdMobStatusLogger.logs.take(5).join('\n'),
                  style: const TextStyle(fontSize: 10, fontFamily: 'monospace', color: Color(0xFF64748B)),
                ),
              ],
            ],
          ),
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
        const Divider(height: 32),
        const Text('App Version Control (Auto-Update)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text(
          'Control Google Play In-App Update & Version Popup for older APKs.',
          style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
        ),
        const SizedBox(height: 10),
        _buildField(_latestVersionCtrl, 'Latest App Version (e.g. 2.1.0)'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Auto-Sync GitHub Releases',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          subtitle: const Text('Automatically detect new APKs pushed to GitHub', style: TextStyle(fontSize: 12)),
          value: _autoSyncGithub,
          onChanged: (v) => setState(() => _autoSyncGithub = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            'Force Update: ${_forceUpdate ? 'ON' : 'OFF'}',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          subtitle: const Text('Block older APKs until updated', style: TextStyle(fontSize: 12)),
          value: _forceUpdate,
          onChanged: (v) => setState(() => _forceUpdate = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Send Update Notification to Users',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          subtitle: const Text('Notify users when version is saved', style: TextStyle(fontSize: 12)),
          value: _notifyUsersOnVersionSave,
          onChanged: (v) => setState(() => _notifyUsersOnVersionSave = v),
        ),
        _buildField(_playStoreUrlCtrl, 'Google Play Store URL'),
        _buildField(_apkDownloadUrlCtrl, 'Direct APK Download URL (GitHub Release)'),
        _buildField(_updateMsgCtrl, 'Update Popup Message'),
        FilledButton(
          onPressed: _busy
              ? null
              : () => _postAdminJson(
                    '/api/admin/settings/app-version',
                    {
                      'latest_app_version': _latestVersionCtrl.text.trim(),
                      'force_update': _forceUpdate,
                      'auto_sync_github_releases': _autoSyncGithub,
                      'notify_users': _notifyUsersOnVersionSave,
                      'force_notify': _notifyUsersOnVersionSave,
                      'play_store_url': _playStoreUrlCtrl.text.trim(),
                      'apk_download_url': _apkDownloadUrlCtrl.text.trim(),
                      'update_message': _updateMsgCtrl.text.trim(),
                    },
                    'App Version Control saved & notification pushed!',
                  ),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF059669),
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text('Save App Version Control', style: TextStyle(fontWeight: FontWeight.w700)),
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

    const tabs = ['Scrapers', 'Stores', 'Payments & Ads', 'Vouchers', 'Payouts', 'Broadcasts', 'Users & Leads'];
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
                  if (_sectionIndex == 5)
                    AdminBroadcastsSection(
                      baseUrl: kBaseUrl,
                      authHeader: _authHeader!,
                      onMessage: _showSnack,
                    ),
                  if (_sectionIndex == 6)
                    AdminLeadsSection(
                      baseUrl: kBaseUrl,
                      authHeader: _authHeader!,
                      leads: _leads,
                      onRefresh: () => _loadOverview(_authHeader!),
                      onMessage: _showSnack,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// PUSH & LOCAL NOTIFICATION SERVICE (Safe Firebase FCM + Price-Drop Alerts)
// ---------------------------------------------------------------------------
class JhatpatNotificationService {
  JhatpatNotificationService._();
  static final JhatpatNotificationService instance = JhatpatNotificationService._();

  final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  VoidCallback? _onUpdateNotificationTap;

  Future<void> init({
    required String baseUrl,
    required String deviceId,
    String pincode = '482001',
    VoidCallback? onUpdateNotificationTap,
  }) async {
    _onUpdateNotificationTap = onUpdateNotificationTap;
    if (_initialized) return;
    _initialized = true;

    try {
      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(android: androidSettings);
      await _local.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse resp) {
          if (resp.payload == '__APP_UPDATE__') {
            _onUpdateNotificationTap?.call();
          }
        },
      );
      final androidPlugin =
          _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.requestNotificationsPermission();
    } catch (_) {}

    // Safe Firebase init — never crashes if google-services.json is absent
    try {
      await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(alert: true, badge: true, sound: true);
      try {
        await messaging.subscribeToTopic('jhatpat_deals');
      } catch (_) {}

      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        try {
          await http
              .post(
                Uri.parse('$baseUrl/api/notifications/register-token'),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'device_id': deviceId,
                  'fcm_token': token,
                  'pincode': pincode,
                  'platform': 'android',
                }),
              )
              .timeout(const Duration(seconds: 8));
        } catch (_) {}
      }

      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        final msgType = (message.data['type'] ?? '').toString();
        final title = message.notification?.title ?? 'JhatpatCompare Deal Alert ⚡';
        final body = message.notification?.body ?? 'Fresh price drop available near you!';
        if (msgType == 'app_update' || message.data['deep_link_query'] == '__APP_UPDATE__') {
          showLocalAlert(title: title, body: body, payload: '__APP_UPDATE__');
          _onUpdateNotificationTap?.call();
        } else {
          showLocalAlert(title: title, body: body);
        }
      });

      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        if (message.data['type'] == 'app_update' || message.data['deep_link_query'] == '__APP_UPDATE__') {
          _onUpdateNotificationTap?.call();
        }
      });

      final initialMsg = await messaging.getInitialMessage();
      if (initialMsg != null &&
          (initialMsg.data['type'] == 'app_update' || initialMsg.data['deep_link_query'] == '__APP_UPDATE__')) {
        Future.delayed(const Duration(milliseconds: 500), () {
          _onUpdateNotificationTap?.call();
        });
      }
    } catch (_) {
      // Gracefully ignore when google-services.json is not yet configured
    }

    // Fallback poll of latest backend notification broadcast so users get alerts even without FCM
    _checkLatestBackendBroadcast(baseUrl);
  }

  Future<void> _checkLatestBackendBroadcast(String baseUrl) async {
    try {
      final res = await http
          .get(Uri.parse('$baseUrl/api/notifications'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return;
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final list = (decoded['notifications'] as List<dynamic>? ?? []);
      if (list.isEmpty) return;
      final latest = Map<String, dynamic>.from(list.first as Map);
      final latestId = (latest['id'] ?? '').toString();
      if (latestId.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      final seenId = prefs.getString('jhatpat_last_seen_notif_id') ?? '';
      if (seenId != latestId) {
        await prefs.setString('jhatpat_last_seen_notif_id', latestId);
        if (seenId.isNotEmpty) {
          final isUpdate = (latest['deep_link_query'] ?? latest['search_query'] ?? '').toString() == '__APP_UPDATE__';
          if (isUpdate) {
            _onUpdateNotificationTap?.call();
          } else {
            await showLocalAlert(
              title: (latest['title'] ?? 'JhatpatCompare Deal Alert ⚡').toString(),
              body: (latest['message'] ?? latest['body'] ?? 'Tap to compare today\'s lowest prices!').toString(),
            );
          }
        }
      }
    } catch (_) {}
  }

  Future<void> showAppUpdateNotification({
    required String latestVersion,
    required String message,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastNotified = prefs.getString('jhatpat_notified_app_version') ?? '';
      if (lastNotified == latestVersion) return;
      await prefs.setString('jhatpat_notified_app_version', latestVersion);
      final bodyText = message.trim().isNotEmpty
          ? '$message Tap to Update Now or choose Later.'
          : 'New version v$latestVersion is available! Tap to Update Now or choose Later.';
      await showLocalAlert(
        title: '🚀 JhatpatCompare Update v$latestVersion Available',
        body: bodyText,
        payload: '__APP_UPDATE__',
      );
    } catch (_) {}
  }

  Future<void> showLocalAlert({
    required String title,
    required String body,
    String? payload,
  }) async {
    try {
      const androidDetails = AndroidNotificationDetails(
        'jhatpat_deals_channel',
        'JhatpatCompare Deal Alerts',
        channelDescription: 'Live price drops, app updates, and daily deal broadcasts',
        importance: Importance.high,
        priority: Priority.high,
      );
      const details = NotificationDetails(android: androidDetails);
      await _local.show(
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
        title,
        body,
        details,
        payload: payload,
      );
    } catch (_) {}
  }

  Future<void> showPriceDropAlert({
    required String productName,
    required num oldPrice,
    required num newPrice,
    required String storeName,
  }) async {
    final drop = (oldPrice - newPrice).round();
    if (drop <= 0) return;
    await showLocalAlert(
      title: 'Price Dropped ₹$drop! 🔥',
      body: '$productName is now ₹$newPrice on $storeName (was ₹$oldPrice).',
    );
  }
}

// ---------------------------------------------------------------------------
// CAMERA BARCODE SCANNER SCREEN
// ---------------------------------------------------------------------------
class BarcodeScannerScreen extends StatefulWidget {
  final String baseUrl;
  final bool isHindi;

  const BarcodeScannerScreen({
    super.key,
    required this.baseUrl,
    required this.isHindi,
  });

  @override
  State<BarcodeScannerScreen> createState() => _BarcodeScannerScreenState();
}

class _BarcodeScannerScreenState extends State<BarcodeScannerScreen> {
  final MobileScannerController _scannerCtrl = MobileScannerController();
  final TextEditingController _manualCtrl = TextEditingController();
  bool _resolving = false;
  String? _statusMsg;

  @override
  void dispose() {
    _scannerCtrl.dispose();
    _manualCtrl.dispose();
    super.dispose();
  }

  Future<void> _lookupBarcode(String rawCode) async {
    final code = rawCode.trim();
    if (code.isEmpty || _resolving) return;
    setState(() {
      _resolving = true;
      _statusMsg = widget.isHindi ? 'बारकोड खोजा जा रहा है ($code)...' : 'Looking up barcode ($code)...';
    });

    try {
      final res = await http
          .get(Uri.parse('${widget.baseUrl}/api/barcode/${Uri.encodeComponent(code)}'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final found = data['found'] == true;
        final query = (data['search_query'] ?? data['product_name'] ?? '').toString().trim();
        if (found && query.isNotEmpty && mounted) {
          Navigator.of(context).pop(<String, String>{
            'query': query,
            'category': (data['category'] ?? 'grocery').toString(),
          });
          return;
        }
        if (mounted) {
          setState(() {
            _statusMsg = (data['message'] ?? 'Barcode not found. Try typing product name.').toString();
          });
        }
      } else if (mounted) {
        setState(() => _statusMsg = 'Could not resolve barcode (${res.statusCode}).');
      }
    } catch (_) {
      if (mounted) setState(() => _statusMsg = 'Network error while looking up barcode.');
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        title: Text(
          widget.isHindi ? 'बारकोड स्कैन करें' : 'Scan Product Barcode',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Toggle Flash',
            onPressed: () => _scannerCtrl.toggleTorch(),
            icon: const Icon(Icons.flash_on_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            flex: 3,
            child: Stack(
              children: [
                MobileScanner(
                  controller: _scannerCtrl,
                  onDetect: (capture) {
                    if (_resolving) return;
                    for (final barcode in capture.barcodes) {
                      final val = barcode.rawValue;
                      if (val != null && val.trim().isNotEmpty) {
                        _lookupBarcode(val.trim());
                        break;
                      }
                    }
                  },
                ),
                Center(
                  child: Container(
                    width: 240,
                    height: 140,
                    decoration: BoxDecoration(
                      border: Border.all(color: const Color(0xFF10B981), width: 3),
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
                if (_resolving)
                  Container(
                    color: Colors.black54,
                    child: const Center(
                      child: CircularProgressIndicator(color: Color(0xFF10B981)),
                    ),
                  ),
              ],
            ),
          ),
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_statusMsg != null) ...[
                  Text(
                    _statusMsg!,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _manualCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          hintText: widget.isHindi
                              ? 'या बारकोड नंबर डालें (उदा. 8901725111113)'
                              : 'Or enter barcode (e.g. 8901725111113)',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _resolving ? null : () => _lookupBarcode(_manualCtrl.text),
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                      child: Text(widget.isHindi ? 'खोजें' : 'Lookup'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// DEAL NOTIFICATIONS & PRICE ALERTS SCREEN
// ---------------------------------------------------------------------------
class DealsNotificationsScreen extends StatefulWidget {
  final String baseUrl;
  final bool isHindi;
  final ValueChanged<String> onSearchDeal;
  final VoidCallback? onTriggerUpdate;

  const DealsNotificationsScreen({
    super.key,
    required this.baseUrl,
    required this.isHindi,
    required this.onSearchDeal,
    this.onTriggerUpdate,
  });

  @override
  State<DealsNotificationsScreen> createState() => _DealsNotificationsScreenState();
}

class _DealsNotificationsScreenState extends State<DealsNotificationsScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await http
          .get(Uri.parse('${widget.baseUrl}/api/notifications'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200 && mounted) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final raw = (decoded['notifications'] as List<dynamic>? ?? []);
        setState(() {
          _items = raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(
          widget.isHindi ? 'डील अलर्ट्स और ऑफर' : 'Deal Alerts & Broadcasts',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF059669)))
          : _items.isEmpty
              ? Center(
                  child: Text(
                    widget.isHindi ? 'अभी कोई नया अलर्ट नहीं है।' : 'No deal alerts right now.',
                    style: const TextStyle(color: Color(0xFF64748B)),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(14),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) {
                    final n = _items[idx];
                    final title = (n['title'] ?? 'Hot Deal').toString();
                    final body = (n['message'] ?? n['body'] ?? '').toString();
                    final searchQ = (n['deep_link_query'] ?? n['search_query'] ?? '').toString().trim();
                    final dealUrl = (n['deep_link_url'] ?? n['deal_url'] ?? '').toString().trim();
                    void handleNotificationTap() {
                      if (searchQ == '__APP_UPDATE__') {
                        Navigator.of(context).pop();
                        if (widget.onTriggerUpdate != null) {
                          widget.onTriggerUpdate!();
                        } else if (dealUrl.startsWith('http')) {
                          final uri = Uri.tryParse(dealUrl);
                          if (uri != null) {
                            launchUrl(uri, mode: LaunchMode.externalApplication);
                          }
                        }
                      } else if (searchQ.isNotEmpty) {
                        Navigator.of(context).pop();
                        widget.onSearchDeal(searchQ);
                      } else if (dealUrl.startsWith('http')) {
                        final uri = Uri.tryParse(dealUrl);
                        if (uri != null) {
                          launchUrl(uri, mode: LaunchMode.externalApplication);
                        }
                      } else {
                        Navigator.of(context).pop();
                        widget.onSearchDeal(title);
                      }
                    }

                    return Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        onTap: handleNotificationTap,
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(7),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFECFDF5),
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    child: const Icon(
                                      Icons.notifications_active_rounded,
                                      color: Color(0xFF059669),
                                      size: 18,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      title,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  ),
                                  const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8), size: 20),
                                ],
                              ),
                              if (body.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  body,
                                  style: const TextStyle(fontSize: 13, color: Color(0xFF475569), height: 1.4),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  FilledButton.icon(
                                    onPressed: handleNotificationTap,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: const Color(0xFF059669),
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    ),
                                    icon: Icon(searchQ == '__APP_UPDATE__' ? Icons.system_update_rounded : Icons.search, size: 16),
                                    label: Text(
                                      searchQ == '__APP_UPDATE__'
                                          ? (widget.isHindi ? 'अभी अपडेट करें' : 'Update App')
                                          : (widget.isHindi ? 'डील तुलना करें' : 'Compare Deal'),
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                  if (dealUrl.startsWith('http')) ...[
                                    const SizedBox(width: 8),
                                    OutlinedButton.icon(
                                      onPressed: () {
                                        final uri = Uri.tryParse(dealUrl);
                                        if (uri != null) {
                                          launchUrl(uri, mode: LaunchMode.externalApplication);
                                        }
                                      },
                                      icon: const Icon(Icons.open_in_new, size: 15),
                                      label: Text(
                                        widget.isHindi ? 'ऑफर खोलें' : 'Open Offer',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

// ---------------------------------------------------------------------------
// DAILY SCRATCH CARD REWARD WIDGET (1x / IST Day)
// ---------------------------------------------------------------------------
class DailyScratchCardWidget extends StatefulWidget {
  final String baseUrl;
  final String deviceId;
  final String? authToken;
  final bool isHindi;
  final VoidCallback onRewardClaimed;

  const DailyScratchCardWidget({
    super.key,
    required this.baseUrl,
    required this.deviceId,
    required this.authToken,
    required this.isHindi,
    required this.onRewardClaimed,
  });

  @override
  State<DailyScratchCardWidget> createState() => _DailyScratchCardWidgetState();
}

class _DailyScratchCardWidgetState extends State<DailyScratchCardWidget> {
  bool _loading = true;
  bool _claiming = false;
  bool _claimedToday = false;
  num _rewardAmount = 0;
  String _rewardType = 'coins';
  String _couponCode = '';
  String _message = '';

  @override
  void initState() {
    super.initState();
    _checkStatus();
  }

  @override
  void didUpdateWidget(covariant DailyScratchCardWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deviceId != widget.deviceId || oldWidget.authToken != widget.authToken) {
      _checkStatus();
    }
  }

  Map<String, String> _headers() {
    return {
      'Content-Type': 'application/json',
      if (widget.authToken != null && widget.authToken!.isNotEmpty)
        'Authorization': 'Bearer ${widget.authToken}',
    };
  }

  void _applyRewardPayload(dynamic rawReward, Map<String, dynamic> rootData) {
    if (rawReward is Map) {
      final r = Map<String, dynamic>.from(rawReward);
      _rewardType = (r['reward_type'] ?? 'coins').toString();
      _rewardAmount = ((r['reward_value'] ?? 0) as num);
      _couponCode = (r['coupon_code'] ?? '').toString();
      _message = (r['reward_title'] ?? '').toString();
    } else if (rawReward is num) {
      _rewardAmount = rawReward;
      _message = (rootData['message'] ?? '').toString();
    } else {
      _rewardAmount = ((rootData['reward_amount'] ?? 0) as num);
      _message = (rootData['message'] ?? '').toString();
    }
  }

  Future<void> _checkStatus() async {
    if (widget.deviceId.isEmpty) return;
    setState(() => _loading = true);
    try {
      final uri = Uri.parse('${widget.baseUrl}/api/scratch-card/status')
          .replace(queryParameters: {'device_id': widget.deviceId});
      final res = await http.get(uri, headers: _headers()).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _claimedToday = data['claimed_today'] == true;
          _applyRewardPayload(data['today_reward'], data);
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _claim() async {
    if (_claiming || _claimedToday) return;
    setState(() => _claiming = true);
    try {
      final res = await http
          .post(
            Uri.parse('${widget.baseUrl}/api/scratch-card/claim'),
            headers: _headers(),
            body: jsonEncode({'device_id': widget.deviceId}),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _claimedToday = true;
          _applyRewardPayload(data['reward'], data);
        });
        widget.onRewardClaimed();
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _claiming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    final String claimedTitle = _rewardType == 'coupon' && _couponCode.isNotEmpty
        ? 'Unlocked Code: $_couponCode'
        : (widget.isHindi
            ? 'आज का बोनस ₹${_rewardAmount.round()} मिला!'
            : 'Won ₹${_rewardAmount.round()} Today!');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: _claimedToday
              ? [const Color(0xFFECFDF5), const Color(0xFFD1FAE5)]
              : [const Color(0xFFFEF3C7), const Color(0xFFFDE68A)],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _claimedToday ? const Color(0xFF6EE7B7) : const Color(0xFFF59E0B),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              _claimedToday ? Icons.celebration_rounded : Icons.card_giftcard_rounded,
              color: _claimedToday ? const Color(0xFF059669) : const Color(0xFFD97706),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _claimedToday
                      ? claimedTitle
                      : (widget.isHindi
                          ? 'डेली स्क्रैच कार्ड — ₹1 से ₹100 जीतें!'
                          : 'Daily Scratch Card — Win Coins & Coupons!'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _claimedToday
                      ? (_message.isNotEmpty
                          ? _message
                          : (widget.isHindi ? 'कल फिर नया स्क्रैच कार्ड खुलेगा' : 'Come back tomorrow for your next reward'))
                      : (widget.isHindi ? 'वॉलेट में तुरंत कैशबैक जोड़ें' : 'Tap to scratch & credit your wallet'),
                  style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                ),
              ],
            ),
          ),
          if (_claimedToday && _couponCode.isNotEmpty)
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _couponCode));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Copied coupon code: $_couponCode')),
                );
              },
              child: const Text('Copy', style: TextStyle(fontWeight: FontWeight.w800)),
            )
          else if (!_claimedToday)
            FilledButton(
              onPressed: _claiming ? null : _claim,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFD97706),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: Text(
                _claiming ? '...' : (widget.isHindi ? 'स्क्रैच करें' : 'Scratch'),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// TAB 2: SMART MULTI-ITEM BASKET OPTIMIZER + AI LIST / CART PHOTO SCANNER
// ---------------------------------------------------------------------------
class SmartBasketTab extends StatefulWidget {
  final String baseUrl;
  final String pincode;
  final bool isHindi;
  final List<Map<String, dynamic>> items;
  final ValueChanged<List<Map<String, dynamic>>> onItemsChanged;
  final void Function(String title, String url) onOpenCheckout;
  final void Function(num savingAmount, String storeName) onTrackSaving;

  const SmartBasketTab({
    super.key,
    required this.baseUrl,
    required this.pincode,
    required this.isHindi,
    required this.items,
    required this.onItemsChanged,
    required this.onOpenCheckout,
    required this.onTrackSaving,
  });

  @override
  State<SmartBasketTab> createState() => _SmartBasketTabState();
}

class _SmartBasketTabState extends State<SmartBasketTab> {
  final TextEditingController _addCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  bool _comparing = false;
  bool _scanning = false;
  Map<String, dynamic>? _comparison;
  String? _error;

  static const List<String> _quickStaples = [
    'Amul Taaza Toned Milk 1L',
    'Aashirvaad Shudh Chakki Atta 5kg',
    'Amul Malai Fresh Paneer 200g',
    'Tata Sampann Toor Dal 1kg',
    'Fortune Sunlite Sunflower Oil 1L',
    'Harvest Gold White Bread 400g',
  ];

  @override
  void dispose() {
    _addCtrl.dispose();
    super.dispose();
  }

  void _addItem(String rawName) {
    final name = rawName.trim();
    if (name.isEmpty) return;
    final next = widget.items.map((e) => Map<String, dynamic>.from(e)).toList();
    final idx = next.indexWhere((e) => (e['query'] ?? '').toString().toLowerCase() == name.toLowerCase());
    if (idx >= 0) {
      next[idx]['qty'] = ((next[idx]['qty'] ?? 1) as num).toInt() + 1;
    } else {
      next.add({'query': name, 'qty': 1});
    }
    _addCtrl.clear();
    widget.onItemsChanged(next);
  }

  void _updateQty(int idx, int delta) {
    final next = widget.items.map((e) => Map<String, dynamic>.from(e)).toList();
    final cur = ((next[idx]['qty'] ?? 1) as num).toInt() + delta;
    if (cur <= 0) {
      next.removeAt(idx);
    } else {
      next[idx]['qty'] = cur;
    }
    widget.onItemsChanged(next);
  }

  Future<void> _scanListImage(ImageSource source) async {
    try {
      final XFile? file = await _picker.pickImage(source: source, imageQuality: 78, maxWidth: 1280);
      if (file == null) return;
      setState(() {
        _scanning = true;
        _error = null;
      });
      final bytes = await File(file.path).readAsBytes();
      final b64 = base64Encode(bytes);
      final res = await http
          .post(
            Uri.parse('${widget.baseUrl}/api/scan-list'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'image_base64': b64,
              'mime_type': 'image/jpeg',
            }),
          )
          .timeout(const Duration(seconds: 25));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final detected = (data['items'] as List<dynamic>? ?? []);
        if (detected.isNotEmpty) {
          final next = widget.items.map((e) => Map<String, dynamic>.from(e)).toList();
          for (final raw in detected) {
            final item = raw as Map<String, dynamic>;
            final q = (item['query'] ?? item['name'] ?? '').toString().trim();
            final qty = ((item['qty'] ?? 1) as num).toInt().clamp(1, 20);
            if (q.isEmpty) continue;
            final existing = next.indexWhere((e) => e['query'].toString().toLowerCase() == q.toLowerCase());
            if (existing >= 0) {
              next[existing]['qty'] = ((next[existing]['qty'] ?? 1) as num).toInt() + qty;
            } else {
              next.add({'query': q, 'qty': qty});
            }
          }
          widget.onItemsChanged(next);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('AI detected ${detected.length} items! Comparing basket...')),
            );
          }
          await _compareBasket(overrideItems: next);
        } else if (mounted) {
          setState(() => _error = 'Could not read items from image. Try a clearer photo.');
        }
      } else if (mounted) {
        setState(() => _error = 'AI scan failed (${res.statusCode}).');
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to scan list right now.');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _compareBasket({List<Map<String, dynamic>>? overrideItems}) async {
    final activeItems = overrideItems ?? widget.items;
    if (activeItems.isEmpty) return;
    setState(() {
      _comparing = true;
      _error = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jhatpat_last_basket', jsonEncode(activeItems));

      final res = await http
          .post(
            Uri.parse('${widget.baseUrl}/api/basket/compare'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'pincode': widget.pincode,
              'items': activeItems,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200 && mounted) {
        setState(() {
          _comparison = jsonDecode(res.body) as Map<String, dynamic>;
        });
      } else if (mounted) {
        setState(() => _error = 'Could not compare basket (${res.statusCode}).');
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Network error comparing basket.');
    } finally {
      if (mounted) setState(() => _comparing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stores = (_comparison?['stores'] as List<dynamic>? ?? []);
    final bestStore = (_comparison?['best_store'] ?? _comparison?['cheapest_store']) as Map<String, dynamic>?;
    final maxSavings = ((_comparison?['max_savings'] ?? bestStore?['savings_vs_highest'] ?? 0) as num).round();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(
          widget.isHindi ? 'स्मार्ट बास्केट ऑप्टिमाइज़र' : 'Smart Basket Optimizer',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        actions: [
          if (widget.items.isNotEmpty)
            TextButton(
              onPressed: () {
                widget.onItemsChanged([]);
                setState(() => _comparison = null);
              },
              child: Text(widget.isHindi ? 'खाली करें' : 'Clear'),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          // Add Item + AI Photo Scan Bar
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _addCtrl,
                        onSubmitted: _addItem,
                        decoration: InputDecoration(
                          hintText: widget.isHindi
                              ? 'आइटम जोड़ें (उदा. Amul Milk 1L)'
                              : 'Add item (e.g. Amul Milk 1L, Atta 5kg)',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () => _addItem(_addCtrl.text),
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                      child: const Icon(Icons.add),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _scanning ? null : () => _scanListImage(ImageSource.camera),
                        icon: const Icon(Icons.camera_alt_outlined, size: 17),
                        label: Text(
                          widget.isHindi ? 'लिस्ट फोटो खींचें' : 'Scan List Photo',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _scanning ? null : () => _scanListImage(ImageSource.gallery),
                        icon: const Icon(Icons.photo_library_outlined, size: 17),
                        label: Text(
                          widget.isHindi ? 'कार्ट स्क्रीनशॉट' : 'Cart Screenshot',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_scanning) ...[
                  const SizedBox(height: 10),
                  const LinearProgressIndicator(color: Color(0xFF059669)),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _quickStaples.map((s) {
                    return ActionChip(
                      label: Text('+ ${s.split(' ').take(3).join(' ')}', style: const TextStyle(fontSize: 11)),
                      onPressed: () => _addItem(s),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          if (widget.items.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${widget.isHindi ? 'आपकी बास्केट' : 'Your Basket'} (${widget.items.length})',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  ...List.generate(widget.items.length, (i) {
                    final it = widget.items[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              (it['query'] ?? '').toString(),
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _updateQty(i, -1),
                            icon: const Icon(Icons.remove_circle_outline, size: 20),
                          ),
                          Text('${it['qty'] ?? 1}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _updateQty(i, 1),
                            icon: const Icon(Icons.add_circle_outline, size: 20, color: Color(0xFF059669)),
                          ),
                        ],
                      ),
                    );
                  }),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _comparing ? null : () => _compareBasket(),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.compare_arrows_rounded),
                    label: Text(
                      _comparing
                          ? (widget.isHindi ? 'सबसे सस्ता स्टोर खोज रहे हैं...' : 'Comparing across stores...')
                          : (widget.isHindi ? 'पूरी बास्केट तुलना करें' : 'Compare Full Basket'),
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.w600)),
          ],

          if (bestStore != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF065F46),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      maxSavings > 0
                          ? 'BEST BASKET • Save ₹$maxSavings'
                          : 'CHEAPEST BASKET WINNER',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        (bestStore['platform'] ?? '').toString(),
                        style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900),
                      ),
                      Text(
                        '₹${bestStore['grand_total']}',
                        style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Items: ₹${bestStore['items_subtotal']} + Delivery: ₹${bestStore['delivery_fee']} • ${bestStore['delivery_time']}',
                    style: const TextStyle(color: Color(0xFFD1FAE5), fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: () {
                            if (maxSavings > 0) {
                              widget.onTrackSaving(maxSavings, (bestStore['platform'] ?? '').toString());
                            }
                            final url = (bestStore['checkout_url'] ?? '').toString();
                            if (url.startsWith('http')) {
                              widget.onOpenCheckout('${bestStore['platform']} Basket', url);
                            }
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFF065F46),
                          ),
                          child: Text(
                            widget.isHindi
                                ? '${bestStore['platform']} पर ऑर्डर करें'
                                : 'Buy Cheapest on ${bestStore['platform']}',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: () {
                          Share.share(
                            'I just saved ₹$maxSavings on my grocery basket using JhatpatCompare! Best store: ${bestStore['platform']} at ₹${bestStore['grand_total']}.',
                          );
                        },
                        style: IconButton.styleFrom(backgroundColor: const Color(0xFF047857)),
                        icon: const Icon(Icons.share, color: Colors.white),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          if (stores.length > 1) ...[
            const SizedBox(height: 12),
            ...stores.skip(1).map((raw) {
              final st = raw as Map<String, dynamic>;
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
                          Text(
                            '${st['platform']} • ${st['delivery_time']}',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                          ),
                          Text(
                            'Matched ${st['matched_count']}/${st['total_requested']} items · Delivery ₹${st['delivery_fee']}',
                            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '₹${st['grand_total']}',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                        ),
                        if (((st['extra_vs_cheapest'] ?? 0) as num) > 0)
                          Text(
                            '+₹${st['extra_vs_cheapest']} more',
                            style: const TextStyle(fontSize: 11, color: Color(0xFFDC2626), fontWeight: FontWeight.w700),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// ZERO-OTP MOBILE (+91) + PASSWORD & GOOGLE CLOUD ACCOUNT SCREEN
// ---------------------------------------------------------------------------
class CloudAuthScreen extends StatefulWidget {
  final String baseUrl;
  final String deviceId;
  final String preferredStore;
  final bool isHindi;
  final void Function(String token, Map<String, dynamic> user) onAuthenticated;

  const CloudAuthScreen({
    super.key,
    required this.baseUrl,
    required this.deviceId,
    required this.preferredStore,
    required this.isHindi,
    required this.onAuthenticated,
  });

  @override
  State<CloudAuthScreen> createState() => _CloudAuthScreenState();
}

class _CloudAuthScreenState extends State<CloudAuthScreen> {
  String _mode = 'login'; // 'login' | 'signup' | 'google'
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _mobileCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();
  final TextEditingController _emailCtrl = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _mobileCtrl.dispose();
    _passCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      late http.Response res;
      if (_mode == 'signup') {
        res = await http
            .post(
              Uri.parse('${widget.baseUrl}/api/auth/register'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'full_name': _nameCtrl.text.trim(),
                'mobile_number': _mobileCtrl.text.trim(),
                'password': _passCtrl.text,
                'device_id': widget.deviceId,
                'preferred_store': widget.preferredStore == 'Auto' ? '' : widget.preferredStore,
              }),
            )
            .timeout(const Duration(seconds: 12));
      } else if (_mode == 'google') {
        res = await http
            .post(
              Uri.parse('${widget.baseUrl}/api/auth/google'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'full_name': _nameCtrl.text.trim(),
                'google_email': _emailCtrl.text.trim(),
                'mobile_number': _mobileCtrl.text.trim(),
                'password': _passCtrl.text,
                'device_id': widget.deviceId,
                'preferred_store': widget.preferredStore == 'Auto' ? '' : widget.preferredStore,
              }),
            )
            .timeout(const Duration(seconds: 12));
      } else {
        res = await http
            .post(
              Uri.parse('${widget.baseUrl}/api/auth/login'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'mobile_number': _mobileCtrl.text.trim(),
                'password': _passCtrl.text,
                'device_id': widget.deviceId,
              }),
            )
            .timeout(const Duration(seconds: 12));
      }

      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode == 200 && body['token'] != null && body['user'] != null) {
        final token = body['token'].toString();
        final user = Map<String, dynamic>.from(body['user'] as Map);
        widget.onAuthenticated(token, user);
        if (mounted) Navigator.of(context).pop();
      } else {
        setState(() => _error = (body['detail'] ?? 'Authentication failed. Check your details.').toString());
      }
    } catch (_) {
      setState(() => _error = 'Could not reach server. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(
          widget.isHindi ? 'क्लाउड अकाउंट सिंक (बिना OTP)' : 'Cloud Wallet Login (Zero-OTP)',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              widget.isHindi ? 'अभी छोड़ें ➔' : 'Skip for Now ➔',
              style: const TextStyle(
                color: Color(0xFF059669),
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.isHindi
                      ? 'वॉलेट, स्क्रैच रिवॉर्ड्स और पसंदीदा स्टोर को हमेशा सेव रखें'
                      : 'Keep your Wallet Balance, Scratch Rewards & Preferred Store synced across devices',
                  style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
                ),
                const SizedBox(height: 14),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'login', label: Text(widget.isHindi ? 'लॉगिन' : 'Sign In')),
                    ButtonSegment(value: 'signup', label: Text(widget.isHindi ? 'नया खाता' : 'Sign Up')),
                    const ButtonSegment(value: 'google', label: Text('Google')),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) => setState(() {
                    _mode = s.first;
                    _error = null;
                  }),
                ),
                const SizedBox(height: 16),
                if (_mode == 'signup' || _mode == 'google') ...[
                  TextField(
                    controller: _nameCtrl,
                    decoration: InputDecoration(
                      labelText: widget.isHindi ? 'पूरा नाम' : 'Full Name',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_mode == 'google') ...[
                  TextField(
                    controller: _emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: 'Google Email (e.g. name@gmail.com)',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _mobileCtrl,
                  keyboardType: TextInputType.phone,
                  maxLength: 10,
                  decoration: InputDecoration(
                    prefixText: '+91 ',
                    counterText: '',
                    labelText: widget.isHindi ? '10 अंकों का मोबाइल नंबर' : '10-Digit Mobile Number',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _passCtrl,
                  obscureText: _obscure,
                  decoration: InputDecoration(
                    labelText: widget.isHindi ? 'पासवर्ड (कम से कम 6 अक्षर)' : 'Password (min 6 chars)',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12, fontWeight: FontWeight.w600)),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(
                    _busy
                        ? 'Please wait...'
                        : _mode == 'signup'
                            ? 'Create Account & Sync Wallet'
                            : _mode == 'google'
                                ? 'Continue with Google & Link Mobile'
                                : 'Sign In & Restore Wallet',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  child: Text(
                    widget.isHindi ? 'बिना लॉगिन के जारी रखें (Skip for Now)' : 'Continue without Login (Skip for Now)',
                    style: const TextStyle(
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// ADMIN EXTRA SECTIONS: DEAL PUSH BROADCASTS + USERS & LEADS CRM
// ---------------------------------------------------------------------------
class AdminBroadcastsSection extends StatefulWidget {
  final String baseUrl;
  final String authHeader;
  final ValueChanged<String> onMessage;

  const AdminBroadcastsSection({
    super.key,
    required this.baseUrl,
    required this.authHeader,
    required this.onMessage,
  });

  @override
  State<AdminBroadcastsSection> createState() => _AdminBroadcastsSectionState();
}

class _AdminBroadcastsSectionState extends State<AdminBroadcastsSection> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _bodyCtrl = TextEditingController();
  final TextEditingController _queryCtrl = TextEditingController();
  final TextEditingController _urlCtrl = TextEditingController();
  bool _sending = false;
  List<Map<String, dynamic>> _list = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    _queryCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await http.get(Uri.parse('${widget.baseUrl}/api/notifications'));
      if (res.statusCode == 200 && mounted) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _list = (decoded['notifications'] as List<dynamic>? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _sendBroadcast() async {
    if (_titleCtrl.text.trim().isEmpty || _bodyCtrl.text.trim().isEmpty) {
      widget.onMessage('Enter title and message first.');
      return;
    }
    setState(() => _sending = true);
    try {
      final res = await http.post(
        Uri.parse('${widget.baseUrl}/api/admin/notifications/broadcast'),
        headers: {
          'Authorization': widget.authHeader,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'title': _titleCtrl.text.trim(),
          'message': _bodyCtrl.text.trim(),
          'deep_link_query': _queryCtrl.text.trim(),
          'deep_link_url': _urlCtrl.text.trim(),
        }),
      );
      if (res.statusCode == 200) {
        _titleCtrl.clear();
        _bodyCtrl.clear();
        _queryCtrl.clear();
        _urlCtrl.clear();
        widget.onMessage('Deal broadcast sent to all users!');
        await _load();
      } else {
        widget.onMessage('Broadcast failed (${res.statusCode}).');
      }
    } catch (_) {
      widget.onMessage('Network error sending broadcast.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Send Deal Push Broadcast', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        TextField(
          controller: _titleCtrl,
          decoration: InputDecoration(labelText: 'Alert Title (e.g. Amul Paneer ₹79 Flash Deal!)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _bodyCtrl,
          maxLines: 2,
          decoration: InputDecoration(labelText: 'Deal Message', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _queryCtrl,
          decoration: InputDecoration(labelText: 'Optional Product Search Query', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _urlCtrl,
          decoration: InputDecoration(labelText: 'Optional Deal Link (https://...)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _sending ? null : _sendBroadcast,
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
          icon: const Icon(Icons.campaign_rounded),
          label: Text(_sending ? 'Sending...' : 'Broadcast Deal Alert'),
        ),
        const SizedBox(height: 18),
        Text('Recent Broadcasts (${_list.length})', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        ..._list.map((n) => Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text((n['title'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text((n['message'] ?? n['body'] ?? '').toString(), style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
                ],
              ),
            )),
      ],
    );
  }
}

class AdminLeadsSection extends StatefulWidget {
  final String baseUrl;
  final String authHeader;
  final List<dynamic> leads;
  final VoidCallback onRefresh;
  final ValueChanged<String> onMessage;

  const AdminLeadsSection({
    super.key,
    required this.baseUrl,
    required this.authHeader,
    required this.leads,
    required this.onRefresh,
    required this.onMessage,
  });

  @override
  State<AdminLeadsSection> createState() => _AdminLeadsSectionState();
}

class _AdminLeadsSectionState extends State<AdminLeadsSection> {
  String _search = '';

  Future<void> _resetUserPassword(dynamic userId, String userName) async {
    final ctrl = TextEditingController();
    final newPass = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reset Password for $userName', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(labelText: 'New Temporary Password (min 6 chars)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (newPass == null || newPass.length < 6) return;

    try {
      final res = await http.post(
        Uri.parse('${widget.baseUrl}/api/admin/users/$userId/reset-password'),
        headers: {
          'Authorization': widget.authHeader,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'new_password': newPass}),
      );
      if (res.statusCode == 200) {
        widget.onMessage('Password reset for $userName.');
      } else {
        widget.onMessage('Reset failed (${res.statusCode}).');
      }
    } catch (_) {
      widget.onMessage('Network error resetting password.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.leads.where((raw) {
      if (_search.trim().isEmpty) return true;
      final q = _search.trim().toLowerCase();
      final u = raw as Map<String, dynamic>;
      return '${u['full_name'] ?? ''} ${u['mobile_number'] ?? ''} ${u['google_email'] ?? u['email'] ?? ''} ${u['preferred_store'] ?? ''}'
          .toLowerCase()
          .contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Registered Users & Leads (${widget.leads.length})',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            OutlinedButton.icon(
              onPressed: () {
                final uri = Uri.tryParse('${widget.baseUrl}/admin');
                if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
              },
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('CSV Export', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          onChanged: (v) => setState(() => _search = v),
          decoration: InputDecoration(
            hintText: 'Search by name, mobile, email, or preferred store...',
            prefixIcon: const Icon(Icons.search, size: 18),
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        const SizedBox(height: 10),
        if (filtered.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: Text('No registered leads yet.', style: TextStyle(color: Color(0xFF64748B)))),
          )
        else
          ...filtered.map((raw) {
            final u = raw as Map<String, dynamic>;
            final name = (u['full_name'] ?? 'Guest User').toString();
            final mobile = (u['mobile_number'] ?? 'N/A').toString();
            final email = (u['google_email'] ?? u['email'] ?? '').toString();
            final pref = (u['preferred_store'] ?? 'Auto').toString();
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
                        Text('$name • $mobile', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                        if (email.isNotEmpty)
                          Text(email, style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                        const SizedBox(height: 2),
                        Text(
                          'Wallet: ₹${u['balance'] ?? 0} · Saved: ₹${u['total_money_saved'] ?? 0} · Usual: ${pref.isEmpty ? 'Auto' : pref}',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF047857), fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => _resetUserPassword(u['id'], name),
                    child: const Text('Reset PW', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }
}
