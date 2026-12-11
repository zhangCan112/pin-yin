@echo off
chcp 65001 >nul
title 拼音坦克大战 - 局域网服务
rem 双击即用：透传参数给 tools\serve.ps1（例如 启动游戏服务.bat -NoOpen）
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\serve.ps1" %*
rem 结束后停一下：服务已在后台运行时能看到访问地址，出错时能看到原因
pause
