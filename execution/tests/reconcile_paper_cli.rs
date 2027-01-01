use serde_json::{json, Value};
use std::{fs, io, path::Path, process::Command};

const BIN: &str = env!("CARGO_BIN_EXE_reconcile_paper");

fn paper_batch() -> String {
    json!({
        "schema_version": 1,
        "instrument": "SYNTH",
        "price_scale": 100,
        "qty_scale": 1,
        "initial_cash_subunits": 1000,
        "fills": [{
            "fill_id": "fill-1", "order_id": "order-1", "decision_id": "decision-1",
            "instrument": "SYNTH", "side": "buy", "price_ticks": 100,
            "qty_lots": 2, "fee_subunits": 1, "decision_ts_ns": 1,
            "event_time_ns": 2, "info_sequence": 1
        }],
        "expected": {
            "cash_subunits": 799, "inventory_lots": 2, "total_cost_subunits": 201,
            "realized_pnl_subunits": 0, "fees_subunits": 1
        }
    })
    .to_string()
}

fn write_batch(path: &Path) -> io::Result<()> {
    fs::write(path, paper_batch())
}

fn assert_reconciles_at(path: &Path) {
    let output = Command::new(BIN).arg(path).output().unwrap();
    assert!(output.status.success(), "{:?}", output);
    let snapshot: Value = serde_json::from_slice(&output.stdout).unwrap();
    assert_eq!(snapshot["cash_subunits"], 799);
    assert_eq!(snapshot["audit"][0]["fill_id"], "fill-1");
}

#[test]
fn accepts_a_batch_path_with_spaces() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("paper batch.json");
    write_batch(&path).unwrap();
    assert_reconciles_at(&path);
}

#[cfg(unix)]
fn filesystem_rejects_non_utf8_name(err: &io::Error) -> bool {
    matches!(
        err.raw_os_error(),
        Some(code) if code == libc::EINVAL || code == libc::EILSEQ
    )
}

#[cfg(unix)]
#[test]
fn only_filename_encoding_errors_skip_non_utf8_case() {
    for code in [libc::EILSEQ, libc::EINVAL] {
        assert!(filesystem_rejects_non_utf8_name(
            &io::Error::from_raw_os_error(code)
        ));
    }
    for code in [libc::EACCES, libc::ENOSPC, libc::ENAMETOOLONG] {
        assert!(!filesystem_rejects_non_utf8_name(
            &io::Error::from_raw_os_error(code)
        ));
    }
}

#[cfg(unix)]
#[test]
fn accepts_a_non_utf8_batch_path() {
    use std::{ffi::OsStr, os::unix::ffi::OsStrExt};
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join(OsStr::from_bytes(b"paper-\xff.json"));
    if let Err(err) = write_batch(&path) {
        if filesystem_rejects_non_utf8_name(&err) {
            eprintln!("skipping non-UTF-8 path: filesystem rejected the filename: {err}");
            return;
        }
        panic!("could not write the paper batch: {err}");
    }
    assert_reconciles_at(&path);
}

#[test]
fn rejects_missing_and_extra_arguments() {
    for args in [&[][..], &["batch.json", "unexpected"][..]] {
        let output = Command::new(BIN).args(args).output().unwrap();
        assert_eq!(output.status.code(), Some(1));
        assert!(output.stdout.is_empty());
        assert!(
            String::from_utf8_lossy(&output.stderr).contains("usage: reconcile_paper <batch.json>")
        );
    }
}
