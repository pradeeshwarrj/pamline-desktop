//! Recall-check annotations.
//!
//! What a person hears in a random recording segment is written straight to pamline's
//! `recall_annotations.csv` (the same columns and order as pamline's own annotation app,
//! `pam_annotate()`), so each save is kept at once without starting R, and pamline's
//! `pam_recall_report()` reads the file as it is. The clips and spectrograms are shown by
//! `validation::allow_media_folder` (the ground_truth folder sits inside the project's
//! validation folder).

use serde::Deserialize;
use std::path::{Path, PathBuf};

const ANNOTATIONS_FILE: &str = "recall_annotations.csv";
const COLUMNS: [&str; 8] = [
    "segment_id", "present", "possible", "other", "none_audible", "note", "reviewer", "reviewed_at",
];

#[derive(Debug, Clone, Deserialize)]
pub struct RecallAnswer {
    pub segment_id: i64,
    /// species heard, BirdNET labels "Scientific name_Common name" joined by ";"
    pub present: String,
    /// species possibly heard, joined by ";"
    pub possible: String,
    /// another sound (free text)
    pub other: String,
    pub none_audible: bool,
    pub note: String,
    pub reviewer: String,
    pub reviewed_at: String, // "YYYY-MM-DD HH:MM:SS", local time
}

fn has_labels(text: &str) -> bool {
    text.split(';').any(|p| !p.trim().is_empty())
}

/// pamline's rules for an answer: it needs a species, an "other" sound or "nothing audible",
/// and "nothing audible" cannot go with a species.
fn check(answer: &RecallAnswer) -> Result<(), String> {
    let present = has_labels(&answer.present);
    if answer.none_audible && present {
        return Err("Choose either the species you hear or \"nothing audible\", not both.".into());
    }
    if !present && !answer.none_audible && answer.other.trim().is_empty() {
        return Err("Add a species, describe another sound, or mark \"nothing audible\".".into());
    }
    Ok(())
}

/// Save (or replace) one answer in recall_annotations.csv.
#[tauri::command]
pub fn save_recall_annotation(app: tauri::AppHandle, annotations_path: String, answer: RecallAnswer) -> Result<(), String> {
    use tauri::Manager;
    save_answer(&app.state::<crate::scope::Scope>(), &annotations_path, &answer)
}

/// The same, with the places the app may write to given.
pub fn save_answer(scope: &crate::scope::Scope, annotations_path: &str, answer: &RecallAnswer) -> Result<(), String> {
    let path = PathBuf::from(annotations_path);
    if path.file_name().and_then(|n| n.to_str()) != Some(ANNOTATIONS_FILE) {
        return Err(format!("refusing to write {annotations_path}: not a {ANNOTATIONS_FILE}"));
    }
    scope.check(&path)?;
    check(answer)?;
    upsert_annotation(&path, answer)
}

fn flag(value: bool) -> String {
    if value { "TRUE".into() } else { "FALSE".into() }
}

pub fn upsert_annotation(path: &Path, answer: &RecallAnswer) -> Result<(), String> {
    // Keep every earlier answer except an older one for the same segment.
    let mut rows: Vec<Vec<String>> = Vec::new();
    if path.is_file() {
        let mut reader = csv::ReaderBuilder::new()
            .flexible(true)
            .from_path(path)
            .map_err(|e| format!("cannot read {}: {e}", path.display()))?;
        let headers = reader.headers().map_err(|e| e.to_string())?.clone();
        let index: Vec<Option<usize>> =
            COLUMNS.iter().map(|c| headers.iter().position(|h| h == *c)).collect();
        for record in reader.records() {
            let record = record.map_err(|e| e.to_string())?;
            let row: Vec<String> = index
                .iter()
                .map(|i| i.and_then(|i| record.get(i)).unwrap_or("").to_string())
                .collect();
            if row[0].trim().parse::<i64>().ok() != Some(answer.segment_id) {
                rows.push(row);
            }
        }
    }
    rows.push(vec![
        answer.segment_id.to_string(),
        answer.present.clone(),
        answer.possible.clone(),
        answer.other.clone(),
        flag(answer.none_audible),
        answer.note.clone(),
        answer.reviewer.clone(),
        answer.reviewed_at.clone(),
    ]);

    // Write to a temporary file first, then swap it in, so a crash never leaves a half-written file.
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    }
    let tmp = path.with_extension("csv.part");
    {
        let mut writer = csv::Writer::from_path(&tmp).map_err(|e| e.to_string())?;
        writer.write_record(COLUMNS).map_err(|e| e.to_string())?;
        for row in &rows {
            writer.write_record(row).map_err(|e| e.to_string())?;
        }
        writer.flush().map_err(|e| e.to_string())?;
    }
    // rename replaces an existing file (also on Windows), so the old file is never deleted first
    std::fs::rename(&tmp, path).map_err(|e| format!("cannot save {}: {e}", path.display()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer(id: i64, present: &str, other: &str, none: bool) -> RecallAnswer {
        RecallAnswer {
            segment_id: id,
            present: present.into(),
            possible: "".into(),
            other: other.into(),
            none_audible: none,
            note: "".into(),
            reviewer: "RJ".into(),
            reviewed_at: "2026-12-04 10:00:00".into(),
        }
    }

    fn temp_path(tag: &str) -> (PathBuf, PathBuf) {
        let dir = std::env::temp_dir().join(format!("pamline-recall-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        (dir.clone(), dir.join(ANNOTATIONS_FILE))
    }

    #[test]
    fn creates_updates_and_keeps_other_answers() {
        let (dir, path) = temp_path("a");
        upsert_annotation(&path, &answer(3, "Psittacula columboides_Malabar Parakeet", "", false)).unwrap();
        upsert_annotation(&path, &answer(7, "", "", true)).unwrap();
        upsert_annotation(&path, &answer(3, "Gracula indica_Southern Hill Myna;Ocyceros griseus_Malabar Gray Hornbill", "a dog, far away", false)).unwrap();

        let text = std::fs::read_to_string(&path).unwrap();
        let lines: Vec<&str> = text.lines().collect();
        assert_eq!(lines[0], "segment_id,present,possible,other,none_audible,note,reviewer,reviewed_at");
        assert_eq!(lines.len(), 3, "the second answer for segment 3 replaces the first");
        assert!(lines[1].starts_with("7,,,,TRUE,,RJ,"), "{}", lines[1]);
        assert!(lines[2].starts_with("3,Gracula indica_Southern Hill Myna;Ocyceros griseus_Malabar Gray Hornbill,,\"a dog, far away\",FALSE,"), "{}", lines[2]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn reads_files_written_by_pamline_with_extra_columns() {
        let (dir, path) = temp_path("b");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(
            &path,
            "segment_id,present,possible,other,none_audible,note,reviewer,reviewed_at,extra\n1,Aus bus_A,,,FALSE,,RJ,2026-10-01 09:00:00,x\n",
        )
        .unwrap();
        upsert_annotation(&path, &answer(2, "", "", true)).unwrap();
        let text = std::fs::read_to_string(&path).unwrap();
        assert!(text.contains("1,Aus bus_A,,,FALSE,,RJ,2026-10-01 09:00:00\n"));
        assert!(text.contains("2,,,,TRUE,,RJ,2026-12-04 10:00:00\n"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn follows_pamlines_rules_for_an_answer() {
        assert!(check(&answer(1, "Aus bus_A", "", false)).is_ok());
        assert!(check(&answer(1, "", "wind", false)).is_ok());
        assert!(check(&answer(1, "", "", true)).is_ok());
        assert!(check(&answer(1, "", "wind", true)).is_ok(), "nothing audible may go with an other sound");
        assert!(check(&answer(1, "", "", false)).is_err(), "an empty answer is refused");
        assert!(check(&answer(1, " ; ", "  ", false)).is_err(), "blank names do not count");
        assert!(check(&answer(1, "Aus bus_A", "", true)).is_err(), "a species with nothing audible is refused");
    }

    #[test]
    fn refuses_to_write_any_other_file() {
        let (dir, path) = temp_path("c");
        let scope = crate::scope::Scope::default();
        let save_recall_annotation = |p: String, a: RecallAnswer| save_answer(&scope, &p, &a);
        // outside the open project or a chosen place: refused
        let err = save_recall_annotation(path.to_string_lossy().into(), answer(1, "Aus bus_A", "", false)).unwrap_err();
        assert!(err.contains("only works with files"), "{err}");
        scope.allow(&dir);
        let other = dir.join("validation_results.csv");
        let err = save_recall_annotation(other.to_string_lossy().into(), answer(1, "Aus bus_A", "", false)).unwrap_err();
        assert!(err.contains("not a recall_annotations.csv"), "{err}");
        assert!(!path.exists() && !other.exists());
        // a refused answer writes nothing either
        let err = save_recall_annotation(path.to_string_lossy().into(), answer(1, "", "", false)).unwrap_err();
        assert!(err.contains("nothing audible"), "{err}");
        assert!(!path.exists());
        // and a good one is saved
        save_recall_annotation(path.to_string_lossy().into(), answer(1, "Aus bus_A", "", false)).unwrap();
        assert!(path.is_file());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
