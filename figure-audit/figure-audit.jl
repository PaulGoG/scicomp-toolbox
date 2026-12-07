#!/usr/bin/env julia
# figure-audit — checks exported figures (PDF, PNG, SVG) against the printed column width
# and the typographic requirements of a manuscript: width, printed height, pages, fonts,
# text size, raster resolution, vector siblings and colour. One line per figure; the exit
# status is non-zero when a figure fails, so the tool can gate a manuscript build.
#
#   julia run.jl figure-audit PATH ... [--column single|double | --width MM] [--strict]
#                                      [--verbose] [--no-ocr] [--csv FILE] [--config PATH]

using Pkg
Pkg.activate(@__DIR__; io = devnull)
Pkg.instantiate(; io = devnull)

using Cairo: Cairo
using Poppler_jll: Poppler_jll
using Printf: @sprintf
using TOML: TOML

const MM_PER_PT = 25.4 / 72
const COLUMNS = ("single", "double")
const FIGURE_EXTENSIONS = (".pdf", ".png", ".svg")

# --- settings --------------------------------------------------------------------------

"""
    AuditSettings(default_column, single_mm, double_mm, tolerance_mm, max_height_mm,
                  min_font_pt, min_script_pt, require_subset, min_dpi, ocr_enabled,
                  tesseract, ocr_render_dpi, ocr_min_confidence, ocr_language,
                  ocr_max_megapixels, min_digit_mm)

Validated configuration: the column whose width is the target by default (`"single"` or
`"double"`), the two column widths, the tolerance on the exported width and the largest
printed height [mm]; the smallest printed size of lettering and of sub- and superscripts
[pt] and whether a font embedded without subsetting fails; the smallest raster
resolution at the printed size [dpi]; whether figures without readable text are measured
by OCR, the Tesseract executable, the resolution of the render it reads [dpi], the
lowest word confidence of a numeral that counts [%], the language data Tesseract reads
with, the largest render made for OCR [megapixels] and the smallest median height of the
numerals at the printed size [mm].
"""
struct AuditSettings
    default_column::String
    single_mm::Float64
    double_mm::Float64
    tolerance_mm::Float64
    max_height_mm::Float64
    min_font_pt::Float64
    min_script_pt::Float64
    require_subset::Bool
    min_dpi::Int
    ocr_enabled::Bool
    tesseract::String
    ocr_render_dpi::Int
    ocr_min_confidence::Int
    ocr_language::String
    ocr_max_megapixels::Float64
    min_digit_mm::Float64
end

function reject_unknown_keys(table::AbstractDict, known, context::AbstractString)
    for key in keys(table)
        key in known || throw(
            ArgumentError("unknown key '$key' at $context; allowed: $(join(known, ", "))"),
        )
    end
    return nothing
end

function section(raw::AbstractDict, name::AbstractString)
    table = get(raw, name, Dict{String, Any}())
    table isa AbstractDict || throw(ArgumentError("[$name] must be a table"))
    return table
end

"""
    bounded_real(table, key, default, context, bounds, valid) -> Float64

Value of `key` in `table` (`default` when absent) as a `Float64`. Integers are accepted,
`Bool` and non-finite values are not; `valid` tests the bounds and `bounds` states them
in the error message.
"""
function bounded_real(
    table::AbstractDict,
    key::AbstractString,
    default::Float64,
    context::AbstractString,
    bounds::AbstractString,
    valid::Function,
)
    value = get(table, key, default)
    (value isa Real && !(value isa Bool) && isfinite(value) && valid(value)) ||
        throw(ArgumentError("$context.$key must be a number $bounds, got $(repr(value))"))
    return Float64(value)
end

"""
    bounded_integer(table, key, default, context, bounds, valid) -> Int

Value of `key` in `table` (`default` when absent) as an `Int`. `Bool` and non-integer
numbers are not accepted; `valid` tests the bounds and `bounds` states them in the error
message.
"""
function bounded_integer(
    table::AbstractDict,
    key::AbstractString,
    default::Int,
    context::AbstractString,
    bounds::AbstractString,
    valid::Function,
)
    value = get(table, key, default)
    (value isa Integer && !(value isa Bool) && valid(value)) ||
        throw(ArgumentError("$context.$key must be an integer $bounds, got $(repr(value))"))
    return Int(value)
end

"""
    validate_settings(raw::AbstractDict) -> AuditSettings

Enforce the schema of the configuration tables `[columns]`, `[typography]`, `[raster]`
and `[ocr]`; absent keys take the defaults of the shipped `config.toml`. Besides the
column, typography and raster limits this yields `min_script_pt`, at most `min_font_pt`,
and the OCR fields `ocr_enabled`, `tesseract`, `ocr_render_dpi`, `ocr_min_confidence`,
`ocr_language` (letters, digits, `_` and `+` only), `ocr_max_megapixels` and
`min_digit_mm`. Fails with an `ArgumentError` naming the offending key.
"""
function validate_settings(raw::AbstractDict)
    reject_unknown_keys(raw, ("columns", "typography", "raster", "ocr"), "top level")
    columns = section(raw, "columns")
    typography = section(raw, "typography")
    raster = section(raw, "raster")
    ocr = section(raw, "ocr")
    reject_unknown_keys(
        columns,
        ("default", "single_mm", "double_mm", "tolerance_mm", "max_height_mm"),
        "[columns]",
    )
    reject_unknown_keys(
        typography,
        ("min_font_pt", "min_script_pt", "require_subset"),
        "[typography]",
    )
    reject_unknown_keys(raster, ("min_dpi",), "[raster]")
    reject_unknown_keys(
        ocr,
        (
            "enabled",
            "tesseract",
            "render_dpi",
            "min_confidence",
            "language",
            "max_megapixels",
            "min_digit_mm",
        ),
        "[ocr]",
    )

    default_column = get(columns, "default", "double")
    default_column in COLUMNS || throw(
        ArgumentError(
            "[columns].default must be \"single\" or \"double\", got $(repr(default_column))",
        ),
    )
    column_number(key, default, bounds, valid) =
        bounded_real(columns, key, default, "[columns]", bounds, valid)
    single_mm = column_number("single_mm", 86.0, "in [40, 400]", x -> 40 <= x <= 400)
    double_mm = column_number("double_mm", 178.0, "in [40, 400]", x -> 40 <= x <= 400)
    tolerance_mm = column_number("tolerance_mm", 1.0, ">= 0", x -> x >= 0)
    max_height_mm = column_number("max_height_mm", 230.0, "in (0, 500]", x -> 0 < x <= 500)
    min_font_pt = bounded_real(
        typography,
        "min_font_pt",
        7.0,
        "[typography]",
        "in (0, 72]",
        x -> 0 < x <= 72,
    )
    # without a value of its own the floor of the scripts is never above the lettering's
    min_script_pt = bounded_real(
        typography,
        "min_script_pt",
        min(5.5, min_font_pt),
        "[typography]",
        "in (0, min_font_pt] = (0, $min_font_pt]",
        x -> 0 < x <= min_font_pt,
    )
    require_subset = get(typography, "require_subset", false)
    require_subset isa Bool || throw(
        ArgumentError(
            "[typography].require_subset must be a boolean, got $(repr(require_subset))",
        ),
    )
    min_dpi = bounded_integer(
        raster,
        "min_dpi",
        300,
        "[raster]",
        "in [1, 10000]",
        x -> 1 <= x <= 10000,
    )
    ocr_enabled = get(ocr, "enabled", true)
    ocr_enabled isa Bool ||
        throw(ArgumentError("[ocr].enabled must be a boolean, got $(repr(ocr_enabled))"))
    tesseract = get(ocr, "tesseract", "tesseract")
    # a name or a path: something to read at either end, and no control character
    (
        tesseract isa AbstractString &&
        occursin(r"\A\S(?:.*\S)?\z"s, tesseract) &&
        !any(iscntrl, tesseract)
    ) || throw(
        ArgumentError(
            "[ocr].tesseract must be the name or the path of a program, without blank ends or control characters, got $(repr(tesseract))",
        ),
    )
    ocr_render_dpi = bounded_integer(
        ocr,
        "render_dpi",
        600,
        "[ocr]",
        "in [150, 2400]",
        x -> 150 <= x <= 2400,
    )
    ocr_min_confidence = bounded_integer(
        ocr,
        "min_confidence",
        80,
        "[ocr]",
        "in [0, 100]",
        x -> 0 <= x <= 100,
    )
    ocr_language = get(ocr, "language", "eng")
    (ocr_language isa AbstractString && occursin(r"\A[A-Za-z0-9_+]+\z", ocr_language)) ||
        throw(
            ArgumentError(
                "[ocr].language must be a string of letters, digits, \"_\" and \"+\", got $(repr(ocr_language))",
            ),
        )
    ocr_max_megapixels = bounded_real(
        ocr,
        "max_megapixels",
        200.0,
        "[ocr]",
        "in (0, 1000]",
        x -> 0 < x <= 1000,
    )
    min_digit_mm =
        bounded_real(ocr, "min_digit_mm", 1.6, "[ocr]", "in (0, 25]", x -> 0 < x <= 25)
    return AuditSettings(
        String(default_column),
        single_mm,
        double_mm,
        tolerance_mm,
        max_height_mm,
        min_font_pt,
        min_script_pt,
        require_subset,
        Int(min_dpi),
        ocr_enabled,
        String(tesseract),
        ocr_render_dpi,
        ocr_min_confidence,
        String(ocr_language),
        ocr_max_megapixels,
        min_digit_mm,
    )
end

"""
    load_settings(path::AbstractString) -> AuditSettings

Parse and validate a configuration file.
"""
function load_settings(path::AbstractString)
    isfile(path) || throw(ArgumentError("configuration file not found: $path"))
    raw = try
        TOML.parsefile(path)
    catch err
        err isa TOML.ParserError || rethrow()
        throw(ArgumentError("$path: $(sprint(showerror, err))"))
    end
    return validate_settings(raw)
end

"""
    column_width(settings::AuditSettings, column::AbstractString) -> Float64

Width [mm] of the `"single"` or `"double"` column.
"""
column_width(settings::AuditSettings, column::AbstractString) =
    column == "single" ? settings.single_mm : settings.double_mm

# --- results ---------------------------------------------------------------------------

"""
    CheckResult(check::Symbol, status::Symbol, detail::String)

Outcome of one check of one figure. `status` is `:pass`, `:fail`, `:warn`, `:info` (a
statement that never fails) or `:skip` (the check does not apply); `detail` is the
human-readable finding.
"""
struct CheckResult
    check::Symbol
    status::Symbol
    detail::String
end

"""
    FigureReport(path, format, width_mm, height_mm, scale, checks)

Audit of one figure: its path, its format (`:pdf`, `:png` or `:svg`), its exported width
and height [mm] (`nothing` when the file records no physical size), the factor by which
LaTeX scales it to the target width (target width divided by exported width, `nothing`
when the width is unknown) and the results of the checks in reporting order. An
unreadable file holds the single check `readable`.
"""
struct FigureReport
    path::String
    format::Symbol
    width_mm::Union{Float64, Nothing}
    height_mm::Union{Float64, Nothing}
    scale::Union{Float64, Nothing}
    checks::Vector{CheckResult}
end

"""
    PdfFont(name, type, encoding, embedded, subset)

One row of `pdffonts`: font name, font type (`"Type 1C"`, `"TrueType (CID)"`, ...),
encoding, and whether the font is embedded and subset.
"""
struct PdfFont
    name::String
    type::String
    encoding::String
    embedded::Bool
    subset::Bool
end

"""
    PdfImage(page, kind, width, height, colour, bits, x_ppi, y_ppi)

One image row of `pdfimages -list`: page, kind (`"image"`), pixel width and height,
colour space, bits per component, and the resolution at which the page draws it [ppi];
`NaN` where Poppler reports none.
"""
struct PdfImage
    page::Int
    kind::String
    width::Int
    height::Int
    colour::String
    bits::Int
    x_ppi::Float64
    y_ppi::Float64
end

"""
    TextRun(left, top, width, height, size, text)

One text run of `pdftohtml -xml`, scaled to points: the left and top edges of its box
measured from the left and top edges of the page, its width (0 for text turned by a
quarter, as pdftohtml reports it) and height, its font size, and its text with tags
removed and entities decoded.
"""
struct TextRun
    left::Float64     # of the run's box, from the left edge of the page [pt]
    top::Float64      # of the run's box, from the top edge of the page [pt]
    width::Float64    # [pt]; 0 for text turned by a quarter, as pdftohtml reports it
    height::Float64   # [pt]
    size::Float64     # font size [pt]
    text::String
end

"""
    UnreadableFigure(detail::String)

Raised by the readers when a figure cannot be parsed; [`audit_figure`](@ref) turns it
into a report holding the single check `readable` with `detail`.
"""
struct UnreadableFigure <: Exception
    detail::String
end

Base.showerror(io::IO, err::UnreadableFigure) = print(io, "unreadable figure: ", err.detail)

# --- Poppler ---------------------------------------------------------------------------

"""
    poppler(product::Function, args::Vector{String})
        -> (ok::Bool, stdout_text::String, stderr_text::String, exit_code::Int)

Run the Poppler executable of the `Poppler_jll` product function `product` with `args`,
whatever its exit status, and capture its standard output and error separately. `ok` is
true when the process exited with status 0 and was not killed by a signal.
"""
function poppler(product::Function, args::Vector{String})
    out = IOBuffer()
    err = IOBuffer()
    process = run(pipeline(ignorestatus(`$(product()) $args`); stdout = out, stderr = err))
    return success(process), String(take!(out)), String(take!(err)), process.exitcode
end

# Standard output of a Poppler call. Poppler reports "Syntax Warning" lines on stderr for
# files it can still read, so only the process status decides; on failure the last
# non-empty stderr line becomes the detail of the `readable` check.
function poppler_output(product::Function, args::Vector{String})
    ok, out, err, code = poppler(product, args)
    ok && return out
    lines = filter(!isempty, strip.(split(err, '\n')))
    detail = isempty(lines) ? "$(nameof(product)) exited with status $code" : last(lines)
    throw(UnreadableFigure(String(detail)))
end

"""
    pdf_info(path) -> (pages::Int, width_pt::Float64, height_pt::Float64,
                       media_width_pt::Float64, producer::String)

Page count, size of the first page as displayed [pt], width of its MediaBox as displayed
[pt] and producer (empty when absent), read with `pdfinfo -box`. The page size is the
CropBox; a page rotated by 90° or 270° swaps width and height, and the displayed MediaBox
width is then its vertical extent. Without a MediaBox line the CropBox size stands in for
it. Throws [`UnreadableFigure`](@ref) when Poppler cannot read the file.
"""
function pdf_info(path::AbstractString)
    text = poppler_output(Poppler_jll.pdfinfo, ["-box", String(path)])
    pages = match(r"(?m)^Pages:\s+(\d+)", text)
    page_size = match(r"(?m)^Page size:\s+([0-9.]+) x ([0-9.]+) pts", text)
    (pages === nothing || page_size === nothing) &&
        throw(UnreadableFigure("pdfinfo reports no page count or page size"))
    producer = match(r"(?m)^Producer:[ \t]*(.*)$", text)
    width = parse(Float64, page_size.captures[1])
    height = parse(Float64, page_size.captures[2])
    rotation_line = match(r"(?m)^Page rot:\s+(-?\d+)", text)
    rotation = rotation_line === nothing ? 0 : parse(Int, rotation_line.captures[1])
    media_line = match(r"(?m)^MediaBox:\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)", text)
    corners = media_line === nothing ? nothing : tryparse.(Float64, media_line.captures)
    media_width, media_height =
        (corners === nothing || any(isnothing, corners)) ? (width, height) :
        (corners[3] - corners[1], corners[4] - corners[2])
    rotated = mod(rotation, 360) in (90, 270)
    return (;
        pages = parse(Int, pages.captures[1]),
        width_pt = rotated ? height : width,
        height_pt = rotated ? width : height,
        media_width_pt = rotated ? media_height : media_width,
        producer = producer === nothing ? "" : String(strip(producer.captures[1])),
    )
end

# name, type, encoding, emb, sub, uni and object ID of a pdffonts row; the ID is a number
# and a generation, or [none] for a font that is not an indirect object
const PDFFONTS_ROW =
    r"^(.*?)\s+((?:CID )?(?:Type 1C?|Type 3|TrueType|Type 0C?)(?: \(OT\))?|unknown)\s+(\S+)\s+(yes|no)\s+(yes|no)\s+(yes|no)\s+(?:\d+\s+\d+|\[none\])\s*$"

"""
    parse_pdffonts(text::AbstractString) -> Vector{PdfFont}

Fonts in the output `text` of `pdffonts`; empty when it lists none. The name column is
padded but never truncated, so a long name shifts the later columns: each row is matched
from the font type onwards. Throws [`UnreadableFigure`](@ref) when the header is missing
or a row is not understood.
"""
function parse_pdffonts(text::AbstractString)
    lines = split(text, '\n')
    at = findfirst(line -> startswith(line, "name"), lines)
    at === nothing && throw(UnreadableFigure("pdffonts prints no header"))
    fonts = PdfFont[]
    # the line after the header is the dash line
    for line in lines[(at + 2):end]
        isempty(strip(line)) && continue
        m = match(PDFFONTS_ROW, line)
        m === nothing &&
            throw(UnreadableFigure("pdffonts row not understood: " * strip(line)))
        push!(
            fonts,
            PdfFont(
                String(strip(m.captures[1])),
                String(m.captures[2]),
                String(m.captures[3]),
                m.captures[4] == "yes",
                m.captures[5] == "yes",
            ),
        )
    end
    return fonts
end

"""
    pdf_fonts(path) -> Vector{PdfFont}

Fonts listed by `pdffonts`, parsed by [`parse_pdffonts`](@ref); empty when the file
holds no text.
"""
pdf_fonts(path::AbstractString) =
    parse_pdffonts(poppler_output(Poppler_jll.pdffonts, [String(path)]))

"""
    xml_attribute(attributes::AbstractString, name::AbstractString)
        -> Union{String, Nothing}

Value of the attribute `name` in the attribute text `attributes` of an XML start tag,
in single or double quotes and in any order; `nothing` when it is absent.
"""
function xml_attribute(attributes::AbstractString, name::AbstractString)
    m = match(Regex("\\s$name\\s*=\\s*([\"'])(.*?)\\1"), attributes)
    return m === nothing ? nothing : String(m.captures[2])
end

"""
    xml_text(content::AbstractString) -> String

Character content of an XML fragment: tags removed, the entities `&lt;`, `&gt;`,
`&quot;`, `&apos;` and `&amp;` decoded, surrounding whitespace stripped.
"""
function xml_text(content::AbstractString)
    bare = replace(content, r"<[^>]*>" => "")
    # one pass, so that "&amp;lt;" becomes "&lt;" and not "<"
    decoded = replace(
        bare,
        "&lt;" => "<",
        "&gt;" => ">",
        "&quot;" => "\"",
        "&apos;" => "'",
        "&amp;" => "&",
    )
    return String(strip(decoded))
end

"""
    run_length(attributes::AbstractString, name::AbstractString) -> Float64

Numeric attribute `name` of a `<text>` element of pdftohtml. Throws
[`UnreadableFigure`](@ref) when it is absent or not a number.
"""
function run_length(attributes::AbstractString, name::AbstractString)
    text = xml_attribute(attributes, name)
    value = text === nothing ? nothing : tryparse(Float64, text)
    value === nothing &&
        throw(UnreadableFigure("pdftohtml reports a text run without a numeric $name"))
    return value
end

"""
    parse_text_runs(xml::AbstractString, media_width_pt::Real) -> Vector{TextRun}

Text runs of the first `<page>` element of the output `xml` of `pdftohtml -xml`; empty
when there are none. A `<fontspec>` gives the size of the font whose id a `<text>`
element names; the content of a run loses its `<i>`, `<b>` and `<a>` tags and has its
entities decoded, and a run with no visible text is dropped. pdftohtml scales the
MediaBox as displayed by its zoom, so every length and size `S` on a page `W` units wide
is `S * media_width_pt / W` points, with `media_width_pt` the displayed MediaBox width.
Throws [`UnreadableFigure`](@ref) when a run names a font without specification, and,
when there is a run, when the page width is missing or zero.
"""
function parse_text_runs(xml::AbstractString, media_width_pt::Real)
    font_sizes = Dict{String, Float64}()
    for m in eachmatch(r"<fontspec\b[^>]*>", xml)
        id = xml_attribute(m.match, "id")
        size = xml_attribute(m.match, "size")
        value = size === nothing ? nothing : tryparse(Float64, size)
        (id === nothing || value === nothing) && continue
        font_sizes[id] = value
    end
    page = match(r"<page\b([^>]*)>", xml)
    body = if page === nothing
        xml
    else
        start = page.offset + ncodeunits(page.match)
        stop = findnext("</page>", xml, start)
        stop === nothing ? SubString(xml, start) :
        SubString(xml, start, prevind(xml, first(stop)))
    end
    raw = TextRun[]
    for m in eachmatch(r"<text\b([^>]*)>(.*?)</text>"s, body)
        attributes, content = m.captures[1], m.captures[2]
        text = xml_text(content)
        isempty(text) && continue
        font = xml_attribute(attributes, "font")
        size = font === nothing ? nothing : get(font_sizes, font, nothing)
        size === nothing &&
            throw(UnreadableFigure("pdftohtml names a font without specification"))
        push!(
            raw,
            TextRun(
                run_length(attributes, "left"),
                run_length(attributes, "top"),
                run_length(attributes, "width"),
                run_length(attributes, "height"),
                size,
                text,
            ),
        )
    end
    isempty(raw) && return TextRun[]
    width = page === nothing ? nothing : xml_attribute(page.captures[1], "width")
    zoomed_width = width === nothing ? nothing : tryparse(Float64, width)
    zoomed_width === nothing && throw(UnreadableFigure("pdftohtml reports no page width"))
    zoomed_width > 0 || throw(UnreadableFigure("pdftohtml reports a page width of 0"))
    factor = media_width_pt / zoomed_width
    return [
        TextRun(
            r.left * factor,
            r.top * factor,
            r.width * factor,
            r.height * factor,
            r.size * factor,
            r.text,
        ) for r in raw
    ]
end

"""
    pdf_text_runs(path, media_width_pt) -> Vector{TextRun}

Text runs of the first page, read with `pdftohtml -xml -i -zoom 3` and parsed by
[`parse_text_runs`](@ref); empty when the page holds no text.
"""
pdf_text_runs(path::AbstractString, media_width_pt::Real) = parse_text_runs(
    poppler_output(
        Poppler_jll.pdftohtml,
        ["-xml", "-i", "-zoom", "3", "-stdout", String(path)],
    ),
    media_width_pt,
)

function ppi_value(text::AbstractString)
    value = tryparse(Float64, text)
    return (value === nothing || !isfinite(value)) ? NaN : value
end

"""
    parse_pdfimages(text::AbstractString) -> Vector{PdfImage}

Images in the output `text` of `pdfimages -list`; soft masks and stencils are left out.
The resolutions are read from the end of a row, since an inline image prints the single
token `[inline]` as its object ID. A resolution that Poppler reports as `inf` or not at
all is `NaN`. Throws [`UnreadableFigure`](@ref) when the header is missing.
"""
function parse_pdfimages(text::AbstractString)
    lines = split(text, '\n')
    at = findfirst(line -> !isempty(strip(line)), lines)
    (at === nothing || !startswith(lstrip(lines[at]), "page")) &&
        throw(UnreadableFigure("pdfimages prints no header"))
    images = PdfImage[]
    for line in lines
        fields = split(line)
        # the header and the dash line fail this test as well
        (length(fields) >= 14 && fields[3] == "image") || continue
        page, width, height, bits = tryparse.(Int, fields[[1, 4, 5, 8]])
        any(isnothing, (page, width, height, bits)) && continue
        push!(
            images,
            PdfImage(
                page,
                String(fields[3]),
                width,
                height,
                String(fields[6]),
                bits,
                ppi_value(fields[end - 3]),
                ppi_value(fields[end - 2]),
            ),
        )
    end
    return images
end

"""
    pdf_images(path) -> Vector{PdfImage}

Images listed by `pdfimages -list`, parsed by [`parse_pdfimages`](@ref).
"""
pdf_images(path::AbstractString) =
    parse_pdfimages(poppler_output(Poppler_jll.pdfimages, ["-list", String(path)]))

# --- PNG and SVG -----------------------------------------------------------------------

const PNG_SIGNATURE = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
const PNG_COLOUR_TYPES = Dict(
    0 => "greyscale",
    2 => "RGB",
    3 => "palette",
    4 => "greyscale with alpha",
    6 => "RGBA",
)

be32(bytes::AbstractVector{UInt8}, i::Int) =
    (Int(bytes[i]) << 24) | (Int(bytes[i + 1]) << 16) | (Int(bytes[i + 2]) << 8) |
    Int(bytes[i + 3])

"""
    png_info(path) -> (width, height, bit_depth, colour::String, ppu, ppu_y)

Pixel width and height, bit depth and colour type of a PNG file from its IHDR chunk,
and the horizontal and vertical pixels per metre of its pHYs chunk (`ppu` and `ppu_y`,
each `nothing` when the chunk is absent, its unit is not the metre or the value is not
positive). CRCs are not verified. Throws [`UnreadableFigure`](@ref) for a file without
the PNG signature, a valid IHDR chunk or the closing IEND chunk.
"""
function png_info(path::AbstractString)
    bytes = read(path)
    (length(bytes) >= 8 && bytes[1:8] == PNG_SIGNATURE) ||
        throw(UnreadableFigure("not a PNG file"))
    header = nothing
    ppu = nothing
    ppu_y = nothing
    ended = false
    position = 9
    # chunk: 4-byte big-endian length, 4-byte type, data, 4-byte CRC
    while position + 7 <= length(bytes)
        chunk_length = be32(bytes, position)
        chunk_type = String(bytes[(position + 4):(position + 7)])
        if chunk_type == "IEND"
            ended = true
            break
        end
        first_byte = position + 8
        last_byte = first_byte + chunk_length - 1
        last_byte + 4 <= length(bytes) ||
            throw(UnreadableFigure("truncated $chunk_type chunk"))
        data = @view bytes[first_byte:last_byte]
        if chunk_type == "IHDR" && chunk_length == 13
            header = (;
                width = be32(data, 1),
                height = be32(data, 5),
                bit_depth = Int(data[9]),
                colour_type = Int(data[10]),
            )
        elseif chunk_type == "pHYs" && chunk_length == 9
            ppu = (data[9] == 0x01 && be32(data, 1) > 0) ? Float64(be32(data, 1)) : nothing
            ppu_y =
                (data[9] == 0x01 && be32(data, 5) > 0) ? Float64(be32(data, 5)) : nothing
        end
        position = last_byte + 5
    end
    ended || throw(UnreadableFigure("truncated file: no IEND chunk"))
    header === nothing && throw(UnreadableFigure("no IHDR chunk"))
    colour = get(PNG_COLOUR_TYPES, header.colour_type, "colour type $(header.colour_type)")
    return (;
        width = header.width,
        height = header.height,
        bit_depth = header.bit_depth,
        colour,
        ppu,
        ppu_y,
    )
end

# points per unit of the SVG length units; unitless lengths are user units, taken as px
const SVG_UNITS = Dict(
    "pt" => 1.0,
    "px" => 0.75,
    "" => 0.75,
    "mm" => 72 / 25.4,
    "cm" => 72 / 2.54,
    "in" => 72.0,
    "pc" => 12.0,
)

function svg_attribute(tag::AbstractString, name::AbstractString)
    m = match(Regex("\\s$name\\s*=\\s*([\"'])(.*?)\\1"), tag)
    return m === nothing ? nothing : String(strip(m.captures[2]))
end

svg_length(::Nothing) = nothing
function svg_length(text::AbstractString)
    m = match(r"^([0-9]*\.?[0-9]+(?:[eE][+-]?[0-9]+)?)\s*([a-zA-Z]*)$", text)
    m === nothing && return nothing
    factor = get(SVG_UNITS, lowercase(m.captures[2]), nothing)
    factor === nothing && return nothing
    value = parse(Float64, m.captures[1]) * factor
    return (isfinite(value) && value > 0) ? value : nothing
end

"""
    svg_info(text) -> (width_pt, height_pt, texts::Int, images::Int)

Width and height [pt] from the `width` and `height` attributes of the root `<svg>` tag
(units pt, pc, px or none at 0.75 pt per px, mm, cm, in; a length that is not positive
counts as absent). A viewBox with positive width and height fills the gaps: both from
the viewBox in px when both attributes are absent, the missing one from the other and
the viewBox aspect ratio when one is. Either is `nothing` when nothing gives it. Also
returns the numbers of `<text>` and `<image>` elements in the whole text. Throws
[`UnreadableFigure`](@ref) when there is no root tag.
"""
function svg_info(text::AbstractString)
    root = match(r"<svg\b[^>]*>", text)
    root === nothing && throw(UnreadableFigure("no <svg> root element"))
    tag = root.match
    width_pt = svg_length(svg_attribute(tag, "width"))
    height_pt = svg_length(svg_attribute(tag, "height"))
    box = svg_attribute(tag, "viewBox")
    if box !== nothing && (width_pt === nothing || height_pt === nothing)
        values = tryparse.(Float64, split(box, r"[\s,]+"; keepempty = false))
        if length(values) == 4 && !any(isnothing, values) && values[3] > 0 && values[4] > 0
            if width_pt === nothing && height_pt === nothing
                width_pt = values[3] * SVG_UNITS["px"]
                height_pt = values[4] * SVG_UNITS["px"]
            elseif height_pt === nothing
                height_pt = width_pt * values[4] / values[3]
            else
                width_pt = height_pt * values[3] / values[4]
            end
        end
    end
    return (;
        width_pt,
        height_pt,
        texts = count(r"<text\b", text),
        images = count(r"<image\b", text),
    )
end

# --- sub- and superscripts -------------------------------------------------------------

const SCRIPT_RATIO = 0.75   # a script is at most this fraction of the size of its base
const SCRIPT_GAP = 0.35     # largest distance between a base and its script, in font sizes of the base
const BASELINE_FRACTION = 0.8   # baseline of a run below the top of its box, in box heights
const SCRIPT_SHIFT = 0.1        # smallest baseline offset of a script from its base, in font sizes of the base

"""
    script_flags(runs::Vector{TextRun}) -> BitVector

Whether each run is a sub- or superscript. A run is a script by its place beside a
larger run, not by its size alone. The baseline of a run lies `BASELINE_FRACTION` box
heights below the top of its box. pdftohtml reports a run turned by a quarter, in either
reading direction, with width 0 and the box it would have upright at its origin, so its
baseline is the y of its origin and neither its extent nor its direction is known.

An upright run `r` is a script of an upright run `b` when it is at most `SCRIPT_RATIO`
times the size of `b`, its box shares the line of `b`, its baseline lies at least
`SCRIPT_SHIFT` font sizes of `b` off that of `b`, and it begins within `SCRIPT_GAP` font
sizes of `b`'s right edge or ends within as much of its left edge. Smaller text on the
baseline of a larger run is lettering.

A turned run `r` is a script of a turned run `b` when it is at most `SCRIPT_RATIO` times
the size of `b`, its origin is shifted across the line by `SCRIPT_SHIFT` to one font size
of `b`, and the distance of the two origins along the line is at most
`(length(b.text) + 1)` font sizes of `b`, the reach of the base in either direction.

A run that continues a script is a script as well, so that the digits after the minus
sign of an exponent, which pdftohtml reports as a run of their own, count with it: an
upright run within a tenth of the size of an upright script that begins within
`SCRIPT_GAP` font sizes of its right edge, on its line and within `SCRIPT_SHIFT` font
sizes of its baseline; a turned run within a tenth of the size of a turned script whose
origin lies within `SCRIPT_SHIFT` font sizes of the script's across the line and within
the script's reach along it. This is repeated until no run is added.
"""
function script_flags(runs::Vector{TextRun})
    right(r) = r.left + r.width
    overlap(a, b) = a.top < b.top + b.height && b.top < a.top + a.height
    baseline(r) = r.top + BASELINE_FRACTION * r.height
    # distance of the origins of two turned runs along the page's y
    along(r, b) = abs(baseline(r) - baseline(b))
    upright_script(r, b) =
        b.width > 0 &&
        r.size <= SCRIPT_RATIO * b.size &&
        overlap(r, b) &&
        abs(baseline(r) - baseline(b)) >= SCRIPT_SHIFT * b.size &&
        (
            abs(r.left - right(b)) <= SCRIPT_GAP * b.size ||
            abs(right(r) - b.left) <= SCRIPT_GAP * b.size
        )
    turned_script(r, b) =
        b.width == 0 &&
        r.size <= SCRIPT_RATIO * b.size &&
        SCRIPT_SHIFT * b.size <= abs(r.left - b.left) <= b.size &&
        along(r, b) <= (length(b.text) + 1) * b.size
    upright_continuation(c, r) =
        r.width > 0 &&
        abs(c.size - r.size) <= 0.1 * r.size &&
        abs(c.left - right(r)) <= SCRIPT_GAP * r.size &&
        overlap(c, r) &&
        abs(baseline(c) - baseline(r)) <= SCRIPT_SHIFT * r.size
    turned_continuation(c, r) =
        r.width == 0 &&
        abs(c.size - r.size) <= 0.1 * r.size &&
        abs(c.left - r.left) <= SCRIPT_SHIFT * r.size &&
        along(c, r) <= (length(r.text) + 1) * r.size
    flags = falses(length(runs))
    for (i, r) in enumerate(runs)
        if r.width > 0
            flags[i] = any(b -> upright_script(r, b), runs)
        elseif r.width == 0
            flags[i] = any(b -> turned_script(r, b), runs)
        end
    end
    changed = true
    while changed
        changed = false
        for (i, c) in enumerate(runs)
            flags[i] && continue
            continues(r) =
                c.width > 0 ? upright_continuation(c, r) :
                c.width == 0 && turned_continuation(c, r)
            if any(j -> flags[j] && continues(runs[j]), eachindex(runs))
                flags[i] = true
                changed = true
            end
        end
    end
    return flags
end

# --- figures ---------------------------------------------------------------------------

"""
    PdfFigure

What Poppler reports about a PDF: path, page count, page size [mm], producer, fonts, the
text runs of the first page with their boxes and sizes [pt], and embedded images.
"""
struct PdfFigure
    path::String
    pages::Int
    width_mm::Float64
    height_mm::Float64
    producer::String
    fonts::Vector{PdfFont}
    text_runs::Vector{TextRun}
    images::Vector{PdfImage}
end

"""
    PngFigure

Header of a PNG: path, pixel width and height, bit depth, colour type, and horizontal
and vertical pixels per metre (`ppu`, `ppu_y`; `nothing` without a pHYs chunk in
metres).
"""
struct PngFigure
    path::String
    width::Int
    height::Int
    bit_depth::Int
    colour::String
    ppu::Union{Float64, Nothing}
    ppu_y::Union{Float64, Nothing}
end

"""
    SvgFigure

Root tag and content counts of an SVG: path, width and height [mm] (`nothing` when not
recorded), and the numbers of live text elements and embedded images.
"""
struct SvgFigure
    path::String
    width_mm::Union{Float64, Nothing}
    height_mm::Union{Float64, Nothing}
    texts::Int
    images::Int
end

function read_figure(path::String, ::Val{:pdf})
    info = pdf_info(path)
    return PdfFigure(
        path,
        info.pages,
        info.width_pt * MM_PER_PT,
        info.height_pt * MM_PER_PT,
        info.producer,
        pdf_fonts(path),
        pdf_text_runs(path, info.media_width_pt),
        pdf_images(path),
    )
end

function read_figure(path::String, ::Val{:png})
    info = png_info(path)
    return PngFigure(
        path,
        info.width,
        info.height,
        info.bit_depth,
        info.colour,
        info.ppu,
        info.ppu_y,
    )
end

function read_figure(path::String, ::Val{:svg})
    info = svg_info(read(path, String))
    to_mm(pt) = pt === nothing ? nothing : pt * MM_PER_PT
    return SvgFigure(
        path,
        to_mm(info.width_pt),
        to_mm(info.height_pt),
        info.texts,
        info.images,
    )
end

figure_width_mm(figure::Union{PdfFigure, SvgFigure}) = figure.width_mm
figure_width_mm(figure::PngFigure) =
    figure.ppu === nothing ? nothing : figure.width / figure.ppu * 1000
figure_height_mm(figure::Union{PdfFigure, SvgFigure}) = figure.height_mm
figure_height_mm(figure::PngFigure) =
    figure.ppu_y === nothing ? nothing : figure.height / figure.ppu_y * 1000

counted(n::Integer, noun::AbstractString) = n == 1 ? "1 $noun" : "$n $(noun)s"

# --- OCR -------------------------------------------------------------------------------

# an element of class ocrx_word: tag name, attributes, content up to the matching end tag
const HOCR_WORD = r"<(\w+)(\s[^>]*?\bclass\s*=\s*([\"'])ocrx_word\3[^>]*)>(.*?)</\1\s*>"s
const HOCR_BBOX = r"\bbbox\s+(-?\d+)\s+(-?\d+)\s+(-?\d+)\s+(-?\d+)"
const HOCR_CONFIDENCE = r"\bx_wconf\s+(-?\d+)"
# a minus sign is read as a hyphen or as one of the dashes
const NUMERAL = r"^[-−–—+]?[0-9]+(?:\.[0-9]+)?$"

# Page segmentation modes the render is read with: 11 finds sparse text, as tick labels
# are; 6 reads the page as one block and finds single digits that 11 passes over
const OCR_PAGE_MODES = (11, 6)
const INK_MARGIN = 1          # rows above and below a word box in which its ink is sought [px]
const INK_CONTRAST = 0.2      # smallest contrast of ink against its ground, of the range of luminance
const DIGIT_FRACTION = 0.6    # a digit is at least this fraction of the tallest glyph of its word high
const BASELINE_SLACK = 0.15   # and ends within this fraction of that height above the lowest digit
const STROKE_ASPECT = 8.0     # a glyph higher than this many of its widths is a rule, not a digit
const RULE_FILL = 0.75        # nor is one that fills this much of its box: a tick mark, a rule
const GROUND_REACH = 0.5      # the ground of a word is read this far around its box, in box heights
const EXPONENT_HEIGHT = 0.85  # a number read beside a word is its script when at most this fraction of it high,
const EXPONENT_SHIFT = 0.25   # ending this fraction of that word's height above or below its end,
const EXPONENT_REACH = 0.5    # and beginning within this many of that height of its right end

"""
    parse_hocr_words(hocr::AbstractString)
        -> Vector{NamedTuple{(:text, :x0, :y0, :x1, :y1, :confidence),
                             Tuple{String, Int, Int, Int, Int, Int}}}

Words of the hOCR output of Tesseract, one per element of class `ocrx_word`: its text,
with nested tags such as `<strong>` and `<em>` removed, the corners of its box [px] and
its confidence [%], read from the `title` attribute `bbox x0 y0 x1 y1; x_wconf c`.
Attributes may be quoted with single or double quotes. An element whose title lacks the
box or the confidence, or holds a number that does not parse as an `Int`, is left out.
"""
function parse_hocr_words(hocr::AbstractString)
    words = NamedTuple{
        (:text, :x0, :y0, :x1, :y1, :confidence),
        Tuple{String, Int, Int, Int, Int, Int},
    }[]
    for m in eachmatch(HOCR_WORD, hocr)
        title = xml_attribute(m.captures[2], "title")
        title === nothing && continue
        box = match(HOCR_BBOX, title)
        confidence = match(HOCR_CONFIDENCE, title)
        (box === nothing || confidence === nothing) && continue
        x0, y0, x1, y1 = tryparse.(Int, box.captures)
        word_confidence = tryparse(Int, confidence.captures[1])
        any(isnothing, (x0, y0, x1, y1, word_confidence)) && continue
        push!(
            words,
            (;
                text = xml_text(m.captures[4]),
                x0,
                y0,
                x1,
                y1,
                confidence = word_confidence,
            ),
        )
    end
    return words
end

"""
    read_luminance(png::AbstractString) -> Union{Matrix{UInt8}, Nothing}

Luminance of the pixels of the PNG file `png`, 0 for black to 255 for white, indexed
`[column, row]` from the top left. A pixel that is transparent in part counts as it
shows on white. `nothing` when Cairo cannot decode the file or holds it in another
format than eight bits per channel.
"""
function read_luminance(png::AbstractString)
    surface = Cairo.read_from_png(png)
    width, height = round(Int, surface.width), round(Int, surface.height)
    (Cairo.status(surface) == 0 && width > 0 && height > 0) || return nothing
    format = ccall(
        (:cairo_image_surface_get_format, Cairo.libcairo),
        Cint,
        (Ptr{Cvoid},),
        surface.ptr,
    )
    format in (Cairo.FORMAT_ARGB32, Cairo.FORMAT_RGB24) || return nothing
    stride = ccall(
        (:cairo_image_surface_get_stride, Cairo.libcairo),
        Cint,
        (Ptr{Cvoid},),
        surface.ptr,
    )
    Cairo.flush(surface)
    luminance = Matrix{UInt8}(undef, width, height)
    GC.@preserve surface begin
        # one 32-bit word per pixel, red in bits 16 to 23, green in 8 to 15, blue in 0 to 7
        pixels =
            unsafe_wrap(Array, Cairo.image_surface_get_data(surface), (stride ÷ 4, height))
        translucent = format == Cairo.FORMAT_ARGB32
        for row in 1:height, column in 1:width
            pixel = pixels[column, row]
            # with an alpha (bits 24 to 31) the colours are held multiplied by it: over
            # white, every channel gains what the alpha leaves
            veil = translucent ? 0xff - ((pixel >> 24) & 0xff) : zero(pixel)
            red = min(0xff, ((pixel >> 16) & 0xff) + veil)
            green = min(0xff, ((pixel >> 8) & 0xff) + veil)
            blue = min(0xff, (pixel & 0xff) + veil)
            luminance[column, row] = (299 * red + 587 * green + 114 * blue) ÷ 1000
        end
    end
    return luminance
end

"""
    ground_of(luminance::Matrix{UInt8}, columns, rows) -> Int

Luminance of the ground on which the word in `luminance[columns, rows]` stands: the
median of the pixels around that region, as far as `GROUND_REACH` of its height on
every side and at least 4 px, without the region itself. The region alone will not do:
a tick mark read as a 1 fills its box, and its ink would pass for the ground. Where the
region leaves nothing around it, its own median is taken.
"""
function ground_of(luminance::Matrix{UInt8}, columns, rows)
    width, height = size(luminance)
    reach = max(4, round(Int, GROUND_REACH * length(rows)))
    around_columns = max(1, first(columns) - reach):min(width, last(columns) + reach)
    around_rows = max(1, first(rows) - reach):min(height, last(rows) + reach)
    around = UInt8[
        luminance[column, row] for row in around_rows for
        column in around_columns if !(column in columns && row in rows)
    ]
    isempty(around) && return round(Int, median_value(vec(luminance[columns, rows])))
    return round(Int, median_value(around))
end

"""
    digit_extent(luminance::Matrix{UInt8}, box::NTuple{4, Int})
        -> Union{NamedTuple{(:height, :top, :bottom), Tuple{Float64, Int, Int}}, Nothing}

The digits of a numeral whose word box in the render `luminance` is
`box = (x0, y0, x1, y1)`, pixels counted from the top left as hOCR does: their height
[px] and the first and last row of the render they reach. The box of a word is some
pixels larger than its ink, and it holds a raised exponent that was read as a digit, so
the ink itself is measured, in the columns of the box and `INK_MARGIN` rows beyond it.
Ink is what differs from the ground of the word ([`ground_of`](@ref)) by more than half
of the largest difference found in the box. The ink falls into
glyphs, runs of neighbouring columns. A glyph more than `STROKE_ASPECT` times as high as
wide, or one that fills `RULE_FILL` of its box, is a rule or a tick mark, which Tesseract
reads as a 1, and is left out. The digits are the glyphs at least `DIGIT_FRACTION` of the
tallest high that end within `BASELINE_SLACK` of that height above the lowest of them,
which leaves out a minus sign, a decimal point and an exponent; the height is the median
of theirs. `nothing` when the box shows no ink of a contrast of `INK_CONTRAST` or no
such glyph.
"""
function digit_extent(luminance::Matrix{UInt8}, box::NTuple{4, Int})
    width, height = size(luminance)
    # the columns of the box and no more: beside a tick mark read as a 1, a column
    # further would hold the spine it stands on and give the mark a foot
    columns = max(1, box[1] + 1):min(width, box[3])
    rows = max(1, box[2] + 1 - INK_MARGIN):min(height, box[4] + INK_MARGIN)
    (isempty(columns) || isempty(rows)) && return nothing
    region = @view luminance[columns, rows]
    ground = ground_of(luminance, columns, rows)
    lo, hi = Int.(extrema(region))
    contrast = max(ground - lo, hi - ground)
    contrast >= INK_CONTRAST * 255 || return nothing
    inked(value) = 2 * abs(Int(value) - ground) > contrast
    # glyphs as (width, top row, bottom row, inked pixels)
    glyphs = NTuple{4, Int}[]
    run, top, bottom, filled = 0, typemax(Int), 0, 0
    for column in axes(region, 1)
        first_row, last_row, count = 0, 0, 0
        for row in axes(region, 2)
            inked(region[column, row]) || continue
            first_row == 0 && (first_row = row)
            last_row = row
            count += 1
        end
        if first_row == 0
            run > 0 && push!(glyphs, (run, top, bottom, filled))
            run, top, bottom, filled = 0, typemax(Int), 0, 0
        else
            run, top, bottom, filled =
                run + 1, min(top, first_row), max(bottom, last_row), filled + count
        end
    end
    run > 0 && push!(glyphs, (run, top, bottom, filled))
    filter!(glyphs) do (wide, top, bottom, filled)
        high = bottom - top + 1
        return high <= STROKE_ASPECT * wide && filled < RULE_FILL * wide * high
    end
    isempty(glyphs) && return nothing
    heights = [glyph[3] - glyph[2] + 1 for glyph in glyphs]
    tallest = maximum(heights)
    digits = [n for n in eachindex(glyphs) if heights[n] >= DIGIT_FRACTION * tallest]
    baseline = maximum(glyphs[n][3] for n in digits)
    standing = [n for n in digits if glyphs[n][3] >= baseline - BASELINE_SLACK * tallest]
    return (;
        height = median_value(heights[standing]),
        top = first(rows) - 1 + minimum(glyphs[n][2] for n in standing),
        bottom = first(rows) - 1 + maximum(glyphs[n][3] for n in standing),
    )
end

"Height [px] of the digits of a numeral ([`digit_extent`](@ref)), or `nothing`."
function digit_height(luminance::Matrix{UInt8}, box::NTuple{4, Int})
    extent = digit_extent(luminance, box)
    return extent === nothing ? nothing : extent.height
end

"Median of `values`, the mean of the two middle ones for an even number."
function median_value(values::AbstractVector)
    sorted = sort(values)
    n = length(sorted)
    middle = n ÷ 2
    return isodd(n) ? Float64(sorted[middle + 1]) :
           (Float64(sorted[middle]) + Float64(sorted[middle + 1])) / 2
end

"Whether two words stand in the same place: their boxes share more than half of the smaller."
function same_place(a, b)
    shared =
        max(0, min(a.x1, b.x1) - max(a.x0, b.x0)) *
        max(0, min(a.y1, b.y1) - max(a.y0, b.y0))
    smaller = min((a.x1 - a.x0) * (a.y1 - a.y0), (b.x1 - b.x0) * (b.y1 - b.y0))
    return smaller > 0 && 2 * shared > smaller
end

"""
    script_of(extent, word, neighbour, beside) -> Bool

Whether the numeral `word`, with the `extent` of its digits, is a script of the word
`beside`, whose digits have the extent `neighbour`: that word holds a digit, the numeral
begins within `EXPONENT_REACH` of that word's height of its right end, is at most
`EXPONENT_HEIGHT` of it high, and ends between `EXPONENT_SHIFT` of that height and the
whole of it above the end of that word (an exponent), or as far below it (an index).
Tesseract reads the exponent of a power of ten as a number of its own, which is no
numeral of the figure.
"""
function script_of(extent, word, neighbour, beside)
    occursin(r"[0-9]", beside.text) || return false
    gap = word.x0 - beside.x1
    (-0.2 * neighbour.height <= gap <= EXPONENT_REACH * neighbour.height) || return false
    extent.height <= EXPONENT_HEIGHT * neighbour.height || return false
    shift = abs(neighbour.bottom - extent.bottom)
    return EXPONENT_SHIFT * neighbour.height <= shift <= neighbour.height
end

"""
    numeral_heights_mm(words, luminance::Matrix{UInt8}, render_dpi::Real,
                       min_confidence::Integer) -> Vector{Float64}

Printed heights [mm] of the numerals among `words`, as [`parse_hocr_words`](@ref)
returns them for one or several readings of the render `luminance`, made at
`render_dpi` at the printed width. A numeral is a word that reads as an integer or
decimal number with an optional sign and has a confidence of at least `min_confidence`
[%]; one read in the same place twice counts once, by its more confident reading, and
one read whole by one reading and in parts by another counts once, by the whole: a
numeral whose box is at least twice that of every numeral kept in its place takes their
place. Its height is that of its digits in the render ([`digit_extent`](@ref)); a word
in whose box no digit is found is left out, and so is one that stands as a script beside
another word of the readings that holds a digit and has that confidence
([`script_of`](@ref)). A number with a decimal comma is left out as well: the comma
descends below the digits.
"""
function numeral_heights_mm(
    words,
    luminance::Matrix{UInt8},
    render_dpi::Real,
    min_confidence::Integer,
)
    numerals = [
        word for word in words if
        word.confidence >= min_confidence && occursin(NUMERAL, word.text)
    ]
    sort!(numerals; by = word -> word.confidence, rev = true)
    kept = eltype(numerals)[]
    for word in numerals
        any(other -> same_place(word, other), kept) || push!(kept, word)
    end
    # the whole of which the readings kept are parts: "10.5" beside "10" and "5", or a
    # number whose box reaches into that of its exponent
    area(word) = (word.x1 - word.x0) * (word.y1 - word.y0)
    for word in numerals
        word in kept && continue
        parts = filter(other -> same_place(word, other), kept)
        (!isempty(parts) && all(part -> area(word) >= 2 * area(part), parts)) || continue
        filter!(other -> !(other in parts), kept)
        push!(kept, word)
    end
    extent_of(word) = digit_extent(luminance, (word.x0, word.y0, word.x1, word.y1))
    extents = [extent_of(word) for word in words]
    heights = Float64[]
    for word in kept
        extent = extent_of(word)
        extent === nothing && continue
        # beside a word read as surely as a numeral has to be
        script = any(zip(words, extents)) do (beside, neighbour)
            return neighbour !== nothing &&
                   beside.confidence >= min_confidence &&
                   !same_place(word, beside) &&
                   script_of(extent, word, neighbour, beside)
        end
        script || push!(heights, extent.height / render_dpi * 25.4)
    end
    return heights
end

"""
    render_height(figure, pixels::Int) -> Int

Height [px] of the render of `figure` that is `pixels` wide.
"""
render_height(figure::PdfFigure, pixels::Int) =
    round(Int, pixels * figure.height_mm / figure.width_mm)
render_height(figure::PngFigure, pixels::Int) =
    round(Int, pixels * figure.height / figure.width)

"""
    render_png(figure, settings, target_mm, pixels, png) -> Bool

Render `figure` for OCR into the PNG file `png`, `pixels` wide, at
`settings.ocr_render_dpi` at the printed width `target_mm`. A PDF is rendered by
`pdftoppm` (first page, within its CropBox, the box whose width `figure.width_mm`
states); a PNG is scaled by Cairo onto a white background. Returns whether the file was
written.
"""
function render_png(
    figure::PdfFigure,
    settings::AuditSettings,
    target_mm::Float64,
    ::Int,
    png::String,
)
    resolution = @sprintf("%.2f", settings.ocr_render_dpi * target_mm / figure.width_mm)
    base = first(splitext(png))
    ok, _, _, _ = poppler(
        Poppler_jll.pdftoppm,
        [
            "-png",
            "-cropbox",
            "-r",
            resolution,
            "-f",
            "1",
            "-l",
            "1",
            "-singlefile",
            figure.path,
            base,
        ],
    )
    return ok && isfile(png)
end
function render_png(figure::PngFigure, ::AuditSettings, ::Float64, pixels::Int, png::String)
    source = Cairo.read_from_png(figure.path)
    # a file whose header reads and whose image data do not decode
    Cairo.status(source) == 0 || return false
    surface =
        Cairo.CairoImageSurface(pixels, render_height(figure, pixels), Cairo.FORMAT_ARGB32)
    context = Cairo.CairoContext(surface)
    Cairo.set_source_rgb(context, 1, 1, 1)
    Cairo.paint(context)
    factor = pixels / figure.width
    Cairo.scale(context, factor, factor)
    Cairo.set_source_surface(context, source, 0, 0)
    Cairo.paint(context)
    Cairo.write_to_png(surface, png)
    return isfile(png)
end

"""
    tesseract_version(program::AbstractString) -> String

Version of Tesseract as `<program> --version` states it: the first whitespace-separated
token after the word `tesseract` in the first line printed on standard output or, failing
that, on standard error (`"5.5.4"`). `"unknown"` when the program cannot be started,
exits with a non-zero status or prints no such line.
"""
function tesseract_version(program::AbstractString)
    out = IOBuffer()
    err = IOBuffer()
    process = try
        run(pipeline(ignorestatus(`$program --version`); stdout = out, stderr = err))
    catch exception
        exception isa Base.IOError || rethrow()
        return "unknown"
    end
    success(process) || return "unknown"
    for text in (String(take!(out)), String(take!(err)))
        line = first(split(strip(text), '\n'))
        m = match(r"\btesseract\s+(\S+)", line)
        m === nothing || return String(m.captures[1])
    end
    return "unknown"
end

"""
    measure_numerals(figure, settings, target_mm) -> CheckResult

The measurement of [`check_numerals`](@ref): render the figure at the printed width
`target_mm` in a temporary directory, read it with Tesseract twice (`--psm 11` and
`--psm 6`, `-l <language> hocr`, the language data of `ocr_language`), measure the
digits of every numeral found in the render itself ([`numeral_heights_mm`](@ref)) and
judge the median of their printed heights against `min_digit_mm`. The details of a
result name the Tesseract version read by [`tesseract_version`](@ref). Skipped when OCR
is switched off, Tesseract is not found, the render would exceed `ocr_max_megapixels`
or fails, Tesseract cannot be started or fails (its own first line of explanation is
quoted), or fewer than three numerals are read.
"""
function measure_numerals(figure, settings::AuditSettings, target_mm::Float64)
    settings.ocr_enabled || return CheckResult(:numerals, :skip, "OCR switched off")
    tesseract = Sys.which(settings.tesseract)
    tesseract === nothing &&
        return CheckResult(:numerals, :skip, "tesseract not found; numerals not measured")
    pixels = round(Int, target_mm / 25.4 * settings.ocr_render_dpi)
    height = render_height(figure, pixels)
    pixels * height > settings.ocr_max_megapixels * 1.0e6 && return CheckResult(
        :numerals,
        :skip,
        @sprintf("render of %d × %d px too large for OCR", pixels, height),
    )
    # the heights of the numerals, or the skip that ends the measurement
    heights = mktempdir() do dir
        base = joinpath(dir, "render")
        png = base * ".png"
        render_png(figure, settings, target_mm, pixels, png) ||
            return CheckResult(:numerals, :skip, "render failed; numerals not measured")
        language = settings.ocr_language
        words = empty(parse_hocr_words(""))
        for mode in OCR_PAGE_MODES
            output = "$(base)_$mode"
            message = IOBuffer()
            process = try
                run(
                    pipeline(
                        ignorestatus(
                            `$tesseract $png $output --psm $mode -l $language hocr`,
                        );
                        stdout = devnull,
                        stderr = message,
                    ),
                )
            catch exception
                # the program cannot be started
                exception isa Base.IOError || rethrow()
                return CheckResult(
                    :numerals,
                    :skip,
                    "tesseract failed; numerals not measured",
                )
            end
            hocr = output * ".hocr"
            if !(success(process) && isfile(hocr))
                # what Tesseract says of its failure, such as language data it lacks
                said = strip(first(split(strip(String(take!(message))), '\n')))
                reason = isempty(said) ? "" : " ($said)"
                return CheckResult(
                    :numerals,
                    :skip,
                    "tesseract failed$reason; numerals not measured",
                )
            end
            append!(words, parse_hocr_words(read(hocr, String)))
        end
        luminance = read_luminance(png)
        luminance === nothing && return CheckResult(
            :numerals,
            :skip,
            "render not readable; numerals not measured",
        )
        return numeral_heights_mm(
            words,
            luminance,
            settings.ocr_render_dpi,
            settings.ocr_min_confidence,
        )
    end
    heights isa CheckResult && return heights
    n = length(heights)
    n < 3 && return CheckResult(:numerals, :skip, "fewer than three numerals read")
    version = tesseract_version(tesseract)
    sorted = sort(heights)
    middle = n ÷ 2
    median_mm = isodd(n) ? sorted[middle + 1] : (sorted[middle] + sorted[middle + 1]) / 2
    smallest = first(sorted)
    round(median_mm; digits = 2) < settings.min_digit_mm && return CheckResult(
        :numerals,
        :warn,
        @sprintf(
            "numerals %.2f mm high, median of %d read by OCR (tesseract %s; minimum %.2f mm); smallest %.2f mm",
            median_mm,
            n,
            version,
            settings.min_digit_mm,
            smallest
        ),
    )
    return CheckResult(
        :numerals,
        :pass,
        @sprintf(
            "numerals %.2f mm high, median of %d read by OCR (tesseract %s); smallest %.2f mm",
            median_mm,
            n,
            version,
            smallest
        ),
    )
end

# --- checks ----------------------------------------------------------------------------

unknown_size(::PngFigure) = "no physical size recorded (see raster)"
unknown_size(::SvgFigure) = "no physical size recorded"

"""
    check_size(figure, settings, target_mm) -> CheckResult

Exported width against the target width ± `tolerance_mm`; on failure, the factor by
which LaTeX would scale the figure. Skipped when the file records no physical size.
"""
function check_size(figure, settings::AuditSettings, target_mm::Float64)
    width = figure_width_mm(figure)
    width === nothing && return CheckResult(:size, :skip, unknown_size(figure))
    target = @sprintf("%.1f ± %.1f mm", target_mm, settings.tolerance_mm)
    abs(width - target_mm) <= settings.tolerance_mm || return CheckResult(
        :size,
        :fail,
        @sprintf(
            "%.1f mm wide, target %s (LaTeX would scale by %.3f)",
            width,
            target,
            target_mm / width
        ),
    )
    return CheckResult(:size, :pass, @sprintf("%.1f mm wide (target %s)", width, target))
end

"""
    check_height(figure, settings, target_mm) -> CheckResult

Printed height, the exported height scaled to the target width, against
`max_height_mm`. A PNG without physical size is printed at its pixel aspect ratio;
skipped for other figures whose size is unknown.
"""
function check_height(figure, settings::AuditSettings, target_mm::Float64)
    width = figure_width_mm(figure)
    height = figure_height_mm(figure)
    (width === nothing || height === nothing) &&
        return CheckResult(:height, :skip, "height unknown")
    return height_result(height * target_mm / width, settings)
end
function check_height(figure::PngFigure, settings::AuditSettings, target_mm::Float64)
    width = figure_width_mm(figure)
    height = figure_height_mm(figure)
    printed =
        (width === nothing || height === nothing) ?
        figure.height / figure.width * target_mm : height * target_mm / width
    return height_result(printed, settings)
end

function height_result(printed::Float64, settings::AuditSettings)
    printed > settings.max_height_mm && return CheckResult(
        :height,
        :fail,
        @sprintf("printed height %.1f mm exceeds %.1f mm", printed, settings.max_height_mm),
    )
    return CheckResult(:height, :pass, @sprintf("printed height %.1f mm", printed))
end

"""
    check_pages(figure, settings, target_mm) -> CheckResult

A PDF figure is one page; more pages warn. Skipped for PNG and SVG.
"""
function check_pages(figure::PdfFigure, ::AuditSettings, ::Float64)
    figure.pages > 1 &&
        return CheckResult(:pages, :warn, "$(figure.pages) pages; a figure is one page")
    return CheckResult(:pages, :pass, counted(figure.pages, "page"))
end
check_pages(::Union{PngFigure, SvgFigure}, ::AuditSettings, ::Float64) =
    CheckResult(:pages, :skip, "not paged")

"""
    check_fonts(figure, settings, target_mm) -> CheckResult

PDF: every font embedded (fail otherwise); a Type 3 font warns, and so does an embedded
font without subsetting, which fails instead under `require_subset`. SVG: the live text
elements are reported, since their fonts are resolved where the file is rendered.
Skipped for PNG and for files without text.
"""
function check_fonts(figure::PdfFigure, settings::AuditSettings, ::Float64)
    fonts = figure.fonts
    isempty(fonts) && return CheckResult(:fonts, :skip, "no text")
    unembedded = unique(f.name for f in fonts if !f.embedded)
    isempty(unembedded) ||
        return CheckResult(:fonts, :fail, "not embedded: $(join(unembedded, ", "))")
    findings = String[]
    type3 = unique(f.name for f in fonts if occursin("Type 3", f.type))
    isempty(type3) ||
        push!(findings, "Type 3 font$(length(type3) > 1 ? "s" : ""): $(join(type3, ", "))")
    # Type 3 fonts carry no subset tag
    whole = unique(f.name for f in fonts if !f.subset && !occursin("Type 3", f.type))
    isempty(whole) || push!(findings, "not subset: $(join(whole, ", "))")
    detail = join(findings, "; ")
    (settings.require_subset && !isempty(whole)) &&
        return CheckResult(:fonts, :fail, detail)
    isempty(findings) || return CheckResult(:fonts, :warn, detail)
    return CheckResult(
        :fonts,
        :pass,
        "$(counted(length(fonts), "font")) embedded and subset",
    )
end
function check_fonts(figure::SvgFigure, ::AuditSettings, ::Float64)
    figure.texts > 0 || return CheckResult(:fonts, :skip, "no text")
    return CheckResult(
        :fonts,
        :info,
        "$(counted(figure.texts, "live text element")); fonts are resolved where the file is rendered",
    )
end
check_fonts(::PngFigure, ::AuditSettings, ::Float64) = CheckResult(:fonts, :skip, "raster")

"""
Half the step in which `pdftohtml -xml -zoom 3` reports font sizes [pt]: whole numbers of
a third of a point, rounded to the nearest, so a size read from a file lies within a
sixth of a point of the size that was set.
"""
const SIZE_RESOLUTION_PT = 1 / 6

"""
    check_text_size(figure, settings, target_mm) -> CheckResult

PDF text sizes scaled to the target width: the smallest lettering against
`min_font_pt`, then the smallest sub- or superscript, as classified by
[`script_flags`](@ref), against `min_script_pt`. A size is read from the file to
`SIZE_RESOLUTION_PT` times the scale. One that reads at its minimum or above passes; one
that reads below it by more than that resolution fails; one that reads below it by less
may be at the minimum and gives a warning, lettering named before scripts. The benefit
of the doubt goes one way: a size that reads at its minimum passes although it may have
been set up to that resolution below it, so a pass holds to within the resolution. The
width of the page, which `pdftohtml` reports as a whole number as well, adds up to 0.3 %
to a reading on a figure 40 mm wide and is not counted. Skipped for PNG, SVG and files
without text.
"""
function check_text_size(figure::PdfFigure, settings::AuditSettings, target_mm::Float64)
    runs = figure.text_runs
    isempty(runs) && return CheckResult(:text_size, :skip, "no text")
    scale = target_mm / figure.width_mm
    resolution = SIZE_RESOLUTION_PT * scale
    flags = script_flags(runs)
    lettering = [r.size * scale for (r, flag) in zip(runs, flags) if !flag]
    scripts = [r.size * scale for (r, flag) in zip(runs, flags) if flag]
    # with every run classified as a script there is no base to tell them from
    isempty(lettering) && ((lettering, scripts) = (scripts, Float64[]))
    smallest = minimum(lettering)
    smallest_script = isempty(scripts) ? nothing : minimum(scripts)
    # what is judged, lettering first: its name, its smallest size and its minimum
    judged =
        Tuple{String, Float64, Float64}[("smallest text", smallest, settings.min_font_pt)]
    smallest_script === nothing ||
        push!(judged, ("sub- and superscripts", smallest_script, settings.min_script_pt))
    for (name, size, minimum_pt) in judged
        size + resolution < minimum_pt && return CheckResult(
            :text_size,
            :fail,
            @sprintf(
                "%s %.1f pt after scaling by %.3f (minimum %.1f pt)",
                name,
                size,
                scale,
                minimum_pt
            ),
        )
    end
    for (name, size, minimum_pt) in judged
        size < minimum_pt && return CheckResult(
            :text_size,
            :warn,
            @sprintf(
                "%s %.1f pt after scaling by %.3f, within the %.2f pt to which a size is read of the minimum %.1f pt",
                name,
                size,
                scale,
                resolution,
                minimum_pt
            ),
        )
    end
    detail = @sprintf(
        "text %.1f to %.1f pt after scaling by %.3f",
        smallest,
        maximum(lettering),
        scale
    )
    smallest_script === nothing ||
        (detail *= @sprintf("; sub- and superscripts from %.1f pt", smallest_script))
    return CheckResult(:text_size, :pass, detail)
end
check_text_size(::PngFigure, ::AuditSettings, ::Float64) =
    CheckResult(:text_size, :skip, "raster")
check_text_size(::SvgFigure, ::AuditSettings, ::Float64) =
    CheckResult(:text_size, :skip, "not read from SVG")

"""
    check_numerals(figure, settings::AuditSettings, target_mm::Float64) -> CheckResult

Printed height of the numerals of a figure without readable text, a PNG or a PDF
without text runs, measured by OCR in a render at the printed width (see
[`measure_numerals`](@ref)). A median height below `min_digit_mm` warns and never fails,
since recognition is a measurement with its own errors. Skipped for SVG and for a PDF
whose text sizes are read from the file.
"""
function check_numerals(figure::PdfFigure, settings::AuditSettings, target_mm::Float64)
    isempty(figure.text_runs) ||
        return CheckResult(:numerals, :skip, "text sizes are read from the file")
    return measure_numerals(figure, settings, target_mm)
end
check_numerals(figure::PngFigure, settings::AuditSettings, target_mm::Float64) =
    measure_numerals(figure, settings, target_mm)
check_numerals(::SvgFigure, ::AuditSettings, ::Float64) =
    CheckResult(:numerals, :skip, "not read from SVG")

"""
    check_raster(figure, settings, target_mm) -> CheckResult

PNG: pixel width over the target width, in whole dpi, against `min_dpi` (fail). PDF:
every embedded image at the smaller of its two printed resolutions against `min_dpi`
(warn). SVG: embedded images warn; their resolution is not read.
"""
function check_raster(figure::PngFigure, settings::AuditSettings, target_mm::Float64)
    dpi = round(Int, figure.width / (target_mm / 25.4))
    at = @sprintf("%d dpi at %.1f mm", dpi, target_mm)
    dpi < settings.min_dpi &&
        return CheckResult(:raster, :fail, "$at (minimum $(settings.min_dpi))")
    recorded =
        figure.ppu === nothing ? "" : ", recorded $(round(Int, figure.ppu * 0.0254)) dpi"
    return CheckResult(:raster, :pass, at * recorded)
end
function check_raster(figure::PdfFigure, settings::AuditSettings, target_mm::Float64)
    images = figure.images
    isempty(images) && return CheckResult(:raster, :skip, "no embedded raster")
    scale = target_mm / figure.width_mm
    low = String[]
    for image in images
        x, y = image.x_ppi, image.y_ppi
        (isnan(x) && isnan(y)) && continue
        # the coarser of the two axes decides
        ppi = round(Int, (isnan(x) ? y : isnan(y) ? x : min(x, y)) / scale)
        ppi < settings.min_dpi && push!(
            low,
            "embedded raster $(image.width) × $(image.height) px at $ppi ppi (minimum $(settings.min_dpi))",
        )
    end
    isempty(low) || return CheckResult(:raster, :warn, join(low, "; "))
    return CheckResult(
        :raster,
        :pass,
        "$(counted(length(images), "embedded raster")) at or above $(settings.min_dpi) ppi",
    )
end
function check_raster(figure::SvgFigure, ::AuditSettings, ::Float64)
    figure.images > 0 || return CheckResult(:raster, :skip, "no embedded raster")
    return CheckResult(
        :raster,
        :warn,
        "$(counted(figure.images, "embedded raster")), resolution not checked",
    )
end

"""
    check_vector(figure, settings, target_mm) -> CheckResult

A PNG with a PDF or SVG of the same stem in its directory warns that the vector version
should be used. Skipped for PDF and SVG.
"""
function check_vector(figure::PngFigure, ::AuditSettings, ::Float64)
    dir = dirname(figure.path)
    dir = isempty(dir) ? "." : dir
    stem = first(splitext(basename(figure.path)))
    siblings = String[]
    for name in readdir(dir)
        base, extension = splitext(name)
        (base == stem && lowercase(extension) in (".pdf", ".svg")) || continue
        isfile(joinpath(dir, name)) && push!(siblings, name)
    end
    isempty(siblings) && return CheckResult(:vector, :skip, "no vector sibling")
    return CheckResult(:vector, :warn, "vector version available: $(join(siblings, ", "))")
end
check_vector(::Union{PdfFigure, SvgFigure}, ::AuditSettings, ::Float64) =
    CheckResult(:vector, :skip, "vector")

"""
    check_colour(figure, settings, target_mm) -> CheckResult

Information only: colour type and bit depth of a PNG, colour spaces of the images
embedded in a PDF. Skipped for SVG and for a PDF without embedded images.
"""
check_colour(figure::PngFigure, ::AuditSettings, ::Float64) =
    CheckResult(:colour, :info, "$(figure.colour), $(figure.bit_depth) bit")
function check_colour(figure::PdfFigure, ::AuditSettings, ::Float64)
    isempty(figure.images) && return CheckResult(:colour, :skip, "no embedded raster")
    spaces = sort!(unique(image.colour for image in figure.images))
    return CheckResult(:colour, :info, "embedded rasters: $(join(spaces, ", "))")
end
check_colour(::SvgFigure, ::AuditSettings, ::Float64) =
    CheckResult(:colour, :skip, "not read from SVG")

"Checks of every readable figure, in reporting order."
const CHECKS = (
    check_size,
    check_height,
    check_pages,
    check_fonts,
    check_text_size,
    check_numerals,
    check_raster,
    check_vector,
    check_colour,
)

# --- audit -----------------------------------------------------------------------------

function figure_format(path::AbstractString)
    extension = lowercase(splitext(path)[2])
    extension == ".pdf" && return :pdf
    extension == ".png" && return :png
    extension == ".svg" && return :svg
    throw(ArgumentError("not a PDF, PNG or SVG file: $path"))
end

"""
    audit_figure(path::AbstractString, settings::AuditSettings; target_mm::Real)
        -> FigureReport

Run every check of [`CHECKS`](@ref) on the figure at `path` for a printed width of
`target_mm` millimetres. The format follows the lowercase extension; another extension
is an `ArgumentError`. A file that cannot be parsed yields a report with the single
check `readable`. The file is only read.
"""
function audit_figure(path::AbstractString, settings::AuditSettings; target_mm::Real)
    format = figure_format(path)
    (isfinite(target_mm) && target_mm > 0) ||
        throw(ArgumentError("target width must be a positive number of mm, got $target_mm"))
    isfile(path) || throw(ArgumentError("not a file: $path"))
    figure = try
        read_figure(String(path), Val(format))
    catch err
        err isa UnreadableFigure || rethrow()
        return FigureReport(
            String(path),
            format,
            nothing,
            nothing,
            nothing,
            [CheckResult(:readable, :fail, err.detail)],
        )
    end
    target = Float64(target_mm)
    checks = CheckResult[check(figure, settings, target) for check in CHECKS]
    width = figure_width_mm(figure)
    return FigureReport(
        String(path),
        format,
        width,
        figure_height_mm(figure),
        width === nothing ? nothing : target / width,
        checks,
    )
end

"""
    collect_figures(paths::AbstractVector{<:AbstractString}) -> Vector{String}

The figures named by `paths`: a file is taken as is and must have the extension `.pdf`,
`.png` or `.svg` (any case); a directory contributes its files with those extensions,
sorted, without descending into subdirectories. A path that is neither is an
`ArgumentError`.
"""
function collect_figures(paths::AbstractVector{<:AbstractString})
    figures = String[]
    for path in paths
        if isfile(path)
            figure_format(path)
            push!(figures, String(path))
        elseif isdir(path)
            for name in sort(readdir(path))
                file = joinpath(path, name)
                (isfile(file) && lowercase(splitext(name)[2]) in FIGURE_EXTENSIONS) &&
                    push!(figures, file)
            end
        else
            throw(ArgumentError("not a file or directory: $path"))
        end
    end
    return figures
end

"""
    audit(paths, settings::AuditSettings; target_mm::Real) -> Vector{FigureReport}

[`audit_figure`](@ref) applied to every path of `paths`, in order.
"""
audit(paths::AbstractVector{<:AbstractString}, settings::AuditSettings; target_mm::Real) =
    FigureReport[audit_figure(path, settings; target_mm) for path in paths]

"""
    worst_status(report::FigureReport) -> Symbol

`:fail` when a check failed, else `:warn` when one warned, else `:pass`; `:info` and
`:skip` never count.
"""
function worst_status(report::FigureReport)
    statuses = [check.status for check in report.checks]
    :fail in statuses && return :fail
    :warn in statuses && return :warn
    return :pass
end

const STATUS_LABELS = Dict(:pass => "PASS", :warn => "WARN", :fail => "FAIL")

"""
    print_report(io::IO, reports::AbstractVector{FigureReport}; verbose::Bool = false)

One line per figure, its worst status and file name followed by the failed checks and
then the warnings as `check: detail`; with `verbose`, every check on its own indented
line. A summary line closes the report.
"""
function print_report(io::IO, reports::AbstractVector{FigureReport}; verbose::Bool = false)
    for report in reports
        findings = [c for c in report.checks if c.status == :fail]
        append!(findings, c for c in report.checks if c.status == :warn)
        line = rpad(STATUS_LABELS[worst_status(report)], 6) * basename(report.path)
        isempty(findings) ||
            (line *= "  " * join(("$(c.check): $(c.detail)" for c in findings), "; "))
        println(io, line)
        verbose || continue
        # status left-justified to 6 and check to 11 characters, one space after each
        for c in report.checks
            status, check = rpad(string(c.status), 7), rpad(string(c.check), 12)
            println(io, "    ", status, check, c.detail)
        end
    end
    statuses = worst_status.(reports)
    println(
        io,
        "$(counted(length(reports), "figure")): $(count(==(:fail), statuses)) failed, ",
        "$(count(==(:warn), statuses)) with warnings, $(count(==(:pass), statuses)) passed",
    )
    return nothing
end

csv_text(text::AbstractString) =
    occursin(r"[,\"\n\r]", text) ? "\"" * replace(text, "\"" => "\"\"") * "\"" : text
csv_number(::Nothing) = ""
csv_number(value::Float64) = @sprintf("%.3f", value)

"""
    write_csv(path::AbstractString, reports::AbstractVector{FigureReport}) -> path

The audit as a tidy CSV file, one row per check, with the columns `figure`, `format`,
`width_mm`, `height_mm`, `scale`, `check`, `status` and `detail`. Numbers carry three
decimals and are empty when unknown; text is quoted when it contains a comma, a quote or
a line break. Missing directories are created.
"""
function write_csv(path::AbstractString, reports::AbstractVector{FigureReport})
    mkpath(dirname(abspath(path)))
    open(path, "w") do io
        println(io, "figure,format,width_mm,height_mm,scale,check,status,detail")
        for report in reports, check in report.checks
            cells = (
                csv_text(report.path),
                string(report.format),
                csv_number(report.width_mm),
                csv_number(report.height_mm),
                csv_number(report.scale),
                string(check.check),
                string(check.status),
                csv_text(check.detail),
            )
            println(io, join(cells, ","))
        end
    end
    return path
end

"""
    safe_filepath(path) -> String

`path` when no file exists there, otherwise the first free `stem#k.ext`.
"""
function safe_filepath(path::AbstractString)
    isfile(path) || return String(path)
    stem, extension = splitext(basename(path))
    k = 1
    while true
        candidate = joinpath(dirname(path), "$(stem)#$(k)$(extension)")
        isfile(candidate) || return candidate
        k += 1
    end
end

function usage(io::IO = stdout)
    print(
        io,
        """
        figure-audit — figures against the column width and typography of a manuscript

        Usage:
          julia run.jl figure-audit PATH ... [options]

          PATH ...            figures (.pdf, .png, .svg) or directories holding them, not
                              searched recursively
          --column NAME       target the width of the single or double column
                              (default: [columns].default)
          --width MM          target an explicit width in millimetres; excludes --column
          --strict            count warnings as failures
          --verbose           list every check under its figure
          --no-ocr            do not measure figures without readable text by OCR
          --csv FILE          write one row per check to FILE
          --config PATH       configuration file (default: config.toml next to the tool)
          -h, --help

        Checks:
          size        exported width within [columns].tolerance_mm of the target
          height      printed height at most [columns].max_height_mm
          pages       a PDF holds one page
          fonts       PDF fonts embedded and subset, no Type 3 font; live SVG text noted
          text_size   PDF lettering at least [typography].min_font_pt once printed, sub- and superscripts at least min_script_pt
          numerals    numerals of a PNG, or of a PDF without text, at least [ocr].min_digit_mm high (OCR)
          raster      resolution of a PNG, or of rasters in a PDF, at least [raster].min_dpi
          vector      no PDF or SVG of the same name beside a PNG
          colour      colour type of a PNG, colour spaces of rasters in a PDF (information)

        Exit status: 0 when no figure fails, 1 when one does, 2 for invalid arguments.
        """,
    )
    return nothing
end

"""
    main(args::Vector{String} = ARGS; io::IO = stdout) -> Union{Nothing, NamedTuple}

Parse the command line, audit the figures, print the report to `io` and write the CSV
file when `--csv` is given. Returns `(reports, failed, csv)`, where `failed` is true when
a figure failed (or warned, with `--strict`) and `csv` is the path written or `nothing`;
returns `nothing` after `--help`.
"""
function main(args::Vector{String} = ARGS; io::IO = stdout)
    config_path = joinpath(@__DIR__, "config.toml")
    paths = String[]
    column = nothing
    width = nothing
    strict = false
    verbose = false
    no_ocr = false
    csv = nothing
    i = 1
    function value_of(flag)
        i < length(args) || throw(ArgumentError("$flag requires a value"))
        i += 1
        return args[i]
    end
    while i <= length(args)
        argument = args[i]
        if argument in ("-h", "--help")
            usage(io)
            return nothing
        elseif argument == "--column"
            text = value_of(argument)
            text in COLUMNS ||
                throw(ArgumentError("--column must be single or double, got '$text'"))
            column = text
        elseif argument == "--width"
            text = value_of(argument)
            width = tryparse(Float64, text)
            (width === nothing || !(isfinite(width) && width > 0)) && throw(
                ArgumentError("--width must be a number of millimetres > 0, got '$text'"),
            )
        elseif argument == "--strict"
            strict = true
        elseif argument == "--verbose"
            verbose = true
        elseif argument == "--no-ocr"
            no_ocr = true
        elseif argument == "--csv"
            csv = value_of(argument)
        elseif argument == "--config"
            config_path = value_of(argument)
        elseif startswith(argument, "-")
            throw(ArgumentError("unknown command-line argument '$argument'; see --help"))
        else
            push!(paths, argument)
        end
        i += 1
    end
    (width !== nothing && column !== nothing) &&
        throw(ArgumentError("--width and --column exclude each other"))
    isempty(paths) && throw(ArgumentError("no figure given; see --help"))
    settings = load_settings(config_path)
    # --no-ocr overrides [ocr].enabled for this run
    no_ocr && (
        settings = AuditSettings(
            (
                name == :ocr_enabled ? false : getfield(settings, name) for
                name in fieldnames(AuditSettings)
            )...,
        )
    )
    target_mm =
        width !== nothing ? width :
        column_width(settings, something(column, settings.default_column))
    figures = collect_figures(paths)
    isempty(figures) &&
        throw(ArgumentError("no PDF, PNG or SVG figure found in " * join(paths, ", ")))
    reports = audit(figures, settings; target_mm)
    print_report(io, reports; verbose)
    failed = any(reports) do report
        status = worst_status(report)
        status == :fail || (strict && status == :warn)
    end
    path = csv === nothing ? nothing : write_csv(safe_filepath(abspath(csv)), reports)
    path === nothing || println(io, "Checks written to ", path)
    return (; reports, failed, csv = path)
end

if abspath(PROGRAM_FILE) == @__FILE__
    result = try
        main(ARGS)
    catch err
        err isa ArgumentError || rethrow()
        println(stderr, "figure-audit: ", err.msg)
        exit(2)
    end
    exit(result !== nothing && result.failed ? 1 : 0)
end
