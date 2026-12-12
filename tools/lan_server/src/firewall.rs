use std::process::{Command, Stdio};

fn rule_name_for(port: u16) -> String {
    format!("Pinyin Tank Battle (TCP {port})")
}

fn rule_exists(rule_name: &str) -> bool {
    Command::new("netsh")
        .args([
            "advfirewall",
            "firewall",
            "show",
            "rule",
            &format!("name={rule_name}"),
        ])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn is_elevated() -> bool {
    Command::new("net")
        .arg("session")
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

/// Ensure Windows Defender Firewall allows inbound TCP on `port` so tablets on the LAN can connect.
/// Non-fatal on failure: local PC playback always works even if the user declines UAC.
pub fn ensure_firewall_rule(port: u16, skip: bool) {
    if skip || !cfg!(windows) {
        return;
    }

    let rule_name = rule_name_for(port);
    if rule_exists(&rule_name) {
        println!("防火墙规则已就绪：{rule_name}（跳过创建）");
        return;
    }

    if is_elevated() {
        let _ = Command::new("netsh")
            .args([
                "advfirewall",
                "firewall",
                "add",
                "rule",
                &format!("name={rule_name}"),
                "dir=in",
                "action=allow",
                "protocol=TCP",
                &format!("localport={port}"),
                "profile=any",
            ])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
    } else {
        println!(
            "首次启动需要放行 Windows 防火墙端口 {port}，方便平板连接，即将弹出管理员确认框…"
        );
        println!("（点「否」也能继续，本机仍可玩，但平板可能连不上）");
        let ps_cmd = format!(
            "Start-Process -FilePath 'netsh.exe' -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList 'advfirewall','firewall','add','rule','name=\"{rule_name}\"','dir=in','action=allow','protocol=TCP','localport={port}','profile=any'"
        );
        let _ = Command::new("powershell")
            .args([
                "-NoProfile",
                "-ExecutionPolicy",
                "Bypass",
                "-Command",
                &ps_cmd,
            ])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
    }

    if rule_exists(&rule_name) {
        println!("防火墙规则已创建：{rule_name}（入站 TCP {port}，所有网络均允许）");
    } else {
        println!();
        println!("⚠ 警告：未能自动创建防火墙规则，平板可能无法连接（本机游玩不受影响）。");
        println!("  如需让平板连接，请以管理员身份打开 PowerShell 运行以下命令：");
        println!(
            "  netsh advfirewall firewall add rule name=\"{rule_name}\" dir=in action=allow protocol=TCP localport={port} profile=any"
        );
        println!();
    }
}
