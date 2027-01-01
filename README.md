# JHenTai-EHBridge (iOS Mod)

> **开源致谢与 AI 生成声明 / Attribution & AI Disclosure**
>
> - 本项目是基于开源项目 **[jiangtian616/JHenTai](https://github.com/jiangtian616/JHenTai)**（原作者 **jiangtian616 / 酱天小禽兽** 及全体 JHenTai 贡献者，**Apache License 2.0**）进行的二次开发与联动改造。
> - 本仓库完整保留了上游 [JHenTai](https://github.com/jiangtian616/JHenTai) 的 Git 提交记录、原作者署名与 `LICENSE`（Apache-2.0），详见 [NOTICE](./NOTICE)。
> - 配套服务端 `EH-Bridge` 的作品去重规则参考了 **[RichardGuan1/eh-index-mcp](https://github.com/RichardGuan1/eh-index-mcp)**（Apache-2.0），中文标签词库来自 **[EhTagTranslation/Database](https://github.com/EhTagTranslation/Database)**。
> - **AI 声明**：本项目在原版 JHenTai 基础上新增的 `EH-Bridge` 联动界面、底部导航栏入口、画廊详情页推送按钮及相关自动化脚本，均**基于 AI 辅助生成与修改**。

---

## 新增功能（基于原版 JHenTai v8.0.18）

1. **底部导航栏新增 `EH-Bridge` 专属标签页**
   - 位于原版底部栏「下载」与「设置」之间，按需懒加载（未点击时不自动连接局域网，省电省流量）。
   - 内置 WebView 直连你自托管的 `EH-Bridge` 作者漫画库：支持作者封面墙、已缓存 / 未缓存 / **去重作品列表**、115 云离线进度与全自动解压归档、AI 一键追更、以及网页在线阅读。
   - 首次进入提供可视化向导，输入你的 `EH-Bridge` 服务器地址与 `API Token` 即可一键测试连通性并保存（配置保存在本机，源码中不含任何私密地址或密钥）。

2. **画廊详情页新增「推送」按钮**
   - 位于画廊详情页封面下方操作栏的 **「收藏」与「评分」按钮之间**。
   - 点击弹出底部操作卡片：
     - 自动提取该画廊的 `artist` / `cosplayer` / `group` 标签与日文别名；
     - 一键 **「推送作者至 EH-Bridge 并同步作品库」**；
     - 可选开关 **「同时将本作推送至 115 云下载并自动归档」**；
     - 推送完成后支持一键跳转到 `EH-Bridge` 标签页查看。

3. **iOS 局域网直连优化**
   - 在 `ios/Runner/Info.plist` 中开启 `NSAllowsLocalNetworking` 与局域网访问说明，确保 iPhone 可直接连接 NAS 上的 `http://<LAN-IP>:8787`。
   - 独立包名 `top.jtmonster.jhentai.ehbridge`（显示名 `JHenTai Bridge`），可与原版 JHenTai 并存安装，互不覆盖数据。

---

## iOS IPA 安装与配置

1. 前往本仓库 [Releases](../../releases) 下载由 GitHub Actions（`macos-26`）编译生成的无签名 `.ipa` 文件。
2. 使用 TrollStore、AltStore、SideStore 或自签工具安装到 iPhone。
3. 打开 App 点击底部 **`EH-Bridge`** 图标，填入你的 `EH-Bridge` 局域网地址（例如 `http://192.168.x.x:8787`）即可使用。

---

## 配套 Docker 服务端部署（`eh-bridge/`）

本仓库已同步包含完整的自托管服务端源码与 Docker 配置，位于 [`eh-bridge/`](./eh-bridge/) 目录：

- **技术栈**：Python 3.11 + FastAPI + Uvicorn + SQLite + httpx（支持 HTTP/SOCKS5 代理与 Domain Fronting）。
- **核心能力**：
  - 作者漫画库管理（已缓存 / 未缓存 / 去重作品列表 / 1+2 系列折叠 / 作者星级评分）；
  - 115 云离线推送与自动解压归档；
  - 图像感知哈希 + AI 联合去重、AI 一键追更、AI 对话助手与正版主页检索；
  - 兼容 qBittorrent WebUI 推送与 Telegram Bot 接收分享链接。

### 快速启动

```bash
cd eh-bridge
cp .env.example .env
# 按需编辑 .env 与 docker-compose.yml 中的目录挂载路径
docker compose up -d --build
```

启动后访问 `http://<NAS-IP>:8787` 即可打开 Web 管理页，并在 JHenTai Bridge App 中填入该地址完成绑定。

---

## 致谢与协议

- 完整上游功能文档、使用说明及问题排查请查阅原项目：**[jiangtian616/JHenTai](https://github.com/jiangtian616/JHenTai)**。
- 本仓库继续遵循 **[Apache License 2.0](./LICENSE)** 开源协议。
