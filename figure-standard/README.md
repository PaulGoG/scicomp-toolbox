# figure-standard

A Makie theme for publication figures in which every length follows the font size, with
the canvas rule, the export at a printed width and the tick labels that go with it. The
package `FigureStandard` holds the theme; the tool renders a gallery of seven figures, one
per composition type, from synthetic data: [docs/gallery.md](docs/gallery.md). The layout
is the one I use for my own figures: a 900 × 600 canvas with a base font size of 26,
Computer Modern text, boxed axes with inward ticks, a faint dashed grid, a frameless
horizontal legend above the axes, and the palette of Wong (2011,
[doi:10.1038/nmeth.1618](https://doi.org/10.1038/nmeth.1618)). A figure is composed once
on that canvas and exported at the width it has in print; a narrower print is the same
picture, smaller.

```
figure-standard/
├── activate.jl                  # environment activation
├── config.toml                  # gallery: printed width, resolution, seed, format; validated on load
├── figure-standard.jl           # entry point of the gallery
├── Project.toml                 # package; Makie and Printf
├── README.md
├── docs/
│   ├── gallery.md               # the seven figures with their composition rules
│   ├── render.jl                # redraws the images of the page and writes their record
│   └── assets/                  # the images and PROVENANCE.toml
├── gallery/
│   ├── activate.jl
│   ├── gallery.jl               # the seven figures, settings and command line
│   └── Project.toml             # CairoMakie, PairPlots, StableRNGs and the package by path
├── src/
│   ├── FigureStandard.jl        # module, exports, shared constants
│   ├── theme.jl                 # sizes, theme, palette, markers, darker
│   ├── export.jl                # canvas, export scale, save_figure
│   ├── layout.jl                # canvas that follows its panels
│   └── ticks.jl                 # power-of-ten labels, logarithmic ticks, axis multiplier
└── test/
    ├── Project.toml             # CairoMakie, MathTeXEngine, Poppler_jll, the gallery's packages, Aqua, ExplicitImports, JET
    ├── gallery_tests.jl         # configuration, command line, an export of every gallery figure, the images of the page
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
save_figure("convergence.pdf", fig)                 # 165 mm wide
save_figure("convergence.pdf", fig; width_mm = 86)  # a journal column
```

## Theme

`theme_standard(; fontsize = 26)` returns a `Theme`; apply it with `set_theme!` or
`with_theme`. At the base font size it holds the values of the layout:

| Quantity | Value | In `standard_sizes()` |
| :--- | ---: | :--- |
| Base text: axis labels, legends | 26 | `fontsize` |
| Tick labels | 22 | `ticklabel` |
| In-axis annotations, the default of `text!` | 21 | `annotation` |
| Data lines | 3 | `line` |
| Fitted and model curves beside their data | 2 | `fit` |
| Reference and guide lines | 1.5 | `guide` |
| Markers | 14 | `marker` |
| Marker stroke | 1.5 | `stroke` |
| Edge of an area fill | 2.5 | `fill_edge` |
| Axis and colour bar spines | 1.5 | `spine` |
| Figure padding | 10 | `padding` |
| Row and column gap | 10 | `gap` |
| Axis and colour bar label padding | 8 | `labelpad` |

Around these the theme sets the lengths Makie would otherwise fix at its own font size:

| Block | Set by the theme |
| :--- | :--- |
| Figure | padding 28 on the right: half of the last tick label of the x-axis reaches past the frame, and the layout does not measure it. That holds a label up to 56 units wide, such as `10000` or `10⁻⁵`; a wider one at the very end of the axis, such as `5×10⁻⁵`, needs the limit moved beyond the last tick or more padding |
| Axis | ticks 9 long and 1.5 wide, the weight of the spines; tick-label pads 5 (x) and 6 (y) |
| Legend | no padding, patches 35 × 20 (long enough to tell a dashed line from a solid one), row gap 4, group gap 30, the title of a group to its left |
| Colour bar | 18 wide, ticks 1.5 wide |

Grid width and the title gap of an axis, the patch-label, column and title gaps of the
legend, its frame width, and the tick size and tick-label pad of the colour bar are
Makie's defaults, written out.
Every length is multiplied by `fontsize / 26`, so a canvas and its font size scale
together into the same picture. With only the named lengths scaled, the rectangles of two
axes, a colour bar and a legend drift by tens of units between the font sizes 26 and 13
in the figure of the test suite; with all of them scaled they agree to the rounding of a
rectangle to whole units. The suite asserts both: at most two units with the theme, more
than ten with the named lengths alone. It also compares the lengths left to Makie with
the defaults of the Makie it runs on, so a release that changes one of them shows.

`PALETTE` holds eight colours: the seven of Wong without black, in the order of Makie's
`wong_colors()`, and a dark grey. Black stays out of the cycle, for model curves and
thresholds. `Scatter` and `ScatterLines` step through the palette and the seven `MARKERS`
together. Among the first seven series every colour and every marker occurs once, so
they differ in shape as well as in hue; eight against seven gives 56 distinct pairs
before one repeats. The stroke colour is not part of the cycle: a cycled
stroke would keep its own hue under a colour set by hand. `darker(color)` gives the
stroke of a marker or the edge of a fill in the same hue, and `FILL_ALPHA` is the opacity
of a fill:

```julia
sizes = standard_sizes()
blue, orange = PALETTE
scatter!(ax, x, y; color = blue, strokecolor = darker(blue))
lines!(ax, x, model; color = darker(blue), linestyle = :dash, linewidth = sizes.fit)
band!(ax, x, low, high; color = (orange, FILL_ALPHA))
lines!(ax, x, high; color = darker(orange), linewidth = sizes.fill_edge)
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

A panel whose shape is prescribed, such as a plane with equal scales on both axes, does
not fit a canvas chosen beforehand: inside a fixed canvas the panel shrinks and leaves
the rest empty. `size_to_panels!(fig, row => height, ...)` fixes the height of the listed
layout rows and resizes the canvas to what its layout then measures, at the width it has.
Every row of axes is listed, since a row left open would take up the change in place of
the canvas, and such a call is refused; rows of legends and labels have the height of
their content and are left out:

```julia
limits!(ax, -3, 3, -2, 2)                    # equal scales: six units by four
width = ax.scene.viewport[].widths[1]
size_to_panels!(fig, 2 => width * 4 / 6)     # the axis is in row 2
```

Makie exports a vector figure at 0.75 pt per canvas unit, which makes a 900-unit canvas
238 mm wide. `save_figure(path, fig; width_mm = 165)` exports at the scale that makes the
figure `width_mm` wide, so that it enters LaTeX at its natural size. The default,
`PRINT_WIDTH_MM`, is 6.5 in, the text width of a single-column manuscript, and the width
the layout is composed for. A journal column is a narrower width given explicitly. The
layout is not changed for it: text, lines and markers keep their proportions, and the
figure is the same picture, smaller.

| Canvas width | Printed width | pt per unit | Base text | Tick labels | Annotations |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 900 | 165 mm | 0.520 | 13.5 pt | 11.4 pt | 10.9 pt |
| 1200 | 165 mm | 0.390 | 10.1 pt | 8.6 pt | 8.2 pt |
| 1200 | 178 mm | 0.420 | 10.9 pt | 9.3 pt | 8.8 pt |
| 900 | 86 mm | 0.271 | 7.0 pt | 6.0 pt | 5.7 pt |

Exponents and subscripts are drawn at about two thirds of the text they belong to. At
165 mm they stay above 7 pt on the 900-unit canvas; at a single column of 86 mm the tick
labels are at 6 pt and their exponents near 4 pt. Where a journal states a smallest type
size, `legible_fontsize(width_mm; canvas_width = 900, min_font_pt = 7)` returns the font
size at which the annotations print at that size, never less than 26: 32.0 for 86 mm.
Every length of the theme follows the font size, so at that size lines, markers, ticks,
gaps and padding grow by the same factor (1.23 at 86 mm) on the same canvas; a figure
drawn for it needs its own check for collisions.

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

`log_ticks(low, high; style = :auto)` returns the positions and labels of a logarithmic
axis in the form `Axis(...; yticks = log_ticks(low, high))` takes:

| Range | Ticks |
| :--- | :--- |
| three or more decades inside | the decades, thinned evenly in the exponent to at most seven |
| at most two decades inside | 1, 2 and 5 times the decades, at most eight ticks: `2, 5, 10, 20, 50, 100, 200, 500` |
| fewer than three of those inside | linear ticks, labelled with as many digits as tell them apart (`1000` to `1005`, or 3.0×10⁻⁷ to 4.0×10⁻⁷) |

One style holds for the whole axis: plain decimals when every tick lies within
[10⁻³, 10⁴] and the ticks span at most four decades (`0.01, 0.1, 1, 10, 100`), powers of
ten otherwise. On an axis of decades in powers, 10⁻¹ keeps its exponent beside `1` and
`10`; where the axis also carries `0.2` and `0.5`, it reads `0.1` like them. The sibling
figures of a set share one style whatever their data: `style = :plain` or `:power` fixes
it.

A linear axis far from unity takes a common factor out of its labels. The factor goes to
the end of the axis as a label of its own:

```julia
sizes = standard_sizes()
n = axis_multiplier(0, 8.0e-4)                         # -4; 0 within [10⁻³, 10⁴), never 1
ax = Axis(fig[1, 1]; ytickformat = multiplier_format(n))
Label(fig[1, 1, Top()], multiplier_label(n); halign = :left, fontsize = sizes.ticklabel)
```

Angular axes take Makie's own `MultiplesTicks(4, π, "π")`.

## Gallery

The seven figures, with the rules each one follows, are shown in
[docs/gallery.md](docs/gallery.md).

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

| Name | Composition | Canvas |
| :--- | :--- | :--- |
| `time-series` | stacked dashboard: two panels and a strip, twin axis, event band, grouped legend | 1200 × 1130 |
| `scaling` | log–log data with theory line, fit and floor; ratio strip | 900 × 780 |
| `spectrum` | two families of curves, data and fit; result line between the panels; residual strip | 900 × 780 |
| `parameter-plane` | two classes in a square plane with equal scales, axis multipliers, class fractions in the legend | 900 × 941, from the panel |
| `state-chart` | categories against an index; shape and colour as separate encodings | 1200 × 600 |
| `field` | heat map with colour bar, contours and a trajectory, equal scales | 900 × 547, from the panel |
| `corner` | posterior corner plot with injected values (PairPlots) | 900 × 900 |

The data are synthetic and drawn from `StableRNG(seed)`. Every figure is drawn at the
base font size and exported at the one printed width of the configuration. The two
figures with equal scales start on the 900 × 600 canvas and take their height from the
panel through `size_to_panels!`.

Exported as PDF and read by `figure-audit --width 165`, six of the seven figures pass:
the width is met, the fonts are embedded as subsets, and no glyph is below 7 pt. `field`
passes with a warning: Makie embeds the gradient of a colour bar as an image one pixel
wide, which the audit reports as a raster of low resolution.

`config.toml`, with the default of each key:

```toml
[print]
width_mm = 165.0  # printed width of every figure [mm]; in [40, 400]
dpi = 300  # resolution of a PNG at the printed width [dpi]; integer in [72, 2400]
max_megapixels = 100.0  # largest PNG the gallery writes [megapixels]; in (0, 1000]

[data]
seed = 20261127  # seed of the synthetic data; integer in [0, 2^63 - 1]

[output]
format = "pdf"  # one of: "pdf" | "png" | "svg"
```

Unknown tables and keys, values of the wrong type and values outside the bounds are
errors naming the key. A PNG holds four bytes per pixel in memory while it is drawn, so
with the format `png` a width and a resolution that ask for more than `max_megapixels`
are refused before anything is drawn: at the defaults the largest image is 25
megapixels, at 400 mm and 2400 dpi it would be 1571.

`julia figure-standard/docs/render.jl` redraws the images of the gallery page at 4/3
pixel per canvas unit and writes `docs/assets/PROVENANCE.toml` with the commit, the
SHA-256 of the drawing sources (`src/*.jl`, `gallery/gallery.jl`, `config.toml`) and the
seed they were drawn from, the version of every package loaded to draw them, and the size
and SHA-256 of every file. The test suite compares the images with that record and the
recorded digest with the sources as they are: after any edit of those files the images
are drawn again from the committed tree.

## Tests

```bash
julia test.jl figure-standard
```

The expected values come from outside the package: the base of the layout written out as
a literal theme and a table of lengths, the RGB table of Wong (2011), hand arithmetic for
the export scales, tick positions and labels worked out by hand from the rules above, and
the exported files read back with Poppler (page size, font names, embedding) and from
their headers (SVG, EPS, PNG). The suite also checks that the layout of a figure is the
same at three font sizes, and that it is not when only the named lengths are scaled.
The gallery is part of the suite: its configuration and command line, every figure drawn
at the standard layout with its legend inside the canvas, the equal scales of the two
fitted figures, an export of every figure whose page width and fonts are read back, and
the images of the gallery page against their record. Static QA runs with Aqua and
ExplicitImports, and with JET from Julia 1.13 on.
