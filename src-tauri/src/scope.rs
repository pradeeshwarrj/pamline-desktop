//! Which files and folders the window may read or write through the app's own commands.
//!
//! The window may only name places that came from somewhere it cannot fake:
//!   - a file or folder the user chose in a file dialog (the dialogs run here, in Rust),
//!   - a file or folder the user dropped on the window,
//!   - a path the analysis engine (R) reported for the open project (its folder,
//!     settings file, output folders, validation and plots folders, ...),
//!   - a recording listed in the label folder's session file.
//!
//! The commands that save answers, read or write the label folder, list or decode
//! recordings, or let the window show clips and plots check every path against these.
//! A path inside an allowed folder is allowed; ".." is never accepted.

use serde_json::Value;
use std::path::{Component, Path, PathBuf};
use std::sync::Mutex;
use tauri::{AppHandle, Manager, Runtime as TauriRuntime};
use tauri_plugin_dialog::DialogExt;

#[derive(Default)]
pub struct Scope {
    roots: Mutex<Vec<PathBuf>>,
}

impl Scope {
    /// Allow `path` (and, for a folder, everything inside it).
    pub fn allow(&self, path: &Path) {
        let Some(p) = normalize(path) else { return };
        if too_broad(&p) {
            return;
        }
        let mut roots = self.roots.lock().unwrap();
        if !roots.iter().any(|r| p.starts_with(r)) {
            roots.retain(|r| !r.starts_with(&p));
            roots.push(p);
        }
    }

    pub fn contains(&self, path: &Path) -> bool {
        let Some(p) = normalize(path) else { return false };
        self.roots.lock().unwrap().iter().any(|r| p.starts_with(r))
    }

    /// Ok if `path` is allowed, otherwise an error to show.
    pub fn check(&self, path: &Path) -> Result<(), String> {
        if self.contains(path) {
            Ok(())
        } else {
            Err(format!(
                "pamline only works with files in the open project or in places you chose: {}",
                path.display()
            ))
        }
    }

    /// Allow every absolute path in an event the analysis engine printed.
    pub fn allow_from_event(&self, event: &Value) {
        let mut found = Vec::new();
        collect_paths(event, &mut found);
        for p in found {
            self.allow(Path::new(&p));
        }
    }
}

/// An absolute path as R or a dialog writes it (C:/..., C:\..., \\server\..., /home/...).
fn looks_absolute(s: &str) -> bool {
    let b = s.as_bytes();
    (b.len() >= 3 && b[0].is_ascii_alphabetic() && b[1] == b':' && (b[2] == b'/' || b[2] == b'\\'))
        || s.starts_with("\\\\")
        || (s.starts_with('/') && !s.starts_with("//"))
}

fn collect_paths(v: &Value, out: &mut Vec<String>) {
    match v {
        Value::String(s) if looks_absolute(s) && !s.contains('\n') => out.push(s.clone()),
        Value::Array(a) => a.iter().for_each(|x| collect_paths(x, out)),
        Value::Object(o) => o.values().for_each(|x| collect_paths(x, out)),
        _ => {}
    }
}

/// The path, absolute, with symbolic links resolved where it exists; None for a
/// relative path or one that uses "..".
pub fn normalize(path: &Path) -> Option<PathBuf> {
    if !path.is_absolute() || path.components().any(|c| matches!(c, Component::ParentDir)) {
        return None;
    }
    // resolve the longest part that exists (a file to be written may not exist yet)
    let mut existing = path.to_path_buf();
    let mut rest: Vec<std::ffi::OsString> = Vec::new();
    let base = loop {
        if let Ok(c) = dunce::canonicalize(&existing) {
            break c;
        }
        match (existing.file_name().map(|n| n.to_os_string()), existing.parent()) {
            (Some(name), Some(parent)) => {
                rest.push(name);
                existing = parent.to_path_buf();
            }
            _ => break dunce::simplified(path).to_path_buf(),
        }
    };
    let mut p = base;
    for name in rest.into_iter().rev() {
        p.push(name);
    }
    let p: PathBuf = p.components().filter(|c| !matches!(c, Component::CurDir)).collect();
    // Windows paths are not case-sensitive
    Some(if cfg!(windows) { PathBuf::from(p.to_string_lossy().to_lowercase()) } else { p })
}

/// A drive, the top of the file system or a folder right below it (C:\, /, /home, C:\Users)
/// is never allowed as a whole.
fn too_broad(p: &Path) -> bool {
    p.components().filter(|c| matches!(c, Component::Normal(_))).count() < 2
}

// ---------------------------------------------------------------- dialogs

fn picked(app: &AppHandle, p: tauri_plugin_dialog::FilePath) -> Option<String> {
    let path = p.into_path().ok()?;
    app.state::<Scope>().allow(&path);
    Some(crate::runtime::plain(path).display().to_string())
}

/// Ask the user for a folder. None if they cancel.
#[tauri::command]
pub async fn pick_folder(app: AppHandle, title: String) -> Result<Option<String>, String> {
    let a = app.clone();
    tauri::async_runtime::spawn_blocking(move || {
        a.dialog().file().set_title(title).blocking_pick_folder().and_then(|p| picked(&a, p))
    })
    .await
    .map_err(|e| e.to_string())
}

/// Ask the user for one file (or several with `multiple`). An empty list if they cancel.
#[tauri::command]
pub async fn pick_files(
    app: AppHandle,
    title: String,
    filter_name: String,
    extensions: Vec<String>,
    multiple: bool,
) -> Result<Vec<String>, String> {
    let a = app.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let ext: Vec<&str> = extensions.iter().map(String::as_str).collect();
        let mut d = a.dialog().file().set_title(title);
        if !ext.is_empty() {
            d = d.add_filter(filter_name, &ext);
        }
        let files = if multiple { d.blocking_pick_files().unwrap_or_default() } else { d.blocking_pick_file().into_iter().collect() };
        files.into_iter().filter_map(|p| picked(&a, p)).collect()
    })
    .await
    .map_err(|e| e.to_string())
}

/// Ask where to save a file. `default_path` is a file name or a full path. None if they cancel.
#[tauri::command]
pub async fn pick_save_path(
    app: AppHandle,
    title: String,
    default_path: String,
    filter_name: String,
    extensions: Vec<String>,
) -> Result<Option<String>, String> {
    let a = app.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let ext: Vec<&str> = extensions.iter().map(String::as_str).collect();
        let mut d = a.dialog().file().set_title(title);
        if !ext.is_empty() {
            d = d.add_filter(filter_name, &ext);
        }
        let given = Path::new(&default_path);
        match (given.parent().filter(|p| p.is_dir()), given.file_name()) {
            (Some(dir), Some(name)) => d = d.set_directory(dir).set_file_name(name.to_string_lossy()),
            _ if !default_path.is_empty() => d = d.set_file_name(default_path.clone()),
            _ => {}
        }
        d.blocking_save_file().and_then(|p| picked(&a, p))
    })
    .await
    .map_err(|e| e.to_string())
}

/// Files and folders dropped on the window.
pub fn allow_dropped<R: TauriRuntime>(window: &tauri::Window<R>, paths: &[PathBuf]) {
    let scope = window.state::<Scope>();
    for p in paths {
        scope.allow(p);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn tmp(tag: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("pf-scope-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(d.join("project").join("validation")).unwrap();
        std::fs::create_dir_all(d.join("other")).unwrap();
        dunce::canonicalize(d).unwrap()
    }

    #[test]
    fn inside_an_allowed_folder_only() {
        let d = tmp("inside");
        let s = Scope::default();
        s.allow(&d.join("project"));
        assert!(s.contains(&d.join("project").join("validation").join("validation_results.csv")));
        assert!(s.contains(&d.join("project").join("training").join("label_project").join("annotations.csv")));
        assert!(!s.contains(&d.join("other").join("annotations.csv")));
        assert!(!s.contains(&d.join("project").join("..").join("other").join("x.csv")), ".. is refused");
        assert!(!s.contains(Path::new("relative/validation_results.csv")));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn a_file_allows_that_file_only() {
        let d = tmp("file");
        let s = Scope::default();
        s.allow(&d.join("other").join("rec.wav"));
        assert!(s.contains(&d.join("other").join("rec.wav")));
        assert!(!s.contains(&d.join("other").join("rec2.wav")));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn whole_drives_and_top_folders_are_never_allowed() {
        let s = Scope::default();
        let top = if cfg!(windows) { PathBuf::from("C:\\") } else { PathBuf::from("/") };
        s.allow(&top);
        s.allow(&top.join("home"));
        assert!(!s.contains(&top.join("home").join("me").join("x.csv")));
    }

    #[test]
    fn paths_in_engine_events_are_allowed() {
        let d = tmp("event");
        let s = Scope::default();
        let root = d.join("project").display().to_string().replace('\\', "/");
        s.allow_from_event(&json!({ "type": "project", "root": root, "n_audio": 3, "note": "not a path",
                                    "dirs": { "label": "relative/dir" } }));
        assert!(s.contains(&d.join("project").join("validation")));
        assert!(!s.contains(&d.join("other")));
        let _ = std::fs::remove_dir_all(&d);
    }
}
