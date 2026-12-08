@echo off
chcp 65001 >nul
setlocal
cd /d %~dp0
echo ===== 影库 Windows 构建 =====
where flutter >nul 2>nul
if errorlevel 1 (
  echo [错误] 找不到 flutter 命令。请先按 README-构建说明.md 安装 Flutter 并配置环境变量。
  pause
  exit /b 1
)
echo [1/3] 获取依赖...
call flutter pub get
if errorlevel 1 goto :fail
echo [2/3] 构建 Windows Release...
call flutter build windows --release
if errorlevel 1 goto :fail
echo [3/3] 完成！
echo 产物位置: build\windows\x64\runner\Release\yingku.exe
echo 注意: exe 需与同目录 dll 一起使用, 不要单独拷贝。
pause
exit /b 0
:fail
echo [失败] 构建出错, 请把上面的报错截图发给小弟。
pause
exit /b 1
