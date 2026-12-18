//! Label step (Workflow C): recordings, their audio and the boxes drawn on them.
//!
//! Audio: each recording is decoded once with the runtime's ffmpeg into a mono 16-bit PCM
//! cache file (`<app data>/label_cache/<key>.pcm`, with a small JSON sidecar), so any window
//! of it can be read at once by byte offset, whatever the format (wav, flac, mp3, ogg, m4a),
//! and boxes land exactly where they were drawn. The key comes from the path, size and
//! modified time, so a changed file is decoded again. Durations for the recordings list come
//! from ffprobe, without starting R.
//!
//! Boxes: written straight to `<label_dir>/annotations.csv` (pamline's canonical columns, plus
//! any other columns the file already had) and the recordings list to `session.yml`, the same
//! two files pamline's `pam_label_app()` uses, so the same folder opens in R too. Saves go to a
//! temporary file that is then renamed, so a crash never leaves a half-written file. Reading
//! and checking tables from other software stays in R (the label_* jobs).

use serde::{Deserialize, Serialize};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use tauri::{AppHandle, Manager};

use crate::runtime::Runtime;

const ANNOTATIONS_FILE: &str = "annotations.csv";
const SESSION_FILE: &str = "session.yml";
/// pamline's pam_label_columns(), in its order.
pub const COLUMNS: [&str; 16] = [
    "file", "start_s", "end_s", "low_hz", "high_hz", "common_name", "scientific_name", "sound_type",
    "sex", "life_stage", "confidence", "notes", "source", "annotator", "created", "id",
];

// ---------------------------------------------------------------- audio

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Probe {
    pub path: String,
    pub ok: bool,
    pub duration: f64,
    pub sample_rate: u32,
    pub channels: u32,
    pub message: Option<String>,
}

/// Duration, sample rate and channels of each recording (ffprobe).
#[tauri::command]
pub async fn label_probe(app: AppHandle, paths: Vec<String>) -> Result<Vec<Probe>, String> {
    let rt = Runtime::locate(&app)?;
    let allowed: Vec<bool> = {
        let scope = app.state::<crate::scope::Scope>();
        paths.iter().map(|p| scope.contains(Path::new(p))).collect()
    };
    tauri::async_runtime::spawn_blocking(move || {
        paths
            .iter()
            .zip(allowed)
            .map(|(p, ok)| if ok { probe(&rt, p) } else { refused_probe(p) })
            .collect()
    })
        .await
        .map_err(|e| e.to_string())
}

fn refused_probe(path: &str) -> Probe {
    Probe { path: path.to_string(), ok: false, duration: 0.0, sample_rate: 0, channels: 0, message: Some("not in the open project or a place you chose".into()) }
}

fn probe(rt: &Runtime, path: &str) -> Probe {
    let fail = |m: String| Probe { path: path.to_string(), ok: false, duration: 0.0, sample_rate: 0, channels: 0, message: Some(m) };
    if !Path::new(path).is_file() {
        return fail("file not found".into());
    }
    let out = rt
        .tool_command("ffprobe")
        .args(["-v", "error", "-select_streams", "a:0", "-show_entries", "stream=sample_rate,channels:format=duration", "-of", "json"])
        .arg(path)
        .stdin(Stdio::null())
        .output();
    match out {
        Ok(o) if o.status.success() => parse_probe(path, &String::from_utf8_lossy(&o.stdout)),
        Ok(o) => fail(String::from_utf8_lossy(&o.stderr).trim().to_string()),
        Err(e) => fail(format!("ffprobe could not run: {e}")),
    }
}

pub fn parse_probe(path: &str, json: &str) -> Probe {
    let v: serde_json::Value = serde_json::from_str(json).unwrap_or_default();
    let num = |x: &serde_json::Value| -> f64 {
        x.as_f64().or_else(|| x.as_str().and_then(|s| s.parse::<f64>().ok())).unwrap_or(0.0)
    };
    let stream = &v["streams"][0];
    let duration = num(&v["format"]["duration"]);
    let sample_rate = num(&stream["sample_rate"]) as u32;
    let channels = num(&stream["channels"]) as u32;
    let ok = sample_rate > 0 && duration > 0.0;
    Probe {
        path: path.to_string(),
        ok,
        duration,
        sample_rate,
        channels,
        message: if ok { None } else { Some("no audio stream found".into()) },
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct CacheInfo {
    /// the cache file's name without extension (hex), used to read windows
    pub key: String,
    pub path: String,
    pub size: u64,
    pub mtime: u64,
    pub sample_rate: u32,
    pub frames: u64,
    pub duration: f64,
}

fn cache_dir(app: &AppHandle) -> Result<PathBuf, String> {
    let dir = crate::runtime::plain(app.path().app_data_dir().map_err(|e| e.to_string())?.join("label_cache"));
    std::fs::create_dir_all(&dir).map_err(|e| format!("cannot create {}: {e}", dir.display()))?;
    Ok(dir)
}

/// 64-bit FNV-1a: stable across runs and Rust versions (the std hasher is not).
pub fn fnv64(text: &str) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in text.as_bytes() {
        h ^= *b as u64;
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    h
}

pub fn cache_key(path: &str, size: u64, mtime: u64) -> String {
    format!("{:016x}", fnv64(&format!("{path}|{size}|{mtime}")))
}

fn file_stamp(path: &str) -> Result<(u64, u64), String> {
    let meta = std::fs::metadata(path).map_err(|e| format!("cannot read {path}: {e}"))?;
    let mtime = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0);
    Ok((meta.len(), mtime))
}

/// Decode a recording into the cache (once) and say where its samples are.
#[tauri::command]
pub async fn label_prepare(app: AppHandle, path: String) -> Result<CacheInfo, String> {
    app.state::<crate::scope::Scope>().check(Path::new(&path))?;
    let rt = Runtime::locate(&app)?;
    let dir = cache_dir(&app)?;
    tauri::async_runtime::spawn_blocking(move || prepare(&rt, &dir, &path))
        .await
        .map_err(|e| e.to_string())?
}

fn prepare(rt: &Runtime, dir: &Path, path: &str) -> Result<CacheInfo, String> {
    let (size, mtime) = file_stamp(path)?;
    let key = cache_key(path, size, mtime);
    let sidecar = dir.join(format!("{key}.json"));
    let pcm = dir.join(format!("{key}.pcm"));
    if let Ok(text) = std::fs::read_to_string(&sidecar) {
        if let Ok(info) = serde_json::from_str::<CacheInfo>(&text) {
            if pcm.metadata().map(|m| m.len() == info.frames * 2).unwrap_or(false) {
                return Ok(info);
            }
        }
    }
    let p = probe(rt, path);
    if !p.ok {
        return Err(format!("{} cannot be read: {}", path, p.message.unwrap_or_default()));
    }
    let part = dir.join(format!("{key}.pcm.part"));
    let out = rt
        .tool_command("ffmpeg")
        .args(["-nostdin", "-v", "error", "-y", "-i"])
        .arg(path)
        .args(["-vn", "-ac", "1", "-c:a", "pcm_s16le", "-f", "s16le"])
        .arg(&part)
        .stdin(Stdio::null())
        .output()
        .map_err(|e| format!("ffmpeg could not run: {e}"))?;
    if !out.status.success() {
        let _ = std::fs::remove_file(&part);
        return Err(format!("{} could not be decoded: {}", path, String::from_utf8_lossy(&out.stderr).trim()));
    }
    std::fs::rename(&part, &pcm).map_err(|e| format!("cannot save {}: {e}", pcm.display()))?;
    let frames = pcm.metadata().map(|m| m.len() / 2).unwrap_or(0);
    let info = CacheInfo {
        key,
        path: path.to_string(),
        size,
        mtime,
        sample_rate: p.sample_rate,
        frames,
        duration: frames as f64 / p.sample_rate.max(1) as f64,
    };
    std::fs::write(&sidecar, serde_json::to_vec(&info).unwrap_or_default()).map_err(|e| e.to_string())?;
    Ok(info)
}

/// The samples (16-bit little-endian, mono) of one window of a decoded recording.
#[tauri::command]
pub fn label_read_window(app: AppHandle, key: String, start_frame: u64, n_frames: u64) -> Result<tauri::ipc::Response, String> {
    let dir = cache_dir(&app)?;
    read_window(&dir, &key, start_frame, n_frames).map(tauri::ipc::Response::new)
}

pub fn read_window(dir: &Path, key: &str, start_frame: u64, n_frames: u64) -> Result<Vec<u8>, String> {
    if key.is_empty() || !key.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err("not a cache key".into());
    }
    let pcm = dir.join(format!("{key}.pcm"));
    let mut f = std::fs::File::open(&pcm).map_err(|e| format!("cannot open {}: {e}", pcm.display()))?;
    let total = f.metadata().map(|m| m.len()).unwrap_or(0) / 2;
    let start = start_frame.min(total);
    let n = n_frames.min(total - start).min(48_000 * 60 * 30); // at most 30 minutes at once
    f.seek(SeekFrom::Start(start * 2)).map_err(|e| e.to_string())?;
    let mut buf = vec![0u8; (n * 2) as usize];
    f.read_exact(&mut buf).map_err(|e| e.to_string())?;
    Ok(buf)
}

#[derive(Debug, Clone, Serialize)]
pub struct CacheSize {
    pub dir: String,
    pub bytes: u64,
    pub files: u64,
}

/// How much space the decoded recordings take.
#[tauri::command]
pub fn label_cache_size(app: AppHandle) -> Result<CacheSize, String> {
    let dir = cache_dir(&app)?;
    let (mut bytes, mut files) = (0u64, 0u64);
    for e in std::fs::read_dir(&dir).map_err(|e| e.to_string())?.flatten() {
        if e.path().extension().and_then(|x| x.to_str()) == Some("pcm") {
            bytes += e.metadata().map(|m| m.len()).unwrap_or(0);
            files += 1;
        }
    }
    Ok(CacheSize { dir: dir.display().to_string(), bytes, files })
}

/// Delete the decoded recordings (they are made again when a recording is opened).
#[tauri::command]
pub fn label_clear_cache(app: AppHandle) -> Result<(), String> {
    let dir = cache_dir(&app)?;
    for e in std::fs::read_dir(&dir).map_err(|e| e.to_string())?.flatten() {
        let p = e.path();
        let ext = p.extension().and_then(|x| x.to_str()).unwrap_or("");
        if matches!(ext, "pcm" | "json" | "part") {
            let _ = std::fs::remove_file(p);
        }
    }
    Ok(())
}

const AUDIO_EXT: &[&str] = &["wav", "flac", "mp3", "ogg", "m4a", "aac", "opus", "wma", "aif", "aiff"];

/// Audio files among dropped or chosen paths: files are kept if they are audio, folders are
/// searched (with their sub-folders). Sorted by path, at most 5000.
#[tauri::command]
pub fn label_list_audio(app: AppHandle, paths: Vec<String>) -> Vec<String> {
    list_audio(&app.state::<crate::scope::Scope>(), paths)
}

/// The same, with the places the app may read given.
pub fn list_audio(scope: &crate::scope::Scope, paths: Vec<String>) -> Vec<String> {
    let mut out = Vec::new();
    for p in paths.into_iter().filter(|p| scope.contains(Path::new(p))) {
        collect_audio(Path::new(&p), 0, &mut out);
    }
    out.sort();
    out.dedup();
    out.truncate(5000);
    out
}

fn collect_audio(p: &Path, depth: usize, out: &mut Vec<String>) {
    if out.len() >= 5000 || depth > 8 {
        return;
    }
    if p.is_dir() {
        if let Ok(rd) = std::fs::read_dir(p) {
            let mut entries: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
            entries.sort();
            for e in entries {
                collect_audio(&e, depth + 1, out);
            }
        }
    } else if p.is_file() {
        let ext = p.extension().and_then(|x| x.to_str()).unwrap_or("").to_ascii_lowercase();
        if AUDIO_EXT.contains(&ext.as_str()) {
            out.push(p.display().to_string());
        }
    }
}

// ---------------------------------------------------------------- boxes and session

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct Table {
    pub columns: Vec<String>,
    pub rows: Vec<Vec<String>>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Recording {
    pub path: String,
    pub name: String,
    pub done: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct Session {
    pub recordings: Vec<Recording>,
    pub current: String,
    /// display settings (window_s, max_hz, ...) as YAML scalars (unquoted), kept so pam_label_app() finds its own
    #[serde(default)]
    pub settings: std::collections::BTreeMap<String, String>,
}

#[derive(Debug, Clone, Serialize)]
pub struct LabelProject {
    pub label_dir: String,
    pub annotations: Table,
    pub session: Session,
    pub exists: bool,
}

/// The boxes and recordings of a label folder (empty when there is none yet).
#[tauri::command]
pub fn label_load(app: AppHandle, label_dir: String) -> Result<LabelProject, String> {
    let dir = PathBuf::from(&label_dir);
    let scope = app.state::<crate::scope::Scope>();
    scope.check(&dir)?;
    let ann = dir.join(ANNOTATIONS_FILE);
    let annotations = if ann.is_file() { read_table(&ann)? } else { Table { columns: COLUMNS.iter().map(|c| c.to_string()).collect(), rows: vec![] } };
    let session = std::fs::read_to_string(dir.join(SESSION_FILE)).map(|t| parse_session(&t)).unwrap_or_default();
    for r in &session.recordings {
        scope.allow(Path::new(&r.path)); // recordings listed in the project's own label folder
    }
    Ok(LabelProject { label_dir, annotations, session, exists: ann.is_file() })
}

/// Save the boxes (every row, in the given columns) to annotations.csv.
#[tauri::command]
pub fn label_save_annotations(app: AppHandle, label_dir: String, table: Table) -> Result<(), String> {
    app.state::<crate::scope::Scope>().check(Path::new(&label_dir))?;
    write_table(&PathBuf::from(label_dir).join(ANNOTATIONS_FILE), &table)
}

/// Save the recordings list to session.yml.
#[tauri::command]
pub fn label_save_session(app: AppHandle, label_dir: String, session: Session) -> Result<(), String> {
    let scope = app.state::<crate::scope::Scope>();
    scope.check(Path::new(&label_dir))?;
    if let Some(r) = session.recordings.iter().find(|r| !scope.contains(Path::new(&r.path))) {
        return Err(format!("not in the open project or a place you chose: {}", r.path));
    }
    let path = PathBuf::from(label_dir).join(SESSION_FILE);
    atomic_write(&path, session_yaml(&session).as_bytes())
}

pub fn read_table(path: &Path) -> Result<Table, String> {
    let mut reader = csv::ReaderBuilder::new()
        .flexible(true)
        .from_path(path)
        .map_err(|e| format!("cannot read {}: {e}", path.display()))?;
    let mut columns: Vec<String> = reader.headers().map_err(|e| e.to_string())?.iter().map(|h| h.trim_start_matches('\u{feff}').to_string()).collect();
    for c in COLUMNS {
        if !columns.iter().any(|h| h == c) {
            columns.push(c.to_string());
        }
    }
    let n = columns.len();
    let mut rows = Vec::new();
    for record in reader.records() {
        let record = record.map_err(|e| e.to_string())?;
        let mut row: Vec<String> = record.iter().map(|v| if v == "NA" { String::new() } else { v.to_string() }).collect();
        row.resize(n, String::new());
        rows.push(row);
    }
    Ok(Table { columns, rows })
}

pub fn write_table(path: &Path, table: &Table) -> Result<(), String> {
    for c in COLUMNS {
        if !table.columns.iter().any(|h| h == c) {
            return Err(format!("the annotation table has no column {c}"));
        }
    }
    let mut out = csv::Writer::from_writer(Vec::new());
    out.write_record(&table.columns).map_err(|e| e.to_string())?;
    for row in &table.rows {
        let mut r = row.clone();
        r.resize(table.columns.len(), String::new());
        out.write_record(&r).map_err(|e| e.to_string())?;
    }
    let bytes = out.into_inner().map_err(|e| e.to_string())?;
    atomic_write(path, &bytes)
}

fn atomic_write(path: &Path, bytes: &[u8]) -> Result<(), String> {
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir).map_err(|e| format!("cannot create {}: {e}", dir.display()))?;
    }
    let mut tmp = path.as_os_str().to_owned();
    tmp.push(".part");
    let tmp = PathBuf::from(tmp);
    std::fs::write(&tmp, bytes).map_err(|e| format!("cannot write {}: {e}", tmp.display()))?;
    // rename replaces an existing file (also on Windows), so the old file is never deleted first
    std::fs::rename(&tmp, path).map_err(|e| format!("cannot save {}: {e}", path.display()))
}

/// A YAML double-quoted string (valid JSON string syntax is valid YAML).
fn yq(s: &str) -> String {
    serde_json::to_string(s).unwrap_or_else(|_| "\"\"".into())
}

/// session.yml as pam_label_app() writes it (version, recordings, settings, current).
pub fn session_yaml(s: &Session) -> String {
    let mut out = String::from("version: 1\n");
    if s.recordings.is_empty() {
        out.push_str("recordings: []\n");
    } else {
        out.push_str("recordings:\n");
        for r in &s.recordings {
            out.push_str(&format!("- path: {}\n  name: {}\n  done: {}\n", yq(&r.path), yq(&r.name), if r.done { "yes" } else { "no" }));
        }
    }
    if s.settings.is_empty() {
        out.push_str("settings: {}\n");
    } else {
        out.push_str("settings:\n");
        for (k, v) in &s.settings {
            let plain = !v.is_empty() && v.parse::<f64>().is_ok();
            let flag = matches!(v.as_str(), "yes" | "no" | "true" | "false");
            out.push_str(&format!("  {}: {}\n", k, if plain || flag { v.clone() } else { yq(v) }));
        }
    }
    out.push_str(&format!("current: {}\n", yq(&s.current)));
    out
}

/// One YAML scalar: plain, 'single' or "double" quoted.
fn unquote(v: &str) -> String {
    let v = v.trim();
    if v.len() >= 2 && v.starts_with('"') && v.ends_with('"') {
        return serde_json::from_str::<String>(v).unwrap_or_else(|_| v[1..v.len() - 1].to_string());
    }
    if v.len() >= 2 && v.starts_with('\'') && v.ends_with('\'') {
        return v[1..v.len() - 1].replace("''", "'");
    }
    if v == "~" || v == "null" {
        return String::new();
    }
    v.to_string()
}

/// The recordings list and current recording of a session.yml written by pam_label_app()
/// (R's yaml package) or by this app. Other keys are not needed here.
pub fn parse_session(text: &str) -> Session {
    let mut s = Session::default();
    let mut in_recs = false;
    let mut in_settings = false;
    let mut cur: Option<Recording> = None;
    for raw in text.lines() {
        let line = raw.trim_end();
        if line.is_empty() {
            continue;
        }
        let top = !line.starts_with(' ') && !line.starts_with('-');
        if top {
            if let Some(r) = cur.take() {
                s.recordings.push(r);
            }
            in_recs = line.starts_with("recordings:");
            in_settings = line.starts_with("settings:");
            if let Some(v) = line.strip_prefix("current:") {
                s.current = unquote(v);
            }
            continue;
        }
        if in_settings {
            if let Some((k, v)) = line.trim_start().split_once(':') {
                let k = k.trim();
                if !k.is_empty() && !v.trim().is_empty() && line.starts_with("  ") && !line.starts_with("   ") {
                    s.settings.insert(k.to_string(), unquote(v));
                }
            }
            continue;
        }
        if !in_recs {
            continue;
        }
        let item = line.trim_start();
        let (start_new, kv) = match item.strip_prefix("- ") {
            Some(rest) => (true, rest),
            None => (false, item),
        };
        if start_new {
            if let Some(r) = cur.take() {
                s.recordings.push(r);
            }
            cur = Some(Recording { path: String::new(), name: String::new(), done: false });
        }
        if let (Some(r), Some((k, v))) = (cur.as_mut(), kv.split_once(':')) {
            match k.trim() {
                "path" => r.path = unquote(v),
                "name" => r.name = unquote(v),
                "done" => r.done = matches!(unquote(v).to_ascii_lowercase().as_str(), "yes" | "true" | "y" | "on"),
                _ => {}
            }
        }
    }
    if let Some(r) = cur.take() {
        s.recordings.push(r);
    }
    for r in s.recordings.iter_mut() {
        if r.name.is_empty() {
            r.name = Path::new(&r.path).file_name().and_then(|n| n.to_str()).unwrap_or("").to_string();
        }
    }
    s.recordings.retain(|r| !r.path.is_empty());
    s
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("pamline-label-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn reads_the_session_r_writes() {
        // as yaml::write_yaml() writes it, with quoting where R's yaml needs it
        let text = "version: 1\nrecordings:\n- path: E:/GNI/a b/A1.wav\n  name: A1.wav\n  done: yes\n- path: 'E:/x/it''s.flac'\n  name: it's.flac\n  done: no\nsettings:\n  window_s: 30.0\n  max_khz: 12.0\ncurrent: A1.wav\n";
        let s = parse_session(text);
        assert_eq!(s.recordings.len(), 2);
        assert_eq!(s.recordings[0], Recording { path: "E:/GNI/a b/A1.wav".into(), name: "A1.wav".into(), done: true });
        assert_eq!(s.recordings[1].path, "E:/x/it's.flac");
        assert_eq!(s.settings.get("window_s").map(String::as_str), Some("30.0"));
        assert_eq!(s.settings.get("max_khz").map(String::as_str), Some("12.0"));
        assert!(!s.recordings[1].done);
        assert_eq!(s.current, "A1.wav");
    }

    #[test]
    fn audio_files_are_found_in_folders() {
        let dir = temp_dir("list");
        std::fs::create_dir_all(dir.join("sub")).unwrap();
        for f in ["a.WAV", "b.txt", "sub/c.flac"] {
            std::fs::write(dir.join(f), b"x").unwrap();
        }
        let scope = crate::scope::Scope::default();
        let outside = list_audio(&scope, vec![dir.display().to_string()]);
        assert!(outside.is_empty(), "a folder nobody chose is not searched");
        scope.allow(&dir);
        let found = list_audio(&scope, vec![dir.display().to_string(), dir.join("b.txt").display().to_string()]);
        let names: Vec<String> = found.iter().map(|p| Path::new(p).file_name().unwrap().to_string_lossy().to_string()).collect();
        assert_eq!(names, vec!["a.WAV", "c.flac"]);
    }

    #[test]
    fn session_round_trips() {
        let s = Session {
            recordings: vec![
                Recording { path: "C:\\data\\\"odd\" name.wav".into(), name: "\"odd\" name.wav".into(), done: false },
                Recording { path: "/home/u/rec: 1.flac".into(), name: "rec: 1.flac".into(), done: true },
            ],
            current: "rec: 1.flac".into(),
            settings: [("window_s".to_string(), "30.0".to_string()), ("palette".to_string(), "grey".to_string())].into_iter().collect(),
        };
        assert_eq!(parse_session(&session_yaml(&s)), s);
        assert_eq!(parse_session(&session_yaml(&Session::default())), Session::default());
        assert_eq!(parse_session("version: 1\nrecordings: []\nsettings: {}\ncurrent: ''\n"), Session::default());
    }

    #[test]
    fn annotations_keep_extra_columns_and_add_missing_ones() {
        let dir = temp_dir("ann");
        let path = dir.join(ANNOTATIONS_FILE);
        std::fs::write(&path, "\u{feff}file,start_s,end_s,low_hz,high_hz,common_name,id,my_col\nA1.wav,1.5,2,1000,4000,\"Sunbird, Crimson\",x1,keep me\nA1.wav,3,4,NA,NA,NA,x2,\n").unwrap();
        let t = read_table(&path).unwrap();
        assert_eq!(&t.columns[..8], &["file", "start_s", "end_s", "low_hz", "high_hz", "common_name", "id", "my_col"]);
        assert_eq!(t.columns.len(), 8 + 9, "the canonical columns the file lacked are added");
        assert_eq!(t.rows[0][5], "Sunbird, Crimson");
        assert_eq!(t.rows[1][3], "", "NA is read as empty");
        assert_eq!(t.rows[0].len(), t.columns.len());

        write_table(&path, &t).unwrap();
        let again = read_table(&path).unwrap();
        assert_eq!(again, t);
        assert!(!dir.join("annotations.csv.part").exists());
    }

    #[test]
    fn a_table_without_the_canonical_columns_is_refused() {
        let dir = temp_dir("bad");
        let t = Table { columns: vec!["file".into()], rows: vec![] };
        assert!(write_table(&dir.join(ANNOTATIONS_FILE), &t).is_err());
    }

    #[test]
    fn probe_output_is_read() {
        let p = parse_probe("a.wav", r#"{"streams":[{"sample_rate":"48000","channels":2}],"format":{"duration":"61.250000"}}"#);
        assert!(p.ok);
        assert_eq!((p.sample_rate, p.channels), (48000, 2));
        assert!((p.duration - 61.25).abs() < 1e-9);
        assert!(!parse_probe("x.txt", "{}").ok);
    }

    #[test]
    fn windows_are_read_by_frame_and_clipped_at_the_end() {
        let dir = temp_dir("pcm");
        let samples: Vec<u8> = (0..100i16).flat_map(|v| v.to_le_bytes()).collect();
        std::fs::write(dir.join("00ff.pcm"), &samples).unwrap();
        let w = read_window(&dir, "00ff", 10, 5).unwrap();
        assert_eq!(w, (10..15i16).flat_map(|v| v.to_le_bytes()).collect::<Vec<u8>>());
        assert_eq!(read_window(&dir, "00ff", 98, 10).unwrap().len(), 4);
        assert_eq!(read_window(&dir, "00ff", 500, 10).unwrap().len(), 0);
        assert!(read_window(&dir, "../secret", 0, 1).is_err(), "only cache keys are read");
    }

    #[test]
    fn cache_keys_are_stable_and_change_with_the_file() {
        assert_eq!(cache_key("a.wav", 10, 5), cache_key("a.wav", 10, 5));
        assert_ne!(cache_key("a.wav", 10, 5), cache_key("a.wav", 10, 6));
        assert_eq!(fnv64(""), 0xcbf2_9ce4_8422_2325);
        assert_eq!(cache_key("a", 1, 1).len(), 16);
    }
}
