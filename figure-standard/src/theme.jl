# Theme of the standard layout: the sizes it names, the theme built from them,
# and the markers and fill opacity of the series.

"""
    MARKERS

Markers of the series cycle, one per colour of the palette (Wong 2011, without black):
`:circle`, `:rect`, `:utriangle`, `:diamond`, `:dtriangle`, `:pentagon`, `:hexagon`.
Colour and marker covary in [`theme_standard`](@ref), so that two series differ in shape
as well as in hue and a figure survives greyscale printing.
"""
const MARKERS = (:circle, :rect, :utriangle, :diamond, :dtriangle, :pentagon, :hexagon)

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
22 (tick labels), `annotation` 20.8 (in-axis annotations, 0.8 of the font size), `line` 3
(data lines), `guide` 1.5 (reference and guide lines), `marker` 14 (marker size),
`stroke` 1.5 (marker stroke), `fill_edge` 2.5 (edge of an area fill), `spine` 1.5 (axis
spines), `padding` 10 (figure padding), `gap` 10 (row and column gap) and `labelpad` 8
(label padding). At another font size every length is multiplied by `fontsize / 26`.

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
        annotation = ANNOTATION_SCALE * f,
        line = 3 * s,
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
the palette of Wong (2011), doi:10.1038/nmeth.1618, with [`MARKERS`](@ref)), the blocks
`Axis`, `Legend` and `Colorbar`, and the plot attributes of `Scatter` and `ScatterLines`
(stroke width; colour and marker cycled together) and `Text` (the annotation size, 0.8 of
the font size).

The lengths the layout names are those of [`standard_sizes`](@ref). The lengths it
leaves open (tick sizes and widths, grid widths, tick-label pads, the patches, gaps and
padding of the legend, the width and ticks of the colorbar) are Makie's defaults at font
size 26, scaled with the font size like the others, so that a figure is the same picture
at every font size on a canvas scaled by the same factor. Colours, line styles,
alignments and switches are not scaled. The stroke colour of a marker is not cycled: a
cycled stroke colour would keep its own hue under a colour set by hand.

Loading or calling this function does not change the active theme; apply it with
`set_theme!` or `with_theme`. Throws `ArgumentError` when `fontsize` is not positive and
finite.

# Example
```julia
with_theme(theme_standard(; fontsize = legible_fontsize(86))) do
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
        figure_padding = sizes.padding,
        linewidth = sizes.line,
        markersize = sizes.marker,
        rowgap = sizes.gap,
        colgap = sizes.gap,
        palette = (; color = Makie.wong_colors(), marker = collect(MARKERS)),
        Axis = (;
            spinewidth = sizes.spine,
            xticklabelsize = sizes.ticklabel,
            yticklabelsize = sizes.ticklabel,
            xlabelpadding = sizes.labelpad,
            ylabelpadding = sizes.labelpad,
            xticksize = 5 * s,
            yticksize = 5 * s,
            xtickwidth = 1 * s,
            ytickwidth = 1 * s,
            xgridwidth = 1 * s,
            ygridwidth = 1 * s,
            xticklabelpad = 2 * s,
            yticklabelpad = 4 * s,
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
            patchsize = (20 * s, 20 * s),
            patchlabelgap = 5 * s,
            rowgap = 3 * s,
            colgap = 16 * s,
            groupgap = 16 * s,
            titlegap = 8 * s,
            padding = (6 * s, 6 * s, 6 * s, 6 * s),
            framewidth = 1 * s,
        ),
        Colorbar = (;
            size = 12 * s,
            ticksize = 5 * s,
            tickwidth = 1 * s,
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
