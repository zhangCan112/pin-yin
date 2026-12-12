use rcgen::{
    BasicConstraints, CertificateParams, DistinguishedName, DnType, ExtendedKeyUsagePurpose, IsCa,
    KeyPair, KeyUsagePurpose, SanType, PKCS_ECDSA_P256_SHA256,
};
use rustls::pki_types::CertificateDer;
use rustls::ServerConfig;
use serde::{Deserialize, Serialize};
use std::collections::hash_map::DefaultHasher;
use std::fs::{self, File};
use std::hash::{Hash, Hasher};
use std::io::BufReader;
use std::net::IpAddr;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use time::{Duration, OffsetDateTime};

const CA_VALID_DAYS: i64 = 3650; // 10 years
const LEAF_VALID_DAYS: i64 = 390; // Safe under Apple's 825-day & 398-day limits
const RENEW_BEFORE_SECS: i64 = 30 * 86_400; // Reissue within 30 days of expiry

#[derive(Debug, Clone)]
pub struct CertPaths {
    #[allow(dead_code)]
    pub ca_cert_pem: PathBuf,
    #[allow(dead_code)]
    pub ca_cert_der: PathBuf,
    pub server_cert_pem: PathBuf,
    pub server_key_pem: PathBuf,
}

#[derive(Debug, Serialize, Deserialize)]
struct ServeMeta {
    lan_ips: Vec<String>,
    not_after_unix: i64,
    ca_fingerprint: String,
}

fn simple_fingerprint(bytes: &[u8]) -> String {
    let mut h = DefaultHasher::new();
    bytes.hash(&mut h);
    format!("{:016x}-{}", h.finish(), bytes.len())
}

fn ensure_der_from_pem(pem_path: &Path, der_path: &Path) -> Result<(), String> {
    let f = File::open(pem_path).map_err(|e| format!("无法读取根证书 {}: {e}", pem_path.display()))?;
    let mut reader = BufReader::new(f);
    let certs: Vec<CertificateDer<'static>> = rustls_pemfile::certs(&mut reader)
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("解析根证书 PEM 失败: {e}"))?;
    let first = certs
        .first()
        .ok_or_else(|| "根证书 PEM 为空".to_string())?;
    fs::write(der_path, first.as_ref())
        .map_err(|e| format!("写入 DER 根证书 {} 失败: {e}", der_path.display()))?;
    Ok(())
}

/// Generate or load the Local Root CA + SAN-bound server leaf certificate into `data_dir`.
/// Root CA is generated once (10 years) so tablets only install it once.
/// Server leaf cert is reissued automatically if missing, SAN IPs changed, or expiring within 30 days.
pub fn ensure_certs(data_dir: &Path, lan_ips: &[String]) -> Result<CertPaths, String> {
    fs::create_dir_all(data_dir)
        .map_err(|e| format!("无法创建运行数据目录 {}: {e}", data_dir.display()))?;

    let ca_cert_pem = data_dir.join("ca-cert.pem");
    let ca_key_pem = data_dir.join("ca-key.pem");
    let ca_cert_der = data_dir.join("ca-cert.cer");
    let server_cert_pem = data_dir.join("serve-cert.pem");
    let server_key_pem = data_dir.join("serve-key.pem");
    let meta_path = data_dir.join("serve-meta.json");

    // 1) Root CA: create only if absent
    if !(ca_cert_pem.is_file() && ca_key_pem.is_file()) {
        println!("首次运行：正在生成本地根 CA 证书（有效期 10 年，平板只需安装一次）…");
        let ca_key = KeyPair::generate_for(&PKCS_ECDSA_P256_SHA256)
            .map_err(|e| format!("生成 CA 私钥失败: {e}"))?;

        let now = OffsetDateTime::now_utc();
        let mut ca_params = CertificateParams::default();
        let mut dn = DistinguishedName::new();
        dn.push(DnType::CommonName, "Pinyin Tank Battle Local CA");
        dn.push(DnType::OrganizationName, "Pinyin Tank Battle");
        ca_params.distinguished_name = dn;
        ca_params.is_ca = IsCa::Ca(BasicConstraints::Unconstrained);
        ca_params.key_usages = vec![KeyUsagePurpose::KeyCertSign, KeyUsagePurpose::CrlSign];
        ca_params.not_before = now - Duration::days(1);
        ca_params.not_after = now + Duration::days(CA_VALID_DAYS);

        let ca_cert = ca_params
            .self_signed(&ca_key)
            .map_err(|e| format!("签发根 CA 失败: {e}"))?;

        fs::write(&ca_cert_pem, ca_cert.pem())
            .map_err(|e| format!("写入 ca-cert.pem 失败: {e}"))?;
        fs::write(&ca_key_pem, ca_key.serialize_pem())
            .map_err(|e| format!("写入 ca-key.pem 失败: {e}"))?;
        fs::write(&ca_cert_der, ca_cert.der().as_ref())
            .map_err(|e| format!("写入 ca-cert.cer 失败: {e}"))?;
    } else if !ca_cert_der.is_file() {
        ensure_der_from_pem(&ca_cert_pem, &ca_cert_der)?;
    }

    let ca_pem_str =
        fs::read_to_string(&ca_cert_pem).map_err(|e| format!("读取 ca-cert.pem 失败: {e}"))?;
    let ca_fingerprint = simple_fingerprint(ca_pem_str.as_bytes());

    let mut sorted_ips: Vec<String> = lan_ips.to_vec();
    sorted_ips.sort();
    sorted_ips.dedup();

    // 2) Decide whether leaf cert needs (re)issuance
    let now_unix = OffsetDateTime::now_utc().unix_timestamp();
    let mut need_issue = !(server_cert_pem.is_file() && server_key_pem.is_file());
    if !need_issue {
        match fs::read_to_string(&meta_path)
            .ok()
            .and_then(|s| serde_json::from_str::<ServeMeta>(&s).ok())
        {
            Some(meta) => {
                if meta.ca_fingerprint != ca_fingerprint {
                    println!("检测到根 CA 已更新，重新签发服务器证书…");
                    need_issue = true;
                } else if meta.lan_ips != sorted_ips {
                    println!(
                        "检测到局域网 IP 变化（旧: {} / 新: {}），自动重新签发服务器证书…",
                        if meta.lan_ips.is_empty() {
                            "无".to_string()
                        } else {
                            meta.lan_ips.join(", ")
                        },
                        if sorted_ips.is_empty() {
                            "无".to_string()
                        } else {
                            sorted_ips.join(", ")
                        }
                    );
                    need_issue = true;
                } else if meta.not_after_unix <= now_unix + RENEW_BEFORE_SECS {
                    println!("服务器证书将在 30 天内到期，自动续签…");
                    need_issue = true;
                }
            }
            None => {
                need_issue = true;
            }
        }
    }

    // 3) Issue server leaf cert signed by the existing Root CA
    if need_issue {
        let ca_key_str =
            fs::read_to_string(&ca_key_pem).map_err(|e| format!("读取 ca-key.pem 失败: {e}"))?;
        let ca_key =
            KeyPair::from_pem(&ca_key_str).map_err(|e| format!("解析 CA 私钥失败: {e}"))?;
        let ca_params = CertificateParams::from_ca_cert_pem(&ca_pem_str)
            .map_err(|e| format!("解析 CA 证书参数失败: {e}"))?;
        let ca_cert = ca_params
            .self_signed(&ca_key)
            .map_err(|e| format!("重建 CA 签名句柄失败: {e}"))?;

        let leaf_key = KeyPair::generate_for(&PKCS_ECDSA_P256_SHA256)
            .map_err(|e| format!("生成服务器私钥失败: {e}"))?;

        let now = OffsetDateTime::now_utc();
        let not_after = now + Duration::days(LEAF_VALID_DAYS);

        let mut leaf_params = CertificateParams::default();
        let mut dn = DistinguishedName::new();
        dn.push(DnType::CommonName, "pinyin-game");
        leaf_params.distinguished_name = dn;
        leaf_params.is_ca = IsCa::NoCa;
        leaf_params.key_usages = vec![
            KeyUsagePurpose::DigitalSignature,
            KeyUsagePurpose::KeyEncipherment,
        ];
        leaf_params.extended_key_usages = vec![ExtendedKeyUsagePurpose::ServerAuth];
        leaf_params.not_before = now - Duration::days(1);
        leaf_params.not_after = not_after;

        let mut sans = vec![
            SanType::DnsName("localhost".try_into().map_err(|e| format!("{e}"))?),
            SanType::IpAddress(IpAddr::V4(std::net::Ipv4Addr::LOCALHOST)),
        ];
        for ip_str in &sorted_ips {
            if let Ok(ip) = ip_str.parse::<IpAddr>() {
                sans.push(SanType::IpAddress(ip));
            }
        }
        leaf_params.subject_alt_names = sans;

        let leaf_cert = leaf_params
            .signed_by(&leaf_key, &ca_cert, &ca_key)
            .map_err(|e| format!("签发服务器证书失败: {e}"))?;

        fs::write(&server_cert_pem, leaf_cert.pem())
            .map_err(|e| format!("写入 serve-cert.pem 失败: {e}"))?;
        fs::write(&server_key_pem, leaf_key.serialize_pem())
            .map_err(|e| format!("写入 serve-key.pem 失败: {e}"))?;

        let meta = ServeMeta {
            lan_ips: sorted_ips.clone(),
            not_after_unix: not_after.unix_timestamp(),
            ca_fingerprint,
        };
        let meta_json =
            serde_json::to_string_pretty(&meta).map_err(|e| format!("序列化证书元数据失败: {e}"))?;
        fs::write(&meta_path, meta_json).map_err(|e| format!("写入 serve-meta.json 失败: {e}"))?;

        println!(
            "服务器 HTTPS 证书已就绪（有效期 {} 天，绑定 IP: {}）",
            LEAF_VALID_DAYS,
            if sorted_ips.is_empty() {
                "127.0.0.1".to_string()
            } else {
                sorted_ips.join(", ")
            }
        );
    }

    Ok(CertPaths {
        ca_cert_pem,
        ca_cert_der,
        server_cert_pem,
        server_key_pem,
    })
}

pub fn load_rustls_config(cert_path: &Path, key_path: &Path) -> Result<Arc<ServerConfig>, String> {
    let cert_file =
        File::open(cert_path).map_err(|e| format!("打开证书 {} 失败: {e}", cert_path.display()))?;
    let mut cert_reader = BufReader::new(cert_file);
    let certs: Vec<CertificateDer<'static>> = rustls_pemfile::certs(&mut cert_reader)
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("解析服务器证书失败: {e}"))?;
    if certs.is_empty() {
        return Err("服务器证书链为空".to_string());
    }

    let key_file =
        File::open(key_path).map_err(|e| format!("打开私钥 {} 失败: {e}", key_path.display()))?;
    let mut key_reader = BufReader::new(key_file);
    let key = rustls_pemfile::private_key(&mut key_reader)
        .map_err(|e| format!("解析服务器私钥失败: {e}"))?
        .ok_or_else(|| "服务器私钥文件中未找到有效私钥".to_string())?;

    #[allow(deprecated)]
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let config = ServerConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .map_err(|e| format!("配置 TLS 协议版本失败: {e}"))?
        .with_no_client_auth()
        .with_single_cert(certs, key)
        .map_err(|e| format!("加载服务器 TLS 证书失败: {e}"))?;

    Ok(Arc::new(config))
}

#[cfg(test)]
mod tests {
    use super::*;
    use rustls::pki_types::ServerName;
    use rustls::{ClientConfig, ClientConnection, RootCertStore, ServerConnection};
    use std::io::{Read, Write};

    fn complete_handshake(client: &mut ClientConnection, server: &mut ServerConnection) {
        let mut buf = Vec::new();
        for _ in 0..16 {
            buf.clear();
            while client.wants_write() {
                client.write_tls(&mut buf).unwrap();
            }
            if !buf.is_empty() {
                let mut slice = &buf[..];
                server.read_tls(&mut slice).unwrap();
                server.process_new_packets().unwrap();
            }

            buf.clear();
            while server.wants_write() {
                server.write_tls(&mut buf).unwrap();
            }
            if !buf.is_empty() {
                let mut slice = &buf[..];
                client.read_tls(&mut slice).unwrap();
                client.process_new_packets().unwrap();
            }

            if !client.is_handshaking() && !server.is_handshaking() {
                return;
            }
        }
        panic!("TLS handshake did not complete");
    }

    #[test]
    fn root_ca_persists_across_ip_change_and_verifies_tls_handshake() {
        let dir = std::env::temp_dir().join(format!(
            "pinyin_server_cert_test_{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);

        // 1. Initial issue on 192.168.1.10
        let paths1 = ensure_certs(&dir, &["192.168.1.10".to_string()]).unwrap();
        let original_ca_pem = fs::read_to_string(&paths1.ca_cert_pem).unwrap();
        assert!(paths1.ca_cert_der.is_file());

        // 2. IP changes to 192.168.1.25 -> Root CA MUST stay identical, leaf cert reissued
        let paths2 = ensure_certs(&dir, &["192.168.1.25".to_string()]).unwrap();
        let after_ca_pem = fs::read_to_string(&paths2.ca_cert_pem).unwrap();
        assert_eq!(original_ca_pem, after_ca_pem);

        // 3. Verify real rustls client trusting ONLY original_ca_pem accepts leaf cert for 192.168.1.25
        let server_cfg = load_rustls_config(&paths2.server_cert_pem, &paths2.server_key_pem).unwrap();
        let mut roots = RootCertStore::empty();
        let mut ca_reader = BufReader::new(original_ca_pem.as_bytes());
        for cert in rustls_pemfile::certs(&mut ca_reader) {
            roots.add(cert.unwrap()).unwrap();
        }
        #[allow(deprecated)]
    let provider = Arc::new(rustls::crypto::ring::default_provider());
        let client_cfg = Arc::new(
            ClientConfig::builder_with_provider(provider)
                .with_safe_default_protocol_versions()
                .unwrap()
                .with_root_certificates(roots)
                .with_no_client_auth(),
        );

        let server_name = ServerName::try_from("192.168.1.25").unwrap();
        let mut client = ClientConnection::new(client_cfg, server_name).unwrap();
        let mut server = ServerConnection::new(server_cfg).unwrap();
        complete_handshake(&mut client, &mut server);

        // Exchange an application byte
        client.writer().write_all(b"ping").unwrap();
        let mut wire = Vec::new();
        client.write_tls(&mut wire).unwrap();
        server.read_tls(&mut &wire[..]).unwrap();
        server.process_new_packets().unwrap();
        let mut received = [0u8; 4];
        server.reader().read_exact(&mut received).unwrap();
        assert_eq!(&received, b"ping");

        let _ = fs::remove_dir_all(&dir);
    }
}
