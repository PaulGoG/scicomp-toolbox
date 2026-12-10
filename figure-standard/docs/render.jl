# Renders the images of docs/gallery.md into docs/assets/ and writes their record,
# docs/assets/PROVENANCE.toml: the commit and seed they were drawn from, the machine and
# the versions of the packages that drew them, and the size and SHA-256 of every file.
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
state of the working tree, untracked files included, are taken before the images change
it; the images themselves do not count as changes of the source. Every drawing source
([`Gallery.drawing_sources`](@ref)) must be tracked by git, or nothing is drawn. Commit
and working tree are read again once the images are drawn; when either differs from the
first reading, the record is removed and an `ErrorException` thrown. Prints the path of
the record.
"""
function main()
    tool = dirname(@__DIR__)
    assets = joinpath(@__DIR__, "assets")
    settings = Gallery.load_settings(joinpath(tool, "config.toml"))
    # everything of the tool but the images and their record; untracked files are listed
    # whatever the user's setting, so that they cannot make the tree read as clean
    read_state() = (
        git_output("rev-parse", "HEAD"),
        git_output(
            "status",
            "--porcelain",
            "--untracked-files=all",
            "--",
            tool,
            ":(exclude)$assets",
        ),
    )
    commit, changes = read_state()
    sources = Gallery.drawing_sources(tool)
    tracked = success(
        pipeline(
            `git -C $tool ls-files --error-unmatch -- $sources`;
            stdout = devnull,
            stderr = devnull,
        ),
    )
    tracked || error(
        "a drawing source is not tracked by git: the record would name a commit that " *
        "does not hold it",
    )
    path = Gallery.render_documentation(assets, settings; commit, dirty = !isempty(changes))
    if read_state() != (commit, changes)
        rm(path)
        error(
            "the commit or the working tree changed while the images were drawn; " *
            "the record was not kept: draw again",
        )
    end
    println(path)
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
