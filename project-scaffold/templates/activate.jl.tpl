using Pkg
using FileWatching: FileWatching
Pkg.activate(@__DIR__; io = devnull)
# One process at a time resolves and instantiates this environment: started together on a
# new clone or on a stale manifest, several would each write Manifest.toml. The lock is a
# pidfile beside the project file. One left behind by a process that died is taken over
# after half a minute, one from another host after two and a half. A directory that cannot
# be written takes no lock: no manifest is written there either.
let lock = try
        FileWatching.Pidfile.mkpidlock(joinpath(@__DIR__, ".activate.pid"); stale_age = 30)
    catch err
        err isa Base.IOError || rethrow()
        nothing
    end
    try
        # A manifest resolved before the project file last changed can hold versions that
        # its [compat] entries no longer admit, and Julia would load them. It is resolved
        # again at the versions it holds, which needs no network; where a bound excludes one
        # of them that fails, and every package is left free to move, as in a new clone.
        # Before Julia 1.11 the function takes no path and reads the active project.
        if (VERSION < v"1.11" ? Pkg.is_manifest_current() :
            Pkg.is_manifest_current(@__DIR__)) === false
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
    finally
        lock === nothing || close(lock)
    end
end
