module DependencyManifestTests

using Test
include("../src/dependency_manifest.jl")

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
                output = mkdir(joinpath(dir, "output"))
                if isempty(names)
                    @test_throws "No resolved manifest" copy_dependency_manifest(output, project)
                    @test isempty(readdir(output))
                else
                    selected = versioned in names ? versioned : generic
                    snapshot = copy_dependency_manifest(output, project)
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
            symlink(joinpath("locks", "cpu.toml"), joinpath(dir, generic))
            snapshot = copy_dependency_manifest(mkdir(joinpath(dir, "output")), project)
            @test !islink(snapshot)
            @test read(snapshot) == read(target)
        end
    finally
        Base.set_active_project(previous)
    end
end

end
