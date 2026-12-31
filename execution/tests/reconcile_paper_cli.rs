use serde_json::{json, Value};
use std::{ffi::OsStr, fs, process::Command};

const BIN: &str = env!("CARGO_BIN_EXE_reconcile_paper");

fn assert_reconciles(filename: &OsStr) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join(filename);
    let batch = json!({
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
    });
    fs::write(&path, batch.to_string()).unwrap();
    let output = Command::new(BIN).arg(path).output().unwrap();
    assert!(output.status.success(), "{:?}", output);
    let snapshot: Value = serde_json::from_slice(&output.stdout).unwrap();
    assert_eq!(snapshot["cash_subunits"], 799);
    assert_eq!(snapshot["audit"][0]["fill_id"], "fill-1");
}

#[test]
fn accepts_a_batch_path_with_spaces() {
    assert_reconciles(OsStr::new("paper batch.json"));
}

#[cfg(unix)]
#[test]
fn accepts_a_non_utf8_batch_path() {
    use std::os::unix::ffi::OsStrExt;
    assert_reconciles(OsStr::from_bytes(b"paper-\xff.json"));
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
