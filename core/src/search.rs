use crate::util;
use crate::Ctx;
use serde_json::{json, Value};
use std::cmp::Ordering as Order;
use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};
use std::fs;
use std::path::{Path, PathBuf};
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

// ---- what is asked for

/// The words of a search. A name has to hold every word, though with several words some may be in the folders above it.
/// "Quoted words" stay together and -word leaves out what holds it.
struct Query {
    want: Vec<String>,
    not: Vec<String>,
    whole: String,
    glob: Option<Vec<char>>,
}

impl Query {
    fn new(text: &str) -> Self {
        let folded = util::fold(text.trim());
        if folded.contains('*') || folded.contains('?') {
            return Query { want: Vec::new(), not: Vec::new(), glob: Some(folded.chars().collect()), whole: folded };
        }
        let mut words: Vec<(bool, String)> = Vec::new();
        let mut chars = folded.chars().peekable();
        while let Some(&c) = chars.peek() {
            if c.is_whitespace() {
                chars.next();
                continue;
            }
            let mut not = false;
            if c == '-' {
                chars.next();
                not = chars.peek().is_some_and(|n| !n.is_whitespace() && *n != '-');
                if !not {
                    words.push((false, "-".into()));
                    continue;
                }
            }
            let quoted = chars.peek() == Some(&'"');
            if quoted {
                chars.next();
            }
            let mut word = String::new();
            while let Some(&n) = chars.peek() {
                if if quoted { n == '"' } else { n.is_whitespace() } {
                    break;
                }
                word.push(n);
                chars.next();
            }
            if quoted {
                chars.next();
            }
            if !word.is_empty() {
                words.push((not, word));
            }
        }
        // Only words to leave out would list the whole disk: then the dash is part of the word.
        if words.iter().all(|(not, _)| *not) {
            words = words.into_iter().map(|(_, w)| (false, format!("-{w}"))).collect();
        }
        let (not, want): (Vec<_>, Vec<_>) = words.into_iter().partition(|(not, _)| *not);
        let want: Vec<String> = want.into_iter().map(|w| w.1).collect();
        Query { whole: want.join(" "), want, not: not.into_iter().map(|w| w.1).collect(), glob: None }
    }

    /// How well a name answers, lower is better, and whether only loosely (initials, a slip of the fingers): loose ones
    /// show when little else does. `trail` is the folded path of the folders between the place searched and the name.
    fn score(&self, name: &str, folded: &str, trail: &str) -> Option<(u32, bool)> {
        if let Some(g) = &self.glob {
            let chars: Vec<char> = folded.chars().collect();
            let stem_match = !g.contains(&'.') && {
                let (stem, ext) = util::split_ext(folded);
                !ext.is_empty() && glob_match(g, &stem.chars().collect::<Vec<_>>())
            };
            return (glob_match(g, &chars) || stem_match).then_some((10, false));
        }
        if self.not.iter().any(|t| folded.contains(t.as_str())) {
            return None;
        }
        if self.want.is_empty() || folded == self.whole {
            return Some((0, false));
        }
        let (stem, ext) = util::split_ext(folded);
        if !ext.is_empty() && stem == self.whole {
            return Some((1, false));
        }
        let (mut sum, mut named, mut loose) = (0, 0, false);
        for t in &self.want {
            if let Some(at) = word_score(name, folded, t) {
                sum += at;
                named += 1;
            } else if self.want.len() > 1 && trail.contains(t.as_str()) {
                sum += 14;
            } else if let Some(at) = loose_score(name, folded, t) {
                sum += at;
                named += 1;
                loose = true;
            } else {
                return None;
            }
        }
        if named == 0 {
            return None;
        }
        let together = self.want.len() > 1 && folded.contains(&self.whole);
        Some((2 + sum.saturating_sub(u32::from(together) * 2), loose))
    }
}

fn starts_word(chars: &[char], i: usize) -> bool {
    if i == 0 {
        return true;
    }
    let (Some(&p), Some(&c)) = (chars.get(i - 1), chars.get(i)) else { return true };
    !p.is_alphanumeric() || c.is_uppercase() && p.is_lowercase() || c.is_numeric() != p.is_numeric()
}

/// Where a word stands in a name: at its start, at the start of a word in it, or inside one.
fn word_score(name: &str, folded: &str, t: &str) -> Option<u32> {
    let first = folded.find(t)?;
    if first == 0 {
        return Some(if folded[t.len()..].chars().next().is_none_or(|c| !c.is_alphanumeric()) { 0 } else { 1 });
    }
    // Folding can drop marks, so places in the folded name count only when both have as many letters.
    let name: Vec<char> = name.chars().collect();
    let same = folded.chars().count() == name.len();
    let plain: Vec<char>;
    let shape = if same { &name } else { plain = folded.chars().collect(); &plain };
    let mut at = first;
    loop {
        if starts_word(shape, folded[..at].chars().count()) {
            return Some(4);
        }
        let next = at + folded[at..].chars().next().map_or(1, char::len_utf8);
        match folded[next..].find(t) {
            Some(more) => at = next + more,
            None => return Some(if t.chars().count() < 3 { 16 } else { 9 }),
        }
    }
}

/// The first letters of its words ("hpq" for HomePane.qml), or one or two slips in a word ("bariloceh").
fn loose_score(name: &str, folded: &str, t: &str) -> Option<u32> {
    let n: Vec<char> = t.chars().collect();
    if n.len() < 3 || !n.iter().all(|c| c.is_alphanumeric()) {
        return None;
    }
    let f: Vec<char> = folded.chars().collect();
    let shape: Vec<char> = name.chars().collect();
    let shape = if shape.len() == f.len() { &shape } else { &f };
    let (mut at, mut last) = (0, None);
    for (i, c) in f.iter().enumerate() {
        if at < n.len() && *c == n[at] && (starts_word(shape, i) || last.is_some_and(|l| l + 1 == i)) {
            last = Some(i);
            at += 1;
        }
    }
    if at == n.len() {
        return Some(40);
    }
    if n.len() < 5 || n.iter().any(|c| c.is_numeric()) {
        return None;
    }
    let slips = if n.len() < 8 { 1 } else { 2 };
    folded.split(|c: char| !c.is_alphanumeric()).filter(|w| w.starts_with(n[0]))
        .filter_map(|w| slipped(&n, &w.chars().take(n.len() + slips).collect::<Vec<_>>(), slips)).min().map(|d| 44 + d as u32)
}

/// Letters missed, added, changed or swapped between a word written and the start of another, up to `most`.
fn slipped(a: &[char], b: &[char], most: usize) -> Option<usize> {
    if b.len() + most < a.len() {
        return None;
    }
    let mut rows: Vec<Vec<usize>> = vec![(0..=b.len()).collect()];
    for i in 1..=a.len() {
        let mut row = vec![i; b.len() + 1];
        for j in 1..=b.len() {
            let same = usize::from(a[i - 1] != b[j - 1]);
            row[j] = (rows[i - 1][j - 1] + same).min(rows[i - 1][j] + 1).min(row[j - 1] + 1);
            if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                row[j] = row[j].min(rows[i - 2][j - 2] + 1);
            }
        }
        rows.push(row);
    }
    rows[a.len()].iter().skip(a.len().saturating_sub(most)).min().copied().filter(|d| *d <= most)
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
    fn any(&self) -> bool {
        !self.kind.is_empty() || self.modified_after > 0.0 || self.min_size > 0 || self.max_size > 0
    }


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


// ---- what is found, in the order asked for

/// The order of the results. Everything found is ranked here, so the best come first whatever the limit.
struct Ranking<'a> {
    by: &'a str,
    desc: bool,
    everything: bool,
    root: &'a Path,
    now: f64,
    visited: HashSet<String>,
}

#[derive(PartialEq, Eq)]
struct Key {
    first: i64,
    text: String,
    path: String,
    flip: bool,
}

impl Ord for Key {
    fn cmp(&self, other: &Self) -> Order {
        let text = util::natural_order(&self.text, &other.text);
        self.first.cmp(&other.first).then(if self.flip { text.reverse() } else { text }).then_with(|| self.path.cmp(&other.path))
    }
}
impl PartialOrd for Key {
    fn partial_cmp(&self, other: &Self) -> Option<Order> {
        Some(self.cmp(other))
    }
}

impl Ranking<'_> {
    /// By relevance: how well the name answers, then the nearer, the newer, and the folders the person goes to.
    fn relevance(&self, score: u32, path: &Path, mtime: f64, dir: bool) -> i64 {
        if self.everything {
            return -(mtime as i64);
        }
        let depth = path.strip_prefix(self.root).unwrap_or(path).components().count().min(8) as i64;
        let days = (self.now - mtime) / 86_400_000.0;
        let age = if days < 1.0 { 0 } else if days < 7.0 { 1 } else if days < 31.0 { 3 } else if days < 365.0 { 5 } else { 7 };
        let known = dir && self.visited.contains(path.to_string_lossy().as_ref());
        score as i64 * 8 + depth + age - i64::from(dir) - i64::from(known) * 12
    }

    fn key(&self, score: u32, path: &Path, folded: String, e: &Value) -> Key {
        let signed = |v: f64| if self.desc { -(v as i64) } else { v as i64 };
        let (first, text) = match self.by {
            "name" => (0, folded),
            "mtime" => (signed(e["mtime"].as_f64().unwrap_or(0.0)), folded),
            "size" => (signed(e["size"].as_f64().unwrap_or(0.0)), folded),
            "kind" => (0, format!("{}\u{1}{folded}", e["kind"].as_str().unwrap_or(""))),
            "ext" => (0, format!("{}\u{1}{folded}", util::split_ext(&folded).1)),
            _ => (self.relevance(score, path, e["mtime"].as_f64().unwrap_or(0.0), e["dir"].as_bool().unwrap_or(false)), folded),
        };
        Key { first, text, path: path.to_string_lossy().into_owned(), flip: self.desc && matches!(self.by, "name" | "kind" | "ext") }
    }
}

const FIRST_LOOK: usize = 200;
const LOOSE: usize = 40;

struct Best {
    limit: usize,
    rows: BTreeMap<Key, Value>,
    loose: BTreeMap<Key, Value>,
    limited: bool,
    changed: bool,
    sent: bool,
    last: Instant,
}

impl Best {
    fn new(limit: usize) -> Self {
        Self { limit, rows: BTreeMap::new(), loose: BTreeMap::new(), limited: false, changed: false, sent: false, last: Instant::now() }
    }

    fn offer(&mut self, key: Key, loose: bool, e: Value) {
        if loose {
            self.loose.insert(key, e);
            if self.loose.len() > LOOSE {
                self.loose.pop_last();
            }
            return;
        }
        if self.rows.len() >= self.limit {
            self.limited = true;
            if self.rows.last_key_value().is_some_and(|(worst, _)| &key >= worst) {
                return;
            }
            self.rows.pop_last();
        }
        self.rows.insert(key, e);
        self.changed = true;
    }

    /// The best so far, whole and in order: the first soon after it starts, then a few times a second while it moves.
    fn publish(&mut self, ctx: &Ctx, token: &str, scanned: usize) {
        if self.last.elapsed() < Duration::from_millis(if self.sent { 220 } else { 50 }) {
            return;
        }
        self.last = Instant::now();
        let mut m = json!({"token": token, "done": false, "scanned": scanned, "count": self.rows.len()});
        if self.changed {
            m["entries"] = self.rows.values().take(FIRST_LOOK).cloned().collect();
            self.changed = false;
            self.sent = true;
        }
        ctx.out.event("search", m);
    }

    fn finish(mut self, ctx: &Ctx, token: &str, scanned: usize, skipped: usize) {
        let mut entries: Vec<Value> = std::mem::take(&mut self.rows).into_values().collect();
        if entries.len() < 12 {
            entries.extend(std::mem::take(&mut self.loose).into_values());
        }
        ctx.out.event("search", json!({"token": token, "count": entries.len(), "entries": entries, "done": true, "scanned": scanned, "limited": self.limited, "skipped": skipped}));
    }
}

fn failed(ctx: &Ctx, token: &str, error: &str) {
    ctx.out.event("search", json!({"token": token, "entries": [], "done": true, "scanned": 0, "error": error}));
}

struct Queue {
    dirs: VecDeque<PathBuf>,
    seen: HashSet<PathBuf>,
    active: usize,
}

struct Asked<'a> {
    token: &'a str,
    hidden: bool,
    recursive: bool,
    heavy: bool,
    limit: usize,
    filter: SearchFilter<'a>,
    rank: Ranking<'a>,
}

pub fn search(ctx: &Ctx, req: &Value, stop: Arc<AtomicBool>) {
    if stop.load(Ordering::Relaxed) { return; }
    let root = PathBuf::from(req["root"].as_str().unwrap_or("/"));
    let text = req["query"].as_str().unwrap_or("").trim();
    let flag = |k: &str| req[k].as_bool().unwrap_or(false);
    let filter = SearchFilter { kind: req["kind"].as_str().unwrap_or(""), modified_after: req["modifiedAfter"].as_f64().unwrap_or(0.0), min_size: req["minSize"].as_u64().unwrap_or(0), max_size: req["maxSize"].as_u64().unwrap_or(0) };
    let content = flag("content") && !text.is_empty();
    let query = Query::new(text);
    let ask = Asked {
        token: req["token"].as_str().unwrap_or(""),
        hidden: flag("hidden"),
        recursive: req["recursive"].as_bool().unwrap_or(true),
        heavy: flag("includeHeavy"),
        limit: req["limit"].as_u64().unwrap_or(2000).clamp(1, 5000) as usize,
        rank: Ranking {
            by: req["sort"].as_str().unwrap_or("relevance"), desc: flag("desc"), everything: text.is_empty(), root: &root,
            now: util::millis(Ok(std::time::SystemTime::now())),
            visited: req["visited"].as_array().into_iter().flatten().filter_map(|p| p.as_str()).map(str::to_string).collect(),
        },
        filter,
    };
    // With no words, the filters alone say what is wanted: every picture of this week.
    if text.is_empty() && !ask.filter.any() {
        ctx.out.event("search", json!({"token": ask.token, "entries": [], "done": true, "scanned": 0}));
        return;
    }
    if let Err(e) = fs::read_dir(&root) {
        failed(ctx, ask.token, &crate::list::error_code(&e));
        return;
    }
    if content {
        contents(ctx, &ask, &query, &root, stop);
    } else if !flag("indexed") || !indexed(ctx, &ask, &query, &stop) {
        // No index on this computer: the disk itself is read.
        crawl(ctx, &ask, &query, &root, stop);
    }
}

fn crawl(ctx: &Ctx, ask: &Asked, query: &Query, root: &Path, stop: Arc<AtomicBool>) {
    let roles = crate::places::roles();
    let work = (Mutex::new(Queue { dirs: VecDeque::from([root.to_path_buf()]), seen: HashSet::from([root.to_path_buf()]), active: 0 }), Condvar::new());
    let best = Mutex::new(Best::new(ask.limit));
    let (scanned, skipped) = (AtomicUsize::new(0), AtomicUsize::new(0));
    let workers = if ask.recursive { std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).clamp(2, 6) } else { 1 };

    std::thread::scope(|s| {
        for _ in 0..workers {
            s.spawn(|| loop {
                let dir = {
                    let (mu, cv) = &work;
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
                let mut fresh = 0usize;
                let mut last = Instant::now();
                let dot_hidden = crate::list::dot_hidden(&dir);
                let trail = util::fold(&dir.strip_prefix(root).unwrap_or(&dir).to_string_lossy());
                if let Ok(rd) = fs::read_dir(&dir) {
                    for item in rd {
                        let Ok(de) = item else { skipped.fetch_add(1, Ordering::Relaxed); continue };
                        if stop.load(Ordering::Relaxed) { break; }
                        let filename = de.file_name();
                        let name = filename.to_string_lossy();
                        if !ask.hidden && (name.starts_with('.') || dot_hidden.contains(name.as_ref())) { continue; }
                        fresh += 1;
                        if ask.recursive && de.file_type().map(|t| t.is_dir()).unwrap_or(false) {
                            let path = de.path();
                            if !excluded(&path, root, ask.heavy) { subdirs.push(path); }
                        }
                        let folded = util::fold(&name);
                        if let Some((score, loose)) = query.score(&name, &folded, &trail) {
                            let path = de.path();
                            if let Some(e) = crate::list::entry(ctx, &path, &roles, &dot_hidden).filter(|e| ask.filter.accepts(e)) {
                                let key = ask.rank.key(score, &path, folded, &e);
                                best.lock().unwrap().offer(key, loose, e);
                            }
                        }
                        if last.elapsed() >= Duration::from_millis(40) {
                            scanned.fetch_add(std::mem::take(&mut fresh), Ordering::Relaxed);
                            best.lock().unwrap().publish(ctx, ask.token, scanned.load(Ordering::Relaxed));
                            last = Instant::now();
                        }
                    }
                } else {
                    skipped.fetch_add(1, Ordering::Relaxed);
                }
                scanned.fetch_add(fresh, Ordering::Relaxed);
                best.lock().unwrap().publish(ctx, ask.token, scanned.load(Ordering::Relaxed));
                let (mu, cv) = &work;
                let mut q = mu.lock().unwrap();
                for sd in subdirs {
                    if q.seen.insert(sd.clone()) { q.dirs.push_back(sd); }
                }
                q.active -= 1;
                cv.notify_all();
            });
        }
    });
    if !stop.load(Ordering::Relaxed) {
        best.into_inner().unwrap().finish(ctx, ask.token, scanned.into_inner(), skipped.into_inner());
    }
}

/// What the person hid in the folders above a path, remembered while a search runs.
#[derive(Default)]
struct Hidden(HashMap<PathBuf, HashSet<String>>);

impl Hidden {
    fn of(&mut self, dir: &Path) -> &HashSet<String> {
        if self.0.len() >= 256 { self.0.clear(); }
        self.0.entry(dir.to_path_buf()).or_insert_with(|| crate::list::dot_hidden(dir))
    }
    fn covers(&mut self, path: &Path, root: &Path, dots: bool) -> bool {
        path.ancestors().take_while(|p| *p != root).any(|p| {
            let name = util::name_of(p);
            dots && name.starts_with('.') || p.parent().is_some_and(|parent| self.of(parent).contains(&name))
        })
    }
}

/// A child whose output is read to the end, unless the search is stopped or has enough: then it is killed.
fn watched<T>(child: &mut std::process::Child, stop: &AtomicBool, read: impl FnOnce(&AtomicBool) -> T) -> (T, Option<i32>) {
    let finished = AtomicBool::new(false);
    std::thread::scope(|scope| {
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
        let out = read(&finished);
        (out, monitor.join().unwrap().and_then(|s| s.code()))
    })
}

/// The names plocate keeps of the whole computer. False when there is no index to read.
fn indexed(ctx: &Ctx, ask: &Asked, query: &Query, stop: &AtomicBool) -> bool {
    use std::io::BufRead;
    use std::os::unix::ffi::OsStringExt;
    use std::process::{Command, Stdio};
    let Ok(mut child) = Command::new("plocate").args(["-0", "--", "/"]).stdout(Stdio::piped()).stderr(Stdio::null()).spawn() else { return false };
    let stdout = child.stdout.take().unwrap();
    let roles = crate::places::roles();
    let base = Path::new("/");
    let mut best = Best::new(ask.limit);
    let mut hides = Hidden::default();
    let (scanned, _) = watched(&mut child, stop, |_| {
        let mut scanned = 0;
        for raw in std::io::BufReader::new(stdout).split(0).map_while(Result::ok) {
            if stop.load(Ordering::Relaxed) { break; }
            let path = PathBuf::from(std::ffi::OsString::from_vec(raw));
            scanned += 1;
            let name = util::name_of(&path);
            let folded = util::fold(&name);
            let trail = if query.want.len() > 1 { path.parent().map(|p| util::fold(&p.to_string_lossy())).unwrap_or_default() } else { String::new() };
            if let Some((score, loose)) = query.score(&name, &folded, &trail) {
                if !excluded(&path, base, ask.heavy) && (ask.hidden || !hides.covers(&path, base, true)) {
                    let e = crate::list::entry(ctx, &path, &roles, hides.of(path.parent().unwrap_or(base)));
                    if let Some(e) = e.filter(|e| ask.filter.accepts(e)) {
                        let key = ask.rank.key(score, &path, folded, &e);
                        best.offer(key, loose, e);
                    }
                }
            }
            if scanned % 256 == 0 { best.publish(ctx, ask.token, scanned); }
        }
        scanned
    });
    if scanned == 0 && !stop.load(Ordering::Relaxed) { return false; }
    if !stop.load(Ordering::Relaxed) { best.finish(ctx, ask.token, scanned, 0); }
    true
}

// ---- inside files

const PAPERS: &str = "*.{pdf,docx,xlsx,pptx,odt,ods,odp,epub}";

/// The words of a file that is not plain text: a PDF through poppler, an office document or a book through its XML.
pub fn text_of(path: &Path) -> String {
    use std::process::{Command, Stdio};
    let run = |program: &str, args: &[&std::ffi::OsStr]| Command::new(program).args(args).stdin(Stdio::null()).stderr(Stdio::null()).output().map(|o| String::from_utf8_lossy(&o.stdout).into_owned()).unwrap_or_default();
    let ext = path.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    let inside = match ext.as_str() {
        "pdf" => return run("pdftotext", &["-q".as_ref(), "-nopgbrk".as_ref(), path.as_os_str(), "-".as_ref()]),
        "docx" => "word/document.xml",
        "xlsx" => "xl/sharedStrings.xml",
        "pptx" => "ppt/slides/slide*.xml",
        "odt" | "ods" | "odp" => "content.xml",
        "epub" => "*.*html",
        _ => return fs::read(path).map(|b| String::from_utf8_lossy(&b).into_owned()).unwrap_or_default(),
    };
    unmarked(&run("bsdtar", &["-xOf".as_ref(), path.as_os_str(), inside.as_ref()]))
}

/// Text without its XML: a paragraph, a cell or a line break ends a line.
fn unmarked(xml: &str) -> String {
    let mut out = String::with_capacity(xml.len() / 4);
    let mut rest = xml;
    while let Some(at) = rest.find('<') {
        out.push_str(&rest[..at]);
        let end = rest[at..].find('>').map_or(rest.len(), |e| at + e + 1);
        let tag = rest[at + 1..end].trim_end_matches('>');
        if matches!(tag.split([' ', '/']).find(|t| !t.is_empty()).unwrap_or(""), "w:p" | "a:p" | "text:p" | "text:h" | "si" | "p" | "br" | "w:br" | "li" | "h1" | "h2" | "h3") && (tag.starts_with('/') || tag.ends_with('/')) {
            out.push('\n');
        }
        rest = &rest[end..];
    }
    out.push_str(rest);
    out.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&apos;", "'").replace("&amp;", "&")
}

/// A word as a pattern that takes its letters with or without their marks.
fn pattern(word: &str) -> String {
    word.chars().map(|c| match c {
        'a' => "[aàáâãäå]".into(),
        'e' => "[eèéêë]".into(),
        'i' => "[iìíîï]".into(),
        'o' => "[oòóôõö]".into(),
        'u' => "[uùúûü]".into(),
        'n' => "[nñ]".into(),
        'c' => "[cç]".into(),
        c if c.is_ascii_punctuation() => format!("\\{c}"),
        c => c.to_string(),
    }).collect()
}

/// The first line that holds the most of the words, when the text holds them all: its number and itself.
fn line_with(text: &str, words: &[String]) -> Option<(usize, String)> {
    let mut left: HashSet<&String> = words.iter().collect();
    let mut found: Option<(usize, usize, &str)> = None;
    for (i, line) in text.lines().enumerate() {
        let folded = util::fold(line);
        let here = words.iter().filter(|w| folded.contains(w.as_str())).inspect(|w| { left.remove(w); }).count();
        if here > found.map_or(0, |f| f.0) { found = Some((here, i + 1, line)); }
    }
    found.filter(|_| left.is_empty()).map(|(_, n, line)| (n, line.to_string()))
}

fn contents(ctx: &Ctx, ask: &Asked, query: &Query, root: &Path, stop: Arc<AtomicBool>) {
    use std::io::BufRead;
    use std::process::{Command, Stdio};
    // A question mark or a star is a letter like any other in a text.
    let words = if query.glob.is_some() { vec![query.whole.clone()] } else { query.want.clone() };
    let Some(longest) = words.iter().max_by_key(|w| w.chars().count()) else { return failed(ctx, ask.token, "norg") };
    let mut cmd = Command::new("rg");
    cmd.args(["--no-config", "--no-ignore", "--json", "--max-count", "1", "--ignore-case", "--max-filesize", "50M", "--max-columns", "300", "--threads", "4"]);
    if let Ok(own) = std::env::current_exe() {
        cmd.env("INIR_FILES_TEXT", "1").arg("--pre").arg(own).args(["--pre-glob", PAPERS]);
    }
    if ask.hidden { cmd.arg("--hidden"); }
    if !ask.recursive { cmd.args(["--max-depth", "1"]); }
    if ask.recursive && !ask.heavy {
        for name in HEAVY { cmd.arg("--glob").arg(format!("!**/{name}/**")); }
    }
    if root == Path::new("/") {
        for path in SKIP { cmd.arg("--glob").arg(format!("!{path}/**")); }
    }
    cmd.arg("--").arg(pattern(longest)).arg(root).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null());
    let Ok(mut child) = cmd.spawn() else { return failed(ctx, ask.token, "norg") };
    let stdout = child.stdout.take().unwrap();
    let roles = crate::places::roles();
    let mut best = Best::new(ask.limit);
    let mut hides = Hidden::default();
    let ((), code) = watched(&mut child, &stop, |finished| {
        for line in std::io::BufReader::new(stdout).lines().map_while(Result::ok) {
            if stop.load(Ordering::Relaxed) || best.rows.len() >= ask.limit {
                best.limited = true;
                finished.store(true, Ordering::Relaxed);
                break;
            }
            let Ok(v) = serde_json::from_str::<Value>(&line) else { continue };
            if v["type"] != "match" { continue; }
            let d = &v["data"];
            let Some(path) = d["path"]["text"].as_str().map(PathBuf::from) else { continue };
            if ask.recursive && excluded(&path, root, ask.heavy) || !ask.hidden && hides.covers(&path, root, false) { continue; }
            let Some(mut e) = crate::list::entry(ctx, &path, &roles, hides.of(path.parent().unwrap_or(root))).filter(|e| ask.filter.accepts(e)) else { continue };
            let paper = !matches!(e["kind"].as_str(), Some("text" | "code" | "executable" | "file"));
            let mut at = (d["line_number"].as_u64().unwrap_or(0) as usize, d["lines"]["text"].as_str().unwrap_or("").to_string());
            if words.len() > 1 || !query.not.is_empty() {
                let text = text_of(&path);
                if !query.not.is_empty() && query.not.iter().any(|w| util::fold(&text).contains(w.as_str())) { continue; }
                let Some(found) = line_with(&text, &words) else { continue };
                at = found;
            }
            e["snippet"] = json!(at.1.trim().chars().take(300).collect::<String>());
            e["line"] = json!(if paper { 0 } else { at.0 });
            let folded = util::fold(&util::name_of(&path));
            let key = ask.rank.key(0, &path, folded, &e);
            best.offer(key, false, e);
            best.publish(ctx, ask.token, 0);
        }
    });
    if !stop.load(Ordering::Relaxed) {
        let partial = !best.limited && !matches!(code, Some(0 | 1));
        best.finish(ctx, ask.token, 0, usize::from(partial));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn score(name: &str, query: &str) -> Option<(u32, bool)> { Query::new(query).score(name, &util::fold(name), "") }
    fn at(name: &str, query: &str) -> u32 { score(name, query).unwrap().0 }
    fn loose(name: &str, query: &str) -> bool { score(name, query).is_some_and(|s| s.1) }

    #[test]
    fn whole_names_then_starts_then_words_then_insides() {
        assert_eq!(at("Informe.pdf", "informe"), 1);
        assert!(at("Informe.pdf", "informe") < at("Informe final.pdf", "informe"));
        assert!(at("Informe final.pdf", "informe") < at("Mi informe.pdf", "informe"));
        assert!(at("Mi informe.pdf", "informe") < at("reinformes.pdf", "informe"));
        assert!(at("xCancion.txt", "cancion") < at("xcancion.txt", "cancion"));
        assert_eq!(at("Árbol.txt", "arbol"), 1);
        assert_eq!(at("Cancio\u{301}n.txt", "cancion"), 1);
    }

    #[test]
    fn initials_and_slips_answer_loosely_and_loose_letters_do_not() {
        assert!(loose("HomePane.qml", "hpq"));
        assert!(loose("Viaje Bariloche 2025", "bariloceh"));
        assert!(loose("factura-agosto.pdf", "fctura"));
        assert!(score("Facultad", "fact").is_none());
        assert!(score("notes.md", "hpq").is_none());
        assert!(score("report.txt", "rp").is_none());
    }

    #[test]
    fn words_can_be_in_the_folders_and_be_left_out() {
        let q = Query::new("fotos 2024 playa");
        assert!(q.score("playa.jpg", "playa.jpg", "fotos/2024").is_some());
        assert!(q.score("playa.jpg", "playa.jpg", "fotos/2023").is_none());
        assert!(q.score("nota.txt", "nota.txt", "fotos/2024/playa").is_none());
        assert!(score("report final.txt", "report -final").is_none());
        assert!(score("report.txt", "report -final").is_some());
        assert!(score("a final report.txt", "\"final report\"").is_some());
        assert!(score("report final.txt", "\"final report\"").is_none());
        assert!(score("a-old.txt", "-old").is_some());
    }

    #[test]
    fn filters_apply_kind_time_and_size() {
        let f = |kind, modified_after, min_size, max_size| SearchFilter { kind, modified_after, min_size, max_size };
        let e = json!({"dir": false, "kind": "pdf", "mtime": 1700000000000.0});
        assert!(f("document", 0.0, 0, 0).accepts(&e));
        assert!(!f("image", 0.0, 0, 0).accepts(&e));
        assert!(!f("", 1800000000000.0, 0, 0).accepts(&e));
        assert!(f("", 0.0, 100, 200).accepts(&json!({"dir":false,"size":100})));
        assert!(!f("", 0.0, 100, 200).accepts(&json!({"dir":false,"size":200})));
        assert!(!f("", 0.0, 100, 200).accepts(&json!({"dir":true,"size":150})));
    }

    #[test]
    fn the_best_stay_when_the_limit_is_met() {
        let rank = Ranking { by: "relevance", desc: false, everything: false, root: Path::new("/r"), now: 0.0, visited: HashSet::new() };
        let mut b = Best::new(1);
        for (score, name) in [(5, "a-report.txt"), (0, "report.txt"), (3, "report2.txt")] {
            let path = Path::new("/r").join(name);
            b.offer(rank.key(score, &path, name.into(), &json!({})), false, json!({"name": name}));
        }
        assert_eq!(b.rows.len(), 1);
        assert_eq!(b.rows.first_key_value().unwrap().1["name"], "report.txt");
        assert!(b.limited);
    }

    #[test]
    fn a_document_reads_as_its_paragraphs() {
        assert_eq!(unmarked("<w:p><w:r><w:t>Hola</w:t></w:r><w:t> a &amp; b</w:t></w:p><w:p>dos</w:p>"), "Hola a & b\ndos\n");
        assert_eq!(line_with("uno\nfactura de agosto\ntotal", &["agosto".into(), "factura".into()]).unwrap().0, 2);
        assert!(line_with("factura", &["agosto".into(), "factura".into()]).is_none());
        assert_eq!(pattern("a.b"), "[aàáâãäå]\\.b");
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
    fn glob_matches_wildcards() {
        assert!(score("IMG_2026.jpg", "img_20??").is_some());
        assert!(score("IMG_20260.jpg", "img_20??").is_none());
        assert!(score("HomePane.qml", "*.qml").is_some());
        assert!(score("notes.md", "*.qml").is_none());
        assert!(!glob_match(&"*a*a*a*a*b".chars().collect::<Vec<_>>(), &"aaaaaaaaaaaaaaaa".chars().collect::<Vec<_>>()));
        assert!(glob_match(&"a?*z".chars().collect::<Vec<_>>(), &"abcz".chars().collect::<Vec<_>>()));
        assert!(glob_match(&"**".chars().collect::<Vec<_>>(), &[]));
    }
}
