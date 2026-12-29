"""Archive the selected manifest only while the load-time project is active."""
function copy_dependency_manifest(output_dir, loaded_project=_loaded_project[])
    project = Base.active_project()
    project === nothing && error("No active Julia project to record dependencies for")
    project == loaded_project || error(
        "The active Julia project changed after loading LimenCapital. " *
        "Start a fresh Julia process with the intended --project before running the comparison."
    )
    # Use the loader's precedence for version-specific and generic manifests.
    source = Base.project_file_manifest_path(project)
    if source === nothing || !isfile(source)
        error("No resolved manifest for $project. Instantiate the active project first.")
    end
    mkpath(output_dir)
    return cp(source, joinpath(output_dir, "dependencies.toml"); follow_symlinks=true)
end
