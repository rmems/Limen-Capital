use limen_execution::paper_reconcile::{reconcile, PaperBatch};
use std::{env, fs::File, io::Read, process};

// The bundled static ZeroMQ library uses Windows security descriptor APIs.
#[cfg(windows)]
#[link(name = "advapi32")]
unsafe extern "system" {}

fn run() -> Result<(), String> {
    // Batch paths may contain non-UTF-8 bytes; args() would reject them.
    // Skip argv[0] and treat the only remaining argument as an input path.
    let mut args = env::args_os().skip(1);
    let path = match (args.next(), args.next()) {
        (Some(path), None) => path,
        _ => return Err("usage: reconcile_paper <batch.json>".into()),
    };
    const MAX_BYTES: u64 = 8 * 1024 * 1024;
    let mut data = Vec::new();
    File::open(path)
        .map_err(|e| e.to_string())?
        .take(MAX_BYTES + 1)
        .read_to_end(&mut data)
        .map_err(|e| e.to_string())?;
    if data.len() as u64 > MAX_BYTES {
        return Err("batch exceeds 8 MiB".into());
    }
    let batch: PaperBatch = serde_json::from_slice(&data).map_err(|e| e.to_string())?;
    let snapshot = reconcile(&batch)?;
    println!(
        "{}",
        serde_json::to_string(&snapshot).map_err(|e| e.to_string())?
    );
    Ok(())
}
fn main() {
    if let Err(e) = run() {
        eprintln!("paper reconciliation failed: {e}");
        process::exit(1);
    }
}
