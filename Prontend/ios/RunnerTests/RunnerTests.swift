import Flutter
import UIKit
import XCTest
import GoogleMobileAds
@testable import Runner

class RunnerTests: XCTestCase {

  func testPreloadedAdAssetsStayInsideCardBeforeFlutterMounts() {
    for hasOptionalAssets in [false, true] {
      let card = NewsNativeAdFactory.makeCard(
        headlineText: "Test mode: Aquarium Scene with a long headline",
        advertiserText: hasOptionalAssets ? "A long advertiser name" : nil,
        iconImage: hasOptionalAssets ? UIImage(systemName: "star") : nil,
        callToActionText: hasOptionalAssets ? "자세히 알아보기" : nil
      )
      assertAssetsInside(card)
      XCTAssertFalse(card.isReadyForRegistration, "A preloaded card must not bind before it has a window")
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
      window.addSubview(card)
      window.layoutIfNeeded()
      XCTAssertTrue(card.isReadyForRegistration)
      XCTAssertEqual(card.iconView == nil, !hasOptionalAssets)
      XCTAssertEqual(card.advertiserView == nil, !hasOptionalAssets)
      XCTAssertEqual(card.callToActionView == nil, !hasOptionalAssets)
      for size in [CGSize(width: 122, height: 225), CGSize(width: 131, height: 285)] {
        card.frame.size = size
        card.setNeedsLayout()
        card.layoutIfNeeded()
        assertAssetsInside(card)
      }
      card.removeFromSuperview()
      XCTAssertFalse(card.isReadyForRegistration)
    }
  }

  private func assertAssetsInside(_ card: NativeAdView, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertGreaterThan(card.bounds.width, 0, file: file, line: line)
    for asset in [card.headlineView, card.advertiserView, card.iconView, card.mediaView, card.callToActionView].compactMap({ $0 }) {
      XCTAssertTrue(asset.isDescendant(of: card), file: file, line: line)
      let frame = asset.convert(asset.bounds, to: card)
      XCTAssertFalse(frame.isEmpty, file: file, line: line)
      XCTAssertTrue(card.bounds.contains(frame), "Asset outside card: \(frame), card: \(card.bounds)", file: file, line: line)
    }
    XCTAssertGreaterThanOrEqual(card.mediaView!.bounds.width, 120, file: file, line: line)
    XCTAssertGreaterThanOrEqual(card.mediaView!.bounds.height, 120, file: file, line: line)
  }

}
