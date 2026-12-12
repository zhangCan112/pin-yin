use qrcode::{Color, QrCode};

/// Render a QR code as compact Unicode half-block characters suitable for dark terminals.
/// Light modules (including a 1-module quiet zone) are rendered with foreground blocks (`█`/`▀`/`▄`)
/// and dark modules as background spaces (` `), so standard dark Windows terminals display a
/// scannable black-on-white QR code.
pub fn render_terminal_qr(data: &str, indent: &str) -> Option<String> {
    let code = QrCode::new(data.as_bytes()).ok()?;
    let width = code.width();
    let quiet = 1usize;
    let total = width + quiet * 2;

    let is_light = |x: usize, y: usize| -> bool {
        if x < quiet || y < quiet || x >= width + quiet || y >= width + quiet {
            return true;
        }
        code[(x - quiet, y - quiet)] == Color::Light
    };

    let mut out = String::new();
    let mut y = 0usize;
    while y < total {
        out.push_str(indent);
        for x in 0..total {
            let top_light = is_light(x, y);
            let bottom_light = if y + 1 < total {
                is_light(x, y + 1)
            } else {
                true
            };
            let ch = match (top_light, bottom_light) {
                (true, true) => '█',
                (true, false) => '▀',
                (false, true) => '▄',
                (false, false) => ' ',
            };
            out.push(ch);
        }
        out.push('\n');
        y += 2;
    }
    Some(out)
}

/// Render a crisp, dependency-free inline SVG QR code for web pages (`/connect`, `/setup`).
pub fn render_svg_qr(data: &str, size_px: u32) -> Option<String> {
    let code = QrCode::new(data.as_bytes()).ok()?;
    let width = code.width();
    let quiet = 2usize;
    let total = width + quiet * 2;

    let mut path_data = String::with_capacity(width * width * 4);
    for y in 0..width {
        let mut x = 0usize;
        while x < width {
            if code[(x, y)] == Color::Dark {
                let start = x;
                while x < width && code[(x, y)] == Color::Dark {
                    x += 1;
                }
                let run = x - start;
                path_data.push_str(&format!(
                    "M{},{}h{}v1h-{}z",
                    start + quiet,
                    y + quiet,
                    run,
                    run
                ));
            } else {
                x += 1;
            }
        }
    }

    Some(format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {total} {total}" width="{size_px}" height="{size_px}" shape-rendering="crispEdges" role="img" aria-label="QR Code"><rect width="100%" height="100%" fill="#ffffff"/><path d="{path_data}" fill="#2b1b0e"/></svg>"##
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn renders_terminal_and_svg_qr() {
        let term = render_terminal_qr("http://192.168.1.3:8787/setup", "  ").unwrap();
        assert!(term.contains('█'));
        assert!(term.lines().count() >= 10);

        let svg = render_svg_qr("https://192.168.1.3:8787/", 220).unwrap();
        assert!(svg.starts_with("<svg "));
        assert!(svg.ends_with("</svg>"));
    }
}
