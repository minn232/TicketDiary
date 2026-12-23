import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketdiary/services/news_ad_service.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test(
    'Debug ignores production defines and uses platform-specific test units',
    () {
      expect(NewsAdConfig.testAds, isTrue);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(NewsAdConfig.unitId, 'ca-app-pub-3940256099942544/2247696110');
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(NewsAdConfig.unitId, 'ca-app-pub-3940256099942544/3986624511');
    },
  );

  test(
    'Production rejects missing, malformed, test or mismatched publisher IDs',
    () {
      const app = 'ca-app-pub-2709534538423826~1898160042';
      const unit = 'ca-app-pub-2709534538423826/9865289132';
      expect(NewsAdConfig.validProductionIds(app, unit), isTrue);
      for (final invalid in <String?>[null, '', unit, '$app-extra']) {
        expect(NewsAdConfig.validProductionIds(invalid, unit), isFalse);
      }
      for (final invalid in [
        '',
        app,
        '$unit-extra',
        'ca-app-pub-1234567890123456/9865289132',
      ]) {
        expect(NewsAdConfig.validProductionIds(app, invalid), isFalse);
      }
      expect(
        NewsAdConfig.validProductionIds(
          'ca-app-pub-3940256099942544~3347511713',
          'ca-app-pub-3940256099942544/2247696110',
        ),
        isFalse,
      );
    },
  );
}
