using Test, LimenCapital, SHA

@testset "Reject a project switch after loading LimenCapital" begin
    previous = Base.active_project(false)
    mktempdir() do dir
        project = joinpath(dir, "Project.toml")
        write(project, "[deps]\n")
        write(joinpath(dir, "Manifest.toml"), "manifest_format = \"2.0\"\n")
        output = joinpath(dir, "comparison")
        try
            Base.set_active_project(project)
            @test_throws "Start a fresh Julia process" run_comparison(output)
            @test !ispath(output)
        finally
            Base.set_active_project(previous)
        end
        source = Base.project_file_manifest_path(Base.active_project())
        snapshot = LimenCapital.copy_dependency_manifest(output)
        @test read(snapshot) == read(source)
        @test LimenCapital.filehash(snapshot) == bytes2hex(sha256(read(source)))
    end
end
