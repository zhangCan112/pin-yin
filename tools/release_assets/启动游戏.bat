@echo off
chcp 65001 >nul
title 拼音坦克大战 - 局域网游戏服务
rem 双击即可启动；支持透传参数，例如：启动游戏.bat --port 8788 或 启动游戏.bat --no-open
"%~dp0bin\pinyin-server.exe" %*
echo.
pause
