import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../widgets/audio_volume_settings.dart';
import '../widgets/member_settings_sheet.dart';

// import 'connections_screen.dart';
import 'notifications_screen.dart';
import '../services/api_client.dart';
import '../services/fcm_service.dart';
import '../services/news_ad_service.dart';
import '../services/app_settings_store.dart';
import '../services/auth_service.dart';
import '../services/connection_service.dart';
import '../services/music_service_links.dart';
import '../services/notification_settings_service.dart';
import '../services/notifications_service.dart';
import 'diary_screen.dart' show buildUpcomingTicketLandscapePanel;
import '../widgets/diary_landscape_cover_panel.dart';
import '../widgets/diary_page_frame.dart';
import '../widgets/diary_tabs.dart';
import '../widgets/paper_style.dart';
import '../widgets/pressable_scale.dart';
import '../widgets/responsive_text.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Future<void> _openPrivacyPolicy() async {
    try {
      final opened = await launchUrl(
        Uri.parse('https://ticket-diary.com/privacy'),
        mode: LaunchMode.externalApplication,
      );
      if (opened) return;
    } catch (_) {
      // Handle unavailable browsers with the same message as a failed launch.
    }
    if (mounted) {
      showPaperSnackBar(context, '개인정보처리방침을 열지 못했어요. 다시 시도해주세요.');
    }
  }

  bool _deletingAccount = false;

  Future<void> _deleteAccount() async {
    if (_deletingAccount) return;
    final auth = AuthService.instance;
    if (!auth.isLoggedIn) {
      showPaperSnackBar(context, '로그인 후 이용해주세요.');
      return;
    }
    final userId = auth.userId;
    setState(() => _deletingAccount = true);
    try {
      final confirmed = await showPaperDialog<bool>(
        context,
        title: '회원탈퇴할까요?',
        message: '계정과 서버에 저장된 티켓, 기록이 삭제되며 복구할 수 없어요.\n정말 탈퇴하시겠어요?',
        actions: const [
          PaperDialogAction(label: '취소', style: PaperButtonStyle.quiet),
          PaperDialogAction(
            label: '탈퇴하기',
            value: true,
            style: PaperButtonStyle.danger,
          ),
        ],
      );
      if (confirmed != true || !mounted) return;
      if (!auth.isLoggedIn || auth.userId != userId) {
        showPaperSnackBar(context, '계정이 변경됐어요. 다시 시도해주세요.');
        return;
      }
      await auth.deleteAccount();
      if (!mounted) return;
      setState(() {
        _unreadNotifications = 0;
        _shareNextConcert = null;
        pushDayBefore = false;
        pushOnTheDay = false;
        pushTicketDelivery = false;
        pushFavArtistConcert = false;
        pushPinnedConcert = false;
        pushBlogDraft = false;
      });
      if (auth.isLoggedIn) {
        _loadNotificationSettings();
        _loadShareNextConcert();
      }
      showPaperSnackBar(context, '회원탈퇴가 완료됐어요.');
    } catch (e) {
      if (!mounted) return;
      final message = e is ApiException ? e.message : '잠시 후 다시 시도해주세요.';
      showPaperSnackBar(context, '회원탈퇴를 완료하지 못했어요. $message');
    } finally {
      if (mounted) setState(() => _deletingAccount = false);
    }
  }

  final AppSettingsStore _appSettings = AppSettingsStore.instance;
  final NotificationSettingsService _notifSettingsService =
      NotificationSettingsService();

  // 하위 알림 5개를 바로 볼 수 있도록 기본값을 펼친 상태로 둡니다.
  bool pushExpanded = false;
  bool _audioExpanded = false;
  bool _listeningExpanded = false;
  bool _friendsExpanded = false;
  bool pushDayBefore = false;
  bool pushOnTheDay = false;
  bool pushTicketDelivery = false;
  bool pushFavArtistConcert = false;
  bool pushPinnedConcert = false;
  bool pushBlogDraft = false;

  static const _divider = Divider(
    height: 1,
    thickness: 1,
    color: Color(0x143B2A20),
  );

  // [백엔드 수정] 알림함 메뉴 배지 - 안 읽은 알림 수(실패하면 배지 없이).
  int _unreadNotifications = 0;

  // [백엔드 수정] 흔들어 만난 친구 카드에 내 다음 공연 보여주기(서버 설정, 못 불러오면 줄 숨김).
  bool? _shareNextConcert;

  Future<void> _loadShareNextConcert() async {
    try {
      final value = await ConnectionService().getShareNextConcert();
      if (mounted) setState(() => _shareNextConcert = value);
    } catch (_) {}
  }

  Future<void> _setShareNextConcert(bool v) async {
    final prev = _shareNextConcert;
    setState(() => _shareNextConcert = v);
    try {
      await ConnectionService().setShareNextConcert(v);
    } catch (e) {
      if (mounted) setState(() => _shareNextConcert = prev);
      _showSaveError(e, label: '내 다음 공연도 보여주기');
    }
  }

  Future<void> _loadUnreadNotifications() async {
    try {
      final count = await NotificationsService().unreadCount();
      if (mounted) setState(() => _unreadNotifications = count);
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _appSettings.load();
    _appSettings.addListener(_onAppSettingsChanged);
    _loadNotificationSettings();
    _loadUnreadNotifications();
    FcmService.instance.changes.addListener(_loadUnreadNotifications);
    _loadShareNextConcert();
  }

  @override
  void dispose() {
    FcmService.instance.changes.removeListener(_loadUnreadNotifications);
    _appSettings.removeListener(_onAppSettingsChanged);
    super.dispose();
  }

  void _onAppSettingsChanged() {
    if (!mounted) return;
    setState(() {});
  }

  // [백엔드 수정]
  // 저장 실패 시 안내 표시(값 되돌리기는 AppSettingsStore가 처리).
  Future<void> _setShowExpectedSetlist(bool v) async {
    try {
      await _appSettings.setShowExpectedSetlist(v);
    } catch (e) {
      _showSaveError(e, label: '예상 셋리스트 보기');
    }
  }

  // 기기 로컬 저장이라 실패할 일이 거의 없지만(서버 왕복 없음), 다른 설정들과
  // 형태를 맞춰 실패 안내만 동일하게 남겨둠.
  Future<void> _setPreferredMusicService(MusicService v) async {
    try {
      await _appSettings.setPreferredMusicService(v);
    } catch (e) {
      _showSaveError(e, label: '노래 들을 앱');
    }
  }

  // [백엔드 수정] 티켓 열 때 노래 재생 토글 추가.
  Future<void> _setPlayTicketPreview(bool v) async {
    try {
      await _appSettings.setPlayTicketPreview(v);
    } catch (e) {
      _showSaveError(e, label: '티켓 열면 노래 틀기');
    }
  }

  Future<void> _loadNotificationSettings() async {
    try {
      final s = await _notifSettingsService.fetch();
      if (!mounted) return;
      setState(() {
        pushDayBefore = s.dayBefore;
        pushOnTheDay = s.concertDay;
        pushTicketDelivery = s.delivery;
        pushFavArtistConcert = s.newConcert;
        pushPinnedConcert = s.ticketing;
        pushBlogDraft = s.blogDraft;
      });
    } catch (_) {
      // 조회에 실패하면 기본값(꺼짐)으로 남겨둡니다. 스위치를 직접 켜면
      // 다시 저장을 시도합니다.
    }
  }

  /// [백엔드 수정]
  /// - `before_concert` → `day_before`/`concert_day`로 분리
  Future<void> _setDayBefore(bool v) async {
    final prev = pushDayBefore;
    setState(() => pushDayBefore = v);
    try {
      await _notifSettingsService.update(dayBefore: v);
    } catch (e) {
      if (!mounted) return;
      setState(() => pushDayBefore = prev);
      _showSaveError(e);
    }
  }

  Future<void> _setConcertDay(bool v) async {
    final prev = pushOnTheDay;
    setState(() => pushOnTheDay = v);
    try {
      await _notifSettingsService.update(concertDay: v);
    } catch (e) {
      if (!mounted) return;
      setState(() => pushOnTheDay = prev);
      _showSaveError(e);
    }
  }

  Future<void> _setDelivery(bool v) async {
    final prev = pushTicketDelivery;
    setState(() => pushTicketDelivery = v);
    try {
      await _notifSettingsService.update(delivery: v);
    } catch (e) {
      if (!mounted) return;
      setState(() => pushTicketDelivery = prev);
      _showSaveError(e);
    }
  }

  /// [백엔드 수정]
  /// 선호 아티스트 공연 알림 서버 저장
  Future<void> _setFavArtistConcert(bool v) async {
    final prev = pushFavArtistConcert;
    setState(() => pushFavArtistConcert = v);
    try {
      await _notifSettingsService.update(newConcert: v);
    } catch (e) {
      if (!mounted) return;
      setState(() => pushFavArtistConcert = prev);
      _showSaveError(e);
    }
  }

  /// [백엔드 수정] 감상 메모 정리 알림 서버 저장
  Future<void> _setBlogDraft(bool v) async {
    final prev = pushBlogDraft;
    setState(() => pushBlogDraft = v);
    try {
      await _notifSettingsService.update(blogDraft: v);
    } catch (e) {
      if (!mounted) return;
      setState(() => pushBlogDraft = prev);
      _showSaveError(e);
    }
  }

  /// [백엔드 수정]
  /// 찜 공연 알림 서버 저장
  Future<void> _setPinnedConcert(bool v) async {
    final prev = pushPinnedConcert;
    setState(() => pushPinnedConcert = v);
    try {
      await _notifSettingsService.update(ticketing: v);
    } catch (e) {
      if (!mounted) return;
      setState(() => pushPinnedConcert = prev);
      _showSaveError(e);
    }
  }

  void _showSaveError(Object e, {String label = '알림'}) {
    if (!mounted) return;
    final message = e is ApiException ? e.message : '잠시 후 다시 시도해주세요.';
    showPaperSnackBar(context, "'$label' 설정을 저장하지 못했어요. $message");
  }

  void _openMemberSettingsSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: PaperColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      builder: (context) => const MemberSettingsSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DiaryPageFrame(
      pageTextureEnabled: false,
      isTabRoot: true,
      sideTabs: buildDiarySideTabs(context, active: DiaryTab.settings),
      landscapeCompanionPanel: DiaryLandscapeCoverPanel(
        child: buildUpcomingTicketLandscapePanel(),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 18, 18, 18),
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.passthrough,
          children: [
            Container(
              decoration: BoxDecoration(
                color: PaperColors.card,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: PaperColors.ink.withValues(alpha: 0.10),
                ),
                boxShadow: [
                  BoxShadow(
                    color: PaperColors.ink.withValues(alpha: 0.12),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // [백엔드 수정]
                    // Builder로 감싸 DiaryPageFrame 자손 context에서 sp() 계산.
                    Builder(
                      builder: (innerContext) => Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                        child: Text(
                          '설정',
                          style: TextStyle(
                            fontSize: innerContext.sp(18),
                            fontWeight: FontWeight.w900,
                            color: PaperColors.ink,
                          ),
                        ),
                      ),
                    ),
                    _divider,
                    Expanded(
                      child: ListView(
                        // [백엔드 수정] 내용이 화면보다 길 때만 스크롤.
                        physics: const ScrollPhysics(),
                        padding: EdgeInsets.zero,
                        children: [
                          _LoginStatusBanner(
                            onTap: () => _openMemberSettingsSheet(context),
                          ),
                          const _SectionLabel('소리·감상'),
                          Theme(
                            data: Theme.of(
                              context,
                            ).copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              key: const PageStorageKey(
                                'audio-volume-settings',
                              ),
                              initiallyExpanded: _audioExpanded,
                              onExpansionChanged: (value) =>
                                  setState(() => _audioExpanded = value),
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              childrenPadding: const EdgeInsets.fromLTRB(
                                16,
                                8,
                                16,
                                8,
                              ),
                              title: Builder(
                                builder: (innerContext) => Text(
                                  '소리',
                                  style: TextStyle(
                                    fontSize: innerContext.sp(15),
                                    fontWeight: FontWeight.w800,
                                    color: PaperColors.ink,
                                  ),
                                ),
                              ),
                              trailing: Icon(
                                _audioExpanded
                                    ? Icons.keyboard_arrow_down
                                    : Icons.keyboard_arrow_right,
                                color: PaperColors.muted,
                              ),
                              children: const [AudioVolumeSettings()],
                            ),
                          ),
                          _divider,
                          Theme(
                            data: Theme.of(context).copyWith(
                              dividerColor: Colors.transparent,
                              splashColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                            ),
                            child: ExpansionTile(
                              key: const PageStorageKey(
                                'concert-listening-settings',
                              ),
                              initiallyExpanded: _listeningExpanded,
                              onExpansionChanged: (value) =>
                                  setState(() => _listeningExpanded = value),
                              trailing: Icon(
                                _listeningExpanded
                                    ? Icons.keyboard_arrow_down
                                    : Icons.keyboard_arrow_right,
                                color: PaperColors.muted,
                              ),
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              childrenPadding: EdgeInsets.zero,
                              title: Builder(
                                builder: (innerContext) => Text(
                                  '공연 감상',
                                  style: TextStyle(
                                    fontSize: innerContext.sp(15),
                                    fontWeight: FontWeight.w800,
                                    color: PaperColors.ink,
                                  ),
                                ),
                              ),
                              children: [
                                _SwitchRow(
                                  title: '예상 셋리스트 보기',
                                  value: _appSettings.showExpectedSetlist,
                                  onChanged: _setShowExpectedSetlist,
                                  indent: true,
                                ),
                                _divider,
                                _SwitchRow(
                                  title: '티켓 열면 노래 틀기',
                                  value: _appSettings.playTicketPreview,
                                  onChanged: _setPlayTicketPreview,
                                  indent: true,
                                ),
                                _divider,
                                _MusicServiceRow(
                                  value: _appSettings.preferredMusicService,
                                  onChanged: _setPreferredMusicService,
                                ),
                              ],
                            ),
                          ),
                          _divider,
                          const _SectionLabel('알림'),
                          if (FcmService.supported)
                            ValueListenableBuilder<String>(
                              valueListenable: FcmService.instance.status,
                              builder: (context, status, _) => ListTile(
                                title: Text(
                                  status,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: PaperColors.muted,
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.settings_outlined,
                                  color: PaperColors.muted,
                                  size: 20,
                                ),
                                onTap: () async {
                                  try {
                                    await FcmService.instance
                                        .openSystemSettings();
                                  } catch (_) {
                                    if (context.mounted) {
                                      showPaperSnackBar(
                                        context,
                                        '휴대폰 설정에서 알림 권한을 확인해주세요.',
                                      );
                                    }
                                  }
                                },
                              ),
                            ),
                          Theme(
                            data: Theme.of(context).copyWith(
                              dividerColor: Colors.transparent,
                              splashColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                            ),
                            child: ExpansionTile(
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              childrenPadding: EdgeInsets.zero,
                              initiallyExpanded: pushExpanded,
                              onExpansionChanged: (v) =>
                                  setState(() => pushExpanded = v),
                              // [백엔드 수정] "설정" 타이틀과 같은 이유로 Builder 추가.
                              title: Builder(
                                builder: (innerContext) => Text(
                                  '알림 받기',
                                  style: TextStyle(
                                    fontSize: innerContext.sp(15),
                                    fontWeight: FontWeight.w800,
                                    color: PaperColors.ink,
                                  ),
                                ),
                              ),
                              trailing: Icon(
                                pushExpanded
                                    ? Icons.keyboard_arrow_down
                                    : Icons.keyboard_arrow_right,
                                color: PaperColors.muted,
                              ),
                              children: [
                                _divider,
                                _SwitchRow(
                                  title: '하루 전 알림',
                                  value: pushDayBefore,
                                  onChanged: _setDayBefore,
                                  indent: true,
                                ),
                                _divider,
                                _SwitchRow(
                                  title: '공연 당일 알림',
                                  value: pushOnTheDay,
                                  onChanged: _setConcertDay,
                                  indent: true,
                                ),
                                _divider,
                                _SwitchRow(
                                  title: '티켓 배송일 알림',
                                  subtitle: '배송일이 확인된 티켓만 알려드려요',
                                  value: pushTicketDelivery,
                                  onChanged: _setDelivery,
                                  indent: true,
                                ),
                                _divider,
                                // [백엔드 수정]
                                // new_concert로 서버 저장
                                _SwitchRow(
                                  title: '찜한 아티스트 새 공연 알림',
                                  subtitle: '출연진 정보가 있는 공연만 알려드려요',
                                  value: pushFavArtistConcert,
                                  onChanged: _setFavArtistConcert,
                                  indent: true,
                                ),
                                _divider,
                                // [백엔드 수정]
                                // ticketing으로 서버 저장
                                _SwitchRow(
                                  title: '찜한 공연 예매 알림',
                                  subtitle: '예매일이 확인된 공연만 알려드려요',
                                  value: pushPinnedConcert,
                                  onChanged: _setPinnedConcert,
                                  indent: true,
                                ),
                                // [백엔드 수정] 감상 메모 정리 알림은 안 보냄(블로그 공유에서만 씀).
                                // _divider,
                                // // [백엔드 수정] blog_draft로 서버 저장
                                // _SwitchRow(
                                //   title: '감상 메모 정리 알림',
                                //   value: pushBlogDraft,
                                //   onChanged: _setBlogDraft,
                                //   indent: true,
                                // ),
                              ],
                            ),
                          ),
                          _divider,
                          // [백엔드 수정]
                          // GET/PATCH/DELETE /notifications 진입 메뉴 추가(Builder는 DiaryFrameScale용 자손 context).
                          Builder(
                            builder: (menuContext) => _MenuRow(
                              title: '알림함',
                              badgeCount: _unreadNotifications,
                              // [백엔드 수정] 닫고 나면 읽은 만큼 배지 갱신.
                              onTap: () async {
                                await NotificationsScreen.show(
                                  menuContext,
                                  frameScale:
                                      DiaryFrameScale.maybeOf(menuContext) ??
                                      diaryScaleFromMediaQuery(menuContext),
                                );
                                _loadUnreadNotifications();
                              },
                            ),
                          ),
                          _divider,
                          const _SectionLabel(
                            '나누기',
                            help:
                                '흔들어서 공연 기록을 나눠 보세요!\n\n'
                                '1. 친구와 함께 다이어리 화면에서 휴대폰을 흔들어 주세요.\n'
                                '2. 나누기 화면이 열리면 두 휴대폰의 윗부분을 가까이 맞대 주세요.\n'
                                '3. 연결되면 서로의 공연 기록을 확인할 수 있어요.\n\n'
                                '아래 ‘공연 기록 나누기’에서 ‘흔들어서 기록 나누기’를 켜 주세요.',
                          ),
                          // [백엔드 수정]
                          // 연결된 친구 목록은 일회용 만남(다이어리에서 흔들기)으로 바뀌어 꺼 둠.
                          // Builder(
                          //   builder: (menuContext) => _MenuRow(
                          //     title: '연결된 친구',
                          //     onTap: () => ConnectionsScreen.show(
                          //       menuContext,
                          //       frameScale:
                          //           DiaryFrameScale.maybeOf(menuContext) ??
                          //           diaryScaleFromMediaQuery(menuContext),
                          //     ),
                          //   ),
                          // ),
                          // [백엔드 수정] 친구 토글 2개를 "공연 감상 설정"처럼 펼치는 항목 하나로 묶음.
                          Theme(
                            data: Theme.of(context).copyWith(
                              dividerColor: Colors.transparent,
                              splashColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                            ),
                            child: ExpansionTile(
                              key: const PageStorageKey('friend-settings'),
                              initiallyExpanded: _friendsExpanded,
                              onExpansionChanged: (value) =>
                                  setState(() => _friendsExpanded = value),
                              trailing: Icon(
                                _friendsExpanded
                                    ? Icons.keyboard_arrow_down
                                    : Icons.keyboard_arrow_right,
                                color: PaperColors.muted,
                              ),
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              childrenPadding: EdgeInsets.zero,
                              title: Builder(
                                builder: (innerContext) => Text(
                                  '공연 기록 나누기',
                                  style: TextStyle(
                                    fontSize: innerContext.sp(15),
                                    fontWeight: FontWeight.w800,
                                    color: PaperColors.ink,
                                  ),
                                ),
                              ),
                              children: [
                                _SwitchRow(
                                  title: '흔들어서 기록 나누기',
                                  value: _appSettings.shakeToMeet,
                                  onChanged: _appSettings.setShakeToMeet,
                                  indent: true,
                                ),
                                if (_shareNextConcert != null) ...[
                                  _divider,
                                  _SwitchRow(
                                    title: '내 다음 공연도 보여주기',
                                    value: _shareNextConcert!,
                                    onChanged: _setShareNextConcert,
                                    indent: true,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          Center(
                            child: TextButton(
                              onPressed: _openPrivacyPolicy,
                              style: TextButton.styleFrom(
                                foregroundColor: PaperColors.ink.withValues(
                                  alpha: .5,
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 11,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                              child: const Text('개인정보처리방침'),
                            ),
                          ),
                          ValueListenableBuilder<bool>(
                            valueListenable:
                                NewsAdService.instance.privacyOptionsRequired,
                            builder: (context, required, _) => !required
                                ? const SizedBox.shrink()
                                : Center(
                                    child: TextButton(
                                      onPressed: () async {
                                        try {
                                          await NewsAdService.instance
                                              .showPrivacyOptions();
                                        } catch (_) {
                                          if (context.mounted) {
                                            showPaperSnackBar(
                                              context,
                                              '광고 개인정보 설정을 열지 못했어요. 다시 시도해주세요.',
                                            );
                                          }
                                        }
                                      },
                                      child: const Text('광고 개인정보 설정'),
                                    ),
                                  ),
                          ),
                          Center(
                            child: TextButton(
                              onPressed: _deletingAccount
                                  ? null
                                  : _deleteAccount,
                              style: TextButton.styleFrom(
                                foregroundColor: PaperColors.ink.withValues(
                                  alpha: .5,
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 11,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                              child: Text(
                                _deletingAccount ? '탈퇴 확인 중…' : '회원탈퇴',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Positioned(
              top: -7,
              left: 0,
              right: 0,
              child: Center(child: MaskingTape(width: 64, height: 16)),
            ),
          ],
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  final String title;
  final VoidCallback onTap;
  // [백엔드 수정] 0보다 크면 오른쪽에 숫자 배지(알림함 안 읽은 수).
  final int badgeCount;

  const _MenuRow({
    required this.title,
    required this.onTap,
    this.badgeCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: onTap,
      pressScale: 0.985,
      tapScale: 1.02,
      child: SizedBox(
        height: 56,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: context.sp(15),
                    fontWeight: FontWeight.w800,
                    color: PaperColors.ink,
                  ),
                ),
              ),
              if (badgeCount > 0)
                Container(
                  margin: const EdgeInsets.only(right: 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: PaperColors.stamp,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    badgeCount > 99 ? '99+' : '$badgeCount',
                    style: TextStyle(
                      fontSize: context.sp(11),
                      fontWeight: FontWeight.w900,
                      color: PaperColors.card,
                    ),
                  ),
                ),
              const Icon(Icons.chevron_right, color: PaperColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  // "푸쉬 알림" 하위 항목처럼 상위 줄과 구분되게 왼쪽으로 들여써야 할 때 true.
  final bool indent;

  const _SwitchRow({
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.indent = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => onChanged(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: EdgeInsets.fromLTRB(indent ? 32 : 16, 8, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: context.sp(indent ? 14 : 15),
                          fontWeight: indent
                              ? FontWeight.w700
                              : FontWeight.w800,
                          color: PaperColors.ink,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle!,
                          style: TextStyle(
                            fontSize: context.sp(11),
                            color: PaperColors.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                // 초록 기본 스위치 대신 갈색 잉크
                Switch.adaptive(
                  value: value,
                  onChanged: onChanged,
                  activeThumbColor: PaperColors.card,
                  activeTrackColor: PaperColors.ink.withValues(alpha: 0.8),
                  inactiveThumbColor: PaperColors.muted,
                  inactiveTrackColor: PaperColors.tile,
                  trackOutlineColor: WidgetStatePropertyAll(
                    PaperColors.ink.withValues(alpha: 0.18),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 셋리스트 포스트잇/기사 아이콘에 쓰일 기본 음악 서비스 선택.
/// 포스트잇에서 꾹 눌러 바꾸는 건 화면 하나짜리 임시값이고, 여기서 바꾸는
/// 값만 앱 전역 기본값으로 저장됨([AppSettingsStore.preferredMusicService]).
class _MusicServiceRow extends StatelessWidget {
  final MusicService value;
  final ValueChanged<MusicService> onChanged;

  const _MusicServiceRow({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final label = Text(
      '노래 들을 앱',
      maxLines: 1,
      style: TextStyle(
        fontSize: context.sp(14),
        fontWeight: FontWeight.w700,
        color: PaperColors.ink,
      ),
    );
    final icons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final service in MusicService.values) ...[
          _ServiceIconButton(
            service: service,
            selected: service == value,
            onTap: () => onChanged(service),
          ),
          if (service != MusicService.values.last) const SizedBox(width: 6),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(left: 32, right: 16),
      // [백엔드 수정] 제목+아이콘이 한 줄에 안 들어가면(분할 화면 등) 아이콘을 아래 줄로 -
      // 한 줄에 억지로 두면 "노래 들을 / 앱"처럼 꺾였음(아이콘은 누르기 좋게 크기 유지).
      child: LayoutBuilder(
        builder: (context, box) {
          final labelWidth = (TextPainter(
            text: TextSpan(text: '노래 들을 앱', style: label.style),
            textDirection: TextDirection.ltr,
            textScaler: MediaQuery.textScalerOf(context),
          )..layout()).width;
          // 아이콘 버튼 하나 = 18 + 안쪽 여백 14 + 테두리 약 3
          final iconsWidth =
              MusicService.values.length * 35.0 +
              (MusicService.values.length - 1) * 6;
          if (labelWidth + 12 + iconsWidth <= box.maxWidth) {
            return SizedBox(
              height: 56,
              child: Row(
                children: [
                  Expanded(child: label),
                  icons,
                ],
              ),
            );
          }
          // 폭을 줄 전체로 - 내용 폭만큼이면 펼침 항목이 가운데로 놓아 들여쓰기가 어긋났음
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label,
                const SizedBox(height: 10),
                FittedBox(fit: BoxFit.scaleDown, child: icons),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ServiceIconButton extends StatelessWidget {
  final MusicService service;
  final bool selected;
  final VoidCallback onTap;

  const _ServiceIconButton({
    required this.service,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: selected
              ? service.color.withValues(alpha: 0.15)
              : Colors.transparent,
          border: Border.all(
            color: selected
                ? service.color
                : PaperColors.ink.withValues(alpha: 0.15),
            width: selected ? 1.4 : 1,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Opacity(
          opacity: selected ? 1 : 0.55,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Image.asset(service.iconAsset, width: 18, height: 18),
          ),
        ),
      ),
    );
  }
}

/// 설정 인덱스 최상단에서 현재 로그인 상태(게스트/닉네임)를 미리 보여주는 배지.
/// 탭하면 "회원 설정" 시트(아래 [_MemberSettingsSheet])가 그대로 열립니다.
class _LoginStatusBanner extends StatelessWidget {
  final VoidCallback onTap;

  const _LoginStatusBanner({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AuthService.instance,
      builder: (context, _) {
        final auth = AuthService.instance;
        final nickname = auth.currentUser?.nickname;
        // [백엔드 수정] 게스트도 닉네임을 정했으면 그 이름을 보여줌.
        final label = nickname != null && nickname.trim().isNotEmpty
            ? nickname
            : '게스트로 이용 중';

        final isGuest = auth.isGuest;
        return PressableScale(
          onTap: onTap,
          pressScale: 0.985,
          tapScale: 1.02,
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
            decoration: BoxDecoration(
              color: PaperColors.tile,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: PaperColors.ink.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              children: [
                ProfileAvatar(size: context.rs(46), name: nickname),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: context.sp(15),
                          fontWeight: FontWeight.w900,
                          color: PaperColors.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isGuest
                            ? '눌러서 로그인 방식 선택'
                            : AuthService.instance.providerLabel,
                        style: TextStyle(
                          fontSize: context.sp(12),
                          fontWeight: FontWeight.w600,
                          color: isGuest
                              ? PaperColors.stamp
                              : PaperColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: PaperColors.muted),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 설정 묶음 제목(소리·감상 / 알림 / 친구). 줄마다 아이콘을 다는 대신 묶음
/// 위에 테이프 라벨을 붙여 구분함.
Future<void> _showSharingHelp(BuildContext context, String message) {
  final overlay = Navigator.of(context, rootNavigator: true).overlay!;
  final box = context.findRenderObject()! as RenderBox;
  final anchor = box.localToGlobal(
    const Offset(19.2, 22),
    ancestor: overlay.context.findRenderObject(),
  );
  final style = TextStyle(
    fontSize: context.sp(13),
    height: 1.6,
    color: PaperColors.ink,
  );
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '도움말 닫기',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 180),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final progress = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: progress,
        child: ScaleTransition(
          scale: progress,
          alignment: Alignment(
            anchor.dx / MediaQuery.sizeOf(context).width * 2 - 1,
            anchor.dy / MediaQuery.sizeOf(context).height * 2 - 1,
          ),
          child: child,
        ),
      );
    },
    pageBuilder: (context, animation, secondaryAnimation) => LayoutBuilder(
      builder: (context, constraints) {
        final padding = MediaQuery.paddingOf(context);
        final width = (constraints.maxWidth - 40).clamp(0.0, 300.0);
        final painter = TextPainter(
          text: TextSpan(text: message, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: (width - 36).clamp(0.0, double.infinity));
        final height = (painter.height + 36).clamp(
          0.0,
          constraints.maxHeight - padding.vertical - 40,
        );
        painter.dispose();
        final left = (anchor.dx - width / 2).clamp(
          20.0,
          constraints.maxWidth - width - 20,
        );
        final above = anchor.dy - height - 20;
        final top = (above >= padding.top + 20 ? above : anchor.dy + 20).clamp(
          padding.top + 20,
          constraints.maxHeight - padding.bottom - height - 20,
        );
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: width,
              height: height,
              child: Material(
                color: const Color(0xFFFFFBF3),
                elevation: 8,
                shadowColor: Colors.black26,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(
                    color: PaperColors.muted.withValues(alpha: .25),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(18),
                    child: Text(message, style: style),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _SectionLabel extends StatelessWidget {
  final String text;
  final String? help;

  const _SectionLabel(this.text, {this.help});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 20, 16, 2),
      child: Row(
        children: [
          TapeLabel(text),
          if (help != null) ...[
            const SizedBox(width: 2.4),
            Builder(
              builder: (iconContext) => Semantics(
                button: true,
                label: '공연 기록 나누기 도움말',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _showSharingHelp(iconContext, help!),
                  child: const SizedBox(
                    width: 44,
                    height: 44,
                    child: Padding(
                      padding: EdgeInsets.only(left: 7.2),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Icon(
                          Icons.help_outline_rounded,
                          size: 24,
                          color: PaperColors.muted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
