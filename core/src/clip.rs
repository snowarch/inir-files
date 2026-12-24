// The clipboard, served the way a file manager is expected to: one copy offered in every form another program may ask
// for. Files go out as a list of addresses (text/uri-list), in the form Nautilus and Dolphin read a cut from, and as
// plain paths for a terminal or a text field; one picture also goes out as the picture itself, so a chat, an editor or
// a browser gets an image and never the text of its address. wl-copy offers a single type, so this speaks the
// compositor's data-control protocol, in a process of its own that outlives the window and ends when something else is
// copied. Where the compositor has no such protocol, wl-copy serves the list of addresses.

use crate::util;
use image::ImageFormat;
use serde_json::{json, Value};
use std::fs::File;
use std::io::{BufRead, BufReader, Cursor, Read, Write};
use std::os::fd::OwnedFd;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Arc;
use wayland_client::globals::{registry_queue_init, GlobalListContents};
use wayland_client::protocol::{wl_registry::WlRegistry, wl_seat::WlSeat};
use wayland_client::{delegate_noop, event_created_child, Connection, Dispatch, QueueHandle};
use wayland_protocols_wlr::data_control::v1::client::{
    zwlr_data_control_device_v1::{self, ZwlrDataControlDeviceV1},
    zwlr_data_control_manager_v1::ZwlrDataControlManagerV1,
    zwlr_data_control_offer_v1::ZwlrDataControlOfferV1,
    zwlr_data_control_source_v1::{self, ZwlrDataControlSourceV1},
};

const TEXTS: [&str; 5] = ["text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "STRING", "TEXT"];

/// What one offered type holds.
#[derive(Clone, Debug, PartialEq)]
enum Body {
    Text(String),
    /// The file as it is.
    File(PathBuf),
    /// The picture as a PNG, made only when somebody asks for it: it is the one type every program takes.
    Png(PathBuf),
}

fn picture(path: &Path) -> Vec<(String, Body)> {
    let Some(format) = image::ImageReader::open(path).ok().and_then(|r| r.with_guessed_format().ok()).and_then(|r| r.format()) else {
        return Vec::new();
    };
    let mut out = vec![(format.to_mime_type().to_string(), Body::File(path.to_path_buf()))];
    if format != ImageFormat::Png && format.reading_enabled() {
        out.push(("image/png".into(), Body::Png(path.to_path_buf())));
    }
    out
}

/// Every form of a copy, the richest first.
fn offers(req: &Value) -> Vec<(String, Body)> {
    let texts = |t: String| TEXTS.iter().map(move |m| (m.to_string(), Body::Text(t.clone())));
    if let Some(t) = req["text"].as_str() {
        return texts(t.to_string()).collect();
    }
    let paths: Vec<PathBuf> = req["paths"].as_array().into_iter().flatten().filter_map(|p| p.as_str()).map(PathBuf::from).collect();
    if paths.is_empty() {
        return Vec::new();
    }
    let cut = req["cut"].as_bool().unwrap_or(false);
    let uris: Vec<String> = paths.iter().map(|p| util::uri(p)).collect();
    let mut out = vec![
        ("text/uri-list".to_string(), Body::Text(uris.join("\r\n") + "\r\n")),
        ("x-special/gnome-copied-files".to_string(), Body::Text(format!("{}\n{}", if cut { "cut" } else { "copy" }, uris.join("\n")))),
    ];
    if cut {
        out.push(("application/x-kde-cutselection".into(), Body::Text("1".into())));
    } else if let [one] = paths.as_slice() {
        // A file being moved is a file; a file being copied may be wanted for what it shows.
        out.extend(picture(one));
    }
    out.extend(texts(paths.iter().map(|p| p.to_string_lossy()).collect::<Vec<_>>().join("\n")));
    out
}

fn png(path: &Path) -> Option<Vec<u8>> {
    use image::{codecs::png, DynamicImage, ImageDecoder};
    let mut decoder = image::ImageReader::open(path).ok()?.with_guessed_format().ok()?.into_decoder().ok()?;
    // A phone's photo lies on its side and says so in its EXIF; a PNG of it has to stand up by itself.
    let turn = decoder.orientation().ok()?;
    let mut img = DynamicImage::from_decoder(decoder).ok()?;
    img.apply_orientation(turn);
    let mut out = Cursor::new(Vec::new());
    img.write_with_encoder(png::PngEncoder::new_with_quality(&mut out, png::CompressionType::Fast, png::FilterType::Sub)).ok()?;
    Some(out.into_inner())
}

fn serve(body: &Body, fd: OwnedFd) {
    let mut to = File::from(fd);
    // The reader may leave at any moment: nothing to tell anybody then.
    let _ = match body {
        Body::Text(t) => to.write_all(t.as_bytes()),
        Body::File(p) => File::open(p).and_then(|mut f| std::io::copy(&mut f, &mut to).map(|_| ())),
        Body::Png(p) => png(p).map_or(Ok(()), |b| to.write_all(&b)),
    };
}

struct Copy {
    offers: Arc<Vec<(String, Body)>>,
    readers: Vec<std::thread::JoinHandle<()>>,
    over: bool,
}

impl Dispatch<WlRegistry, GlobalListContents> for Copy {
    fn event(_: &mut Self, _: &WlRegistry, _: <WlRegistry as wayland_client::Proxy>::Event, _: &GlobalListContents, _: &Connection, _: &QueueHandle<Self>) {}
}
delegate_noop!(Copy: ignore WlSeat);
delegate_noop!(Copy: ignore ZwlrDataControlManagerV1);
delegate_noop!(Copy: ignore ZwlrDataControlOfferV1);

impl Dispatch<ZwlrDataControlDeviceV1, ()> for Copy {
    fn event(state: &mut Self, _: &ZwlrDataControlDeviceV1, event: zwlr_data_control_device_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        // Every selection is announced with an offer, ours included: none is read here, so each is let go.
        match event {
            zwlr_data_control_device_v1::Event::DataOffer { id } => id.destroy(),
            zwlr_data_control_device_v1::Event::Finished => state.over = true,
            _ => {}
        }
    }
    event_created_child!(Copy, ZwlrDataControlDeviceV1, [
        zwlr_data_control_device_v1::EVT_DATA_OFFER_OPCODE => (ZwlrDataControlOfferV1, ()),
    ]);
}

impl Dispatch<ZwlrDataControlSourceV1, ()> for Copy {
    fn event(state: &mut Self, _: &ZwlrDataControlSourceV1, event: zwlr_data_control_source_v1::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        match event {
            zwlr_data_control_source_v1::Event::Send { mime_type, fd } => {
                let offers = state.offers.clone();
                state.readers.retain(|r| !r.is_finished());
                state.readers.push(std::thread::spawn(move || {
                    if let Some((_, body)) = offers.iter().find(|(m, _)| *m == mime_type) {
                        serve(body, fd);
                    }
                }));
            }
            zwlr_data_control_source_v1::Event::Cancelled => state.over = true,
            _ => {}
        }
    }
}

/// The serving process (`inir-files-core --clip`): the request on stdin, "ok" once the copy is in place, then the
/// copy itself until something else is copied.
pub fn main() -> i32 {
    let mut body = String::new();
    if std::io::stdin().read_to_string(&mut body).is_err() {
        return 2;
    }
    let Ok(req) = serde_json::from_str::<Value>(&body) else { return 2 };
    match hold(offers(&req)) {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("clip: {e}");
            1
        }
    }
}

fn hold(offers: Vec<(String, Body)>) -> Result<(), Box<dyn std::error::Error>> {
    let conn = Connection::connect_to_env()?;
    let (globals, mut queue) = registry_queue_init::<Copy>(&conn)?;
    let qh = queue.handle();
    let seat: WlSeat = globals.bind(&qh, 1..=1, ())?;
    let manager: ZwlrDataControlManagerV1 = globals.bind(&qh, 1..=2, ())?;
    let device = manager.get_data_device(&seat, &qh, ());
    let mut state = Copy { offers: Arc::new(offers), readers: Vec::new(), over: false };
    if state.offers.is_empty() {
        device.set_selection(None);
        queue.roundtrip(&mut state)?;
        println!("ok");
        return Ok(());
    }
    let source = manager.create_data_source(&qh, ());
    for (mime, _) in state.offers.iter() {
        source.offer(mime.clone());
    }
    device.set_selection(Some(&source));
    queue.roundtrip(&mut state)?;
    println!("ok");
    while !state.over {
        queue.blocking_dispatch(&mut state)?;
    }
    // A paste under way when the next copy arrives still gets all of its file.
    for reader in state.readers {
        let _ = reader.join();
    }
    Ok(())
}

/// Copies files ("paths", "cut"), a text ("text"), or, with neither, empties the clipboard.
pub fn set(req: &Value) -> Result<Value, String> {
    if native(req) {
        return Ok(json!({}));
    }
    let list = offers(req);
    let mut cmd = Command::new("wl-copy");
    let body = match list.first() {
        Some((mime, Body::Text(t))) => {
            cmd.args(["--type", mime]);
            t.clone()
        }
        _ => {
            cmd.arg("--clear");
            String::new()
        }
    };
    let mut child = cmd.stdin(Stdio::piped()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().map_err(|_| "nowlcopy")?;
    child.stdin.take().unwrap().write_all(body.as_bytes()).map_err(|e| e.to_string())?;
    std::thread::spawn(move || child.wait());
    Ok(json!({}))
}

fn native(req: &Value) -> bool {
    let Ok(me) = std::env::current_exe() else { return false };
    let mut cmd = Command::new(me);
    cmd.arg("--clip").current_dir("/").stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null());
    // Its own session: closing the window must not take the copy with it.
    unsafe {
        cmd.pre_exec(|| {
            libc::setsid();
            Ok(())
        });
    }
    let Ok(mut child) = cmd.spawn() else { return false };
    let sent = child.stdin.take().is_some_and(|mut i| i.write_all(req.to_string().as_bytes()).is_ok());
    let mut line = String::new();
    let placed = sent && child.stdout.take().is_some_and(|o| BufReader::new(o).read_line(&mut line).is_ok()) && line.trim() == "ok";
    std::thread::spawn(move || child.wait());
    placed
}

#[cfg(test)]
mod tests {
    use super::*;

    fn types(req: Value) -> Vec<String> {
        offers(&req).into_iter().map(|(m, _)| m).collect()
    }

    #[test]
    fn a_copied_picture_is_offered_as_a_picture() {
        let dir = std::env::temp_dir().join(format!("inir-files-clip-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let (jpg, shot) = (dir.join("fotografía 1.jpg"), dir.join("shot.png"));
        image::RgbImage::from_pixel(4, 3, image::Rgb([200, 40, 40])).save(&jpg).unwrap();
        image::RgbImage::from_pixel(4, 3, image::Rgb([40, 40, 200])).save(&shot).unwrap();

        let photo = types(json!({"paths": [jpg]}));
        assert!(photo.contains(&"image/jpeg".into()) && photo.contains(&"image/png".into()));
        assert_eq!(types(json!({"paths": [shot]})).iter().filter(|m| *m == "image/png").count(), 1);
        let made = png(&jpg).unwrap();
        assert_eq!(image::guess_format(&made).unwrap(), ImageFormat::Png);
        // Several files, or a file being moved, are files and nothing else.
        assert!(!types(json!({"paths": [jpg, shot]})).iter().any(|m| m.starts_with("image/")));
        assert!(!types(json!({"paths": [shot], "cut": true})).iter().any(|m| m.starts_with("image/")));
        // A text field gets the path a person reads, never an escaped address.
        let plain = offers(&json!({"paths": [jpg]})).into_iter().find(|(m, _)| m == "text/plain").unwrap().1;
        assert_eq!(plain, Body::Text(jpg.to_string_lossy().into_owned()));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_cut_says_so_to_other_file_managers() {
        let cut = offers(&json!({"paths": ["/tmp/a b"], "cut": true}));
        assert!(cut.contains(&("x-special/gnome-copied-files".into(), Body::Text("cut\nfile:///tmp/a%20b".into()))));
        assert!(cut.contains(&("application/x-kde-cutselection".into(), Body::Text("1".into()))));
    }
}
