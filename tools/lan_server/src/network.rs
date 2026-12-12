use std::net::{IpAddr, Ipv4Addr, UdpSocket};
use std::process::Command;

#[derive(Debug, Clone)]
pub struct LanInfo {
    /// Best LAN IPv4 for tablets (typically Wi-Fi / Ethernet 192.168.x.x).
    pub primary: Option<String>,
    /// Secondary non-loopback IPv4 addresses (shown as fallback options).
    pub others: Vec<String>,
    /// Sorted unique list of all valid LAN IPv4 addresses for TLS SANs.
    pub all_for_san: Vec<String>,
}

const VIRTUAL_HINTS: &[&str] = &[
    "vethernet",
    "wsl",
    "hyper-v",
    "vmware",
    "virtualbox",
    "vbox",
    "docker",
    "tailscale",
    "zerotier",
    "clash",
    "mihomo",
    "meta",
    "wintun",
    "tun",
    "tap",
    "vpn",
    "radmin",
    "hamachi",
    "loopback",
    "bluetooth",
    "蓝牙",
    "虚拟",
];

fn is_usable_lan_v4(ip: Ipv4Addr) -> bool {
    let octets = ip.octets();
    // Exclude loopback (127.0.0.0/8), unspecified (0.0.0.0), link-local (169.254.0.0/16),
    // multicast/broadcast (>= 224), and benchmark/fake-DNS ranges (198.18.0.0/15).
    if octets[0] == 0 || octets[0] == 127 || octets[0] >= 224 {
        return false;
    }
    if octets[0] == 169 && octets[1] == 254 {
        return false;
    }
    if octets[0] == 198 && (octets[1] == 18 || octets[1] == 19) {
        return false;
    }
    true
}

fn is_virtual_adapter(adapter_header: &str) -> bool {
    let lower = adapter_header.to_ascii_lowercase();
    VIRTUAL_HINTS
        .iter()
        .any(|h| lower.contains(h) || adapter_header.contains(h))
}

fn ip_rank(ip: Ipv4Addr, is_virtual: bool) -> u8 {
    let octets = ip.octets();
    let is_192 = octets[0] == 192 && octets[1] == 168;
    let is_10 = octets[0] == 10;
    let is_172 = octets[0] == 172 && (16..=31).contains(&octets[1]);
    // VirtualBox default host-only subnet 192.168.56.x
    let looks_vbox_subnet = is_192 && octets[2] == 56 && octets[3] == 1;

    if !is_virtual && is_192 && !looks_vbox_subnet {
        0
    } else if !is_virtual && (is_10 || is_172) {
        1
    } else if !is_virtual {
        2
    } else if is_192 && !looks_vbox_subnet {
        3
    } else {
        4
    }
}

fn parse_ipconfig_candidates(raw_bytes: &[u8]) -> Vec<(Ipv4Addr, bool)> {
    // Windows ipconfig labels may be GBK or UTF-8, while "IPv4" and digits are ASCII.
    // Using lossy UTF-8 preserves all ASCII adapter keywords and IPv4 addresses safely.
    let text = String::from_utf8_lossy(raw_bytes);
    let mut results: Vec<(Ipv4Addr, bool)> = Vec::new();
    let mut current_virtual = false;

    for line in text.lines() {
        let trimmed_end = line.trim_end_matches(&['\r', '\n', ' '][..]);
        if !line.starts_with(' ') && !line.starts_with('\t') && trimmed_end.ends_with(':') {
            current_virtual = is_virtual_adapter(trimmed_end);
            continue;
        }
        if !line.contains("IPv4") {
            continue;
        }
        if let Some((_, rhs)) = line.split_once(':') {
            // Strip optional "(Preferred)" / "(首选)" suffix
            let token = rhs
                .trim()
                .split(|c: char| !c.is_ascii_digit() && c != '.')
                .next()
                .unwrap_or("");
            if let Ok(ip) = token.parse::<Ipv4Addr>() {
                if is_usable_lan_v4(ip) && !results.iter().any(|(existing, _)| *existing == ip) {
                    results.push((ip, current_virtual));
                }
            }
        }
    }
    results
}

fn probe_outbound_ipv4() -> Option<Ipv4Addr> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    sock.connect("8.8.8.8:80").ok()?;
    match sock.local_addr().ok()?.ip() {
        IpAddr::V4(v4) if is_usable_lan_v4(v4) => Some(v4),
        _ => None,
    }
}

pub fn discover_lan_ips() -> LanInfo {
    let mut candidates = Command::new("ipconfig")
        .output()
        .ok()
        .map(|out| parse_ipconfig_candidates(&out.stdout))
        .unwrap_or_default();

    // Boost the OS default-route IP if available and not yet present.
    let default_route_ip = probe_outbound_ipv4();
    if let Some(ip) = default_route_ip {
        if !candidates.iter().any(|(c, _)| *c == ip) {
            candidates.push((ip, false));
        }
    }

    // Sort by preference: non-virtual 192.168.* first, with default-route tie-breaker.
    candidates.sort_by_key(|(ip, is_virt)| {
        let rank = ip_rank(*ip, *is_virt);
        let route_bonus = if Some(*ip) == default_route_ip && !*is_virt {
            0u8
        } else {
            1u8
        };
        (rank, route_bonus, *ip)
    });

    let ordered: Vec<String> = candidates.iter().map(|(ip, _)| ip.to_string()).collect();
    let primary = ordered.first().cloned();
    let others = if ordered.len() > 1 {
        ordered[1..].to_vec()
    } else {
        Vec::new()
    };

    let mut all_for_san = ordered;
    all_for_san.sort();
    all_for_san.dedup();

    LanInfo {
        primary,
        others,
        all_for_san,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_ipconfig_and_ranks_physical_before_virtual() {
        let sample = b"\
Ethernet adapter vEthernet (WSL):

   IPv4 Address. . . . . . . . . . . : 172.24.16.1

Wireless LAN adapter Wi-Fi:

   IPv4 Address. . . . . . . . . . . : 192.168.1.25(Preferred)

Ethernet adapter Loopback:

   IPv4 Address. . . . . . . . . . . : 127.0.0.1
";
        let mut cands = parse_ipconfig_candidates(sample);
        assert_eq!(cands.len(), 2);
        cands.sort_by_key(|(ip, is_virt)| (ip_rank(*ip, *is_virt), *ip));
        assert_eq!(cands[0].0, Ipv4Addr::new(192, 168, 1, 25));
        assert!(!cands[0].1);
        assert_eq!(cands[1].0, Ipv4Addr::new(172, 24, 16, 1));
        assert!(cands[1].1);
    }
}
