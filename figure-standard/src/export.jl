# Canvas of the standard layout and the export of a figure at a printed width.

"Formats `save_figure` writes, by lowercased file extension."
const EXPORT_FORMATS = (".pdf", ".svg", ".eps", ".png")

"""
    canvas_size(; panels::Integer = 1, strips::Integer = 0, wide::Bool = false)
        -> Tuple{Int, Int}

Width and height of the canvas in canvas units: 900 wide, or 1200 for a wide overview
(`wide = true`); 600 high for one main panel, plus 350 for every further stacked main
panel (`panels`) and 180 for every auxiliary strip (`strips`: ratio, residual,
counters).

Throws `ArgumentError` when `panels < 1` or `strips < 0`.

# Example
```julia
canvas_size(; panels = 2, strips = 1)  # (900, 1130)
```
"""
function canvas_size(; panels::Integer = 1, strips::Integer = 0, wide::Bool = false)
    panels >= 1 || throw(ArgumentError("panels must be at least 1, got $panels"))
    strips >= 0 || throw(ArgumentError("strips must be non-negative, got $strips"))
    width = wide ? 1200 : 900
    height = Int(600 + 350 * (panels - 1) + 180 * strips)
    return (width, height)
end

"""
    pt_per_unit(canvas_width::Real, width_mm::Real) -> Float64
    pt_per_unit(fig::Figure, width_mm::Real) -> Float64

Points per canvas unit at which a canvas `canvas_width` units wide (for a `Figure`, the
width of its scene) is exported `width_mm` millimetres wide: `width_mm / 25.4 * 72 /
canvas_width`. This is the `pt_per_unit` of a vector export with CairoMakie.

Throws `ArgumentError` when an argument is not positive and finite.

# Example
```julia
pt_per_unit(900, 86)  # 0.2709: a 900-unit canvas printed 86 mm wide
```
"""
function pt_per_unit(canvas_width::Real, width_mm::Real)
    check_positive_finite("canvas_width", canvas_width)
    check_positive_finite("width_mm", width_mm)
    return Float64(width_mm) / MM_PER_INCH * PT_PER_INCH / Float64(canvas_width)
end

pt_per_unit(fig::Figure, width_mm::Real) = pt_per_unit(size(fig.scene)[1], width_mm)

"""
    px_per_unit(canvas_width::Real, width_mm::Real; dpi::Real = 300) -> Float64
    px_per_unit(fig::Figure, width_mm::Real; dpi::Real = 300) -> Float64

Pixels per canvas unit of a raster export of a canvas `canvas_width` units wide (for a
`Figure`, the width of its scene): the scale that reaches `dpi` dots per inch at the
printed width `width_mm` in millimetres, and never fewer than four pixels per unit,
`max(4, dpi * (width_mm / 25.4) / canvas_width)`.

Throws `ArgumentError` when an argument is not positive and finite.

# Example
```julia
px_per_unit(900, 86)  # 4.0: the floor
px_per_unit(900, 178; dpi = 600)  # 4.67
```
"""
function px_per_unit(canvas_width::Real, width_mm::Real; dpi::Real = 300)
    check_positive_finite("canvas_width", canvas_width)
    check_positive_finite("width_mm", width_mm)
    check_positive_finite("dpi", dpi)
    printed_inch = Float64(width_mm) / MM_PER_INCH
    return max(4.0, Float64(dpi) * printed_inch / Float64(canvas_width))
end

function px_per_unit(fig::Figure, width_mm::Real; dpi::Real = 300)
    return px_per_unit(size(fig.scene)[1], width_mm; dpi)
end

"""
    legible_fontsize(width_mm::Real; canvas_width::Real = 900, min_font_pt::Real = 7.0)
        -> Float64

Font size in canvas units at which the smallest text of [`theme_standard`](@ref), the
annotations at 0.8 of the font size, prints at `min_font_pt` points when a canvas
`canvas_width` units wide is exported `width_mm` millimetres wide; never below the base
size 26: `max(26, min_font_pt / 0.8 * canvas_width / (width_mm / 25.4 * 72))`.

Throws `ArgumentError` when an argument is not positive and finite.

# Example
```julia
legible_fontsize(86)   # 32.3: a single column needs a larger font
legible_fontsize(178)  # 26.0
```
"""
function legible_fontsize(width_mm::Real; canvas_width::Real = 900, min_font_pt::Real = 7.0)
    check_positive_finite("width_mm", width_mm)
    check_positive_finite("canvas_width", canvas_width)
    check_positive_finite("min_font_pt", min_font_pt)
    printed_pt = Float64(width_mm) / MM_PER_INCH * PT_PER_INCH
    fontsize = Float64(min_font_pt) / ANNOTATION_SCALE * Float64(canvas_width) / printed_pt
    return max(Float64(BASE_FONTSIZE), fontsize)
end

"Path of backup number `k` of `path`: `name.ext` becomes `name_#k.ext`."
function backup_path(path::AbstractString, k::Int)
    base, ext = splitext(path)
    return string(base, "_#", k, ext)
end

"Move `source` to backup number `k` of `target`, after moving that backup to `k + 1`."
function move_to_backup(source::AbstractString, target::AbstractString, k::Int)
    destination = backup_path(target, k)
    ispath(destination) && move_to_backup(destination, target, k + 1)
    mv(source, destination)
    return nothing
end

"""
    save_figure(path::AbstractString, fig::Figure; width_mm::Real, dpi::Real = 300,
                backup::Bool = true) -> String

Export `fig` to `path` so that it is `width_mm` millimetres wide in print, and return
`path`. The format follows the extension: `.pdf`, `.svg` and `.eps` are written at
[`pt_per_unit`](@ref)`(fig, width_mm)`, `.png` at [`px_per_unit`](@ref)`(fig, width_mm;
dpi)`, which carries at least four pixels per unit, `max(4, …)`, and so may exceed `dpi`.
Cairo sizes a page in whole points, so the exported width lies within half a point
(0.18 mm) of `width_mm`.

A backend, CairoMakie, must be loaded by the caller. The directory of `path` is created
when missing. The figure is first written to a temporary file next to `path`, so that a
failed export leaves the target and its backups untouched. With `backup = true` an
existing target is kept as DrWatson's `safesave` keeps it: `name.ext` becomes
`name_#1.ext`, earlier backups move up by one, and the newest backup is always number
one. With `backup = false` an existing target is replaced.

Throws `ArgumentError`, before anything is written, for an extension other than the four
above or none, and when `width_mm` or `dpi` is not positive and finite.

# Example
```julia
using CairoMakie
save_figure("decay.pdf", fig; width_mm = 86)
save_figure("decay.png", fig; width_mm = 86, dpi = 600)
```
"""
function save_figure(
    path::AbstractString,
    fig::Figure;
    width_mm::Real,
    dpi::Real = 300,
    backup::Bool = true,
)
    ext = lowercase(last(splitext(path)))
    ext in EXPORT_FORMATS || throw(
        ArgumentError(
            "cannot export $path: the extension must be one of " *
            join(EXPORT_FORMATS, ", "),
        ),
    )
    check_positive_finite("width_mm", width_mm)
    check_positive_finite("dpi", dpi)
    target = abspath(path)
    directory = dirname(target)
    mkpath(directory)
    # Makie takes the format from the extension, so the temporary file carries it as well
    temporary = tempname(directory; cleanup = false) * ext
    try
        if ext == ".png"
            Makie.save(temporary, fig; px_per_unit = px_per_unit(fig, width_mm; dpi))
        else
            Makie.save(temporary, fig; pt_per_unit = pt_per_unit(fig, width_mm))
        end
    catch
        rm(temporary; force = true)
        rethrow()
    end
    backup && ispath(target) && move_to_backup(target, target, 1)
    mv(temporary, target; force = true)
    return String(path)
end
