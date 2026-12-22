# Offline paper reconciliation

This is an initial RM-1866 slice. Julia's existing CPU comparison generates
synthetic events, forecasts, decisions and simulated fills. The `ImbalanceRule`
run supplies a versioned batch to Rust, which applies those fills once to the
pinned `metabolic-ledger` integer ledger and compares its terminal cash,
inventory, cost basis, realized PnL and fees with the Julia reference. Julia is
the sole sizing and fill authority; no live account or market feed is used.

After `julia --project=. -e 'using Pkg; Pkg.instantiate()'`, run:

```sh
julia --project=. scripts/reconcile_cpu.jl runs/paper-reconciliation
```

The output directory must not already exist. `ledger-input.json` contains the
single-instrument long/flat batch and `rust-ledger.json` the reconciled ledger
snapshot and audit. The existing campaign also writes decisions, fills,
assumptions, manifests and dependency metadata. An invalid batch or mismatch
causes the command to fail. The Rust process reads one bounded local file and
exits; this is not a streaming transport or live execution path.

This does not yet qualify the whole RM-1866 contract: input provenance and
decision-to-fill joins need stronger validation, the pinned Julia revision
predates the sequence-aware embargo fix, and full cross-language wire/error
coverage remains to be completed. The synthetic experiment is not
evidence of market performance.
