# figure-standard

A Makie theme for publication figures in which every length follows the font size, with
the canvas rule, the export at a printed width and the tick labels that go with it. The
package `FigureStandard` holds the theme; the tool renders a gallery of seven figures, one
per composition type, from synthetic data. The layout is the one I use for my own
figures: a 900 × 600 canvas with a base font size of 26, Computer Modern text, boxed axes
with inward ticks, a faint dashed grid, a frameless horizontal legend, and the palette of
Wong (2011, [doi:10.1038/nmeth.1618](https://doi.org/10.1038/nmeth.1618)).

```
figure-standard/
├── activate.jl                  # environment activation
├── config.toml                  # gallery: column widths, text floor, seed, format; validated on load
├── figure-standard.jl           # entry point of the gallery
├── Project.toml                 # package; Makie and Printf
├── README.md
├── gallery/
│   ├── activate.jl
│   ├── gallery.jl               # the seven figures, settings and command line
│   └── Project.toml             # CairoMakie, PairPlots, StableRNGs and the package by path
├── src/
│   ├── FigureStandard.jl        # module, exports, shared constants
│   ├── theme.jl                 # sizes, theme, markers, darker
│   ├── export.jl                # canvas, export scale, save_figure
│   └── ticks.jl                 # power-of-ten labels, logarithmic ticks, axis multiplier
└── test/
    ├── Project.toml             # CairoMakie, MathTeXEngine, Poppler_jll, the gallery's packages, Aqua, ExplicitImports, JET
    ├── gallery_tests.jl         # configuration, command line and an export of every gallery figure
    └── runtests.jl              # theme, canvas, export, tick labels, static QA
```

## Use in a project

The package is not registered and needs Julia 1.12 or later and Makie 0.24. A project
takes it from the repository through `[sources]` in its `Project.toml`:

```toml
[deps]
FigureStandard = "ff9eff92-f496-47a4-aa79-d9e305b749c8"

[sources]
FigureStandard = {url = "https://github.com/PaulGoG/scicomp-toolbox", subdir = "figure-standard"}
```

or adds it once from the REPL with
`Pkg.add(url = "https://github.com/PaulGoG/scicomp-toolbox", subdir = "figure-standard")`.
It depends on Makie alone; the backend is loaded by the caller, and loading the package
leaves the active theme as it is.

```julia
using CairoMakie, FigureStandard

fig = with_theme(theme_standard()) do
    fig = Figure(size = canvas_size(; strips = 1))
    ax = Axis(fig[1, 1]; yscale = log10, yticks = log_ticks(1.0e-8, 1.0e-2), ylabel = "Error")
    strip = Axis(fig[2, 1]; xlabel = "Step", ylabel = "Ratio")
    # ...
    fig
end
save_figure("convergence.pdf", fig; width_mm = 178)
```

## Theme

`theme_standard(; fontsize = 26)` returns a `Theme`; apply it with `set_theme!` or
`with_theme`. At the base font size it holds the values of the layout:

| Quantity | Value | In `standard_sizes()` |
| :--- | ---: | :--- |
| Base text | 26 | `fontsize` |
| Tick labels | 22 | `ticklabel` |
| In-axis annotations, the default of `text!` | 20.8 | `annotation` |
| Data lines | 3 | `line` |
| Reference and guide lines | 1.5 | `guide` |
| Markers | 14 | `marker` |
| Marker stroke | 1.5 | `stroke` |
| Edge of an area fill | 2.5 | `fill_edge` |
| Axis and colour bar spines | 1.5 | `spine` |
| Figure padding | 10 | `padding` |
| Row and column gap | 10 | `gap` |
| Axis and colour bar label padding | 8 | `labelpad` |

The lengths the layout does not name (tick size 5 and width 1, grid width 1, tick label
pads 2 and 4, the patches, gaps and padding of the legend, the width 12 and the ticks of
the colour bar) are Makie's defaults, written out. Every length is multiplied by
`fontsize / 26`, so a canvas and its font size scale together into the same picture.
With only the named lengths scaled, the rectangles of two axes, a colour bar and a legend
drift by up to 78 units between the font sizes 26 and 13 in the figure of the test
suite; with all of them scaled they agree to the rounding of a rectangle to whole units.
The suite asserts both: at most two units with the theme, more than ten without the
open lengths. It also compares the open lengths with the defaults of the Makie it runs
on, so a release that changes one of them shows.

The colour cycle is Makie's `wong_colors()`, the palette of Wong without black, and
`Scatter` and `ScatterLines` step through the seven `MARKERS` together with it, so two
series differ in shape as well as in hue. The stroke colour is not part of the cycle: a
cycled stroke would keep its own hue under a colour set by hand. `darker(color)` gives
the stroke of a marker or the edge of a fill in the same hue, and `FILL_ALPHA` is the
opacity of a fill:

```julia
sizes = standard_sizes()
scatter!(ax, x, y; color, strokecolor = darker(color))
band!(ax, x, low, high; color = (color, FILL_ALPHA))
lines!(ax, x, high; color = darker(color), linewidth = sizes.fill_edge)
hlines!(ax, [1.0]; color = :grey40, linestyle = :dash, linewidth = sizes.guide)
```

The theme covers `Axis`, `Legend`, `Colorbar`, the global line width and marker size,
the stroke of `Scatter` and `ScatterLines`, and the size of `text!`. Other blocks
(`PolarAxis`, `Axis3`) and the recipes that carry line widths of their own (`contour!`,
`boxplot!`) keep Makie's absolute defaults and take their sizes from `standard_sizes()`.

## Canvas and printed width

`canvas_size(; panels = 1, strips = 0, wide = false)` returns the canvas: 900 wide, or
1200 for a wide overview; 600 high, plus 350 for each further stacked main panel and 180
for each auxiliary strip.

Makie exports a vector figure at 0.75 pt per canvas unit, which makes a 900-unit canvas
238 mm wide. `save_figure(path, fig; width_mm)` exports at the scale that makes the
figure `width_mm` wide, so that it enters LaTeX at its natural size:

| Canvas width | Printed width | pt per unit | Base text | Tick labels | Annotations |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 900 | 86 mm | 0.271 | 7.0 pt | 6.0 pt | 5.6 pt |
| 900 | 178 mm | 0.561 | 14.6 pt | 12.3 pt | 11.7 pt |
| 1200 | 178 mm | 0.420 | 10.9 pt | 9.3 pt | 8.7 pt |

At a single column the layout falls under the 7 pt that `figure-audit` asks of the
smallest text. `legible_fontsize(width_mm; canvas_width = 900, min_font_pt = 7)` returns
the font size at which the annotations print at that floor, and never less than 26:
32.3 for 86 mm, where the base text then prints at 8.7 pt and the tick labels at 7.4 pt.
Exponents and subscripts are drawn at about two thirds of the text they belong to and
stay below the floor, at 4.6 to 4.9 pt here. `smallest = 0.8 * 0.66` asks the floor of
them as well; at 86 mm that is a font size of 48.9, more than a 900-unit canvas carries
well, and at 178 mm it is met at the base size.

```julia
fontsize = legible_fontsize(86)
with_theme(theme_standard(; fontsize)) do
    fig = Figure(size = canvas_size())
    # ...
    save_figure("spectrum.pdf", fig; width_mm = 86)
end
```

A figure whose canvas is already in points at the printed size, `Figure(size = (244, 163))`
under `theme_standard(; fontsize = 9)`, goes through the same call: the scale is read
from the canvas of the figure and comes out as one.

The format follows the extension: `.pdf`, `.svg` and `.eps` at `pt_per_unit(fig, width_mm)`,
`.png` at `px_per_unit(fig, width_mm; dpi = 300)`, which is never below four pixels per
unit. Cairo sizes a page in whole points, so the exported width lies within half a point
(0.18 mm) of the target. CairoMakie stamps a PNG with the size of its canvas at 96 units
per inch, 238 mm for 900 units whatever the scale; `save_figure` rewrites that entry
(the pHYs chunk), so the PNG, too, states the printed width. An existing file is kept
under the numbering of DrWatson's `safesave`: `name.pdf` becomes `name_#1.pdf`, and
earlier backups move up by one; `backup = false` replaces it. A directory at the target
is refused. The figure is written to a temporary file first, and a failed export leaves
the target untouched and no partial file behind. Within a DrWatson pipeline,
`safesave(plotsdir("name.pdf"), fig; pt_per_unit = pt_per_unit(fig, 86))` does the same
with DrWatson's own bookkeeping.

## Tick labels

`power_label(value; plain = false)` writes a positive magnitude under these rules, to
three significant digits:

| Value | Label | Rule |
| :--- | :--- | :--- |
| 10⁰, 10¹ | `1`, `10` | always written out |
| 5×10⁰, 2×10¹, 2×10⁻¹ | `5`, `20`, `0.2` | a product with 10⁻¹, 10⁰ or 10¹ is written out |
| 1×10⁵ | 10⁵ | a mantissa of one is dropped |
| 10⁻¹, 10², 2×10² | 10⁻¹, 10², 2×10² | exponent as a superscript, minus sign U+2212 |
| `plain = true` | `0.001`, `0.25`, `10000` | plain decimal, never computer notation |

`log_ticks(low, high)` returns the positions and labels of a logarithmic axis in the
form `Axis(...; yticks = log_ticks(low, high))` takes. Three decades or more are ticked at
the decades, thinned evenly to at most seven; a shorter range takes the 1–2–5 ladder,
without its 2× values where there would be more than seven ticks. Where fewer than two
values of the ladder fall inside, the ticks are linear and labelled with as many digits
as tell them apart (`1000` to `1005`, or 3.0×10⁻⁷ to 4.0×10⁻⁷). One style holds for the
whole axis: plain decimals while every tick lies within [10⁻³, 10⁴], powers of ten
otherwise, where an axis can then show 10⁻¹ next to `1` and `10`.

A linear axis far from unity takes a common factor out of its labels. The factor goes to
the end of the axis as a label of its own:

```julia
n = axis_multiplier(0, 8.0e-4)                         # -4; 0 within [10⁻³, 10⁴), never 1
ax = Axis(fig[1, 1]; ytickformat = multiplier_format(n))
Label(fig[1, 1, Top()], multiplier_label(n); halign = :left, fontsize = sizes.ticklabel)
```

Angular axes take Makie's own `MultiplesTicks(4, π, "π")`.

## Gallery

```bash
julia run.jl figure-standard --out-dir plots/gallery
julia run.jl figure-standard --out-dir plots/gallery --format png --only scaling --only field
julia run.jl figure-standard --list
```

`--out-dir` is required and is created; relative paths resolve against the working
directory. `--format` overrides `[output].format`, `--only NAME` selects figures and may
be repeated, `--config PATH` replaces `config.toml`. Existing files are kept as backups.
The exit status is 0 after a render, `--list` or `--help`, and 2 for an invalid argument
or configuration.

| Name | Composition | Canvas | Column | Font size |
| :--- | :--- | :--- | :--- | ---: |
| `time-series` | stacked dashboard: two panels and a strip, twin axis, event band, grouped legend | 1200 × 1130 | double | 26 |
| `scaling` | log–log data with theory line, fit and floor; ratio strip | 900 × 780 | single | 32.3 |
| `spectrum` | two families of curves, data and fit; result line between the panels; residual strip | 900 × 780 | single | 32.3 |
| `parameter-plane` | two classes in a plane with equal scales, axis multipliers, class fractions | 900 × 600 | single | 32.3 |
| `state-chart` | categories against an index; shape and colour as separate encodings | 1200 × 600 | double | 26 |
| `field` | heat map with colour bar, contours and a trajectory | 900 × 600 | single | 32.3 |
| `corner` | posterior corner plot with injected values (PairPlots) | 900 × 900 | double | 26 |

The data are synthetic and drawn from `StableRNG(seed)`. The two figures with equal
scales on both axes do not use `DataAspect()`, which would leave a third of the canvas
empty: the y-range is set, and the x-range follows from the shape the layout has given
the axis (`ax.scene.viewport[].widths`).

Exported as PDF and read by `figure-audit` at the width of their column, the three
double-column figures pass, with text between 8.7 and 14.7 pt. The single-column figures
meet the width, embed their fonts as subsets and print their annotations at 7.0 pt, but
`figure-audit` counts every glyph: an exponent or a subscript reads 4.7 to 5.0 pt
there, under the default floor of 7 pt. The colour bar of `field` is embedded as an image
one pixel wide, which the audit reports as a raster of low resolution.

`config.toml`, with the default of each key:

```toml
[print]
single_mm = 86.0  # single-column width [mm]; in [40, 400]
double_mm = 178.0  # double-column width [mm]; in [40, 400]
min_font_pt = 7.0  # annotation text at the printed size [pt]; in (0, 24]; with the widths: font size of every figure at most 34 units
dpi = 300  # resolution of a PNG at the printed width [dpi]; integer in [72, 2400]

[data]
seed = 20261127  # seed of the synthetic data; integer >= 0

[output]
format = "pdf"  # one of: "pdf" | "png" | "svg"
```

Unknown tables and keys, values of the wrong type and values outside the bounds are
errors naming the key. The figures are placed and inspected for font sizes up to 34
canvas units; a narrower column or a higher floor that asks for more is refused, since
labels would begin to touch (a 60 mm column asks for 46).

## Tests

```bash
julia test.jl figure-standard
```

The expected values come from outside the package: the theme of the layout written out
as a literal, the RGB table of Wong (2011), hand arithmetic for the export scales, and
the exported files read back with Poppler (page size, font names, embedding) and from
their headers (SVG, EPS, PNG). The suite also checks that the layout of a figure is the
same at three font sizes, and that it is not when only the named lengths are scaled.
The gallery is part of the suite: its configuration and command line, and an export of
every figure whose page width and fonts are read back. Static QA runs with Aqua,
ExplicitImports and JET.
