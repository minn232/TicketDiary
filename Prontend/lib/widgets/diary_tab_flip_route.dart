import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import 'diary_page_flipper.dart' show BentLeafPainter, DiaryPageFlipper;
import 'diary_page_frame.dart';
import 'diary_desk_backdrop.dart';
import 'diary_route.dart';

/// 인덱스 탭 전환 전용 라우트. 화면이 옆으로 슬라이드하는 대신, 약 0.5초
/// 동안 여러 장의 속지가 촤라라락 넘어간 뒤 목적지 탭의 메인 페이지가
/// 드러납니다.
///
/// 방향 규칙(다이어리=1, 소식=2, 결산=3, 설정=4번 탭으로 봤을 때):
/// - 번호가 커지는 이동(예: 다이어리→결산)은 앞으로 넘김 — 속지들이
///   책등(왼쪽 바인더 링)을 축으로 들려 올라가 사라집니다.
/// - 번호가 작아지는 이동(예: 설정→소식)은 뒤로 넘김 — 속지들이 책등
///   쪽에서 세워진 채 나타나 오른쪽으로 한 장씩 눕습니다.
class DiaryTabFlipRoute extends PageRouteBuilder<void> {
  /// 라우트를 만드는 지금(push 직전)이 떠나는 화면이 아직 그려져 있는
  /// 마지막 순간이라 여기서 찍어 둡니다 - 전환 중 속지에 실어 넘김.
  factory DiaryTabFlipRoute({
    required DiaryTab from,
    required DiaryTab to,
    required WidgetBuilder builder,
  }) {
    final fromSnapshot = DiaryTabFlipTransition.captureScreen();
    return DiaryTabFlipRoute._(
      from: from,
      to: to,
      builder: builder,
      fromSnapshot: fromSnapshot,
      fromSlideAwayRect: DiaryTabFlipTransition._slideAwayRects[from]?.call(),
    );
  }

  DiaryTabFlipRoute._({
    required DiaryTab from,
    required DiaryTab to,
    required WidgetBuilder builder,
    ui.Image? fromSnapshot,
    Rect? fromSlideAwayRect,
  }) : super(
         settings: RouteSettings(name: routeNameForDiaryTab(to)),
         transitionDuration: DiaryTabFlipTransition.transitionDuration,
         pageBuilder: (context, animation, secondaryAnimation) =>
             builder(context),
         transitionsBuilder: (context, animation, secondaryAnimation, child) {
           return DiaryTabFlipTransition(
             animation: animation,
             forward: to.index > from.index,
             // 진입 시 페이지 넘김은 어느 탭이든 로딩을 기다리지 않고
             // 고정 시간만 재생한 뒤 곧바로 목적지를 드러냅니다(소식 탭도
             // 자체 로딩 스피너로 넘어감). holdSignal 메커니즘 자체는
             // 남겨두되 여기서는 쓰지 않습니다.
             holdSignal: null,
             fromSnapshot: fromSnapshot,
             fromSlideAwayRect: fromSlideAwayRect,
             child: child,
           );
         },
       );
}

/// [DiaryTabFlipRoute]의 실제 전환 화면. 목적지 화면([child]) 위(또는 아래)에
/// 빈 속지 여러 장이 넘어가는 오버레이를 겹쳐 그립니다.
///
/// - 앞으로 넘김: [child](목적지)를 처음부터 바닥에 깔아두고, 그 위에 빈
///   속지들을 평평하게 쌓아뒀다가 한 장씩 들어 올려 없앱니다 — 마지막 장이
///   사라지는 순간 목적지 페이지가 자연스럽게 드러납니다.
/// - 뒤로 넘김: 바닥은 (라우트 스택상 아래에 남아 있는) 이전 화면 그대로
///   두고, 책등에서 속지들이 한 장씩 내려와 쌓입니다. 마지막 장이 다
///   내려앉을 즈음 [child]를 그 위로 페이드인해서, 마지막으로 내려앉은
///   장에 목적지 내용이 스며들 듯 나타나게 합니다.
///
/// 속지 한 장 한 장은 실제 페이지 넘김([DiaryPageFlipper])과 완전히 같은
/// 방식으로 그립니다: 같은 곡면 메시 페인터([BentLeafPainter])에, 같은
/// 곡률/모서리 리드/왼쪽 이동 공식(_buildForwardScene/_buildBackwardScene과
/// 동일)을 넣습니다. 다만 티켓 페이지 대신 빈 종이(페이지 자리에 크림색
/// RRect만 그린 합성 텍스처)를 쓰고, 한 장당 시간이 훨씬 짧고 여러 장이
/// 겹쳐서 넘어갑니다.
class DiaryTabFlipTransition extends StatefulWidget {
  final Animation<double> animation;
  final bool forward;
  final Widget child;

  /// true인 동안은 전환이 끝나도(routeT가 끝에 닿아도) 목적지 화면을
  /// 바로 드러내지 않고, 마지막 속지가 화면을 덮은 정지 화면으로 계속
  /// 대기합니다(소식 탭 로딩 스피너 대신). null이면 기존과 동일하게
  /// 전환이 끝나는 즉시 목적지를 보여줍니다.
  final ValueListenable<bool>? holdSignal;

  /// 떠나는 화면 스냅샷([captureScreen], 화면 전체). 앞으로 넘김은 맨 위
  /// 속지에 실어 들어 올리고, 뒤로 넘김은 속지들이 내려앉는 바닥으로 깝니다.
  /// null이면(캡처 실패·테스트) 예전처럼 빈 속지만. 이 위젯이 dispose함.
  final ui.Image? fromSnapshot;

  /// [백엔드 수정] 떠나는 화면에서 페이지 위로 삐져나온 조각(소식 탭 돋보기 풀탭)의 화면 좌표.
  /// 넘김 동안은 속지 아래 제자리에 두고(속지가 지나가면 가려짐), 넘김이 끝나면 페이지 위 경계
  /// 뒤로 내려보냄 - 예전엔 조각이 다 접힐 때까지 넘김을 기다려 0.25초 늦었음([registerSlideAway]).
  final Rect? fromSlideAwayRect;

  const DiaryTabFlipTransition({
    super.key,
    required this.animation,
    required this.forward,
    required this.child,
    this.holdSignal,
    this.fromSnapshot,
    this.fromSlideAwayRect,
  });

  static final Map<DiaryTab, Rect? Function()> _slideAwayRects = {};

  /// [백엔드 수정] 탭이 떠날 때 페이지 뒤로 내려보낼 조각의 화면 좌표(아래 끝 = 페이지 위 경계)를
  /// 알려 주는 함수 등록. null이면 해제. 조각이 안 보이는 상태면 함수가 null을 돌려주면 됨.
  static void registerSlideAway(DiaryTab tab, Rect? Function()? rectOf) {
    if (rectOf == null) {
      _slideAwayRects.remove(tab);
    } else {
      _slideAwayRects[tab] = rectOf;
    }
  }

  /// 넘김이 다 끝난 뒤 조각이 페이지 뒤로 내려가는 시간(예전 소식 탭 퇴장 연출과 같은 200ms).
  static const Duration _slideAwayDuration = Duration(milliseconds: 200);

  static _DiaryTabFlipTransitionState? _slideAwayOwner;

  /// [백엔드 수정] 새 탭 전환 시작 때 부름 - 아직 내려가는 조각이 있으면 바로 숨기고 true.
  /// 조각은 스냅샷 경계 안에 그려지므로, true면 호출부가 한 프레임 기다린 뒤 찍어야 다음 넘김
  /// 사진에 안 남음.
  static bool hideSlideAway() {
    final owner = _slideAwayOwner;
    _slideAwayOwner = null;
    if (owner == null || !owner.mounted) return false;
    return owner._hideSlideAway();
  }

  /// [captureScreen]이 찍는 경계. MaterialApp.builder가 Navigator를 감쌈
  /// (한지 질감 오버레이는 밖이라 안 찍혀 두 번 겹치지 않음).
  static final GlobalKey screenBoundaryKey = GlobalKey(
    debugLabel: 'diaryTabFlipScreen',
  );

  /// 지금 그려진 화면 전체를 찍습니다. 못 찍으면 null(빈 속지로 폴백).
  // [백엔드 수정] 미리 찍어 둔 사진이 아직 유효하면 그걸 씀(누르는 순간 찍던 60~90ms 제거).
  static ui.Image? captureScreen() {
    final pre = _precaptured;
    final firstFrame = _firstFrameAfterPrecapture;
    if (pre != null &&
        (firstFrame == null || firstFrame.elapsed <= _precapturePressWindow)) {
      return pre.clone();
    }
    return _snapshotScreen();
  }

  // [백엔드 수정] 화면이 멈추면 미리 찍어 둠 - 찍은 뒤 프레임이 없거나, 누르는 동안(0.3초 안)에만 있었으면 유효.
  static const Duration _precaptureIdle = Duration(milliseconds: 500);
  static const Duration _precapturePressWindow = Duration(milliseconds: 300);
  static ui.Image? _precaptured;
  static Stopwatch? _firstFrameAfterPrecapture;
  static Timer? _precaptureTimer;
  static bool _precaptureStarted = false;

  /// [백엔드 수정] 미리 찍기 시작(앱에서 한 번).
  static void startPrecapture() {
    if (_precaptureStarted) return;
    _precaptureStarted = true;
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      if (screenBoundaryKey.currentContext == null) {
        _precaptureTimer?.cancel();
        _precaptureTimer = null;
        invalidatePrecapture();
        return;
      }
      if (_precaptured != null) {
        _firstFrameAfterPrecapture ??= Stopwatch()..start();
      }
      _precaptureTimer?.cancel();
      _precaptureTimer = Timer(_precaptureIdle, _precaptureNow);
    });
  }

  /// [백엔드 수정] 떠나기 전 연출처럼 미리 찍은 뒤 화면이 바뀌는 경우 버림.
  static void invalidatePrecapture() {
    _precaptured?.dispose();
    _precaptured = null;
    _firstFrameAfterPrecapture = null;
  }

  static void _precaptureNow() {
    if (_precaptured != null && _firstFrameAfterPrecapture == null) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final shot = _snapshotScreen();
    if (shot == null) return;
    _precaptured?.dispose();
    _precaptured = shot;
    _firstFrameAfterPrecapture = null;
  }

  static ui.Image? _snapshotScreen() {
    final context = screenBoundaryKey.currentContext;
    final boundary = context?.findRenderObject();
    if (context == null ||
        boundary is! RenderRepaintBoundary ||
        !boundary.hasSize) {
      return null;
    }
    // 디버그에선 칠하기 전 상태로 찍으면 assert - 그땐 그냥 건너뜀
    if (kDebugMode && boundary.debugNeedsPaint) return null;
    try {
      return boundary.toImageSync(
        pixelRatio: math.min(
          MediaQuery.devicePixelRatioOf(context),
          _DiaryTabFlipTransitionState._rasterMaxDpr,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  /// 전환 전체(잎이 다 넘어가는 데 걸리는) 시간. 기존 500ms에서 20% 줄임.
  static const Duration transitionDuration = Duration(milliseconds: 400);

  /// 전환 동안 넘어가는 속지 수. 실제 페이지 넘김(한 장 420ms)보다 훨씬
  /// 빠르고 많이 넘어가도록 잡은 값입니다(처음 14장에서 절반으로 조정한
  /// 6장에서, 더 촘촘한 연출을 위해 3장 늘림).
  static const int leafCount = 9;

  /// 속지 한 장이 넘어가는 데 걸리는 시간(전체 전환 시간 1.0 기준).
  /// 전체 0.5초 기준 약 80ms — 실제 페이지 넘김(420ms)의 5배 속도입니다.
  static const double leafSpan = 0.4;

  /// 마지막 속지가 넘어가기를 끝내는 시각(1.0 기준). 남는 끝부분은
  /// 목적지 페이지가 자리를 잡는 여유 구간입니다.
  static const double lastLeafEnd = 0.94;

  /// 마지막 속지가 넘어가기 "시작"하는 시각. 이 시각까지는 마지막 속지가
  /// 평평하게 화면 전체를 덮고 있습니다(p=0으로 고정) — [holdSignal]이
  /// true인 동안(소식 탭 로딩 중) 전환을 이 지점에서 정지시켜, 목적지
  /// 화면이 잠깐도 비치지 않으면서 대기하는 데 씁니다.
  static const double lastLeafStart = lastLeafEnd - leafSpan;

  /// 넘어가는 속지 묶음(leaves)의 실제 렌더링 Rect를 테스트에서 찾기
  /// 위한 key. [DiaryPageFrame]의 실제 프레임 위치와 어긋나지 않는지
  /// 검증하는 diary_tab_flip_frame_alignment_test.dart 전용입니다.
  @visibleForTesting
  static const Key leavesBoxKey = ValueKey('diaryTabFlipLeavesBox');

  @override
  State<DiaryTabFlipTransition> createState() => _DiaryTabFlipTransitionState();
}

class _DiaryTabFlipTransitionState extends State<DiaryTabFlipTransition>
    with SingleTickerProviderStateMixin {
  /// 뒤로 넘김에서 목적지 화면이 페이드인을 시작/완료하는 시각.
  /// 마지막 속지가 내려앉는 구간의 끝자락과 겹치게 잡아, 내려앉은 빈
  /// 종이에 내용이 스며들 듯 나타납니다.
  static const double _revealStart = 0.84;
  static const double _revealEnd = 0.98;

  /// 앞으로 넘김 시작 직후, 맨 위 속지의 대기 상태 코너 들림 때문에 생기는
  /// 쐐기 모양 틈을 가려주는 구간의 끝(t 기준). build()의 설명 참고.
  static const double _earlyCoverEnd = 0.25;

  bool get _holding => widget.holdSignal?.value ?? false;

  void _onHoldSignalChanged() {
    if (!mounted) return;
    // holdSignal(ValueNotifier)의 notifyListeners()는 동기 호출이라, 이
    // 리스너가 "다른 위젯이 한창 빌드되는 도중"(예: 소식 탭으로 막 전환된
    // 라우트가 처음 지어질 때 NewsScreen.initState가 곧장 로딩 신호를
    // true로 바꾸는 경우) 실행될 수 있습니다. 그 시점에 바로 setState를
    // 부르면 "build 중 setState" 예외가 나므로, 이번 프레임이 끝난 뒤로
    // 미룹니다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    // addPostFrameCallback은 "다음 프레임이 그려질 때" 실행되도록 예약할
    // 뿐, 그 다음 프레임이 실제로 예약되어 있음을 보장하지는 않습니다.
    // 정적 대기 화면으로 바뀐 뒤로는 이 시점에 다른 애니메이션이 전혀
    // 돌고 있지 않을 수 있어서, 프레임이 그려질 계기가 없으면 콜백이
    // 무기한 미뤄지고 로딩이 끝나도 화면이 영영 드러나지 않는 문제가
    // 있었습니다(실기기에서 재현). 프레임을 명시적으로 예약해서 반드시
    // 다음 프레임에서 실행되게 합니다.
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// 실제 페이지 종이와 같은 색(diary_screen의 _paperColor,
  /// [DiaryPageFrame]의 기본 pageColor와 동일).
  static const Color _leafColor = Color(0xFFF4F1E1);

  /// [DiaryPageFlipper]의 캡처 해상도 상한과 같은 값.
  static const double _rasterMaxDpr = 2.0;

  /// 빈 속지의 합성 텍스처와, [BentLeafPainter]가 재사용하는 셰이더/메시
  /// 버퍼들. [DiaryPageFlipper]가 실제 페이지 스냅샷으로 하는 것과 같은
  /// 구성이며, 프레임 크기가 정해지는 첫 레이아웃에서 한 번만 만듭니다.
  /// (positions/colors 버퍼는 페인터가 매 프레임 덮어쓰지만, 한 프레임
  /// 안에서 잎들이 순서대로 그려지고 Vertices.raw가 값을 복사해 가므로
  /// 여러 장이 공유해도 안전합니다.)
  _LeafTexture? _blankLeaf;
  Float32List? _meshPositions;
  Float32List? _meshTexCoords;
  Int32List? _meshColors;
  Uint16List? _meshIndices;
  Size? _leafImageSize;
  bool _leafImageRoundBothSides = false;
  double _leafDpr = 1.0;

  /// 내용이 실린 속지: 앞으로 넘김 맨 위 장(떠나는 화면), 뒤로 넘김 마지막
  /// 장(목적지 화면). 없으면 그 장도 빈 속지.
  _LeafTexture? _fromLeaf;
  _LeafTexture? _toLeaf;

  /// 뒤로 넘김에서 목적지 화면을 찍는 시각 - 마지막 속지가 내려오기
  /// 시작하는 [DiaryTabFlipTransition.lastLeafStart] 전에, 목적지가 몇
  /// 프레임 그려진 뒤.
  static const double _toCaptureAt = 0.4;
  bool _toCaptureScheduled = false;

  /// 앞으로 넘김 첫 프레임엔 맨 위 속지에 실은 스냅샷이 아직 안 그려져
  /// 빈 속지로 보임(실기기 녹화로 확인) - 그 한 프레임만 스냅샷을 그대로 덮음.
  bool _fromLeafShown = false;
  final GlobalKey _toBoundaryKey = GlobalKey();

  /// 속지 묶음(프레임) 왼쪽 위 - [child] 기준 / 화면 기준.
  Offset _leavesOriginInChild = Offset.zero;
  Offset _leavesOriginOnScreen = Offset.zero;

  /// [백엔드 수정] 떠나는 화면 조각이 넘김 뒤 페이지 뒤로 내려가는 진행도(0 제자리 ~ 1 다 내려감).
  late final AnimationController _slideAway = AnimationController(
    vsync: this,
    duration: DiaryTabFlipTransition._slideAwayDuration,
  );
  bool _slideAwayHidden = false;

  /// 넘김 장면을 한 번이라도 그렸는지 - 라우트 첫 빌드엔 진행값이 1.0으로 한 번 들어와서
  /// 그걸 "넘김 끝"으로 읽으면 바로 내려가 버림.
  bool _flipShown = false;

  bool get _hasSlideAwayPiece =>
      !_slideAwayHidden &&
      widget.fromSnapshot != null &&
      widget.fromSlideAwayRect != null &&
      !widget.fromSlideAwayRect!.isEmpty;

  @override
  void initState() {
    super.initState();
    widget.holdSignal?.addListener(_onHoldSignalChanged);
    if (_hasSlideAwayPiece) {
      DiaryTabFlipTransition._slideAwayOwner = this;
      widget.animation.addStatusListener(_onRouteAnimationStatus);
      _slideAway.addStatusListener((status) {
        if (status != AnimationStatus.completed) return;
        if (identical(DiaryTabFlipTransition._slideAwayOwner, this)) {
          DiaryTabFlipTransition._slideAwayOwner = null;
        }
      });
    }
  }

  void _onRouteAnimationStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    widget.animation.removeStatusListener(_onRouteAnimationStatus);
    if (mounted && !_slideAway.isAnimating && _slideAway.value == 0) {
      _slideAway.forward();
    }
  }

  bool _hideSlideAway() {
    if (!_hasSlideAwayPiece || _slideAway.isCompleted) return false;
    setState(() => _slideAwayHidden = true);
    return true;
  }

  @override
  void dispose() {
    widget.holdSignal?.removeListener(_onHoldSignalChanged);
    widget.animation.removeStatusListener(_onRouteAnimationStatus);
    if (identical(DiaryTabFlipTransition._slideAwayOwner, this)) {
      DiaryTabFlipTransition._slideAwayOwner = null;
    }
    _slideAway.dispose();
    _blankLeaf?.dispose();
    _fromLeaf?.dispose();
    _toLeaf?.dispose();
    widget.fromSnapshot?.dispose();
    super.dispose();
  }

  /// 떠나는 화면을 실은 맨 위 속지(앞으로 넘김)의 넘김 시간. 목적지 첫
  /// 빌드로 전환 첫 프레임 뒤 100ms 넘게 끊기는 일이 잦아(태블릿 실측
  /// t 0.08→0.38) 다른 장과 같은 0.4면 보이기도 전에 다 넘어가 버림.
  static const double _contentLeafSpan = 0.6;

  double _leafProgress(int index, double t) {
    if (widget.forward && index == 0 && _fromLeaf != null) {
      return (t / _contentLeafSpan).clamp(0.0, 1.0);
    }
    final start = DiaryTabFlipTransition.leafCount == 1
        ? 0.0
        : DiaryTabFlipTransition.lastLeafStart *
              index /
              (DiaryTabFlipTransition.leafCount - 1);
    return ((t - start) / DiaryTabFlipTransition.leafSpan).clamp(0.0, 1.0);
  }

  /// 프레임 크기에 맞는 빈 속지 텍스처(페이지 자리의 크림색 RRect)를
  /// 합성하고 셰이더/메시 버퍼를 준비합니다. toImageSync라 빌드 중에
  /// 동기적으로 만들 수 있고(setState 불필요), 별도 스냅샷 캡처가 필요한
  /// 실제 페이지 넘김과 달리 폴백 프레임 없이 첫 프레임부터 곡면입니다.
  /// 떠나는 화면 스냅샷이 있으면 앞으로 넘김 맨 위 속지도 여기서 같이 만듦.
  ///
  // [백엔드 수정]
  // [roundBothSides] 매개변수 추가 — true(2페이지 스프레드)면 양쪽 모서리를
  // 다 둥글리고, false(기존 단일 페이지)면 오른쪽만 둥글임.
  void _ensureLeafImage(
    BuildContext context,
    Size frameSize, {
    bool roundBothSides = false,
  }) {
    if (_blankLeaf != null &&
        _leafImageSize == frameSize &&
        _leafImageRoundBothSides == roundBothSides) {
      return;
    }
    final dpr = math.min(MediaQuery.devicePixelRatioOf(context), _rasterMaxDpr);
    _leafDpr = dpr;
    _leafImageSize = frameSize;
    _leafImageRoundBothSides = roundBothSides;

    final image = _composeLeaf(frameSize);
    _blankLeaf?.dispose();
    _blankLeaf = _LeafTexture(image);

    // 크기가 바뀌면 내용 속지도 다시(목적지 화면은 다시 찍음)
    _fromLeaf?.dispose();
    _fromLeaf = null;
    final from = widget.fromSnapshot;
    if (widget.forward && from != null) {
      try {
        _fromLeaf = _LeafTexture(
          _composeLeaf(
            frameSize,
            content: from,
            contentSize: MediaQuery.sizeOf(context),
            contentOrigin: _leavesOriginOnScreen,
          ),
        );
      } catch (_) {
        _fromLeaf = null;
      }
    }
    _toLeaf?.dispose();
    _toLeaf = null;
    _toCaptureScheduled = false;

    // 이하 셰이더/버퍼 구성은 DiaryPageFlipper._prepareLeafMesh와 동일.
    // (내용 속지도 같은 크기 이미지라 메시를 같이 씀)
    const cols = DiaryPageFlipper.bendColumns;
    const rows = DiaryPageFlipper.bendRows;
    const vertexCount = (cols + 1) * (rows + 1);
    _meshPositions = Float32List(vertexCount * 2);
    _meshColors = Int32List(vertexCount);
    final texCoords = Float32List(vertexCount * 2);
    final imgW = image.width.toDouble();
    final imgH = image.height.toDouble();
    for (var j = 0; j <= rows; j++) {
      for (var i = 0; i <= cols; i++) {
        final idx = j * (cols + 1) + i;
        texCoords[idx * 2] = (i / cols) * imgW;
        texCoords[idx * 2 + 1] = (j / rows) * imgH;
      }
    }
    _meshTexCoords = texCoords;
    final indices = Uint16List(cols * rows * 6);
    var cursor = 0;
    for (var j = 0; j < rows; j++) {
      for (var i = 0; i < cols; i++) {
        final v00 = j * (cols + 1) + i;
        final v10 = v00 + 1;
        final v01 = v00 + (cols + 1);
        final v11 = v01 + 1;
        indices[cursor++] = v00;
        indices[cursor++] = v10;
        indices[cursor++] = v11;
        indices[cursor++] = v00;
        indices[cursor++] = v11;
        indices[cursor++] = v01;
      }
    }
    _meshIndices = indices;
  }

  /// 속지 텍스처 한 장(프레임 크기). [content]가 있으면 페이지 자리 RRect
  /// 안에 그 화면을 잘라 넣음 - [contentOrigin]은 [content] 좌표계에서
  /// 프레임 왼쪽 위 위치, [contentSize]는 [content]의 논리 크기.
  ui.Image _composeLeaf(
    Size frameSize, {
    ui.Image? content,
    Size? contentSize,
    Offset contentOrigin = Offset.zero,
  }) {
    final dpr = _leafDpr;
    final roundBothSides = _leafImageRoundBothSides;

    // 실제 페이지 종이와 같은 배치(defaultPageTop/Bottom/Left/Right +
    // widthFactor 중앙 확장)를 프레임 좌표로 계산합니다.
    final pageBoxWidth =
        frameSize.width -
        DiaryPageFrame.defaultPageLeft -
        DiaryPageFrame.defaultPageRight;
    final pageWidth = pageBoxWidth * DiaryPageFrame.defaultPageWidthFactor;
    final pageLeft =
        DiaryPageFrame.defaultPageLeft - (pageWidth - pageBoxWidth) / 2;
    final pageRect = Rect.fromLTWH(
      pageLeft,
      DiaryPageFrame.defaultPageTop,
      pageWidth,
      frameSize.height -
          DiaryPageFrame.defaultPageTop -
          DiaryPageFrame.defaultPageBottom,
    );

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(dpr);
    final rrect = RRect.fromRectAndCorners(
      pageRect,
      topLeft: roundBothSides ? const Radius.circular(15) : Radius.zero,
      bottomLeft: roundBothSides ? const Radius.circular(15) : Radius.zero,
      topRight: const Radius.circular(15),
      bottomRight: const Radius.circular(15),
    );
    canvas.drawRRect(rrect, Paint()..color = _leafColor);
    if (content != null && contentSize != null) {
      canvas.save();
      canvas.clipRRect(rrect);
      canvas.drawImageRect(
        content,
        Rect.fromLTWH(
          0,
          0,
          content.width.toDouble(),
          content.height.toDouble(),
        ),
        Rect.fromLTWH(
          -contentOrigin.dx,
          -contentOrigin.dy,
          contentSize.width,
          contentSize.height,
        ),
        Paint()..filterQuality = FilterQuality.medium,
      );
      canvas.restore();
    }
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.08)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5,
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      (frameSize.width * dpr).round(),
      (frameSize.height * dpr).round(),
    );
    picture.dispose();
    return image;
  }

  /// 뒤로 넘김: 목적지 화면이 몇 프레임 그려진 뒤 한 번 찍어 마지막 속지에
  /// 실음. 이번 프레임이 칠해진 다음에 찍어야 해서 프레임 끝으로 미룸.
  void _scheduleToCapture() {
    if (_toCaptureScheduled) return;
    _toCaptureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _toLeaf != null) return;
      final frameSize = _leafImageSize;
      final boundary = _toBoundaryKey.currentContext?.findRenderObject();
      if (frameSize == null ||
          boundary is! RenderRepaintBoundary ||
          !boundary.hasSize) {
        return;
      }
      if (kDebugMode && boundary.debugNeedsPaint) {
        // 아직 안 칠해짐 - 다음 프레임에 다시
        _toCaptureScheduled = false;
        SchedulerBinding.instance.ensureVisualUpdate();
        return;
      }
      try {
        final shot = boundary.toImageSync(pixelRatio: _leafDpr);
        final composed = _composeLeaf(
          frameSize,
          content: shot,
          contentSize: boundary.size,
          contentOrigin: _leavesOriginInChild,
        );
        shot.dispose();
        setState(() => _toLeaf = _LeafTexture(composed));
      } catch (_) {
        // 못 찍으면 빈 속지 + 예전처럼 페이드로 드러냄
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.animation, _slideAway]),
      child: widget.child,
      builder: (context, child) {
        final t = widget.animation.value;
        // 전환이 끝난 뒤(이 위젯은 라우트가 살아있는 동안 트리에 남습니다)
        // 에는 목적지 화면만 그대로 보여줍니다(바인더 링도 정상적으로 다시
        // 보입니다).
        //
        // 앞으로 넘김(forward)은 마지막 속지가 lastLeafEnd 시점에 완전히
        // 사라지는데(_leafProgress가 1.0이 되면 _buildLeaves에서 제외),
        // 링을 가리는 클립은 t>=1.0까지 계속 적용돼서 "속지도 없고 실제
        // 링도 가려진" 빈 구간(lastLeafEnd~1.0, 약 30ms)이 생겨 그 틈으로
        // 배경이 잠깐 비쳐 보이는 깜빡임이 있었습니다. 뒤로 넘김은 마지막
        // 속지가 끝까지 평평하게 남아 있어(p<=0일 때만 제외) 이 틈이 없어
        // 괜찮습니다. 그래서 forward만 lastLeafEnd 시점부터 곧장 목적지
        // 화면(실제 링 포함)을 보여주도록 임계값을 다르게 둡니다.
        final doneThreshold = widget.forward
            ? DiaryTabFlipTransition.lastLeafEnd
            : 1.0;
        // [백엔드 수정] 앞으로 넘김 내내 덮던 고정 배경(+코사인 페이드) 제거.
        if (t < doneThreshold) {
          _flipShown = true;
          final scene = _buildScene(context, t, child!);
          // [백엔드 수정] 맨 위 속지의 상단 쐐기 틈을 t<_earlyCoverEnd 구간만 불투명 배경판으로 메움(페이드 없음).
          if (widget.forward && t < _earlyCoverEnd) {
            return Stack(
              fit: StackFit.expand,
              children: [
                // [백엔드 수정] 단색 대신 DiaryPageFrame과 같은 책상 + 표지.
                const DiaryDeskBackdrop(),
                scene,
              ],
            );
          }
          return scene;
        }
        if (!_holding) {
          // [백엔드 수정] 넘김이 끝난 뒤 남은 조각을 목적지 위에서 페이지 뒤로 내려보냄(화면 좌표 그대로).
          // 앞으로 넘김은 속지가 라우트 끝(t=1)보다 먼저 다 사라져서, 그때부터 바로 내려보냄.
          if (_flipShown &&
              _hasSlideAwayPiece &&
              !_slideAway.isAnimating &&
              _slideAway.value == 0) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_slideAway.isAnimating && _slideAway.value == 0) {
                _slideAway.forward();
              }
            });
          }
          if (_hasSlideAwayPiece && !_slideAway.isCompleted) {
            return Stack(
              fit: StackFit.expand,
              children: [child!, ..._slideAwayPiece(EdgeInsets.zero)],
            );
          }
          return child!;
        }
        // 목적지(소식 탭) 로딩이 아직 안 끝났습니다: 정상 전환은 끝났지만
        // 목적지를 드러내지 않고, lastLeafStart 시점(마지막 속지가 아직
        // 시작 전이라 화면 전체를 평평하게 덮고 있는 상태)에서 정지한
        // 정적인 화면으로 대기합니다 — 로딩 스피너 대신 "전환이 아직
        // 끝나지 않은 것처럼" 자연스럽게 이어 보이게 하는 용도입니다.
        // (반복 재생 루프로 구현했을 때는 매 프레임 복잡한 곡면 메시를
        // 다시 그리다가 정점 부근에서 렌더링이 꼬여 잎과 바인더 링이
        // 동시에 비치는 등 실제 기기에서 화면이 깨지는 문제가 있었습니다
        // — 정적 프레임 하나만 그리는 지금 방식은 그 문제 자체가 생길
        // 여지가 없습니다.)
        return _buildScene(
          context,
          DiaryTabFlipTransition.lastLeafStart,
          child!,
          forceCovered: true,
        );
      },
    );
  }

  /// 넘어가는 속지들과 목적지/이전 화면([child])을 함께 배치합니다.
  ///
  /// 전환 중에는 바인더 링(은색 막대 포함)을 아예 그리지 않습니다 —
  /// 자연스러운 느낌을 위해, 넘어가는 속지들만 보이고 링/막대는 전환이
  /// 끝난 뒤 목적지 화면이 완전히 자리 잡을 때만 나타납니다. [child]는
  /// 화면 전체 크기를 그대로 유지해야 하므로(AspectRatio 안에 새로 넣으면
  /// 이중으로 축소됨) [ClipRect]로 링이 있는 자리(왼쪽 여백)만 화면 전체
  /// 좌표 기준으로 가려서, 목적지 화면 자신의 실제 링이 비쳐 보이지
  /// 않게 합니다.
  Widget _buildScene(
    BuildContext context,
    double t,
    Widget child, {
    bool forceCovered = false,
  }) {
    // SafeArea 밖 좌표 - 화면 전체 스냅샷을 프레임 자리에 맞추는 데 씀
    final screenPadding = MediaQuery.paddingOf(context);
    final screenSize = MediaQuery.sizeOf(context);
    return SafeArea(
      // DiaryPageFrame과 값이 다르면 전환 중 속지와 실제 프레임 위치가
      // 어긋나 보여서 맞춰둠(이유는 diary_page_frame.dart 참고).
      maintainBottomViewPadding: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableWidth = constraints.maxWidth;
          final availableHeight = constraints.maxHeight;
          const aspectRatio = DiaryPageFrame.diaryAspectRatio;

          // [백엔드 수정]
          // 2페이지 모드 지원 - 목적지 화면과 같은 resolveTwoPageLayout 공유, 안 맞으면 단일 페이지로 폴백.
          final twoPageLayout = DiaryPageFrame.resolveTwoPageLayout(
            pageHeight: availableHeight,
            aspectRatio: aspectRatio,
          );

          final isTwoPage = twoPageLayout.spreadWidth <= availableWidth;

          double frameWidth;
          double frameHeight;
          double marginEachSide;
          double marginTop;
          late final ({
            double barWidth,
            double barHeight,
            double circleShiftX,
            double binderLeft,
            double pivotX,
            double pageWidth,
          })
          metrics;
          if (isTwoPage) {
            // 속지를 오른쪽 페이지 폭이 아니라 스프레드 전체(동반 패널+
            // 페이지) 폭으로 넓혀서, 책 전체가 한 장처럼 넘어가게 함.
            // 회전축도 공유 바인더 링 스파인 중심([spineCenterX]).
            frameWidth = twoPageLayout.spreadWidth;
            frameHeight = availableHeight;
            final spreadLeft = math.max(
              0.0,
              (availableWidth - twoPageLayout.spreadWidth) / 2,
            );
            marginEachSide = spreadLeft;
            marginTop = 0.0;
            metrics = (
              barWidth: twoPageLayout.metrics.barWidth,
              barHeight: twoPageLayout.metrics.barHeight,
              circleShiftX: twoPageLayout.metrics.circleShiftX,
              binderLeft: twoPageLayout.metrics.binderLeft,
              pivotX: twoPageLayout.spineCenterX,
              pageWidth: twoPageLayout.metrics.pageWidth,
            );
          } else {
            // [백엔드 수정] DiaryPageFrame.indexTabTopReserve만큼 먼저 뗀
            // 나머지 공간에서 AspectRatio+Center로 배치 - DiaryPageFrame.
            // build()와 같은 계산이어야 리프와 실제 프레임 위치가 안 어긋남.
            final reservedHeight =
                availableHeight - DiaryPageFrame.indexTabTopReserve;
            if (availableWidth / reservedHeight > aspectRatio) {
              frameHeight = reservedHeight;
              frameWidth = frameHeight * aspectRatio;
            } else {
              frameWidth = availableWidth;
              frameHeight = frameWidth / aspectRatio;
            }
            marginEachSide = math.max(0.0, (availableWidth - frameWidth) / 2);
            marginTop =
                DiaryPageFrame.indexTabTopReserve +
                math.max(0.0, (reservedHeight - frameHeight) / 2);
            metrics = DiaryPageFrame.computeRingMetrics(
              frameWidth: frameWidth,
              frameHeight: frameHeight,
            );
          }

          _leavesOriginInChild = Offset(marginEachSide, marginTop);
          _leavesOriginOnScreen = Offset(
            screenPadding.left + marginEachSide,
            screenPadding.top + marginTop,
          );
          _ensureLeafImage(
            context,
            Size(frameWidth, frameHeight),
            roundBothSides: isTwoPage,
          );

          Widget leavesBox({double opacity = 1}) => Positioned(
            left: marginEachSide,
            top: marginTop,
            width: frameWidth,
            height: frameHeight,
            child: IgnorePointer(
              key: DiaryTabFlipTransition.leavesBoxKey,
              child: Opacity(
                opacity: opacity,
                child: Stack(
                  fit: StackFit.expand,
                  clipBehavior: Clip.none,
                  children: _buildLeaves(t, metrics),
                ),
              ),
            ),
          );

          // 링(원+막대)을 가리는 x좌표(SafeArea 기준 = child와 같은
          // 좌표계): binderLeft(링의 왼쪽 끝)가 아니라 막대의 "오른쪽"
          // 끝(pivotX + barWidth/2, 막대 중심이 pivotX라 거기서 반 폭
          // 만큼 더)까지 가려야 합니다. binderLeft는 페이지 확장 폭 때문에
          // 거의 항상 음수라, 그 값을 그대로 쓰면(0으로 clamp돼) 사실상
          // 아무것도 안 가려지는 문제가 있었습니다 — 실제 시뮬레이터에서
          // 확인 후 발견.
          final hideRingClip = _LeftEdgeClipper(
            marginEachSide + metrics.pivotX + metrics.barWidth / 2,
          );

          if (widget.forward || forceCovered) {
            // 목적지(child)가 바닥, 속지들이 그 위. 속지가 다 넘어가면
            // 목적지가 드러납니다. child 자신의 실제 링은 속지가 다
            // 사라지기 전까지 clip으로 가려둡니다.
            //
            // forceCovered(로딩 대기 정지 화면)는 원래 뒤로 넘김이었어도
            // 이 분기를 씁니다 — 뒤로 넘김의 정상 분기(아래)는 reveal
            // 페이드로 child가 미리 살짝 비치기 시작하는데, 대기 중엔
            // 항상 완전히 가려둬야 하기 때문입니다.
            //
            // (leaves/child가 프레임 밖 - 소식 탭 풀탭 등 - 을 덮지는
            // 않지만, 이전 라우트가 전환 시작 직후 곧바로 사라지므로 실제로
            // 비쳐 보이는 일은 없습니다 - build()의 설명 참고.)
            return Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                ClipRect(clipper: hideRingClip, child: child),
                // 앞으로 넘김은 페이지 밖을 목적지가 바로 덮어 조각이 사라지므로 속지 아래에 따로 둠
                if (widget.forward && !forceCovered)
                  ..._slideAwayPiece(screenPadding),
                leavesBox(),
                if (widget.forward && !forceCovered)
                  ..._firstFrameCover(screenPadding, screenSize),
              ],
            );
          }

          // 뒤로 넘김: 바닥은 이전 화면(라우트 스택 아래, child가 투명한
          // 동안 비쳐 보임), 속지들이 쌓인 뒤 목적지가 맨 위로 페이드인.
          // child를 조건부로 뺐다 넣으면 화면 State가 통째로 다시 만들어
          // 지므로(초기 로딩 재실행), 투명해도 항상 트리에 둡니다.
          final reveal = ((t - _revealStart) / (_revealEnd - _revealStart))
              .clamp(0.0, 1.0);
          final fromSnapshot = widget.fromSnapshot;
          if (fromSnapshot != null) {
            // 떠나는 화면 스냅샷이 바닥. 목적지(child)는 그 밑에 온전히
            // 그려 두고(마지막 속지에 실을 사진을 찍으려고) 끝에 스냅샷만
            // 걷어냄. child 자리는 전환 내내 같아야 State가 안 바뀜.
            if (t >= _toCaptureAt && _toLeaf == null) _scheduleToCapture();
            return Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                ClipRect(
                  clipper: hideRingClip,
                  child: RepaintBoundary(key: _toBoundaryKey, child: child),
                ),
                Positioned(
                  left: -screenPadding.left,
                  top: -screenPadding.top,
                  width: screenSize.width,
                  height: screenSize.height,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 1 - reveal,
                      child: RawImage(image: fromSnapshot, fit: BoxFit.fill),
                    ),
                  ),
                ),
                // 스냅샷이 걷힐 때 조각까지 흐려지지 않게 불투명하게 한 번 더(속지 아래)
                ..._slideAwayPiece(screenPadding),
                // 마지막 속지에 목적지를 못 실었으면 예전처럼 빈 속지째 걷어냄
                leavesBox(opacity: _toLeaf == null ? 1 - reveal : 1),
              ],
            );
          }
          return Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              leavesBox(),
              ClipRect(
                clipper: hideRingClip,
                child: Opacity(opacity: reveal, child: child),
              ),
            ],
          );
        },
      ),
    );
  }

  /// [백엔드 수정] 떠나는 화면 조각(소식 풀탭)을 스냅샷에서 잘라 그림. [screenPadding]은 이 Stack이
  /// SafeArea 안이면 그 패딩(화면 좌표 → Stack 좌표), 화면 전체면 zero. 내려가는 곡선은 예전 퇴장
  /// 연출과 같음(천천히 시작해 빨라짐), 아래 끝(페이지 위 경계)에서 잘림.
  List<Widget> _slideAwayPiece(EdgeInsets screenPadding) {
    final from = widget.fromSnapshot;
    final rect = widget.fromSlideAwayRect;
    if (!_hasSlideAwayPiece || from == null || rect == null) return const [];
    final p = _slideAway.value;
    if (p >= 1) return const [];
    final screenSize = MediaQuery.sizeOf(context);
    final dy = rect.height * (1 - Curves.easeOutCubic.transform(1 - p));
    return [
      Positioned.fromRect(
        rect: rect.translate(-screenPadding.left, -screenPadding.top),
        child: IgnorePointer(
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: screenSize.width,
              maxWidth: screenSize.width,
              minHeight: screenSize.height,
              maxHeight: screenSize.height,
              child: Transform.translate(
                offset: Offset(-rect.left, -rect.top + dy),
                child: SizedBox(
                  width: screenSize.width,
                  height: screenSize.height,
                  child: RawImage(image: from, fit: BoxFit.fill),
                ),
              ),
            ),
          ),
        ),
      ),
    ];
  }

  List<Widget> _firstFrameCover(EdgeInsets screenPadding, Size screenSize) {
    final from = widget.fromSnapshot;
    if (from == null || _fromLeaf == null || _fromLeafShown) return const [];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fromLeafShown = true;
    });
    return [
      Positioned(
        left: -screenPadding.left,
        top: -screenPadding.top,
        width: screenSize.width,
        height: screenSize.height,
        child: IgnorePointer(
          child: RawImage(image: from, fit: BoxFit.fill),
        ),
      ),
    ];
  }

  /// 넘어가는 속지들만 만듭니다(바인더 링은 포함하지 않음 — 전환 중엔
  /// 숨깁니다).
  List<Widget> _buildLeaves(
    double t,
    ({
      double barWidth,
      double barHeight,
      double circleShiftX,
      double binderLeft,
      double pivotX,
      double pageWidth,
    })
    metrics,
  ) {
    // 실제 페이지 넘김(_buildForwardScene)과 같은 기준:
    // 잎이 다 넘어갈 때 은색 막대 절반만큼 왼쪽으로 이동.
    final maxTranslateX = metrics.barWidth * 0.5;

    final leaves = <Widget>[];
    for (var i = 0; i < DiaryTabFlipTransition.leafCount; i++) {
      final p = _leafProgress(i, t);
      // 실제 페이지 넘김과 같은 공식으로 각도/곡률/모서리 리드/이동을
      // 계산합니다. 앞으로 넘김의 p는 DiaryPageFlipper
      // _buildForwardScene의 bendPhase(0~1, 잎이 보이는 구간)와 같고,
      // 뒤로 넘김의 p는 _buildBackwardScene의 progress와 같습니다.
      final double angle;
      final double bend;
      final double cornerLead;
      final double translateX;
      if (widget.forward) {
        // 평평(0)하게 깔려 있다가 책등에 세워지며(π/2) 사라짐.
        if (p >= 1.0) continue;
        angle = p * math.pi / 2;
        bend = DiaryPageFlipper.maxBend * math.sin(math.pi * p);
        cornerLead = DiaryPageFlipper.maxCornerLead * (1.0 - p);
        translateX = -maxTranslateX * ((p - 0.5) / 0.5).clamp(0.0, 1.0);
      } else {
        // 책등에 세워진 채(π/2) 숨어 있다가 내려와(0) 쌓임.
        if (p <= 0.0) continue;
        angle = (1.0 - p) * math.pi / 2;
        bend = DiaryPageFlipper.maxBend * math.sin(math.pi * p);
        cornerLead = DiaryPageFlipper.maxCornerLead * p;
        translateX = -maxTranslateX * (1.0 - 2.0 * p).clamp(0.0, 1.0);
      }
      // 앞으로 넘김 맨 위 장 = 떠나는 화면, 뒤로 넘김 마지막 장 = 목적지
      final texture = widget.forward && i == 0
          ? _fromLeaf
          : !widget.forward && i == DiaryTabFlipTransition.leafCount - 1
          ? _toLeaf
          : null;
      leaves.add(
        _buildLeaf(
          texture: texture ?? _blankLeaf,
          angle: angle,
          bend: bend,
          cornerLead: cornerLead,
          translateX: translateX,
          pivotX: metrics.pivotX,
        ),
      );
    }

    // z순서: 앞으로 넘김은 먼저 넘어가는(위에 놓인) 장이 맨 위, 뒤로
    // 넘김은 나중에 내려앉는 장이 맨 위(쌓이는 순서).
    return widget.forward ? leaves.reversed.toList(growable: false) : leaves;
  }

  /// 속지 한 장. 실제 페이지 넘김과 같은 곡면 메시([BentLeafPainter])로
  /// 그립니다. 텍스처는 티켓 페이지 스냅샷 대신 빈 종이 합성 이미지
  /// ([_ensureLeafImage])입니다.
  Widget _buildLeaf({
    required _LeafTexture? texture,
    required double angle,
    required double bend,
    required double cornerLead,
    required double translateX,
    required double pivotX,
  }) {
    final image = texture?.image;
    final shader = texture?.shader;
    if (image == null || shader == null) {
      // toImageSync 실패 등 예외 상황 폴백: 실제 페이지 넘김의 캡처 전
      // 폴백과 같은 단순 평면 회전.
      return Positioned.fill(
        child: Transform.translate(
          offset: Offset(translateX, 0),
          child: Transform(
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.001)
              ..rotateY(angle),
            alignment: Alignment.centerLeft,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: DiaryPageFrame.defaultPageTop,
                  bottom: DiaryPageFrame.defaultPageBottom,
                  left: DiaryPageFrame.defaultPageLeft,
                  right: DiaryPageFrame.defaultPageRight,
                  child: FractionallySizedBox(
                    widthFactor: DiaryPageFrame.defaultPageWidthFactor,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: _leafColor,
                        borderRadius: DiaryPageFrame.defaultPageBorderRadius,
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

    return Positioned.fill(
      child: CustomPaint(
        painter: BentLeafPainter(
          image: image,
          shader: shader,
          positions: _meshPositions!,
          texCoords: _meshTexCoords!,
          colors: _meshColors!,
          indices: _meshIndices!,
          angle: angle,
          bend: bend,
          cornerLead: cornerLead,
          pivotX: pivotX,
          translateX: translateX,
          columns: DiaryPageFlipper.bendColumns,
          rows: DiaryPageFlipper.bendRows,
        ),
      ),
    );
  }
}

/// 속지 한 장의 텍스처(프레임 크기 이미지)와 그 셰이더.
class _LeafTexture {
  _LeafTexture(this.image)
    : shader = ui.ImageShader(
        image,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.identity().storage,
        filterQuality: FilterQuality.medium,
      );

  final ui.Image image;
  final ui.ImageShader shader;

  void dispose() => image.dispose();
}

/// [x] 왼쪽을 전부 잘라내는(투명하게 만드는) 클리퍼. 전환 중 목적지/이전
/// 화면([child])에서 바인더 링이 그려지는 왼쪽 여백만 가리는 데 씁니다.
/// 화면 크기 자체([Size] getClip의 인자)는 참고하지 않고 절대 x좌표
/// [x] 하나만으로 잘라내므로, [child]가 자기 크기 그대로 레이아웃된
/// 상태를 유지하면서 페인트만 가릴 수 있습니다.
class _LeftEdgeClipper extends CustomClipper<Rect> {
  final double x;
  const _LeftEdgeClipper(this.x);

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(x.clamp(0.0, size.width), 0, size.width, size.height);

  @override
  bool shouldReclip(covariant _LeftEdgeClipper oldClipper) => oldClipper.x != x;
}
