# launch-check

Checks a Julia repository against the conventions of a public launch: the licence holder
line, the citation metadata and the README section on citing, untracked manifests,
bounded `[compat]` entries, the Dependabot configuration, GitHub Actions workflows pinned
by commit SHA with read-only permissions at the top level and a concurrency group that cancels superseded
runs, a CI matrix over named Julia channels, the formatter, the changelog, the README
file tree and badge row, the documentation build, coverage upload, self-containment and
the commit history. It also generates the badge row the repository warrants. The tool
reads the tracked files and asks git; it writes nothing to the repository. It is a
conventions check, not a security scanner of workflows: zizmor (https://docs.zizmor.sh)
does that. Repository settings held by GitHub, such as branch protection and topics, are
outside its reach.

```
launch-check/
├── activate.jl                  # environment activation
├── config.toml                  # Julia channels, Dependabot ecosystems, README tree limits; validated on load
├── launch-check.jl              # entry point, checks and badge generation
├── Project.toml                 # CommonMark, TOML and YAML; Test serves the test suite only
├── README.md
└── test/
    └── runtests.jl              # repositories written at test time; checks, badges, options, CLI
```

## Usage

```bash
julia run.jl launch-check [PATH] [--only ID,...] [--waive ID,...] [--verbose] [OPTIONS]
julia run.jl launch-check badges [PATH] [OPTIONS]
julia run.jl launch-check --list
julia run.jl launch-check --help
```

with the options `--repository USER/REPO`, `--branch NAME`, `--project-file FILE`,
`--platform TEXT`, `--platform-logo SLUG` and `--config PATH`. `PATH` is the top level of
a git work tree and defaults to the working directory. The GitHub slug comes from
`--repository`, else from `.launch-check.toml`, else from the URL of the remote `origin`;
the branch from `--branch`, else from `.launch-check.toml`, else from `origin/HEAD`, else
from the current branch, else it is `main`.

```
launch-check: /tmp/Spectra.jl (user/Spectra.jl, branch main)
ok      license
FAIL    workflow-pins
        .github/workflows/CI.yml:21: actions/checkout@v4 is not pinned by a commit SHA
note    dependabot-cooldown
        updates[1] (julia): no cooldown
waived  docs
        documentation follows with the first release
...
19 checks: 16 ok, 1 failed, 1 waived, 1 note
```

`--only` runs the named checks; `--waive` skips them and reports them as waived with the
reason `waived on the command line`. `--verbose` prints the generated badge row after the
summary. `badges` prints the generated row alone, one badge per line, ready to paste under
the README title. `--list` prints the check ids with a short description.

## Checks

Files count only when git tracks them. Workflows are the files
`.github/workflows/*.yml` and `*.yaml`.

| Check | What must hold |
| :--- | :--- |
| `license` | `LICENSE`, `LICENSE.md` or `LICENSE.txt` at the root has a holder line, `Copyright` followed by `(c)`, `©`, a year or a name; no holder line holds an e-mail address or the placeholders of a licence template (`[yyyy]`, `<year>`). The notice of the licence text itself (Free Software Foundation) and the template in the appendix of the Apache and GPL licences are part of their verbatim text |
| `citation` | `CITATION.cff` at the root is a YAML mapping with `cff-version`, `message` and `title` as non-empty strings, and `authors` as a non-empty list of mappings; every DOI, under `doi` or as the value of an `identifiers` entry of type `doi`, at the top level and in `preferred-citation`, is written as CFF writes one, `10.NNNN/suffix` without the resolver URL |
| `cite-section` | a README heading on citing, outside code blocks, with a fenced BibTeX entry before the next heading of the same or a higher level |
| `manifest` | no `Manifest.toml`, `JuliaManifest.toml` or versioned manifest is tracked |
| `compat` | every `Project.toml` and `JuliaProject.toml` has a `[compat]` entry for `julia` and for every name of `[deps]`, `[weakdeps]` and `[extras]` (exempt: a name with a `[sources]` path, and, in an environment without `uuid`, a package of this repository taken by UUID; a package that depends on another package of the same repository needs a compat entry for it); every entry is one the parser of Pkg accepts and has an upper bound, so `>= 1.2` and `≥ 1.2` fail as unbounded, `*` and an empty string as invalid |
| `dependabot` | `.github/dependabot.yml` has an update entry for every ecosystem of `[dependabot].ecosystems`, each with a schedule interval, none with `open-pull-requests-limit: 0` |
| `dependabot-cooldown` | every update entry has a `cooldown`; reported as a note, never a failure |
| `workflow-pins` | a workflow exists; in the workflows and in the composite actions of the repository (`action.yml`), every `uses` value is local, a Docker image pinned by `@sha256:` digest, or pinned by a 40-digit commit SHA with a release comment (`# v4.2.2`). The comment is what follows the last YAML token on the line where the value ends, by the positions YAML.jl records, so that flow mappings, quoted keys, anchors and aliases are read as GitHub reads them; one comment serves the last value of its line, a value given as an alias is judged at its anchor, where the commit stands, and a block scalar (`|`, `>`) has no comment. A workflow or composite action that holds a merge key (`<<`), which GitHub does not accept, is reported and not judged further |
| `workflow-permissions` | every workflow declares read-only `permissions` at the top level (`{}`, `read-all`, or scopes that are each `read` or `none`); write scopes are granted per job, and no job grants `write-all` |
| `workflow-concurrency` | every workflow has a `concurrency` group with `cancel-in-progress` true or an expression, at the top level or in every job; an expression counts unless it is, stripped and taken out of enclosing parentheses, one of the constants `false`, `0`, `null`, `''` or `!true`. Whether another expression can be true is not evaluated |
| `ci-matrix` | a job matrix lists Julia versions under a key of `version_keys` or in `include`; every version of a matrix, of its `include` entries and of a literal `with: version:` of `julia-actions/setup-julia` is a name of `required_versions` or `optional_versions`, an expression `${{ ... }}` aside, and one matrix holds all of `required_versions` (a matrix counts with the versions its jobs run, after `exclude` and with `include` entries). Entries are matched as GitHub matches them: a key names the matrix key it equals ignoring case, and values are compared leaf by leaf with the loose equality of GitHub's expressions (strings without regard to case, numbers in double precision, values of unlike types as numbers). Reported, and not counted: a matrix that GitHub rejects (a key that is no list or has no values, an `include` entry that is no mapping, an empty `exclude` or `include` entry, an entry, or a mapping within a value, with one key twice in different case, an `exclude` key that is no key of the matrix, a quoted scalar with a tag such as `!!int`, a tag YAML 1.2 does not have); one with a key that is a number with a fraction or of more than 15 digits, which GitHub names in its own way; one whose jobs are known only when the workflow runs (a key, an `include` or an `exclude` that is an expression `${{ ... }}` as a whole; an expression as a key or as a whole item of a list, in whose place GitHub puts what it evaluates to, a list of any length as well; any expression in a matrix with `include` or `exclude` entries); one with a scalar in a form that YAML 1.1, read here, and YAML 1.2, read by GitHub, can take for different values, such as `016`, `08`, `0x10` or a date, which is to be quoted or written as a plain decimal; one that generates more than the 256 jobs GitHub runs for a matrix, or has more than 4096 combinations before `exclude`. A matrix whose lists hold an expression only inside other text (`ubuntu-${{ inputs.release }}`), and that has neither `include` nor `exclude`, is judged by its other values |
| `format` | `.JuliaFormatter.toml` at the root and a workflow file whose name starts with `format`, in any case |
| `changelog` | `CHANGELOG.md` at the root |
| `readme-tree` | the first code block of `README.md` is a file tree of at most `tree_max_lines` lines, opening by line `tree_within_lines` |
| `badges` | the badge row under the README title equals the generated one, in its image and link URLs and their order, and is a paragraph of its own that ends with the row. Only the inline form `[![alt](image)](link)` directly under the title is read; link titles, targets in angle brackets, reference-style badges, a wrapper element such as `<p align="center">` and a row inside a list or a quote are not |
| `docs` | `docs/make.jl` is tracked and a workflow step uses `julia-docdeploy` or runs `docs/make.jl` (comments do not count) |
| `coverage` | workflows use `julia-actions/julia-processcoverage` and `codecov/codecov-action` |
| `self-contained` | `workspace-audit --self-contained` of this toolbox finds no path leading out of the repository |
| `history` | `commit-guard log` of this toolbox finds no attribution trailer, attribution line or session URL in the commit messages |

A version written as a number in the matrix, such as `1.10` unquoted, is loaded by YAML as
the number 1.1 and reported as such; a quoted release number is reported as pinned.

The README is read as Markdown with the CommonMark parser of CommonMark.jl: headings (ATX
and setext), paragraphs, fenced and indented code blocks and HTML comments as the
CommonMark specification defines them; lines of code blocks and comments count neither as
headings nor as badges, a heading that begins on a comment line does not count, and the
title is the first level-1 heading. The limit of twenty lines on the file
tree is `tree_max_lines` of `config.toml`. Workflow, Dependabot and citation files are
read as YAML of one document; a second document or a key repeated in a mapping makes the
file invalid, where YAML.jl alone would keep the first document and the last value; a
merge key (`<<`) that overrides a merged key counts as a repeated key. GitHub accepts
anchors and aliases in a workflow but no merge key, so `workflow-pins`,
`workflow-permissions`, `workflow-concurrency` and `ci-matrix` report a workflow that holds
one and judge it no further. The `uses` values and their comments are read from the
source positions of the YAML nodes, not line by line from the text. These positions are
no public interface of YAML.jl, and its patch releases have changed what they count: the
package is pinned to one release in `Project.toml`, and the suite holds the cases.

The verdict describes the checkout, not a commit. Tracked files are read as they are in
the work tree, so an uncommitted edit counts. A tracked file deleted from the work tree
counts as absent, and so does a tracked symbolic link, a directory or a file reached
through a linked directory: git and GitHub hold the link, not the file it points to.
Where `origin/HEAD` is not set, the badge row is generated for the current branch: name
the default branch in `.launch-check.toml`. The stable documentation badge needs the
release tags, which a shallow clone without tags does not have. A failed `self-contained`
or `history` check prints the command that lists its findings.

## Badges

The row follows the order below; a badge appears only when its condition holds.

| Badge | Condition |
| :--- | :--- |
| Docs (stable) | `docs/make.jl` is tracked and a tag `vX.Y.Z` exists |
| CI | a workflow `CI.yml` |
| Further workflows | one per other workflow, by file name, except `Format*` and the housekeeping workflows of `[workflows].housekeeping`; the alternative text is the workflow `name` |
| Coverage | a workflow uses `codecov/codecov-action` |
| Aqua | `Aqua` in `[deps]` or `[extras]` of a project file |
| JET | `JET` in `[deps]` or `[extras]` of a project file |
| Code style | `style = "blue"` or `style = "sciml"` in `.JuliaFormatter.toml` |
| JuliaFormatter | a workflow `Format*.yml` |
| Julia | a project file: `project_file` of `.launch-check.toml` or `--project-file`, else the root `Project.toml`; the badge reads its `compat.julia` from the default branch |
| Paper | one per work of `CITATION.cff`, the top-level record and `preferred-citation`; a record that shares a DOI or an arXiv number with the top level is the same work. The badge is that of the work's first arXiv number (an `identifiers` entry of type `other` written `arXiv:NNNN.NNNNN`, or a DOI `10.48550/arXiv.NNNN.NNNNN`; four or five digits after the point, or the archive and seven digits of a number of before April 2007, `hep-th/9901001`; letter case free, a version suffix `vK` dropped; a DOI is read without a resolver URL or `doi:` before it), else of its first DOI of the Journal of Open Source Software (`10.21105/joss.…`, the journal's status badge), else of its first DOI (`doi`, then the `identifiers` of type `doi`; compared without regard to case). Values are stripped of surrounding whitespace, and blank ones are passed over |
| Platform | `platform` given, with `platform_logo` as the Simple Icons slug when set |

Only the Blue and SciML styles have a badge; the default style and the others get none.
A paper with both a DOI and an arXiv number gets the arXiv badge only. The identifiers of
one CFF record are taken to name one work: list a paper in `preferred-citation`, with its
DOI and arXiv number, to give it a badge of its own beside the DOI of the software at the
top level.
In the URL paths of the badges, branch names and DOIs keep ASCII letters, digits and
`-._~/` and are percent-encoded otherwise; the text of a static shields.io badge (platform,
DOI label) encodes `/` as well and writes `-` and `_` as `--` and `__`. No character of
theirs can end the Markdown link or change the URL. Brackets are dropped from the
alternative text of a workflow badge.
Every badge needs the GitHub slug, so `badges` and the `badges` check fail while the
repository is unknown.

## Repository options

A tracked `.launch-check.toml` at the root of the audited repository records what git
cannot tell and the checks that do not apply. Every key is optional; unknown keys, values
that are not strings, waivers of unknown checks or without a reason, and a `project_file`
that is not tracked are errors. The command-line options override the file.

```toml
repository = "user/Spectra.jl"      # GitHub slug USER/REPO
branch = "main"                     # default branch
project_file = "Project.toml"       # tracked project file read by the Julia badge
platform = "Linux x86_64"           # platform constraint of the platform badge
platform_logo = "linux"             # Simple Icons slug of the platform badge

[waive]
docs = "documentation follows with the first release"
```

## Return values

The exit status is 0 when no check fails, 1 when one does, and 2 for an invalid argument,
configuration or `.launch-check.toml`, or for a path that is not the top level of a git
work tree. Notes and waived checks never fail. Status 3 means that the tool itself failed
and says nothing about the repository: its environment could not be set up, git is
missing or cannot list the files, a YAML file made the parser fail in a way other than
reporting invalid YAML, or `workspace-audit` or `commit-guard` exited with a status other
than 0 or 1. A crash of those two children that ends with status 1 cannot be told from
their findings.

## Tests

```bash
julia test.jl launch-check
```
