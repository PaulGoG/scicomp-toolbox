using Pkg
Pkg.activate(@__DIR__; io = devnull)
# A manifest resolved before the project file last changed can hold versions that its
# [compat] entries no longer admit, and Julia would load them. It is resolved again at
# the versions it holds, which needs no network. Where that fails, as it does when a
# bound excludes one of them, every package is left free to move, as in a new clone, and
# a line on stderr says so. Before Julia 1.11 the function takes no path and reads the
# active project.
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
