using LimenCapital

length(ARGS) == 1 || error("usage: julia --project=. scripts/reconcile_cpu.jl NEW_OUTPUT_DIR")
root = dirname(@__DIR__)
output = abspath(ARGS[1])
summary = run_comparison(output)
all(o -> o.status == "ok", summary.outcomes) || error("comparison failed; inspect summary.json")
dir = joinpath(output, "ImbalanceRule-s11")
only(o for o in summary.outcomes if o.candidate == "ImbalanceRule" && o.seed == 11).paper["fills"] > 0 ||
    error("fixture produced no fills to reconcile")
input = joinpath(dir, "ledger-input.json")
execution = joinpath(root, "execution")
snapshot = read(`cargo run --quiet --locked --manifest-path $(joinpath(execution, "Cargo.toml")) --bin reconcile_paper -- $input`, String)
write(joinpath(dir, "rust-ledger.json"), snapshot)
println("Reconciled synthetic paper run: ", dir)
