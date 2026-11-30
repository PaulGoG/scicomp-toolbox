using Pkg
if VERSION < v"1.11"
    # before Julia 1.11 the [sources] entry of Project.toml is not read, and a package
    # developed into test/Manifest.toml makes Pkg.test refuse to merge the projects: the
    # package is developed into a temporary copy of this environment instead
    environment = mktempdir()
    cp(joinpath(@__DIR__, "Project.toml"), joinpath(environment, "Project.toml"))
    Pkg.activate(environment; io = devnull)
    Pkg.develop(Pkg.PackageSpec(; path = dirname(@__DIR__)); io = devnull)
else
    Pkg.activate(@__DIR__; io = devnull)
end
Pkg.instantiate(; io = devnull)
