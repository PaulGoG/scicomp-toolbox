using Pkg
Pkg.activate(@__DIR__; io = devnull)
# A manifest resolved before the project file last changed can hold versions that its
# [compat] entries no longer admit, and Julia would load them. It is resolved again at the
# versions it holds, which needs no network where its packages are installed. A package
# that the installed registries do not know yet, one added to the project file after they
# were last updated, has them updated once and the resolution tried again. Where the
# resolver refuses, as it does when a bound excludes one of the versions held, every
# package is left free to move, as in a new clone, and a line on stderr says so. Any other
# failure ends the script: an interrupt, a download that failed or a tree that cannot be
# written is no reason to move versions. Pkg.Resolve.ResolverError is what the resolver
# throws from Julia 1.10 to 1.14, and Pkg.Types.PkgError with "to be registered" what Pkg
# throws for a package that no installed registry knows; neither type is exported. Before
# Julia 1.11 Pkg.is_manifest_current takes no path and reads the active project.
if (VERSION < v"1.11" ? Pkg.is_manifest_current() : Pkg.is_manifest_current(@__DIR__)) ===
   false
    for attempt in 1:2
        try
            Pkg.resolve(; io = devnull)
        catch err
            shown = first(split(sprint(showerror, err), '\n'))
            if attempt == 1 &&
               err isa Pkg.Types.PkgError &&
               occursin("to be registered", shown)
                println(
                    stderr,
                    "activate: ",
                    basename(@__DIR__),
                    " needs a package that the installed registries do not know (",
                    shown,
                    "); updating the registries",
                )
                Pkg.Registry.update(; io = devnull)
                continue
            end
            err isa Pkg.Resolve.ResolverError || rethrow()
            println(
                stderr,
                "activate: the manifest of ",
                basename(@__DIR__),
                " does not resolve at its versions (",
                shown,
                "); updating the environment",
            )
            Pkg.update(; io = devnull)
        end
        break
    end
end
Pkg.instantiate(; io = devnull)
