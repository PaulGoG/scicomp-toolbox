# figure-standard

A Makie theme for publication figures in which every length follows the font size, with
the canvas rule, the export at a printed width and the tick labels that go with it. The
package `FigureStandard` holds the theme; the tool renders a gallery of eight figures, one
per composition type and one for panels side by side, from synthetic data:
[docs/gallery.md](docs/gallery.md). The layout
is the one I use for my own figures: a 900 × 600 canvas with a base font size of 26,
Computer Modern text, boxed axes with inward ticks, a faint dashed grid, a frameless
horizontal legend above the axes, and the palette of Wong (2011,
[doi:10.1038/nmeth.1618](https://doi.org/10.1038/nmeth.1618)). A canvas is composed for a
printed width, 130 mm for the 900 units, at which its type prints at the body and caption
sizes of a manuscript; a journal column, a wide text block and a slide have canvases of
their own.

```
figure-standard/
├── activate.jl                  # environment activation
├── config.toml                  # gallery: resolution, seed, format; validated on load
├── figure-standard.jl           # entry point of the gallery
├── Project.toml                 # package; Makie and Printf
├── README.md
├── docs/
│   ├── gallery.md               # the eight figures with their composition rules
│   ├── render.jl                # redraws the images of the page and writes their record
│   └── assets/                  # the images and PROVENANCE.toml
├── gallery/
│   ├── activate.jl
│   ├── gallery.jl               # the eight figures, settings and command line
│   └── Project.toml             # CairoMakie, PairPlots, StableRNGs and the package by path
├── src/
│   ├── FigureStandard.jl        # module, exports, shared constants
│   ├── theme.jl                 # sizes, theme, palette, markers, darker
│   ├── export.jl                # canvas, printed width, export scale, save_figure
│   ├── layout.jl                # canvas that follows its panels, legend, labels and margins fitted
│   ├── inspect.jl               # ink of the text, layout findings
│   └── ticks.jl                 # power-of-ten labels, logarithmic ticks, axis multiplier
└── test/
    ├── Project.toml             # CairoMakie, MathTeXEngine, Poppler_jll, the gallery's packages, Aqua, ExplicitImports, JET
    ├── gallery_tests.jl         # configuration, command line, an export of every gallery figure, the images of the page
    └── runtests.jl              # theme, canvas, printed width, export, legend, tick labels, static QA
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
save_figure("convergence.pdf", fig)                  # 130 mm wide, the width of the canvas
save_figure("convergence.pdf", fig; width_mm = 120)  # another width within its band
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
| Figure | padding 28 on the right: half of the last tick label of the x-axis reaches past the frame, and the layout does not measure it. That holds a label up to 56 units wide, such as `10000` or `10⁻⁵`; a wider one at the very end of the axis, such as `5×10⁻⁵`, needs the limit moved beyond the last tick or more padding. Padding 13 at the top: half of a tick label of digits at the upper end of a y-axis reaches 8 units above the frame, and 5 are kept clear above it; an exponent stands higher |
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

LaTeX scales a vector figure as a whole, so the size of its type beside the text of the
page is settled by the canvas it was drawn on and the width it is included at:

    printed size [pt] = size [units] × printed width [mm] × (72 / 25.4) / canvas width [units]

A canvas is therefore composed for a printed width, at `UNITS_PER_MM = 900 / 130` canvas
units per millimetre. At that scale the base text of 26 units prints at 10.6 pt, tick
labels at 9.0 pt and annotations at 8.6 pt, the body and caption sizes of the journal and
thesis classes. `canvas_size` returns the canvas of a width, `slide_size` that of a slide:

| Call | Canvas | Composed for | Where |
| :--- | :--- | ---: | :--- |
| `canvas_size()` | 900 × 600 | 130 mm | text width of a single-column journal or of a thesis page |
| `canvas_size(; wide = true)` | 1200 × 600 | 173 mm | both columns of a two-column journal, a wide text block |
| `canvas_size(; column = true)` | 600 × 450 | 87 mm | one column of a two-column journal |
| `canvas_size(; width_mm = 110)` | 762 × 572 | 110 mm | any other width |
| `slide_size()` | 900 × 500 | 130 to 140 mm | a 16:9 slide under a one-line title |
| `slide_size(; aspect = 4 // 3)` | 750 × 560 | 108 mm | a 4:3 slide under a one-line title |

The first main panel is 600 high, or three quarters of the width on a canvas narrower
than 800 units; `panels` adds 350 for each further stacked main panel and `strips` 180
for each auxiliary strip, since those heights belong to the type and not to the width.
`print_width(fig)` is the width a canvas is composed for. `print_width_band(fig)` is the
range of widths at which its base text stays at 12 pt or less, its tick labels at 8 pt
or more (IOP Publishing and Springer ask for text of 8 to 12 pt at the final size of a
figure) and the exponents of the tick labels, drawn at two thirds of them, at 5.5 pt or
more, the floor [`figure-audit`](../figure-audit/) holds sub- and superscripts to. The
exponents set the narrow end, where the tick labels are at 8.3 pt: 120 to 147 mm for the
canvas of 900 units, 160 to 195 mm for 1200 and 80 to 98 mm for 600, which is the room
for adjusting the width in the manuscript. For a figure the sizes are those of the strings
it shows, whatever they belong to: tick labels, axis labels, titles, legend entries and
titles, the labels of colour bars, `Label` blocks and the text drawn inside its axes, the
largest of them in place of the base text and the smallest in place of the tick labels.
A string counts by its largest glyph, so that an exponent or a subscript does not lower
its size; a part of rich text set smaller, after a title or as a line of its own, counts
by its own size. What is hidden or empty does not count, and the band is right for a figure drawn
outside the theme as well. Annotations at the 21 units of the theme
move the narrow end to 126 mm on 900 units, 168 mm on 1200 and 84 mm on 600. Stricter
rules narrow it further: APS asks for numerals at least 2 mm high, which Computer Modern
reaches at 8.8 pt (127 mm on 900 units), and Elsevier for sub- and
superscripts of 6 pt (131 mm).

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

The canvas has to be wide enough for what it holds: a figure in which labels and legends
leave an axis less than 10 units wide is refused, since no height mends that; a column
made narrow on purpose is not. The heights given here set the shape of a panel as an
aspect does, and the two are not combined: a row that is given a height holds no axis
with a locked aspect, whose frame would follow the height in width as well, and no row
or column of the figure has an `Aspect` size. A panel with a locked aspect stands in a
row of its own with a height of its own, which is left out of the call. A figure in which
a locked aspect holds a frame under 10 units is refused wherever the axis stands.
On such a figure the layout of Makie 0.24 can also fail to come to rest when the canvas
is resized ([Makie.jl#5939](https://github.com/MakieOrg/Makie.jl/issues/5939)), which
ends the session. The width is chosen first, with `canvas_size`, and the rows are sized
then.

A legend set in one row can be wider than a narrow canvas. `fit_legend!(fig, legend)`,
called once the legend and the axes are in place, leaves a legend that fits as it is,
sets a grouped legend that does not as one row per group, and wraps the entries of a
plain one into rows:

```julia
fig = Figure(size = canvas_size(; column = true, strips = 1))
# ... axes and plots ...
legend = Legend(fig[1, 1], elements, labels, group_titles)
fit_legend!(fig, legend)
```

Makie exports a vector figure at 0.75 pt per canvas unit, which makes a 900-unit canvas
238 mm wide. `save_figure(path, fig)` exports at the width the canvas is composed for, so
that the file enters LaTeX at its natural size, and `width_mm` gives another width. A
width outside the band is exported all the same, with a warning that states what the
largest and the smallest lettering come to, the annotations inside the axes counted:

```
Warning: spectrum.pdf: at 165.00 mm the canvas of 900 units prints its largest lettering
at 13.51 pt and its smallest at 10.91 pt; between 125.99 and 146.54 mm the largest stays
at 12 pt or less, the smallest at 8 pt or more and its exponents at 5.5 pt or more
```

| Canvas width | Printed width | pt per unit | Base text | Tick labels | Annotations | Exponents |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 900 | 130 mm | 0.409 | 10.6 pt | 9.0 pt | 8.6 pt | 5.9 pt |
| 1200 | 173 mm | 0.409 | 10.6 pt | 9.0 pt | 8.6 pt | 5.9 pt |
| 600 | 87 mm | 0.409 | 10.6 pt | 9.0 pt | 8.6 pt | 5.9 pt |
| 900 | 165 mm | 0.520 | 13.5 pt | 11.4 pt | 10.9 pt | 7.5 pt |
| 900 | 86 mm | 0.271 | 7.0 pt | 6.0 pt | 5.7 pt | 3.9 pt |

The last two rows are a canvas at the wrong width: above the body text of the page at
165 mm, and below every publisher's floor in a journal column, for which the canvas of
600 units is the one to draw on. Exponents and subscripts are drawn at about two thirds
of the text they belong to.

### In a manuscript

The figure enters at the width it was exported at, without scaling by `\includegraphics`:
the inclusion width is given to `save_figure` as `width_mm`, on the canvas whose band
holds it. Widths in fixed centimetres that differ from figure to figure give one document
type of several sizes. For the classes I measured:

| Class | Text width | Column | Canvas, and the `width_mm` to export at |
| :--- | ---: | ---: | :--- |
| IOP `iopjournal` | 153 mm | | 900 at 130 mm (`0.85\textwidth`); `canvas_size(; width_mm = 153)` for the full width |
| REVTeX 4.2, reprint | 179 mm | 86.5 mm | 600 at 86.5 mm in a column; 1200 at 179 mm in `figure*` |
| Elsevier `elsarticle`, 5p | 183.5 mm | 88.6 mm | 600 at 88.6 mm in a column; 1200 at 183.5 mm in `figure*` |
| Elsevier `elsarticle`, 3p | 164.5 mm | | 900 at 131.6 mm (`0.8\textwidth`); 1200 at 164.5 mm |
| Springer `sn-jnl`, two columns | 160 mm | 76 mm | `canvas_size(; width_mm = 76)` in a column, which is 84 mm in the printed journal; `canvas_size(; width_mm = 160)` for the full width |
| Rom. J. Phys., Rom. Rep. Phys. | 129.7 mm | | 900 at 129.7 mm |
| `scrbook`, 11 pt and 12 pt | 147 mm, 157.5 mm | | 900 at 130 mm (`0.88\textwidth` and `0.83\textwidth`) |
| `memoir`, 11 pt and 12 pt | 129.7 mm, 134.6 mm | | 900 at the text width |
| beamer, 16:9 and 4:3 | 140 mm, 108 mm | | `slide_size()` at 140 mm and `slide_size(; aspect = 4 // 3)` at 108 mm |

Plots enter as vector PDF; a PNG is for an image that is one. Two cases of one quantity
are drawn as two panels of one canvas, with a shared axis and one legend, and not as two
subfigures at half the text width: a subfigure 64 to 78 mm wide would need a canvas of
440 to 540 units, on which the layout no longer holds its legends and labels. The last
figure of the [gallery](docs/gallery.md) is such a pair. A full-width figure higher than
1.1 times its width leaves no room for a caption on a page of 130 mm text width.

### A journal that states a smallest type size

`legible_fontsize(width_mm; canvas_width = 900, min_font_pt = 7)` is for a figure that
must keep its canvas at a width below its band: it returns the font size at which the
annotations print at `min_font_pt`, never less than 26, 32.0 for a 900-unit canvas at
86 mm. Every length of the theme follows the font size, so at that size lines, markers,
ticks, gaps and padding grow by the same factor (1.23 at 86 mm) on the same canvas; a
figure drawn for it needs its own check for collisions, and `column = true` is the
simpler way to a column. `save_figure` warns for such a figure: its tick labels print at
7.3 pt and its annotations at 7.0 pt, below the 8 pt of the band.

```julia
fontsize = legible_fontsize(86)
with_theme(theme_standard(; fontsize)) do
    fig = Figure(size = canvas_size())
    # ...
    save_figure("spectrum.pdf", fig; width_mm = 86)
end
```

A figure whose canvas is already in points at the printed size, `Figure(size = (244, 163))`
under `theme_standard(; fontsize = 10)`, is exported with `width_mm = 86`: the scale is
read from the canvas of the figure and comes out as one, with the base text at 10 pt and
the tick labels at 8.5 pt.

### Formats and existing files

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
`safesave(plotsdir("name.pdf"), fig; pt_per_unit = pt_per_unit(fig, print_width(fig)))`
does the same with DrWatson's own bookkeeping.

## Layout checks

Three functions finish a figure once its plots, legend and panel heights are in place.
`align_labels!(fig)` gives axes whose frames share the edge on which their axis stands
the tick-label space of the widest among them, so that the axis labels of stacked panels
stand on one line whatever the width of their tick labels; colour bars that share the
edge on which their ticks stand are treated alike. An axis whose tick labels or axis
label are hidden on that side, or whose label is empty, is left out, and so are two axes
over the same frame that stand on the same side, whose labels would be set on one
another. An inset is aligned with the other insets of its axis only, whatever that axis
carries on the side; an axis without spines and tick labels, laid behind panels for a
label they share, does not count as one around them. Above an x-axis at the top, a title counts like the label: the
titles of panels in a row then stand on one line although their tick labels differ in
height. Edges count as one when they follow each other within a canvas unit.
A space given to an axis before is never reduced. What then stands on one line is the
side of the labels towards their frames; labels longer than their panels then lie on one
another, which the check below reports. The tick-label space is what differs between
panels drawn under one theme; an axis whose label padding, tick size or spine width was
changed by hand stands off by that difference. The space the function sets no longer
follows the ticks, so it is called once limits and ticks are final.

`fit_margins!(fig)` widens the padding of the figure until the ink of no string outside
the axes, a tick label, an axis label, a legend entry or a label, and no line, marker or
fill of a legend, comes closer to the edge of the canvas than `margin`. The marks of a
legend count like its labels because they stand beside them: a legend of its own width
over open columns moves with the padding, and the labels alone could be kept within the
margin while a mark left the canvas. The blank in the box of a legend asks for no room.
The default is half the padding of the theme, 5 units
at the base size. The standard layout leaves it for tick labels of plain numbers, with
its padding of 13 at the top and 28 on the right; a label with an exponent at the upper
end of a y-axis, a last tick label of the x-axis wider than 46 units or a rotated one is
given room.
The sides are taken one after the other. A string attached to its panel moves by what is
added on its side, one centred on the panel, such as a title wider than it, by half of
that, and the function scales its next step by what the last one achieved. A canvas
whose rows have fixed heights, after `size_to_panels!`, grows in height by what is added
above and below once the room it has is used, keeps its width and never becomes lower.
Padding is never reduced, and a widening that does not bring its string in is taken
back, padding and canvas as they were: a label wider than the canvas cannot be given
room by padding and is left to the check below, while the sides that could be helped
keep their room. A block of set width, an axis given one or one in columns of `Fixed`
size, stands in the middle of what the padding leaves it, so that padding added on one
side moves it towards the other by half of that: a widening that moves the frame of an
axis, or a colour bar, further beyond the canvas than it was is taken back as well. A
string beside such a block is served while the frame has room to move; one that needs
more is set aside and left to the check below. What moves with such a block can be a
string too, the tick labels of a colour bar beside it: where the left and right sides,
or the bottom and top ones, have been gone over and a string that stood whole on the
canvas is cut by its edge, or a frame ends further beyond the canvas, both get back the
padding they had. So they do where a string only loses the margin it kept, unless one that
was cut on these sides is whole now. Room is not bought with the
panels either: no widening takes an axis below the share `least_panel`, half by default,
of the width and height it has without padding, nor below 10 units at the base size
whatever the share. A title too long for where its panel can
stand, or the titles of two panels side by side that are longer than their panels, would
come inside the canvas only with the panels pressed to nothing. Such a string is set
aside and left to the check below; the strings beside it, a tick label that ends beyond
the edge, are still given their room. A string all but served, with at most a unit left
when a widening would press an axis, keeps what it was given. Of two strings that cannot
both be served, such as those two titles, one is at most; where the room serves neither
alone, both are left. The function goes over the figure until that changes nothing, so
that a second call finds nothing to do; the numbers of its rounds are bounded, and a
figure still changing at the bound is left as the last pass made it. A figure whose
canvas is too small for what it
holds, so that an axis is left less than 10 units wide or high at the base size, is
refused with an `ArgumentError` and left as it is: it needs a larger canvas or fewer
panels, not padding. An axis given a small size of its own, or one in a row or column
of fixed size, is not refused; a frame that a locked aspect holds under 10 units, in the
dimension it takes from the other one, is. No widening takes more at a time than the
axis with the least to give could give by itself: on a figure whose axes are collapsed
on the way the layout of Makie 0.24 can fail to come to rest
([Makie.jl#5939](https://github.com/MakieOrg/Makie.jl/issues/5939)). A figure in which
one size follows another is left as it is, padding and canvas: there a wider padding or
a canvas raised to the height of its rows can leave an axis a unit wide, or the canvas
grows with every call. That holds for a row or column of `Aspect` size, at any depth;
for a `Label` in the layout that is wrapped to its width (`word_wrap = true`), whose
height follows the width of its column; for an `Axis` in the layout whose limits follow
its frame (`autolimitaspect`), whose tick labels change with its height; and for a row
of the layout of the figure, or a gap between two of its rows, of `Relative` size, which
follows the canvas while the canvas follows its rows. A label or an axis placed by a
bounding box of its own, as an inset can be, stands in no cell and does not count. Rows
sized in proportion to one another, `Auto(ratio)`, or by fixed heights, with gaps of
fixed size, are served, and so is a `Relative` row in a layout
nested in that of the figure. Of what is left out there `layout_findings` reports the
strings outside the axes and the legends that reach beyond the canvas, not a frame that does, nor a
string inside it. A canvas lower than its rows takes their height by following what the
layout measures, for up to four steps, and is at rest where the layout measures no more
than the canvas has. Where it does not come to rest, the figure is left as it is,
padding and canvas, with its strings beyond the canvas reported: beside an open row, a
row under half a unit high is held at one unit by the layout, which then measures a unit
more than any canvas has; and under a fixed row higher than the canvas, open rows of
very unequal shares leave their least height a unit of canvas at a time, shares of 1 to
4 at the second step, shares of 1 to 16 not within four. The axes counted are those the
figure holds among its blocks. A block made on the scene of the figure and put into a
cell by hand (`ax = Axis(fig.scene); fig[1, 2] = ax`) is not among them: a figure with
such a block is left as it is as well, and `size_to_panels!` refuses it.

`layout_findings(fig; clearance = 0)` measures the figure as drawn and returns a
`LayoutFinding` for each defect, with its `kind`, a `message` naming the strings and the
axis (counted from 1 among the axes of the figure) and the `box` of the place in canvas
units:

| Kind | Finding |
| :--- | :--- |
| `:canvas` | the ink of a string outside the axes, or a line, marker, fill or frame of a legend, reaches beyond the canvas |
| `:frame` | the ink of a string drawn inside an axis reaches beyond its frame, where it is cut |
| `:marker` | markers whose centres lie inside the frame or on it are cut by it, counted per axis |
| `:text` | the ink of two strings overlaps; strings inside two axes are not compared unless the two share a frame |
| `:data` | a string inside an axis, or a legend that reaches into the frame, is on a line or on markers of that axis or of a twin over the same frame, one finding per axis |

`clearance` is the distance in canvas units asked between two ink boxes and between ink
and a line or a marker; at 0 only an overlap counts. An overlap counts from half a unit
of depth, so a dash or a minus sign set on a word is found however thin its ink.
`save_figure` runs the check before it writes and reports what is left in one warning
that quotes the first five messages; `check = false` leaves it out. In a figure the calls
come in this order:

```julia
using CairoMakie, FigureStandard

fig = with_theme(theme_standard()) do
    fig = Figure(size = canvas_size(; strips = 1))
    t = range(0, 10; length = 200)
    signal, model = sin.(t), 0.98 .* sin.(t)
    ax = Axis(fig[2, 1]; ylabel = "Amplitude")
    strip = Axis(fig[3, 1]; xlabel = "Time t [s]", ylabel = "Residual")
    hidexdecorations!(ax; grid = false, ticks = false)
    linkxaxes!(ax, strip)
    lines!(ax, t, signal; label = "Data")
    lines!(ax, t, model; linestyle = :dash, label = "Fit")
    lines!(strip, t, signal .- model)
    legend = Legend(fig[1, 1], ax)
    fit_legend!(fig, legend)
    size_to_panels!(fig, 2 => 420, 3 => 150)
    align_labels!(fig)   # "Amplitude" and "Residual" on one line
    fit_margins!(fig)
    fig
end
layout_findings(fig; clearance = 4)  # the full list, with 4 units asked between ink and data
save_figure("signal.pdf", fig)       # warns about what is left
```

The check measures each string by the rectangle of its ink, turned as the string is: the
outlines of its glyphs, with half the width of a stroke drawn around them
(`strokewidth`), and the strokes of fractions and roots, exact to about a canvas unit, so
that tick labels turned by 45° are judged by their own rectangles and not by the boxes
around them. Data are the lines and line segments of positive width, widened
by half their width and cut where their stroke ends at the frame of their axis, and the
markers of scatter plots, by their outline in each direction and half their stroke, as
far as the frame leaves them. Markers drawn hollow, a transparent face inside a stroke,
count like filled ones. A legend inside an axis counts by its box, the gaps between its
entries included. Not looked at are filled areas, heat maps, images, the grid, what is
hidden or drawn fully transparent, face and outline, down to the single string of a text
plot and the part of a rich text set in a transparent colour, text and markers sized in data
units, the turn and the offset of markers, lines and markers placed in another space
than that of the data, and text inside other kinds of axes than `Axis`: an annotation
over a band or a heat map is not reported. An inset is judged on its own, since what
lies under it may be covered by it; an axis and its twin are judged together. Of an
annotation that leaves its frame only the part inside it is compared with the rest, by
the box around it when it is turned, and one wholly outside its frame counts against
nothing. Several lines under one annotation are one finding. The check costs about a
second on a figure of a million points. Should it fail on a figure, `save_figure` says
so in a warning and exports all the same.
The functions read parts of Makie that are not public API
(glyph collections and their boxes, the projection of a scene, the padding of the
layout); the version of Makie is bounded in `[compat]`, and the tests pin what they rely
on.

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
`10`; where the axis also carries 2× or 5× values, it reads `0.1` like them. The sibling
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

The eight figures, with the rules each one follows, are shown in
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
| `comparison` | two panels side by side with a shared axis and one legend | 1200 × 600 |

The data are synthetic and drawn from `StableRNG(seed)`. Every figure is drawn at the
base font size and exported at the printed width of its canvas, 130 mm for 900 units and
173.3 mm for 1200. The two
figures with equal scales start on the 900 × 600 canvas and take their height from the
panel through `size_to_panels!`.

Exported as PDF and read by `figure-audit` at the width of their canvases (`--width 130`
and `--width 173.33`), the eight figures pass: the width is met, the fonts are embedded
as subsets, the lettering lies between 8.7 and 10.7 pt and the sub- and superscripts are
at 5.7 pt or more. `field` passes with a warning: Makie embeds the gradient of a colour
bar as an image one pixel wide, which the audit reports as a raster of low resolution.

`config.toml`, with the default of each key:

```toml
[print]
dpi = 300  # resolution of a PNG at the printed width of its canvas [dpi]; integer in [72, 2400]
max_megapixels = 100.0  # largest PNG the gallery writes [megapixels]; in (0, 1000]

[data]
seed = 20261127  # seed of the synthetic data; integer in [0, 2^63 - 1]

[output]
format = "pdf"  # one of: "pdf" | "png" | "svg"
```

Unknown tables and keys, values of the wrong type and values outside the bounds are
errors naming the key. A PNG holds four bytes per pixel in memory while it is drawn, so
with the format `png` a resolution that asks for more than `max_megapixels` is refused
before anything is drawn: at the defaults the largest image is 25 megapixels, at 2400 dpi
it would be 295.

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
The canvases and the band of printed widths are checked against hand arithmetic, the
warning of `save_figure` against its wording, and `fit_legend!` on canvases on which a
legend does and does not fit. The ink boxes of strings, upright, turned and offset, are
compared with the pixels CairoMakie draws; the layout findings are provoked one kind at
a time on figures whose defect is known by construction, the clearance against a gap
worked out by hand, the rules for markers and turned strings on boxes set by hand, and
the positions of data against what limits and frame give; `align_labels!` and
`fit_margins!` are judged by where the ink of the labels then lies. The gallery is part of the suite: its configuration and command line,
every figure drawn at the standard layout with its legend inside the canvas, without a
layout finding and with the labels of stacked panels on one line, the spectrum redrawn on
the column canvas, the equal scales of the two fitted
figures, an export of every figure whose page width and fonts are read back, and the
images of the gallery page against their record. Static QA runs with Aqua and
ExplicitImports, and with JET from Julia 1.13 on.
