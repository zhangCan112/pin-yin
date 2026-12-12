use crate::qr;

fn html_escape(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(ch),
        }
    }
    out
}

/// Render `/setup` — tablet first-time trust certificate installation & game entry page.
pub fn render_setup_page(host: &str, tls_enabled: bool) -> String {
    let scheme = if tls_enabled { "https" } else { "http" };
    let game_url = format!("{scheme}://{host}/");
    let safe_url = html_escape(&game_url);

    let qr_block = qr::render_svg_qr(&game_url, 180)
        .map(|svg| {
            format!(
                r#"<div class="qr-box">{svg}<div class="qr-cap">也可以让另一台平板扫码直达游戏</div></div>"#
            )
        })
        .unwrap_or_default();

    format!(
        r##"<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>拼音坦克大战 · 平板首次设置</title>
<style>
 html {{ -webkit-text-size-adjust: 100%; }}
 body {{ font-family: -apple-system, "PingFang SC", "Microsoft YaHei", sans-serif;
        background: #9ad4fb; color: #4a2e14; margin: 0; padding: 1.2rem;
        font-size: 1.2rem; line-height: 1.7; }}
 main {{ max-width: 42rem; margin: 0 auto; }}
 h1 {{ font-size: 1.75rem; text-align: center; margin: .4rem 0 1rem; }}
 .card {{ background: #fffaf0; border: 3px solid #6b4423; border-radius: 1rem;
         padding: 1rem 1.25rem; margin: 1rem 0; box-shadow: 0 4px 0 rgba(107,68,35,.18); }}
 .btn {{ display: block; background: #f5a623; color: #fff; font-size: 1.4rem; font-weight: bold;
        text-align: center; padding: .8em 1em; border-radius: 999px; text-decoration: none;
        border: 3px solid #c97f0c; }}
 .btn.green {{ background: #4caf50; border-color: #2e7d32; }}
 b {{ color: #6b4423; }}
 ol, ul {{ padding-left: 1.4em; margin: .4em 0; }}
 li {{ margin: .35em 0; }}
 .fine {{ font-size: 1rem; color: #6b4423; }}
 a {{ color: #c97f0c; word-break: break-all; }}
 .url {{ font-family: ui-monospace, Consolas, monospace; font-size: 1.05rem;
        background: #f5ebd6; padding: .4rem .7rem; border-radius: .5rem; text-align: center; }}
 .qr-box {{ text-align: center; margin-top: .8rem; }}
 .qr-box svg {{ border: 2px solid #d9c2a3; border-radius: .6rem; padding: 6px; background: #fff; }}
 .qr-cap {{ font-size: .92rem; color: #7a5838; margin-top: .3rem; }}
</style>
</head>
<body>
<main>
  <h1>拼音坦克大战 · 平板首次设置</h1>
  <div class="card">
    <a class="btn" href="/ca.cer">第一步：点这里下载信任证书</a>
    <p class="fine" style="margin:.7rem 0 0;text-align:center;">（只需安装一次，以后打开游戏再也不会弹出安全警告）</p>
  </div>
  <div class="card">
    <p><b>iPad / iPhone 安装方法：</b></p>
    <ol>
      <li>点上面按钮后选「允许」，再打开系统 <b>设置 → 通用 → VPN 与设备管理</b> → 安装「Pinyin Tank Battle Local CA」描述文件</li>
      <li>打开 <b>设置 → 通用 → 关于本机 → 证书信任设置</b> → 打开「Pinyin Tank Battle Local CA」的<b>完全信任</b></li>
    </ol>
    <p><b>Android / 鸿蒙平板安装方法：</b></p>
    <ol>
      <li>打开系统 <b>设置 → 安全 / 隐私 → 加密与凭据 → 安装证书 → CA 证书</b> → 选择刚下载的 <code>pinyin-game-ca.cer</code></li>
    </ol>
  </div>
  <div class="card">
    <p style="margin-top:0;"><b>第二步：证书装好后，点下面按钮开始玩：</b></p>
    <a class="btn green" href="{safe_url}">打开拼音坦克大战</a>
    <p class="url"><a href="{safe_url}">{safe_url}</a></p>
    <p class="fine" style="margin-bottom:0;">小技巧：在 Safari / Chrome 菜单里选「添加到主屏幕」，以后像 App 一样横屏全屏玩！</p>
    {qr_block}
  </div>
  <div class="card fine">
    不想装证书也能直接玩：直接点上方「打开拼音坦克大战」，看到安全提示时点 <b>高级 / 显示详细信息 → 继续访问</b>。
  </div>
</main>
</body>
</html>
"##
    )
}

/// Render `/connect` — PC-side helper page showing crisp SVG QR codes for tablets.
pub fn render_connect_page(
    all_ips: &[String],
    selected_ip: Option<&str>,
    port: u16,
    tls_enabled: bool,
) -> String {
    let scheme = if tls_enabled { "https" } else { "http" };
    let active_ip = selected_ip
        .filter(|ip| all_ips.iter().any(|cand| cand == ip))
        .or_else(|| all_ips.first().map(|s| s.as_str()));

    let ip_pills = if all_ips.len() > 1 {
        let mut pills = String::from(r#"<div class="ip-bar"><span>当前选用局域网 IP（如果平板连不上，点这里切换网卡）：</span>"#);
        for ip in all_ips {
            let safe_ip = html_escape(ip);
            let active_cls = if Some(ip.as_str()) == active_ip {
                " pill-active"
            } else {
                ""
            };
            pills.push_str(&format!(
                r#"<a class="pill{active_cls}" href="/connect?ip={safe_ip}">{safe_ip}</a>"#
            ));
        }
        pills.push_str("</div>");
        pills
    } else {
        String::new()
    };

    let qr_section = match active_ip {
        Some(ip) => {
            let setup_url = format!("http://{ip}:{port}/setup");
            let game_url = format!("{scheme}://{ip}:{port}/");
            let setup_svg = qr::render_svg_qr(&setup_url, 220).unwrap_or_default();
            let game_svg = qr::render_svg_qr(&game_url, 220).unwrap_or_default();
            let safe_setup = html_escape(&setup_url);
            let safe_game = html_escape(&game_url);

            format!(
                r##"{ip_pills}
  <div class="grid">
    <div class="card qr-card">
      <div class="badge">首次用平板</div>
      <h2>扫码安装证书（仅一次）</h2>
      <div class="svg-wrap">{setup_svg}</div>
      <div class="url">{safe_setup}</div>
      <p class="fine">平板打开相机扫这个码，按页面提示装一次证书，之后直接无警告畅玩。</p>
    </div>
    <div class="card qr-card">
      <div class="badge green">已装过证书</div>
      <h2>扫码直接玩游戏</h2>
      <div class="svg-wrap">{game_svg}</div>
      <div class="url">{safe_game}</div>
      <p class="fine">电脑和平板连在同一个 Wi-Fi 下即可；建议在平板浏览器「添加到主屏幕」。</p>
    </div>
  </div>"##
            )
        }
        None => String::from(
            r#"<div class="card"><p>未检测到可用的局域网 IPv4 地址。请确认电脑已连接 Wi-Fi 或网线后刷新本页。</p></div>"#,
        ),
    };

    format!(
        r##"<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>拼音坦克大战 · 平板扫码连接</title>
<style>
 body {{ font-family: -apple-system, "PingFang SC", "Microsoft YaHei", sans-serif;
        background: #9ad4fb; color: #4a2e14; margin: 0; padding: 1.5rem; line-height: 1.6; }}
 main {{ max-width: 56rem; margin: 0 auto; }}
 h1 {{ text-align: center; margin: .2rem 0 1.2rem; font-size: 2rem; }}
 h2 {{ margin: .5rem 0 .8rem; font-size: 1.3rem; }}
 .card {{ background: #fffaf0; border: 3px solid #6b4423; border-radius: 1rem;
         padding: 1.2rem 1.4rem; margin: 1rem 0; box-shadow: 0 4px 0 rgba(107,68,35,.18); }}
 .top-bar {{ display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 1rem; }}
 .btn {{ display: inline-block; background: #4caf50; color: #fff; font-size: 1.25rem; font-weight: bold;
        padding: .75rem 1.6rem; border-radius: 999px; text-decoration: none; border: 3px solid #2e7d32; }}
 .grid {{ display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 1.2rem; }}
 .qr-card {{ text-align: center; margin: 0; }}
 .svg-wrap {{ display: inline-block; background: #fff; padding: 10px; border-radius: .75rem;
             border: 2px solid #d9c2a3; }}
 .url {{ font-family: ui-monospace, Consolas, monospace; font-size: 1rem; margin: .8rem 0 .4rem;
        background: #f5ebd6; padding: .45rem .7rem; border-radius: .5rem; word-break: break-all; }}
 .badge {{ display: inline-block; background: #f5a623; color: #fff; font-weight: bold;
          font-size: .9rem; padding: .2rem .8rem; border-radius: 999px; }}
 .badge.green {{ background: #4caf50; }}
 .fine {{ font-size: .95rem; color: #6b4423; margin-bottom: 0; }}
 .ip-bar {{ background: #fffaf0; border: 2px solid #6b4423; border-radius: .8rem;
           padding: .8rem 1rem; margin-bottom: 1rem; display: flex; flex-wrap: wrap;
           align-items: center; gap: .5rem; }}
 .pill {{ display: inline-block; padding: .25rem .75rem; border-radius: 999px;
         border: 2px solid #c97f0c; color: #6b4423; text-decoration: none; font-family: monospace; }}
 .pill-active {{ background: #f5a623; color: #fff; font-weight: bold; }}
</style>
</head>
<body>
<main>
  <h1>拼音坦克大战 · 连接助手</h1>
  <div class="card top-bar">
    <div>
      <strong>想在这台电脑上直接玩？</strong>
      <div class="fine">点击右侧按钮即可进入游戏（保持黑窗口不要关闭）</div>
    </div>
    <a class="btn" href="/">在当前电脑开始玩</a>
  </div>
  {qr_section}
</main>
</body>
</html>
"##
    )
}
