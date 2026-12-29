# Offline paper reconciliation

This is an initial RM-1866 slice. Julia's existing CPU comparison generates
synthetic events, forecasts, decisions and simulated fills. The `ImbalanceRule`
run supplies a versioned batch to Rust, which applies those fills once to the
pinned `metabolic-ledger` integer ledger and compares its terminal cash,
inventory, cost basis, realized PnL and fees with the Julia reference. Julia is
the sole sizing and fill authority; no live account or market feed is used.

From the repository root, use Julia 1.12 or 1.13 and the Rust toolchain pinned
in `execution/rust-toolchain.toml`. Julia prefers a matching version-specific
manifest and falls back to `Manifest.toml`. The comparison copies the selected
file to `dependencies.toml` and records the copy's SHA-256 in `manifest.json`.

When refreshing an older checkout, inspect both the root `Manifest.toml` and
the matching `Manifest-v1.12.toml` or `Manifest-v1.13.toml`. Before instantiating,
move **both** generated files that exist to a fresh backup directory outside
the checkout. Preserve any local edits and leave other Julia versions alone.
After instantiating, verify the DendriteTrader revision against `Project.toml`
and review the backups for local changes to reapply before running the fixture.

```sh
julia --project=. -e 'using Pkg; Pkg.instantiate()'
julia --project=. scripts/reconcile_cpu.jl runs/paper-reconciliation
```

The output directory must not already exist. `ledger-input.json` contains the
single-instrument long/flat batch and `rust-ledger.json` the reconciled ledger
snapshot and audit. Both files are indexed in the root `artifact_hashes.json`.
Fill IDs are unique. Observation sequences are positive and nondecreasing
in this batch, and multiple fills can share an observation sequence.
The existing campaign also writes decisions, fills,
assumptions, manifests and dependency metadata. An invalid batch or mismatch
causes the command to fail. The Rust process reads one bounded local file and
exits; this is not a streaming transport or live execution path.

This does not yet qualify the whole RM-1866 contract: input provenance and
decision-to-fill joins need stronger validation, and full cross-language
wire/error coverage remains to be completed. The synthetic experiment is not
evidence of market performance.
