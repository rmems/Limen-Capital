//! Offline reconciliation of simulated fills against the integer ledger.
use metabolic_ledger::{ledger::LedgerSnapshot, AcceptedFill, Ledger, Scale, Side};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct PaperBatch {
    pub schema_version: u32,
    pub instrument: String,
    pub price_scale: i64,
    pub qty_scale: i64,
    pub initial_cash_subunits: i64,
    pub fills: Vec<PaperFill>,
    pub expected: EconomicState,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct PaperFill {
    pub fill_id: String,
    pub order_id: String,
    pub decision_id: String,
    pub instrument: String,
    pub side: Side,
    pub price_ticks: i64,
    pub qty_lots: i64,
    pub fee_subunits: i64,
    pub decision_ts_ns: u64,
    pub event_time_ns: u64,
    pub info_sequence: u64,
}

#[derive(Debug, PartialEq, Eq, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct EconomicState {
    pub cash_subunits: i64,
    pub inventory_lots: i64,
    pub total_cost_subunits: i64,
    pub realized_pnl_subunits: i64,
    pub fees_subunits: i64,
}

/// Applies a complete offline batch to a fresh book. Nothing is published on error.
pub fn reconcile(batch: &PaperBatch) -> Result<LedgerSnapshot, String> {
    validate_batch(batch)?;
    validate_fills(batch)?;
    let mut ledger = Ledger::new(
        &batch.instrument,
        Scale {
            price_scale: batch.price_scale,
            qty_scale: batch.qty_scale,
        },
        batch.initial_cash_subunits,
    )
    .map_err(|e| e.to_string())?;
    for f in &batch.fills {
        ledger
            .apply_fill(AcceptedFill {
                fill_id: f.fill_id.clone(),
                order_id: Some(f.order_id.clone()),
                decision_id: Some(f.decision_id.clone()),
                instrument: f.instrument.clone(),
                side: f.side,
                price_ticks: f.price_ticks,
                qty_lots: f.qty_lots,
                fee_subunits: f.fee_subunits,
                event_time_ns: f.event_time_ns,
            })
            .map_err(|e| e.to_string())?;
    }
    let s = ledger.snapshot(None).map_err(|e| e.to_string())?;
    let actual = EconomicState {
        cash_subunits: s.cash_subunits,
        inventory_lots: s.inventory_lots,
        total_cost_subunits: s.total_cost_subunits,
        realized_pnl_subunits: s.realized_pnl_subunits,
        fees_subunits: s.fees_subunits,
    };
    if actual != batch.expected {
        return Err(format!(
            "economic mismatch: expected {:?}, got {:?}",
            batch.expected, actual
        ));
    }
    Ok(s)
}

fn validate_batch(batch: &PaperBatch) -> Result<(), String> {
    if batch.schema_version != 1 {
        return Err("unsupported paper schema".into());
    }
    if batch.initial_cash_subunits < 0 {
        return Err("negative initial cash".into());
    }
    Ok(())
}

fn validate_fills(batch: &PaperBatch) -> Result<(), String> {
    let mut ids = HashSet::new();
    let mut last_time = 0;
    let mut last_sequence = 1;
    for fill in &batch.fills {
        if [&fill.fill_id, &fill.order_id, &fill.decision_id]
            .iter()
            .any(|id| id.is_empty())
            || !ids.insert(&fill.fill_id)
        {
            return Err(format!(
                "empty or duplicate identity on fill {:?}",
                fill.fill_id
            ));
        }
        if fill.instrument != batch.instrument {
            return Err(format!("instrument mismatch on fill {:?}", fill.fill_id));
        }
        if fill.event_time_ns < fill.decision_ts_ns.max(last_time) {
            return Err(format!("invalid event time on fill {:?}", fill.fill_id));
        }
        // A decision can fill in several pieces with the same observation sequence.
        if fill.info_sequence < last_sequence {
            return Err(format!("invalid info_sequence on fill {:?}", fill.fill_id));
        }
        last_time = fill.event_time_ns;
        last_sequence = fill.info_sequence;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn batch() -> PaperBatch {
        PaperBatch {
            schema_version: 1,
            instrument: "X".into(),
            price_scale: 100,
            qty_scale: 1,
            initial_cash_subunits: 1000,
            fills: vec![
                PaperFill {
                    fill_id: "f1".into(),
                    order_id: "o1".into(),
                    decision_id: "d1".into(),
                    instrument: "X".into(),
                    side: Side::Buy,
                    price_ticks: 100,
                    qty_lots: 2,
                    fee_subunits: 1,
                    decision_ts_ns: 10,
                    event_time_ns: 11,
                    info_sequence: 1,
                },
                PaperFill {
                    fill_id: "f2".into(),
                    order_id: "o2".into(),
                    decision_id: "d2".into(),
                    instrument: "X".into(),
                    side: Side::Sell,
                    price_ticks: 120,
                    qty_lots: 2,
                    fee_subunits: 1,
                    decision_ts_ns: 12,
                    event_time_ns: 13,
                    info_sequence: 2,
                },
            ],
            expected: EconomicState {
                cash_subunits: 1038,
                inventory_lots: 0,
                total_cost_subunits: 0,
                realized_pnl_subunits: 38,
                fees_subunits: 2,
            },
        }
    }
    #[test]
    fn reconciles_and_preserves_audit_identity() {
        let s = reconcile(&batch()).unwrap();
        assert_eq!(s.audit[0].fill_id.as_deref(), Some("f1"));
        assert_eq!(s.audit[0].decision_id.as_deref(), Some("d1"));
    }
    #[test]
    fn accepts_shared_observations_but_rejects_zero_and_regression() {
        let mut b = batch();
        b.fills[0].info_sequence = 2;
        assert!(reconcile(&b).is_ok());
        let second = &mut b.fills[1];
        second.order_id = "o1".into();
        second.decision_id = "d1".into();
        second.decision_ts_ns = 10;
        second.side = Side::Buy;
        b.expected = EconomicState {
            cash_subunits: 558,
            inventory_lots: 4,
            total_cost_subunits: 442,
            realized_pnl_subunits: 0,
            fees_subunits: 2,
        };
        assert!(reconcile(&b).is_ok());
        b.fills[1].info_sequence = 1;
        assert!(reconcile(&b).unwrap_err().contains("info_sequence"));
        b.fills[0].info_sequence = 0;
        assert!(reconcile(&b).unwrap_err().contains("info_sequence"));
    }
    #[test]
    fn rejects_bad_batches() {
        let mut b = batch();
        b.fills[1].fill_id = "f1".into();
        assert!(reconcile(&b).is_err());
        let mut b = batch();
        b.fills[1].event_time_ns = 9;
        assert!(reconcile(&b).is_err());
        let mut b = batch();
        b.fills[1].qty_lots = 3;
        assert!(reconcile(&b).is_err());
        let mut b = batch();
        b.schema_version = 2;
        assert!(reconcile(&b).is_err());
        let mut b = batch();
        b.expected.cash_subunits += 1;
        assert!(reconcile(&b).is_err());
    }
    #[test]
    fn rejects_unknown_fields_in_valid_batch() {
        let mut value = serde_json::to_value(batch()).unwrap();
        assert!(serde_json::from_value::<PaperBatch>(value.clone()).is_ok());
        value["unknown"] = 2.into();
        assert!(serde_json::from_value::<PaperBatch>(value)
            .unwrap_err()
            .to_string()
            .contains("unknown field"));
    }
}
