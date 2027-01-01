struct DependencyManifest
    path::String
    digest::Vector{UInt8}
    project_digest::Vector{UInt8}
end

function loaded_from_project(project, package)
    lock(Base.require_lock) do
        id = Base.PkgId(package)
        Base.identify_package_env(id.name) == (id, project) || return false
        return Base.locate_package_env(id, project) == (pathof(package), project)
    end
end

function manifest_entry(entries, id)
    for entry in get(entries, id.name, [])
        get(entry, "uuid", nothing) == string(id.uuid) && return entry
    end
    return nothing
end

dependency_names(deps::AbstractDict) = keys(deps)
dependency_names(deps::AbstractVector) = deps

function manifest_dependency(entries, spec, name)
    for field in ("deps", "weakdeps")
        stanza = get(spec, field, nothing)
        if stanza isa AbstractDict && haskey(stanza, name)
            return Base.PkgId(Base.UUID(stanza[name]), name)
        end
        (stanza isa AbstractVector && name in stanza) || continue
        candidates = get(entries, name, [])
        length(candidates) == 1 || return nothing
        return Base.PkgId(Base.UUID(only(candidates)["uuid"]), name)
    end
    return nothing
end

function imported_package_ids(package)
    imports = Set{Base.PkgId}()
    collect_imports!(imports, Base.IdSet{Module}(), package, Base.PkgId(package))
    return imports
end

function binding_chain_modules(package, name)
    modules = Module[]
    seen = Set{GlobalRef}()
    partition = Base.lookup_binding_partition(Base.tls_world_age(), GlobalRef(package, name))
    while partition isa Core.BindingPartition
        restriction = getfield(partition, :restriction)
        restriction isa Core.Binding || break
        ref = getfield(restriction, :globalref)
        ref in seen && break
        push!(seen, ref)
        push!(modules, ref.mod)
        partition = Base.lookup_binding_partition(Base.tls_world_age(), ref)
    end
    return modules
end

function collect_imports!(imports, seen, package, self)
    package in seen && return
    push!(seen, package)
    for name in names(package; all=true, imported=true)
        isdefined(package, name) && !Base.isdeprecated(package, name) || continue
        # Selective imports can pass through re-exporting packages, so retain
        # every package in the binding chain rather than only its final owner.
        for owner_module in binding_chain_modules(package, name)
            owner = Base.PkgId(owner_module)
            owner.uuid !== nothing && owner != self && push!(imports, owner)
        end
        # A module import can be aliased, so its binding name need not match
        # the original package name. Bundled Base modules have no package UUID.
        isconst(package, name) || continue
        bound = getglobal(package, name)
        bound isa Module || continue
        # Only descend into this package's children, never an imported module.
        if parentmodule(bound) === package
            collect_imports!(imports, seen, bound, self)
        else
            id = Base.PkgId(bound)
            id.uuid !== nothing && id != self && push!(imports, id)
        end
    end
end

function enqueue_dependencies!(pending, entries, spec, package, names)
    # An extension can have activated after the caller entered its world.
    imports = Base.invokelatest(imported_package_ids, package)
    for name in names
        dependency = manifest_dependency(entries, spec, name)
        dependency === nothing && return false
        any(id -> id.name == name && id != dependency, imports) && return false
        loaded = Base.maybe_root_module(dependency)
        loaded === nothing || push!(pending, loaded)
    end
    return true
end

function manifest_source_matches(manifest, package, entry)
    id = Base.PkgId(package)
    source = if entry !== nothing
        Base.explicit_manifest_entry_path(manifest, id, entry)
    elseif Base.is_stdlib(id)
        Base.manifest_uuid_path(Sys.STDLIB, id)
    end
    return source isa String && source == pathof(package)
end

function comparison_sources_match(manifest, root, entries)
    pending = Module[root]
    seen = Set{Base.PkgId}()
    while !isempty(pending)
        package = pop!(pending)
        id = Base.PkgId(package)
        id in seen && continue
        push!(seen, id)
        entry = manifest_entry(entries, id)
        if package !== root || entry !== nothing
            manifest_source_matches(manifest, package, entry) || return false
        end
        # The project itself and bundled stdlibs can be absent from its manifest.
        spec = if entry === nothing
            project_file = Base.locate_project_file(pkgdir(package))
            project_file === nothing && return false
            Base.parsed_toml(project_file)
        else
            entry
        end
        names = dependency_names(get(spec, "deps", String[]))
        enqueue_dependencies!(pending, entries, spec, package, names) || return false
        for (name, triggers) in get(spec, "extensions", Dict())
            extension = Base.get_extension(package, Symbol(name))
            extension === nothing && continue
            pathof(extension) == Base.find_ext_path(pkgdir(package), name) || return false
            trigger_names = triggers isa String ? (triggers,) : triggers
            extension_names = unique(vcat(collect(names), collect(trigger_names)))
            enqueue_dependencies!(pending, entries, spec, extension, extension_names) || return false
        end
    end
    return true
end

function snapshot_sources_match(manifest, bytes, package)
    entries = Base.get_deps(TOML.parse(String(copy(bytes))))
    return lock(Base.require_lock) do
        comparison_sources_match(manifest, package, entries)
    end
end

function selected_dependency_manifest(project; package=nothing)
    isfile(project) || return nothing
    project_digest = sha256(read(project))
    path = Base.project_file_manifest_path(project)
    path === nothing && return nothing
    bytes = read(path)
    if package !== nothing
        loaded_from_project(project, package) || return nothing
        snapshot_sources_match(path, bytes, package) || return nothing
        Base.project_file_manifest_path(project) == path && read(path) == bytes || return nothing
    end
    sha256(read(project)) == project_digest || return nothing
    return DependencyManifest(path, sha256(bytes), project_digest)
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
    sha256(read(project)) == loaded_manifest.project_digest ||
        error("The active Julia project contents changed after loading LimenCapital. $restart")
    source == loaded_manifest.path || error("The selected Julia manifest path changed after loading LimenCapital. $restart")
    bytes = read(source)
    sha256(bytes) == loaded_manifest.digest ||
        error("The selected Julia manifest contents changed after loading LimenCapital. $restart")
    # Weak dependencies can activate extensions after package initialization.
    if package !== nothing && !snapshot_sources_match(source, bytes, package)
        error("Cannot verify loaded package sources against the active Julia manifest. $restart")
    end
    Base.project_file_manifest_path(project) == source && read(source) == bytes ||
        error("The selected Julia manifest changed while verifying loaded package sources. $restart")
    sha256(read(project)) == loaded_manifest.project_digest ||
        error("The active Julia project contents changed while verifying loaded package sources. $restart")
    mkpath(output_dir)
    destination = joinpath(output_dir, "dependencies.toml")
    (ispath(destination) || islink(destination)) &&
        error("Dependency snapshot already exists at $destination")
    write(destination, bytes)
    return destination
end
