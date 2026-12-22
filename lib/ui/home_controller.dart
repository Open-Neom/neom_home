import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:neom_commons/ui/theme/app_color.dart';
import 'package:neom_commons/ui/theme/app_theme.dart';
import 'package:neom_commons/utils/app_utilities.dart';
import 'package:neom_commons/utils/auth_guard.dart';
import 'package:neom_commons/utils/constants/app_page_id_constants.dart';
import 'package:neom_commons/utils/constants/translations/app_translation_constants.dart';
import 'package:neom_commons/utils/constants/translations/common_translation_constants.dart';
import 'package:neom_commons/utils/constants/translations/message_translation_constants.dart';
import 'package:neom_core/app_config.dart';
import 'package:neom_core/data/firestore/app_release_item_firestore.dart';
import 'package:neom_core/data/firestore/profile_firestore.dart';
import 'package:neom_core/data/implementations/app_initialization_controller.dart';
import 'package:neom_core/domain/model/event.dart';
import 'package:neom_core/domain/use_cases/home_service.dart';
import 'package:neom_core/domain/use_cases/login_service.dart';
import 'package:neom_core/domain/use_cases/media_player_service.dart';
import 'package:neom_core/domain/use_cases/timeline_service.dart';
import 'package:neom_core/domain/use_cases/user_service.dart';
import 'package:neom_core/utils/constants/app_route_constants.dart';
import 'package:neom_core/utils/enums/app_in_use.dart';
import 'package:neom_core/utils/enums/auth_status.dart';
import 'package:neom_core/utils/enums/user_role.dart';
import 'package:neom_core/utils/neom_error_logger.dart';
import 'package:neom_core/utils/neom_flow_tracker.dart';
import 'package:sint/sint.dart';

import '../domain/models/home_tab_item.dart';
import '../utils/constants/home_constants.dart';
import '../utils/constants/home_translation_constants.dart';

class HomeController extends SintController implements HomeService {

  HomeController({this.enablePostLoginTasks = true});

  /// Hosts with their own account lifecycle can avoid unscoped deferred
  /// profile/catalogue jobs. The shared applications retain the default.
  final bool enablePostLoginTasks;

  /// Callback for web post creation modal — set by the app shell (root_binding).
  /// When set, the "Create" button on web opens the modal instead of navigating.
  static void Function(BuildContext context)? onWebCreatePost;

  /// Callback for web text post modal (share comment).
  static void Function(BuildContext context)? onWebShareComment;


  final loginServiceImpl = Sint.isRegistered<LoginService>() ? Sint.find<LoginService>() : null;
  final userServiceImpl = Sint.isRegistered<UserService>() ? Sint.find<UserService>() : null;
  final timelineServiceImpl = Sint.isRegistered<TimelineService>() ? Sint.find<TimelineService>() : null;

  List<HomeTabItem> _tabs = [];

  bool startingHome = true;
  bool hasItems = false;

  RxBool isLoading = true.obs;
  final RxBool _mediaPlayerEnabled = true.obs;
  Event event = Event();

  PageController? _pageController;
  PageController get pageController =>
      _pageController ??= PageController(initialPage: _getPageIndexFromVisualIndex(toIndex));
  set pageController(PageController value) {
    if (!identical(_pageController, value)) {
      _pageController?.dispose();
      _pageController = value;
    }
  }

  bool _isClosed = false;
  Timer? _profileFeaturesTimer;
  Timer? _pendingReleasesTimer;
  Timer? _audioInitTimer;

  final RxInt _currentIndex = 0.obs;
  int toIndex =  0;
  String toRoute = "";
  final RxBool _timelineReady = false.obs;

  // Web: Instagram-style overlay panels (mutual exclusion)
  final RxBool showNotificationPanel = false.obs;
  final RxBool showSearchPanel = false.obs;

  /// Whether any overlay panel is open (collapses sidebar).
  bool get hasOverlayPanel => showNotificationPanel.value || showSearchPanel.value;

  void toggleNotificationPanel() {
    if (showSearchPanel.value) showSearchPanel.value = false;
    showNotificationPanel.toggle();
    update([AppPageIdConstants.home]);
  }

  void toggleSearchPanel() {
    if (showNotificationPanel.value) showNotificationPanel.value = false;
    showSearchPanel.toggle();
    update([AppPageIdConstants.home]);
  }

  // OPTIMIZATION: Track last timeline load to prevent excessive reloads
  DateTime? _lastTimelineLoad;
  static const _timelineRefreshThreshold = Duration(minutes: 5);

  static final RegExp _unsafeHomeRouteChars = RegExp(
    r'[\x00-\x1F\x7F-\x9F\u061C\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
  );
  static final RegExp _rawHomeTraversalRegex = RegExp(
    r'(?:^|/)\.\.(?:/|$|\?|#)|%2e%2e|%2f|%5c|%00',
    caseSensitive: false,
  );

  @visibleForTesting
  static String sanitizeInternalHomeRoute(Object? raw) {
    if (raw is! String) return '';
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 512 ||
        !trimmed.startsWith('/') ||
        trimmed.startsWith('//') ||
        trimmed.contains('\\') ||
        trimmed.contains('://') ||
        _unsafeHomeRouteChars.hasMatch(trimmed) ||
        _rawHomeTraversalRegex.hasMatch(trimmed)) {
      return '';
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.hasScheme || parsed.hasAuthority) return '';
    var normalizedPath = parsed.path;
    while (normalizedPath.length > 1 && normalizedPath.endsWith('/')) {
      normalizedPath = normalizedPath.substring(0, normalizedPath.length - 1);
    }
    if (normalizedPath == AppRouteConstants.home ||
        normalizedPath == AppRouteConstants.root) {
      return '';
    }
    return trimmed;
  }

  @override
  void onInit() {
    super.onInit();
    AppConfig.logger.t("Home Controller Init");

    try {

      final args = Sint.arguments;
      if (args != null) {
        final dynamic firstArg = args is List
            ? (args.isNotEmpty ? args.first : null)
            : args;
        if (firstArg is int) {
          toIndex = (!firstArg.isFinite || firstArg < 0)
              ? 0
              : firstArg.clamp(0, 32);
        } else if (firstArg is Event) {
          event = firstArg;
        } else if (firstArg is String) {
          toRoute = sanitizeInternalHomeRoute(firstArg);
        } else if (args is Map) {
          final rawIdx = args['index'];
          if (rawIdx is num && rawIdx.isFinite && rawIdx >= 0) {
            toIndex = rawIdx.toInt().clamp(0, 32);
          }
          final rawRoute = args['route'];
          if (rawRoute is String && rawRoute.trim().isNotEmpty) {
            toRoute = sanitizeInternalHomeRoute(rawRoute);
          }
          final rawEvent = args['event'];
          if (rawEvent is Event) {
            event = rawEvent;
          }
        }
      }

      if (AppConfig.instance.appInUse == AppInUse.d) {
        toIndex = 2;
      }

      if (toIndex > 0) {
        _currentIndex.value = toIndex;
      }

      _pageController?.dispose();
      _pageController = PageController(initialPage: _getPageIndexFromVisualIndex(toIndex));
      _pageController!.addListener(() {
        // int newIndex = pageController.page!.toInt();
        // if (_currentIndex.value != newIndex) {
        //   _currentIndex.value = newIndex;
        // }
      });

      hasItems = (userServiceImpl?.profile.favoriteItems?.length ?? 0) > 1;
    } catch (e, st) {
      NeomErrorLogger.recordError(e, st, module: 'neom_home', operation: 'onInit');
    }
  }

  @override
  void onReady() {
    super.onReady();
    AppConfig.logger.t("Home Controller Ready");
    NeomFlowTracker.trackScreen('home');

    try {
      if(userServiceImpl?.user.id.isNotEmpty ?? false) {
        loginServiceImpl?.setAuthStatus(AuthStatus.loggedIn);
        loginServiceImpl?.setIsLoading(false);
      }
      
      isLoading.value = false;

      startingHome = false;

      if(event.id.isNotEmpty) {
        AppConfig.logger.i("Coming from payment event processed successfully Event: ${event.id}");
        AppUtilities.showSnackBar(
          title: CommonTranslationConstants.paymentProcessed.tr,
          message: MessageTranslationConstants.paymentProcessedMsg.tr,
        );

        //TODO
        // await timelineController.gotoEventDetails(event);
      }

      final safeRoute = sanitizeInternalHomeRoute(toRoute);
      if (safeRoute.isNotEmpty) Sint.offNamed(safeRoute);
    } catch (e, st) {
      NeomErrorLogger.recordError(e, st, module: 'neom_home', operation: 'onReady');
    }
  }

  @override
  void onClose() {
    _isClosed = true;
    _profileFeaturesTimer?.cancel();
    _profileFeaturesTimer = null;
    _pendingReleasesTimer?.cancel();
    _pendingReleasesTimer = null;
    _audioInitTimer?.cancel();
    _audioInitTimer = null;
    NeomFlowTracker.flushAll();
    _pageController?.dispose();
    _pageController = null;
    isLoading.close();
    _mediaPlayerEnabled.close();
    _currentIndex.close();
    _timelineReady.close();
    showNotificationPanel.close();
    showSearchPanel.close();
    super.onClose();
  }

  void initTabs(List<HomeTabItem> tabs) {
    _tabs = tabs;
    if (_currentIndex.value < 0 || _currentIndex.value >= tabs.length) {
      _currentIndex.value = 0;
      toIndex = 0;
    } else if (tabs[_currentIndex.value].requiresAccount &&
        !AuthGuard.isAuthenticated) {
      _currentIndex.value = 0;
      toIndex = 0;
    }
  }

  int get pageIndex => _getPageIndexFromVisualIndex(_currentIndex.value);

  int _getPageIndexFromVisualIndex(int visualIndex) {
    int pageIndex = 0;
    for (int i = 0; i < visualIndex; i++) {
      if (i < _tabs.length && _tabs[i].page != null) {
        pageIndex++;
      }
    }
    return pageIndex;
  }

  Future<void> _loadUserProfileFeatures() async {
    if(userServiceImpl == null) return;
    if(userServiceImpl!.user.profiles.isNotEmpty && userServiceImpl!.user.profiles.first.id.isNotEmpty) {
      userServiceImpl!.user.profiles.first = await ProfileFirestore().getProfileFeatures(userServiceImpl!.user.profiles.first);
      userServiceImpl!.profile = userServiceImpl!.user.profiles.first;
    }
  }

  @override
  void selectTab(int index, {BuildContext? context}) async {
    if (index < 0 || index >= _tabs.length) return;

    AppConfig.logger.d("Selecting tab index: $index");
    HomeTabItem selectedTab = _tabs[index];
    if (selectedTab.requiresAccount && !AuthGuard.isAuthenticated) {
      if (context != null) {
        AuthGuard.protect(
          context,
          () => selectTab(index, context: context),
          redirectRoute: selectedTab.route ?? AppRouteConstants.events,
        );
      }
      return;
    }
    NeomFlowTracker.trackScreen('home_tab_${selectedTab.title}');

    if (index != 0 && Sint.isRegistered<MediaPlayerService>()) {
      Sint.find<MediaPlayerService>().pauseAllVideos();
    }

    if (selectedTab.isActionButton) {
      if(context != null) {
        if(selectedTab.title == AppTranslationConstants.add) {
          modalBottomAddMenu(context);
        }
      }

      return;
    }

    if (selectedTab.route != null) {
      Sint.toNamed(selectedTab.route!);
      return;
    }

    isLoading.value = true;

    try {
      if (index == 0 && timelineServiceImpl != null) {
        timelineServiceImpl!.setScrollOffset(0);
        await setInitialTimeline();
      }

      int targetPageIndex = _getPageIndexFromVisualIndex(index);

      // Set the visible index whatever the PageController is doing.
      //
      // home_page.dart renders an IndexedStack driven by [pageIndex], which
      // reads _currentIndex — but this assignment used to live inside the
      // hasClients branch below. The PageController is built in onInit and
      // never attached to a PageView, so hasClients is false forever, the whole
      // block was skipped, and tapping a tab logged "Selecting tab index: N"
      // and then did nothing at all. Every app on this HomePage had dead tabs.
      _currentIndex.value = index;

      // Still honoured for any view that does drive a real PageView.
      if (pageController.hasClients) {
        if (pageController.positions.length > 1) {
          AppConfig.logger.w("PageController attached to multiple views. Skipping jump.");
        } else {
          pageController.jumpToPage(targetPageIndex);
        }
      }
    } catch (e, st) {
      NeomErrorLogger.recordError(e, st, module: 'neom_home', operation: 'selectTab');
    } finally {
      if (!_isClosed) {
        isLoading.value = false;
        update([AppPageIdConstants.home]);
      }
    }
  }

  @override
  Future<void> modalBottomAddMenu(BuildContext context) async {
    if (!AuthGuard.isAuthenticated) {
      AuthGuard.showGuestModal(context);
      return;
    }

    await Sint.bottomSheet(
      SafeArea(
        top: false,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 15),
                child: Material(
                  color: AppColor.surfaceElevated,
                  borderRadius: const BorderRadius.all(Radius.circular(10.0)),
                  clipBehavior: Clip.antiAlias,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 300),
                    child: ListView.separated(
                      shrinkWrap: true,
                      separatorBuilder: (context, index) => Divider(
                        height: 1,
                        color: AppColor.dividerColor,
                      ),
                      itemCount: HomeConstants.bottomMenuItems.length,
                      itemBuilder: (context, index) {
                        final item = HomeConstants.bottomMenuItems[index];
                        return ListTile(
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColor.getMain(),
                            ),
                            child: Icon(item.icon, color: Colors.white, size: 20),
                          ),
                          trailing: const Icon(
                            Icons.arrow_forward_ios,
                            size: 16,
                            color: Colors.white70,
                          ),
                          title: Text(
                            item.title.tr,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                            ),
                          ),
                          subtitle: Text(
                            item.subtitle.tr,
                            style: TextStyle(
                              fontSize: 14,
                              color: AppColor.textSecondary,
                            ),
                          ),
                          onTap: () {
                            Sint.pop();
                            AuthGuard.protect(context, () {
                              switch (item.title) {
                                case CommonTranslationConstants.createPost:
                                  if (kIsWeb && onWebCreatePost != null) {
                                    onWebCreatePost!(context);
                                  } else {
                                    Sint.toNamed(item.appRoute);
                                  }
                                  break;
                                case HomeTranslationConstants.organizeEvent:
                                  Sint.toNamed(item.appRoute);
                                  break;
                                case HomeTranslationConstants.shareComment:
                                  if (kIsWeb && onWebShareComment != null) {
                                    onWebShareComment!(context);
                                  } else {
                                    Sint.toNamed(item.appRoute);
                                  }
                                  break;
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Material(
                  color: Colors.white,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    height: 43,
                    width: 43,
                    child: InkWell(
                      onTap: () => Sint.pop(),
                      child: Icon(Icons.close, size: 25, color: Colors.grey[900]),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      elevation: 0,
      backgroundColor: AppTheme.canvasColor50(context),
    );
  }

  void gotoEvent(Event event) {
    Sint.toNamed(AppRouteConstants.eventPath(event.id, slug: event.slug), arguments: [event]);
  }

  Future<void> setInitialTimeline() async {
    if(_currentIndex.value == 0 && !startingHome) {
      // OPTIMIZATION: Only reload if data is stale (older than 5 minutes)
      final now = DateTime.now();
      if (_lastTimelineLoad != null &&
          now.difference(_lastTimelineLoad!) < _timelineRefreshThreshold) {
        AppConfig.logger.d("Timeline data still fresh, skipping reload");
        // Just scroll to top without reloading
        if(timelineServiceImpl?.getScrollController().hasClients ?? false) {
          await timelineServiceImpl?.getScrollController().animateTo(
              0.0, curve: Curves.easeOut,
              duration: const Duration(milliseconds: 500));
        }
        return;
      }

      // Skip if timeline was already loaded by TimelineController.onReady
      if (_timelineReady.value) {
        _lastTimelineLoad = now;
        if(timelineServiceImpl?.getScrollController().hasClients ?? false) {
          await timelineServiceImpl?.getScrollController().animateTo(
              0.0, curve: Curves.easeOut,
              duration: const Duration(milliseconds: 500));
        }
        return;
      }

      if(timelineServiceImpl?.getScrollController().hasClients ?? false) {
        await timelineServiceImpl?.getScrollController().animateTo(
            0.0, curve: Curves.easeOut,
            duration: const Duration(milliseconds: 1000));
      }
      await timelineServiceImpl?.getTimeline();
      _lastTimelineLoad = now;
    }
  }

  @override
  void timelineIsReady({bool isReady = true}) async {

    _mediaPlayerEnabled.value = AppConfig.instance.appInfo.mediaPlayerEnabled;
    _timelineReady.value = isReady;
    _lastTimelineLoad = DateTime.now(); // OPTIMIZATION: Track initial load time

    if (enablePostLoginTasks && !AppConfig.instance.isGuestMode) {
      // OPTIMIZATION: Defer profile features loading to not block UI
      if (startingHome) {
        _profileFeaturesTimer?.cancel();
        _profileFeaturesTimer = Timer(const Duration(milliseconds: 500), () {
          if (_isClosed) return;
          _loadUserProfileFeatures();
        });
      }
      // OPTIMIZATION: Defer post-login tasks
      Future.microtask(() {
        if (_isClosed) return;
        AppInitializationController.runPostLoginTasks();
      });

      // Check for pending releases if user has support role or higher
      _pendingReleasesTimer?.cancel();
      _pendingReleasesTimer = Timer(const Duration(seconds: 2), () {
        if (_isClosed) return;
        _checkPendingReleasesForSupportUsers();
      });
    }

    // OPTIMIZATION: Defer audio handler initialization
    _audioInitTimer?.cancel();
    _audioInitTimer = Timer(const Duration(seconds: 1), () {
      if (_isClosed) return;
      AppInitializationController.initAudioHandler();
    });
  }

  /// Checks if there are pending releases and shows modal for support+ users
  Future<void> _checkPendingReleasesForSupportUsers() async {
    if (userServiceImpl == null) return;

    try {
      // Only check for support role or higher
      if (userServiceImpl!.user.userRole.value >= UserRole.support.value) {
        final pendingReleases = await AppReleaseItemFirestore().retrievePendingReleases();

        if (pendingReleases.isNotEmpty) {
          AppConfig.logger.i("Found ${pendingReleases.length} pending releases for review");
          _showPendingReleasesModal(pendingReleases.length);
        }
      }
    } catch (e, st) {
      NeomErrorLogger.recordError(e, st, module: 'neom_home', operation: '_checkPendingReleasesForSupportUsers');
    }
  }

  /// Shows a modal alerting the user about pending releases
  void _showPendingReleasesModal(int count) {
    if (Sint.context == null) return;

    Sint.dialog(
      AlertDialog(
        backgroundColor: AppColor.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: 0.2),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.assignment_outlined,
                color: Colors.orange,
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                HomeTranslationConstants.pendingReleasesModalTitle.tr,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$count ${HomeTranslationConstants.pendingReleasesModalMessage.tr}',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              HomeTranslationConstants.pendingReleasesModalHint.tr,
              style: TextStyle(
                color: Colors.grey[500],
                fontSize: 12,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Sint.pop(),
            child: Text(
              HomeTranslationConstants.reviewLater.tr,
              style: TextStyle(color: Colors.grey[400]),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Sint.pop();
              // Navigate to Requests page with pending releases tab (index 3)
              Sint.toNamed(AppRouteConstants.request, arguments: [3]);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange,
            ),
            child: Text(
              HomeTranslationConstants.reviewNow.tr,
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  @override
  int get currentIndex => _currentIndex.value;

  @override
  bool get timelineReady => _timelineReady.value;

  @override
  bool get mediaPlayerEnabled => _mediaPlayerEnabled.value;

  @override
  set mediaPlayerEnabled(bool enabled) {
    _mediaPlayerEnabled.value = enabled;
  }

  @override
  set currentIndex(int index) {
    if (index >= 0 && index < _tabs.length &&
        _tabs[index].requiresAccount && !AuthGuard.isAuthenticated) {
      return;
    }
    if(_currentIndex.value != index) {
      _currentIndex.value = index;
      AppConfig.logger.d("Current Index set to: $index");
    }
  }

  @override
  double getTimelineScrollOffset() {
    if(timelineServiceImpl?.getScrollController().hasClients ?? false) {
      return timelineServiceImpl!.getScrollController().offset;
    }
    return 0.0;
  }

}
