module LimenCapital

using Random, SHA, TOML, Statistics, LinearAlgebra, JSON3
import LiquidCortex
using DendriteTrader
using DendriteTrader.Models
using DendriteTrader.Market
using DendriteTrader.Simulation
import DendriteTrader.Models: fit!, predict!, reset_state!

include("../brain/reservoir.jl")
include("forecast_adapter.jl")
include("comparison.jl")

const _loaded_project = Ref{Union{Nothing,String}}(nothing)
const _loaded_manifest = Ref{Union{Nothing,DependencyManifest}}(nothing)

function __init__()
    project = Base.active_project()
    _loaded_project[] = project
    if project !== nothing &&
       supplied_by_project(project, LimenCapital, (JSON3, DendriteTrader, LiquidCortex))
        _loaded_manifest[] = selected_dependency_manifest(project)
    end
end

export ReservoirForecast, run_comparison, qualify_backend, checkpoint_id

end
