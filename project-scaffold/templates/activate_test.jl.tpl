using Pkg
using FileWatching: FileWatching
if VERSION < v"1.11"
    # before Julia 1.11 the [sources] entry of Project.toml is not read, and a package
    # developed into test/Manifest.toml makes Pkg.test refuse to merge the projects: the
    # package is developed into a temporary copy of this environment instead, which no other
    # process shares
    environment = mktempdir()
    cp(joinpath(@__DIR__, "Project.toml"), joinpath(environment, "Project.toml"))
    Pkg.activate(environment; io = devnull)
    Pkg.develop(Pkg.PackageSpec(; path = dirname(@__DIR__)); io = devnull)
    Pkg.instantiate(; io = devnull)
else
    Pkg.activate(@__DIR__; io = devnull)
    # One process at a time resolves and instantiates this environment: started together,
    # several would each write Manifest.toml. The lock is a pidfile beside the project file.
    # One left behind by a process that died is taken over after half a minute, one from
    # another host after two and a half. A directory that cannot be written takes no lock:
    # no manifest is written there either.
    let lock = try
            FileWatching.Pidfile.mkpidlock(joinpath(@__DIR__, ".activate.pid"); stale_age = 30)
        catch err
            err isa Base.IOError || rethrow()
            nothing
        end
        try
            # The package is taken by path, and whether a manifest is current is judged by
            # the project file of this environment alone: a bound or a dependency changed in
            # the package would not be seen. A manifest is therefore resolved again at every
            # activation, at the versions it holds, which needs no network; where a bound
            # excludes one of them that fails, and every package is left free to move, as in
            # a new clone.
            if Pkg.is_manifest_current(@__DIR__) !== nothing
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
end
