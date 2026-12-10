# project-scaffold

Generates a new Julia package that follows the conventions of this workbench from the
first commit: an activation script in every environment, test, documentation and
benchmark environments that take the package by path, an optional DrWatson pipeline
layer, citation metadata, and GitHub workflows and a Dependabot configuration that are in
place but stay dormant until the public launch. PkgTemplates makes the skeleton; the tool
then writes the project files, renders its own templates over the skeleton, removes the
manifests and formats the tree. It writes only below `--dir`. It needs the network: the
dependencies are resolved against the registry, and the action pins are read from the
action repositories with `git ls-remote`.

```
project-scaffold/
├── activate.jl                  # environment activation
├── config.toml                  # compat floor, licence, style, branch, action series; validated on load
├── project-scaffold.jl          # entry point, generation and rendering
├── Project.toml                 # Dates, Pkg, PkgTemplates, TOML; Test serves the test suite only
├── README.md
├── templates/                   # the files rendered into the package, with <<KEY>> placeholders
└── test/
    └── runtests.jl              # settings, pins, rendering; packages generated at test time and run
```

## Usage

```bash
julia run.jl project-scaffold NAME --dir DIR --user USER --authors "Name One, Name Two"
                              [--julia X.Y] [--no-pipeline] [--no-commit] [--no-hook]
                              [--config PATH]
julia run.jl project-scaffold --help
```

`NAME` is the package name, with or without `.jl`: an upper-case letter followed by
letters and digits. The package directory `DIR/NAME` must not exist; `DIR` must, and is
made absolute. `--user` is the GitHub user or organisation the URLs of the README, the
documentation and the citation metadata point to. `--authors` takes names only, separated
by commas; an e-mail address is refused, since the licence holder line carries the names.
`--julia` sets the compat floor and defaults to `[package].julia` of the configuration;
it lies between 1.10 and the Julia release that runs the tool.
`--no-pipeline` leaves out the DrWatson layer, `--no-commit` the git repository and its
first commit, `--no-hook` the commit-guard hook. The four required arguments are checked
before anything is fetched or written.

```
Created /home/user/workspace/Spectra
Next steps:
  julia run.jl workspace-audit /home/user/workspace --scaffold
      lays out the workspace around the package
  gh api -X PUT repos/user/Spectra.jl/actions/permissions -F enabled=false
      switches Actions off once a private remote exists; the workflow jobs are skipped in a private repository in any case
  julia run.jl launch-check /home/user/workspace/Spectra
      the launch check; it fails on changelog, badges and dependabot until the launch work is done
```

The steps, in order: the action pins are resolved; the versions of the dependencies are
resolved in a temporary environment; PkgTemplates generates the skeleton with the plugins
`ProjectFile`, `Tests` (with its own project), `License`, `Formatter` and
`Documenter{GitHubActions}`, its `Git`, `Readme`, `TagBot` and `Dependabot` plugins
switched off; the project files are written; the templates are rendered; every manifest is removed;
the tree is formatted with the pinned formatter of the workbench against the package's
own `.JuliaFormatter.toml`; with the commit, `git init`, `git add -A` and
`git commit -m "chore: scaffold of NAME.jl"` are run; with the hook, `commit-guard install`.
The commit is made only under an identity git is configured with: where `user.name` and
`user.email` are not set, git is not left to make one up from the host, the repository
stays without a commit, and a note says so. A hook that is not installed prints a note
as well. When a step fails after PkgTemplates has made the directory, `git init` and
`git add` included, the directory is removed again, so that the next attempt is not
refused; PkgTemplates removes its own directory when it fails. The error ends with what
the formatter printed, when it was the formatter that failed. Apart from the package, the
tool writes only to the Julia depot and to temporary files, through the resolution of the
dependencies.

## What is generated

```
Spectra/
├── .github/
│   ├── dependabot.yml      # weekly updates of actions and Julia environments; off until the launch
│   └── workflows/
│       ├── CI.yml          # tests on the compat floor and the stable release, coverage, documentation
│       └── Format.yml      # JuliaFormatter gate with the pinned version
├── .gitignore              # manifests, documentation build, coverage; /data/ and /plots/ with the pipeline
├── .JuliaFormatter.toml
├── CITATION.cff
├── LICENSE
├── Project.toml            # with the pipeline: DrWatson and TOML in [deps] and [compat]
├── README.md               # short tree, setup, entry points, status, citation, full tree
├── activate.jl
├── bench/
│   ├── Project.toml        # BenchmarkTools and the package by path
│   ├── activate.jl
│   └── benchmarks.jl
├── configs/                # pipeline only
│   └── minimal.toml
├── docs/
│   ├── Project.toml        # Documenter and the package by path
│   ├── activate.jl
│   ├── make.jl
│   └── src/
│       └── index.md
├── scripts/                # pipeline only
│   └── run.jl
├── src/
│   └── Spectra.jl          # with the pipeline: load_configuration and run_directory
└── test/
    ├── Project.toml        # Aqua, ExplicitImports, JET, Test and the package by path
    ├── activate.jl
    └── runtests.jl         # Aqua, ExplicitImports, JET from the current release series
```

Without the pipeline layer, `configs/` and `scripts/` are absent, the root `Project.toml`
has no dependencies, `src/Spectra.jl` is the empty module of PkgTemplates, and the README
and `.gitignore` carry no pipeline lines.

Every `[compat]` entry of a dependency names the release series of the version resolved
at generation time (`"1"`, `"0.8"`), preceded by the series of `[compat_extra]`. JET,
whose release series follow the Julia release, thus reads `"0.9, 0.13"` and still
installs on a compat floor of 1.10. No entry is checked against a lower floor, which is
why the floor cannot be set below 1.10. The auxiliary environments take the package
through `[sources]`, which Julia reads from 1.11 on. On older releases the `activate.jl`
of `docs/` and `bench/` develops the package by path; that of `test/` develops it into a
temporary copy of the test environment, since a package developed into
`test/Manifest.toml` makes `Pkg.test` refuse to merge the projects on Julia 1.10. No
manifest is written, and none is tracked.

Every `activate.jl` resolves the manifest of its environment again when the project file
of that environment has changed since it was resolved, after a raised `[compat]` bound
for instance: at the versions the manifest holds where the bounds still admit them, and
with every package free to move, and one line on stderr, where that fails, as it does
when a bound excludes one. `Pkg.instantiate` only warns about such a manifest, and Julia
loads the versions it names whether `[compat]` admits them or not. Before Julia 1.11
`Pkg.is_manifest_current` takes no path, hence the branch on `VERSION` in the scripts.

`test/`, `docs/` and `bench/` take the package by path, and Pkg judges their manifests
by their own project files: a dependency added to the package, or a bound changed in its
`Project.toml`, would not reach them, and the package would fail to load with "does not
have ... in its dependencies" or run on a version its bound excludes. From Julia 1.11 on
their scripts therefore resolve a manifest at every activation, in the same two steps.
Where nothing has changed that costs the time of a resolution, a quarter of a second
for a small environment and a few seconds for one of some hundred packages, and the
manifest is not written. Where the manifest can be neither resolved nor updated, and
the project file of the environment itself has not changed since the manifest was
written, a second line on stderr says so and the script goes on with the manifest that
is there: without a registry or a network, or in a tree that cannot be written, that is
the manifest such an environment loaded before. Where its own project file has changed,
the script ends in the error, as the root script does. On Julia 1.10 the scripts
develop the package at every run, which resolves the environment each time, without a
line on stderr.

What this does not cover:

- A resolution at every activation follows the registry as well as the package. A held
  version that has been withdrawn (yanked) no longer resolves, and with a network the
  environment is then updated as a whole, with the line on stderr.
- The update is tried whatever made the resolution fail, also where it cannot help, as
  in a tree that cannot be written; with a network it refreshes the registry each time.
  And an update that fails after it has written the manifest, as when a package then
  fails to build, leaves the updated manifest behind the second line.
- On Julia 1.10 the package is developed into the manifest of `docs/` and `bench/` at
  every run: there such an environment is not activated in a tree that cannot be
  written, nor under a bound of the package that no version meets.
- A manifest written by another Julia minor can count as stale without any change: one
  written by 1.13 reads as current on 1.12 and as stale on 1.11 and 1.10, and one
  written by 1.10 as stale on all three. Going back and forth between the floor and the
  release on one tree resolves the environment at every switch.
- The first activation after a change writes the manifest. Processes started in
  parallel on such a tree each write it: activate once before starting them.

## Before the launch

Every job of `CI.yml` and `Format.yml` carries
`if: github.event.repository.visibility == 'public'`, so a private repository runs
nothing; the jobs start once the repository is public. `dependabot.yml` sets
`open-pull-requests-limit: 0` on each update entry, which keeps version updates off;
removing that line is the one change it needs at the launch. The actions are pinned by
commit SHA with the release as a comment, resolved at generation time as the highest
release `vX.Y.Z` within the major series of `[actions]`; Dependabot keeps them current
once it is switched on. `launch-check` names what is left: on a fresh package it fails
on `changelog`, `badges` and `dependabot` until the launch work is done.

## Settings

`config.toml` next to the tool, or the file given with `--config`. Every key is
optional and takes the default shown; unknown sections and keys, values of the wrong
type, a `julia` that is not `MAJOR.MINOR` between 1.10 and the running release, a
`license` that is not one of the SPDX identifiers PkgTemplates has a text for (its legacy
aliases such as `BSD3` included), a `style` outside the four names, a `branch` git would
refuse, a major that is not an integer of at least 0, and a `[compat_extra]` value that
is not a list of entries Pkg accepts are errors naming the key. An `[actions]` table replaces the default
table as a whole and must list every action the templates pin; the keys of
`[compat_extra]` are added to the default `JET` entry or replace it, and a key that names
no dependency of the generated package has no effect.

```toml
[package]
julia = "1.10"                 # compat floor of the generated package; MAJOR.MINOR
license = "MIT"                # SPDX identifier: MIT, Apache-2.0, BSD-3-Clause, ...
style = "blue"                 # "blue" | "sciml" | "yas" | "nostyle"
branch = "main"                # default branch

[actions]                      # major series of each pinned action
"actions/checkout" = 7
"julia-actions/setup-julia" = 3
"julia-actions/cache" = 3
"julia-actions/julia-buildpkg" = 1
"julia-actions/julia-runtest" = 1
"julia-actions/julia-processcoverage" = 1
"julia-actions/julia-docdeploy" = 1
"codecov/codecov-action" = 6

[remote]
host = "https://github.com"    # where the action repositories are read with git ls-remote

[compat_extra]                 # earlier release series added to a derived [compat] entry
JET = ["0.9"]
```

The JuliaFormatter version of `Format.yml` is not a setting: it is the exact version
pinned in `formatter/Project.toml` of the workbench, so that the workflow and the local
formatter agree.

## Tests

`julia test.jl project-scaffold` at the root of the toolbox generates packages into
temporary directories and runs their tests, scripts, benchmarks and documentation build on
the running Julia. With `PROJECT_SCAFFOLD_FLOOR_JULIA` set to a Julia of the compat floor
of the configuration, a command line such as `julia +lts` or the path of an executable,
the suite also runs a copy of a generated package on it, every environment resolved
afresh; the CI job `floor` does this on every push.

## Return values

The exit status is 0 when the package was generated, also when the first commit could
not be made or the hook not installed, and 2 for an invalid argument or configuration,
an existing package directory, a pin that cannot be resolved (git missing, offline, or
no release of the series; the message ends with what git reported), or a missing
formatter entry. Status 1 means that the generation itself failed, for instance in
PkgTemplates, the resolution of the dependencies, the formatter or `git init`; the
package directory is then removed.

The workflows cancel a superseded run of a pull request, not of a push to the default
branch, so that a documentation deployment in progress completes.
