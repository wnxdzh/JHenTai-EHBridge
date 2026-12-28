import 'package:flutter/rendering.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/pages/base/base_page.dart';
import 'package:jhentai/src/pages/gallery/dashboard/dashboard_page_state.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/utils/route_util.dart';
import 'package:jhentai/src/widget/eh_wheel_speed_controller.dart';
import 'package:jhentai/src/widget/eh_dashboard_card.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';

import '../../../config/ui_config.dart';
import '../../layout/mobile_v2/mobile_layout_page_v2_state.dart';
import '../../layout/mobile_v2/notification/tap_tab_bat_button_notification.dart';
import 'dashboard_page_logic.dart';

/// For mobile v2 layout
class DashboardPage extends BasePage {
  const DashboardPage({Key? key})
      : super(
          key: key,
          showMenuButton: true,
          showTitle: true,
          showScroll2TopButton: true,
        );

  @override
  String get name => 'home'.tr;

  @override
  DashboardPageLogic get logic => Get.put<DashboardPageLogic>(DashboardPageLogic(), permanent: true);

  @override
  DashboardPageState get state => Get.find<DashboardPageLogic>().state;

  @override
  List<Widget> buildAppBarActions() {
    return [
      IconButton(
        icon: const Icon(CupertinoIcons.search, size: 21),
        onPressed: () => toRoute(Routes.mobileV2Search),
      ),
      IconButton(
        icon: const Icon(CupertinoIcons.slider_horizontal_3, size: 20),
        onPressed: MobileLayoutPageV2State.scaffoldKey.currentState?.openEndDrawer,
      ),
    ];
  }

  @override
  Widget buildBody(BuildContext context) {
    return GetBuilder<DashboardPageLogic>(
      id: logic.bodyId,
      builder: (_) => NotificationListener<UserScrollNotification>(
        onNotification: logic.onUserScroll,
        child: EHWheelSpeedController(
          controller: state.scrollController,
          child: CustomScrollView(
            key: state.pageStorageKey,
            controller: state.scrollController,
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            scrollBehavior: UIConfig.scrollBehaviourWithScrollBarWithMouse,
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).top + 8)),
              buildPullDownIndicator(),
              _buildRanklistDesc(),
              _buildRanklist(),
              _buildPopularListDesc(),
              _buildPopular(),
              _buildGalleryDesc(context),
              _buildGalleryBody(context),
              super.buildLoadMoreIndicator(),
              SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 12)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget buildPullDownIndicator() {
    return CupertinoSliverRefreshControl(
      refreshTriggerPullDistance: UIConfig.refreshTriggerPullDistance,
      onRefresh: logic.handleRefreshTotalPage,
    );
  }

  Widget _buildRanklistDesc() {
    return const SliverPadding(
      padding: EdgeInsets.only(left: 10, right: 10, top: 4),
      sliver: SliverToBoxAdapter(
        child: _RankListDesc(),
      ),
    );
  }

  Widget _buildRanklist() {
    return SliverToBoxAdapter(
      child: SizedBox(
        height: UIConfig.dashboardCardSize,
        child: GetBuilder<DashboardPageLogic>(
          id: logic.ranklistId,
          builder: (_) => LoadingStateIndicator(
            loadingState: state.ranklistLoadingState,
            errorTapCallback: logic.loadRanklist,
            successWidgetBuilder: () => ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: state.ranklistGalleries.length,
              itemBuilder: (_, index) => EHDashboardCard(gallery: state.ranklistGalleries[index], badge: _getRanklistBadge(index)),
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              scrollCacheExtent: ScrollCacheExtent.pixels(2000),
            ).enableMouseDrag(withScrollBar: false).fadeIn(),
          ),
        ),
      ),
    );
  }

  Widget _buildPopularListDesc() {
    return const SliverPadding(
      padding: EdgeInsets.only(left: 10, right: 10, top: 8),
      sliver: SliverToBoxAdapter(
        child: _PopularListDesc(),
      ),
    );
  }

  Widget _buildPopular() {
    return SliverToBoxAdapter(
      child: SizedBox(
        height: UIConfig.dashboardCardSize,
        child: GetBuilder<DashboardPageLogic>(
          id: logic.popularListId,
          builder: (_) => LoadingStateIndicator(
            loadingState: state.popularLoadingState,
            errorTapCallback: logic.loadPopular,
            successWidgetBuilder: () => ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: state.popularGalleries.length,
              itemBuilder: (_, index) => EHDashboardCard(gallery: state.popularGalleries[index]),
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              scrollCacheExtent: ScrollCacheExtent.pixels(2000),
            ).enableMouseDrag(withScrollBar: false).fadeIn(),
          ),
        ),
      ),
    );
  }

  Widget _buildGalleryDesc(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.only(left: 10, right: 10, top: 20),
      sliver: SliverToBoxAdapter(
        child: _GalleryListDesc(
          actions: [
            IconButton(
              icon: Icon(Icons.settings, size: 22, color: UIConfig.dashboardPageGalleryDescButtonColor(context)),
              onPressed: logic.handleTapFilterButton,
              style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: const VisualDensity(vertical: -4)),
            ),
            IconButton(
              icon: Icon(Icons.refresh, size: 25, color: UIConfig.dashboardPageGalleryDescButtonColor(context)),
              onPressed: logic.handleClearAndRefresh,
              style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: const VisualDensity(vertical: -4, horizontal: -4)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGalleryBody(BuildContext context) {
    return GetBuilder<DashboardPageLogic>(
      id: logic.galleryListId,
      builder: (_) => buildGalleryCollection(context),
    );
  }

  String? _getRanklistBadge(int index) {
    switch (index) {
      case 0:
        return '🥇';
      case 1:
        return '🥈';
      case 2:
        return '🥉';
      default:
        return null;
    }
  }
}

class _RankListDesc extends StatelessWidget {
  const _RankListDesc({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Row(
        children: [
          const Icon(CupertinoIcons.rosette, size: 18, color: Color(0xFFF59E0B)),
          const SizedBox(width: 6),
          Text(
            'ranklistBoard'.tr,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17, letterSpacing: -0.35),
          ),
          const Expanded(child: SizedBox()),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => const TapTabBarButtonNotification(Routes.ranklist).dispatch(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'seeAll'.tr,
                    style: TextStyle(color: Theme.of(context).colorScheme.primary, fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(width: 2),
                  Icon(CupertinoIcons.chevron_forward, size: 13, color: Theme.of(context).colorScheme.primary),
                ],
              ),
            ),
          )
        ],
      ),
    );
  }
}

class _PopularListDesc extends StatelessWidget {
  const _PopularListDesc({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Row(
        children: [
          const Icon(CupertinoIcons.flame_fill, size: 18, color: Color(0xFFEF4444)),
          const SizedBox(width: 6),
          Text(
            'popular'.tr,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17, letterSpacing: -0.35),
          ),
          const Expanded(child: SizedBox()),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => const TapTabBarButtonNotification(Routes.popular).dispatch(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'seeAll'.tr,
                    style: TextStyle(color: Theme.of(context).colorScheme.primary, fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(width: 2),
                  Icon(CupertinoIcons.chevron_forward, size: 13, color: Theme.of(context).colorScheme.primary),
                ],
              ),
            ),
          )
        ],
      ),
    );
  }
}

class _GalleryListDesc extends StatelessWidget {
  final List<Widget> actions;

  const _GalleryListDesc({Key? key, required this.actions}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          const Icon(CupertinoIcons.sparkles, size: 18, color: Color(0xFF0A84FF)),
          const SizedBox(width: 6),
          Text(
            'newest'.tr,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17, letterSpacing: -0.35),
          ),
          const Expanded(child: SizedBox()),
          Row(mainAxisSize: MainAxisSize.min, children: actions)
        ],
      ),
    );
  }
}
