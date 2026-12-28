/// Apple iOS Inset-Grouped Liquid Glass Settings page
/// (AI-assisted UI overhaul for jiangtian616/JHenTai, Apache-2.0).
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/widget/apple_glass.dart';

import '../../setting/user_setting.dart';
import '../../utils/route_util.dart';
import '../layout/mobile_v2/notification/tap_menu_button_notification.dart';

class SettingPage extends StatelessWidget {
  final bool showMenuButton;

  const SettingPage({Key? key, this.showMenuButton = false}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final double topPad = MediaQuery.paddingOf(context).top;
    final double bottomPad = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        flexibleSpace: const AppleGlassBarBackground(),
        centerTitle: true,
        title: Text(
          'setting'.tr,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.35),
        ),
        leading: showMenuButton
            ? IconButton(
                icon: const Icon(CupertinoIcons.line_horizontal_3, size: 21),
                onPressed: () => TapMenuButtonNotification().dispatch(context),
              )
            : null,
      ),
      body: Obx(
        () => ListView(
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          padding: EdgeInsets.fromLTRB(16, topPad + kToolbarHeight + 14, 16, bottomPad + 24),
          children: [
            _buildGroupHeader(context, '账号与漫画库'),
            _buildGlassGroup(context, [
              _SettingRow(
                icon: CupertinoIcons.person_crop_circle_fill,
                color: const Color(0xFF007AFF),
                title: 'account'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}account'),
              ),
              if (userSetting.hasLoggedIn())
                _SettingRow(
                  icon: CupertinoIcons.smiley_fill,
                  color: const Color(0xFF5856D6),
                  title: 'EH'.tr,
                  onTap: () => toRoute('${Routes.settingPrefix}EH'),
                ),
              _SettingRow(
                icon: CupertinoIcons.book_fill,
                color: const Color(0xFF0A84FF),
                title: 'EH-Bridge 作者漫画库',
                onTap: () => toRoute(Routes.ehBridge),
              ),
            ]),
            const SizedBox(height: 18),
            _buildGroupHeader(context, '外观与阅读体验'),
            _buildGlassGroup(context, [
              _SettingRow(
                icon: CupertinoIcons.paintbrush_fill,
                color: const Color(0xFFAF52DE),
                title: 'style'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}style'),
              ),
              _SettingRow(
                icon: CupertinoIcons.book_circle_fill,
                color: const Color(0xFFFF9500),
                title: 'read'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}read'),
              ),
              _SettingRow(
                icon: CupertinoIcons.sparkles,
                color: const Color(0xFFFF2D55),
                title: 'preference'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}preference'),
              ),
            ]),
            const SizedBox(height: 18),
            _buildGroupHeader(context, '网络与存储'),
            _buildGlassGroup(context, [
              _SettingRow(
                icon: CupertinoIcons.wifi,
                color: const Color(0xFF34C759),
                title: 'network'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}network'),
              ),
              _SettingRow(
                icon: CupertinoIcons.arrow_down_circle_fill,
                color: const Color(0xFF32ADE6),
                title: 'download'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}download'),
              ),
              _SettingRow(
                icon: CupertinoIcons.bolt_fill,
                color: const Color(0xFFFFCC00),
                title: 'performance'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}performance'),
              ),
              _SettingRow(
                icon: CupertinoIcons.cursor_rays,
                color: const Color(0xFF64748B),
                title: 'mouseWheel'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}mouse_wheel'),
              ),
            ]),
            const SizedBox(height: 18),
            _buildGroupHeader(context, '系统与安全'),
            _buildGlassGroup(context, [
              _SettingRow(
                icon: CupertinoIcons.slider_horizontal_3,
                color: const Color(0xFF6366F1),
                title: 'advanced'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}advanced'),
              ),
              _SettingRow(
                icon: CupertinoIcons.lock_shield_fill,
                color: const Color(0xFF10B981),
                title: 'security'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}security'),
              ),
              _SettingRow(
                icon: CupertinoIcons.info_circle_fill,
                color: const Color(0xFF8E8E93),
                title: 'about'.tr,
                onTap: () => toRoute('${Routes.settingPrefix}about'),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupHeader(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.only(left: 14, bottom: 7),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
          color: AppleGlass.secondaryText(context),
        ),
      ),
    );
  }

  Widget _buildGlassGroup(BuildContext context, List<_SettingRow> rows) {
    return AppleGlassCard(
      borderRadius: 20,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(rows.length, (int i) {
          final _SettingRow row = rows[i];
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (i > 0)
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: 58,
                  color: AppleGlass.borderSubtle(context),
                ),
              InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  row.onTap();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: row.color,
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: [
                            BoxShadow(
                              color: row.color.withValues(alpha: 0.28),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Icon(row.icon, size: 17, color: Colors.white),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          row.title,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w500,
                            letterSpacing: -0.2,
                            color: AppleGlass.primaryText(context),
                          ),
                        ),
                      ),
                      Icon(
                        CupertinoIcons.chevron_forward,
                        size: 16,
                        color: AppleGlass.secondaryText(context).withValues(alpha: 0.5),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}

class _SettingRow {
  final IconData icon;
  final Color color;
  final String title;
  final VoidCallback onTap;

  const _SettingRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.onTap,
  });
}
