use super::{error_code, Run};
use crate::{util, Ctx};
use serde_json::{json, Value};
use std::fs;
use std::os::unix::fs::{DirBuilderExt, MetadataExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

const IMAGES: &[&str] = &["png", "jpg", "webp", "avif", "bmp", "tiff", "pdf"];
const AUDIO: &[&str] = &["mp3", "wav", "flac", "ogg", "m4a"];
const VIDEO: &[&str] = &["mp4", "webm", "mkv", "mov"];
const DOCUMENTS: &[&str] = &["doc", "docx", "odt", "rtf", "xls", "xlsx", "ods", "ppt", "pptx", "odp"];

fn extension(path: &Path) -> String {
    let ext = path.extension().unwrap_or_default().to_string_lossy().to_ascii_lowercase();
    match ext.as_str() { "jpeg" => "jpg".into(), "tif" => "tiff".into(), _ => ext }
}

fn options(ctx: &Ctx, path: &Path) -> Vec<&'static str> {
    let Ok(meta) = fs::metadata(path) else { return vec![] };
    if !meta.is_file() { return vec![]; }
    let mime = ctx.mime.of_file(path, &util::name_of(path), meta.len());
    let ext = extension(path);
    let targets = match ctx.mime.kind(&mime) {
        "image" if util::which("magick").is_some() => IMAGES,
        "audio" if util::which("ffmpeg").is_some() => AUDIO,
        "video" if util::which("ffmpeg").is_some() => VIDEO,
        "document" if DOCUMENTS.contains(&ext.as_str()) && util::which("libreoffice").is_some() => &["pdf"][..],
        _ => &[],
    };
    targets.iter().copied().filter(|t| *t != ext).collect()
}

pub fn formats(ctx: &Ctx, req: &Value) -> Value {
    let path = Path::new(req["path"].as_str().unwrap_or(""));
    let formats = options(ctx, path);
    let mime = fs::metadata(path).ok().map(|m| ctx.mime.of_file(path, &util::name_of(path), m.len())).unwrap_or_default();
    json!({"formats": formats, "kind": ctx.mime.kind(&mime)})
}

static NEXT: AtomicU64 = AtomicU64::new(0);

struct Scratch(PathBuf);
impl Scratch {
    fn new(dir: &Path) -> std::io::Result<Self> {
        loop {
            let id = NEXT.fetch_add(1, Ordering::Relaxed);
            let path = dir.join(format!(".inir-convert-{}-{id}", std::process::id()));
            match fs::DirBuilder::new().mode(0o700).create(&path) {
                Ok(()) => return Ok(Self(path)),
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e),
            }
        }
    }
}
impl Drop for Scratch {
    fn drop(&mut self) { let _ = fs::remove_dir_all(&self.0); }
}

fn publish(src: &Path, dir: &Path, name: &str) -> std::io::Result<PathBuf> {
    loop {
        let dest = util::free_name(dir, name);
        let a = util::cstr(src).ok_or_else(|| std::io::Error::other("badname"))?;
        let b = util::cstr(&dest).ok_or_else(|| std::io::Error::other("badname"))?;
        if unsafe { libc::renameat2(libc::AT_FDCWD, a.as_ptr(), libc::AT_FDCWD, b.as_ptr(), libc::RENAME_NOREPLACE) } == 0 {
            return Ok(dest);
        }
        let e = std::io::Error::last_os_error();
        if e.kind() != std::io::ErrorKind::AlreadyExists { return Err(e); }
    }
}

fn convert(run: &mut Run, input: &Path, format: &str, req: &Value) -> Result<PathBuf, String> {
    if !options(run.ctx, input).contains(&format) { return Err("noconversion".into()); }
    let before = fs::symlink_metadata(input).map_err(|e| error_code(&e))?;
    let replace = req["replace"].as_bool().unwrap_or(false);
    if replace && !before.is_file() { return Err("noconversion".into()); }
    let dir = input.parent().ok_or("badname")?;
    let stem = util::split_ext(&util::name_of(input)).0.to_string();
    let name = format!("{stem}.{format}");
    let scratch = Scratch::new(dir).map_err(|e| error_code(&e))?;
    let output = scratch.0.join(&name);
    let mime = run.ctx.mime.of_file(input, &util::name_of(input), before.len());
    let kind = run.ctx.mime.kind(&mime);
    let quality = req["quality"].as_u64().unwrap_or(90).clamp(1, 100);
    let width = req["width"].as_u64().unwrap_or(0).min(16384);
    let mut cmd = match kind {
        "image" => {
            let mut c = Command::new("magick");
            c.arg(input).arg("-auto-orient");
            if width > 0 { c.args(["-resize", &format!("{width}x>")]); }
            if format == "jpg" { c.args(["-background", "white", "-alpha", "remove", "-alpha", "off"]); }
            if ["jpg", "webp", "avif"].contains(&format) { c.args(["-quality", &quality.to_string()]); }
            c.arg(&output);
            c
        }
        "document" => {
            let mut c = Command::new("libreoffice");
            c.arg(format!("-env:UserInstallation={}", util::uri(&scratch.0.join("profile"))))
                .args(["--headless", "--convert-to", "pdf", "--outdir"]).arg(&scratch.0).arg(input);
            c
        }
        _ => {
            let mut c = Command::new("ffmpeg");
            c.args(["-nostdin", "-v", "error", "-n", "-i"]).arg(input);
            if kind == "audio" { c.arg("-vn"); }
            if kind == "video" && width > 0 { c.args(["-vf", &format!("scale={width}:-2")]); }
            c.arg(&output);
            c
        }
    };
    cmd.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    let mut child = cmd.spawn().map_err(|e| error_code(&e))?;
    loop {
        if run.cancelled() {
            let _ = child.kill();
            let _ = child.wait();
            return Err("cancelled".into());
        }
        if let Some(status) = child.try_wait().map_err(|e| error_code(&e))? {
            if !status.success() { return Err("conversionfailed".into()); }
            break;
        }
        run.emit(false);
        std::thread::sleep(Duration::from_millis(100));
    }
    if run.cancelled() { return Err("cancelled".into()); }
    if !fs::metadata(&output).is_ok_and(|m| m.is_file() && m.len() > 0) { return Err("conversionfailed".into()); }
    let dest = publish(&output, dir, &name).map_err(|e| error_code(&e))?;
    if replace {
        let unchanged = fs::symlink_metadata(input).is_ok_and(|m| m.dev() == before.dev() && m.ino() == before.ino() && m.len() == before.len() && m.mtime() == before.mtime() && m.mtime_nsec() == before.mtime_nsec());
        if unchanged && trash::delete(input).is_ok() {
            run.trashed.push(input.to_string_lossy().into_owned());
        } else {
            run.error(input, "conversionkept");
        }
    }
    Ok(dest)
}

pub(super) fn job(run: &mut Run, sources: &[PathBuf], req: &Value) {
    run.state = "running";
    run.total_files = sources.len() as u64;
    run.emit(true);
    for input in sources {
        if run.cancelled() { break; }
        run.current = util::name_of(input);
        run.emit(true);
        match convert(run, input, req["format"].as_str().unwrap_or(""), req) {
            Ok(dest) => { run.created.push(dest.to_string_lossy().into_owned()); run.files += 1; }
            Err(e) if e != "cancelled" => run.error(input, e),
            Err(_) => break,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn publishes_without_overwriting() {
        let dir = Scratch::new(&std::env::temp_dir()).unwrap();
        let src = dir.0.join("temp");
        fs::write(&src, "converted").unwrap();
        fs::write(dir.0.join("file.png"), "original").unwrap();
        let dest = publish(&src, &dir.0, "file.png").unwrap();
        assert_eq!(dest.file_name().unwrap(), "file (2).png");
        assert_eq!(fs::read_to_string(dir.0.join("file.png")).unwrap(), "original");
        assert_eq!(fs::read_to_string(dest).unwrap(), "converted");
    }
}
