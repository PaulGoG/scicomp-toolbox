"""
    FigureStandard

A standard layout of publication figures as a Makie theme. Every length of
the theme is proportional to the font size, so that a canvas and its font size scale
together into the same picture; the canvas grows by fixed amounts per stacked panel and
auxiliary strip, and a figure is exported at the scale that makes it a given width in
print, 165 mm when no width is given. Tick labels follow the power-of-ten rules of the
layout: 10⁰ reads `1`, 10¹ reads `10`, `1×10ⁿ` reads `10ⁿ`, and no label is in computer
notation.

Theme and sizes: [`theme_standard`](@ref), [`standard_sizes`](@ref), [`darker`](@ref),
[`PALETTE`](@ref), [`MARKERS`](@ref) and [`FILL_ALPHA`](@ref). Canvas and export:
[`canvas_size`](@ref), [`size_to_panels!`](@ref), [`legible_fontsize`](@ref),
[`pt_per_unit`](@ref), [`px_per_unit`](@ref), [`save_figure`](@ref) and
[`PRINT_WIDTH_MM`](@ref). Tick labels: [`power_label`](@ref), [`log_ticks`](@ref),
[`axis_multiplier`](@ref), [`multiplier_label`](@ref) and [`multiplier_format`](@ref).

The package depends on Makie alone; a backend, CairoMakie for the export, is loaded by
the caller. Loading the package leaves the active theme as it is.

# Example
```julia
using CairoMakie, FigureStandard
fig = with_theme(theme_standard()) do
    fig = Figure(size = canvas_size(; strips = 1))
    ax = Axis(fig[1, 1]; xscale = log10, xticks = log_ticks(1, 50), ylabel = "Error")
    lines!(ax, 1:50, x -> 1 / x)
    fig
end
save_figure("decay.pdf", fig)
```
"""
module FigureStandard

using Makie:
    Makie, Cycle, Figure, Fixed, Theme, resize_to_layout!, rich, rowsize!, superscript
# not public API of GridLayoutBase; its version follows the bound Makie sets, and the tests
# of size_to_panels! pin the behaviour relied on
using Makie.GridLayoutBase: Row, determinedirsize
using Printf: @sprintf

export theme_standard, standard_sizes, canvas_size, size_to_panels!, legible_fontsize
export pt_per_unit, px_per_unit, save_figure, PRINT_WIDTH_MM
export power_label, log_ticks, axis_multiplier, multiplier_label, multiplier_format
export darker, PALETTE, MARKERS, FILL_ALPHA

"Base font size of the layout in canvas units; lengths scale with `fontsize / 26`."
const BASE_FONTSIZE = 26

"Size of in-axis annotations relative to the font size: 21 units at the base size 26."
const ANNOTATION_SCALE = 21 / 26

"""
    PRINT_WIDTH_MM

Printed width [mm] the layout is composed for, the default of [`save_figure`](@ref):
6.5 in, the text width of a single-column manuscript. A journal column is a narrower
width given explicitly; the figure is then the same picture, smaller.
"""
const PRINT_WIDTH_MM = 165.0

"Millimetres per inch."
const MM_PER_INCH = 25.4

"Points per inch."
const PT_PER_INCH = 72.0

"Throw an `ArgumentError` naming `name` unless `value` is positive and finite."
function check_positive_finite(name::AbstractString, value::Real)
    (isfinite(value) && value > 0) ||
        throw(ArgumentError("$name must be positive and finite, got $value"))
    return nothing
end

include("theme.jl")
include("export.jl")
include("layout.jl")
include("ticks.jl")

end
