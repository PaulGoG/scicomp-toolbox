# Canvas of the standard layout and the export of a figure at a printed width.

"Formats `save_figure` writes, by lowercased file extension."
const EXPORT_FORMATS = (".pdf", ".svg", ".eps", ".png")

"""
    canvas_size(; panels::Integer = 1, strips::Integer = 0, wide::Bool = false,
                column::Bool = false, width_mm::Union{Real, Nothing} = nothing)
        -> Tuple{Int, Int}

Width and height of the canvas in canvas units. The width is 900 by default, the canvas
of a printed width of about 130 mm, the text width of a single-column journal or thesis
page; 1200 with `wide = true`, about 173 mm, a double-column page or a wide text block;
600 with `column = true`, about 87 mm, one column of a two-column journal; and
`round(Int, UNITS_PER_MM * width_mm)` for a printed width `width_mm` in millimetres. At
most one of the three is given. The first main panel is
`min(600, round(Int, 0.75 * width))` high, a 4:3 panel on a canvas up to 800 units wide
and 600 units beyond; every further stacked main panel (`panels`) adds 350 and every
auxiliary strip (`strips`: ratio, residual, counters) 180. Panels narrower than a
column, such as two subfigures side by side, are drawn as panels of one canvas instead.

Throws `ArgumentError` when `panels < 1`, when `strips < 0`, when more than one of
`wide`, `column` and `width_mm` is given, when `width_mm` is a `Bool` or is not positive
and finite, and when `UNITS_PER_MM * width_mm` lies outside 1 to 10⁵ canvas units, a
width outside about 0.15 mm to 14 m.

# Example
```julia
canvas_size(; panels = 2, strips = 1)  # (900, 1130)
canvas_size(; column = true)           # (600, 450)
canvas_size(; width_mm = 110)          # (762, 572)
```
"""
function canvas_size(;
    panels::Integer = 1,
    strips::Integer = 0,
    wide::Bool = false,
    column::Bool = false,
    width_mm::Union{Real, Nothing} = nothing,
)
    panels >= 1 || throw(ArgumentError("panels must be at least 1, got $panels"))
    strips >= 0 || throw(ArgumentError("strips must be non-negative, got $strips"))
    width_mm isa Bool &&
        throw(ArgumentError("width_mm must be a width in millimetres, got $width_mm"))
    wide + column + !isnothing(width_mm) <= 1 ||
        throw(ArgumentError("give at most one of wide, column and width_mm"))
    width = if wide
        1200
    elseif column
        600
    elseif width_mm !== nothing
        check_positive_finite("width_mm", width_mm)
        units = UNITS_PER_MM * width_mm
        1 <= units <= 1.0e5 || throw(
            ArgumentError(
                "width_mm = $width_mm gives a canvas of $(units) units; expected a " *
                "width between 0.15 mm and 14 m",
            ),
        )
        round(Int, units)
    else
        900
    end
    height = Int(min(600, round(Int, 0.75 * width)) + 350 * (panels - 1) + 180 * strips)
    return (width, height)
end

"""
    slide_size(; aspect::Rational{<:Integer} = 16 // 9) -> Tuple{Int, Int}

Width and height in canvas units of a figure that fills a slide under a one-line title:
(900, 500) for the aspect ratio `16 // 9` and (750, 560) for `4 // 3`. Beamer's frames
are 160 × 90 mm and 128 × 96 mm, with a text width of 140 mm and 108 mm and about 80 mm
and 86 mm of height under the title; the two canvases print there with their base text
at 11.5 pt and 10.6 pt.

Throws `ArgumentError` for an aspect ratio other than these two.

# Example
```julia
fig = Figure(size = slide_size())                   # (900, 500)
fig = Figure(size = slide_size(; aspect = 4 // 3))  # (750, 560)
```
"""
function slide_size(; aspect::Rational{<:Integer} = 16 // 9)
    aspect == 16 // 9 && return (900, 500)
    aspect == 4 // 3 && return (750, 560)
    throw(ArgumentError("aspect must be 16 // 9 or 4 // 3, got $aspect"))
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
    print_width(canvas_width::Real) -> Float64
    print_width(fig::Figure) -> Float64

Printed width [mm] that a canvas `canvas_width` units wide (for a `Figure`, the width of
its scene) is composed for: `canvas_width / UNITS_PER_MM`, with
[`UNITS_PER_MM`](@ref) `= 900 / 130`.

Throws `ArgumentError` when `canvas_width` is not positive and finite.

# Example
```julia
print_width(900)   # 130.0
print_width(600)   # 86.67
print_width(1200)  # 173.33
```
"""
function print_width(canvas_width::Real)
    check_positive_finite("canvas_width", canvas_width)
    return Float64(canvas_width) / UNITS_PER_MM
end

print_width(fig::Figure) = print_width(size(fig.scene)[1])

"""
    print_width_band(canvas_width::Real; fontsize::Real = 26,
                     ticklabelsize::Real = 22 / 26 * fontsize) -> Tuple{Float64, Float64}
    print_width_band(fig::Figure) -> Tuple{Float64, Float64}

Narrowest and widest printed width [mm] of a canvas `canvas_width` units wide, with base
text of `fontsize` and tick labels of `ticklabelsize` canvas units: the range in which
the base text prints at 12 pt or less, the tick labels at 8 pt or more (IOP Publishing
and Springer ask for text of 8 to 12 pt at the final size of a figure) and the exponents
of tick labels, two thirds of their size, at 5.5 pt or more, the floor of figure-audit.
Under the theme the band lies about −7 % to +13 % around [`print_width`](@ref). For a
`Figure` the canvas width is that of its scene, and the sizes are those of its axes,
colour bars, legends and labels and of the text drawn inside its axes: the largest of
them takes the place of `fontsize` and the smallest that of `ticklabelsize`, or the sizes
of the theme it was created under where it has none. When the largest lettering is more
than 12 / 8.33 = 1.44 times the smallest, the narrowest width exceeds the widest: no
width then keeps both ends, and the warning of [`save_figure`](@ref) says so.

Throws `ArgumentError` when `canvas_width`, `fontsize` or `ticklabelsize` is not positive
and finite.

# Example
```julia
print_width_band(900)  # (120.3, 146.5)
print_width_band(600)  # (80.2, 97.7)
```
"""
function print_width_band(
    canvas_width::Real;
    fontsize::Real = BASE_FONTSIZE,
    ticklabelsize::Real = TICKLABEL_SCALE * fontsize,
)
    check_positive_finite("canvas_width", canvas_width)
    check_positive_finite("fontsize", fontsize)
    check_positive_finite("ticklabelsize", ticklabelsize)
    mm_per_pt = MM_PER_INCH / PT_PER_INCH
    width = Float64(canvas_width)
    smallest_pt = max(TICKLABEL_MIN_PT, SCRIPT_MIN_PT / SCRIPT_SCALE)
    narrowest = smallest_pt / ticklabelsize * width * mm_per_pt
    widest = LABEL_MAX_PT / fontsize * width * mm_per_pt
    return (Float64(narrowest), Float64(widest))
end

function print_width_band(fig::Figure)
    ticklabel, base = figure_type_sizes(fig)
    return print_width_band(size(fig.scene)[1]; fontsize = base, ticklabelsize = ticklabel)
end

"""
    figure_type_sizes(fig::Figure) -> Tuple{Float64, Float64}

Smallest and largest size of the lettering of `fig`, in canvas units: the smallest of the
tick labels and of the text drawn inside the axes, and the largest of the labels and of
that text. Tick labels are those of every `Axis` whose tick labels are visible, per axis
direction, and of every `Colorbar`; labels are the axis labels of every `Axis` and the
labels of every `Legend` and `Colorbar`; the text inside the axes is that of
[`annotation_sizes`](@ref). Its sizes join both lists, as do those of the titles of the
axes and of the `Label` blocks that show a text. Without a tick label or such text the
first is `22 / 26` of the font size of the theme `fig` was created under, without a label
or such text the second is that font size.
"""
function figure_type_sizes(fig::Figure)
    size_of(attribute) = Float64(Makie.to_value(attribute))
    ticklabels = Float64[]
    labels = Float64[]
    for block in fig.content
        if block isa Axis
            block.xticklabelsvisible[] && push!(ticklabels, size_of(block.xticklabelsize))
            block.yticklabelsvisible[] && push!(ticklabels, size_of(block.yticklabelsize))
            push!(labels, size_of(block.xlabelsize), size_of(block.ylabelsize))
            if block.titlevisible[] && has_text(block.title[])
                push!(ticklabels, size_of(block.titlesize))
                push!(labels, size_of(block.titlesize))
            end
        elseif block isa Label
            if block.visible[] && has_text(block.text[])
                push!(ticklabels, size_of(block.fontsize))
                push!(labels, size_of(block.fontsize))
            end
        elseif block isa Colorbar
            push!(ticklabels, size_of(block.ticklabelsize))
            push!(labels, size_of(block.labelsize))
        elseif block isa Legend
            push!(labels, size_of(block.labelsize))
        end
    end
    # text drawn inside the axes is a candidate for the smallest and the largest lettering
    annotations = annotation_sizes(fig)
    append!(ticklabels, annotations)
    append!(labels, annotations)
    ticklabel =
        isempty(ticklabels) ? TICKLABEL_SCALE * figure_fontsize(fig) : minimum(ticklabels)
    base = isempty(labels) ? figure_fontsize(fig) : maximum(labels)
    return (Float64(ticklabel), Float64(base))
end

"""
    legible_fontsize(width_mm::Real; canvas_width::Real = 900, min_font_pt::Real = 7.0,
                     smallest::Real = 21 / 26) -> Float64

Font size in canvas units at which text drawn at `smallest` times the font size prints
at `min_font_pt` points when a canvas `canvas_width` units wide is exported `width_mm`
millimetres wide; never below the base size 26:
`max(26, min_font_pt / smallest * canvas_width / (width_mm / 25.4 * 72))`.

A figure exported below the width its canvas is composed for is the same picture,
smaller; for one journal column it is drawn on `canvas_size(; column = true)` instead.
This function is for a journal that states a smallest type size and a figure that must
keep its canvas. The default `smallest = 21 / 26` is the size of the annotations of
[`theme_standard`](@ref), its smallest text, 21 units at the base size. Exponents and
subscripts are drawn smaller still, at about two thirds of the text they belong to (0.66
in Makie's rich text, 0.7 in its LaTeX strings): with the default they print at about
`0.66 * min_font_pt`. A floor that is to hold for them as well takes a `smallest` of
about two thirds of the default, such as `0.8 * 0.66`.

Throws `ArgumentError` when an argument is not positive and finite, or when `smallest`
exceeds 1.

# Example
```julia
legible_fontsize(86)   # 32.0
legible_fontsize(178)  # 26.0
legible_fontsize(86; smallest = 0.8 * 0.66)  # 48.9: exponents at 7 pt as well
```
"""
function legible_fontsize(
    width_mm::Real;
    canvas_width::Real = 900,
    min_font_pt::Real = 7.0,
    smallest::Real = ANNOTATION_SCALE,
)
    check_positive_finite("width_mm", width_mm)
    check_positive_finite("canvas_width", canvas_width)
    check_positive_finite("min_font_pt", min_font_pt)
    check_positive_finite("smallest", smallest)
    smallest <= 1 || throw(ArgumentError("smallest must not exceed 1, got $smallest"))
    printed_pt = Float64(width_mm) / MM_PER_INCH * PT_PER_INCH
    fontsize = Float64(min_font_pt) / Float64(smallest) * Float64(canvas_width) / printed_pt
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

"CRC-32 of `bytes` as PNG defines it (polynomial 0xedb88320, bit by bit)."
function png_crc(bytes::AbstractVector{UInt8})
    crc = 0xffffffff
    for byte in bytes
        crc ⊻= byte
        for _ in 1:8
            crc = (crc >> 1) ⊻ (0xedb88320 * (crc & 0x00000001))
        end
    end
    return crc ⊻ 0xffffffff
end

"Four bytes of `value`, most significant first."
big_endian(value::UInt32) = UInt8[(value >> shift) % UInt8 for shift in (24, 16, 8, 0)]

"The `UInt32` stored most significant byte first at `bytes[at:(at + 3)]`."
function big_endian(bytes::Vector{UInt8}, at::Int)
    return reduce(
        (word, byte) -> (word << 8) | byte,
        view(bytes, at:(at + 3));
        init = 0x00000000,
    )
end

"""
    set_png_width!(path::AbstractString, width_mm::Real)

State the printed width of the PNG at `path` in its pHYs chunk, as pixels per metre in
both directions, so that a reader which honours the chunk (LaTeX does) places the image
`width_mm` millimetres wide. CairoMakie writes the chunk for a canvas unit of 1/96 inch,
whatever the export scale; an existing chunk is replaced, a missing one is put before
the image data.
"""
function set_png_width!(path::AbstractString, width_mm::Real)
    bytes = read(path)
    # signature (8 bytes), then the IHDR chunk, whose data begin with the pixel width
    density = round(UInt32, big_endian(bytes, 17) / (Float64(width_mm) / 1000))
    body = vcat(codeunits("pHYs"), big_endian(density), big_endian(density), 0x01)
    chunk = vcat(big_endian(UInt32(9)), body, big_endian(png_crc(body)))
    at = 9
    while at + 11 <= length(bytes)
        len = Int(big_endian(bytes, at))
        type = String(bytes[(at + 4):(at + 7)])
        if type == "pHYs"
            splice!(bytes, at:(at + 11 + len), chunk)
            break
        elseif type == "IDAT"
            splice!(bytes, at:(at - 1), chunk)
            break
        end
        at += 12 + len
    end
    write(path, bytes)
    return nothing
end

"Messages of layout findings that the warning of [`save_figure`](@ref) quotes at most."
const LAYOUT_MESSAGES_SHOWN = 5

"""
    save_figure(path::AbstractString, fig::Figure; width_mm::Real = print_width(fig),
                dpi::Real = 300, backup::Bool = true, check::Bool = true) -> String

Export `fig` to `path` so that it is `width_mm` millimetres wide in print, by default
the width its canvas is composed for, [`print_width`](@ref)`(fig)`, and return `path`.
A width outside [`print_width_band`](@ref)`(fig)`, the range in which the largest
lettering prints at 12 pt or less, the smallest at 8 pt or more (IOP Publishing and
Springer ask for text of 8 to 12 pt at the final size of a figure) and its exponents, two
thirds of its size, at 5.5 pt or more, the floor of figure-audit, draws a warning that
states the printed sizes of the largest and the smallest lettering, and the export goes
ahead. The sizes are those of the axes, colour bars and legends of `fig` and of the text
drawn inside its axes; the smallest of them takes the place of the tick labels. The
format follows the extension: `.pdf`, `.svg` and `.eps` are written at
[`pt_per_unit`](@ref)`(fig, width_mm)`, `.png` at
[`px_per_unit`](@ref)`(fig, width_mm; dpi)`, which carries at least four pixels per unit,
`max(4, …)`, and so may exceed `dpi`.
Cairo sizes a page in whole points, so the exported width lies within half a point
(0.18 mm) of `width_mm`. A PNG states its printed width in its pHYs chunk.

A backend, CairoMakie, must be loaded by the caller. The directory of `path` is created
when missing. The figure is first written to a temporary file next to `path`, so that a
failed export leaves the target untouched and no partial file behind. With
`backup = true` an existing target is kept under the numbering of DrWatson's `safesave`:
`name.ext` becomes `name_#1.ext`, earlier backups move up by one, and the newest backup
is always number one. A target whose own name ends in `_#k` is treated like any other
name. With `backup = false` an existing file is replaced.

With `check = true` the layout of `fig` is checked before anything is written, and the
defects that [`layout_findings`](@ref)`(fig)` finds, strings beyond the canvas or cut by
the frame of their axis, markers cut by the frame, strings on strings and annotations or
a legend on the data, draw one warning that counts them and quotes the first five
messages; the export goes ahead. `layout_findings(fig)` gives the full list, and
`check = false` leaves the check out.

Throws `ArgumentError`, before anything is written, for an extension other than the four
above or none, when `width_mm` or `dpi` is not positive and finite, when `path` exists
and is not a file, and for a PNG whose pixel density at `width_mm` exceeds what the
32-bit field of its pHYs chunk holds (a width below about a micrometre).

# Example
```julia
using CairoMakie
save_figure("decay.pdf", fig)  # 130 mm wide for a canvas of 900 units
save_figure("decay.pdf", fig; width_mm = 120)
save_figure("decay.png", fig; dpi = 600)
```
"""
function save_figure(
    path::AbstractString,
    fig::Figure;
    width_mm::Real = print_width(fig),
    dpi::Real = 300,
    backup::Bool = true,
    check::Bool = true,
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
    if ext == ".png"
        pixels = size(fig.scene)[1] * px_per_unit(fig, width_mm; dpi)
        per_metre = (pixels + 1) / (Float64(width_mm) / 1000)
        per_metre <= typemax(UInt32) || throw(
            ArgumentError(
                "cannot export $path: $(round(Int, pixels)) pixels across $width_mm mm " *
                "are more pixels per metre than a PNG can state",
            ),
        )
    end
    target = abspath(path)
    # a directory in the way would be moved aside, or removed with all it holds
    (ispath(target) && !isfile(target)) &&
        throw(ArgumentError("cannot export to $path: it exists and is not a file"))
    if check
        findings = layout_findings(fig)
        if !isempty(findings)
            n = length(findings)
            quoted = join(
                (finding.message for finding in first(findings, LAYOUT_MESSAGES_SHOWN)),
                "; ",
            )
            more =
                n > LAYOUT_MESSAGES_SHOWN ? " (and $(n - LAYOUT_MESSAGES_SHOWN) more)" : ""
            @warn "$(basename(path)): $n layout finding$(n == 1 ? "" : "s"): $quoted$more"
        end
    end
    narrowest, widest = print_width_band(fig)
    if !(narrowest <= width_mm <= widest)
        smallest, largest = figure_type_sizes(fig)
        scale = pt_per_unit(fig, width_mm)
        # @sprintf takes a single literal; the backslashes continue it across lines
        sizes = @sprintf(
            "%s: at %.2f mm the canvas of %d units prints its largest lettering at %.2f \
             pt and its smallest at %.2f pt",
            basename(path),
            width_mm,
            size(fig.scene)[1],
            largest * scale,
            smallest * scale,
        )
        limits = if narrowest <= widest
            @sprintf(
                "between %.2f and %.2f mm the largest stays at %g pt or less, the \
                 smallest at %g pt or more and its exponents at %g pt or more",
                narrowest,
                widest,
                LABEL_MAX_PT,
                TICKLABEL_MIN_PT,
                SCRIPT_MIN_PT,
            )
        else
            # the largest lettering is more than 12 / 8.33 times the smallest
            @sprintf(
                "at no width does the largest stay at %g pt or less (up to %.2f mm) \
                 while the smallest stays at %g pt or more and its exponents at %g pt \
                 or more (from %.2f mm)",
                LABEL_MAX_PT,
                widest,
                TICKLABEL_MIN_PT,
                SCRIPT_MIN_PT,
                narrowest,
            )
        end
        @warn sizes * "; " * limits
    end
    directory = dirname(target)
    mkpath(directory)
    # Makie takes the format from the extension, so the temporary file carries it as well
    temporary = tempname(directory; cleanup = false) * ext
    try
        if ext == ".png"
            Makie.save(temporary, fig; px_per_unit = px_per_unit(fig, width_mm; dpi))
            set_png_width!(temporary, width_mm)
        else
            Makie.save(temporary, fig; pt_per_unit = pt_per_unit(fig, width_mm))
        end
        backup && isfile(target) && move_to_backup(target, target, 1)
        mv(temporary, target; force = true)
    catch
        rm(temporary; force = true)
        rethrow()
    end
    return String(path)
end
