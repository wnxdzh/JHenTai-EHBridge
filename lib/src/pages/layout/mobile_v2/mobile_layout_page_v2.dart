/// Mobile layout shell with Apple Liquid Glass backdrop, frosted drawers & floating dock
/// (AI-assisted UI overhaul for jiangtian616/JHenTai, Apache-2.0).
import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:extended_image/extended_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/config/ui_config.dart';
import 'package:jhentai/src/pages/download/download_base_page.dart';
import 'package:jhentai/src/pages/eh_bridge/eh_bridge_page.dart';
import 'package:jhentai/src/pages/layout/mobile_v2/mobile_layout_page_v2_logic.dart';
import 'package:jhentai/src/pages/layout/mobile_v2/mobile_layout_page_v2_state.dart';
import 'package:jhentai/src/pages/layout/mobile_v2/notification/tap_menu_button_notification.dart';
import 'package:jhentai/src/pages/search/quick_search/quick_search_page.dart';
import 'package:jhentai/src/pages/setting/setting_page.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/service/quick_search_service.dart';
import 'package:jhentai/src/setting/user_setting.dart';
import 'package:jhentai/src/utils/route_util.dart';
import 'package:jhentai/src/widget/apple_glass.dart';
import 'package:jhentai/src/widget/horizontal_safe_area.dart';
import 'package:jhentai/src/widget/will_pop_interceptor.dart';

import '../../../network/eh_request.dart';
import '../../../setting/preference_setting.dart';
import '../../../widget/eh_alert_dialog.dart';
import 'notification/tap_tab_bat_button_notification.dart';

class MobileLayoutPageV2 extends StatelessWidget {
  final MobileLayoutPageV2Logic logic = Get.put(MobileLayoutPageV2Logic(), permanent: true);
  final MobileLayoutPageV2State state = Get.find<MobileLayoutPageV2Logic>().state;

  MobileLayoutPageV2({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final bool showDock = preferenceSetting.hideBottomBar.isFalse;
      final MediaQueryData mq = MediaQuery.of(context);
      final double dockClearance = showDock ? 82 : 0;

      return WillPopInterceptor(
        child: AppleGlassBackdrop(
          child: Scaffold(
            key: MobileLayoutPageV2State.scaffoldKey,
            backgroundColor: Colors.transparent,
            extendBody: true,
            drawerEdgeDragWidth: preferenceSetting.drawerGestureEdgeWidth.value.toDouble(),
            drawer: buildLeftDrawer(context),
            drawerEnableOpenDragGesture: preferenceSetting.enableLeftMenuDrawerGesture.isTrue,
            endDrawer: buildRightDrawer(context),
            endDrawerEnableOpenDragGesture: preferenceSetting.enableQuickSearchDrawerGesture.isTrue,
            onDrawerChanged: (bool isOpened) {
              if (isOpened) HapticFeedback.selectionClick();
            },
            onEndDrawerChanged: (bool isOpened) {
              if (isOpened) HapticFeedback.selectionClick();
            },
            body: Stack(
              fit: StackFit.expand,
              children: [
                MediaQuery(
                  data: mq.copyWith(
                    padding: mq.padding.copyWith(
                      bottom: mq.padding.bottom + dockClearance,
                    ),
                  ),
                  child: HorizontalSafeArea(transparentBackground: true, child: buildBody()),
                ),
                if (showDock)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: buildBottomNavigationBar(context),
                  ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget buildLeftDrawer(BuildContext context) {
    final bool dark = AppleGlass.isDark(context);
    return Drawer(
      width: 284,
      backgroundColor: Colors.transparent,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      child: ClipRRect(
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: dark
                    ? [
                        const Color(0xFF151A27).withValues(alpha: 0.86),
                        const Color(0xFF0D111A).withValues(alpha: 0.92),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.86),
                        const Color(0xFFF2F5FB).withValues(alpha: 0.90),
                      ],
              ),
              border: Border(
                right: BorderSide(color: AppleGlass.borderSpecular(context), width: 0.75),
              ),
            ),
            child: GetBuilder<MobileLayoutPageV2Logic>(
              id: logic.tabBarId,
              builder: (_) => SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const EHUserAvatar(),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Divider(height: 1, color: AppleGlass.borderSubtle(context)),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ScrollConfiguration(
                        behavior: UIConfig.leftDrawerPhysicsBehaviour,
                        child: ListView.builder(
                          key: const PageStorageKey('leftDrawer'),
                          controller: state.scrollController,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          itemCount: state.icons.length,
                          scrollCacheExtent: const ScrollCacheExtent.pixels(1000),
                          itemBuilder: (context, index) {
                            final bool selected = state.selectedDrawerTabIndex == index;
                            final Color accent = AppleGlass.accent(context);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Material(
                                color: selected
                                    ? accent.withValues(alpha: dark ? 0.22 : 0.13)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(14),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () => logic.handleTapTabBarButton(index),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                    child: Row(
                                      children: [
                                        IconTheme(
                                          data: IconThemeData(
                                            size: 20,
                                            color: selected ? accent : AppleGlass.secondaryText(context),
                                          ),
                                          child: selected
                                              ? state.icons[index].selectedIcon
                                              : state.icons[index].unselectedIcon,
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Text(
                                            state.icons[index].name.name.tr,
                                            style: TextStyle(
                                              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                              fontSize: 14.5,
                                              letterSpacing: -0.2,
                                              color: selected ? accent : AppleGlass.primaryText(context),
                                            ),
                                          ),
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
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget buildRightDrawer(BuildContext context) {
    final bool dark = AppleGlass.isDark(context);
    return Drawer(
      width: 284,
      backgroundColor: Colors.transparent,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      child: ClipRRect(
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            decoration: BoxDecoration(
              color: dark
                  ? const Color(0xFF131824).withValues(alpha: 0.88)
                  : Colors.white.withValues(alpha: 0.88),
              border: Border(
                left: BorderSide(color: AppleGlass.borderSpecular(context), width: 0.75),
              ),
            ),
            child: QuickSearchPage(scrollController: quickSearchService.drawerScrollController),
          ),
        ),
      ),
    );
  }

  Widget buildBottomNavigationBar(BuildContext context) {
    return GetBuilder<MobileLayoutPageV2Logic>(
      id: logic.bottomNavigationBarId,
      builder: (_) => AppleFloatingGlassTabBar(
        selectedIndex: state.selectedNavigationIndex,
        onSelected: logic.handleTapNavigationBarButton,
        items: [
          AppleDockItem(
            icon: CupertinoIcons.house,
            selectedIcon: CupertinoIcons.house_fill,
            label: 'home'.tr,
          ),
          AppleDockItem(
            icon: CupertinoIcons.arrow_down_circle,
            selectedIcon: CupertinoIcons.arrow_down_circle_fill,
            label: 'download'.tr,
          ),
          const AppleDockItem(
            icon: CupertinoIcons.book,
            selectedIcon: CupertinoIcons.book_fill,
            label: '漫画库',
          ),
          AppleDockItem(
            icon: CupertinoIcons.gear_alt,
            selectedIcon: CupertinoIcons.gear_alt_fill,
            label: 'setting'.tr,
          ),
        ],
      ),
    );
  }

  Widget buildBody() {
    return NotificationListener<TapTabBarButtonNotification>(
      child: NotificationListener<TapMenuButtonNotification>(
        child: GetBuilder<MobileLayoutPageV2Logic>(
          id: logic.bodyId,
          builder: (_) => Stack(
            children: [
              Offstage(offstage: state.selectedNavigationIndex != 0, child: buildHomeBody()),
              Offstage(offstage: state.selectedNavigationIndex != 1, child: const DownloadPage()),
              Offstage(
                offstage: state.selectedNavigationIndex != 2,
                child: state.ehBridgeRendered ? const EhBridgePage() : const SizedBox.shrink(),
              ),
              Offstage(offstage: state.selectedNavigationIndex != 3, child: const SettingPage()),
            ],
          ),
        ),
        onNotification: (_) {
          MobileLayoutPageV2State.scaffoldKey.currentState?.openDrawer();
          return true;
        },
      ),
      onNotification: (notification) {
        logic.handleTapTabBarButtonByRouteName(notification.routeName);
        return true;
      },
    );
  }

  /// use [shouldRender] to implement lazy load with [Offstage]
  Widget buildHomeBody() {
    return Stack(
      children: state.icons
          .where((icon) => icon.shouldRender)
          .mapIndexed(
            (index, icon) => Offstage(
              offstage: state.selectedDrawerTabOrder != index,
              child: icon.page.call(),
            ),
          )
          .toList(),
    );
  }
}

class EHUserAvatar extends StatelessWidget {
  const EHUserAvatar({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Obx(
        () => AppleGlassCard(
          borderRadius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          onTap: () async {
            if (!userSetting.hasLoggedIn()) {
              toRoute(Routes.login);
              return;
            }
            bool? result = await Get.dialog(EHDialog(title: '${'logout'.tr} ?'));
            if (result == true) {
              await ehRequest.requestLogout();
            }
          },
          child: Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: AppleGlass.accent(context).withValues(alpha: 0.14),
                foregroundImage: userSetting.avatarImgUrl.value != null
                    ? ExtendedNetworkImageProvider(userSetting.avatarImgUrl.value!, cache: true)
                    : null,
                child: Icon(
                  userSetting.hasLoggedIn() ? CupertinoIcons.person_crop_circle_fill : CupertinoIcons.person_crop_circle,
                  color: AppleGlass.accent(context),
                  size: 28,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      userSetting.nickName.value ?? userSetting.userName.value ?? 'tap2Login'.tr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: AppleGlass.primaryText(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      userSetting.hasLoggedIn() ? 'E-Hentai 已登录' : '轻点登录 E 站账号',
                      style: TextStyle(fontSize: 11.5, color: AppleGlass.secondaryText(context)),
                    ),
                  ],
                ),
              ),
              Icon(
                CupertinoIcons.chevron_forward,
                size: 16,
                color: AppleGlass.secondaryText(context).withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
