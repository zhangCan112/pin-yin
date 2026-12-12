<#
.SYNOPSIS
  拼音坦克大战 · Web 便携版 Release 一键打包与发布脚本。

.USAGE
  # 仅构建并自检本地 Release 包（产物输出到 build\release\）
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 -Version v1.0.0

  # 跳过 Godot 导出与测试（刚刚手动导出过 build\web 时）
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 -Version v1.0.0 -SkipExport -SkipTests

  # 构建、自检并直接发布到 GitHub Releases（自动上传 zip + SHA256SUMS.txt）
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 -Version v1.0.0 -Publish

  # 发布为 GitHub Draft Release（先预览再公开）
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\release.ps1 -Version v1.0.0 -Publish -Draft
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [switch]$SkipTests,
    [switch]$SkipExport,
    [switch]$SkipServerBuild,
    [switch]$Publish,
    [switch]$Draft,
    [switch]$AllowDirty
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$Project = Split-Path -Parent $PSScriptRoot
Set-Location $Project

# 1) 校验版本号格式（如 v1.0.0 / v1.2.3-beta.1）
if ($Version -notmatch '^v\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$') {
    throw "版本号格式不正确：'$Version'。请使用语义化版本号，例如 v1.0.0 或 v1.0.0-beta.1"
}

$PkgName = "pinyin-tank-battle-$Version-win-web"
$ReleaseRoot = Join-Path $Project 'build\release'
$StageDir = Join-Path $ReleaseRoot $PkgName
$ZipPath = Join-Path $ReleaseRoot "$PkgName.zip"
$ShaPath = Join-Path $ReleaseRoot "$PkgName.sha256.txt"
$NotesPath = Join-Path $ReleaseRoot "$PkgName.notes.md"
$ServerCrateDir = Join-Path $Project 'tools\lan_server'
$ServerExeSrc = Join-Path $ServerCrateDir 'target\release\pinyin-server.exe'
$WebSrcDir = Join-Path $Project 'build\web'

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  拼音坦克大战 · 构建 Release $Version ($PkgName)" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

# 2) 发布前置检查（git 工作区 + 分支已推送 + gh 登录状态）
$HeadSha = ''
if ($Publish) {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        throw "未找到 GitHub CLI (gh)，无法执行 -Publish。"
    }
    if (-not $AllowDirty) {
        $dirty = git status --porcelain
        if ($dirty) {
            throw "Git 工作区有未提交的修改，请先提交后再发布（或加 -AllowDirty 忽略）。`n$dirty"
        }
    }
    # Release 的 tag 打在当前 HEAD 上，所以这个提交必须已经在远端，tag 才对得上实际打包的代码
    $HeadSha = (git rev-parse HEAD).Trim()
    $branchInfo = git status --porcelain=v2 --branch
    if (-not ($branchInfo | Where-Object { $_ -like '# branch.upstream *' })) {
        throw "当前分支没有跟踪的远端分支，请先 git push -u origin <分支名> 再发布。"
    }
    $abLine = $branchInfo | Where-Object { $_ -like '# branch.ab *' } | Select-Object -First 1
    if ($abLine -match '^# branch\.ab \+(\d+) ' -and [int]$Matches[1] -gt 0) {
        throw "本地有 $($Matches[1]) 个提交还没推送到远端，请先 git push 再发布。"
    }
    # PS 5.1：$ErrorActionPreference='Stop' 时原生命令的 stderr 一旦重定向（2>&1）就会变成终止性错误，
    # 而 gh 的"未登录 / Release 不存在"提示正是走 stderr，所以这两次探测临时降为 Continue，只看退出码
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & gh auth status 2>&1 | Out-Null
        $authOk = ($LASTEXITCODE -eq 0)
        & gh release view $Version 2>&1 | Out-Null
        $releaseExists = ($LASTEXITCODE -eq 0)
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if (-not $authOk) {
        throw "gh 未登录，请先运行 gh auth login。"
    }
    if ($releaseExists) {
        throw "GitHub Release '$Version' 已存在！请换一个新版本号，或先删除旧 Release。"
    }
}

# 3) 运行单元测试（Godot + Rust）
if (-not $SkipTests) {
    Write-Host "[1/7] 运行 Godot 无头单元测试…" -ForegroundColor Yellow
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'godot.ps1') test
    if ($LASTEXITCODE -ne 0) {
        throw "Godot 单元测试未通过（退出码 $LASTEXITCODE），已中止打包。"
    }

    Write-Host "[1/7] 运行局域网服务端 Rust 单元测试…" -ForegroundColor Yellow
    Push-Location $ServerCrateDir
    try {
        & cargo test
        if ($LASTEXITCODE -ne 0) {
            throw "Rust 单元测试未通过（退出码 $LASTEXITCODE），已中止打包。"
        }
    } finally {
        Pop-Location
    }
} else {
    Write-Host "[1/7] 跳过单元测试（-SkipTests）" -ForegroundColor DarkGray
}

# 4) 导出最新 Web 产物
if (-not $SkipExport) {
    Write-Host "[2/7] 导出最新 Godot Web 产物到 build\web…" -ForegroundColor Yellow
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'godot.ps1') export
    if ($LASTEXITCODE -ne 0) {
        throw "Godot Web 导出失败（退出码 $LASTEXITCODE）。"
    }
} else {
    Write-Host "[2/7] 跳过 Web 导出（-SkipExport）" -ForegroundColor DarkGray
}

foreach ($req in @('index.html', 'index.js', 'index.wasm', 'index.pck')) {
    $p = Join-Path $WebSrcDir $req
    if (-not (Test-Path $p)) {
        throw "缺少必需的 Web 导出文件：$p。请先去掉 -SkipExport 重新导出。"
    }
}

# 5) 编译零依赖静态服务端 EXE
if (-not $SkipServerBuild -or -not (Test-Path $ServerExeSrc)) {
    Write-Host "[3/7] 编译零依赖 Windows 服务端 (cargo build --release)…" -ForegroundColor Yellow
    Push-Location $ServerCrateDir
    try {
        & cargo build --release
        if ($LASTEXITCODE -ne 0) {
            throw "Rust 服务端编译失败（退出码 $LASTEXITCODE）。"
        }
    } finally {
        Pop-Location
    }
} else {
    Write-Host "[3/7] 复用已编译的 pinyin-server.exe（-SkipServerBuild）" -ForegroundColor DarkGray
}

if (-not (Test-Path $ServerExeSrc)) {
    throw "未找到编译产物：$ServerExeSrc"
}

# 6) 组装干净的发行目录
Write-Host "[4/7] 组装干净的 Release 目录：$StageDir" -ForegroundColor Yellow
New-Item -ItemType Directory -Force -Path $ReleaseRoot | Out-Null
if (Test-Path $StageDir) { Remove-Item $StageDir -Recurse -Force }
if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }
if (Test-Path $ShaPath) { Remove-Item $ShaPath -Force }

$StageBin = Join-Path $StageDir 'bin'
$StageWeb = Join-Path $StageDir 'web'
New-Item -ItemType Directory -Force -Path $StageBin, $StageWeb | Out-Null

# 复制二进制
Copy-Item $ServerExeSrc (Join-Path $StageBin 'pinyin-server.exe') -Force

# 复制启动脚本（严格保证 UTF-8 无 BOM + CRLF，避免 cmd.exe 乱码或首行报错）
$BatRaw = Get-Content (Join-Path $PSScriptRoot 'release_assets\启动游戏.bat') -Raw -Encoding UTF8
$BatCrlf = ($BatRaw -replace "`r?`n", "`r`n")
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText((Join-Path $StageDir '启动游戏.bat'), $BatCrlf, $Utf8NoBom)

# 复制使用说明（填入当前版本号，CRLF）
$DocRaw = Get-Content (Join-Path $PSScriptRoot 'release_assets\使用说明.txt') -Raw -Encoding UTF8
$DocCrlf = ($DocRaw.Replace('{{VERSION}}', $Version) -replace "`r?`n", "`r`n")
[System.IO.File]::WriteAllText((Join-Path $StageDir '使用说明.txt'), $DocCrlf, $Utf8NoBom)

# 复制纯净 Web 文件（先只拷源文件，再统一用服务端预压缩生成最新 .gz，杜绝陈旧/脏文件）
Get-ChildItem $WebSrcDir -File | Where-Object {
    $_.Name -ne '.gitkeep' -and -not $_.Name.EndsWith('.gz') -and -not $_.Name.EndsWith('.tmp')
} | ForEach-Object {
    Copy-Item $_.FullName (Join-Path $StageWeb $_.Name) -Force
}

Write-Host "[5/7] 预压缩发行包内的静态资源（gzip level 9）…" -ForegroundColor Yellow
& (Join-Path $StageBin 'pinyin-server.exe') --precompress-only --web-dir $StageWeb
if ($LASTEXITCODE -ne 0) {
    throw "预压缩阶段失败（退出码 $LASTEXITCODE）。"
}

# 7) 对打包目录做真实端到端冒烟验证（使用独立临时 runtime 目录，保证发行目录零污染）
Write-Host "[6/7] 端到端冒烟验证（HTTP / HTTPS / gzip / 证书 / 二维码页 / 日志回传）…" -ForegroundColor Yellow
$VerifyRuntime = Join-Path $ReleaseRoot "_verify_runtime_$([guid]::NewGuid().ToString('N').Substring(0,8))"
$TestPort = 18787
$proc = $null
try {
    $proc = Start-Process -FilePath (Join-Path $StageBin 'pinyin-server.exe') `
        -ArgumentList @('--port', "$TestPort", '--web-dir', $StageWeb, '--data-dir', $VerifyRuntime, '--no-open', '--skip-firewall') `
        -PassThru -WindowStyle Hidden

    # 等待端口就绪
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 150
        if ($proc.HasExited) { throw "冒烟测试失败：pinyin-server.exe 提前退出（退出码 $($proc.ExitCode)）" }
        try {
            $ping = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$TestPort/__ping" -TimeoutSec 2
            if ($ping.StatusCode -eq 200 -and $ping.Content -match 'pinyin-game') {
                $ready = $true
                break
            }
        } catch { }
    }
    if (-not $ready) { throw "冒烟测试失败：服务端在 6 秒内未响应 /__ping" }

    # 验证 /setup & /connect & /ca.cer
    $setup = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$TestPort/setup" -TimeoutSec 3
    if ($setup.StatusCode -ne 200 -or $setup.Content -notmatch '/ca\.cer') { throw "/setup 验证失败" }

    $conn = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$TestPort/connect" -TimeoutSec 3
    if ($conn.StatusCode -ne 200 -or $conn.Content -notmatch '<svg') { throw "/connect 二维码页验证失败" }

    $ca = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$TestPort/ca.cer" -TimeoutSec 3
    if ($ca.StatusCode -ne 200 -or $ca.RawContentLength -lt 200) { throw "/ca.cer 证书下载验证失败" }

    # 验证 gzip + Cache-Control + HTTPS + 301 跳转 + POST /client-log（兼容 PS 5.1 / .NET 4.x）
    $prevCb = [System.Net.ServicePointManager]::ServerCertificateValidationCallback
    $prevProto = [System.Net.ServicePointManager]::SecurityProtocol
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
        [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }

        # 1) gzip + Cache-Control
        $req = [System.Net.HttpWebRequest]::Create("http://127.0.0.1:$TestPort/")
        $req.Method = 'GET'
        $req.Headers.Add('Accept-Encoding', 'gzip')
        $resp = $req.GetResponse()
        try {
            if ([int]$resp.StatusCode -ne 200) { throw "GET / 状态码异常: $($resp.StatusCode)" }
            if ($resp.Headers['Content-Encoding'] -ne 'gzip') { throw "GET / 未返回 gzip 压缩: '$($resp.Headers['Content-Encoding'])'" }
            if ($resp.Headers['Cache-Control'] -ne 'no-cache') { throw "GET / 缺少 Cache-Control: no-cache" }
        } finally {
            $resp.Close()
        }

        # 2) HTTPS 同端口双协议
        $tlsReq = [System.Net.HttpWebRequest]::Create("https://127.0.0.1:$TestPort/__ping")
        $tlsReq.Method = 'GET'
        $tlsResp = $tlsReq.GetResponse()
        try {
            $sr = New-Object System.IO.StreamReader($tlsResp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            $tlsBody = $sr.ReadToEnd()
            $sr.Close()
            if ([int]$tlsResp.StatusCode -ne 200 -or $tlsBody -notmatch 'pinyin-game') {
                throw "HTTPS 同端口验证失败：$($tlsResp.StatusCode) $tlsBody"
            }
        } finally {
            $tlsResp.Close()
        }

        # 3) 非回环 Host 明文自动 301 跳转 HTTPS
        $rReq = [System.Net.HttpWebRequest]::Create("http://127.0.0.1:$TestPort/")
        $rReq.Method = 'GET'
        $rReq.AllowAutoRedirect = $false
        $rReq.Host = "192.168.1.99:$TestPort"
        $rResp = $rReq.GetResponse()
        try {
            if ([int]$rResp.StatusCode -ne 301 -or $rResp.Headers['Location'] -ne "https://192.168.1.99:$TestPort/") {
                throw "HTTPS 301 跳转验证失败：$($rResp.StatusCode) -> $($rResp.Headers['Location'])"
            }
        } finally {
            $rResp.Close()
        }

        # 4) POST /client-log
        $logReq = [System.Net.HttpWebRequest]::Create("http://127.0.0.1:$TestPort/client-log")
        $logReq.Method = 'POST'
        $logReq.ContentType = 'application/json'
        $logBytes = [System.Text.Encoding]::UTF8.GetBytes('[{"ev":"release_smoke"}]')
        $logReq.ContentLength = $logBytes.Length
        $ls = $logReq.GetRequestStream()
        $ls.Write($logBytes, 0, $logBytes.Length)
        $ls.Close()
        $logResp = $logReq.GetResponse()
        try {
            if ([int]$logResp.StatusCode -ne 204) { throw "POST /client-log 状态码异常：$($logResp.StatusCode)" }
        } finally {
            $logResp.Close()
        }
        if (-not (Test-Path (Join-Path $VerifyRuntime 'client-log.log'))) { throw "client-log.log 未落盘" }
    } finally {
        [System.Net.ServicePointManager]::ServerCertificateValidationCallback = $prevCb
        [System.Net.ServicePointManager]::SecurityProtocol = $prevProto
    }
    Write-Host "  冒烟验证全部通过！" -ForegroundColor Green
} finally {
    if ($proc -and -not $proc.HasExited) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        $proc.WaitForExit(3000) | Out-Null
    }
    if (Test-Path $VerifyRuntime) {
        Remove-Item $VerifyRuntime -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 确认 staging 目录没有残留任何 runtime/ 脏数据
if (Test-Path (Join-Path $StageDir 'runtime')) {
    throw "异常：staging 目录中出现了 runtime 目录，已中止打包以防泄露本机证书。"
}

# 8) 打包 ZIP + 生成 SHA256 + Release Notes
Write-Host "[7/7] 压缩生成 ZIP 与校验文件…" -ForegroundColor Yellow
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory(
    $StageDir,
    $ZipPath,
    [System.IO.Compression.CompressionLevel]::Optimal,
    $true,
    [System.Text.Encoding]::UTF8
)

$Hash = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
$ZipSizeMB = [Math]::Round((Get-Item $ZipPath).Length / 1MB, 2)
"$Hash  $PkgName.zip" | Set-Content -Path $ShaPath -Encoding ascii

# 用单引号 here-string 写模板再替换占位符，避免双引号字符串把 Markdown 反引号 ` 当作 PowerShell 转义符
$ReleaseNotesTemplate = @'
# 拼音坦克大战 {{VERSION}}（Windows Web 局域网便携版）

**零依赖、解压即玩**：不需要安装 Python、Godot、Git 或任何其他框架。在 Windows 电脑上双击启动后，电脑自己以及同一 Wi-Fi 下的任意 **iPad / Android / 鸿蒙平板** 都可以直接在浏览器里玩！

## 下载与使用

1. 下载下方附件 **`{{PKG_NAME}}.zip`**（约 {{SIZE_MB}} MB）并**完整解压**。
2. 双击文件夹里的 **`启动游戏.bat`**（首次启动会请求放行 Windows 防火墙 8787 端口，请点「是」）。
3. **电脑游玩**：启动后会自动打开本机浏览器直接开玩。
4. **平板游玩**：保持电脑和平板连在同一个 Wi-Fi，用平板相机扫描黑窗口里的二维码（或电脑打开 `http://127.0.0.1:8787/connect` 扫码），按页面提示完成一次信任证书安装，即可无警告全屏游玩。

> 详细图文步骤与常见问题请查看压缩包内的 `使用说明.txt`。

## 包含内容

- `启动游戏.bat`：一键启动入口
- `bin/pinyin-server.exe`：零运行时依赖的原生局域网 HTTP/HTTPS 服务器（内置本地 CA 与动态 IP 证书签发、预压缩传输、二维码引导页）
- `web/`：预构建并预压缩的 Web 游戏包
- `使用说明.txt`：面向家长的简明使用指南

## 校验值（SHA-256）

```
{{HASH}}  {{PKG_NAME}}.zip
```
'@
$ReleaseNotes = $ReleaseNotesTemplate.Replace('{{VERSION}}', $Version)
$ReleaseNotes = $ReleaseNotes.Replace('{{PKG_NAME}}', $PkgName)
$ReleaseNotes = $ReleaseNotes.Replace('{{SIZE_MB}}', "$ZipSizeMB")
$ReleaseNotes = $ReleaseNotes.Replace('{{HASH}}', $Hash)
[System.IO.File]::WriteAllText($NotesPath, $ReleaseNotes, $Utf8NoBom)

Write-Host ""
Write-Host "打包完成！" -ForegroundColor Green
Write-Host "  ZIP 包 : $ZipPath (${ZipSizeMB} MB)"
Write-Host "  SHA256 : $Hash"
Write-Host "  说明稿 : $NotesPath"
Write-Host ""

# 9) 可选：直接发布到 GitHub Releases
if ($Publish) {
    Write-Host "正在发布到 GitHub Releases ($Version，目标提交 $HeadSha)…" -ForegroundColor Cyan
    $ghArgs = @(
        'release', 'create', $Version,
        $ZipPath, $ShaPath,
        '--target', $HeadSha,
        '--title', "拼音坦克大战 $Version（Web 便携版）",
        '--notes-file', $NotesPath
    )
    if ($Draft) { $ghArgs += '--draft' }
    & gh @ghArgs
    if ($LASTEXITCODE -ne 0) {
        throw "gh release create 失败（退出码 $LASTEXITCODE）。"
    }
    Write-Host "GitHub Release $Version 发布成功！" -ForegroundColor Green
}
