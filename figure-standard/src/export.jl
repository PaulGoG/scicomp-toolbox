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
    legible_fontsize(width_mm::Real; canvas_width::Real = 900, min_font_pt::Real = 7.0,
                     smallest::Real = 21 / 26) -> Float64

Font size in canvas units at which text drawn at `smallest` times the font size prints
at `min_font_pt` points when a canvas `canvas_width` units wide is exported `width_mm`
millimetres wide; never below the base size 26:
`max(26, min_font_pt / smallest * canvas_width / (width_mm / 25.4 * 72))`.

The layout itself is not changed for a narrow print: a figure exported at a smaller
width is the same picture, smaller. This function is for a journal that states a
smallest type size. The default `smallest = 21 / 26` is the size of the annotations of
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

"""
    save_figure(path::AbstractString, fig::Figure; width_mm::Real = PRINT_WIDTH_MM,
                dpi::Real = 300, backup::Bool = true) -> String

Export `fig` to `path` so that it is `width_mm` millimetres wide in print, by default
[`PRINT_WIDTH_MM`](@ref), 165 mm, and return `path`. The format follows the extension:
`.pdf`, `.svg` and `.eps` are written at [`pt_per_unit`](@ref)`(fig, width_mm)`, `.png`
at [`px_per_unit`](@ref)`(fig, width_mm; dpi)`, which carries at least four pixels per
unit, `max(4, …)`, and so may exceed `dpi`.
Cairo sizes a page in whole points, so the exported width lies within half a point
(0.18 mm) of `width_mm`. A PNG states its printed width in its pHYs chunk.

A backend, CairoMakie, must be loaded by the caller. The directory of `path` is created
when missing. The figure is first written to a temporary file next to `path`, so that a
failed export leaves the target untouched and no partial file behind. With
`backup = true` an existing target is kept under the numbering of DrWatson's `safesave`:
`name.ext` becomes `name_#1.ext`, earlier backups move up by one, and the newest backup
is always number one. A target whose own name ends in `_#k` is treated like any other
name. With `backup = false` an existing file is replaced.

Throws `ArgumentError`, before anything is written, for an extension other than the four
above or none, when `width_mm` or `dpi` is not positive and finite, when `path` exists
and is not a file, and for a PNG whose pixel density at `width_mm` exceeds what the
32-bit field of its pHYs chunk holds (a width below about a micrometre).

# Example
```julia
using CairoMakie
save_figure("decay.pdf", fig)  # 165 mm wide
save_figure("decay.pdf", fig; width_mm = 86)
save_figure("decay.png", fig; width_mm = 86, dpi = 600)
```
"""
function save_figure(
    path::AbstractString,
    fig::Figure;
    width_mm::Real = PRINT_WIDTH_MM,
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
