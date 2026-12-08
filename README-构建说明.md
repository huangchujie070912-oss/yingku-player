# Windows 构建说明（零基础照着点）

目标：在你的 Windows 电脑上把「影库」构建成可运行的 exe。只需装两个软件，然后双击一个脚本。

## 第一步：装 Visual Studio 2022（免费社区版）

1. 打开 https://visualstudio.microsoft.com/zh-hans/downloads/ ，下载「Visual Studio Community 2022」。
2. 运行安装程序，在工作负载里勾选「使用 C++ 的桌面开发」，点右下角「安装」。
3. 装完重启一次电脑（如果提示）。

## 第二步：装 Flutter

1. 打开 https://docs.flutter.dev/get-started/install/windows ，按页面下载 Flutter SDK 压缩包。
2. 把压缩包解压到 `C:\flutter`（路径不要有中文和空格）。
3. 按 `Win + R`，输入 `sysdm.cpl` 回车 →「高级」→「环境变量」→ 在「用户变量」里选中 `Path` →「编辑」→「新建」→ 填 `C:\flutter\bin` → 一路确定。
4. 打开新的 PowerShell，输入 `flutter --version`，能显示版本号就是装好了。
5. 再输入 `flutter doctor`，看 Windows 那一项是不是打勾；有红叉就把输出截图发给小弟。

## 第三步：构建影库

1. 把整个 `windows-player` 工程文件夹拷到电脑上（路径不要有中文，例如 `D:\windows-player`）。
2. 双击工程里的 `build-windows.bat`。
3. 等它跑完（第一次要下载依赖，可能几分钟），窗口会显示构建产物位置：
   `build\windows\x64\runner\Release\yingku.exe`
4. 双击 `yingku.exe` 就能打开。注意：exe 要和同目录的 dll 文件放在一起，不要只拷 exe 一个文件；要发给别人就把整个 Release 文件夹打包。

## 常见问题

- `flutter 不是内部或外部命令`：第二步的环境变量没生效，关掉 PowerShell 重开；还不行就检查 `C:\flutter\bin` 路径是否正确。
- 构建报缺少 C++ 工具链：第一步的工作负载没勾对，打开 Visual Studio Installer 修改安装，补勾「使用 C++ 的桌面开发」。
- 杀毒软件拦截 exe：这是未签名的自构建程序，添加信任即可。
