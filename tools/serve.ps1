<#
.SYNOPSIS
  拼音坦克大战 · 一键启动器（防火墙规则 + 可选导出 + 启动局域网 HTTP 服务）。

.USAGE
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\serve.ps1 [-Export] [-NoOpen] [-NoGzip] `
             [-InstallAutostart] [-UninstallAutostart] [-SkipFirewall]

  -Export            先重新导出 Web 包（tools\godot.ps1 export）
  -NoOpen            启动服务后不自动打开本机浏览器
  -NoGzip            不生成 .gz 预压缩（透传给 tools\serve.py）
  -InstallAutostart  注册"登录时自动启动"计划任务 PinyinTankBattleServe，然后继续启动
  -UninstallAutostart 注销该计划任务并退出
  -SkipFirewall      内部参数：跳过防火墙检查（无管理员的自动化验证用）

  另：本脚本会在 build\ 下自动生成"本地根 CA + 由它签发的服务器证书"
  （ca-cert.pem/ca-key.pem 根 CA，serve-cert.pem/serve-key.pem 服务器证书，
  ca-cert.cer 是给平板安装用的 DER 根证书），用 Git 自带的 openssl.exe。
  每次启动都会检查：根 CA 缺失才生成；服务器证书缺失 / SAN 与当前局域网 IP
  不一致 / 30 天内到期 → 自动重新签发。Godot 4.7 要求页面是"安全上下文"，
  平板用局域网 IP 访问时只有 HTTPS 才满足；平板在 http://<IP>:8787/setup
  页面按提示装一次根证书即可长期无警告使用。

  家长日常入口是双击工程根目录的 启动游戏服务.bat，等价于不带参数运行本脚本。
#>
param(
    [switch]$Export,
    [switch]$NoOpen,
    [switch]$NoGzip,
    [switch]$InstallAutostart,
    [switch]$UninstallAutostart,
    [switch]$SkipFirewall
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# 1) 切换到工程根（本脚本在 tools\ 下，上一级即工程根），后续全用相对路径
$Project = Split-Path -Parent $PSScriptRoot
Set-Location $Project
$TaskName = 'PinyinTankBattleServe'
$RuleName = 'Pinyin Tank Battle (TCP 8787)'

# —— 2) 登录自启计划任务 ——
# 找 pythonw.exe：优先真实 python.exe 同目录的，其次 PATH 上的；都没有则退回
# python.exe 并加 -WindowStyle Hidden（至少不弹黑窗）。
function Find-Pythonw {
    $py = (Get-Command python.exe -ErrorAction SilentlyContinue).Source
    if ($py) {
        $pyw = Join-Path (Split-Path -Parent $py) 'pythonw.exe'
        if (Test-Path $pyw) { return @{ Exe = $pyw; Args = '' } }
    }
    $pw = (Get-Command pythonw.exe -ErrorAction SilentlyContinue).Source
    if ($pw) { return @{ Exe = $pw; Args = '' } }
    return @{ Exe = 'python.exe'; Args = '-WindowStyle Hidden' }
}

if ($UninstallAutostart) {
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Host "已注销开机自启任务 $TaskName。"
    } else {
        Write-Host "开机自启任务 $TaskName 不存在，无需注销。"
    }
    exit 0
}

if ($InstallAutostart) {
    $pyw = Find-Pythonw
    # 注意：不要带 --no-gzip——服务运行中重新导出后，gzip 要靠运行期自愈保持新鲜
    $argLine = ("$($pyw.Args) tools\serve.py --log build\serve.log " +
                "--cert build\serve-cert.pem --key build\serve-key.pem").Trim()
    # 当前用户登录触发 + 默认交互令牌：只在用户登录时运行，无需管理员
    $action = New-ScheduledTaskAction -Execute $pyw.Exe -Argument $argLine -WorkingDirectory $Project
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    # ExecutionTimeLimit 零 = 不限时（默认 72 小时会被强杀）；电池供电也照常运行
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero)
    # 已存在则先删除再注册
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
        -Settings $settings -Description '拼音坦克大战：登录后自动在 8787 端口提供局域网服务' | Out-Null
    Write-Host ""
    Write-Host "已注册开机自启（任务 $TaskName）："
    Write-Host "  · 本用户登录 Windows 后自动后台运行 tools\serve.py（日志 build\serve.log）"
    Write-Host "  · 取消方法：powershell -NoProfile -ExecutionPolicy Bypass -File tools\serve.ps1 -UninstallAutostart"
    Write-Host ""
}

# —— 3) 防火墙：入站 TCP 8787（所有配置文件），已存在则跳过 ——
if (-not $SkipFirewall) {
    $mkRule = "New-NetFirewallRule -DisplayName '$RuleName' -Direction Inbound -Protocol TCP " +
              "-LocalPort 8787 -Action Allow -Profile Any | Out-Null"
    if (Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue) {
        Write-Host "防火墙规则已存在：$RuleName（跳过创建）"
    } else {
        $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
            ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($isAdmin) {
            try { Invoke-Expression $mkRule } catch { }
        } else {
            Write-Host "创建防火墙规则需要管理员权限，正在弹出 UAC 确认框…（点'否'也能继续，只是平板可能连不上）"
            try {
                # 自提升：弹 UAC，子进程执行完退出码 0；用户取消会抛异常，走下面的警告分支
                Start-Process powershell -Verb RunAs -Wait -ArgumentList `
                    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', "$mkRule; exit 0"
            } catch {
                Write-Host "（UAC 未确认或创建失败。）"
            }
        }
        # 复核创建结果；失败也照常启动（本机仍可访问）
        if (Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue) {
            Write-Host "防火墙规则就绪：$RuleName（入站 TCP 8787，域/专用/公用都允许）"
        } else {
            Write-Warning "未能自动创建防火墙规则！平板可能无法访问，本机不受影响。"
            Write-Warning "手动添加：控制面板 → Windows Defender 防火墙 → 高级设置 → 入站规则 → 新建规则："
            Write-Warning "  规则类型选'端口' → TCP → 特定本地端口 8787 → '允许连接' → 勾选域/专用/公用 → 名称：$RuleName"
            Write-Warning "或以管理员身份在 PowerShell 运行一条命令："
            Write-Warning "  $mkRule".Replace(' | Out-Null', '')
        }
    }
}

# —— 4) 网页包：缺失或带 -Export 时重新导出 ——
if ($Export -or -not (Test-Path (Join-Path $Project 'build\web\index.html'))) {
    Write-Host "正在导出 Web 包（tools\godot.ps1 export）…"
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'godot.ps1') export
    if ($LASTEXITCODE -ne 0) {
        Write-Host "错误：Web 导出失败（退出码 $LASTEXITCODE），无法启动服务。请检查 Godot 后重试。" -ForegroundColor Red
        exit 1
    }
}

# —— 5) TLS 证书：本地根 CA + 由它签发的服务器证书（平板装一次根证书即无警告） ——
$CertPem = 'build\serve-cert.pem'
$KeyPem  = 'build\serve-key.pem'
$CaCert  = 'build\ca-cert.pem'
$CaKey   = 'build\ca-key.pem'
$CaDer   = 'build\ca-cert.cer'
$ExtCnf  = 'build\openssl-ext.cnf'
$serveArgs = @('tools\serve.py')
if ($NoGzip) { $serveArgs += '--no-gzip' }
if (-not $NoOpen) { $serveArgs += '--open' }

# 找 openssl：先 PATH，再 Git for Windows 的常见安装位置
$openssl = (Get-Command openssl.exe -ErrorAction SilentlyContinue).Source
if (-not $openssl) {
    foreach ($p in @("$env:ProgramFiles\Git\usr\bin\openssl.exe",
                     "${env:ProgramFiles(x86)}\Git\usr\bin\openssl.exe",
                     "$env:LOCALAPPDATA\Programs\Git\usr\bin\openssl.exe")) {
        if (Test-Path $p) { $openssl = $p; break }
    }
}

if ($openssl) {
    # openssl 的进度/提示走 stderr；PS5.1 里 $ErrorActionPreference='Stop' + 2>&1
    # 会把 stderr 变成终止性错误中断脚本，整个证书块临时用 Continue
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        # 当前局域网 IPv4 集合（排除回环与链路本地）
        $ipText = (ipconfig.exe | Out-String)
        $lanIps = [regex]::Matches($ipText, 'IPv4[^\r\n:]*:\s*(\d{1,3}(?:\.\d{1,3}){3})') |
            ForEach-Object { $_.Groups[1].Value } |
            Where-Object { $_ -notmatch '^(127\.|169\.254\.)' } |
            Sort-Object -Unique
        $sanLine = (@('DNS:localhost') + ($lanIps | ForEach-Object { "IP:$_" }) + 'IP:127.0.0.1') -join ', '

        # 迁移：只有旧自签名服务器证书、没有根 CA → 删掉旧对，按新流程重建
        if (-not (Test-Path $CaCert) -and (Test-Path $CertPem)) {
            Remove-Item $CertPem, $KeyPem -Force -ErrorAction SilentlyContinue
            Write-Host "检测到旧的自签名证书（无根 CA），已删除并改用'本地根 CA + 服务器证书'方案。"
        }

        # 根 CA：不存在才生成（RSA 3072，10 年，CA:TRUE + keyCertSign/cRLSign）
        if (-not ((Test-Path $CaCert) -and (Test-Path $CaKey))) {
            Write-Host "生成本地根 CA（CN=Pinyin Tank Battle Local CA，10 年）…"
            & $openssl req -x509 -newkey rsa:3072 -nodes -keyout $CaKey -out $CaCert `
                -days 3650 -subj '/CN=Pinyin Tank Battle Local CA' `
                -addext 'basicConstraints=critical,CA:TRUE' `
                -addext 'keyUsage=critical,keyCertSign,cRLSign' 2>&1 | Out-Null
        }

        # 服务器证书是否需要（重新）签发：缺失 / SAN 与当前 IP 集合不符 / 30 天内到期
        $needIssue = -not ((Test-Path $CertPem) -and (Test-Path $KeyPem) -and (Test-Path $CaCert))
        if (-not $needIssue) {
            $sanText = (& $openssl x509 -in $CertPem -noout -ext subjectAltName 2>&1 | Out-String)
            $certIps = [regex]::Matches($sanText, 'IP Address:([\d.]+)') |
                ForEach-Object { $_.Groups[1].Value } |
                Where-Object { $_ -ne '127.0.0.1' } | Sort-Object -Unique
            if (($certIps -join ',') -ne ($lanIps -join ',')) {
                Write-Host "服务器证书 SAN 与当前局域网 IP 不一致（证书: $($certIps -join ',') / 本机: $($lanIps -join ',')），重新签发…"
                $needIssue = $true
            }
        }
        if (-not $needIssue) {
            # -checkend 2592000：30 天内到期则退出码非 0
            & $openssl x509 -checkend 2592000 -in $CertPem -noout 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) {
                Write-Host "服务器证书将在 30 天内到期，重新签发…"
                $needIssue = $true
            }
        }

        if ($needIssue) {
            if (-not ((Test-Path $CaCert) -and (Test-Path $CaKey))) {
                Write-Warning "根 CA 不可用，无法签发服务器证书。"
            } else {
                # 扩展写进 openssl-ext.cnf（PowerShell 里用不了 bash 的进程替换 <(...)）
                @"
[ ext ]
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = $sanLine
"@ | Set-Content -Path $ExtCnf -Encoding ascii
                Write-Host "签发服务器证书（RSA 2048，790 天，SAN: $sanLine）…"
                $csr = 'build\serve.csr'
                & $openssl req -newkey rsa:2048 -nodes -keyout $KeyPem -out $csr `
                    -subj '/CN=pinyin-game' 2>&1 | Out-Null
                & $openssl x509 -req -in $csr -CA $CaCert -CAkey $CaKey -CAcreateserial `
                    -days 790 -extfile $ExtCnf -extensions ext -out $CertPem 2>&1 | Out-Null
                Remove-Item $csr -Force -ErrorAction SilentlyContinue
                if (-not (Test-Path $CertPem)) {
                    Write-Warning "服务器证书签发失败（见上方 openssl 输出）。"
                }
            }
        }

        # 导出 DER 根证书（给 iPad/Android 安装，serve.py 的 /ca.cer 用）
        if (Test-Path $CaCert) {
            & $openssl x509 -in $CaCert -outform der -out $CaDer 2>&1 | Out-Null
        }
    } finally {
        $ErrorActionPreference = $prevEap
    }
} else {
    Write-Warning "未找到 openssl.exe，无法生成 TLS 证书。"
}

if ((Test-Path $CertPem) -and (Test-Path $KeyPem)) {
    $serveArgs += @('--cert', $CertPem, '--key', $KeyPem)
} else {
    Write-Warning "没有 TLS 证书，服务将只支持 HTTP：本机可玩；平板用局域网 IP 时"
    Write-Warning "Godot 会报'Secure Context'缺失而拒绝启动（Godot 要求 HTTPS）。"
}

# —— 6) 启动服务（Ctrl+C 退出；退出码原样返回给 .bat） ——
Write-Host "启动局域网服务…"
& python @serveArgs
exit $LASTEXITCODE
