# 清阅（QingYue）— 原生 iOS 夸克风沉浸小说阅读器

**清阅（QingYue）** 是一款专为 iPhone 打造的原生 iOS 小说阅读器（SwiftUI + UIKit + CoreText + SQLite3 + WKWebView，支持 **iOS 16.0+**），复用 `ios-novel-reader` 项目的 OpenCC 离线词库与网页净化/拼接规则，实现类似「夸克小说模式」的沉浸阅读体验，并自动将港台繁体小说全面转为大陆习惯用语的简体中文。

---

## 核心特性

### 1. 内置夸克风单手浏览器（发现 Tab）
- **单手底部胶囊栏**：前进、后退、居中地址/搜索栏（支持必应 / 百度 / Google / DuckDuckGo 切换）、刷新/停止、书签与浏览历史、极简首页快捷宫格与「继续阅读」卡片。
- **广告与诱导跳转拦截**：内置 `WKContentRuleList` 拦截规则（`adblock_rules.json`），屏蔽常见第三方广告联盟脚本与贴片，并拦截小说站诱导唤起外部 App 的非 HTTP(S) 协议跳转。
- **小说页智能识别**：
  - 打开章节页时底部弹出原生胶囊 **「📖 进入小说模式（自动繁转简）」**，支持 **「记住本站自动进入小说模式」**。
  - 打开港台繁体目录页/书页时弹出 **「繁→简 一键转换当前页」**，通过轻量 `TreeWalker` 桥接调用同一套原生 Swift OpenCC Trie 原地换字，并支持一键恢复原繁体。
- **JS 动态渲染回退**：后台抓取下一章或目录时优先使用同步了 `WKWebView` Cookie 的高速 `URLSession`；若遇到依赖 JS 拼装正文的网站，自动回退至离屏隐藏 `WKWebView` 渲染并标记 `getComputedStyle` 隐藏反爬节点后再提取。

### 2. 离线精准「繁体 → 大陆习惯用语简体」引擎
- 完整内嵌 `ios-novel-reader/src/dict-data.js` 的 10 份离线 OpenCC 词库（`opencc_dicts.json`，98.9 KB，零网络依赖）。
- 原生 Swift 按 `Unicode.Scalar.value`（`UInt32`）构建懒加载、线程安全 Trie，完整兼容 CJK 扩展 B–G 区生僻字。
- 默认 `tw2sp` 模式全面转大陆用语（如 `軟體→软件`、`資訊→信息`、`螢幕→屏幕`、`滑鼠→鼠标`、`行動電源→充电宝`、`筆電→笔记本电脑`、`計程車→出租车`、`雲端硬碟→网盘`），并按 `TSPhrases` 词组边界精准处理一简多繁（`頭髮/發現`、`皇后/以後`、`乾坤/乾淨/乾隆`、`鍾愛/時鐘/錢鍾書/鍾馗`、`餘額/剩餘`）。
- 支持开关「港台引号 `「」『』` 自动转大陆引号 `“”‘’`」，阅读页顶栏一键循环切换 **「大陆简 / 纯简 / 原繁」**。

### 3. 原生夸克小说阅读器
- **智能编码与净化**：自动识别 `UTF-8（BOM/严格） / GB18030 / GBK / GB2312 / Big5 / Big5-HKSCS` 防乱码；内置 45+ 干扰节点选择器、隐藏反爬过滤、`HARD_NOISE_PATTERNS` / `SHORT_NOISE_PATTERNS`（长剧情对话 ≥ 130 字免误伤）、重段/重标题去重；支持用户自定义屏蔽词与 `/正则表达式/`。
- **同章分页拼接与预加载**：自动合并 `ch1.html + ch1_2.html`、`?page=1 + ?page=2` 等同章分页；后台静默预加载后续 2 章写入本地 SQLite3。
- **双翻页模式 + 音量键翻页**：
  - **上下无缝滚屏**：原生 `UIScrollView` 承载，触底自动无缝衔接下一章，顶部加载上一章自动补偿偏移不跳屏，支持 `CADisplayLink` 60/120Hz 自动无缝滚屏。
  - **左右点击/滑动分页**：基于 **CoreText（`CTFramesetter`）** 精准排版切页，不截断半行；左 30% 上一页 / 中 40% 呼出菜单 / 右 30% 下一页；支持开启 **iPhone 实体音量键翻页**（音量+ 上一页，音量- 下一页，听书时自动暂停拦截）。
- **外观与灵动岛适配**：6 套护眼主题（羊皮纸 / 象牙白 / 护眼绿 / 柔灰 / 暗夜 / OLED 纯黑）+ 跟随系统深色 + 深夜低亮度柔光遮罩（35%–100%）；苹方 / 宋体 / 楷体 / 圆体、字号、行距、段距、边距、首行缩进、底部常驻极简进度与时钟。
- **目录抽屉**：自动抓取并缓存目录，实时繁转简、正倒序切换、简体关键词搜章、显示已缓存标记、自动高亮并滚动到当前章。
- **原生后台锁屏听书**：基于 `AVSpeechSynthesizer` + `AVAudioSession(.playback, mode: .spokenAudio)` + `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`，按转换后的简体朗读并实时高亮定位当前段落，支持锁屏控制播放/暂停/切章，章末自动连播下一章（含后台任务续命窗口）。

### 4. 本地书架与离线批量缓存
- 使用系统原生 `SQLite3`（WAL 模式，完整兼容 iOS 16+）持久保存书架、精确滚动比例/页码、置顶、删除、书签、历史与站点自动进入规则。
- 在阅读页底栏「缓存」或书架长按菜单中，可一键 **缓存后续 20 章 / 50 章**，支持随时取消与清理单本/全部缓存，地铁和飞行模式无网畅读。

---

## 目录结构

```text
ios-novel-reader-app/
├── project.yml                         # XcodeGen 工程配置（iOS 16.0+ / Swift 5.9 / SwiftSoup）
├── .github/workflows/build-ipa.yml     # macOS CI 自动测试并输出 QingYue-unsigned.ipa
├── scripts/
│   ├── sync-dicts.mjs                  # 从 ../ios-novel-reader/src/dict-data.js 重新同步离线词库
│   └── generate-icon.swift             # 无头生成 1024×1024 无透明通道 AppIcon.png
├── QingYue/
│   ├── Info.plist                      # 显示名「清阅」、ATS 允许 HTTP、audio 后台模式
│   ├── App/                            # 入口与主 Tab 导航
│   ├── Models/                         # 章节、书架、设置、6 套护眼主题配色
│   ├── Core/
│   │   ├── Converter/                  # UnicodeTrie 与 ChineseConverter 离线繁转简引擎
│   │   ├── Network/                    # CharsetDecoder、WebPageFetcher、HiddenWebFetcher
│   │   ├── Parser/                     # NovelExtractor、ChapterStitcher、TocExtractor
│   │   ├── Storage/                    # DatabaseManager (SQLite3)、SettingsStore、OfflineCacheService
│   │   ├── Audio/                      # SpeechManager (后台锁屏听书)、VolumeButtonHandler
│   │   └── Reader/                     # ChapterPaginator (CoreText 精准分页)
│   ├── Features/
│   │   ├── Bookshelf/                  # 本地书架与批量缓存状态条
│   │   ├── Browser/                    # 夸克风浏览器、首页、书签/历史、智能胶囊
│   │   └── Reader/                     # 双模式阅读视图、HUD、目录抽屉与各设置面板
│   └── Resources/
│       ├── Dictionaries/opencc_dicts.json
│       ├── WebScripts/                 # PageDetectorBridge.js、DomConvertBridge.js
│       ├── Rules/adblock_rules.json
│       └── Assets.xcassets/
└── QingYueTests/                       # 5 组完整 XCTest 单元测试
```

---

## Windows 电脑无 Mac 自动打包 `.ipa`（完全免费）

无需购买 Mac 或安装 Xcode，借助 GitHub Actions 的 `macos-latest` 托管 runner 即可免费自动编译、跑完单元测试并打包出 **`QingYue-unsigned.ipa`**。

### 第 1 步：创建 GitHub 仓库并推送代码
1. 登录 [GitHub](https://github.com/)，点击右上角 **+** → **New repository**，新建仓库（例如 `qingyue-ios`，**Public** 公开仓库拥有免费无限额 GitHub Actions 时长；Private 私有仓库每月也有免费额度，注意 macOS runner 按 10 倍分钟数折算）。
2. 在 Windows 上打开 PowerShell，进入本项目目录并推送：

```powershell
cd C:\Users\25470\Documents\deepseek-harness\default-workspace\ios-novel-reader-app
git init
git add .
git commit -m "feat: initial QingYue native iOS novel reader"
git branch -M main
git remote add origin https://github.com/<你的用户名>/qingyue-ios.git
git push -u origin main
```

### 第 2 步：等待自动编译并下载 `QingYue-unsigned.ipa`
1. 打开 GitHub 仓库顶部的 **Actions** 标签页，会看到名为 **`Build QingYue Unsigned IPA`** 的工作流正在运行（也可随时点击右侧 **Run workflow** 手动触发）。
2. 工作流会自动依次执行：
   - 校验离线词库 `opencc_dicts.json`
   - 自动生成 1024×1024 应用图标 `AppIcon.png`（如需自定义图标，直接放入 `QingYue/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png` 并提交即可覆盖）
   - 使用 **XcodeGen** 根据 `project.yml` 生成 `QingYue.xcodeproj`
   - 拉取 `SwiftSoup` 依赖并运行全部 **`QingYueTests`** 单元测试
   - 无签名归档 Release 构建并打包 `QingYue-unsigned.ipa`
3. 等待约 4–8 分钟变为绿色勾后，点进该次运行记录，滑到页面底部 **Artifacts** 区域，点击下载 **`QingYue-unsigned-ipa`**，解压得到 **`QingYue-unsigned.ipa`**。
4. *可选*：若想在仓库 **Releases** 页面长期归档版本，推送 `v` 开头标签即可自动发布：
   ```powershell
   git tag v1.0.0
   git push origin v1.0.0
   ```

---

## 在 Windows 上将 `.ipa` 安装到 iPhone（4 种方案）

> [!IMPORTANT]
> 首次在 **iOS 16+** 上侧载自签名 App（方案 A/B/C），安装后需完成两步系统授权：
> 1. **信任证书**：打开 iPhone「设置 → 通用 → VPN 与设备管理」，点击你的 Apple ID 并选择「信任」。
> 2. **开启开发者模式**：打开 iPhone「设置 → 隐私与安全性 → 开发者模式」，开启并按提示重启手机。

### 方案 A：Sideloadly（最简单，推荐新手）
1. 在 Windows 安装**网页版** iTunes 与 iCloud（**不要**从 Microsoft Store 安装商店版），下载并安装 [Sideloadly](https://sideloadly.io/)。
2. 用数据线将 iPhone 连到电脑，手机上点「信任此电脑」。
3. 打开 Sideloadly，把 `QingYue-unsigned.ipa` 拖入左侧 IPA 图标框，输入你的 Apple ID（普通免费账号即可，也可注册备用小号）。
4. 点击 **Start**，按提示输入密码和双重认证验证码，等待进度条显示 `Done` 即可在桌面看到 **「清阅」**。
   - **提示**：勾选 **Wi-Fi 自动刷新** 后，只要手机与电脑在同一局域网且 Sideloadly 开着，会自动续签，无需每 7 天手动插线。

### 方案 B：AltStore（老牌稳定，局域网自动续签）
1. 同样安装非商店版 iTunes 与 iCloud，从 [altstore.io](https://altstore.io/) 下载安装 **AltServer**。
2. 右键电脑右下角托盘里的 AltServer 图标 → **Install AltStore** → 选择你的 iPhone 并输入 Apple ID。
3. 将 `QingYue-unsigned.ipa` 传到 iPhone 的「文件」App（微信文件传输助手/iCloud/隔空或数据线均可）。
4. 在 iPhone 上打开 **AltStore → My Apps → 左上角 `+`**，选择 `QingYue-unsigned.ipa` 完成签名安装。
5. 保持电脑开机并处于同一 Wi-Fi 时，AltStore 会在 7 天到期前后台续签。

### 方案 C：SideStore（初次用电脑，之后脱离电脑纯手机续签）
1. 参考 [sidestore.io](https://sidestore.io/) 使用 AltServer 将 **SideStore** 安装到 iPhone，并按官网向导导入一次性配对文件（Pairing File）与安装免费 WireGuard/StosVPN 本地回环配置。
2. 之后将 `QingYue-unsigned.ipa` 发送到 iPhone，在 **SideStore → Apps → `+`** 中导入安装。
3. 以后只需在手机连 Wi-Fi 时打开本地 VPN，即可直接在手机上完成 7 天一键续签，不再依赖 Windows 电脑。

### 方案 D：TrollStore 巨魔商店（永久签名，免 7 天续签）
仅适用于支持 TrollStore 漏洞的特定 iOS 版本（如部分 **iOS 16.0 – 16.6.1 / 17.0** 设备，具体兼容性请查阅 [ios.cfw.guide/installing-trollstore](https://ios.cfw.guide/installing-trollstore/)）。
1. 将 `QingYue-unsigned.ipa` 发送到 iPhone「文件」App。
2. 点击文件 → 右下角/右上角「分享」→ 选择 **TrollStore** 打开并点击 **Install**。
3. 无需 Apple ID，**永久有效且无 3 个 App 数量限制**。

---

## 同步更新离线词库（可选）

如果后续修改了同级目录 `../ios-novel-reader/src/dict-data.js`，在 Windows 上运行一行命令即可重新同步：

```powershell
node scripts/sync-dicts.mjs
```

---

## 常见问题

- **为什么免费 Apple ID 只能用 7 天且最多装 3 个 App？**  
  这是苹果对个人免费开发证书的系统限制；使用 Sideloadly/AltStore/SideStore 续签时**不会丢失书架、进度和离线缓存**（只要 Bundle ID 与 Apple ID 不变）。若设备支持 TrollStore 或拥有付费 Apple 开发者账号（99 美元/年），可实现永久或一年有效期。
- **部分老旧小说站是 `http://` 或乱码怎么办？**  
  `Info.plist` 已开启 `NSAllowsArbitraryLoads`，并内置 `UTF-8 / GB18030 / GBK / Big5` 智能解码器，无需手动切编码。
- **听书想换更自然的真人语音？**  
  打开 iPhone「设置 → 辅助功能 → 朗读内容 → 声音 → 中文（中国大陆）」，下载 **Siri** 或 **增强型（Enhanced）** 语音后，回到清阅的「听书/滚屏」面板即可选择。
- **部分网站每章结尾带有特有广告词怎么办？**  
  进入阅读页 → 点屏幕中央 →「设置」→ 底部「自定义净化词/正则」，每行填写一段关键词或 `/正则表达式/i` 并保存，会立即对当前章节生效。
- **如何修改 Bundle ID？**  
  Sideloadly / AltStore / SideStore 在签名时会自动为你改写 Bundle ID，通常无需手动编辑。若使用自备证书签名，修改 [project.yml](project.yml) 中的 `PRODUCT_BUNDLE_IDENTIFIER` 即可。
