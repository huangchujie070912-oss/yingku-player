# 影库 · Windows 私人影院播放器（第一期 MVP）

对标 VidHub 的私人影院播放器，补上它没有的 Windows 版。只播放你自己本地、NAS 与网盘账号里的文件；不含任何片源，不绕付费/DRM。设计原创，不复制 VidHub 品牌与界面。

技术：Flutter 一套代码 + media_kit（mpv 内核），后续可扩安卓/iOS。

## 第一期功能

- 本地文件夹来源：递归扫描 mkv/mp4/avi/mov/rmvb/wmv/flv/webm/iso/ts/m4v 等，海报墙网格展示，文件名自动解析片名与年份（去掉 1080p/x264 等噪音）。
- 播放：全格式播放、播放/暂停、进度条拖动、倍速 0.5–2x、全屏、音量；字幕轨与音轨切换；外挂字幕自动匹配同目录同名 srt/ass/ssa 并加载。
- 进度记忆：本地 JSON 存储来源、播放进度与最近播放，重启恢复，首页「继续观看」。
- TMDB 刮削：设置页填入自己的 TMDB API Key 后自动匹配海报/简介/评分并缓存；不填用占位海报。代码不含任何 Key。
- WebDAV 来源：添加地址+账号密码，递归列目录，在线流式播放（Basic Auth 请求头）。
- 深色影院风中文 UI；快捷键：空格暂停、←/→ 快退快进、↑/↓ 音量、F 全屏、Esc 退出。

## 第二期（未做）

SMB、阿里/百度等网盘授权、Emby/Jellyfin/Plex 直连、多端同步、投屏、在线字幕搜索。

## 验证状态

见下方「已验证 / 未验证」，以实际运行结果为准，不夸大。

### 已验证（2026-12-08，Linux 开发机，Flutter 3.50.2 / Dart 3.14.2）
- `flutter analyze`：No issues found。
- `flutter test`：8 个单元测试全部通过（文件名解析 5、JSON 存储往返、继续观看过滤、本地递归扫描+字幕匹配）。
- 依赖解析成功：media_kit 1.2.6、media_kit_video 2.0.1、file_picker 13.5.0、window_manager 0.5.1 等。

### 未验证
- Windows 真机播放尚未实测（开发机为 Linux，Windows 包需在 Windows 或 GitHub Actions 构建后由用户试播）。
- WebDAV 在线播放未连真实服务器实测。
- TMDB 刮削未用真实 Key 实测。
- Linux 桌面构建未做：开发机缺 clang/ninja/GTK 开发包，按约定不装系统包；不影响 Windows 构建路径。

## 构建

- 本地 Windows 构建：见 `README-构建说明.md`，或双击 `build-windows.bat`（需先按说明装好 Flutter 与 Visual Studio 2022）。
- 云端构建：把工程推到 GitHub，`.github/workflows/build-windows.yml` 会在 windows-latest 上自动构建并产出 zip artifact。

## 许可证提示

media_kit/mpv 为 LGPL 系开源组件，公开发布前需保留其许可证声明并复核义务。
