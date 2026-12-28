/// Native Apple Liquid Glass bottom sheets for EH-Bridge management
/// (Server address, Manual Add Author, Library & AI Settings, Custom Tags, Official Links)
/// (AI-assisted extension for jiangtian616/JHenTai, Apache-2.0).
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jhentai/src/network/eh_bridge_request.dart';
import 'package:jhentai/src/network/eh_request.dart';
import 'package:jhentai/src/setting/eh_bridge_setting.dart';
import 'package:jhentai/src/utils/cookie_util.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:jhentai/src/widget/apple_glass.dart';

InputDecoration _glassInputDecoration(
  BuildContext context, {
  required String label,
  String? hint,
  IconData? icon,
}) {
  final bool dark = AppleGlass.isDark(context);
  return InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: icon != null ? Icon(icon, size: 19, color: AppleGlass.secondaryText(context)) : null,
    filled: true,
    fillColor: dark ? Colors.white.withValues(alpha: 0.07) : Colors.white.withValues(alpha: 0.78),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: AppleGlass.borderSubtle(context), width: 0.7),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: AppleGlass.borderSubtle(context), width: 0.7),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: AppleGlass.accent(context), width: 1.4),
    ),
  );
}

/// 1. Single-field LAN server address sheet (no API token prompt).
Future<bool> showEhBridgeServerConfigSheet(BuildContext context) async {
  final TextEditingController ctrl = TextEditingController(text: ehBridgeSetting.serverUrl.value);
  bool saving = false;
  bool connected = false;
  String? errorText;

  await showAppleGlassBottomSheet<void>(
    context: context,
    builder: (BuildContext ctx) {
      return StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setState) {
          final double bottom = MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.paddingOf(ctx).bottom;
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 14, 20, bottom + 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'EH-Bridge 服务器地址',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: AppleGlass.primaryText(ctx),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '仅需填写局域网 NAS 地址即可直连，无需 API Token',
                  style: TextStyle(fontSize: 13, color: AppleGlass.secondaryText(ctx)),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: ctrl,
                  keyboardType: TextInputType.url,
                  autofocus: true,
                  decoration: _glassInputDecoration(
                    ctx,
                    label: '局域网地址',
                    hint: '例如 192.168.1.100:8787',
                    icon: CupertinoIcons.globe,
                  ),
                ),
                if (errorText != null) ...[
                  const SizedBox(height: 10),
                  Text(errorText!, style: const TextStyle(fontSize: 12.5, color: CupertinoColors.systemRed)),
                ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: saving
                            ? null
                            : () async {
                                await ehBridgeSetting.saveConfig(url: ctrl.text);
                                connected = true;
                                if (ctx.mounted) Navigator.of(ctx).pop();
                              },
                        child: const Text('直接保存'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppleGlass.accent(ctx),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: saving
                            ? null
                            : () async {
                                setState(() {
                                  saving = true;
                                  errorText = null;
                                });
                                try {
                                  await ehBridgeRequest.checkHealth(baseUrl: ctrl.text);
                                  await ehBridgeSetting.saveConfig(url: ctrl.text);
                                  HapticFeedback.lightImpact();
                                  connected = true;
                                  if (ctx.mounted) Navigator.of(ctx).pop();
                                } catch (e) {
                                  setState(() => errorText = e.toString());
                                } finally {
                                  setState(() => saving = false);
                                }
                              },
                        child: Text(saving ? '连接中...' : '连接并进入'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      );
    },
  );
  ctrl.dispose();
  return connected;
}

/// 2. Manual Add Author / Circle / Cosplayer sheet (hidden inside `···` menu by default).
Future<bool> showEhBridgeAddAuthorSheet(BuildContext context) async {
  String ns = 'artist';
  final TextEditingController nameCtrl = TextEditingController();
  final TextEditingController aliasCtrl = TextEditingController();
  bool busy = false;
  bool added = false;
  String? err;

  await showAppleGlassBottomSheet<void>(
    context: context,
    builder: (BuildContext ctx) {
      return StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setState) {
          final double bottom = MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.paddingOf(ctx).bottom;
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 14, 20, bottom + 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '添加收藏作者 / 社团',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: AppleGlass.primaryText(ctx),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: CupertinoSlidingSegmentedControl<String>(
                    groupValue: ns,
                    children: const {
                      'artist': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('画师')),
                      'group': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('社团/团队')),
                      'cosplayer': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Coser')),
                    },
                    onValueChanged: (String? v) {
                      if (v != null) setState(() => ns = v);
                    },
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtrl,
                  decoration: _glassInputDecoration(
                    ctx,
                    label: 'E 站英文标签名',
                    hint: '例如 sinokuma suketarou',
                    icon: CupertinoIcons.tag,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: aliasCtrl,
                  decoration: _glassInputDecoration(
                    ctx,
                    label: '显示别名（可选，留空自动识别日文名）',
                    hint: '例如 しのくまスケ太郎',
                    icon: CupertinoIcons.person,
                  ),
                ),
                if (err != null) ...[
                  const SizedBox(height: 10),
                  Text(err!, style: const TextStyle(fontSize: 12.5, color: CupertinoColors.systemRed)),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppleGlass.accent(ctx),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: busy
                        ? null
                        : () async {
                            final String rawName = nameCtrl.text.trim();
                            if (rawName.isEmpty) {
                              setState(() => err = '请输入英文标签名');
                              return;
                            }
                            setState(() {
                              busy = true;
                              err = null;
                            });
                            try {
                              await ehBridgeRequest.favoriteAndSyncAuthor(
                                ns: ns,
                                name: rawName,
                                alias: aliasCtrl.text.trim(),
                              );
                              HapticFeedback.lightImpact();
                              added = true;
                              toast('已收藏并同步作品库');
                              if (ctx.mounted) Navigator.of(ctx).pop();
                            } catch (e) {
                              setState(() => err = e.toString());
                            } finally {
                              setState(() => busy = false);
                            }
                          },
                    child: Text(busy ? '正在同步 E 站作品...' : '收藏并同步作品库'),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
  nameCtrl.dispose();
  aliasCtrl.dispose();
  return added;
}

/// 3. Native Library, 115 Cloud & Local/Cloud AI Settings sheet.
Future<void> showEhBridgeSettingsSheet(BuildContext context) async {
  Map<String, dynamic> initial = {};
  String clientIp = '';
  try {
    final Map<String, dynamic> resp = await ehBridgeRequest.fetchSettings();
    clientIp = (resp['client_ip'] ?? '').toString();
    if (resp['settings'] is Map) {
      initial = Map<String, dynamic>.from(resp['settings'] as Map);
    }
  } catch (e) {
    toast('读取设置失败：$e', isShort: false);
    return;
  }
  if (!context.mounted) return;

  final TextEditingController libCtrl = TextEditingController(text: (initial['library_dir'] ?? '').toString());
  final TextEditingController cacheCtrl = TextEditingController(text: (initial['cache_115_dir'] ?? '').toString());
  final TextEditingController cookieCtrl = TextEditingController();
  final TextEditingController ehCookieCtrl = TextEditingController();
  final TextEditingController aiUrlCtrl = TextEditingController(text: (initial['ai_base_url'] ?? '').toString());
  final TextEditingController aiKeyCtrl = TextEditingController();
  final TextEditingController aiModelCtrl = TextEditingController(text: (initial['ai_model'] ?? '').toString());

  bool autoArchive = initial['auto_archive'] != false;
  bool deleteAfter = initial['delete_after_archive'] != false;
  bool aiChaseZh = initial['ai_chase_require_chinese'] != false;
  bool aiChaseUnc = initial['ai_chase_require_uncensored'] != false;
  bool aiChaseSync = initial['ai_chase_sync_before_check'] != false;
  bool aiChaseAutoPush = initial['ai_chase_auto_push_115'] == true;
  final bool has115 = initial['cloud115_cookie_configured'] == true;
  final bool hasEhCookie = initial['eh_cookie_configured'] == true;
  final bool hasAiKey = initial['ai_api_key_configured'] == true;

  bool busy = false;
  List<String> fetchedModels = [];
  String? statusTip;
  bool statusError = false;

  await showAppleGlassBottomSheet<void>(
    context: context,
    builder: (BuildContext ctx) {
      return StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setState) {
          final double bottom = MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.paddingOf(ctx).bottom;

          Widget presetChip(String label, String url, String model) {
            return AppleGlassPill(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              onTap: () {
                aiUrlCtrl.text = url;
                aiModelCtrl.text = model;
                setState(() {});
              },
              child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppleGlass.primaryText(ctx))),
            );
          }

          final String lanHost = (clientIp.isNotEmpty && !clientIp.startsWith('127.')) ? clientIp : '192.168.1.100';

          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 14, 20, bottom + 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '漫画库与 AI 设置',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: AppleGlass.primaryText(ctx),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: libCtrl,
                  decoration: _glassInputDecoration(ctx, label: '漫画最终归档目录', icon: CupertinoIcons.folder),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: cacheCtrl,
                  decoration: _glassInputDecoration(ctx, label: '115 挂载暂存目录', icon: CupertinoIcons.cloud),
                ),
                const SizedBox(height: 10),
                AppleGlassCard(
                  borderRadius: 16,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text('115 完成后自动解压归档', style: TextStyle(fontSize: 14, color: AppleGlass.primaryText(ctx))),
                          ),
                          CupertinoSwitch(
                            value: autoArchive,
                            activeTrackColor: AppleGlass.accent(ctx),
                            onChanged: (v) => setState(() => autoArchive = v),
                          ),
                        ],
                      ),
                      Divider(height: 0.5, color: AppleGlass.borderSubtle(ctx)),
                      Row(
                        children: [
                          Expanded(
                            child: Text('归档后自动清理 115 原包', style: TextStyle(fontSize: 14, color: AppleGlass.primaryText(ctx))),
                          ),
                          CupertinoSwitch(
                            value: deleteAfter,
                            activeTrackColor: AppleGlass.accent(ctx),
                            onChanged: (v) => setState(() => deleteAfter = v),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: cookieCtrl,
                  decoration: _glassInputDecoration(
                    ctx,
                    label: has115 ? '115 Cookie（已自动复用飞牛配置）' : '115 Cookie',
                    hint: '留空保持不变',
                    icon: CupertinoIcons.lock,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ehCookieCtrl,
                  obscureText: true,
                  decoration: _glassInputDecoration(
                    ctx,
                    label: hasEhCookie ? 'E 站 / 里站 Cookie（已配置，留空不变）' : 'E 站 / 里站 Cookie（支持 ExHentai 里站）',
                    hint: 'ipb_member_id=...; ipb_pass_hash=...; igneous=...',
                    icon: CupertinoIcons.shield_lefthalf_fill,
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppleGlassPill(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                    onTap: busy
                        ? null
                        : () {
                            if (CookieUtil.validateCookies(ehRequest.cookies)) {
                              ehCookieCtrl.text = CookieUtil.parse2String(ehRequest.cookies);
                              setState(() {
                                statusTip = '已读取当前 App 的 E 站 / 里站登录 Cookie，点「保存设置」即可生效';
                                statusError = false;
                              });
                              HapticFeedback.selectionClick();
                            } else {
                              setState(() {
                                statusTip = '当前 App 尚未登录 E 站账号，无法自动读取，请先登录或手动粘贴';
                                statusError = true;
                              });
                            }
                          },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(CupertinoIcons.arrow_2_circlepath, size: 13, color: AppleGlass.accent(ctx)),
                        const SizedBox(width: 6),
                        Text(
                          '从当前登录态自动同步 E 站 / 里站 Cookie',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppleGlass.accent(ctx)),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'AI 追更 / 去重引擎（兼容云端 & 本地 Ollama / LM Studio）',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppleGlass.secondaryText(ctx)),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    presetChip('💻 Ollama', 'http://$lanHost:11434/v1', 'qwen2.5:14b'),
                    presetChip('💻 LM Studio', 'http://$lanHost:1234/v1', 'local-model'),
                    presetChip('🖥️ NAS Ollama', 'http://host.docker.internal:11434/v1', 'qwen2.5:7b'),
                    presetChip('DeepSeek', 'https://api.deepseek.com/v1', 'deepseek-chat'),
                    presetChip('OpenAI', 'https://api.openai.com/v1', 'gpt-4o-mini'),
                    presetChip('Gemini', 'https://generativelanguage.googleapis.com/v1beta/openai', 'gemini-2.5-flash'),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: aiUrlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: _glassInputDecoration(ctx, label: 'AI Base URL', hint: 'http://.../v1', icon: CupertinoIcons.link),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: aiKeyCtrl,
                  obscureText: true,
                  decoration: _glassInputDecoration(
                    ctx,
                    label: hasAiKey ? 'AI API Key（已配置，留空保持）' : 'AI API Key（本地 AI 可留空）',
                    hint: 'sk-...',
                    icon: CupertinoIcons.lock_shield,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: aiModelCtrl,
                        decoration: _glassInputDecoration(ctx, label: '模型名称 (Model)', hint: 'qwen2.5:14b', icon: CupertinoIcons.sparkles),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppleGlassPill(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                      onTap: busy
                          ? null
                          : () async {
                              setState(() {
                                busy = true;
                                statusTip = '正在获取模型列表...';
                                statusError = false;
                              });
                              try {
                                final List<String> models = await ehBridgeRequest.fetchAiModels(
                                  baseUrl: aiUrlCtrl.text.trim(),
                                  apiKey: aiKeyCtrl.text.trim(),
                                );
                                setState(() {
                                  fetchedModels = models;
                                  statusTip = '获取到 ${models.length} 个可用模型，轻点下方即可选用';
                                  statusError = false;
                                });
                              } catch (e) {
                                setState(() {
                                  statusTip = e.toString();
                                  statusError = true;
                                });
                              } finally {
                                setState(() => busy = false);
                              }
                            },
                      child: Text('获取模型', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppleGlass.accent(ctx))),
                    ),
                  ],
                ),
                if (fetchedModels.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: fetchedModels.take(14).map((String m) {
                      return AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        onTap: () => setState(() => aiModelCtrl.text = m),
                        child: Text(m, style: TextStyle(fontSize: 11.5, color: AppleGlass.primaryText(ctx))),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  'AI 一键追更默认偏好',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppleGlass.secondaryText(ctx)),
                ),
                const SizedBox(height: 8),
                AppleGlassCard(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text('只追更「中文」作品', style: TextStyle(fontSize: 13.5, color: AppleGlass.primaryText(ctx))),
                          ),
                          CupertinoSwitch(
                            value: aiChaseZh,
                            onChanged: (bool v) => setState(() => aiChaseZh = v),
                          ),
                        ],
                      ),
                      Divider(height: 1, color: AppleGlass.borderSubtle(ctx)),
                      Row(
                        children: [
                          Expanded(
                            child: Text('只追更「无修正」作品', style: TextStyle(fontSize: 13.5, color: AppleGlass.primaryText(ctx))),
                          ),
                          CupertinoSwitch(
                            value: aiChaseUnc,
                            onChanged: (bool v) => setState(() => aiChaseUnc = v),
                          ),
                        ],
                      ),
                      Divider(height: 1, color: AppleGlass.borderSubtle(ctx)),
                      Row(
                        children: [
                          Expanded(
                            child: Text('追更前先增量同步 E 站', style: TextStyle(fontSize: 13.5, color: AppleGlass.primaryText(ctx))),
                          ),
                          CupertinoSwitch(
                            value: aiChaseSync,
                            onChanged: (bool v) => setState(() => aiChaseSync = v),
                          ),
                        ],
                      ),
                      Divider(height: 1, color: AppleGlass.borderSubtle(ctx)),
                      Row(
                        children: [
                          Expanded(
                            child: Text('分析完自动推入 115 下载', style: TextStyle(fontSize: 13.5, color: AppleGlass.primaryText(ctx))),
                          ),
                          CupertinoSwitch(
                            value: aiChaseAutoPush,
                            onChanged: (bool v) => setState(() => aiChaseAutoPush = v),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (statusTip != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    statusTip!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: statusError ? CupertinoColors.systemRed : CupertinoColors.systemGreen,
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: busy
                            ? null
                            : () async {
                                setState(() {
                                  busy = true;
                                  statusTip = '正在测试 AI 连接...';
                                  statusError = false;
                                });
                                try {
                                  final Map<String, dynamic> r = await ehBridgeRequest.testAiConnection(
                                    baseUrl: aiUrlCtrl.text.trim(),
                                    apiKey: aiKeyCtrl.text.trim(),
                                    model: aiModelCtrl.text.trim(),
                                  );
                                  setState(() {
                                    statusTip = '✅ 连接成功 (${r['model'] ?? ''})';
                                    statusError = false;
                                  });
                                } catch (e) {
                                  setState(() {
                                    statusTip = e.toString();
                                    statusError = true;
                                  });
                                } finally {
                                  setState(() => busy = false);
                                }
                              },
                        child: const Text('测试 AI'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppleGlass.accent(ctx),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: busy
                            ? null
                            : () async {
                                setState(() => busy = true);
                                try {
                                  await ehBridgeRequest.updateSettings({
                                    'library_dir': libCtrl.text.trim(),
                                    'cache_115_dir': cacheCtrl.text.trim(),
                                    'auto_archive': autoArchive,
                                    'delete_after_archive': deleteAfter,
                                    if (cookieCtrl.text.trim().isNotEmpty) 'cloud115_cookie': cookieCtrl.text.trim(),
                                    if (ehCookieCtrl.text.trim().isNotEmpty) 'eh_cookie': ehCookieCtrl.text.trim(),
                                    'ai_base_url': aiUrlCtrl.text.trim(),
                                    if (aiKeyCtrl.text.trim().isNotEmpty) 'ai_api_key': aiKeyCtrl.text.trim(),
                                    'ai_model': aiModelCtrl.text.trim(),
                                    'ai_chase_require_chinese': aiChaseZh,
                                    'ai_chase_require_uncensored': aiChaseUnc,
                                    'ai_chase_sync_before_check': aiChaseSync,
                                    'ai_chase_auto_push_115': aiChaseAutoPush,
                                  });
                                  HapticFeedback.lightImpact();
                                  toast('设置已保存');
                                  if (ctx.mounted) Navigator.of(ctx).pop();
                                } catch (e) {
                                  setState(() {
                                    statusTip = e.toString();
                                    statusError = true;
                                  });
                                } finally {
                                  setState(() => busy = false);
                                }
                              },
                        child: Text(busy ? '保存中...' : '保存设置'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      );
    },
  );

  libCtrl.dispose();
  cacheCtrl.dispose();
  cookieCtrl.dispose();
  ehCookieCtrl.dispose();
  aiUrlCtrl.dispose();
  aiKeyCtrl.dispose();
  aiModelCtrl.dispose();
}

/// 4. Custom Tag & AI-Decensored Override Sheet (distinct from original E-Hentai tags).
Future<bool> showEhBridgeCustomTagSheet(
  BuildContext context,
  Map<String, dynamic> gallery,
) async {
  final int gid = int.tryParse('${gallery['gid']}') ?? 0;
  String uncMode = (gallery['custom_uncensored'] ?? '').toString();
  final List<String> tags = ((gallery['custom_tags'] as List?) ?? []).map((e) => e.toString()).toList();
  final TextEditingController addCtrl = TextEditingController();
  bool saving = false;
  bool updated = false;

  await showAppleGlassBottomSheet<void>(
    context: context,
    builder: (BuildContext ctx) {
      return StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setState) {
          final double bottom = MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.paddingOf(ctx).bottom;
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 14, 20, bottom + 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '自定义标签 & AI 去码标记',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.4, color: AppleGlass.primaryText(ctx)),
                ),
                const SizedBox(height: 4),
                Text(
                  '与 E 站原始标签独立保存，重新同步不会覆盖',
                  style: TextStyle(fontSize: 12.5, color: AppleGlass.secondaryText(ctx)),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: CupertinoSlidingSegmentedControl<String>(
                    groupValue: uncMode,
                    children: const {
                      '': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('跟随原版', style: TextStyle(fontSize: 12))),
                      'ai_decensored': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('✨ AI无修正', style: TextStyle(fontSize: 12))),
                      'manual_uncensored': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('无修正', style: TextStyle(fontSize: 12))),
                      'force_censored': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('有码', style: TextStyle(fontSize: 12))),
                    },
                    onValueChanged: (String? v) {
                      if (v != null) setState(() => uncMode = v);
                    },
                  ),
                ),
                const SizedBox(height: 14),
                if (tags.isNotEmpty) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: tags.map((String t) {
                      return AppleGlassPill(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                        borderColor: const Color(0xFFF59E0B).withValues(alpha: 0.4),
                        onTap: () => setState(() => tags.remove(t)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(t, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFD97706))),
                            const SizedBox(width: 4),
                            const Icon(CupertinoIcons.xmark, size: 12, color: Color(0xFFD97706)),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: addCtrl,
                        decoration: _glassInputDecoration(ctx, label: '新增自定义标签', hint: '例如 AI重绘去码、精修', icon: CupertinoIcons.tag),
                        onSubmitted: (String val) {
                          final String c = val.trim();
                          if (c.isNotEmpty && !tags.contains(c)) {
                            setState(() {
                              tags.add(c);
                              addCtrl.clear();
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppleGlassPill(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      onTap: () {
                        final String c = addCtrl.text.trim();
                        if (c.isNotEmpty && !tags.contains(c)) {
                          setState(() {
                            tags.add(c);
                            addCtrl.clear();
                          });
                        }
                      },
                      child: Text('添加', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppleGlass.accent(ctx))),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppleGlass.accent(ctx),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: saving
                        ? null
                        : () async {
                            setState(() => saving = true);
                            try {
                              await ehBridgeRequest.updateCustomTags(
                                gid,
                                customUncensored: uncMode,
                                customTags: tags,
                              );
                              HapticFeedback.lightImpact();
                              updated = true;
                              toast('自定义标签已保存');
                              if (ctx.mounted) Navigator.of(ctx).pop();
                            } catch (e) {
                              toast(e.toString(), isShort: false);
                            } finally {
                              setState(() => saving = false);
                            }
                          },
                    child: Text(saving ? '保存中...' : '保存修改'),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
  addCtrl.dispose();
  return updated;
}

/// 5. Official Creator Links Editor Sheet.
Future<bool> showEhBridgeLinksSheet(
  BuildContext context, {
  required String authorId,
  required List<Map<String, dynamic>> currentCustomLinks,
}) async {
  final List<Map<String, String>> editable = currentCustomLinks
      .map((e) => {'label': (e['label'] ?? '').toString(), 'url': (e['url'] ?? '').toString()})
      .where((e) => e['url']!.isNotEmpty)
      .toList();
  final TextEditingController urlCtrl = TextEditingController();
  final TextEditingController labelCtrl = TextEditingController();
  bool saving = false;
  bool saved = false;

  await showAppleGlassBottomSheet<void>(
    context: context,
    builder: (BuildContext ctx) {
      return StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setState) {
          final double bottom = MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.paddingOf(ctx).bottom;
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 14, 20, bottom + 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '绑定官方正版主页',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.4, color: AppleGlass.primaryText(ctx)),
                ),
                const SizedBox(height: 4),
                Text(
                  '支持 DLsite、FANZA、Pixiv、X、FANBOX、Fantia、BOOTH 等链接',
                  style: TextStyle(fontSize: 12.5, color: AppleGlass.secondaryText(ctx)),
                ),
                const SizedBox(height: 14),
                if (editable.isNotEmpty) ...[
                  ...List.generate(editable.length, (int i) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AppleGlassCard(
                        borderRadius: 14,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    editable[i]['label']!.isNotEmpty ? editable[i]['label']! : '官方主页',
                                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppleGlass.primaryText(ctx)),
                                  ),
                                  Text(
                                    editable[i]['url']!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11.5, color: AppleGlass.secondaryText(ctx)),
                                  ),
                                ],
                              ),
                            ),
                            GestureDetector(
                              onTap: () => setState(() => editable.removeAt(i)),
                              child: const Icon(CupertinoIcons.minus_circle_fill, size: 20, color: CupertinoColors.systemRed),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 6),
                ],
                TextField(
                  controller: urlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: _glassInputDecoration(ctx, label: '官方主页网址', hint: 'https://www.dlsite.com/...', icon: CupertinoIcons.link),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: labelCtrl,
                        decoration: _glassInputDecoration(ctx, label: '平台名称（可留空自动识别）', hint: '例如 DLsite / X', icon: CupertinoIcons.tag),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppleGlassPill(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      onTap: () {
                        final String u = urlCtrl.text.trim();
                        if (u.startsWith('http://') || u.startsWith('https://')) {
                          setState(() {
                            editable.add({'label': labelCtrl.text.trim(), 'url': u});
                            urlCtrl.clear();
                            labelCtrl.clear();
                          });
                        } else {
                          toast('请输入以 http:// 或 https:// 开头的网址');
                        }
                      },
                      child: Text('加入', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppleGlass.accent(ctx))),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppleGlass.accent(ctx),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: saving
                        ? null
                        : () async {
                            // Also include pending typed URL if user forgot to press 加入
                            final String pendingUrl = urlCtrl.text.trim();
                            if (pendingUrl.startsWith('http://') || pendingUrl.startsWith('https://')) {
                              editable.add({'label': labelCtrl.text.trim(), 'url': pendingUrl});
                            }
                            setState(() => saving = true);
                            try {
                              await ehBridgeRequest.saveAuthorLinks(authorId, editable);
                              HapticFeedback.lightImpact();
                              saved = true;
                              toast('官方主页已保存');
                              if (ctx.mounted) Navigator.of(ctx).pop();
                            } catch (e) {
                              toast(e.toString(), isShort: false);
                            } finally {
                              setState(() => saving = false);
                            }
                          },
                    child: Text(saving ? '保存中...' : '保存官方主页'),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
  urlCtrl.dispose();
  labelCtrl.dispose();
  return saved;
}

OverlayEntry? _activeAiChatOverlay;
final List<Map<String, dynamic>> _sharedAiChatHistory = [];

/// 6. Non-blocking, semi-transparent, freely draggable Floating AI Assistant Window.
Future<void> showEhBridgeAiChatSheet(
  BuildContext context, {
  String authorId = '',
  String authorName = '',
  VoidCallback? onMutated,
}) async {
  _activeAiChatOverlay?.remove();
  _activeAiChatOverlay = null;

  final OverlayState overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (BuildContext ovCtx) => _FloatingAiChatWindow(
      authorId: authorId,
      authorName: authorName,
      onMutated: onMutated,
      onClose: () {
        entry.remove();
        if (identical(_activeAiChatOverlay, entry)) {
          _activeAiChatOverlay = null;
        }
      },
    ),
  );
  _activeAiChatOverlay = entry;
  overlay.insert(entry);
}

class _FloatingAiChatWindow extends StatefulWidget {
  final String authorId;
  final String authorName;
  final VoidCallback? onMutated;
  final VoidCallback onClose;

  const _FloatingAiChatWindow({
    required this.authorId,
    required this.authorName,
    this.onMutated,
    required this.onClose,
  });

  @override
  State<_FloatingAiChatWindow> createState() => _FloatingAiChatWindowState();
}

class _FloatingAiChatWindowState extends State<_FloatingAiChatWindow> {
  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _listCtrl = ScrollController();

  bool _sending = false;
  bool _autoExec = true;
  bool _minimized = false;
  double _panelAlpha = 0.68; // Translucent default so underlying manga/UI remains readable

  Offset? _pos;
  double _width = 334;
  double _height = 410;

  @override
  void dispose() {
    _inputCtrl.dispose();
    _listCtrl.dispose();
    super.dispose();
  }

  void _cycleAlpha() {
    HapticFeedback.selectionClick();
    setState(() {
      if (_panelAlpha > 0.80) {
        _panelAlpha = 0.42;
      } else if (_panelAlpha > 0.55) {
        _panelAlpha = 0.88;
      } else {
        _panelAlpha = 0.68;
      }
    });
  }

  Future<void> _sendMessage(String raw) async {
    final String msg = raw.trim();
    if (msg.isEmpty || _sending) return;
    _inputCtrl.clear();
    setState(() {
      _sending = true;
      _sharedAiChatHistory.add({'role': 'user', 'content': msg});
    });
    _scrollToBottom();
    try {
      final List<Map<String, String>> apiMsgs = _sharedAiChatHistory
          .map((e) => {'role': (e['role'] ?? 'user').toString(), 'content': (e['content'] ?? '').toString()})
          .toList();
      final Map<String, dynamic> res = await ehBridgeRequest.aiChat(
        messages: apiMsgs,
        authorId: widget.authorId,
        autoExecute: _autoExec,
      );
      if (res['mutated'] == true) {
        widget.onMutated?.call();
      }
      if (!mounted) return;
      setState(() {
        _sharedAiChatHistory.add({
          'role': 'assistant',
          'content': (res['reply'] ?? '').toString(),
          'executed': (res['executed'] as List?) ?? const [],
          'pending_actions': (res['pending_actions'] as List?) ?? const [],
        });
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sharedAiChatHistory.add({'role': 'assistant', 'content': '⚠️ AI 请求失败：$e'});
      });
    } finally {
      if (mounted) setState(() => _sending = false);
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_listCtrl.hasClients) {
        _listCtrl.animateTo(
          _listCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final Size screen = MediaQuery.sizeOf(context);
    final EdgeInsets pad = MediaQuery.paddingOf(context);
    final bool dark = AppleGlass.isDark(context);

    final double safeW = _width.clamp(250.0, (screen.width - 16).clamp(250.0, 460.0));
    final double kbBottom = MediaQuery.viewInsetsOf(context).bottom;
    final double maxAvailH = (screen.height - pad.top - kbBottom - 24).clamp(220.0, 620.0);
    final double safeH = _height.clamp(220.0, maxAvailH);

    final double curW = _minimized ? 112.0 : safeW;
    final double curH = _minimized ? 42.0 : safeH;

    final Offset basePos = _pos ??
        Offset(
          ((screen.width - safeW) / 2).clamp(8.0, screen.width - safeW - 8),
          (screen.height - safeH - pad.bottom - 90).clamp(pad.top + 10, screen.height - safeH - 12),
        );
    final double clampedX = basePos.dx.clamp(6.0, (screen.width - curW - 6).clamp(6.0, screen.width));
    final double clampedY = basePos.dy.clamp(pad.top + 6, (screen.height - curH - kbBottom - 6).clamp(pad.top + 6, screen.height));

    final List<String> presets = widget.authorId.isNotEmpty
        ? const [
            '图像哈希查重',
            'AI 去重+1+2系列',
            '找中文无修正并推115',
          ]
        : const [
            '推荐必看高分本子',
            '追更设为仅中文无修正',
          ];

    final Color bgColor = dark
        ? Color.fromRGBO(14, 18, 30, _panelAlpha)
        : Color.fromRGBO(248, 250, 252, (_panelAlpha + 0.08).clamp(0.45, 0.96));
    final Color bubbleUser = dark
        ? const Color(0xFF0A84FF).withValues(alpha: (_panelAlpha * 0.55).clamp(0.22, 0.52))
        : const Color(0xFF007AFF).withValues(alpha: 0.16);
    final Color bubbleAi = dark
        ? Colors.white.withValues(alpha: 0.09)
        : Colors.white.withValues(alpha: (_panelAlpha + 0.05).clamp(0.5, 0.92));

    if (_minimized) {
      return Positioned(
        left: clampedX,
        top: clampedY,
        child: Material(
          type: MaterialType.transparency,
          child: GestureDetector(
            onPanUpdate: (DragUpdateDetails d) {
              setState(() {
                _pos = Offset(
                  (clampedX + d.delta.dx).clamp(6.0, screen.width - 118),
                  (clampedY + d.delta.dy).clamp(pad.top + 6, screen.height - pad.bottom - 48),
                );
              });
            },
            onTap: () => setState(() => _minimized = false),
            child: Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFF8B5CF6).withValues(alpha: 0.65), width: 1.0),
                boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 14, offset: Offset(0, 6))],
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(CupertinoIcons.sparkles, size: 14, color: Color(0xFFC084FC)),
                  SizedBox(width: 5),
                  Text('AI 助手', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final int alphaPct = (_panelAlpha * 100).round();

    return Positioned(
      left: clampedX,
      top: clampedY,
      width: curW,
      height: curH,
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppleGlass.borderSubtle(context), width: 0.9),
            boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 24, offset: Offset(0, 10))],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Stack(
              children: [
                Column(
                  children: [
                    // Draggable Title Bar (grab anywhere here to move freely!)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (DragUpdateDetails d) {
                        setState(() {
                          _pos = Offset(
                            (clampedX + d.delta.dx).clamp(6.0, screen.width - curW - 6),
                            (clampedY + d.delta.dy).clamp(pad.top + 6, screen.height - curH - 6),
                          );
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(12, 9, 10, 8),
                        decoration: BoxDecoration(
                          border: Border(bottom: BorderSide(color: AppleGlass.borderSubtle(context), width: 0.6)),
                        ),
                        child: Row(
                          children: [
                            const Icon(CupertinoIcons.sparkles, size: 15, color: Color(0xFFA855F7)),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'AI 对话（按住此处拖动）',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppleGlass.primaryText(context)),
                                  ),
                                  if (widget.authorId.isNotEmpty)
                                    Text(
                                      widget.authorName.isNotEmpty ? widget.authorName : widget.authorId,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 10.5, color: AppleGlass.secondaryText(context)),
                                    ),
                                ],
                              ),
                            ),
                            GestureDetector(
                              onTap: _cycleAlpha,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 3),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: dark ? 0.10 : 0.45),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '透$alphaPct%',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppleGlass.primaryText(context)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            GestureDetector(
                              onTap: () => setState(() => _autoExec = !_autoExec),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 3),
                                decoration: BoxDecoration(
                                  color: (_autoExec ? const Color(0xFF10B981) : Colors.grey).withValues(alpha: 0.22),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  _autoExec ? '执行' : '只聊',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: _autoExec ? const Color(0xFF10B981) : AppleGlass.secondaryText(context),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            GestureDetector(
                              onTap: () => setState(() => _minimized = true),
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: Icon(CupertinoIcons.chevron_down, size: 15, color: AppleGlass.secondaryText(context)),
                              ),
                            ),
                            const SizedBox(width: 4),
                            GestureDetector(
                              onTap: widget.onClose,
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: Icon(CupertinoIcons.xmark, size: 15, color: AppleGlass.secondaryText(context)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Quick 1-Tap Prompt Chips
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ...presets.map((String p) => Padding(
                                  padding: const EdgeInsets.only(right: 5),
                                  child: AppleGlassPill(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    onTap: () => _sendMessage(p),
                                    child: Text(p, style: TextStyle(fontSize: 10.5, color: AppleGlass.primaryText(context))),
                                  ),
                                )),
                            if (_sharedAiChatHistory.isNotEmpty)
                              AppleGlassPill(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                onTap: () => setState(() => _sharedAiChatHistory.clear()),
                                child: Text('清空', style: TextStyle(fontSize: 10.5, color: AppleGlass.secondaryText(context))),
                              ),
                          ],
                        ),
                      ),
                    ),

                    // Messages
                    Expanded(
                      child: _sharedAiChatHistory.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 18),
                                child: Text(
                                  '可随时拖动顶部挪动窗口位置，\n也不会遮挡后方列表翻看。',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12, height: 1.45, color: AppleGlass.secondaryText(context)),
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: _listCtrl,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              physics: const BouncingScrollPhysics(),
                              itemCount: _sharedAiChatHistory.length,
                              itemBuilder: (_, int i) {
                                final Map<String, dynamic> m = _sharedAiChatHistory[i];
                                final bool isUser = m['role'] == 'user';
                                final List executed = (m['executed'] as List?) ?? const [];
                                final List pending = (m['pending_actions'] as List?) ?? const [];
                                return Align(
                                  alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                                  child: Container(
                                    constraints: BoxConstraints(maxWidth: curW * 0.84),
                                    margin: const EdgeInsets.only(bottom: 7),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: isUser ? bubbleUser : bubbleAi,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: AppleGlass.borderSubtle(context), width: 0.6),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          (m['content'] ?? '').toString(),
                                          style: TextStyle(fontSize: 12.5, height: 1.4, color: AppleGlass.primaryText(context)),
                                        ),
                                        if (executed.isNotEmpty) ...[
                                          const SizedBox(height: 5),
                                          Wrap(
                                            spacing: 4,
                                            runSpacing: 3,
                                            children: executed.whereType<Map>().map((ex) {
                                              final bool ok = ex['ok'] == true;
                                              return Text(
                                                '${ok ? '✅' : '⚠️'} ${ex['type']}: ${ex['summary'] ?? ''}',
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: ok ? const Color(0xFF10B981) : CupertinoColors.systemRed,
                                                ),
                                              );
                                            }).toList(),
                                          ),
                                        ],
                                        if (pending.isNotEmpty) ...[
                                          const SizedBox(height: 5),
                                          ...pending.whereType<Map>().where((p) => p['type'] == 'delete_gallery' && p['gid'] != null).map((p) {
                                            final int dgid = int.tryParse('${p['gid']}') ?? 0;
                                            return AppleGlassPill(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                              color: CupertinoColors.systemRed,
                                              borderColor: Colors.transparent,
                                              onTap: dgid <= 0
                                                  ? null
                                                  : () async {
                                                      await ehBridgeRequest.deleteGallery(dgid, deleteFiles: true);
                                                      widget.onMutated?.call();
                                                      toast('已整部删除 GID $dgid');
                                                    },
                                              child: Text(
                                                '🗑️ 确认删除 $dgid',
                                                style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700),
                                              ),
                                            );
                                          }),
                                        ],
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),

                    // Input Bar
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 18, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: CupertinoTextField(
                              controller: _inputCtrl,
                              placeholder: '提需求...',
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              style: TextStyle(color: AppleGlass.primaryText(context), fontSize: 12.5),
                              placeholderStyle: TextStyle(color: AppleGlass.secondaryText(context), fontSize: 12),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: dark ? 0.09 : 0.72),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AppleGlass.borderSubtle(context), width: 0.6),
                              ),
                              onSubmitted: _sendMessage,
                            ),
                          ),
                          const SizedBox(width: 6),
                          AppleGlassPill(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                            color: const Color(0xFF8B5CF6),
                            borderColor: Colors.transparent,
                            onTap: _sending ? null : () => _sendMessage(_inputCtrl.text),
                            child: _sending
                                ? const CupertinoActivityIndicator(radius: 7, color: Colors.white)
                                : const Text('发送', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                // Bottom-right corner resize grip
                Positioned(
                  right: 2,
                  bottom: 2,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (DragUpdateDetails d) {
                      setState(() {
                        _width = (_width + d.delta.dx).clamp(250.0, screen.width - 16);
                        _height = (_height + d.delta.dy).clamp(220.0, screen.height - pad.top - 30);
                      });
                    },
                    child: Container(
                      width: 18,
                      height: 18,
                      alignment: Alignment.bottomRight,
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        CupertinoIcons.chevron_forward,
                        size: 10,
                        color: AppleGlass.secondaryText(context).withValues(alpha: 0.7),
                      ),
                    ),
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
