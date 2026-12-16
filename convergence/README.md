# convergence

Observed order of accuracy of a numerical scheme from a sequence of errors against the
step size. The tool forms the pairwise orders of successive levels, fits the order and
the constant of e ≈ C hᵖ by least squares with a Student-t interval, and, for a quantity
of interest without a known exact value, applies the three-grid procedure of Celik et al.
with Richardson extrapolation and the grid convergence index. Each run prints a report
and, for every series with an error table, writes the levels to a CSV file and draws a
publication figure. The package
`Convergence` implements the tool and can be used directly from Julia.

```
convergence/
├── activate.jl                  # environment activation
├── config.toml                  # fit and figure settings, validated on load
├── convergence.jl               # entry point
├── Project.toml                 # package
├── README.md
├── src/
│   ├── Convergence.jl           # module, imports, exports, includes
│   ├── norms.jl                 # discrete error norms
│   ├── orders.jl                # pairwise orders, fit, Richardson, three-grid procedure
│   ├── settings.jl              # TOML schema and constraints
│   ├── report.jl                # tables, collision-free paths
│   ├── figure.jl                # theme, figure, export
│   └── cli.jl                   # input CSV, command line
└── test/
    ├── Project.toml             # Aqua, ExplicitImports, JET, LinearAlgebra, Test
    └── runtests.jl
```

## Usage

```bash
julia run.jl convergence --help
julia run.jl convergence errors.csv                                 # every series, default settings
julia run.jl convergence errors.csv --skip 1 --reference-orders 1,2 # drop the coarsest level
julia run.jl convergence errors.csv --confidence 0.99 --format png --out-dir results
julia run.jl convergence drag.csv --quantity --ylabel "Error in C_D"
julia run.jl convergence drag.csv --quantity --formal-order 2       # GCI ratio at order 2
julia convergence/convergence.jl errors.csv --no-csv                # without the dispatcher
```

Every column besides `h` is a series. The report gives, per series, the table of levels
with their pairwise orders and the fitted order with its interval. The CSV file
`convergence_<stem>_<stamp>#k.csv`, with `<stamp>` the time of the run, goes to `data/`
and the figure `convergence_<stem>.<format>` to `plots/`, or both to `--out-dir`;
existing files are never overwritten (`#1`, `#2`, ... suffixes, none while the name is
free). With `--quantity` a second CSV file `convergence_<stem>_<stamp>#k_three-grid.csv`,
with the same `#k`, holds the results of the three-grid procedure. `--no-csv` suppresses
the CSV files and `--no-figure` the figure.

With `--quantity` the columns hold values of a quantity of interest instead of errors.
The three finest levels of each series go through the three-grid procedure, whose report
is printed first. The table and the figure then show the distance |q − q_ext| of every
level from the extrapolated value, with the order of the three-grid procedure. Those
three levels lie on that power law by construction, so no fit is made and no interval is
given; coarser levels show whether the sequence was already on it, and `--skip` and
`--confidence` are refused. A series that converges in an oscillatory manner gets the
three-grid report and its row of the three-grid file only; a series the procedure
refuses stops the run with an error that names its column.

## Method

**Error norms.** For a solution u and a reference u_ref on the same grid, with the cell
measure μ (h in one dimension, h² in two), the discrete L1 norm is μ Σ |uᵢ − u_ref,ᵢ|,
the L2 norm (μ Σ |uᵢ − u_ref,ᵢ|²)^(1/2) and the maximum norm max |uᵢ − u_ref,ᵢ|; the
relative norm ‖u − u_ref‖₂ / ‖u_ref‖₂ uses plain Euclidean norms, in which μ cancels.
The difference is formed in double precision, or in the precision of the entries when
that is higher (`BigFloat` references).

**Pairwise order.** With the levels sorted by decreasing h, the observed order between
levels k and k + 1 is p_k = ln(e_k / e_k+1) / ln(h_k / h_k+1). It is attached to the finer
level of the pair and shows whether the sequence has reached its asymptotic range.

**Least-squares fit.** The order and constant follow from ordinary least squares of
y = ln e on x = ln h over m levels: p = Sxy / Sxx and ln C = ȳ − p x̄. With the residual
sum of squares SSR and s² = SSR / (m − 2), the standard error of p is (s² / Sxx)^(1/2)
and the two-sided interval at confidence level γ is p ± t s_p, where t is the
1 − (1 − γ)/2 quantile of Student's t distribution with m − 2 degrees of freedom. An
exact power law has SSR = 0 and is reported as such. The interval is that of the
regression slope and measures the scatter of the levels about one power law.
Discretisation errors are deterministic, so it is not a confidence interval for the
asymptotic order: forward Euler on h = 2⁻³, …, 2⁻⁸ gives p = 1.014 with the 95 % interval
[1.005, 1.023], above the formal order, because the next term of the error expansion
bends the line. The coarsest levels of a sequence
are often outside the asymptotic range; `skip_coarsest` (or `--skip`) leaves that many of
them out of the fit, which needs at least three remaining levels. Excluded levels keep
their pairwise orders in the table and the figure.

**Three-grid procedure.** For a quantity φ on three grids h₁ < h₂ < h₃ with refinement
ratios r21 = h₂/h₁ and r32 = h₃/h₂, let ε21 = φ₂ − φ₁, ε32 = φ₃ − φ₂ and s = sign(ε32/ε21);
s < 0 indicates oscillatory convergence. The observed order solves

```
p ln(r21) = ln|ε32/ε21| + q(p),   q(p) = ln((r21^p − s) / (r32^p − s))
```

This equation has one positive root when |ε32/ε21| exceeds ln(r32)/ln(r21) for s > 0
(1 for a constant ratio) and 1 for s < 0. The root is ln|ε32/ε21| / ln(r) for a constant
ratio r and is found by bisection otherwise. At or below the threshold no positive order
exists (for a constant ratio, the differences between the grids do not shrink under
refinement) and the input is refused; so is input whose differences are so close to
round-off that the order is uncertain by more than half its value, with each value and
each refinement ratio known to a unit in its last place: a difference of one or two units
is always refused, since the true one may be zero. Celik et al. write
the equation with an absolute value and solve it by fixed-point iteration: the absolute
value gives such sequences a positive order, and the iteration diverges once r32 is well
above r21. Then

```
φ_ext  = (r21^p φ₁ − φ₂) / (r21^p − 1)
e_a    = |(φ₁ − φ₂) / φ₁|,            e_ext = |(φ_ext − φ₁) / φ_ext|
GCI21  = F_s e_a / (r21^p − 1),       GCI32 = F_s |(φ₂ − φ₃) / φ₂| / (r32^p − 1)
```

with the safety factor F_s = 1.25 that Celik et al. use for three grids. Under
oscillatory convergence φ_ext and the indices are still those of these formulas, which
assume a monotone error.

The report also gives the ratio GCI32 / (r21^p GCI21). For a monotone series it equals
|φ₁/φ₂| identically, because p is the order observed on the same three grids: three
levels determine the three unknowns φ_ext, C and p of φ(h) = φ_ext + C h^p exactly and
leave nothing over to test that model. For a sequence that converges to a limit other
than zero the ratio therefore approaches 1 whatever the range, and for a quantity that
vanishes like a power of h it approaches r21^(−p) (φ = h² at h = 0.1, 0.2, 0.4 gives
0.25); one that vanishes otherwise need not (φ = 0.01 h + 0.5 h⁴ on these grids gives
p = 3 and a ratio of 0.375, not 0.125). In no case does it
show whether the grids lie in the asymptotic range: q = 1 + 0.01 h + 0.5 h⁴ at
h = 0.1, 0.2, 0.4 gives p = 3 where the asymptotic order is 1, an extrapolated value of
1.0008 where the limit is 1, and a ratio of 0.99825. For an oscillatory series (s = −1)
the ratio equals |φ₁/φ₂| · tanh((p/2) ln r21) / tanh((p/2) ln r32), which is |φ₁/φ₂|
again at a constant refinement ratio; three levels fix the three unknowns of
φ₀ + C (−1)^k h_k^p as well, whose limit φ₀ is not φ_ext, so it is no test there either,
and its departure from
|φ₁/φ₂| at unequal ratios comes from the formulas of the indices, which keep r^p − 1
where the order equation has r^p + 1. What does
show the asymptotic range is the agreement of the observed order with the formal order
of the scheme, and a fourth level: the pairwise orders (error mode) or the three-grid
orders of successive triplets drift while the sequence is not yet in it.

The procedure follows Celik, Ghia, Roache, Freitas, Coleman and Raad, J. Fluids Eng.
130(7), 078001 (2008), doi:[10.1115/1.2960953](https://doi.org/10.1115/1.2960953), who
report the order, the extrapolated value, the two relative errors and the fine-grid
index. The grid convergence index is due to Roache, J. Fluids Eng. 116(3), 405–413
(1994), doi:[10.1115/1.2910291](https://doi.org/10.1115/1.2910291), and the index of the
medium grid and the ratio above follow that paper. With the formal order p_f of the
scheme, or an order observed on other grids, in place of the order observed on these
three, the ratio is the check of the asymptotic range that Roache describes: for a
monotone series it then equals |φ₁/φ₂| · |ε32/ε21| (r21^p_f − 1) / (r21^p_f (r32^p_f − 1)),
which is |φ₁/φ₂| r^(p − p_f) at a constant ratio r, and so differs from |φ₁/φ₂| exactly
when the observed order differs from the formal one.

`--formal-order P` (with `--quantity` only), or the key `formal_order` of `[fit]`, which
the option overrides, gives that formal order p_f. The ratio GCI32 / (r21^p_f GCI21) is
then evaluated with both indices at p_f, where the safety factor cancels:
|φ₁/φ₂| · |ε32/ε21| (r21^p_f − 1) / (r21^p_f (r32^p_f − 1)). At a constant ratio r it
is |φ₁/φ₂| r^(p − p_f). In the asymptotic range of a scheme of order p_f a monotone
series gives |φ₁/φ₂|, which is 1 unless the quantity itself tends to 0 (then it is
r21^(−p_f)); an oscillatory series gives
|φ₁/φ₂| tanh((p_f/2) ln r21) / tanh((p_f/2) ln r32), the same at a constant ratio and
another number at unequal ones. The report prints the ratio below the one at the observed
order, with that number for an oscillatory series, and the three-grid CSV holds p_f and
the ratio in the columns `formal_order` and `formal_ratio`, both `NaN` without a formal
order. From Julia, `asymptotic_ratio(grid, formal_order)` returns it for a
`grid_convergence` result. It carries the same information as the comparison of the
observed with the formal order, in the form of Roache's check.

**Richardson extrapolation.** Two solutions of a scheme of order p on grids with
refinement ratio r = h_coarse / h_fine combine into (r^p f_fine − f_coarse) / (r^p − 1),
which cancels the leading error term; `richardson_extrapolate` applies it to numbers and,
entry by entry, to arrays.

## Input

A CSV file with a header row and one row per level, in any order. The column `h` holds
the step sizes, which must be positive and distinct; every other column is a series,
numeric without missing cells.

```csv
h,L2,Linf
0.1,3.12e-3,6.05e-3
0.05,7.84e-4,1.53e-3
0.025,1.96e-4,3.84e-4
0.0125,4.91e-5,9.61e-5
```

## Library use

```julia
include("convergence/activate.jl")
using Convergence

# forward Euler for y' = -y, y(0) = 1, integrated to t = 1
function euler(h)
    y = 1.0
    for _ in 1:round(Int, 1 / h)
        y -= h * y
    end
    return y
end

estimate = convergence_study(h -> abs(euler(h) - exp(-1)), [0.1, 0.05, 0.025, 0.0125])
convergence_table(stdout, estimate)                 # order close to 1
fig = convergence_figure(estimate; reference_orders = [1])
```

For field solutions, `convergence_study(solve, exact, h; norm = :L2, measure = h -> h^2)`
evaluates `error_norm(solve(h), exact(h), norm; measure = measure(h))` at every step
size. `fit_order`, `pairwise_orders`, `grid_convergence` and `richardson_extrapolate`
take plain vectors and numbers; `extrapolated_estimate(h, values, grid)` tabulates the
levels of a quantity against the extrapolated value of a `grid_convergence` result.

## Figure

The figure has two panels sharing a logarithmic step-size axis. The upper panel shows
the error of every series on logarithmic axes with the fitted power law C hᵖ dashed over
the fitted range; levels left out of the fit are drawn as hollow markers. Reference
orders appear as dotted grey lines through the coarsest fitted point of the first
series, labelled with their slope at the fine end. The strip below shows the pairwise
orders at the finer step size of each pair, with the fitted order as a dashed guide; a
sequence that has not reached its asymptotic order shows as a drift away from it. The
legend above names each series with its fitted order and its standard error, printed with
as many decimals as the error needs (up to four; below that the order stands alone with
four, and alone with two when the fit is exact or has no interval); series differ by
colour and by marker. The x ticks sit
at the step sizes when there are at most eight of them between 10⁻³ and 10⁴ and their
labels fit side by side, at the 1, 2, 5 values or the decades otherwise.
`convergence_figure` draws under its own theme and leaves the active Makie theme as it
was.

## Configuration

`config.toml` next to the entry point is read by default; `--config FILE` replaces it and
the command-line options apply on top. Unknown keys are rejected, and a value of the
wrong type or out of bounds stops the tool with a message naming the key.

```toml
[fit]
confidence_level = 0.95  # float in (0, 1); level of the t-interval of the fitted order
skip_coarsest = 0  # integer >= 0; coarsest levels left out of the least-squares fit
safety_factor = 1.25  # float >= 1; safety factor of the grid convergence index
# formal_order = 2.0  # float > 0; formal order of the scheme, for the asymptotic ratio of --quantity; absent: not reported

[figures]
format = "pdf"  # one of: "pdf" | "png" | "svg"
width_mm = 86.0  # float in [60, 300] [mm]; printed figure width
px_per_unit = 5  # integer >= 1 [px/pt]; raster export only
fontsize_pt = 9.0  # float in [6, 14] [pt]; base font size
reference_orders = []  # list of reals > 0; slopes of the reference lines
xlabel = "Step size h"  # non-empty string; x-axis label
ylabel = "Error"  # non-empty string; y-axis label of the error panel
output_directory = "plots"  # path; relative to this tool

[output]
csv_directory = "data"  # path; relative to this tool
```

The CSV file has the columns `series, h, error, order, fitted`, one row per level of
every series; `order` is the pairwise order and is empty for the coarsest level. With
`--quantity` the `error` column holds |q − q_ext| and `fitted` marks the three levels of
the three-grid procedure, whose results go to the second file, one row per series,
oscillatory ones included, with the columns `series, h1, h2, h3, value1, value2, value3,
r21, r32, order, extrapolated, relative_error, extrapolated_relative_error, gci_fine,
gci_medium, asymptotic_ratio, oscillatory, safety_factor, formal_order, formal_ratio`:
fine, medium and coarse grid in that order, relative errors and indices as fractions.
`asymptotic_ratio` is the ratio GCI32 / (r21^p GCI21) of the report, printed there under
that formula; for a monotone series it equals |value1 / value2| by construction and is
no test of the asymptotic range (see Method). `safety_factor` is the factor F_s of the
two indices used for the run. `formal_order` is the formal order p_f of `--formal-order`
or `[fit].formal_order` and `formal_ratio` the same ratio with both indices at p_f, both
`NaN` without a formal order.

## Tests

```bash
julia test.jl convergence
```

The suite runs the static checks of Aqua and ExplicitImports on the package, from Julia
1.13 on also those of JET, together with the unit tests. The fit is compared with a
least-squares solve in extended precision and the three-grid procedure with the worked
example of Celik et al. (their Table 1).
