import 'package:flutter/material.dart';
import 'package:neom_commons/app_flavour.dart';
import 'package:neom_commons/ui/app_drawer.dart';
import 'package:neom_commons/ui/theme/app_color.dart';
import 'package:neom_commons/ui/theme/app_theme.dart';
import 'package:neom_commons/ui/widgets/app_circular_progress_indicator.dart';
import 'package:neom_commons/ui/widgets/neom_bottom_app_bar.dart';
import 'package:neom_commons/ui/widgets/neom_bottom_app_bar_item.dart';
import 'package:neom_commons/utils/constants/app_page_id_constants.dart';
import 'package:neom_core/app_properties.dart';
import 'package:neom_core/utils/constants/app_route_constants.dart';
import 'package:sint/sint.dart';

import '../domain/models/home_tab_item.dart';
import 'home_controller.dart';
import 'web/home_web_page.dart';
import 'widgets/home_app_bar.dart';
import 'widgets/home_appbar_lite.dart';

class HomePage extends StatelessWidget {

  final List<HomeTabItem> tabs;
  final bool addCentralActionButton;
  final Widget? miniPlayer;

  /// Optional mini Neom Chamber player (frequency generator mini bar).
  final Widget? miniNeomPlayer;

  /// Optional Spotify-like web player builders (forwarded to HomeWebPage).
  final WebBottomPlayerBuilder? webBottomPlayerBuilder;
  final WebNowPlayingBuilder? webNowPlayingFullBuilder;
  final WebQueuePanelBuilder? webQueuePanelBuilder;

  /// Optional chat bubble widget (e.g. SaiaChatBubble) for web bottom-right.
  final Widget? chatBubble;

  /// Optional onboarding overlay (e.g. CyberneomOnboardingOverlay) shown on first visit.
  final Widget? onboardingOverlay;

  const HomePage({super.key, required this.tabs,
    this.addCentralActionButton = false,
    this.miniPlayer,
    this.miniNeomPlayer,
    this.webBottomPlayerBuilder,
    this.webNowPlayingFullBuilder,
    this.webQueuePanelBuilder,
    this.chatBubble,
    this.onboardingOverlay,
  });

  @override
  Widget build(BuildContext context){
    // Use 3-column desktop/tablet shell on wide viewports across Web, macOS, Windows, Linux & iPadOS
    if (MediaQuery.sizeOf(context).width > 900) {
      return HomeWebPage(
        tabs: tabs,
        miniPlayer: miniPlayer,
        miniNeomPlayer: miniNeomPlayer,
        webBottomPlayerBuilder: webBottomPlayerBuilder,
        webNowPlayingFullBuilder: webNowPlayingFullBuilder,
        webQueuePanelBuilder: webQueuePanelBuilder,
        chatBubble: chatBubble,
        onboardingOverlay: onboardingOverlay,
      );
    }
    return _buildMobileHome(context);
  }

  Widget _buildMobileHome(BuildContext context){
    final List<Widget> pageWidgets = tabs
        .where((tab) => tab.page != null)
        .map((tab) => tab.accessiblePage!).toList();

    return SintBuilder<HomeController>(
      id: AppPageIdConstants.home,
      autoRemove: false,
      initState: (_) {
        Sint.find<HomeController>().initTabs(tabs);
      },
      builder: (controller) => Scaffold(
        backgroundColor: AppFlavour.getBackgroundColor(),
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(50.0), // Altura del AppBar
          child: Obx(() {
            final currentTab = controller.currentIndex;
            final showTimelineBar = controller.timelineServiceImpl?.showAppBar ?? false;
            if (controller.userServiceImpl == null && !AppFlavour.alwaysShowHomeAppBar()) {
              return const HomeAppBarLite();
            }
            if (currentTab != 0 || showTimelineBar || AppFlavour.alwaysShowHomeAppBar()) {
              return HomeAppBar(
                profileImg: (controller.userServiceImpl?.profile.photoUrl.isNotEmpty ?? false)
                    ? controller.userServiceImpl?.profile.photoUrl ?? ''
                    : AppProperties.getAppLogoUrl(),
                profileId: controller.userServiceImpl?.profile.id ?? '',
              );
            }
            return const SizedBox.shrink();
          }),
        ),
        drawer: const AppDrawer(),
        body: Stack(
          children: [
            Obx(() => IndexedStack(
              index: controller.pageIndex.clamp(
                0,
                pageWidgets.isEmpty ? 0 : pageWidgets.length - 1,
              ),
              children: pageWidgets,
            )),
            if(miniNeomPlayer != null) Positioned(
              left: 0, right: 0, bottom: miniPlayer != null ? 68 : 0,
              child: miniNeomPlayer!,
            ),
            if(miniPlayer != null) Obx(()=> (controller.timelineReady
                && controller.mediaPlayerEnabled) ?
              Positioned(left: 0, right: 0, bottom: 0, child: miniPlayer!,)
                : SizedBox.shrink()
            ),
            Obx(()=> controller.isLoading.value ? Container(
              decoration: AppTheme.appBoxDecoration,
                  child: const AppCircularProgressIndicator(showLogo: false,)
              ) : SizedBox.shrink()),
          ],
        ),
        bottomNavigationBar: NeomBottomAppBar(
          backgroundColor: AppColor.surfaceElevated,
          color: Colors.white70,
          selectedColor: Colors.white,
          height: AppFlavour.getBottomBarHeight(),
          notchedShape: const CircularNotchedRectangle(),
          onTabSelected: (int index) => controller.selectTab(index, context: context),
          items: tabs.map((tab) => NeomBottomAppBarItem(
              iconData: tab.icon,
              iconBuilder: tab.iconBuilder,
              text: tab.title.tr
          )).toList(),
          showText: AppFlavour.showBottomBarLabels(),
          currentIndex: controller.currentIndex,
        ),
        floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
        floatingActionButton: controller.timelineServiceImpl != null && addCentralActionButton ? SizedBox(
          width: 43, height: 43,
          child: FloatingActionButton(
            tooltip: AppFlavour.getHomeActionBtnTooltip(),
            splashColor: AppColor.white,
            onPressed: () => Sint.toNamed(AppRouteConstants.generator),
            elevation: 10,
            backgroundColor: AppColor.white80,
            foregroundColor: Colors.black87,
            child: Icon(AppFlavour.getHomeActionBtnIcon()),
          ),
        ) : null,
      ),
      // ),
    );
  }

}
