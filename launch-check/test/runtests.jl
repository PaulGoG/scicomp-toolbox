# Tests of launch-check. The repositories it reads are written into mktempdir(), so no
# fixture is committed. Most checks read a `Repository` built by hand from a table of
# files; the reader itself and the two checks that start child processes run on
# repositories made with `git init`. The expected badge row is written out from the badge
# table of the conventions, not taken from the generator.

using Test: @test, @test_logs, @test_throws, @testset

# Git reads neither the configuration of the user nor that of the system here. A
# `core.hooksPath` set globally would run foreign hooks on every test commit.
ENV["GIT_CONFIG_GLOBAL"] = Sys.iswindows() ? "NUL" : "/dev/null"
ENV["GIT_CONFIG_NOSYSTEM"] = "1"

include(joinpath(@__DIR__, "..", "launch-check.jl"))

const TOOL_DIR = normpath(joinpath(@__DIR__, ".."))
const SETTINGS = load_settings(joinpath(TOOL_DIR, "config.toml"))
const NO_OPTIONS = RepositoryOptions("", "", "", "", "", Dict{String, String}())
const PLATFORM =
    RepositoryOptions("", "Linux x86_64", "linux", "", "", Dict{String, String}())
const CHILD_CHECKS = ["self-contained", "history"]
const SHA = "3d3c42e5aac5ba805825da76410c181273ba90b1"

const CI_WORKFLOW = raw"""
name: CI

on:
  push:
    branches: [main]
    tags: ['*']
  pull_request:
  workflow_dispatch:

permissions:
  contents: read

concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: ${{ startsWith(github.ref, 'refs/pull/') }}

jobs:
  test:
    name: Julia ${{ matrix.version }}
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        version: ['min', '1']
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - uses: julia-actions/setup-julia@da908477b5db94c10ffce8cfea9f2b3b9d5db687 # v3.0.3
        with:
          version: ${{ matrix.version }}
      - uses: julia-actions/julia-runtest@1111111111111111111111111111111111111111 # v1.11.0
      - uses: julia-actions/julia-processcoverage@2222222222222222222222222222222222222222 # v1.2.2
      - uses: codecov/codecov-action@3333333333333333333333333333333333333333 # v6.0.0
  docs:
    name: Documentation
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - uses: julia-actions/julia-docdeploy@4444444444444444444444444444444444444444 # v1.3.1
"""

const FORMAT_WORKFLOW = raw"""
name: Format
on:
  push:
    branches: [main]
permissions:
  contents: read
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true
jobs:
  format:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - run: julia -e 'using JuliaFormatter; format(".")' && git diff --exit-code
"""

const DEPENDABOT = """
version: 2
updates:
  - package-ecosystem: "github-actions"
    directory: "/"
    schedule:
      interval: "weekly"
    cooldown:
      default-days: 7
  - package-ecosystem: "julia"
    directory: "/"
    schedule:
      interval: "weekly"
    cooldown:
      default-days: 7
"""

const CITATION = """
cff-version: 1.2.0
message: "If you use this software, please cite it using these metadata."
title: "Pkg.jl"
authors:
  - family-names: Doe
    given-names: Jane
doi: 10.5281/zenodo.1234567
preferred-citation:
  type: article
  title: "A paper on Pkg.jl"
  authors:
    - family-names: Doe
      given-names: Jane
  identifiers:
    - type: other
      value: "arXiv:2401.01234"
"""

# the row of the badge table for the repository user/Pkg.jl on main: stable docs, CI,
# coverage, Aqua, JET, Blue style, format workflow, Julia version, DOI, arXiv, platform
const BADGE_ROW = [
    "[![Stable](https://img.shields.io/badge/docs-stable-blue.svg)](https://user.github.io/Pkg.jl/stable/)",
    "[![CI](https://github.com/user/Pkg.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/user/Pkg.jl/actions/workflows/CI.yml?query=branch%3Amain)",
    "[![Coverage](https://codecov.io/gh/user/Pkg.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/user/Pkg.jl)",
    "[![Aqua QA](https://juliatesting.github.io/Aqua.jl/dev/assets/badge.svg)](https://github.com/JuliaTesting/Aqua.jl)",
    "[![JET](https://img.shields.io/badge/%F0%9F%9B%A9%EF%B8%8F_tested_with-JET.jl-233f9a)](https://github.com/aviatesk/JET.jl)",
    "[![Code Style: Blue](https://img.shields.io/badge/code%20style-blue-4495d1.svg)](https://github.com/JuliaDiff/BlueStyle)",
    "[![Format](https://github.com/user/Pkg.jl/actions/workflows/Format.yml/badge.svg?branch=main)](https://github.com/user/Pkg.jl/actions/workflows/Format.yml?query=branch%3Amain)",
    "[![Julia](https://img.shields.io/badge/dynamic/toml?url=https%3A%2F%2Fraw.githubusercontent.com%2Fuser%2FPkg.jl%2Fmain%2FProject.toml&query=%24.compat.julia&label=julia&logo=julia&color=9558b2)](https://julialang.org/downloads/)",
    "[![DOI](https://img.shields.io/badge/DOI-10.5281%2Fzenodo.1234567-blue?logo=doi)](https://doi.org/10.5281/zenodo.1234567)",
    "[![arXiv](https://img.shields.io/badge/arXiv-2401.01234-b31b1b?logo=arxiv)](https://arxiv.org/abs/2401.01234)",
    "[![Platform](https://img.shields.io/badge/platform-Linux%20x86__64-lightgrey?logo=linux)](#requirements)",
]
const BADGE_KINDS = [
    "docs",
    "ci",
    "coverage",
    "aqua",
    "jet",
    "style",
    "format",
    "julia",
    "doi",
    "arxiv",
    "platform",
]

readme(badges = BADGE_ROW) = """
# Pkg.jl

$(join(badges, "\n"))

Solves the thing.

```
Pkg.jl/
├── src/
├── test/
└── README.md
```

## How to cite

```bibtex
@software{pkg,
  title = {Pkg.jl},
}
```
"""

"""
    conforming_files() -> Dict{String, String}

Files of a repository that passes every check: path relative to the root => content.
"""
conforming_files() = Dict{String, String}(
    "LICENSE" => "MIT License\n\nCopyright (c) 2026 Jane Doe\n\nPermission is hereby granted.\n",
    "CITATION.cff" => CITATION,
    "CHANGELOG.md" => "# Changelog\n",
    "README.md" => readme(),
    "Project.toml" => """
        name = "Pkg"
        uuid = "00000000-0000-0000-0000-000000000001"
        version = "1.0.0"

        [deps]
        Printf = "de0858da-6303-5e67-8744-51eddeeeb8d7"

        [compat]
        Printf = "1"
        julia = "1.10"
        """,
    "test/Project.toml" => """
        [deps]
        Aqua = "4c88cf16-eb10-579e-8560-4a9242c79595"
        JET = "c3a54625-cd67-489e-a8e7-0a5a0ff4e31b"
        Test = "8dfed614-e22c-5e08-85e1-65c5234f0b40"

        [compat]
        Aqua = "0.8"
        JET = "0.12, 0.13"
        Test = "1"
        julia = "1.10"
        """,
    ".JuliaFormatter.toml" => "style = \"blue\"\n",
    ".github/dependabot.yml" => DEPENDABOT,
    ".github/workflows/CI.yml" => CI_WORKFLOW,
    ".github/workflows/Format.yml" => FORMAT_WORKFLOW,
    "docs/make.jl" => "using Documenter\n",
    "src/Pkg.jl" => "module Pkg\nend\n",
)

"""
    write_files(root, files) -> Vector{String}

Write `files` below `root` and return the sorted relative paths.
"""
function write_files(root::AbstractString, files::AbstractDict)
    for (path, content) in files
        target = joinpath(root, split(path, '/')...)
        mkpath(dirname(target))
        write(target, content)
    end
    return sort!(collect(keys(files)))
end

"""
    fixture(changes...; slug, branch, tags) -> Repository

The conforming repository with `changes` applied (`path => content`, or `path => nothing`
to leave a file out), written into a temporary directory and described by hand, without
git.
"""
function fixture(changes::Pair...; slug = "user/Pkg.jl", branch = "main", tags = ["v1.0.0"])
    files = conforming_files()
    for (path, content) in changes
        content === nothing ? delete!(files, path) : (files[path] = content)
    end
    root = mktempdir()
    return Repository(root, write_files(root, files), slug, branch, tags)
end

check(id, repo; options = PLATFORM, settings = SETTINGS) =
    Dict(CHECKS)[id](repo, settings, options)
fails(id, repo; kw...) = check(id, repo; kw...).status == :fail
passes(id, repo; kw...) = check(id, repo; kw...).status == :ok
detail(id, repo; kw...) = join(check(id, repo; kw...).details, "\n")
quoted_text(repo) = read(joinpath(repo.root, ".github", "workflows", "CI.yml"), String)
workflow(changes::Pair...; kw...) =
    ".github/workflows/CI.yml" => replace(CI_WORKFLOW, changes...; kw...)

function git_run(dir::AbstractString, args::AbstractString...)
    argv = collect(args)
    run(
        pipeline(
            `git -C $dir -c user.name=Test -c user.email=test@example.invalid -c init.defaultBranch=main -c commit.gpgsign=false $argv`;
            stdout = devnull,
            stderr = devnull,
        ),
    )
    return nothing
end

"""
    git_repository(files; message, remote) -> String

Repository made with `git init` holding `files` in one commit; returns its real path.
"""
function git_repository(
    files::AbstractDict = conforming_files();
    message = "feat: first version",
    remote = "https://github.com/user/Pkg.jl.git",
)
    root = realpath(mktempdir())
    git_run(root, "init")
    write_files(root, files)
    git_run(root, "add", "-A")
    git_run(root, "commit", "-m", message)
    remote === nothing || git_run(root, "remote", "add", "origin", remote)
    return root
end

@testset "launch-check" begin
    @testset "settings" begin
        @test SETTINGS.required_versions == ["min", "1"]
        @test SETTINGS.optional_versions == ["lts", "pre", "nightly"]
        @test SETTINGS.version_keys == ["version", "julia-version"]
        @test SETTINGS.ecosystems == ["julia", "github-actions"]
        @test (SETTINGS.tree_max_lines, SETTINGS.tree_within_lines) == (20, 40)
        defaults = validate_settings(Dict{String, Any}())
        @test all(
            getfield(defaults, name) == getfield(SETTINGS, name) for
            name in fieldnames(Settings)
        )
        bad(raw) = validate_settings(raw)
        @test_throws "colour" bad(Dict("readme" => Dict("colour" => 1)))
        @test_throws "figures" bad(Dict("figures" => Dict()))
        @test_throws "tree_max_lines" bad(Dict("readme" => Dict("tree_max_lines" => 4)))
        @test_throws "tree_max_lines" bad(Dict("readme" => Dict("tree_max_lines" => 61)))
        @test_throws "tree_max_lines" bad(Dict("readme" => Dict("tree_max_lines" => true)))
        @test_throws "tree_within_lines" bad(
            Dict("readme" => Dict("tree_within_lines" => 2.5)),
        )
        @test_throws "required_versions" bad(
            Dict("workflows" => Dict("required_versions" => String[])),
        )
        @test_throws "ecosystems" bad(
            Dict("dependabot" => Dict("ecosystems" => ["julia", 1])),
        )
        @test_throws ArgumentError load_settings(joinpath(mktempdir(), "absent.toml"))
        # stems are compared in lower case, so an entry in another case would never match
        @test_throws "housekeeping" bad(
            Dict("workflows" => Dict("housekeeping" => ["TagBot"])),
        )
        @test "docpreviewcleanup" in SETTINGS.housekeeping
    end

    @testset "conforming repository" begin
        ids = filter(!in(CHILD_CHECKS), CHECK_IDS)
        results = launch_checks(fixture(), SETTINGS, PLATFORM; only = ids)
        @test [r.id for r in results] == ids
        @test all(r.status == :ok && isempty(r.details) for r in results)
        @test length(CHECK_IDS) == 19
        @test CHECK_IDS[1] == "license" && CHECK_IDS[end] == "history"
    end

    @testset "license" begin
        @test fails("license", fixture("LICENSE" => nothing))
        @test passes(
            "license",
            fixture("LICENSE" => nothing, "LICENSE.md" => "Copyright Jane\n"),
        )
        @test fails("license", fixture("LICENSE" => "MIT License\n\nPermission granted.\n"))
        mail = "MIT License\n\nCopyright (c) 2026 Jane Doe <jane@example.org>\n"
        @test occursin("LICENSE:3", detail("license", fixture("LICENSE" => mail)))
        # an address outside the holder line is not the holder's
        elsewhere = "Copyright (c) 2026 Jane Doe\n\nReport defects to bugs@example.org.\n"
        @test passes("license", fixture("LICENSE" => elsewhere))
        @test passes(
            "license",
            fixture("LICENSE" => "copyright 2026 Jane\nThe above copyright notice\n"),
        )
        # sentences of the terms that begin with the word are no holder line
        terms = """
                                         Apache License
                                   Version 2.0, January 2004

              "Work" shall mean the work of authorship, as indicated by a
              copyright notice that is included in or attached to the work
           2. Grant of Copyright License. Subject to the terms and conditions of
              copyright license to reproduce, prepare Derivative Works of,

           END OF TERMS AND CONDITIONS

           APPENDIX: How to apply the Apache License to your work.

           Copyright [yyyy] [name of copyright owner]
        """
        @test occursin(
            "no copyright holder line",
            detail("license", fixture("LICENSE" => terms)),
        )
        # the verbatim text with a holder line of its own: the template of the appendix
        # belongs to the text
        @test passes("license", fixture("LICENSE" => "Copyright 2026 Jane Doe\n\n" * terms))
        # the notice of the licence text itself is no holder
        gpl = """
                            GNU GENERAL PUBLIC LICENSE
                               Version 3, 29 June 2007

         Copyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>

                             END OF TERMS AND CONDITIONS

            Copyright (C) <year>  <name of author>
        """
        @test occursin(
            "no copyright holder line",
            detail("license", fixture("LICENSE" => gpl)),
        )
        @test passes(
            "license",
            fixture("LICENSE" => "Copyright (C) 2026 Jane Doe\n\n" * gpl),
        )
    end

    @testset "citation" begin
        cff(changes::Pair...) = fixture("CITATION.cff" => replace(CITATION, changes...))
        @test fails("citation", fixture("CITATION.cff" => nothing))
        @test fails("citation", fixture("CITATION.cff" => "a: [1, 2\nb: }\n"))
        @test fails("citation", fixture("CITATION.cff" => "- a\n- b\n"))
        @test occursin("cff-version", detail("citation", cff("cff-version: 1.2.0\n" => "")))
        @test occursin(
            "cff-version",
            detail("citation", cff("cff-version: 1.2.0\n" => "cff-version:\n")),
        )
        @test occursin("message", detail("citation", cff(r"message: .*\n" => "")))
        @test occursin(
            "title",
            detail("citation", cff("title: \"Pkg.jl\"" => "title: \"\"")),
        )
        no_authors = cff("authors:\n  - family-names: Doe\n    given-names: Jane\n" => "")
        @test occursin("authors", detail("citation", no_authors))
        @test fails(
            "citation",
            cff(
                "authors:\n  - family-names: Doe\n    given-names: Jane\n" => "authors: []\n",
            ),
        )
        @test fails(
            "citation",
            cff("  - family-names: Doe\n    given-names: Jane\n" => "  - Jane Doe\n"),
        )
    end

    @testset "cite-section" begin
        text = readme()
        with_readme(changes::Pair...) = fixture("README.md" => replace(text, changes...))
        @test fails("cite-section", with_readme("## How to cite" => "## Reference"))
        @test passes("cite-section", with_readme("## How to cite" => "### Citation"))
        @test passes("cite-section", with_readme("## How to cite" => "## Citing Pkg.jl"))
        @test fails("cite-section", with_readme("@software{pkg," => "software pkg"))
        # the entry lies under a later section of the same level
        moved = with_readme("```bibtex" => "Cite the paper.\n\n## Example\n\n```bibtex")
        @test fails("cite-section", moved)
        # a subsection belongs to the section on citing
        nested = with_readme("```bibtex" => "### BibTeX\n\n```bibtex")
        @test passes("cite-section", nested)
        # a heading inside a code block is not a heading
        fenced = "# Pkg.jl\n\n```\n## How to cite\n```\n\n```bibtex\n@software{pkg,}\n```\n"
        @test fails("cite-section", fixture("README.md" => fenced))
        @test fails("cite-section", fixture("README.md" => nothing))
    end

    @testset "manifest" begin
        @test passes("manifest", fixture("test/fixtures/Manifest.txt" => "x"))
        repo = fixture(
            "Manifest.toml" => "",
            "docs/Manifest-v1.12.toml" => "",
            "JuliaManifest.toml" => "",
        )
        result = check("manifest", repo)
        @test result.status == :fail && length(result.details) == 3
        @test occursin("docs/Manifest-v1.12.toml", join(result.details, "\n"))
    end

    @testset "compat" begin
        project(body) = fixture("Project.toml" => body)
        base = "[deps]\nA = \"00000000-0000-0000-0000-00000000000a\"\n"
        @test passes(
            "compat",
            project(base * "[compat]\nA = \"1.2 - 1.9\"\njulia = \"1.10\"\n"),
        )
        @test passes(
            "compat",
            project(
                base *
                "[compat]\nA = \"0.4, 0.5, ^1.2, ~2.1, =3.0.1, < 5\"\njulia = \"1.10\"\n",
            ),
        )
        @test occursin(
            "A has no [compat] entry",
            detail("compat", project(base * "[compat]\njulia = \"1.10\"\n")),
        )
        @test occursin(
            "julia has no [compat] entry",
            detail("compat", project(base * "[compat]\nA = \"1\"\n")),
        )
        @test occursin(
            "no upper bound",
            detail(
                "compat",
                project(base * "[compat]\nA = \">= 1.2\"\njulia = \"1.10\"\n"),
            ),
        )
        @test occursin(
            "is not a compat entry Pkg accepts",
            detail(
                "compat",
                project(base * "[compat]\nA = \"1, > 2\"\njulia = \"1.10\"\n"),
            ),
        )
        @test occursin(
            "is not a compat entry Pkg accepts",
            detail("compat", project(base * "[compat]\nA = \"*\"\njulia = \"1.10\"\n")),
        )
        @test occursin(
            "is not a compat entry Pkg accepts",
            detail("compat", project(base * "[compat]\nA = \"\"\njulia = \"1.10\"\n")),
        )
        weak = "[weakdeps]\nW = \"00000000-0000-0000-0000-00000000000b\"\n[compat]\njulia = \"1.10\"\n"
        @test occursin("W has no [compat] entry", detail("compat", project(weak)))
        extra = "[extras]\nE = \"00000000-0000-0000-0000-00000000000c\"\n[compat]\njulia = \"1.10\"\n"
        @test occursin("E has no [compat] entry", detail("compat", project(extra)))
        # the package under test, taken by path, has no version to bound
        sourced = base * "[sources]\nA = {path = \"..\"}\n[compat]\njulia = \"1.10\"\n"
        @test passes("compat", project(sourced))
        by_url =
            base *
            "[sources]\nA = {url = \"https://example.org/A.jl\"}\n[compat]\njulia = \"1.10\"\n"
        @test fails("compat", project(by_url))
        @test occursin("not valid TOML", detail("compat", project("[deps\n")))
        @test occursin(
            "docs/Project.toml",
            detail("compat", fixture("docs/Project.toml" => base)),
        )
        @test fails(
            "compat",
            fixture("Project.toml" => nothing, "test/Project.toml" => nothing),
        )
    end

    @testset "dependabot" begin
        bot(changes::Pair...; kw...) =
            fixture(".github/dependabot.yml" => replace(DEPENDABOT, changes...; kw...))
        @test fails("dependabot", fixture(".github/dependabot.yml" => nothing))
        moved = fixture(
            ".github/dependabot.yml" => nothing,
            ".github/dependabot.yaml" => DEPENDABOT,
        )
        @test passes("dependabot", moved)
        @test fails("dependabot", fixture(".github/dependabot.yml" => "updates: [\n"))
        @test fails("dependabot", fixture(".github/dependabot.yml" => "version: 2\n"))
        @test occursin("'julia'", detail("dependabot", bot("\"julia\"" => "\"pip\"")))
        limited = bot(
            "directory: \"/\"\n    schedule" => "directory: \"/\"\n    open-pull-requests-limit: 0\n    schedule";
            count = 1,
        )
        @test occursin(
            "updates[1] (github-actions): open-pull-requests-limit is 0",
            detail("dependabot", limited),
        )
        @test passes(
            "dependabot",
            bot(
                "directory: \"/\"\n    schedule" => "directory: \"/\"\n    open-pull-requests-limit: 5\n    schedule",
            ),
        )
        unscheduled = bot("    schedule:\n      interval: \"weekly\"\n" => ""; count = 1)
        @test occursin(
            "updates[1] (github-actions): no schedule interval",
            detail("dependabot", unscheduled),
        )
        # an empty interval is no interval; a group may hold the schedule of its entries
        @test fails(
            "dependabot",
            bot("interval: \"weekly\"" => "interval: \"\""; count = 1),
        )
        grouped = bot(
            "    schedule:\n      interval: \"weekly\"\n" => "    multi-ecosystem-group: \"all\"\n";
            count = 1,
        )
        @test fails("dependabot", grouped)
        with_group = replace(
            grouped.root |> r -> read(joinpath(r, ".github", "dependabot.yml"), String),
            "updates:" => "multi-ecosystem-groups:\n  all:\n    schedule:\n      interval: \"weekly\"\nupdates:",
        )
        @test passes("dependabot", fixture(".github/dependabot.yml" => with_group))

        @test passes("dependabot-cooldown", fixture())
        bare = bot("    cooldown:\n      default-days: 7\n" => ""; count = 1)
        note = check("dependabot-cooldown", bare)
        @test note.status == :note
        @test note.details == ["updates[1] (github-actions): no cooldown"]
        @test passes("dependabot", bare)
        @test passes("dependabot-cooldown", fixture(".github/dependabot.yml" => nothing))
    end

    @testset "workflow-pins" begin
        pin = "actions/checkout@$SHA # v7.0.1"
        pins(replacement) = fixture(workflow(pin => replacement; count = 1))
        line = findfirst(contains(pin), split(CI_WORKFLOW, '\n'))
        @test occursin(
            "CI.yml:$line: actions/checkout@v7 is not pinned by a commit SHA",
            detail("workflow-pins", pins("actions/checkout@v7")),
        )
        @test occursin(
            "is not pinned by a commit SHA",
            detail("workflow-pins", pins("actions/checkout")),
        )
        @test occursin(
            "is not pinned by a commit SHA",
            detail("workflow-pins", pins("actions/checkout@$(SHA[1:39])")),
        )
        @test occursin(
            "CI.yml:$line: actions/checkout@$SHA has no release comment",
            detail("workflow-pins", pins("actions/checkout@$SHA")),
        )
        @test occursin(
            "has no release comment",
            detail("workflow-pins", pins("actions/checkout@$SHA # checkout")),
        )
        quoted = fixture(workflow(pin => "\"actions/checkout@$SHA\" # 7.0.1"))
        @test passes("workflow-pins", quoted)
        @test count("\"actions/checkout@", quoted_text(quoted)) == 2
        @test passes("workflow-pins", pins("./.github/actions/setup"))
        digest = "docker://ghcr.io/org/tool@sha256:" * "ab"^32
        @test passes("workflow-pins", pins(digest))
        @test occursin(
            "is not pinned by a digest",
            detail("workflow-pins", pins("docker://ghcr.io/org/tool:1.2")),
        )
        # a job that calls a reusable workflow
        reusable = fixture(
            workflow(
                "  docs:\n" => "  call:\n    uses: org/repo/.github/workflows/build.yml@v1\n  docs:\n",
            ),
        )
        @test occursin(
            "org/repo/.github/workflows/build.yml@v1 is not pinned",
            detail("workflow-pins", reusable),
        )
        # the text of a script is not a step
        script = fixture(
            workflow(
                "    steps:\n" => "    steps:\n      - run: |\n          echo 'see'\n          uses: actions/unpinned@v1\n";
                count = 1,
            ),
        )
        @test passes("workflow-pins", script)
        @test occursin(
            "no workflow",
            detail(
                "workflow-pins",
                fixture(
                    ".github/workflows/CI.yml" => nothing,
                    ".github/workflows/Format.yml" => nothing,
                ),
            ),
        )
        @test occursin(
            "CI.yml: not valid YAML",
            detail("workflow-pins", fixture(".github/workflows/CI.yml" => "jobs: [\n")),
        )
        # a workflow outside .github/workflows is not one
        @test passes(
            "workflow-pins",
            fixture(
                "docs/workflows/x.yml" => "jobs:\n  a:\n    steps:\n      - uses: a/b@v1\n",
            ),
        )
    end

    @testset "workflow-permissions" begin
        top = "permissions:\n  contents: read\n\n"
        @test occursin(
            "no permissions at workflow level",
            detail("workflow-permissions", fixture(workflow(top => ""))),
        )
        # a key without a value declares nothing
        @test fails("workflow-permissions", fixture(workflow(top => "permissions:\n\n")))
        for read in (
            "permissions: {}\n\n",
            "permissions: read-all\n\n",
            "permissions:\n  contents: read\n  packages: none\n\n",
        )
            @test passes("workflow-permissions", fixture(workflow(top => read)))
        end
        # every job declaring its own, with nothing at the top: Scorecard deducts
        per_job = workflow(
            top => "",
            "    runs-on: ubuntu-latest\n" => "    runs-on: ubuntu-latest\n    permissions:\n      contents: read\n",
        )
        @test fails("workflow-permissions", fixture(per_job))
        # a write scope belongs to the job that needs it
        write_top = "permissions:\n  contents: write\n\n"
        @test occursin(
            "grant more than read",
            detail("workflow-permissions", fixture(workflow(top => write_top))),
        )
        job_write = workflow(
            "  docs:\n    name: Documentation\n" => "  docs:\n    name: Documentation\n    permissions:\n      contents: write\n",
        )
        @test passes("workflow-permissions", fixture(job_write))
        @test occursin(
            "write-all (workflow)",
            detail(
                "workflow-permissions",
                fixture(workflow(top => "permissions: write-all\n\n")),
            ),
        )
        job_all = workflow(
            "  docs:\n    name: Documentation\n" => "  docs:\n    name: Documentation\n    permissions: write-all\n",
        )
        @test occursin(
            "write-all (job 'docs')",
            detail("workflow-permissions", fixture(job_all)),
        )
    end

    @testset "workflow-concurrency" begin
        cancel = "cancel-in-progress: \${{ startsWith(github.ref, 'refs/pull/') }}"
        group = "concurrency:\n  group: \${{ github.workflow }}-\${{ github.ref }}\n  $cancel\n"
        @test occursin(group, CI_WORKFLOW)
        @test occursin(
            "CI.yml: no concurrency group",
            detail("workflow-concurrency", fixture(workflow(group => ""))),
        )
        @test fails(
            "workflow-concurrency",
            fixture(workflow(cancel => "cancel-in-progress: false")),
        )
        @test passes(
            "workflow-concurrency",
            fixture(workflow(cancel => "cancel-in-progress: true")),
        )
        @test fails(
            "workflow-concurrency",
            fixture(workflow(group => "concurrency: ci-\${{ github.ref }}\n")),
        )
        @test fails("workflow-concurrency", fixture(workflow("  $cancel\n" => "")))
        # no group, which GitHub refuses, and an expression that is always false
        @test fails(
            "workflow-concurrency",
            fixture(
                workflow("  group: \${{ github.workflow }}-\${{ github.ref }}\n" => ""),
            ),
        )
        @test fails(
            "workflow-concurrency",
            fixture(workflow(cancel => "cancel-in-progress: \${{ false }}")),
        )
        per_job = workflow(
            group => "",
            "    runs-on: ubuntu-latest\n" => "    runs-on: ubuntu-latest\n    concurrency:\n      group: x\n      cancel-in-progress: true\n",
        )
        @test passes("workflow-concurrency", fixture(per_job))
    end

    @testset "ci-matrix" begin
        versions(text) = fixture(workflow("version: ['min', '1']" => text))
        @test passes(
            "ci-matrix",
            versions("version: ['min', '1', 'pre', 'lts', 'nightly']"),
        )
        @test passes("ci-matrix", versions("julia-version: [min, '1']"))
        @test occursin(
            "job 'test': version '1.10' is pinned",
            detail("ci-matrix", versions("version: ['min', '1', '1.10']")),
        )
        # YAML reads an unquoted 1.10 as the number 1.1
        @test occursin(
            "is a number",
            detail("ci-matrix", versions("version: [min, '1', 1.10]")),
        )
        @test occursin("is a number", detail("ci-matrix", versions("version: [min, 1]")))
        @test occursin(
            "no matrix holds all of: min, 1",
            detail("ci-matrix", versions("version: ['1']")),
        )
        @test occursin(
            "no Julia version matrix",
            detail("ci-matrix", versions("os: [ubuntu-latest]")),
        )
        none = fixture(
            workflow(
                "    strategy:\n      fail-fast: false\n      matrix:\n        version: ['min', '1']\n" => "",
            ),
        )
        @test occursin("no Julia version matrix", detail("ci-matrix", none))
    end

    @testset "format, changelog, docs, coverage" begin
        @test occursin(
            ".JuliaFormatter.toml",
            detail("format", fixture(".JuliaFormatter.toml" => nothing)),
        )
        @test occursin(
            "no format workflow",
            detail("format", fixture(".github/workflows/Format.yml" => nothing)),
        )
        renamed = fixture(
            ".github/workflows/Format.yml" => nothing,
            ".github/workflows/format-check.yaml" => FORMAT_WORKFLOW,
        )
        @test passes("format", renamed)
        # a format workflow must hold a job
        empty_format = fixture(".github/workflows/Format.yml" => "name: Format\non: push\n")
        @test fails("format", empty_format)
        @test fails("changelog", fixture("CHANGELOG.md" => nothing))
        @test fails(
            "changelog",
            fixture("CHANGELOG.md" => nothing, "docs/CHANGELOG.md" => "x"),
        )
        @test occursin("docs/make.jl", detail("docs", fixture("docs/make.jl" => nothing)))
        no_deploy =
            fixture(workflow(r"      - uses: julia-actions/julia-docdeploy.*\n" => ""))
        @test occursin("no workflow builds the documentation", detail("docs", no_deploy))
        by_script = fixture(
            workflow(
                r"      - uses: julia-actions/julia-docdeploy.*\n" => "      - run: julia --project=docs docs/make.jl\n",
            ),
        )
        @test passes("docs", by_script)
        # a step that is commented out, or a mention in a comment, builds nothing
        commented = fixture(
            workflow(
                r"      - uses: (julia-actions/julia-docdeploy.*)\n" =>
                    s"#      - uses: \1\n",
            ),
        )
        @test fails("docs", commented)
        in_comment = fixture(
            workflow(
                r"      - uses: julia-actions/julia-docdeploy.*\n" => "      - run: |\n          # julia docs/make.jl\n          echo none\n",
            ),
        )
        @test fails("docs", in_comment)
        @test occursin(
            "julia-processcoverage",
            detail(
                "coverage",
                fixture(
                    workflow(
                        r"      - uses: julia-actions/julia-processcoverage.*\n" => "",
                    ),
                ),
            ),
        )
        @test occursin(
            "codecov-action",
            detail(
                "coverage",
                fixture(workflow(r"      - uses: codecov/codecov-action.*\n" => "")),
            ),
        )
    end

    @testset "readme-tree" begin
        text = readme()
        with_readme(changes::Pair...) = fixture("README.md" => replace(text, changes...))
        @test fails("readme-tree", fixture("README.md" => nothing))
        @test occursin(
            "no code block",
            detail("readme-tree", fixture("README.md" => "# Pkg.jl\n\nText.\n")),
        )
        first_block = with_readme(
            "Solves the thing.\n" => "Solves the thing.\n\n```bash\njulia run.jl\n```\n",
        )
        @test occursin(
            "the first code block is not a file tree",
            detail("readme-tree", first_block),
        )
        long = with_readme("├── src/\n" => "├── src/\n"^20)
        opening = findfirst(==("```"), split(text, '\n'))
        @test occursin(
            "README.md:$opening: the tree has 23 lines, more than 20",
            detail("readme-tree", long),
        )
        late = with_readme("Solves the thing.\n" => "Solves the thing.\n" * "\nMore.\n"^15)
        @test occursin("the tree opens after line 40", detail("readme-tree", late))
        tilde = with_readme(
            "```\nPkg.jl/" => "~~~\nPkg.jl/",
            "README.md\n```" => "README.md\n~~~",
        )
        @test passes("readme-tree", tilde)
    end

    @testset "badge helpers" begin
        @test shields_escape("Linux x86_64") == "Linux%20x86__64"
        @test shields_escape("10.1000/a-b_c") == "10.1000%2Fa--b__c"
        @test url_encode("https://raw.githubusercontent.com/u/r/main/Project.toml") ==
              "https%3A%2F%2Fraw.githubusercontent.com%2Fu%2Fr%2Fmain%2FProject.toml"
        @test url_encode("a-b.c_d~e é") == "a-b.c_d~e%20%C3%A9"
        badge = Badge("ci", "CI", "https://example.org/b.svg", "https://example.org")
        @test markdown(badge) == "[![CI](https://example.org/b.svg)](https://example.org)"

        parsed = readme_badges(readme())
        @test markdown.(parsed) == BADGE_ROW
        @test all(isempty(b.kind) for b in parsed)
        # several badges on one line, blank lines under the title, and the end of the row
        one_line = "# T\n\n\n$(BADGE_ROW[1]) $(BADGE_ROW[2])\n$(BADGE_ROW[3])\nText $(BADGE_ROW[4])\n"
        @test markdown.(readme_badges(one_line)) == BADGE_ROW[1:3]
        @test isempty(readme_badges("$(BADGE_ROW[1])\n"))
        @test isempty(readme_badges("# T\n\nText first.\n\n$(BADGE_ROW[1])\n"))
        @test isempty(readme_badges("# T\n\n![figure](a.png)\n"))
    end

    @testset "paper badges" begin
        # expected values derived by hand from the rule of the README: one badge per work
        # (top level, preferred-citation), merged when they share an identifier; arXiv
        # number, else JOSS DOI, else first DOI
        head = "cff-version: 1.2.0\nmessage: \"m\"\ntitle: \"Pkg.jl\"\nauthors:\n  - family-names: Doe\n    given-names: Jane\n"
        papers(body) = filter(
            b -> b.kind in ("doi", "joss", "arxiv"),
            expected_badges(fixture("CITATION.cff" => head * body), SETTINGS, PLATFORM),
        )
        links(body) = [b.link for b in papers(body)]
        doi(d) = "https://doi.org/" * d
        arxiv(n) = "https://arxiv.org/abs/" * n
        preferred(body) = "preferred-citation:\n  type: article\n  title: \"P\"\n" * body

        # several DOIs and an arXiv number at the top level are one work: the arXiv badge;
        # the preferred citation with a DOI alone is a second work
        @test links(
            "doi: 10.5281/zenodo.1234567\nidentifiers:\n  - type: doi\n    value: 10.5281/zenodo.1234567\n  - type: doi\n    value: 10.1000/x_y-z\n  - type: other\n    value: \"arxiv:2402.5678v3\"\n  - type: url\n    value: \"https://example.org\"\n" *
            preferred("  doi: 10.1103/PhysRevD.1.1\n"),
        ) == [arxiv("2402.5678"), doi("10.1103/PhysRevD.1.1")]
        # a work with one DOI; label escaping of the static badge
        only_doi = only(papers("doi: 10.1000/x_y-z\n"))
        @test only_doi.kind == "doi"
        @test only_doi.image ==
              "https://img.shields.io/badge/DOI-10.1000%2Fx__y--z-blue?logo=doi"
        # the same DOI in both records, case aside: one paper, its arXiv number shown
        @test links(
            "doi: 10.1103/PhysRevD.1.1\n" * preferred(
                "  doi: 10.1103/physrevd.1.1\n  identifiers:\n    - type: other\n      value: \"arXiv:2401.01234\"\n",
            ),
        ) == [arxiv("2401.01234")]
        # an arXiv DOI is an arXiv number, in identifiers and as the doi key
        @test links(
            "identifiers:\n  - type: doi\n    value: 10.48550/arXiv.2401.01234v2\n",
        ) == [arxiv("2401.01234")]
        @test only(papers("doi: 10.48550/ARXIV.2401.01234\n")).kind == "arxiv"
        # records sharing an arXiv number merge although written differently
        @test links(
            "doi: 10.48550/arXiv.2401.01234\n" * preferred(
                "  doi: 10.1103/PhysRevD.1.1\n  identifiers:\n    - type: other\n      value: \"arXiv:2401.01234v1\"\n",
            ),
        ) == [arxiv("2401.01234")]
        # JOSS: the status badge, unless the work has an arXiv number
        @test [b.kind for b in papers("doi: 10.21105/joss.01234\n")] == ["joss"]
        @test links(
            "doi: 10.21105/joss.01234\nidentifiers:\n  - type: other\n    value: \"arXiv:2401.01234\"\n",
        ) == [arxiv("2401.01234")]
        # a JOSS DOI wins over a DOI before it; of two JOSS DOIs or two arXiv numbers in
        # one work, the first
        joss_second = only(
            papers(
                "doi: 10.5281/zenodo.1\nidentifiers:\n  - type: doi\n    value: 10.21105/joss.01234\n",
            ),
        )
        @test (joss_second.kind, joss_second.link) == ("joss", doi("10.21105/joss.01234"))
        @test links(
            "identifiers:\n  - type: doi\n    value: 10.21105/joss.01234\n  - type: doi\n    value: 10.21105/joss.05678\n",
        ) == [doi("10.21105/joss.01234")]
        @test links(
            "identifiers:\n  - type: other\n    value: \"arXiv:2401.01234\"\n  - type: other\n    value: \"arXiv:2402.05678\"\n",
        ) == [arxiv("2401.01234")]
        # a JOSS DOI brought in by merging decides the badge of the merged work
        merged = papers(
            "doi: 10.5281/zenodo.1\n" * preferred(
                "  doi: 10.5281/ZENODO.1\n  identifiers:\n    - type: doi\n      value: 10.21105/joss.01234\n",
            ),
        )
        @test [(b.kind, b.link) for b in merged] == [("joss", doi("10.21105/joss.01234"))]
        # values that are no string, empty or blank name nothing; references are not read
        @test isempty(
            papers(
                "doi: 123\nidentifiers:\n  - type: doi\n    value: 2401\n  - type: other\n    value: 2401.01234\n",
            ),
        )
        @test isempty(papers("doi: \"\"\n"))
        @test isempty(papers("doi: \"  \"\nidentifiers:\n  - type: doi\n    value: \"\"\n"))
        @test links("identifiers:\n  - type: doi\n    value: \" 10.1000/a \"\n") ==
              [doi("10.1000/a")]
        padded = only(papers("doi: \" 10.1000/a \"\n"))
        @test (padded.link, padded.image) == (
            doi("10.1000/a"),
            "https://img.shields.io/badge/DOI-10.1000%2Fa-blue?logo=doi",
        )
        @test links(
            "identifiers:\n  - type: other\n    value: \"  arXiv:2401.01234 \"\n",
        ) == [arxiv("2401.01234")]
        # a blank doi key leaves the identifiers to decide; padding does not stop a merge
        @test links("doi: \"  \"\nidentifiers:\n  - type: doi\n    value: 10.1000/b\n") ==
              [doi("10.1000/b")]
        @test links(
            "doi: \" 10.1000/a \"\n" * preferred(
                "  doi: 10.1000/A\n  identifiers:\n    - type: other\n      value: \"arXiv:2401.01234\"\n",
            ),
        ) == [arxiv("2401.01234")]
        @test isempty(
            papers(
                "references:\n  - type: article\n    title: \"R\"\n    authors:\n      - name: X\n    doi: 10.1000/r\n",
            ),
        )
        # two DOIs, no arXiv number: the first, the doi key before the identifiers
        @test links(
            "doi: 10.1000/a\nidentifiers:\n  - type: doi\n    value: 10.1000/b\n",
        ) == [doi("10.1000/a")]
        @test links(
            "identifiers:\n  - type: doi\n    value: 10.1000/b\n  - type: doi\n    value: 10.1000/a\n",
        ) == [doi("10.1000/b")]
        # within a work, the first spelling of a DOI is kept
        @test links(
            "doi: 10.1000/A\nidentifiers:\n  - type: doi\n    value: 10.1000/a\n",
        ) == [doi("10.1000/A")]
        # records without identifiers name no work
        @test isempty(papers(preferred("  journal: \"J\"\n")))
        @test links(
            preferred(
                "  doi: 10.1000/a\n  identifiers:\n    - type: other\n      value: \"arXiv:2401.01234\"\n",
            ),
        ) == [arxiv("2401.01234")]
        # malformed parts are passed over: a preferred citation that is no mapping,
        # identifiers that are no list, entries that are no mapping, other identifiers
        @test links("doi: 10.1000/a\npreferred-citation: \"see the paper\"\n") ==
              [doi("10.1000/a")]
        @test links(
            "doi: 10.1000/a\nidentifiers:\n  type: other\n  value: \"arXiv:2401.01234\"\n",
        ) == [doi("10.1000/a")]
        @test links(
            "identifiers:\n  - \"arXiv:2401.01234\"\n  - type: doi\n    value: 10.1000/a\n",
        ) == [doi("10.1000/a")]
        @test isempty(
            papers(
                "identifiers:\n  - type: url\n    value: \"https://arxiv.org/abs/2401.01234\"\n  - type: other\n    value: \"hep-th/9901001\"\n",
            ),
        )
        # no file, or no mapping: no paper badge
        @test isempty(
            filter(
                b -> b.kind in ("doi", "joss", "arxiv"),
                expected_badges(fixture("CITATION.cff" => nothing), SETTINGS, PLATFORM),
            ),
        )
        @test isempty(papers(""))
        @test isempty(
            filter(
                b -> b.kind in ("doi", "joss", "arxiv"),
                expected_badges(fixture("CITATION.cff" => "a: [\n"), SETTINGS, PLATFORM),
            ),
        )
        @test isempty(
            filter(
                b -> b.kind in ("doi", "joss", "arxiv"),
                expected_badges(
                    fixture("CITATION.cff" => "- a\n- b\n"),
                    SETTINGS,
                    PLATFORM,
                ),
            ),
        )
    end

    @testset "expected badges" begin
        row(repo; options = PLATFORM) = expected_badges(repo, SETTINGS, options)
        badges = row(fixture())
        @test markdown.(badges) == BADGE_ROW
        @test [b.kind for b in badges] == BADGE_KINDS
        kinds(repo; kw...) = [b.kind for b in row(repo; kw...)]
        # stable docs need the docs and a release tag
        @test "docs" ∉ kinds(fixture(; tags = String[]))
        @test "docs" ∉ kinds(fixture(; tags = ["v1.0.0-rc.1", "paper/abc", "1.0.0"]))
        @test "docs" ∉ kinds(fixture("docs/make.jl" => nothing))
        @test kinds(fixture(); options = NO_OPTIONS) == BADGE_KINDS[1:10]
        bare = RepositoryOptions("", "CUDA", "", "", "", Dict{String, String}())
        @test last(row(fixture(); options = bare)).image ==
              "https://img.shields.io/badge/platform-CUDA-lightgrey"
        # further workflows between CI and coverage, housekeeping left out
        more = fixture(
            ".github/workflows/Nightly.yml" => "name: GPU nightly\non: workflow_dispatch\njobs: {}\n",
            ".github/workflows/Downstream.yml" => "on: workflow_dispatch\njobs: {}\n",
            ".github/workflows/TagBot.yml" => "name: TagBot\non: workflow_dispatch\njobs: {}\n",
            ".github/workflows/DocPreviewCleanup.yml" => "name: Doc Preview Cleanup\non: pull_request\njobs: {}\n",
        )
        extra = row(more)
        @test [b.kind for b in extra][1:5] == ["docs", "ci", "workflow", "workflow", "coverage"]
        @test [b.alt for b in extra][3:4] == ["Downstream", "GPU nightly"]
        @test extra[4].image ==
              "https://github.com/user/Pkg.jl/actions/workflows/Nightly.yml/badge.svg?branch=main"
        @test extra[4].link ==
              "https://github.com/user/Pkg.jl/actions/workflows/Nightly.yml?query=branch%3Amain"
        # what the repository does not carry gets no badge
        @test "coverage" ∉
              kinds(fixture(workflow(r"      - uses: codecov/codecov-action.*\n" => "")))
        @test "aqua" ∉ kinds(
            fixture(
                "test/Project.toml" => "[deps]\nJET = \"c3a54625-cd67-489e-a8e7-0a5a0ff4e31b\"\n",
            ),
        )
        @test "jet" ∉ kinds(
            fixture(
                "test/Project.toml" => "[extras]\nAqua = \"4c88cf16-eb10-579e-8560-4a9242c79595\"\n",
            ),
        )
        @test "aqua" ∈ kinds(
            fixture(
                "test/Project.toml" => "[extras]\nAqua = \"4c88cf16-eb10-579e-8560-4a9242c79595\"\n",
            ),
        )
        @test "style" ∉ kinds(fixture(".JuliaFormatter.toml" => "indent = 4\n"))
        @test "style" ∉ kinds(fixture(".JuliaFormatter.toml" => "style = \"yas\"\n"))
        sciml = filter(
            b -> b.kind == "style",
            row(fixture(".JuliaFormatter.toml" => "style = \"sciml\"\n")),
        )
        @test markdown(only(sciml)) ==
              "[![SciML Code Style](https://img.shields.io/static/v1?label=code%20style&message=SciML&color=9558b2&labelColor=389826)](https://github.com/SciML/SciMLStyle)"
        @test "format" ∉ kinds(fixture(".github/workflows/Format.yml" => nothing))
        @test "julia" ∉ kinds(fixture("Project.toml" => nothing))
        nested =
            RepositoryOptions("test/Project.toml", "", "", "", "", Dict{String, String}())
        julia = only(
            filter(
                b -> b.kind == "julia",
                row(fixture("Project.toml" => nothing); options = nested),
            ),
        )
        @test julia.image ==
              "https://img.shields.io/badge/dynamic/toml?url=https%3A%2F%2Fraw.githubusercontent.com%2Fuser%2FPkg.jl%2Fmain%2Ftest%2FProject.toml&query=%24.compat.julia&label=julia&logo=julia&color=9558b2"
        # another owner, repository and branch
        other = row(fixture(; slug = "org/Tool", branch = "trunk"); options = NO_OPTIONS)
        @test other[1].link == "https://org.github.io/Tool/stable/"
        @test other[2].image ==
              "https://github.com/org/Tool/actions/workflows/CI.yml/badge.svg?branch=trunk"
        @test other[3].image ==
              "https://codecov.io/gh/org/Tool/branch/trunk/graph/badge.svg"
        @test_throws ArgumentError row(fixture(; slug = ""))
    end

    @testset "badges check" begin
        with_row(badges) = fixture("README.md" => readme(badges))
        @test passes("badges", fixture())
        # the alternative text is free
        @test passes("badges", with_row(replace.(BADGE_ROW, r"^\[!\[[^\]]*\]" => "[![x]")))
        missing_one = detail("badges", with_row(BADGE_ROW[[1:2; 4:11]]))
        @test occursin("missing coverage: " * BADGE_ROW[3], missing_one)
        @test !occursin("unexpected", missing_one) && !occursin("order", missing_one)
        stray = "[![Stars](https://img.shields.io/github/stars/user/Pkg.jl)](https://github.com/user/Pkg.jl)"
        extra = detail("badges", with_row([BADGE_ROW; stray]))
        @test occursin("unexpected: " * stray, extra) && !occursin("missing", extra)
        swapped = detail("badges", with_row(BADGE_ROW[[2; 1; 3:11]]))
        @test occursin("order: expected " * join(BADGE_KINDS, ", "), swapped)
        @test !occursin("missing", swapped) && !occursin("unexpected", swapped)
        # the old JET badge without the aeroplane
        old = replace.(BADGE_ROW, "%F0%9F%9B%A9%EF%B8%8F_tested_with" => "tested%20with")
        @test occursin("missing jet", detail("badges", with_row(old)))
        @test occursin("repository unknown", detail("badges", fixture(; slug = "")))
        @test fails("badges", fixture("README.md" => nothing))
        @test fails("badges", fixture(); options = NO_OPTIONS)
        # the row is the only one: what continues its paragraph, a second row and a badge
        # above the title are reported, also when the row itself is right
        row = join(BADGE_ROW, "\n")
        title = "# Pkg.jl\n\n"
        for (readme_text, place) in (
            (
                title *
                row *
                "\n![Stars](https://img.shields.io/github/stars/user/Pkg.jl)\n",
                "goes on past the row",
            ),
            (title * row * "\n" * stray * " see here\n", "goes on past the row"),
            (title * row * "\n\nText.\n\n" * stray * "\n", "outside the badge row"),
            (stray * "\n\n" * title * row * "\n", "above the title"),
        )
            @test occursin(place, detail("badges", fixture("README.md" => readme_text)))
        end
        # a badge in a code block or a comment is not read
        quoted = title * row * "\n\n```\n" * stray * "\n```\n\n<!--\n" * stray * "\n-->\n"
        @test passes("badges", fixture("README.md" => quoted))
    end

    @testset "waivers and selection" begin
        broken = fixture("docs/make.jl" => nothing, "CHANGELOG.md" => nothing)
        waived = RepositoryOptions(
            "",
            "Linux x86_64",
            "linux",
            "",
            "",
            Dict("docs" => "one-file tools"),
        )
        ids = filter(!in(CHILD_CHECKS), CHECK_IDS)
        results =
            Dict(r.id => r for r in launch_checks(broken, SETTINGS, waived; only = ids))
        @test results["docs"].status == :waived
        @test results["docs"].details == ["one-file tools"]
        @test results["changelog"].status == :fail
        some = launch_checks(broken, SETTINGS, waived; only = ["changelog", "license"])
        @test [r.id for r in some] == ["license", "changelog"]
        @test_throws ArgumentError launch_checks(
            broken,
            SETTINGS,
            waived;
            only = ["licence"],
        )
    end

    @testset "repository options" begin
        options(text) = load_repository_options(fixture(".launch-check.toml" => text))
        absent = load_repository_options(fixture())
        @test all(isempty(getfield(absent, name)) for name in fieldnames(RepositoryOptions))
        full = options("""
            project_file = "test/Project.toml"
            platform = "Linux x86_64"
            platform_logo = "linux"
            repository = "org/Tool"
            branch = "trunk"

            [waive]
            docs = "one-file tools"
            coverage = "scripts started as child processes"
            """)
        @test (full.project_file, full.platform, full.platform_logo) ==
              ("test/Project.toml", "Linux x86_64", "linux")
        @test (full.repository, full.branch) == ("org/Tool", "trunk")
        @test full.waive == Dict(
            "docs" => "one-file tools",
            "coverage" => "scripts started as child processes",
        )
        @test_throws "colour" options("colour = \"red\"\n")
        @test_throws "platform" options("platform = 3\n")
        @test_throws "licence" options("[waive]\nlicence = \"x\"\n")
        @test_throws "docs" options("[waive]\ndocs = \"\"\n")
        @test_throws "project_file" options("project_file = \"lib/Project.toml\"\n")
        @test_throws ArgumentError options("platform = \n")
    end

    @testset "reading a repository" begin
        root = git_repository()
        git_run(root, "tag", "v1.0.0")
        git_run(root, "tag", "paper/abc")
        write(joinpath(root, "untracked.txt"), "x")
        repo = read_repository(root)
        @test repo.root == root
        @test repo.tracked == sort!(collect(keys(conforming_files())))
        @test (repo.slug, repo.branch) == ("user/Pkg.jl", "main")
        @test sort(repo.tags) == ["paper/abc", "v1.0.0"]
        @test read_tracked(repo, "CHANGELOG.md") == "# Changelog\n"
        @test read_tracked(repo, "untracked.txt") === nothing
        @test read_tracked(repo, "absent.txt") === nothing
        for remote in (
            "git@github.com:user/Pkg.jl.git",
            "https://github.com/user/Pkg.jl",
            "ssh://git@github.com/user/Pkg.jl.git",
            "https://github.com/user/Pkg.jl/",
        )
            git_run(root, "remote", "set-url", "origin", remote)
            @test read_repository(root).slug == "user/Pkg.jl"
        end
        git_run(root, "remote", "set-url", "origin", "https://gitlab.com/user/Pkg.jl.git")
        @test read_repository(root).slug == ""
        chosen = read_repository(root; repository = "org/Tool", branch = "trunk")
        @test (chosen.slug, chosen.branch) == ("org/Tool", "trunk")
        @test_throws ArgumentError read_repository(root; repository = "org")
        @test_throws ArgumentError read_repository(root; repository = "org/Tool/extra")
        @test_throws ArgumentError read_repository(joinpath(root, "src"))
        @test_throws ArgumentError read_repository(mktempdir())
        @test_throws ArgumentError read_repository(joinpath(root, "absent"))
        local_only = read_repository(git_repository(; remote = nothing))
        @test (local_only.slug, local_only.branch) == ("", "main")
    end

    @testset "child checks" begin
        clean = read_repository(git_repository())
        @test passes("self-contained", clean)
        @test passes("history", clean)
        files = conforming_files()
        # a path that leaves the repository, assembled here so that the scan of this
        # repository does not meet it written out
        outside = join(["..", "..", "notes", "worklog.md"], "/")
        files["docs/setup.md"] = "The run log is in `$outside`.\n"
        message = "feat: first version\n\nCo-authored-by: Claude <noreply@anthropic.com>"
        dirty = read_repository(git_repository(files; message))
        @test occursin("exited with status 1", detail("self-contained", dirty))
        @test occursin("exited with status 1", detail("history", dirty))
    end

    @testset "command line" begin
        root = git_repository()
        git_run(root, "tag", "v1.0.0")
        output(args) =
            (io = IOBuffer(); result = main(args; io); (result, String(take!(io))))
        fast = "license,changelog,badges,docs"
        result, text = output([
            root,
            "--only",
            fast,
            "--platform",
            "Linux x86_64",
            "--platform-logo",
            "linux",
        ])
        @test !result.failed
        @test [r.id for r in result.results] == ["license", "changelog", "badges", "docs"]
        @test occursin("user/Pkg.jl", text) && occursin("branch main", text)
        @test occursin("4 checks: 4 ok, 0 failed, 0 waived, 0 notes", text)
        _, one = output([root, "--only", "license"])
        @test occursin("1 check: 1 ok, 0 failed, 0 waived, 0 notes", one)
        # without the platform the README carries one badge too many
        result, text = output([root, "--only", fast])
        @test result.failed
        @test occursin(r"FAIL\s+badges", text) &&
              occursin("unexpected: " * BADGE_ROW[11], text)
        @test occursin("4 checks: 3 ok, 1 failed, 0 waived, 0 notes", text)
        result, text = output([root, "--only", fast, "--waive", "badges"])
        @test !result.failed
        @test occursin(r"waived\s+badges", text) &&
              occursin("waived on the command line", text)
        result, text = output([root, "--only", "badges", "--repository", "org/Tool"])
        @test result.failed && occursin("org/Tool", text)

        result, text = output([
            "badges",
            root,
            "--platform",
            "Linux x86_64",
            "--platform-logo",
            "linux",
        ])
        @test !result.failed
        @test markdown.(result.badges) == BADGE_ROW
        @test split(strip(text), '\n') == BADGE_ROW
        result, text = output([
            "badges",
            root,
            "--branch",
            "trunk",
            "--project-file",
            "test/Project.toml",
        ])
        @test occursin("branch=trunk", text) &&
              occursin("trunk%2Ftest%2FProject.toml", text)

        result, text = output(["--list"])
        @test result === nothing
        @test all(occursin(id, text) for id in CHECK_IDS)
        @test count(==('\n'), text) >= length(CHECK_IDS)
        result, text = output(["--help"])
        @test result === nothing && occursin("launch-check", text)

        @test_throws ArgumentError main([root, "--colour"]; io = devnull)
        @test_throws ArgumentError main([root, root]; io = devnull)
        @test_throws ArgumentError main([root, "--only"]; io = devnull)
        @test_throws ArgumentError main([root, "--only", "licence"]; io = devnull)
        @test_throws ArgumentError main([root, "--waive", "licence"]; io = devnull)
        @test_throws ArgumentError main([root, "--repository", "org"]; io = devnull)
        @test_throws ArgumentError main(
            [root, "--project-file", "lib/Project.toml"];
            io = devnull,
        )
        @test_throws ArgumentError main([mktempdir()]; io = devnull)
        @test_throws ArgumentError main(
            ["--config", joinpath(root, "absent.toml"), root];
            io = devnull,
        )

        # the file in the repository supplies what the command line leaves out
        files = conforming_files()
        files[".launch-check.toml"] = "platform = \"Linux x86_64\"\nplatform_logo = \"linux\"\n\n[waive]\ndocs = \"none yet\"\n"
        configured = git_repository(files)
        git_run(configured, "tag", "v1.0.0")
        result, text = output([configured])
        @test !result.failed
        @test length(result.results) == length(CHECK_IDS)
        @test count(r -> r.status == :waived, result.results) == 1
        @test occursin("19 checks: 18 ok, 0 failed, 1 waived, 0 notes", text)

        script = joinpath(TOOL_DIR, "launch-check.jl")
        # ignorestatus wraps the command, not the pipeline: Julia 1.12 has no method for
        # the latter
        function status(args)
            command = ignorestatus(`$(Base.julia_cmd()) --startup-file=no $script $args`)
            return run(pipeline(command; stdout = devnull, stderr = devnull)).exitcode
        end
        @test status([root, "--only", "license"]) == 0
        @test status([root, "--only", "badges"]) == 1
        @test status([root, "--colour"]) == 2
        @test status(["badges", root, "--repository", "no-slug"]) == 2
        # a failure of the tool is no verdict on the repository
        nogit = mktempdir()
        command = `$(Base.julia_cmd()) --startup-file=no $script $root --only license`
        without_git = ignorestatus(addenv(command, "PATH" => nogit))
        @test run(pipeline(without_git; stdout = devnull, stderr = devnull)).exitcode == 3
        # --verbose prints the generated row after the summary
        _, verbose = output([root, "--only", "license", "--verbose"])
        @test occursin("[![CI](", verbose)
    end

    @testset "review of the first round" begin
        # compat entries are judged by the parser of Pkg
        project(entry) = fixture(
            "Project.toml" =>
                "[deps]\nA = \"00000000-0000-0000-0000-00000000000a\"\n" *
                "[compat]\nA = \"$entry\"\njulia = \"1.10\"\n",
        )
        for entry in ("≥ 1.2", "≥1.2, 2", ">= 0.3", ">= 2000000000")
            @test occursin("no upper bound", detail("compat", project(entry)))
        end
        for entry in ("<= 2", "1.x", "latest", "<0", "5000000000")
            @test occursin(
                "is not a compat entry Pkg accepts",
                detail("compat", project(entry)),
            )
        end
        for entry in ("0", "^0.2", "< 5", "1 - 2", "~1.2.3", "=1.2.3", "0.4, 0.5")
            @test passes("compat", project(entry))
        end
        # a project that lists a package of this repository, developed by path
        docs(uuid) =
            "[deps]\nDocumenter = \"e30172f5-a6a5-5a46-863b-614d45cd2de4\"\n" *
            "Pkg = \"$uuid\"\n[compat]\nDocumenter = \"1\"\njulia = \"1.10\"\n"
        own = "00000000-0000-0000-0000-000000000001"
        @test passes("compat", fixture("docs/Project.toml" => docs(own)))
        foreign = "00000000-0000-0000-0000-00000000000f"
        @test occursin(
            "docs/Project.toml: Pkg has no [compat] entry",
            detail("compat", fixture("docs/Project.toml" => docs(foreign))),
        )

        # composite actions of the repository are read like workflows
        action(uses) =
            ".github/actions/setup/action.yml" => "name: Setup\nruns:\n  using: composite\n  steps:\n    - uses: $uses\n"
        local_step = workflow(
            "actions/checkout@$SHA # v7.0.1" => "./.github/actions/setup";
            count = 1,
        )
        @test occursin(
            ".github/actions/setup/action.yml:5: actions/cache@v4 is not pinned by a commit SHA",
            detail("workflow-pins", fixture(local_step, action("actions/cache@v4"))),
        )
        @test passes(
            "workflow-pins",
            fixture(local_step, action("actions/cache@$SHA # v4.2.0")),
        )
        @test occursin(
            "has no release comment",
            detail("workflow-pins", fixture(local_step, action("actions/cache@$SHA"))),
        )
        @test occursin(
            "action.yml: not valid YAML",
            detail(
                "workflow-pins",
                fixture(".github/actions/setup/action.yml" => "runs: [\n"),
            ),
        )

        # a pinned and commented value in other YAML forms
        line = "      - uses: actions/checkout@$SHA # v7.0.1"
        forms(text) = fixture(workflow(line => text))
        @test count(line, CI_WORKFLOW) == 2
        # an anchor on the first step, its alias on the second
        anchored =
            replace(CI_WORKFLOW, line => replace(line, "uses: " => "uses: &co "); count = 1)
        anchored = replace(anchored, line => "      - uses: *co")
        @test count("actions/checkout@", anchored) == 1
        @test passes("workflow-pins", fixture(".github/workflows/CI.yml" => anchored))
        @test passes(
            "workflow-pins",
            forms("      - {uses: actions/checkout@$SHA} # v7.0.1"),
        )
        @test passes(
            "workflow-pins",
            forms("      - \"uses\": actions/checkout@$SHA # v7.0.1"),
        )
        bare = detail("workflow-pins", forms("      - {uses: actions/checkout@$SHA}"))
        @test occursin("has no release comment", bare) && !occursin("CI.yml:0:", bare)
        # an owner path of several components
        longer = forms("      - {uses: org/actions/checkout@$SHA} # v1.0.0")
        @test passes("workflow-pins", longer)

        # versions outside the matrix list
        versions(text) = fixture(workflow("version: ['min', '1']" => text))
        included = "version: ['min', '1']\n        include:\n          - version: '1.10'\n            os: windows-latest"
        @test occursin(
            "job 'test': version '1.10' is pinned",
            detail("ci-matrix", versions(included)),
        )
        @test passes("ci-matrix", versions(replace(included, "'1.10'" => "'pre'")))
        @test occursin(
            "is a number",
            detail("ci-matrix", versions(replace(included, "'1.10'" => "1.10"))),
        )
        literal(text) =
            fixture(workflow("version: \${{ matrix.version }}" => "version: $text"))
        @test passes("ci-matrix", fixture())
        @test passes("ci-matrix", literal("'1'"))
        @test occursin(
            "job 'test': version '1.12' is pinned",
            detail("ci-matrix", literal("'1.12'")),
        )
        @test occursin("is a number", detail("ci-matrix", literal("1.12")))

        # Markdown: fences close as in CommonMark, comments hide their lines
        citing(text) = check("cite-section", fixture("README.md" => text)).status
        entry = "```bibtex\n@software{x,}\n```\n"
        @test citing("# T\n\n## How to cite\n\n$entry") == :ok
        @test citing("# T\n\n````markdown\n```\n## How to cite\n$entry````\n") == :fail
        @test citing("# T\n\n~~~\n```\n## How to cite\n$entry~~~\n") == :fail
        @test citing(
            "# T\n\n```julia\nx = 1\n```\n\n## How to cite\n\n````bibtex\n@software{x,}\n````\n",
        ) == :ok
        @test citing("# T\n\n<!--\n## How to cite\n\n$entry-->\n") == :fail
        @test citing("# T\n\n<!-- note -->\n\n## How to cite\n\n$entry") == :ok
        @test citing("# T\n\n## Citations\n\n$entry") == :ok
        @test citing("# T\n\n## Citing and cited works\n\n$entry") == :ok
        @test citing("# T\n\n## Excitation spectra\n\n$entry") == :fail
        tree = "```\nPkg/\n├── src/\n└── test/\n```\n"
        @test passes(
            "readme-tree",
            fixture("README.md" => "# T\n\n<!--\n```\nnot a tree\n```\n-->\n\n$tree"),
        )
        row = BADGE_ROW[1:2]
        @test markdown.(
            readme_badges(
                "Pkg.jl\n======\n\n$(join(row, "\n"))\n\n```bash\n# install\n```\n",
            ),
        ) == row
        @test markdown.(
            readme_badges("# Pkg.jl\n\n<!-- badges -->\n$(join(row, "\n"))\n"),
        ) == row
        @test markdown.(
            readme_badges("```bash\n# not the title\n```\n\n# Pkg.jl\n\n$(row[1])\n"),
        ) == row[1:1]
        @test isempty(readme_badges("```\n# only in code\n$(row[1])\n```\n"))

        # a DOI with parentheses gives a badge that the README reader takes back
        cff(doi) = fixture(
            "CITATION.cff" => replace(CITATION, "10.5281/zenodo.1234567" => doi),
            "README.md" => readme(),
        )
        papers(repo) = filter(
            b -> b.kind in ("doi", "joss"),
            expected_badges(repo, SETTINGS, PLATFORM),
        )
        sici = only(
            papers(
                cff("\"10.1002/(SICI)1097-0142(19960101)77:1<1::AID-CNCR1>3.0.CO;2-Z\""),
            ),
        )
        @test !occursin('(', sici.image * sici.link) &&
              !occursin(')', sici.image * sici.link)
        @test startswith(sici.link, "https://doi.org/10.1002/%28SICI%291097")
        @test only(readme_badges("# T\n\n$(markdown(sici))\n")).link == sici.link
        joss = only(papers(cff("10.21105/joss.01234")))
        @test markdown(joss) ==
              "[![JOSS](https://joss.theoj.org/papers/10.21105/joss.01234/status.svg)](https://doi.org/10.21105/joss.01234)"

        # the placeholders of a licence template are no holder
        apache = "Copyright [yyyy] [name of copyright owner]\n"
        @test occursin(
            "LICENSE:1: the holder line is the unedited template",
            detail("license", fixture("LICENSE" => apache)),
        )
        @test fails(
            "license",
            fixture("LICENSE" => "Copyright (c) <year> <copyright holders>\n"),
        )
        @test passes(
            "license",
            fixture("LICENSE" => "Copyright (c) 2026 Jane Doe [CERN]\n"),
        )

        # where a failed child check sends the reader
        files = conforming_files()
        files["docs/setup.md"] = "The run log is in `$(join(["..", "..", "notes", "x.md"], "/"))`.\n"
        dirty = read_repository(git_repository(files))
        @test occursin(
            "workspace-audit $(dirty.root) --self-contained",
            detail("self-contained", dirty),
        )

        # a configuration that cannot be read is an invalid argument
        if !Sys.iswindows()
            config = joinpath(mktempdir(), "config.toml")
            write(config, "[readme]\n")
            chmod(config, 0o000)
            # the superuser reads the file whatever its mode
            isreadable = try
                read(config, String)
                true
            catch err
                err isa SystemError || rethrow()
                false
            end
            isreadable || @test_throws ArgumentError load_settings(config)
        end
    end

    @testset "matrices, compat, Markdown, tracked files, YAML and badges" begin
        sha = "3d3c42e5aac5ba805825da76410c181273ba90b1"
        ci_text(matrix) = """
        name: CI
        on: push
        permissions:
          contents: read
        concurrency:
          group: ci-\${{ github.ref }}
          cancel-in-progress: true
        jobs:
          test:
            runs-on: ubuntu-latest
            strategy:
              matrix:
        $matrix
            steps:
              - uses: actions/checkout@$sha # v7.0.1
        """

        # expanded matrices
        matrix(m) = fixture(".github/workflows/CI.yml" => ci_text(m))
        @test passes(
            "ci-matrix",
            matrix(
                "        include:\n          - version: 'min'\n          - version: '1'",
            ),
        )
        @test occursin(
            "no matrix holds all of: min, 1",
            detail(
                "ci-matrix",
                matrix(
                    "        version: ['min', '1']\n        os: [ubuntu-latest]\n" *
                    "        exclude:\n          - version: 'min'",
                ),
            ),
        )
        @test fails(
            "ci-matrix",
            matrix(
                "        version: ['min', '1']\n        os: [ubuntu-latest]\n" *
                "        exclude:\n          - version: 'min'",
            ),
        )
        @test passes(
            "ci-matrix",
            matrix(
                "        version: ['min', '1']\n" *
                "        os: [ubuntu-latest, macos-latest]\n" *
                "        exclude:\n          - version: 'min'\n            os: macos-latest",
            ),
        )
        @test passes(
            "ci-matrix",
            matrix("        version: ['1']\n        include:\n          - version: 'min'"),
        )
        # an include entry joins every combination whose original values it keeps; a
        # later one overwrites what an earlier one added, so only '1' runs here
        @test occursin(
            "no matrix holds all of: min, 1",
            detail(
                "ci-matrix",
                matrix(
                    "        os: [ubuntu-latest]\n        include:\n" *
                    "          - version: 'min'\n          - version: '1'",
                ),
            ),
        )
        @test passes(
            "ci-matrix",
            matrix(
                "        os: [ubuntu-latest, macos-latest]\n        include:\n" *
                "          - os: ubuntu-latest\n            version: 'min'\n" *
                "          - os: macos-latest\n            version: '1'",
            ),
        )
        # a later entry does not merge into a combination an earlier entry created
        @test passes(
            "ci-matrix",
            matrix(
                "        include:\n          - version: 'min'\n" *
                "          - version: '1'\n            os: ubuntu-latest",
            ),
        )
        # an excluded combination comes back through include
        @test passes(
            "ci-matrix",
            matrix(
                "        version: ['min', '1']\n        exclude:\n          - version: 'min'\n" *
                "        include:\n          - version: 'min'",
            ),
        )
        # an entry of several keys whose original value matches no combination
        @test passes(
            "ci-matrix",
            matrix(
                "        version: ['min']\n        os: [ubuntu-latest]\n        include:\n" *
                "          - version: '1'\n            os: windows-latest",
            ),
        )

        # compat of sibling packages and of environments
        sub = """
            name = "Sub"
            uuid = "00000000-0000-0000-0000-000000000002"
            version = "0.1.0"

            [compat]
            julia = "1.10"
            """
        root_with_sub = replace(
            conforming_files()["Project.toml"],
            "[deps]\n" => "[deps]\nSub = \"00000000-0000-0000-0000-000000000002\"\n";
            count = 1,
        )
        sibling = fixture("Sub/Project.toml" => sub, "Project.toml" => root_with_sub)
        @test fails("compat", sibling)
        @test occursin("Project.toml: Sub has no [compat] entry", detail("compat", sibling))
        environment = fixture(
            "docs/Project.toml" => "[deps]\nPkg = \"00000000-0000-0000-0000-000000000001\"\n\n[compat]\njulia = \"1.10\"\n",
        )
        @test passes("compat", environment)

        # uses values in other line forms
        head =
            "name: CI\non: push\npermissions:\n  contents: read\nconcurrency:\n" *
            "  group: ci-\${{ github.ref }}\n  cancel-in-progress: true\n"
        two_jobs(step) = fixture(
            ".github/workflows/CI.yml" =>
                head *
                "jobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n" *
                "      - uses: actions/checkout@$sha # v7.0.1\n" *
                "  b:\n    runs-on: ubuntu-latest\n    steps:\n$step\n",
        )
        flow = two_jobs("      - {uses: actions/checkout@$sha}")
        @test fails("workflow-pins", flow)
        @test count("has no release comment", detail("workflow-pins", flow)) == 1
        @test passes("workflow-pins", two_jobs("      - run: echo actions/checkout@$sha"))
        further = two_jobs("      - {uses: actions/checkout@$sha, with: {fetch-depth: 0}}")
        @test count("has no release comment", detail("workflow-pins", further)) == 1
        @test !occursin("CI.yml:0:", detail("workflow-pins", further))
        commented = fixture(
            ".github/workflows/CI.yml" =>
                head *
                "jobs:\n  b:\n    runs-on: ubuntu-latest\n    steps:\n" *
                "      - {uses: actions/checkout@$sha, with: {fetch-depth: 0}} # v7.0.1\n",
        )
        @test passes("workflow-pins", commented)
        # a '#' inside a quoted value of a later key opens no comment
        quoted = fixture(
            ".github/workflows/CI.yml" =>
                head *
                "jobs:\n  b:\n    runs-on: ubuntu-latest\n    steps:\n" *
                "      - {uses: actions/checkout@$sha, with: {args: \"x #y\"}} # v7.0.1\n",
        )
        @test passes("workflow-pins", quoted)
        # what stands behind the last token of a line, by the rules of YAML: a `#` after a
        # blank, outside every scalar. A quote inside a plain scalar opens nothing
        behind(line) = get(line_comments("- a: 1\n- {uses: x$line\n"), 2, nothing)
        @test behind(", with: {args: 'a #b'}} # v1 ") == "v1"
        @test behind("}") === nothing
        @test behind(", with: {args: \"x \\\" #y\"}} # v1") == "v1"
        @test behind(", with: {args: \"x \\\\\"}} # v1") == "v1"
        @test behind(", with: {msg: it's ok}} # v7.0.1") == "v7.0.1"
        @test behind(", with: {msg: 'it''s #x'}} # v2") == "v2"
        @test behind(", name: step 'one} # v3") == "v3"
        @test behind(", with: {a: x \"y, b: \" # v4\"}}") === nothing
        @test behind(", with: {a: \"one # v5\n   two\"}}") === nothing
        @test behind("#y}") === nothing
        @test line_comments("# v1\na: 1 #v2\r\nb: 2   # v3 # v4\n") ==
              Dict(2 => "v2", 3 => "v3 # v4")
        # a value given as an alias counts at its anchor, where the commit stands
        aliased(at_anchor, at_alias) = uses_occurrences(
            "jobs:\n  j:\n    env:\n      R: &c a/b@$sha$at_anchor\n    steps:\n      - uses: *c$at_alias\n",
        )
        @test only(aliased(" # v4.0.0", "")) ==
              (; value = "a/b@$sha", line = 4, comment = "v4.0.0")
        @test only(aliased("", " # v4.0.0")).comment === nothing
        # a block scalar without a text stands on the line of its key
        empty_block = "jobs:\n  j:\n    steps:\n      - uses: |\n\n      - run: ok"
        @test only(uses_occurrences(empty_block)).line == 4

        # Markdown headings and list fences
        bib = "```bibtex\n@software{pkg,\n  title = {Pkg}\n}\n```\n"
        cite(text) = check("cite-section", fixture("README.md" => text))
        @test cite("# Pkg\n\nHow to cite\n-----------\n\n$bib").status == :ok
        @test cite("# Pkg\n\nCitation\n========\n\n$bib").status == :ok
        @test cite("# Pkg\n\n  ## How to cite\n\n$bib").status == :ok
        @test cite("# Pkg\n\n## How to cite ##\n\n$bib").status == :ok
        listed =
            "1.  Cite the software:\n\n    ```bibtex\n    @software{pkg,\n" *
            "      title = {Pkg}\n    }\n    ```\n"
        @test cite("# Pkg\n\n## How to cite\n\n$listed").status == :ok
        @test cite("# Pkg\n\nHow to cite\n-----------\n\nUsage\n-----\n\n$bib").status ==
              :fail
        @test isempty(
            code_blocks(text_lines("# Pkg\n\nText.\n\n    ```julia\n    x = 1\n    ```\n")),
        )
        @test length(code_blocks(text_lines("- item\n\n  ```julia\n  x = 1\n  ```\n"))) == 1
        # CommonMark: a fence two spaces into the content of a list item, indented code
        # after a heading or a thematic break, the fence of the outer of two nested items,
        # a code span of three backticks
        fences(text) = [(b.open, b.close) for b in code_blocks(text_lines(text))]
        @test fences("- item\n\n    ```julia\n    x = 1\n    ```\n") == [(3, 5)]
        @test isempty(fences("- item\n## Usage\n\n    ```julia\n    x = 1\n    ```\n"))
        @test isempty(fences("- - -\n\n    ```julia\n    x = 1\n    ```\n"))
        @test fences("1.  outer\n    - inner\n\n    ```bibtex\n    @misc{a,}\n    ```\n") ==
              [(4, 6)]
        @test isempty(fences("``` ``x`` ```\n\n## After\n"))
        @test fences("- ```julia\n  x = 1\n  ```\n") == [(1, 3)]
        # a fence closes only as CommonMark closes it
        blocks(text) = [(b.open, b.close, b.content) for b in code_blocks(text_lines(text))]
        @test blocks("```markdown\n    ```\n") == [(1, 0, [2])]
        @test blocks("```\nx\n") == [(1, 0, [2])]
        @test blocks("```\nx\n```\n") == [(1, 3, [2])]
        # indented code holds no heading and is hidden
        indented = markdown_document(text_lines("# A\n\n    # not a heading\n"))
        @test length(indented.headings) == 1 && indented.hidden[3]
        # only the document's own headings: none inside a quote
        @test length(readme_badges("> # Motto\n\n# Pkg.jl\n\n" * BADGE_ROW[2] * "\n")) == 1
        @test cite("# Pkg.jl\n\n## How to cite\n\n> ## Note\n\n$bib").status == :ok
        # a code block between the title and the row ends the search for the row
        tree_first = "# Pkg.jl\n\n```\nPkg.jl/\n├── src/\n```\n\n" * BADGE_ROW[2] * "\n"
        @test isempty(readme_badges(tree_first))
        # an HTML comment inside an HTML block hides its badges
        folded =
            "# Pkg.jl\n\n" *
            BADGE_ROW[1] *
            "\n\n<details>\n<summary>x</summary>\n<!--\n" *
            BADGE_ROW[2] *
            "\n-->\n</details>\n"
        @test isempty(last(badge_row(folded)))
        # an indented code line under the title is no badge row
        @test isempty(readme_badges("# Pkg.jl\n\n    " * BADGE_ROW[2] * "\n"))
        # a comment in a list item hides its badges
        listed_comment =
            "# Pkg.jl\n\n" * BADGE_ROW[1] * "\n\n- <!--\n  " * BADGE_ROW[2] * "\n  -->\n"
        @test isempty(last(badge_row(listed_comment)))
        # no setext heading under a quote, an HTML block, a list item, a thematic break or
        # a link reference; a setext heading of two lines
        headings(text) = [
            (h.line, h.last, h.level, h.text) for
            h in markdown_document(text_lines(text)).headings
        ]
        for text in (
            "> Note.\n---\n",
            "</details>\n---\n",
            "- a\n  b\n---\n",
            "***\n---\n",
            "[r]: https://example.org\n---\n",
        )
            @test isempty(headings(text))
        end
        @test headings("How to cite\nPkg.jl\n------\n") == [(1, 3, 2, "How to cite Pkg.jl")]
        @test headings("## How to cite ##\n") == [(1, 1, 2, "How to cite")]
        @test cite("# Pkg\n\n## How to cite\n\n> Note.\n---\n\n$bib").status == :ok
        @test cite("# Pkg\n\nHow to cite\nPkg.jl\n------\n\n$bib").status == :ok
        # the title: an indented ATX heading, a setext heading; a list item is none
        @test length(readme_badges("  # Pkg\n\n" * BADGE_ROW[2] * "\n")) == 1
        @test length(readme_badges("Pkg\n===\n\n" * BADGE_ROW[2] * "\n")) == 1
        @test length(readme_badges("- x\n===\n\n" * BADGE_ROW[2] * "\n")) == 0

        # byte-order mark
        @test text_lines("\ufeffa\nb") == ["a", "b"]
        @test length(readme_badges("\ufeff# Pkg\n\n" * BADGE_ROW[2] * "\n")) == 1

        # tracked links and deletions
        root = git_repository()
        outside = joinpath(mktempdir(), "LICENSE")
        write(outside, "MIT License\n\nCopyright (c) 2026 Someone Else\n")
        rm(joinpath(root, "LICENSE"))
        symlink(outside, joinpath(root, "LICENSE"))
        git_run(root, "add", "-A")
        git_run(root, "commit", "-m", "chore: link")
        linked = read_repository(root)
        @test !("LICENSE" in linked.tracked)
        @test read_tracked(linked, "LICENSE") === nothing
        @test fails("license", linked)
        # a linked formatter configuration, and a file reached through a linked directory
        elsewhere = mkpath(joinpath(mktempdir(), "docs"))
        write(joinpath(elsewhere, "make.jl"), "using Documenter\n")
        write(joinpath(dirname(outside), "format.toml"), "style = \"blue\"\n")
        rm(joinpath(root, ".JuliaFormatter.toml"))
        symlink(
            joinpath(dirname(outside), "format.toml"),
            joinpath(root, ".JuliaFormatter.toml"),
        )
        git_run(root, "add", "-A")
        git_run(root, "commit", "-m", "chore: link the formatter configuration")
        rm(joinpath(root, "docs"); recursive = true)
        symlink(elsewhere, joinpath(root, "docs"))
        relinked = read_repository(root)
        @test !(".JuliaFormatter.toml" in relinked.tracked)
        @test fails("format", relinked)
        @test !("docs/make.jl" in relinked.tracked)
        @test fails("docs", relinked)
        # a directory linked inside the repository, and a directory in place of a file
        inner = git_repository()
        mkpath(joinpath(inner, "real_docs"))
        write(joinpath(inner, "real_docs", "make.jl"), "using Documenter\n")
        rm(joinpath(inner, "docs"); recursive = true)
        symlink(joinpath(inner, "real_docs"), joinpath(inner, "docs"))
        rm(joinpath(inner, "CHANGELOG.md"))
        mkdir(joinpath(inner, "CHANGELOG.md"))
        # a link two levels down: test/sub is a link, test/sub/data.toml is tracked
        mkpath(joinpath(inner, "test", "sub"))
        write(joinpath(inner, "test", "sub", "data.toml"), "x = 1\n")
        git_run(inner, "add", "-A")
        git_run(inner, "commit", "-m", "test: data")
        mkpath(joinpath(inner, "elsewhere"))
        write(joinpath(inner, "elsewhere", "data.toml"), "x = 1\n")
        rm(joinpath(inner, "test", "sub"); recursive = true)
        symlink(joinpath(inner, "elsewhere"), joinpath(inner, "test", "sub"))
        inside = read_repository(inner)
        @test !("test/sub/data.toml" in inside.tracked) &&
              "test/Project.toml" in inside.tracked
        @test !("docs/make.jl" in inside.tracked) && fails("docs", inside)
        @test !("CHANGELOG.md" in inside.tracked) && fails("changelog", inside)
        # a file that became a link after the repository was read is not read either
        later = read_repository(git_repository())
        rm(joinpath(later.root, "LICENSE"))
        symlink(outside, joinpath(later.root, "LICENSE"))
        @test "LICENSE" in later.tracked && read_tracked(later, "LICENSE") === nothing
        rm(joinpath(root, "CHANGELOG.md"))
        deleted = read_repository(root)
        @test !("CHANGELOG.md" in deleted.tracked)
        @test fails("changelog", deleted)

        # strict YAML
        @test load_yaml("a: 1\n") == (true, Dict{Any, Any}("a" => 1))
        @test load_yaml("") == (true, nothing)
        @test load_yaml("a: 1\n---\nb: 2\n") == (false, nothing)
        @test load_yaml("a: 1\na: 2\n") == (false, nothing)
        @test load_yaml("jobs:\n  x:\n    a: 1\n  x:\n    b: 2\n") == (false, nothing)
        # a merge key that overrides a merged key counts as a repeated key (documented)
        @test first(load_yaml("b: &b\n  a: 1\nd:\n  <<: *b\n  a: 2\n")) == false
        # YAML.jl logs a repeated key; the refusal is the verdict, without a log line
        @test (@test_logs load_yaml("a: 1\na: 2\n")) == (false, nothing)
        doubled = replace(
            CI_WORKFLOW,
            "permissions:\n" => "permissions: write-all\npermissions:\n";
            count = 1,
        )
        @test occursin(
            "not valid YAML",
            detail("workflow-permissions", fixture(".github/workflows/CI.yml" => doubled)),
        )

        # percent-encoded badges
        @test shields_escape("Linux x86_64") == "Linux%20x86__64"
        @test shields_escape("CUDA (sm_80)") == "CUDA%20%28sm__80%29"
        @test shields_escape("a-b/c") == "a--b%2Fc"
        @test path_escape("main") == "main"
        @test path_escape("release/1.x") == "release/1.x"
        @test path_escape("release#1") == "release%231"
        @test path_escape("dev&test") == "dev%26test"
        for (platform, branch) in [
            ("CUDA (sm_80)", "main"),
            ("GPU: 50% & more?", "main"),
            ("Linux x86_64", "release#1"),
            ("Linux x86_64", "dev&test"),
            ("Linux x86_64", "release/1.x"),
        ]
            repo = fixture(; branch)
            options = RepositoryOptions("", platform, "", "", "", Dict{String, String}())
            generated = expected_badges(repo, SETTINGS, options)
            parsed = readme_badges("# Pkg\n\n" * join(markdown.(generated), "\n") * "\n")
            @test [(b.image, b.link) for b in parsed] == [(b.image, b.link) for b in generated]
            @test all(b -> !occursin('#', b.image), generated)
            @test all(b -> b.kind == "platform" || !occursin('#', b.link), generated)
        end
        # the URLs themselves, percent-encoded by hand
        odd = expected_badges(
            fixture(; branch = "dev&test"),
            SETTINGS,
            RepositoryOptions("", "GPU: 50% & more?", "", "", "", Dict{String, String}()),
        )
        image(kind) = only(filter(b -> b.kind == kind, odd)).image
        @test image("platform") ==
              "https://img.shields.io/badge/platform-GPU%3A%2050%25%20%26%20more%3F-lightgrey"
        @test image("ci") ==
              "https://github.com/user/Pkg.jl/actions/workflows/CI.yml/badge.svg?branch=dev%26test"
        @test only(filter(b -> b.kind == "ci", odd)).link ==
              "https://github.com/user/Pkg.jl/actions/workflows/CI.yml?query=branch%3Adev%26test"
        @test image("coverage") ==
              "https://codecov.io/gh/user/Pkg.jl/branch/dev%26test/graph/badge.svg"
        julia_image = only(
            filter(
                b -> b.kind == "julia",
                expected_badges(fixture(; branch = "release#1"), SETTINGS, PLATFORM),
            ),
        ).image
        @test julia_image ==
              "https://img.shields.io/badge/dynamic/toml?url=https%3A%2F%2Fraw.githubusercontent.com" *
              "%2Fuser%2FPkg.jl%2Frelease%25231%2FProject.toml&query=%24.compat.julia&label=julia" *
              "&logo=julia&color=9558b2"
        hashed = fixture(
            "CITATION.cff" =>
                replace(CITATION, "10.5281/zenodo.1234567" => "10.1000/x#1"),
        )
        doi =
            only(filter(b -> b.kind == "doi", expected_badges(hashed, SETTINGS, PLATFORM)))
        @test doi.link == "https://doi.org/10.1000/x%231"
        joss = fixture(
            "CITATION.cff" =>
                replace(CITATION, "10.5281/zenodo.1234567" => "10.21105/joss.01234#x"),
        )
        joss_badge =
            only(filter(b -> b.kind == "joss", expected_badges(joss, SETTINGS, PLATFORM)))
        @test joss_badge.image ==
              "https://joss.theoj.org/papers/10.21105/joss.01234%23x/status.svg"
        nightly = fixture(
            ".github/workflows/Nightly.yml" => "name: Tests [nightly]\non: push\njobs: {}\n",
        )
        row = expected_badges(nightly, SETTINGS, PLATFORM)
        @test only(filter(b -> b.kind == "workflow", row)).alt == "Tests nightly"

        # origin/HEAD and the precedence of the options
        trunk = git_repository()
        git_run(trunk, "update-ref", "refs/remotes/origin/trunk", "HEAD")
        git_run(
            trunk,
            "symbolic-ref",
            "refs/remotes/origin/HEAD",
            "refs/remotes/origin/trunk",
        )
        @test read_repository(trunk).branch == "trunk"
        badge_text(args) = (io = IOBuffer(); main(args; io); String(take!(io)))
        @test occursin("branch=trunk", badge_text(["badges", trunk]))
        write(
            joinpath(trunk, ".launch-check.toml"),
            "branch = \"dev\"\nrepository = \"org/File\"\n",
        )
        git_run(trunk, "add", "-A")
        git_run(trunk, "commit", "-m", "chore: options")
        from_file = badge_text(["badges", trunk])
        @test occursin("branch=dev", from_file)
        @test occursin("github.com/org/File/", from_file)
        from_cli =
            badge_text(["badges", trunk, "--branch", "cli", "--repository", "org/Cli"])
        @test occursin("branch=cli", from_cli)
        @test occursin("github.com/org/Cli/", from_cli)
        @test !occursin("branch=dev", from_cli)
    end

    @testset "review of 2026-12-10" begin
        head = "name: CI\non: push\npermissions:\n  contents: read\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n"
        ci(text) = fixture(".github/workflows/CI.yml" => text)
        pins(text) = detail("workflow-pins", ci(text))
        use = "actions/checkout@$SHA"
        other = "julia-actions/setup-julia@" * "ab"^20

        # lines of a text: a lone carriage return ends one, as in YAML and CommonMark
        @test text_lines("a\rb") == ["a", "b"]
        @test text_lines("a\r\nb\r\n") == ["a", "b"]
        @test text_lines("a\n\n") == ["a", ""]
        @test text_lines("") == [""]
        @test text_lines("\ufeffa\r") == ["a"]
        # lines as YAML counts them for its marks; a digit is no line break
        @test yaml_lines("a\u2028b\u0085c\rd\r\ne\n") == ["a", "b", "c", "d", "e", ""]
        @test yaml_lines("\ufeffx2028y85z2029") == ["x2028y85z2029"]

        # every use of an action, where it ends, with the comment that follows it there
        found(text; kw...) =
            [(o.value, o.line, o.comment) for o in uses_occurrences(text; kw...)]
        @test found(head * "      - uses: $use # v4.2.0\n") == [(use, 9, "v4.2.0")]
        @test found(head * "      - {uses: $use, with: {x: 1}} # v3\n") == [(use, 9, "v3")]
        @test found(head * "      - {name: \"é→ü\", \"uses\": '$use'} # v1\n") ==
              [(use, 9, "v1")]
        @test found("\ufeff" * head * "      - uses: \"$use\"  #v2\n") == [(use, 9, "v2")]
        # an alias is the use of its anchor
        @test found(head * "      - uses: &x $use # v5\n      - uses: *x\n") ==
              [(use, 9, "v5")]
        # the value on the line after its key, also after an anchor or a tag left there
        @test found(head * "      - uses:\n          $use\n") == [(use, 10, nothing)]
        @test found(head * "      - uses:\n          $use # v7\n") == [(use, 10, "v7")]
        @test found(head * "      - uses: &a\n          $use # v4\n") == [(use, 10, "v4")]
        @test found(head * "      - uses: !!str\n          $use # v4\n") ==
              [(use, 10, "v4")]
        # text that reads like a use is none
        named = head * "      - name: \"uses: $use # v4\"\n        uses:\n          $use\n"
        @test found(named) == [(use, 11, nothing)]
        script = head * "      - run: |\n          uses: $use # v4\n      - uses: $use\n"
        @test found(script) == [(use, 11, nothing)]
        # one comment serves the last value of its line
        inline = "jobs:\n  a:\n    steps: [{uses: $use}, {uses: $other}] # v2\n"
        @test found(inline) == [(use, 3, nothing), (other, 3, "v2")]
        # a block scalar has no comment, whatever stands on the line after it
        folded = head * "      - uses: >-\n          $use\n      - run: x # v9\n"
        @test found(folded) == [(use, 10, nothing)]
        # a block scalar that ends the text without a line end is on its last line
        @test found(
            head * "      - uses: >\n          actions/checkout@\n          $SHA",
        ) == [("actions/checkout@ $SHA", 11, nothing)]
        # reported on its last line with text, whatever blank lines follow
        @test found(head * "      - uses: |\n          $use\n\n\n") ==
              [(use * "\n", 10, nothing)]
        # line ends of a carriage return alone
        alone = replace(head * "      - uses: $use\n      - run: echo # v4\n", "\n" => "\r")
        @test found(alone) == [(use, 9, nothing)]
        # a reusable workflow, a composite action
        reused = "org/repo/.github/workflows/w.yml@$SHA"
        @test found("jobs:\n  b:\n    uses: $reused # v1\n") == [(reused, 3, "v1")]
        action = "runs:\n  using: composite\n  steps:\n    - uses: $use # v1\n"
        @test found(action; action = true) == [(use, 4, "v1")]
        @test isempty(found(action))
        @test isempty(found(head * "      - run: x\n"))

        # the check: only the use without a comment is reported, on its own line
        second = "  b:\n    runs-on: ubuntu-latest\n    steps:\n      - uses:\n          $use\n"
        @test pins(head * "      - uses: $use # v4.2.0\n" * second) ==
              ".github/workflows/CI.yml:14: $use has no release comment"
        @test pins(named) == ".github/workflows/CI.yml:11: $use has no release comment"
        @test pins("name: CI\non: push\npermissions:\n  contents: read\n" * inline) ==
              ".github/workflows/CI.yml:7: $use has no release comment"
        @test pins(alone) == ".github/workflows/CI.yml:9: $use has no release comment"
        digest = "docker://alpine@sha256:" * "0"^64
        @test pins(head * "      - uses: $digest\n") == ""
        @test pins(head * "      - uses: |\n          $digest\n") ==
              ".github/workflows/CI.yml:10: $digest is not pinned by a digest"
        # a value YAML accepts and no pattern could hold: a finding, not a failure
        @test occursin(
            "is not pinned by a commit SHA",
            pins(head * "      - uses: \"actions/checkout@\\uD800\"\n"),
        )
        # a final newline is part of a value
        @test pin_finding("a/b@" * "0"^40 * "\n", "v1") == "is not pinned by a commit SHA"
        @test pin_finding(digest * "\n", nothing) == "is not pinned by a digest"
        @test pin_finding("a/b@" * "0"^40, "v1") === nothing
        @test !occursin(SLUG, "u/r\n") && occursin(SLUG, "u/r")
        @test !occursin(RELEASE_TAG, "v1.2.3\n") && occursin(RELEASE_TAG, "v1.2.3")

        # anchors and aliases are accepted in a workflow, a merge key is not
        aliased = head * "      - uses: $use # v1\n  b:\n    runs-on: x\n    steps: *s\n"
        aliased =
            replace(aliased, "    steps:\n      - uses" => "    steps: &s\n      - uses")
        @test pins(aliased) == ""
        merged = "name: CI\non: push\npermissions:\n  contents: read\njobs:\n  a: &job\n    runs-on: x\n    steps:\n      - uses: $use # v1\n  b:\n    <<: *job\n"
        @test first(load_yaml(merged))
        @test merge_key(merged) && !merge_key(aliased)
        refused = ".github/workflows/CI.yml: holds a merge key (<<), which GitHub does not accept in a workflow"
        for id in ("workflow-pins", "workflow-permissions", "workflow-concurrency")
            @test detail(id, ci(merged)) == refused
        end
        @test occursin(refused, detail("ci-matrix", ci(merged)))
        # a merge key that overrides what it merges, its common use, reads as a key twice
        @test !first(load_yaml(merged * "    runs-on: y\n"))
        @test detail("workflow-pins", ci(merged * "    runs-on: y\n")) == refused
        @test detail("workflow-pins", ci("jobs: [1, 2\n")) ==
              ".github/workflows/CI.yml: not valid YAML"
        composite = fixture(
            "action.yml" => "runs:\n  using: composite\n  steps:\n    - &s\n      uses: $use # v1\n    - <<: *s\n",
        )
        @test occursin(
            "action.yml: holds a merge key (<<), which GitHub does not accept",
            detail("workflow-pins", composite),
        )

        # the error of a repeated key is YAML.jl's own
        @test load_yaml("a: 1\na: 2\n") == (false, nothing)
        @test !(ArgumentError <: YAML_ERRORS)

        # cancel-in-progress: constants that never cancel
        cancelling(flag) = cancels(Dict("group" => "g", "cancel-in-progress" => flag))
        for flag in ("false", "0", "null", "''", "!true", "! true", "(false)", "( 0 )")
            @test !cancelling("\${{ $flag }}")
        end
        # what is not one of these constants is not evaluated and counts as cancelling
        for flag in ("true", "github.event_name == 'pull_request'", "!false", "(a) || (b)")
            @test cancelling("\${{ $flag }}")
        end
        @test cancelling(true) && !cancelling(false) && !cancelling("true")

        # Markdown: a heading on a comment line is none; paragraphs of the document
        commented = "# Pkg\n\n- note\n  <!-- draft\n\n## How to cite\n\n```bibtex\n@software{pkg,\n  title = {Pkg}\n}\n```\n"
        document = markdown_document(text_lines(commented))
        @test [h.text for h in document.headings] == ["Pkg"]
        @test detail("cite-section", fixture("README.md" => commented)) ==
              "README.md: no heading on citing"
        @test markdown_document(text_lines("# T\n\na\nb\n\n- c\n\n> d\n\ne\n")).paragraphs ==
              [3:4, 10:10]
        # the badge row ends where CommonMark ends its paragraph
        B = "[![CI](https://x/badge.svg)](https://x)"
        strays(text) = last(badge_row(text))
        @test isempty(strays("# Pkg\n$B\n## Installation\n"))
        @test isempty(strays("# Pkg\n\n$B\n- item\n"))
        @test isempty(strays("# Pkg\n\n$B\n> quote\n"))
        @test isempty(strays("# Pkg\n\n$B\n```\ncode\n```\n"))
        @test strays("# Pkg\n\n$B\ntext\n") ==
              ["README.md:4: the paragraph of the badge row goes on past the row"]
        @test strays("# Pkg\n\n$B\n$B\n    indented\n") ==
              ["README.md:5: the paragraph of the badge row goes on past the row"]
        # under a line of hyphens the row is a heading
        @test strays("# Pkg\n\n$B\n---\n") ==
              ["README.md:3: the badge row is not a paragraph of its own"]
        # a target in angle brackets is not read with its brackets
        @test isempty(readme_badges("# T\n\n[![CI](<https://x/badge.svg>)](https://x)\n"))
        @test length(readme_badges("# T\n\n$B $B\n")) == 2

        # a matrix as GitHub expands it: entries are matched leaf by leaf, strings
        # without regard to case, values of unlike types as numbers
        matrix(body) = detail(
            "ci-matrix",
            ci(
                "name: CI\non: push\njobs:\n  test:\n    runs-on: x\n    strategy:\n      matrix:\n" *
                body *
                "    steps: []\n",
            ),
        )
        short = "no matrix holds all of: min, 1"
        both = "        version: ['min', '1']\n"
        @test matrix(both) == ""
        @test matrix(
            both *
            "        os: [macos-latest]\n        exclude: [{version: '1', os: macOS-latest}]\n",
        ) == short
        @test matrix(
            both *
            "        os: [macos-latest]\n        exclude: [{version: '1', os: ubuntu-latest}]\n",
        ) == ""
        @test matrix(
            both * "        os: [macos-latest]\n        exclude: [{Version: '1'}]\n",
        ) == short
        nested = both * "        platform: [{os: ubuntu-latest, arch: x64}]\n"
        @test matrix(
            nested * "        exclude: [{version: '1', platform: {os: ubuntu-latest}}]\n",
        ) == short
        @test matrix(
            nested * "        exclude: [{version: '1', platform: {os: windows-latest}}]\n",
        ) == ""
        @test matrix(
            nested *
            "        exclude: [{version: '1', platform: {os: ubuntu-latest, gpu: true}}]\n",
        ) == ""
        @test matrix(
            both *
            "        threads: [1]\n        exclude: [{version: '1', threads: '1'}]\n",
        ) == short
        @test matrix(
            both * "        threads: [1]\n        exclude: [{version: '1', threads: 2}]\n",
        ) == ""
        @test matrix(
            both *
            "        flags: [[a, b]]\n        exclude: [{version: min, flags: [A]}]\n",
        ) == short
        # an include entry that names the only combination is merged into it, and its
        # version takes the place of the one an earlier entry added
        @test matrix(
            "        os: [ubuntu-latest]\n        include: [{version: min}, {os: Ubuntu-Latest, version: '1'}]\n",
        ) == short
        @test matrix(
            "        os: [ubuntu-latest]\n        include: [{version: min}, {os: windows-latest, version: '1'}]\n",
        ) == ""
        # an expression inside other text stays one string, and the other values count
        @test matrix(both * "        os: [ubuntu-latest, 'windows-\${{ inputs.os }}']\n") ==
              ""
        # matrices GitHub rejects, and one too large to run
        none = "\nno Julia version matrix in any workflow"
        job = ".github/workflows/CI.yml: job 'test': "
        @test matrix(
            "        include: [{version: min}, {version: '1'}]\n        exclude: [{os: windows-latest}]\n",
        ) == job * "exclude key 'os' is no key of the matrix, which GitHub rejects" * none
        @test matrix(both * "        exclude: [{}]\n") ==
              job * "an exclude entry is empty, which GitHub rejects" * none
        @test matrix(both * "        include: [{}]\n") ==
              job * "an include entry is empty, which GitHub rejects" * none
        @test matrix(
            "        version: []\n        include: [{version: min}, {version: '1'}]\n",
        ) == job * "matrix key 'version' has no values, which GitHub rejects" * none
        @test matrix(
            "        version: ['min']\n        include: [{version: min, Version: '1', os: x}]\n",
        ) ==
              job *
              "an include entry holds a key twice, in different case, which GitHub rejects" *
              none
        # GitHub runs 256 jobs of a matrix at most, counted after exclude and include
        wide(n) = "        a: [" * join(1:n, ", ") * "]\n"
        @test matrix(both * wide(128)) == ""
        many =
            job *
            "the matrix generates 258 jobs, more than the 256 GitHub runs for a matrix"
        @test matrix(both * wide(129)) == many * none
        @test matrix(both * wide(129) * "        exclude: [{a: 129}]\n") == ""
        @test matrix(both * wide(128) * "        include: [{version: min, a: 0}]\n") ==
              job *
              "the matrix generates 257 jobs, more than the 256 GitHub runs for a matrix" *
              none
        # a product that is not built at all
        huge = join(["        k$i: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]\n" for i in 1:12])
        @test matrix(both * huge) ==
              job *
              "the matrix has 2000000000000 combinations before exclude, more than the 4096 that are expanded here; it is not judged" *
              none
        # what an expression stands for is known only when the workflow runs: a key, an
        # include or an exclude that is one as a whole
        later = "what GitHub runs is known only when the workflow runs, and the matrix is not judged"
        unknown(what) = job * "$what: $later" * none
        @test matrix(
            "        os: \${{ fromJSON('[\"ubuntu-latest\"]') }}\n" *
            both *
            "        exclude: [{os: ubuntu-latest, version: 'min'}]\n",
        ) == unknown("matrix key 'os' is an expression")
        @test matrix(both * "        include: \${{ fromJSON(inputs.more) }}\n") ==
              unknown("matrix include is an expression")
        @test matrix(both * "        exclude: \${{ fromJSON(inputs.less) }}\n") ==
              unknown("matrix exclude is an expression")
        @test matrix("        version: \${{ fromJSON(inputs.versions) }}\n") ==
              unknown("matrix key 'version' is an expression")
        # an expression that is the whole of an item of a list: GitHub puts in its place
        # what it evaluates to, and the items of a list take the place of the item, none
        # of them or many; an expression as a key
        whole =
            unknown("the matrix holds an expression as a key or as a whole item of a list")
        @test matrix("        version: ['min', '1', '\${{ inputs.extra }}']\n") == whole
        @test matrix(
            both * "        os: [\"\${{ fromJSON(needs.plan.outputs.os) }}\"]\n",
        ) == whole
        @test matrix(both * "        os: [ubuntu-latest, ' \${{ inputs.os }} ']\n") == whole
        @test matrix(both * "        '\${{ inputs.key }}': [a]\n") == whole
        # any expression in a matrix with include or exclude entries, whose matches
        # cannot be told
        beside =
            unknown("the matrix holds an expression beside its include or exclude entries")
        two = "        os: [ubuntu-latest, windows-latest]\n"
        # an include that fits one of two systems, by an input: the version it brings is
        # overwritten by the next entry on the system it fits
        @test matrix(
            two *
            "        include: [{os: 'windows-\${{ inputs.os }}', version: min}, {os: windows-latest, version: '1'}]\n",
        ) == beside
        # an exclude that removes a system, or none, before entries are merged into it
        @test matrix(
            two *
            "        exclude: [{os: '\${{ inputs.skip }}'}]\n        include: [{os: windows-latest, version: min}, {os: windows-latest, version: '1'}]\n",
        ) == beside
        # an entry that is an expression as a whole, an expression as a key of an entry
        @test matrix(
            "        include: [{os: ubuntu-latest, version: min}, {os: windows-latest, version: '1'}, '\${{ fromJSON(inputs.extra) }}']\n",
        ) == beside
        @test matrix(both * two * "        exclude: ['\${{ fromJSON(inputs.drop) }}']\n") ==
              beside
        @test matrix(
            two *
            "        include: [{os: ubuntu-latest, version: min}, {os: windows-latest, version: '1'}, {'\${{ inputs.k }}': nightly}]\n",
        ) == beside
        # an expression inside a value, with entries that may or may not match it
        @test matrix(
            both *
            "        os: ['ubuntu-\${{ inputs.os }}']\n        exclude: [{os: windows-latest, version: min}]\n",
        ) == beside
        @test matrix(
            both * "        include: [{version: 'pre-\${{ inputs.extra }}', os: x}]\n",
        ) == beside
        # a key that is no list at all is GitHub's to reject, as is an include entry that
        # is no mapping; two keys of one text
        @test matrix(both * "        os: x\n") ==
              job * "matrix key 'os' is no list, which GitHub rejects" * none
        @test matrix(both * "        os:\n") ==
              job * "matrix key 'os' is no list, which GitHub rejects" * none
        @test matrix(both * "        include: [x]\n") ==
              job * "an include entry is no mapping, which GitHub rejects" * none
        @test matrix(both * "        1: [a]\n        '1': [b]\n") ==
              job * "the matrix holds a key twice, as texts ignoring case" * none
        # a scalar in a form that YAML 1.1 and YAML 1.2 can take for different values
        differs(value) =
            job *
            "matrix value $value is written in a form that YAML 1.1, as it is read here, and YAML 1.2, as GitHub reads it, can take for different values: quote it or write a plain decimal; the matrix is not judged" *
            none
        @test matrix(
            both *
            "        threads: [016]\n        exclude: [{version: min, threads: 16}]\n",
        ) == differs("016")
        @test matrix(
            both *
            "        threads: [08]\n        exclude: [{version: min, threads: '8'}]\n",
        ) == differs("08")
        @test matrix(both * "        mask: [0xFFFFFFFF]\n") == differs("0xFFFFFFFF")
        # a tag other than that of a string on a scalar that is not plain, or none of the
        # five GitHub knows, is refused (YamlObjectReader.cs); !!str is not
        refused(value) = job * "matrix value $value has a tag that GitHub rejects" * none
        @test matrix(both * "        threads: [!!int '016']\n") == refused("016")
        @test matrix(both * "        threads: [!!int '16']\n") == refused("16")
        @test matrix(both * "        blob: [!!binary aGk=]\n") == refused("aGk=")
        @test matrix(both * "        threads: [!!str 16, !!int 8]\n") == ""
        # a scalar of the same text with and without a refused tag: each has its line
        @test matrix(both * "        a: [!!int '010']\n        b: [010]\n") ==
              job * "matrix value 010 has a tag that GitHub rejects\n" * differs("010")
        @test !text_key(typemin(Int64)) && text_key(-(10^15 - 1)) && !text_key(10^15)
        # a comment on a line of its own below a block scalar is no comment of a value
        @test line_comments("run: |\n    echo hi\n  # note\nname: x # v1\n") ==
              Dict(4 => "v1")
        # a number as a key is written by GitHub with 15 digits (NumberToken.cs): 1.0 is
        # the key 1
        unnamed(key) =
            job *
            "matrix key $key is no string, and GitHub names it in its own way: quote it; the matrix is not judged" *
            none
        @test matrix(both * "        1.0: [a]\n        exclude: [{'1': a}]\n") ==
              job *
              "matrix key 1.0 is no string, and GitHub names it in its own way: quote it; the matrix is not judged\n" *
              job *
              "exclude key '1' is no key of the matrix, which GitHub rejects" *
              none
        @test matrix(both * "        1.5: [a]\n") == unnamed("1.5")
        @test matrix(both * "        12: [a]\n") == ""
        # two keys of one name in a nested mapping (TemplateReader.cs)
        @test matrix(both * "        os: [{name: a, Name: b}]\n") ==
              job *
              "a value of matrix key 'os' holds the key 'name' twice, ignoring case, which GitHub rejects" *
              none
        @test matrix(
            both * "        include: [{version: min, os: {n: [{a: 1, A: 1}]}}]\n",
        ) ==
              job *
              "an include entry holds the key 'a' twice, ignoring case, which GitHub rejects" *
              none
        @test matrix(both * "        day: [2024-01-01]\n") == differs("2024-01-01")
        @test matrix(both * "        stamp:\n          - 2024-01-01 10:00:00\n") ==
              differs("2024-01-01 10:00:00")
        @test matrix(both * "        size: [1_000]\n") == differs("1_000")
        @test matrix(both * "        bits: [0b101]\n") == differs("0b101")
        # a plain decimal, a quoted string and a word are read alike by both
        @test matrix(
            both *
            "        day: ['2024-01-01', '016']\n        threads: [16, -4, 1.5, 1e3, .5, a1, v1.10, 1.10.2, 0]\n",
        ) == ""
        @test matrix(both * "        mask: [0x10]\n") == differs("0x10")
        # a job whose key is no plain string: its matrix is not found in the text
        named = "name: CI\non: push\njobs:\n  True:\n    runs-on: x\n    strategy:\n      matrix:\n        version: ['min', '1']\n    steps: []\n"
        @test detail("ci-matrix", ci(named)) ==
              ".github/workflows/CI.yml: job 'true': the matrix is not found in the text of the workflow under the key of its job, which is no plain string: it is not judged" *
              none
        # numbers as GitHub reads them from strings; YAML.jl reads on as a string
        @test matrix(
            both *
            "        threads: [16]\n        exclude: [{version: min, threads: '0x10'}]\n",
        ) == short
        @test matrix(
            both *
            "        threads: [16]\n        exclude: [{version: min, threads: '١٦'}]\n",
        ) == ""
        @test matrix(
            both * "        mode: [on]\n        exclude: [{version: min, mode: 'ON'}]\n",
        ) == short
        # the equality of GitHub's expressions
        @test loose_equal("macOS", "macos") && !loose_equal("a", "b")
        @test loose_equal(1, "1") && loose_equal("1.0", 1) && loose_equal("1e2", 100)
        @test loose_equal(true, 1) && loose_equal(false, "") && loose_equal(nothing, 0)
        @test loose_equal(nothing, nothing) && loose_equal(1, 1.0)
        # two integers that are one number in double precision, as GitHub holds them, and
        # two letters with one upper case, the micro sign and the Greek mu
        @test loose_equal(9007199254740993, 9007199254740992)
        @test !loose_equal(9007199254740993, 9007199254740996)
        @test loose_equal("\u00b5s", "\u03bcS") && !loose_equal("\u00b5", "u")
        @test !loose_equal("x", 0) && !loose_equal("", "0") && loose_equal("0x10", 16)
        @test !loose_equal([1], [1]) && !loose_equal(Dict("a" => 1), Dict("a" => 1))
        @test !loose_equal("true", true) && !loose_equal(nothing, "null")
        @test isnan(expression_number("abc")) && isnan(expression_number([1]))
        @test expression_number(" 12 ") == 12 && expression_number("") == 0
        # the forms the runner parses: sign, point, exponent, leading zeros; hexadecimal
        # and octal as 32-bit integers; the two infinities
        for (text, number) in (
            "+1" => 1,
            ".5" => 0.5,
            "1." => 1,
            "016" => 16,
            "-2.5e1" => -25,
            "0x10" => 16,
            "0xFFFFFFFF" => -1,
            "0o17" => 15,
            "0x000000010" => 16,
            "Infinity" => Inf,
            "-Infinity" => -Inf,
            "infinity" => Inf,
            "+INFINITY" => Inf,
        )
            @test expression_number(text) == number
        end
        for text in ("0x", "0x1FFFFFFFF", "0o8", "1,000", "inf", "1e", "--1", "0b1", "١٦")
            @test isnan(expression_number(text))
        end
        # the comparisons GitHub made when it expanded such matrices in a private
        # repository, for jobs left waiting for a runner (2026-12-11): a string against
        # the number 1, the empty and the blank string against 0, a Boolean against a
        # string, a version in another case
        against_one(form) =
            matrix(both * "        n: ['$form']\n        exclude: [{version: '1', n: 1}]\n")
        for form in ("1", "01", "0x1", " 1 ", "1e0", "+1", "1.", "0o1")
            @test against_one(form) == short
        end
        for form in ("1.10", "0b1", "")
            @test against_one(form) == ""
        end
        against_zero(form) =
            matrix(both * "        n: ['$form']\n        exclude: [{version: '1', n: 0}]\n")
        @test all(form -> against_zero(form) == short, ("", " ", "0"))
        @test against_zero("x") == ""
        @test matrix(both * "        exclude: [{version: true}]\n") == short
        @test matrix(
            both * "        n: ['true']\n        exclude: [{version: '1', n: true}]\n",
        ) == ""
        @test matrix(both * "        exclude: [{version: 'MIN'}]\n") == short

        # CITATION.cff: a DOI as a resolver URL, arXiv numbers of before 2007
        @test citation_record(Dict("doi" => "https://doi.org/10.21105/joss.01234")).dois ==
              ["10.21105/joss.01234"]
        @test citation_record(Dict("doi" => "DOI: 10.1000/x")).dois == ["10.1000/x"]
        @test citation_record(Dict("doi" => "http://dx.doi.org/10.1000/X")).dois ==
              ["10.1000/X"]
        @test citation_record(Dict("doi" => "doi:")).dois == String[]
        old = citation_record(
            Dict(
                "doi" => "10.48550/arXiv.hep-th/9901001",
                "identifiers" =>
                    [Dict("type" => "other", "value" => "arXiv:hep-th/9901001v2")],
            ),
        )
        @test old == (; dois = String[], arxiv = ["hep-th/9901001"])
        @test citation_record(Dict("doi" => "10.48550/arXiv.math.GT/0309136")).arxiv ==
              ["math.GT/0309136"]
        cff = "cff-version: 1.2.0\nmessage: \"Please cite.\"\ntitle: \"Pkg.jl\"\nauthors:\n  - family-names: Doe\n    given-names: Jane\n"
        url = fixture(
            "CITATION.cff" =>
                cff *
                "doi: https://doi.org/10.21105/joss.01234\npreferred-citation:\n  doi: 10.21105/joss.01234\n",
        )
        @test detail("citation", url) ==
              "CITATION.cff: doi 'https://doi.org/10.21105/joss.01234' is not a DOI as CFF writes one (10.NNNN/suffix, without the resolver URL)"
        @test passes(
            "citation",
            fixture("CITATION.cff" => cff * "doi: 10.21105/joss.01234\n"),
        )
        papers(repo) = [
            (b.kind, b.image, b.link) for
            b in expected_badges(repo, SETTINGS, NO_OPTIONS) if
            b.kind in ("doi", "joss", "arxiv")
        ]
        @test [first(p) for p in papers(url)] == ["joss"]
        ancient = fixture(
            "CITATION.cff" =>
                cff *
                "doi: 10.48550/arXiv.hep-th/9901001\npreferred-citation:\n  doi: 10.1007/x\n  identifiers:\n    - type: other\n      value: \"arXiv:hep-th/9901001\"\n",
        )
        @test papers(ancient) == [(
            "arxiv",
            "https://img.shields.io/badge/arXiv-hep--th%2F9901001-b31b1b?logo=arxiv",
            "https://arxiv.org/abs/hep-th/9901001",
        )]

        # a project file and a logo with characters that would end a URL
        odd =
            fixture("env#1/Project.toml" => "name = \"Pkg\"\n[compat]\njulia = \"1.10\"\n")
        options = RepositoryOptions(
            "env#1/Project.toml",
            "Linux x86_64",
            "a b",
            "",
            "",
            Dict{String, String}(),
        )
        row = expected_badges(odd, SETTINGS, options)
        julia_badge = only(b for b in row if b.kind == "julia")
        @test occursin("%2Fmain%2Fenv%25231%2FProject.toml&query=", julia_badge.image)
        platform = only(b for b in row if b.kind == "platform")
        @test endswith(platform.image, "-lightgrey?logo=a%20b")
        @test [
            b.image for b in readme_badges("# Pkg\n\n" * join(markdown.(row), " ") * "\n")
        ] == [b.image for b in row]
    end
end
