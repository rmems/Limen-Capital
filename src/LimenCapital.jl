module LimenCapital

using Random, SHA, TOML, Statistics, LinearAlgebra, JSON3
import LiquidCortex
using DendriteTrader
using DendriteTrader.Models
using DendriteTrader.Market
using DendriteTrader.Simulation
import DendriteTrader.Models: fit!, predict!, reset_state!

# Capture the caller's environment at runtime, after precompilation. Switching
# projects later leaves the already imported comparison modules in memory.
const _loaded_project = Ref{Union{Nothing,String}}(nothing)
function __init__()
    _loaded_project[] = Base.active_project()
end

include("../brain/reservoir.jl")
include("forecast_adapter.jl")
include("comparison.jl")

export ReservoirForecast, run_comparison, qualify_backend, checkpoint_id

end
