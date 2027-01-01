module DependencyManifestTests

using Test, SHA, TOML
include("../src/dependency_manifest.jl")

supplied_by_project(project, package) = selected_dependency_manifest(project; package) !== nothing

function try_manifest_symlink(create_link, target, link)
    try
        create_link(target, link)
    catch err
        if Sys.iswindows() && err isa Base.IOError &&
           err.code in (Base.UV_EPERM, Base.UV_EACCES, Base.UV_ENOTSUP, Base.UV_ENOSYS)
            return false
        end
        rethrow()
    end
    return true
end

@testset "Comparison dependency snapshot" begin
    generic = "Manifest.toml"
    versioned = "Manifest-v$(VERSION.major).$(VERSION.minor).toml"
    previous = Base.active_project(false)
    try
        for names in ((generic,), (versioned,), (generic, versioned), ())
            mktempdir() do dir
                project = joinpath(dir, "Project.toml")
                write(project, "[deps]\n")
                Base.set_active_project(project)
                for name in names
                    version = name == generic ? "1.0.0" : "2.0.0"
                    write(joinpath(dir, name), """
                        manifest_format = "2.0"
                        [[deps.Fixture]]
                        uuid = "c62a2391-c952-4446-bb09-b1772f12de23"
                        version = "$version"
                        """)
                end
                output = joinpath(dir, "output")
                captured = selected_dependency_manifest(project)
                if isempty(names)
                    @test_throws "No resolved manifest" copy_dependency_manifest(output, project, captured)
                    @test !ispath(output)
                else
                    selected = versioned in names ? versioned : generic
                    snapshot = copy_dependency_manifest(output, project, captured)
                    @test snapshot == joinpath(output, "dependencies.toml")
                    @test read(snapshot) == read(joinpath(dir, selected))
                end
            end
        end
        mktempdir() do dir
            project = joinpath(dir, "Project.toml")
            write(project, "[deps]\n")
            Base.set_active_project(project)
            target = joinpath(mkdir(joinpath(dir, "locks")), "cpu.toml")
            write(target, "manifest_format = \"2.0\"\n")
            if try_manifest_symlink(symlink, joinpath("locks", "cpu.toml"), joinpath(dir, generic))
                captured = selected_dependency_manifest(project)
                snapshot = copy_dependency_manifest(joinpath(dir, "output"), project, captured)
                @test !islink(snapshot)
                @test read(snapshot) == read(target)
            else
                @test_skip false  # The Windows account or filesystem cannot create file symlinks.
            end
        end
        mktempdir() do dir
            project = joinpath(dir, "Project.toml")
            write(project, "[deps]\n")
            Base.set_active_project(project)
            manifest = joinpath(dir, generic)
            write(manifest, "manifest_format = \"2.0\"\n# graph at load time\n")
            captured = selected_dependency_manifest(project)
            output = joinpath(dir, "output")
            write(project, "[deps]\n# changed in place\n")
            @test_throws "project contents changed" copy_dependency_manifest(output, project, captured)
            @test !ispath(output)
            write(project, "[deps]\n")
            write(manifest, "manifest_format = \"2.0\"\n# graph after refresh\n")
            @test_throws "manifest contents changed" copy_dependency_manifest(output, project, captured)
            @test !ispath(output)
            cp(manifest, joinpath(dir, versioned))
            @test_throws "manifest path changed" copy_dependency_manifest(output, project, captured)
            @test !ispath(output)
        end
    finally
        Base.set_active_project(previous)
    end
end

@testset "Manifest package source" begin
    previous = Base.active_project(false)
    mktempdir() do dir
        active = mkdir(joinpath(dir, "active"))
        shadow = mkdir(joinpath(dir, "shadow"))
        project = joinpath(active, "Project.toml")
        uuid = "e0efb59b-b057-4525-81bd-5a68c5a89de1"
        config = "[deps]\nManifestProbe = \"$uuid\"\n"
        manifest = """
            manifest_format = "2.0"
            [[deps.ManifestProbe]]
            uuid = "$uuid"
            path = "Probe"
            """
        write(project, config)
        write(joinpath(active, "Manifest.toml"), manifest)
        write(joinpath(shadow, "Project.toml"), config)
        write(joinpath(shadow, "Manifest.toml"), manifest)
        probe = mkpath(joinpath(shadow, "Probe", "src"))
        write(joinpath(dirname(probe), "Project.toml"), "name = \"ManifestProbe\"\nuuid = \"$uuid\"\n")
        write(joinpath(probe, "ManifestProbe.jl"), "module ManifestProbe\nend\n")
        Base.set_active_project(project)
        pushfirst!(LOAD_PATH, shadow)
        try
            loaded = Base.require(Main, :ManifestProbe)
            @test dirname(pathof(loaded)) == probe
            @test !supplied_by_project(project, loaded)
        finally
            popfirst!(LOAD_PATH)
            Base.set_active_project(previous)
        end
    end
end

function write_probe_package(root, name, uuid, body; deps="")
    src = mkpath(joinpath(root, "src"))
    write(joinpath(root, "Project.toml"), "name = \"$name\"\nuuid = \"$uuid\"\n[deps]\n$deps")
    write(joinpath(src, "$name.jl"), "module $name\n$body\nend\n")
end

struct ArchiveFileSwap
    package::Module
    path::String
    replacement::String
end

function snapshot_sources_match(manifest, bytes, swap::ArchiveFileSwap)
    write(swap.path, swap.replacement)
    return snapshot_sources_match(manifest, bytes, swap.package)
end

@testset "Manifest transitive package source" begin
    previous = Base.active_project(false)
    mktempdir() do dir
        root_uuid = "d2200cf5-da6f-4193-9740-68b03e57f17b"
        direct_uuid = "05ebe99e-e55d-4bd4-a154-2feceb946cbf"
        leaf_uuid = "e1839c41-09e0-4c60-8187-047e678c0170"
        write_probe_package(joinpath(dir, "Root"), "GraphRoot", root_uuid, "import GraphDirect";
            deps="GraphDirect = \"$direct_uuid\"\n")
        extra_uuid = "0dc0a43b-d712-4fd4-aba7-695a0df3bd02"
        direct_root = joinpath(dir, "Direct")
        # Only a nested module owns the selective import. Its alias should
        # not cause the same module to be traversed twice.
        write_probe_package(direct_root, "GraphDirect", direct_uuid, """
            module Inner
            import GraphLeaf: MARKER
            end
            const Alias = Inner
            """;
            deps="GraphLeaf = \"$leaf_uuid\"\n")
        open(joinpath(direct_root, "Project.toml"), "a") do io
            println(io, "[weakdeps]\nGraphExtra = \"$extra_uuid\"")
            println(io, "[extensions]\nGraphDirectExt = \"GraphExtra\"")
        end
        extension_dir = mkdir(joinpath(direct_root, "ext"))
        write(joinpath(extension_dir, "GraphDirectExt.jl"),
            "module GraphDirectExt\nimport GraphExtra as SelectedExtra\nend\n")
        for (env, marker) in (("active", 1), ("previous", 2))
            env_dir = mkdir(joinpath(dir, env))
            write_probe_package(joinpath(env_dir, "Leaf"), "GraphLeaf", leaf_uuid, "const MARKER = $marker")
            write_probe_package(joinpath(env_dir, "Extra"), "GraphExtra", extra_uuid, "")
            write(joinpath(env_dir, "Project.toml"), """
                [deps]
                GraphRoot = "$root_uuid"
                GraphDirect = "$direct_uuid"
                GraphExtra = "$extra_uuid"
                """)
            write(joinpath(env_dir, "Manifest.toml"), """
                manifest_format = "2.0"
                [[deps.GraphRoot]]
                uuid = "$root_uuid"
                path = "../Root"
                deps = ["GraphDirect"]
                [[deps.GraphDirect]]
                uuid = "$direct_uuid"
                path = "../Direct"
                deps = { GraphLeaf = "$leaf_uuid" }
                weakdeps = ["GraphExtra"]
                [deps.GraphDirect.extensions]
                GraphDirectExt = "GraphExtra"
                [[deps.GraphLeaf]]
                uuid = "$leaf_uuid"
                path = "Leaf"
                [[deps.GraphExtra]]
                uuid = "$extra_uuid"
                path = "Extra"
                """)
        end
        active = joinpath(dir, "active", "Project.toml")
        manifest = joinpath(dirname(active), "Manifest.toml")
        original = read(manifest, String)
        match_leaf = "path = \"Leaf\"" => "path = \"../previous/Leaf\""
        match_extra = "path = \"Extra\"" => "path = \"../previous/Extra\""
        write(manifest, replace(original, match_leaf))
        try
            Base.set_active_project(joinpath(dir, "previous", "Project.toml"))
            direct = Base.require(Main, :GraphDirect)
            Base.set_active_project(active)
            root = Base.require(Main, :GraphRoot)
            Base.invokelatest() do
                @test root.GraphDirect === direct
                @test direct.Inner.MARKER == 2
                @test !isdefined(direct, :GraphLeaf)
                @test Base.get_extension(direct, :GraphDirectExt) === nothing
                @test supplied_by_project(active, root)
                captured = selected_dependency_manifest(active)
                snapshot = copy_dependency_manifest(joinpath(dir, "before-extension"),
                    active, captured; package=root)
                @test read(snapshot) == read(manifest)

                @testset "Different UUID on the same dependency edge" begin
                    different_uuid = "ad743d10-60a5-4323-b42f-ef79b251bb33"
                    tooling = mkdir(joinpath(dir, "tooling"))
                    write_probe_package(joinpath(tooling, "Leaf"), "GraphLeaf", different_uuid, "const MARKER = 3")
                    write(joinpath(tooling, "Project.toml"), "[deps]\nGraphLeaf = \"$different_uuid\"\n")
                    write(joinpath(tooling, "Manifest.toml"), """
                        manifest_format = "2.0"
                        [[deps.GraphLeaf]]
                        uuid = "$different_uuid"
                        path = "Leaf"
                        """)
                    other_leaf = try
                        pushfirst!(LOAD_PATH, tooling)
                        Base.require(Main, :GraphLeaf)
                    finally
                        popfirst!(LOAD_PATH)
                    end
                    @test Base.invokelatest(getproperty, other_leaf, :MARKER) == 3
                    @test direct.Inner.MARKER == 2
                    @test supplied_by_project(active, root)
                    write(manifest, replace(original, leaf_uuid => different_uuid,
                        "path = \"Leaf\"" => "path = \"../tooling/Leaf\""))
                    @test !supplied_by_project(active, root)
                    write(manifest, replace(original, match_leaf))
                end
                @testset "Already loaded root with a tooling environment first" begin
                    pushfirst!(LOAD_PATH, joinpath(dir, "previous"))
                    try
                        archive = copy_dependency_manifest(joinpath(dir, "tooling-first"),
                            active, captured; package=root)
                        @test read(archive) == read(manifest)
                    finally
                        popfirst!(LOAD_PATH)
                    end
                end

                extra = try
                    pushfirst!(LOAD_PATH, joinpath(dir, "previous"))
                    Base.require(Main, :GraphExtra)
                finally
                    popfirst!(LOAD_PATH)
                end
                extension = Base.get_extension(direct, :GraphDirectExt)
                @test Base.invokelatest(getproperty, extension, :SelectedExtra) === extra
                @test dirname(dirname(pathof(extra))) == joinpath(dir, "previous", "Extra")
                @test selected_dependency_manifest(active).digest == captured.digest
                rejected_output = joinpath(dir, "after-extension")
                @test_throws "Cannot verify loaded package sources" copy_dependency_manifest(
                    rejected_output, active, captured; package=root)
                @test !ispath(rejected_output)
                @testset "Source verification is bound to the archived bytes" begin
                    swap = ArchiveFileSwap(root, manifest, replace(original, match_leaf, match_extra))
                    output = joinpath(dir, "swapped")
                    @test_throws "Cannot verify loaded package sources" copy_dependency_manifest(
                        output, active, captured; package=swap)
                    @test !ispath(output)
                    write(manifest, replace(original, match_leaf))
                end

                @testset "Hard dependency mismatch only" begin
                    write(manifest, replace(original, match_extra))
                    @test !supplied_by_project(active, root)
                end
                @testset "Extension trigger mismatch only" begin
                    write(manifest, replace(original, match_leaf))
                    @test !supplied_by_project(active, root)
                end
                matching = replace(original, match_leaf, match_extra)
                @testset "Aliased extension import with a different UUID" begin
                    different_uuid = "75c37c69-627f-43cb-bda1-f9c39c162db8"
                    write(manifest, replace(matching, extra_uuid => different_uuid))
                    @test !supplied_by_project(active, root)
                end
                write(manifest, matching)
                # ManifestProbe remains loaded from a separate environment.
                @test supplied_by_project(active, root)
                captured_matching = selected_dependency_manifest(active; package=root)
                snapshot = copy_dependency_manifest(joinpath(dir, "matching-extension"),
                    active, captured_matching; package=root)
                @test read(snapshot) == read(manifest)
                project_text = read(active, String)
                project_swap = ArchiveFileSwap(root, active, project_text * "\n# edited during verification\n")
                project_output = joinpath(dir, "changed-project")
                @test_throws "project contents changed while verifying" copy_dependency_manifest(
                    project_output, active, captured_matching; package=project_swap)
                @test !ispath(project_output)
                write(active, project_text)

                swap = ArchiveFileSwap(root, manifest, matching * "\n# changed during verification\n")
                output = joinpath(dir, "changed-with-matching-sources")
                @test_throws "manifest changed while verifying" copy_dependency_manifest(
                    output, active, captured_matching; package=swap)
                @test !ispath(output)
            end
        finally
            Base.set_active_project(previous)
        end
    end
end

@testset "Symlink capability errors" begin
    denied(args...) = throw(Base.IOError("symlink privilege unavailable", Base.UV_EPERM))
    unexpected(args...) = throw(Base.IOError("invalid target", Base.UV_ENOENT))
    if Sys.iswindows()
        @test !try_manifest_symlink(denied, "target", "link")
    else
        @test_throws Base.IOError try_manifest_symlink(denied, "target", "link")
    end
    @test_throws Base.IOError try_manifest_symlink(unexpected, "target", "link")
end

end
