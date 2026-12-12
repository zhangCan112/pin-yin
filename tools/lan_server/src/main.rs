mod certs;
mod firewall;
mod gzip_cache;
mod network;
mod pages;
mod qr;
mod server;

use crate::gzip_cache::GzipMaintainer;
use crate::network::LanInfo;
use crate::server::{PortStatus, ServerState};
use std::env;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

const DEFAULT_PORT: u16 = 8787;
const DEFAULT_BIND: &str = "0.0.0.0";

#[cfg(windows)]
extern "system" {
    fn SetConsoleOutputCP(wCodePageID: u32) -> i32;
    fn SetConsoleCP(wCodePageID: u32) -> i32;
}

fn init_utf8_console() {
    #[cfg(windows)]
    unsafe {
        SetConsoleOutputCP(65001);
        SetConsoleCP(65001);
    }
}

struct CliArgs {
    port: u16,
    bind: String,
    web_dir: Option<PathBuf>,
    data_dir: Option<PathBuf>,
    open_browser: bool,
    enable_gzip: bool,
    enable_tls: bool,
    skip_firewall: bool,
    precompress_only: bool,
    access_log: Option<PathBuf>,
}

fn print_help() {
    println!(
        "\
拼音坦克大战 · 零依赖局域网服务

用法:
  pinyin-server.exe [选项]

选项:
  --port <端口>       监听端口（默认 8787）
  --bind <地址>       绑定网卡地址（默认 0.0.0.0）
  --web-dir <目录>    指定 Web 静态资源目录（默认自动查找同级/上级 web 目录）
  --data-dir <目录>   指定证书与日志目录（默认自动放在 runtime 目录）
  --no-open           启动后不自动打开本机浏览器
  --no-gzip           跳过 .gz 预压缩与后台自愈
  --no-tls            禁用 HTTPS（仅本机调试用；平板访问需要 HTTPS）
  --skip-firewall     跳过 Windows 防火墙规则检查
  --precompress-only  仅执行 .gz 预压缩后退出（打包脚本用）
  --log <文件>        将 HTTP 访问日志写入指定文件
  -h, --help          显示本帮助
"
    );
}

fn parse_args() -> Result<Option<CliArgs>, String> {
    let mut cfg = CliArgs {
        port: DEFAULT_PORT,
        bind: DEFAULT_BIND.to_string(),
        web_dir: None,
        data_dir: None,
        open_browser: true,
        enable_gzip: true,
        enable_tls: true,
        skip_firewall: false,
        precompress_only: false,
        access_log: None,
    };

    let args: Vec<String> = env::args().skip(1).collect();
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "-h" | "--help" => {
                print_help();
                return Ok(None);
            }
            "--port" => {
                i += 1;
                let val = args.get(i).ok_or("--port 需要指定端口号")?;
                cfg.port = val
                    .parse::<u16>()
                    .map_err(|_| format!("无效端口号: {val}"))?;
            }
            "--bind" => {
                i += 1;
                cfg.bind = args.get(i).ok_or("--bind 需要指定地址")?.clone();
            }
            "--web-dir" => {
                i += 1;
                cfg.web_dir = Some(PathBuf::from(args.get(i).ok_or("--web-dir 需要指定目录")?));
            }
            "--data-dir" => {
                i += 1;
                cfg.data_dir = Some(PathBuf::from(
                    args.get(i).ok_or("--data-dir 需要指定目录")?,
                ));
            }
            "--open" => cfg.open_browser = true,
            "--no-open" => cfg.open_browser = false,
            "--no-gzip" => cfg.enable_gzip = false,
            "--no-tls" => cfg.enable_tls = false,
            "--skip-firewall" => cfg.skip_firewall = true,
            "--precompress-only" => cfg.precompress_only = true,
            "--log" => {
                i += 1;
                cfg.access_log = Some(PathBuf::from(args.get(i).ok_or("--log 需要指定文件路径")?));
            }
            other => {
                return Err(format!("未知参数: {other}（使用 --help 查看用法）"));
            }
        }
        i += 1;
    }

    Ok(Some(cfg))
}

/// Locate the base directory containing `web/index.html`.
/// Supports:
///   1) Release bundle layout: `<root>/bin/pinyin-server.exe` + `<root>/web/index.html`
///   2) Flat layout: `<root>/pinyin-server.exe` + `<root>/web/index.html`
///   3) Dev repo layout: `<repo>/build/web/index.html`
fn discover_paths(
    web_override: Option<PathBuf>,
    data_override: Option<PathBuf>,
) -> (PathBuf, PathBuf) {
    let exe_dir = env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
        .unwrap_or_else(|| env::current_dir().unwrap_or_else(|_| PathBuf::from(".")));
    let parent_dir = exe_dir.parent().map(|d| d.to_path_buf());

    let (default_root, default_web) = if let Some(ref p) = parent_dir {
        if p.join("web").join("index.html").is_file() {
            (p.clone(), p.join("web"))
        } else if exe_dir.join("web").join("index.html").is_file() {
            (exe_dir.clone(), exe_dir.join("web"))
        } else if let Ok(cwd) = env::current_dir() {
            if cwd.join("web").join("index.html").is_file() {
                (cwd.clone(), cwd.join("web"))
            } else if cwd.join("build").join("web").join("index.html").is_file() {
                (cwd.clone(), cwd.join("build").join("web"))
            } else {
                (p.clone(), p.join("web"))
            }
        } else {
            (p.clone(), p.join("web"))
        }
    } else {
        (exe_dir.clone(), exe_dir.join("web"))
    };

    let web_dir = web_override.unwrap_or(default_web);
    let data_dir = data_override.unwrap_or_else(|| default_root.join("runtime"));
    (web_dir, data_dir)
}

fn open_in_browser(url: &str) {
    #[cfg(windows)]
    {
        let _ = Command::new("cmd").args(["/C", "start", "", url]).spawn();
    }
    #[cfg(not(windows))]
    {
        let _ = Command::new("xdg-open").arg(url).spawn();
    }
}

fn print_banner(port: u16, web_dir: &Path, lan: &LanInfo, tls: bool, already_running: bool) {
    let scheme = if tls { "https" } else { "http" };
    let local_url = format!("http://127.0.0.1:{port}/");
    let connect_url = format!("http://127.0.0.1:{port}/connect");

    println!();
    println!("============================================================");
    if already_running {
        println!("        拼音坦克大战 · 服务已在运行（无需重复启动）");
    } else {
        println!("             拼音坦克大战 · 局域网服务已启动");
    }
    println!("============================================================");
    println!();
    println!("  [电脑本机游玩]  {local_url}");
    println!("  [扫码连接页面]  {connect_url}");

    if let Some(ip) = &lan.primary {
        let game_url = format!("{scheme}://{ip}:{port}/");
        let setup_url = format!("http://{ip}:{port}/setup");
        println!();
        println!("  ★ [平板游玩地址]  {game_url}");
        if tls {
            println!("  ★ [平板首次设置]  {setup_url}");
            println!("    （平板首次打开需安装一次信任证书，也可点「高级 → 继续访问」）");
            if let Some(qr_text) = qr::render_terminal_qr(&setup_url, "    ") {
                println!();
                println!("  ▼ 用平板相机扫一扫（打开首次设置与游戏入口）：");
                print!("{qr_text}");
            }
        } else {
            println!("    注意：未启用 HTTPS，平板用局域网 IP 可能无法启动游戏。");
        }
    } else {
        println!();
        println!("  提示：未检测到局域网 Wi-Fi IP，当前仅限本机游玩。");
    }

    if !lan.others.is_empty() {
        println!();
        println!("  其他备用网卡地址（如果上面地址平板连不上，可改试这些）：");
        for ip in &lan.others {
            println!("    {scheme}://{ip}:{port}/    （设置页 http://{ip}:{port}/setup）");
        }
    }

    println!();
    println!("  游戏目录: {}", web_dir.display());
    if !already_running {
        println!("  保持本窗口打开；按 Ctrl+C 或关闭窗口即可停止服务");
    }
    println!("============================================================");
    println!();
}

fn print_port_occupied(port: u16) {
    println!();
    println!("错误：端口 {port} 已被电脑上的其他程序占用，无法启动。");
    println!("解决方法：");
    println!("  1. 查看占用程序：管理员打开 PowerShell 运行  netstat -ano | findstr :{port}");
    println!("  2. 或者换一个端口启动：在命令行运行  启动游戏.bat --port 8788");
    println!();
}

fn main() -> ExitCode {
    init_utf8_console();

    let cfg = match parse_args() {
        Ok(Some(c)) => c,
        Ok(None) => return ExitCode::SUCCESS,
        Err(msg) => {
            eprintln!("参数错误: {msg}");
            return ExitCode::from(1);
        }
    };

    let (web_dir, data_dir) = discover_paths(cfg.web_dir, cfg.data_dir);
    let index_html = web_dir.join("index.html");
    if !index_html.is_file() {
        eprintln!("错误：找不到游戏文件 {}", index_html.display());
        eprintln!("请确认完整解压了整个压缩包（不要只把启动脚本单独拖出来运行）。");
        return ExitCode::from(1);
    }

    if cfg.precompress_only {
        gzip_cache::build_gzip_files(&web_dir, true);
        return ExitCode::SUCCESS;
    }

    let lan = network::discover_lan_ips();

    // 1) Port pre-check
    match server::check_port_ahead(cfg.port) {
        PortStatus::OwnService => {
            print_banner(cfg.port, &web_dir, &lan, cfg.enable_tls, true);
            if cfg.open_browser {
                open_in_browser(&format!("http://127.0.0.1:{}/", cfg.port));
            }
            return ExitCode::SUCCESS;
        }
        PortStatus::OccupiedByOther => {
            print_port_occupied(cfg.port);
            return ExitCode::from(2);
        }
        PortStatus::Free => {}
    }

    // 2) Windows Defender Firewall rule
    firewall::ensure_firewall_rule(cfg.port, cfg.skip_firewall);

    // 3) TLS certs (built-in pure-Rust CA + leaf cert, no OpenSSL needed!)
    let tls_config = if cfg.enable_tls {
        match certs::ensure_certs(&data_dir, &lan.all_for_san) {
            Ok(paths) => match certs::load_rustls_config(&paths.server_cert_pem, &paths.server_key_pem) {
                Ok(rc) => Some(rc),
                Err(err) => {
                    eprintln!("警告：加载 HTTPS 证书失败（{err}），将回退到纯 HTTP（平板可能无法启动）");
                    None
                }
            },
            Err(err) => {
                eprintln!("警告：生成 HTTPS 证书失败（{err}），将回退到纯 HTTP（平板可能无法启动）");
                None
            }
        }
    } else {
        None
    };

    // 4) Pre-compressed .gz files
    gzip_cache::build_gzip_files(&web_dir, cfg.enable_gzip);

    let tls_enabled = tls_config.is_some();
    let state = Arc::new(ServerState {
        web_dir: web_dir.clone(),
        data_dir,
        port: cfg.port,
        tls_config,
        gzip_maintainer: GzipMaintainer::new(cfg.enable_gzip),
        access_log: cfg.access_log,
        log_lock: Mutex::new(()),
    });

    let shutdown = Arc::new(AtomicBool::new(false));
    {
        let flag = shutdown.clone();
        let _ = ctrlc::set_handler(move || {
            flag.store(true, Ordering::SeqCst);
        });
    }

    // Bind first so we never print "started" or open the browser if binding fails
    let listener = match server::bind_listener(&cfg.bind, cfg.port) {
        Ok(l) => l,
        Err(err) => {
            if server::probe_own_service(cfg.port) {
                print_banner(cfg.port, &web_dir, &lan, tls_enabled, true);
                if cfg.open_browser {
                    open_in_browser(&format!("http://127.0.0.1:{}/", cfg.port));
                }
                return ExitCode::SUCCESS;
            }
            eprintln!("绑定 {}:{} 失败：{}", cfg.bind, cfg.port, err);
            print_port_occupied(cfg.port);
            return ExitCode::from(2);
        }
    };

    print_banner(cfg.port, &web_dir, &lan, tls_enabled, false);
    if cfg.open_browser {
        open_in_browser(&format!("http://127.0.0.1:{}/", cfg.port));
    }

    server::serve_listener(listener, state, shutdown);
    println!();
    println!("已停止服务，再见！");
    ExitCode::SUCCESS
}
