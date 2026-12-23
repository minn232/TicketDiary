import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// Debug/profile always use Google's test units, even with production defines.
/// Release requires valid native app/unit IDs unless testing is explicit.
abstract final class NewsAdConfig {
  static const enabled = bool.fromEnvironment(
    'NEWS_ADS_ENABLED',
    defaultValue: true,
  );
  static const testAds = !kReleaseMode || bool.fromEnvironment('NEWS_ADS_TEST');
  static const factoryId = 'ticketDiaryNewsCard';
  static const testPublisher = 'ca-app-pub-3940256099942544';
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  static String get unitId => defaultTargetPlatform == TargetPlatform.iOS
      ? (testAds
            ? '$testPublisher/3986624511'
            : const String.fromEnvironment('ADMOB_IOS_NEWS_UNIT_ID'))
      : (testAds
            ? '$testPublisher/2247696110'
            : const String.fromEnvironment('ADMOB_ANDROID_NEWS_UNIT_ID'));

  static bool validProductionIds(String? appId, String unitId) {
    final app = RegExp(r'^ca-app-pub-(\d{16})~\d{10}$').firstMatch(appId ?? '');
    final unit = RegExp(r'^ca-app-pub-(\d{16})/\d{10}$').firstMatch(unitId);
    return app != null &&
        unit != null &&
        app.group(1) == unit.group(1) &&
        !appId!.startsWith(testPublisher);
  }
}

/// Owns consent and SDK initialization for this app session, not user auth data.
class NewsAdService {
  NewsAdService._();
  static final instance = NewsAdService._();
  final privacyOptionsRequired = ValueNotifier(false);
  final privacyRevision = ValueNotifier(0);
  Future<bool>? _ready;
  static const _channel = MethodChannel('ticketdiary/ads');

  Future<bool> ensureReady() => _ready ??= _prepare();

  Future<bool> _prepare() async {
    if (!NewsAdConfig.enabled || !NewsAdConfig.supported) return false;
    try {
      if (!NewsAdConfig.testAds) {
        final appId = await _channel.invokeMethod<String>('appId');
        final unit = NewsAdConfig.unitId;
        if (!NewsAdConfig.validProductionIds(appId, unit)) {
          return false;
        }
        if (!await _gatherConsent()) return false;
      }
      // No tracking authorization is requested. Use non-personalized requests.
      await MobileAds.instance.setSameAppKeyEnabled(false);
      await MobileAds.instance.initialize();
      return true;
    } catch (error) {
      debugPrint('[NewsAds] 초기화하지 못함: ${error.runtimeType}');
      return false;
    }
  }

  Future<bool> _gatherConsent() async {
    final updated = Completer<bool>();
    ConsentInformation.instance.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      () {
        if (!updated.isCompleted) updated.complete(true);
      },
      (_) {
        if (!updated.isCompleted) updated.complete(false);
      },
    );
    final success = await updated.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => false,
    );
    if (success) {
      final form = Completer<void>();
      ConsentForm.loadAndShowConsentFormIfRequired((_) {
        if (!form.isCompleted) form.complete();
      });
      await form.future;
    }
    await _updatePrivacyOptions();
    return ConsentInformation.instance.canRequestAds();
  }

  Future<void> _updatePrivacyOptions() async {
    privacyOptionsRequired.value =
        await ConsentInformation.instance
            .getPrivacyOptionsRequirementStatus() ==
        PrivacyOptionsRequirementStatus.required;
  }

  Future<void> showPrivacyOptions() async {
    final done = Completer<FormError?>();
    ConsentForm.showPrivacyOptionsForm(done.complete);
    final error = await done.future;
    await _updatePrivacyOptions();
    _ready = null;
    // Discard old ads after a privacy choice changes.
    privacyRevision.value++;
    if (error != null) throw StateError('광고 개인정보 설정을 열지 못했어요.');
  }

  Future<LoadedNewsAd?> load() async {
    if (!await ensureReady()) return null;
    final result = Completer<LoadedNewsAd?>();
    late final NativeAd ad;
    var released = false;
    void release() {
      if (released) return;
      released = true;
      unawaited(ad.dispose());
    }

    ad = NativeAd(
      adUnitId: NewsAdConfig.unitId,
      factoryId: NewsAdConfig.factoryId,
      request: const AdRequest(nonPersonalizedAds: true),
      nativeAdOptions: NativeAdOptions(
        adChoicesPlacement: AdChoicesPlacement.topRightCorner,
        mediaAspectRatio: MediaAspectRatio.square,
        videoOptions: VideoOptions(startMuted: true),
      ),
      listener: NativeAdListener(
        onAdLoaded: (_) {
          if (result.isCompleted) {
            release();
            return;
          }
          result.complete(_GoogleNewsAd(ad));
        },
        onAdFailedToLoad: (_, error) {
          release();
          debugPrint('[NewsAds] 광고 미수신: ${error.code}');
          if (!result.isCompleted) result.complete(null);
        },
      ),
    );
    try {
      await ad.load().timeout(const Duration(seconds: 20));
      return await result.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          release();
          if (!result.isCompleted) result.complete(null);
          return null;
        },
      );
    } catch (_) {
      release();
      if (!result.isCompleted) result.complete(null);
      return null;
    }
  }
}

abstract class LoadedNewsAd {
  Widget buildView();
  void dispose();
}

class _GoogleNewsAd implements LoadedNewsAd {
  _GoogleNewsAd(this.ad);
  final NativeAd ad;
  bool _disposed = false;
  @override
  Widget buildView() => AdWidget(key: ObjectKey(ad), ad: ad);
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(ad.dispose());
  }
}

/// Lazily load at most the nearby advertising page; never request on every rebuild.
class NewsAdPool extends ChangeNotifier {
  NewsAdPool({Future<LoadedNewsAd?> Function()? loader})
    : _loader = loader ?? NewsAdService.instance.load;
  final Future<LoadedNewsAd?> Function() _loader;
  final Map<int, LoadedNewsAd> _ads = {};
  final Set<int> _attempted = {};
  final Set<int> _unavailable = {};
  bool _disposed = false;
  Iterable<int> get readyPages => _ads.keys;
  LoadedNewsAd? operator [](int page) => _ads[page];
  bool isUnavailable(int page) => _unavailable.contains(page);

  Future<void> request(int page) async {
    if (_disposed || page < 1 || page.isEven || !_attempted.add(page)) return;
    LoadedNewsAd? ad;
    try {
      ad = await _loader();
    } catch (_) {
      ad = null;
    }
    if (_disposed) {
      ad?.dispose();
      return;
    }
    if (ad == null) {
      _unavailable.add(page);
    } else {
      _ads[page] = ad;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final ad in _ads.values) {
      ad.dispose();
    }
    _ads.clear();
    super.dispose();
  }
}
