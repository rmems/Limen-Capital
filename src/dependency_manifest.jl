struct DependencyManifest
    path::String
    digest::Vector{UInt8}
end

function supplied_by_project(project, package, dependencies=())
    # Julia resolves package identity and source along LOAD_PATH. Check both
    # against the active project and verify the imported dependency sources.
    lock(Base.require_lock) do
        id = Base.PkgId(package)
        Base.identify_package_env(id.name) == (id, project) || return false
        Base.locate_package_env(id, project) == (pathof(package), project) || return false
        return all(dependencies) do dep
            Base.manifest_uuid_path(project, Base.PkgId(dep)) == pathof(dep)
        end
    end
end

function selected_dependency_manifest(project)
    path = Base.project_file_manifest_path(project)
    path === nothing && return nothing
    return DependencyManifest(path, sha256(read(path)))
end

"""Archive the verified load-time dependency manifest as a standalone file."""
function copy_dependency_manifest(output_dir, loaded_project=_loaded_project[],
        loaded_manifest=_loaded_manifest[])
    project = Base.active_project()
    project === nothing && error("No active Julia project to record dependencies for")
    restart = "Start a fresh Julia process with the intended --project before running the comparison."
    project == loaded_project || error("The active Julia project changed after loading LimenCapital. $restart")
    source = Base.project_file_manifest_path(project)
    source === nothing && error("No resolved manifest for $project. Instantiate the project first. $restart")
    loaded_manifest === nothing &&
        error("Cannot verify that the active project's manifest supplied LimenCapital at load time. $restart")
    source == loaded_manifest.path || error("The selected Julia manifest path changed after loading LimenCapital. $restart")
    bytes = read(source)
    sha256(bytes) == loaded_manifest.digest ||
        error("The selected Julia manifest contents changed after loading LimenCapital. $restart")
    mkpath(output_dir)
    destination = joinpath(output_dir, "dependencies.toml")
    (ispath(destination) || islink(destination)) &&
        error("Dependency snapshot already exists at $destination")
    write(destination, bytes)
    return destination
end
