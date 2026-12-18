import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:neom_commons/app_flavour.dart';
import 'package:neom_commons/ui/theme/app_color.dart';
import 'package:neom_commons/ui/theme/app_theme.dart';
import 'package:neom_commons/ui/widgets/custom_image.dart';
import 'package:neom_commons/utils/admineom_sso_launcher.dart';
import 'package:neom_commons/utils/app_alerts.dart';
import 'package:neom_commons/utils/auth_guard.dart';
import 'package:neom_commons/utils/constants/app_assets.dart';
import 'package:neom_commons/utils/constants/translations/app_translation_constants.dart';
import 'package:neom_core/app_config.dart';
import 'package:neom_core/app_properties.dart';
import 'package:neom_core/data/firestore/activity_feed_firestore.dart';
import 'package:neom_core/data/firestore/inbox_firestore.dart';
import 'package:neom_core/domain/use_cases/login_service.dart';
import 'package:neom_core/domain/use_cases/release_upload_service.dart';
import 'package:neom_core/domain/use_cases/settings_service.dart';
import 'package:neom_core/domain/use_cases/user_service.dart';
import 'package:neom_core/utils/app_gates.dart';
import 'package:neom_core/utils/constants/app_route_constants.dart';
import 'package:neom_core/utils/enums/app_in_use.dart';
import 'package:neom_core/utils/enums/itemlist_type.dart';
import 'package:neom_core/utils/enums/search_type.dart';
import 'package:neom_core/utils/enums/subscription_level.dart';
import 'package:neom_core/utils/enums/subscription_status.dart';
import 'package:neom_core/utils/enums/user_role.dart';
import 'package:neom_core/utils/enums/verification_level.dart';
import 'package:neom_core/utils/neom_error_logger.dart';
import 'package:sint/sint.dart';

import '../../utils/constants/home_translation_constants.dart';
import '../home_controller.dart';

/// Instagram-style left sidebar navigation for web.
/// Collapsed (72px) on screens ≤ 1400px, expanded (220px) on wider screens.
class LeftSidebar extends StatefulWidget {
  final bool expanded;
  final int currentTabIndex;
  final Function(int) onTabSelected;

  const LeftSidebar({
    super.key,
    this.expanded = false,
    required this.currentTabIndex,
    required this.onTabSelected,
  });

  @override
  State<LeftSidebar> createState() => _LeftSidebarState();
}

class _LeftSidebarState extends State<LeftSidebar> with WidgetsBindingObserver {
  Timer? _pollingTimer;
  int _unreadNotifications = 0;
  int _unreadInbox = 0;

  String get _profileId => Sint.isRegistered<UserService>()
      ? Sint.find<UserService>().profile.id
      : '';

  String get _profileImg {
    if (!Sint.isRegistered<UserService>()) return '';
    final url = Sint.find<UserService>().profile.photoUrl.trim();
    return url.startsWith('http') ? url : '';
  }

  String get _profileName => Sint.isRegistered<UserService>()
      ? Sint.find<UserService>().profile.name
      : '';

  /// True if user has an active creator+ subscription, legacy creator
  /// verification, or support+ role (for NUPALE/CASETE/Wallet/ReleaseUpload).
  bool get _isCreatorOrSupport {
    if (!Sint.isRegistered<UserService>()) return false;
    final service = Sint.find<UserService>();
    if (service.user.userRole.value >= UserRole.support.value) return true;
    final sub = service.userSubscription;
    if (sub != null) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final notExpired = sub.endDate <= 0 || sub.endDate > now;
      final isActiveStatus = sub.status == SubscriptionStatus.active ||
          sub.status == SubscriptionStatus.trial ||
          sub.isInGracePeriod;
      return notExpired &&
          isActiveStatus &&
          (sub.level?.value ?? SubscriptionLevel.freemium.value) >=
              SubscriptionLevel.creator.value;
    }
    return service.profile.verificationLevel.value >= VerificationLevel.creator.value;
  }

  /// True if user has support+ role (for Release Upload and Admineom SSO)
  bool get _isSupportOrAbove {
    if (!Sint.isRegistered<UserService>()) return false;
    return Sint.find<UserService>().user.userRole.value >= UserRole.support.value;
  }

  /// True for privileged roles strictly above `subscriber` (editor, support,
  /// erp, pos, developer, admin, superAdmin) — used for Experimental features.
  bool get _isAboveSubscriber {
    if (AppConfig.instance.isGuestMode || !Sint.isRegistered<UserService>()) {
      return false;
    }
    return Sint.find<UserService>().user.userRole.value >
        UserRole.subscriber.value;
  }

  /// How often unread counts are refreshed while the tab is visible.
  static const _pollInterval = Duration(minutes: 2);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_profileId.isNotEmpty) {
      _loadCounts();
      _startPolling();
    }
  }

  void _startPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(_pollInterval, (_) => _loadCounts());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (_profileId.isEmpty) return;
    if (state == AppLifecycleState.resumed) {
      // Counts went stale while away: refresh now, then resume polling.
      _loadCounts();
      _startPolling();
    } else {
      // Hidden tab / backgrounded app: stop spending Firestore reads.
      _pollingTimer?.cancel();
      _pollingTimer = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollingTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadCounts() async {
    if (_profileId.isEmpty) return;
    try {
      final results = await Future.wait([
        ActivityFeedFirestore().getUnreadNotificationsCount(_profileId),
        InboxFirestore().getUnreadInboxCount(_profileId),
      ]);
      if (mounted) {
        setState(() {
          _unreadNotifications = results[0];
          _unreadInbox = results[1];
        });
      }
    } catch (e, st) {
      NeomErrorLogger.recordError(e, st, module: 'neom_home', operation: '_loadCounts');
    }
  }

  @override
  Widget build(BuildContext context) {
    final double sidebarWidth = widget.expanded ? 200 : 72;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: sidebarWidth,
      padding: EdgeInsets.only(left: widget.expanded ? 10 : 0),
      decoration: BoxDecoration(
        gradient: AppTheme.appBoxDecoration.gradient,
        border: Border(
          right: BorderSide(color: AppColor.borderSubtle),
        ),
      ),
      child: Column(
        children: [
          // Logo — tap to show app version (same as mobile HomeAppBar)
          GestureDetector(
            onTap: () {
              AppAlerts.showAlert(context, message: "${AppTranslationConstants.version.tr} "
                  "${AppConfig.instance.appVersion}");
            },
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical: 20,
                horizontal: widget.expanded ? 16 : 0,
              ),
              child: widget.expanded
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: Image.asset(AppAssets.logoCompanyWhite, height: 28, fit: BoxFit.contain),
                    )
                  : Image.asset(AppAssets.logoCompanyWhite, height: 24, fit: BoxFit.contain),
            ),
          ),

          // Navigation items
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 4),
              children: [
                if (AppConfig.instance.appInUse == AppInUse.c) ...[
                  _NavItem(
                    icon: Icons.home_rounded,
                    label: 'cyberTabAgora'.tr,
                    expanded: widget.expanded,
                    isActive: widget.currentTabIndex == 0,
                    onTap: () => widget.onTabSelected(0),
                  ),
                  _NavItem(
                    icon: Icons.search,
                    label: HomeTranslationConstants.navSearch.tr,
                    expanded: widget.expanded,
                    onTap: () {
                      if (Sint.isRegistered<HomeController>()) {
                        Sint.find<HomeController>().toggleSearchPanel();
                      } else {
                        Sint.toNamed(AppRouteConstants.search, arguments: [SearchType.any]);
                      }
                    },
                  ),
                  _NavItem(
                    icon: Icons.waves_rounded,
                    label: 'cyberTabPulse'.tr,
                    expanded: widget.expanded,
                    isActive: widget.currentTabIndex == 1,
                    onTap: () => widget.onTabSelected(1),
                  ),
                  _NavItem(
                    icon: Icons.biotech_outlined,
                    label: 'cyberTabLab'.tr,
                    expanded: widget.expanded,
                    isActive: widget.currentTabIndex == 2,
                    onTap: () => widget.onTabSelected(2),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: widget.expanded ? 6 : 4, vertical: 8),
                    child: Tooltip(
                      message: widget.expanded ? '' : HomeTranslationConstants.navChamber.tr,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => Sint.toNamed(AppRouteConstants.generator),
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: widget.expanded ? 12 : 0,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  Theme.of(context).colorScheme.primary.withAlpha(60),
                                  Theme.of(context).colorScheme.primary.withAlpha(30),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Theme.of(context).colorScheme.primary.withAlpha(100),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: widget.expanded
                                  ? MainAxisAlignment.start
                                  : MainAxisAlignment.center,
                              children: [
                                Icon(Icons.auto_awesome,
                                  color: Theme.of(context).colorScheme.primary,
                                  size: 22,
                                ),
                                if (widget.expanded) ...[
                                  const SizedBox(width: 12),
                                  Flexible(
                                    child: Text(
                                      HomeTranslationConstants.navChamber.tr,
                                      style: TextStyle(
                                        color: Theme.of(context).colorScheme.primary,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 15,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  _NavItem(
                    icon: Icons.view_in_ar_rounded,
                    label: 'Experiencias 3D',
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.chamberExperiences),
                  ),
                  _NavItem(
                    icon: Icons.podcasts_outlined,
                    label: 'cyberTabSanctuary'.tr,
                    expanded: widget.expanded,
                    isActive: widget.currentTabIndex == 3,
                    onTap: () => widget.onTabSelected(3),
                  ),
                  _NavItem(
                    icon: Icons.science_outlined,
                    label: 'cyberTabJournal'.tr,
                    expanded: widget.expanded,
                    isActive: widget.currentTabIndex == 4,
                    onTap: () => widget.onTabSelected(4),
                  ),
                  if (AppGates.canUseCyberneomLab()) ...[
                    _NavItem(
                      icon: Icons.monitor_heart_outlined,
                      label: 'Monitor EEG',
                      expanded: widget.expanded,
                      onTap: () => Sint.toNamed('/eeg'),
                    ),
                    _NavItem(
                      icon: Icons.speed_outlined,
                      label: 'PAR Readiness',
                      expanded: widget.expanded,
                      onTap: () => Sint.toNamed('/par'),
                    ),
                  ],
                  _NavItem(
                    icon: Icons.headphones_outlined,
                    label: HomeTranslationConstants.navAudio.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.audioPlayer),
                  ),
                  _NavItem(
                    icon: Icons.record_voice_over_outlined,
                    label: 'Salas en Vivo',
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.liveDiscover),
                  ),
                  if (AppFlavour.showLevitation())
                    _NavItem(
                      icon: Icons.waves,
                      label: HomeTranslationConstants.navLevitation.tr,
                      expanded: widget.expanded,
                      onTap: () => Sint.toNamed(AppRouteConstants.levitationLab),
                    ),
                  if (AppFlavour.showInterComm() && AppGates.canUseHiddenBeta() && _isSupportOrAbove)
                    _NavItem(
                      icon: Icons.compare_arrows,
                      label: HomeTranslationConstants.navInter.tr,
                      expanded: widget.expanded,
                      onTap: () => Sint.toNamed('/inter'),
                    ),
                ] else ...[
                _NavItem(
                  icon: Icons.home_rounded,
                  label: HomeTranslationConstants.navHome.tr,
                  expanded: widget.expanded,
                  isActive: widget.currentTabIndex == 0,
                  onTap: () => widget.onTabSelected(0),
                ),
                _NavItem(
                  icon: Icons.search,
                  label: HomeTranslationConstants.navSearch.tr,
                  expanded: widget.expanded,
                  onTap: () {
                    // Desktop/Web shell: toggle search panel overlay (Instagram-style)
                    if (Sint.isRegistered<HomeController>()) {
                      Sint.find<HomeController>().toggleSearchPanel();
                    } else {
                      Sint.toNamed(AppRouteConstants.search, arguments: [SearchType.any]);
                    }
                  },
                ),
                _NavItem(
                  icon: Icons.event_outlined,
                  label: HomeTranslationConstants.navEvents.tr,
                  expanded: widget.expanded,
                  isActive: widget.currentTabIndex == 1,
                  onTap: () => AuthGuard.protect(
                    context,
                    () => widget.onTabSelected(1),
                    redirectRoute: AppRouteConstants.events,
                  ),
                ),
                if (AppFlavour.showGenerator())
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: widget.expanded ? 6 : 4, vertical: 8),
                    child: Tooltip(
                      message: widget.expanded ? '' : HomeTranslationConstants.navChamber.tr,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => Sint.toNamed(AppRouteConstants.generator),
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: widget.expanded ? 12 : 0,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  Theme.of(context).colorScheme.primary.withAlpha(60),
                                  Theme.of(context).colorScheme.primary.withAlpha(30),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Theme.of(context).colorScheme.primary.withAlpha(100),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: widget.expanded
                                  ? MainAxisAlignment.start
                                  : MainAxisAlignment.center,
                              children: [
                                Icon(Icons.auto_awesome,
                                  color: Theme.of(context).colorScheme.primary,
                                  size: 22,
                                ),
                                if (widget.expanded) ...[
                                  const SizedBox(width: 12),
                                  Flexible(
                                    child: Text(
                                      HomeTranslationConstants.navChamber.tr,
                                      style: TextStyle(
                                        color: Theme.of(context).colorScheme.primary,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 15,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (AppFlavour.showLevitation())
                  _NavItem(
                    icon: Icons.waves,
                    label: HomeTranslationConstants.navLevitation.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.levitationLab),
                  ),
                if (AppFlavour.showInterComm() && AppGates.canUseHiddenBeta() && _isSupportOrAbove)
                  _NavItem(
                    icon: Icons.compare_arrows,
                    label: HomeTranslationConstants.navInter.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed('/inter'),
                  ),
                if (AppFlavour.showBooksLibrary())
                  _NavItem(
                    icon: Icons.menu_book_outlined,
                    label: HomeTranslationConstants.navBooks.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.libraryHome),
                  ),
                if (AppFlavour.showFounding())
                  _NavItem(
                    icon: Icons.rocket_launch_outlined,
                    label: HomeTranslationConstants.navFounding.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.foundingHome),
                  ),
                if (AppFlavour.showDirectory())
                  _NavItem(
                    icon: Icons.business_outlined,
                    label: HomeTranslationConstants.navDirectory.tr,
                    expanded: widget.expanded,
                    onTap: () => AuthGuard.protect(
                      context,
                      () => Sint.toNamed(AppRouteConstants.directory),
                      redirectRoute: AppRouteConstants.directory,
                    ),
                  ),
                if (AppFlavour.showBooking() &&
                    (AppConfig.instance.appInUse == AppInUse.g || AppGates.canUseHiddenBeta()))
                  _NavItem(
                    icon: Icons.calendar_month_outlined,
                    label: HomeTranslationConstants.navBooking.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.booking),
                  ),
                if (AppFlavour.showGalley())
                  _NavItem(
                    icon: Icons.palette,
                    label: HomeTranslationConstants.navGallery.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.museumHome),
                  ),
                if (AppFlavour.showCasete() || !kReleaseMode || _isSupportOrAbove)
                  _NavItem(
                    icon: Icons.headphones_outlined,
                    label: HomeTranslationConstants.navAudio.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.audioPlayer),
                  ),
                if (AppConfig.instance.appInUse == AppInUse.g && _profileId.isNotEmpty)
                  _NavItem(
                    icon: Icons.queue_music_rounded,
                    label: 'Mis Giglists',
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(
                      AppRouteConstants.lists,
                      arguments: [ItemlistType.giglist],
                    ),
                  ),
                if (AppFlavour.showGames())
                  _NavItem(
                    icon: Icons.sports_esports,
                    label: HomeTranslationConstants.navGames.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.games),
                  ),
                if (AppFlavour.showLearning())
                  _NavItem(
                    icon: Icons.school_outlined,
                    label: 'learning'.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.learning),
                  ),
                if (AppFlavour.showBlog())
                  _NavItem(
                    icon: Icons.edit_note,
                    label: HomeTranslationConstants.navBlog.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.blog),
                  ),
                if (AppFlavour.showForum())
                  _NavItem(
                    icon: Icons.forum_outlined,
                    label: 'forumTitle'.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed('/foro'),
                  ),
                if (AppFlavour.showCommunities())
                  _NavItem(
                    icon: Icons.groups_3_outlined,
                    label: 'community.communities'.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.communities),
                  ),
                if (AppFlavour.showVst() && AppGates.canUseHiddenBeta())
                  _NavItem(
                    icon: Icons.music_note,
                    label: HomeTranslationConstants.navVst.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.vstHome),
                  ),
                if (AppFlavour.showDaw())
                  _NavItem(
                    icon: Icons.tune,
                    label: HomeTranslationConstants.navDaw.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.dawProjects),
                  ),
                if (AppFlavour.showBands())
                  _NavItem(
                    icon: Icons.people,
                    label: AppTranslationConstants.collectives.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.collectives),
                  ),
                ],

                // Divider
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.expanded ? 16 : 12,
                    vertical: 8,
                  ),
                  child: const Divider(color: Colors.white12, height: 1),
                ),

                // Notifications
                _NavItem(
                  icon: Icons.notifications_none,
                  label: HomeTranslationConstants.navNotifications.tr,
                  expanded: widget.expanded,
                  badge: _unreadNotifications,
                  onTap: () {
                    AuthGuard.protect(context, () {
                      // Desktop/Web shell: toggle notification panel overlay (Instagram-style)
                      if (Sint.isRegistered<HomeController>()) {
                        Sint.find<HomeController>().toggleNotificationPanel();
                      } else {
                        Sint.toNamed(AppRouteConstants.feedActivity);
                      }
                      Future.delayed(const Duration(seconds: 1), () {
                        if (mounted) _loadCounts();
                      });
                    });
                  },
                ),
                _NavItem(
                  icon: Icons.chat_bubble_outline,
                  label: HomeTranslationConstants.navMessages.tr,
                  expanded: widget.expanded,
                  badge: _unreadInbox,
                  onTap: () {
                    AuthGuard.protect(context, () {
                      Sint.toNamed(AppRouteConstants.inbox);
                      Future.delayed(const Duration(seconds: 1), () {
                        if (mounted) _loadCounts();
                      });
                    });
                  },
                ),
                if (AppFlavour.showAdd())
                  _NavItem(
                    icon: Icons.add_circle_outline,
                    label: HomeTranslationConstants.navCreate.tr,
                    expanded: widget.expanded,
                    onTap: () {
                      AuthGuard.protect(context, () {
                        if (Sint.isRegistered<HomeController>()) {
                          Sint.find<HomeController>().modalBottomAddMenu(context);
                        }
                      });
                    },
                  ),

                if (AppConfig.instance.appInUse == AppInUse.g && _profileId.isNotEmpty && !_isCreatorOrSupport) ...[
                  if (AppFlavour.showWallet())
                    _NavItem(
                      icon: Icons.account_balance_wallet_outlined,
                      label: HomeTranslationConstants.navWallet.tr,
                      expanded: widget.expanded,
                      onTap: () => Sint.toNamed(AppRouteConstants.wallet),
                    ),
                  if (AppFlavour.showCasete())
                    _NavItem(
                      icon: Icons.analytics_outlined,
                      label: HomeTranslationConstants.navCasete.tr,
                      expanded: widget.expanded,
                      onTap: () => Sint.toNamed(AppRouteConstants.caseteHome),
                    ),
                ],
                if (AppConfig.instance.appInUse == AppInUse.e) ...[
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.expanded ? 16 : 12,
                      vertical: 8,
                    ),
                    child: const Divider(color: Colors.white12, height: 1),
                  ),
                  _NavItem(
                    icon: Icons.workspace_premium_outlined,
                    label: AppTranslationConstants.subscription.tr,
                    expanded: widget.expanded,
                    onTap: () => AuthGuard.protect(
                      context,
                      () => Sint.toNamed(AppRouteConstants.subscriptionPlans),
                      redirectRoute: AppRouteConstants.subscriptionPlans,
                    ),
                  ),
                ],
                // Subscriber/Creator options
                if (_isCreatorOrSupport) ...[
                  if (AppConfig.instance.appInUse != AppInUse.e)
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: widget.expanded ? 16 : 12,
                        vertical: 8,
                      ),
                      child: const Divider(color: Colors.white12, height: 1),
                    ),
                  if (AppFlavour.showReleaseUpload() && (_isCreatorOrSupport || _isSupportOrAbove))
                    _NavItem(
                      icon: AppFlavour.getAppItemIcon(),
                      label: HomeTranslationConstants.navUploadWork.tr,
                      expanded: widget.expanded,
                      onTap: () {
                        if (kIsWeb && Sint.isRegistered<ReleaseUploadService>()) {
                          AppConfig.logger.d("Show Web UploadModal");
                          Sint.find<ReleaseUploadService>().showUploadModal(context);
                        } else {
                          AppConfig.logger.d("Going to Mobile Upload Flow");
                          Sint.toNamed(AppRouteConstants.releaseUpload);
                        }
                      },
                    ),
                  if (AppFlavour.showNupale())
                    _NavItem(
                      icon: Icons.menu_book,
                      label: HomeTranslationConstants.navNupale.tr,
                      expanded: widget.expanded,
                      onTap: () => Sint.toNamed(AppRouteConstants.nupaleHome),
                    ),
                  _NavItem(
                    icon: Icons.insights_outlined,
                    label: 'analytics.dashboard'.tr,
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed(AppRouteConstants.creatorAnalytics),
                  ),
                  if (AppFlavour.showCasete())
                    _NavItem(
                      icon: Icons.audiotrack,
                      label: HomeTranslationConstants.navCasete.tr,
                      expanded: widget.expanded,
                      onTap: () => Sint.toNamed(AppRouteConstants.caseteHome),
                    ),
                  if (AppFlavour.showWallet())
                    _NavItem(
                      icon: Icons.account_balance_wallet,
                      label: HomeTranslationConstants.navWallet.tr,
                      expanded: widget.expanded,
                      onTap: () => Sint.toNamed(AppRouteConstants.wallet),
                    ),
                  if (AppFlavour.showServices() &&
                      AppConfig.instance.appInUse != AppInUse.e) ...[
                    _NavItem(
                      icon: Icons.room_service,
                      label: HomeTranslationConstants.navServices.tr,
                      expanded: widget.expanded,
                      onTap: () => Sint.toNamed(AppRouteConstants.services),
                    ),
                  ],
                ],
                if (_isAboveSubscriber &&
                    AppConfig.instance.appInUse == AppInUse.e) ...[
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.expanded ? 16 : 12,
                      vertical: 8,
                    ),
                    child: const Divider(color: Colors.white12, height: 1),
                  ),
                  if (widget.expanded)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 2, 16, 4),
                      child: Row(
                        children: [
                          Icon(
                            Icons.science_outlined,
                            size: 13,
                            color: Colors.amberAccent,
                          ),
                          SizedBox(width: 6),
                          Text(
                            'EXPERIMENTAL',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.9,
                              color: Colors.amberAccent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  _NavItem(
                    icon: Icons.auto_stories_outlined,
                    label: 'Neom DesignCraft',
                    expanded: widget.expanded,
                    onTap: () => Sint.toNamed('/publisher'),
                  ),
                ],
                if (AdmineomSsoLauncher.canAccess(minimumRole: UserRole.support)) ...[
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.expanded ? 16 : 12,
                      vertical: 8,
                    ),
                    child: const Divider(color: Colors.white12, height: 1),
                  ),
                  _NavItem(
                    icon: Icons.admin_panel_settings_outlined,
                    label: 'Admineom',
                    expanded: widget.expanded,
                    onTap: () => AdmineomSsoLauncher.open(
                      minimumRole: UserRole.support,
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Bottom section: Settings + Profile
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              children: [
                const Divider(color: Colors.white12, height: 1, indent: 12, endIndent: 12),
                const SizedBox(height: 8),
                if (Sint.isRegistered<SettingsService>())
                  _NavItem(
                    icon: Icons.settings_outlined,
                    label: HomeTranslationConstants.navSettings.tr,
                    expanded: widget.expanded,
                    onTap: () {
                      AuthGuard.protect(context, () {
                        Sint.toNamed(AppRouteConstants.settingsPrivacy);
                      });
                    },
                  ),
                _NavItem(
                  leading: platformCircleAvatar(
                    imageUrl: _profileImg.isNotEmpty ? _profileImg : AppProperties.getAppLogoUrl(),
                    radius: 14,
                  ),
                  label: _profileName.isNotEmpty
                      ? '${_profileName[0].toUpperCase()}${_profileName.substring(1)}'
                      : AppTranslationConstants.profile.tr,
                  expanded: widget.expanded,
                  onTap: () {
                    AuthGuard.protect(context, () {
                      Sint.toNamed(AppRouteConstants.profile);
                    });
                  },
                ),
                if (Sint.isRegistered<LoginService>() && !AppConfig.instance.isGuestMode)
                  _NavItem(
                    icon: Icons.logout,
                    label: AppTranslationConstants.logout.tr,
                    expanded: widget.expanded,
                    onTap: () {
                      Sint.find<LoginService>().signOut();
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Individual navigation item for the Instagram-style sidebar.
class _NavItem extends StatefulWidget {
  final IconData? icon;
  final Widget? leading;
  final String label;
  final bool expanded;
  final bool isActive;
  final int badge;
  final VoidCallback onTap;

  const _NavItem({
    this.icon,
    this.leading,
    required this.label,
    required this.expanded,
    this.isActive = false,
    this.badge = 0,
    required this.onTap,
  });

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _isHovered = false;

  void _setHovered(bool value) {
    if (_isHovered == value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _isHovered = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.expanded ? '' : widget.label,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        onEnter: (_) => _setHovered(true),
        onExit: (_) => _setHovered(false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            margin: const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 2,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 12,
            ),
            decoration: BoxDecoration(
              color: _isHovered ? Colors.white.withAlpha(18) : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: widget.expanded
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                // Icon or leading widget with badge
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (widget.leading != null)
                      widget.leading!
                    else
                      Icon(
                        widget.icon,
                        color: widget.isActive ? Colors.white : AppColor.lightGrey,
                        size: 24,
                      ),
                    // Badge — only show in expanded mode to avoid overflow
                    if (widget.badge > 0 && widget.expanded)
                      Positioned(
                        right: -6,
                        top: -6,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: Colors.red,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                          child: Text(
                            widget.badge > 99 ? '99+' : widget.badge.toString(),
                            style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    // Collapsed mode: small dot indicator for badge
                    if (widget.badge > 0 && !widget.expanded)
                      Positioned(
                        right: -2,
                        top: -2,
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: Colors.red,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),

                // Label (expanded mode only)
                if (widget.expanded) ...[
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        color: widget.isActive ? Colors.white : AppColor.lightGrey,
                        fontSize: 16,
                        fontWeight: widget.isActive ? FontWeight.w600 : FontWeight.w400,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
