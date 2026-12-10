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
    # The package is taken by path, and whether a manifest is current is judged by the
    # project file of this environment alone: a bound or a dependency changed in the
    # package would not be seen. A manifest is therefore resolved again at every
    # activation, at the versions it holds. Where that fails, as it does when a bound
    # excludes one of them, every package is left free to move, as in a new clone, and a
    # line on stderr says so. Where that fails as well, and the project file of this
    # environment has not changed since its manifest was written, a second line says so
    # and the script goes on with the manifest that is there: without a registry or a
    # network, or in a tree that cannot be written, that is the manifest of before. Where
    # the project file has changed, the script ends in the error, as the root script does.
    let current = Pkg.is_manifest_current(@__DIR__)
        if current !== nothing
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
                try
                    Pkg.update(; io = devnull)
                catch again
                    # where the project file of this environment itself has changed there
                    # is no going on, as in the root script
                    (again isa InterruptException || current === false) && rethrow()
                    println(
                        stderr,
                        "activate: ",
                        basename(@__DIR__),
                        " could not be updated either (",
                        first(split(sprint(showerror, again), '\n')),
                        "); going on with its manifest as it is",
                    )
                end
            end
        end
    end
end
Pkg.instantiate(; io = devnull)
