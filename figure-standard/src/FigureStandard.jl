"""
    FigureStandard

A standard layout of publication figures as a Makie theme. Every length of
the theme is proportional to the font size, so that a canvas and its font size scale
together into the same picture; the canvas grows by fixed amounts per stacked panel and
auxiliary strip. A canvas is composed for a printed width of
[`UNITS_PER_MM`](@ref) units per millimetre, 130 mm for the canvas 900 units wide, and
is exported at that width unless another is given. Tick labels follow the power-of-ten
rules of the layout: 10⁰ reads `1`, 10¹ reads `10`, `1×10ⁿ` reads `10ⁿ`, and no label is
in computer notation.

Theme and sizes: [`theme_standard`](@ref), [`standard_sizes`](@ref), [`darker`](@ref),
[`PALETTE`](@ref), [`MARKERS`](@ref) and [`FILL_ALPHA`](@ref). Canvas and export:
[`canvas_size`](@ref), [`slide_size`](@ref), [`size_to_panels!`](@ref),
[`fit_legend!`](@ref), [`print_width`](@ref), [`print_width_band`](@ref),
[`legible_fontsize`](@ref), [`pt_per_unit`](@ref), [`px_per_unit`](@ref),
[`save_figure`](@ref) and [`UNITS_PER_MM`](@ref). Layout correction and inspection:
[`align_labels!`](@ref), [`fit_margins!`](@ref), [`layout_findings`](@ref) and
[`LayoutFinding`](@ref). Tick labels: [`power_label`](@ref),
[`log_ticks`](@ref), [`axis_multiplier`](@ref), [`multiplier_label`](@ref) and
[`multiplier_format`](@ref).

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
    Makie,
    Axis,
    Colorbar,
    Cycle,
    Figure,
    Fixed,
    Legend,
    Rect2f,
    Scene,
    Theme,
    resize_to_layout!,
    rich,
    rowsize!,
    superscript
# not public API of GridLayoutBase; its version follows the bound Makie sets, and the tests
# of size_to_panels! pin the behaviour relied on
using Makie.GridLayoutBase: Row, determinedirsize
using Printf: @sprintf

export theme_standard, standard_sizes, canvas_size, size_to_panels!, legible_fontsize
export slide_size, fit_legend!, print_width, print_width_band
export pt_per_unit, px_per_unit, save_figure, UNITS_PER_MM
export power_label, log_ticks, axis_multiplier, multiplier_label, multiplier_format
export darker, PALETTE, MARKERS, FILL_ALPHA
export align_labels!, fit_margins!, layout_findings, LayoutFinding

"Base font size of the layout in canvas units; lengths scale with `fontsize / 26`."
const BASE_FONTSIZE = 26

"Size of in-axis annotations relative to the font size: 21 units at the base size 26."
const ANNOTATION_SCALE = 21 / 26

"""
    UNITS_PER_MM

Canvas units per millimetre of print at which the layout is composed, `900 / 130`: a
canvas 900 units wide is drawn for a printed width of 130 mm. At that scale the base
text of 26 units prints at 10.6 pt, tick labels at 9.0 pt and annotations at 8.6 pt, the
body and caption sizes of journal and thesis classes.
"""
const UNITS_PER_MM = 900 / 130

"Smallest printed size [pt] of tick labels that [`print_width_band`](@ref) admits."
const TICKLABEL_MIN_PT = 8.0

"Largest printed size [pt] of the base text that [`print_width_band`](@ref) admits."
const LABEL_MAX_PT = 12.0

"Size of tick labels relative to the font size: 22 units at the base size 26."
const TICKLABEL_SCALE = 22 / 26

"""
Size of exponents and subscripts relative to the text they belong to, as Makie's rich
text sets them.
"""
const SCRIPT_SCALE = 0.66

"""
Smallest printed size [pt] of the exponents of tick labels that
[`print_width_band`](@ref) admits: the floor of the workbench's figure-audit for sub- and
superscripts.
"""
const SCRIPT_MIN_PT = 5.5

"Millimetres per inch."
const MM_PER_INCH = 25.4

"Points per inch."
const PT_PER_INCH = 72.0

"""
Throw an `ArgumentError` naming `name` unless `value` is positive and finite. A `Bool` is
no number here: `true` given for a length is a mistake.
"""
function check_positive_finite(name::AbstractString, value::Real)
    (!(value isa Bool) && isfinite(value) && value > 0) ||
        throw(ArgumentError("$name must be positive and finite, got $value"))
    return nothing
end

"Font size of the theme `fig` was created under, in canvas units."
figure_fontsize(fig::Figure) = Float64(Makie.to_value(fig.scene.theme[:fontsize]))

include("theme.jl")
include("export.jl")
include("layout.jl")
include("inspect.jl")
include("ticks.jl")

end
