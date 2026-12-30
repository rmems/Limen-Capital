# Offline paper reconciliation

This is an initial RM-1866 slice. Julia's existing CPU comparison generates
synthetic events, forecasts, decisions and simulated fills. The `ImbalanceRule`
run supplies a versioned batch to Rust, which applies those fills once to the
pinned `metabolic-ledger` integer ledger and compares its terminal cash,
inventory, cost basis, realized PnL and fees with the Julia reference. Julia is
the sole sizing and fill authority; no live account or market feed is used.

From the repository root, use Julia 1.12 or 1.13 and the Rust toolchain pinned
in `execution/rust-toolchain.toml`. On Ubuntu, the native build also needs
`build-essential` for the bundled ZeroMQ C/C++ sources and `pkg-config` and
`libssl-dev` for OpenSSL.

Start Julia with the intended project active before loading `LimenCapital`.
The comparison verifies the sources of loaded packages against that project,
including transitive dependencies already in memory. It stops before creating
output if it cannot verify those sources or if the active project or manifest
changes after package initialization. Use a fresh Julia process with the
intended `--project` after changing dependencies.

Julia first checks for a workspace manifest, then an existing manifest named
by the `manifest` key in `Project.toml`. It then checks the following root
files in order, where `X.Y` is the running Julia major and minor version.

1. `JuliaManifest-vX.Y.toml`
2. `Manifest-vX.Y.toml`
3. `JuliaManifest.toml`
4. `Manifest.toml`

The comparison copies the selected file's contents into `dependencies.toml`,
following symlinks, and records the copy's SHA-256 in `manifest.json`.
When refreshing an older checkout, move stale generated manifests out of
the checkout into a fresh backup directory before instantiating. Check all
four names, any explicit manifest, and the workspace's shared manifest if one
applies. Coordinate the shared manifest's backup and move with the other
projects in the workspace before refreshing it. Preserve local edits and
symlink targets, and leave other Julia versions alone.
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
