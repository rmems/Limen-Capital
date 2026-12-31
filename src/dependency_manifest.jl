struct DependencyManifest
    path::String
    digest::Vector{UInt8}
end

function supplied_by_project(project, package)
    # Check which environment supplied the package and verify the modules
    # already in memory, including dependencies loaded through other packages.
    lock(Base.require_lock) do
        id = Base.PkgId(package)
        Base.identify_package_env(id.name) == (id, project) || return false
        Base.locate_package_env(id, project) == (pathof(package), project) || return false
        manifest = Base.project_file_manifest_path(project)
        manifest === nothing && return false
        return comparison_sources_match(project, package, Base.get_deps(Base.parsed_toml(manifest)))
    end
end

function dependency_spec(entries, id, package)
    for entry in get(entries, id.name, [])
        get(entry, "uuid", nothing) == string(id.uuid) && return entry
    end
    # The project itself and bundled stdlibs can be absent from its manifest.
    return Base.parsed_toml(Base.locate_project_file(pkgdir(package)))
end

dependency_names(deps::AbstractDict) = keys(deps)
dependency_names(deps::AbstractVector) = deps

function enqueue_dependencies!(pending, project, id, names)
    for name in names
        dependency = Base.manifest_deps_get(project, id, name)
        if dependency === nothing && Base.is_stdlib(id)
            dependency = Base.manifest_deps_get(Sys.STDLIB, id, name)
        end
        (dependency === nothing || dependency.uuid === nothing) && return false
        loaded = Base.maybe_root_module(dependency)
        loaded === nothing || push!(pending, loaded)
    end
    return true
end

function manifest_source_matches(project, package)
    id = Base.PkgId(package)
    source = Base.manifest_uuid_path(project, id)
    if source === nothing && Base.is_stdlib(id)
        source = Base.manifest_uuid_path(Sys.STDLIB, id)
    end
    return source isa String && source == pathof(package)
end

function comparison_sources_match(project, root, entries)
    pending = Module[root]
    seen = Set{Base.PkgId}()
    while !isempty(pending)
        package = pop!(pending)
        id = Base.PkgId(package)
        id in seen && continue
        push!(seen, id)
        (package === root || manifest_source_matches(project, package)) || return false
        spec = dependency_spec(entries, id, package)
        names = dependency_names(get(spec, "deps", String[]))
        enqueue_dependencies!(pending, project, id, names) || return false
        for (name, triggers) in get(spec, "extensions", Dict())
            extension = Base.get_extension(package, Symbol(name))
            extension === nothing && continue
            manifest_source_matches(project, extension) || return false
            trigger_names = triggers isa String ? (triggers,) : triggers
            enqueue_dependencies!(pending, project, Base.PkgId(extension), trigger_names) || return false
        end
    end
    return true
end

function selected_dependency_manifest(project)
    path = Base.project_file_manifest_path(project)
    path === nothing && return nothing
    return DependencyManifest(path, sha256(read(path)))
end

"""Archive the verified load-time dependency manifest as a standalone file."""
function copy_dependency_manifest(output_dir)
    return copy_dependency_manifest(output_dir, _loaded_project[], _loaded_manifest[]; package=LimenCapital)
end

function copy_dependency_manifest(output_dir, loaded_project, loaded_manifest; package=nothing)
    project = Base.active_project()
    project === nothing && error("No active Julia project to record dependencies for")
    restart = "Start a fresh Julia process with the intended --project before running the comparison."
    project == loaded_project || error("The active Julia project changed after loading LimenCapital. $restart")
    source = Base.project_file_manifest_path(project)
    source === nothing && error("No resolved manifest for $project. Instantiate the project first. $restart")
    loaded_manifest === nothing &&
        error("Cannot verify loaded package sources against the active Julia manifest. $restart")
    source == loaded_manifest.path || error("The selected Julia manifest path changed after loading LimenCapital. $restart")
    bytes = read(source)
    sha256(bytes) == loaded_manifest.digest ||
        error("The selected Julia manifest contents changed after loading LimenCapital. $restart")
    # Weak dependencies can activate extensions after package initialization.
    if package !== nothing && !supplied_by_project(project, package)
        error("Cannot verify loaded package sources against the active Julia manifest. $restart")
    end
    mkpath(output_dir)
    destination = joinpath(output_dir, "dependencies.toml")
    (ispath(destination) || islink(destination)) &&
        error("Dependency snapshot already exists at $destination")
    write(destination, bytes)
    return destination
end
