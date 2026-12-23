# MediaVault & XSnap · 原生 iOS 双应用套装

专为 iPhone 自签（万能签 / 轻松签 / 巨魔商店 / Sideloadly）打造的两款原生 SwiftUI 精品工具应用，支持通过 GitHub Actions 云端免费编译未签名 `.ipa`。

## 包含应用

### 1. MediaVault（全能视频解析与下载）
- **Bundle ID**: `com.jester.mediavault`
- **支持平台**:
  - **X / Twitter**：FxTwitter → VxTwitter → 官方 Syndication 三层自动容错，支持多视频推文、引用推文视频、多分辨率切换（1080p/720p/480p）与文件体积探测。
  - **Telegram**：公开频道/群组帖子直连解析（`t.me/频道/编号`），支持多视频相册，内置无头 `WKWebView` 动态嗅探兜底。
  - **Bilibili / TikTok / Reddit / 视频直链 / 通用网页视频**：原生解析下载。
  - **可选扩展引擎**：设置中可填自定义 Cobalt API 或局域网电脑端 MediaVault 服务地址。
- **核心体验**：免系统弹窗 `PasteButton` 一键粘贴解析、内置全屏在线试看播放器、带实时网速的下载管理器、一键存入系统相册、自动共享到系统「文件」App。

### 2. XSnap（X 推文高清图片与 GIF 提取器）
- **Bundle ID**: `com.jester.xsnap`
- **核心功能**:
  - 粘贴单条或多条 X / Twitter 推文链接，自动识别全部图片与 GIF（含引用推文媒体）。
  - 自动将图片升级为 **`?name=orig` 无损原图下载直链**，支持实时切换 `orig` / `4K 大图` / `标准` 与 JPG/PNG 格式。
  - 每张图片与 GIF 卡片均提供清晰直链展示框、一键复制链接、复制全部链接（纯链接/Markdown）、一键保存全部到相册。
  - **本机 MP4 → 真 `.gif` 动图转换**：将 X 的循环 MP4 一键在手机本地编码为真 `.gif` 动态图存入相册（可直接发微信当表情包）。
  - 全屏双指缩放画廊灯箱、本地提取历史与星标收藏。

---

## 一键云端编译两个 `.ipa` 并用万能签安装

1. 在 GitHub 上新建一个仓库（公开或私有都可以），例如 `ios-media-tools`。
2. 在本目录（`ios-apps`）打开终端，把代码推送上去：
   ```powershell
   git init -b main
   git add .
   git commit -m "Initial release: MediaVault & XSnap iOS apps"
   git remote add origin https://github.com/<你的用户名>/<仓库名>.git
   git push -u origin main
   ```
   > 如果想同时生成手机浏览器免解压直链，可以顺手打个标签：
   > ```powershell
   > git tag v1.0.0
   > git push origin v1.0.0
   > ```
3. 打开 GitHub 仓库的 **Actions** 页面，等待约 2~3 分钟即可编译完成：
   - 在 Actions 页面底部的 **Artifacts** 下载 `MediaVault-unsigned-ipa` 和 `XSnap-unsigned-ipa`（解压即得 `.ipa`）；
   - 或者在 **Releases** 页面直接用 iPhone Safari 下载 `MediaVault-unsigned.ipa` 和 `XSnap-unsigned.ipa`。
4. 在 iPhone 上点击下载好的 `.ipa` → **共享 → 导入到万能签** → 选择你的证书签名并安装即可！
