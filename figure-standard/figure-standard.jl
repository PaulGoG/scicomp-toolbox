#!/usr/bin/env julia
# figure-standard — gallery of the FigureStandard package: eight figures, one per
# composition type of the standard layout and one for panels side by side, drawn from
# synthetic data and exported each at the printed width of its canvas.
#
#   julia run.jl figure-standard --out-dir DIR [--format pdf|png|svg] [--only NAME]...
#                                [--config PATH]
#   julia run.jl figure-standard --list
#   julia run.jl figure-standard --help

include(joinpath(@__DIR__, "gallery", "activate.jl"))
include(joinpath(@__DIR__, "gallery", "gallery.jl"))

if abspath(PROGRAM_FILE) == @__FILE__
    try
        exit(Gallery.main(ARGS))
    catch err
        err isa ArgumentError || rethrow()
        println(stderr, "figure-standard: ", err.msg)
        exit(2)
    end
end
