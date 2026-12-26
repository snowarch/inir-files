// Encrypted volumes the person unlocks. What is made from their files (thumbnails, large renders) never reaches the
// system's disk, where it would stay readable with the volume locked: it goes to the session's runtime folder, which is
// memory, and leaves when the volume does. Without a runtime folder those files get no picture at all.

use crate::util;
use md5::{Digest, Md5};
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

// The runtime folder is shared with the whole session, so what is kept there has a ceiling.
const ROOM: u64 = 128 << 20;

struct Mount {
    at: String,
    fstype: String,
    source: String,
}

fn mounts() -> Vec<Mount> {
    parse(&fs::read_to_string("/proc/self/mountinfo").unwrap_or_default())
}

fn parse(text: &str) -> Vec<Mount> {
    text.lines().filter_map(|l| {
        let (left, right) = l.split_once(" - ")?;
        let mut r = right.split(' ');
        Some(Mount { at: util::unescape_mount(left.split(' ').nth(4)?), fstype: r.next()?.to_string(), source: util::unescape_mount(r.next()?) })
    }).collect()
}

/// The mount a path stands on. The last one listed wins: it covers the ones before it at the same place.
fn holding<'a>(mounts: &'a [Mount], path: &Path) -> Option<&'a Mount> {
    mounts.iter().filter(|m| path.starts_with(&m.at)).max_by_key(|m| m.at.len())
}

/// What encrypts a mount: the dm-crypt device under it, however deep (LVM or RAID on LUKS), or its own folder when a
/// FUSE filesystem does. None for a plain one.
fn lock_of(m: &Mount) -> Option<String> {
    const FUSE: &[&str] = &["fuse.gocryptfs", "fuse.cryfs", "fuse.encfs", "fuse.securefs", "fuse.cryptomator", "ecryptfs"];
    if FUSE.contains(&m.fstype.as_str()) {
        return Some(m.at.clone());
    }
    let dev = fs::canonicalize(&m.source).ok().filter(|p| p.starts_with("/dev"))?;
    crypt_under(dev.file_name()?.to_str()?, 0)
}

fn crypt_under(dev: &str, depth: u8) -> Option<String> {
    let sys = Path::new("/sys/class/block").join(dev);
    let read = |f: &str| fs::read_to_string(sys.join("dm").join(f)).unwrap_or_default();
    if read("uuid").starts_with("CRYPT-") || read("name").starts_with("veracrypt") {
        return Some(dev.to_string());
    }
    if depth > 4 {
        return None;
    }
    fs::read_dir(sys.join("slaves")).ok()?.flatten().find_map(|d| crypt_under(&d.file_name().to_string_lossy(), depth + 1))
}

/// The encrypted volume a path is on, unless the system's cache is behind the same lock.
fn volume<'a>(mounts: &'a [Mount], path: &Path, lock: impl Fn(&Mount) -> Option<String>) -> Option<&'a Mount> {
    let here = holding(mounts, path)?;
    let held = lock(here)?;
    let cache = util::cache_home();
    let real = cache.ancestors().find_map(|p| fs::canonicalize(p).ok()).unwrap_or(cache);
    (holding(mounts, &real).and_then(&lock) != Some(held)).then_some(here)
}

/// Where the unlocked volumes are, for the interface to keep their paths out of what it remembers.
pub fn roots() -> Vec<String> {
    let all = mounts();
    let mut seen = HashSet::new();
    all.iter().filter(|m| volume(&all, Path::new(&m.at), lock_of).is_some_and(|v| v.at == m.at) && seen.insert(m.at.clone()))
        .map(|m| m.at.clone()).collect()
}

fn shelf() -> PathBuf {
    util::runtime_dir().join("inir-files/sealed")
}

fn shelf_of(at: &str) -> PathBuf {
    shelf().join(format!("{:x}", Md5::digest(at.as_bytes())))
}

/// The cache folder for what is made from a file, and whether that is a sealed one.
pub fn cache_for(path: &Path) -> (PathBuf, bool) {
    let all = mounts();
    match volume(&all, path, lock_of) {
        Some(m) => (shelf_of(&m.at), true),
        None => (util::cache_home(), false),
    }
}

/// Counts what was just written and lets the oldest go past the ceiling.
pub fn wrote(file: &Path) {
    static USED: AtomicU64 = AtomicU64::new(0);
    let size = fs::metadata(file).map(|m| m.len()).unwrap_or(0);
    if USED.fetch_add(size, Ordering::Relaxed) + size <= ROOM {
        return;
    }
    let mut found = Vec::new();
    collect(&shelf(), &mut found);
    found.sort();
    let mut left: u64 = found.iter().map(|(_, n, _)| n).sum();
    for (_, n, p) in found {
        if left <= ROOM / 2 {
            break;
        }
        if fs::remove_file(p).is_ok() {
            left -= n;
        }
    }
    USED.store(left, Ordering::Relaxed);
}

fn collect(dir: &Path, out: &mut Vec<(std::time::SystemTime, u64, PathBuf)>) {
    for de in fs::read_dir(dir).into_iter().flatten().flatten() {
        let Ok(meta) = de.metadata() else { continue };
        if meta.is_dir() {
            collect(&de.path(), out);
        } else {
            out.push((meta.modified().unwrap_or(std::time::UNIX_EPOCH), meta.len(), de.path()));
        }
    }
}

/// Drops what was kept for volumes that are locked now.
pub fn sweep(roots: &[String]) {
    let keep: HashSet<PathBuf> = roots.iter().map(|r| shelf_of(r)).collect();
    for de in fs::read_dir(shelf()).into_iter().flatten().flatten() {
        if !keep.contains(&de.path()) {
            let _ = fs::remove_dir_all(de.path());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const INFO: &str = "22 1 8:2 / / rw shared:1 - ext4 /dev/sda2 rw\n\
        90 22 254:3 / /run/media/a/My\\040Vault rw shared:9 - ext4 /dev/mapper/luks-1 rw\n\
        91 22 8:17 / /run/media/a/Stick rw shared:9 - vfat /dev/sdb1 rw\n";

    fn lock(m: &Mount) -> Option<String> {
        m.source.contains("luks").then(|| m.source.clone())
    }

    #[test]
    fn only_an_encrypted_volume_is_sealed() {
        let all = parse(INFO);
        let on = |p: &str| volume(&all, Path::new(p), lock).map(|m| m.at.clone());
        assert_eq!(on("/run/media/a/My Vault/photos/a.jpg").as_deref(), Some("/run/media/a/My Vault"));
        assert_eq!(on("/run/media/a/My Vault 2/a.jpg"), None);
        assert_eq!(on("/run/media/a/Stick/a.jpg"), None);
    }

    #[test]
    fn a_volume_behind_the_systems_own_lock_is_not() {
        let all = parse(INFO);
        assert!(volume(&all, Path::new("/run/media/a/My Vault/a.jpg"), |_| Some("one".into())).is_none());
    }
}
