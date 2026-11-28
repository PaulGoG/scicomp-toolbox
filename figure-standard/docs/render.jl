# Renders the images of docs/gallery.md into docs/assets/ and writes their record,
# docs/assets/PROVENANCE.toml: the commit and seed they were drawn from, the versions of
# the packages that drew them, and the size and SHA-256 of every file.
#
#     julia figure-standard/docs/render.jl

include(joinpath(@__DIR__, "..", "gallery", "activate.jl"))
include(joinpath(@__DIR__, "..", "gallery", "gallery.jl"))

using SHA: sha256
using TOML: TOML

"Pixels per canvas unit of a page image: a 900-unit canvas is 1200 px wide."
const PX_PER_UNIT = 4 / 3

"Comment lines and blank line at the head of the record."
const RECORD_HEADER = """
    # Record of the images of gallery.md, written by docs/render.jl: the commit and the seed
    # they were drawn from, the versions of the packages that drew them, and each file.

    """

"""
    png_size(path::AbstractString) -> Tuple{Int, Int}

Width and height in pixels of the PNG at `path`, read from its IHDR chunk: bytes 17–24
of the file, two big-endian `UInt32`. Throws an `ErrorException` for a file shorter than
24 bytes.
"""
function png_size(path::AbstractString)
    bytes = open(io -> read(io, 24), path)
    length(bytes) == 24 || error("$path is too short to be a PNG")
    word(at) = Int(ntoh(only(reinterpret(UInt32, bytes[at:(at + 3)]))))
    return (word(17), word(21))
end

"""
    git_output(args::AbstractString...) -> String

Output of `git -C <figure-standard> args...` without the trailing newline. Throws an
`ErrorException` when git is not on the path, and a `ProcessFailedException` when the
command fails.
"""
function git_output(args::AbstractString...)
    Sys.which("git") === nothing &&
        error("git is not on the path; the record of the images needs their commit")
    return readchomp(`git -C $(dirname(@__DIR__)) $args`)
end

"""
    main()

Render every figure of `Gallery.FIGURES` under the shipped configuration into
`docs/assets/<name>.png`, `PX_PER_UNIT` pixels per canvas unit, replacing the images
there, and write `docs/assets/PROVENANCE.toml`. The commit and the state of the working
tree are taken before the images change it. Prints the path of every written file.
"""
function main()
    tool = dirname(@__DIR__)
    assets = joinpath(@__DIR__, "assets")
    settings = Gallery.load_settings(joinpath(tool, "config.toml"))
    # the rendering changes the assets directory: the tree is inspected first
    commit = git_output("rev-parse", "HEAD")
    dirty = !isempty(git_output("status", "--porcelain", "--", tool))
    entries = Dict{String, Any}()
    for figure in Gallery.FIGURES
        width_px = round(Int, PX_PER_UNIT * figure.canvas[1])
        path = Gallery.render_page_image(figure, settings, assets; width_px)
        w, h = png_size(path)
        entries[basename(path)] = Dict(
            "bytes" => filesize(path),
            "sha256" => bytes2hex(open(sha256, path)),
            "width_px" => w,
            "height_px" => h,
        )
        println(path)
    end
    packages = Dict(
        "FigureStandard" => string(pkgversion(Gallery.FigureStandard)),
        "CairoMakie" => string(pkgversion(Gallery.CairoMakie)),
        "Makie" => string(pkgversion(Gallery.Makie)),
        "PairPlots" => string(pkgversion(Gallery.PairPlots)),
    )
    record = Dict(
        "render" => Dict(
            "commit" => commit,
            "dirty" => dirty,
            "seed" => settings.seed,
            "px_per_unit" => PX_PER_UNIT,
            "julia" => string(VERSION),
            "packages" => packages,
        ),
        "assets" => entries,
    )
    path = joinpath(assets, "PROVENANCE.toml")
    open(path, "w") do io
        print(io, RECORD_HEADER)
        TOML.print(io, record; sorted = true)
    end
    println(path)
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
