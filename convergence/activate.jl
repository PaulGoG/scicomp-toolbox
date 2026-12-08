using Pkg
Pkg.activate(@__DIR__; io = devnull)
# A manifest resolved before the project file last changed can hold versions that its
# [compat] entries no longer admit, and Julia would load them. Such a manifest is
# resolved anew, with every package free to move, as in a new clone.
Pkg.is_manifest_current(@__DIR__) === false && Pkg.update(; io = devnull)
Pkg.instantiate(; io = devnull)
