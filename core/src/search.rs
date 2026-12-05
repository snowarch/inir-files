// Search below a folder, streamed across CPU cores: by name (exact, word-boundary, substring, fuzzy subsequence or
// glob such as *.png), or by content through ripgrep with the first matching line shown. Best matches first per batch.

use crate::util;
use crate::Ctx;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet, VecDeque};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

const SKIP: &[&str] = &["/proc", "/sys", "/dev", "/run", "/tmp/.X11-unix"];

pub fn score(name: &str, terms: &[String], glob: Option<&[char]>) -> Option<u32> {
    let folded = util::fold(name);
    if let Some(g) = glob {
        let chars: Vec<char> = folded.chars().collect();
        return glob_match(g, &chars).then_some(10);
    }
    if terms.is_empty() {
        return None;
    }
    if terms.len() == 1 {
        if folded == terms[0] { return Some(0); }
        let (stem, ext) = util::split_ext(&folded);
        if !ext.is_empty() && stem == terms[0] { return Some(1); }
    }
    // 1. Substring match on every term (highest priority).
    let mut sub = 0u32;
    let mut all_sub = true;
    for t in terms {
        if let Some(at) = folded.find(t.as_str()) {
            sub += if at == 0 {
                0
            } else if folded[..at].ends_with([' ', '-', '_', '.']) {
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
    // 2. Fuzzy subsequence match for a single word >= 3 chars (e.g. "hpq" -> "HomePane.qml").
    if terms.len() == 1 && terms[0].chars().count() >= 3 && terms[0].chars().all(char::is_alphanumeric) {
        return fuzzy_score(name, &folded, &terms[0]);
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
                    bonus += 2; // consecutive run
                } else {
                    gaps += (hi - p - 1) as u32;
                }
            } else if hi == 0 {
                bonus += 3; // prefix hit
            }
            // Word boundary or CamelCase transition in original name.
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
    // Linear-space wildcard matching; retry only the most recent star.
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

// Apply restrictions before the result cap, not to a truncated list in the interface.
struct SearchFilter<'a> {
    kind: &'a str,
    modified_after: f64,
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
    let filter = SearchFilter { kind: req["kind"].as_str().unwrap_or(""), modified_after: req["modifiedAfter"].as_f64().unwrap_or(0.0) };
    if query.is_empty() {
        ctx.out.event("search", json!({"token": token, "entries": [], "done": true, "scanned": 0}));
        return;
    }
    if let Err(e) = fs::read_dir(&root) {
        ctx.out.event("search", json!({"token": token, "entries": [], "done": true, "error": crate::list::error_code(&e)}));
        return;
    }
    if req["content"].as_bool().unwrap_or(false) {
        content(ctx, &token, &root, &query, hidden, recursive, limit, &filter, stop);
        return;
    }

    let folded = util::fold(&query);
    let glob: Option<Vec<char>> = (folded.contains('*') || folded.contains('?')).then(|| folded.chars().collect());
    let terms: Vec<String> = folded.split_whitespace().map(str::to_string).collect();
    let roles = crate::places::roles();
    let mut seen = HashSet::new();
    seen.insert(root.clone());
    let work = (
        Mutex::new(Queue { dirs: VecDeque::from([root]), seen, active: 0 }),
        Condvar::new(),
    );
    let batch: Mutex<(Vec<(u32, Value)>, Instant)> = Mutex::new((Vec::new(), Instant::now() - Duration::from_millis(90)));
    let found = AtomicUsize::new(0);
    let scanned = AtomicUsize::new(0);
    let skipped = AtomicUsize::new(0);
    let workers = if recursive { std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).clamp(2, 4) } else { 1 };

    std::thread::scope(|s| {
        for _ in 0..workers {
            let stop = &stop;
            let work = &work;
            let batch = &batch;
            let found = &found;
            let scanned = &scanned;
            let terms = &terms;
            let glob = &glob;
            let roles = &roles;
            let skipped = &skipped;
            let token = &token;
            let filter = &filter;
            s.spawn(move || loop {
                let dir = {
                    let (mu, cv) = work;
                    let mut q = mu.lock().unwrap();
                    loop {
                        if stop.load(Ordering::Relaxed) || found.load(Ordering::Relaxed) >= limit {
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
                let mut hits = Vec::new();
                let mut local_scanned = 0usize;
                let mut last = Instant::now();
                let dot_hidden = crate::list::dot_hidden(&dir);

                if let Ok(rd) = fs::read_dir(&dir) {
                    for item in rd {
                        let Ok(de) = item else { skipped.fetch_add(1, Ordering::Relaxed); continue };
                        if stop.load(Ordering::Relaxed) || found.load(Ordering::Relaxed) >= limit {
                            break;
                        }
                        let name = de.file_name().to_string_lossy().into_owned();
                        if !hidden && (name.starts_with('.') || dot_hidden.contains(&name)) {
                            continue;
                        }
                        local_scanned += 1;
                        let path = de.path();
                        if recursive && de.file_type().map(|t| t.is_dir()).unwrap_or(false) {
                            let p = path.to_string_lossy();
                            if !SKIP.iter().any(|sk| p == *sk) {
                                subdirs.push(path.clone());
                            }
                        }
                        if let Some(sc) = score(&name, terms, glob.as_deref()) {
                            if let Some(mut e) = crate::list::entry(ctx, &path, roles, &dot_hidden) {
                                if filter.accepts(&e) {
                                    if found.fetch_add(1, Ordering::Relaxed) >= limit {
                                        break;
                                    }
                                    e["score"] = json!(sc);
                                    hits.push((sc, e));
                                }
                            }
                        }
                        if hits.len() >= 128 || last.elapsed() >= Duration::from_millis(90) {
                            scanned.fetch_add(local_scanned, Ordering::Relaxed);
                            local_scanned = 0;
                            publish(ctx, token, batch, &mut hits, scanned, true);
                            last = Instant::now();
                        }
                    }
                } else {
                    skipped.fetch_add(1, Ordering::Relaxed);
                }

                scanned.fetch_add(local_scanned, Ordering::Relaxed);
                publish(ctx, token, batch, &mut hits, scanned, true);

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
        let mut b = batch.lock().unwrap();
        flush(ctx, &token, &mut b.0, true, scanned.load(Ordering::Relaxed), found.load(Ordering::Relaxed) >= limit, skipped.load(Ordering::Relaxed));
    }
}

fn publish(ctx: &Ctx, token: &str, batch: &Mutex<(Vec<(u32, Value)>, Instant)>, hits: &mut Vec<(u32, Value)>, scanned: &AtomicUsize, progress: bool) {
    let mut b = batch.lock().unwrap();
    b.0.append(hits);
    if b.0.len() >= 128 || b.1.elapsed() >= Duration::from_millis(90) && (progress || !b.0.is_empty()) {
        flush(ctx, token, &mut b.0, false, scanned.load(Ordering::Relaxed), false, 0);
        b.1 = Instant::now();
    }
}

fn flush(ctx: &Ctx, token: &str, batch: &mut Vec<(u32, Value)>, done: bool, scanned: usize, limited: bool, skipped: usize) {
    batch.sort_by_key(|(s, _)| *s);
    let entries: Vec<Value> = batch.drain(..).map(|(_, e)| e).collect();
    ctx.out.event("search", json!({"token": token, "entries": entries, "done": done, "scanned": scanned, "limited": limited, "skipped": skipped}));
}

fn content(ctx: &Ctx, token: &str, root: &PathBuf, query: &str, hidden: bool, recursive: bool, limit: usize, filter: &SearchFilter<'_>, stop: Arc<AtomicBool>) {
    use std::io::BufRead;
    use std::process::{Command, Stdio};
    let mut cmd = Command::new("rg");
    cmd.args(["--no-config", "--no-ignore", "--json", "--max-count", "1", "--ignore-case", "--fixed-strings", "--max-filesize", "50M", "--max-columns", "300", "--threads", "4"]);
    if hidden { cmd.arg("--hidden"); }
    if !recursive { cmd.args(["--max-depth", "1"]); }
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
    // A blocking read of rg stdout cannot observe cancellation when no file matches.
    // A separate owner of the child kills and reaps it even in that case.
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
        assert!(SearchFilter { kind: "document", modified_after: 0.0 }.accepts(&e));
        assert!(!SearchFilter { kind: "image", modified_after: 0.0 }.accepts(&e));
        assert!(!SearchFilter { kind: "", modified_after: 1800000000000.0 }.accepts(&e));
    }

    #[test]
    fn basename_and_accents_rank_before_partial_matches() {
        let terms = vec!["informe".to_string()];
        assert_eq!(score("Informe.pdf", &terms, None), Some(1));
        assert!(score("Informe final.pdf", &terms, None) > Some(1));
        assert_eq!(score("Árbol.txt", &["arbol".into()], None), Some(1));
        assert!(score("report.txt", &["rp".into()], None).is_none());
        assert!(score("report-old.txt", &["report.txt".into()], None).is_none());
    }

    #[test]
    fn glob_matches_wildcards() {
        let g: Vec<char> = "*.qml".chars().collect();
        assert!(score("HomePane.qml", &[], Some(&g)).is_some());
        assert!(score("notes.md", &[], Some(&g)).is_none());
        assert!(!glob_match(&"*a*a*a*a*b".chars().collect::<Vec<_>>(), &"aaaaaaaaaaaaaaaa".chars().collect::<Vec<_>>()));
        assert!(glob_match(&"a?*z".chars().collect::<Vec<_>>(), &"abcz".chars().collect::<Vec<_>>()));
        assert!(glob_match(&"**".chars().collect::<Vec<_>>(), &[]));
    }
}
