import '../widgets/diary_page_indicator.dart';
import 'dart:async';
import '../widgets/news_card_reason.dart';
import '../widgets/app_network_image.dart';
import '../services/news_list_service.dart';
import '../services/news_card_identity.dart';
import '../services/news_ad_service.dart';
import '../services/news_page_layout.dart';
import '../widgets/news_ad_card.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:ticketdiary/models/news_model.dart';
import 'package:ticketdiary/services/api_client.dart';
import 'package:ticketdiary/services/favorites_store.dart';
import 'package:ticketdiary/services/social_service.dart';
import 'package:ticketdiary/services/sound_effect_service.dart';
import 'package:ticketdiary/screen/diary_screen.dart'
    show buildUpcomingTicketLandscapePanel;
import 'package:ticketdiary/widgets/carousel_slide_transition.dart';
import 'package:ticketdiary/widgets/dday_stamp.dart';
import 'package:ticketdiary/widgets/diary_landscape_cover_panel.dart';
import 'package:ticketdiary/widgets/diary_page_frame.dart';
import 'package:ticketdiary/widgets/diary_tab_flip_route.dart';
import 'package:ticketdiary/widgets/news_pull_tab.dart';
import 'package:ticketdiary/widgets/paper_style.dart';
import 'package:ticketdiary/widgets/poster_background.dart';
import 'package:ticketdiary/widgets/diary_tabs.dart';
import 'package:ticketdiary/widgets/pressable_scale.dart';
import 'package:ticketdiary/widgets/responsive_text.dart';
import 'package:ticketdiary/widgets/tab_nav_coordinator.dart';

import 'favorite_pinned_settings_screen.dart';
import 'news_detail_overlay.dart';

// =============================================================================
// [소식 탭] 카드 두 소스를 같은 형식(_PolaroidCard)으로 합쳐서 보여줍니다.
// 1. 찜한 공연 — 백엔드 매칭 없이, 순수 로컬 찜 목록(FavoritesStore)을 그대로
//    카드로 만듭니다(NewsModel.fromFavoritedConcert). 그래서 항상 "찜한 그
//    공연"만 정확히 나타납니다.
// 2. 백엔드 `GET /social/feed` — "서버에 저장된 아티스트 팔로우 목록" 기준으로
//    생성되므로, 조회 전에 로컬 찜 아티스트 목록을 서버에 동기화합니다.
// =============================================================================

class NewsScreen extends StatefulWidget {
  const NewsScreen({super.key, this.adPool});

  /// Optional pool for integration tests. This screen owns and disposes it.
  final NewsAdPool? adPool;

  @override
  State<NewsScreen> createState() => _NewsScreenState();
}

/// 소식 페이지 ↔ 찜/아티스트 패널을 오가는 "페이지 조각(풀탭)" 전환 단계.
/// 전환은 액자 창 안에서 아래 페이지만 가로로 밀려 넘어가는 캐러셀 방식.
///
/// - [news]: 소식 그리드만 보임(풀탭은 왼쪽 끝).
/// - [toFav]: 풀탭이 오른쪽으로 이동하며 소식 페이지가 오른쪽으로 밀려나가고
///   왼쪽부터 찜 패널이 들어옴.
/// - [fav]: 찜/아티스트 패널만 보임(풀탭은 오른쪽 끝).
/// - [loading]: 풀탭을 다시 눌러 최신 소식을 준비하는 동안. 전환은 멈추고
///   로딩 표시는 풀탭 하트의 시계방향 쐐기 회전이 대신함.
/// - [toNews]: 최신 소식이 준비되면 풀탭이 왼쪽으로 돌아오며 찜 패널이
///   왼쪽으로 나가고 오른쪽에서 소식 페이지가 들어옴.
enum _FlipPhase { news, toFav, fav, loading, toNews }

class _NewsScreenState extends State<NewsScreen> with TickerProviderStateMixin {
  static const Color _paperColor = Color(0xFFF4F1E1);

  /// 다른 탭과 동일한 페이지 규격을 사용합니다.
  static const double _pageTop = DiaryPageFrame.defaultPageTop;
  static const double _pullTabHeight = 29;

  late Future<List<NewsModel>> _newsFuture;
  late NewsAdPool _ads;
  void _onAdsReady() {
    // Only fill reserved cards; page contents and the reading position stay put.
    if (mounted) setState(() {});
  }

  void _resetAdsForPrivacy() {
    if (!mounted) return;
    _ads.removeListener(_onAdsReady);
    _ads.dispose();
    setState(() {
      _ads = NewsAdPool()..addListener(_onAdsReady);
    });
  }

  void _requestNearbyAds(List<List<NewsPageEntry>> pages, int currentPage) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final page in [currentPage, currentPage + 1]) {
        if (page < pages.length &&
            page.isOdd &&
            pages[page].where((entry) => entry.news != null).length >= 3) {
          unawaited(_ads.request(page));
        }
      }
    });
  }

  final SocialService _socialService = SocialService();

  /// 카드 확장 애니메이션의 시작 Rect를 구하기 위한, 카드 항목별 key.
  /// 다이어리의 [TicketData.overlayKey]처럼 인덱스가 아니라 카드
  /// 인스턴스([NewsModel])에 귀속시켜, 목록이 재정렬/새로고침돼도 엉뚱한
  /// 카드의 키를 재사용하지 않도록 합니다.
  final Map<NewsModel, GlobalKey> _cardKeysByItem = {};

  GlobalKey _cardKeyFor(NewsModel item) =>
      _cardKeysByItem.putIfAbsent(item, () => GlobalKey());

  /// 오버레이가 떠 있는 동안 "숨김" 대상으로 지정된 카드의 key. 다이어리
  /// 티켓 오버레이의 `_overlayHiddenRegionKey`/`_hideWhileOverlayOpen`과
  /// 완전히 같은 방식으로, 오버레이가 열려 있는 동안 그리드의 실제 카드를
  /// 투명하게 감춰서(오버레이의 축소 상태 복사본과 겹쳐 보이지 않게) 실제
  /// 티켓을 눌렀을 때와 같은 느낌을 냅니다.
  Key? _overlayHiddenRegionKey;

  Widget _hideWhileOverlayOpen({
    required Key regionKey,
    required Widget child,
  }) {
    final hidden = _overlayHiddenRegionKey == regionKey;
    return IgnorePointer(
      ignoring: hidden,
      child: Opacity(opacity: hidden ? 0.0 : 1.0, child: child),
    );
  }

  // ─── 풀탭 전환 상태 ───────────────────────────────────────────────
  /// 풀탭 위치이자 체커보드 진행도의 원천. 0.0=소식/왼쪽, 1.0=찜/오른쪽.
  late final AnimationController _slide;
  SoundPlayback? _pageShiftSound;

  /// 로딩 중 풀탭 하트에 보여주는 시계방향 쐐기 반복 애니메이션(한 바퀴가
  /// "사라짐 절반 + 나타남 절반"). 로딩이 아닐 때는 그냥 0에서 멈춰 있어
  /// 하트가 평소처럼 온전히 보입니다.
  late final AnimationController _heartWipe;

  /// 소식 로딩 중 "유리에 강한 빛 반사가 껴서 내용이 안 보이는" 백색 글레어
  /// 오버레이의 페이드. 0.0=글레어가 꽉 차 하얗게 가림(로딩 중), 1.0=글레어가
  /// 완전히 걷혀 카드가 보임. 로딩이 끝나면 0→1로 부드럽게 걷습니다.
  late final AnimationController _glassReveal;

  /// 소식 페이지 조각이 페이지 뒤에 숨어 있다가 로딩 완료 후 위로 올라오는
  /// 애니메이션. 0.0=조각 높이만큼 아래, 1.0=현재 위치.
  late final AnimationController _pullTabReveal;

  /// [백엔드 수정] 풀탭 조각 위치(화면 좌표)를 읽는 키 - 탭 전환 때 조각만 잘라 내려보냄.
  final GlobalKey _pullTabPieceKey = GlobalKey(debugLabel: 'newsPullTabPiece');

  // 올라오는 중(소식 탭에 막 들어와 0.36초 안)이어도 다 올라온 자리를 돌려줌 - 그 자리를 잘라 내려보내면
  // 반쯤 올라온 모습 그대로 내려감. 예전엔 null이라 그때 넘기면 연출 없이 한 번에 사라졌음
  Rect? _pullTabScreenRect() {
    final reveal = _pullTabReveal.value.clamp(0.0, 1.0);
    if (reveal <= 0) return null;
    final box = _pullTabPieceKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    // NewsPullTabOverlay와 같은 계산: 조각은 높이 × (1 - lift)만큼 아래로 내려가 있음
    final lift = Curves.easeOutCubic.transform(reveal);
    final rect = box.localToGlobal(Offset.zero) & box.size;
    return rect.translate(0, -box.size.height * (1 - lift));
  }

  _FlipPhase _phase = _FlipPhase.news;

  /// 찜 패널은 전환/로딩 여러 단계에 걸쳐 살아 있어야(검색어·찜 토글 유지)
  /// 하므로, 같은 GlobalKey로 만들어 트리 위치가 바뀌어도 State가 유지되게
  /// 합니다.
  final GlobalKey _favPanelKey = GlobalKey();

  /// 소식 본문(FutureBuilder)도 같은 이유로 GlobalKey를 씁니다 — 없으면
  /// toNews(체커보드 전환 안, AnimatedBuilder 아래)에서 news(바로 반환)로
  /// 단계가 바뀔 때 부모 트리 모양이 완전히 달라져 Flutter가 기존
  /// FutureBuilder를 재사용하지 못하고 새로 마운트합니다. 새로 마운트된
  /// FutureBuilder는 future가 이미 resolve된 상태여도 첫 프레임엔 항상
  /// "로딩 중"으로 시작해(다음 프레임에야 데이터로 갱신) — 소식으로 돌아온
  /// 직후 카드들이 아주 잠깐 사라졌다 나타나는 깜빡임의 원인이었습니다.
  final GlobalKey _newsBodyKey = GlobalKey();
  PageController? _newsPageController;
  int? _newsPageTarget;
  String? _visibleCardKey;
  Timer? _newsRefreshTimer;

  /// 소식 페이지 (지금 장, 전체 장 수) - 아래 넘김 힌트가 씀. 전체 1장 이하면 힌트 숨김.
  final ValueNotifier<(int, int)> _newsPageInfo = ValueNotifier((0, 0));

  // [백엔드 수정] 소식 탭에 있을 때 푸시로 공연이 지정되면 다시 그려서 그 카드를 찾게 함.
  void _onTargetRequested() {
    if (mounted) setState(() {});
  }

  void _onNewsListUpdated() {
    final items = NewsListService.updates.value;
    if (mounted && items != null) {
      setState(() {
        _newsFuture = Future.value(items);
      });
    }
  }

  void _consumeNewsTarget({required bool missing}) {
    final nav = TabNavCoordinator.instance;
    final requested =
        nav.pendingNewsCardKey != null ||
        nav.pendingNewsConcertId != null ||
        nav.pendingNewsConcertName != null;
    nav.pendingNewsCardKey = null;
    nav.pendingNewsConcertId = null;
    nav.pendingNewsConcertName = null;
    if (!missing || !requested) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          child: PaperNotice(
            icon: Icons.search_off_rounded,
            title: '소식을 찾지 못했어요',
            body: '변경되었거나 더 이상 표시되지 않는 소식이에요\n최신 목록을 확인해주세요',
            actionLabel: '확인',
            onAction: () => Navigator.pop(context),
          ),
        ),
      );
    });
  }

  /// 복귀 시 최신 소식 로딩이 너무 오래 걸리면(백엔드 오류 등) 기존
  /// 데이터로라도 소식으로 되돌아오게 하는 안전 타임아웃.
  Timer? _returnTimeout;

  /// 최신 소식(또는 타임아웃 시 기존 데이터)이 준비됐는지. true가 되어도
  /// 곧바로 전환하지 않고, 지금 돌고 있는 하트 바퀴가 끝나 하트가 온전히
  /// 채워지는 순간([_onHeartWipeStatus])에 맞춰 전환합니다.
  bool _returnDataReady = false;
  Future<List<NewsModel>>? _returnReadyFuture;

  @override
  void initState() {
    super.initState();
    _ads = (widget.adPool ?? NewsAdPool())..addListener(_onAdsReady);
    NewsAdService.instance.privacyRevision.addListener(_resetAdsForPrivacy);
    _slide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
    )..addStatusListener(_onSlideStatus);
    _heartWipe = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..addStatusListener(_onHeartWipeStatus);
    // 0.0에서 시작 = 진입하자마자 유리가 하얗게 껴 있는 상태.
    _glassReveal = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 750),
    );
    _pullTabReveal = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
      // [백엔드 수정] 퇴장(reverse)은 페이지 넘김 전에 다 재생되길 기다리므로
      // 진입보다 짧게 잡아 전체 체감 시간을 다른 탭 전환과 비슷하게 맞춤.
      reverseDuration: const Duration(milliseconds: 200),
    );
    TabNavCoordinator.instance.currentTab.addListener(_onCurrentTabChanged);
    TabNavCoordinator.instance.isTransitioning.addListener(
      _onTabTransitionChanged,
    );
    // [백엔드 수정] 풀탭이 다 접힌 뒤 넘기던 것(약 0.25초 지연) 끔 - 미리 찍은 화면에
    // 풀탭이 같이 찍혀 종이와 함께 넘어감.
    // TabNavCoordinator.instance.registerExitTransition(
    //   DiaryTab.news,
    //   () => _pullTabReveal.reverse(),
    // );
    // 대신 앞으로 넘김(결산·설정)에서 넘김과 동시에 풀탭이 페이지 뒤로 내려가게 위치만 알려 줌.
    DiaryTabFlipTransition.registerSlideAway(DiaryTab.news, _pullTabScreenRect);

    // 화면 초기화 시 데이터 호출 시작. 진입 시 페이지 넘김은 이제 이
    // 로딩을 기다리지 않고 곧바로 이 화면을 드러내며, 로딩 중에는 아래
    // 소식 본문 위에 백색 유리 글레어를 씌웠다가 로딩이 끝나면 걷어냅니다.
    // 진입 시 캐시 대신 최신 목록을 조회합니다.
    // [백엔드 수정] 마지막으로 받은 목록이 있으면 바로 보여주고 최신 목록은 뒤에서 받아 바꿈.
    final latest = NewsListService.latest;
    _newsFuture = latest != null ? Future.value(latest) : _loadNews();
    if (latest != null) {
      unawaited(_loadNews().catchError((Object _) => <NewsModel>[]));
    }
    NewsListService.updates.addListener(_onNewsListUpdated);
    TabNavCoordinator.instance.targetRequested.addListener(_onTargetRequested);
    _newsRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_phase == _FlipPhase.news &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_loadNews().catchError((Object _) => <NewsModel>[]));
      }
    });
    _armGlassReveal(_newsFuture);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _onTabTransitionChanged();
    });
  }

  @override
  void dispose() {
    _newsRefreshTimer?.cancel();
    NewsAdService.instance.privacyRevision.removeListener(_resetAdsForPrivacy);
    _ads.removeListener(_onAdsReady);
    _ads.dispose();
    _newsPageInfo.dispose();
    NewsListService.updates.removeListener(_onNewsListUpdated);
    TabNavCoordinator.instance.targetRequested.removeListener(
      _onTargetRequested,
    );
    _pageShiftSound?.stop();
    _returnTimeout?.cancel();
    TabNavCoordinator.instance.currentTab.removeListener(_onCurrentTabChanged);
    TabNavCoordinator.instance.isTransitioning.removeListener(
      _onTabTransitionChanged,
    );
    TabNavCoordinator.instance.registerExitTransition(DiaryTab.news, null);
    DiaryTabFlipTransition.registerSlideAway(DiaryTab.news, null);
    _slide.dispose();
    _heartWipe.dispose();
    _glassReveal.dispose();
    _pullTabReveal.dispose();
    _newsPageController?.dispose();
    super.dispose();
  }

  // [백엔드 수정] 실제 트리거는 registerExitTransition(initState)이라 이미
  // reverse() 끝난 뒤 호출됨 - 등록 안 된 경로 대비 폴백(중복 호출 무해).
  void _onCurrentTabChanged() {
    if (TabNavCoordinator.instance.currentTab.value != DiaryTab.news) {
      _pullTabReveal.reverse();
    }
  }

  void _onTabTransitionChanged() {
    final tabNav = TabNavCoordinator.instance;
    if (tabNav.currentTab.value == DiaryTab.news &&
        !tabNav.isTransitioning.value) {
      _pullTabReveal.forward();
    }
  }

  /// [future] 조회가 진행되는 동안 유리 글레어를 꽉 채웠다가(값 0), 조회가
  /// 끝나면 부드럽게 걷어냅니다(0→1). 첫 진입과 "다시 시도"에서만 씁니다 —
  /// 백그라운드 갱신·찜 복귀는 각자의 방식이 있어 글레어를 다시 씌우지
  /// 않습니다.
  void _armGlassReveal(Future<List<NewsModel>> future) {
    _glassReveal.value = 0.0;
    _pullTabReveal.value = 0.0;
    unawaited(
      future.whenComplete(() {
        if (!mounted) return;
        _glassReveal.forward();
      }),
    );
  }

  void _onSlideStatus(AnimationStatus status) {
    if (status == AnimationStatus.forward ||
        status == AnimationStatus.reverse) {
      _pageShiftSound?.stop();
      _pageShiftSound = SoundEffectService.instance.start(
        SoundEffect.pageShift,
      );
    } else {
      _pageShiftSound?.stop();
    }
    if (status == AnimationStatus.completed) {
      // 오른쪽 끝 도착 → 찜 패널만 남김.
      if (_phase == _FlipPhase.toFav) {
        setState(() => _phase = _FlipPhase.fav);
      }
    } else if (status == AnimationStatus.dismissed) {
      // 왼쪽 끝 복귀 → 소식만 남김.
      if (_phase == _FlipPhase.toNews) {
        setState(() => _phase = _FlipPhase.news);
      }
    }
  }

  /// 하트 쐐기 바퀴가 한 번 끝날 때마다(=하트가 온전히 채워지는 순간)
  /// 불립니다. 최신 소식이 아직 준비 안 됐으면 곧바로 새 바퀴를 돌려
  /// 계속 로딩 표시를 이어가고, 준비됐으면 바로 이 "온전히 채워진" 순간에
  /// 맞춰 실제 전환을 시작합니다 — 애니메이션이 어중간한 채로 뚝 끊기지
  /// 않습니다.
  void _onHeartWipeStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (!mounted || _phase != _FlipPhase.loading) return;
    if (_returnDataReady) {
      _revealFreshNews(_returnReadyFuture!);
    } else {
      _heartWipe.forward(from: 0);
    }
  }

  /// 풀탭 조각을 눌렀을 때. 위치(단계)에 따라 앞으로 가거나 되돌아옵니다.
  void _onPullTab() {
    switch (_phase) {
      case _FlipPhase.news:
        setState(() => _phase = _FlipPhase.toFav);
        _slide.forward(from: 0);
      case _FlipPhase.fav:
        _startReturnToNews();
      case _FlipPhase.toFav:
      case _FlipPhase.toNews:
      case _FlipPhase.loading:
        // 전환/로딩 중엔 눌림 무시.
        break;
    }
  }

  /// 찜 패널에서 풀탭을 눌러 소식으로 되돌아가는 흐름의 시작.
  ///
  /// 찜 변경은 이미 [FavoritesStore]에 실시간 반영돼 있으므로, 여기서 그
  /// 변경을 기준으로 최신 소식을 새로 불러옵니다("적용"). 로딩되는 동안엔
  /// 전환을 멈추고 풀탭 하트를 시계방향 쐐기로 반복 회전시켜 로딩 중임을
  /// 보여주다가, 데이터가 준비되면(또는 타임아웃되면) 지금 돌고 있는
  /// 하트 바퀴가 끝나는 순간([_onHeartWipeStatus])에 맞춰 역체커보드로
  /// 최신 소식을 드러냅니다.
  void _startReturnToNews() {
    setState(() => _phase = _FlipPhase.loading);
    _returnDataReady = false;
    _returnReadyFuture = null;
    _heartWipe.forward(from: 0);

    void markReady(Future<List<NewsModel>> future) {
      if (!mounted || _returnDataReady) return;
      _returnDataReady = true;
      _returnReadyFuture = future;
      _returnTimeout?.cancel();
    }

    _returnTimeout?.cancel();
    _returnTimeout = Timer(const Duration(seconds: 10), () {
      // 타임아웃: 기존 데이터로라도 소식으로 복귀합니다.
      markReady(_newsFuture);
    });

    // [백엔드 수정] 소식 탭 캐싱을 껐으므로(위 initState 참고) 여기도 동일하게 직접 호출.
    _loadNews()
        .then((items) => markReady(Future.value(items)))
        .catchError((Object e) => markReady(Future.error(e)));
  }

  void _revealFreshNews(Future<List<NewsModel>> future) {
    setState(() {
      _newsFuture = future;
      _phase = _FlipPhase.toNews;
    });
    _slide.reverse(from: 1); // 1 → 0: 풀탭이 왼쪽으로 돌아오며 역체커보드.
  }

  Future<List<NewsModel>> _loadNews() => NewsListService().load();

  // [백엔드 수정] 지금 장 앞뒤 장 포스터를 미리 디코드 - 넘길 때 자리표시·페이드 없이 바로 보이게.
  void _precacheAround(List<List<NewsPageEntry>> pages, int page) {
    final urls = <String>[
      for (final p in [page - 1, page + 1])
        if (p >= 0 && p < pages.length)
          ...pages[p]
              .where((entry) => entry.news != null)
              .map((entry) => entry.news!.imageUrl),
    ];
    unawaited(
      AppNetworkImage.precache(
        urls,
        decodeWidth: AppNetworkImage.newsPosterDecodeWidth,
      ),
    );
  }

  /// 카드를 누르는 시점부터 오버레이가 완전히 닫히는 시점까지의 흐름을
  /// 다이어리 티켓 오버레이([_DiaryScreenState]의 "공연 전"/"공연 후" 티켓
  /// 탭 처리)와 동일한 4단계로 맞춥니다:
  /// 1) 카드의 현재 화면상 Rect를 구하고,
  /// 2) 그 카드를 "숨김" 대상으로 지정(실제 카드가 즉시 투명해짐),
  /// 3) 오버레이를 띄우고 닫힐 때까지 기다렸다가,
  /// 4) 숨김을 해제해 실제 카드를 다시 보여줍니다(이미 오버레이는 사라진
  ///    뒤라 겹쳐 보이지 않습니다).
  Future<void> _openNewsDetail(
    NewsModel item,
    GlobalKey cardKey,
    double angle,
  ) async {
    final ctx = cardKey.currentContext;
    if (ctx == null) return;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    // [백엔드 수정]
    // 모서리 대신 중심점으로 계산 - PressableScale의 탭 애니메이션(중심
    // 기준 확대/축소)이 아직 진행 중이면 모서리 좌표가 흔들림.
    final center = box.localToGlobal(box.size.center(Offset.zero));
    final startRect = Rect.fromCenter(
      center: center,
      width: box.size.width,
      height: box.size.height,
    );

    // 안 읽은 소식이면: 화면에서 먼저 읽음으로 바꾸고(NEW 배지 제거),
    // 서버에도 읽음 처리를 보냅니다(실패해도 다음 조회에서 다시 미읽음으로 올 뿐).
    final feedId = item.id;
    if (feedId != null && !item.isRead) {
      setState(() => item.isRead = true);
      unawaited(_socialService.markFeedRead(feedId).catchError((_) {}));
    }

    setState(() => _overlayHiddenRegionKey = cardKey);
    await NewsDetailOverlay.show(
      context,
      startRect: startRect,
      collapsedCard: _PolaroidCard(data: item, angle: angle),
      news: item,
      // [백엔드 수정]
      // 카드 자체 context(ctx)로 조회한 배율을 그대로 넘김.
      frameScale: DiaryFrameScale.maybeOf(ctx) ?? diaryScaleFromMediaQuery(ctx),
    );
    if (mounted) setState(() => _overlayHiddenRegionKey = null);
  }

  // [백엔드 수정] 결산 캘린더에서 소식을 눌러 들어오면 그 카드 상세까지 자동으로 엶.
  // 탭 전환·로딩 글레어가 끝나야 카드 위치가 고정되고 내용도 보여서 그때까지 기다림
  NewsModel? _autoOpenItem;

  Future<void> _openPendingNews() async {
    final item = _autoOpenItem;
    if (item == null) return;
    for (var i = 0; i < 80 && mounted; i++) {
      if (!TabNavCoordinator.instance.isTransitioning.value &&
          _glassReveal.isCompleted &&
          _phase == _FlipPhase.news) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !identical(_autoOpenItem, item)) return;
    _autoOpenItem = null;
    if (_phase != _FlipPhase.news) return;
    await _openNewsDetail(item, _cardKeyFor(item), _cardAngle(_cardSlot(item)));
  }

  // 페이지 안 카드 자리(0~3)
  int _cardSlot(NewsModel item) => _orderedNews.indexOf(item) % 4;

  static double _cardAngle(int slot) => switch (slot) {
    0 => -0.02,
    1 => 0.015,
    2 => 0.012,
    _ => -0.015,
  };

  List<NewsModel> _orderedNews = const [];

  @override
  Widget build(BuildContext context) {
    return DiaryPageFrame(
      isTabRoot: true,
      pageTop: _pageTop,
      sideTabs: buildDiarySideTabs(context, active: DiaryTab.news),
      landscapeCompanionPanel: DiaryLandscapeCoverPanel(
        child: buildUpcomingTicketLandscapePanel(),
      ),
      // 페이지 상단 경계에 "페이지 뒤에서" 끼워 올린 풀탭 손잡이(빨간 하트 +
      // 방향 화살표). 우측 인덱스 탭과 같은 원리로, 경계선 위로 삐져나온
      // 부분만 보입니다.
      frameBehindPage: NewsPullTabOverlay(
        slide: _slide,
        onTap: _onPullTab,
        pageTop: _pageTop,
        heartWipe: _heartWipe,
        reveal: _pullTabReveal,
        pieceKey: _pullTabPieceKey,
      ),
      frameAbovePage: NewsPullTabHitAreaOverlay(
        slide: _slide,
        reveal: _pullTabReveal,
        onTap: _onPullTab,
        pageTop: _pageTop,
        topHitTestInset: _pullTabHeight,
      ),
      frameAbovePageTopOverflow: _pullTabHeight,
      child: Container(color: _paperColor, child: _buildFlipBody()),
    );
  }

  /// 페이지 여백을 고정된 "액자 테두리"로 남기고, 그 안쪽 창에서만 내용이
  /// 캐러셀로 슬라이드하도록 감쌉니다.
  Widget _buildFlipBody() {
    return _NewsFrame(
      pageInfo: _phase == _FlipPhase.news ? _newsPageInfo : null,
      child: _buildWindowContent(),
    );
  }

  /// 액자 창 안에 들어갈, 현재 전환 단계별 내용.
  Widget _buildWindowContent() {
    switch (_phase) {
      case _FlipPhase.news:
        return _buildNewsBody();
      case _FlipPhase.fav:
      case _FlipPhase.loading:
        // 찜 패널을 그대로 두고, 로딩 표시는 풀탭 하트의 쐐기 회전
        // 애니메이션([_heartWipe])이 대신합니다.
        return _buildFavPanel();
      case _FlipPhase.toFav:
        // 소식 카드 페이지가 오른쪽으로 밀려나가고, 왼쪽부터 찜/아티스트
        // 검색이 들어옵니다.
        return AnimatedBuilder(
          animation: _slide,
          builder: (context, _) => CarouselSlideTransition(
            from: _buildNewsBody(),
            to: _buildFavPanel(),
            progress: _slide.value,
          ),
        );
      case _FlipPhase.toNews:
        // 반대로 찜 패널이 왼쪽으로 나가고, 오른쪽에서 소식 페이지가
        // 들어옵니다(풀탭이 1→0으로 돌아오는 동안 진행도는 0→1).
        return AnimatedBuilder(
          animation: _slide,
          builder: (context, _) => CarouselSlideTransition(
            from: _buildFavPanel(),
            to: _buildNewsBody(),
            progress: 1 - _slide.value,
            reverse: true,
          ),
        );
    }
  }

  /// 찜/아티스트 패널(같은 GlobalKey로 State 유지). 액자 창 안에 들어가므로
  /// 자체 박스 없이 창에 꽉 차는 모드로 그립니다.
  Widget _buildFavPanel() {
    return FavoritePinnedPanel(key: _favPanelKey, windowMode: true);
  }

  /// 소식 그리드 본문(로딩/에러/빈 상태 포함). GlobalKey 이유는
  /// [_newsBodyKey] 참고.
  Widget _buildNewsBody() {
    return KeyedSubtree(
      key: _newsBodyKey,
      child: Stack(
        fit: StackFit.expand,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              return FutureBuilder<List<NewsModel>>(
                future: _newsFuture,
                builder: (context, snapshot) {
                  // [상태 1] 로딩 중: 내용은 비워 두고(빈 화면), 위에 덮인
                  // 백색 유리 글레어가 "빛 반사로 안 보이는" 상태를 대신
                  // 보여줍니다(스피너 없음).
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData) {
                    return const SizedBox.expand();
                  }

                  // [상태 2] 에러 발생: 실패 원인(오류 코드)과 재시도 버튼.
                  if (snapshot.hasError) {
                    return _buildErrorView(snapshot.error);
                  }

                  // [상태 3] 데이터 없음
                  if (!snapshot.hasData || snapshot.data!.isEmpty) {
                    _consumeNewsTarget(missing: true);
                    _visibleCardKey = null;
                    _newsPageTarget = 0;
                    final oldController = _newsPageController;
                    _newsPageController = null;
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => oldController?.dispose(),
                    );
                    return _buildEmptyView();
                  }

                  // [상태 4] 성공: 리스트 렌더링. 바깥 여백은 이제 액자
                  // 테두리([_NewsFrame])가 담당하므로, 창 안쪽에서는 카드가
                  // 테두리에 딱 붙지 않을 정도의 작은 여백만 둡니다.
                  // [백엔드 수정] 좌우 여백 중 카드 간격 절반(9)은 각 장 안쪽으로 옮김 - 장 사이도
                  // 카드 간격과 같아져 넘길 때 카드가 붙지 않음(카드 크기는 그대로).
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 12 - _newsCardSpacing / 2,
                    ),
                    child: _buildNewsGrid(constraints, snapshot.data!),
                  );
                },
              );
            },
          ),
          // 로딩 중 백색 유리 글레어(내용 위). 로딩이 끝나면 0→1로 걷혀
          // 내용이 자연스럽게 뿌옇게 → 선명하게 드러납니다.
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _glassReveal,
                builder: (context, _) {
                  final revealed = Curves.easeOutCubic.transform(
                    _glassReveal.value,
                  );
                  final glare = 1.0 - revealed; // 1=완전 백색, 0=완전 투명
                  if (glare <= 0.001) return const SizedBox.shrink();
                  return Opacity(opacity: glare, child: const _GlassGlaze());
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 피드 조회 실패 화면. HTTP 오류면 상태 코드를, 그 외(네트워크 순단 등)는
  /// "연결 실패"를 보여주고 재시도 버튼을 제공합니다.
  Widget _buildErrorView(Object? error) {
    // 네트워크 단절 등 HTTP 응답 자체가 없으면 ApiClient가 statusCode -1로
    // 던지므로, 양수 코드일 때만 코드를 그대로 보여줍니다.
    final reason = error is ApiException && error.statusCode > 0
        ? '서버 오류입니다.'
        : '네트워크 오류입니다.';

    return PaperNotice(
      icon: Icons.cloud_off_outlined,
      tapeTint: PaperColors.tapeMustard,
      title: '소식을 불러오지 못했어요',
      body: reason,
      actionLabel: '다시 시도',
      onAction: () {
        // [백엔드 수정] 소식 탭 캐싱을 껐으므로(initState 참고) 여기도 직접 호출.
        setState(() {
          _newsFuture = _loadNews();
        });
        _armGlassReveal(_newsFuture);
      },
    );
  }

  /// 소식이 하나도 없을 때. 찜 패널로 바로 넘어가는 버튼을 둡니다.
  Widget _buildEmptyView() {
    return PaperNotice(
      icon: Icons.favorite_border_rounded,
      tapeTint: PaperColors.tapeRose,
      title: '아직 소식이 없어요',
      body: '좋아하는 아티스트나 공연을 찜하면\n새 공연·예매 소식을 여기 모아드려요',
      actionLabel: '찜하러 가기',
      onAction: _onPullTab,
    );
  }

  static const double _newsCardSpacing = 18;

  Widget _buildNewsGrid(BoxConstraints constraints, List<NewsModel> items) {
    const rowCount = 2;
    const spacing = _newsCardSpacing;
    const firstPageVisualOrder = [0, 2, 1, 3];
    // 이 그리드를 감싸는 Padding(좌우 3 + 각 장 안쪽 9 = 12) 만큼, 실제로 카드가 놓일 폭은
    // [constraints]보다 좌우 12씩(총 24) 더 좁다. 이걸 빼지 않고 계산하면
    // 카드 2열의 실제 폭이 창보다 24 더 커져 오른쪽 카드가 잘려 보인다.
    const outerPadding = 12.0;
    final availableHeight = constraints.maxHeight - outerPadding * 2;

    // 카드를 세로가 아니라 "가로로" 넘겨봅니다(오른쪽으로 스크롤). 창 안에
    // 2행 × 2열 = 4개가 한 화면에 온전히 보이도록, 카드 한 장의 가로폭을
    // 실제 사용 가능한 폭의 절반으로 둡니다. 열이 많아지면 오른쪽으로
    // 스크롤합니다.
    final gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: rowCount,
      crossAxisSpacing: spacing,
      mainAxisSpacing: spacing,
      // The inner grid is vertical. Its main axis is therefore the card
      // height; using the width here made every card only about half as tall
      // as the available page and left the lower half empty.
      mainAxisExtent: (availableHeight - spacing) / 2,
    );

    final ordered = [
      for (final index in firstPageVisualOrder)
        if (index < items.length) items[index],
      ...items.skip(firstPageVisualOrder.length),
    ];
    _orderedNews = ordered;
    // Ad pages use the available width so the native media stays >= 120 dp.
    const adSpacing = 8.0;
    final cardWidth = (constraints.maxWidth - 6 - adSpacing) / 2;
    final cardHeight = (availableHeight - spacing) / 2;
    final canShowAds =
        (widget.adPool != null ||
            (NewsAdConfig.enabled && NewsAdConfig.supported)) &&
        cardWidth >= NewsAdCard.minWidth &&
        cardHeight >= NewsAdCard.minHeight &&
        MediaQuery.textScalerOf(context).scale(12) <= 14.4;
    final pages = buildNewsPages(ordered, reserveAdSlots: canShowAds);
    final pageCount = pages.length;
    final pendingId = TabNavCoordinator.instance.pendingNewsConcertId;
    final pendingName = TabNavCoordinator.instance.pendingNewsConcertName;
    final pendingKey = TabNavCoordinator.instance.pendingNewsCardKey;
    final resolvedIndex = findNewsCard(
      ordered,
      key: pendingKey,
      concertId: pendingId,
      name: pendingName,
    );
    if (resolvedIndex >= 0 &&
        (pendingKey != null || pendingId != null || pendingName != null)) {
      _autoOpenItem = ordered[resolvedIndex];
      unawaited(_openPendingNews());
    }
    final anchorPage = newsPageForKey(pages, _visibleCardKey);
    final resolvedPage = resolvedIndex < 0
        ? -1
        : newsPageForKey(pages, newsCardKey(ordered[resolvedIndex]));
    final targetPage = resolvedPage < 0
        ? (anchorPage >= 0 ? anchorPage : (_newsPageTarget ?? 0)).clamp(
            0,
            pageCount - 1,
          )
        : resolvedPage;
    if (canShowAds) _requestNearbyAds(pages, targetPage);
    _consumeNewsTarget(missing: resolvedIndex < 0);
    if (resolvedIndex >= 0 || anchorPage < 0) {
      _visibleCardKey = newsCardKey(
        resolvedIndex >= 0
            ? ordered[resolvedIndex]
            : pages[targetPage].first.news!,
      );
    }
    if (_newsPageController == null || _newsPageTarget != targetPage) {
      final oldController = _newsPageController;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => oldController?.dispose(),
      );
      _newsPageTarget = targetPage;
      _newsPageController = PageController(initialPage: targetPage);
      if ((pendingId != null || pendingName != null) && resolvedIndex >= 0) {
        TabNavCoordinator.instance.pendingNewsConcertId = null;
        TabNavCoordinator.instance.pendingNewsConcertName = null;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _newsPageInfo.value = (targetPage, pageCount);
    });
    _precacheAround(pages, targetPage);

    return SizedBox.expand(
      child: PageView.builder(
        key: ObjectKey(_newsPageController),
        controller: _newsPageController,
        onPageChanged: (page) {
          _newsPageTarget = page;
          _newsPageInfo.value = (page, pageCount);
          _visibleCardKey = newsCardKey(pages[page].first.news!);
          _precacheAround(pages, page);
          if (canShowAds) _requestNearbyAds(pages, page);
        },
        itemCount: pageCount,
        physics: const PageScrollPhysics(),
        // [백엔드 수정] NEW 도장·그림자가 칸/장 경계에서 잘리지 않게 함(바깥 액자 창이 자름).
        clipBehavior: Clip.none,
        itemBuilder: (context, page) {
          final pageItems = pages[page];
          final hasAd = pageItems.any((entry) => entry.adPage != null);
          return GridView.builder(
            padding: EdgeInsets.symmetric(horizontal: hasAd ? 0 : spacing / 2),
            clipBehavior: Clip.none,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: hasAd
                ? SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: rowCount,
                    crossAxisSpacing: adSpacing,
                    mainAxisSpacing: spacing,
                    mainAxisExtent: cardHeight,
                  )
                : gridDelegate,
            itemCount: pageItems.length,
            itemBuilder: (context, index) {
              final entry = pageItems[index];
              if (entry.adPage != null) {
                return NewsAdCard(
                  key: ValueKey('news-ad-${entry.adPage}'),
                  ad: _ads[entry.adPage!],
                  unavailable: _ads.isUnavailable(entry.adPage!),
                );
              }
              final item = entry.news!;
              final angle = _cardAngle(index % 4);
              final cardKey = _cardKeyFor(item);

              return PressableScale(
                soundEffect: SoundEffect.bookSip,
                onTap: () => unawaited(_openNewsDetail(item, cardKey, angle)),
                pressScale: 0.97,
                tapScale: 1.02,
                child: _hideWhileOverlayOpen(
                  regionKey: cardKey,
                  child: KeyedSubtree(
                    key: cardKey,
                    child: _PolaroidCard(data: item, angle: angle),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// 소식 페이지의 "액자" 프레임. 페이지의 크림 여백을 두껍게 남겨 고정된
/// 테두리로 삼고, 그 안쪽 창([child])에서만 내용이 캐러셀로 슬라이드합니다.
/// 창 가장자리에 진한 안쪽 그림자 + 얇은 테두리선을 얹어, 마치 액자 창
/// 아래로 페이지가 끼워져 있는 듯한 깊이감을 줍니다.
class _NewsFrame extends StatelessWidget {
  final Widget child;

  /// 넘김 힌트용 (지금 장, 전체 장 수). null이면(찜 패널 등) 힌트 숨김.
  final ValueListenable<(int, int)>? pageInfo;

  const _NewsFrame({required this.child, this.pageInfo});

  /// 액자 테두리(여백). 왼쪽은 바인더 링을 피하려 조금 더 둡니다. 위·아래는
  /// 기본(22)보다 50% 키워(33) "뚫려 보이는" 창을 세로로 더 작게 만듭니다 —
  /// 창 높이가 줄면 아래 소식 카드 그리드도 그만큼 자동으로 작아집니다
  /// ([_buildNewsGrid]가 창 높이에 맞춰 카드 크기를 계산).
  static const EdgeInsets _insets = EdgeInsets.fromLTRB(30, 16, 22, 16);
  static const double _windowRadius = 6;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: _insets,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 창: 슬라이드되는 내용(창 밖으로 넘친 부분은 잘라냄).
              ClipRRect(
                borderRadius: BorderRadius.circular(_windowRadius),
                child: child,
              ),
              // 유리 광택(내용 위, 프레임의 일부라 슬라이드해도 고정). 그 아래로
              // 내용이 지나가서 "유리 낀 액자"처럼 보입니다.
              const Positioned.fill(
                child: IgnorePointer(child: _GlassGloss(radius: _windowRadius)),
              ),
              // 액자 안쪽 그림자 + 얇은 테두리(가장 위, 터치는 통과).
              const Positioned.fill(
                child: IgnorePointer(
                  child: _InnerShadowFrame(radius: _windowRadius),
                ),
              ),
            ],
          ),
        ),
        // 카드가 가로로 더 있다는 걸 알려주는 화살표. 창 밖(액자 테두리)
        // 아래쪽 여백에 그려 내용 위를 가리지 않는다.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: _insets.bottom,
          child: IgnorePointer(
            child: pageInfo == null
                ? const SizedBox.shrink()
                : ValueListenableBuilder<(int, int)>(
                    valueListenable: pageInfo!,
                    builder: (context, info, _) => AnimatedOpacity(
                      opacity: info.$2 > 1 ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: DiaryPageIndicator(
                        page: info.$1,
                        pageCount: info.$2,
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

/// 로딩 중 창 전체를 덮는 "강한 백색 유리 글레어". 빛 반사가 너무 커서
/// 유리 너머 내용이 안 보이는 상태를 표현합니다 — 거의 불투명한 백색 위에
/// 더 밝은 대각선 반사 띠와 살짝의 하늘색 유리 기운을 얹습니다. 로딩이
/// 끝나면 이 위젯을 감싼 [Opacity]가 1→0으로 걷혀 내용이 드러납니다.
class _GlassGlaze extends StatelessWidget {
  const _GlassGlaze();

  @override
  Widget build(BuildContext context) {
    return const Stack(
      fit: StackFit.expand,
      children: [
        // 1) 거의 불투명한 백색 반사(내용이 비치지 않을 정도).
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFFFFFFF), Color(0xFAFFFFFF), Color(0xF5FFFFFF)],
              stops: [0.0, 0.55, 1.0],
            ),
          ),
        ),
        // 2) 더 밝은(순백) 대각선 반사 띠.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [
                Color(0x00FFFFFF),
                Color(0x00FFFFFF),
                Color(0xFFFFFFFF),
                Color(0xFFFFFFFF),
                Color(0x00FFFFFF),
              ],
              stops: [0.0, 0.32, 0.42, 0.52, 0.86],
            ),
          ),
        ),
        // 3) 가장자리에 살짝 도는 하늘색 유리 기운.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(-0.5, -0.6),
              radius: 1.3,
              colors: [Color(0x33BFE1FF), Color(0x00BFE1FF)],
              stops: [0.0, 1.0],
            ),
          ),
        ),
      ],
    );
  }
}

/// 창 위에 얹는 유리 광택 오버레이. 왼쪽 위에서 은은하게 번지는 반사광 +
/// 대각선으로 지나가는 얇은 광택 줄을 겹쳐, 액자에 유리가 끼워진 느낌을
/// 냅니다. 순수 장식이라 터치는 통과합니다.
class _GlassGloss extends StatelessWidget {
  final double radius;

  const _GlassGloss({required this.radius});

  /// 유리 광택의 색조 — 순수 흰색 대신 살짝 하늘색을 섞어 유리처럼 보이게.
  static const Color _tint = Color(0xFFBFE1FF);

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1) 왼쪽 위 코너에서 부드럽게 번지는 반사광.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  _tint.withValues(alpha: 0.065),
                  _tint.withValues(alpha: 0.025),
                  _tint.withValues(alpha: 0.005),
                  _tint.withValues(alpha: 0.0),
                  _tint.withValues(alpha: 0.018),
                ],
                stops: const [0.0, 0.24, 0.52, 0.8, 1.0],
              ),
            ),
          ),
          // 2) 오른쪽 위 → 왼쪽 아래로 지나가는, 경계가 또렷한 대각선 광택 띠.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [
                  _tint.withValues(alpha: 0.0),
                  _tint.withValues(alpha: 0.0),
                  _tint.withValues(alpha: 0.12),
                  _tint.withValues(alpha: 0.12),
                  _tint.withValues(alpha: 0.0),
                  _tint.withValues(alpha: 0.0),
                ],
                // 램프 구간(0.35↔0.37, 0.44↔0.46)을 좁혀 띠 양 끝이 선명하게.
                stops: const [0.0, 0.35, 0.37, 0.44, 0.46, 1.0],
              ),
            ),
          ),
          // 3) 그 옆에 나란히 지나가는 두 번째(더 얇은) 광택 띠.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [
                  _tint.withValues(alpha: 0.0),
                  _tint.withValues(alpha: 0.0),
                  _tint.withValues(alpha: 0.075),
                  _tint.withValues(alpha: 0.075),
                  _tint.withValues(alpha: 0.0),
                  _tint.withValues(alpha: 0.0),
                ],
                stops: const [0.0, 0.57, 0.585, 0.62, 0.635, 1.0],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 창 안쪽 네 변에 그림자를 드리워(안쪽으로 파인) 액자 느낌을 내는 오버레이.
/// Flutter에 내장된 inset 그림자가 없어, 각 변에 검정→투명 그라데이션 띠를
/// 얹어 흉내 냅니다.
class _InnerShadowFrame extends StatelessWidget {
  final double radius;

  const _InnerShadowFrame({required this.radius});

  /// 그림자가 안쪽으로 번지는 두께(px)와 진하기(alpha). "두껍고 뚜렷하게"에
  /// 맞춰 넉넉히 잡았습니다.
  static const double _reach = 14;
  static const double _alpha = 0.34;

  @override
  Widget build(BuildContext context) {
    Widget edge({
      double? left,
      double? top,
      double? right,
      double? bottom,
      double? width,
      double? height,
      required Alignment begin,
      required Alignment end,
    }) {
      return Positioned(
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: begin,
              end: end,
              colors: [
                Colors.black.withValues(alpha: _alpha),
                Colors.black.withValues(alpha: 0),
              ],
            ),
          ),
        ),
      );
    }

    return Stack(
      children: [
        // 그라데이션 띠는 창 모서리 둥근 부분 밖으로 삐져나오지 않게 클립합니다.
        ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Stack(
            children: [
              edge(
                left: 0,
                top: 0,
                right: 0,
                height: _reach,
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
              edge(
                left: 0,
                bottom: 0,
                right: 0,
                height: _reach,
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
              ),
              edge(
                left: 0,
                top: 0,
                bottom: 0,
                width: _reach,
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
              ),
              edge(
                right: 0,
                top: 0,
                bottom: 0,
                width: _reach,
                begin: Alignment.centerRight,
                end: Alignment.centerLeft,
              ),
            ],
          ),
        ),
        // 창 경계를 또렷하게 하는 얇은 테두리선.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: Colors.black.withValues(alpha: 0.2),
                width: 1,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// 결산 보고서 카드와 같은 크림 메모지·갈색 잉크 톤
const _cardPaper = PaperColors.card;
const _ink = PaperColors.ink;
const _muted = PaperColors.muted;
const _stampRed = PaperColors.stamp;

class _PolaroidCard extends StatelessWidget {
  final NewsModel data;
  final double angle;

  const _PolaroidCard({required this.data, required this.angle});

  /// 테이프가 카드 위로 삐져나오는 높이 - 그리드 칸 밖은 잘리므로 칸 안에서
  /// 카드를 이만큼 내려 둡니다.
  static const double _tapeOverhang = 7;

  /// 찜한 공연만 장미색, 나머지는 기본 베이지.
  Color? get _tapeTint => data.isFavoritedConcert ? PaperColors.tapeRose : null;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: angle,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            top: _tapeOverhang,
            child: Container(
              decoration: BoxDecoration(
                color: _cardPaper,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: _ink.withValues(alpha: .08)),
                boxShadow: [
                  BoxShadow(
                    color: _ink.withValues(alpha: .16),
                    blurRadius: 9,
                    offset: const Offset(3, 6),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
              child: _content(context),
            ),
          ),
          // 마스킹테이프(카드 윗변 가운데)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Center(
              child: MaskingTape(tint: _tapeTint, angle: -angle * 2 - 0.04),
            ),
          ),
          // 내부 레이아웃을 밀지 않고 종이 윗변과 배경에 걸쳐 놓습니다.
          Positioned(
            top: 0,
            left: 6,
            right: data.isRead ? 0 : context.rs(30) + 4,
            height: 20,
            child: NewsCardReason(data: data),
          ),
          // 안 읽은 소식 도장(상세를 열면 사라짐)
          if (!data.isRead)
            Positioned(
              top: _tapeOverhang - 5,
              right: -4,
              child: const _NewStamp(),
            ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final artistStyle = TextStyle(
      fontSize: context.sp(11),
      fontWeight: FontWeight.w800,
      color: _muted,
      letterSpacing: 0.3,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          // NEW 도장과 겹치지 않게 오른쪽을 비워 둠
          padding: EdgeInsets.only(right: data.isRead ? 0 : 26),
          // [백엔드 수정] 찜한 공연도 출연진을 같은 자리에(D-day는 포스터 위 도장으로 옮김).
          // " 외 N팀"은 이름이 말줄임돼도 보이게 따로 붙임. 2팀 "A, B"가 한 줄에 안 들어가면 "A 외 1팀".
          child: LayoutBuilder(
            builder: (context, constraints) {
              var label = data.artist;
              var suffix = data.artistSuffix;
              if (suffix == null && data.leadArtist != null) {
                final painter = TextPainter(
                  text: TextSpan(
                    style: DefaultTextStyle.of(context).style,
                    children: [TextSpan(text: label, style: artistStyle)],
                  ),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: 1,
                )..layout();
                if (painter.width > constraints.maxWidth) {
                  label = data.leadArtist!;
                  suffix = ' 외 1팀';
                }
                painter.dispose();
              }
              return Row(
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      // 말줄임 뒤 남는 폭 없이 " 외 N팀"이 바로 붙게
                      textWidthBasis: TextWidthBasis.longestLine,
                      style: artistStyle,
                    ),
                  ),
                  if (suffix != null)
                    Text(suffix, maxLines: 1, style: artistStyle),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: _ink.withValues(alpha: .10)),
            ),
            // 포스터가 없거나 로드에 실패하면 그라데이션 플레이스홀더로
            // 폴백합니다(깨진 이미지 아이콘 대신).
            child: Stack(
              fit: StackFit.expand,
              children: [
                PosterBackground(
                  imageUrl: data.imageUrl,
                  memCacheWidth: AppNetworkImage.newsPosterDecodeWidth,
                ),
                // [백엔드 수정] 모든 카드 포스터 오른쪽 아래에 공연 D-day 도장.
                Positioned(
                  right: 5,
                  bottom: 6,
                  child: DDayStamp(label: data.concertDDayLabel),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          data.concert,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: context.sp(13),
            fontWeight: FontWeight.w900,
            color: _ink,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          data.description,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: context.sp(11),
            fontWeight: FontWeight.w600,
            color: _muted,
            height: 1.3,
          ),
        ),
      ],
    );
  }
}

/// 카드 오른쪽 위에 찍힌 동그란 빨간 "NEW" 잉크 도장.
class _NewStamp extends StatelessWidget {
  const _NewStamp();

  @override
  Widget build(BuildContext context) {
    final size = context.rs(30);
    return Transform.rotate(
      angle: 0.25,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _cardPaper.withValues(alpha: .6),
          shape: BoxShape.circle,
          border: Border.all(
            color: _stampRed.withValues(alpha: .85),
            width: 1.6,
          ),
        ),
        child: Text(
          'NEW',
          style: TextStyle(
            fontSize: context.sp(8.5),
            fontWeight: FontWeight.w900,
            color: _stampRed.withValues(alpha: .9),
            letterSpacing: 0.3,
          ),
        ),
      ),
    );
  }
}
