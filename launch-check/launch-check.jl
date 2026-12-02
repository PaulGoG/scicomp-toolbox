#!/usr/bin/env julia
# launch-check — checks a Julia repository against the conventions of a public launch:
# licence holder, citation metadata, untracked manifests, bounded [compat] entries,
# Dependabot, workflows pinned by commit SHA with declared permissions and cancelling
# concurrency, a CI matrix over named Julia channels, formatter, changelog, README file
# tree and badge row, documentation, coverage, self-containment and commit history. It
# also generates the README badge row. The repository is only read.
#
#   julia run.jl launch-check [PATH] [--only ID,...] [--waive ID,...] [--verbose] [OPTIONS]
#   julia run.jl launch-check badges [PATH] [OPTIONS]
#   julia run.jl launch-check --list
#   OPTIONS: --repository USER/REPO  --branch NAME  --project-file FILE  --platform TEXT
#            --platform-logo SLUG  --config PATH
#
# Return values: 0 when no check fails, 1 when one does, 2 for invalid arguments or an
# invalid configuration, 3 when the tool itself fails.

# a failure to set up the environment of the tool is no verdict on the repository
try
    using Pkg
    Pkg.activate(@__DIR__; io = devnull)
    Pkg.instantiate(; io = devnull)
    using CommonMark: CommonMark
    using Logging: NullLogger, with_logger
    using Printf: @sprintf
    using TOML: TOML
    using YAML: YAML
catch err
    println(stderr, "launch-check: the environment of the tool could not be set up")
    showerror(stderr, err, catch_backtrace())
    println(stderr)
    exit(3)
end

const TOOLBOX_ROOT = normpath(joinpath(@__DIR__, ".."))
const OPTIONS_FILE = ".launch-check.toml"
const LICENSE_FILES = ("LICENSE", "LICENSE.md", "LICENSE.txt")
const DEPENDABOT_FILES = (".github/dependabot.yml", ".github/dependabot.yaml")
const PROJECT_NAMES = ("Project.toml", "JuliaProject.toml")

const WORKFLOW_PATH = r"^\.github/workflows/[^/]+\.ya?ml$"
const MANIFEST_NAME = r"^(?:Julia)?Manifest(?:-v\d+\.\d+)?\.toml$"
# a notice, not a sentence of the licence terms that begins with the word
const HOLDER_LINE = r"^\s*(?i:copyright)\s+(?:\((?i:c)\)|©|\d|[\[<]|\p{Lu})"
# the copyright of a licence text itself, as the GPL family states it
const LICENCE_TEXT_HOLDER = r"Free Software Foundation"i
# the end of the terms of the Apache and GPL licences; their appendix follows
const END_OF_TERMS = r"^\s*END OF TERMS AND CONDITIONS\s*$"
const EMAIL = r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+"
const CITE_WORDS = r"\bcit(?:e|es|ed|ations?|ing)\b"i
const BIBTEX_ENTRY = r"^\s*@\w+\s*\{"
# placeholders of the Apache, GPL and MIT licence templates
const TEMPLATE_HOLDER =
    r"\[(?:yyyy|year|fullname|name[^\]]*)\]|<(?:year|name[^>]*|copyright holders?)>"i
const COMMIT_SHA = r"^[0-9a-f]{40}$"
const IMAGE_DIGEST = r"@sha256:[0-9a-f]{64}$"
const RELEASE_COMMENT = r"^v?\d"
const SLUG = r"^[\w.-]+/[\w.-]+$"
const REMOTE_URL = r"github\.com[:/]([^/\s]+)/([^/\s]+?)(?:\.git)?/?$"
const RELEASE_TAG = r"^v\d+\.\d+\.\d+$"
const ARXIV_ID = r"^arXiv:(\d{4}\.\d{4,5})(?:v\d+)?$"i
const JOSS_DOI = r"^10\.21105/joss\."i
const ARXIV_DOI = r"^10\.48550/arXiv\.(\d{4}\.\d{4,5})(?:v\d+)?$"i
const ACTION_NAMES = ("action.yml", "action.yaml")
const SETUP_JULIA = "julia-actions/setup-julia@"
const BADGE = r"\[!\[([^\]]*)\]\(([^)\s]+)\)\]\(([^)\s]+)\)"
const BADGE_LINE = Regex("^$(BADGE.pattern)(?:\\s+$(BADGE.pattern))*\$")
# ASCII punctuation, escaped when a literal string enters a regex
const REGEX_SPECIAL = r"[!-/:-@\[-`{-~]"

# --- settings --------------------------------------------------------------------------

"""
    Settings(required_versions, optional_versions, version_keys, housekeeping, ecosystems,
             tree_max_lines, tree_within_lines)

Validated configuration: the Julia version names one CI matrix must hold together and
those it may hold besides, the matrix keys that carry Julia versions, the lower-case
workflow stems that get no badge, the Dependabot ecosystems that need an update entry,
the largest number of lines of the README file tree and the README line after which the
tree may not open.
"""
struct Settings
    required_versions::Vector{String}
    optional_versions::Vector{String}
    version_keys::Vector{String}
    housekeeping::Vector{String}
    ecosystems::Vector{String}
    tree_max_lines::Int
    tree_within_lines::Int
end

const SETTING_KEYS = Dict(
    "workflows" =>
        ("required_versions", "optional_versions", "version_keys", "housekeeping"),
    "dependabot" => ("ecosystems",),
    "readme" => ("tree_max_lines", "tree_within_lines"),
)

"""
    lower_case(values, name) -> Vector{String}

`values` unchanged when every entry is lower case; an `ArgumentError` naming `name`
otherwise, since a workflow stem is compared in lower case.
"""
function lower_case(values::Vector{String}, name::AbstractString)
    for value in values
        value == lowercase(value) ||
            throw(ArgumentError("$name: entries are lower case, got $(repr(value))"))
    end
    return values
end

"""
    string_list(table, section, key, default; nonempty) -> Vector{String}

Value of `key` in `table` (`default` when absent) as a vector of non-empty strings; with
`nonempty`, the vector itself must not be empty. Throws an `ArgumentError` naming
`[section].key` otherwise.
"""
function string_list(
    table::AbstractDict,
    section::AbstractString,
    key::AbstractString,
    default::Vector{String};
    nonempty::Bool,
)
    value = get(table, key, default)
    valid =
        value isa AbstractVector &&
        all(x -> x isa AbstractString && !isempty(x), value) &&
        !(nonempty && isempty(value))
    valid || throw(
        ArgumentError(
            "[$section].$key must be a $(nonempty ? "non-empty " : "")list of non-empty " *
            "strings, got $(repr(value))",
        ),
    )
    return String[String(x) for x in value]
end

"""
    bounded_integer(table, section, key, default, low, high) -> Int

Value of `key` in `table` (`default` when absent), an integer other than `Bool` in
`[low, high]`. Throws an `ArgumentError` naming `[section].key` otherwise.
"""
function bounded_integer(
    table::AbstractDict,
    section::AbstractString,
    key::AbstractString,
    default::Int,
    low::Int,
    high::Int,
)
    value = get(table, key, default)
    (value isa Integer && !(value isa Bool) && low <= value <= high) || throw(
        ArgumentError(
            "[$section].$key must be an integer in [$low, $high], got $(repr(value))",
        ),
    )
    return Int(value)
end

"""
    validate_settings(raw::AbstractDict) -> Settings

Enforce the schema of the configuration tables `[workflows]`, `[dependabot]` and
`[readme]`; absent keys take the defaults of the shipped `config.toml`. Fails with an
`ArgumentError` naming the offending section or key.
"""
function validate_settings(raw::AbstractDict)
    for key in keys(raw)
        haskey(SETTING_KEYS, key) || throw(
            ArgumentError(
                "unknown section [$key]; allowed: " *
                join(("[$name]" for name in sort!(collect(keys(SETTING_KEYS)))), ", "),
            ),
        )
    end
    tables = Dict{String, AbstractDict}()
    for (name, known) in SETTING_KEYS
        table = get(raw, name, Dict{String, Any}())
        table isa AbstractDict || throw(ArgumentError("[$name] must be a table"))
        for key in keys(table)
            key in known || throw(
                ArgumentError("unknown key [$name].$key; allowed: $(join(known, ", "))"),
            )
        end
        tables[name] = table
    end
    workflows = tables["workflows"]
    readme = tables["readme"]
    return Settings(
        string_list(
            workflows,
            "workflows",
            "required_versions",
            ["min", "1"];
            nonempty = true,
        ),
        string_list(
            workflows,
            "workflows",
            "optional_versions",
            ["lts", "pre", "nightly"];
            nonempty = false,
        ),
        string_list(
            workflows,
            "workflows",
            "version_keys",
            ["version", "julia-version"];
            nonempty = true,
        ),
        lower_case(
            string_list(
                workflows,
                "workflows",
                "housekeeping",
                ["tagbot", "compathelper", "register", "docpreviewcleanup"];
                nonempty = false,
            ),
            "[workflows].housekeeping",
        ),
        string_list(
            tables["dependabot"],
            "dependabot",
            "ecosystems",
            ["julia", "github-actions"];
            nonempty = true,
        ),
        bounded_integer(readme, "readme", "tree_max_lines", 20, 5, 60),
        bounded_integer(readme, "readme", "tree_within_lines", 40, 5, 200),
    )
end

"""
    load_settings(path::AbstractString) -> Settings

Parse and validate a configuration file. Throws an `ArgumentError` when the file is
missing or is not valid TOML.
"""
function load_settings(path::AbstractString)
    isfile(path) || throw(ArgumentError("configuration file not found: $path"))
    text = try
        read(path, String)
    catch err
        err isa Union{SystemError, Base.IOError} || rethrow()
        throw(ArgumentError("configuration file not readable: $path"))
    end
    raw = TOML.tryparse(text)
    raw isa TOML.ParserError &&
        throw(ArgumentError("$path: not valid TOML: $(sprint(showerror, raw))"))
    return validate_settings(raw)
end

# --- repository ------------------------------------------------------------------------

"""
    RepositoryOptions(project_file, platform, platform_logo, repository, branch, waive)

Per-repository options of `.launch-check.toml`: the project file whose `[compat].julia`
the Julia badge reads, the platform constraint and its Simple Icons slug for the platform
badge, the `USER/REPO` slug and default branch, each `""` when unset, and the waived
checks with their reasons (check id => reason).
"""
struct RepositoryOptions
    project_file::String
    platform::String
    platform_logo::String
    repository::String
    branch::String
    waive::Dict{String, String}
end

"""
    Repository(root, tracked, slug, branch, tags)

What git reports about the audited repository: the absolute path of its top level, the
tracked paths (relative, `/`-separated, sorted), the GitHub slug `USER/REPO` (`""` when
unknown), the default branch and the tags.
"""
struct Repository
    root::String
    tracked::Vector{String}
    slug::String
    branch::String
    tags::Vector{String}
end

"""
    git(root, args...) -> Tuple{Bool, String}

Run `git --no-optional-locks -C root args...` with standard error discarded. Returns
whether it succeeded and its untrimmed standard output.
"""
function git(root::AbstractString, args::AbstractString...)
    out = IOBuffer()
    argv = collect(args)
    command = `git --no-optional-locks -C $root $argv`
    ok = success(pipeline(command; stdin = devnull, stdout = out, stderr = devnull))
    return ok, String(take!(out))
end

"""
    validate_slug(slug, source) -> String

`slug` when it has the form `USER/REPO`; otherwise an `ArgumentError` naming `source`.
"""
function validate_slug(slug::AbstractString, source::AbstractString)
    occursin(SLUG, slug) ||
        throw(ArgumentError("$source must have the form USER/REPO, got '$slug'"))
    return String(slug)
end

"""
    read_repository(root::AbstractString; repository = "", branch = "") -> Repository

Read the tracked paths that are regular files at their own path in the work tree, the
GitHub slug, default branch and tags of the git work tree whose top level is `root`. The
slug is `repository` when given, else parsed from the GitHub URL of the remote `origin`,
else `""`; the branch is `branch` when given, else the target of `origin/HEAD`, else the
current branch, else `"main"`. A deleted file, a symbolic link, a directory (a submodule)
and a file reached through a linked directory are left out. Throws an `ArgumentError`
when `root` is not the top level of a work tree or `repository` is not of the form
`USER/REPO`, and an `ErrorException`, a failure of the tool, when git is missing or cannot
list the files. Nothing is written to the repository.
"""
function read_repository(
    root::AbstractString;
    repository::AbstractString = "",
    branch::AbstractString = "",
)
    isempty(repository) || validate_slug(repository, "repository")
    Sys.which("git") === nothing && error("git is not on PATH")
    isdir(root) || throw(ArgumentError("not a directory: $root"))
    top_level = realpath(root)
    ok, top = git(top_level, "rev-parse", "--show-toplevel")
    (ok && !isempty(chomp(top)) && realpath(String(chomp(top))) == top_level) ||
        throw(ArgumentError("not the top level of a git work tree: $root"))

    ok, payload = git(top_level, "ls-files", "-z")
    ok || error("git ls-files failed in $root")
    tracked = sort!(String.(split(payload, '\0'; keepempty = false)))
    # a regular file at its own path: no link, no directory, no file reached through a
    # linked directory
    function own_file(path)
        full = joinpath(top_level, path)
        (isfile(full) && !islink(full)) || return false
        # no directory on the way is a link either
        parts = split(path, '/')
        return !any(k -> islink(joinpath(top_level, parts[1:k]...)), 1:(length(parts) - 1))
    end
    filter!(own_file, tracked)

    slug = String(repository)
    if isempty(slug)
        ok, url = git(top_level, "remote", "get-url", "origin")
        m = ok ? match(REMOTE_URL, strip(url)) : nothing
        m === nothing || (slug = "$(m.captures[1])/$(m.captures[2])")
    end

    name = String(branch)
    if isempty(name)
        ok, head =
            git(top_level, "symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD")
        head = String(strip(head))
        ok && !isempty(head) && (name = String(chopprefix(head, "origin/")))
    end
    if isempty(name)
        ok, current = git(top_level, "branch", "--show-current")
        ok && (name = String(strip(current)))
    end
    isempty(name) && (name = "main")

    ok, tag_text = git(top_level, "tag", "--list")
    tags = ok ? String.(filter(!isempty, strip.(split(tag_text, '\n')))) : String[]
    return Repository(top_level, tracked, slug, name, tags)
end

"""
    read_tracked(repo::Repository, path::AbstractString) -> Union{String, Nothing}

Content of the tracked file `path` (relative to the root), or `nothing` when `path` is
not tracked or cannot be read. A symbolic link is not read, since git and GitHub hold the
link and not the file it points to.
"""
function read_tracked(repo::Repository, path::AbstractString)
    path in repo.tracked || return nothing
    full = joinpath(repo.root, path)
    islink(full) && return nothing
    isfile(full) || return nothing
    return try
        read(full, String)
    catch err
        err isa Union{SystemError, Base.IOError} || rethrow()
        nothing
    end
end

"""
    first_tracked(repo::Repository, candidates) -> Union{String, Nothing}

The first path of `candidates` that is tracked, or `nothing`.
"""
function first_tracked(repo::Repository, candidates)
    for path in candidates
        path in repo.tracked && return String(path)
    end
    return nothing
end

"""
    load_repository_options(repo::Repository) -> RepositoryOptions

Read the tracked file `.launch-check.toml` at the root of `repo`; every field is empty
when it is absent. Throws an `ArgumentError` naming the key or check id for invalid TOML,
an unknown key, a value that is not a string, a waiver of an unknown check or with an
empty reason, and a `project_file` that is not tracked.
"""
function load_repository_options(repo::Repository)
    text = read_tracked(repo, OPTIONS_FILE)
    text === nothing && return RepositoryOptions("", "", "", "", "", Dict{String, String}())
    raw = TOML.tryparse(text)
    raw isa TOML.ParserError &&
        throw(ArgumentError("$OPTIONS_FILE: not valid TOML: $(sprint(showerror, raw))"))
    string_keys = ("project_file", "platform", "platform_logo", "repository", "branch")
    for key in keys(raw)
        (key in string_keys || key == "waive") || throw(
            ArgumentError(
                "$OPTIONS_FILE: unknown key '$key'; allowed: " *
                join((string_keys..., "waive"), ", "),
            ),
        )
    end
    values = Dict{String, String}()
    for key in string_keys
        value = get(raw, key, "")
        value isa AbstractString ||
            throw(ArgumentError("$OPTIONS_FILE: $key must be a string, got $(repr(value))"))
        values[key] = String(value)
    end
    project_file = values["project_file"]
    (isempty(project_file) || project_file in repo.tracked) || throw(
        ArgumentError("$OPTIONS_FILE: project_file '$project_file' is not a tracked file"),
    )
    table = get(raw, "waive", Dict{String, Any}())
    table isa AbstractDict ||
        throw(ArgumentError("$OPTIONS_FILE: waive must be a table of check id = reason"))
    waive = Dict{String, String}()
    for (id, reason) in table
        id in CHECK_IDS ||
            throw(ArgumentError("$OPTIONS_FILE: [waive].$id: unknown check id '$id'"))
        (reason isa AbstractString && !isempty(strip(reason))) || throw(
            ArgumentError("$OPTIONS_FILE: [waive].$id needs a non-empty reason string"),
        )
        waive[id] = String(reason)
    end
    return RepositoryOptions(
        project_file,
        values["platform"],
        values["platform_logo"],
        values["repository"],
        values["branch"],
        waive,
    )
end

# --- text ------------------------------------------------------------------------------

"""
    text_lines(text::AbstractString) -> Vector{SubString{String}}

Lines of `text` without their terminators (`\\n` or `\\r\\n`); a final terminator opens
no further line. A leading byte-order mark is dropped.
"""
text_lines(text::AbstractString) = split(chomp(chopprefix(text, "\ufeff")), r"\r?\n")

"""
    MarkdownDocument

What launch-check reads of a Markdown file, by line numbers of [`text_lines`](@ref):
`blocks`, the fenced code blocks as `(open, close, content)` (the lines of the opening and
closing fence, `close` 0 for a block left open at the end, and the content lines);
`hidden`, the lines of every code block, fenced or indented, and of every HTML comment,
which count neither as headings nor as badges; `comment`, the lines of an HTML comment
that starts a line outside code blocks, from that line to the first line holding `-->`,
and of an HTML block that is a comment inside a list item or a block quote;
`headings`, the headings of the document, not those inside block quotes or list items,
ATX and setext as `(line, last, level, text)`, from the first to the last line of the
heading (the underline of a setext heading included) with its plain text.
"""
struct MarkdownDocument
    blocks::Vector{@NamedTuple{open::Int, close::Int, content::Vector{Int}}}
    hidden::BitVector
    comment::BitVector
    headings::Vector{@NamedTuple{line::Int, last::Int, level::Int, text::String}}
end

"""
    plain_text(node) -> String

Plain text of the inline descendants of `node`, stripped.
"""
function plain_text(node)
    io = IOBuffer()
    for (child, entering) in node
        entering || continue
        if child.t isa CommonMark.Text || child.t isa CommonMark.Code
            print(io, child.literal)
        elseif child.t isa CommonMark.SoftBreak || child.t isa CommonMark.LineBreak
            print(io, ' ')
        end
    end
    return String(strip(String(take!(io))))
end

"""
    markdown_document(lines) -> MarkdownDocument

Parse Markdown `lines` with the CommonMark parser of CommonMark.jl, which follows the
CommonMark specification (https://spec.commonmark.org), and read the blocks, hidden and
comment lines and headings by their source positions.
"""
function markdown_document(lines::AbstractVector{<:AbstractString})
    n = length(lines)
    blocks = @NamedTuple{open::Int, close::Int, content::Vector{Int}}[]
    hidden = falses(n)
    comment = falses(n)
    headings = @NamedTuple{line::Int, last::Int, level::Int, text::String}[]
    parser = CommonMark.Parser()
    tree = parser(join(lines, "\n"))
    for (node, entering) in tree
        entering || continue
        (first_line, _), (last_line, _) = node.sourcepos
        if node.t isa CommonMark.CodeBlock
            hidden[max(first_line, 1):min(last_line, n)] .= true
            if node.t.is_fenced
                open = first_line
                closed =
                    first_line < last_line <= n &&
                    last_line - first_line == count('\n', node.literal) + 1
                close = closed ? last_line : 0
                content =
                    closed ? ((first_line + 1):(last_line - 1)) :
                    ((first_line + 1):min(last_line, n))
                push!(blocks, (; open, close, content = collect(content)))
            end
        elseif node.t isa CommonMark.HtmlBlock && startswith(lstrip(node.literal), "<!--")
            # a comment block inside a list item or a quote, which the line scan misses
            comment[max(first_line, 1):min(last_line, n)] .= true
        elseif node.t isa CommonMark.Heading && node.parent === tree
            push!(
                headings,
                (;
                    line = first_line,
                    last = last_line,
                    level = node.t.level,
                    text = plain_text(node),
                ),
            )
        end
    end
    in_comment = false
    for (i, line) in enumerate(lines)
        hidden[i] && continue
        if !in_comment && startswith(lstrip(line), "<!--")
            in_comment = true
        end
        if in_comment
            comment[i] = true
            occursin("-->", line) && (in_comment = false)
        end
    end
    hidden .|= comment
    return MarkdownDocument(blocks, hidden, comment, headings)
end

"""
    code_blocks(lines) -> Vector{@NamedTuple{open::Int, close::Int, content::Vector{Int}}}

Fenced code blocks of Markdown `lines`; see [`markdown_document`](@ref).
"""
code_blocks(lines::AbstractVector{<:AbstractString}) = markdown_document(lines).blocks

"""
    UniqueKeyDict()

Mapping type for YAML.jl that refuses a key given twice in one mapping, which YAML.jl
would otherwise resolve silently to the last value. Used only to validate a text.
"""
struct UniqueKeyDict <: AbstractDict{Any, Any}
    entries::Dict{Any, Any}
end
UniqueKeyDict() = UniqueKeyDict(Dict{Any, Any}())
function Base.setindex!(dict::UniqueKeyDict, value, key)
    haskey(dict.entries, key) && throw(ArgumentError("duplicate key $(repr(key))"))
    dict.entries[key] = value
    return dict
end
Base.getindex(dict::UniqueKeyDict, key) = dict.entries[key]
Base.get(dict::UniqueKeyDict, key, default) = get(dict.entries, key, default)
Base.haskey(dict::UniqueKeyDict, key) = haskey(dict.entries, key)
Base.length(dict::UniqueKeyDict) = length(dict.entries)
Base.iterate(dict::UniqueKeyDict, state...) = iterate(dict.entries, state...)

"""
    load_yaml(text::AbstractString) -> Tuple{Bool, Any}

Whether `text` is valid YAML of at most one document without a key repeated in a mapping,
and the value of that document (`nothing` for an empty text or an invalid one).
"""
function load_yaml(text::AbstractString)
    documents = try
        # YAML.jl logs a repeated key before storing it; the refusal is the verdict
        with_logger(NullLogger()) do
            collect(YAML.load_all(text; dicttype = UniqueKeyDict))
        end
    catch err
        # what the parser reports about the text; any other error is a failure of the tool
        err isa YAML_ERRORS || rethrow()
        return (false, nothing)
    end
    length(documents) > 1 && return (false, nothing)
    return (true, isempty(documents) ? nothing : YAML.load(text))
end

"Errors by which YAML.jl reports a text that is not valid YAML."
const YAML_ERRORS = Union{
    YAML.ScannerError,
    YAML.ParserError,
    YAML.ComposerError,
    YAML.ConstructorError,
    ArgumentError,
}

"""
    nonempty_string(value) -> Bool

Whether `value` is a string holding more than whitespace.
"""
nonempty_string(value) = value isa AbstractString && !isempty(strip(value))

"""
    table_of(dict::AbstractDict, key) -> AbstractDict

The table stored under `key` in `dict`, or an empty one when it is absent or not a table.
"""
function table_of(dict::AbstractDict, key)
    table = get(dict, key, nothing)
    return table isa AbstractDict ? table : Dict{String, Any}()
end

"""
    stem(path::AbstractString) -> String

Base name of `path` without its extension.
"""
stem(path::AbstractString) = String(first(splitext(basename(path))))

"""
    regex_escape(text::AbstractString) -> String

`text` with every ASCII punctuation character escaped, so that a regex matches it
literally.
"""
regex_escape(text::AbstractString) = replace(text, REGEX_SPECIAL => m -> "\\" * m)

# --- workflows -------------------------------------------------------------------------

"""
    Workflow(path, text, document)

A tracked workflow file: its path relative to the root, its text (`""` when unreadable)
and its parsed document, `nothing` when the text is not valid YAML or not a mapping.
"""
struct Workflow
    path::String
    text::String
    document::Union{Dict{Any, Any}, Nothing}
end

"""
    read_workflows(repo::Repository) -> Vector{Workflow}

The tracked files matching `.github/workflows/*.yml` or `*.yaml`, sorted by base name.
"""
function read_workflows(repo::Repository)
    workflows = Workflow[]
    paths = filter(path -> occursin(WORKFLOW_PATH, path), repo.tracked)
    for path in sort!(paths; by = basename)
        text = read_tracked(repo, path)
        document = nothing
        if text !== nothing
            valid, value = load_yaml(text)
            (valid && value isa AbstractDict) && (document = Dict{Any, Any}(value))
        end
        push!(workflows, Workflow(path, something(text, ""), document))
    end
    return workflows
end

"""
    job_entries(document::AbstractDict) -> Vector{Pair{String, Any}}

The jobs of a workflow document as `id => job`, sorted by id; empty when `jobs` is
absent or not a mapping.
"""
function job_entries(document::AbstractDict)
    jobs = get(document, "jobs", nothing)
    jobs isa AbstractDict || return Pair{String, Any}[]
    return sort!(Pair{String, Any}[string(id) => job for (id, job) in jobs]; by = first)
end

"""
    uses_values(document::AbstractDict) -> Vector{String}

The distinct string `uses` values of a workflow document, from `jobs.<id>.uses` and
`jobs.<id>.steps[*].uses`, in the order of the sorted job ids and their steps.
"""
function uses_values(document::AbstractDict)
    values = String[]
    add(value) = (value isa AbstractString && !(value in values)) && push!(values, value)
    for (_, job) in job_entries(document)
        job isa AbstractDict || continue
        add(get(job, "uses", nothing))
        steps = get(job, "steps", nothing)
        steps isa AbstractVector || continue
        for step in steps
            step isa AbstractDict && add(get(step, "uses", nothing))
        end
    end
    return values
end

"""
    uses_line(value::AbstractString) -> Regex

Pattern of a line `uses: <value>`, the value optionally quoted and the line optionally a
list item, followed by an optional comment, which is the second capture.
"""
uses_line(value::AbstractString) = Regex(
    "^\\s*(?:-\\s+)?uses:\\s*(['\"]?)" *
    regex_escape(value) *
    "\\1\\s*(?:#\\s*(.*?))?\\s*\$",
)

"""
    value_line(value::AbstractString) -> Regex

Pattern of a line that ends with `value` in another YAML form than `uses: <value>`: after
an anchor, in a flow mapping or under a quoted key. The comment is the only capture.
"""
value_line(value::AbstractString) = Regex(
    "(?<![\\w./@-])" * regex_escape(value) * "['\"]?\\s*\\}?\\s*(?:#\\s*(.*?))?\\s*\$",
)

"""
    trailing_comment(text) -> Union{String, Nothing}

The YAML comment of the rest of a line: the text after the first `#` that follows
whitespace (or starts `text`) outside single- and double-quoted scalars, stripped;
`nothing` when there is none. A quote opens a scalar only where a scalar can begin (after
whitespace, `,`, `:`, `[` or `{`), so the apostrophe of a plain scalar (`it's`) opens
none; a backslash escapes the next character inside double quotes, and `''` inside single
quotes closes and reopens them.
"""
function trailing_comment(text::AbstractString)
    quote_char = nothing
    escaped = false
    # a single quote just closed: a second one makes `''`, a quote inside the scalar
    closed_single = false
    previous = ' '
    for (i, c) in pairs(text)
        reopen = closed_single && c == '\''
        closed_single = false
        if reopen
            quote_char = '\''
        elseif quote_char == '"' && escaped
            escaped = false
        elseif quote_char == '"' && c == '\\'
            escaped = true
        elseif quote_char !== nothing
            if c == quote_char
                closed_single = c == '\''
                quote_char = nothing
            end
        elseif (c == '"' || c == '\'') &&
               (isspace(previous) || previous in (',', ':', '[', '{'))
            quote_char = c
        elseif c == '#' && isspace(previous)
            return String(strip(SubString(text, nextind(text, i))))
        end
        previous = c
    end
    return nothing
end

"""
    uses_key_line(value::AbstractString) -> Regex

Pattern of a line that gives the key `uses` the value `value` in a form other than a
block line `uses: <value>`: in a flow mapping (`{uses: <value>, with: ...}`), under a
quoted key, or after an anchor; the value may be followed by further keys. No capture.
"""
uses_key_line(value::AbstractString) = Regex(
    "(?<![\\w-])[\"']?uses[\"']?\\s*:\\s*(?:&[\\w-]+\\s+)?([\"']?)" *
    regex_escape(value) *
    "\\1(?![\\w./@-])",
)

"""
    uses_occurrences(lines, value) -> Vector{Tuple{Int, Union{String, Nothing}}}

Line number and comment of every line that gives the `uses` value `value`: in line
order, every line matching [`uses_line`](@ref) and every other non-comment line matching
[`uses_key_line`](@ref) (its comment taken from the remainder of the line). When none of
those match, falls back to every line matching [`value_line`](@ref), or `[(0, nothing)]`
if none does.
"""
function uses_occurrences(lines::AbstractVector{<:AbstractString}, value::AbstractString)
    uses_pattern = uses_line(value)
    key_pattern = uses_key_line(value)
    occurrences = Tuple{Int, Union{String, Nothing}}[]
    for (i, line) in enumerate(lines)
        m = match(uses_pattern, line)
        if m !== nothing
            comment = last(m.captures)
            push!(occurrences, (i, comment === nothing ? nothing : String(comment)))
        elseif !startswith(lstrip(line), '#')
            m_key = match(key_pattern, line)
            m_key === nothing && continue
            after = m_key.offset + ncodeunits(m_key.match)
            tail = after <= ncodeunits(line) ? SubString(line, after) : ""
            comment = trailing_comment(tail)
            push!(occurrences, (i, comment))
        end
    end
    isempty(occurrences) || return occurrences
    value_pattern = value_line(value)
    for (i, line) in enumerate(lines)
        m = match(value_pattern, line)
        m === nothing && continue
        comment = last(m.captures)
        push!(occurrences, (i, comment === nothing ? nothing : String(comment)))
    end
    isempty(occurrences) || return occurrences
    return Tuple{Int, Union{String, Nothing}}[(0, nothing)]
end

"""
    pin_details(path, text, values) -> Vector{String}

One detail line per occurrence of a `uses` value of `values` in `text` that
[`pin_finding`](@ref) objects to, prefixed by `path` and the line number.
"""
function pin_details(path::AbstractString, text::AbstractString, values)
    details = String[]
    lines = text_lines(text)
    for value in values, (line, comment) in uses_occurrences(lines, value)
        finding = pin_finding(value, comment)
        finding === nothing || push!(details, "$path:$line: $value $finding")
    end
    return details
end

"""
    action_uses(document::AbstractDict) -> Vector{String}

The distinct string `uses` values of the steps of a composite action (`runs.steps`).
"""
function action_uses(document::AbstractDict)
    values = String[]
    runs = get(document, "runs", nothing)
    steps = runs isa AbstractDict ? get(runs, "steps", nothing) : nothing
    steps isa AbstractVector || return values
    for step in steps
        value = step isa AbstractDict ? get(step, "uses", nothing) : nothing
        (value isa AbstractString && !(value in values)) && push!(values, value)
    end
    return values
end

"""
    pin_finding(value, comment) -> Union{String, Nothing}

Judgement of one occurrence of the `uses` value `value` with its line comment (`nothing`
when absent): `nothing` for a local reference and for a reference pinned by a commit SHA
with a release comment, otherwise the finding that follows the value in the detail line.
"""
function pin_finding(value::AbstractString, comment::Union{AbstractString, Nothing})
    (startswith(value, "./") || startswith(value, "../")) && return nothing
    if startswith(value, "docker://")
        occursin(IMAGE_DIGEST, value) && return nothing
        return "is not pinned by a digest"
    end
    at = findlast('@', value)
    (at === nothing || !occursin(COMMIT_SHA, value[nextind(value, at):end])) &&
        return "is not pinned by a commit SHA"
    (comment === nothing || !occursin(RELEASE_COMMENT, comment)) &&
        return "has no release comment"
    return nothing
end

"""
    declares_permissions(value) -> Bool

Whether a workflow or job mapping holds a `permissions` key with a value; the empty
mapping `{}`, which grants nothing, is one.
"""
declares_permissions(value) =
    value isa AbstractDict && get(value, "permissions", nothing) !== nothing

"""
    read_only(permissions) -> Bool

Whether a `permissions` value grants nothing beyond read access: `{}`, `read-all`, or a
mapping whose every scope is `read` or `none`.
"""
read_only(permissions) =
    permissions == "read-all" ||
    permissions isa AbstractDict && all(v -> v in ("read", "none"), values(permissions))

"""
    cancels(concurrency) -> Bool

Whether a `concurrency` value is a mapping with a non-empty `group` (GitHub refuses a
workflow without one) whose `cancel-in-progress` is `true` or an expression `\${{ ... }}`
other than the literal `\${{ false }}`.
"""
function cancels(concurrency)
    concurrency isa AbstractDict || return false
    nonempty_string(get(concurrency, "group", nothing)) || return false
    flag = get(concurrency, "cancel-in-progress", nothing)
    flag === true && return true
    flag isa AbstractString || return false
    expression = match(r"^\s*\$\{\{\s*(.*?)\s*\}\}\s*$"s, flag)
    return expression !== nothing && expression.captures[1] != "false"
end

# --- results ---------------------------------------------------------------------------

"""
    CheckResult(id::String, status::Symbol, details::Vector{String})

Outcome of one check: its id, the status `:ok`, `:fail`, `:note` (a finding that does
not fail) or `:waived`, and one line per finding (the reason for a waived check).
"""
struct CheckResult
    id::String
    status::Symbol
    details::Vector{String}
end

"""
    outcome(id, details; status = :fail) -> CheckResult

`:ok` without details when `details` is empty, otherwise `status` with `details`.
"""
outcome(id::AbstractString, details::Vector{String}; status::Symbol = :fail) =
    isempty(details) ? CheckResult(String(id), :ok, String[]) :
    CheckResult(String(id), status, details)

# --- checks ----------------------------------------------------------------------------

"""
    check_license(repo, settings, options) -> CheckResult

The first tracked of `LICENSE`, `LICENSE.md`, `LICENSE.txt` at the root holds a
copyright holder line, and no holder line holds an e-mail address or the placeholders of
a licence template. A holder line is a notice: `Copyright` followed by `(c)`, `©`, a
year, a placeholder or a capitalised name, not a sentence of the terms that begins with
the word (`copyright notice`, `copyright license`). The notice of
the licence text itself (the Free Software Foundation in the GPL family) is no holder,
and the template in the appendix after `END OF TERMS AND CONDITIONS` of the Apache and
GPL licences is part of their verbatim text.
"""
function check_license(repo::Repository, ::Settings, ::RepositoryOptions)
    name = first_tracked(repo, LICENSE_FILES)
    text = name === nothing ? nothing : read_tracked(repo, name)
    text === nothing && return outcome("license", ["no LICENSE at the repository root"])
    details = String[]
    holders = 0
    appendix = false
    for (i, line) in enumerate(text_lines(text))
        occursin(END_OF_TERMS, line) && (appendix = true)
        occursin(HOLDER_LINE, line) || continue
        occursin(LICENCE_TEXT_HOLDER, line) && continue
        template = occursin(TEMPLATE_HOLDER, line)
        (appendix && template) && continue
        holders += 1
        occursin(EMAIL, line) &&
            push!(details, "$name:$i: e-mail address in the holder line")
        template && push!(details, "$name:$i: the holder line is the unedited template")
    end
    holders == 0 && push!(details, "$name: no copyright holder line")
    return outcome("license", details)
end

"""
    check_citation(repo, settings, options) -> CheckResult

`CITATION.cff` at the root is a YAML mapping with `cff-version`, `message` and `title`
as non-empty strings, and `authors` as a non-empty list of mappings.
"""
function check_citation(repo::Repository, ::Settings, ::RepositoryOptions)
    text = read_tracked(repo, "CITATION.cff")
    text === nothing && return outcome("citation", ["no CITATION.cff"])
    valid, document = load_yaml(text)
    valid || return outcome("citation", ["CITATION.cff: not valid YAML"])
    document isa AbstractDict || return outcome("citation", ["CITATION.cff: not a mapping"])
    details = String[]
    for key in ("cff-version", "message", "title", "authors")
        if !haskey(document, key)
            push!(details, "CITATION.cff: missing key '$key'")
        elseif key in ("cff-version", "message", "title") && !nonempty_string(document[key])
            push!(details, "CITATION.cff: '$key' is not a non-empty string")
        elseif key == "authors"
            authors = document[key]
            valid_authors =
                authors isa AbstractVector &&
                !isempty(authors) &&
                all(author -> author isa AbstractDict, authors)
            valid_authors || push!(
                details,
                "CITATION.cff: 'authors' is not a non-empty list of mappings",
            )
        end
    end
    return outcome("citation", details)
end

"""
    check_cite_section(repo, settings, options) -> CheckResult

`README.md` holds, outside code blocks, a heading on citing, and a fenced code block
with a BibTeX entry lies between it and the next heading of the same or a higher level.
"""
function check_cite_section(repo::Repository, ::Settings, ::RepositoryOptions)
    text = read_tracked(repo, "README.md")
    text === nothing && return outcome("cite-section", ["no README.md"])
    lines = text_lines(text)
    document = markdown_document(lines)
    headings = document.headings
    cite = [(k, h) for (k, h) in enumerate(headings) if occursin(CITE_WORDS, h.text)]
    isempty(cite) && return outcome("cite-section", ["README.md: no heading on citing"])
    details = String[]
    for (k, heading) in cite
        following = findfirst(h -> h.level <= heading.level, headings[(k + 1):end])
        stop = following === nothing ? length(lines) + 1 : headings[k + following].line
        entry = any(document.blocks) do block
            heading.last < block.open < stop &&
                any(i -> occursin(BIBTEX_ENTRY, lines[i]), block.content)
        end
        entry && return outcome("cite-section", String[])
        push!(details, "README.md:$(heading.line): no BibTeX entry under the heading")
    end
    return outcome("cite-section", details)
end

"""
    check_manifest(repo, settings, options) -> CheckResult

No `Manifest.toml`, `JuliaManifest.toml` or versioned manifest is tracked.
"""
function check_manifest(repo::Repository, ::Settings, ::RepositoryOptions)
    manifests = filter(path -> occursin(MANIFEST_NAME, basename(path)), repo.tracked)
    details = String["$path is tracked" for path in manifests]
    return outcome("manifest", details)
end

"""
    project_files(repo::Repository) -> Vector{String}

Tracked paths whose base name is `Project.toml` or `JuliaProject.toml`.
"""
project_files(repo::Repository) =
    filter(path -> basename(path) in PROJECT_NAMES, repo.tracked)

"""
    compat_verdict(entry) -> Symbol

How Pkg reads a `[compat]` entry: `:invalid` when it is not a string its parser accepts
(`*`, an empty string, `<=`, `<0` and components beyond 32 bits among them),
`:unbounded` when one of the ranges it admits has no upper limit (`>= 1.2`, `≥ 1.2`),
`:bounded` otherwise. `Pkg.Types.semver_spec` is not public API of Pkg; the tests pin
the readings relied on.
"""
function compat_verdict(entry)
    entry isa AbstractString || return :invalid
    spec = try
        Pkg.Types.semver_spec(entry)
    catch err
        err isa Union{ErrorException, ArgumentError, OverflowError, InexactError} ||
            rethrow()
        return :invalid
    end
    # an upper bound of no components is no bound
    return any(range -> range.upper.n == 0, spec.ranges) ? :unbounded : :bounded
end

"""
    compat_finding!(details, path, name, entry) -> Vector{String}

Append to `details` the finding on the `[compat]` entry `entry` of `name` in the
project file `path`: no upper bound, or not an entry Pkg accepts ([`compat_verdict`](@ref)).
"""
function compat_finding!(details::Vector{String}, path, name, entry)
    verdict = compat_verdict(entry)
    verdict == :unbounded && push!(details, "$path: $name = \"$entry\" has no upper bound")
    verdict == :invalid &&
        push!(details, "$path: $name = $(repr(entry)) is not a compat entry Pkg accepts")
    return details
end

"""
    path_source(sources::AbstractDict, name::AbstractString) -> Bool

Whether the `[sources]` table gives `name` by a local path.
"""
function path_source(sources::AbstractDict, name::AbstractString)
    source = get(sources, name, nothing)
    return source isa AbstractDict && haskey(source, "path")
end

"""
    check_compat(repo, settings, options) -> CheckResult

Every tracked project file is valid TOML with a `[compat]` entry for `julia` and for
every name of `[deps]`, `[weakdeps]` and `[extras]` (exempt: a name with a `[sources]`
path, and, in a project file without `uuid`, a package of this repository), and every
`[compat]` entry carries an upper bound.
"""
function check_compat(repo::Repository, ::Settings, ::RepositoryOptions)
    paths = project_files(repo)
    isempty(paths) && return outcome("compat", ["no Project.toml tracked"])
    projects = Dict{String, Any}()
    for path in paths
        text = read_tracked(repo, path)
        projects[path] = text === nothing ? nothing : TOML.tryparse(text)
    end
    packages = Set{Any}(
        project["uuid"] for project in values(projects) if
        project isa AbstractDict && haskey(project, "uuid")
    )
    details = String[]
    for path in paths
        project = projects[path]
        if !(project isa AbstractDict)
            push!(details, "$path: not valid TOML")
            continue
        end
        compat = table_of(project, "compat")
        sources = table_of(project, "sources")
        uuids = Dict{String, Any}()
        for section in ("deps", "weakdeps", "extras")
            merge!(uuids, Dict(string(k) => v for (k, v) in table_of(project, section)))
        end
        delete!(uuids, "julia")
        checked = ["julia"; sort!(collect(keys(uuids)))]
        is_package = haskey(project, "uuid")
        for name in checked
            if haskey(compat, name)
                compat_finding!(details, path, name, compat[name])
            elseif name == "julia" || !(
                path_source(sources, name) ||
                (!is_package && get(uuids, name, nothing) in packages)
            )
                # an environment takes a repo package by path without a version
                push!(details, "$path: $name has no [compat] entry")
            end
        end
        for name in sort!([string(key) for key in keys(compat) if !(key in checked)])
            compat_finding!(details, path, name, compat[name])
        end
    end
    return outcome("compat", details)
end

"""
    read_dependabot(repo::Repository) -> Tuple{Union{String, Nothing}, Any, String}

Path of the tracked Dependabot configuration, its `updates` list (`nothing` when it
cannot be had) and the problem that prevents it (`""` when there is none).
"""
function read_dependabot(repo::Repository)
    path = first_tracked(repo, DEPENDABOT_FILES)
    path === nothing && return (nothing, nothing, "no .github/dependabot.yml")
    text = read_tracked(repo, path)
    text === nothing && return (path, nothing, "$path: not readable")
    valid, document = load_yaml(text)
    valid || return (path, nothing, "$path: not valid YAML")
    updates = document isa AbstractDict ? get(document, "updates", nothing) : nothing
    updates isa AbstractVector || return (path, nothing, "$path: no 'updates' list")
    return (path, updates, "")
end

"""
    ecosystem_of(entry) -> String

The `package-ecosystem` of a Dependabot update entry, `"?"` when it has none.
"""
function ecosystem_of(entry)
    ecosystem = entry isa AbstractDict ? get(entry, "package-ecosystem", nothing) : nothing
    return ecosystem isa AbstractString ? String(ecosystem) : "?"
end

"""
    check_dependabot(repo, settings, options) -> CheckResult

`.github/dependabot.yml` (or `.yaml`) has an update entry for every ecosystem of the
settings; every entry has a schedule interval, a non-empty string given on the entry or,
for an entry of a `multi-ecosystem-group`, on that group, and does not set
`open-pull-requests-limit` to 0.
"""
function check_dependabot(repo::Repository, settings::Settings, ::RepositoryOptions)
    path, updates, problem = read_dependabot(repo)
    updates === nothing && return outcome("dependabot", [problem])
    document = last(load_yaml(read_tracked(repo, path)))
    groups = get(document, "multi-ecosystem-groups", nothing)
    groups isa AbstractDict || (groups = Dict{Any, Any}())
    details = String[]
    present = ecosystem_of.(updates)
    for ecosystem in settings.ecosystems
        ecosystem in present ||
            push!(details, "no update entry for the ecosystem '$ecosystem'")
    end
    for (i, entry) in enumerate(updates)
        label = "updates[$i] ($(present[i]))"
        mapping = entry isa AbstractDict ? entry : Dict{Any, Any}()
        schedule = get(mapping, "schedule", nothing)
        group = get(groups, get(mapping, "multi-ecosystem-group", nothing), nothing)
        (schedule === nothing && group isa AbstractDict) &&
            (schedule = get(group, "schedule", nothing))
        (
            schedule isa AbstractDict &&
            nonempty_string(get(schedule, "interval", nothing))
        ) || push!(details, "$label: no schedule interval")
        limit = get(mapping, "open-pull-requests-limit", nothing)
        (limit isa Integer && !(limit isa Bool) && limit == 0) && push!(
            details,
            "$label: open-pull-requests-limit is 0, version updates are switched off",
        )
    end
    return outcome("dependabot", details)
end

"""
    check_dependabot_cooldown(repo, settings, options) -> CheckResult

A note for every Dependabot update entry without a `cooldown` mapping; `:ok` when the
configuration is absent or unreadable, which `dependabot` reports.
"""
function check_dependabot_cooldown(repo::Repository, ::Settings, ::RepositoryOptions)
    _, updates, _ = read_dependabot(repo)
    updates === nothing && return outcome("dependabot-cooldown", String[])
    details = String[]
    for (i, entry) in enumerate(updates)
        cooldown = entry isa AbstractDict ? get(entry, "cooldown", nothing) : nothing
        cooldown isa AbstractDict ||
            push!(details, "updates[$i] ($(ecosystem_of(entry))): no cooldown")
    end
    return outcome("dependabot-cooldown", details; status = :note)
end

"""
    check_workflow_pins(repo, settings, options) -> CheckResult

At least one workflow is tracked; every action and reusable workflow it uses is local,
a Docker image pinned by digest, or pinned by a 40-digit commit SHA with a release
comment (`# v1.2.3`) on its `uses:` line.
"""
function check_workflow_pins(repo::Repository, ::Settings, ::RepositoryOptions)
    workflows = read_workflows(repo)
    isempty(workflows) &&
        return outcome("workflow-pins", ["no workflow under .github/workflows"])
    details = String[]
    for workflow in workflows
        if workflow.document === nothing
            push!(details, "$(workflow.path): not valid YAML")
            continue
        end
        values = uses_values(workflow.document)
        append!(details, pin_details(workflow.path, workflow.text, values))
    end
    # composite actions of the repository, which a workflow reaches through `./`
    for path in filter(path -> basename(path) in ACTION_NAMES, repo.tracked)
        text = read_tracked(repo, path)
        valid, document = text === nothing ? (false, nothing) : load_yaml(text)
        if !(valid && document isa AbstractDict)
            push!(details, "$path: not valid YAML")
            continue
        end
        append!(details, pin_details(path, text, action_uses(document)))
    end
    return outcome("workflow-pins", details)
end

"""
    check_workflow_permissions(repo, settings, options) -> CheckResult

Every workflow declares read-only `permissions` at the top level (`{}`, `read-all`, or
scopes that are each `read` or `none`), so that a job holds no more than it asks for;
a write scope is granted in the job that needs it, and no job grants `write-all`. This
is the form OpenSSF Scorecard gives its full score for token permissions.
"""
function check_workflow_permissions(repo::Repository, ::Settings, ::RepositoryOptions)
    details = String[]
    for workflow in read_workflows(repo)
        document = workflow.document
        if document === nothing
            push!(details, "$(workflow.path): not valid YAML")
            continue
        end
        jobs = job_entries(document)
        top = get(document, "permissions", nothing)
        if top === nothing
            push!(details, "$(workflow.path): no permissions at workflow level")
        elseif top == "write-all"
            push!(details, "$(workflow.path): permissions: write-all (workflow)")
        elseif !read_only(top)
            push!(
                details,
                "$(workflow.path): permissions at workflow level grant more than read; " *
                "grant write scopes in the jobs that need them",
            )
        end
        for (id, job) in jobs
            (job isa AbstractDict && get(job, "permissions", nothing) == "write-all") &&
                push!(details, "$(workflow.path): permissions: write-all (job '$id')")
        end
    end
    return outcome("workflow-permissions", details)
end

"""
    check_workflow_concurrency(repo, settings, options) -> CheckResult

Every workflow has a concurrency group that cancels superseded runs, at the top level or
in every job.
"""
function check_workflow_concurrency(repo::Repository, ::Settings, ::RepositoryOptions)
    details = String[]
    for workflow in read_workflows(repo)
        document = workflow.document
        if document === nothing
            push!(details, "$(workflow.path): not valid YAML")
            continue
        end
        cancels(get(document, "concurrency", nothing)) && continue
        jobs = job_entries(document)
        every_job =
            !isempty(jobs) && all(jobs) do (_, job)
                job isa AbstractDict && cancels(get(job, "concurrency", nothing))
            end
        every_job || push!(
            details,
            "$(workflow.path): no concurrency group that cancels superseded runs",
        )
    end
    return outcome("workflow-concurrency", details)
end

"""
    version_finding!(details, context, entry, allowed) -> Vector{String}

Append to `details` the finding on the Julia version `entry` of a matrix or a step,
described by `context`: a number (a pinned release, or an unquoted one that YAML read as
a number), or a name outside `allowed`.
"""
function version_finding!(details::Vector{String}, context, entry, allowed)
    if !(entry isa AbstractString)
        push!(
            details,
            "$context: version $(repr(entry)) is a number (pinned, or unquoted in YAML)",
        )
    elseif !(entry in allowed)
        push!(details, "$context: version '$entry' is pinned")
    end
    return details
end

"""
    check_ci_matrix(repo, settings, options) -> CheckResult

Some job matrix lists Julia versions under a key of `version_keys` (as a matrix
dimension or in `include`) and its jobs run every required one after `exclude` is applied
and `include` entries are merged into the combinations whose original values they keep,
later entries overwriting values added by earlier ones, and otherwise added as
combinations of their own, as GitHub expands a matrix; every version of a matrix list, of
its `include` entries and of a literal `with: version:` of `julia-actions/setup-julia` is
an allowed name, not a number.
"""
function check_ci_matrix(repo::Repository, settings::Settings, ::RepositoryOptions)
    allowed = union(settings.required_versions, settings.optional_versions)
    details = String[]
    matrices = Vector{Any}[]
    for workflow in read_workflows(repo)
        document = workflow.document
        if document === nothing
            push!(details, "$(workflow.path): not valid YAML")
            continue
        end
        for (id, job) in job_entries(document)
            job isa AbstractDict || continue
            context = "$(workflow.path): job '$id'"
            # a version written out for setup-julia, outside any matrix
            steps = get(job, "steps", nothing)
            for step in (steps isa AbstractVector ? steps : Any[])
                step isa AbstractDict || continue
                uses = get(step, "uses", nothing)
                (uses isa AbstractString && startswith(uses, SETUP_JULIA)) || continue
                version = get(table_of(step, "with"), "version", nothing)
                (
                    version === nothing ||
                    (version isa AbstractString && occursin("\${{", version))
                ) && continue
                version_finding!(details, context, version, allowed)
            end
            strategy = get(job, "strategy", nothing)
            strategy isa AbstractDict || continue
            matrix = get(strategy, "matrix", nothing)
            matrix isa AbstractDict || continue
            for key in settings.version_keys
                versions = get(matrix, key, nothing)
                versions isa AbstractVector || continue
                for entry in versions
                    version_finding!(details, context, entry, allowed)
                end
            end
            additions = get(matrix, "include", nothing)
            include_entries = additions isa AbstractVector ? additions : Any[]
            for item in include_entries
                item isa AbstractDict || continue
                for key in settings.version_keys
                    haskey(item, key) &&
                        version_finding!(details, context, item[key], allowed)
                end
            end
            dimensions = sort!(
                Pair{String, AbstractVector}[
                    string(k) => v for (k, v) in matrix if
                    !(string(k) in ("include", "exclude")) && v isa AbstractVector
                ];
                by = first,
            )
            lists_versions =
                any(d -> first(d) in settings.version_keys, dimensions) || any(
                    item ->
                        item isa AbstractDict &&
                        any(k -> haskey(item, k), settings.version_keys),
                    include_entries,
                )
            lists_versions || continue
            dim_keys = first.(dimensions)
            combinations = Dict{String, Any}[]
            if !isempty(dimensions)
                for values in Iterators.product(last.(dimensions)...)
                    push!(
                        combinations,
                        Dict{String, Any}(k => v for (k, v) in zip(dim_keys, values)),
                    )
                end
            end
            exclusions = get(matrix, "exclude", nothing)
            exclude_entries = exclusions isa AbstractVector ? exclusions : Any[]
            filter!(combinations) do c
                !any(exclude_entries) do e
                    e isa AbstractDict &&
                        !isempty(e) &&
                        all(k -> haskey(c, k) && isequal(c[k], e[k]), keys(e))
                end
            end
            # GitHub adds an include entry to every combination whose original values it
            # leaves unchanged, overwriting values an earlier entry added, and makes it a
            # combination of its own when it fits none
            created = Dict{String, Any}[]
            for item in include_entries
                item isa AbstractDict || continue
                entry = Dict{String, Any}(string(k) => v for (k, v) in item)
                merged = false
                for c in combinations
                    fits =
                        all(k -> !(k in dim_keys) || isequal(c[k], entry[k]), keys(entry))
                    fits || continue
                    merge!(c, entry)
                    merged = true
                end
                merged || push!(created, entry)
            end
            effective = Any[]
            for c in Iterators.flatten((combinations, created)),
                key in settings.version_keys

                haskey(c, key) || continue
                any(isequal(c[key]), effective) || push!(effective, c[key])
            end
            push!(matrices, effective)
        end
    end
    if isempty(matrices)
        push!(details, "no Julia version matrix in any workflow")
    else
        complete = any(matrices) do versions
            all(required -> any(isequal(required), versions), settings.required_versions)
        end
        required = join(settings.required_versions, ", ")
        complete || push!(details, "no matrix holds all of: $required")
    end
    return outcome("ci-matrix", details)
end

"""
    check_format(repo, settings, options) -> CheckResult

`.JuliaFormatter.toml` is tracked at the root and a workflow whose stem starts with
`format` (any case) parses and has a job.
"""
function check_format(repo::Repository, ::Settings, ::RepositoryOptions)
    details = String[]
    ".JuliaFormatter.toml" in repo.tracked || push!(details, "no .JuliaFormatter.toml")
    runs(w) =
        startswith(lowercase(stem(w.path)), "format") &&
        w.document !== nothing &&
        !isempty(job_entries(w.document))
    any(runs, read_workflows(repo)) ||
        push!(details, "no format workflow with a job (.github/workflows/Format.yml)")
    return outcome("format", details)
end

"""
    check_changelog(repo, settings, options) -> CheckResult

`CHANGELOG.md` is tracked at the root.
"""
check_changelog(repo::Repository, ::Settings, ::RepositoryOptions) =
    outcome("changelog", "CHANGELOG.md" in repo.tracked ? String[] : ["no CHANGELOG.md"])

"""
    check_readme_tree(repo, settings, options) -> CheckResult

The first fenced code block of `README.md` is a file tree (a line holds `├` or `└`) of
at most `tree_max_lines` content lines, whose opening fence lies at or before line
`tree_within_lines`.
"""
function check_readme_tree(repo::Repository, settings::Settings, ::RepositoryOptions)
    text = read_tracked(repo, "README.md")
    text === nothing && return outcome("readme-tree", ["no README.md"])
    lines = text_lines(text)
    blocks = code_blocks(lines)
    isempty(blocks) &&
        return outcome("readme-tree", ["README.md: no code block, so no file tree"])
    block = first(blocks)
    at = block.open
    any(i -> occursin('├', lines[i]) || occursin('└', lines[i]), block.content) ||
        return outcome(
            "readme-tree",
            ["README.md:$at: the first code block is not a file tree"],
        )
    details = String[]
    n = length(block.content)
    n > settings.tree_max_lines && push!(
        details,
        "README.md:$at: the tree has $n lines, more than $(settings.tree_max_lines)",
    )
    at > settings.tree_within_lines && push!(
        details,
        "README.md:$at: the tree opens after line $(settings.tree_within_lines)",
    )
    return outcome("readme-tree", details)
end

"""
    check_badges(repo, settings, options) -> CheckResult

The badge row of `README.md` equals, in its image and link URLs and their order, the row
[`expected_badges`](@ref) generates, and it is the only row: no line continues its
paragraph, no other line of the README consists of badges, and no badge stands above the
title ([`badge_row`](@ref)). Fails when the repository slug is unknown.
"""
function check_badges(repo::Repository, settings::Settings, options::RepositoryOptions)
    isempty(repo.slug) &&
        return outcome("badges", ["repository unknown: pass --repository USER/REPO"])
    expected = expected_badges(repo, settings, options)
    actual, stray = badge_row(something(read_tracked(repo, "README.md"), ""))
    key(badge) = (badge.image, badge.link)
    key.(expected) == key.(actual) && return outcome("badges", stray)
    # multiset difference: each README badge matches at most one expected badge
    unmatched = collect(actual)
    missing_badges = Badge[]
    for badge in expected
        k = findfirst(b -> key(b) == key(badge), unmatched)
        k === nothing ? push!(missing_badges, badge) : deleteat!(unmatched, k)
    end
    details = copy(stray)
    for badge in missing_badges
        push!(details, "missing $(badge.kind): $(markdown(badge))")
    end
    for badge in unmatched
        push!(details, "unexpected: $(markdown(badge))")
    end
    (isempty(missing_badges) && isempty(unmatched)) &&
        push!(details, "order: expected $(join((b.kind for b in expected), ", "))")
    return outcome("badges", details)
end

"""
    check_docs(repo, settings, options) -> CheckResult

`docs/make.jl` is tracked and a step of a parsable workflow builds the documentation:
it uses `julia-actions/julia-docdeploy`, or its `run` script calls `docs/make.jl` on a
line that is not a shell comment. A mention in a YAML comment or elsewhere in the file
does not count.
"""
function check_docs(repo::Repository, ::Settings, ::RepositoryOptions)
    details = String[]
    "docs/make.jl" in repo.tracked || push!(details, "no docs/make.jl")
    builds = any(read_workflows(repo)) do workflow
        workflow.document === nothing && return false
        any(
            v -> startswith(v, "julia-actions/julia-docdeploy@"),
            uses_values(workflow.document),
        ) && return true
        return any(run_scripts(workflow.document)) do script
            any(
                line ->
                    !startswith(lstrip(line), '#') && occursin("docs/make.jl", line),
                split(script, '\n'),
            )
        end
    end
    builds || push!(details, "no workflow builds the documentation")
    return outcome("docs", details)
end

"""
    run_scripts(document::AbstractDict) -> Vector{String}

The `run` scripts of the steps of every job of a parsed workflow.
"""
function run_scripts(document::AbstractDict)
    scripts = String[]
    for (_, job) in job_entries(document)
        job isa AbstractDict || continue
        steps = get(job, "steps", nothing)
        steps isa AbstractVector || continue
        for step in steps
            step isa AbstractDict || continue
            script = get(step, "run", nothing)
            script isa AbstractString && push!(scripts, script)
        end
    end
    return scripts
end

"""
    all_uses(repo::Repository) -> Vector{String}

The `uses` values of every parsable workflow, as collected by [`uses_values`](@ref).
"""
function all_uses(repo::Repository)
    values = String[]
    for workflow in read_workflows(repo)
        workflow.document === nothing || append!(values, uses_values(workflow.document))
    end
    return values
end

"""
    check_coverage(repo, settings, options) -> CheckResult

A workflow uses `julia-actions/julia-processcoverage` and one uses
`codecov/codecov-action`.
"""
function check_coverage(repo::Repository, ::Settings, ::RepositoryOptions)
    values = all_uses(repo)
    details = String[]
    any(v -> startswith(v, "julia-actions/julia-processcoverage@"), values) || push!(
        details,
        "no workflow processes coverage (julia-actions/julia-processcoverage)",
    )
    any(v -> startswith(v, "codecov/codecov-action@"), values) ||
        push!(details, "no workflow uploads coverage (codecov/codecov-action)")
    return outcome("coverage", details)
end

"""
    exit_status(command::Cmd) -> Int

Exit status of `command`, run with standard input, output and error detached; a process
killed by a signal reports 128 plus the signal number, as a shell does.
"""
function exit_status(command::Cmd)
    detached =
        pipeline(ignorestatus(command); stdin = devnull, stdout = devnull, stderr = devnull)
    process = run(detached)
    process.termsignal > 0 && return 128 + process.termsignal
    return process.exitcode
end

"""
    check_self_contained(repo, settings, options) -> CheckResult

`standalone/workspace-audit.jl` of the toolbox, run with `--self-contained` on the
root, finds no path that leads outside the repository.
"""
function check_self_contained(repo::Repository, ::Settings, ::RepositoryOptions)
    julia = Base.julia_cmd()
    script = joinpath(TOOLBOX_ROOT, "standalone", "workspace-audit.jl")
    command = `$julia --startup-file=no $script $(repo.root) --self-contained`
    status = exit_status(command)
    status == 0 && return outcome("self-contained", String[])
    # 1 reports findings; any other status is a failure of the tool, not of the repository
    status == 1 || error("workspace-audit --self-contained failed with status $status")
    return outcome(
        "self-contained",
        [
            "workspace-audit --self-contained exited with status $status",
            "the findings: julia run.jl workspace-audit $(repo.root) --self-contained",
        ],
    )
end

"""
    check_history(repo, settings, options) -> CheckResult

`standalone/commit-guard.jl log` of the toolbox finds no attribution trailer,
attribution line or session URL in the commit messages of the repository.
"""
function check_history(repo::Repository, ::Settings, ::RepositoryOptions)
    julia = Base.julia_cmd()
    script = joinpath(TOOLBOX_ROOT, "standalone", "commit-guard.jl")
    rules = "trailer,attribution,session_url"
    command = `$julia --startup-file=no $script log --repo $(repo.root) --rules $rules`
    status = exit_status(command)
    status == 0 && return outcome("history", String[])
    status == 1 || error("commit-guard log failed with status $status")
    return outcome(
        "history",
        [
            "commit-guard log exited with status $status",
            "the findings: julia run.jl commit-guard log --repo $(repo.root) --rules " *
            "trailer,attribution,session_url",
        ],
    )
end

"Checks in reporting order, as id => check function."
const CHECKS = Pair{String, Function}[
    "license" => check_license,
    "citation" => check_citation,
    "cite-section" => check_cite_section,
    "manifest" => check_manifest,
    "compat" => check_compat,
    "dependabot" => check_dependabot,
    "dependabot-cooldown" => check_dependabot_cooldown,
    "workflow-pins" => check_workflow_pins,
    "workflow-permissions" => check_workflow_permissions,
    "workflow-concurrency" => check_workflow_concurrency,
    "ci-matrix" => check_ci_matrix,
    "format" => check_format,
    "changelog" => check_changelog,
    "readme-tree" => check_readme_tree,
    "badges" => check_badges,
    "docs" => check_docs,
    "coverage" => check_coverage,
    "self-contained" => check_self_contained,
    "history" => check_history,
]

"Ids of [`CHECKS`](@ref), in order."
const CHECK_IDS = first.(CHECKS)

"One-line description of every check, for `--list`."
const CHECK_DESCRIPTIONS = Dict(
    "license" => "LICENSE at the root, a copyright holder line without e-mail address",
    "citation" => "CITATION.cff with cff-version, message, title and authors",
    "cite-section" => "README heading on citing with a BibTeX entry beneath",
    "manifest" => "no Manifest.toml tracked",
    "compat" => "julia and every dependency with a bounded [compat] entry",
    "dependabot" => "Dependabot update entries for the ecosystems, each with a schedule",
    "dependabot-cooldown" => "a cooldown on every Dependabot update entry (note only)",
    "workflow-pins" => "actions pinned by commit SHA with a release comment",
    "workflow-permissions" => "permissions declared in every workflow, none write-all",
    "workflow-concurrency" => "a concurrency group that cancels superseded runs",
    "ci-matrix" => "Julia versions as named channels, one matrix with all required",
    "format" => ".JuliaFormatter.toml and a Format workflow",
    "changelog" => "CHANGELOG.md at the root",
    "readme-tree" => "README opens with a short file tree",
    "badges" => "README badge row equal to the generated one",
    "docs" => "docs/make.jl and a workflow that builds the documentation",
    "coverage" => "coverage processed and uploaded to Codecov",
    "self-contained" => "workspace-audit --self-contained finds nothing",
    "history" => "commit-guard finds no attribution trailer or session URL",
)

"""
    launch_checks(repo, settings, options; only::Vector{String} = String[])
        -> Vector{CheckResult}

Run the checks of [`CHECKS`](@ref) in order, restricted to the ids of `only` when it is
not empty. A check waived in `options.waive` is not run; its result is `:waived` with the
reason as its detail. An unknown id in `only` is an `ArgumentError`.
"""
function launch_checks(
    repo::Repository,
    settings::Settings,
    options::RepositoryOptions;
    only::Vector{String} = String[],
)
    for id in only
        id in CHECK_IDS || throw(ArgumentError("unknown check '$id'; see --list"))
    end
    results = CheckResult[]
    for (id, check) in CHECKS
        (isempty(only) || id in only) || continue
        if haskey(options.waive, id)
            push!(results, CheckResult(id, :waived, [options.waive[id]]))
        else
            push!(results, check(repo, settings, options))
        end
    end
    return results
end

# --- badges ----------------------------------------------------------------------------

"""
    Badge(kind, alt, image, link)

A README badge: its kind (`"docs"`, `"ci"`, `"workflow"`, `"coverage"`, `"aqua"`,
`"jet"`, `"style"`, `"format"`, `"julia"`, `"doi"`, `"arxiv"`, `"platform"`; `""` for a
badge read from a README), the alternative text, the image URL and the link URL.
"""
struct Badge
    kind::String
    alt::String
    image::String
    link::String
end

"""
    markdown(badge::Badge) -> String

The Markdown of a badge, `[![alt](image)](link)`.
"""
markdown(badge::Badge) = "[![$(badge.alt)]($(badge.image))]($(badge.link))"

"""
    shields_escape(text) -> String

`text` escaped for a path segment of a static shields.io badge: `-` becomes `--`, `_`
becomes `__`, and every other character outside `A-Z`, `a-z`, `0-9`, `.` and `~` is
percent-encoded as UTF-8 bytes (a space `%20`, `/` `%2F`, parentheses `%28` and `%29`).
"""
function shields_escape(text::AbstractString)
    io = IOBuffer()
    for c in text
        if c == '-'
            print(io, "--")
        elseif c == '_'
            print(io, "__")
        else
            print(io, url_encode(string(c)))
        end
    end
    return String(take!(io))
end

"""
    url_encode(text; keep = ('-', '.', '_', '~')) -> String

`text` percent-encoded byte by byte (UTF-8), with upper-case hexadecimal digits; only
ASCII letters and digits and the characters of `keep` are left as they are.
"""
function url_encode(text::AbstractString; keep = ('-', '.', '_', '~'))
    io = IOBuffer()
    for byte in codeunits(String(text))
        c = Char(byte)
        if byte < 0x80 && (isletter(c) || isdigit(c) || c in keep)
            print(io, c)
        else
            print(io, @sprintf("%%%02X", byte))
        end
    end
    return String(take!(io))
end

"""
    path_escape(text) -> String

`text` percent-encoded for a URL path or query value by [`url_encode`](@ref), keeping
`/`: a branch name such as `release/1.x` or a DOI stays readable, while `#`, `&`, `?`,
`%`, spaces and parentheses can end neither the URL nor the Markdown link.
"""
path_escape(text::AbstractString) = url_encode(text; keep = ('-', '.', '_', '~', '/'))

"""
    readme_badges(text::AbstractString) -> Vector{Badge}

The badge row of a README: the consecutive lines after the title (the first level-1 heading,
ATX `#` or a setext heading underlined with `=`, as CommonMark reads it), past blank lines
and HTML comments, that consist only of badges `[![alt](image)](link)` separated by
whitespace. The badges carry the kind `""`; the vector is empty when there is no title or
no such line.
"""
readme_badges(text::AbstractString) = first(badge_row(text))

"""
    badge_row(text::AbstractString) -> Tuple{Vector{Badge}, Vector{String}}

The badge row of a README as [`readme_badges`](@ref) reads it (with the title being the
first level-1 heading, ATX `#` or a setext heading underlined with `=`, as CommonMark reads
it), and what stands where only the row may: a line that continues the paragraph of the row
(an image, a badge followed by text), a second line of badges elsewhere in the README, a
badge above the title. Lines in code blocks and HTML comments are not read.
"""
function badge_row(text::AbstractString)
    lines = text_lines(text)
    document = markdown_document(lines)
    hidden = document.hidden
    comment = document.comment
    first_h1 = findfirst(h -> h.level == 1, document.headings)
    first_h1 === nothing && return (Badge[], String[])
    title = document.headings[first_h1].last
    at = title + 1
    while at <= length(lines) && (isempty(strip(lines[at])) || comment[at])
        at += 1
    end
    row_start = at
    badges = Badge[]
    while at <= length(lines)
        line = strip(lines[at])
        (!isempty(line) && !hidden[at] && occursin(BADGE_LINE, line)) || break
        for m in eachmatch(BADGE, line)
            push!(
                badges,
                Badge(
                    "",
                    String(m.captures[1]),
                    String(m.captures[2]),
                    String(m.captures[3]),
                ),
            )
        end
        at += 1
    end
    row = row_start:(at - 1)
    stray = String[]
    if !isempty(badges) && at <= length(lines) && !hidden[at] && !isempty(strip(lines[at]))
        push!(stray, "README.md:$at: the paragraph of the badge row goes on past the row")
    end
    for (i, line) in enumerate(lines)
        (hidden[i] || i in row) && continue
        if i < title && occursin(BADGE, line)
            push!(stray, "README.md:$i: a badge above the title")
        elseif i > title && occursin(BADGE_LINE, strip(line))
            push!(stray, "README.md:$i: a line of badges outside the badge row")
        end
    end
    return (badges, stray)
end

"""
    workflow_badge(kind, alt, slug, branch, path) -> Badge

Status badge of the GitHub Actions workflow file `path` on `branch` of `slug`.
"""
function workflow_badge(
    kind::AbstractString,
    alt::AbstractString,
    slug::AbstractString,
    branch::AbstractString,
    path::AbstractString,
)
    file = basename(path)
    b = path_escape(branch)
    f = url_encode(file)
    return Badge(
        kind,
        alt,
        "https://github.com/$slug/actions/workflows/$f/badge.svg?branch=$b",
        "https://github.com/$slug/actions/workflows/$f?query=branch%3A$b",
    )
end

"""
    push_doi!(dois::Vector{String}, doi::AbstractString) -> Vector{String}

Append `doi` to `dois` unless it equals an entry there case-insensitively; the first
spelling stays.
"""
function push_doi!(dois::Vector{String}, doi::AbstractString)
    key = lowercase(doi)
    any(known -> lowercase(known) == key, dois) || push!(dois, String(doi))
    return dois
end

"""
    citation_record(record::AbstractDict)
        -> @NamedTuple{dois::Vector{String}, arxiv::Vector{String}}

The distinct DOIs and arXiv numbers of one CFF record, in the order of its `doi` key and
then its `identifiers` list. An `identifiers` entry of type `doi` or a `doi` key that is
a DOI of arXiv (`10.48550/arXiv.NNNN.NNNNN`) counts as the arXiv number; an entry of
type `other` written `arXiv:NNNN.NNNNN` is an arXiv number (four or five digits after
the point, any letter case, a version suffix dropped). Values are stripped of surrounding
whitespace and blank ones skipped. DOIs compare case-insensitively.
"""
function citation_record(record::AbstractDict)
    dois = String[]
    arxiv = String[]
    function add_doi(value)
        # a blank value would give a badge that links to doi.org itself
        nonempty_string(value) || return nothing
        value = strip(value)
        m = match(ARXIV_DOI, value)
        if m === nothing
            push_doi!(dois, value)
        else
            id = String(m.captures[1])
            id in arxiv || push!(arxiv, id)
        end
        return nothing
    end
    add_doi(get(record, "doi", nothing))
    identifiers = get(record, "identifiers", nothing)
    for entry in (identifiers isa AbstractVector ? identifiers : Any[])
        entry isa AbstractDict || continue
        value = get(entry, "value", nothing)
        nonempty_string(value) || continue
        value = strip(value)
        kind = get(entry, "type", nothing)
        if kind == "doi"
            add_doi(value)
        elseif kind == "other"
            m = match(ARXIV_ID, value)
            m === nothing && continue
            id = String(m.captures[1])
            id in arxiv || push!(arxiv, id)
        end
    end
    return (; dois, arxiv)
end

"""
    citation_works(repo::Repository)
        -> Vector{@NamedTuple{dois::Vector{String}, arxiv::Vector{String}}}

The works named by the tracked root `CITATION.cff`, each with its distinct DOIs and arXiv
numbers: the top-level record, then the `preferred-citation` mapping. Only the `doi` and
`identifiers` keys of a record are read. A record without identifiers names no work. A
`preferred-citation` that shares a DOI (case-insensitively) or an arXiv number with the
top-level work is the same paper: its identifiers are appended to the top-level work. The
result is empty when the file is absent, not valid YAML, or not a mapping.
"""
function citation_works(repo::Repository)
    Work = @NamedTuple{dois::Vector{String}, arxiv::Vector{String}}
    works = Work[]
    text = read_tracked(repo, "CITATION.cff")
    text === nothing && return works
    valid, document = load_yaml(text)
    (valid && document isa AbstractDict) || return works
    top = citation_record(document)
    preferred = get(document, "preferred-citation", nothing)
    other = preferred isa AbstractDict ? citation_record(preferred) : top
    names_work(work) = !(isempty(work.dois) && isempty(work.arxiv))
    known = Set(lowercase.(top.dois))
    shared =
        any(doi -> lowercase(doi) in known, other.dois) || any(in(top.arxiv), other.arxiv)
    if other !== top && shared
        foreach(doi -> push_doi!(top.dois, doi), other.dois)
        append!(top.arxiv, filter(!in(top.arxiv), other.arxiv))
    end
    names_work(top) && push!(works, top)
    other !== top && !shared && names_work(other) && push!(works, other)
    return works
end

"""
    dependency_names(repo::Repository) -> Set{String}

Names in `[deps]` or `[extras]` of every tracked project file; unreadable files are
ignored.
"""
function dependency_names(repo::Repository)
    names = Set{String}()
    for path in project_files(repo)
        text = read_tracked(repo, path)
        project = text === nothing ? nothing : TOML.tryparse(text)
        project isa AbstractDict || continue
        for section in ("deps", "extras")
            union!(names, string.(keys(table_of(project, section))))
        end
    end
    return names
end

"""
    formatter_style(repo::Repository) -> Union{String, Nothing}

The `style` of the tracked root `.JuliaFormatter.toml`, `nothing` when the file is
absent, unreadable or names no style.
"""
function formatter_style(repo::Repository)
    text = read_tracked(repo, ".JuliaFormatter.toml")
    config = text === nothing ? nothing : TOML.tryparse(text)
    config isa AbstractDict || return nothing
    style = get(config, "style", nothing)
    return style isa AbstractString ? String(style) : nothing
end

"""
    expected_badges(repo::Repository, settings::Settings, options::RepositoryOptions)
        -> Vector{Badge}

The README badge row the repository warrants, in order: stable docs (with `docs/make.jl`
and a `vX.Y.Z` tag), CI, further user-facing workflows, coverage (Codecov upload), Aqua,
JET, code style (Blue or SciML), formatter workflow, Julia compat, one badge per paper of
`CITATION.cff` with its arXiv number first, platform. Throws an `ArgumentError` when the
repository slug is unknown.
"""
function expected_badges(repo::Repository, settings::Settings, options::RepositoryOptions)
    isempty(repo.slug) &&
        throw(ArgumentError("repository unknown: pass --repository USER/REPO"))
    slug, branch = repo.slug, repo.branch
    user, name = split(slug, '/'; limit = 2)
    workflows = read_workflows(repo)
    stems = [lowercase(stem(w.path)) for w in workflows]
    badges = Badge[]

    if "docs/make.jl" in repo.tracked && any(tag -> occursin(RELEASE_TAG, tag), repo.tags)
        push!(
            badges,
            Badge(
                "docs",
                "Stable",
                "https://img.shields.io/badge/docs-stable-blue.svg",
                "https://$user.github.io/$name/stable/",
            ),
        )
    end
    ci = findfirst(==("ci"), stems)
    ci === nothing ||
        push!(badges, workflow_badge("ci", "CI", slug, branch, workflows[ci].path))
    for (workflow, lower) in zip(workflows, stems)
        (lower == "ci" || startswith(lower, "format") || lower in settings.housekeeping) &&
            continue
        document = workflow.document
        title = document === nothing ? nothing : get(document, "name", nothing)
        alt = title isa AbstractString ? String(title) : stem(workflow.path)
        alt = replace(alt, r"[\[\]]" => "")
        push!(badges, workflow_badge("workflow", alt, slug, branch, workflow.path))
    end
    if any(v -> startswith(v, "codecov/codecov-action@"), all_uses(repo))
        push!(
            badges,
            Badge(
                "coverage",
                "Coverage",
                "https://codecov.io/gh/$slug/branch/" *
                "$(path_escape(branch))/graph/badge.svg",
                "https://codecov.io/gh/$slug",
            ),
        )
    end
    dependencies = dependency_names(repo)
    if "Aqua" in dependencies
        push!(
            badges,
            Badge(
                "aqua",
                "Aqua QA",
                "https://juliatesting.github.io/Aqua.jl/dev/assets/badge.svg",
                "https://github.com/JuliaTesting/Aqua.jl",
            ),
        )
    end
    if "JET" in dependencies
        push!(
            badges,
            Badge(
                "jet",
                "JET",
                "https://img.shields.io/badge/" *
                "%F0%9F%9B%A9%EF%B8%8F_tested_with-JET.jl-233f9a",
                "https://github.com/aviatesk/JET.jl",
            ),
        )
    end
    style = formatter_style(repo)
    if style == "blue"
        push!(
            badges,
            Badge(
                "style",
                "Code Style: Blue",
                "https://img.shields.io/badge/code%20style-blue-4495d1.svg",
                "https://github.com/JuliaDiff/BlueStyle",
            ),
        )
    elseif style == "sciml"
        push!(
            badges,
            Badge(
                "style",
                "SciML Code Style",
                "https://img.shields.io/static/v1?label=code%20style&message=SciML" *
                "&color=9558b2&labelColor=389826",
                "https://github.com/SciML/SciMLStyle",
            ),
        )
    end
    format = findfirst(lower -> startswith(lower, "format"), stems)
    format === nothing || push!(
        badges,
        workflow_badge("format", "Format", slug, branch, workflows[format].path),
    )
    project =
        !isempty(options.project_file) ? options.project_file :
        "Project.toml" in repo.tracked ? "Project.toml" : nothing
    if project !== nothing
        raw = url_encode(
            "https://raw.githubusercontent.com/$slug/$(path_escape(branch))/$project",
        )
        push!(
            badges,
            Badge(
                "julia",
                "Julia",
                "https://img.shields.io/badge/dynamic/toml?url=$raw" *
                "&query=%24.compat.julia&label=julia&logo=julia&color=9558b2",
                "https://julialang.org/downloads/",
            ),
        )
    end
    # one badge per paper: its arXiv number, else its JOSS DOI, else its first DOI
    for work in citation_works(repo)
        if !isempty(work.arxiv)
            id = first(work.arxiv)
            push!(
                badges,
                Badge(
                    "arxiv",
                    "arXiv",
                    "https://img.shields.io/badge/arXiv-$id-b31b1b?logo=arxiv",
                    "https://arxiv.org/abs/$id",
                ),
            )
            continue
        end
        joss = findfirst(doi -> occursin(JOSS_DOI, doi), work.dois)
        doi = work.dois[something(joss, 1)]
        # characters of a DOI that would end the Markdown link or change the URL are
        # percent-encoded
        link = "https://doi.org/" * path_escape(doi)
        if joss !== nothing
            image = "https://joss.theoj.org/papers/$(path_escape(doi))/status.svg"
            push!(badges, Badge("joss", "JOSS", image, link))
        else
            label = shields_escape(doi)
            image = "https://img.shields.io/badge/DOI-$label-blue?logo=doi"
            push!(badges, Badge("doi", "DOI", image, link))
        end
    end
    if !isempty(options.platform)
        image =
            "https://img.shields.io/badge/platform-$(shields_escape(options.platform))" *
            "-lightgrey"
        isempty(options.platform_logo) || (image *= "?logo=$(options.platform_logo)")
        push!(badges, Badge("platform", "Platform", image, "#requirements"))
    end
    return badges
end

# --- command line ----------------------------------------------------------------------

const STATUS_LABELS =
    Dict(:ok => "ok", :fail => "FAIL", :note => "note", :waived => "waived")

"""
    usage(io::IO = stdout)

Print the command-line help.
"""
function usage(io::IO = stdout)
    print(
        io,
        """
        launch-check — a Julia repository against the conventions of a public launch

        Usage:
          julia run.jl launch-check [PATH] [--only ID,...] [--waive ID,...] [--verbose]
                                    [OPTIONS]
          julia run.jl launch-check badges [PATH] [OPTIONS]
          julia run.jl launch-check --list
          julia run.jl launch-check --help

          PATH                    top level of a git work tree (default: working directory)
          badges                  print the badge row instead of running the checks
          --only ID,...           run only these checks
          --waive ID,...          skip these checks and report them as waived
          --verbose               print the generated badge row after the summary
          --list                  list the checks

        Options:
          --repository USER/REPO  GitHub slug (default: .launch-check.toml, else origin)
          --branch NAME           default branch (default: .launch-check.toml, else
                                  origin/HEAD, else the current branch)
          --project-file FILE     tracked project file read by the Julia badge
          --platform TEXT         platform constraint shown by the platform badge
          --platform-logo SLUG    Simple Icons slug of the platform badge
          --config PATH           configuration file (default: config.toml next to the tool)

        Exit status: 0 when no check fails, 1 when one does, 2 for invalid arguments,
        3 when the tool itself fails.
        """,
    )
    return nothing
end

"""
    list_checks(io::IO = stdout)

Print every check id with its description, one per line.
"""
function list_checks(io::IO = stdout)
    width = maximum(length, CHECK_IDS) + 2
    for id in CHECK_IDS
        println(io, rpad(id, width), CHECK_DESCRIPTIONS[id])
    end
    return nothing
end

"""
    id_list(text, flag) -> Vector{String}

The comma-separated check ids of a `--only` or `--waive` value. Throws an
`ArgumentError` for an empty list or an unknown id.
"""
function id_list(text::AbstractString, flag::AbstractString)
    ids = String.(filter(!isempty, strip.(split(text, ','))))
    isempty(ids) && throw(ArgumentError("$flag takes at least one check id"))
    for id in ids
        id in CHECK_IDS || throw(ArgumentError("$flag: unknown check '$id'; see --list"))
    end
    return ids
end

"""
    print_results(io::IO, repo::Repository, results::AbstractVector{CheckResult})

The header line, one line per result with its details indented beneath (except for
`ok`), and the summary line.
"""
function print_results(io::IO, repo::Repository, results::AbstractVector{CheckResult})
    slug = isempty(repo.slug) ? "repository unknown" : repo.slug
    println(io, "launch-check: $(repo.root) ($slug, branch $(repo.branch))")
    for result in results
        println(io, rpad(STATUS_LABELS[result.status], 8), result.id)
        result.status == :ok && continue
        for detail in result.details
            println(io, " "^8, detail)
        end
    end
    tally(status) = count(r -> r.status == status, results)
    plural(n, word) = n == 1 ? "$n $word" : "$n $(word)s"
    println(
        io,
        "$(plural(length(results), "check")): $(tally(:ok)) ok, $(tally(:fail)) failed, ",
        "$(tally(:waived)) waived, $(plural(tally(:note), "note"))",
    )
    return nothing
end

"""
    main(args::Vector{String} = ARGS; io::IO = stdout) -> Union{Nothing, NamedTuple}

Parse the command line, read the repository and its `.launch-check.toml`, apply the
command-line overrides, then run the checks and print the report to `io`, or, after
`badges`, print the badge row. Returns `(results, failed)` in check mode, with `failed`
true when a check failed, and `(badges, failed = false)` in badges mode; returns
`nothing` after `--help` and `--list`.
"""
function main(args::Vector{String} = ARGS; io::IO = stdout)
    config_path = joinpath(@__DIR__, "config.toml")
    badges_mode = !isempty(args) && args[1] == "badges"
    path = nothing
    only = String[]
    waive = String[]
    verbose = false
    repository = nothing
    branch = nothing
    project_file = nothing
    platform = nothing
    platform_logo = nothing
    i = badges_mode ? 2 : 1
    function value_of(flag)
        i < length(args) || throw(ArgumentError("$flag requires a value"))
        i += 1
        return args[i]
    end
    while i <= length(args)
        argument = args[i]
        if argument in ("-h", "--help")
            usage(io)
            return nothing
        elseif argument == "--list"
            list_checks(io)
            return nothing
        elseif !badges_mode && argument == "--only"
            append!(only, id_list(value_of(argument), argument))
        elseif !badges_mode && argument == "--waive"
            append!(waive, id_list(value_of(argument), argument))
        elseif !badges_mode && argument == "--verbose"
            verbose = true
        elseif argument == "--repository"
            repository = validate_slug(value_of(argument), "--repository")
        elseif argument == "--branch"
            branch = value_of(argument)
            isempty(branch) && throw(ArgumentError("--branch requires a non-empty value"))
        elseif argument == "--project-file"
            project_file = value_of(argument)
        elseif argument == "--platform"
            platform = value_of(argument)
        elseif argument == "--platform-logo"
            platform_logo = value_of(argument)
        elseif argument == "--config"
            config_path = value_of(argument)
        elseif startswith(argument, "-")
            throw(ArgumentError("unknown command-line argument '$argument'; see --help"))
        else
            path === nothing ||
                throw(ArgumentError("more than one PATH given: '$path' and '$argument'"))
            path = argument
        end
        i += 1
    end

    settings = load_settings(config_path)
    repo = read_repository(something(path, pwd()))
    options = load_repository_options(repo)

    # the file overrides what git reports, the command line overrides the file
    slug =
        repository !== nothing ? repository :
        !isempty(options.repository) ?
        validate_slug(options.repository, "$OPTIONS_FILE: repository") : repo.slug
    default_branch =
        branch !== nothing ? branch :
        !isempty(options.branch) ? options.branch : repo.branch
    repo = Repository(repo.root, repo.tracked, slug, default_branch, repo.tags)
    if project_file !== nothing
        project_file in repo.tracked ||
            throw(ArgumentError("--project-file '$project_file' is not a tracked file"))
    end
    waivers = copy(options.waive)
    for id in waive
        waivers[id] = "waived on the command line"
    end
    options = RepositoryOptions(
        something(project_file, options.project_file),
        something(platform, options.platform),
        something(platform_logo, options.platform_logo),
        slug,
        default_branch,
        waivers,
    )

    if badges_mode
        badges = expected_badges(repo, settings, options)
        for badge in badges
            println(io, markdown(badge))
        end
        return (; badges, failed = false)
    end

    results = launch_checks(repo, settings, options; only)
    print_results(io, repo, results)
    if verbose
        if isempty(repo.slug)
            println(io, "badges: repository unknown: pass --repository USER/REPO")
        else
            for badge in expected_badges(repo, settings, options)
                println(io, markdown(badge))
            end
        end
    end
    failed = any(r -> r.status == :fail, results)
    return (; results, failed)
end

if abspath(PROGRAM_FILE) == @__FILE__
    result = try
        main(ARGS)
    catch err
        if err isa ArgumentError
            println(stderr, "launch-check: ", err.msg)
            exit(2)
        end
        # not a verdict on the repository: kept apart from the status of a failed check
        showerror(stderr, err, catch_backtrace())
        println(stderr)
        exit(3)
    end
    exit(result !== nothing && result.failed ? 1 : 0)
end
