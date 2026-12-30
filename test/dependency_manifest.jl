module DependencyManifestTests

using Test, SHA
include("../src/dependency_manifest.jl")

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
