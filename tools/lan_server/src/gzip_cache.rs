use flate2::write::GzEncoder;
use flate2::Compression;
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{self, BufReader, BufWriter};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::SystemTime;

const GZIP_NAMES: &[&str] = &["index.html", "index.js", "index.wasm"];
const GZIP_SUFFIX: &str = ".worklet.js";
const PCK_NAME: &str = "index.pck";
const PCK_MIN_SAVE: f64 = 0.10;

pub fn in_gzip_set(path: &Path) -> bool {
    let Some(name) = path.file_name().and_then(|s| s.to_str()) else {
        return false;
    };
    GZIP_NAMES.contains(&name) || name == PCK_NAME || name.ends_with(GZIP_SUFFIX)
}

fn min_save_ratio_for(path: &Path) -> f64 {
    match path.file_name().and_then(|s| s.to_str()) {
        Some(PCK_NAME) => PCK_MIN_SAVE,
        _ => 0.0,
    }
}

fn human_bytes(n: u64) -> String {
    if n >= 1024 * 1024 {
        format!("{:.2} MB", n as f64 / (1024.0 * 1024.0))
    } else if n >= 1024 {
        format!("{:.1} KB", n as f64 / 1024.0)
    } else {
        format!("{n} B")
    }
}

pub fn gz_path_for(src: &Path) -> PathBuf {
    let mut os = src.as_os_str().to_os_string();
    os.push(".gz");
    PathBuf::from(os)
}

pub fn is_gz_fresh(src: &Path, gz: &Path) -> bool {
    let (Ok(src_meta), Ok(gz_meta)) = (fs::metadata(src), fs::metadata(gz)) else {
        return false;
    };
    let (Ok(src_m), Ok(gz_m)) = (src_meta.modified(), gz_meta.modified()) else {
        return false;
    };
    gz_m >= src_m
}

pub fn gzip_file(src: &Path, min_save_ratio: f64) {
    if !src.is_file() {
        return;
    }
    let gz = gz_path_for(src);
    if is_gz_fresh(src, &gz) {
        return;
    }

    let mut tmp_os = gz.as_os_str().to_os_string();
    tmp_os.push(".tmp");
    let tmp = PathBuf::from(tmp_os);

    let compress_res = (|| -> io::Result<()> {
        let mut reader = BufReader::with_capacity(256 * 1024, File::open(src)?);
        let out_file = BufWriter::with_capacity(256 * 1024, File::create(&tmp)?);
        let mut encoder = GzEncoder::new(out_file, Compression::best());
        io::copy(&mut reader, &mut encoder)?;
        let _ = encoder.finish()?;
        Ok(())
    })();

    let name = src
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("unknown");

    if let Err(err) = compress_res {
        println!("  gzip 生成失败 {name}: {err}");
        let _ = fs::remove_file(&tmp);
        return;
    }

    let raw = fs::metadata(src).map(|m| m.len()).unwrap_or(0);
    let packed = fs::metadata(&tmp).map(|m| m.len()).unwrap_or(0);
    let saved = if raw > 0 {
        1.0 - (packed as f64 / raw as f64)
    } else {
        0.0
    };

    if saved <= min_save_ratio {
        let _ = fs::remove_file(&tmp);
        if gz.is_file() {
            let _ = fs::remove_file(&gz);
        }
        println!(
            "  gzip 跳过 {name}（仅节省 {:.1}%，阈值 {:.0}%）",
            saved * 100.0,
            min_save_ratio * 100.0
        );
        return;
    }

    if let Err(err) = fs::rename(&tmp, &gz) {
        // On Windows rename over existing file can fail; fall back to remove + rename.
        let _ = fs::remove_file(&gz);
        if let Err(err2) = fs::rename(&tmp, &gz) {
            println!("  gzip 替换失败 {name}: {err} / {err2}");
            let _ = fs::remove_file(&tmp);
            return;
        }
    }

    println!(
        "  gzip {name}: {} -> {}（节省 {:.1}%）",
        human_bytes(raw),
        human_bytes(packed),
        saved * 100.0
    );
}

pub fn build_gzip_files(web_dir: &Path, enabled: bool) {
    if !enabled || !web_dir.is_dir() {
        return;
    }
    let mut targets: Vec<PathBuf> = GZIP_NAMES.iter().map(|n| web_dir.join(n)).collect();
    if let Ok(entries) = fs::read_dir(web_dir) {
        let mut worklets: Vec<PathBuf> = entries
            .flatten()
            .map(|e| e.path())
            .filter(|p| {
                p.file_name()
                    .and_then(|n| n.to_str())
                    .map(|n| n.ends_with(GZIP_SUFFIX))
                    .unwrap_or(false)
            })
            .collect();
        worklets.sort();
        targets.extend(worklets);
    }

    let pck = web_dir.join(PCK_NAME);
    let any_missing = targets
        .iter()
        .any(|p| p.is_file() && !is_gz_fresh(p, &gz_path_for(p)))
        || (pck.is_file() && !is_gz_fresh(&pck, &gz_path_for(&pck)));

    if !any_missing {
        return;
    }

    println!("检查预压缩文件（gzip 级别 9，已就绪的自动跳过）:");
    for path in targets {
        gzip_file(&path, 0.0);
    }
    gzip_file(&pck, PCK_MIN_SAVE);
}

#[derive(Clone)]
pub struct GzipMaintainer {
    enabled: bool,
    locks: Arc<Mutex<HashMap<PathBuf, Arc<Mutex<()>>>>>,
}

impl GzipMaintainer {
    pub fn new(enabled: bool) -> Self {
        Self {
            enabled,
            locks: Arc::new(Mutex::new(HashMap::new())),
        }
    }

    fn lock_for(&self, src: &Path) -> Arc<Mutex<()>> {
        let mut map = self.locks.lock().unwrap_or_else(|e| e.into_inner());
        map.entry(src.to_path_buf())
            .or_insert_with(|| Arc::new(Mutex::new(())))
            .clone()
    }

    pub fn schedule(&self, src: &Path) {
        if !self.enabled || !src.is_file() || is_gz_fresh(src, &gz_path_for(src)) {
            return;
        }
        let file_lock = self.lock_for(src);
        let src_owned = src.to_path_buf();
        let _ = thread::Builder::new()
            .name("gz-rebuild".to_string())
            .spawn(move || {
                let Ok(_guard) = file_lock.try_lock() else {
                    return;
                };
                if !is_gz_fresh(&src_owned, &gz_path_for(&src_owned)) {
                    gzip_file(&src_owned, min_save_ratio_for(&src_owned));
                }
            });
    }
}

pub fn file_mtime(path: &Path) -> Option<SystemTime> {
    fs::metadata(path).ok()?.modified().ok()
}
