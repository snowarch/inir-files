use crate::util;
use crate::Ctx;
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

const SKIP: &[&str] = &["/proc", "/sys", "/dev", "/run", "/tmp/.X11-unix"];
const HEAVY: &[&str] = &[".git", "node_modules", ".cache", "__pycache__", ".venv", ".gradle", ".npm", ".cargo", ".rustup", ".local/share/Trash", "target"];

fn excluded(path: &std::path::Path, root: &std::path::Path, include_heavy: bool) -> bool {
    if SKIP.iter().any(|p| path.starts_with(p)) { return true; }
    if include_heavy { return false; }
    let relative = path.strip_prefix(root).unwrap_or(path);
    let mut local_share = 0;
    for part in relative.components() {
        let name = part.as_os_str();
        if HEAVY.iter().any(|heavy| !heavy.contains('/') && name == *heavy) { return true; }
        if local_share == 2 && name == "Trash" { return true; }
        local_share = if name == ".local" { 1 } else if local_share == 1 && name == "share" { 2 } else { 0 };
    }
    false
}

#[cfg(test)]
fn score(name: &str, terms: &[String], glob: Option<&[char]>) -> Option<u32> {
    score_folded(name, &util::fold(name), terms, glob)
}

fn score_folded(name: &str, folded: &str, terms: &[String], glob: Option<&[char]>) -> Option<u32> {
    if let Some(g) = glob {
        let chars: Vec<char> = folded.chars().collect();
        let stem_match = !g.contains(&'.') && {
            let (stem, ext) = util::split_ext(folded);
            !ext.is_empty() && glob_match(g, &stem.chars().collect::<Vec<_>>())
        };
        return (glob_match(g, &chars) || stem_match).then_some(10);
    }
    if terms.is_empty() {
        return None;
    }
    if terms.len() == 1 {
        if folded == terms[0] { return Some(0); }
        let (stem, ext) = util::split_ext(folded);
        if !ext.is_empty() && stem == terms[0] { return Some(1); }
    }
    let mut sub = 0u32;
    let mut all_sub = true;
    for t in terms {
        if let Some(at) = folded.find(t.as_str()) {
            sub += if at == 0 {
                0
            } else if folded[..at].ends_with([' ', '-', '_', '.']) || {
                let i = folded[..at].chars().count();
                name.chars().nth(i).is_some_and(char::is_uppercase)
                    && name.chars().nth(i.saturating_sub(1)).is_some_and(char::is_lowercase)
            } {
                1
            } else {
                3
            };
        } else {
            all_sub = false;
            break;
        }
    }
    if all_sub {
        return Some(sub.saturating_add(2).min(15));
    }
    if terms.len() == 1 && terms[0].chars().count() >= 3 && terms[0].chars().all(char::is_alphanumeric) {
        return fuzzy_score(name, folded, &terms[0]);
    }
    None
}

fn fuzzy_score(orig: &str, folded: &str, needle: &str) -> Option<u32> {
    let n: Vec<char> = needle.chars().collect();
    let h: Vec<char> = folded.chars().collect();
    let o: Vec<char> = orig.chars().collect();
    if n.len() > h.len() {
        return None;
    }
    let mut ni = 0usize;
    let mut prev: Option<usize> = None;
    let mut gaps = 0u32;
    let mut bonus = 0u32;
    for (hi, &ch) in h.iter().enumerate() {
        if ch == n[ni] {
            if let Some(p) = prev {
                if hi == p + 1 {
                    bonus += 2;
                } else {
                    gaps += (hi - p - 1) as u32;
                }
            } else if hi == 0 {
                bonus += 3;
            }
            if hi > 0 {
                let prev_c = o.get(hi - 1).copied().unwrap_or(' ');
                let curr_c = o.get(hi).copied().unwrap_or(' ');
                if matches!(prev_c, ' ' | '-' | '_' | '.') || (curr_c.is_uppercase() && prev_c.is_lowercase()) {
                    bonus += 2;
                }
            }
            prev = Some(hi);
            ni += 1;
            if ni == n.len() {
                let base = 32u32.saturating_add(gaps.min(60));
                return Some(base.saturating_sub(bonus.min(12)));
            }
        }
    }
    None
}

fn glob_match(p: &[char], n: &[char]) -> bool {
    let (mut pi, mut ni) = (0, 0);
    let mut star = None;
    let mut retry = 0;
    while ni < n.len() {
        if pi < p.len() && p[pi] == '*' {
            star = Some(pi);
            pi += 1;
            retry = ni;
        } else if pi < p.len() && (p[pi] == '?' || p[pi] == n[ni]) {
            pi += 1;
            ni += 1;
        } else if let Some(at) = star {
            retry += 1;
            ni = retry;
            pi = at + 1;
        } else {
            return false;
        }
    }
    p[pi..].iter().all(|c| *c == '*')
}

struct SearchFilter<'a> {
    kind: &'a str,
    modified_after: f64,
    min_size: u64,
    max_size: u64,
}

impl SearchFilter<'_> {
    fn accepts(&self, e: &Value) -> bool {
        let kind = if e["dir"].as_bool().unwrap_or(false) {
            "folder"
        } else {
            match e["kind"].as_str().unwrap_or("") {
                "document" | "pdf" | "text" => "document",
                "archive" | "disk" => "archive",
                "code" | "executable" => "code",
                k @ ("image" | "video" | "audio") => k,
                _ => "other",
            }
        };
        (self.kind.is_empty() || self.kind == kind)
            && e["mtime"].as_f64().unwrap_or(0.0) >= self.modified_after
            && (self.min_size == 0 && self.max_size == 0 || !e["dir"].as_bool().unwrap_or(false)
                && e["size"].as_u64().unwrap_or(0) >= self.min_size
                && (self.max_size == 0 || e["size"].as_u64().unwrap_or(0) < self.max_size))
    }
}

type Rank = (u32, usize, String, String);

#[cfg(test)]
fn rank(score: u32, path: &std::path::Path) -> Rank {
    rank_folded(score, path, util::fold(&util::name_of(path)))
}

fn rank_folded(score: u32, path: &std::path::Path, folded: String) -> Rank {
    (score, path.components().count(), folded, path.to_string_lossy().into_owned())
}

struct Best {
    limit: usize,
    rows: BTreeMap<Rank, Value>,
    first: HashSet<String>,
    pending: Vec<(u32, Value)>,
    limited: bool,
    last: Instant,
    emitted: bool,
}

impl Best {
    fn new(limit: usize) -> Self {
        Self { limit, rows: BTreeMap::new(), first: HashSet::new(), pending: Vec::new(), limited: false, last: Instant::now(), emitted: false }
    }

    fn offer(&mut self, key: Rank, e: Value) {
        if self.rows.contains_key(&key) { return; }
        if self.rows.len() < self.limit {
            self.first.insert(key.3.clone());
            self.pending.push((key.0, e.clone()));
        } else {
            self.limited = true;
            if self.rows.last_key_value().is_some_and(|(worst, _)| &key >= worst) { return; }
            self.rows.pop_last();
        }
        self.rows.insert(key, e);
    }

    fn publish(&mut self, ctx: &Ctx, token: &str, scanned: usize) {
        if self.pending.len() >= 128 || (!self.emitted && !self.pending.is_empty()) || self.last.elapsed() >= Duration::from_millis(90) {
            self.emitted |= !self.pending.is_empty();
            flush(ctx, token, &mut self.pending, false, scanned, false, 0);
            self.last = Instant::now();
        }
    }

    fn finish(&mut self, ctx: &Ctx, token: &str, scanned: usize, skipped: usize) {
        let kept: HashSet<_> = self.rows.keys().map(|k| &k.3).collect();
        let removed: Vec<_> = self.first.iter().filter(|p| !kept.contains(p)).cloned().collect();
        if removed.is_empty() {
            flush(ctx, token, &mut self.pending, true, scanned, self.limited, skipped);
        } else {
            if !self.pending.is_empty() { flush(ctx, token, &mut self.pending, false, scanned, false, 0); }
            let entries: Vec<_> = self.rows.iter().filter(|(k, _)| !self.first.contains(&k.3)).map(|(_, e)| e).collect();
            for chunk in removed.chunks(128) {
                ctx.out.event("search", json!({"token":token,"entries":[],"removed":chunk,"done":false,"scanned":scanned}));
            }
            for chunk in entries.chunks(128) {
                ctx.out.event("search", json!({"token":token,"entries":chunk,"done":false,"scanned":scanned}));
            }
            flush(ctx, token, &mut self.pending, true, scanned, self.limited, skipped);
        }
    }
}

struct Queue {
    dirs: VecDeque<PathBuf>,
    seen: HashSet<PathBuf>,
    active: usize,
}

pub fn search(ctx: &Ctx, req: &Value, stop: Arc<AtomicBool>) {
    if stop.load(Ordering::Relaxed) { return; }
    let token = req["token"].as_str().unwrap_or("").to_string();
    let root = PathBuf::from(req["root"].as_str().unwrap_or("/"));
    let query = req["query"].as_str().unwrap_or("").trim().to_string();
    let hidden = req["hidden"].as_bool().unwrap_or(false);
    let limit = req["limit"].as_u64().unwrap_or(3000).clamp(1, 3000) as usize;
    let recursive = req["recursive"].as_bool().unwrap_or(true);
    let include_heavy = req["includeHeavy"].as_bool().unwrap_or(false);
    let filter = SearchFilter { kind: req["kind"].as_str().unwrap_or(""), modified_after: req["modifiedAfter"].as_f64().unwrap_or(0.0), min_size: req["minSize"].as_u64().unwrap_or(0), max_size: req["maxSize"].as_u64().unwrap_or(0) };
    if query.is_empty() {
        ctx.out.event("search", json!({"token": token, "entries": [], "done": true, "scanned": 0}));
        return;
    }
    if req["indexed"].as_bool().unwrap_or(false) {
        if req["content"].as_bool().unwrap_or(false) {
            ctx.out.event("search", json!({"token": token, "entries": [], "done": true, "error": "indexcontent"}));
        } else {
            indexed(ctx, &token, &query, hidden, include_heavy, limit, &filter, stop);
        }
        return;
    }
    if let Err(e) = fs::read_dir(&root) {
        ctx.out.event("search", json!({"token": token, "entries": [], "done": true, "error": crate::list::error_code(&e)}));
        return;
    }
    if req["content"].as_bool().unwrap_or(false) {
        content(ctx, &token, &root, &query, hidden, recursive, include_heavy, limit, &filter, stop);
        return;
    }

    let folded = util::fold(&query);
    let glob: Option<Vec<char>> = (folded.contains('*') || folded.contains('?')).then(|| folded.chars().collect());
    let terms: Vec<String> = folded.split_whitespace().map(str::to_string).collect();
    let roles = crate::places::roles();
    let mut seen = HashSet::new();
    seen.insert(root.clone());
    let work = (
        Mutex::new(Queue { dirs: VecDeque::from([root.clone()]), seen, active: 0 }),
        Condvar::new(),
    );
    let best = Mutex::new(Best::new(limit));
    let scanned = AtomicUsize::new(0);
    let skipped = AtomicUsize::new(0);
    let workers = if recursive { std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).clamp(2, 4) } else { 1 };

    std::thread::scope(|s| {
        for _ in 0..workers {
            let stop = &stop;
            let work = &work;
            let best = &best;
            let scanned = &scanned;
            let terms = &terms;
            let glob = &glob;
            let roles = &roles;
            let skipped = &skipped;
            let token = &token;
            let filter = &filter;
            let root = &root;
            s.spawn(move || loop {
                let dir = {
                    let (mu, cv) = work;
                    let mut q = mu.lock().unwrap();
                    loop {
                        if stop.load(Ordering::Relaxed) {
                            cv.notify_all();
                            return;
                        }
                        if let Some(d) = q.dirs.pop_front() {
                            q.active += 1;
                            break d;
                        }
                        if q.active == 0 {
                            cv.notify_all();
                            return;
                        }
                        q = cv.wait_timeout(q, Duration::from_millis(50)).unwrap().0;
                    }
                };

                let mut subdirs = Vec::new();
                let mut local_scanned = 0usize;
                let mut last = Instant::now();
                let dot_hidden = crate::list::dot_hidden(&dir);

                if let Ok(rd) = fs::read_dir(&dir) {
                    for item in rd {
                        let Ok(de) = item else { skipped.fetch_add(1, Ordering::Relaxed); continue };
                        if stop.load(Ordering::Relaxed) {
                            break;
                        }
                        let filename = de.file_name();
                        let name = filename.to_string_lossy();
                        if !hidden && (name.starts_with('.') || dot_hidden.contains(name.as_ref())) {
                            continue;
                        }
                        local_scanned += 1;
                        if recursive && de.file_type().map(|t| t.is_dir()).unwrap_or(false) {
                            let path = de.path();
                            if !excluded(&path, root, include_heavy) {
                                subdirs.push(path);
                            }
                        }
                        let folded = util::fold(&name);
                        if let Some(sc) = score_folded(&name, &folded, terms, glob.as_deref()) {
                            let path = de.path();
                            let key = rank_folded(sc, &path, folded);
                            let worth_reading = {
                                let b = best.lock().unwrap();
                                !b.limited || b.rows.len() < limit || b.rows.last_key_value().is_some_and(|(worst, _)| &key < worst)
                            };
                            if worth_reading {
                                if let Some(mut e) = crate::list::entry(ctx, &path, roles, &dot_hidden) {
                                    if filter.accepts(&e) {
                                        e["score"] = json!(sc);
                                        let mut b = best.lock().unwrap();
                                        b.offer(key, e);
                                        b.publish(ctx, token, scanned.load(Ordering::Relaxed) + local_scanned);
                                    }
                                }
                            }
                        }
                        if last.elapsed() >= Duration::from_millis(90) {
                            scanned.fetch_add(local_scanned, Ordering::Relaxed);
                            local_scanned = 0;
                            best.lock().unwrap().publish(ctx, token, scanned.load(Ordering::Relaxed));
                            last = Instant::now();
                        }
                    }
                } else {
                    skipped.fetch_add(1, Ordering::Relaxed);
                }

                scanned.fetch_add(local_scanned, Ordering::Relaxed);
                best.lock().unwrap().publish(ctx, token, scanned.load(Ordering::Relaxed));

                let (mu, cv) = work;
                let mut q = mu.lock().unwrap();
                for sd in subdirs {
                    if q.seen.insert(sd.clone()) {
                        q.dirs.push_back(sd);
                    }
                }
                q.active -= 1;
                cv.notify_all();
            });
        }
    });

    if !stop.load(Ordering::Relaxed) {
        best.lock().unwrap().finish(ctx, &token, scanned.load(Ordering::Relaxed), skipped.load(Ordering::Relaxed));
    }
}

fn flush(ctx: &Ctx, token: &str, batch: &mut Vec<(u32, Value)>, done: bool, scanned: usize, limited: bool, skipped: usize) {
    batch.sort_by_key(|(s, _)| *s);
    let entries: Vec<Value> = batch.drain(..).map(|(_, e)| e).collect();
    ctx.out.event("search", json!({"token": token, "entries": entries, "done": done, "scanned": scanned, "limited": limited, "skipped": skipped}));
}

fn indexed(ctx: &Ctx, token: &str, query: &str, hidden: bool, include_heavy: bool, limit: usize, filter: &SearchFilter<'_>, stop: Arc<AtomicBool>) {
    use std::io::{BufRead, Read};
    use std::os::unix::ffi::OsStringExt;
    use std::process::{Command, Stdio};
    let Ok(mut child) = Command::new("plocate").args(["-0", "--", "/"]).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn() else {
        ctx.out.event("search", json!({"token": token, "entries": [], "done": true, "error": "noindex"}));
        return;
    };
    let stdout = child.stdout.take().unwrap();
    let mut stderr = child.stderr.take().unwrap();
    let folded = util::fold(query);
    let glob: Option<Vec<char>> = (folded.contains('*') || folded.contains('?')).then(|| folded.chars().collect());
    let terms: Vec<String> = folded.split_whitespace().map(str::to_string).collect();
    let roles = crate::places::roles();
    let base = std::path::Path::new("/");
    let mut best = Best::new(limit);
    let mut scanned = 0;
    let finished = AtomicBool::new(false);
    let mut hidden_cache = HashMap::new();
    let (status, error) = std::thread::scope(|scope| {
        let errors = scope.spawn(move || {
            let mut err = String::new();
            let _ = stderr.read_to_string(&mut err);
            err
        });
        let monitor = scope.spawn(|| loop {
            if stop.load(Ordering::Relaxed) || finished.load(Ordering::Relaxed) {
                let _ = child.kill();
                break child.wait().ok();
            }
            match child.try_wait() {
                Ok(Some(s)) => break Some(s),
                Err(_) => { let _ = child.kill(); break child.wait().ok(); }
                Ok(None) => std::thread::sleep(Duration::from_millis(20)),
            }
        });
        for raw in std::io::BufReader::new(stdout).split(0).map_while(Result::ok) {
            if stop.load(Ordering::Relaxed) { break; }
            let path = PathBuf::from(std::ffi::OsString::from_vec(raw));
            scanned += 1;
            let name = util::name_of(&path);
            let folded = util::fold(&name);
            if let Some(sc) = score_folded(&name, &folded, &terms, glob.as_deref()) {
                let key = rank_folded(sc, &path, folded);
                if (!best.limited || best.rows.len() < limit || best.rows.last_key_value().is_some_and(|(worst, _)| &key < worst)) && !excluded(&path, base, include_heavy) && (hidden || !path.ancestors().take_while(|p| *p != base).any(|p| {
                    util::name_of(p).starts_with('.') || p.parent().is_some_and(|parent| {
                        if hidden_cache.len() >= 256 { hidden_cache.clear(); }
                        hidden_cache.entry(parent.to_path_buf()).or_insert_with(|| crate::list::dot_hidden(parent)).contains(&util::name_of(p))
                    })
                })) {
                    let parent = path.parent().unwrap_or(base);
                    if hidden_cache.len() >= 256 { hidden_cache.clear(); }
                    let dh = hidden_cache.entry(parent.to_path_buf()).or_insert_with(|| crate::list::dot_hidden(parent));
                    if let Some(mut e) = crate::list::entry(ctx, &path, &roles, dh) {
                        if filter.accepts(&e) {
                            e["score"] = json!(sc);
                            best.offer(key, e);
                        }
                    }
                }
            }
            best.publish(ctx, token, scanned);
        }
        if stop.load(Ordering::Relaxed) { finished.store(true, Ordering::Relaxed); }
        (monitor.join().unwrap(), errors.join().unwrap())
    });
    if stop.load(Ordering::Relaxed) { return; }
    if !error.is_empty() || !matches!(status.and_then(|s| s.code()), Some(0 | 1)) {
        ctx.out.event("search", json!({"token": token, "entries": [], "done": true, "error": "noindex"}));
    } else {
        best.finish(ctx, token, scanned, 0);
    }
}

fn content(ctx: &Ctx, token: &str, root: &PathBuf, query: &str, hidden: bool, recursive: bool, include_heavy: bool, limit: usize, filter: &SearchFilter<'_>, stop: Arc<AtomicBool>) {
    use std::io::BufRead;
    use std::process::{Command, Stdio};
    let mut cmd = Command::new("rg");
    cmd.args(["--no-config", "--no-ignore", "--json", "--max-count", "1", "--ignore-case", "--fixed-strings", "--max-filesize", "50M", "--max-columns", "300", "--threads", "4"]);
    if hidden { cmd.arg("--hidden"); }
    if !recursive { cmd.args(["--max-depth", "1"]); }
    if recursive && !include_heavy {
        for name in HEAVY { cmd.arg("--glob").arg(format!("!**/{name}/**")); }
    }
    if root == std::path::Path::new("/") {
        for path in SKIP { cmd.arg("--glob").arg(format!("!{path}/**")); }
    }
    cmd.arg("--").arg(query).arg(root).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null());
    let Ok(mut child) = cmd.spawn() else {
        ctx.out.event("search", json!({"token": token, "entries": [], "done": true, "error": "norg"}));
        return;
    };
    let roles = crate::places::roles();
    let mut batch = Vec::new();
    let mut found = 0;
    let mut last = Instant::now() - Duration::from_millis(90);
    let mut hidden_cache = HashMap::new();
    let stdout = child.stdout.take().unwrap();
    let finished = AtomicBool::new(false);
    let status = std::thread::scope(|scope| {
        let monitor = scope.spawn(|| loop {
            if stop.load(Ordering::Relaxed) || finished.load(Ordering::Relaxed) {
                let _ = child.kill();
                break child.wait().ok();
            }
            match child.try_wait() {
                Ok(Some(status)) => break Some(status),
                Err(_) => { let _ = child.kill(); break child.wait().ok(); }
                Ok(None) => std::thread::sleep(Duration::from_millis(25)),
            }
        });
        for line in std::io::BufReader::new(stdout).lines().map_while(Result::ok) {
            if stop.load(Ordering::Relaxed) || found >= limit {
                finished.store(true, Ordering::Relaxed);
                break;
            }
            let Ok(v) = serde_json::from_str::<Value>(&line) else { continue };
            if v["type"] != "match" { continue; }
            let d = &v["data"];
            let Some(p) = d["path"]["text"].as_str() else { continue };
            let path = PathBuf::from(p);
            if recursive && excluded(&path, root, include_heavy) { continue; }
            if !hidden && path.ancestors().take_while(|p| *p != root).any(|p| {
                p.parent().is_some_and(|parent| {
                    if hidden_cache.len() >= 256 { hidden_cache.clear(); }
                    hidden_cache.entry(parent.to_path_buf()).or_insert_with(|| crate::list::dot_hidden(parent)).contains(&util::name_of(p))
                })
            }) { continue; }
            if hidden_cache.len() >= 256 { hidden_cache.clear(); }
            let parent = path.parent().unwrap_or(root);
            let dot_hidden = hidden_cache.entry(parent.to_path_buf()).or_insert_with(|| crate::list::dot_hidden(parent));
            if let Some(mut e) = crate::list::entry(ctx, &path, &roles, dot_hidden) {
                if !filter.accepts(&e) { continue; }
                e["snippet"] = json!(d["lines"]["text"].as_str().unwrap_or("").trim());
                e["line"] = d["line_number"].clone();
                batch.push((0, e));
                found += 1;
            }
            if batch.len() >= 128 || last.elapsed() >= Duration::from_millis(90) {
                flush(ctx, token, &mut batch, false, 0, false, 0);
                last = Instant::now();
            }
            if found >= limit { finished.store(true, Ordering::Relaxed); break; }
        }
        monitor.join().unwrap()
    });
    if !stop.load(Ordering::Relaxed) {
        let partial = found < limit && !matches!(status.and_then(|s| s.code()), Some(0 | 1));
        flush(ctx, token, &mut batch, true, 0, found >= limit, usize::from(partial));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scoring_prefers_exact_then_substring_then_fuzzy() {
        let exact = score("HomePane.qml", &["homepane.qml".into()], None).unwrap();
        let prefix = score("HomePane.qml", &["home".into()], None).unwrap();
        let inner = score("HomePane.qml", &["pane".into()], None).unwrap();
        let fuzzy = score("HomePane.qml", &["hpq".into()], None).unwrap();
        assert_eq!(exact, 0);
        assert!(prefix < inner);
        assert!(inner < fuzzy);
        assert!(score("notes.md", &["hpq".into()], None).is_none());
    }

    #[test]
    fn search_filters_apply_kind_and_modified_time() {
        let e = json!({"dir": false, "kind": "pdf", "mtime": 1700000000000.0});
        assert!(SearchFilter { kind: "document", modified_after: 0.0, min_size: 0, max_size: 0 }.accepts(&e));
        assert!(!SearchFilter { kind: "image", modified_after: 0.0, min_size: 0, max_size: 0 }.accepts(&e));
        assert!(!SearchFilter { kind: "", modified_after: 1800000000000.0, min_size: 0, max_size: 0 }.accepts(&e));
    }

    #[test]
    fn basename_and_accents_rank_before_partial_matches() {
        let terms = vec!["informe".to_string()];
        assert_eq!(score("Informe.pdf", &terms, None), Some(1));
        assert!(score("Informe final.pdf", &terms, None) > Some(1));
        assert_eq!(score("Árbol.txt", &["arbol".into()], None), Some(1));
        assert_eq!(score("Cancio\u{301}n.txt", &["cancion".into()], None), Some(1));
        assert!(score("xCancion.txt", &["cancion".into()], None) < score("xcancion.txt", &["cancion".into()], None));
        assert!(score("report.txt", &["rp".into()], None).is_none());
        assert!(score("report-old.txt", &["report.txt".into()], None).is_none());
    }

    #[test]
    fn best_keeps_exact_match_found_after_limit() {
        use std::path::Path;
        let mut b = Best::new(1);
        b.offer(rank(5, Path::new("/root/a-report.txt")), json!({"path":"/root/a-report.txt"}));
        b.offer(rank(0, Path::new("/root/report.txt")), json!({"path":"/root/report.txt"}));
        assert_eq!(b.rows.len(), 1);
        assert_eq!(b.rows.first_key_value().unwrap().1["path"], "/root/report.txt");
        assert!(b.limited);
    }

    #[test]
    fn exact_limit_is_not_truncated() {
        let mut b = Best::new(1);
        b.offer(rank(0, std::path::Path::new("/root/file")), json!({}));
        assert!(!b.limited);
        b.offer(rank(3, std::path::Path::new("/root/file2")), json!({}));
        assert!(b.limited);
    }

    #[test]
    fn cancelled_generation_cannot_release_new_search() {
        let ctx = Ctx {
            out: crate::Out, mime: crate::mime::MimeDb::load(), thumbs: crate::thumbs::Thumbs::new(),
            jobs: Default::default(), watch: Default::default(), talks: Default::default(),
            portal: Default::default(), admin: Default::default(), localsend: Default::default(),
            cancels: Mutex::new(HashMap::new()),
        };
        let old = ctx.token("search");
        let new = ctx.token("search");
        assert!(old.load(Ordering::Relaxed));
        assert!(!new.load(Ordering::Relaxed));
        ctx.release("search", &old);
        ctx.cancel("search");
        assert!(new.load(Ordering::Relaxed));
        ctx.release("search", &new);
        assert!(ctx.cancels.lock().unwrap().is_empty());
    }

    #[test]
    fn heavy_trees_are_excluded_only_below_scope() {
        use std::path::Path;
        let root = Path::new("/home/user");
        assert!(excluded(Path::new("/home/user/project/node_modules"), root, false));
        assert!(excluded(Path::new("/home/user/.cache/file"), root, false));
        assert!(!excluded(Path::new("/home/user/project/node_modules"), root, true));
        assert!(!excluded(Path::new("/home/user/project/node_modules/file"), Path::new("/home/user/project/node_modules"), false));
        assert!(excluded(Path::new("/proc/1"), Path::new("/"), true));
        assert!(excluded(Path::new("/home/user/.local/share/Trash/files"), root, false));
        assert!(!excluded(Path::new("/home/user/.local/other/Trash/files"), root, false));
    }

    #[test]
    fn size_filter_excludes_folders_and_uses_half_open_ranges() {
        let f = SearchFilter { kind: "", modified_after: 0.0, min_size: 100, max_size: 200 };
        assert!(f.accepts(&json!({"dir":false,"size":100})));
        assert!(!f.accepts(&json!({"dir":false,"size":200})));
        assert!(!f.accepts(&json!({"dir":true,"size":150})));
    }

    #[test]
    fn glob_matches_wildcards() {
        let stem: Vec<char> = "img_20??".chars().collect();
        assert!(score("IMG_2026.jpg", &[], Some(&stem)).is_some());
        assert!(score("IMG_20260.jpg", &[], Some(&stem)).is_none());
        let g: Vec<char> = "*.qml".chars().collect();
        assert!(score("HomePane.qml", &[], Some(&g)).is_some());
        assert!(score("notes.md", &[], Some(&g)).is_none());
        assert!(!glob_match(&"*a*a*a*a*b".chars().collect::<Vec<_>>(), &"aaaaaaaaaaaaaaaa".chars().collect::<Vec<_>>()));
        assert!(glob_match(&"a?*z".chars().collect::<Vec<_>>(), &"abcz".chars().collect::<Vec<_>>()));
        assert!(glob_match(&"**".chars().collect::<Vec<_>>(), &[]));
    }
}
