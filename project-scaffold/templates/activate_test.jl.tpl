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
    # project file of this environment alone: a bound or a dependency changed in the package
    # would not be seen. A manifest is therefore resolved again at every activation, at the
    # versions it holds. Where the resolver refuses, as it does when a bound excludes one of
    # them, every package is left free to move, as in a new clone, and a line on stderr says
    # so; where that fails as well, a second line says so and the script goes on with the
    # manifest that is there. Where the resolution fails for another reason, as without a
    # registry or in a tree that cannot be written, no version is moved: a line says so and
    # the script goes on with the manifest as it is. It does not go on after an interrupt
    # that it can tell, by the word in the text of the error: one can arrive inside the
    # error of a task of Pkg, or in words of Pkg's own. Nor does it go on where Pkg reads
    # the project file of this environment itself as changed since the manifest was written,
    # which it also does after a change of the Julia minor: the script then ends in the
    # error, as the root script does. Pkg.Resolve.ResolverError is what the resolver throws
    # from Julia 1.10 to 1.14; it is not exported.
    let current = Pkg.is_manifest_current(@__DIR__)
        if current !== nothing
            try
                Pkg.resolve(; io = devnull)
            catch err
                shown = sprint(showerror, err)
                occursin(r"[Ii]nterrupt", shown) && rethrow()
                if err isa Pkg.Resolve.ResolverError
                    println(
                        stderr,
                        "activate: the manifest of ",
                        basename(@__DIR__),
                        " does not resolve at its versions (",
                        first(split(shown, '\n')),
                        "); updating the environment",
                    )
                    try
                        Pkg.update(; io = devnull)
                    catch again
                        shown = sprint(showerror, again)
                        (occursin(r"[Ii]nterrupt", shown) || current === false) &&
                            rethrow()
                        println(
                            stderr,
                            "activate: ",
                            basename(@__DIR__),
                            " could not be updated either (",
                            first(split(shown, '\n')),
                            "); going on with its manifest as it is",
                        )
                    end
                else
                    current === false && rethrow()
                    println(
                        stderr,
                        "activate: the manifest of ",
                        basename(@__DIR__),
                        " could not be resolved again (",
                        first(split(shown, '\n')),
                        "); going on with it as it is",
                    )
                end
            end
        end
    end
end
Pkg.instantiate(; io = devnull)
