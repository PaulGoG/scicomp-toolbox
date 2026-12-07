# Theme of the standard layout: the sizes it names, the theme built from them,
# and the colours, markers and fill opacity of the series.

"""
    PALETTE

Colours of the series cycle, eight `Makie.RGBAf` of opacity 1: the seven colours of
Wong (2011), doi:10.1038/nmeth.1618, in the order of `Makie.wong_colors()` (blue,
orange, bluish green, reddish purple, sky blue, vermillion, yellow), followed by the dark
grey
`RGBAf(0.35, 0.35, 0.35, 1)`. Black is left out of the cycle, for model curves and
thresholds.

# Example
```julia
blue, orange = PALETTE
```
"""
const PALETTE = map(
    color -> Makie.RGBAf(color.r, color.g, color.b, 1),
    (Makie.wong_colors()..., Makie.RGBAf(0.35, 0.35, 0.35, 1)),
)

"""
    MARKERS

Markers of the series cycle: `:circle`, `:rect`, `:utriangle`, `:diamond`, `:dtriangle`,
`:pentagon`, `:star5`. Seven markers against the eight colours of [`PALETTE`](@ref):
colour and marker, cycled together in [`theme_standard`](@ref), give 56 distinct pairs.
Among the first seven series every colour and every marker occurs once, so that a figure
survives greyscale printing; the eighth series takes the first marker again, with the
eighth colour.
"""
const MARKERS = (:circle, :rect, :utriangle, :diamond, :dtriangle, :pentagon, :star5)

"""
    FILL_ALPHA

Opacity of area fills, 0.35. The edge of a fill is drawn in the same hue,
[`darker`](@ref), with the width `standard_sizes().fill_edge`.

# Example
```julia
band!(ax, x, lower, upper; color = (color, FILL_ALPHA))
```
"""
const FILL_ALPHA = 0.35

"""
    standard_sizes(; fontsize::Real = 26) -> NamedTuple

Lengths of the standard layout at the font size `fontsize`, in canvas units,
all `Float64`. At the base font size 26 they are: `fontsize` 26 (base text), `ticklabel`
22 (tick labels), `annotation` 21 (in-axis annotations), `line` 3 (data lines), `fit` 2
(a fitted or model curve drawn beside its data), `guide` 1.5 (reference and guide lines),
`marker` 14 (marker size), `stroke` 1.5 (marker stroke), `fill_edge` 2.5 (edge of an area
fill), `spine` 1.5 (axis spines), `padding` 10 (figure padding), `gap` 10 (row and column
gap) and `labelpad` 8 (label padding). At another font size every length is multiplied
by `fontsize / 26`.

Throws `ArgumentError` when `fontsize` is not positive and finite.

# Example
```julia
sizes = standard_sizes(; fontsize = 13)
hlines!(ax, [1.0]; linewidth = sizes.guide, linestyle = :dash)
```
"""
function standard_sizes(; fontsize::Real = BASE_FONTSIZE)
    check_positive_finite("fontsize", fontsize)
    f = Float64(fontsize)
    s = f / BASE_FONTSIZE
    return (;
        fontsize = f,
        ticklabel = 22 * s,
        annotation = 21 * s,
        line = 3 * s,
        fit = 2 * s,
        guide = 1.5 * s,
        marker = 14 * s,
        stroke = 1.5 * s,
        fill_edge = 2.5 * s,
        spine = 1.5 * s,
        padding = 10 * s,
        gap = 10 * s,
        labelpad = 8 * s,
    )
end

"""
    theme_standard(; fontsize::Real = 26) -> Makie.Theme

The theme of the standard layout at the font size `fontsize` (canvas units),
merged with `Makie.theme_latexfonts()` for Computer Modern text. It covers the top-level
attributes (font size, figure padding, line width, marker size, row and column gaps, and
the palette [`PALETTE`](@ref) with [`MARKERS`](@ref)), the blocks `Axis`, `Legend` and
`Colorbar`, and the plot attributes of `Scatter` and `ScatterLines` (stroke width; colour
and marker cycled together) and `Text` (the annotation size, 21 units at the base size).

Beyond the lengths of [`standard_sizes`](@ref), the theme sets ticks 9 long and as heavy
as the spines, tick-label pads of 5 (x) and 6 (y), a figure padding of 28 on the right
and 13 at the top, a legend without padding with patches 35 × 20, a row gap of 4, a group gap of 30 and the
title of a group to its left, and a colour bar 18 wide. The remaining lengths (grid
width and title gap of an axis, patch-label gap, column and title gaps of the legend,
frame width, tick size and tick-label pad of the colour bar) are Makie's defaults at
font size 26. The padding on the right holds half of a tick label up to 56 units wide,
such as `10000` or `10⁻⁵`; a wider label at the very end of the x-axis, such as
`5×10⁻⁵`, needs the limit moved beyond the last tick or more padding. The padding at
the top holds the upper half of a tick label of digits at the upper end of a y-axis, 8
units, and leaves 5 clear above it, the margin of [`fit_margins!`](@ref), which the 28
on the right leave beside a last tick label up to 46 units wide; an exponent stands
higher than the digits. All of them scale
with the font size, so that a figure is the same picture at every font size on a canvas
scaled by the same factor. Colours, line styles, alignments and switches are not scaled.
The stroke colour of a marker is not cycled: a cycled stroke colour would keep its own
hue under a colour set by hand.

Loading or calling this function does not change the active theme; apply it with
`set_theme!` or `with_theme`. Throws `ArgumentError` when `fontsize` is not positive and
finite.

# Example
```julia
with_theme(theme_standard()) do
    fig = Figure(size = canvas_size())
    # ...
end
```
"""
function theme_standard(; fontsize::Real = BASE_FONTSIZE)
    sizes = standard_sizes(; fontsize)
    s = sizes.fontsize / BASE_FONTSIZE
    # colour and marker covary; the stroke colour stays out of the cycle
    series = Cycle([:color, :marker]; covary = true)
    theme = Theme(;
        fontsize = sizes.fontsize,
        # left, right, bottom, top: the right side holds half of the last tick label of
        # the x-axis and the top half of a tick label at the upper end of a y-axis, which
        # the layout does not measure; the top keeps the margin of fit_margins! above it
        figure_padding = (10 * s, 28 * s, 10 * s, 13 * s),
        linewidth = sizes.line,
        markersize = sizes.marker,
        rowgap = sizes.gap,
        colgap = sizes.gap,
        palette = (; color = collect(PALETTE), marker = collect(MARKERS)),
        Axis = (;
            spinewidth = sizes.spine,
            xticklabelsize = sizes.ticklabel,
            yticklabelsize = sizes.ticklabel,
            xlabelpadding = sizes.labelpad,
            ylabelpadding = sizes.labelpad,
            xticksize = 9 * s,
            yticksize = 9 * s,
            xtickwidth = sizes.spine,
            ytickwidth = sizes.spine,
            xgridwidth = 1 * s,
            ygridwidth = 1 * s,
            xticklabelpad = 5 * s,
            yticklabelpad = 6 * s,
            titlegap = 4 * s,
            xgridstyle = :dash,
            ygridstyle = :dash,
            xgridcolor = (:grey, 0.12),
            ygridcolor = (:grey, 0.12),
            xminorticksvisible = false,
            yminorticksvisible = false,
            xtickalign = 1,
            ytickalign = 1,
        ),
        Scatter = (; strokewidth = sizes.stroke, cycle = series),
        ScatterLines = (; strokewidth = sizes.stroke, cycle = series),
        Text = (; fontsize = sizes.annotation),
        Legend = (;
            framevisible = false,
            orientation = :horizontal,
            titlefont = :bold,
            titleposition = :left,
            patchsize = (35 * s, 20 * s),
            patchlabelgap = 5 * s,
            rowgap = 4 * s,
            colgap = 16 * s,
            groupgap = 30 * s,
            titlegap = 8 * s,
            padding = (0.0, 0.0, 0.0, 0.0),
            framewidth = 1 * s,
        ),
        Colorbar = (;
            size = 18 * s,
            ticksize = 5 * s,
            tickwidth = sizes.spine,
            spinewidth = sizes.spine,
            ticklabelpad = 3 * s,
            labelpadding = sizes.labelpad,
            ticklabelsize = sizes.ticklabel,
            minorticksvisible = false,
        ),
    )
    return merge(theme, Makie.theme_latexfonts())
end

"""
    darker(color; factor::Real = 0.65) -> Makie.RGBAf

The colour `color` with its red, green and blue components multiplied by `factor` and
its opacity kept: the same hue, darker, for marker strokes and the edges of area fills.
`color` is anything `Makie.to_color` accepts (a symbol, a hex string, a colorant, a
`(colour, alpha)` tuple).

Throws `ArgumentError` when `factor` lies outside `[0, 1]`.

# Example
```julia
color = Makie.wong_colors()[1]
scatter!(ax, x, y; color, strokecolor = darker(color))
```
"""
function darker(color; factor::Real = 0.65)
    0 <= factor <= 1 || throw(ArgumentError("factor must lie in [0, 1], got $factor"))
    c = convert(Makie.RGBAf, Makie.to_color(color))
    return Makie.RGBAf(factor * c.r, factor * c.g, factor * c.b, c.alpha)
end
