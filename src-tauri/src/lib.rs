// Rust side of pamline Desktop.
//
//   runtime.rs  finds the bundled R/Python runtime and prepares commands in it
//   setup.rs    first launch: unpacks the runtime that ships in the installer
//   jobs.rs     starts, follows and stops pamline jobs (via bridge/run_job.R)
//   validation.rs  saves validation answers, shows clips and spectrograms
//   recall.rs      saves recall-check annotations (recall_annotations.csv)
//   scope.rs       which files the window may use (file dialogs, dropped files, project paths)

mod jobs;
mod label;
mod recall;
mod runtime;
mod scope;
mod setup;
mod validation;

use tauri::Manager;

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .manage(jobs::Jobs::default())
        .manage(scope::Scope::default())
        .invoke_handler(tauri::generate_handler![
            jobs::runtime_info,
            setup::setup_status,
            setup::start_setup,
            jobs::free_space_gb,
            jobs::start_job,
            jobs::stop_job,
            jobs::close_prompt_done,
            jobs::quit_app,
            scope::pick_folder,
            scope::pick_files,
            scope::pick_save_path,
            validation::save_validation_answer,
            validation::allow_media_folder,
            recall::save_recall_annotation,
            label::label_probe,
            label::label_prepare,
            label::label_read_window,
            label::label_cache_size,
            label::label_clear_cache,
            label::label_list_audio,
            label::label_load,
            label::label_save_annotations,
            label::label_save_session
        ])
        .on_window_event(|window, event| match event {
            tauri::WindowEvent::CloseRequested { api, .. } => jobs::on_close_requested(window, api),
            tauri::WindowEvent::DragDrop(tauri::DragDropEvent::Drop { paths, .. }) => scope::allow_dropped(window, paths),
            _ => {}
        })
        .build(tauri::generate_context!())
        .expect("error while building pamline")
        .run(|app, event| {
            // Closing the app stops running jobs; they resume on the next Start.
            if let tauri::RunEvent::Exit = event {
                jobs::stop_all(&app.state::<jobs::Jobs>());
            }
        });
}
