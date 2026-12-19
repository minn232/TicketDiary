import 'package:flutter/material.dart';
import '../services/news_ad_service.dart';
import 'paper_style.dart';

/// Native content includes its own attribution/AdChoices and handles all clicks.
/// Keep the ad upright and unobstructed; don't wrap it in the news detail gesture.
class NewsAdCard extends StatelessWidget {
  const NewsAdCard({super.key, required this.ad, this.unavailable = false});
  final LoadedNewsAd? ad;
  final bool unavailable;
  static const paper = Color(0xFFFFF3C4);
  static const minWidth = 124.0;
  static const minHeight = 234.0;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned.fill(child: _buildCard()),
      // Keep the tape above the native header and let all touches pass through.
      const Positioned(
        top: -2,
        left: 0,
        right: 0,
        child: IgnorePointer(child: Center(child: MaskingTape(angle: -0.04))),
      ),
    ],
  );

  Widget _buildCard() => Padding(
    padding: const EdgeInsets.only(top: 7),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: paper,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0xFFD7BF75)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x242F261B),
            blurRadius: 9,
            offset: Offset(3, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(1),
        child:
            ad?.buildView() ??
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: unavailable
                    ? const Text(
                        '광고를 불러오지 못했어요',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: PaperColors.muted,
                          fontSize: 12,
                          height: 1.6,
                          fontWeight: FontWeight.w500,
                        ),
                      )
                    : const SizedBox.square(
                        dimension: 28,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: PaperColors.muted,
                          backgroundColor: Color(0x33D7BF75),
                          semanticsLabel: '광고를 불러오는 중이에요',
                        ),
                      ),
              ),
            ),
      ),
    ),
  );
}
