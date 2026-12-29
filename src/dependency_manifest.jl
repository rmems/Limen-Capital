"""Archive the dependency graph selected by Julia for the active environment."""
function copy_dependency_manifest(output_dir)
    project = Base.active_project()
    project === nothing && error("No active Julia project to record dependencies for")
    # Use the loader's precedence for version-specific and generic manifests.
    source = Base.project_file_manifest_path(project)
    if source === nothing || !isfile(source)
        error("No resolved manifest for $project. Instantiate the active project first.")
    end
    return cp(source, joinpath(output_dir, "dependencies.toml"))
end
