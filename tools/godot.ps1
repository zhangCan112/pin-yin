<#
.SYNOPSIS
  拼音坦克大战 · Godot 辅助命令（所有 Agent 统一用它，避免并发导入冲突）。

.USAGE
  powershell -File tools\godot.ps1 import              # 无头导入新资源并刷新 class_name 缓存
  powershell -File tools\godot.ps1 test                # import + 无头单元测试（自动带 -- --save=test，不碰真实存档）
  powershell -File tools\godot.ps1 check <res://x.gd>  # 只做语法检查
  powershell -File tools\godot.ps1 run [-- <user args>]   # 带窗口运行游戏（截图/冒烟用），返回游戏退出码
  powershell -File tools\godot.ps1 export              # Web 导出到 build/web

  所有命令的进程退出码：0 = 成功。
#>
param(
    [Parameter(Mandatory = $true)][string]$Cmd,
    [string[]]$Rest = @()
)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$Project = 'E:\pinyin-game'
$Godot = 'E:\godot\4.7.2-stable\Godot_v4.7.2-stable_win64_console.exe'
$LockDir = Join-Path $Project 'build'
$Lock = Join-Path $LockDir '.import.lock'
New-Item -ItemType Directory -Force -Path $LockDir | Out-Null

function Enter-Lock {
    $deadline = (Get-Date).AddSeconds(240)
    while ($true) {
        if (Test-Path $Lock) {
            $age = (Get-Date) - (Get-Item $Lock).LastWriteTime
            if ($age.TotalSeconds -gt 300) { Remove-Item $Lock -Force -ErrorAction SilentlyContinue }
        }
        try {
            $fs = [System.IO.File]::Open($Lock, 'CreateNew', 'Write', 'None')
            $fs.Close()
            return
        } catch {
            if ((Get-Date) -gt $deadline) { throw "import lock busy: $Lock" }
            Start-Sleep -Milliseconds 500
        }
    }
}
function Exit-Lock { Remove-Item $Lock -Force -ErrorAction SilentlyContinue }

function Invoke-Import {
    Enter-Lock
    try {
        $out = & $Godot --headless --path $Project --import 2>&1 | ForEach-Object { "$_" }
        $code = $LASTEXITCODE
    } finally { Exit-Lock }
    $bad = $out | Where-Object { $_ -match 'SCRIPT ERROR|Parse Error|ERROR:' -and $_ -notmatch 'godot_ai|_mcp_game_helper|Failed to load script ' }
    if ($bad) { $bad | ForEach-Object { "IMPORT: $_" } }
    return $code
}

switch ($Cmd) {
    'import' {
        $code = Invoke-Import
        exit $code
    }
    'test' {
        $code = Invoke-Import
        if ($code -ne 0) { exit $code }
        & $Godot --headless --path $Project --script res://tests/run_tests.gd -- --save=test 2>&1 | ForEach-Object { "$_" }
        exit $LASTEXITCODE
    }
    'check' {
        if ($Rest.Count -lt 1) { "usage: check <res://path.gd>"; exit 2 }
        & $Godot --headless --path $Project --check-only --script $Rest[0] 2>&1 | ForEach-Object { "$_" }
        exit $LASTEXITCODE
    }
    'run' {
        & $Godot --path $Project @Rest 2>&1 | ForEach-Object { "$_" }
        exit $LASTEXITCODE
    }
    'export' {
        $code = Invoke-Import
        if ($code -ne 0) { exit $code }
        $out = Join-Path $Project 'build\web\index.html'
        & $Godot --headless --path $Project --export-release "Web" $out 2>&1 | ForEach-Object { "$_" }
        exit $LASTEXITCODE
    }
    default {
        "unknown command: $Cmd (import | test | check | run | export)"
        exit 2
    }
}
