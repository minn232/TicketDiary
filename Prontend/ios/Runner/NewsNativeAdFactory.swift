import UIKit
import GoogleMobileAds
import google_mobile_ads

/// Compact, upright native ad. All clickable assets belong to the SDK's ad view.
final class NewsNativeAdFactory: NSObject, FLTNativeAdFactory {
  func createNativeAd(_ nativeAd: NativeAd, customOptions: [AnyHashable: Any]? = nil) -> NativeAdView? {
    let card = Self.makeCard(
      headlineText: nativeAd.headline, advertiserText: nativeAd.advertiser,
      iconImage: nativeAd.icon?.image, callToActionText: nativeAd.callToAction
    )
    card.registerWhenMounted(nativeAd)
    return card
  }

  static func makeCard(
    headlineText: String?, advertiserText: String?, iconImage: UIImage?, callToActionText: String?
  ) -> NewsNativeAdView {
    // NewsAdCard's minimum 124x234 minus its border and top padding.
    // Flutter replaces this initial frame with the actual slot dimensions.
    let card = NewsNativeAdView(frame: CGRect(x: 0, y: 0, width: 122, height: 225))
    card.backgroundColor = UIColor(red: 1, green: 243/255, blue: 196/255, alpha: 1)
    let ink = UIColor(red: 75/255, green: 61/255, blue: 31/255, alpha: 1)
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 4
    stack.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 1),
      stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -1),
      stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 7),
      stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -7)
    ])
    let header = UIStackView()
    header.axis = .horizontal
    header.spacing = 4
    let badge = UILabel()
    badge.text = "광고"
    badge.font = .systemFont(ofSize: 10, weight: .bold)
    badge.textColor = ink
    badge.textAlignment = .center
    badge.layer.borderColor = ink.withAlphaComponent(0.45).cgColor
    badge.layer.borderWidth = 0.5
    badge.layer.cornerRadius = 3
    header.addArrangedSubview(badge)
    badge.widthAnchor.constraint(equalToConstant: 28).isActive = true
    let advertiser = UILabel()
    advertiser.text = advertiserText
    advertiser.font = .systemFont(ofSize: 10)
    advertiser.textColor = ink
    advertiser.lineBreakMode = .byTruncatingTail
    header.addArrangedSubview(advertiser)
    advertiser.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    if advertiserText?.isEmpty == false { card.advertiserView = advertiser }
    let choicesSpace = UIView()
    header.addArrangedSubview(choicesSpace)
    choicesSpace.widthAnchor.constraint(equalToConstant: 24).isActive = true
    header.heightAnchor.constraint(equalToConstant: 18).isActive = true
    stack.addArrangedSubview(header)

    let titleRow = UIStackView()
    titleRow.axis = .horizontal
    titleRow.spacing = 5
    titleRow.alignment = .center
    if let iconImage {
      let icon = UIImageView(image: iconImage)
      icon.contentMode = .scaleAspectFit
      titleRow.addArrangedSubview(icon)
      icon.widthAnchor.constraint(equalToConstant: 26).isActive = true
      icon.heightAnchor.constraint(equalToConstant: 26).isActive = true
      card.iconView = icon
    }
    let headline = UILabel()
    headline.text = headlineText
    headline.font = .systemFont(ofSize: 12, weight: .semibold)
    headline.textColor = ink
    headline.numberOfLines = 2
    headline.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    titleRow.addArrangedSubview(headline)
    titleRow.heightAnchor.constraint(equalToConstant: 32).isActive = true
    card.headlineView = headline
    stack.addArrangedSubview(titleRow)

    let media = MediaView()
    media.contentMode = .scaleAspectFit
    media.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
    media.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    stack.addArrangedSubview(media)
    card.mediaView = media

    if let callToActionText, !callToActionText.isEmpty {
      let cta = UIButton(type: .system)
      cta.setTitle(callToActionText, for: .normal)
      cta.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
      cta.setTitleColor(ink, for: .normal)
      cta.backgroundColor = UIColor(red: 242/255, green: 215/255, blue: 126/255, alpha: 1)
      cta.layer.cornerRadius = 4
      cta.heightAnchor.constraint(equalToConstant: 28).isActive = true
      // The SDK handles clicks; UIButton must not intercept them.
      cta.isUserInteractionEnabled = false
      stack.addArrangedSubview(cta)
      card.callToActionView = cta
    }
    card.layoutIfNeeded()
    return card
  }
}

/// The Flutter factory runs at preload time, before the platform view is on
/// screen. Bind media and the ad only after UIKit can report real asset bounds.
final class NewsNativeAdView: NativeAdView {
  private var pendingAd: NativeAd?

  func registerWhenMounted(_ ad: NativeAd) {
    pendingAd = ad
    setNeedsLayout()
  }

  var isReadyForRegistration: Bool {
    guard window != nil, let media = mediaView,
          media.bounds.width >= 120, media.bounds.height >= 120 else { return false }
    let assets = [headlineView, advertiserView, iconView, mediaView, callToActionView].compactMap { $0 }
    return assets.allSatisfy { asset in
      let frame = asset.convert(asset.bounds, to: self)
      return !frame.isEmpty && bounds.contains(frame)
    }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil { setNeedsLayout() }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // Finish the stack's layout before checking its nested asset frames.
    for child in subviews { child.layoutIfNeeded() }
    guard isReadyForRegistration, let ad = pendingAd else { return }
    pendingAd = nil
    mediaView?.mediaContent = ad.mediaContent
    nativeAd = ad
  }
}
