import 'dart:ui';

import 'package:flutter/material.dart';

import '../models/news_model.dart';
import '../models/ticket_scan.dart' show TicketingPhaseEntry;
import '../services/favorites_store.dart';
import '../widgets/diary_page_frame.dart';
import '../widgets/paper_style.dart';
import '../widgets/poster_background.dart';
import '../widgets/responsive_text.dart';
import '../widgets/app_network_image.dart';
import '../widgets/venue_map_picker.dart';
import '../widgets/vendor_ticketing_buttons.dart';

/// 소식 폴라로이드 카드를 누르면, 다이어리 탭의 "공연 전"/"공연 후" 티켓
/// 오버레이([ConcertBeforeOverlay]/[ConcertAfterOverlay])와 완전히 같은
/// 방식(시작 Rect -> 화면 전체로 확장하는 커스텀 [AnimationController] +
/// [Rect.lerp], 콘텐츠는 한 번만 빌드해 [FittedBox]로 스케일)으로 카드가
/// 확장되며 소식 상세(포스터 + 정보 카드)를 보여주는 오버레이.
class NewsDetailOverlay extends StatefulWidget {
  /// 애니메이션 시작 위치/크기(눌린 카드의 전역 Rect)
  final Rect startRect;

  /// 축소된 상태에서 보여줄 카드 위젯(실제 카드와 동일한 UI를 넘겨주면 자연스럽게 보임)
  final Widget collapsedCard;

  final NewsModel news;

  /// 탭한 순간 소식 그리드에서 쓰이던 [DiaryFrameScale] 배율.
  //
  // showGeneralDialog는 DiaryPageFrame 바깥의 새 라우트라 안에서
  // DiaryFrameScale을 못 찾고 화면 전체 폭 기준으로 폴백함(다이어리
  // 티켓 오버레이와 동일한 문제) - 탭 시점의 배율을 그대로 넘겨받아
  // 오버레이 안에서도 그리드 카드와 같은 배율을 씁니다.
  final double frameScale;

  const NewsDetailOverlay({
    super.key,
    required this.startRect,
    required this.collapsedCard,
    required this.news,
    required this.frameScale,
  });

  /// 다이어리/소식 화면 위에 오버레이를 띄우는 헬퍼.
  static Future<void> show(
    BuildContext context, {
    required Rect startRect,
    required Widget collapsedCard,
    required NewsModel news,
    required double frameScale,
  }) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'news_detail_overlay',
      barrierColor: Colors.transparent,
      pageBuilder: (context, animation, secondaryAnimation) {
        return NewsDetailOverlay(
          startRect: startRect,
          collapsedCard: collapsedCard,
          news: news,
          frameScale: frameScale,
        );
      },
    );
  }

  @override
  State<NewsDetailOverlay> createState() => _NewsDetailOverlayState();
}

class _NewsDetailOverlayState extends State<NewsDetailOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _t;

  /// 상세 콘텐츠(포스터 위 흰 카드) 페이드 인
  late final Animation<double> _contentOpacity;

  // 축소 카드 <-> 확장 콘텐츠 크로스페이드. 다이어리 티켓 오버레이와 같이
  // 미리 만든 Animation<double>로 중간 지점 근처 짧은 구간에서만 바뀌게 해,
  // 매 프레임 겹침 정도를 새로 계산하지 않고 스위치되듯 보이게 합니다.
  late final Animation<double> _expandedOpacity;
  late final Animation<double> _collapsedOpacity;

  /// 흰 카드 영역 "바깥"을 눌렀을 때만 닫히도록 판정하기 위한 key
  final GlobalKey _pageKey = GlobalKey();

  bool _isClosing = false;

  // ── 포스터 확대(전체 화면) 상태 ──
  // 포스터를 크게 볼 땐 검은 패널이 카드 rect가 아니라 폰 화면 전체를
  // 덮어야 하므로, 이 레이어를 카드 안이 아니라 최상위 Stack에서 그립니다.
  bool _posterExpanded = false;
  final TransformationController _posterZoomController =
      TransformationController();
  TapDownDetails? _posterDoubleTapDetails;
  static const double _posterDoubleTapZoomScale = 2.5;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _t = CurvedAnimation(parent: _controller, curve: Curves.easeInOutCubic);
    _contentOpacity = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.55, 1.0, curve: Curves.easeOutCubic),
    );
    // [백엔드 수정]
    // 크로스페이드 구간을 중앙 8%로 좁힘.
    _expandedOpacity = CurvedAnimation(
      parent: _t,
      curve: const Interval(0.46, 0.54, curve: Curves.easeInOut),
    );
    _collapsedOpacity = _expandedOpacity.drive(
      Tween<double>(begin: 1.0, end: 0.0),
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    _posterZoomController.dispose();
    super.dispose();
  }

  // t와 무관한 최종(다 커졌을 때) Rect만 따로 뽑음 - 다이어리 티켓
  // 오버레이와 같이, 확장 콘텐츠를 이 고정 크기로 한 번만 레이아웃하고
  // FittedBox로 지금 박스 크기에 맞춰 통째로 확대/축소합니다(애니메이션
  // 중 매 프레임 재레이아웃하지 않음). SafeArea(상태바/홈 인디케이터)도
  // 피해서 배치합니다.
  Rect _endRect(Size screen, EdgeInsets safePadding) {
    final safeWidth = screen.width - safePadding.left - safePadding.right;
    final safeHeight = screen.height - safePadding.top - safePadding.bottom;
    final safeCenter = Offset(
      safePadding.left + safeWidth / 2,
      safePadding.top + safeHeight / 2,
    );

    var width = safeWidth * 0.90;
    final vendorCount = widget.news.ticketingLinks?.length ?? 0;
    final baseHeightFactor = vendorCount <= 1
        ? 0.78
        : (vendorCount == 2 ? 0.84 : 0.90);
    final heightGrowth = (vendorCount - 2).clamp(0, 4) * 0.035;
    final longTitleGrowth =
        ((widget.news.concert.length - 18).clamp(0, 24) / 24) * 0.055;
    final venueGrowth =
        (((widget.news.venue ?? '').length - 12).clamp(0, 28) / 28) * 0.035;
    final height =
        safeHeight *
        (baseHeightFactor + heightGrowth + longTitleGrowth + venueGrowth).clamp(
          baseHeightFactor,
          0.98,
        );
    // [백엔드 수정]
    // 가로모드 태블릿에선 diaryAspectRatio를 폭 상한으로 둠(`width > height`일 때만).
    const maxAspectRatio = DiaryPageFrame.diaryAspectRatio;
    if (width > height && width / height > maxAspectRatio) {
      width = height * maxAspectRatio;
    }

    return Rect.fromCenter(center: safeCenter, width: width, height: height);
  }

  Rect _getRectForT(Rect end, double t) => Rect.lerp(widget.startRect, end, t)!;

  double _getRadiusForT(double t) => lerpDouble(3, 6, t)!;

  void _onBackgroundTap(TapDownDetails details) => _handleOutsideTap();

  void _handleOutsideTap() {
    if (_controller.value < 0.85) return;
    _close();
  }

  Future<void> _close() async {
    if (_isClosing) return;
    _isClosing = true;
    try {
      await _controller.reverse();
    } catch (_) {}
    if (mounted) Navigator.of(context).pop();
  }

  void _openPoster() => setState(() => _posterExpanded = true);

  void _collapsePoster() {
    setState(() => _posterExpanded = false);
    _posterZoomController.value = Matrix4.identity();
  }

  void _handlePosterDoubleTapDown(TapDownDetails details) =>
      _posterDoubleTapDetails = details;

  void _handlePosterDoubleTap() {
    final isZoomedIn = _posterZoomController.value.getMaxScaleOnAxis() > 1.01;
    if (isZoomedIn) {
      _posterZoomController.value = Matrix4.identity();
      return;
    }
    final position = _posterDoubleTapDetails?.localPosition ?? Offset.zero;
    const scale = _posterDoubleTapZoomScale;
    _posterZoomController.value = Matrix4.identity()
      ..translateByDouble(
        -position.dx * (scale - 1),
        -position.dy * (scale - 1),
        0,
        1,
      )
      ..scaleByDouble(scale, scale, scale, 1);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final end = _endRect(media.size, media.padding);

    // [백엔드 수정]
    // 두 레이어 콘텐츠를 여기서 한 번만 만들어 넘김(애니메이션 중엔 위치/크기만 갱신).
    //
    // [백엔드 수정]
    // startRect/rect 가로세로 비율 차이가 커서 contain의 레터박스 여백이
    // 프레임마다 바뀌어 카드가 밀리는 것처럼 보임 - fill로 여백 없이 고정.
    final collapsedLayer = Positioned.fill(
      child: IgnorePointer(
        child: FadeTransition(
          opacity: _collapsedOpacity,
          child: FittedBox(
            fit: BoxFit.fill,
            child: SizedBox(
              width: widget.startRect.width,
              height: widget.startRect.height,
              child: widget.collapsedCard,
            ),
          ),
        ),
      ),
    );

    final expandedLayer = Positioned.fill(
      child: FadeTransition(
        opacity: _expandedOpacity,
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: end.width,
            height: end.height,
            child: _ExpandedNewsDetail(
              pageKey: _pageKey,
              contentOpacity: _contentOpacity,
              news: widget.news,
              onOutsideTap: _handleOutsideTap,
              onPosterTap: _openPoster,
            ),
          ),
        ),
      ),
    );

    // [백엔드 수정]
    // 탭 시점에 넘겨받은 배율을 DiaryFrameScale로 다시 제공.
    return DiaryFrameScale(
      scale: widget.frameScale,
      marginEachSide: 0,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          if (_posterExpanded) {
            _collapsePoster();
            return;
          }
          _close();
        },
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              AnimatedBuilder(
                animation: _controller,
                child: Stack(children: [collapsedLayer, expandedLayer]),
                builder: (context, child) {
                  final t = _t.value;
                  final rect = _getRectForT(end, t);
                  final radius = _getRadiusForT(t);
                  final dimOpacity = lerpDouble(0.0, 0.40, t)!;

                  return Stack(
                    children: [
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Container(
                            color: Colors.black.withValues(alpha: dimOpacity),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTapDown: _onBackgroundTap,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Positioned.fromRect(
                        rect: rect,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(radius),
                          clipBehavior: Clip.antiAlias,
                          child: child,
                        ),
                      ),
                    ],
                  );
                },
              ),
              // 포스터 확대 레이어 — 폰 화면 전체를 검게 덮습니다(카드
              // rect가 아니라 최상위라 상태바 영역까지 꽉 참). 애니메이션
              // 컨트롤러와 무관하게 항상 최상단에 있어야 하므로
              // AnimatedBuilder 바깥(형제)에 둡니다.
              if (_posterExpanded) _buildFullscreenPoster(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFullscreenPoster() {
    return Positioned.fill(
      child: Container(
        color: Colors.black.withValues(alpha: 0.92),
        child: Stack(
          children: [
            // 바깥(패딩·상태바) 영역 탭 → 닫기.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _collapsePoster,
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: InteractiveViewer(
                  transformationController: _posterZoomController,
                  minScale: 1.0,
                  maxScale: _posterDoubleTapZoomScale * 2,
                  // 닫기 감지기를 InteractiveViewer "안쪽"(포스터 뒤)에 둡니다.
                  // 이렇게 해야 확대 전 포스터의 실제 영역 밖(예전엔 InteractiveViewer
                  // 여백이라 눌러도 안 닫히던 자리)을 탭해도 닫힙니다. 포스터 자체는
                  // 위에 얹은 GestureDetector가 (불투명하게) 탭을 흡수해 안 닫히고,
                  // 더블탭 확대/축소만 처리합니다.
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _collapsePoster,
                        ),
                      ),
                      Center(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onDoubleTapDown: _handlePosterDoubleTapDown,
                          onDoubleTap: _handlePosterDoubleTap,
                          child: _buildLargePoster(widget.news),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLargePoster(NewsModel news) {
    final url = news.articleImageUrl;
    if (url.isEmpty) {
      return const AspectRatio(
        aspectRatio: 3 / 4,
        child: ClipRRect(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          child: PosterGradientPlaceholder(),
        ),
      );
    }
    // [백엔드 수정]
    // Image.network -> AppNetworkImage(디스크 캐싱+디코드 크기 축소).
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: AppNetworkImage(
        url,
        fit: BoxFit.contain,
        errorBuilder: (context) => const AspectRatio(
          aspectRatio: 3 / 4,
          child: PosterGradientPlaceholder(),
        ),
      ),
    );
  }
}

/// 확장된 소식 상세 카드(첨부 예시 스타일): 포스터 → 제목+찜 → 정보 타일 3개
/// (공연 기간/공연장/티켓팅 날짜) → 예매처 버튼(세로로 쌓기, 예매처 색상).
class _ExpandedNewsDetail extends StatelessWidget {
  final GlobalKey pageKey;
  final Animation<double> contentOpacity;
  final NewsModel news;
  final VoidCallback onOutsideTap;
  final VoidCallback onPosterTap;

  const _ExpandedNewsDetail({
    required this.pageKey,
    required this.contentOpacity,
    required this.news,
    required this.onOutsideTap,
    required this.onPosterTap,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: PosterBackground(imageUrl: news.imageUrl)),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onOutsideTap,
            child: Container(
              color: const Color(0xFFF4EBDD).withValues(alpha: 0.72),
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
            child: Center(
              child: FractionallySizedBox(
                widthFactor: 0.888 * 1.08,
                child: _TapedPaper(
                  child: Container(
                    key: pageKey,
                    constraints: const BoxConstraints(maxWidth: 562),
                    decoration: BoxDecoration(
                      color: PaperColors.card,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: PaperColors.ink.withValues(alpha: 0.10),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: PaperColors.ink.withValues(alpha: 0.18),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: LayoutBuilder(
                      builder: (context, cardConstraints) {
                        final k = cardConstraints.maxWidth / 350.0;
                        final horizontalPadding = 18 * k;
                        final vendorCount = news.ticketingLinks?.length ?? 0;
                        final titleLines = (news.concert.length / 13)
                            .ceil()
                            .clamp(1, 3);
                        final venueLines = ((news.venue ?? '').length / 12)
                            .ceil()
                            .clamp(1, 3);
                        final estimatedNonPosterHeight =
                            (18 * 2 + 14 + 14 + 16) * k +
                            (titleLines * 24) * k +
                            (96 + (venueLines - 1) * 14) * k +
                            (news.lineup.isEmpty ? 0 : 26 * k) +
                            _VendorButtons.estimatedHeight(vendorCount, k);
                        final availablePosterHeight =
                            cardConstraints.maxHeight -
                            estimatedNonPosterHeight;
                        final posterHeight = availablePosterHeight
                            .clamp(112 * k, 190 * k)
                            .toDouble();
                        return FadeTransition(
                          opacity: contentOpacity,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.topCenter,
                            child: SizedBox(
                              width: cardConstraints.maxWidth,
                              child: Padding(
                                padding: EdgeInsets.all(horizontalPadding),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _poster(context, k, posterHeight),
                                    SizedBox(height: 14 * k),
                                    _titleRow(context, k),
                                    // [백엔드 수정] 제목 아래 출연진 한 줄(누르면 전체 목록).
                                    if (news.lineup.isNotEmpty) ...[
                                      SizedBox(height: 6 * k),
                                      _LineupLine(news: news),
                                    ],
                                    SizedBox(height: 14 * k),
                                    _infoTiles(context, k),
                                    SizedBox(height: 16 * k),
                                    _VendorButtons(
                                      ticketingLinks: news.ticketingLinks,
                                      scale: k,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _poster(BuildContext context, double k, double height) {
    return GestureDetector(
      onTap: onPosterTap,
      child: Container(
        padding: EdgeInsets.all(5 * k),
        decoration: BoxDecoration(
          color: Colors.white,
          boxShadow: [
            BoxShadow(
              color: PaperColors.ink.withValues(alpha: 0.14),
              blurRadius: 5,
              offset: const Offset(1, 3),
            ),
          ],
        ),
        child: SizedBox(
          width: double.infinity,
          height: height - 10 * k,
          child: Stack(
            fit: StackFit.expand,
            children: [
              PosterBackground(imageUrl: news.articleImageUrl),
              Positioned(
                right: 10 * k,
                bottom: 10 * k,
                child: Container(
                  padding: EdgeInsets.all(6 * k),
                  decoration: BoxDecoration(
                    color: PaperColors.card.withValues(alpha: 0.88),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.zoom_in,
                    size: 18 * k,
                    color: PaperColors.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _titleRow(BuildContext context, double k) {
    return Text(
      _keepWords(news.concert),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: context.sp(20),
        fontWeight: FontWeight.w900,
        color: PaperColors.ink,
        height: 1.2,
      ),
    );
  }

  Widget _infoTiles(BuildContext context, double k) {
    final day = news.concertDate?.day;
    final ticketingPhases = news.ticketingPhases;
    final nextTicketingPhase = _nextTicketingPhase(ticketingPhases);
    // IntrinsicHeight로 Row 높이를 확정해야 stretch가 무한 높이로 터지지
    // 않고(SingleChildScrollView 안), 타일 3개가 같은 높이로 맞춰집니다.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _InfoTile(
              scale: k,
              icon: _CalendarDayIcon(day: day, scale: k),
              label: '공연 기간',
              value: _splitPeriodLine(news.periodText ?? '미정'),
              onTap: news.concertDate != null
                  ? () => _showCalendar(
                      context,
                      title: '공연 기간',
                      start: news.concertDate!,
                      end: news.concertEndDate ?? news.concertDate!,
                      color: PaperColors.stamp,
                    )
                  : null,
            ),
          ),
          SizedBox(width: 10 * k),
          Expanded(
            child: _InfoTile(
              scale: k,
              icon: Icon(
                Icons.location_on,
                size: 26 * k,
                color: PaperColors.ink,
              ),
              label: '공연장',
              value: (news.venue == null || news.venue!.isEmpty)
                  ? '미정'
                  : _splitVenueLine(news.venue!),
              onTap: (news.venue != null && news.venue!.isNotEmpty)
                  ? () => showVenueMapPicker(context, news.venue!)
                  : null,
            ),
          ),
          SizedBox(width: 10 * k),
          Expanded(
            child: _InfoTile(
              scale: k,
              icon: Icon(
                Icons.confirmation_num_outlined,
                size: 26 * k,
                color: PaperColors.ink,
              ),
              label: '티켓팅 날짜',
              // [백엔드 수정]
              // 예매 단계가 있으면 다음 단계만 요약하고 탭하면 전체 목록. 없으면 단일 날짜 캘린더로 폴백.
              value: nextTicketingPhase != null
                  ? '${nextTicketingPhase.phase}\n${_phaseDDayLabel(nextTicketingPhase.date)}'
                  : news.ticketingText == null || news.ticketingText == '미정'
                  ? '추가 예정'
                  : news.ticketingText!,
              // [백엔드 수정] D-day 줄에만 밑줄(단계명 줄은 밑줄 없음).
              underlineLastLineOnly: true,
              onTap: ticketingPhases != null && ticketingPhases.isNotEmpty
                  ? () => _showTicketingPhases(context, ticketingPhases)
                  : (news.ticketingDate != null
                        ? () => _showCalendar(
                            context,
                            title: '티켓팅 날짜',
                            start: news.ticketingDate!,
                            end: news.ticketingDate!,
                            color: PaperColors.stamp,
                          )
                        : null),
            ),
          ),
        ],
      ),
    );
  }
}

// [백엔드 수정] 팔로우한 아티스트(찜 패널 + 이 소식이 매칭된 아티스트)를 앞에 둔 출연진.
(List<String>, Set<String>) _orderedLineup(NewsModel news) {
  final followed = [
    for (final a in FavoritesStore.instance.favoriteArtists) a.name,
    ?news.matchedArtist,
  ];
  final ordered = NewsModel.orderLineup(news.lineup, followed);
  return (
    ordered,
    {
      for (final n in ordered)
        if (NewsModel.isFollowedArtist(n, followed)) n,
    },
  );
}

// [백엔드 수정] 팔로우한 아티스트 표시 - 형광펜으로 칠한 듯한 바탕.
const _highlighter = PaperColors.tapeMustard;

/// [백엔드 수정] 상세 화면 제목 아래 출연진 한 줄. 팔로우한 아티스트를 앞에 형광펜으로.
/// 한 줄에 들어가는 만큼만 이름을 보이고, 남은 출연진은 끝에 "외 N팀 ›" 이름표 - 누르면 전체 목록.
/// 다 들어가면 더 볼 게 없어 이름표도 없고 눌러도 아무 일 없음.
class _LineupLine extends StatelessWidget {
  final NewsModel news;

  const _LineupLine({required this.news});

  // 형광펜 칠한 이름의 좌우 여백
  static const _markPadding = 2.0;
  // "외 N팀 ›" 이름표 여백·간격
  static const _chipGap = 6.0;
  static const _chipPaddingH = 7.0;

  @override
  Widget build(BuildContext context) {
    final (names, followed) = _orderedLineup(news);
    final mutedStyle = TextStyle(
      fontSize: context.sp(12),
      fontWeight: FontWeight.w700,
      color: PaperColors.muted,
      height: 1.3,
    );
    final nameStyle = TextStyle(
      fontSize: context.sp(13),
      fontWeight: FontWeight.w700,
      color: PaperColors.ink,
      height: 1.3,
    );
    final followedStyle = nameStyle.copyWith(fontWeight: FontWeight.w900);
    final chipStyle = TextStyle(
      fontSize: context.sp(11.5),
      fontWeight: FontWeight.w800,
      color: PaperColors.ink,
      height: 1.3,
    );
    final chevronSize = context.sp(14);
    TextStyle styleOf(String n) =>
        followed.contains(n) ? followedStyle : nameStyle;
    const separator = ' · ';
    String chipText(int count) => '외 ${names.length - count}팀';

    Widget nameMark(String n, {bool shrink = false}) {
      final isFollowed = followed.contains(n);
      return Container(
        padding: EdgeInsets.symmetric(
          horizontal: isFollowed ? _markPadding : 0,
        ),
        color: isFollowed ? _highlighter.withValues(alpha: 0.38) : null,
        child: Text(
          n,
          maxLines: 1,
          overflow: shrink ? TextOverflow.ellipsis : TextOverflow.visible,
          softWrap: false,
          textWidthBasis: TextWidthBasis.longestLine,
          style: styleOf(n),
        ),
      );
    }

    // 목록 창 이름표와 같은 모양 + 화살표라 "더 있고 누르면 열린다"가 바로 읽힘
    Widget moreChip(String text) => Container(
      margin: const EdgeInsets.only(left: _chipGap),
      padding: const EdgeInsets.only(left: _chipPaddingH, right: 3),
      decoration: BoxDecoration(
        color: PaperColors.tile,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: PaperColors.ink.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(text, maxLines: 1, style: chipStyle),
          Icon(
            Icons.chevron_right_rounded,
            size: chevronSize,
            color: PaperColors.muted,
          ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        // 실제 그릴 때처럼 앱 기본 글꼴(DefaultTextStyle) 위에서 잼
        final base = DefaultTextStyle.of(context).style;
        double widthOf(String text, TextStyle style) {
          final painter = TextPainter(
            text: TextSpan(
              style: base,
              children: [TextSpan(text: text, style: style)],
            ),
            textDirection: direction,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          final w = painter.width;
          painter.dispose();
          return w;
        }

        double namesWidth(int count) {
          var w = 0.0;
          for (final (i, n) in names.take(count).indexed) {
            if (i > 0) w += widthOf(separator, mutedStyle);
            w += widthOf(n, styleOf(n));
            if (followed.contains(n)) w += _markPadding * 2;
          }
          return w;
        }

        double chipWidth(int count) => count >= names.length
            ? 0
            : _chipGap +
                  _chipPaddingH +
                  3 +
                  2 +
                  widthOf(chipText(count), chipStyle) +
                  chevronSize;

        // 한 줄에 "출연 + 이름들 + 이름표"가 들어가는 가장 많은 이름 수
        final available = constraints.maxWidth - widthOf('출연  ', mutedStyle);
        var count = names.length;
        while (count > 1 && namesWidth(count) + chipWidth(count) > available) {
          count--;
        }
        final shown = names.take(count).toList();
        final hasMore = count < names.length;
        return GestureDetector(
          onTap: hasMore
              ? () => showDialog<void>(
                  context: context,
                  builder: (context) =>
                      _LineupDialog(names: names, followed: followed),
                )
              : null,
          behavior: HitTestBehavior.opaque,
          child: Row(
            // 글자 크기가 다른 "출연"·구분점·이름표도 이름과 같은 글자 기준선에
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('출연  ', style: mutedStyle),
              for (final (i, n) in shown.indexed) ...[
                if (i > 0) Text(separator, style: mutedStyle),
                // 마지막 이름만 줄어들 수 있게(이름 하나도 다 안 들어가면 말줄임,
                // 이름표는 그대로)
                if (i == shown.length - 1)
                  Flexible(child: nameMark(n, shrink: true))
                else
                  nameMark(n),
              ],
              if (hasMore) moreChip(chipText(count)),
            ],
          ),
        );
      },
    );
  }
}

/// [백엔드 수정] 전체 출연진 목록. 팔로우한 아티스트는 맨 앞에 형광펜으로 칠함.
class _LineupDialog extends StatelessWidget {
  final List<String> names;
  final Set<String> followed;

  const _LineupDialog({required this.names, required this.followed});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: PaperColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    '출연진',
                    style: TextStyle(
                      fontSize: context.sp(16),
                      fontWeight: FontWeight.w900,
                      color: PaperColors.ink,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${names.length}팀',
                    style: TextStyle(
                      fontSize: context.sp(13),
                      fontWeight: FontWeight.w700,
                      color: PaperColors.muted,
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    behavior: HitTestBehavior.opaque,
                    child: Icon(
                      Icons.close_rounded,
                      size: context.sp(20),
                      color: PaperColors.muted,
                    ),
                  ),
                ],
              ),
              if (followed.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  '칠해진 이름은 팔로우한 아티스트예요',
                  style: TextStyle(
                    fontSize: context.sp(11),
                    fontWeight: FontWeight.w600,
                    color: PaperColors.muted,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final n in names)
                        _chip(context, n, followed.contains(n)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(BuildContext context, String name, bool isFollowed) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isFollowed
            ? Color.alphaBlend(
                _highlighter.withValues(alpha: 0.38),
                PaperColors.tile,
              )
            : PaperColors.tile,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: PaperColors.ink.withValues(alpha: 0.12)),
      ),
      child: Text(
        name,
        style: TextStyle(
          fontSize: context.sp(13),
          fontWeight: isFollowed ? FontWeight.w900 : FontWeight.w700,
          color: PaperColors.ink,
        ),
      ),
    );
  }
}

/// 공연 기간/티켓팅 날짜를 캘린더로 보여줍니다. [start]~[end] 구간의 날짜에
/// [color]로 색을 칠합니다(티켓팅처럼 하루면 start==end).
Future<void> _showCalendar(
  BuildContext context, {
  required String title,
  required DateTime start,
  required DateTime end,
  required Color color,
}) {
  final s = DateTime(start.year, start.month, start.day);
  final e = DateTime(end.year, end.month, end.day);
  return showDialog<void>(
    context: context,
    builder: (context) => _CalendarDialog(
      title: title,
      start: s.isAfter(e) ? e : s,
      end: e.isBefore(s) ? s : e,
      highlight: color,
    ),
  );
}

// [백엔드 수정]
// 예매 단계 중 다음(날짜 미정이거나 아직 안 지난) 단계. 전부 지났으면
// 마지막 단계를 돌려줌(예매가 이미 열렸다는 뜻). 단계가 없으면 null.
TicketingPhaseEntry? _nextTicketingPhase(List<TicketingPhaseEntry>? phases) =>
    NewsModel.nextTicketingPhase(phases);

// [백엔드 수정] 단계 하나의 D-day 라벨. NewsModel._ticketingDDay와 동일한 규칙.
String _phaseDDayLabel(DateTime? date) {
  if (date == null) return '추가 예정';
  final today = DateTime.now();
  final todayDate = DateTime(today.year, today.month, today.day);
  final target = DateTime(date.year, date.month, date.day);
  final diff = target.difference(todayDate).inDays;
  if (diff > 0) return 'D-$diff';
  if (diff == 0) return 'D-DAY';
  return '예매 중';
}

/// 한글은 글자마다 줄바꿈될 수 있어 "페스/티벌"처럼 잘려 보임 - 띄어쓰기에서만
/// 줄바꿈되게 단어 안 글자 사이에 WORD JOINER(U+2060)를 끼움
/// (concert_before_page_contents.dart의 _keepWords와 같음).
String _keepWords(String text) {
  const wj = '\u{2060}';
  return text.split(' ').map((token) => token.split('').join(wj)).join(' ');
}

// [백엔드 수정]
// 공연장 옛 이름 괄호 앞(첫 " (")에서 줄바꿈.
String _splitVenueLine(String venue) {
  final idx = venue.indexOf(' (');
  if (idx == -1 || !venue.endsWith(')')) return venue;
  return '${venue.substring(0, idx)}\n${venue.substring(idx + 1)}';
}

// [백엔드 수정]
// 여러 날 공연 기간은 "~" 뒤에서 줄바꿈.
String _splitPeriodLine(String period) {
  const sep = ' ~ ';
  final idx = period.indexOf(sep);
  if (idx == -1) return period;
  return '${period.substring(0, idx)} ~\n${period.substring(idx + sep.length)}';
}

// [백엔드 수정]
// 선예매/1차/2차 등 예매 단계 전체를 목록으로 보여줌. 날짜가 있는 단계는
// 눌러서 그 날짜만 캘린더로 볼 수 있음(기존 _showCalendar 재사용).
Future<void> _showTicketingPhases(
  BuildContext context,
  List<TicketingPhaseEntry> phases,
) {
  return showDialog<void>(
    context: context,
    builder: (context) => _TicketingPhasesDialog(phases: phases),
  );
}

class _TicketingPhasesDialog extends StatelessWidget {
  final List<TicketingPhaseEntry> phases;

  const _TicketingPhasesDialog({required this.phases});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: PaperColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    '티켓팅 날짜',
                    style: TextStyle(
                      fontSize: context.sp(16),
                      fontWeight: FontWeight.w900,
                      color: PaperColors.ink,
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    behavior: HitTestBehavior.opaque,
                    child: Icon(
                      Icons.close_rounded,
                      size: context.sp(20),
                      color: PaperColors.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final phase in phases) _phaseRow(context, phase),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _phaseRow(BuildContext context, TicketingPhaseEntry phase) {
    final date = phase.date;
    final dateText = date == null
        ? '추가 예정'
        : '${date.year}.${date.month.toString().padLeft(2, '0')}.'
              '${date.day.toString().padLeft(2, '0')}';
    return InkWell(
      onTap: date == null
          ? null
          : () => _showCalendar(
              context,
              title: phase.phase,
              start: date,
              end: date,
              color: PaperColors.stamp,
            ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Text(
              _phaseDDayLabel(date),
              style: TextStyle(
                fontSize: context.sp(12),
                fontWeight: FontWeight.w900,
                color: PaperColors.stamp,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              phase.phase,
              style: TextStyle(
                fontSize: context.sp(14),
                fontWeight: FontWeight.w800,
                color: PaperColors.ink,
              ),
            ),
            const Spacer(),
            Text(
              dateText,
              style: TextStyle(
                fontSize: context.sp(13),
                color: PaperColors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 달력 다이얼로그. [start]~[end]가 걸친 달(1개 또는 최대 2개)을 세로로
/// 나열해 보여주고, 해당 날짜들을 [highlight] 색의 둥근 사각형으로 칠합니다.
/// 한 주 안에서 연속된 날짜는 사이 여백 없이 하나로 이어져 칠해집니다.
class _CalendarDialog extends StatelessWidget {
  final String title;
  final DateTime start;
  final DateTime end;
  final Color highlight;

  const _CalendarDialog({
    required this.title,
    required this.start,
    required this.end,
    required this.highlight,
  });

  /// 범위가 걸친 달들(최대 2개).
  List<DateTime> get _months {
    final list = <DateTime>[];
    var m = DateTime(start.year, start.month);
    final last = DateTime(end.year, end.month);
    while (!m.isAfter(last) && list.length < 2) {
      list.add(m);
      m = DateTime(m.year, m.month + 1);
    }
    return list;
  }

  bool _on(DateTime d) => !d.isBefore(start) && !d.isAfter(end);

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: PaperColors.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: context.sp(16),
                      fontWeight: FontWeight.w900,
                      color: PaperColors.ink,
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    behavior: HitTestBehavior.opaque,
                    child: Icon(
                      Icons.close_rounded,
                      size: context.sp(20),
                      color: PaperColors.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final m in _months) ...[
                        _monthView(context, m),
                        const SizedBox(height: 16),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _monthView(BuildContext context, DateTime month) {
    const weekdays = ['일', '월', '화', '수', '목', '금', '토'];
    final firstWeekday = DateTime(month.year, month.month, 1).weekday % 7;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    // 주 단위(7칸)로 나눕니다. 빈 칸은 null.
    final rows = <List<int?>>[];
    var cur = <int?>[];
    for (var i = 0; i < firstWeekday; i++) {
      cur.add(null);
    }
    for (var d = 1; d <= daysInMonth; d++) {
      cur.add(d);
      if (cur.length == 7) {
        rows.add(cur);
        cur = [];
      }
    }
    if (cur.isNotEmpty) {
      while (cur.length < 7) {
        cur.add(null);
      }
      rows.add(cur);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            '${month.year}년 ${month.month}월',
            style: TextStyle(
              fontSize: context.sp(15),
              fontWeight: FontWeight.w900,
              color: PaperColors.ink,
            ),
          ),
        ),
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Center(
                  child: Text(
                    weekdays[i],
                    style: TextStyle(
                      fontSize: context.sp(11),
                      fontWeight: FontWeight.w700,
                      color: i == 0
                          ? const Color(0xFFE8455E)
                          : (i == 6
                                ? const Color(0xFF3D7BE8)
                                : PaperColors.muted),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(child: _cell(context, month, row, i)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _cell(BuildContext context, DateTime month, List<int?> row, int i) {
    final day = row[i];
    if (day == null) return const SizedBox(height: 36);
    final date = DateTime(month.year, month.month, day);
    final on = _on(date);
    bool nbrOn(int j) {
      if (j < 0 || j > 6) return false;
      final d = row[j];
      return d != null && _on(DateTime(month.year, month.month, d));
    }

    // 연속된 칸은 이어지도록: 좌/우 이웃도 칠해졌으면 그쪽 모서리는 각지게.
    const r = Radius.circular(4);
    final radius = on
        ? BorderRadius.horizontal(
            left: nbrOn(i - 1) ? Radius.zero : r,
            right: nbrOn(i + 1) ? Radius.zero : r,
          )
        : null;
    return Container(
      height: 36,
      alignment: Alignment.center,
      decoration: on
          ? BoxDecoration(color: highlight, borderRadius: radius)
          : null,
      child: Text(
        '$day',
        style: TextStyle(
          fontSize: context.sp(13),
          fontWeight: on ? FontWeight.w900 : FontWeight.w600,
          color: on ? Colors.white : PaperColors.ink,
        ),
      ),
    );
  }
}

/// 정보 타일 하나(공연 기간/공연장/티켓팅). 흰 둥근 카드에 아이콘 + 라벨 +
/// 값. [onTap]이 있으면(공연장) 누를 수 있습니다.
class _InfoTile extends StatelessWidget {
  final Widget icon;
  final String label;

  /// 줄바꿈은 `\n`으로 직접 넘깁니다(예: "예스24 라이브홀\n(구. 악스코리아)") -
  /// 각 줄을 별도 Text로 그려서 줄마다 자기 폭에 맞는 밑줄을 그을 수 있게 합니다.
  final String value;
  final double scale;
  final VoidCallback? onTap;

  /// true면 마지막 줄에만 밑줄(예: "팬클럽 선예매\nD-67"에서 D-67만).
  /// false(기본)면 [onTap]이 있을 때 모든 줄에 밑줄.
  final bool underlineLastLineOnly;

  const _InfoTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.scale,
    this.onTap,
    this.underlineLastLineOnly = false,
  });

  // [백엔드 수정] 타일 안 글자 폭. 카드 폭 350k에서 좌우 여백 18k씩, 타일 사이 10k씩,
  // 타일 안 좌우 여백 4k씩과 테두리를 뺀 값(_infoTiles 배치를 바꾸면 같이 바꿀 것).
  double get _lineWidth => (314 * scale - 20 * scale) / 3 - 8 * scale - 2;

  @override
  Widget build(BuildContext context) {
    final k = scale;
    final lines = value.split('\n');
    return GestureDetector(
      onTap: onTap,
      behavior: onTap != null
          ? HitTestBehavior.opaque
          : HitTestBehavior.deferToChild,
      child: Container(
        padding: EdgeInsets.symmetric(vertical: 12 * k, horizontal: 4 * k),
        decoration: BoxDecoration(
          color: PaperColors.tile,
          borderRadius: BorderRadius.circular(4 * k),
          border: Border.all(color: PaperColors.ink.withValues(alpha: 0.10)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 28 * k,
              child: Center(child: icon),
            ),
            SizedBox(height: 7 * k),
            Text(
              label,
              style: TextStyle(
                fontSize: context.sp(11),
                fontWeight: FontWeight.w700,
                color: PaperColors.muted,
              ),
            ),
            SizedBox(height: 4 * k),
            // [백엔드 수정]
            // `\n`으로 나뉜 줄마다 따로 그려 줄마다 자기 폭의 밑줄을 가짐.
            for (final (i, line) in lines.indexed) ...[
              if (i > 0) SizedBox(height: 2 * k),
              _InfoTileLine(
                text: line,
                maxWidth: _lineWidth,
                underline:
                    onTap != null &&
                    (!underlineLastLineOnly || i == lines.length - 1),
                style: TextStyle(
                  fontSize: context.sp(12),
                  fontWeight: FontWeight.w800,
                  color: PaperColors.ink,
                  height: 1.25,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// [_InfoTile] 값의 줄 하나. [underline]이면 이 줄 자신의 폭에 맞춰서만
/// 밑줄을 긋습니다(다른 줄과 폭을 공유하지 않음).
class _InfoTileLine extends StatelessWidget {
  final String text;
  final bool underline;
  final TextStyle style;

  // 줄이 들어갈 폭 - 타일들이 IntrinsicHeight 안이라 LayoutBuilder를 못 써서 계산값을 받음
  final double maxWidth;

  const _InfoTileLine({
    required this.text,
    required this.underline,
    required this.style,
    required this.maxWidth,
  });

  // 줄어들 수 있는 최소 배율 - 이보다 작아지면 읽기 힘들어 그냥 줄바꿈함
  static const _minScale = 0.75;

  @override
  Widget build(BuildContext context) {
    final text = _keepWords(this.text);
    final fitted = _fitStyle(context);
    final label = Text(
      text,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: fitted,
    );
    if (!underline) return label;
    // [백엔드 수정]
    // 실제로 그려진 줄마다 그 줄 글자 폭만큼만 밑줄을 그음(페인트 때 Text와 같은 조건으로 줄 계산).
    return CustomPaint(
      foregroundPainter: _LineUnderlinePainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(fitted),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        color: PaperColors.ink,
      ),
      child: label,
    );
  }

  // [백엔드 수정]
  // 타일 폭보다 긴 낱말이 있으면 글자를 조금 줄여 낱말 중간 줄바꿈("(화랑/홀))")을 막음.
  // 괄호로 시작하는 줄("(구. 악스코리아)")은 통째로 한 덩어리로 봐서 한 줄에 둠.
  TextStyle _fitStyle(BuildContext context) {
    final fontSize = style.fontSize;
    if (fontSize == null || maxWidth <= 0) return style;
    final base = DefaultTextStyle.of(context).style.merge(style);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final units = text.startsWith('(') ? [text] : text.split(' ');
    var widest = 0.0;
    for (final unit in units) {
      // 실제로 그리는 글자(낱말 안 WORD JOINER 포함)로 재야 폭이 맞음
      final painter = TextPainter(
        text: TextSpan(text: _keepWords(unit), style: base),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    // 반올림 오차로 끝 글자 하나가 넘어가지 않게 여유를 둠
    final room = maxWidth - 4;
    if (widest <= room) return style;
    final scale = (room / widest).clamp(_minScale, 1.0);
    return style.copyWith(fontSize: fontSize * scale);
  }
}

class _LineUnderlinePainter extends CustomPainter {
  final TextSpan text;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final Color color;

  const _LineUnderlinePainter({
    required this.text,
    required this.textDirection,
    required this.textScaler,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final painter = TextPainter(
      text: text,
      textAlign: TextAlign.center,
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: size.width + 0.01);
    final lines = painter.computeLineMetrics();
    painter.dispose();
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (final line in lines) {
      final bottom = line.baseline + line.descent;
      final y = bottom > size.height - 0.5 ? size.height - 0.5 : bottom;
      canvas.drawLine(
        Offset(line.left, y),
        Offset(line.left + line.width, y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LineUnderlinePainter old) => true;
}

/// 달력 아이콘 + 날짜 숫자(있으면). 공연 기간 타일용.
class _CalendarDayIcon extends StatelessWidget {
  final int? day;
  final double scale;

  const _CalendarDayIcon({required this.day, required this.scale});

  @override
  Widget build(BuildContext context) {
    final k = scale;
    return Stack(
      alignment: Alignment.center,
      children: [
        Icon(
          Icons.calendar_today_rounded,
          size: 26 * k,
          color: PaperColors.ink,
        ),
        if (day != null)
          Padding(
            padding: EdgeInsets.only(top: 4 * k),
            child: Text(
              '$day',
              style: TextStyle(
                fontSize: context.sp(9),
                fontWeight: FontWeight.w900,
                color: PaperColors.ink,
              ),
            ),
          ),
      ],
    );
  }
}

// [백엔드 수정]
// KOPIS 예매처(ticketingLinks)만 버튼으로 표시, 로직은 vendor_ticketing_buttons.dart로 공용화.
// 비어있으면 섹션 숨김.
class _VendorButtons extends StatelessWidget {
  const _VendorButtons({required this.ticketingLinks, required this.scale});

  final Map<String, String>? ticketingLinks;
  final double scale;

  static double estimatedHeight(int count, double k) {
    if (count <= 0) return 0;
    return (1 + 14 + 16 + 10 + count * (52 + 9)) * k;
  }

  @override
  Widget build(BuildContext context) {
    final links = ticketingLinks;
    if (links == null || links.isEmpty) return const SizedBox.shrink();
    final k = scale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(height: 1, color: PaperColors.ink.withValues(alpha: 0.10)),
        SizedBox(height: 14 * k),
        SizedBox(
          width: double.infinity,
          child: Text(
            '예매처 바로가기',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: context.sp(13),
              fontWeight: FontWeight.w800,
              color: PaperColors.muted,
            ),
          ),
        ),
        SizedBox(height: 10 * k),
        // 예매처가 여러 곳이면 바로 아래에 세로로 쌓습니다.
        for (final entry in links.entries) ...[
          VendorTicketingButton(
            vendor: entry.key,
            scale: k,
            onTap: () => openVendorTicketing(entry.key, entry.value),
          ),
          SizedBox(height: 9 * k),
        ],
      ],
    );
  }
}

/// 상세 카드 위 양쪽 모서리에 마스킹테이프 두 장을 붙입니다.
class _TapedPaper extends StatelessWidget {
  const _TapedPaper({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      // 바깥 폭 제약을 카드에 그대로 넘김(loose면 카드가 좁아져 왼쪽으로 쏠림)
      fit: StackFit.passthrough,
      children: [
        child,
        const Positioned(
          top: -8,
          left: 18,
          child: MaskingTape(
            tint: PaperColors.tapeRose,
            width: 64,
            height: 17,
            angle: -0.18,
          ),
        ),
        const Positioned(
          top: -8,
          right: 18,
          child: MaskingTape(width: 64, height: 17, angle: 0.14),
        ),
      ],
    );
  }
}
