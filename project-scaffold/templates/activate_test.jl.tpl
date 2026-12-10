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
# A manifest resolved before the project file last changed can hold versions that its
# [compat] entries no longer admit, and Julia would load them. It is resolved again at
# the versions it holds, which needs no network. Where that fails, as it does when a
# bound excludes one of them, every package is left free to move, as in a new clone, and
# a line on stderr says so. Before Julia 1.11 the function takes no path and reads the
# active project.
# What is judged is the project file of this environment. The package is taken by path,
# and a change in its own project file is not seen here from Julia 1.11 on: Pkg.resolve()
# in this environment follows it.
if (VERSION < v"1.11" ? Pkg.is_manifest_current() : Pkg.is_manifest_current(@__DIR__)) ===
   false
    try
        Pkg.resolve(; io = devnull)
    catch err
        err isa InterruptException && rethrow()
        println(
            stderr,
            "activate: the manifest of ",
            basename(@__DIR__),
            " does not resolve at its versions (",
            first(split(sprint(showerror, err), '\n')),
            "); updating the environment",
        )
        Pkg.update(; io = devnull)
    end
end
Pkg.instantiate(; io = devnull)
