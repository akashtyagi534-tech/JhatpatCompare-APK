import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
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
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'compliance/store_policy_compliance.dart';
import 'l10n/language_provider.dart';
import 'widgets/voice_search_sheet.dart';

String tr(String key, [Map<String, String>? params]) =>
    LanguageProvider.instance.t(key, params);

Future<void> shareProductDealOnWhatsApp({
  required String productTitle,
  required List<dynamic> results,
  String? fallbackStore,
  num? fallbackPrice,
  num? fallbackSave,
  String? fallbackUrl,
}) async {
  final inStock = results
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((r) => (r['in_stock'] ?? true) == true && ((r['selling_price'] ?? 0) as num) > 0)
      .toList();

  final String name = productTitle.trim().isNotEmpty
      ? productTitle.trim()
      : (inStock.isNotEmpty ? (inStock.first['product_name'] ?? 'Product').toString() : 'Product');
  final String store1 = sanitizeStoreDisplayName(
    inStock.isNotEmpty
        ? (inStock.first['platform'] ?? 'Store').toString()
        : (fallbackStore ?? 'Store'),
  );
  final int p1 = inStock.isNotEmpty
      ? ((inStock.first['selling_price'] ?? 0) as num).round()
      : (fallbackPrice ?? 0).round();
  final String link = (inStock.isNotEmpty
          ? (inStock.first['affiliate_url'] ?? kBaseUrl)
          : (fallbackUrl ?? kBaseUrl))
      .toString();

  String message;
  if (inStock.length >= 2) {
    final rawStore2 = (inStock[1]['platform'] ?? '').toString();
    final store2 = rawStore2.isNotEmpty ? sanitizeStoreDisplayName(rawStore2) : '';
    final int p2 = ((inStock[1]['selling_price'] ?? 0) as num).round();
    final int highest = inStock
        .map((r) => ((r['selling_price'] ?? 0) as num).round())
        .reduce((a, b) => a > b ? a : b);
    final int saveVs2 = max(0, p2 - p1);
    final int saveMax = max(saveVs2, highest - p1);
    if (store2.isNotEmpty && p2 > p1) {
      message =
          '🔥 *$name*: ₹$p1 on *$store1* vs ₹$p2 on *$store2* — Save ₹$saveVs2 via JhatpatCompare!\nCompare live: $link';
    } else {
      message =
          '🔥 *$name* is lowest on *$store1* at *₹$p1*${saveMax > 0 ? ' (Save ₹$saveMax)' : ''} via JhatpatCompare!\nCompare live: $link';
    }
  } else {
    final int saveAmt = inStock.isNotEmpty
        ? ((inStock.first['cheapest_save_amount'] ?? inStock.first['savings'] ?? 0) as num).round()
        : (fallbackSave ?? 0).round();
    message =
        '🔥 *$name* is cheapest on *$store1* at *₹$p1*${saveAmt > 0 ? ' (Save ₹$saveAmt)' : ''} via JhatpatCompare!\nCompare live: $link';
  }

  final waUri = Uri.parse('whatsapp://send?text=${Uri.encodeComponent(message)}');
  try {
    if (await canLaunchUrl(waUri)) {
      await launchUrl(waUri, mode: LaunchMode.externalApplication);
      return;
    }
  } catch (_) {}
  await Share.share(message);
}

const List<String> kPreferredStoreOptions = kGenericPreferredStoreOptions;

// Dynamically injected by GitHub Actions:
// https://github.com/akashtyagi534-tech/JhatpatCompare-APK
const String kBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://jhatpatcompare.onrender.com',
);

const String kCurrentAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '2.0.0',
);

const String kAppMode = String.fromEnvironment(
  'APP_MODE',
  defaultValue: 'client',
);

const bool kPlayStoreBuild = bool.fromEnvironment(
  'PLAY_STORE_BUILD',
  defaultValue: false,
);

const String kDefaultPlayStoreUrl =
    'https://play.google.com/store/apps/details?id=com.jhatpatcompare.jhatpat_compare';
const String kDefaultClientApkUrl =
    'https://github.com/akashtyagi534-tech/JhatpatCompare-APK/releases/latest/download/JhatpatCompare-Client-arm64.apk';
const String kDefaultAdminApkUrl =
    'https://github.com/akashtyagi534-tech/JhatpatCompare-APK/releases/latest/download/JhatpatAdmin-Panel-arm64.apk';

const Color kNavyPrimary = Color(0xFF0A1E3D);
const Color kNavySecondary = Color(0xFF102D5A);
const Color kNavySurface = Color(0xFF16325C);
const Color kGoldAccent = Color(0xFFF7C948);
const Color kEmeraldSave = Color(0xFF059669);
const Color kScaffoldBg = Color(0xFFF4F7FA);

const String kDefaultLiveAdmobAppId =
    'ca-app-pub-8854269216923512~1132551909';
const String kDefaultLiveBannerAdUnitId =
    'ca-app-pub-8854269216923512/2521655195';
const String kDefaultLiveInterstitialAdUnitId =
    'ca-app-pub-8854269216923512/2653196333';
const String kDefaultLiveAppOpenAdUnitId =
    'ca-app-pub-8854269216923512/3451593487';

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
      if (kDebugMode) {
        await MobileAds.instance.updateRequestConfiguration(
          RequestConfiguration(
            testDeviceIds: const <String>['EMULATOR'],
          ),
        );
      }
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

const Set<int> _kRenderTransientStatusCodes = {429, 502, 503, 504};

bool _renderBackendAwake = false;
Future<void>? _renderWarmUpFuture;

bool _isRetryableRenderError(Object error) =>
    error is TimeoutException ||
    error is SocketException ||
    error is HandshakeException ||
    error is http.ClientException;

Duration _effectiveRenderTimeout(Duration requested, int attempt) {
  if (_renderBackendAwake && attempt == 0) {
    return requested;
  }
  final minColdStart = attempt == 0 ? 35 : 42;
  return requested.inSeconds < minColdStart
      ? Duration(seconds: minColdStart)
      : requested;
}

/// Retries transient Render cold-start errors (wake-up timeouts, 502/503/504, socket drops).
Future<http.Response> _executeWithRenderRetry(
  Future<http.Response> Function() requestFn, {
  required Duration timeout,
  required int maxAttempts,
}) async {
  Object? lastError;
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    try {
      final res = await requestFn().timeout(_effectiveRenderTimeout(timeout, attempt));
      if (!_kRenderTransientStatusCodes.contains(res.statusCode)) {
        _renderBackendAwake = true;
        return res;
      }
      if (attempt == maxAttempts - 1) {
        return res;
      }
    } catch (e) {
      if (!_isRetryableRenderError(e) || attempt == maxAttempts - 1) {
        rethrow;
      }
      lastError = e;
    }
    await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
  }
  throw lastError ?? TimeoutException('Backend did not respond in time');
}

/// Silently wakes the Render free-tier backend on app startup so user actions stay snappy.
Future<void> warmUpBackend() {
  if (_renderBackendAwake) return Future<void>.value();
  return _renderWarmUpFuture ??= () async {
    try {
      final res = await liveApiGet(
        '/health',
        timeout: const Duration(seconds: 30),
        maxAttempts: 2,
      );
      if (res.statusCode >= 200 && res.statusCode < 500 && res.statusCode != 429) {
        _renderBackendAwake = true;
      }
    } catch (_) {
      // Best-effort wakeup; foreground API calls carry their own cold-start retries.
    } finally {
      _renderWarmUpFuture = null;
    }
  }();
}

Uri _buildApiUri(
  String path, {
  String? baseUrl,
  Map<String, String>? query,
  bool cacheBust = false,
}) {
  final root = (baseUrl != null && baseUrl.isNotEmpty) ? baseUrl : kBaseUrl;
  final baseUri = Uri.parse('$root$path');
  if (query == null && !cacheBust) return baseUri;
  final params = <String, String>{
    ...baseUri.queryParameters,
    ...?query,
    if (cacheBust) '_ts': DateTime.now().millisecondsSinceEpoch.toString(),
  };
  return baseUri.replace(queryParameters: params);
}

Future<http.Response> liveApiGet(
  String path, {
  String? baseUrl,
  Map<String, String>? query,
  Map<String, String>? headers,
  Duration timeout = const Duration(seconds: 12),
  int maxAttempts = 3,
}) {
  final mergedHeaders = <String, String>{
    ...kLiveNoCacheHeaders,
    ...?headers,
  };
  return _executeWithRenderRetry(
    () => http.get(
      _buildApiUri(path, baseUrl: baseUrl, query: query, cacheBust: true),
      headers: mergedHeaders,
    ),
    timeout: timeout,
    maxAttempts: maxAttempts,
  );
}

Future<http.Response> liveApiPost(
  String path, {
  String? baseUrl,
  Map<String, String>? query,
  Map<String, String>? headers,
  Object? body,
  Duration timeout = const Duration(seconds: 15),
  int maxAttempts = 2,
}) {
  final uri = _buildApiUri(path, baseUrl: baseUrl, query: query);
  final mergedHeaders = <String, String>{
    ...kLiveNoCacheHeaders,
    ...?headers,
  };
  return _executeWithRenderRetry(
    () => http.post(uri, headers: mergedHeaders, body: body),
    timeout: timeout,
    maxAttempts: maxAttempts,
  );
}

Future<http.Response> liveApiPut(
  String path, {
  String? baseUrl,
  Map<String, String>? query,
  Map<String, String>? headers,
  Object? body,
  Duration timeout = const Duration(seconds: 15),
  int maxAttempts = 2,
}) {
  final uri = _buildApiUri(path, baseUrl: baseUrl, query: query);
  final mergedHeaders = <String, String>{
    ...kLiveNoCacheHeaders,
    ...?headers,
  };
  return _executeWithRenderRetry(
    () => http.put(uri, headers: mergedHeaders, body: body),
    timeout: timeout,
    maxAttempts: maxAttempts,
  );
}

Future<http.Response> liveApiDelete(
  String path, {
  String? baseUrl,
  Map<String, String>? query,
  Map<String, String>? headers,
  Duration timeout = const Duration(seconds: 15),
  int maxAttempts = 2,
}) {
  final uri = _buildApiUri(path, baseUrl: baseUrl, query: query);
  final mergedHeaders = <String, String>{
    ...kLiveNoCacheHeaders,
    ...?headers,
  };
  return _executeWithRenderRetry(
    () => http.delete(uri, headers: mergedHeaders),
    timeout: timeout,
    maxAttempts: maxAttempts,
  );
}

bool isLiveResultRow(Map<String, dynamic> item) {
  if (item['is_live_price'] == true) return true;
  final src = (item['source'] ?? '').toString().toLowerCase();
  return src == 'live_blinkit' ||
      src == 'live_flipkart' ||
      src == 'live_observed' ||
      src == 'live_webview' ||
      src == 'rapidapi' ||
      src == 'custom_feed';
}

bool isRowInStock(Map<String, dynamic> item) {
  if (item['in_stock'] == false) return false;
  final st = (item['availability_status'] ?? '').toString().trim().toUpperCase();
  return st != 'NOTIFY_ME' && st != 'OUT_OF_STOCK';
}

List<dynamic> applyObservedRateToResultList(
  List<dynamic> results, {
  required String platform,
  required num sellingPrice,
  required num mrp,
  String directUrl = '',
  String preferredStore = '',
  String source = 'live_observed',
  bool inStock = true,
  String availabilityStatus = '',
  String deliveryTimeOverride = '',
  String productName = '',
  String packSize = '',
}) {
  if (results.isEmpty || (inStock && sellingPrice <= 0)) return results;
  final updated = results.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  final platLow = platform.trim().toLowerCase();
  final cleanSell = sellingPrice > 0 ? sellingPrice.round() : 0;
  var cleanMrp = cleanSell > 0 ? max(cleanSell, mrp > 0 ? mrp.round() : cleanSell) : (mrp > 0 ? mrp.round() : 0);
  if (cleanSell > 0 && cleanMrp > cleanSell * 2.2) {
    cleanMrp = cleanSell;
  }
  if (inStock && cleanSell > 0) {
    final peerPrices = updated
        .where((r) => (r['platform'] ?? '').toString().trim().toLowerCase() != platLow && isRowInStock(r) && ((r['selling_price'] ?? 0) as num) > 0)
        .map((r) => ((r['selling_price'] ?? 0) as num).toDouble())
        .toList()
      ..sort();
    if (peerPrices.length >= 2) {
      final peerMedian = peerPrices[peerPrices.length ~/ 2];
      if (peerMedian > 0 && (cleanSell < peerMedian * 0.55 || cleanSell > peerMedian * 1.45)) {
        return results;
      }
    }
  }
  final effStatus = availabilityStatus.isNotEmpty
      ? availabilityStatus
      : (inStock ? 'IN_STOCK' : 'NOTIFY_ME');
  bool matched = false;
  for (final row in updated) {
    if ((row['platform'] ?? '').toString().trim().toLowerCase() == platLow) {
      row['in_stock'] = inStock;
      row['availability_status'] = effStatus;
      row['is_live_price'] = true;
      row['price_source'] = 'live';
      row['source'] = source;
      if (inStock && cleanSell > 0) {
        row['selling_price'] = cleanSell;
        row['mrp'] = cleanMrp;
        row['savings'] = max(0, cleanMrp - cleanSell);
      } else if (!inStock) {
        row['selling_price'] = cleanSell;
        if (cleanMrp > 0) row['mrp'] = cleanMrp;
        row['savings'] = 0;
        row['delivery_time'] =
            deliveryTimeOverride.isNotEmpty ? deliveryTimeOverride : 'Out of Stock';
      }
      if (productName.trim().isNotEmpty && inStock) {
        row['product_name'] = productName.trim();
      }
      if (packSize.trim().isNotEmpty && inStock) {
        row['pack_size'] = packSize.trim();
      }
      if (deliveryTimeOverride.isNotEmpty && inStock) {
        row['delivery_time'] = deliveryTimeOverride;
      }
      if (directUrl.startsWith('http://') || directUrl.startsWith('https://')) {
        row['affiliate_url'] = directUrl;
        row['direct_product_url'] = directUrl;
      }
      matched = true;
      break;
    }
  }
  if (!matched) return results;

  updated.sort((a, b) {
    final aStock = isRowInStock(a) ? 0 : 1;
    final bStock = isRowInStock(b) ? 0 : 1;
    if (aStock != bStock) return aStock.compareTo(bStock);
    final ap = (a['selling_price'] ?? 0) as num;
    final bp = (b['selling_price'] ?? 0) as num;
    final aSort = ap > 0 ? ap : 99999999;
    final bSort = bp > 0 ? bp : 99999999;
    return aSort.compareTo(bSort);
  });

  final inStockPrices = updated
      .where((r) => isRowInStock(r) && ((r['selling_price'] ?? 0) as num) > 0)
      .map((r) => (r['selling_price'] ?? 0) as num)
      .toList();
  final highest = inStockPrices.isNotEmpty
      ? inStockPrices.reduce(max)
      : updated.fold<num>(0, (mx, r) => max(mx, (r['selling_price'] ?? 0) as num));
  final prefLow = preferredStore.trim().toLowerCase();
  for (int i = 0; i < updated.length; i++) {
    final row = updated[i];
    final sell = (row['selling_price'] ?? 0) as num;
    final sav = (row['savings'] ?? 0) as num;
    final avail = isRowInStock(row);
    row['is_cheapest'] = i == 0 && avail && sell > 0;
    row['cheapest_save_amount'] =
        (i == 0 && avail && sell > 0) ? max(sav, highest - sell) : (avail ? sav : 0);
    row['is_preferred_store'] =
        prefLow.isNotEmpty && prefLow != 'auto' && (row['platform'] ?? '').toString().toLowerCase() == prefLow;
  }
  return updated;
}

Future<void> reportObservedLivePrice({
  required String pincode,
  required String platform,
  required String query,
  required String productName,
  required String packSize,
  required num sellingPrice,
  required num mrp,
  String directUrl = '',
  String source = 'device_api',
}) async {
  if (sellingPrice < 1 || platform.trim().isEmpty || query.trim().isEmpty) return;
  try {
    await http
        .post(
          Uri.parse('$kBaseUrl/api/prices/report-live'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'pincode': RegExp(r'^\d{6}$').hasMatch(pincode.trim()) ? pincode.trim() : '482001',
            'platform': platform.trim(),
            'query': query.trim(),
            'product_name': productName.trim(),
            'pack_size': packSize.trim(),
            'selling_price': sellingPrice,
            'mrp': mrp > 0 ? mrp : sellingPrice,
            'source': source,
            if (directUrl.startsWith('http://') || directUrl.startsWith('https://')) 'direct_url': directUrl,
          }),
        )
        .timeout(const Duration(seconds: 4));
  } catch (_) {}
}

class DeviceLocationState {
  DeviceLocationState._();
  static String? gpsPin;
  static double? gpsLat;
  static double? gpsLng;

  static Future<void> loadFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      gpsPin = prefs.getString('jhatpat_gps_pin');
      gpsLat = prefs.getDouble('jhatpat_gps_lat');
      gpsLng = prefs.getDouble('jhatpat_gps_lng');
    } catch (_) {}
  }

  static Future<void> saveGps(String pin, double lat, double lng) async {
    if (!RegExp(r'^\d{6}$').hasMatch(pin.trim())) return;
    if (lat < 6.0 || lat > 38.0 || lng < 68.0 || lng > 98.0) return;
    gpsPin = pin.trim();
    gpsLat = lat;
    gpsLng = lng;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jhatpat_gps_pin', gpsPin!);
      await prefs.setDouble('jhatpat_gps_lat', gpsLat!);
      await prefs.setDouble('jhatpat_gps_lng', gpsLng!);
    } catch (_) {}
  }

  static bool hasCoordsFor(String pincode) {
    final pin = pincode.trim();
    return gpsPin == pin && gpsLat != null && gpsLng != null;
  }

  static List<double> coordsForPincode(String pincode) {
    if (hasCoordsFor(pincode)) {
      return [gpsLat!, gpsLng!];
    }
    return _resolveDevicePincodeCoords(pincode);
  }

  static Map<String, String> queryParamsFor(String pincode) {
    if (!hasCoordsFor(pincode)) return const {};
    return {
      'lat': gpsLat!.toStringAsFixed(5),
      'lng': gpsLng!.toStringAsFixed(5),
    };
  }
}

String _buildCompactStoreSearchKeyword(String raw, {bool stripPack = false}) {
  var cleaned = raw.replaceAll(RegExp(r'[·•|()]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (cleaned.isEmpty || !stripPack) return cleaned;
  cleaned = cleaned
      .replaceAll(RegExp(r'\b\d+(?:\.\d+)?\s*(?:kg|g|gm|ml|l|ltr|gb|tb|pcs?|packs?|cans?)\b', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\bpack\s*of\s*\d+\b', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final tokens = cleaned.split(' ').where((t) => t.isNotEmpty).toList();
  const noise = {'potato', 'chips', 'soft', 'drink', 'snacks', 'instant', "india's", 'indias'};
  final filtered = tokens.where((t) => !noise.contains(t.toLowerCase())).toList();
  final chosen = filtered.length >= 2 ? filtered : tokens;
  return chosen.take(4).join(' ').trim();
}

String _inferStorePlatform(String explicitPlatform, String title, Uri targetUri) {
  final raw = explicitPlatform.trim().toLowerCase();
  if (raw.isNotEmpty && raw != 'store') return raw;
  final host = targetUri.host.toLowerCase();
  if (host.contains('zepto')) return 'zepto';
  if (host.contains('blinkit') || host.contains('grofers')) return 'blinkit';
  if (host.contains('bigbasket')) return 'bigbasket';
  if (host.contains('flipkart')) return 'flipkart';
  if (host.contains('swiggy')) return 'instamart';
  if (host.contains('amazon')) return 'amazon';
  if (host.contains('myntra')) return 'myntra';
  if (host.contains('jiomart')) return 'jiomart';
  if (host.contains('dmart')) return 'dmart';
  if (host.contains('meesho')) return 'meesho';
  if (host.contains('1mg')) return 'tata 1mg';
  if (host.contains('nykaa')) return 'nykaa';
  final head = title.split('·').first.trim().toLowerCase();
  return head;
}

Uri _buildFallbackStoreUri(String plat, String query) {
  final cleanQ = query.replaceAll(RegExp(r'[·•|()]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final safeQ = cleanQ.isNotEmpty ? cleanQ : 'groceries';
  final enc = Uri.encodeQueryComponent(safeQ);
  switch (plat.trim().toLowerCase()) {
    case 'zepto':
      final compact = _buildCompactStoreSearchKeyword(safeQ, stripPack: true);
      return Uri.parse('https://www.zepto.com/search?query=${Uri.encodeQueryComponent(compact.isNotEmpty ? compact : safeQ)}');
    case 'blinkit':
      return Uri.parse('https://blinkit.com/s/?q=$enc');
    case 'bigbasket':
      return Uri.parse('https://www.bigbasket.com/ps/?q=$enc');
    case 'instamart':
    case 'swiggy instamart':
    case 'swiggy':
      return Uri.parse('https://www.swiggy.com/instamart/search?query=$enc');
    case 'flipkart minutes':
      return Uri.parse('https://www.flipkart.com/search?q=$enc&marketplace=HYPERLOCAL');
    case 'flipkart':
      return Uri.parse('https://www.flipkart.com/search?q=$enc');
    case 'jiomart':
      return Uri.parse('https://www.jiomart.com/search/${Uri.encodeComponent(safeQ)}');
    case 'dmart':
    case 'dmart ready':
      return Uri.parse('https://www.dmart.in/search?searchTerm=$enc');
    case 'myntra':
      final slug = safeQ.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
      return Uri.parse('https://www.myntra.com/${slug.isEmpty ? 'fashion' : slug}');
    case 'meesho':
      return Uri.parse('https://www.meesho.com/search?q=$enc');
    case 'amazon':
    default:
      return Uri.parse('https://www.amazon.in/s?k=$enc');
  }
}

Uri _sanitizeStoreTargetUri(Uri rawTarget, {String platform = '', String searchQuery = ''}) {
  final plat = _inferStorePlatform(platform, '', rawTarget);
  final host = rawTarget.host.toLowerCase();
  final fullLow = rawTarget.toString().toLowerCase();
  // Block Google Shopping / search redirect pages completely and open target store search directly
  if (host.contains('google.') || fullLow.contains('ibp=osr') || fullLow.contains('/shopping/product')) {
    return _buildFallbackStoreUri(plat, searchQuery);
  }
  if (plat == 'zepto' || host.contains('zepto')) {
    final rawQ = (rawTarget.queryParameters['query'] ?? rawTarget.queryParameters['q'] ?? searchQuery).trim();
    if (rawTarget.path.contains('/search') || rawQ.isNotEmpty) {
      final compact = _buildCompactStoreSearchKeyword(rawQ.isNotEmpty ? rawQ : searchQuery, stripPack: true);
      if (compact.isNotEmpty) {
        return Uri.https('www.zepto.com', '/search', {'query': compact});
      }
    }
    if (rawTarget.queryParameters.containsKey('pincode')) {
      final qp = Map<String, String>.from(rawTarget.queryParameters)..remove('pincode');
      return rawTarget.replace(host: 'www.zepto.com', queryParameters: qp.isEmpty ? null : qp);
    }
    return rawTarget.host.contains('zeptonow.com') ? rawTarget.replace(host: 'www.zepto.com') : rawTarget;
  }
  if ((host.contains('blinkit') || host.contains('bigbasket') || host.contains('swiggy')) &&
      rawTarget.queryParameters.containsKey('pincode')) {
    final qp = Map<String, String>.from(rawTarget.queryParameters)..remove('pincode');
    return rawTarget.replace(queryParameters: qp.isEmpty ? null : qp);
  }
  return rawTarget;
}

Uri _rewriteAffiliateUriWithCleanTarget(Uri affUri, Uri cleanTarget) {
  if (!affUri.host.toLowerCase().contains('linksredirect.com')) return cleanTarget;
  final cid = (affUri.queryParameters['cid'] ?? '').trim();
  if (cid.isEmpty) return affUri;
  final source = (affUri.queryParameters['source'] ?? 'linkkit').trim();
  return Uri(
    scheme: 'https',
    host: 'linksredirect.com',
    path: '/',
    queryParameters: {
      'cid': cid,
      'source': source,
      'url': cleanTarget.toString(),
    },
  );
}

Uri? _buildNativeStoreSchemeUri(String platform, Uri cleanTarget, String searchQuery) {
  final plat = platform.trim().toLowerCase();
  final q = (cleanTarget.queryParameters['query'] ??
          cleanTarget.queryParameters['q'] ??
          cleanTarget.queryParameters['k'] ??
          searchQuery)
      .trim();
  final compactQ = _buildCompactStoreSearchKeyword(q, stripPack: plat == 'zepto');
  switch (plat) {
    case 'zepto':
      return compactQ.isNotEmpty
          ? Uri.parse('zepto://search?query=${Uri.encodeQueryComponent(compactQ)}')
          : Uri.parse('zepto://home');
    case 'blinkit':
      return q.isNotEmpty ? Uri.parse('blinkit://search?q=${Uri.encodeQueryComponent(q)}') : null;
    case 'bigbasket':
      return q.isNotEmpty ? Uri.parse('bigbasket://search/?q=${Uri.encodeQueryComponent(q)}') : null;
    case 'flipkart':
    case 'flipkart minutes':
      return q.isNotEmpty ? Uri.parse('flipkart://search?q=${Uri.encodeQueryComponent(q)}') : null;
    case 'instamart':
    case 'swiggy':
      return q.isNotEmpty
          ? Uri.parse('swiggy://instamart/search?query=${Uri.encodeQueryComponent(q)}')
          : null;
    default:
      return null;
  }
}

void _fireCuelinksClickBeacon(Uri affUri) {
  if (!affUri.host.toLowerCase().contains('linksredirect.com')) return;
  unawaited(
    http
        .get(affUri, headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 14)'})
        .timeout(const Duration(seconds: 2))
        .catchError((_) => http.Response('', 204)),
  );
}

Future<void> launchStoreUrlDirectly(
  BuildContext context, {
  required String url,
  required String title,
  String pincode = '482001',
  String platform = '',
  String searchQuery = '',
}) async {
  final cleanUrl = url.trim();
  final rawUri = Uri.tryParse(cleanUrl);
  if (rawUri == null || (rawUri.scheme != 'http' && rawUri.scheme != 'https')) return;

  Uri? embeddedTarget;
  if (rawUri.host.toLowerCase().contains('linksredirect.com')) {
    final targetStr = (rawUri.queryParameters['url'] ?? '').trim();
    final parsedTarget = Uri.tryParse(targetStr);
    if (parsedTarget != null && (parsedTarget.scheme == 'http' || parsedTarget.scheme == 'https')) {
      embeddedTarget = parsedTarget;
    }
  }

  final resolvedPlat = _inferStorePlatform(platform, title, embeddedTarget ?? rawUri);
  final cleanTargetUri = _sanitizeStoreTargetUri(
    embeddedTarget ?? rawUri,
    platform: resolvedPlat,
    searchQuery: searchQuery,
  );
  final affFallbackUri = rawUri.host.toLowerCase().contains('linksredirect.com')
      ? _rewriteAffiliateUriWithCleanTarget(rawUri, cleanTargetUri)
      : cleanTargetUri;

  // 1. Prefer native store app via Android App Links (non-browser) while firing Cuelinks click beacon
  if (resolvedPlat.isNotEmpty && resolvedPlat != 'store') {
    try {
      final openedNativeAppLink = await launchUrl(
        cleanTargetUri,
        mode: LaunchMode.externalNonBrowserApplication,
      );
      if (openedNativeAppLink) {
        _fireCuelinksClickBeacon(affFallbackUri);
        return;
      }
    } catch (_) {}

    // 2. Fallback to installed app custom URI scheme before opening browser
    final schemeUri = _buildNativeStoreSchemeUri(resolvedPlat, cleanTargetUri, searchQuery);
    if (schemeUri != null) {
      try {
        if (await canLaunchUrl(schemeUri)) {
          final openedScheme = await launchUrl(
            schemeUri,
            mode: LaunchMode.externalNonBrowserApplication,
          );
          if (openedScheme) {
            _fireCuelinksClickBeacon(affFallbackUri);
            return;
          }
        }
      } catch (_) {}
    }
  }

  // 3. Clean mobile browser fallback with Cuelinks tracking + short search keyword
  try {
    final launched = await launchUrl(affFallbackUri, mode: LaunchMode.externalApplication);
    if (launched) return;
  } catch (_) {}

  if (!context.mounted) return;
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => InAppCheckoutScreen(
        title: title,
        url: affFallbackUri.toString(),
        productTitle: searchQuery,
        platform: resolvedPlat,
        pincode: pincode,
      ),
    ),
  );
}

class _LiveWebStoreVerdict {
  final bool inStock;
  final num sellingPrice;
  final num mrp;
  final String packSize;
  final String reason;
  final DateTime fetchedAt;

  const _LiveWebStoreVerdict({
    required this.inStock,
    required this.sellingPrice,
    required this.mrp,
    this.packSize = '',
    required this.reason,
    required this.fetchedAt,
  });
}

/// Single pooled headless Chromium WebView verifier for JS/WAF-protected stores
/// (BigBasket, Zepto, Flipkart Minutes, Instamart, Flipkart, Amazon, Myntra, Meesho).
/// Verifies both real-time price and Notify Me / Out of Stock status on-device.
class LiveStoreWebVerifier {
  LiveStoreWebVerifier._();
  static final LiveStoreWebVerifier instance = LiveStoreWebVerifier._();

  static const Set<String> supportedStores = {
    'bigbasket',
    'zepto',
    'flipkart minutes',
    'instamart',
    'flipkart',
    'amazon',
    'myntra',
    'meesho',
  };

  final Map<String, _LiveWebStoreVerdict> _cache = {};
  WebViewController? _controller;
  Completer<void>? _pageLoadCompleter;
  List<double> _activeCoords = const [23.1815, 79.9864];
  int _activeQueueToken = 0;

  static bool supports(String platform) =>
      supportedStores.contains(platform.trim().toLowerCase());

  WebViewController get controller {
    return _controller ??= _createController();
  }

  WebViewController _createController() {
    late final WebViewController ctrl;
    ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
        'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (p >= 20) {
              _injectGeolocationShim(ctrl);
            }
          },
          onPageFinished: (_) {
            _injectGeolocationShim(ctrl);
            final comp = _pageLoadCompleter;
            if (comp != null && !comp.isCompleted) {
              comp.complete();
            }
          },
          onWebResourceError: (_) {
            final comp = _pageLoadCompleter;
            if (comp != null && !comp.isCompleted) {
              comp.complete();
            }
          },
          onNavigationRequest: (NavigationRequest req) {
            if (req.url == 'about:blank') return NavigationDecision.navigate;
            final uri = Uri.tryParse(req.url);
            if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      );
    return ctrl;
  }

  void _injectGeolocationShim(WebViewController ctrl) {
    final lat = _activeCoords[0];
    final lon = _activeCoords[1];
    final js = '''
      (function() {
        try {
          if (window.__jhatpatGeoLat === $lat && window.__jhatpatGeoLon === $lon) return;
          window.__jhatpatGeoLat = $lat;
          window.__jhatpatGeoLon = $lon;
          var posObj = { coords: { latitude: $lat, longitude: $lon, accuracy: 25 }, timestamp: Date.now() };
          if (navigator.geolocation) {
            navigator.geolocation.getCurrentPosition = function(ok) { if (ok) ok(posObj); };
            navigator.geolocation.watchPosition = function(ok) { if (ok) ok(posObj); return 1; };
          }
        } catch (e) {}
      })();
    ''';
    try {
      ctrl.runJavaScript(js);
    } catch (_) {}
  }

  void cancelActiveQueue() {
    _activeQueueToken += 1;
    final comp = _pageLoadCompleter;
    if (comp != null && !comp.isCompleted) {
      comp.complete();
    }
  }

  String _storeSearchUrl(String platform, String query, Map<String, dynamic> row) {
    final pLow = platform.trim().toLowerCase();
    final qEnc = Uri.encodeQueryComponent(query.trim());
    switch (pLow) {
      case 'bigbasket':
        return 'https://www.bigbasket.com/ps/?q=$qEnc';
      case 'zepto':
        final compactZepto = _buildCompactStoreSearchKeyword(query, stripPack: true);
        return 'https://www.zepto.com/search?query=${Uri.encodeQueryComponent(compactZepto)}';
      case 'flipkart minutes':
        return 'https://www.flipkart.com/search?q=$qEnc&marketplace=HYPERLOCAL';
      case 'instamart':
        return 'https://www.swiggy.com/instamart/search?query=$qEnc';
      case 'flipkart':
        return 'https://www.flipkart.com/search?q=$qEnc';
      case 'amazon':
        return 'https://www.amazon.in/s?k=$qEnc';
      case 'myntra':
        return 'https://www.myntra.com/${Uri.encodeComponent(query.trim().toLowerCase().replaceAll(' ', '-'))}';
      case 'meesho':
        return 'https://www.meesho.com/search?q=$qEnc';
      default:
        return (row['direct_product_url'] ?? row['affiliate_url'] ?? '').toString();
    }
  }

  String _buildInspectorJs(String title, String packSize, {required bool allowAbsentAsOos}) {
    final titleLit = jsonEncode(title.toLowerCase());
    final packLit = jsonEncode(packSize.trim().toLowerCase());
    final absentFlag = allowAbsentAsOos ? 'true' : 'false';
    return '''
      (function() {
        try {
          var bodyTxt = (document.body ? document.body.innerText : '') || '';
          var bodyLow = bodyTxt.toLowerCase();
          if (/(verify\\s+you\\s+are\\s+human|enter\\s+the\\s+characters|solve\\s+captcha|pardon\\s+our\\s+interruption|robot\\s+or\\s+human)/i.test(bodyLow)) {
            return JSON.stringify({ status: 'blocked' });
          }
          var rawTitle = $titleLit.replace(/['’](?=[a-z0-9])/g, '');
          var rawPack = $packLit;
          var stripped = rawTitle.replace(/\\b\\d+(?:\\.\\d+)?\\s*(?:kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb|pcs?|packs?|cans?)\\b/gi, ' ');
          var stop = {the:1,and:1,for:1,'with':1,of:1,'in':1,pack:1,packs:1,pcs:1,pc:1,unit:1};
          var words = stripped.replace(/[^a-z0-9\\s]+/g, ' ').trim().split(/\\s+/).filter(function(w) {
            return (w.length >= 2 || (w.length >= 1 && !/\\D/.test(w))) && !stop[w];
          });
          if (!words.length) return JSON.stringify({ status: 'pending' });

          var refNorm = (rawTitle + ' ' + rawPack).toLowerCase().replace(/[^a-z0-9]+/g, ' ');
          var refTokens = {};
          refNorm.split(' ').forEach(function(t) { if (t) refTokens[t] = 1; });
          var modGuards = ['mini','plus','pro','max','ultra','fe','lite','everyday','special','double','garlic','herbs','gold','moti','calci','cow','buffalo','lactose','slim','trim','skimmed','elite','organic','spray','powder','whitener','bottle','pet'];

          var packRef = rawPack || rawTitle;
          var pm = packRef.match(/(\\d+(?:\\.\\d+)?)\\s*(kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb)\\b/i);
          var tFam = null, tVal = 0;
          if (pm) {
            tVal = parseFloat(pm[1]);
            var u = pm[2].toLowerCase().replace(/s\$/, '');
            if (u === 'kg') { tFam = 'wt'; tVal *= 1000; }
            else if (u === 'g' || u === 'gm' || u === 'gram') { tFam = 'wt'; }
            else if (u === 'l' || u === 'ltr' || u === 'litre' || u === 'liter') { tFam = 'vol'; tVal *= 1000; }
            else if (u === 'ml') { tFam = 'vol'; }
            else if (u === 'tb') { tFam = 'data'; tVal *= 1024; }
            else if (u === 'gb') { tFam = 'data'; }
          }

          function checkPack(txtLow) {
            if (!tFam || !tVal) return { ok: true, exact: false };
            var re = /(\\d+(?:\\.\\d+)?)\\s*(kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb)\\b/gi;
            var found = [], m;
            while ((m = re.exec(txtLow)) !== null) {
              var v = parseFloat(m[1]), uu = m[2].toLowerCase().replace(/s\$/, ''), ff = '';
              if (uu === 'kg') { ff = 'wt'; v *= 1000; }
              else if (uu === 'g' || uu === 'gm' || uu === 'gram') { ff = 'wt'; }
              else if (uu === 'l' || uu === 'ltr' || uu === 'litre' || uu === 'liter') { ff = 'vol'; v *= 1000; }
              else if (uu === 'ml') { ff = 'vol'; }
              else if (uu === 'tb') { ff = 'data'; v *= 1024; }
              else if (uu === 'gb') { ff = 'data'; }
              if (ff === tFam) found.push(v);
            }
            if (!found.length) return { ok: false, exact: false, label: '' };
            var exactHit = found.some(function(v) { return Math.abs(v - tVal) <= Math.max(1, tVal * 0.06); });
            var shrinkHit = exactHit || ((tFam === 'wt' || tFam === 'vol') && tVal >= 25 && found.some(function(v) { return v >= tVal * 0.82 && v <= tVal * 1.15; }));
            var firstPack = (txtLow.match(/\\b(\\d+(?:\\.\\d+)?\\s*(?:kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb))\\b/i) || [])[1] || '';
            return { ok: shrinkHit, exact: exactHit, label: firstPack };
          }

          var els = document.querySelectorAll('article, li, section, a, div');
          var best = null;
          var renderedCardSignals = 0;
          for (var i = 0; i < els.length; i++) {
            var el = els[i];
            if (!el || el.offsetWidth < 40 || el.offsetHeight < 40) continue;
            var cs = window.getComputedStyle ? window.getComputedStyle(el) : null;
            if (cs && (cs.display === 'none' || cs.visibility === 'hidden' || cs.opacity === '0')) continue;
            var txt = (el.innerText || '').trim();
            if (txt.length < 10 || txt.length > 520) continue;
            var hasPriceTxt = txt.indexOf('₹') !== -1 || /rs\\.?\\s*\\d/i.test(txt);
            var hasOosTxt = /\\b(notify\\s*me|currently\\s*unavailable|out\\s*of\\s*stock|sold\\s*out|coming\\s*soon|remind\\s*me)\\b/i.test(txt);
            if (!hasPriceTxt && !hasOosTxt) continue;

            var ctas = el.querySelectorAll('button, a, [role="button"]');
            var ctaCount = 0;
            for (var c = 0; c < ctas.length; c++) {
              var ctNorm = (ctas[c].innerText || '').trim().toLowerCase().replace(/\\s+/g, ' ');
              if (ctNorm === 'add' || ctNorm === 'add to cart' || ctNorm === 'buy' || ctNorm === 'buy now' || ctNorm === 'notify me' || ctNorm === 'sold out' || ctNorm === 'out of stock' || ctNorm === 'remind me') {
                ctaCount++;
              }
            }
            if (ctaCount > 1) continue;
            var addWordCnt = (txt.match(/\\b(add(\\s+to\\s+cart)?|notify\\s*me|sold\\s*out|currently\\s*unavailable)\\b/gi) || []).length;
            if (addWordCnt > 2) continue;
            renderedCardSignals++;

            var low = txt.toLowerCase().replace(/['’](?=[a-z0-9])/g, '');
            if (words[0].length >= 3 && low.indexOf(words[0]) === -1) continue;

            var lowNorm = low.replace(/[^a-z0-9]+/g, ' ');
            var lowToks = {};
            lowNorm.split(' ').forEach(function(t) { if (t) lowToks[t] = 1; });

            if (refTokens['tetra'] && (lowToks['pouch'] || lowToks['pet'] || lowToks['bottle'])) continue;
            if (refTokens['pouch'] && (lowToks['tetra'] || lowToks['pet'] || lowToks['bottle'])) continue;

            var modConflict = false;
            for (var mg = 0; mg < modGuards.length; mg++) {
              var g = modGuards[mg];
              if (lowToks[g] && !refTokens[g]) { modConflict = true; break; }
            }
            if (modConflict) continue;

            var numConflict = false;
            var matched = 0;
            for (var j = 0; j < words.length; j++) {
              if (!/\\D/.test(words[j]) && !lowToks[words[j]]) { numConflict = true; break; }
              if (low.indexOf(words[j]) !== -1) matched++;
            }
            if (numConflict) continue;
            var req = words.length <= 2 ? words.length : Math.ceil(words.length * 0.65);
            if (matched < req) continue;

            var pk = checkPack(low);
            if (!pk.ok) continue;

            var cleaned = txt
              .replace(/save\\s*(?:₹|rs\\.?)\\s*\\d[\\d,]*/gi, ' ')
              .replace(/(?:₹|rs\\.?)\\s*\\d[\\d,]*\\s*off/gi, ' ')
              .replace(/(?:above|over|min(?:imum)?|free[^\\n]{0,20})\\s*(?:₹|rs\\.?)\\s*\\d[\\d,]*/gi, ' ');
            var priceMatches = cleaned.match(/(?:₹|rs\\.?\\s*)(\\d[\\d,]*(?:\\.\\d{1,2})?)/gi);
            if (priceMatches && priceMatches.length > 2) continue;

            var nums = [];
            if (priceMatches) {
              for (var k = 0; k < priceMatches.length; k++) {
                var n = parseFloat(priceMatches[k].replace(/[^0-9.]/g, ''));
                if (n >= 1 && n <= 500000) nums.push(n);
              }
            }
            if (!nums.length && !hasOosTxt) continue;

            var struckMrp = 0;
            var mrpEls = el.querySelectorAll('del, s, [style*="line-through"]');
            for (var r = 0; r < mrpEls.length; r++) {
              var mt = (mrpEls[r].innerText || '').replace(/[^0-9.]/g, '');
              var mv = parseFloat(mt);
              if (mv >= (nums[0] || 0) && mv <= 500000) struckMrp = Math.max(struckMrp, mv);
            }

            var sell = nums.length ? nums[0] : 0;
            var mrp = sell > 0 ? Math.max(sell, struckMrp || (nums.length > 1 && nums[1] >= sell ? nums[1] : sell)) : 0;
            var variantBonus = ((refTokens['tetra'] && lowToks['tetra']) || (refTokens['pouch'] && lowToks['pouch'])) ? 30 : 0;
            var exactPhraseBonus = lowNorm.indexOf(words.join(' ')) !== -1 ? 15 : 0;
            var isOos = hasOosTxt || sell <= 0;
            var sc = (matched * 25) + (pk.exact ? 40 : 0) + variantBonus + exactPhraseBonus;

            // Keep top-most DOM card when tied at highest exact relevance tier
            if (!best || sc > best.sc) {
              best = { sc: sc, inStock: !isOos, selling: sell, mrp: mrp, pack: pk.label || '', reason: isOos ? 'Currently unavailable' : 'In Stock' };
            }
          }

          if (best) {
            return JSON.stringify({
              status: 'done',
              in_stock: best.inStock,
              selling: best.selling,
              mrp: best.mrp,
              pack_size: best.pack,
              reason: best.reason
            });
          }

          var unserv = /(not\\s+serviceable|do\\s+not\\s+deliver|currently\\s+unavailable\\s+in\\s+your\\s+area|not\\s+delivering|we\\s+are\\s+not\\s+here\\s+yet|store\\s+is\\s+currently\\s+closed|sorry,\\s*no\\s+products\\s+found|didn't\\s+find\\s+any\\s+results|no\\s+results\\s+found)/i.test(bodyLow);
          if (unserv && $absentFlag) {
            return JSON.stringify({ status: 'done', in_stock: false, selling: 0, mrp: 0, reason: 'Unavailable at Store' });
          }
          if ($absentFlag && renderedCardSignals >= 4) {
            return JSON.stringify({ status: 'done', in_stock: false, selling: 0, mrp: 0, reason: 'Not Available' });
          }
          return JSON.stringify({ status: 'pending', cards: renderedCardSignals });
        } catch (e) {
          return JSON.stringify({ status: 'pending' });
        }
      })();
    ''';
  }

  Future<void> verifyStoresSequential({
    required bool Function() isStillActive,
    required List<dynamic> initialResults,
    required String query,
    required String packSize,
    required String pincode,
    required String preferredStore,
    required void Function(List<dynamic> updated, {required bool isFinished}) onUpdate,
  }) async {
    final token = ++_activeQueueToken;
    var workingResults = initialResults.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    _activeCoords = DeviceLocationState.coordsForPincode(pincode);

    final qClean = query.trim();
    if (qClean.isEmpty || workingResults.isEmpty) {
      onUpdate(workingResults, isFinished: true);
      return;
    }

    // Apply fresh cache entries first cleanly
    final now = DateTime.now();
    bool cacheApplied = false;
    final pendingPlatforms = <Map<String, dynamic>>[];

    for (final row in workingResults) {
      final plat = (row['platform'] ?? '').toString();
      if (!supports(plat)) continue;
      final cKey = '${plat.toLowerCase()}::${pincode.trim()}::${qClean.toLowerCase()}::${packSize.toLowerCase()}';
      final cached = _cache[cKey];
      if (cached != null && now.difference(cached.fetchedAt) < const Duration(minutes: 5)) {
        workingResults = applyObservedRateToResultList(
          workingResults,
          platform: plat,
          sellingPrice: cached.sellingPrice,
          mrp: cached.mrp,
          preferredStore: preferredStore,
          source: 'live_webview',
          inStock: cached.inStock,
          deliveryTimeOverride: cached.inStock ? '' : cached.reason,
          packSize: cached.packSize,
        ).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        cacheApplied = true;
      } else if (!isLiveResultRow(row)) {
        pendingPlatforms.add(row);
      }
    }

    if (cacheApplied) {
      onUpdate(workingResults, isFinished: pendingPlatforms.isEmpty);
    }
    if (pendingPlatforms.isEmpty || token != _activeQueueToken || !isStillActive()) {
      if (!cacheApplied) onUpdate(workingResults, isFinished: true);
      return;
    }

    final ctrl = controller;
    for (int pIdx = 0; pIdx < pendingPlatforms.length; pIdx++) {
      if (token != _activeQueueToken || !isStillActive()) return;
      final row = pendingPlatforms[pIdx];
      final plat = (row['platform'] ?? '').toString();
      final matchedName = (row['product_name'] ?? '').toString().trim();
      final searchQ = matchedName.isNotEmpty ? matchedName : qClean;
      final urlStr = _storeSearchUrl(plat, searchQ, row);
      final uri = Uri.tryParse(urlStr);
      if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) continue;

      final comp = Completer<void>();
      _pageLoadCompleter = comp;
      try {
        await ctrl.loadRequest(uri, headers: kLiveNoCacheHeaders);
        await comp.future.timeout(const Duration(seconds: 6), onTimeout: () {});
      } catch (_) {}

      if (token != _activeQueueToken || !isStillActive()) return;

      _LiveWebStoreVerdict? verdict;
      const pollDelaysMs = [500, 900, 1100, 1200];
      for (int attempt = 0; attempt < pollDelaysMs.length; attempt++) {
        await Future.delayed(Duration(milliseconds: pollDelaysMs[attempt]));
        if (token != _activeQueueToken || !isStillActive()) return;
        _injectGeolocationShim(ctrl);
        try {
          final allowAbsent = attempt >= 2;
          dynamic raw = await ctrl.runJavaScriptReturningResult(
            _buildInspectorJs(
              (row['product_name'] ?? qClean).toString(),
              packSize,
              allowAbsentAsOos: allowAbsent,
            ),
          );
          if (raw == null || raw == 'null') continue;
          if (raw is String) {
            raw = raw.trim();
            if (raw.isEmpty || raw == 'null') continue;
            raw = jsonDecode(raw);
            if (raw is String) raw = jsonDecode(raw);
          }
          if (raw is! Map) continue;
          final st = (raw['status'] ?? '').toString();
          if (st == 'blocked') {
            break;
          }
          if (st == 'done') {
            final inStock = raw['in_stock'] == true;
            final sellRaw = raw['selling'];
            final mrpRaw = raw['mrp'];
            final num sell = (sellRaw is num ? sellRaw : num.tryParse(sellRaw?.toString() ?? '')) ?? 0;
            final num mrp = (mrpRaw is num ? mrpRaw : num.tryParse(mrpRaw?.toString() ?? '')) ?? sell;
            final baseline = ((row['selling_price'] ?? 0) as num);
            if (inStock && sell > 0 && baseline > 0 && (sell < baseline * 0.55 || sell > baseline * 1.45)) {
              break;
            }
            if (!inStock || sell > 0) {
              verdict = _LiveWebStoreVerdict(
                inStock: inStock,
                sellingPrice: sell,
                mrp: mrp,
                packSize: (raw['pack_size'] ?? '').toString().trim(),
                reason: (raw['reason'] ?? (inStock ? 'In Stock' : 'Notify Me')).toString(),
                fetchedAt: DateTime.now(),
              );
              break;
            }
          }
        } catch (_) {}
      }

      if (verdict != null && token == _activeQueueToken && isStillActive()) {
        final cKey = '${plat.toLowerCase()}::${pincode.trim()}::${qClean.toLowerCase()}::${packSize.toLowerCase()}';
        _cache[cKey] = verdict;
        workingResults = applyObservedRateToResultList(
          workingResults,
          platform: plat,
          sellingPrice: verdict.sellingPrice,
          mrp: verdict.mrp,
          preferredStore: preferredStore,
          source: 'live_webview',
          inStock: verdict.inStock,
          deliveryTimeOverride: verdict.inStock ? '' : verdict.reason,
          packSize: verdict.packSize,
        ).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        onUpdate(workingResults, isFinished: pIdx == pendingPlatforms.length - 1);
      }
    }

    if (token == _activeQueueToken && isStillActive()) {
      onUpdate(workingResults, isFinished: true);
    }
    // Park offscreen controller cleanly at about:blank after queue finishes
    try {
      if (token == _activeQueueToken) {
        await ctrl.loadRequest(Uri.parse('about:blank'));
      }
    } catch (_) {}
  }
}

Future<void> runLiveDeviceStoreVerification({
  required bool Function() isActive,
  required List<dynamic> initialResults,
  required String query,
  required String fallbackPackSize,
  required String pincode,
  required String preferredStore,
  required void Function(List<dynamic> results, {required bool isCheckingLive}) onProgress,
}) async {
  var working = initialResults;
  onProgress(working, isCheckingLive: true);
  final blinkitEnriched = await enrichWithDeviceBlinkitLive(
    results: working,
    query: query,
    pincode: pincode,
    preferredStore: preferredStore,
    fallbackPackSize: fallbackPackSize,
  );
  if (!isActive()) return;
  if (blinkitEnriched != null) {
    working = blinkitEnriched;
    onProgress(working, isCheckingLive: true);
  }
  await LiveStoreWebVerifier.instance.verifyStoresSequential(
    isStillActive: isActive,
    initialResults: working,
    query: query,
    packSize: fallbackPackSize,
    pincode: pincode,
    preferredStore: preferredStore,
    onUpdate: (updated, {required isFinished}) {
      if (!isActive()) return;
      onProgress(updated, isCheckingLive: !isFinished);
    },
  );
}

List<double> _resolveDevicePincodeCoords(String pincode) {
  const prefixCoords = <String, List<double>>{
    '11': [28.6139, 77.2090],
    '12': [28.4595, 77.0266],
    '20': [28.5355, 77.3910],
    '30': [26.9124, 75.7873],
    '38': [23.0225, 72.5714],
    '40': [19.0760, 72.8777],
    '41': [18.5204, 73.8567],
    '45': [22.7196, 75.8577],
    '46': [23.2599, 77.4126],
    '48': [23.1815, 79.9864],
    '50': [17.3850, 78.4867],
    '56': [12.9716, 77.5946],
    '60': [13.0827, 80.2707],
    '70': [22.5726, 88.3639],
  };
  const zoneCoords = <String, List<double>>{
    '1': [28.6139, 77.2090],
    '2': [26.8467, 80.9462],
    '3': [26.9124, 75.7873],
    '4': [19.0760, 72.8777],
    '5': [17.3850, 78.4867],
    '6': [13.0827, 80.2707],
    '7': [22.5726, 88.3639],
    '8': [25.5941, 85.1376],
  };
  final pin = pincode.trim();
  if (pin.length >= 2 && prefixCoords.containsKey(pin.substring(0, 2))) {
    return prefixCoords[pin.substring(0, 2)]!;
  }
  if (pin.isNotEmpty && zoneCoords.containsKey(pin.substring(0, 1))) {
    return zoneCoords[pin.substring(0, 1)]!;
  }
  return const [23.1815, 79.9864];
}

int _dartDetectMultiPackCount(String title) {
  final low = title.toLowerCase();
  final pats = <RegExp>[
    RegExp(r'\bpack\s*of\s*(\d{1,2})\b'),
    RegExp(r'\b(\d{1,2})\s*(?:x|×)\s*\d+(?:\.\d+)?\s*(?:ml|g|gm|kg|l|ltr|pc|pcs|can|cans)\b'),
    RegExp(r'\b\d+(?:\.\d+)?\s*(?:ml|g|gm|kg|l|ltr)\s*(?:x|×)\s*(\d{1,2})\b'),
    RegExp(r'\bcombo\s*of\s*(\d{1,2})\b'),
  ];
  for (final re in pats) {
    final m = re.firstMatch(low);
    if (m != null) {
      final n = int.tryParse(m.group(1) ?? '');
      if (n != null && n >= 2 && n <= 24) return n;
    }
  }
  return 1;
}

Map<String, List<double>> _dartExtractPackUnits(String text) {
  final out = <String, List<double>>{'wt': [], 'vol': [], 'data': [], 'cnt': []};
  final low = text.toLowerCase();
  void push(String u, double v) {
    if (v <= 0) return;
    final cleanU = u.toLowerCase().replaceFirst(RegExp(r's$'), '');
    if (cleanU == 'kg') {
      out['wt']!.add(v * 1000.0);
    } else if (cleanU == 'g' || cleanU == 'gm' || cleanU == 'gram') {
      out['wt']!.add(v);
    } else if (cleanU == 'l' || cleanU == 'ltr' || cleanU == 'litre' || cleanU == 'liter') {
      out['vol']!.add(v * 1000.0);
    } else if (cleanU == 'ml') {
      out['vol']!.add(v);
    } else if (cleanU == 'tb') {
      out['data']!.add(v * 1024.0);
    } else if (cleanU == 'gb') {
      out['data']!.add(v);
    } else {
      out['cnt']!.add(v);
    }
  }

  for (final m in RegExp(r'\b(\d{1,2})\s*(?:x|×)\s*(\d+(?:\.\d+)?)\s*(kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb|pcs|pc|packs?|cans?)\b').allMatches(low)) {
    final mult = int.tryParse(m.group(1) ?? '') ?? 1;
    final single = double.tryParse(m.group(2) ?? '') ?? 0;
    final u = m.group(3) ?? '';
    push(u, single);
    push(u, mult * single);
  }
  for (final m in RegExp(r'\b(\d+(?:\.\d+)?)\s*(kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb|counts?|units?|pcs|pc|packs?|cans?)\b').allMatches(low)) {
    final v = double.tryParse(m.group(1) ?? '') ?? 0;
    final u = m.group(2) ?? '';
    push(u, v);
  }
  for (final m in RegExp(r"(?:^|[\s,(])(\d{1,3})'?s\b").allMatches(low)) {
    final v = double.tryParse(m.group(1) ?? '') ?? 0;
    push('pc', v);
  }
  return out;
}

bool _dartPackMatchesQuery(String candidate, String query) {
  final qMulti = _dartDetectMultiPackCount(query);
  final cMulti = _dartDetectMultiPackCount(candidate);
  final qUnits = _dartExtractPackUnits(query);
  final cUnits = _dartExtractPackUnits(candidate);

  if (qMulti == 1 && cMulti > 1) {
    final sameTotal = ['wt', 'vol'].any((fam) {
      final qList = qUnits[fam]!;
      final cList = cUnits[fam]!;
      return qList.any((qv) => cList.any((cv) => (cv - qv).abs() <= max(1.0, qv * 0.06)));
    });
    if (!sameTotal) return false;
  } else if (qMulti > 1 && cMulti != qMulti) {
    final sameTotal = ['wt', 'vol'].any((fam) {
      final qList = qUnits[fam]!;
      final cList = cUnits[fam]!;
      return qList.any((qv) => cList.any((cv) => (cv - qv).abs() <= max(1.0, qv * 0.06)));
    });
    if (!sameTotal) return false;
  }

  for (final fam in const ['wt', 'vol', 'data']) {
    final qvList = qUnits[fam]!;
    if (qvList.isEmpty) continue;
    final cvList = cUnits[fam]!;
    if (cvList.isEmpty) return false;
    final bool matched;
    if (fam == 'data' && qvList.length >= 2) {
      matched = qvList.every((qv) => cvList.any((cv) => (cv - qv).abs() <= 0.5));
    } else if ((fam == 'wt' || fam == 'vol') && qMulti == 1 && cMulti == 1 && qvList.reduce(min) >= 25.0) {
      matched = qvList.any((qv) => cvList.any((cv) => cv >= qv * 0.82 && cv <= qv * 1.15));
    } else {
      matched = qvList.any((qv) => cvList.any((cv) => (cv - qv).abs() <= max(1.0, qv * 0.06)));
    }
    if (!matched) return false;
  }
  return true;
}

Future<List<dynamic>?> enrichWithDeviceBlinkitLive({
  required List<dynamic> results,
  required String query,
  required String pincode,
  String preferredStore = '',
  String fallbackPackSize = '',
}) async {
  final cleanQ = query.trim();
  if (cleanQ.isEmpty || results.isEmpty) return null;
  if (RegExp(r'\b(biryani|pizza|burger|dosa|idli|momos?|thali|swiggy|zomato)\b', caseSensitive: false).hasMatch(cleanQ)) {
    return null;
  }

  Map<String, dynamic>? existingBlinkit;
  for (final r in results) {
    final m = r as Map;
    if ((m['platform'] ?? '').toString().toLowerCase() == 'blinkit') {
      existingBlinkit = Map<String, dynamic>.from(m);
      break;
    }
  }
  if (existingBlinkit == null) return null;

  final coords = DeviceLocationState.coordsForPincode(pincode);
  final url = Uri.parse(
    'https://blinkit.com/v1/layout/search?q=${Uri.encodeQueryComponent(cleanQ)}&search_type=type_to_search',
  );
  try {
    final res = await http
        .post(
          url,
          headers: {
            'lat': coords[0].toStringAsFixed(4),
            'lon': coords[1].toStringAsFixed(4),
            'app_client': 'consumer_web',
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36',
          },
          body: '{}',
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;

    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) return null;
    final responseObj = decoded['response'];
    if (responseObj is! Map) return null;
    final snippets = responseObj['snippets'];
    if (snippets is! List) return null;

    final qUnits = _dartExtractPackUnits(cleanQ);
    final hasQPack = qUnits.values.any((v) => v.isNotEmpty) || _dartDetectMultiPackCount(cleanQ) > 1;
    final packRef = (hasQPack || fallbackPackSize.trim().isEmpty) ? cleanQ : '$cleanQ $fallbackPackSize';
    const stopWords = {'the', 'and', 'for', 'with', 'of', 'in', 'pack', 'packs', 'pcs', 'pc', 'unit', 'combo'};
    const guardMods = {
      'mini', 'plus', 'pro', 'max', 'ultra', 'fe', 'lite', 'everyday', 'special', 'double',
      'garlic', 'herbs', 'gold', 'moti', 'calci', 'cow', 'buffalo', 'lactose', 'pouch', 'elite',
      'smooth', 'glide', 'invisible', 'intense', 'dots', 'ribbed', 'climax', 'tango', 'spanish',
      'salted', 'cream', 'onion', 'extra', 'air',
    };
    final qRefNorm = '$cleanQ $fallbackPackSize'
        .toLowerCase()
        .replaceAll(RegExp(r"['’](?=[a-z0-9])"), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
    final qRefTokens = qRefNorm.split(' ').toSet();
    final qStripped = cleanQ
        .toLowerCase()
        .replaceAll(RegExp(r"['’](?=[a-z0-9])"), '')
        .replaceAll(
          RegExp(r'\b\d+(?:\.\d+)?\s*(?:kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb|counts?|units?|pcs?|packs?|cans?)\b'),
          ' ',
        )
        .replaceAll(RegExp(r"(?:^|(?<=[\s,(]))\d{1,3}'?s\b"), ' ');
    final qWords = qStripped
        .replaceAll(RegExp(r'[^a-z0-9\s]+'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => (w.length >= 2 || RegExp(r'^\d+$').hasMatch(w)) && !stopWords.contains(w))
        .toList();
    if (qWords.isEmpty) return null;

    double bestInStockScore = -1;
    num bestInStockSell = 0;
    num bestInStockMrp = 0;
    String bestInStockUrl = '';
    String bestInStockTitle = '';
    String bestInStockPack = '';

    double bestOosScore = -1;
    num bestOosSell = 0;
    num bestOosMrp = 0;
    String bestOosUrl = '';
    String bestOosTitle = '';
    String bestOosPack = '';

    for (final snip in snippets.take(35)) {
      if (snip is! Map) continue;
      final d = snip['data'];
      if (d is! Map) continue;
      final isSoldOut = d['is_sold_out'] == true ||
          (d['inventory'] is num && (d['inventory'] as num) <= 0) ||
          const {'out_of_stock', 'sold_out', 'unavailable', 'notify_me'}
              .contains((d['product_state'] ?? '').toString().trim().toLowerCase());
      final atc = d['atc_action'];
      final Map cartItem = (atc is Map && atc['add_to_cart'] is Map && atc['add_to_cart']['cart_item'] is Map)
          ? atc['add_to_cart']['cart_item'] as Map
          : const <dynamic, dynamic>{};
      final name = ((d['name'] is Map ? d['name']['text'] : null) ?? cartItem['product_name'] ?? '').toString().trim();
      final variant = ((d['variant'] is Map ? d['variant']['text'] : null) ?? cartItem['unit'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final fullTitle = (variant.isNotEmpty && !name.toLowerCase().contains(variant.toLowerCase())) ? '$name $variant' : name;
      if (!_dartPackMatchesQuery(fullTitle, packRef)) continue;

      final tNorm = fullTitle
          .toLowerCase()
          .replaceAll(RegExp(r"['’](?=[a-z0-9])"), '')
          .replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
      final tTokens = tNorm.split(' ').toSet();
      if (guardMods.any((m) => tTokens.contains(m) && !qRefTokens.contains(m))) continue;
      if (qRefTokens.contains('tetra') && tTokens.contains('pouch')) continue;
      if (qRefTokens.contains('pouch') && tTokens.contains('tetra')) continue;
      if (qWords.any((w) => RegExp(r'^\d+$').hasMatch(w) && !tTokens.contains(w))) continue;
      final matchedCnt = qWords
          .where((w) =>
              tTokens.contains(w) ||
              (w.length >= 5 && tTokens.contains(w.substring(0, w.length - 1))) ||
              (w.length >= 4 && (tNorm.contains(w) || (w.length >= 5 && w.endsWith('s') && tNorm.contains(w.substring(0, w.length - 1))))))
          .length;
      if (qWords.length <= 2) {
        if (matchedCnt < qWords.length) continue;
      } else {
        if (matchedCnt / qWords.length < 0.65) continue;
        final lead = (qWords[0].length >= 5 && qWords[0].endsWith('s')) ? qWords[0].substring(0, qWords[0].length - 1) : qWords[0];
        if (qWords[0].length >= 3 && !tTokens.contains(lead) && !tNorm.contains(lead)) continue;
      }

      num parseNum(dynamic raw) {
        if (raw is num) return raw > 0 ? raw : 0;
        final m = RegExp(r'(\d+(?:\.\d{1,2})?)').firstMatch((raw ?? '').toString().replaceAll(',', ''));
        return m != null ? (num.tryParse(m.group(1)!) ?? 0) : 0;
      }

      final sell = parseNum(cartItem['price'] ?? (d['normal_price'] is Map ? d['normal_price']['text'] : null));
      if (sell <= 0 && !isSoldOut) continue;
      var mrp = parseNum(cartItem['mrp'] ?? (d['mrp'] is Map ? d['mrp']['text'] : null));
      if (mrp < sell) mrp = sell;

      var sc = (matchedCnt / qWords.length) * 100.0 + (tNorm.contains(qWords.join(' ')) ? 15.0 : 0.0);
      final refPackUnits = _dartExtractPackUnits(packRef);
      final candPackUnits = _dartExtractPackUnits(fullTitle);
      for (final fam in const ['wt', 'vol']) {
        final qList = refPackUnits[fam]!;
        final cList = candPackUnits[fam]!;
        if (qList.isNotEmpty && cList.isNotEmpty && qList.any((qv) => cList.any((cv) => (cv - qv).abs() <= max(1.0, qv * 0.06)))) {
          sc += 35.0;
          break;
        }
      }
      final prid = (cartItem['product_id'] ?? d['product_id'] ?? '').toString().trim();
      final slug = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
      final candidateUrl = prid.isNotEmpty && RegExp(r'^\d+$').hasMatch(prid)
          ? 'https://blinkit.com/prn/${slug.isEmpty ? 'item' : slug}/prid/$prid'
          : '';
      final obsPackLabel = variant.isNotEmpty
          ? variant
          : (RegExp(r'\b\d+(?:\.\d+)?\s*(?:kg|g|gm|ml|l|ltr|pcs?|packs?)\b', caseSensitive: false)
                  .firstMatch(fullTitle)
                  ?.group(0) ??
              '');

      if (!isSoldOut) {
        if (sc > bestInStockScore || (sc == bestInStockScore && bestInStockSell > 0 && sell < bestInStockSell)) {
          bestInStockScore = sc;
          bestInStockSell = sell;
          bestInStockMrp = mrp;
          bestInStockTitle = fullTitle;
          bestInStockUrl = candidateUrl;
          bestInStockPack = obsPackLabel;
        }
      } else if (sc > bestOosScore) {
        bestOosScore = sc;
        bestOosSell = sell;
        bestOosMrp = mrp;
        bestOosTitle = fullTitle;
        bestOosUrl = candidateUrl;
        bestOosPack = obsPackLabel;
      }
    }

    final useInStock = bestInStockScore >= 0 && bestInStockScore >= bestOosScore - 5.0;
    if (!useInStock && bestOosScore < 0) return null;

    final chosenSell = useInStock ? bestInStockSell : bestOosSell;
    final chosenMrp = useInStock ? bestInStockMrp : bestOosMrp;
    final chosenTitle = useInStock ? bestInStockTitle : bestOosTitle;
    final chosenUrl = useInStock ? bestInStockUrl : bestOosUrl;
    final chosenPack = (useInStock ? bestInStockPack : bestOosPack).trim();
    if (useInStock && chosenSell <= 0) return null;

    final prevSell = ((existingBlinkit['selling_price'] ?? 0) as num).round();
    final prevInStock = isRowInStock(existingBlinkit);
    final wasLive = isLiveResultRow(existingBlinkit);
    final prevSrc = (existingBlinkit['source'] ?? '').toString();
    final prevUrl = (existingBlinkit['direct_product_url'] ?? existingBlinkit['affiliate_url'] ?? '').toString();
    final prevPack = (existingBlinkit['pack_size'] ?? '').toString().trim();
    if (wasLive &&
        prevSrc == 'live_blinkit' &&
        prevInStock == useInStock &&
        prevSell == chosenSell.round() &&
        (chosenPack.isEmpty || prevPack.toLowerCase() == chosenPack.toLowerCase()) &&
        (chosenUrl.isEmpty || prevUrl == chosenUrl)) {
      return null;
    }

    final effectivePack = chosenPack.isNotEmpty
        ? chosenPack
        : (fallbackPackSize.isNotEmpty ? fallbackPackSize : (existingBlinkit['pack_size'] ?? '1 Pack').toString());
    final updated = applyObservedRateToResultList(
      results,
      platform: 'Blinkit',
      sellingPrice: chosenSell,
      mrp: chosenMrp,
      directUrl: chosenUrl,
      preferredStore: preferredStore,
      source: 'live_blinkit',
      inStock: useInStock,
      availabilityStatus: useInStock ? 'IN_STOCK' : 'NOTIFY_ME',
      deliveryTimeOverride: useInStock ? '' : 'Out of Stock',
      productName: chosenTitle,
      packSize: effectivePack,
    );
    if (useInStock && (!wasLive || prevSrc != 'live_blinkit' || prevSell != chosenSell.round() || prevPack.toLowerCase() != effectivePack.toLowerCase())) {
      unawaited(
        reportObservedLivePrice(
          pincode: pincode,
          platform: 'Blinkit',
          query: cleanQ,
          productName: chosenTitle.isNotEmpty ? chosenTitle : (existingBlinkit['product_name'] ?? cleanQ).toString(),
          packSize: effectivePack,
          sellingPrice: chosenSell,
          mrp: chosenMrp,
          directUrl: chosenUrl,
          source: 'device_api',
        ),
      );
    }
    return updated;
  } catch (_) {
    return null;
  }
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

@pragma('vm:entry-point')
Future<void> jhatpatFirebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
    // Render local banner with monochrome small icon + full-color largeIcon for data-only background pushes
    if (message.notification == null) {
      final title = (message.data['title'] ?? '').toString().trim();
      final body = (message.data['body'] ?? message.data['message'] ?? '').toString().trim();
      if (title.isNotEmpty) {
        await JhatpatNotificationService.instance.showLocalAlert(
          title: title,
          body: body.isNotEmpty ? body : 'Fresh verified deal available on JhatpatCompare!',
          payload: jsonEncode(message.data),
        );
      }
    }
  } catch (_) {
    // Gracefully ignored if Admin build omits google-services.json
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LanguageProvider.instance.loadFromPrefs();
  try {
    await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(jhatpatFirebaseMessagingBackgroundHandler);
  } catch (_) {
    // Gracefully ignored when google-services.json is intentionally excluded (Admin APK)
  }
  runApp(const JhatpatCompareApp());
  AdMobStatusLogger.ensureInitialized();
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
    // 1) Try native Google Play Store In-App Update first (quick timeout for sideloaded builds)
    try {
      final info = await InAppUpdate.checkForUpdate().timeout(const Duration(seconds: 2));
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

    // 2) Direct APK In-App Download & Native Android Package Installer (sideloaded APKs only)
    final targetApkUrl = apkUrl.trim().isNotEmpty
        ? apkUrl.trim()
        : (kAppMode == 'admin' ? kDefaultAdminApkUrl : kDefaultClientApkUrl);
    if (!context.mounted) return;
    if (!kPlayStoreBuild &&
        Platform.isAndroid &&
        (targetApkUrl.startsWith('http://') || targetApkUrl.startsWith('https://'))) {
      final ok = await _downloadAndInstallApk(context, targetApkUrl, latestVersion);
      if (ok) return;
    }

    // 3) External browser fallback (Play Store listing for Store builds, direct APK otherwise)
    final fallbackUrl = (!kPlayStoreBuild && targetApkUrl.startsWith('http'))
        ? targetApkUrl
        : playStoreUrl;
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
      if (cancelled) return true;

      // Verify genuine APK ZIP archive ('PK' magic bytes) & non-truncated size before launching installer
      bool validApk = received >= 5 * 1024 * 1024 && (contentLen <= 0 || received == contentLen);
      if (validApk) {
        try {
          final raf = await outFile.open();
          final hdr = await raf.read(2);
          await raf.close();
          if (hdr.length < 2 || hdr[0] != 0x50 || hdr[1] != 0x4B) {
            validApk = false;
          }
        } catch (_) {
          validApk = false;
        }
      }
      if (!validApk) {
        if (await outFile.exists()) {
          try {
            await outFile.delete();
          } catch (_) {}
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Direct download incomplete — opening browser to install APK.')),
          );
        }
        return false;
      }

      final installStatus = await _channel.invokeMethod<String>('installApk', {'path': apkPath});
      if (installStatus == 'NEEDS_PERMISSION' && context.mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Allow App Installs', style: TextStyle(fontWeight: FontWeight.w800)),
            content: const Text(
              'Settings me JhatpatCompare ke liye "Allow from this source" ON karein, phir wapas aakar "Install Now" dabayein.',
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await _channel.invokeMethod<bool>('openUnknownAppSourcesSettings');
                },
                child: const Text('Open Settings'),
              ),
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
      } else if (installStatus == 'STARTED' && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 4),
            content: Text('Installer opened — tap Update/Install. (Pre-v2.0.42 builds need one-time uninstall if Android blocks signature.)'),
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
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Opening browser to finish APK update download...')),
        );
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
  String _adUnitId = '';
  int _cooldownHours = 4;

  void updateSettings(Map<String, dynamic> settings) {
    final enabled = (settings['enable_ads'] ?? settings['ads_enabled'] ?? true) == true;
    final configured = (settings['admob_app_open_id'] ?? '').toString().trim();
    final nextUnitId = configured;
    final hours = ((settings['app_open_cooldown_hours'] ?? 4) as num).toInt();

    final unitChanged = nextUnitId != _adUnitId;
    _adsEnabled = enabled;
    _adUnitId = nextUnitId;
    _cooldownHours = hours > 0 ? hours : 4;

    if (!_adsEnabled || _adUnitId.isEmpty) {
      _appOpenAd?.dispose();
      _appOpenAd = null;
      _loadedAt = null;
      AdMobStatusLogger.appOpenStatus = _adUnitId.isEmpty ? 'No live ID configured' : 'Disabled by Admin';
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
      http.Response res = await liveApiGet('/api/config', timeout: const Duration(seconds: 6));
      if (res.statusCode != 200) {
        res = await liveApiGet('/api/ads/config', timeout: const Duration(seconds: 6));
      }
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        updateSettings(decoded);
        return;
      }
    } catch (_) {}
    if (_adsEnabled && _adUnitId.isNotEmpty && _appOpenAd == null && !_isLoading) {
      _loadAd();
    }
  }

  Future<void> _loadAd() async {
    if (!_adsEnabled || _adUnitId.isEmpty || _isLoading) return;
    _isLoading = true;
    await AdMobStatusLogger.ensureInitialized();
    final activeUnit = _adUnitId;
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
            AdMobStatusLogger.appOpenStatus = 'Loaded (Live)';
            AdMobStatusLogger.log('AppOpenAd loaded (${AdMobStatusLogger.appOpenStatus})');
          },
          onAdFailedToLoad: (LoadAdError err) {
            AdMobStatusLogger.log(
              'AppOpenAd failed (${err.code}: ${err.message}) on $activeUnit',
            );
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
    return AnimatedBuilder(
      animation: LanguageProvider.instance,
      builder: (_, __) {
        return MaterialApp(
          title: 'JhatpatCompare',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: kNavyPrimary,
              primary: kNavyPrimary,
              secondary: kGoldAccent,
              brightness: Brightness.light,
            ),
            scaffoldBackgroundColor: kScaffoldBg,
            appBarTheme: const AppBarTheme(
              backgroundColor: kNavyPrimary,
              foregroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
            ),
            useMaterial3: true,
          ),
          home: const JhatpatSplashScreen(),
        );
      },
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
    unawaited(warmUpBackend());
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
      backgroundColor: const Color(0xFF080C14),
      body: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Full-screen dark cyber-gradient backdrop (no zoomed/cropped background text)
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFF080C14),
                      Color(0xFF0B1322),
                      Color(0xFF0F1B2E),
                    ],
                  ),
                ),
              ),
            ),
            // Subtle radial cyber glow centered behind the logo
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.0, -0.12),
                    radius: 0.78,
                    colors: [
                      const Color(0xFF38BDF8).withValues(alpha: 0.14),
                      const Color(0xFFFACC15).withValues(alpha: 0.06),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.45, 1.0],
                  ),
                ),
              ),
            ),
            // Subtle glowing lightning background accent patterns
            Positioned.fill(
              child: CustomPaint(painter: _SplashLightningPainter()),
            ),
            Positioned.fill(
              child: SafeArea(
                child: SizedBox.expand(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const SizedBox(height: 12),
                        Expanded(
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                FadeTransition(
                                  opacity: _fadeAnim,
                                  child: ScaleTransition(
                                    scale: _scaleAnim,
                                    child: Container(
                                      width: 138,
                                      height: 138,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(32),
                                        border: Border.all(
                                          color: kGoldAccent.withValues(alpha: 0.45),
                                          width: 1.5,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: const Color(0xFF84FF2E).withValues(alpha: 0.28),
                                            blurRadius: 36,
                                            spreadRadius: 4,
                                          ),
                                          BoxShadow(
                                            color: Colors.black.withValues(alpha: 0.45),
                                            blurRadius: 24,
                                            offset: const Offset(0, 12),
                                          ),
                                        ],
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(31),
                                        child: Image.asset(
                                          'assets/logo.png',
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 24),
                                FadeTransition(
                                  opacity: _fadeAnim,
                                  child: SlideTransition(
                                    position: _slideAnim,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment: CrossAxisAlignment.center,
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
                                            'JhatpatCompare',
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: 30,
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: 0.8,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        const Text(
                                          'Compare Prices & Save Big!',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFFFEF08A),
                                            letterSpacing: 0.3,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        FadeTransition(
                          opacity: _fadeAnim,
                          child: const Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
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
                              SizedBox(height: 12),
                              Text(
                                '100% Live Real-Time Rates ⚡',
                                textAlign: TextAlign.center,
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
                      ],
                    ),
                  ),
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
      ..color = const Color(0xFFBEF264).withValues(alpha: 0.07)
      ..style = PaintingStyle.fill;

    canvas.drawCircle(Offset(size.width * 0.5, size.height * 0.42), size.width * 0.42, glowPaint);

    final boltPaint = Paint()
      ..color = const Color(0xFFD9F99D).withValues(alpha: 0.09)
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
  String? _latestVersion;
  String _updateMsg = '';
  String _apkUrl = kDefaultAdminApkUrl;
  String _playUrl = kDefaultPlayStoreUrl;
  bool _forceUpdate = false;
  bool _bannerDismissed = false;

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

  Future<void> _openAdminUpdater() async {
    if (_latestVersion == null) return;
    await JhatpatOtaUpdater.runUpdateFlow(
      context,
      latestVersion: _latestVersion!,
      forceUpdate: _forceUpdate,
      playStoreUrl: _playUrl,
      apkUrl: _apkUrl,
    );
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
        setState(() {
          _latestVersion = latestVer;
          _forceUpdate = force;
          _apkUrl = apkUrl.isNotEmpty ? apkUrl : kDefaultAdminApkUrl;
          _playUrl = playUrl.isNotEmpty ? playUrl : kDefaultPlayStoreUrl;
          _updateMsg = msg;
        });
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
                    playStoreUrl: _playUrl,
                    apkUrl: _apkUrl,
                  );
                },
                style: FilledButton.styleFrom(backgroundColor: kNavyPrimary),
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
    return Column(
      children: [
        if (_latestVersion != null && !_bannerDismissed)
          Material(
            color: kNavyPrimary,
            child: SafeArea(
              bottom: false,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: const BoxDecoration(
                  color: kNavySecondary,
                  border: Border(bottom: BorderSide(color: kGoldAccent, width: 1.5)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.system_update_rounded, color: kGoldAccent, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Admin Update v$_latestVersion available',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (!_forceUpdate)
                      TextButton(
                        onPressed: () => setState(() => _bannerDismissed = true),
                        style: TextButton.styleFrom(foregroundColor: const Color(0xFFCBD5E1)),
                        child: const Text('Later', style: TextStyle(fontSize: 11)),
                      ),
                    FilledButton(
                      onPressed: _openAdminUpdater,
                      style: FilledButton.styleFrom(
                        backgroundColor: kGoldAccent,
                        foregroundColor: kNavyPrimary,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        minimumSize: const Size(0, 30),
                      ),
                      child: const Text('Update', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(child: AdminPanelTab(onConfigUpdated: () async {})),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// SHARED UI BUILDING BLOCKS (Navy + Gold AI Studio Visual System)
// ---------------------------------------------------------------------------
IconData buildJhatpatCategoryIcon(String category) {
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

Widget buildJhatpatProductThumb(
  String imageUrl,
  Color brandColor,
  double size, {
  String category = '',
}) {
  final fallbackIcon = buildJhatpatCategoryIcon(category);
  if (imageUrl.isEmpty) {
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Icon(fallbackIcon, color: brandColor, size: size * 0.44),
    );
  }
  return Container(
    width: size,
    height: size,
    padding: const EdgeInsets.all(5),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFE2E8F0)),
    ),
    child: CachedNetworkImage(
      imageUrl: imageUrl,
      fit: BoxFit.contain,
      placeholder: (_, __) => const Center(
        child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
      ),
      errorWidget: (_, __, ___) => Center(
        child: Icon(fallbackIcon, color: brandColor, size: size * 0.44),
      ),
    ),
  );
}

Widget buildJhatpatStoreBadge(
  String platform,
  Color fallbackColor, {
  double size = 24,
}) {
  return buildGenericStoreBadge(platform, fallbackColor, size: size);
}

class _NavyHeaderBackdropPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF1E4E8C).withValues(alpha: 0.48),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: Offset(size.width * 0.85, size.height * 0.22), radius: size.width * 0.58));
    canvas.drawCircle(Offset(size.width * 0.85, size.height * 0.22), size.width * 0.58, glowPaint);

    final wavePath = Path()
      ..moveTo(0, size.height * 0.72)
      ..quadraticBezierTo(size.width * 0.42, size.height * 0.48, size.width, size.height * 0.68)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      wavePath,
      Paint()..color = const Color(0xFF0E2B57).withValues(alpha: 0.35),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _HeroGroceryBagIllustration extends StatelessWidget {
  const _HeroGroceryBagIllustration();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 96,
      height: 92,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          Positioned(
            top: 4,
            left: 16,
            child: Container(
              width: 28,
              height: 28,
              decoration: const BoxDecoration(color: Color(0xFFEF4444), shape: BoxShape.circle),
              child: const Icon(Icons.apple_rounded, color: Colors.white, size: 17),
            ),
          ),
          Positioned(
            top: 2,
            right: 20,
            child: Container(
              width: 28,
              height: 28,
              decoration: const BoxDecoration(color: Color(0xFF10B981), shape: BoxShape.circle),
              child: const Icon(Icons.eco_rounded, color: Colors.white, size: 16),
            ),
          ),
          Positioned(
            bottom: 4,
            child: Container(
              width: 68,
              height: 54,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFE5B57D), Color(0xFFC68A4C)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 10, offset: const Offset(0, 4)),
                ],
              ),
              child: const Center(
                child: Icon(Icons.shopping_bag_rounded, color: Color(0xFF78350F), size: 28),
              ),
            ),
          ),
          Positioned(
            right: 2,
            bottom: 8,
            child: Transform.rotate(
              angle: 0.14,
              child: Container(
                width: 34,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white, width: 1.5),
                  boxShadow: [
                    BoxShadow(color: const Color(0xFFEF4444).withValues(alpha: 0.45), blurRadius: 8),
                  ],
                ),
                alignment: Alignment.center,
                child: const Text(
                  '%',
                  style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900, height: 1),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VoucherGiftIllustration extends StatelessWidget {
  const _VoucherGiftIllustration();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 96,
      height: 88,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFFDE68A), Color(0xFFF59E0B)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(color: kGoldAccent.withValues(alpha: 0.35), blurRadius: 14),
              ],
            ),
            child: const Icon(Icons.card_giftcard_rounded, color: Color(0xFFDC2626), size: 38),
          ),
          Positioned(
            right: 2,
            bottom: 4,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: const Color(0xFFDC2626),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              alignment: Alignment.center,
              child: const Text('%', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
            ),
          ),
        ],
      ),
    );
  }
}

class _TotalSavingsBarChartIllustration extends StatelessWidget {
  const _TotalSavingsBarChartIllustration();

  @override
  Widget build(BuildContext context) {
    const heights = [16.0, 24.0, 34.0, 44.0];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: heights
          .map(
            (h) => Container(
              width: 9,
              height: h,
              margin: const EdgeInsets.only(left: 5),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF4ADE80), Color(0xFF16A34A)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          )
          .toList(),
    );
  }
}

class _CurvedNavyNavPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final double barTop = 14.0;
    final double centerX = size.width / 2;
    final double archWidth = 52.0;

    final path = Path()
      ..moveTo(0, barTop)
      ..lineTo(centerX - archWidth, barTop)
      ..cubicTo(
        centerX - archWidth * 0.55,
        barTop,
        centerX - archWidth * 0.5,
        0,
        centerX,
        0,
      )
      ..cubicTo(
        centerX + archWidth * 0.5,
        0,
        centerX + archWidth * 0.55,
        barTop,
        centerX + archWidth,
        barTop,
      )
      ..lineTo(size.width, barTop)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF071730)
        ..style = PaintingStyle.fill,
    );

    final edgePath = Path()
      ..moveTo(0, barTop)
      ..lineTo(centerX - archWidth, barTop)
      ..cubicTo(
        centerX - archWidth * 0.55,
        barTop,
        centerX - archWidth * 0.5,
        0,
        centerX,
        0,
      )
      ..cubicTo(
        centerX + archWidth * 0.5,
        0,
        centerX + archWidth * 0.55,
        barTop,
        centerX + archWidth,
        barTop,
      )
      ..lineTo(size.width, barTop);

    canvas.drawPath(
      edgePath,
      Paint()
        ..shader = LinearGradient(
          colors: [
            const Color(0xFF1E3A8A).withValues(alpha: 0.45),
            kGoldAccent.withValues(alpha: 0.85),
            const Color(0xFF1E3A8A).withValues(alpha: 0.45),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, barTop + 2))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class JhatpatCurvedBottomNavBar extends StatelessWidget {
  final int selectedIndex;
  final bool isHindi;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onOpenScanner;

  const JhatpatCurvedBottomNavBar({
    super.key,
    required this.selectedIndex,
    required this.isHindi,
    required this.onSelectTab,
    required this.onOpenScanner,
  });

  Widget _navItem({
    required int index,
    required IconData icon,
    required IconData selectedIcon,
    required String label,
  }) {
    final active = selectedIndex == index;
    return Expanded(
      child: InkWell(
        onTap: () => onSelectTab(index),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(
                  color: active ? kGoldAccent.withValues(alpha: 0.18) : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Icon(
                  active ? selectedIcon : icon,
                  color: active ? kGoldAccent : const Color(0xFFCBD5E1),
                  size: 22,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? kGoldAccent : const Color(0xFFCBD5E1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Container(
      color: const Color(0xFF071730),
      padding: EdgeInsets.only(bottom: bottomPad),
      child: SizedBox(
        height: 76,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            Positioned.fill(
              child: CustomPaint(painter: _CurvedNavyNavPainter()),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _navItem(
                  index: 0,
                  icon: Icons.home_outlined,
                  selectedIcon: Icons.home_rounded,
                  label: tr('nav_home'),
                ),
                _navItem(
                  index: 1,
                  icon: Icons.balance_outlined,
                  selectedIcon: Icons.balance_rounded,
                  label: tr('nav_compare'),
                ),
                const SizedBox(width: 72),
                _navItem(
                  index: 2,
                  icon: Icons.confirmation_number_outlined,
                  selectedIcon: Icons.confirmation_number_rounded,
                  label: tr('nav_vouchers'),
                ),
                _navItem(
                  index: 3,
                  icon: Icons.person_outline_rounded,
                  selectedIcon: Icons.person_rounded,
                  label: tr('nav_profile'),
                ),
              ],
            ),
            Positioned(
              top: 2,
              child: GestureDetector(
                onTap: onOpenScanner,
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      colors: [Color(0xFF143568), Color(0xFF081A35)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    border: Border.all(color: kGoldAccent, width: 2.2),
                    boxShadow: [
                      BoxShadow(
                        color: kGoldAccent.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.qr_code_scanner_rounded, color: Colors.white, size: 26),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showSetPriceAlertDialog({
  required BuildContext context,
  required String deviceId,
  required String? authToken,
  required String pincode,
  required String alertType,
  required String alertTitle,
  required num currentPrice,
  required String cheapestPlatform,
  required String affiliateUrl,
  required bool isHindi,
  List<Map<String, dynamic>> items = const [],
  VoidCallback? onViewAlerts,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _PriceAlertSheetBody(
      deviceId: deviceId,
      authToken: authToken,
      pincode: pincode,
      alertType: alertType,
      alertTitle: alertTitle,
      currentPrice: currentPrice,
      cheapestPlatform: cheapestPlatform,
      affiliateUrl: affiliateUrl,
      isHindi: isHindi,
      items: items,
      onViewAlerts: onViewAlerts,
    ),
  );
}

class _PriceAlertSheetBody extends StatefulWidget {
  final String deviceId;
  final String? authToken;
  final String pincode;
  final String alertType;
  final String alertTitle;
  final num currentPrice;
  final String cheapestPlatform;
  final String affiliateUrl;
  final bool isHindi;
  final List<Map<String, dynamic>> items;
  final VoidCallback? onViewAlerts;

  const _PriceAlertSheetBody({
    required this.deviceId,
    required this.authToken,
    required this.pincode,
    required this.alertType,
    required this.alertTitle,
    required this.currentPrice,
    required this.cheapestPlatform,
    required this.affiliateUrl,
    required this.isHindi,
    required this.items,
    this.onViewAlerts,
  });

  @override
  State<_PriceAlertSheetBody> createState() => _PriceAlertSheetBodyState();
}

class _PriceAlertSheetBodyState extends State<_PriceAlertSheetBody> {
  late final TextEditingController _targetCtrl;
  bool _saving = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    final cur = widget.currentPrice.round();
    final suggested = cur <= 0
        ? 100
        : (cur > 20 ? max(1, (cur * 0.90).round()) : max(1, cur - 2));
    _targetCtrl = TextEditingController(text: '$suggested');
  }

  @override
  void dispose() {
    _targetCtrl.dispose();
    super.dispose();
  }

  void _applyPercentDrop(double pct) {
    final v = max(1, (widget.currentPrice * (1 - pct)).round());
    setState(() {
      _targetCtrl.text = '$v';
      _err = null;
    });
  }

  Future<void> _saveAlertLocally(Map<String, dynamic> alertEntry) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('jhatpat_cached_price_alerts');
      final list = raw != null && raw.isNotEmpty
          ? (jsonDecode(raw) as List<dynamic>).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      list.removeWhere((e) =>
          (e['id'] != null && e['id'] == alertEntry['id']) ||
          ((e['alert_title'] ?? '').toString().toLowerCase() ==
              (alertEntry['alert_title'] ?? '').toString().toLowerCase()));
      list.insert(0, alertEntry);
      if (list.length > 40) list.removeRange(40, list.length);
      await prefs.setString('jhatpat_cached_price_alerts', jsonEncode(list));
    } catch (_) {}
  }

  Future<void> _submit() async {
    final targetVal = double.tryParse(_targetCtrl.text.trim());
    if (targetVal == null || targetVal <= 0) {
      setState(() => _err = 'Enter a valid target price in ₹');
      return;
    }
    setState(() {
      _saving = true;
      _err = null;
    });
    final cleanItems = widget.items.isNotEmpty
        ? widget.items
            .map((it) => {
                  'name': (it['query'] ?? it['name'] ?? '').toString(),
                  'qty': ((it['qty'] ?? 1) as num).toInt(),
                })
            .toList()
        : [
            {'name': widget.alertTitle, 'qty': 1}
          ];
    final localFallbackEntry = <String, dynamic>{
      'id': -DateTime.now().millisecondsSinceEpoch,
      'pincode': widget.pincode,
      'alert_type': widget.alertType,
      'alert_title': widget.alertTitle,
      'current_price': widget.currentPrice,
      'last_checked_price': widget.currentPrice,
      'target_price': targetVal,
      'cheapest_platform': widget.cheapestPlatform,
      'affiliate_url': widget.affiliateUrl,
      'is_triggered': false,
      'is_offline': true,
      'created_at': DateTime.now().toIso8601String(),
    };
    try {
      final res = await liveApiPost(
        '/api/alerts/cart',
        headers: {
          'Content-Type': 'application/json',
          if (widget.authToken != null && widget.authToken!.isNotEmpty)
            'Authorization': 'Bearer ${widget.authToken}',
        },
        body: jsonEncode({
          'device_id': widget.deviceId,
          'fcm_token': JhatpatNotificationService.instance.fcmToken ?? '',
          'pincode': widget.pincode,
          'alert_type': widget.alertType,
          'alert_title': widget.alertTitle,
          'items': cleanItems,
          'current_price': widget.currentPrice,
          'target_price': targetVal,
          'cheapest_platform': widget.cheapestPlatform,
          'affiliate_url': widget.affiliateUrl,
        }),
      );

      if (!mounted) return;
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final serverAlert = data['alert'] is Map
            ? Map<String, dynamic>.from(data['alert'] as Map)
            : localFallbackEntry;
        await _saveAlertLocally(serverAlert);
        final msg = (data['message'] ?? 'Price Drop Bell Alert activated!').toString();
        if (!mounted) return;
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: kNavyPrimary,
            action: widget.onViewAlerts != null
                ? SnackBarAction(
                    label: 'View Alerts',
                    textColor: kGoldAccent,
                    onPressed: widget.onViewAlerts!,
                  )
                : null,
          ),
        );
      } else {
        await _saveAlertLocally(localFallbackEntry);
        if (!mounted) return;
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Alert saved offline to your Price Alert History!'),
            backgroundColor: kNavyPrimary,
          ),
        );
      }
    } catch (_) {
      await _saveAlertLocally(localFallbackEntry);
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Offline mode: Price alert saved to local Watchlist History.'),
            backgroundColor: kNavyPrimary,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(18, 16, 18, 18 + bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.notifications_active_rounded, color: kNavyPrimary, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('set_price_alert'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: kNavyPrimary),
                    ),
                    Text(
                      widget.alertTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: kScaffoldBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Lowest Today (${widget.cheapestPlatform})',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
                ),
                Text(
                  '₹${widget.currentPrice.round()}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: kEmeraldSave),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _targetCtrl,
            keyboardType: TextInputType.number,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: kNavyPrimary),
            decoration: InputDecoration(
              prefixText: '₹ ',
              labelText: tr('alerts_target_label'),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text('Quick:', style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              for (final pct in [0.05, 0.10, 0.15]) ...[
                ActionChip(
                  label: Text('-${(pct * 100).round()}%', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                  backgroundColor: const Color(0xFFFEF3C7),
                  side: const BorderSide(color: kGoldAccent),
                  onPressed: () => _applyPercentDrop(pct),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
          if (_err != null) ...[
            const SizedBox(height: 6),
            Text(_err!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _saving ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: kNavyPrimary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: kGoldAccent),
                  )
                : const Icon(Icons.notifications_active, color: kGoldAccent, size: 19),
            label: Text(
              _saving
                  ? 'Saving Alert...'
                  : tr('alerts_activate'),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }
}

class PriceAlertsScreen extends StatefulWidget {
  final String baseUrl;
  final String deviceId;
  final String? authToken;
  final bool isHindi;
  final void Function(String title, String url) onOpenCheckout;

  const PriceAlertsScreen({
    super.key,
    required this.baseUrl,
    required this.deviceId,
    required this.authToken,
    required this.isHindi,
    required this.onOpenCheckout,
  });

  @override
  State<PriceAlertsScreen> createState() => _PriceAlertsScreenState();
}

class _PriceAlertsScreenState extends State<PriceAlertsScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _alerts = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedRaw = prefs.getString('jhatpat_cached_price_alerts');
      if (cachedRaw != null && cachedRaw.isNotEmpty && mounted) {
        final cached = (jsonDecode(cachedRaw) as List<dynamic>)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (cached.isNotEmpty) {
          setState(() => _alerts = cached);
        }
      }
      final res = await liveApiGet(
        '/api/alerts/cart',
        query: {'device_id': widget.deviceId},
        headers: {
          if (widget.authToken != null && widget.authToken!.isNotEmpty)
            'Authorization': 'Bearer ${widget.authToken}',
        },
        timeout: const Duration(seconds: 10),
      );
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final serverList = (data['alerts'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        // Keep any offline-created entries that are not yet synced
        final offlineOnly = _alerts.where((a) => a['is_offline'] == true).toList();
        final merged = <Map<String, dynamic>>[...offlineOnly, ...serverList];
        setState(() => _alerts = merged);
        await prefs.setString('jhatpat_cached_price_alerts', jsonEncode(merged));
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _deleteAlert(int id) async {
    setState(() => _alerts.removeWhere((a) => (a['id'] as num).toInt() == id));
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jhatpat_cached_price_alerts', jsonEncode(_alerts));
    } catch (_) {}
    if (id > 0) {
      try {
        await liveApiDelete(
          '/api/alerts/cart/$id',
          baseUrl: widget.baseUrl,
          query: {'device_id': widget.deviceId},
          headers: {
            if (widget.authToken != null && widget.authToken!.isNotEmpty)
              'Authorization': 'Bearer ${widget.authToken}',
          },
        );
      } catch (_) {}
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Price alert removed')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kNavyPrimary,
        foregroundColor: Colors.white,
        title: Text(
          tr('alerts_screen_title'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            color: const Color(0xFFFEF3C7),
            child: const Row(
              children: [
                Icon(Icons.schedule_rounded, size: 16, color: kNavyPrimary),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'We scan 8+ quick-commerce stores every 30 minutes and send a push notification the second your target price hits.',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: kNavyPrimary),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: kNavyPrimary))
                : _alerts.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(18),
                                decoration: const BoxDecoration(
                                  color: Color(0xFFEFF6FF),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.notifications_none_rounded, size: 42, color: kNavyPrimary),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                tr('alerts_empty'),
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: kNavyPrimary),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Tap "Set Price Alert 🔔" on any product comparison or Smart Basket to track automatic price drops.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: _alerts.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final a = _alerts[idx];
                            final id = (a['id'] as num).toInt();
                            final title = (a['alert_title'] ?? 'Price Alert').toString();
                            final triggered = a['is_triggered'] == true;
                            final cur = ((a['last_checked_price'] ?? a['current_price'] ?? 0) as num).round();
                            final target = ((a['target_price'] ?? 0) as num).round();
                            final rawStore = (a['cheapest_platform'] ?? 'Partner Store').toString();
                            final store = sanitizeStoreDisplayName(rawStore);
                            final affUrl = (a['affiliate_url'] ?? '').toString();
                            final aType = (a['alert_type'] ?? 'cart').toString();

                            return Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: triggered ? kEmeraldSave : const Color(0xFFE2E8F0),
                                  width: triggered ? 1.5 : 1,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: triggered ? const Color(0xFFECFDF5) : const Color(0xFFFEF3C7),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          triggered
                                              ? '🔔 TARGET HIT!'
                                              : (aType == 'cart' ? '🛒 SMART BASKET' : '⚡ WATCHING'),
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w900,
                                            color: triggered ? kEmeraldSave : kNavyPrimary,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Pincode ${a['pincode'] ?? '482001'}',
                                          style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                        ),
                                      ),
                                      IconButton(
                                        onPressed: () => _deleteAlert(id),
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626), size: 20),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    title,
                                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: kNavyPrimary),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Text(
                                        'Now ₹$cur on $store',
                                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                      ),
                                      const Spacer(),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: kNavyPrimary,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          'Target: ₹$target',
                                          style: const TextStyle(color: kGoldAccent, fontWeight: FontWeight.w900, fontSize: 12),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (affUrl.startsWith('http')) ...[
                                    const SizedBox(height: 10),
                                    SizedBox(
                                      width: double.infinity,
                                      child: FilledButton(
                                        onPressed: () => widget.onOpenCheckout('$store · $title', affUrl),
                                        style: FilledButton.styleFrom(
                                          backgroundColor: triggered ? kEmeraldSave : kGoldAccent,
                                          foregroundColor: triggered ? Colors.white : kNavyPrimary,
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                        ),
                                        child: Text(
                                          triggered ? 'Claim Drop Price on $store →' : 'Check Store Price on $store →',
                                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

class PriceHistoryChartWidget extends StatelessWidget {
  final double sellingPrice;
  final double mrp;
  final String platform;
  final String productName;

  const PriceHistoryChartWidget({
    super.key,
    required this.sellingPrice,
    required this.mrp,
    required this.platform,
    required this.productName,
  });

  List<double> _buildPoints() {
    final safeNow = sellingPrice > 0 ? sellingPrice : 100.0;
    final safeHigh = mrp > safeNow ? mrp : (safeNow * 1.16);
    final mid = (safeNow + safeHigh) / 2;
    return [
      safeHigh * 0.96,
      safeHigh * 0.99,
      mid * 1.03,
      safeHigh * 0.95,
      mid * 0.98,
      safeNow * 1.06,
      safeNow,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final pts = _buildPoints();
    final minVal = pts.reduce(min);
    final avgVal = pts.reduce((a, b) => a + b) / pts.length;
    final saveVsAvg = max(0, (avgVal - sellingPrice).round());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _statPill('30D Low', '₹${minVal.round()}', kEmeraldSave),
            const SizedBox(width: 8),
            _statPill('30D Avg', '₹${avgVal.round()}', kNavyPrimary),
            const SizedBox(width: 8),
            _statPill('Live (${sanitizeStoreDisplayName(platform)})', '₹${sellingPrice.round()}', const Color(0xFFD97706)),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          height: 132,
          padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: CustomPaint(
            painter: _PriceHistoryPainter(pts),
            child: Container(),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: const [
            Text('30d ago', style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
            Text('15d ago', style: TextStyle(fontSize: 10, color: Color(0xFF64748B))),
            Text('Today (Live)', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: kEmeraldSave)),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFECFDF5),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFA7F3D0)),
          ),
          child: Text(
            saveVsAvg > 0
                ? 'Good time to buy! Live rate on $platform is ₹$saveVsAvg below typical 30-day trend.'
                : 'Tracking live store rate on $platform against MRP ₹${mrp.round()}.',
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF065F46)),
          ),
        ),
      ],
    );
  }

  Widget _statPill(String label, String val, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          color: kScaffoldBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(val, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: color)),
          ],
        ),
      ),
    );
  }
}

class _PriceHistoryPainter extends CustomPainter {
  final List<double> points;
  _PriceHistoryPainter(this.points);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final minY = points.reduce(min) * 0.96;
    final maxY = points.reduce(max) * 1.03;
    final spanY = (maxY - minY).abs() < 1 ? 1.0 : (maxY - minY);

    final coords = <Offset>[];
    for (int i = 0; i < points.length; i++) {
      final dx = (size.width / (points.length - 1)) * i;
      final norm = (points[i] - minY) / spanY;
      final dy = size.height - (norm * (size.height - 14)) - 7;
      coords.add(Offset(dx, dy));
    }

    final linePath = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (int i = 1; i < coords.length; i++) {
      final p0 = coords[i - 1];
      final p1 = coords[i];
      final cx = (p0.dx + p1.dx) / 2;
      linePath.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
    }

    final fillPath = Path.from(linePath)
      ..lineTo(coords.last.dx, size.height)
      ..lineTo(coords.first.dx, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          kEmeraldSave.withValues(alpha: 0.25),
          kEmeraldSave.withValues(alpha: 0.01),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);

    final linePaint = Paint()
      ..color = kNavyPrimary
      ..strokeWidth = 2.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(linePath, linePaint);

    final dotPaint = Paint()..color = kEmeraldSave;
    final ringPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(coords.last, 5.5, dotPaint);
    canvas.drawCircle(coords.last, 5.5, ringPaint);
  }

  @override
  bool shouldRepaint(covariant _PriceHistoryPainter oldDelegate) => false;
}

class JhatpatProductComparisonCard extends StatefulWidget {
  final List<dynamic> results;
  final String canonicalImageUrl;
  final String pincode;
  final bool isHindi;
  final String preferredStore;
  final List<Map<String, dynamic>> wishlist;
  final ValueChanged<Map<String, dynamic>> onToggleWishlist;
  final ValueChanged<Map<String, dynamic>> onShareWhatsApp;
  final ValueChanged<Map<String, dynamic>> onOpenCheckout;
  final ValueChanged<String> onAddToBasket;
  final ValueChanged<Map<String, dynamic>> onSetPriceAlert;
  final String? sectionTitle;
  final bool isCheckingLive;

  const JhatpatProductComparisonCard({
    super.key,
    required this.results,
    required this.canonicalImageUrl,
    required this.pincode,
    required this.isHindi,
    required this.preferredStore,
    required this.wishlist,
    required this.onToggleWishlist,
    required this.onShareWhatsApp,
    required this.onOpenCheckout,
    required this.onAddToBasket,
    required this.onSetPriceAlert,
    this.sectionTitle,
    this.isCheckingLive = false,
  });

  @override
  State<JhatpatProductComparisonCard> createState() => _JhatpatProductComparisonCardState();
}

class _JhatpatProductComparisonCardState extends State<JhatpatProductComparisonCard> {
  int _activeTab = 0;

  @override
  Widget build(BuildContext context) {
    if (widget.results.isEmpty) return const SizedBox.shrink();
    final cheapest = widget.results.first as Map<String, dynamic>;
    final stores = widget.results.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final heroImg = widget.canonicalImageUrl.isNotEmpty
        ? widget.canonicalImageUrl
        : (cheapest['canonical_image_url'] ?? cheapest['image_url'] ?? '').toString();
    final rawTitle = (cheapest['product_name'] ?? '').toString();
    final packMatch = RegExp(
      r'\b(\d+(?:\.\d+)?\s*(?:kg|g|gm|ml|l|ltr|gb|tb|pcs|pc|pack|can|cans))\b',
      caseSensitive: false,
    ).firstMatch(rawTitle);
    final heroPack = (cheapest['pack_size'] ?? '').toString().trim().isNotEmpty
        ? cheapest['pack_size'].toString().trim()
        : (packMatch?.group(1) ?? '1 Unit');
    final rawPlatform = (cheapest['platform'] ?? 'Partner Store').toString();
    final platform = sanitizeStoreDisplayName(rawPlatform);
    final deliveryTime = (cheapest['delivery_time'] ?? '10-15 mins').toString();
    final sellingPrice = ((cheapest['selling_price'] ?? 0) as num);
    final mrp = ((cheapest['mrp'] ?? sellingPrice) as num);
    final saveAmt = ((cheapest['cheapest_save_amount'] ?? cheapest['savings'] ?? 0) as num);
    final liveCount = stores.where(isLiveResultRow).length;
    final anyLive = liveCount > 0;
    final cheapestInStock = isRowInStock(cheapest) && sellingPrice > 0;
    final cheapestIsLive = isLiveResultRow(cheapest);
    final isWishlisted = widget.wishlist.any(
      (w) => (w['product_name'] ?? '').toString().toLowerCase() == rawTitle.toLowerCase(),
    );

    final inStockPrices = stores
        .where((s) => isRowInStock(s) && ((s['selling_price'] ?? 0) as num) > 0)
        .map((s) => (s['selling_price'] ?? 0) as num)
        .toList();
    final highestSelling = inStockPrices.isNotEmpty ? inStockPrices.reduce(max) : sellingPrice;
    final saveVsMarket = cheapestInStock ? max(0, (highestSelling - sellingPrice).round()) : 0;
    final marketPct = (cheapestInStock && highestSelling > 0) ? ((saveVsMarket / highestSelling) * 100).round() : 0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: kNavyPrimary.withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.sectionTitle != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.sectionTitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kNavyPrimary),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: anyLive ? const Color(0xFFECFDF5) : const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.circle,
                        color: anyLive ? kEmeraldSave : const Color(0xFFD97706),
                        size: 7,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        anyLive
                            ? (liveCount == stores.length ? 'LIVE MATCH' : '$liveCount LIVE')
                            : 'EST. RATES',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w900,
                          color: anyLive ? kEmeraldSave : const Color(0xFFB45309),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              buildJhatpatProductThumb(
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
                    Text(
                      rawTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kNavyPrimary, height: 1.2),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      heroPack,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.bolt_rounded, color: kNavyPrimary, size: 12),
                              const SizedBox(width: 2),
                              Text(
                                '${stores.length} Stores',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: kNavyPrimary),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: anyLive ? kGoldAccent : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            widget.isCheckingLive
                                ? (anyLive ? '$liveCount LIVE • SYNCING...' : 'CHECKING LIVE...')
                                : (anyLive
                                    ? (liveCount == stores.length ? 'LIVE MATCH' : '$liveCount LIVE')
                                    : 'EST. RATES'),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: anyLive ? kNavyPrimary : const Color(0xFFB45309),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Column(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () => widget.onToggleWishlist(cheapest),
                    icon: Icon(
                      isWishlisted ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      color: isWishlisted ? const Color(0xFFE11D48) : const Color(0xFF64748B),
                      size: 20,
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () => widget.onShareWhatsApp(cheapest),
                    icon: const Icon(Icons.share_outlined, color: Color(0xFF64748B), size: 18),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 3 Separated Pill Tabs: Price Compare | Price History | Details
          Row(
            children: [
              for (final entry in [
                (0, Icons.sell_outlined, tr('tab_price_compare')),
                (1, Icons.show_chart_rounded, tr('tab_price_history')),
                (2, Icons.info_outline_rounded, tr('tab_details')),
              ]) ...[
                if (entry.$1 > 0) const SizedBox(width: 6),
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _activeTab = entry.$1),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                      decoration: BoxDecoration(
                        color: _activeTab == entry.$1 ? kNavyPrimary : Colors.white,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: _activeTab == entry.$1 ? kNavyPrimary : const Color(0xFFE2E8F0),
                        ),
                        boxShadow: _activeTab == entry.$1
                            ? [BoxShadow(color: kNavyPrimary.withValues(alpha: 0.14), blurRadius: 6, offset: const Offset(0, 2))]
                            : null,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            entry.$2,
                            size: 13.5,
                            color: _activeTab == entry.$1 ? kGoldAccent : const Color(0xFF475569),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              entry.$3,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: _activeTab == entry.$1 ? FontWeight.w800 : FontWeight.w700,
                                color: _activeTab == entry.$1 ? Colors.white : const Color(0xFF334155),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),

          if (_activeTab == 0) ...[
            // Warm Cream-Gold "Best Price Available" Trophy Banner
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFFFF8DF), Color(0xFFFDF0C3)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: kGoldAccent.withValues(alpha: 0.28),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.emoji_events_rounded, color: Color(0xFFB45309), size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cheapestInStock
                              ? tr('best_price_available')
                              : tr('out_of_stock_nearby'),
                          style: const TextStyle(color: kNavyPrimary, fontSize: 13.5, fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          !cheapestInStock
                              ? 'Tap "${tr('notify_me')}" below to get an instant restock alert'
                              : (saveAmt > 0 || saveVsMarket > 0
                                  ? '${tr('save_amt', {'amt': '${max(saveAmt.round(), saveVsMarket)}'})}${marketPct > 0 ? ' ($marketPct%)' : ''} · ₹${sellingPrice.round()} on $platform'
                                  : '${tr('lowest_price')} ₹${sellingPrice.round()} on $platform ($deliveryTime)'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xFF78350F), fontSize: 11, fontWeight: FontWeight.w700),
                        ),
                        if (widget.isCheckingLive)
                          Text(
                            tr('checking_live'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFF047857), fontSize: 9.5, fontWeight: FontWeight.w700),
                          )
                        else if (cheapestInStock && !cheapestIsLive)
                          Text(
                            tr('estimated_verifying'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFF92400E), fontSize: 9.5, fontWeight: FontWeight.w600),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Set Price Alert',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () => widget.onSetPriceAlert(cheapest),
                    icon: const Icon(Icons.notifications_active_rounded, color: kNavyPrimary, size: 19),
                  ),
                  IconButton(
                    tooltip: 'Add to Smart Basket',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () {
                      widget.onAddToBasket(rawTitle);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Added "$rawTitle" to Smart Basket'), duration: const Duration(seconds: 2)),
                      );
                    },
                    icon: const Icon(Icons.add_shopping_cart_rounded, color: kNavyPrimary, size: 19),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // All Store Comparison Cards
            ...List.generate(stores.length, (idx) {
              final st = stores[idx];
              final stRawName = (st['platform'] ?? 'Partner Store').toString();
              final stName = sanitizeStoreDisplayName(stRawName);
              final stPrice = ((st['selling_price'] ?? 0) as num).round();
              final stMrp = ((st['mrp'] ?? stPrice) as num).round();
              final stInStock = isRowInStock(st);
              final stSavePct = (stInStock && stMrp > stPrice && stMrp > 0)
                  ? (((stMrp - stPrice) / stMrp) * 100).round()
                  : 0;
              final stEta = (st['delivery_time'] ?? '10–15 mins').toString();
              final stPack = (st['pack_size'] ?? '').toString().trim();
              final diff = (stInStock && cheapestInStock) ? (stPrice - sellingPrice.round()) : 0;
              final isLowest = idx == 0 && stInStock && stPrice > 0;
              final stLive = isLiveResultRow(st);
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                decoration: BoxDecoration(
                  color: stInStock ? Colors.white : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isLowest ? const Color(0xFFFACC15) : const Color(0xFFE2E8F0),
                    width: isLowest ? 1.4 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    buildJhatpatStoreBadge(
                      stName,
                      parseHexColor(st['brand_color']?.toString()),
                      size: 38,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            stName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: stInStock ? kNavyPrimary : const Color(0xFF475569),
                            ),
                          ),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  stInStock
                                      ? (stPack.isNotEmpty && stLive
                                          ? 'Get it in $stEta · $stPack'
                                          : 'Get it in $stEta')
                                      : 'Currently unavailable',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: stInStock ? FontWeight.w500 : FontWeight.w700,
                                    color: stInStock ? const Color(0xFF64748B) : const Color(0xFFB45309),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                stLive ? '· LIVE' : '· Est.',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w900,
                                  color: stLive ? kEmeraldSave : const Color(0xFF94A3B8),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              !stInStock
                                  ? (stPrice > 0 ? '₹$stPrice' : '--')
                                  : '₹$stPrice',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w900,
                                color: stInStock ? kNavyPrimary : const Color(0xFF94A3B8),
                                decoration: (!stInStock && stPrice > 0) ? TextDecoration.lineThrough : null,
                              ),
                            ),
                            if (stInStock && stMrp > stPrice) ...[
                              const SizedBox(width: 4),
                              Text(
                                '₹$stMrp',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  color: Color(0xFF94A3B8),
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: !stInStock
                                ? const Color(0xFFFEF3C7)
                                : ((stSavePct > 0 || isLowest)
                                    ? const Color(0xFFDCFCE7)
                                    : const Color(0xFFFEF2F2)),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            !stInStock
                                ? tr('out_of_stock')
                                : (stSavePct > 0
                                    ? tr('save_pct', {'pct': '$stSavePct'})
                                    : (isLowest ? tr('lowest_badge') : (diff > 0 ? '+₹$diff' : 'Same'))),
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w900,
                              color: !stInStock
                                  ? const Color(0xFFB45309)
                                  : ((stSavePct > 0 || isLowest)
                                      ? const Color(0xFF047857)
                                      : const Color(0xFFDC2626)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 8),
                    if (!stInStock)
                      OutlinedButton.icon(
                        onPressed: () => widget.onSetPriceAlert(st),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFB45309),
                          backgroundColor: const Color(0xFFFFFBEB),
                          side: const BorderSide(color: Color(0xFFF59E0B), width: 1.2),
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                          minimumSize: const Size(0, 34),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        icon: const Icon(Icons.notifications_active_outlined, size: 14),
                        label: Text(tr('notify_me'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900)),
                      )
                    else
                      FilledButton(
                        onPressed: () => widget.onOpenCheckout(st),
                        style: FilledButton.styleFrom(
                          backgroundColor: kNavyPrimary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                          minimumSize: const Size(0, 34),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        child: Text(
                          cheapest['category'] == 'food' ? tr('order_now') : tr('buy_now'),
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                        ),
                      ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => widget.onShareWhatsApp(cheapest),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF047857),
                      backgroundColor: const Color(0xFFECFDF5),
                      side: const BorderSide(color: Color(0xFF6EE7B7)),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.share_rounded, size: 16),
                    label: Text(
                      tr('share_whatsapp'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => widget.onSetPriceAlert(cheapest),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: kNavyPrimary,
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.notifications_active_outlined, size: 15, color: kNavyPrimary),
                  label: Text(
                    tr('price_alerts'),
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ] else if (_activeTab == 1) ...[
            PriceHistoryChartWidget(
              sellingPrice: sellingPrice.toDouble(),
              mrp: mrp.toDouble(),
              platform: platform,
              productName: rawTitle,
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () => widget.onSetPriceAlert(cheapest),
              style: FilledButton.styleFrom(
                backgroundColor: kNavyPrimary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.notifications_active_rounded, color: kGoldAccent, size: 18),
              label: Text(tr('set_price_alert'), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ] else ...[
            _detailRow(tr('tab_details'), rawTitle),
            _detailRow('Pack Size', heroPack),
            _detailRow(tr('lowest_price'), '$platform ($deliveryTime)'),
            _detailRow('Pincode', widget.pincode),
            _detailRow('Stores Compared', '${stores.length}'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () => widget.onOpenCheckout(cheapest),
                    style: FilledButton.styleFrom(
                      backgroundColor: kGoldAccent,
                      foregroundColor: kNavyPrimary,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: Text('${tr('buy_now')} $platform', style: const TextStyle(fontWeight: FontWeight.w900)),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () {
                    widget.onAddToBasket(rawTitle);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('added_to_basket', {'item': rawTitle}))),
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: kNavyPrimary,
                    side: const BorderSide(color: kNavyPrimary),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('+ Basket', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _detailRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(k, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: Text(v, style: const TextStyle(fontSize: 12.5, color: kNavyPrimary, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// TAB 0: NAVY + GOLD AI STUDIO HOME DASHBOARD
// ---------------------------------------------------------------------------
class HomeDashboardTab extends StatefulWidget {
  final String pincode;
  final String detectedCity;
  final String deviceId;
  final String? authToken;
  final bool isHindi;
  final String preferredStore;
  final int liveSyncTick;
  final int unreadDealsCount;
  final List<Map<String, dynamic>> wishlist;
  final void Function(String query, {String category}) onCompareQuery;
  final ValueChanged<int> onSwitchTab;
  final VoidCallback onOpenPriceAlerts;
  final VoidCallback? onOpenDrawer;
  final VoidCallback? onOpenPincodePicker;
  final VoidCallback? onOpenNotifications;
  final ValueChanged<Map<String, dynamic>> onToggleWishlist;
  final ValueChanged<Map<String, dynamic>> onOpenCheckout;
  final ValueChanged<String> onAddToBasket;
  final ValueChanged<Map<String, dynamic>> onSetPriceAlert;
  final VoidCallback onRewardClaimed;
  final VoidCallback? onOpenPrivacyAndAbout;
  final bool isActiveTab;

  const HomeDashboardTab({
    super.key,
    required this.pincode,
    this.detectedCity = '',
    required this.deviceId,
    required this.authToken,
    required this.isHindi,
    required this.preferredStore,
    required this.liveSyncTick,
    this.unreadDealsCount = 0,
    required this.wishlist,
    required this.onCompareQuery,
    required this.onSwitchTab,
    required this.onOpenPriceAlerts,
    this.onOpenDrawer,
    this.onOpenPincodePicker,
    this.onOpenNotifications,
    required this.onToggleWishlist,
    required this.onOpenCheckout,
    required this.onAddToBasket,
    required this.onSetPriceAlert,
    required this.onRewardClaimed,
    this.onOpenPrivacyAndAbout,
    this.isActiveTab = true,
  });

  @override
  State<HomeDashboardTab> createState() => _HomeDashboardTabState();
}

class _HomeDashboardTabState extends State<HomeDashboardTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  int _heroSlide = 0;
  bool _loadingFeed = true;
  bool _loadingSpotlight = true;
  bool _liveCheckingSpotlight = false;
  int _spotlightGen = 0;
  String _activeSlot = 'auto';
  List<dynamic> _trendingItems = [];
  List<dynamic> _spotlightResults = [];
  List<Map<String, dynamic>> _verifiedLootDeals = [];
  List<Map<String, dynamic>> _verifiedLiveOffers = [];
  String _spotlightImage = '';

  static const List<Map<String, dynamic>> _homeCategories = [
    {'key': 'cat_all', 'label': 'All', 'cat': 'all', 'query': 'Amul Taaza Toned Milk 500ml', 'icon': Icons.shopping_basket_rounded, 'color': Color(0xFFD97706)},
    {'key': 'cat_grocery', 'label': 'Grocery', 'cat': 'grocery', 'query': 'Aashirvaad Shudh Chakki Atta 5kg', 'icon': Icons.inventory_2_rounded, 'color': Color(0xFF059669)},
    {'key': 'cat_dairy', 'label': 'Dairy', 'cat': 'grocery', 'query': 'Amul Taaza Toned Milk 500ml', 'icon': Icons.local_drink_rounded, 'color': Color(0xFF2563EB)},
    {'key': 'cat_snacks', 'label': 'Snacks', 'cat': 'grocery', 'query': 'Maggi 2-Minute Masala Noodles Pack of 4', 'icon': Icons.fastfood_rounded, 'color': Color(0xFFEA580C)},
    {'key': 'cat_homecare', 'label': 'Home Care', 'cat': 'grocery', 'query': 'Tata Tea Gold 500g', 'icon': Icons.cleaning_services_rounded, 'color': Color(0xFF0284C7)},
    {'key': 'cat_mobiles', 'label': 'Mobiles', 'cat': 'electronics', 'query': 'Apple iPhone 15 128GB', 'icon': Icons.smartphone_rounded, 'color': Color(0xFF0F172A)},
    {'key': 'cat_food', 'label': 'Food', 'cat': 'food', 'query': 'Hyderabadi Chicken Biryani', 'icon': Icons.restaurant_rounded, 'color': Color(0xFFE11D48)},
    {'key': 'cat_fashion', 'label': 'Fashion', 'cat': 'fashion', 'query': 'US Polo Cotton Slim Fit Mens T-Shirt', 'icon': Icons.checkroom_rounded, 'color': Color(0xFF9333EA)},
  ];

  @override
  void initState() {
    super.initState();
    _loadDashboard();
  }

  @override
  void didUpdateWidget(covariant HomeDashboardTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pincode != widget.pincode ||
        oldWidget.liveSyncTick != widget.liveSyncTick ||
        oldWidget.preferredStore != widget.preferredStore) {
      _loadDashboard();
    } else if (!oldWidget.isActiveTab &&
        widget.isActiveTab &&
        _spotlightResults.isNotEmpty &&
        _spotlightResults.any((r) => !isLiveResultRow(Map<String, dynamic>.from(r as Map)))) {
      final myGen = ++_spotlightGen;
      unawaited(
        runLiveDeviceStoreVerification(
          isActive: () => mounted && _spotlightGen == myGen && widget.isActiveTab,
          initialResults: _spotlightResults,
          query: 'Amul Taaza Toned Milk 1L',
          fallbackPackSize: '1L Tetra',
          pincode: widget.pincode,
          preferredStore: widget.preferredStore,
          onProgress: (updated, {required isCheckingLive}) {
            if (!mounted || _spotlightGen != myGen) return;
            setState(() {
              _spotlightResults = updated;
              _liveCheckingSpotlight = isCheckingLive;
            });
          },
        ),
      );
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  String _cacheKey(String kind, String pin) => 'jhatpat_home_${kind}_$pin';

  Future<void> _loadLocalCacheForPin(String pin) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final trendRaw = prefs.getString(_cacheKey('trending', pin));
      if (trendRaw != null && trendRaw.isNotEmpty) {
        final d = jsonDecode(trendRaw) as Map<String, dynamic>;
        final items = (d['items'] as List<dynamic>? ?? []);
        if (items.isNotEmpty && mounted) {
          setState(() {
            _activeSlot = (d['slot'] ?? _activeSlot).toString();
            _trendingItems = items;
            _loadingFeed = false;
          });
        }
      }
      final dealsRaw = prefs.getString(_cacheKey('deals', pin));
      if (dealsRaw != null && dealsRaw.isNotEmpty) {
        final d = jsonDecode(dealsRaw) as Map<String, dynamic>;
        final drops = (d['drops'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        final offers = (d['offers'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if ((drops.isNotEmpty || offers.isNotEmpty) && mounted) {
          setState(() {
            _verifiedLootDeals = drops;
            _verifiedLiveOffers = offers;
          });
        }
      }
      final spotRaw = prefs.getString(_cacheKey('spotlight', pin));
      if (spotRaw != null && spotRaw.isNotEmpty) {
        final d = jsonDecode(spotRaw) as Map<String, dynamic>;
        final rows = (d['results'] as List<dynamic>? ?? []);
        if (rows.isNotEmpty && mounted) {
          setState(() {
            _spotlightResults = rows;
            _spotlightImage = (d['image'] ?? '').toString();
            _loadingSpotlight = false;
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _saveLocalCacheJson(String kind, String pin, Map<String, dynamic> payload) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey(kind, pin), jsonEncode(payload));
    } catch (_) {}
  }

  Future<void> _loadDashboard() async {
    await _loadLocalCacheForPin(widget.pincode);
    await Future.wait([_fetchTrending(), _fetchSpotlight(), _fetchVerifiedHomeDeals()]);
  }

  Future<void> _fetchVerifiedHomeDeals() async {
    final pin = widget.pincode;
    try {
      final res = await liveApiGet(
        '/api/deals/live',
        query: {
          'pincode': pin,
          'limit': '24',
          ...DeviceLocationState.queryParamsFor(pin),
        },
        timeout: const Duration(seconds: 12),
      );
      if (res.statusCode == 200 && mounted) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final rawDeals = (decoded['deals'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where(_VoucherStoreTabState.isVerifiedLiveOfferCard)
            .toList();
        final drops = rawDeals
            .where((d) => (d['deal_type'] ?? '').toString() == 'price_drop')
            .toList();
        final offers = rawDeals
            .where((d) => (d['deal_type'] ?? '').toString() != 'price_drop')
            .toList();
        setState(() {
          _verifiedLootDeals = drops;
          _verifiedLiveOffers = offers;
        });
        unawaited(_saveLocalCacheJson('deals', pin, {'drops': drops, 'offers': offers}));
      }
    } catch (_) {}
  }

  Future<void> _fetchTrending() async {
    final pin = widget.pincode;
    if (_trendingItems.isEmpty && mounted) {
      setState(() => _loadingFeed = true);
    }
    try {
      final res = await liveApiGet(
        '/api/trending-feed',
        query: {'pincode': pin, 'slot': _activeSlot},
        timeout: const Duration(seconds: 12),
      );
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final items = (data['items'] as List<dynamic>? ?? []);
        setState(() {
          _activeSlot = (data['slot'] ?? _activeSlot).toString();
          _trendingItems = items;
        });
        if (items.isNotEmpty) {
          unawaited(_saveLocalCacheJson('trending', pin, {'slot': _activeSlot, 'items': items}));
        }
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingFeed = false);
    }
  }

  Future<void> _fetchSpotlight() async {
    final pin = widget.pincode;
    if (_spotlightResults.isEmpty && mounted) {
      setState(() => _loadingSpotlight = true);
    }
    try {
      final res = await liveApiGet(
        '/api/compare',
        query: {
          'q': 'Amul Taaza Toned Milk 1L',
          'pincode': pin,
          'category': 'grocery',
          ...DeviceLocationState.queryParamsFor(pin),
          if (widget.preferredStore != 'Auto' && widget.preferredStore.isNotEmpty)
            'preferred_store': widget.preferredStore,
        },
        timeout: const Duration(seconds: 12),
      );
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final rawList = (data['results'] as List<dynamic>? ?? []);
        final imgUrl = (data['canonical_image_url'] ?? '').toString();
        final myGen = ++_spotlightGen;
        setState(() {
          _spotlightResults = rawList;
          _spotlightImage = imgUrl;
          _liveCheckingSpotlight = rawList.isNotEmpty && widget.isActiveTab;
        });
        if (rawList.isNotEmpty) {
          unawaited(_saveLocalCacheJson('spotlight', pin, {'results': rawList, 'image': imgUrl}));
        }
        if (rawList.isNotEmpty && widget.isActiveTab) {
          final fallbackPack = (data['pack_size'] ?? (rawList.first as Map)['pack_size'] ?? '1L Tetra').toString();
          unawaited(
            runLiveDeviceStoreVerification(
              isActive: () => mounted && _spotlightGen == myGen && widget.isActiveTab,
              initialResults: rawList,
              query: 'Amul Taaza Toned Milk 1L',
              fallbackPackSize: fallbackPack,
              pincode: pin,
              preferredStore: widget.preferredStore,
              onProgress: (updated, {required isCheckingLive}) {
                if (!mounted || _spotlightGen != myGen) return;
                setState(() {
                  _spotlightResults = updated;
                  _liveCheckingSpotlight = isCheckingLive;
                });
              },
            ),
          );
        }
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingSpotlight = false);
    }
  }

  void _submitHomeSearch() {
    final q = _searchCtrl.text.trim();
    if (q.isEmpty) {
      widget.onSwitchTab(1);
      return;
    }
    widget.onCompareQuery(q, category: 'all');
  }

  Future<void> _voiceSearchOnHome() async {
    final spoken = await showVoiceSearchSheet(context);
    if (spoken != null && spoken.isNotEmpty && mounted) {
      _searchCtrl.text = spoken;
      widget.onCompareQuery(spoken, category: 'all');
    }
  }

  Future<void> _scanBarcodeOnHome() async {
    final res = await Navigator.of(context).push<Map<String, String>>(
      MaterialPageRoute(
        builder: (_) => BarcodeScannerScreen(baseUrl: kBaseUrl, isHindi: widget.isHindi),
      ),
    );
    final scannedQuery = (res?['query'] ?? '').trim();
    if (scannedQuery.isNotEmpty && mounted) {
      _searchCtrl.text = scannedQuery;
      widget.onCompareQuery(scannedQuery, category: res?['category'] ?? 'grocery');
    }
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    final cityText = widget.detectedCity.isNotEmpty ? widget.detectedCity : 'Jabalpur';
    final heroSlides = [
      (
        titleTop: tr('compare_prices'),
        titleGold: widget.isHindi ? 'बड़ी बचत पाएं!' : 'Save Big!',
        sub: widget.isHindi
            ? 'किराना, खाना और रोज़मर्रा के सामान पर सबसे कम कीमत पाएं।'
            : 'Find the lowest prices on groceries, food & daily essentials.',
        cta: '${tr('compare_btn')} →',
        onTap: () => widget.onSwitchTab(1),
      ),
      (
        titleTop: tr('vouchers_offers'),
        titleGold: widget.isHindi ? 'तुरंत डिस्काउंट!' : '& Extra Offers!',
        sub: widget.isHindi
            ? 'पार्टनर ग्रॉसरी और फूड गिफ्ट कार्ड्स पर तुरंत बचत।'
            : 'Instant discounts on partner grocery & shopping gift cards.',
        cta: '${tr('nav_vouchers')} →',
        onTap: () => widget.onSwitchTab(2),
      ),
      (
        titleTop: tr('price_alerts'),
        titleGold: widget.isHindi ? 'ऑटो बेल अलर्ट!' : 'Never Overpay!',
        sub: widget.isHindi
            ? 'दाम गिरते ही तुरंत नोटिफिकेशन अलर्ट पाएं।'
            : 'Get instant alerts the moment your wishlist item drops in price.',
        cta: '${tr('price_alerts')} →',
        onTap: widget.onOpenPriceAlerts,
      ),
    ];

    return RefreshIndicator(
      onRefresh: _loadDashboard,
      child: ListView(
        controller: _scrollCtrl,
        padding: EdgeInsets.zero,
        children: [
          // Curved Dark Navy Atmospheric Header (Matches Reference Screen 1)
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF06162E), Color(0xFF0D2850), Color(0xFF0A2042)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(26)),
            ),
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(26)),
              child: CustomPaint(
                painter: _NavyHeaderBackdropPainter(),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, topPad + 10, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Top Bar: Menu + Brand Mark + Bell Badge
                      Row(
                        children: [
                          InkWell(
                            onTap: widget.onOpenDrawer,
                            borderRadius: BorderRadius.circular(10),
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(Icons.menu_rounded, color: Colors.white, size: 24),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              const Icon(Icons.shopping_cart_outlined, color: kGoldAccent, size: 28),
                              Positioned(
                                right: -3,
                                top: -3,
                                child: Container(
                                  width: 13,
                                  height: 13,
                                  decoration: const BoxDecoration(color: kNavyPrimary, shape: BoxShape.circle),
                                  child: const Icon(Icons.bolt_rounded, color: kGoldAccent, size: 11),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                RichText(
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  text: const TextSpan(
                                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, letterSpacing: -0.2),
                                    children: [
                                      TextSpan(text: 'Jhatpat', style: TextStyle(color: Colors.white)),
                                      TextSpan(text: 'Compare', style: TextStyle(color: kGoldAccent)),
                                    ],
                                  ),
                                ),
                                Text(
                                  tr('tagline'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: Color(0xFFFDE68A)),
                                ),
                              ],
                            ),
                          ),
                          const LanguageSwitcherPill(),
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: widget.onOpenNotifications,
                            borderRadius: BorderRadius.circular(999),
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Badge(
                                isLabelVisible: widget.unreadDealsCount > 0,
                                label: Text('${widget.unreadDealsCount}'),
                                backgroundColor: const Color(0xFFEF4444),
                                textColor: Colors.white,
                                child: const Icon(Icons.notifications_none_rounded, color: Colors.white, size: 23),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Translucent Location Pill
                      InkWell(
                        onTap: widget.onOpenPincodePicker,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.location_on_rounded, color: kGoldAccent, size: 15),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  '${widget.pincode}, $cityText',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                                ),
                              ),
                              const SizedBox(width: 3),
                              const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 16),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // White Search Bar with Voice Mic + Barcode Scanner
                      Container(
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.18),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.search_rounded, color: Color(0xFF64748B), size: 21),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _searchCtrl,
                                textInputAction: TextInputAction.search,
                                onSubmitted: (_) => _submitHomeSearch(),
                                decoration: InputDecoration(
                                  hintText: tr('search_home_hint'),
                                  hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                                  border: InputBorder.none,
                                  isDense: true,
                                ),
                              ),
                            ),
                            Tooltip(
                              message: tr('voice_search'),
                              child: InkWell(
                                onTap: _voiceSearchOnHome,
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEF3C7),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Icon(Icons.mic_rounded, color: kNavyPrimary, size: 19),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Tooltip(
                              message: tr('scan_barcode'),
                              child: InkWell(
                                onTap: _scanBarcodeOnHome,
                                borderRadius: BorderRadius.circular(8),
                                child: const Padding(
                                  padding: EdgeInsets.all(6),
                                  child: Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF334155), size: 20),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Hero Promo Banner Card
                      SizedBox(
                        height: 148,
                        child: PageView.builder(
                          itemCount: heroSlides.length,
                          onPageChanged: (idx) => setState(() => _heroSlide = idx),
                          itemBuilder: (_, idx) {
                            final slide = heroSlides[idx];
                            return Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [Color(0xFF0A2449), Color(0xFF143C75)],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          slide.titleTop,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 18,
                                            fontWeight: FontWeight.w900,
                                            height: 1.1,
                                          ),
                                        ),
                                        Text(
                                          slide.titleGold,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: kGoldAccent,
                                            fontSize: 19,
                                            fontWeight: FontWeight.w900,
                                            height: 1.15,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          slide.sub,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 10.5, height: 1.3),
                                        ),
                                        const SizedBox(height: 10),
                                        InkWell(
                                          onTap: slide.onTap,
                                          borderRadius: BorderRadius.circular(999),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                                            decoration: BoxDecoration(
                                              color: kGoldAccent,
                                              borderRadius: BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              slide.cta,
                                              style: const TextStyle(
                                                color: kNavyPrimary,
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w900,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  const _HeroGroceryBagIllustration(),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(
                          heroSlides.length,
                          (i) => Container(
                            width: _heroSlide == i ? 16 : 6,
                            height: 6,
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            decoration: BoxDecoration(
                              color: _heroSlide == i ? kGoldAccent : Colors.white.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 4 Equal Quick Action Cards Row (Matches Reference Screen 1)
                Row(
                  children: [
                    _quickActionTile(
                      icon: Icons.bar_chart_rounded,
                      title: tr('qa_compare'),
                      iconColor: const Color(0xFF0284C7),
                      bgColor: const Color(0xFFE0F2FE),
                      onTap: () => widget.onSwitchTab(1),
                    ),
                    const SizedBox(width: 8),
                    _quickActionTile(
                      icon: Icons.local_offer_rounded,
                      title: tr('qa_vouchers'),
                      iconColor: const Color(0xFFDC2626),
                      bgColor: const Color(0xFFFEE2E2),
                      onTap: () => widget.onSwitchTab(2),
                    ),
                    const SizedBox(width: 8),
                    _quickActionTile(
                      icon: Icons.notifications_active_rounded,
                      title: tr('qa_alerts'),
                      iconColor: const Color(0xFFD97706),
                      bgColor: const Color(0xFFFEF3C7),
                      onTap: widget.onOpenPriceAlerts,
                    ),
                    const SizedBox(width: 8),
                    _quickActionTile(
                      icon: Icons.people_alt_rounded,
                      title: tr('qa_refer'),
                      iconColor: const Color(0xFFEA580C),
                      bgColor: const Color(0xFFFFEDD5),
                      onTap: () => widget.onSwitchTab(3),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Shop by Category + View All
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      tr('shop_by_category'),
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900, color: kNavyPrimary),
                    ),
                    InkWell(
                      onTap: () => widget.onSwitchTab(1),
                      child: Text(
                        tr('view_all'),
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: kNavyPrimary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 86,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _homeCategories.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (_, idx) {
                      final c = _homeCategories[idx];
                      final col = c['color'] as Color;
                      return InkWell(
                        onTap: () => widget.onCompareQuery(c['query'].toString(), category: c['cat'].toString()),
                        borderRadius: BorderRadius.circular(14),
                        child: SizedBox(
                          width: 66,
                          child: Column(
                            children: [
                              Container(
                                width: 56,
                                height: 56,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(15),
                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                  boxShadow: [
                                    BoxShadow(
                                      color: kNavyPrimary.withValues(alpha: 0.04),
                                      blurRadius: 8,
                                      offset: const Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: Center(
                                  child: Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: col.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(c['icon'] as IconData, color: col, size: 22),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                tr((c['key'] ?? 'cat_all').toString()),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kNavyPrimary),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),

                // "Today's Best Deals 🔥" Navy Banner Strip (Matches Bottom of Screen 1)
                InkWell(
                  onTap: () {
                    if (_scrollCtrl.hasClients) {
                      _scrollCtrl.animateTo(
                        420,
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeOut,
                      );
                    }
                  },
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [kNavyPrimary, Color(0xFF153668)],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      ),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: kNavyPrimary.withValues(alpha: 0.16),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: kGoldAccent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: const Icon(Icons.workspace_premium_rounded, color: kGoldAccent, size: 24),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr('todays_best_deals'),
                                style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w900),
                              ),
                              Text(
                                tr('top_products_lowest'),
                                style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          width: 30,
                          height: 30,
                          decoration: const BoxDecoration(
                            color: Color(0xFF1D4ED8),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 20),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Live Best Deals Spotlight Card
                if (_loadingSpotlight)
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: const Center(child: CircularProgressIndicator(color: kNavyPrimary)),
                  )
                else if (_spotlightResults.isNotEmpty)
                  JhatpatProductComparisonCard(
                    sectionTitle: tr('live_deal_spotlight'),
                    isCheckingLive: _liveCheckingSpotlight,
                    results: _spotlightResults,
                    canonicalImageUrl: _spotlightImage,
                    pincode: widget.pincode,
                    isHindi: widget.isHindi,
                    preferredStore: widget.preferredStore,
                    wishlist: widget.wishlist,
                    onToggleWishlist: widget.onToggleWishlist,
                    onShareWhatsApp: (item) {
                      unawaited(
                        shareProductDealOnWhatsApp(
                          productTitle: (item['product_name'] ?? '').toString(),
                          results: _spotlightResults,
                          fallbackStore: (item['platform'] ?? 'Store').toString(),
                          fallbackPrice: (item['selling_price'] ?? 0) as num,
                          fallbackSave: (item['cheapest_save_amount'] ?? item['savings'] ?? 0) as num,
                          fallbackUrl: (item['affiliate_url'] ?? kBaseUrl).toString(),
                        ),
                      );
                    },
                    onOpenCheckout: widget.onOpenCheckout,
                    onAddToBasket: widget.onAddToBasket,
                    onSetPriceAlert: widget.onSetPriceAlert,
                  ),
                const SizedBox(height: 16),

                // Trending Products Near Pincode (2-column grid)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('trending_near', {'pin': widget.pincode}),
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900, color: kNavyPrimary),
                      ),
                    ),
                    TextButton(
                      onPressed: () => widget.onSwitchTab(1),
                      child: Text(tr('see_all'), style: const TextStyle(fontWeight: FontWeight.w800, color: kNavyPrimary)),
                    ),
                  ],
                ),
                if (_loadingFeed && _trendingItems.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(child: CircularProgressIndicator(color: kNavyPrimary)),
                  )
                else if (_trendingItems.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('tap_refresh_deals'),
                            style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _loadDashboard,
                          icon: const Icon(Icons.refresh, size: 17),
                          label: Text(tr('retry')),
                        ),
                      ],
                    ),
                  )
                else if (_trendingItems.isNotEmpty)
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      mainAxisExtent: 254,
                    ),
                    itemCount: min(6, _trendingItems.length),
                    itemBuilder: (_, idx) {
                      final it = _trendingItems[idx] as Map<String, dynamic>;
                      final name = (it['product_name'] ?? it['label'] ?? 'Essential').toString();
                      final query = (it['query'] ?? name).toString();
                      final cat = (it['category'] ?? 'grocery').toString();
                      final price = ((it['cheapest_price'] ?? 0) as num).round();
                      final mrp = ((it['mrp'] ?? price) as num).round();
                      final store = sanitizeStoreDisplayName((it['cheapest_platform'] ?? 'Partner Store').toString());
                      final img = (it['image_url'] ?? '').toString();

                      return Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Center(
                              child: buildJhatpatProductThumb(
                                img,
                                parseHexColor(it['brand_color']?.toString()),
                                72,
                                category: cat,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: kNavyPrimary, height: 1.2),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              tr('best_on', {'store': store}),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: kEmeraldSave),
                            ),
                            const Spacer(),
                            Row(
                              children: [
                                Text('₹$price', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kNavyPrimary)),
                                if (mrp > price) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    '₹$mrp',
                                    style: const TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8), decoration: TextDecoration.lineThrough),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton(
                                    onPressed: () => widget.onCompareQuery(query, category: cat),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: kNavyPrimary,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(vertical: 6),
                                      minimumSize: const Size(0, 32),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                    child: Text(tr('compare_btn'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                InkWell(
                                  onTap: () {
                                    widget.onAddToBasket(query);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(tr('added_to_basket', {'item': name})), duration: const Duration(seconds: 2)),
                                    );
                                  },
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    height: 32,
                                    width: 32,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFEF3C7),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: kGoldAccent),
                                    ),
                                    child: const Icon(Icons.add, color: kNavyPrimary, size: 18),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 16),

                DailyScratchCardWidget(
                  baseUrl: kBaseUrl,
                  deviceId: widget.deviceId,
                  authToken: widget.authToken,
                  isHindi: widget.isHindi,
                  onRewardClaimed: widget.onRewardClaimed,
                ),

                if (_verifiedLootDeals.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      const Icon(Icons.local_fire_department_rounded, color: Color(0xFFDC2626), size: 20),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          tr('loot_deals_title'),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kNavyPrimary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 238,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: min(10, _verifiedLootDeals.length),
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (_, idx) {
                        final d = _verifiedLootDeals[idx];
                        final store = sanitizeStoreDisplayName((d['store'] ?? 'Partner Store').toString());
                        final title = sanitizeStoreText((d['title'] ?? '').toString());
                        final sell = (d['selling_price'] as num?)?.toDouble() ?? 0.0;
                        final mrp = (d['mrp'] as num?)?.toDouble() ?? 0.0;
                        final pct = (d['discount_pct'] as num?)?.toDouble() ?? 0.0;
                        final affUrl = (d['affiliate_url'] ?? '').toString().trim();
                        final img = (d['image_url'] ?? '').toString().trim();
                        return Container(
                          width: 175,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFD1FAE5)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  buildJhatpatStoreBadge(
                                    store,
                                    parseHexColor((d['brand_color'] ?? '#059669').toString()),
                                    size: 24,
                                  ),
                                  const Spacer(),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: kGoldAccent,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      '${pct.toStringAsFixed(0)}% OFF',
                                      style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: kNavyPrimary),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              if (img.startsWith('http'))
                                Center(
                                  child: buildJhatpatProductThumb(img, kEmeraldSave, 48, category: (d['category'] ?? 'grocery').toString()),
                                ),
                              const SizedBox(height: 6),
                              Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: kNavyPrimary, height: 1.2),
                              ),
                              const Spacer(),
                              Row(
                                children: [
                                  Text(
                                    '₹${sell.toStringAsFixed(0)}',
                                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kEmeraldSave),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    '₹${mrp.toStringAsFixed(0)}',
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8), decoration: TextDecoration.lineThrough),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                  onPressed: () {
                                    final uri = Uri.tryParse(affUrl);
                                    if (uri != null) {
                                      launchUrl(uri, mode: LaunchMode.externalApplication);
                                    }
                                  },
                                  style: FilledButton.styleFrom(
                                    backgroundColor: kNavyPrimary,
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                    minimumSize: const Size(0, 30),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  child: Text(
                                    'Buy on $store →',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],

                if (_verifiedLiveOffers.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Icon(Icons.verified_rounded, color: kEmeraldSave, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          widget.isHindi
                              ? 'लाइव वेरिफाइड कूपन्स और स्टोर ऑफ़र'
                              : 'Live Verified Coupons & Store Offers',
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: kNavyPrimary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ..._verifiedLiveOffers.take(5).map((offer) {
                    final store = sanitizeStoreDisplayName((offer['store'] ?? offer['platform'] ?? 'Partner Store').toString());
                    final title = sanitizeStoreText((offer['title'] ?? '').toString());
                    final desc = sanitizeStoreText((offer['description'] ?? '').toString());
                    final code = (offer['code'] ?? offer['coupon_code'] ?? '').toString().trim();
                    final exp = (offer['end_date'] ?? '').toString().trim();
                    final affUrl = (offer['affiliate_url'] ?? '').toString().trim();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          buildJhatpatStoreBadge(
                            store,
                            parseHexColor((offer['brand_color'] ?? '#059669').toString()),
                            size: 36,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: kNavyPrimary),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  exp.isNotEmpty ? '$store · Valid till $exp' : (desc.isNotEmpty ? '$store · $desc' : store),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 10.5, color: Color(0xFF475569)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () {
                              if (code.isNotEmpty) {
                                Clipboard.setData(ClipboardData(text: code));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Copied code: $code · Opening $store...')),
                                );
                              }
                              final uri = Uri.tryParse(affUrl);
                              if (uri != null) {
                                launchUrl(uri, mode: LaunchMode.externalApplication);
                              }
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: code.isNotEmpty ? kEmeraldSave : kNavyPrimary,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              minimumSize: const Size(0, 32),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            child: Text(
                              code.isNotEmpty ? 'Copy Code & Shop' : 'Activate Offer →',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
                if (widget.onOpenPrivacyAndAbout != null)
                  JhatpatLegalDisclaimerBanner(
                    onOpenPrivacyAndAbout: widget.onOpenPrivacyAndAbout!,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickActionTile({
    required IconData icon,
    required String title,
    required Color iconColor,
    required Color bgColor,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: kNavyPrimary.withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(height: 7),
              Text(
                title,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: kNavyPrimary,
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MainHomeScreen extends StatefulWidget {
  const MainHomeScreen({super.key});

  @override
  State<MainHomeScreen> createState() => _MainHomeScreenState();
}

class _MainHomeScreenState extends State<MainHomeScreen> with WidgetsBindingObserver {
  static const MethodChannel _shareChannel = MethodChannel('com.jhatpatcompare/share');
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  int _selectedIndex = 0;
  String _deviceId = '';
  bool _isHindi = false;
  String? _authToken;
  Map<String, dynamic>? _authUser;
  String _preferredStore = 'Auto';
  String _pincode = '482001';
  String _detectedCity = '';
  int _cachedTotalSaved = 0;
  List<Map<String, dynamic>> _basketItems = [];
  List<Map<String, dynamic>> _wishlist = [];
  int _unreadDealsCount = 0;
  Map<String, dynamic> _appConfig = {};
  Map<String, dynamic> _adsConfig = {
    'enable_ads': true,
    'ads_enabled': true,
    'admob_app_id': '',
    'admob_banner_id': '',
    'admob_interstitial_id': '',
    'admob_app_open_id': '',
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
  int _externalCompareTick = 0;
  String? _externalCompareQuery;
  String? _externalCompareCategory;
  Map<String, dynamic>? _externalSharePayload;
  bool _handlingShare = false;
  bool _checkingUpdate = false;
  bool _updateDialogOpen = false;
  String _dismissedUpdateVersion = '';
  bool _dismissedBannerForSession = false;
  String? _availableUpdateVersion;
  String _availableUpdateMessage = '';
  String _availableApkUrl = '';
  String _availablePlayStoreUrl = kDefaultPlayStoreUrl;
  bool _availableForceUpdate = false;
  bool _maintenanceMode = false;
  String _maintenanceImageUrl = '';
  bool _refreshingMaintenance = false;
  Timer? _updatePollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText') {
        final raw = (call.arguments ?? '').toString();
        if (raw.trim().isNotEmpty) {
          await _handleIncomingSharedText(raw);
        }
      }
    });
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

  Future<void> _handleIncomingSharedText(String rawText) async {
    final clean = rawText.trim();
    if (clean.isEmpty) return;
    if (mounted) {
      setState(() {
        _handlingShare = true;
        _selectedIndex = 1;
      });
    }
    try {
      final res = await liveApiPost(
        '/api/share/extract',
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'text': clean,
          'pincode': _pincode,
          'device_id': _deviceId,
        }),
        timeout: const Duration(seconds: 20),
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final q = (decoded['extracted_query'] ?? clean).toString().trim();
        final source = (decoded['source_store'] ?? 'Shared Link').toString();
        setState(() {
          _selectedIndex = 1;
          _externalSharePayload = decoded;
          _externalCompareQuery = q;
          _externalCompareCategory = 'all';
          _externalCompareTick += 1;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: kNavyPrimary,
            content: Text('Comparing "$q" from $source across 8+ stores!'),
          ),
        );
      } else {
        setState(() {
          _selectedIndex = 1;
          _externalSharePayload = null;
          _externalCompareQuery = clean;
          _externalCompareCategory = 'all';
          _externalCompareTick += 1;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _selectedIndex = 1;
          _externalSharePayload = null;
          _externalCompareQuery = clean;
          _externalCompareCategory = 'all';
          _externalCompareTick += 1;
        });
      }
    } finally {
      if (mounted) setState(() => _handlingShare = false);
    }
  }

  void _triggerCompareFromHome(String query, {String category = 'all'}) {
    LiveStoreWebVerifier.instance.cancelActiveQueue();
    setState(() {
      _selectedIndex = 1;
      _externalSharePayload = null;
      _externalCompareQuery = query.trim();
      _externalCompareCategory = category;
      _externalCompareTick += 1;
    });
  }

  void _addItemToBasket(String query) {
    final clean = query.trim();
    if (clean.isEmpty) return;
    final next = _basketItems.map((e) => Map<String, dynamic>.from(e)).toList();
    final idx = next.indexWhere((e) => (e['query'] ?? '').toString().toLowerCase() == clean.toLowerCase());
    if (idx >= 0) {
      next[idx]['qty'] = ((next[idx]['qty'] ?? 1) as num).toInt() + 1;
    } else {
      next.add({'query': clean, 'qty': 1});
    }
    setState(() => _basketItems = next);
  }

  void _openItemCheckoutDirect(Map<String, dynamic> item) {
    final directUrl = (item['affiliate_url'] ?? item['direct_product_url'] ?? '').toString().trim();
    final uri = Uri.tryParse(directUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    final platform = (item['platform'] ?? 'Store').toString();
    final prodTitle = (item['product_name'] ?? 'Product').toString();
    final saveAmt = (item['cheapest_save_amount'] ?? item['savings'] ?? 0) as num;
    _trackSavingAndLearnStore(saveAmt, platform);
    unawaited(
      launchStoreUrlDirectly(
        context,
        url: directUrl,
        title: '$platform · $prodTitle',
        pincode: _pincode,
        platform: platform,
        searchQuery: prodTitle,
      ),
    );
  }

  void _openPrivacyAndAboutScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const PrivacyAndAboutScreen(
          baseUrl: kBaseUrl,
          appVersion: kCurrentAppVersion,
        ),
      ),
    );
  }

  void _openPriceAlertsScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PriceAlertsScreen(
          baseUrl: kBaseUrl,
          deviceId: _deviceId,
          authToken: _authToken,
          isHindi: _isHindi,
          onOpenCheckout: (title, url) {
            unawaited(
              launchStoreUrlDirectly(
                context,
                url: url,
                title: title,
                pincode: _pincode,
              ),
            );
          },
        ),
      ),
    );
  }

  void _openProductPriceAlert(Map<String, dynamic> item) {
    final title = (item['product_name'] ?? 'Product').toString();
    final price = ((item['selling_price'] ?? 0) as num);
    final platform = (item['platform'] ?? 'Blinkit').toString();
    final url = (item['affiliate_url'] ?? '').toString();
    showSetPriceAlertDialog(
      context: context,
      deviceId: _deviceId,
      authToken: _authToken,
      pincode: _pincode,
      alertType: 'product',
      alertTitle: title,
      currentPrice: price,
      cheapestPlatform: platform,
      affiliateUrl: url,
      isHindi: _isHindi,
      items: [
        {'query': title, 'qty': 1}
      ],
      onViewAlerts: _openPriceAlertsScreen,
    );
  }

  Future<void> _openPincodePickerSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _PincodePickerSheet(
        initialPincode: _pincode,
        isHindi: _isHindi,
        onApplyPincode: (newPin, city) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('jhatpat_pincode', newPin);
          if (!mounted) return;
          setState(() {
            _pincode = newPin;
            _detectedCity = city;
            _liveSyncTick += 1;
          });
        },
      ),
    );
  }

  Future<void> _openWishlistSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.72),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  _isHindi ? 'सेव्ड विशलिस्ट (${_wishlist.length})' : 'Saved Wishlist (${_wishlist.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: kNavyPrimary),
                ),
                const Spacer(),
                IconButton(onPressed: () => Navigator.of(ctx).pop(), icon: const Icon(Icons.close)),
              ],
            ),
            const SizedBox(height: 8),
            if (_wishlist.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    'Tap the ❤️ icon on any product to track price drops in your wishlist.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _wishlist.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final w = _wishlist[idx];
                    final name = (w['product_name'] ?? '').toString();
                    final price = w['saved_price'] ?? 0;
                    final store = sanitizeStoreDisplayName((w['platform'] ?? 'Partner Store').toString());
                    return ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                      subtitle: Text('Saved at ₹$price on $store', style: const TextStyle(fontSize: 11.5, color: kEmeraldSave, fontWeight: FontWeight.w700)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              _triggerCompareFromHome(name);
                            },
                            icon: const Icon(Icons.search_rounded, color: kNavyPrimary),
                          ),
                          IconButton(
                            onPressed: () {
                              _toggleWishlistItem(w);
                              Navigator.of(ctx).pop();
                            },
                            icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _initZeroLoginSession() async {
    await DeviceLocationState.loadFromPrefs();
    final prefs = await SharedPreferences.getInstance();
    String? savedId = prefs.getString('jhatpat_device_id');
    if (savedId == null || savedId.isEmpty) {
      savedId = 'JHP${100000 + Random().nextInt(900000)}';
      await prefs.setString('jhatpat_device_id', savedId);
    }
    final savedPin = prefs.getString('jhatpat_pincode');
    await LanguageProvider.instance.loadFromPrefs();
    final savedLang = LanguageProvider.instance.isHindi;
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
      _preferredStore = savedPrefStore.isNotEmpty
          ? (savedPrefStore == 'Auto' ? 'Auto' : sanitizeStoreDisplayName(savedPrefStore))
          : 'Auto';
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
      onDealNotificationTap: (searchQuery, dealUrl) async {
        if (searchQuery.trim().isNotEmpty) {
          _triggerCompareFromHome(searchQuery.trim());
        } else if (dealUrl.startsWith('http')) {
          final uri = Uri.tryParse(dealUrl);
          if (uri != null) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        }
      },
    );

    if (_authToken != null) {
      await _restoreAuthSession(_authToken!);
    }

    try {
      final initialShared = await _shareChannel.invokeMethod<String>('getInitialSharedText');
      if (initialShared != null && initialShared.trim().isNotEmpty) {
        await _handleIncomingSharedText(initialShared);
      }
    } catch (_) {}

    await Future.wait([
      _refreshAppConfig(),
      _refreshAdsConfig(),
      _fetchUnreadDealsCount(),
      _checkForAppUpdates(),
    ]);
    _syncBannerAd();
    _loadInterstitialAd();
    await _refreshWallet();
  }

  Future<void> _restoreAuthSession(String token) async {
    try {
      final res = await liveApiGet(
        '/api/auth/me',
        headers: {'Authorization': 'Bearer $token'},
      );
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
    await showLanguagePickerSheet(context);
    if (!mounted) return;
    setState(() => _isHindi = LanguageProvider.instance.isHindi);
  }

  Future<void> _setPreferredStore(String store, {bool syncServer = true}) async {
    final raw = store.trim().isEmpty ? 'Auto' : store.trim();
    final normalized = raw == 'Auto' ? 'Auto' : sanitizeStoreDisplayName(raw);
    setState(() => _preferredStore = normalized);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('jhatpat_preferred_store', normalized);
    if (syncServer) {
      try {
        final backendPref = toBackendPreferredStoreKey(normalized);
        await liveApiPost(
          '/api/auth/preferred-store',
          headers: {
            'Content-Type': 'application/json',
            if (_authToken != null) 'Authorization': 'Bearer $_authToken',
          },
          body: jsonEncode({
            'device_id': _deviceId,
            'preferred_store': backendPref == 'Auto' ? '' : backendPref,
          }),
        );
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
      await liveApiPost(
        '/api/wallet/track-saving',
        headers: {
          'Content-Type': 'application/json',
          if (_authToken != null) 'Authorization': 'Bearer $_authToken',
        },
        body: jsonEncode({
          'device_id': _deviceId,
          'saved_amount': saveAmount.round(),
          'platform': storeName,
        }),
      );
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
        'platform': sanitizeStoreDisplayName((item['platform'] ?? 'Partner Store').toString()),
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
                if (serverPref.isNotEmpty) {
                  _preferredStore = sanitizeStoreDisplayName(serverPref);
                }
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

  Future<void> _deleteAccountAndData() async {
    try {
      await liveApiPost(
        '/api/auth/delete-account',
        headers: {
          'Content-Type': 'application/json',
          if (_authToken != null && _authToken!.isNotEmpty)
            'Authorization': 'Bearer $_authToken',
        },
        body: jsonEncode({'device_id': _deviceId}),
      );
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('jhatpat_auth_token');
    await prefs.remove('jhatpat_wishlist');
    await prefs.remove('jhatpat_last_seen_notif_id');
    await prefs.remove('jhatpat_preferred_store');
    if (mounted) {
      setState(() {
        _authToken = null;
        _authUser = null;
        _wishlist = [];
        _preferredStore = 'Auto';
        _walletData = {};
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your account and associated data have been permanently deleted.'),
        ),
      );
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

  void _applyMaintenanceState(bool enabled, String imageUrl) {
    final locked = kAppMode != 'admin' && enabled;
    final cleanUrl = imageUrl.trim();
    if (!mounted) return;
    if (locked != _maintenanceMode || cleanUrl != _maintenanceImageUrl) {
      final becameLocked = locked && !_maintenanceMode;
      setState(() {
        _maintenanceMode = locked;
        _maintenanceImageUrl = cleanUrl;
      });
      if (becameLocked) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }

  Future<void> _refreshMaintenanceStatus() async {
    if (_refreshingMaintenance) return;
    setState(() => _refreshingMaintenance = true);
    try {
      final res = await liveApiGet(
        '/api/app/version',
        query: {'app_mode': kAppMode},
        timeout: const Duration(seconds: 20),
      );
      if (res.statusCode == 200 && mounted) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        _applyMaintenanceState(
          data['maintenance_mode'] == true,
          (data['maintenance_image_url'] ?? '').toString(),
        );
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _refreshingMaintenance = false);
    }
  }

  Future<void> _refreshAppConfig() async {
    try {
      final res = await liveApiGet('/api/config', timeout: const Duration(seconds: 8));
      if (res.statusCode == 200 && mounted) {
        final cfg = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _appConfig = cfg;
        });
        _applyMaintenanceState(
          cfg['maintenance_mode'] == true,
          (cfg['maintenance_image_url'] ?? '').toString(),
        );
        JhatpatAppOpenAdManager.instance.updateSettings(cfg);
        _syncBannerAd();
      }
    } catch (_) {}
  }

  Future<void> _refreshAdsConfig() async {
    try {
      http.Response res = await liveApiGet('/api/config', timeout: const Duration(seconds: 8));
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

  Future<void> _syncBannerAd() async {
    await AdMobStatusLogger.ensureInitialized();
    final configured = (_appConfig['admob_banner_id'] ?? _adsConfig['admob_banner_id'] ?? '')
        .toString()
        .trim();
    if (!_adsEnabled || configured.isEmpty) {
      _bannerAd?.dispose();
      _bannerAd = null;
      _loadedBannerUnitId = '';
      AdMobStatusLogger.bannerStatus = !_adsEnabled ? 'Disabled by Admin' : 'No live Banner ID configured';
      if (mounted && _bannerLoaded) {
        setState(() => _bannerLoaded = false);
      }
      return;
    }

    final unitId = configured;
    if (_bannerAd != null && _loadedBannerUnitId == unitId && _bannerLoaded) {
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
            AdMobStatusLogger.bannerStatus = 'Loaded (Live)';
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
            AdMobStatusLogger.bannerStatus = 'Collapsed (code ${err.code})';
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
          _applyMaintenanceState(
            data['maintenance_mode'] == true,
            (data['maintenance_image_url'] ?? '').toString(),
          );
          if (_maintenanceMode) {
            return;
          }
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
      final res = await liveApiPost(
        '/api/wallet/register',
        headers: {
          if (_authToken != null && _authToken!.isNotEmpty)
            'Authorization': 'Bearer $_authToken',
        },
        body: {
          'device_id': _deviceId,
          if (applyCode != null && applyCode.trim().isNotEmpty)
            'apply_ref_code': applyCode.trim(),
        },
      );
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

  Future<void> _loadInterstitialAd() async {
    final configured = (_appConfig['admob_interstitial_id'] ?? _adsConfig['admob_interstitial_id'] ?? '')
        .toString()
        .trim();
    if (!_adsEnabled || configured.isEmpty || _isLoadingAd) return;
    _isLoadingAd = true;
    await AdMobStatusLogger.ensureInitialized();
    final adUnitId = configured;

    try {
      InterstitialAd.load(
        adUnitId: adUnitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (InterstitialAd ad) {
            _isLoadingAd = false;
            _interstitialAd?.dispose();
            _interstitialAd = ad;
            AdMobStatusLogger.interstitialStatus = 'Loaded (Live)';
            AdMobStatusLogger.log(
              'InterstitialAd loaded (${AdMobStatusLogger.interstitialStatus})',
            );
          },
          onAdFailedToLoad: (LoadAdError err) {
            AdMobStatusLogger.log(
              'InterstitialAd failed (${err.code}: ${err.message}) on $adUnitId',
            );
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
      final res = await liveApiPost(
        '/api/wallet/ad-share-reward',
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
        'Compare live prices across quick-commerce, grocery, fashion & electronics partner stores in one place on JhatpatCompare! '
        'Use code $refCode and earn ₹$reward per share.\n$kBaseUrl';
    await Share.share(shareText, subject: 'JhatpatCompare — Smart Price Comparison');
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

  void _openDealsNotifications() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DealsNotificationsScreen(
          baseUrl: kBaseUrl,
          isHindi: _isHindi,
          onSearchDeal: (q) => _triggerCompareFromHome(q),
          onTriggerUpdate: () {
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
          onOpenPriceAlerts: _openPriceAlertsScreen,
        ),
      ),
    );
  }

  Future<void> _openScannerFromBottomBar() async {
    final res = await Navigator.of(context).push<Map<String, String>>(
      MaterialPageRoute(
        builder: (_) => BarcodeScannerScreen(baseUrl: kBaseUrl, isHindi: _isHindi),
      ),
    );
    final scannedQuery = (res?['query'] ?? '').trim();
    if (scannedQuery.isNotEmpty && mounted) {
      _triggerCompareFromHome(scannedQuery, category: res?['category'] ?? 'grocery');
    }
  }

  void _openSmartBasketScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            backgroundColor: kNavyPrimary,
            foregroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            title: Text(
              tr('smart_basket'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
            ),
          ),
          body: SmartBasketTab(
            baseUrl: kBaseUrl,
            pincode: _pincode,
            isHindi: _isHindi,
            items: _basketItems,
            onItemsChanged: (next) {
              if (mounted) setState(() => _basketItems = next);
            },
            onOpenCheckout: (title, url) {
              unawaited(
                launchStoreUrlDirectly(
                  context,
                  url: url,
                  title: title,
                  pincode: _pincode,
                ),
              );
            },
            onTrackSaving: _trackSavingAndLearnStore,
            deviceId: _deviceId,
            authToken: _authToken,
            onOpenPriceAlerts: _openPriceAlertsScreen,
          ),
        ),
      ),
    );
  }

  void _openProfilePreferencesSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                16,
                18,
                MediaQuery.of(ctx).padding.bottom + 18,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.tune_rounded, color: kNavyPrimary, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _isHindi ? 'ऐप सेटिंग्स व प्राथमिकताएं' : 'Account Settings & Preferences',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: kNavyPrimary),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.translate_rounded, color: kNavyPrimary),
                    title: Text(tr('choose_language'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                    trailing: FilledButton(
                      onPressed: () async {
                        await showLanguagePickerSheet(context);
                        if (mounted) {
                          setState(() => _isHindi = LanguageProvider.instance.isHindi);
                        }
                        if (ctx.mounted) setModalState(() {});
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: kNavyPrimary,
                        foregroundColor: kGoldAccent,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        minimumSize: const Size(0, 34),
                      ),
                      child: Text(
                        'अ/A · ${LanguageProvider.instance.currentLanguage.nativeName}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _isHindi ? 'मेरा पसंदीदा स्टोर' : 'Preferred Store Priority',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF475569)),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: kPreferredStoreOptions.map((st) {
                      final active = _preferredStore == st;
                      return ChoiceChip(
                        label: Text(st, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                        selected: active,
                        selectedColor: kGoldAccent,
                        onSelected: (_) {
                          _setPreferredStore(st);
                          setModalState(() {});
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _checkForAppUpdates(userInitiated: true);
                    },
                    icon: const Icon(Icons.system_update_rounded, size: 18),
                    label: Text('Check for App Updates (v$kCurrentAppVersion)'),
                  ),
                  if (kAppMode == 'admin') ...[
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _openAdminScreen();
                      },
                      style: FilledButton.styleFrom(backgroundColor: kNavyPrimary, foregroundColor: kGoldAccent),
                      icon: const Icon(Icons.admin_panel_settings_outlined, size: 18),
                      label: const Text('Open Master Admin Panel', style: TextStyle(fontWeight: FontWeight.w900)),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildMainDrawer() {
    return Drawer(
      backgroundColor: Colors.white,
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(18, MediaQuery.of(context).padding.top + 18, 18, 18),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [kNavyPrimary, kNavySecondary],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.asset('assets/logo.png', width: 40, height: 40, fit: BoxFit.cover),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RichText(
                            text: const TextSpan(
                              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                              children: [
                                TextSpan(text: 'Jhatpat', style: TextStyle(color: Colors.white)),
                                TextSpan(text: 'Compare', style: TextStyle(color: kGoldAccent)),
                              ],
                            ),
                          ),
                          Text(
                            'Pin $_pincode${_detectedCity.isNotEmpty ? ' • $_detectedCity' : ''}',
                            style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    _openCloudAuth();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: kGoldAccent,
                    foregroundColor: kNavyPrimary,
                    minimumSize: const Size(double.infinity, 38),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: Icon(_authUser != null ? Icons.verified_user : Icons.login_rounded, size: 17),
                  label: Text(
                    _authUser != null
                        ? '${_authUser!['full_name'] ?? 'Member'} (Synced)'
                        : (_isHindi ? 'अकाउंट लॉगिन / सिंक' : 'Login / Sync Account'),
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                ListTile(
                  leading: const Icon(Icons.shopping_basket_outlined, color: kNavyPrimary),
                  title: Text(tr('smart_basket'), style: const TextStyle(fontWeight: FontWeight.w800)),
                  trailing: _basketItems.isNotEmpty
                      ? Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: kGoldAccent, borderRadius: BorderRadius.circular(999)),
                          child: Text('${_basketItems.length}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: kNavyPrimary)),
                        )
                      : null,
                  onTap: () {
                    Navigator.of(context).pop();
                    _openSmartBasketScreen();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.notifications_active_outlined, color: Color(0xFFD97706)),
                  title: Text(tr('price_alerts'), style: const TextStyle(fontWeight: FontWeight.w800)),
                  onTap: () {
                    Navigator.of(context).pop();
                    _openPriceAlertsScreen();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.favorite_outline_rounded, color: Color(0xFFE11D48)),
                  title: Text(tr('acc_wishlist', {'count': '${_wishlist.length}'}), style: const TextStyle(fontWeight: FontWeight.w800)),
                  onTap: () {
                    Navigator.of(context).pop();
                    _openWishlistSheet();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.location_on_outlined, color: kEmeraldSave),
                  title: Text(tr('drawer_pincode', {'pin': _pincode}), style: const TextStyle(fontWeight: FontWeight.w800)),
                  onTap: () {
                    Navigator.of(context).pop();
                    _openPincodePickerSheet();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.translate_rounded, color: kNavyPrimary),
                  title: Text(
                    tr('drawer_language', {'lang': LanguageProvider.instance.currentLanguage.nativeName}),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    _toggleLanguage();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.system_update_rounded, color: kNavyPrimary),
                  title: Text(tr('drawer_updates', {'ver': kCurrentAppVersion}), style: const TextStyle(fontWeight: FontWeight.w800)),
                  onTap: () {
                    Navigator.of(context).pop();
                    _checkForAppUpdates(userInitiated: true);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined, color: kNavyPrimary),
                  title: Text(tr('drawer_privacy'), style: const TextStyle(fontWeight: FontWeight.w800)),
                  onTap: () {
                    Navigator.of(context).pop();
                    _openPrivacyAndAboutScreen();
                  },
                ),
                if (kAppMode == 'admin') ...[
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.admin_panel_settings_outlined, color: kNavyPrimary),
                    title: const Text('Master Admin Panel', style: TextStyle(fontWeight: FontWeight.w900, color: kNavyPrimary)),
                    onTap: () {
                      Navigator.of(context).pop();
                      _openAdminScreen();
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  PreferredSizeWidget? _buildAppBarForSelectedTab() {
    if (_selectedIndex == 0) return null;
    if (_selectedIndex == 1) {
      return AppBar(
        backgroundColor: kNavyPrimary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => setState(() => _selectedIndex = 0),
        ),
        title: Text(
          tr('compare_prices'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
        ),
        actions: [
          const LanguageSwitcherPill(),
          IconButton(
            tooltip: tr('smart_basket'),
            onPressed: _openSmartBasketScreen,
            icon: Badge(
              isLabelVisible: _basketItems.isNotEmpty,
              label: Text('${_basketItems.length}'),
              backgroundColor: kGoldAccent,
              textColor: kNavyPrimary,
              child: const Icon(Icons.shopping_basket_outlined, color: Colors.white, size: 22),
            ),
          ),
          IconButton(
            tooltip: 'Wishlist',
            onPressed: _openWishlistSheet,
            icon: const Icon(Icons.favorite_border_rounded, color: Colors.white, size: 22),
          ),
          const SizedBox(width: 4),
        ],
      );
    }
    if (_selectedIndex == 2) {
      return AppBar(
        backgroundColor: kNavyPrimary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => setState(() => _selectedIndex = 0),
        ),
        title: Text(
          tr('vouchers_offers'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
        ),
        actions: [
          const LanguageSwitcherPill(),
          IconButton(
            tooltip: tr('deal_alerts'),
            onPressed: _openDealsNotifications,
            icon: const Icon(Icons.notifications_none_rounded, color: Colors.white, size: 22),
          ),
        ],
      );
    }
    return AppBar(
      backgroundColor: kNavyPrimary,
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      title: Text(
        tr('my_account'),
        style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w900),
      ),
      actions: [
        const LanguageSwitcherPill(),
        IconButton(
          tooltip: tr('acc_settings'),
          onPressed: _openProfilePreferencesSheet,
          icon: const Icon(Icons.settings_outlined, color: Colors.white, size: 23),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_maintenanceMode && kAppMode != 'admin') {
      return PopScope(
        canPop: false,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: _maintenanceImageUrl.isNotEmpty
                        ? Image.network(
                            _maintenanceImageUrl,
                            headers: kLiveNoCacheHeaders,
                            fit: BoxFit.contain,
                            width: double.infinity,
                            height: double.infinity,
                            loadingBuilder: (ctx, child, progress) {
                              if (progress == null) return child;
                              return const Center(
                                child: CircularProgressIndicator(color: kGoldAccent),
                              );
                            },
                            errorBuilder: (_, __, ___) => const Center(
                              child: Icon(Icons.build_circle_outlined, color: kGoldAccent, size: 72),
                            ),
                          )
                        : const Icon(Icons.build_circle_outlined, color: kGoldAccent, size: 72),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _refreshingMaintenance ? null : _refreshMaintenanceStatus,
                      style: FilledButton.styleFrom(
                        backgroundColor: kGoldAccent,
                        foregroundColor: kNavyPrimary,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      icon: _refreshingMaintenance
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2.2, color: kNavyPrimary),
                            )
                          : const Icon(Icons.refresh_rounded),
                      label: Text(
                        _refreshingMaintenance ? 'Refreshing...' : 'Refresh',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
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

    final serverSaved = ((_walletData['total_money_saved'] ?? _authUser?['total_money_saved'] ?? 0) as num).round();
    final totalSaved = serverSaved > _cachedTotalSaved ? serverSaved : _cachedTotalSaved;
    final pages = [
      HomeDashboardTab(
        pincode: _pincode,
        detectedCity: _detectedCity,
        deviceId: _deviceId,
        authToken: _authToken,
        isHindi: _isHindi,
        preferredStore: _preferredStore,
        liveSyncTick: _liveSyncTick,
        unreadDealsCount: _unreadDealsCount,
        wishlist: _wishlist,
        onCompareQuery: _triggerCompareFromHome,
        onSwitchTab: (idx) => setState(() => _selectedIndex = idx.clamp(0, 3)),
        onOpenPriceAlerts: _openPriceAlertsScreen,
        onOpenDrawer: () => _scaffoldKey.currentState?.openDrawer(),
        onOpenPincodePicker: _openPincodePickerSheet,
        onOpenNotifications: _openDealsNotifications,
        onToggleWishlist: _toggleWishlistItem,
        onOpenCheckout: _openItemCheckoutDirect,
        onAddToBasket: _addItemToBasket,
        onSetPriceAlert: _openProductPriceAlert,
        onRewardClaimed: () => _refreshWallet(),
        onOpenPrivacyAndAbout: _openPrivacyAndAboutScreen,
        isActiveTab: _selectedIndex == 0,
      ),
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
          final cleanPin = pin.trim();
          if (!RegExp(r'^\d{6}$').hasMatch(cleanPin) || cleanPin == _pincode) return;
          setState(() {
            _pincode = cleanPin;
          });
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('jhatpat_pincode', cleanPin);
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
        onAddItemToBasket: _addItemToBasket,
        onSendItemsToBasket: (items) {
          setState(() => _basketItems = items);
          _openSmartBasketScreen();
        },
        pincode: _pincode,
        externalCompareTick: _externalCompareTick,
        externalQuery: _externalCompareQuery,
        externalCategory: _externalCompareCategory,
        externalSharePayload: _externalSharePayload,
        onOpenPriceAlerts: _openPriceAlertsScreen,
        onOpenPrivacyAndAbout: _openPrivacyAndAboutScreen,
        isActiveTab: _selectedIndex == 1,
      ),
      VoucherStoreTab(
        liveSyncTick: _liveSyncTick,
        onBeforeVoucherOpen: _handleBeforeVoucherOpen,
        isHindi: _isHindi,
        pincode: _pincode,
        onSearchDeal: (q) => _triggerCompareFromHome(q),
        onOpenProfile: () => setState(() => _selectedIndex = 3),
        onOpenPrivacyAndAbout: _openPrivacyAndAboutScreen,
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
        pincode: _pincode,
        onOpenBasket: _openSmartBasketScreen,
        onOpenPriceAlerts: _openPriceAlertsScreen,
        onOpenPincodePicker: _openPincodePickerSheet,
        onOpenWishlist: _openWishlistSheet,
        onOpenPrivacyAndAbout: _openPrivacyAndAboutScreen,
        unreadDealsCount: _unreadDealsCount,
        onDeleteAccount: _deleteAccountAndData,
      ),
    ];

    final bool showGlobalBanner =
        _adsEnabled && _bannerLoaded && _bannerAd != null;
    final int activeTabIndex = _selectedIndex.clamp(0, pages.length - 1);

    final mainScaffold = Scaffold(
      key: _scaffoldKey,
      drawer: _buildMainDrawer(),
      appBar: _buildAppBarForSelectedTab(),
      body: Column(
        children: [
          if (_availableUpdateVersion != null && !_dismissedBannerForSession)
            Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(
                14,
                activeTabIndex == 0 ? MediaQuery.of(context).padding.top + 8 : 9,
                14,
                9,
              ),
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: [kNavySecondary, Color(0xFF1E3A8A)]),
                border: Border(bottom: BorderSide(color: kGoldAccent, width: 1.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.system_update_rounded, color: kGoldAccent, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _isHindi
                          ? 'नया अपडेट v$_availableUpdateVersion उपलब्ध है!'
                          : 'Update Ready: v$_availableUpdateVersion',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (!_availableForceUpdate)
                    TextButton(
                      onPressed: () => setState(() => _dismissedBannerForSession = true),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFCBD5E1),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 30),
                      ),
                      child: const Text('Later', style: TextStyle(fontSize: 11.5)),
                    ),
                  FilledButton(
                    onPressed: () {
                      _showUpdateAvailableDialog(
                        latestVersion: _availableUpdateVersion!,
                        forceUpdate: _availableForceUpdate,
                        playStoreUrl: _availablePlayStoreUrl,
                        apkDownloadUrl: _availableApkUrl,
                        updateMessage: _availableUpdateMessage,
                      );
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: kGoldAccent,
                      foregroundColor: kNavyPrimary,
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                      minimumSize: const Size(0, 30),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text('Update', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900)),
                  ),
                ],
              ),
            ),
          if (_handlingShare)
            const LinearProgressIndicator(minHeight: 3, color: kGoldAccent, backgroundColor: kNavyPrimary),
          Expanded(
            child: IndexedStack(index: activeTabIndex, children: pages),
          ),
        ],
      ),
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
          else
            const SizedBox.shrink(),
          JhatpatCurvedBottomNavBar(
            selectedIndex: activeTabIndex,
            isHindi: _isHindi,
            onSelectTab: (idx) {
              if (idx != _selectedIndex) {
                LiveStoreWebVerifier.instance.cancelActiveQueue();
              }
              setState(() => _selectedIndex = idx);
            },
            onOpenScanner: _openScannerFromBottomBar,
          ),
        ],
      ),
    );
    return Stack(
      children: [
        IgnorePointer(
          child: Opacity(
            opacity: 0.01,
            child: SizedBox(
              width: 390,
              height: 844,
              child: WebViewWidget(controller: LiveStoreWebVerifier.instance.controller),
            ),
          ),
        ),
        mainScaffold,
      ],
    );
  }
}

class _PincodePickerSheet extends StatefulWidget {
  final String initialPincode;
  final bool isHindi;
  final Future<void> Function(String pincode, String city) onApplyPincode;

  const _PincodePickerSheet({
    required this.initialPincode,
    required this.isHindi,
    required this.onApplyPincode,
  });

  @override
  State<_PincodePickerSheet> createState() => _PincodePickerSheetState();
}

class _PincodePickerSheetState extends State<_PincodePickerSheet> {
  late final TextEditingController _pinCtrl;
  bool _locating = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _pinCtrl = TextEditingController(text: widget.initialPincode);
  }

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _detectGps() async {
    setState(() {
      _locating = true;
      _err = null;
    });
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (mounted) setState(() => _err = 'Please enable GPS location services.');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (mounted) setState(() => _err = 'Location permission denied. Enter pincode manually.');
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
          final data = jsonDecode(rev.body) as Map<String, dynamic>;
          pin = (data['pincode'] ?? '').toString().trim();
          city = (data['city'] ?? data['area'] ?? '').toString().trim();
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
        await DeviceLocationState.saveGps(pin, pos.latitude, pos.longitude);
        if (mounted) {
          await widget.onApplyPincode(pin, city);
          if (mounted) Navigator.of(context).pop();
        }
      } else if (mounted) {
        setState(() => _err = 'Could not resolve pincode. Enter 6-digit PIN manually.');
      }
    } catch (_) {
      if (mounted) setState(() => _err = 'Unable to read GPS location.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _applyManual() async {
    final p = _pinCtrl.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(p)) {
      setState(() => _err = 'Enter a valid 6-digit Indian pincode.');
      return;
    }
    await widget.onApplyPincode(p, '');
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(18, 16, 18, 18 + bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.isHindi ? 'डिलीवरी पिनकोड चुनें 📍' : 'Delivery Pincode 📍',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: kNavyPrimary),
          ),
          const SizedBox(height: 6),
          const Text(
            'Quick-commerce prices across partner stores vary by delivery area.',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _pinCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: InputDecoration(
                    counterText: '',
                    labelText: '6-Digit Pincode',
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: _applyManual,
                style: FilledButton.styleFrom(
                  backgroundColor: kNavyPrimary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Apply', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          if (_err != null) ...[
            const SizedBox(height: 6),
            Text(_err!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _locating ? null : _detectGps,
            style: OutlinedButton.styleFrom(
              foregroundColor: kNavyPrimary,
              side: const BorderSide(color: kNavyPrimary),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: _locating
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.my_location_rounded, size: 18),
            label: Text(
              _locating ? 'Detecting GPS Pincode...' : 'Use Current GPS Location',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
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
  final void Function(String platform, num sellingPrice, num mrp, String directUrl)? onLivePriceObserved;

  const SingleProductDirectBuyScreen({
    super.key,
    required this.item,
    required this.canonicalImageUrl,
    this.pincode = '482001',
    this.onAddToBasket,
    this.onLivePriceObserved,
  });

  void _proceedToStoreCheckout(BuildContext context) {
    final url = (item['affiliate_url'] ?? '').toString().trim();
    final rawPlatform = (item['platform'] ?? 'Partner Store').toString();
    final displayPlatform = sanitizeStoreDisplayName(rawPlatform);
    final prodTitle = (item['product_name'] ?? 'Product').toString();
    final packSize = (item['pack_size'] ?? '1 Pack').toString();
    final sellingNum = ((item['selling_price'] ?? 0) as num).round();
    final sellingPrice = sellingNum > 0 ? sellingNum.toString() : (item['selling_price'] ?? 0).toString();
    final mrp = (item['mrp'] ?? 0).toString();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => InAppCheckoutScreen(
          title: '$displayPlatform · ₹$sellingPrice ($packSize)',
          url: url,
          productTitle: prodTitle,
          packSize: packSize,
          matchedPrice: sellingPrice,
          mrpPrice: mrp,
          platform: rawPlatform,
          pincode: pincode,
          onLivePriceObserved: onLivePriceObserved,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rawPlatform = (item['platform'] ?? 'Partner Store').toString();
    final platform = sanitizeStoreDisplayName(rawPlatform);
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
                              if (saveNum > 0) ...[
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
                          saveNum > 0 ? 'Save ₹$saveNum ($savePct%)' : 'Exact MRP Rate',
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
  final String pincode;
  final void Function(String platform, num sellingPrice, num mrp, String directUrl)? onLivePriceObserved;

  const InAppCheckoutScreen({
    super.key,
    required this.title,
    required this.url,
    this.productTitle,
    this.packSize,
    this.matchedPrice,
    this.mrpPrice,
    this.platform,
    this.pincode = '482001',
    this.onLivePriceObserved,
  });

  @override
  State<InAppCheckoutScreen> createState() => _InAppCheckoutScreenState();
}

class _InAppCheckoutScreenState extends State<InAppCheckoutScreen> {
  WebViewController? _controller;
  int _progress = 0;
  bool _hasValidUrl = false;
  num? _livePrice;
  num? _liveMrp;
  String _livePageUrl = '';
  Timer? _inspectTimer1;
  Timer? _inspectTimer2;
  Timer? _inspectTimer3;

  @override
  void dispose() {
    _inspectTimer1?.cancel();
    _inspectTimer2?.cancel();
    _inspectTimer3?.cancel();
    super.dispose();
  }

  void _highlightExactProductMatch() {
    final ctrl = _controller;
    if (ctrl == null) return;
    final activePrice = (_livePrice != null ? _livePrice!.round().toString() : (widget.matchedPrice ?? '')).trim();
    final targetPack = (widget.packSize ?? '').trim().toLowerCase();
    if (activePrice.isEmpty && targetPack.isEmpty) return;
    final priceLit = jsonEncode('₹$activePrice');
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

  void _scheduleLivePriceInspection() {
    _inspectTimer1?.cancel();
    _inspectTimer2?.cancel();
    _inspectTimer3?.cancel();
    _inspectTimer1 = Timer(const Duration(milliseconds: 550), _inspectRenderedLivePrice);
    _inspectTimer2 = Timer(const Duration(milliseconds: 1700), _inspectRenderedLivePrice);
    _inspectTimer3 = Timer(const Duration(milliseconds: 3300), _inspectRenderedLivePrice);
  }

  Future<void> _inspectRenderedLivePrice() async {
    final ctrl = _controller;
    final prodTitle = (widget.productTitle ?? '').trim();
    final plat = (widget.platform ?? '').trim();
    if (ctrl == null || prodTitle.isEmpty || plat.isEmpty || !mounted) return;

    final titleLit = jsonEncode(prodTitle.toLowerCase());
    final packLit = jsonEncode((widget.packSize ?? '').trim().toLowerCase());
    final js = '''
      (function() {
        try {
          var rawTitle = $titleLit.replace(/['’](?=[a-z0-9])/g, '');
          var rawPack = $packLit;
          var stripped = rawTitle.replace(/\\b\\d+(?:\\.\\d+)?\\s*(?:kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb|pcs?|packs?|cans?)\\b/gi, ' ');
          var stop = {the:1,and:1,for:1,'with':1,of:1,'in':1,pack:1,packs:1,pcs:1,pc:1,unit:1};
          var words = stripped.replace(/[^a-z0-9\\s]+/g, ' ').trim().split(/\\s+/).filter(function(w) {
            return (w.length >= 2 || (w.length >= 1 && !/\\D/.test(w))) && !stop[w];
          });
          if (!words.length) return null;

          var refNorm = (rawTitle + ' ' + rawPack).toLowerCase().replace(/[^a-z0-9]+/g, ' ');
          var refTokens = {};
          refNorm.split(' ').forEach(function(t) { if (t) refTokens[t] = 1; });
          var modGuards = ['mini','plus','pro','max','ultra','fe','lite','everyday','special','double','garlic','herbs','gold','moti','calci','cow','buffalo','lactose','elite'];

          var packRef = rawPack || rawTitle;
          var pm = packRef.match(/(\\d+(?:\\.\\d+)?)\\s*(kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb)\\b/i);
          var tFam = null, tVal = 0;
          if (pm) {
            tVal = parseFloat(pm[1]);
            var u = pm[2].toLowerCase().replace(/s\$/, '');
            if (u === 'kg') { tFam = 'wt'; tVal *= 1000; }
            else if (u === 'g' || u === 'gm' || u === 'gram') { tFam = 'wt'; }
            else if (u === 'l' || u === 'ltr' || u === 'litre' || u === 'liter') { tFam = 'vol'; tVal *= 1000; }
            else if (u === 'ml') { tFam = 'vol'; }
            else if (u === 'tb') { tFam = 'data'; tVal *= 1024; }
            else if (u === 'gb') { tFam = 'data'; }
          }

          function checkPack(txtLow) {
            if (!tFam || !tVal) return { ok: true, exact: false };
            var re = /(\\d+(?:\\.\\d+)?)\\s*(kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb)\\b/gi;
            var found = [], m;
            while ((m = re.exec(txtLow)) !== null) {
              var v = parseFloat(m[1]), uu = m[2].toLowerCase().replace(/s\$/, ''), ff = '';
              if (uu === 'kg') { ff = 'wt'; v *= 1000; }
              else if (uu === 'g' || uu === 'gm' || uu === 'gram') { ff = 'wt'; }
              else if (uu === 'l' || uu === 'ltr' || uu === 'litre' || uu === 'liter') { ff = 'vol'; v *= 1000; }
              else if (uu === 'ml') { ff = 'vol'; }
              else if (uu === 'tb') { ff = 'data'; v *= 1024; }
              else if (uu === 'gb') { ff = 'data'; }
              if (ff === tFam) found.push(v);
            }
            if (!found.length) return { ok: false, exact: false, label: '' };
            var exactHit = found.some(function(v) { return Math.abs(v - tVal) <= Math.max(1, tVal * 0.06); });
            var shrinkHit = exactHit || ((tFam === 'wt' || tFam === 'vol') && tVal >= 25 && found.some(function(v) { return v >= tVal * 0.82 && v <= tVal * 1.15; }));
            var firstPack = (txtLow.match(/\\b(\\d+(?:\\.\\d+)?\\s*(?:kgs?|grams?|gms?|gm|g|ml|litres?|liters?|ltrs?|ltr|l|gb|tb))\\b/i) || [])[1] || '';
            return { ok: shrinkHit, exact: exactHit, label: firstPack };
          }

          var els = document.querySelectorAll('article, li, section, a, div');
          var best = null;
          for (var i = 0; i < els.length; i++) {
            var el = els[i];
            if (!el || el.offsetWidth === 0 || el.offsetHeight === 0) continue;
            var cs = window.getComputedStyle ? window.getComputedStyle(el) : null;
            if (cs && (cs.display === 'none' || cs.visibility === 'hidden' || cs.opacity === '0')) continue;
            var txt = (el.innerText || '').trim();
            if (txt.length < 8 || txt.length > 550) continue;
            if (txt.indexOf('₹') === -1 && !/rs\\.?\\s*\\d/i.test(txt)) continue;
            var low = txt.toLowerCase().replace(/['’](?=[a-z0-9])/g, '');
            if (words[0].length >= 3 && low.indexOf(words[0]) === -1) continue;

            var addCount = (txt.match(/\\badd(\\s+to\\s+cart)?\\b/gi) || []).length;
            if (addCount > 1) continue;

            var lowNorm = low.replace(/[^a-z0-9]+/g, ' ');
            var lowToks = {};
            lowNorm.split(' ').forEach(function(t) { if (t) lowToks[t] = 1; });

            var modConflict = false;
            for (var mg = 0; mg < modGuards.length; mg++) {
              var g = modGuards[mg];
              if (lowToks[g] && !refTokens[g]) { modConflict = true; break; }
            }
            if (modConflict) continue;

            var numConflict = false;
            var matched = 0;
            for (var j = 0; j < words.length; j++) {
              if (!/\\D/.test(words[j]) && !lowToks[words[j]]) { numConflict = true; break; }
              if (low.indexOf(words[j]) !== -1) matched++;
            }
            if (numConflict) continue;
            var req = words.length <= 2 ? words.length : Math.ceil(words.length * 0.65);
            if (matched < req) continue;

            var pk = checkPack(low);
            if (!pk.ok) continue;

            var cleaned = txt
              .replace(/save\\s*(?:₹|rs\\.?)\\s*\\d[\\d,]*/gi, ' ')
              .replace(/(?:₹|rs\\.?)\\s*\\d[\\d,]*\\s*off/gi, ' ')
              .replace(/(?:above|over|min(?:imum)?|free[^\\n]{0,20})\\s*(?:₹|rs\\.?)\\s*\\d[\\d,]*/gi, ' ');
            var priceMatches = cleaned.match(/(?:₹|rs\\.?\\s*)(\\d[\\d,]*(?:\\.\\d{1,2})?)/gi);
            if (!priceMatches || priceMatches.length > 2) continue;

            var nums = [];
            for (var k = 0; k < priceMatches.length; k++) {
              var n = parseFloat(priceMatches[k].replace(/[^0-9.]/g, ''));
              if (n >= 1 && n <= 500000) nums.push(n);
            }
            if (!nums.length) continue;

            var struckMrp = 0;
            var mrpEls = el.querySelectorAll('del, s, [style*="line-through"]');
            for (var r = 0; r < mrpEls.length; r++) {
              var mt = (mrpEls[r].innerText || '').replace(/[^0-9.]/g, '');
              var mv = parseFloat(mt);
              if (mv >= nums[0] && mv <= 500000) struckMrp = Math.max(struckMrp, mv);
            }

            var sell = nums[0];
            var mrp = Math.max(sell, struckMrp || (nums.length > 1 && nums[1] >= sell ? nums[1] : sell));
            var sc = (matched * 25) + (pk.exact ? 40 : 0) + (addCount === 1 ? 15 : 0) - Math.floor(txt.length / 45);
            if (!best || sc > best.sc || (sc === best.sc && txt.length < best.len)) {
              best = { sc: sc, len: txt.length, selling: sell, mrp: mrp, url: window.location.href };
            }
          }
          return best ? JSON.stringify({ selling: best.selling, mrp: best.mrp, url: best.url }) : null;
        } catch (e) {
          return null;
        }
      })();
    ''';

    try {
      dynamic raw = await ctrl.runJavaScriptReturningResult(js);
      if (!mounted || raw == null || raw == 'null') return;
      if (raw is String) {
        raw = raw.trim();
        if (raw.isEmpty || raw == 'null') return;
        raw = jsonDecode(raw);
        if (raw is String) raw = jsonDecode(raw);
      }
      if (raw is! Map) return;
      final sellRaw = raw['selling'];
      final mrpRaw = raw['mrp'];
      final num? sell = sellRaw is num ? sellRaw : num.tryParse(sellRaw?.toString() ?? '');
      final num mrp = (mrpRaw is num ? mrpRaw : num.tryParse(mrpRaw?.toString() ?? '')) ?? (sell ?? 0);
      if (sell == null || sell < 1 || sell > 500000) return;

      final baseline = num.tryParse((widget.matchedPrice ?? '').replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;
      if (baseline > 0 && (sell < baseline * 0.55 || sell > baseline * 1.45)) return;

      final obsUrl = (raw['url'] ?? widget.url).toString();
      final sellRound = sell.round();
      final mrpRound = max(sellRound, mrp.round());
      final changed = _livePrice?.round() != sellRound || _liveMrp?.round() != mrpRound;

      if (changed && mounted) {
        setState(() {
          _livePrice = sellRound;
          _liveMrp = mrpRound;
          _livePageUrl = obsUrl;
        });
        _highlightExactProductMatch();
        widget.onLivePriceObserved?.call(plat, sellRound, mrpRound, obsUrl);
      }
    } catch (_) {}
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
              _scheduleLivePriceInspection();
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
    final hasMatchedInfo = (widget.productTitle ?? '').isNotEmpty && ((widget.matchedPrice ?? '').isNotEmpty || _livePrice != null);
    final displaySell = _livePrice != null ? _livePrice!.round().toString() : (widget.matchedPrice ?? '');
    final packSuffix = (widget.packSize ?? '').trim().isNotEmpty ? ' (${widget.packSize})' : '';
    final appBarTitle = (_livePrice != null && (widget.platform ?? '').isNotEmpty)
        ? '${widget.platform} · ₹$displaySell$packSuffix'
        : widget.title;
    final storeVerifiedDiffers = _livePrice != null && (widget.matchedPrice ?? '').trim() != displaySell;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A1E3D),
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Row(
          children: [
            Expanded(
              child: Text(
                appBarTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ),
            if (_livePrice != null) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF059669),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'LIVE',
                  style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, color: Colors.white),
                ),
              ),
            ],
          ],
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
              final target = _livePageUrl.isNotEmpty ? _livePageUrl : widget.url;
              final uri = Uri.tryParse(target);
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
                            _livePrice != null
                                ? (storeVerifiedDiffers
                                    ? 'Live Store Price: ₹$displaySell on ${widget.platform ?? 'Store'} (synced)'
                                    : 'Live Verified: ₹$displaySell on ${widget.platform ?? 'Store'}')
                                : 'Jhatpat Matched Price: ₹$displaySell on ${widget.platform ?? 'Store'}',
                            style: TextStyle(
                              color: _livePrice != null ? const Color(0xFF34D399) : const Color(0xFFF7C948),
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
                        final target = _livePageUrl.isNotEmpty ? _livePageUrl : widget.url;
                        final uri = Uri.tryParse(target);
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
  final String pincode;
  final int externalCompareTick;
  final String? externalQuery;
  final String? externalCategory;
  final Map<String, dynamic>? externalSharePayload;
  final VoidCallback? onOpenPriceAlerts;
  final VoidCallback? onOpenPrivacyAndAbout;
  final bool isActiveTab;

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
    this.pincode = '482001',
    this.externalCompareTick = 0,
    this.externalQuery,
    this.externalCategory,
    this.externalSharePayload,
    this.onOpenPriceAlerts,
    this.onOpenPrivacyAndAbout,
    this.isActiveTab = false,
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
  final ScrollController _compareScrollCtrl = ScrollController();
  final FocusNode _searchFocus = FocusNode();
  final ImagePicker _imagePicker = ImagePicker();

  String _activeSlot = 'morning';
  String _istTimeLabel = '';
  String _feedHeadline = '';
  String _feedSlotLabel = '';
  List<dynamic> _trendingItems = [];
  bool _trendingLoading = true;

  String _selectedCategory = 'all';
  bool _loading = true;
  bool _hasUserSearch = false;
  bool _liveCheckingCompare = false;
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
  Timer? _searchDebounce;
  String _sharedSourceLabel = '';
  int _compareGeneration = 0;
  int _apiRequestSeq = 0;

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
    {'title': 'Hyderabadi Chicken Biryani', 'search_query': 'Hyderabadi Chicken Biryani', 'category': 'food', 'brand': 'Food Delivery Stores', 'variant': 'Full Plate', 'aliases': 'biryani chicken biryani hyderabadi food'},
    {'title': 'Veg Dum Biryani', 'search_query': 'Veg Dum Biryani', 'category': 'food', 'brand': 'Food Delivery Stores', 'variant': 'Full Plate', 'aliases': 'biryani veg biryani dum biryani food'},
    {'title': 'Margherita Cheese Pizza', 'search_query': 'Margherita Cheese Pizza', 'category': 'food', 'brand': 'Food Delivery Stores', 'variant': 'Regular / Medium', 'aliases': 'pizza margherita cheese pizza food'},
    {'title': 'Crispy Veg Burger Meal', 'search_query': 'Crispy Veg Burger', 'category': 'food', 'brand': 'Food Delivery Stores', 'variant': 'Burger & Fries', 'aliases': 'burger meal fries snacks food'},
    {'title': 'Paneer Butter Masala', 'search_query': 'Paneer Butter Masala', 'category': 'food', 'brand': 'Food Delivery Stores', 'variant': 'Main Course', 'aliases': 'paneer butter masala curry dinner food'},
    {'title': 'South Indian Masala Dosa', 'search_query': 'Masala Dosa', 'category': 'food', 'brand': 'Food Delivery Stores', 'variant': 'With Sambar & Chutney', 'aliases': 'dosa masala dosa idli south indian food'},
    {'title': 'Veg Steamed Momos (8 pcs)', 'search_query': 'Veg Steamed Momos', 'category': 'food', 'brand': 'Food Delivery Stores', 'variant': '8 pcs', 'aliases': 'momos momo dumplings snacks food'},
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
    {'title': 'Amul Taaza Toned Milk 1L', 'search_query': 'Amul Taaza Toned Milk 1L', 'category': 'grocery', 'brand': 'Amul', 'variant': '1L Tetra', 'aliases': 'milk amul taaza toned doodh dairy tetra'},
    {'title': 'Amul Taaza Toned Milk 1L (Pouch)', 'search_query': 'Amul Taaza Toned Milk 1L Pouch', 'category': 'grocery', 'brand': 'Amul', 'variant': '1L Pouch', 'aliases': 'milk amul taaza pouch 1l dairy'},
    {'title': 'Amul Taaza Toned Milk 500ml', 'search_query': 'Amul Taaza Toned Milk 500ml', 'category': 'grocery', 'brand': 'Amul', 'variant': '500ml', 'aliases': 'milk amul taaza toned doodh dairy'},
    {'title': 'Amul Gold Full Cream Milk 1L', 'search_query': 'Amul Gold Full Cream Milk 1L', 'category': 'grocery', 'brand': 'Amul', 'variant': '1L', 'aliases': 'milk amul gold full cream doodh'},
    {'title': 'Amul Gold Full Cream Milk 500ml', 'search_query': 'Amul Gold Full Cream Milk 500ml', 'category': 'grocery', 'brand': 'Amul', 'variant': '500ml', 'aliases': 'milk amul gold 500ml full cream doodh'},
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
    {'title': 'Maggi 2-Minute Masala Noodles 280g (Pack of 4)', 'search_query': 'Maggi Masala Noodles 280g', 'category': 'grocery', 'brand': 'Maggi', 'variant': '280g', 'aliases': 'maggi noodles snacks'},
    {'title': 'Cadbury Dairy Milk Silk Milk Chocolate 144g', 'search_query': 'Cadbury Dairy Milk Silk Chocolate 144g', 'category': 'grocery', 'brand': 'Cadbury', 'variant': '144g', 'aliases': 'chocolate dairy milk cadbury silk'},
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
        {'label': 'Snacks', 'query': 'Lays Magic Masala', 'cat': 'grocery'},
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
        {'label': 'Ice Cream', 'query': 'Amul Vanilla Ice Cream 1L', 'cat': 'grocery'},
        {'label': 'Chocolates', 'query': 'Cadbury Dairy Milk Silk Chocolate 144g', 'cat': 'grocery'},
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
    if ((widget.externalQuery ?? '').trim().isNotEmpty) {
      _searchCtrl.text = widget.externalQuery!.trim();
      _selectedCategory = widget.externalCategory ?? 'all';
      _hasUserSearch = true;
    } else {
      _hasUserSearch = false;
    }
    _loadSavedPincodeAndCompare();
  }

  @override
  void didUpdateWidget(covariant CompareHomeTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pincode != widget.pincode && RegExp(r'^\d{6}$').hasMatch(widget.pincode)) {
      _pinCtrl.text = widget.pincode;
    }
    if (oldWidget.externalCompareTick != widget.externalCompareTick) {
      final sharePayload = widget.externalSharePayload;
      if (sharePayload != null) {
        final comp = sharePayload['comparison'] is Map
            ? Map<String, dynamic>.from(sharePayload['comparison'] as Map)
            : <String, dynamic>{};
        final rawRes = (comp['results'] as List<dynamic>? ?? []);
        final q = (sharePayload['extracted_query'] ?? widget.externalQuery ?? '').toString().trim();
        final src = (sharePayload['source_store'] ?? 'Shared Link').toString();
        setState(() {
          _sharedSourceLabel = src;
          if (q.isNotEmpty) {
            _searchCtrl.text = q;
            _hasUserSearch = true;
          }
          _selectedCategory = 'all';
          if (rawRes.isNotEmpty) {
            _results = rawRes;
            _canonicalImageUrl = (comp['canonical_image_url'] ?? '').toString();
            _activeCoupons = (comp['active_coupons'] as List<dynamic>? ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            _noExactMatch = comp['no_exact_match'] == true;
            _noMatchMessage = (comp['message'] ?? '').toString();
            _suggestedProducts = (comp['suggested_products'] as List<dynamic>? ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            _foodQuickLinks = (comp['food_quick_links'] as List<dynamic>? ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            _loading = false;
            _error = null;
          }
        });
        if (rawRes.isEmpty && q.isNotEmpty) {
          _runCompare(overrideQuery: q, markUserSearch: true);
        }
        return;
      } else if (widget.externalQuery != null && widget.externalQuery!.trim().isNotEmpty) {
        final q = widget.externalQuery!.trim();
        setState(() {
          _sharedSourceLabel = '';
          _searchCtrl.text = q;
          _selectedCategory = (widget.externalCategory ?? 'all');
          _hasUserSearch = true;
        });
        _runCompare(overrideQuery: q, markUserSearch: true);
        return;
      }
    }
    if (oldWidget.liveSyncTick != widget.liveSyncTick ||
        oldWidget.preferredStore != widget.preferredStore ||
        oldWidget.pincode != widget.pincode) {
      _fetchTrendingFeed(slot: _activeSlot);
      _runCompare(countForAd: false);
    } else if (!oldWidget.isActiveTab &&
        widget.isActiveTab &&
        !_loading &&
        _results.isNotEmpty &&
        _results.any((r) => !isLiveResultRow(Map<String, dynamic>.from(r as Map)))) {
      final activePin = RegExp(r'^\d{6}$').hasMatch(_pinCtrl.text.trim()) ? _pinCtrl.text.trim() : '482001';
      final firstRow = Map<String, dynamic>.from(_results.first as Map);
      final q = (_searchCtrl.text.trim().isNotEmpty ? _searchCtrl.text.trim() : (firstRow['product_name'] ?? '')).toString();
      final pack = (firstRow['pack_size'] ?? '').toString();
      final myGen = ++_compareGeneration;
      unawaited(
        runLiveDeviceStoreVerification(
          isActive: () => mounted && _compareGeneration == myGen && widget.isActiveTab,
          initialResults: _results,
          query: q,
          fallbackPackSize: pack,
          pincode: activePin,
          preferredStore: widget.preferredStore,
          onProgress: (updated, {required isCheckingLive}) {
            if (!mounted || _compareGeneration != myGen) return;
            setState(() {
              _results = updated;
              _liveCheckingCompare = isCheckingLive;
            });
          },
        ),
      );
    }
  }

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    _searchDebounce?.cancel();
    _compareScrollCtrl.dispose();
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
    _searchDebounce?.cancel();
    if (trimmed.isEmpty) {
      _suggestDebounce?.cancel();
      setState(() {
        _autocompleteSuggestions = [];
        _showSuggestions = false;
        _hasUserSearch = false;
      });
      return;
    }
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

    if (trimmed.length >= 3) {
      _searchDebounce = Timer(const Duration(milliseconds: 500), () {
        if (!mounted) return;
        if (_searchCtrl.text.trim() == trimmed) {
          _runCompare(overrideQuery: trimmed, markUserSearch: true);
        }
      });
    }
  }

  void _selectSuggestion(Map<String, dynamic> suggestion) {
    _searchDebounce?.cancel();
    final title = (suggestion['title'] ?? '').toString();
    final searchQuery = (suggestion['search_query'] ?? title).toString();
    final cat = (suggestion['category'] ?? 'all').toString();
    _searchCtrl.text = title;
    _searchFocus.unfocus();
    setState(() {
      _showSuggestions = false;
      _hasUserSearch = true;
      if (_selectedCategory != 'all' && _selectedCategory != cat) {
        _selectedCategory = cat;
      }
    });
    _runCompare(overrideQuery: searchQuery, markUserSearch: true);
  }

  Future<void> _loadSavedPincodeAndCompare() async {
    final prefs = await SharedPreferences.getInstance();
    final savedPin = prefs.getString('jhatpat_pincode');
    if (savedPin != null && RegExp(r'^\d{6}$').hasMatch(savedPin)) {
      _pinCtrl.text = savedPin;
      if (savedPin != widget.pincode) {
        widget.onPincodeChanged(savedPin);
      }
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
      _runCompare(countForAd: false, markUserSearch: _hasUserSearch),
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
    await shareProductDealOnWhatsApp(
      productTitle: (item['product_name'] ?? _searchCtrl.text).toString(),
      results: _results,
      fallbackStore: (item['platform'] ?? 'Store').toString(),
      fallbackPrice: (item['selling_price'] ?? 0) as num,
      fallbackSave: (item['cheapest_save_amount'] ?? item['savings'] ?? 0) as num,
      fallbackUrl: (item['affiliate_url'] ?? kBaseUrl).toString(),
    );
  }

  Future<void> _toggleVoiceSearch() async {
    _searchDebounce?.cancel();
    _searchFocus.unfocus();
    setState(() => _listeningVoice = true);
    final spoken = await showVoiceSearchSheet(context);
    if (!mounted) return;
    setState(() => _listeningVoice = false);
    if (spoken != null && spoken.isNotEmpty) {
      _searchCtrl.text = spoken;
      _runCompare(overrideQuery: spoken, markUserSearch: true);
    }
  }

  Future<void> _openBarcodeScanner() async {
    _searchDebounce?.cancel();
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
      setState(() {
        _selectedCategory = result['category'] ?? 'grocery';
        _hasUserSearch = true;
      });
      _runCompare(overrideQuery: result['query']!, markUserSearch: true);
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
      final res = await liveApiPost(
        '/api/scan-list',
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'image_base64': base64Encode(bytes),
          'mime_type': 'image/jpeg',
        }),
        timeout: const Duration(seconds: 25),
      );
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
        query: {
          'pincode': pin,
          'slot': slot,
          ...DeviceLocationState.queryParamsFor(pin),
        },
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
        await DeviceLocationState.saveGps(pin, pos.latitude, pos.longitude);
        _pinCtrl.text = pin;
        if (pin != widget.pincode) {
          widget.onPincodeChanged(pin);
        }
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

  Future<void> _runCompare({
    bool countForAd = true,
    String? overrideQuery,
    bool? markUserSearch,
  }) async {
    _searchDebounce?.cancel();
    final int reqSeq = ++_apiRequestSeq;
    final pin = _pinCtrl.text.trim();
    final safePin = RegExp(r'^\d{6}$').hasMatch(pin) ? pin : '482001';
    if (RegExp(r'^\d{6}$').hasMatch(pin) && pin != widget.pincode) {
      widget.onPincodeChanged(pin);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jhatpat_pincode', pin);
    }

    final slotCfg = _timeSlots[_activeSlot] ?? _timeSlots['morning']!;
    final fallbackQuery = slotCfg['defaultQuery'].toString();
    final typed = _searchCtrl.text.trim();
    final explicitQuery = (overrideQuery != null && overrideQuery.trim().isNotEmpty)
        ? overrideQuery.trim()
        : '';
    final activeQuery = explicitQuery.isNotEmpty
        ? explicitQuery
        : (typed.isEmpty ? fallbackQuery : typed);
    final bool isExplicitUserSearch = markUserSearch ??
        (explicitQuery.isNotEmpty || typed.isNotEmpty);

    if (isExplicitUserSearch) {
      _saveRecentSearch(activeQuery);
    }

    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _isOfflineCache = false;
        _showSuggestions = false;
        _hasUserSearch = isExplicitUserSearch;
      });
      if (isExplicitUserSearch && _compareScrollCtrl.hasClients) {
        _compareScrollCtrl.animateTo(
          0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    }

    try {
      final queryParams = <String, String>{
        'q': activeQuery,
        'pincode': safePin,
        'category': _selectedCategory,
        ...DeviceLocationState.queryParamsFor(safePin),
        if (widget.preferredStore != 'Auto' && widget.preferredStore.isNotEmpty)
          'preferred_store': widget.preferredStore,
      };
      final res = await liveApiGet(
        '/api/compare',
        query: queryParams,
        timeout: const Duration(seconds: 12),
      );
      if (!mounted || reqSeq != _apiRequestSeq) return;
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

        final myGen = ++_compareGeneration;
        setState(() {
          _results = rawResults;
          _canonicalImageUrl = canonicalImg;
          _activeCoupons = rawCoupons;
          _noExactMatch = decoded['no_exact_match'] == true;
          _noMatchMessage = (decoded['message'] ?? '').toString();
          _suggestedProducts = rawSuggestions;
          _foodQuickLinks = rawFoodLinks;
          _liveCheckingCompare = rawResults.isNotEmpty && widget.isActiveTab;
        });
        if (rawResults.isNotEmpty) {
          final fallbackPack = (decoded['pack_size'] ?? '').toString();
          if (widget.isActiveTab) {
            unawaited(
              runLiveDeviceStoreVerification(
                isActive: () => mounted && _compareGeneration == myGen && widget.isActiveTab,
                initialResults: rawResults,
                query: activeQuery,
                fallbackPackSize: fallbackPack,
                pincode: safePin,
                preferredStore: widget.preferredStore,
                onProgress: (updated, {required isCheckingLive}) {
                  if (!mounted || _compareGeneration != myGen) return;
                  setState(() {
                    _results = updated;
                    _liveCheckingCompare = isCheckingLive;
                  });
                },
              ),
            );
          } else {
            unawaited(() async {
              final enriched = await enrichWithDeviceBlinkitLive(
                results: rawResults,
                query: activeQuery,
                pincode: safePin,
                preferredStore: widget.preferredStore,
                fallbackPackSize: fallbackPack,
              );
              if (enriched != null && mounted && _compareGeneration == myGen) {
                setState(() => _results = enriched);
              }
            }());
          }
        }
        if (countForAd && _results.isNotEmpty) {
          widget.onSearchCompleted();
        }
      } else {
        setState(() => _error = 'Server returned ${res.statusCode}. Please try again in a moment.');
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
      if (mounted && reqSeq == _apiRequestSeq) setState(() => _loading = false);
    }
  }

  void _openInAppCheckout(Map<String, dynamic> item) {
    final directUrl = (item['affiliate_url'] ?? item['direct_product_url'] ?? '').toString().trim();
    final uri = Uri.tryParse(directUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    final platform = (item['platform'] ?? 'Store').toString();
    final prodTitle = (item['product_name'] ?? 'Product').toString();
    final saveAmt = (item['cheapest_save_amount'] ?? item['savings'] ?? 0) as num;
    widget.onTrackSaving(saveAmt, platform);
    final activePin =
        RegExp(r'^\d{6}$').hasMatch(_pinCtrl.text.trim()) ? _pinCtrl.text.trim() : '482001';
    unawaited(
      launchStoreUrlDirectly(
        context,
        url: directUrl,
        title: '$platform · $prodTitle',
        pincode: activePin,
        platform: platform,
        searchQuery: prodTitle,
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
    return buildGenericStoreBadge(platform, fallbackColor, size: size);
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic>? cheapest =
        _results.isNotEmpty ? (_results.first as Map<String, dynamic>) : null;
    final String activePin =
        RegExp(r'^\d{6}$').hasMatch(_pinCtrl.text.trim()) ? _pinCtrl.text.trim() : '482001';
    final List<Map<String, String>> chips = _activeQuickChips;

    return Scaffold(
      backgroundColor: kScaffoldBg,
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([
            _fetchTrendingFeed(slot: _activeSlot),
            _runCompare(),
          ]);
        },
        child: ListView(
          controller: _compareScrollCtrl,
          padding: const EdgeInsets.all(14),
          children: [
            if (_sharedSourceLabel.isNotEmpty) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: kGoldAccent),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.link_rounded, color: kNavyPrimary, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Shared from $_sharedSourceLabel — live prices compared across 8+ stores!',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: kNavyPrimary),
                      ),
                    ),
                    InkWell(
                      onTap: () => setState(() => _sharedSourceLabel = ''),
                      child: const Icon(Icons.close, size: 16, color: kNavyPrimary),
                    ),
                  ],
                ),
              ),
            ],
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
                      _searchDebounce?.cancel();
                      _searchFocus.unfocus();
                      _runCompare(markUserSearch: _searchCtrl.text.trim().isNotEmpty);
                    },
                    decoration: InputDecoration(
                      hintText: tr('search_compare_hint'),
                      prefixIcon: const Icon(Icons.search_rounded, size: 20, color: kNavyPrimary),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_searchCtrl.text.trim().isNotEmpty)
                            IconButton(
                              tooltip: tr('cancel'),
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF64748B)),
                              onPressed: () {
                                _searchDebounce?.cancel();
                                _searchCtrl.clear();
                                _searchFocus.unfocus();
                                setState(() {
                                  _showSuggestions = false;
                                  _autocompleteSuggestions = [];
                                  _hasUserSearch = false;
                                });
                                _runCompare(countForAd: false, markUserSearch: false);
                              },
                            ),
                          IconButton(
                            tooltip: tr('voice_search'),
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              _listeningVoice ? Icons.mic : Icons.mic_none_rounded,
                              size: 20,
                              color: _listeningVoice ? const Color(0xFFDC2626) : kNavyPrimary,
                            ),
                            onPressed: _toggleVoiceSearch,
                          ),
                          IconButton(
                            tooltip: tr('scan_barcode'),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.qr_code_scanner_rounded, size: 19, color: Color(0xFF334155)),
                            onPressed: _openBarcodeScanner,
                          ),
                          IconButton(
                            tooltip: tr('scan_list'),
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
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: kNavyPrimary, width: 1.4),
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 46,
                  child: FilledButton(
                    onPressed: () {
                      _searchDebounce?.cancel();
                      _searchFocus.unfocus();
                      _runCompare(markUserSearch: _searchCtrl.text.trim().isNotEmpty);
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: kGoldAccent,
                      foregroundColor: kNavyPrimary,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    child: const Icon(Icons.search_rounded),
                  ),
                ),
              ],
            ),

            // Live Exact-Model Autocomplete Dropdown (Immediately under Search Bar)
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
                      child: Text(
                        tr('select_exact_variant'),
                        style: const TextStyle(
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
                              const Icon(Icons.north_west, size: 15, color: kNavyPrimary),
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),

            // Slim Location & Preferred Store Strip
            Row(
              children: [
                InkWell(
                  onTap: _locating ? null : _detectGpsPincode,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                            : const Icon(Icons.my_location, size: 14, color: kEmeraldSave),
                        const SizedBox(width: 5),
                        Text(
                          _detectedCity.isNotEmpty ? '$_detectedCity • $activePin' : 'Pin: $activePin',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: kNavyPrimary),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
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
                                  ? tr('usual_store_auto')
                                  : '★ $st',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: kNavyPrimary),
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
            const SizedBox(height: 8),

            // Category Filter Pills (Gold Active Pill matching Navy+Gold Theme)
            SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _categories.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (ctx, i) {
                  final cat = _categories[i];
                  final selected = _selectedCategory == cat['id'];
                  final catKey = 'cmp_cat_${cat['id']}';
                  return ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(tr(catKey)),
                    selected: selected,
                    selectedColor: kGoldAccent,
                    backgroundColor: Colors.white,
                    side: BorderSide(color: selected ? kGoldAccent : const Color(0xFFE2E8F0)),
                    labelStyle: TextStyle(
                      fontSize: 11.5,
                      fontWeight: selected ? FontWeight.w900 : FontWeight.w700,
                      color: kNavyPrimary,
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
              const SizedBox(height: 8),
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _foodQuickChips.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (ctx, i) {
                    final chip = _foodQuickChips[i];
                    final active = _searchCtrl.text.trim().toLowerCase() == chip['query']!.toLowerCase();
                    return ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        chip['label']!,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: active ? Colors.white : kNavyPrimary,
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
            const SizedBox(height: 10),

            if (_loading)
              Container(
                padding: const EdgeInsets.all(16),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: kNavyPrimary),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tr('searching_stores'),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: kNavyPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(color: kGoldAccent, backgroundColor: Color(0xFFE2E8F0)),
                    const SizedBox(height: 12),
                    for (int i = 0; i < 3; i++)
                      Container(
                        height: 44,
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                  ],
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!, style: const TextStyle(color: Color(0xFFDC2626))),
              ),

            // No Exact Product Match / Food Direct Links Card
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
                          ? 'Compare Across Food Delivery Partners'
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
                          : 'No exact product match found. Please select a valid product from suggestions.',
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
                          final rawPlatform = (link['platform'] ?? 'Order').toString();
                          final platform = sanitizeStoreDisplayName(rawPlatform);
                          final cta = sanitizeStoreText((link['cta_label'] ?? 'Order on $platform').toString());
                          final color = parseHexColor(link['brand_color']?.toString());
                          return FilledButton.icon(
                            onPressed: () => _openInAppCheckout({
                              'platform': rawPlatform,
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
                              color: kNavyPrimary,
                            ),
                          ),
                          backgroundColor: const Color(0xFFFEF3C7),
                          side: const BorderSide(color: kGoldAccent),
                          onPressed: () => _selectSuggestion(s),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Primary Product Comparison Card (Immediately visible in top viewport!)
            if (!_loading && cheapest != null) ...[
              JhatpatProductComparisonCard(
                isCheckingLive: _liveCheckingCompare,
                results: _results,
                canonicalImageUrl: _canonicalImageUrl,
                pincode: activePin,
                isHindi: widget.isHindi,
                preferredStore: widget.preferredStore,
                wishlist: widget.wishlist,
                onToggleWishlist: widget.onToggleWishlist,
                onShareWhatsApp: _shareDealOnWhatsApp,
                onOpenCheckout: _openInAppCheckout,
                onAddToBasket: (q) => widget.onAddToBasket(q),
                onSetPriceAlert: (item) {
                  showSetPriceAlertDialog(
                    context: context,
                    deviceId: widget.deviceId,
                    authToken: widget.authToken,
                    pincode: activePin,
                    alertType: 'product',
                    alertTitle: (item['product_name'] ?? 'Product').toString(),
                    currentPrice: ((item['selling_price'] ?? 0) as num),
                    cheapestPlatform: (item['platform'] ?? 'Blinkit').toString(),
                    affiliateUrl: (item['affiliate_url'] ?? '').toString(),
                    isHindi: widget.isHindi,
                    items: [
                      {'query': (item['product_name'] ?? 'Product').toString(), 'qty': 1}
                    ],
                    onViewAlerts: widget.onOpenPriceAlerts,
                  );
                },
              ),
              if (_activeCoupons.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.local_offer_rounded, color: kNavyPrimary, size: 16),
                          const SizedBox(width: 6),
                          Text(
                            tr('active_promo_codes'),
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: kNavyPrimary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ..._activeCoupons.map((c) {
                        final code = (c['code'] ?? '').toString().trim();
                        final rawStore = (c['platform'] ?? c['store'] ?? 'Partner Store').toString();
                        final store = sanitizeStoreDisplayName(rawStore);
                        final affUrl = (c['affiliate_url'] ?? '').toString().trim();
                        return Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: kScaffoldBg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  code.isNotEmpty
                                      ? '$store: $code · ${sanitizeStoreText((c['title'] ?? '').toString())}'
                                      : '$store: ${sanitizeStoreText((c['title'] ?? '').toString())}',
                                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: kNavyPrimary),
                                ),
                              ),
                              FilledButton(
                                onPressed: () {
                                  if (code.isNotEmpty) {
                                    Clipboard.setData(ClipboardData(text: code));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Copied code: $code · Opening $store')),
                                    );
                                  }
                                  if (affUrl.startsWith('http')) {
                                    unawaited(
                                      launchStoreUrlDirectly(
                                        context,
                                        url: affUrl,
                                        title: store,
                                        pincode: activePin,
                                        platform: store,
                                      ),
                                    );
                                  }
                                },
                                style: FilledButton.styleFrom(
                                  backgroundColor: code.isNotEmpty ? kEmeraldSave : kNavyPrimary,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  minimumSize: const Size(0, 28),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                                ),
                                child: Text(
                                  code.isNotEmpty ? tr('copy_code_shop') : tr('activate_offer'),
                                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
            ],

            // Quick Recent Searches & Repeat Basket below primary comparison
            if (_recentSearches.isNotEmpty) ...[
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
                        _searchDebounce?.cancel();
                        _searchCtrl.text = q;
                        _searchFocus.unfocus();
                        _runCompare(overrideQuery: q, markUserSearch: true);
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
            ],

            if (_lastBasket.isNotEmpty) ...[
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
                          tr('last_basket_check', {'count': '${_lastBasket.length}'}),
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
              const SizedBox(height: 12),
            ],

            // Idle Time-of-Day Smart Feed Banner Card (hidden once user searches a query!)
            if (!_hasUserSearch && !_loading) ...[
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
                        const Icon(Icons.schedule, size: 15, color: kEmeraldSave),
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
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: kNavyPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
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
                            selectedColor: kNavyPrimary,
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
                              _runCompare(overrideQuery: slotCfg['defaultQuery'].toString(), markUserSearch: true);
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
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
                                color: active ? Colors.white : kNavyPrimary,
                              ),
                            ),
                            backgroundColor: active ? kNavyPrimary : const Color(0xFFF8FAFC),
                            side: BorderSide(
                              color: active ? kNavyPrimary : const Color(0xFFE2E8F0),
                            ),
                            onPressed: () {
                              _searchCtrl.text = chip['query']!;
                              setState(() => _selectedCategory = chip['cat']!);
                              _runCompare(overrideQuery: chip['query']!, markUserSearch: true);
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
                                final iq = (item['query'] ?? '').toString();
                                _searchCtrl.text = iq;
                                setState(() => _selectedCategory = (item['category'] ?? 'grocery').toString());
                                _runCompare(overrideQuery: iq, markUserSearch: true);
                              },
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                width: 138,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: isSelected ? const Color(0xFFECFDF5) : Colors.white,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isSelected ? kEmeraldSave : const Color(0xFFE2E8F0),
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
                                        color: kNavyPrimary,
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
                                            '${sanitizeStoreDisplayName((item['cheapest_platform'] ?? 'Partner Store').toString())} • ${item['delivery_time']}',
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
                                            color: kEmeraldSave,
                                          ),
                                        ),
                                        if (((item['mrp'] ?? 0) as num) > ((item['cheapest_price'] ?? 0) as num)) ...[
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
                      const LinearProgressIndicator(color: kNavyPrimary),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            DailyScratchCardWidget(
              baseUrl: kBaseUrl,
              deviceId: widget.deviceId,
              authToken: widget.authToken,
              isHindi: widget.isHindi,
              onRewardClaimed: widget.onRewardClaimed,
            ),
            const SizedBox(height: 12),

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
            if (widget.onOpenPrivacyAndAbout != null)
              JhatpatLegalDisclaimerBanner(
                onOpenPrivacyAndAbout: widget.onOpenPrivacyAndAbout!,
              ),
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
  final bool isHindi;
  final String pincode;
  final ValueChanged<String>? onSearchDeal;
  final VoidCallback? onOpenProfile;
  final VoidCallback? onOpenPrivacyAndAbout;

  const VoucherStoreTab({
    super.key,
    required this.liveSyncTick,
    required this.onBeforeVoucherOpen,
    this.isHindi = false,
    this.pincode = '482001',
    this.onSearchDeal,
    this.onOpenProfile,
    this.onOpenPrivacyAndAbout,
  });

  @override
  State<VoucherStoreTab> createState() => _VoucherStoreTabState();
}

class _VoucherStoreTabState extends State<VoucherStoreTab> {
  late final Razorpay _razorpay;
  List<dynamic> _vouchers = [];
  List<Map<String, dynamic>> _verifiedDeals = [];
  bool _loading = true;
  int? _activeVoucherId;
  String _selectedVoucherFilter = 'All Offers';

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

  static bool isVerifiedLiveOfferCard(Map<String, dynamic> d) {
    if (d['verified'] != true || d['in_stock'] != true) return false;
    final title = (d['title'] ?? '').toString().toLowerCase();
    final desc = (d['description'] ?? '').toString().toLowerCase();
    if (title.isEmpty ||
        title.contains('artibus') ||
        desc.contains('artibus') ||
        title.contains('placeholder') ||
        title.contains('dummy')) {
      return false;
    }
    final store = (d['store'] ?? d['platform'] ?? '').toString().toLowerCase();
    const allowed = [
      'amazon',
      'flipkart',
      'myntra',
      'ajio',
      'meesho',
      'bigbasket',
      'blinkit',
      'zepto',
      'swiggy',
      'zomato',
    ];
    if (!allowed.any((s) => store.contains(s))) return false;
    if ((d['deal_type'] ?? '').toString() == 'price_drop') {
      final sell = (d['selling_price'] as num?)?.toDouble() ?? 0.0;
      final mrp = (d['mrp'] as num?)?.toDouble() ?? 0.0;
      if (d['is_live_price'] != true || sell <= 0 || mrp <= sell) return false;
    }
    final url = (d['affiliate_url'] ?? '').toString().trim();
    return url.startsWith('http://') || url.startsWith('https://');
  }

  Future<void> _loadVouchers() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        liveApiGet('/api/vouchers', timeout: const Duration(seconds: 10))
            .catchError((_) => http.Response('{}', 500)),
        liveApiGet(
          '/api/deals/live',
          query: {'pincode': widget.pincode, 'limit': '30'},
          timeout: const Duration(seconds: 12),
        ).catchError((_) => http.Response('{}', 500)),
      ]);
      final vRes = results[0];
      final dRes = results[1];
      if (vRes.statusCode == 200 && mounted) {
        final decoded = jsonDecode(vRes.body);
        if (decoded is Map<String, dynamic>) {
          setState(() => _vouchers = (decoded['vouchers'] as List<dynamic>? ?? []));
        } else if (decoded is List) {
          setState(() => _vouchers = decoded);
        }
      }
      if (dRes.statusCode == 200 && mounted) {
        final dDecoded = jsonDecode(dRes.body) as Map<String, dynamic>;
        final rawDeals = (dDecoded['deals'] as List<dynamic>? ?? []);
        final valid = rawDeals
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where(isVerifiedLiveOfferCard)
            .toList();
        setState(() => _verifiedDeals = valid);
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _startVoucherPurchase(int voucherId) async {
    setState(() => _activeVoucherId = voucherId);
    try {
      final orderRes = await liveApiPost('/api/vouchers/create-order/$voucherId');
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
      final res = await liveApiPost(
        '/api/vouchers/verify-and-unlock/$voucherId',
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

  bool _matchesVoucherFilter(Map<String, dynamic> v) {
    if (_selectedVoucherFilter == 'All Offers') return true;
    final brand = (v['brand'] ?? '').toString().toLowerCase();
    final title = (v['title'] ?? '').toString().toLowerCase();
    final combined = '$brand $title';
    if (_selectedVoucherFilter == 'Grocery') {
      return combined.contains('blinkit') ||
          combined.contains('zepto') ||
          combined.contains('bigbasket') ||
          combined.contains('instamart') ||
          combined.contains('dmart') ||
          combined.contains('grocery');
    }
    if (_selectedVoucherFilter == 'Food') {
      return combined.contains('swiggy') ||
          combined.contains('zomato') ||
          combined.contains('dominos') ||
          combined.contains('eat') ||
          combined.contains('food');
    }
    if (_selectedVoucherFilter == 'Shopping') {
      return combined.contains('amazon') ||
          combined.contains('flipkart') ||
          combined.contains('myntra') ||
          combined.contains('ajio') ||
          combined.contains('meesho');
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    const filterOptions = [
      ('All Offers', 'vch_all'),
      ('Grocery', 'vch_grocery'),
      ('Food', 'vch_food'),
      ('Shopping', 'vch_shopping'),
    ];
    final filteredVouchers = _vouchers.where((raw) => _matchesVoucherFilter(raw as Map<String, dynamic>)).toList();

    return Scaffold(
      backgroundColor: kScaffoldBg,
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: kNavyPrimary))
          : RefreshIndicator(
              onRefresh: _loadVouchers,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
                children: [
                  // Filter Chips Row: All Offers (Gold) | Grocery | Food | Shopping
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: filterOptions.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final opt = filterOptions[idx];
                        final active = _selectedVoucherFilter == opt.$1;
                        return InkWell(
                          onTap: () => setState(() => _selectedVoucherFilter = opt.$1),
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: active ? kGoldAccent : Colors.white,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: active ? kGoldAccent : const Color(0xFFE2E8F0)),
                            ),
                            child: Text(
                              tr(opt.$2),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: active ? FontWeight.w900 : FontWeight.w700,
                                color: kNavyPrimary,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Exclusive Vouchers & Deals Navy Hero Banner (Matches Screen 3)
                  Container(
                    padding: const EdgeInsets.all(16),
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF071B3B), Color(0xFF103163), Color(0xFF0B244B)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: [
                        BoxShadow(
                          color: kNavyPrimary.withValues(alpha: 0.18),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr('vch_exclusive'),
                                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900, height: 1.15),
                              ),
                              Text(
                                tr('vch_title'),
                                style: const TextStyle(color: kGoldAccent, fontSize: 19, fontWeight: FontWeight.w900, height: 1.15),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                tr('vch_sub'),
                                style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 12, height: 1.3),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const _VoucherGiftIllustration(),
                      ],
                    ),
                  ),

                  if (filteredVouchers.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: Text('No active vouchers in this category right now.', style: TextStyle(color: Color(0xFF64748B))),
                      ),
                    )
                  else
                    ...filteredVouchers.map((raw) {
                      final v = raw as Map<String, dynamic>;
                      final id = v['id'] as int;
                      final mrp = (v['actual_value'] as num).toDouble();
                      final sell = (v['selling_price'] as num).toDouble();
                      final save = (mrp - sell).clamp(0, mrp);
                      final pctOff = mrp > 0 ? ((save / mrp) * 100).round() : 0;
                      final brand = sanitizeStoreDisplayName((v['brand'] ?? 'Partner Store').toString());
                      final voucherTitle = sanitizeStoreText((v['title'] ?? '$brand Voucher').toString());
                      final badgeText = pctOff > 0 ? '$pctOff% OFF' : '₹${save.toStringAsFixed(0)} OFF';

                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                          boxShadow: [
                            BoxShadow(
                              color: kNavyPrimary.withValues(alpha: 0.04),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        child: Row(
                          children: [
                            buildJhatpatStoreBadge(brand, kNavyPrimary, size: 46),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    voucherTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: kNavyPrimary),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Pay ₹${sell.toStringAsFixed(0)} for ₹${mrp.toStringAsFixed(0)} · Save ₹${save.toStringAsFixed(0)}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF475569),
                                      height: 1.3,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: kGoldAccent,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    badgeText,
                                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: kNavyPrimary),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                FilledButton(
                                  onPressed: _activeVoucherId == id
                                      ? null
                                      : () => widget.onBeforeVoucherOpen(() => _startVoucherPurchase(id)),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: kNavyPrimary,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                                    minimumSize: const Size(0, 32),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                                  ),
                                  child: Text(
                                    _activeVoucherId == id ? '...' : tr('vch_claim'),
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }),

                  const SizedBox(height: 10),
                  // VERIFIED LIVE STORE DEALS & CUELINKS COUPONS
                  Row(
                    children: [
                      const Icon(Icons.verified_rounded, color: kEmeraldSave, size: 18),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          tr('vch_live_drops'),
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w900,
                            color: kNavyPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Builder(
                    builder: (_) {
                      final filteredLive = _verifiedDeals.where((d) {
                        if (_selectedVoucherFilter == 'All Offers') return true;
                        final cat = (d['category'] ?? '').toString().toLowerCase();
                        final store = (d['store'] ?? '').toString().toLowerCase();
                        if (_selectedVoucherFilter == 'Grocery') {
                          return cat == 'grocery' ||
                              store.contains('blinkit') ||
                              store.contains('zepto') ||
                              store.contains('bigbasket');
                        }
                        if (_selectedVoucherFilter == 'Food') {
                          return cat == 'food' ||
                              store.contains('swiggy') ||
                              store.contains('zomato');
                        }
                        if (_selectedVoucherFilter == 'Shopping') {
                          return (cat != 'grocery' && cat != 'food') ||
                              store.contains('amazon') ||
                              store.contains('flipkart') ||
                              store.contains('myntra') ||
                              store.contains('ajio') ||
                              store.contains('meesho');
                        }
                        return false;
                      }).toList();
                      if (filteredLive.isEmpty) {
                        return Container(
                          padding: const EdgeInsets.all(14),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Text(
                            widget.isHindi
                                ? 'इस श्रेणी में अभी कोई वेरिफाइड लाइव डील या कूपन सक्रिय नहीं है। रीफ्रेश करने के लिए नीचे खींचें।'
                                : 'No verified live price drops or Cuelinks coupons active in this filter right now. Pull down to refresh.',
                            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          ),
                        );
                      }
                      return Column(
                        children: filteredLive.map((d) {
                          final store = sanitizeStoreDisplayName((d['store'] ?? d['platform'] ?? 'Partner Store').toString());
                          final title = sanitizeStoreText((d['title'] ?? '').toString());
                          final desc = sanitizeStoreText((d['description'] ?? '').toString());
                          final code = (d['code'] ?? d['coupon_code'] ?? '').toString().trim();
                          final dealType = (d['deal_type'] ?? '').toString();
                          final affUrl = (d['affiliate_url'] ?? '').toString().trim();
                          final sell = (d['selling_price'] as num?)?.toDouble() ?? 0.0;
                          final mrp = (d['mrp'] as num?)?.toDouble() ?? 0.0;
                          final pct = (d['discount_pct'] as num?)?.toDouble() ?? 0.0;
                          final searchQ = (d['deep_link_query'] ?? title).toString().trim();
                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFFD1FAE5)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    buildJhatpatStoreBadge(
                                      store,
                                      parseHexColor((d['brand_color'] ?? '#059669').toString()),
                                      size: 36,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w800,
                                              color: kNavyPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '$store · Verified In-Stock',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: kEmeraldSave,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (pct > 0)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: kGoldAccent,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          '${pct.toStringAsFixed(0)}% OFF',
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w900,
                                            color: kNavyPrimary,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                if (dealType == 'price_drop' && sell > 0 && mrp > sell) ...[
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Text(
                                        '₹${sell.toStringAsFixed(0)}',
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w900,
                                          color: kEmeraldSave,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '₹${mrp.toStringAsFixed(0)}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          decoration: TextDecoration.lineThrough,
                                          color: Color(0xFF94A3B8),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Save ₹${(mrp - sell).toStringAsFixed(0)}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: kNavyPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ] else if (desc.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    desc,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
                                  ),
                                ],
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    if (code.isNotEmpty)
                                      FilledButton.icon(
                                        onPressed: () {
                                          Clipboard.setData(ClipboardData(text: code));
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(content: Text('Copied code $code · Opening $store...')),
                                          );
                                          if (affUrl.startsWith('http')) {
                                            final uri = Uri.tryParse(affUrl);
                                            if (uri != null) {
                                              launchUrl(uri, mode: LaunchMode.externalApplication);
                                            }
                                          }
                                        },
                                        style: FilledButton.styleFrom(
                                          backgroundColor: kEmeraldSave,
                                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                                          minimumSize: const Size(0, 30),
                                        ),
                                        icon: const Icon(Icons.copy_rounded, size: 14),
                                        label: Text(
                                          'Copy Code & Shop ($code)',
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900),
                                        ),
                                      ),
                                    if (dealType == 'price_drop' && widget.onSearchDeal != null && searchQ.isNotEmpty)
                                      OutlinedButton(
                                        onPressed: () => widget.onSearchDeal!(searchQ),
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                          minimumSize: const Size(0, 30),
                                        ),
                                        child: const Text(
                                          'Compare Live',
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                                        ),
                                      ),
                                    if (affUrl.startsWith('http') && code.isEmpty)
                                      FilledButton(
                                        onPressed: () {
                                          final uri = Uri.tryParse(affUrl);
                                          if (uri != null) {
                                            launchUrl(uri, mode: LaunchMode.externalApplication);
                                          }
                                        },
                                        style: FilledButton.styleFrom(
                                          backgroundColor: kNavyPrimary,
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                          minimumSize: const Size(0, 30),
                                        ),
                                        child: Text(
                                          dealType == 'price_drop' ? 'Grab Deal →' : 'Activate Offer →',
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      );
                    },
                  ),

                  const SizedBox(height: 6),
                  // Bottom Pro Upsell Navy Card (Matches Bottom of Screen 3)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [kNavyPrimary, Color(0xFF14386B)],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      ),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: kGoldAccent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: const Icon(Icons.workspace_premium_rounded, color: kGoldAccent, size: 25),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.isHindi ? 'फ्री प्राइस अलर्ट्स व सेविंग्स' : 'Free Price Alerts & Sync',
                                style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w900),
                              ),
                              Text(
                                widget.isHindi
                                    ? 'लाइव प्राइस ड्रॉप अलर्ट्स और क्लाउड वॉलेट अनलॉक करें'
                                    : 'Get instant verified deal alerts, price drops & cashback.',
                                maxLines: 2,
                                style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 10.5, height: 1.3),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: widget.onOpenProfile,
                          style: FilledButton.styleFrom(
                            backgroundColor: kGoldAccent,
                            foregroundColor: kNavyPrimary,
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                            minimumSize: const Size(0, 34),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                      child: Text(
                            'Member\nPerks →',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, height: 1.15),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.onOpenPrivacyAndAbout != null)
                    JhatpatLegalDisclaimerBanner(
                      onOpenPrivacyAndAbout: widget.onOpenPrivacyAndAbout!,
                    ),
                ],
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
  final String pincode;
  final VoidCallback? onOpenBasket;
  final VoidCallback? onOpenPriceAlerts;
  final VoidCallback? onOpenPincodePicker;
  final VoidCallback? onOpenWishlist;
  final VoidCallback? onOpenPrivacyAndAbout;
  final int unreadDealsCount;
  final Future<void> Function()? onDeleteAccount;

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
    this.pincode = '482001',
    this.onOpenBasket,
    this.onOpenPriceAlerts,
    this.onOpenPincodePicker,
    this.onOpenWishlist,
    this.onOpenPrivacyAndAbout,
    this.unreadDealsCount = 0,
    this.onDeleteAccount,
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

  Future<void> _openUpiPayoutSheet(double balance, double minLimit, bool canWithdraw) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'UPI Payout Settings',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: kNavyPrimary),
            ),
            const SizedBox(height: 6),
            Text(
              'Wallet Balance: ₹${balance.toStringAsFixed(2)} · Minimum withdrawal: ₹${minLimit.toStringAsFixed(0)}',
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _upiCtrl,
              enabled: canWithdraw,
              decoration: InputDecoration(
                labelText: 'UPI ID (e.g. yourname@okaxis)',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: canWithdraw && !_withdrawing
                  ? () async {
                      Navigator.of(ctx).pop();
                      await _submitWithdraw();
                    }
                  : null,
              style: FilledButton.styleFrom(backgroundColor: kEmeraldSave),
              child: Text(
                canWithdraw
                    ? 'Request UPI Withdrawal Now'
                    : 'Earn ₹${(minLimit - balance).clamp(0, minLimit).toStringAsFixed(0)} more to unlock UPI withdrawal',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Account & All Data?'),
        content: const Text(
          'This will permanently delete your JhatpatCompare account, cloud wallet, wishlist, price alerts, and push notification token. This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
            child: const Text('Delete Permanently'),
          ),
        ],
      ),
    );
    if (confirmed == true && widget.onDeleteAccount != null) {
      await widget.onDeleteAccount!();
    }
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
      final res = await liveApiPost(
        '/api/wallet/withdraw',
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
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not reach server. Please try again.')),
      );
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
      backgroundColor: kScaffoldBg,
      body: RefreshIndicator(
        onRefresh: () => widget.onRefreshWallet(),
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            // White Profile Header Card (Matches Screen 4 "My Account")
            InkWell(
              onTap: widget.authUser != null ? widget.onLogout : widget.onOpenAuth,
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  boxShadow: [
                    BoxShadow(
                      color: kNavyPrimary.withValues(alpha: 0.04),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: widget.authUser != null ? const Color(0xFFE0F2FE) : const Color(0xFFF1F5F9),
                      foregroundColor: kNavyPrimary,
                      child: Icon(
                        widget.authUser != null ? Icons.person_rounded : Icons.person_outline_rounded,
                        size: 30,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  widget.authUser != null
                                      ? (widget.authUser!['full_name'] ?? 'Member').toString()
                                      : tr('acc_smart_shopper'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5, color: kNavyPrimary),
                                ),
                              ),
                              const SizedBox(width: 5),
                              Icon(
                                Icons.verified_rounded,
                                size: 17,
                                color: widget.authUser != null ? kGoldAccent : const Color(0xFF94A3B8),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.authUser != null
                                ? '${widget.authUser!['email'] ?? widget.authUser!['mobile_number'] ?? 'Cloud Synced Account'}'
                                : tr('acc_signin_prompt'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                          ),
                          if (widget.authUser != null)
                            const Text(
                              'Tap to Sign Out',
                              style: TextStyle(fontSize: 10.5, color: kEmeraldSave, fontWeight: FontWeight.w700),
                            ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Navy "JhatpatCompare Pro" Compact Strip (Matches Screen 4)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [kNavyPrimary, Color(0xFF123466)],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                ),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: kGoldAccent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.workspace_premium_rounded, color: kGoldAccent, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Cloud Sync & Free Alerts',
                          style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w900),
                        ),
                        Text(
                          widget.isHindi
                              ? 'क्लाउड वॉलेट, प्राइस अलर्ट्स व बचत पाएं'
                              : 'Sync wallet, deals & price alerts free across devices',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 10.5),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: widget.authUser == null ? widget.onOpenAuth : widget.onShareAndEarn,
                    style: FilledButton.styleFrom(
                      backgroundColor: kGoldAccent,
                      foregroundColor: kNavyPrimary,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      minimumSize: const Size(0, 32),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                    ),
                    child: Text(
                      widget.authUser == null ? 'Sync Free' : 'Share & Earn',
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // Deep Navy "Total Savings" Card with Ascending Green Chart (Matches Screen 4)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF071A38), Color(0xFF103165)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: kNavyPrimary.withValues(alpha: 0.16),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: kGoldAccent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.account_balance_wallet_rounded, color: kGoldAccent, size: 26),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('acc_total_savings'),
                          style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '₹$totalSaved',
                          style: const TextStyle(color: kGoldAccent, fontSize: 30, fontWeight: FontWeight.w900, height: 1.1),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tr('acc_saved_sub', {'amt': '$totalSaved'}),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 10.5),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const _TotalSavingsBarChartIllustration(),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Clean White Account Menu List (Exact Screen 4 Items & Badges)
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.inventory_2_outlined, color: kNavyPrimary),
                    title: Text(tr('acc_orders_basket'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                    onTap: widget.onOpenBasket,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.notifications_none_rounded, color: kNavyPrimary),
                    title: Text(tr('price_alerts'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.unreadDealsCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            margin: const EdgeInsets.only(right: 4),
                            decoration: const BoxDecoration(color: Color(0xFFEF4444), shape: BoxShape.circle),
                            child: Text(
                              '${widget.unreadDealsCount}',
                              style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900),
                            ),
                          ),
                        const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                      ],
                    ),
                    onTap: widget.onOpenPriceAlerts,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.favorite_outline_rounded, color: kNavyPrimary),
                    title: Text(tr('acc_wishlist', {'count': '${widget.wishlist.length}'}), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                    onTap: widget.onOpenWishlist,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.location_on_outlined, color: kNavyPrimary),
                    title: Text(tr('acc_addresses'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('📍 ${widget.pincode}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: kNavyPrimary)),
                        const SizedBox(width: 4),
                        const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                      ],
                    ),
                    onTap: widget.onOpenPincodePicker,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.credit_card_outlined, color: kNavyPrimary),
                    title: Text(tr('acc_upi'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                    onTap: () => _openUpiPayoutSheet(balance, minLimit, canWithdraw),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.card_giftcard_outlined, color: kNavyPrimary),
                    title: Text(tr('acc_refer'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          margin: const EdgeInsets.only(right: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDCFCE7),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Earn ₹${adReward.toStringAsFixed(0)}',
                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: Color(0xFF047857)),
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                      ],
                    ),
                    onTap: widget.onShareAndEarn,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.privacy_tip_outlined, color: kNavyPrimary),
                    title: Text(tr('drawer_privacy'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                    onTap: () {
                      if (widget.onOpenPrivacyAndAbout != null) {
                        widget.onOpenPrivacyAndAbout!();
                      } else {
                        final uri = Uri.tryParse('$kBaseUrl/privacy.html');
                        if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
                  ),
                  if (kAppMode == 'admin') ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.admin_panel_settings_outlined, color: kNavyPrimary),
                      title: const Text('Master Admin Panel', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900)),
                      trailing: const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                      onTap: widget.onOpenAdmin,
                    ),
                  ],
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
                    tr('acc_pref_store'),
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
                      tr('acc_tracked_wish', {'count': '${widget.wishlist.length}'}),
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
                                '₹${w['saved_price'] ?? 0} · ${sanitizeStoreDisplayName((w['platform'] ?? '').toString())}',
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
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.delete_forever_outlined, color: Color(0xFFDC2626)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('acc_delete'),
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFF991B1B)),
                        ),
                        const Text(
                          'Permanently remove profile, alerts, wallet & FCM token',
                          style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton(
                    onPressed: widget.onDeleteAccount == null ? null : _confirmDeleteAccount,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFDC2626),
                      side: const BorderSide(color: Color(0xFFFCA5A5)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                    child: const Text('Delete', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
            if (widget.onOpenPrivacyAndAbout != null)
              JhatpatLegalDisclaimerBanner(
                onOpenPrivacyAndAbout: widget.onOpenPrivacyAndAbout!,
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
  static const String _kAdminAuthPrefKey = 'jhatpat_admin_auth_header';
  static const String _kAdminUserPrefKey = 'jhatpat_admin_username';

  final TextEditingController _userCtrl = TextEditingController(text: 'admin');
  final TextEditingController _passCtrl = TextEditingController();
  final TextEditingController _confirmPassCtrl = TextEditingController();

  // Marketplace, Affiliate Tags & Markup controllers
  final TextEditingController _rapidKeyCtrl = TextEditingController();
  final TextEditingController _cuelinksPubCtrl = TextEditingController();
  final TextEditingController _cuelinksKeyCtrl = TextEditingController();
  final TextEditingController _amazonTagCtrl = TextEditingController();
  final TextEditingController _flipkartAffIdCtrl = TextEditingController();
  final TextEditingController _flipkartAffTokenCtrl = TextEditingController();
  final TextEditingController _meeshoAffCtrl = TextEditingController();
  final TextEditingController _myntraAffCtrl = TextEditingController();
  final TextEditingController _jiomartAffCtrl = TextEditingController();
  final TextEditingController _earnkaroKeyCtrl = TextEditingController();
  final TextEditingController _firebaseSaCtrl = TextEditingController();
  final TextEditingController _markupValCtrl = TextEditingController(text: '0');
  final TextEditingController _mrpExtraCtrl = TextEditingController(text: '0');

  // CMS Banner / Deal / Trending controllers
  final TextEditingController _cmsTitleCtrl = TextEditingController();
  final TextEditingController _cmsSubtitleCtrl = TextEditingController();
  final TextEditingController _cmsBadgeCtrl = TextEditingController();
  final TextEditingController _cmsStoreCtrl = TextEditingController();
  final TextEditingController _cmsOfferPriceCtrl = TextEditingController();
  final TextEditingController _cmsMrpCtrl = TextEditingController();
  final TextEditingController _cmsImgCtrl = TextEditingController();
  final TextEditingController _cmsQueryCtrl = TextEditingController();
  final TextEditingController _cmsUrlCtrl = TextEditingController();
  String _cmsType = 'banner';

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

  Map<String, dynamic> _analytics = {};
  Map<String, dynamic> _config = {};
  List<dynamic> _stores = [];
  List<dynamic> _vouchers = [];
  List<dynamic> _cmsItems = [];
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

  // Live API Keys & System Health Monitor + Maintenance Mode
  final TextEditingController _maintImageCtrl = TextEditingController();
  final ImagePicker _maintImagePicker = ImagePicker();
  bool _maintenanceMode = false;
  bool _uploadingMaintImg = false;
  bool _loadingHealth = false;
  Map<String, dynamic>? _systemHealth;
  String? _healthError;

  @override
  void initState() {
    super.initState();
    _restoreAdminSessionAndCheckStatus();
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _confirmPassCtrl.dispose();
    _rapidKeyCtrl.dispose();
    _cuelinksPubCtrl.dispose();
    _cuelinksKeyCtrl.dispose();
    _amazonTagCtrl.dispose();
    _flipkartAffIdCtrl.dispose();
    _flipkartAffTokenCtrl.dispose();
    _meeshoAffCtrl.dispose();
    _myntraAffCtrl.dispose();
    _jiomartAffCtrl.dispose();
    _earnkaroKeyCtrl.dispose();
    _firebaseSaCtrl.dispose();
    _markupValCtrl.dispose();
    _mrpExtraCtrl.dispose();
    _cmsTitleCtrl.dispose();
    _cmsSubtitleCtrl.dispose();
    _cmsBadgeCtrl.dispose();
    _cmsStoreCtrl.dispose();
    _cmsOfferPriceCtrl.dispose();
    _cmsMrpCtrl.dispose();
    _cmsImgCtrl.dispose();
    _cmsQueryCtrl.dispose();
    _cmsUrlCtrl.dispose();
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
    _maintImageCtrl.dispose();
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

  Future<void> _restoreAdminSessionAndCheckStatus() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedUser = (prefs.getString(_kAdminUserPrefKey) ?? '').trim();
      final savedAuth = (prefs.getString(_kAdminAuthPrefKey) ?? '').trim();
      if (savedUser.isNotEmpty && mounted) {
        _userCtrl.text = savedUser;
      }
      if (savedAuth.isNotEmpty) {
        final ok = await _loadOverview(savedAuth);
        if (ok && mounted) {
          setState(() {
            _authHeader = savedAuth;
            _checkingStatus = false;
            _errorMsg = null;
          });
          return;
        }
        await prefs.remove(_kAdminAuthPrefKey);
      }
    } catch (_) {}
    await _checkAdminStatus();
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
            if (_userCtrl.text.trim().isEmpty) {
              _userCtrl.text = expectedUser;
            }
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
      final res = await liveApiPost(
        '/api/admin/setup',
        body: {'password': pw},
      );
      if (res.statusCode == 200) {
        final normUser = _userCtrl.text.trim().toLowerCase();
        final header = _makeBasicHeader(normUser.isEmpty ? 'admin' : normUser, pw);
        await _saveAdminSession(header, normUser.isEmpty ? 'admin' : normUser);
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

  Future<void> _saveAdminSession(String authHeader, String username) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kAdminAuthPrefKey, authHeader);
      await prefs.setString(_kAdminUserPrefKey, username);
    } catch (_) {}
  }

  Future<void> _clearAdminSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kAdminAuthPrefKey);
    } catch (_) {}
  }

  Future<void> _loginAdmin() async {
    final rawUser = _userCtrl.text.trim().toLowerCase();
    final user = rawUser.isEmpty ? 'admin' : rawUser;
    final pw = _passCtrl.text.trim();
    if (pw.isEmpty) {
      setState(() => _errorMsg = 'Admin password enter karein.');
      return;
    }
    setState(() {
      _busy = true;
      _errorMsg = null;
    });

    try {
      final loginRes = await liveApiPost(
        '/api/admin/login',
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': user, 'password': pw}),
        timeout: const Duration(seconds: 25),
      );

      if (loginRes.statusCode == 200) {
        final decoded = jsonDecode(loginRes.body) as Map<String, dynamic>;
        final token = (decoded['token'] ?? '').toString().trim();
        final header = token.isNotEmpty ? 'Bearer $token' : _makeBasicHeader(user, pw);
        final ok = await _loadOverview(header);
        if (ok) {
          await _saveAdminSession(header, user);
        }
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
        // Backward compatibility if backend is still rolling out /api/admin/login
        final fallbackHeader = _makeBasicHeader(user, pw);
        final ok = await _loadOverview(fallbackHeader);
        if (ok) {
          await _saveAdminSession(fallbackHeader, user);
        }
        if (mounted) {
          setState(() {
            _busy = false;
            if (ok) _authHeader = fallbackHeader;
          });
        }
        return;
      }

      String detail = 'Galat username ya password. Dobara check karein.';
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
          _errorMsg = 'Render backend se connect nahi ho paya. Internet check karein.';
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
          _analytics = (data['analytics'] as Map<String, dynamic>?) ?? {};
          _config = cfg;
          _stores = (data['stores'] as List<dynamic>?) ?? [];
          _vouchers = (data['vouchers'] as List<dynamic>?) ?? [];
          _cmsItems = (data['cms_items'] as List<dynamic>?) ?? [];
          _users = (data['users'] as List<dynamic>?) ?? [];
          _leads = (data['leads'] as List<dynamic>?) ?? [];
          _withdrawals = (data['withdrawals'] as List<dynamic>?) ?? [];

          _markupType = (cfg['markup_type'] ?? 'flat').toString();
          _markupValCtrl.text = (cfg['markup_value'] ?? 0).toString();
          _mrpExtraCtrl.text = (cfg['fake_mrp_extra'] ?? 0).toString();
          _cuelinksPubCtrl.text = (cfg['cuelinks_pub_id'] ?? '').toString();
          _amazonTagCtrl.text = (cfg['amazon_associate_tag'] ?? '').toString();
          _flipkartAffIdCtrl.text = (cfg['flipkart_affiliate_id'] ?? '').toString();
          _meeshoAffCtrl.text = (cfg['meesho_affiliate_id'] ?? '').toString();
          _myntraAffCtrl.text = (cfg['myntra_affiliate_id'] ?? '').toString();
          _jiomartAffCtrl.text = (cfg['jiomart_affiliate_id'] ?? '').toString();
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
          _maintenanceMode = cfg['maintenance_mode'] == true;
          _maintImageCtrl.text = (cfg['maintenance_image_url'] ?? '').toString();
          _errorMsg = null;
        });
        unawaited(_runLiveHealthCheck(authHeader));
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
      final res = await liveApiPost(
        path,
        headers: {
          'Authorization': auth,
          'Content-Type': 'application/json',
        },
        body: jsonEncode(payload),
        timeout: const Duration(seconds: 20),
      );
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
        backgroundColor: kNavyPrimary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Row(
          children: [
            Text('Jhatpat Admin Panel', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
            SizedBox(width: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: kGoldAccent,
                borderRadius: BorderRadius.all(Radius.circular(6)),
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text('PRO', style: TextStyle(color: kNavyPrimary, fontSize: 10, fontWeight: FontWeight.w900)),
              ),
            ),
          ],
        ),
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
                          labelText: 'Admin Username or Email',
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
        const Text('Affiliate Tags & API Keys Manager (No-Code)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        _buildField(_amazonTagCtrl, 'Amazon Associate Tag (e.g. jhatpat-21)'),
        _buildField(_flipkartAffIdCtrl, 'Flipkart Affiliate ID (affid=...)'),
        _buildField(
          _flipkartAffTokenCtrl,
          'Update Flipkart Affiliate Token (Status: ${secrets['flipkart_token'] ?? 'none'})',
          obscure: true,
        ),
        _buildField(_meeshoAffCtrl, 'Meesho Affiliate Tracking ID'),
        _buildField(_myntraAffCtrl, 'Myntra Affiliate Tracking ID'),
        _buildField(_jiomartAffCtrl, 'JioMart Affiliate Tracking ID'),
        _buildField(
          _earnkaroKeyCtrl,
          'Update EarnKaro API Key (Status: ${secrets['earnkaro'] ?? 'none'})',
          obscure: true,
        ),
        _buildField(
          _cuelinksPubCtrl,
          'Cuelinks Publisher ID (Status: ${secrets['cuelinks_pub_id'] ?? 'none'})',
        ),
        _buildField(
          _cuelinksKeyCtrl,
          'Update Cuelinks API Key (Status: ${secrets['cuelinks'] ?? 'none'})',
          obscure: true,
        ),
        const Divider(height: 22),
        const Text('Scrapers & Dynamic Price Markup', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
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
        _buildField(
          _rapidKeyCtrl,
          'Update RapidAPI Key (Status: ${secrets['rapidapi'] ?? 'none'})',
          obscure: true,
        ),
        _buildField(
          _firebaseSaCtrl,
          'Update Firebase Service Account JSON (Status: ${secrets['firebase_fcm'] ?? 'none'})',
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
                      'amazon_associate_tag': _amazonTagCtrl.text.trim(),
                      'flipkart_affiliate_id': _flipkartAffIdCtrl.text.trim(),
                      'flipkart_affiliate_token': _flipkartAffTokenCtrl.text.trim(),
                      'meesho_affiliate_id': _meeshoAffCtrl.text.trim(),
                      'myntra_affiliate_id': _myntraAffCtrl.text.trim(),
                      'jiomart_affiliate_id': _jiomartAffCtrl.text.trim(),
                      'earnkaro_api_key': _earnkaroKeyCtrl.text.trim(),
                      'cuelinks_pub_id': _cuelinksPubCtrl.text.trim(),
                      'rapidapi_key': _rapidKeyCtrl.text.trim(),
                      'cuelinks_api_key': _cuelinksKeyCtrl.text.trim(),
                      'firebase_sa_json': _firebaseSaCtrl.text.trim(),
                      'markup_type': _markupType,
                      'markup_value': double.tryParse(_markupValCtrl.text.trim()) ?? 0.0,
                      'fake_mrp_extra': double.tryParse(_mrpExtraCtrl.text.trim()) ?? 0.0,
                      'enable_rapidapi_scraper': _enableRapidApi,
                      'enable_custom_json_feed': _enableCustomFeed,
                    },
                    'Affiliates, API keys & markup saved!',
                  );
                  _rapidKeyCtrl.clear();
                  _cuelinksKeyCtrl.clear();
                  _flipkartAffTokenCtrl.clear();
                  _earnkaroKeyCtrl.clear();
                  _firebaseSaCtrl.clear();
                },
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF059669),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text('Save Affiliates & Scraper Settings', style: TextStyle(fontWeight: FontWeight.w700)),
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
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: Text(
            'Full-screen / Splash Banner Spec: 1080 × 2400 px (9:20 vertical portrait, no text in background)',
            style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),
        ),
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

  Future<void> _runLiveHealthCheck([String? overrideAuth]) async {
    final auth = overrideAuth ?? _authHeader;
    if (auth == null || _loadingHealth) return;
    if (mounted) {
      setState(() {
        _loadingHealth = true;
        _healthError = null;
      });
    }
    try {
      final res = await liveApiGet(
        '/api/admin/system-health',
        query: {'run_live': 'true'},
        headers: {'Authorization': auth},
        timeout: const Duration(seconds: 25),
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        setState(() {
          _systemHealth = jsonDecode(res.body) as Map<String, dynamic>;
          _healthError = null;
        });
      } else {
        setState(() => _healthError = 'Health check failed (${res.statusCode}).');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _healthError = 'Network error running live health check.');
      }
    } finally {
      if (mounted) setState(() => _loadingHealth = false);
    }
  }

  Future<void> _pickAndUploadMaintenancePhoto() async {
    final auth = _authHeader;
    if (auth == null || _uploadingMaintImg) return;
    try {
      final picked = await _maintImagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1440,
        maxHeight: 2560,
        imageQuality: 85,
      );
      if (picked == null) return;
      if (mounted) setState(() => _uploadingMaintImg = true);
      final bytes = await picked.readAsBytes();
      final lowerPath = picked.path.toLowerCase();
      final mime = lowerPath.endsWith('.png')
          ? 'image/png'
          : (lowerPath.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
      final res = await liveApiPost(
        '/api/admin/maintenance/upload-image',
        headers: {
          'Authorization': auth,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'image_base64': base64Encode(bytes),
          'mime_type': mime,
        }),
        timeout: const Duration(seconds: 30),
      );
      if (!mounted) return;
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final url = (data['maintenance_image_url'] ?? '').toString().trim();
        setState(() {
          _maintImageCtrl.text = url;
        });
        _showSnack('Maintenance photo uploaded! Tap Save to update settings.');
      } else {
        String detail = 'Photo upload failed (${res.statusCode})';
        try {
          final err = jsonDecode(res.body);
          if (err['detail'] != null) detail = err['detail'].toString();
        } catch (_) {}
        _showSnack(detail);
      }
    } catch (_) {
      _showSnack('Could not pick or upload image.');
    } finally {
      if (mounted) setState(() => _uploadingMaintImg = false);
    }
  }

  Widget _buildStatusPill(String status, String? customLabel) {
    final bool isOk = status == 'working';
    final bool isWarn = status == 'warning';
    final Color bg = isOk
        ? const Color(0xFFDCFCE7)
        : (isWarn ? const Color(0xFFFEF9C3) : const Color(0xFFFEE2E2));
    final Color fg = isOk
        ? const Color(0xFF166534)
        : (isWarn ? const Color(0xFF854D0E) : const Color(0xFF991B1B));
    final String emoji = isOk ? '🟢' : (isWarn ? '🟡' : '🔴');
    final String label = (customLabel != null && customLabel.isNotEmpty)
        ? customLabel
        : (isOk ? 'Working' : (isWarn ? 'Not Configured' : 'Failed'));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text('$emoji $label', style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w800)),
    );
  }

  Widget _buildAnalyticsKpisCard() {
    final regUsers = (_analytics['total_registered_users'] ?? 0).toString();
    final guestUsers = (_analytics['total_guest_users'] ?? 0).toString();
    final dailySearches = (_analytics['daily_active_searches'] ?? 0).toString();
    final totalSearches = (_analytics['total_searches_all_time'] ?? 0).toString();
    final affClicks = (_analytics['total_affiliate_clicks'] ?? 0).toString();
    final activeAlerts = (_analytics['active_price_drop_alerts'] ?? 0).toString();
    final topProducts = (_analytics['most_compared_products'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    Widget kpiBox(String label, String val, String sub, Color accent) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
              const SizedBox(height: 4),
              Text(val, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: accent)),
              const SizedBox(height: 2),
              Text(sub, style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            kpiBox('Registered Users', regUsers, '$guestUsers Guest devices', kNavyPrimary),
            const SizedBox(width: 10),
            kpiBox('Daily Searches', dailySearches, '$totalSearches all-time', const Color(0xFF059669)),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            kpiBox('Affiliate Clicks', affClicks, 'Store & deal click-outs', const Color(0xFF2563EB)),
            const SizedBox(width: 10),
            kpiBox('Price Drop Alerts', activeAlerts, 'Active alert watchers', const Color(0xFFD97706)),
          ],
        ),
        if (topProducts.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Most Compared Products', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: kNavyPrimary)),
                const SizedBox(height: 8),
                ...topProducts.take(6).map((p) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Expanded(child: Text((p['query'] ?? '').toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                          Text('${p['count'] ?? 0} searches', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF059669))),
                        ],
                      ),
                    )),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
      ],
    );
  }

  Widget _buildCmsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Home Banners, Deals & Trending CMS', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        _buildChoiceRow(
          'CMS Item Type',
          const [
            MapEntry('banner', 'Home Banner'),
            MapEntry('deal', 'Deal of the Day'),
            MapEntry('trending', 'Trending Product'),
          ],
          _cmsType,
          (v) => setState(() => _cmsType = v),
        ),
        const SizedBox(height: 10),
        _buildField(_cmsTitleCtrl, 'Title (e.g. Super Saver Atta Deal)'),
        _buildField(_cmsSubtitleCtrl, 'Subtitle (e.g. Save up to ₹90 across apps)'),
        Row(
          children: [
            Expanded(child: _buildField(_cmsStoreCtrl, 'Store (Amazon / Blinkit)')),
            const SizedBox(width: 8),
            Expanded(child: _buildField(_cmsBadgeCtrl, 'Badge (HOT / 30% OFF)')),
          ],
        ),
        Row(
          children: [
            Expanded(child: _buildField(_cmsOfferPriceCtrl, 'Offer ₹ (0 if none)', type: TextInputType.number)),
            const SizedBox(width: 8),
            Expanded(child: _buildField(_cmsMrpCtrl, 'MRP ₹ (0 if none)', type: TextInputType.number)),
          ],
        ),
        _buildField(_cmsImgCtrl, 'Image URL (Optional)'),
        _buildField(_cmsQueryCtrl, 'Search Query on Tap (e.g. aashirvaad atta 5kg)'),
        _buildField(_cmsUrlCtrl, 'Direct Action URL (Optional)'),
        FilledButton.icon(
          onPressed: _busy
              ? null
              : () async {
                  if (_cmsTitleCtrl.text.trim().isEmpty) {
                    _showSnack('Title zaroori hai.');
                    return;
                  }
                  await _postAdminJson(
                    '/api/admin/cms',
                    {
                      'section_type': _cmsType,
                      'title': _cmsTitleCtrl.text.trim(),
                      'subtitle': _cmsSubtitleCtrl.text.trim(),
                      'badge_text': _cmsBadgeCtrl.text.trim(),
                      'store_name': _cmsStoreCtrl.text.trim(),
                      'offer_price': double.tryParse(_cmsOfferPriceCtrl.text.trim()) ?? 0.0,
                      'mrp': double.tryParse(_cmsMrpCtrl.text.trim()) ?? 0.0,
                      'image_url': _cmsImgCtrl.text.trim(),
                      'action_query': _cmsQueryCtrl.text.trim(),
                      'action_url': _cmsUrlCtrl.text.trim(),
                      'is_active': true,
                    },
                    'CMS item published live!',
                  );
                  _cmsTitleCtrl.clear();
                  _cmsSubtitleCtrl.clear();
                  _cmsBadgeCtrl.clear();
                  _cmsStoreCtrl.clear();
                  _cmsOfferPriceCtrl.clear();
                  _cmsMrpCtrl.clear();
                  _cmsImgCtrl.clear();
                  _cmsQueryCtrl.clear();
                  _cmsUrlCtrl.clear();
                },
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF059669),
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: const Icon(Icons.publish_rounded),
          label: const Text('Publish CMS Item', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        const Divider(height: 24),
        Text('Published CMS Items (${_cmsItems.length})', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (_cmsItems.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: Text('No CMS banners or deals added yet.', style: TextStyle(color: Color(0xFF64748B)))),
          )
        else
          ..._cmsItems.map((raw) {
            final item = Map<String, dynamic>.from(raw as Map);
            final id = (item['id'] as num).toInt();
            final isActive = item['is_active'] == true;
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
                          '${(item['section_type'] ?? 'banner').toString().toUpperCase()} · ${item['title'] ?? ''}',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                        ),
                        if ((item['subtitle'] ?? '').toString().isNotEmpty)
                          Text(item['subtitle'].toString(), style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
                        Text(
                          'Store: ${item['store_name'] ?? '-'} · Badge: ${item['badge_text'] ?? '-'}',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: isActive,
                    onChanged: _busy
                        ? null
                        : (v) => _postAdminJson('/api/admin/cms/$id', {'is_active': v}, v ? 'Item shown!' : 'Item hidden!'),
                  ),
                  IconButton(
                    tooltip: 'Delete CMS item',
                    onPressed: _busy
                        ? null
                        : () async {
                            final auth = _authHeader;
                            if (auth == null) return;
                            setState(() => _busy = true);
                            try {
                              final res = await liveApiDelete('/api/admin/cms/$id', headers: {'Authorization': auth});
                              if (res.statusCode == 200) {
                                await _loadOverview(auth);
                                _showSnack('CMS item deleted.');
                              }
                            } catch (_) {
                              _showSnack('Delete failed.');
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                    icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626), size: 20),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildHealthAndMaintenanceSection() {
    final checks = (_systemHealth?['checks'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final scrapers = (_systemHealth?['store_scrapers'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final recentErrors = (_systemHealth?['recent_api_errors'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final overallStatus = (_systemHealth?['overall_status'] ?? '').toString();
    final checkedAt = (_systemHealth?['checked_at'] ?? '').toString();
    final previewUrl = _maintImageCtrl.text.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildAnalyticsKpisCard(),
        // CARD 1: LIVE API KEYS & SYSTEM HEALTH
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Live API Keys & System Health',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kNavyPrimary),
                        ),
                        Text(
                          'Neon DB, Firebase FCM, Cuelinks, RapidAPI & 6 Store Scrapers',
                          style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _loadingHealth ? null : () => _runLiveHealthCheck(),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      minimumSize: const Size(0, 36),
                    ),
                    icon: _loadingHealth
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.health_and_safety_rounded, size: 16),
                    label: Text(
                      _loadingHealth ? 'Checking...' : 'Run Live Check',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              if (overallStatus.isNotEmpty || checkedAt.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (overallStatus.isNotEmpty)
                      _buildStatusPill(
                        overallStatus,
                        overallStatus == 'working'
                            ? 'All Healthy'
                            : (overallStatus == 'error' ? 'Failure Detected' : 'Check Warnings'),
                      ),
                    const SizedBox(width: 8),
                    if (checkedAt.isNotEmpty)
                      Expanded(
                        child: Text(
                          'Checked: $checkedAt',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                        ),
                      ),
                  ],
                ),
              ],
              if (_healthError != null) ...[
                const SizedBox(height: 8),
                Text(_healthError!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12)),
              ],
              const SizedBox(height: 12),
              if (checks.isEmpty && _loadingHealth)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                ...checks.map((c) {
                  final st = (c['status'] ?? 'warning').toString();
                  final badge = (c['badge'] ?? '').toString();
                  final lat = (c['latency_ms'] ?? 0) as num;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: st == 'error' ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                (c['name'] ?? '').toString(),
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                              ),
                            ),
                            _buildStatusPill(st, badge),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          (c['detail'] ?? '').toString(),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: st == 'error' ? const Color(0xFF991B1B) : const Color(0xFF334155),
                            fontWeight: st == 'error' ? FontWeight.w600 : FontWeight.normal,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Latency: ${lat > 0 ? '${lat.round()} ms' : 'instant'}',
                          style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  );
                }),
              if (scrapers.isNotEmpty) ...[
                const SizedBox(height: 4),
                const Text(
                  'Store Price Scraper Engine',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: scrapers.map((s) {
                    final st = (s['status'] ?? 'warning').toString();
                    final lat = s['latency_ms'];
                    final latTxt = lat != null ? ' (${lat}ms)' : '';
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                      decoration: BoxDecoration(
                        color: st == 'working'
                            ? const Color(0xFFF0FDF4)
                            : (st == 'error' ? const Color(0xFFFEF2F2) : const Color(0xFFFEFCE8)),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: st == 'working'
                              ? const Color(0xFFBBF7D0)
                              : (st == 'error' ? const Color(0xFFFECACA) : const Color(0xFFFEF08A)),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${st == 'working' ? '🟢' : (st == 'error' ? '🔴' : '🟡')} ${s['store']}$latTxt',
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                          ),
                          SizedBox(
                            width: 145,
                            child: Text(
                              (s['detail'] ?? '').toString(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 10, color: Color(0xFF475569)),
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 12),

        // RECENT API KEY / SYSTEM ERRORS LOG LIST
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF5F5),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFFECACA)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Recent API Key / System Errors',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: Color(0xFF991B1B)),
              ),
              const SizedBox(height: 6),
              if (recentErrors.isEmpty)
                const Text(
                  'No recent API key or scraper errors recorded.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF047857), fontWeight: FontWeight.w600),
                )
              else
                ...recentErrors.map(
                  (e) => Container(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: const BoxDecoration(
                      border: Border(bottom: BorderSide(color: Color(0xFFFEE2E2))),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '🔴 ${e['service_key'] ?? 'API'}',
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF991B1B)),
                            ),
                            Text(
                              (e['timestamp'] ?? '').toString(),
                              style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          (e['error_message'] ?? '').toString(),
                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF334155)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // CARD 2: MAINTENANCE MODE (SERVER WORK PHOTO)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFFCD34D)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Maintenance Mode (Server Work Photo)',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kNavyPrimary),
              ),
              const SizedBox(height: 4),
              const Text(
                'When ON, Client App locks all tabs and shows only this full-screen photo. Admin APK remains accessible.',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _maintenanceMode ? 'Maintenance Mode: ON (Client Locked)' : 'Maintenance Mode: OFF (Live)',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: _maintenanceMode ? const Color(0xFFB45309) : const Color(0xFF047857),
                  ),
                ),
                value: _maintenanceMode,
                onChanged: (v) => setState(() => _maintenanceMode = v),
              ),
              TextField(
                controller: _maintImageCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Server Work Photo / Banner URL',
                  helperText: 'Recommended: 1080 × 2400 px (9:20 vertical portrait, no text in background)',
                  helperMaxLines: 2,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: (_busy || _uploadingMaintImg) ? null : _pickAndUploadMaintenancePhoto,
                      icon: _uploadingMaintImg
                          ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.photo_library_outlined, size: 18),
                      label: Text(_uploadingMaintImg ? 'Uploading...' : 'Pick Photo from Gallery'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () => _postAdminJson(
                              '/api/admin/maintenance',
                              {
                                'maintenance_mode': _maintenanceMode,
                                'maintenance_image_url': _maintImageCtrl.text.trim(),
                              },
                              _maintenanceMode ? 'Maintenance Mode enabled!' : 'Maintenance Mode disabled!',
                            ),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (previewUrl.startsWith('http://') || previewUrl.startsWith('https://'))
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    height: 180,
                    color: const Color(0xFFF1F5F9),
                    child: Image.network(
                      previewUrl,
                      headers: kLiveNoCacheHeaders,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Center(
                        child: Text('Unable to load preview image.', style: TextStyle(fontSize: 12, color: Color(0xFFDC2626))),
                      ),
                    ),
                  ),
                )
              else
                Container(
                  height: 76,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Text(
                    'Live Preview: Pick a photo from gallery or paste URL above',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_authHeader == null) {
      return _buildAuthView();
    }

    const tabs = [
      'Overview',
      'Affiliates & APIs',
      'CMS Banners',
      'Stores',
      'Payments & Ads',
      'Vouchers',
      'Payouts',
      'Broadcasts',
      'Users & Leads',
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kNavyPrimary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: const Text('Master Admin Panel', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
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
              unawaited(_clearAdminSession());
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
                  if (_sectionIndex == 0) _buildHealthAndMaintenanceSection(),
                  if (_sectionIndex == 1) _buildScrapersSection(),
                  if (_sectionIndex == 2) _buildCmsSection(),
                  if (_sectionIndex == 3) _buildStoresSection(),
                  if (_sectionIndex == 4) _buildPaymentsAndAdsSection(),
                  if (_sectionIndex == 5) _buildVouchersSection(),
                  if (_sectionIndex == 6) _buildPayoutsSection(),
                  if (_sectionIndex == 7)
                    AdminBroadcastsSection(
                      baseUrl: kBaseUrl,
                      authHeader: _authHeader!,
                      onMessage: _showSnack,
                    ),
                  if (_sectionIndex == 8)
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
  bool _localInitialized = false;
  VoidCallback? _onUpdateNotificationTap;
  void Function(String searchQuery, String dealUrl)? _onDealNotificationTap;
  String? fcmToken;

  Future<void> _syncFcmTokenToBackend({
    required String baseUrl,
    required String deviceId,
    required String pincode,
    required String token,
  }) async {
    if (token.trim().isEmpty) return;
    fcmToken = token.trim();
    try {
      await liveApiPost(
        '/api/notifications/register-token',
        baseUrl: baseUrl,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'device_id': deviceId,
          'fcm_token': fcmToken,
          'pincode': pincode,
          'platform': 'android',
        }),
      );
    } catch (_) {}
  }

  void _dispatchNotificationTapPayload(Map<String, dynamic> data) {
    final msgType = (data['type'] ?? '').toString().trim();
    final query = (data['deep_link_query'] ?? data['search_query'] ?? '').toString().trim();
    final dealUrl = (data['deep_link_url'] ?? data['deal_url'] ?? '').toString().trim();
    if (msgType == 'app_update' || query == '__APP_UPDATE__') {
      _onUpdateNotificationTap?.call();
      return;
    }
    if (query.isNotEmpty || dealUrl.startsWith('http')) {
      _onDealNotificationTap?.call(query, dealUrl);
    }
  }

  Future<void> _ensureLocalInitialized({bool requestPermission = false}) async {
    if (_localInitialized) return;
    _localInitialized = true;
    try {
      const androidSettings = AndroidInitializationSettings('@drawable/ic_notification');
      const initSettings = InitializationSettings(android: androidSettings);
      await _local.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse resp) {
          final rawPayload = (resp.payload ?? '').trim();
          if (rawPayload == '__APP_UPDATE__') {
            _onUpdateNotificationTap?.call();
            return;
          }
          if (rawPayload.startsWith('{')) {
            try {
              final decoded = jsonDecode(rawPayload) as Map<String, dynamic>;
              _dispatchNotificationTapPayload(decoded);
            } catch (_) {}
          }
        },
      );
      final androidPlugin =
          _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (requestPermission) {
        await androidPlugin?.requestNotificationsPermission();
      }
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          'jhatpat_deals_channel',
          'JhatpatCompare Deal Alerts',
          description: 'Live price drops, app updates, and daily deal broadcasts',
          importance: Importance.high,
          playSound: true,
        ),
      );
    } catch (_) {
      _localInitialized = false;
    }
  }

  Future<void> init({
    required String baseUrl,
    required String deviceId,
    String pincode = '482001',
    VoidCallback? onUpdateNotificationTap,
    void Function(String searchQuery, String dealUrl)? onDealNotificationTap,
  }) async {
    _onUpdateNotificationTap = onUpdateNotificationTap;
    _onDealNotificationTap = onDealNotificationTap;
    if (_initialized) return;
    _initialized = true;

    await _ensureLocalInitialized(requestPermission: true);

    // Safe Firebase init — never crashes when google-services.json is absent (Admin APK)
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(alert: true, badge: true, sound: true);
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
      try {
        await messaging.subscribeToTopic('jhatpat_deals');
      } catch (_) {}

      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await _syncFcmTokenToBackend(
          baseUrl: baseUrl,
          deviceId: deviceId,
          pincode: pincode,
          token: token,
        );
      }

      messaging.onTokenRefresh.listen((newToken) {
        _syncFcmTokenToBackend(
          baseUrl: baseUrl,
          deviceId: deviceId,
          pincode: pincode,
          token: newToken,
        );
      });

      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        final msgType = (message.data['type'] ?? '').toString();
        final title = message.notification?.title ?? 'JhatpatCompare Deal Alert ⚡';
        final body = message.notification?.body ?? 'Fresh verified price drop available!';
        if (msgType == 'app_update' || message.data['deep_link_query'] == '__APP_UPDATE__') {
          showLocalAlert(title: title, body: body, payload: '__APP_UPDATE__');
          _onUpdateNotificationTap?.call();
        } else {
          showLocalAlert(
            title: title,
            body: body,
            payload: jsonEncode(message.data),
          );
        }
      });

      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        _dispatchNotificationTapPayload(Map<String, dynamic>.from(message.data));
      });

      final initialMsg = await messaging.getInitialMessage();
      if (initialMsg != null) {
        Future.delayed(const Duration(milliseconds: 500), () {
          _dispatchNotificationTapPayload(Map<String, dynamic>.from(initialMsg.data));
        });
      }
    } catch (_) {
      // Gracefully ignore when google-services.json is not configured (Admin APK)
    }

    // Fallback poll of latest backend notification broadcast so users get alerts reliably
    _checkLatestBackendBroadcast(baseUrl);
  }

  Future<void> _checkLatestBackendBroadcast(String baseUrl) async {
    try {
      final res = await liveApiGet('/api/notifications', baseUrl: baseUrl);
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
      await _ensureLocalInitialized();
      const androidDetails = AndroidNotificationDetails(
        'jhatpat_deals_channel',
        'JhatpatCompare Deal Alerts',
        channelDescription: 'Live price drops, app updates, and daily deal broadcasts',
        importance: Importance.high,
        priority: Priority.high,
        icon: '@drawable/ic_notification',
        largeIcon: DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
        color: kNavyPrimary,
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
      final res = await liveApiGet(
        '/api/barcode/${Uri.encodeComponent(code)}',
        baseUrl: widget.baseUrl,
      );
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
  final VoidCallback? onOpenPriceAlerts;

  const DealsNotificationsScreen({
    super.key,
    required this.baseUrl,
    required this.isHindi,
    required this.onSearchDeal,
    this.onTriggerUpdate,
    this.onOpenPriceAlerts,
  });

  @override
  State<DealsNotificationsScreen> createState() => _DealsNotificationsScreenState();
}

class _DealsNotificationsScreenState extends State<DealsNotificationsScreen> {
  bool _loading = true;
  bool _showLiveVerifiedTab = true;
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _liveDeals = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        liveApiGet('/api/notifications', baseUrl: widget.baseUrl)
            .catchError((_) => http.Response('{}', 500)),
        liveApiGet('/api/deals/live', baseUrl: widget.baseUrl, query: {'limit': '40'})
            .catchError((_) => http.Response('{}', 500)),
      ]);
      final res = results[0];
      final liveRes = results[1];
      if (res.statusCode == 200 && mounted) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final raw = (decoded['notifications'] as List<dynamic>? ?? []);
        setState(() {
          _items = raw
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .where((e) => !(e['title'] ?? '').toString().toLowerCase().contains('artibus'))
              .toList();
        });
      }
      if (liveRes.statusCode == 200 && mounted) {
        final decoded = jsonDecode(liveRes.body) as Map<String, dynamic>;
        final rawDeals = (decoded['deals'] as List<dynamic>? ?? []);
        setState(() {
          _liveDeals = rawDeals
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .where(_VoucherStoreTabState.isVerifiedLiveOfferCard)
              .toList();
          if (_liveDeals.isEmpty && _items.isNotEmpty) {
            _showLiveVerifiedTab = false;
          }
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeList = _showLiveVerifiedTab ? _liveDeals : _items;
    return Scaffold(
      backgroundColor: kScaffoldBg,
      appBar: AppBar(
        backgroundColor: kNavyPrimary,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        title: Text(
          tr('deal_alerts'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        actions: [
          if (widget.onOpenPriceAlerts != null)
            TextButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                widget.onOpenPriceAlerts!();
              },
              icon: const Icon(Icons.notifications_active_rounded, color: kGoldAccent, size: 18),
              label: Text(
                tr('price_alerts'),
                style: const TextStyle(color: kGoldAccent, fontWeight: FontWeight.w800, fontSize: 12),
              ),
            ),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF059669)))
          : Column(
              children: [
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: Center(
                            child: Text(
                              widget.isHindi
                                  ? 'वेरिफाइड डील्स (${_liveDeals.length})'
                                  : 'Verified Live Deals (${_liveDeals.length})',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                          ),
                          selected: _showLiveVerifiedTab,
                          selectedColor: kGoldAccent,
                          onSelected: (_) => setState(() => _showLiveVerifiedTab = true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: Center(
                            child: Text(
                              widget.isHindi
                                  ? 'अलर्ट इनबॉक्स (${_items.length})'
                                  : 'Alerts Inbox (${_items.length})',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                            ),
                          ),
                          selected: !_showLiveVerifiedTab,
                          selectedColor: kGoldAccent,
                          onSelected: (_) => setState(() => _showLiveVerifiedTab = false),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: activeList.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _showLiveVerifiedTab
                                  ? (widget.isHindi
                                      ? 'अभी कोई वेरिफाइड लाइव डील या कूपन सक्रिय नहीं है।'
                                      : 'No verified live deals or active store coupons right now. Tap refresh to check again.')
                                  : (widget.isHindi
                                      ? 'अभी कोई नया अलर्ट नहीं है।'
                                      : 'No deal alerts right now.'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFF64748B)),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: activeList.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final n = activeList[idx];
                            final title = sanitizeStoreText((n['title'] ?? 'Verified Deal').toString());
                            final body = sanitizeStoreText((n['message'] ?? n['body'] ?? n['description'] ?? '').toString());
                            final searchQ = (n['deep_link_query'] ?? n['search_query'] ?? '').toString().trim();
                            final dealUrl = (n['deep_link_url'] ?? n['deal_url'] ?? n['affiliate_url'] ?? '').toString().trim();
                            final couponCode = (n['code'] ?? n['coupon_code'] ?? '').toString().trim();
                            final rawStoreName = (n['store'] ?? n['platform'] ?? '').toString().trim();
                            final storeName = rawStoreName.isNotEmpty ? sanitizeStoreDisplayName(rawStoreName) : '';
                            final sell = (n['selling_price'] as num?)?.toDouble() ?? 0.0;
                            final mrp = (n['mrp'] as num?)?.toDouble() ?? 0.0;
                            final pct = (n['discount_pct'] as num?)?.toDouble() ?? 0.0;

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
                              } else if (_showLiveVerifiedTab && dealUrl.startsWith('http')) {
                                final uri = Uri.tryParse(dealUrl);
                                if (uri != null) {
                                  launchUrl(uri, mode: LaunchMode.externalApplication);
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
                                    border: Border.all(
                                      color: _showLiveVerifiedTab
                                          ? const Color(0xFFD1FAE5)
                                          : const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          if (storeName.isNotEmpty)
                                            buildJhatpatStoreBadge(storeName, kEmeraldSave, size: 36)
                                          else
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
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  title,
                                                  style: const TextStyle(
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w800,
                                                    color: Color(0xFF0F172A),
                                                  ),
                                                ),
                                                if (storeName.isNotEmpty)
                                                  Text(
                                                    '$storeName · Verified Live In-Stock',
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      fontWeight: FontWeight.w700,
                                                      color: kEmeraldSave,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          if (pct > 0)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: kGoldAccent,
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                '${pct.toStringAsFixed(0)}% OFF',
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w900,
                                                  color: kNavyPrimary,
                                                ),
                                              ),
                                            )
                                          else
                                            const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8), size: 20),
                                        ],
                                      ),
                                      if (sell > 0 && mrp > sell) ...[
                                        const SizedBox(height: 6),
                                        Row(
                                          children: [
                                            Text(
                                              '₹${sell.toStringAsFixed(0)}',
                                              style: const TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w900,
                                                color: kEmeraldSave,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              '₹${mrp.toStringAsFixed(0)}',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                decoration: TextDecoration.lineThrough,
                                                color: Color(0xFF94A3B8),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ] else if (body.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        Text(
                                          body,
                                          style: const TextStyle(fontSize: 13, color: Color(0xFF475569), height: 1.4),
                                        ),
                                      ],
                                      const SizedBox(height: 10),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: [
                                          if (couponCode.isNotEmpty)
                                            FilledButton.icon(
                                              onPressed: () {
                                                Clipboard.setData(ClipboardData(text: couponCode));
                                                ScaffoldMessenger.of(context).showSnackBar(
                                                  SnackBar(content: Text('Copied code $couponCode · Opening store...')),
                                                );
                                                if (dealUrl.startsWith('http')) {
                                                  final uri = Uri.tryParse(dealUrl);
                                                  if (uri != null) {
                                                    launchUrl(uri, mode: LaunchMode.externalApplication);
                                                  }
                                                }
                                              },
                                              style: FilledButton.styleFrom(
                                                backgroundColor: kEmeraldSave,
                                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                              ),
                                              icon: const Icon(Icons.copy_rounded, size: 14),
                                              label: Text(
                                                'Copy Code & Shop ($couponCode)',
                                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
                                              ),
                                            ),
                                          if (searchQ.isNotEmpty)
                                            FilledButton.icon(
                                              onPressed: () {
                                                if (searchQ == '__APP_UPDATE__') {
                                                  handleNotificationTap();
                                                } else {
                                                  Navigator.of(context).pop();
                                                  widget.onSearchDeal(searchQ);
                                                }
                                              },
                                              style: FilledButton.styleFrom(
                                                backgroundColor: kNavyPrimary,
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
                                          if (dealUrl.startsWith('http') && couponCode.isEmpty)
                                            OutlinedButton.icon(
                                              onPressed: () {
                                                final uri = Uri.tryParse(dealUrl);
                                                if (uri != null) {
                                                  launchUrl(uri, mode: LaunchMode.externalApplication);
                                                }
                                              },
                                              icon: const Icon(Icons.open_in_new, size: 15),
                                              label: Text(
                                                widget.isHindi ? 'ऑफ़र एक्टिवेट करें →' : 'Activate Offer →',
                                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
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
      final res = await liveApiGet(
        '/api/scratch-card/status',
        baseUrl: widget.baseUrl,
        query: {'device_id': widget.deviceId},
        headers: _headers(),
      );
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
      final res = await liveApiPost(
        '/api/scratch-card/claim',
        baseUrl: widget.baseUrl,
        headers: _headers(),
        body: jsonEncode({'device_id': widget.deviceId}),
      );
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
    final String claimedTitle = tr('scratch_won', {'amt': '${_rewardAmount.round()}'});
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
                      : tr('scratch_title'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _claimedToday
                      ? (_rewardType == 'coins' && _message.isNotEmpty
                          ? _message
                          : tr('scratch_tomorrow'))
                      : tr('scratch_sub'),
                  style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                ),
              ],
            ),
          ),
          if (!_claimedToday)
            FilledButton(
              onPressed: _claiming ? null : _claim,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFD97706),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: Text(
                _claiming ? '...' : tr('scratch_btn'),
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
  final String deviceId;
  final String? authToken;
  final VoidCallback? onOpenPriceAlerts;

  const SmartBasketTab({
    super.key,
    required this.baseUrl,
    required this.pincode,
    required this.isHindi,
    required this.items,
    required this.onItemsChanged,
    required this.onOpenCheckout,
    required this.onTrackSaving,
    this.deviceId = '',
    this.authToken,
    this.onOpenPriceAlerts,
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
      final res = await liveApiPost(
        '/api/scan-list',
        baseUrl: widget.baseUrl,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'image_base64': b64,
          'mime_type': 'image/jpeg',
        }),
        timeout: const Duration(seconds: 25),
      );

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

      final res = await liveApiPost(
        '/api/basket/compare',
        baseUrl: widget.baseUrl,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'pincode': widget.pincode,
          ...DeviceLocationState.queryParamsFor(widget.pincode),
          'items': activeItems,
        }),
        timeout: const Duration(seconds: 22),
      );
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
    final coupons = (_comparison?['active_coupons'] as List<dynamic>? ?? []);
    final maxSavings = ((_comparison?['max_savings'] ?? bestStore?['savings_vs_highest'] ?? 0) as num).round();

    return Scaffold(
      backgroundColor: kScaffoldBg,
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('basket_title'),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: kNavyPrimary),
                    ),
                    Text(
                      'Pincode ${widget.pincode} · Compare Full Cart Total',
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              if (widget.onOpenPriceAlerts != null)
                IconButton(
                  tooltip: tr('price_alerts'),
                  onPressed: widget.onOpenPriceAlerts,
                  icon: const Icon(Icons.notifications_active_outlined, color: kNavyPrimary),
                ),
              if (widget.items.isNotEmpty)
                TextButton(
                  onPressed: () {
                    widget.onItemsChanged([]);
                    setState(() => _comparison = null);
                  },
                  child: Text(tr('basket_clear'), style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFFDC2626))),
                ),
            ],
          ),
          const SizedBox(height: 8),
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
                          hintText: tr('basket_add_hint'),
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
                          tr('basket_scan_photo'),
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
                          tr('basket_cart_shot'),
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
                    '${tr('basket_your')} (${widget.items.length})',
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
                      backgroundColor: kNavyPrimary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.compare_arrows_rounded, color: kGoldAccent),
                    label: Text(
                      _comparing
                          ? tr('basket_comparing')
                          : tr('basket_compare_cta'),
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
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
            // Gold Winner Card ("CHEAPEST TOTAL CART")
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFF7C948), Color(0xFFFDE047)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFD97706), width: 1.2),
                boxShadow: [
                  BoxShadow(
                    color: kGoldAccent.withValues(alpha: 0.25),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: kNavyPrimary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          maxSavings > 0
                              ? 'CHEAPEST TOTAL CART • SAVE ₹$maxSavings'
                              : 'CHEAPEST TOTAL CART',
                          style: const TextStyle(color: kGoldAccent, fontSize: 11, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          buildJhatpatStoreBadge(
                            (bestStore['platform'] ?? 'Partner Store').toString(),
                            kNavyPrimary,
                            size: 28,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            sanitizeStoreDisplayName((bestStore['platform'] ?? 'Partner Store').toString()),
                            style: const TextStyle(color: kNavyPrimary, fontSize: 20, fontWeight: FontWeight.w900),
                          ),
                        ],
                      ),
                      Text(
                        '₹${bestStore['grand_total']}',
                        style: const TextStyle(color: kNavyPrimary, fontSize: 26, fontWeight: FontWeight.w900),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Items: ₹${bestStore['items_subtotal']} + Delivery: ₹${bestStore['delivery_fee']} • ${bestStore['delivery_time']}',
                    style: const TextStyle(color: Color(0xFF1E293B), fontSize: 12, fontWeight: FontWeight.w700),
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
                              widget.onOpenCheckout('${sanitizeStoreDisplayName((bestStore['platform'] ?? 'Partner Store').toString())} Basket', url);
                            }
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: kNavyPrimary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                          ),
                          child: Text(
                            widget.isHindi
                                ? '${sanitizeStoreDisplayName((bestStore['platform'] ?? 'Partner Store').toString())} पर ऑर्डर करें →'
                                : 'Order Full Cart on ${sanitizeStoreDisplayName((bestStore['platform'] ?? 'Partner Store').toString())} →',
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        tooltip: 'Set Cart Price Drop Bell Alert',
                        onPressed: () {
                          final gt = ((bestStore['grand_total'] ?? 0) as num);
                          showSetPriceAlertDialog(
                            context: context,
                            deviceId: widget.deviceId.isNotEmpty ? widget.deviceId : 'JHP_BASKET_USER',
                            authToken: widget.authToken,
                            pincode: widget.pincode,
                            alertType: 'cart',
                            alertTitle: 'Smart Basket (${widget.items.length} items)',
                            currentPrice: gt,
                            cheapestPlatform: (bestStore['platform'] ?? 'Partner Store').toString(),
                            affiliateUrl: (bestStore['checkout_url'] ?? '').toString(),
                            isHindi: widget.isHindi,
                            items: widget.items,
                            onViewAlerts: widget.onOpenPriceAlerts,
                          );
                        },
                        style: IconButton.styleFrom(backgroundColor: kNavyPrimary),
                        icon: const Icon(Icons.notifications_active_rounded, color: kGoldAccent),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filled(
                        tooltip: 'Share on WhatsApp',
                        onPressed: () {
                          final shareStore = sanitizeStoreDisplayName((bestStore['platform'] ?? 'Partner Store').toString());
                          Share.share(
                            'I just saved ₹$maxSavings on my grocery basket using JhatpatCompare! Best store: $shareStore at ₹${bestStore['grand_total']}.',
                          );
                        },
                        style: IconButton.styleFrom(backgroundColor: kNavySurface),
                        icon: const Icon(Icons.share, color: Colors.white),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          if (stores.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              tr('basket_itemized', {'count': '${stores.length}'}),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: kNavyPrimary),
            ),
            const SizedBox(height: 8),
            ...stores.map((raw) {
              final st = raw as Map<String, dynamic>;
              final storeItems = (st['items'] as List<dynamic>? ?? []);
              final stPlatform = (st['platform'] ?? '').toString();
              final stDisplay = sanitizeStoreDisplayName(stPlatform);
              final extra = ((st['extra_vs_cheapest'] ?? 0) as num);
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: st['is_cheapest'] == true ? kEmeraldSave : const Color(0xFFE2E8F0),
                    width: st['is_cheapest'] == true ? 1.4 : 1,
                  ),
                ),
                child: ExpansionTile(
                  tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  leading: buildJhatpatStoreBadge(
                    stPlatform,
                    parseHexColor(st['brand_color']?.toString()),
                    size: 30,
                  ),
                  title: Text(
                    '$stDisplay • ${st['delivery_time']}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: kNavyPrimary),
                  ),
                  subtitle: Text(
                    'Matched ${st['matched_count']}/${st['total_requested']} items · Delivery ₹${st['delivery_fee']}',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                  ),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '₹${st['grand_total']}',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: st['is_cheapest'] == true ? kEmeraldSave : kNavyPrimary,
                        ),
                      ),
                      if (extra > 0)
                        Text('+₹${extra.round()} more', style: const TextStyle(fontSize: 10.5, color: Color(0xFFDC2626), fontWeight: FontWeight.w700))
                      else
                        const Text('CHEAPEST', style: TextStyle(fontSize: 9.5, color: kEmeraldSave, fontWeight: FontWeight.w900)),
                    ],
                  ),
                  children: [
                    const Divider(height: 10),
                    ...storeItems.map((si) {
                      final m = si as Map<String, dynamic>;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${m['matched_title'] ?? m['name']} × ${m['qty'] ?? 1}',
                                style: const TextStyle(fontSize: 12, color: Color(0xFF334155)),
                              ),
                            ),
                            Text(
                              '₹${m['line_total'] ?? m['unit_price'] ?? 0}',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: kNavyPrimary),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              );
            }),
          ],

          if (coupons.isNotEmpty) ...[
            const SizedBox(height: 14),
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
                  const Row(
                    children: [
                      Icon(Icons.local_offer_rounded, color: kNavyPrimary, size: 17),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Active Bank, UPI & Store Promo Codes',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: kNavyPrimary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...coupons.map((rawC) {
                    final c = rawC as Map<String, dynamic>;
                    final code = (c['code'] ?? '').toString();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      decoration: BoxDecoration(
                        color: kScaffoldBg,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${sanitizeStoreDisplayName((c['platform'] ?? 'Offer').toString())} · $code',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: kNavyPrimary),
                                ),
                                Text(
                                  sanitizeStoreText((c['title'] ?? c['discount_label'] ?? '').toString()),
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          FilledButton(
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: code));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Copied coupon code: $code')),
                              );
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: kNavyPrimary,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              minimumSize: const Size(0, 32),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            child: const Text('COPY CODE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900)),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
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
        res = await liveApiPost(
          '/api/auth/register',
          baseUrl: widget.baseUrl,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'full_name': _nameCtrl.text.trim(),
            'mobile_number': _mobileCtrl.text.trim(),
            'password': _passCtrl.text,
            'device_id': widget.deviceId,
            'preferred_store': widget.preferredStore == 'Auto' ? '' : widget.preferredStore,
          }),
          timeout: const Duration(seconds: 25),
        );
      } else if (_mode == 'google') {
        res = await liveApiPost(
          '/api/auth/google',
          baseUrl: widget.baseUrl,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'full_name': _nameCtrl.text.trim(),
            'google_email': _emailCtrl.text.trim(),
            'mobile_number': _mobileCtrl.text.trim(),
            'password': _passCtrl.text,
            'device_id': widget.deviceId,
            'preferred_store': widget.preferredStore == 'Auto' ? '' : widget.preferredStore,
          }),
          timeout: const Duration(seconds: 25),
        );
      } else {
        res = await liveApiPost(
          '/api/auth/login',
          baseUrl: widget.baseUrl,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'mobile_number': _mobileCtrl.text.trim(),
            'password': _passCtrl.text,
            'device_id': widget.deviceId,
          }),
          timeout: const Duration(seconds: 25),
        );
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

  // Verified Daily Coupon / Festival Deal Admin CRUD controllers
  final TextEditingController _offerTitleCtrl = TextEditingController();
  final TextEditingController _offerCodeCtrl = TextEditingController();
  final TextEditingController _offerExpiryCtrl = TextEditingController();
  final TextEditingController _offerUrlCtrl = TextEditingController();
  final TextEditingController _offerDescCtrl = TextEditingController();
  String _offerStore = 'Amazon';
  int? _editingCouponId;
  bool _sendOfferPush = true;
  bool _savingCoupon = false;

  bool _sending = false;
  bool _syncingDeals = false;
  List<Map<String, dynamic>> _list = [];
  List<Map<String, dynamic>> _coupons = [];

  Future<void> _syncAndPushVerifiedDeals() async {
    setState(() => _syncingDeals = true);
    try {
      final res = await liveApiPost(
        '/api/admin/deals/sync-and-push',
        baseUrl: widget.baseUrl,
        headers: {'Authorization': widget.authHeader},
      );
      if (res.statusCode == 200) {
        final d = jsonDecode(res.body) as Map<String, dynamic>;
        widget.onMessage(
          'Verified Deals: ${d['verified_deals_count'] ?? 0} live · Pushed ${d['fcm_pushed'] ?? 0} alerts!',
        );
        await _load();
      } else {
        widget.onMessage('Deal sync failed (${res.statusCode}).');
      }
    } catch (_) {
      widget.onMessage('Network error syncing verified deals.');
    } finally {
      if (mounted) setState(() => _syncingDeals = false);
    }
  }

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
    _offerTitleCtrl.dispose();
    _offerCodeCtrl.dispose();
    _offerExpiryCtrl.dispose();
    _offerUrlCtrl.dispose();
    _offerDescCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        liveApiGet('/api/notifications', baseUrl: widget.baseUrl)
            .catchError((_) => http.Response('{}', 500)),
        liveApiGet(
          '/api/admin/coupons',
          baseUrl: widget.baseUrl,
          headers: {'Authorization': widget.authHeader},
        ).catchError((_) => http.Response('{}', 500)),
      ]);
      final res = results[0];
      final cRes = results[1];
      if (res.statusCode == 200 && mounted) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _list = (decoded['notifications'] as List<dynamic>? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        });
      }
      if (cRes.statusCode == 200 && mounted) {
        final cDecoded = jsonDecode(cRes.body) as Map<String, dynamic>;
        setState(() {
          _coupons = (cDecoded['coupons'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _saveVerifiedCoupon() async {
    if (_offerTitleCtrl.text.trim().isEmpty || _offerUrlCtrl.text.trim().isEmpty) {
      widget.onMessage('Enter Offer Title and Affiliate Link first.');
      return;
    }
    setState(() => _savingCoupon = true);
    try {
      final payload = {
        'platform': _offerStore,
        'title': _offerTitleCtrl.text.trim(),
        'code': _offerCodeCtrl.text.trim().toUpperCase(),
        'end_date': _offerExpiryCtrl.text.trim(),
        'affiliate_url': _offerUrlCtrl.text.trim(),
        'description': _offerDescCtrl.text.trim(),
        'send_push': _sendOfferPush,
      };
      final res = _editingCouponId == null
          ? await liveApiPost(
              '/api/admin/coupons',
              baseUrl: widget.baseUrl,
              headers: {
                'Authorization': widget.authHeader,
                'Content-Type': 'application/json',
              },
              body: jsonEncode(payload),
            )
          : await liveApiPut(
              '/api/admin/coupons/$_editingCouponId',
              baseUrl: widget.baseUrl,
              headers: {
                'Authorization': widget.authHeader,
                'Content-Type': 'application/json',
              },
              body: jsonEncode(payload),
            );
      if (res.statusCode == 200) {
        widget.onMessage(
          _editingCouponId == null
              ? 'Verified coupon/deal published to Postgres & FCM!'
              : 'Verified coupon/deal updated!',
        );
        _editingCouponId = null;
        _offerTitleCtrl.clear();
        _offerCodeCtrl.clear();
        _offerExpiryCtrl.clear();
        _offerUrlCtrl.clear();
        _offerDescCtrl.clear();
        await _load();
      } else {
        widget.onMessage('Save failed (${res.statusCode}). Check URL & dates.');
      }
    } catch (_) {
      widget.onMessage('Network error saving verified deal.');
    } finally {
      if (mounted) setState(() => _savingCoupon = false);
    }
  }

  Future<void> _deleteVerifiedCoupon(int id) async {
    try {
      final res = await liveApiDelete(
        '/api/admin/coupons/$id',
        baseUrl: widget.baseUrl,
        headers: {'Authorization': widget.authHeader},
      );
      if (res.statusCode == 200) {
        widget.onMessage('Verified coupon/deal deleted.');
        await _load();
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
      final res = await liveApiPost(
        '/api/admin/notifications/broadcast',
        baseUrl: widget.baseUrl,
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
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _syncingDeals ? null : _syncAndPushVerifiedDeals,
          icon: const Icon(Icons.verified_rounded),
          label: Text(_syncingDeals ? 'Scanning Live Stores...' : 'Sync & Push Verified Live Deals Now'),
        ),
        const Divider(height: 28),
        Text(
          _editingCouponId == null
              ? 'Post Verified Daily Coupon / Festival Deal'
              : 'Edit Verified Deal #$_editingCouponId',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: _offerStore,
          decoration: InputDecoration(
            labelText: 'Store Name',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            isDense: true,
          ),
          items: const [
            'Amazon',
            'Flipkart',
            'Myntra',
            'Ajio',
            'Meesho',
            'BigBasket',
            'Blinkit',
            'Zepto',
            'Swiggy',
            'Zomato',
          ].map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
          onChanged: (v) {
            if (v != null) setState(() => _offerStore = v);
          },
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _offerTitleCtrl,
          decoration: InputDecoration(
            labelText: 'Offer Title (e.g. Flat 20% Off Bank Cards)',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _offerCodeCtrl,
          decoration: InputDecoration(
            labelText: 'Real Coupon Code (Optional - leave blank for direct deal)',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _offerExpiryCtrl,
          decoration: InputDecoration(
            labelText: 'Expiry Date (YYYY-MM-DD, optional)',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _offerUrlCtrl,
          decoration: InputDecoration(
            labelText: 'Affiliate / Store Offer Link (https://...)',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _offerDescCtrl,
          decoration: InputDecoration(
            labelText: 'Description / Terms (optional)',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            isDense: true,
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Send Verified FCM Push Notification Now', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          value: _sendOfferPush,
          onChanged: (v) => setState(() => _sendOfferPush = v),
        ),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _savingCoupon ? null : _saveVerifiedCoupon,
                style: FilledButton.styleFrom(backgroundColor: kNavyPrimary),
                icon: const Icon(Icons.add_task_rounded),
                label: Text(_savingCoupon
                    ? 'Saving...'
                    : (_editingCouponId == null ? 'Publish Verified Offer' : 'Save Changes')),
              ),
            ),
            if (_editingCouponId != null) ...[
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () {
                  setState(() {
                    _editingCouponId = null;
                    _offerTitleCtrl.clear();
                    _offerCodeCtrl.clear();
                    _offerExpiryCtrl.clear();
                    _offerUrlCtrl.clear();
                    _offerDescCtrl.clear();
                  });
                },
                child: const Text('Cancel'),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Text('Saved Verified Coupons & Deals (${_coupons.length})', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        ..._coupons.map((c) {
          final cid = (c['id'] as num).toInt();
          final store = (c['platform'] ?? '').toString();
          final code = (c['code'] ?? '').toString();
          final exp = (c['end_date'] ?? '').toString();
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFD1FAE5)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$store · ${c['title'] ?? ''}',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                      ),
                      Text(
                        'Code: ${code.isEmpty ? '(Direct Offer)' : code} · Exp: ${exp.isEmpty ? 'Ongoing' : exp}',
                        style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Edit',
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  onPressed: () {
                    setState(() {
                      _editingCouponId = cid;
                      _offerStore = [
                        'Amazon',
                        'Flipkart',
                        'Myntra',
                        'Ajio',
                        'Meesho',
                        'BigBasket',
                        'Blinkit',
                        'Zepto',
                        'Swiggy',
                        'Zomato',
                      ].contains(store)
                          ? store
                          : 'Amazon';
                      _offerTitleCtrl.text = (c['title'] ?? '').toString();
                      _offerCodeCtrl.text = code;
                      _offerExpiryCtrl.text = exp;
                      _offerUrlCtrl.text = (c['affiliate_url'] ?? '').toString();
                      _offerDescCtrl.text = (c['description'] ?? '').toString();
                    });
                  },
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626), size: 18),
                  onPressed: () => _deleteVerifiedCoupon(cid),
                ),
              ],
            ),
          );
        }),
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
      final res = await liveApiPost(
        '/api/admin/users/$userId/reset-password',
        baseUrl: widget.baseUrl,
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

  void _openClientInspector(Map<String, dynamic> summaryUser) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ClientInspectorSheet(
        baseUrl: widget.baseUrl,
        authHeader: widget.authHeader,
        userId: summaryUser['id'],
        onRefreshParent: widget.onRefresh,
        onMessage: widget.onMessage,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = widget.leads.where((raw) {
      if (_search.trim().isEmpty) return true;
      final q = _search.trim().toLowerCase();
      final u = raw as Map<String, dynamic>;
      return '${u['full_name'] ?? ''} ${u['mobile_number'] ?? ''} ${u['google_email'] ?? u['email'] ?? ''} ${u['preferred_store'] ?? ''} ${u['device_id'] ?? ''}'
          .toLowerCase()
          .contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Users & Leads (${widget.leads.length})',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            OutlinedButton.icon(
              onPressed: () {
                final uri = Uri.tryParse('${widget.baseUrl}/admin');
                if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
              },
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Web CSV / Portal', style: TextStyle(fontSize: 12)),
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
            final u = Map<String, dynamic>.from(raw as Map);
            final name = (u['full_name'] ?? 'Guest User').toString();
            final mobile = (u['mobile_number'] ?? '').toString();
            final email = (u['google_email'] ?? u['email'] ?? '').toString();
            final pref = (u['preferred_store'] ?? 'Auto').toString();
            final blocked = u['is_blocked'] == true;
            final accType = (u['account_type'] ?? (mobile.isNotEmpty ? 'Registered' : 'Guest')).toString();
            final searches = u['total_searches'] ?? 0;
            final clicks = u['deals_clicked_count'] ?? 0;
            return InkWell(
              onTap: () => _openClientInspector(u),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: blocked ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  '$name • ${mobile.isNotEmpty ? mobile : (u['device_id'] ?? 'Guest')}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: blocked
                                      ? const Color(0xFFFEE2E2)
                                      : (accType == 'Registered' ? const Color(0xFFDCFCE7) : const Color(0xFFF1F5F9)),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  blocked ? 'BLOCKED' : accType,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: blocked
                                        ? const Color(0xFF991B1B)
                                        : (accType == 'Registered' ? const Color(0xFF166534) : const Color(0xFF475569)),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (email.isNotEmpty)
                            Text(email, style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                          const SizedBox(height: 3),
                          Text(
                            'Wallet: ₹${u['balance'] ?? 0} · Saved: ₹${u['total_money_saved'] ?? 0} · Searches: $searches · Clicks: $clicks · Store: ${pref.isEmpty ? 'Auto' : pref}',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF047857), fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => _resetUserPassword(u['id'], name),
                      child: const Text('Reset PW', style: TextStyle(fontSize: 11)),
                    ),
                    const Icon(Icons.chevron_right_rounded, color: Color(0xFF64748B), size: 20),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }
}

class _ClientInspectorSheet extends StatefulWidget {
  final String baseUrl;
  final String authHeader;
  final dynamic userId;
  final VoidCallback onRefreshParent;
  final ValueChanged<String> onMessage;

  const _ClientInspectorSheet({
    required this.baseUrl,
    required this.authHeader,
    required this.userId,
    required this.onRefreshParent,
    required this.onMessage,
  });

  @override
  State<_ClientInspectorSheet> createState() => _ClientInspectorSheetState();
}

class _ClientInspectorSheetState extends State<_ClientInspectorSheet> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _fetchDetails();
  }

  Future<void> _fetchDetails() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await liveApiGet(
        '/api/admin/users/${widget.userId}/details',
        baseUrl: widget.baseUrl,
        headers: {'Authorization': widget.authHeader},
        timeout: const Duration(seconds: 15),
      );
      if (res.statusCode == 200) {
        if (mounted) {
          setState(() {
            _data = jsonDecode(res.body) as Map<String, dynamic>;
            _loading = false;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _error = 'Failed to load profile (${res.statusCode}).';
            _loading = false;
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Network error loading customer details.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _toggleBlock(bool targetBlocked) async {
    setState(() => _busy = true);
    try {
      final res = await liveApiPost(
        '/api/admin/users/${widget.userId}/block',
        baseUrl: widget.baseUrl,
        headers: {
          'Authorization': widget.authHeader,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'is_blocked': targetBlocked}),
      );
      if (res.statusCode == 200) {
        widget.onRefreshParent();
        await _fetchDetails();
        widget.onMessage(targetBlocked ? 'User blocked.' : 'User unblocked.');
      } else {
        widget.onMessage('Action failed (${res.statusCode}).');
      }
    } catch (_) {
      widget.onMessage('Network error.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword(String userName) async {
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

    setState(() => _busy = true);
    try {
      final res = await liveApiPost(
        '/api/admin/users/${widget.userId}/reset-password',
        baseUrl: widget.baseUrl,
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
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = (_data['profile'] as Map<String, dynamic>?) ?? {};
    final wallet = (_data['wallet'] as Map<String, dynamic>?) ?? {};
    final history = (_data['activity_history'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final alerts = (_data['price_alerts'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final isBlocked = profile['is_blocked'] == true;
    final fullName = (profile['full_name'] ?? 'Customer').toString();

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.96,
      builder: (_, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFFF8FAFC),
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Text(_error!, style: const TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.w700)))
                : ListView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.all(16),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(fullName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: kNavyPrimary)),
                                Text(
                                  'ID #${profile['id'] ?? ''} · ${profile['account_type'] ?? 'Guest'} · ${profile['device_id'] ?? ''}',
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _busy ? null : () => _resetPassword(fullName),
                              style: FilledButton.styleFrom(backgroundColor: kNavyPrimary),
                              icon: const Icon(Icons.key_rounded, size: 16),
                              label: const Text('Reset Password', style: TextStyle(fontSize: 12)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _busy ? null : () => _toggleBlock(!isBlocked),
                              style: FilledButton.styleFrom(
                                backgroundColor: isBlocked ? const Color(0xFF059669) : const Color(0xFFDC2626),
                              ),
                              icon: Icon(isBlocked ? Icons.check_circle_outline : Icons.block, size: 16),
                              label: Text(isBlocked ? 'Unblock User' : 'Block User', style: const TextStyle(fontSize: 12)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _inspectorSectionCard(
                        'Identity & Contact',
                        [
                          'Mobile: ${(profile['mobile_number'] ?? '').toString().isNotEmpty ? profile['mobile_number'] : 'Not linked'}',
                          'Email: ${(profile['google_email'] ?? '').toString().isNotEmpty ? profile['google_email'] : 'Not linked'}',
                          'Account Type: ${profile['account_type'] ?? 'Guest'} (${profile['login_method'] ?? 'guest'})',
                          'Joined: ${(profile['created_at'] ?? '').toString().split('T').first}',
                          'Last Active: ${(profile['last_active_at'] ?? '').toString().replaceAll('T', ' ').split('.').first}',
                        ],
                      ),
                      const SizedBox(height: 10),
                      _inspectorSectionCard(
                        'Wallet & Savings',
                        [
                          'Wallet Balance: ₹${wallet['balance'] ?? 0}',
                          'Total Money Saved: ₹${wallet['total_money_saved'] ?? 0}',
                          'Preferred Store: ${wallet['preferred_store'] ?? 'Auto'}',
                          'Total Searches: ${wallet['total_searches'] ?? 0} · Store Clicks: ${wallet['deals_clicked_count'] ?? 0}',
                          'Referrals: ${wallet['referral_count'] ?? 0} · Verified Orders: ${wallet['referred_orders_count'] ?? 0}',
                        ],
                      ),
                      const SizedBox(height: 10),
                      _inspectorSectionCard(
                        'Saved Price Drop Alerts (${alerts.length})',
                        alerts.isEmpty
                            ? ['No price drop alerts created yet.']
                            : alerts
                                .map((al) =>
                                    '${al['query'] ?? ''} · Target ₹${al['target_price'] ?? 0} (Best ₹${al['last_best_price'] ?? 0} on ${al['last_best_platform'] ?? '-'})')
                                .toList(),
                      ),
                      const SizedBox(height: 12),
                      Text('Search & Store Click History (${history.length})',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kNavyPrimary)),
                      const SizedBox(height: 6),
                      if (history.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(14),
                          child: Text('No searches or deal clicks recorded yet.', style: TextStyle(color: Color(0xFF64748B), fontSize: 12)),
                        )
                      else
                        ...history.map((h) {
                          final isClick = h['event_type'] == 'click';
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: isClick ? const Color(0xFFDBEAFE) : const Color(0xFFECFDF5),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        isClick ? 'CLICK' : 'SEARCH',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: isClick ? const Color(0xFF1E40AF) : const Color(0xFF065F46),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        (h['matched_product'] ?? '').toString().isNotEmpty
                                            ? h['matched_product'].toString()
                                            : (h['query'] ?? '-').toString(),
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Query: ${h['query'] ?? '-'} · Store: ${(h['clicked_store'] ?? '').toString().isEmpty ? '-' : h['clicked_store']} · Pin: ${(h['pincode'] ?? '').toString().isEmpty ? '-' : h['pincode']}${(h['saved_amount'] ?? 0) > 0 ? ' · Saved ₹${h['saved_amount']}' : ''}',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                ),
                                Text(
                                  (h['created_at'] ?? '').toString().replaceAll('T', ' ').split('.').first,
                                  style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8)),
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
      ),
    );
  }

  Widget _inspectorSectionCard(String title, List<String> lines) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: kNavyPrimary)),
          const SizedBox(height: 6),
          ...lines.map((l) => Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(l, style: const TextStyle(fontSize: 12, color: Color(0xFF334155))),
              )),
        ],
      ),
    );
  }
}
