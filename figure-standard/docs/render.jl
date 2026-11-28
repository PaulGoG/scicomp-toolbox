# Renders the images of docs/gallery.md into docs/assets/ and writes their record,
# docs/assets/PROVENANCE.toml: the commit and seed they were drawn from, the versions of
# the packages that drew them, and the size and SHA-256 of every file.
#
#     julia figure-standard/docs/render.jl

include(joinpath(@__DIR__, "..", "gallery", "activate.jl"))
include(joinpath(@__DIR__, "..", "gallery", "gallery.jl"))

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

Render every figure of the gallery under the shipped configuration into `docs/assets/`
and write their record ([`Gallery.render_documentation`](@ref)). The commit and the
state of the working tree are taken before the images change it; the images themselves
do not count as changes of the source. Prints the path of the record.
"""
function main()
    tool = dirname(@__DIR__)
    assets = joinpath(@__DIR__, "assets")
    settings = Gallery.load_settings(joinpath(tool, "config.toml"))
    commit = git_output("rev-parse", "HEAD")
    # everything of the tool but the images and their record
    changes = git_output("status", "--porcelain", "--", tool, ":(exclude)$assets")
    path = Gallery.render_documentation(assets, settings; commit, dirty = !isempty(changes))
    println(path)
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
