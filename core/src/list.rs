// A folder's entries, described once in the shape every view reads (the grid, the list, search, recent, trash), sorted
// in the core so a large folder arrives in order.

use crate::util;
use crate::Ctx;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

fn cached_roles() -> HashMap<PathBuf, &'static str> {
    static CACHE: OnceLock<Mutex<(Instant, HashMap<PathBuf, &'static str>)>> = OnceLock::new();
    let lock = CACHE.get_or_init(|| Mutex::new((Instant::now() - Duration::from_secs(60), HashMap::new())));
    let mut guard = lock.lock().unwrap();
    if guard.0.elapsed() > Duration::from_secs(5) {
        guard.1 = crate::places::roles();
        guard.0 = Instant::now();
    }
    guard.1.clone()
}

pub fn error_code(e: &std::io::Error) -> String {
    use std::io::ErrorKind::*;
    match e.kind() {
        NotFound => "missing".into(),
        PermissionDenied => "denied".into(),
        NotADirectory => "notdir".into(),
        AlreadyExists => "exists".into(),
        DirectoryNotEmpty => "notempty".into(),
        ReadOnlyFilesystem => "readonly".into(),
        StorageFull => "full".into(),
        CrossesDevices => "crossdevice".into(),
        InvalidFilename => "badname".into(),
        _ => e.to_string(),
    }
}

/// One entry. None only when the name vanished between reading the folder and looking at it.
pub fn entry(ctx: &Ctx, path: &Path, roles: &HashMap<PathBuf, &'static str>, dot_hidden: &HashSet<String>) -> Option<Value> {
    let name = util::name_of(path);
    let lmeta = fs::symlink_metadata(path).ok()?;
    let link = lmeta.file_type().is_symlink();
    let (meta, broken) = if link {
        match fs::metadata(path) {
            Ok(m) => (m, false),
            Err(_) => (lmeta.clone(), true),
        }
    } else {
        (lmeta.clone(), false)
    };
    let dir = meta.is_dir();
    let mode = meta.permissions().mode();
    let mime = if dir {
        "inode/directory".to_string()
    } else if broken {
        "inode/symlink".to_string()
    } else if meta.file_type().is_file() {
        ctx.mime.of_file(path, &name, meta.len())
    } else {
        use std::os::unix::fs::FileTypeExt;
        let ft = meta.file_type();
        if ft.is_fifo() { "inode/fifo" } else if ft.is_socket() { "inode/socket" } else if ft.is_block_device() { "inode/blockdevice" } else { "inode/chardevice" }.to_string()
    };
    let kind = ctx.mime.kind(&mime);
    let (icon, generic) = if dir { ("folder".to_string(), "folder".to_string()) } else { ctx.mime.icons(&mime) };
    let mut v = json!({
        "name": name,
        "path": path.to_string_lossy(),
        "dir": dir,
        "link": link,
        "size": if dir { 0 } else { meta.len() },
        "mtime": util::millis(meta.modified()),
        "comment": ctx.mime.comment(&mime),
        "mime": mime,
        "kind": kind,
        "icon": icon,
        "generic": generic,
        "hidden": name.starts_with('.') || dot_hidden.contains(&name),
        "exec": !dir && meta.is_file() && mode & 0o111 != 0,
        "mode": mode & 0o7777,
        "uid": meta.uid(),
        "items": -1,
        "thumb": !dir && !broken && ctx.thumbs.can(&ctx.mime, &mime),
    });
    if link {
        v["target"] = json!(fs::read_link(path).map(|t| t.to_string_lossy().into_owned()).unwrap_or_default());
        v["broken"] = json!(broken);
    }
    if dir {
        if let Some(role) = roles.get(path) {
            v["role"] = json!(role);
        }
    }
    // A launcher wears its app's icon.
    if mime == "application/x-desktop" {
        if let Some(icon) = app_icon(path) {
            v["appIcon"] = json!(icon);
        }
    }
    Some(v)
}

/// The Icon= of a desktop entry's main group: a theme name or a path.
fn app_icon(path: &Path) -> Option<String> {
    use std::io::Read;
    let mut head = String::new();
    fs::File::open(path).ok()?.take(16 * 1024).read_to_string(&mut head).ok()?;
    desktop_icon(&head)
}

fn desktop_icon(text: &str) -> Option<String> {
    let mut main = false;
    for line in text.lines() {
        let line = line.trim();
        if line.starts_with('[') {
            if main {
                break;
            }
            main = line == "[Desktop Entry]";
        } else if let Some(icon) = line.strip_prefix("Icon=").filter(|_| main) {
            return Some(icon.trim().to_string()).filter(|i| !i.is_empty());
        }
    }
    None
}

pub fn dot_hidden(dir: &Path) -> HashSet<String> {
    fs::read_to_string(dir.join(".hidden")).map(|t| t.lines().map(|l| l.trim().to_string()).filter(|l| !l.is_empty()).collect()).unwrap_or_default()
}

pub fn sort(entries: &mut [Value], key: &str, desc: bool, dirs_first: bool) {
    fn name(v: &Value) -> &str {
        v["name"].as_str().unwrap_or("")
    }
    // Sort borrowed keys, not JSON objects. Fold each international name and extension once.
    if matches!(key, "name" | "ext") {
        use std::borrow::Cow;
        let mut keys: Vec<_> = entries.iter().enumerate().map(|(i, v)| {
            let raw = name(v);
            let folded = if raw.is_ascii() { Cow::Borrowed(raw) } else { Cow::Owned(util::fold(raw)) };
            let ext = (key == "ext").then(|| util::split_ext(raw).1.to_lowercase());
            let dir = dirs_first && v["dir"].as_bool().unwrap_or(false);
            (i, dir, ext, folded, raw)
        }).collect();
        keys.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| {
            let ord = a.2.cmp(&b.2)
                .then_with(|| util::natural_order(&a.3, &b.3))
                .then_with(|| a.4.cmp(b.4));
            if desc { ord.reverse() } else { ord }
        }));
        let order: Vec<_> = keys.into_iter().map(|k| k.0).collect();
        let mut sorted = order.into_iter().map(|i| entries[i].take()).collect::<Vec<_>>();
        entries.swap_with_slice(&mut sorted);
        return;
    }
    entries.sort_by(|a, b| {
        if dirs_first {
            let (da, db) = (a["dir"].as_bool().unwrap_or(false), b["dir"].as_bool().unwrap_or(false));
            if da != db {
                return db.cmp(&da);
            }
        }
        let ord = match key {
            "size" => {
                let s = |v: &Value| if v["dir"].as_bool().unwrap_or(false) { v["items"].as_i64().unwrap_or(-1) as f64 } else { v["size"].as_f64().unwrap_or(0.0) };
                s(a).partial_cmp(&s(b)).unwrap_or(std::cmp::Ordering::Equal)
            }
            "mtime" => a["mtime"].as_f64().unwrap_or(0.0).partial_cmp(&b["mtime"].as_f64().unwrap_or(0.0)).unwrap_or(std::cmp::Ordering::Equal),
            "kind" => a["kind"].as_str().cmp(&b["kind"].as_str()).then_with(|| a["mime"].as_str().cmp(&b["mime"].as_str())),
            _ => std::cmp::Ordering::Equal,
        };
        let ord = ord.then_with(|| util::natural_cmp(name(a), name(b)));
        if desc { ord.reverse() } else { ord }
    });
}

/// The folder sizes a listing asks for: counted after its reply has gone out, so the first count never arrives before
/// the rows it belongs to. Stops cooperatively when the pane navigates to another folder.
pub struct Counts {
    folder: String,
    dirs: Vec<PathBuf>,
    hidden: bool,
}

impl Counts {
    pub fn run(self, ctx: &Ctx, flag: &AtomicBool) {
        counts(ctx, &self.folder, self.dirs, self.hidden, flag);
    }
}

// A folder this large is read on every core: each entry costs a stat, and a name without a type costs a read.
const SPLIT_AT: usize = 512;

// A whole tree as one list stops here: past it a search answers better than scrolling.
const DEEP_CAP: usize = 20_000;

/// Every file below a folder, however deep, nearest first; what no one looks for (.git, node_modules, caches) is left out,
/// and a link to a folder is not followed. The flag says whether it stopped at the cap.
fn below(top: &Path, show_hidden: bool, stop: &AtomicBool) -> (Vec<PathBuf>, bool) {
    let mut out = Vec::new();
    let mut line = std::collections::VecDeque::from([top.to_path_buf()]);
    while let Some(dir) = line.pop_front() {
        if stop.load(Ordering::Relaxed) { break; }
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        let hides = if show_hidden { HashSet::new() } else { dot_hidden(&dir) };
        for de in rd.flatten() {
            let name = de.file_name();
            let name = name.to_string_lossy();
            if !show_hidden && (name.starts_with('.') || hides.contains(name.as_ref())) { continue; }
            let path = de.path();
            if de.file_type().is_ok_and(|t| t.is_dir()) {
                if !crate::search::excluded(&path, top, false) { line.push_back(path); }
            } else if out.len() >= DEEP_CAP {
                return (out, true);
            } else {
                out.push(path);
            }
        }
    }
    (out, false)
}

pub fn list(ctx: &Arc<Ctx>, req: &Value, stop: &AtomicBool) -> Result<(Value, Option<Counts>), String> {
    let raw = req["path"].as_str().unwrap_or("");
    let path = PathBuf::from(if raw.is_empty() { util::home().to_string_lossy().into_owned() } else { raw.to_string() });
    let show_hidden = req["hidden"].as_bool().unwrap_or(false);
    let rd = fs::read_dir(&path).map_err(|e| error_code(&e))?;
    let roles = cached_roles();
    let dh = dot_hidden(&path);
    // Hidden entries do not need stat, MIME sniffing or thumbnail capability checks when not shown.
    let mut hidden = 0;
    let deep = req["deep"].as_bool().unwrap_or(false);
    let (found, limited) = if deep { below(&path, show_hidden, stop) } else { (Vec::new(), false) };
    let names: Vec<PathBuf> = if deep { found } else { rd.flatten().filter_map(|de| {
        let name = de.file_name();
        let name = name.to_string_lossy();
        if name.starts_with('.') || dh.contains(name.as_ref()) {
            hidden += 1;
            if !show_hidden { return None; }
        }
        Some(de.path())
    }).collect() };
    let read = |part: &[PathBuf]| part.iter().filter_map(|p| entry(ctx, p, &roles, &dh)).collect::<Vec<_>>();
    let all: Vec<Value> = if names.len() < SPLIT_AT {
        read(&names)
    } else {
        let threads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).clamp(2, 6);
        let chunk = names.len().div_ceil(threads);
        std::thread::scope(|s| {
            let parts: Vec<_> = names.chunks(chunk).map(|part| s.spawn(|| read(part))).collect();
            parts.into_iter().flat_map(|h| h.join().unwrap_or_default()).collect()
        })
    };
    let mut entries = all;
    sort(&mut entries, req["sort"].as_str().unwrap_or("name"), req["desc"].as_bool().unwrap_or(false), req["dirsFirst"].as_bool().unwrap_or(true));
    let (total, free) = util::fs_space(&path).unwrap_or((0, 0));
    let remote = util::is_remote(&path);
    // Each entry of a network folder says so: previews set to "This computer" pass it by.
    if remote {
        for e in entries.iter_mut() {
            e["remote"] = json!(true);
        }
    }
    // Each folder's item count follows, read off the reply's thread: a folder of folders shows at once.
    let mut follow = None;
    if !remote && req["counts"].as_bool().unwrap_or(true) {
        let dirs: Vec<PathBuf> = entries.iter().filter(|e| e["dir"].as_bool().unwrap_or(false)).map(|e| PathBuf::from(e["path"].as_str().unwrap_or(""))).collect();
        if !dirs.is_empty() {
            follow = Some(Counts { folder: path.to_string_lossy().into_owned(), dirs, hidden: show_hidden });
        }
    }
    let mut reply = json!({
        "path": path.to_string_lossy(),
        "hidden": hidden,
        "writable": util::can_write(&path),
        "space": {"total": total, "free": free},
        "remote": remote,
        "limited": limited,
    });
    // Move the rows into the reply instead of serializing a second copy of every role.
    reply["entries"] = Value::Array(entries);
    Ok((reply, follow))
}

fn counts(ctx: &Ctx, folder: &str, dirs: Vec<PathBuf>, show_hidden: bool, stop: &AtomicBool) {
    let mut batch = serde_json::Map::new();
    let mut last = std::time::Instant::now();
    for d in dirs {
        if stop.load(Ordering::Relaxed) {
            return;
        }
        let n = match fs::read_dir(&d) {
            Ok(rd) => {
                let hidden = if show_hidden { HashSet::new() } else { dot_hidden(&d) };
                let mut n = 0i64;
                for e in rd.flatten() {
                    if stop.load(Ordering::Relaxed) { return; }
                    let name = e.file_name();
                    let name = name.to_string_lossy();
                    if show_hidden || (!name.starts_with('.') && !hidden.contains(name.as_ref())) { n += 1; }
                }
                n
            }
            Err(_) => -1,
        };
        batch.insert(util::name_of(&d), json!(n));
        if last.elapsed().as_millis() > 120 {
            if stop.load(Ordering::Relaxed) {
                return;
            }
            ctx.out.event("counts", json!({"path": folder, "counts": std::mem::take(&mut batch)}));
            last = std::time::Instant::now();
        }
    }
    if !batch.is_empty() && !stop.load(Ordering::Relaxed) {
        ctx.out.event("counts", json!({"path": folder, "counts": batch}));
    }
}

/// Entries for paths anywhere (a selection's details, the recent list, a paste).
pub fn stat_many(ctx: &Ctx, paths: &[PathBuf]) -> Vec<Value> {
    let roles = cached_roles();
    let empty = HashSet::new();
    paths.iter().filter_map(|p| entry(ctx, p, &roles, &empty)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_whole_tree_reads_as_one_list() {
        let top = std::env::temp_dir().join(format!("inir-files-below-{}", std::process::id()));
        fs::create_dir_all(top.join("a/b")).unwrap();
        fs::create_dir_all(top.join("node_modules")).unwrap();
        for f in ["1", "a/2", "a/b/3", "a/.4", "node_modules/5"] { fs::write(top.join(f), "").unwrap(); }
        std::os::unix::fs::symlink(&top, top.join("a/round")).unwrap();
        let names = |hidden| below(&top, hidden, &AtomicBool::new(false)).0.iter().map(|p| util::name_of(p)).collect::<Vec<_>>();
        let mut plain = names(false);
        plain.sort();
        assert_eq!(plain, ["1", "2", "3", "round"]);
        assert!(names(true).contains(&".4".to_string()) && !names(true).contains(&"5".to_string()));
        fs::remove_dir_all(&top).unwrap();
    }

    #[test]
    fn cached_keys_preserve_natural_order_and_directory_priority() {
        let mut rows: Vec<_> = ["Été10.JPG", "été2.jpg", "été02.jpg", "β.TAR.GZ", "Été2.jpg", "Z", ".x"]
            .into_iter().map(|name| json!({"name": name, "dir": name == "Z"})).collect();
        let names = |list: &[Value]| list.iter().map(|v| v["name"].as_str().unwrap().to_owned()).collect::<Vec<_>>();
        sort(&mut rows, "name", false, true);
        assert_eq!(names(&rows), ["Z", ".x", "été02.jpg", "Été2.jpg", "été2.jpg", "Été10.JPG", "β.TAR.GZ"]);
        sort(&mut rows, "ext", true, true);
        assert_eq!(names(&rows), ["Z", "β.TAR.GZ", "Été10.JPG", "été2.jpg", "Été2.jpg", "été02.jpg", ".x"]);
        sort(&mut rows, "name", false, false);
        assert_eq!(names(&rows)[0], ".x");
    }

    #[test]
    fn a_launcher_names_its_main_icon() {
        let text = "[Desktop Action new]\nIcon=other\n[Desktop Entry]\nName=Editor\nIcon= org.app.Editor \n[Desktop Action x]\nIcon=late\n";
        assert_eq!(desktop_icon(text).as_deref(), Some("org.app.Editor"));
        assert_eq!(desktop_icon("[Desktop Entry]\nIcon=\n"), None);
        assert_eq!(desktop_icon("[Desktop Entry]\nName=x\n[Other]\nIcon=y\n"), None);
    }
}
