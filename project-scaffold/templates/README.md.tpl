# <<PKG>>.jl

TODO: one paragraph on what the package computes, the equations or the method behind it,
and the unit system of its interfaces (SI unless stated otherwise).

```
<<PKG>>/
├── src/                # the package
<<TREE_SCRIPTS>>├── test/               # test suite: static QA, the unit tests to come
├── bench/              # benchmarks, kept out of the test suite
├── docs/               # Documenter sources
├── activate.jl         # activates and instantiates the project
└── Project.toml
```

The [full tree](#full-tree) is at the end.

## Setup

Julia <<JULIA>> or later. Every environment activates and instantiates itself, so a fresh
clone needs no manual step:

```bash
julia -i activate.jl                        # REPL in the project environment
```

A manifest older than the project file of its environment is resolved again when the
environment is activated. `test/`, `docs/` and `bench/` take the package by path and
resolve their manifest at every activation, so that a new dependency or a changed
`[compat]` bound of the package reaches them; from Julia 1.11 on, where that cannot be
done, as in a tree that cannot be written, they say so on stderr and go on with the
manifest they have, unless the Julia minor has changed since it was written. An
environment is updated as a whole only where the resolver refuses the versions its
manifest holds, with a line on stderr.

## Entry points

```bash
<<ENTRY_SCRIPTS>>julia -e 'include("activate.jl"); Pkg.test()'  # test suite, static QA included
julia bench/benchmarks.jl                   # benchmarks
julia docs/make.jl                          # documentation, built into docs/build/
```

## Status

| Component | State |
| :--- | :--- |
| `<<PKG>>` | <<STATUS>> |

## How to cite

```bibtex
@software{<<PKG>>,
  author = {<<AUTHORS_BIBTEX>>},
  title = {<<PKG>>.jl},
  year = {<<YEAR>>},
  url = {https://github.com/<<USER>>/<<PKG>>.jl}
}
```

## Full tree

<details>
<summary>Every directory and entry file</summary>

```
<<PKG>>/
├── .github/
│   ├── dependabot.yml      # weekly updates of actions and Julia environments; off until the launch
│   └── workflows/
│       ├── CI.yml          # tests on the compat floor and the stable release, coverage, documentation
│       └── Format.yml      # JuliaFormatter gate
├── .gitignore
├── .JuliaFormatter.toml
├── CITATION.cff
├── LICENSE
├── Project.toml
├── README.md
├── activate.jl             # activates and instantiates the project
├── bench/
│   ├── Project.toml
│   ├── activate.jl
│   └── benchmarks.jl       # BenchmarkTools suite
<<FULL_TREE_CONFIGS>>├── docs/
│   ├── Project.toml
│   ├── activate.jl
│   ├── make.jl
│   └── src/
│       └── index.md
<<FULL_TREE_SCRIPTS>>├── src/
│   └── <<PKG>>.jl
└── test/
    ├── Project.toml
    ├── activate.jl
    └── runtests.jl         # Aqua, ExplicitImports, JET on the stable release
```

</details>
