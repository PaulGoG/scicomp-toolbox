# Tests of figure-audit against figures drawn with Cairo in mktempdir(), so no fixture is
# committed; Poppler runs through Poppler_jll as in the tool.

using Test
using Cairo

include(joinpath(@__DIR__, "..", "figure-audit.jl"))

const TOOL_DIR = normpath(joinpath(@__DIR__, ".."))
const MM = 72 / 25.4
const CHECK_ORDER =
    [:size, :height, :pages, :fonts, :text_size, :numerals, :raster, :vector, :colour]
const FIGURES = [
    "broken.pdf",
    "broken.png",
    "cairo.svg",
    "double.pdf",
    "fig.pdf",
    "fig.png",
    "narrow.pdf",
    "notext.pdf",
    "raster.pdf",
    "single.svg",
    "small.png",
    "tall.pdf",
    "unembedded.pdf",
]

# a standard font referenced without embedding; the xref table is missing, so Poppler
# reconstructs it and prints a syntax warning
const UNEMBEDDED_PDF = """
%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 504.567 283.465] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >> endobj
4 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj
5 0 obj << /Length 44 >> stream
BT /F1 9 Tf 20 100 Td (Unembedded) Tj ET
endstream endobj
trailer << /Root 1 0 R >>
"""

# --- fixtures --------------------------------------------------------------------------

function draw_pdf(draw::Function, path::AbstractString, width::Real, height::Real)
    surface = CairoPDFSurface(path, width, height)
    draw(CairoContext(surface))
    finish(surface)
    return path
end

function show_label(cr::CairoContext, pt::Real, x::Real, y::Real, label::AbstractString)
    select_font_face(cr, "serif", Cairo.FONT_SLANT_NORMAL, Cairo.FONT_WEIGHT_NORMAL)
    set_font_size(cr, pt)
    move_to(cr, x, y)
    show_text(cr, label)
    return nothing
end

function frame(cr::CairoContext, width::Real, height::Real)
    rectangle(cr, 10, 10, width - 20, height - 20)
    stroke(cr)
    return nothing
end

function crc32(bytes::AbstractVector{UInt8})
    crc = 0xffffffff
    for byte in bytes
        crc ⊻= byte
        for _ in 1:8
            crc = isodd(crc) ? (crc >> 1) ⊻ 0xedb88320 : crc >> 1
        end
    end
    return crc ⊻ 0xffffffff
end

be_bytes(value::UInt32) = UInt8[(value >> shift) & 0xff for shift in (24, 16, 8, 0)]

function png_chunk(type::AbstractString, data::Vector{UInt8})
    body = vcat(collect(codeunits(type)), data)
    return vcat(be_bytes(UInt32(length(data))), body, be_bytes(crc32(body)))
end

# a pHYs chunk in pixels per metre, inserted right after the IHDR chunk; the vertical
# value defaults to the horizontal one
function insert_phys!(
    path::AbstractString,
    pixels_per_metre::UInt32,
    vertical::UInt32 = pixels_per_metre,
)
    bytes = read(path)
    String(bytes[13:16]) == "IHDR" || error("$path: IHDR is not the first chunk")
    data = vcat(be_bytes(pixels_per_metre), be_bytes(vertical), UInt8[1])
    write(path, vcat(bytes[1:33], png_chunk("pHYs", data), bytes[34:end]))
    return path
end

# signature, a 1 × 1 IHDR of the given colour type and IEND; no image data is needed
function minimal_png(path::AbstractString, colour_type::Integer)
    one_pixel = be_bytes(UInt32(1))
    header = vcat(one_pixel, one_pixel, UInt8[8, colour_type, 0, 0, 0])
    bytes = vcat(PNG_SIGNATURE, png_chunk("IHDR", header), png_chunk("IEND", UInt8[]))
    write(path, bytes)
    return path
end

# one page with a 10 pt line of Helvetica and no xref table; `extra` adds page entries,
# `media` is the MediaBox and `font` the font entry of the page resources
function minimal_pdf(path; extra = "", media = "0 0 600 400", font = "5 0 R")
    write(
        path,
        """
        %PDF-1.4
        1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
        2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
        3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [$media] $extra /Contents 4 0 R /Resources << /Font << /F1 $font >> >> >> endobj
        4 0 obj << /Length 44 >> stream
        BT /F1 10 Tf 100 100 Td (Ten point) Tj ET
        endstream endobj
        5 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj
        trailer << /Root 1 0 R /Size 6 >>
        %%EOF
        """,
    )
    return path
end

function build_fixtures(dir::AbstractString)
    fixture(name) = joinpath(dir, name)
    draw_pdf(fixture("double.pdf"), 178MM, 100MM) do cr
        show_label(cr, 9.0, 30, 60, "Frequency f [Hz]")
        show_label(cr, 7.5, 30, 120, "Tick label 0.5")
        frame(cr, 178MM, 100MM)
    end
    draw_pdf(fixture("narrow.pdf"), 150MM, 100MM) do cr
        show_label(cr, 7.0, 30, 60, "Residual r")
        frame(cr, 150MM, 100MM)
    end
    draw_pdf(fixture("tall.pdf"), 86MM, 250MM) do cr
        show_label(cr, 9.0, 30, 60, "Panel a")
        show_page(cr)
        # Cairo drops an empty last page, so the second page carries text as well
        show_label(cr, 9.0, 30, 60, "Panel b")
    end
    draw_pdf(cr -> frame(cr, 86MM, 60MM), fixture("notext.pdf"), 86MM, 60MM)
    picture = CairoARGBSurface(400, 300)
    pc = CairoContext(picture)
    set_source_rgb(pc, 0.2, 0.4, 0.6)
    paint(pc)
    draw_pdf(fixture("raster.pdf"), 86MM, 60MM) do cr
        set_source_surface(cr, picture, 10, 10)
        paint(cr)
    end

    surface = CairoARGBSurface(2100, 1200)
    cr = CairoContext(surface)
    # translucent, so that Cairo writes an RGBA file rather than an opaque RGB one
    set_source_rgba(cr, 0.9, 0.6, 0.0, 0.5)
    paint(cr)
    write_to_png(surface, fixture("fig.png"))
    insert_phys!(fixture("fig.png"), UInt32(11811))
    draw_pdf(cr -> frame(cr, 178MM, 100MM), fixture("fig.pdf"), 178MM, 100MM)
    surface = CairoRGBSurface(800, 500)
    cr = CairoContext(surface)
    set_source_rgb(cr, 0.3, 0.3, 0.3)
    paint(cr)
    write_to_png(surface, fixture("small.png"))

    # Cairo writes its point dimensions without a unit, which SVG readers take as px,
    # and draws glyphs as outlines; the single-column fixture is therefore written by
    # hand, with explicit units and one live text element
    surface = CairoSVGSurface(fixture("cairo.svg"), 86MM, 60MM)
    show_label(CairoContext(surface), 9.0, 30, 60, "Time t [s]")
    finish(surface)
    write(
        fixture("single.svg"),
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="86mm" height="60mm" viewBox="0 0 325 227">
        <rect x="10" y="10" width="300" height="200" fill="none" stroke="black"/>
        <text x="30" y="120" font-size="9">Time t [s]</text>
        </svg>
        """,
    )

    write(fixture("unembedded.pdf"), UNEMBEDDED_PDF)
    write(fixture("broken.pdf"), "not a pdf")
    write(fixture("broken.png"), "not a png")
    write(fixture("notes.txt"), "not a figure")
    cp(fixture("double.pdf"), joinpath(mkpath(fixture("nested")), "inner.pdf"))
    return nothing
end

status_of(report, check) = only(c.status for c in report.checks if c.check == check)
detail_of(report, check) = only(c.detail for c in report.checks if c.check == check)

"`settings` with the fields given replaced."
function with_settings(settings::AuditSettings; changes...)
    return AuditSettings(
        (
            get(changes, name, getfield(settings, name)) for
            name in fieldnames(AuditSettings)
        )...,
    )
end

"""
A stand-in for Tesseract in `dir`: an executable that records the pixel size of the PNG it
is given and its arguments in `dir/calls.log`, writes `hocr` as its output, prints
`message` on standard error when it is not empty and ends with `status`; asked for its
version, it answers `tesseract 9.9.9`. It is started through the Julia that runs the
tests.
"""
function tesseract_stub(
    dir::AbstractString,
    hocr::AbstractString;
    status::Integer = 0,
    message::AbstractString = "",
)
    script = joinpath(dir, "stub.jl")
    write(joinpath(dir, "canned.hocr"), hocr)
    write(
        script,
        """
        if ARGS == ["--version"]
            println("tesseract 9.9.9")
            println(" leptonica-1.0.0")
            exit(0)
        end
        png, base = ARGS[1], ARGS[2]
        bytes = read(png)
        width = Int(ntoh(only(reinterpret(UInt32, bytes[17:20]))))
        height = Int(ntoh(only(reinterpret(UInt32, bytes[21:24]))))
        open(joinpath(@__DIR__, "calls.log"), "a") do io
            println(io, width, " ", height, " ", join(ARGS[3:end], " "))
        end
        $(status) == 0 && cp(joinpath(@__DIR__, "canned.hocr"), base * ".hocr")
        isempty($(repr(message))) || println(stderr, $(repr(message)))
        exit($(status))
        """,
    )
    stub = joinpath(dir, "tesseract-stub")
    julia = first(Base.julia_cmd().exec)
    write(stub, "#!/bin/sh\nexec \"$julia\" --startup-file=no \"$script\" \"\$@\"\n")
    chmod(stub, 0o755)
    return stub
end

"One word element of hOCR as Tesseract writes it."
hocr_word(
    text,
    x0,
    y0,
    x1,
    y1,
    confidence,
) = "<span class='ocrx_word' id='w' title='bbox $x0 $y0 $x1 $y1; x_wconf $confidence'>$text</span>"

@testset "figure-audit" begin
    @testset "Settings" begin
        shipped = load_settings(joinpath(TOOL_DIR, "config.toml"))
        defaults = validate_settings(Dict{String, Any}())
        for name in fieldnames(AuditSettings)
            @test getfield(shipped, name) == getfield(defaults, name)
        end
        @test shipped.default_column == "double" && shipped.double_mm == 178.0
        @test validate_settings(Dict("columns" => Dict("single_mm" => 90))).single_mm ===
              90.0
        bad(table, key, value) = validate_settings(Dict(table => Dict(key => value)))
        for (table, key, value) in (
            ("columns", "default", "triple"),
            ("columns", "single_mm", 39.9),
            ("columns", "single_mm", 401),
            ("columns", "single_mm", true),
            ("columns", "double_mm", 30.0),
            ("columns", "tolerance_mm", -0.1),
            ("columns", "max_height_mm", 0.0),
            ("columns", "max_height_mm", 501),
            ("typography", "min_font_pt", 0),
            ("typography", "min_font_pt", 72.5),
            ("typography", "min_script_pt", 0),
            ("typography", "min_script_pt", 7.5),
            ("typography", "min_script_pt", "5.5"),
            ("typography", "require_subset", "yes"),
            ("ocr", "enabled", "yes"),
            ("ocr", "enabled", 1),
            ("ocr", "tesseract", ""),
            ("ocr", "tesseract", 3),
            ("ocr", "tesseract", "   "),
            ("ocr", "tesseract", "tesseract\n"),
            ("ocr", "tesseract", " tesseract"),
            ("ocr", "tesseract", "tesser\0act"),
            ("ocr", "render_dpi", 149),
            ("ocr", "render_dpi", 2401),
            ("ocr", "render_dpi", 600.0),
            ("ocr", "render_dpi", true),
            ("ocr", "min_confidence", -1),
            ("ocr", "min_confidence", 101),
            ("ocr", "min_confidence", 80.5),
            ("ocr", "min_digit_mm", 0),
            ("ocr", "min_digit_mm", 25.1),
            ("ocr", "min_digit_mm", "1.6"),
            ("ocr", "language", ""),
            ("ocr", "language", "en g"),
            ("ocr", "language", "eng\n"),
            ("ocr", "language", 3),
            ("ocr", "max_megapixels", 0),
            ("ocr", "max_megapixels", 1000.5),
            ("ocr", "max_megapixels", "200"),
            ("raster", "min_dpi", 0),
            ("raster", "min_dpi", 10001),
            ("raster", "min_dpi", 300.0),
            ("raster", "min_dpi", true),
        )
            @test_throws "[$table].$key" bad(table, key, value)
        end
        @test_throws "unknown key 'extra' at top level" validate_settings(
            Dict("extra" => Dict()),
        )
        @test_throws "unknown key 'width' at [columns]" bad("columns", "width", 86.0)
        @test_throws "unknown key 'engine' at [ocr]" bad("ocr", "engine", "lstm")
        @test (defaults.ocr_language, defaults.ocr_max_megapixels) == ("eng", 200.0)
        @test validate_settings(Dict("ocr" => Dict("language" => "eng+deu"))).ocr_language ==
              "eng+deu"
        @test (defaults.min_font_pt, defaults.min_script_pt) == (7.0, 5.5)
        @test (
            defaults.ocr_enabled,
            defaults.tesseract,
            defaults.ocr_render_dpi,
            defaults.ocr_min_confidence,
            defaults.min_digit_mm,
        ) == (true, "tesseract", 600, 80, 1.6)
        # the floor of the scripts may equal that of the lettering, and follows it down
        # when only the lettering's is lowered
        equal = validate_settings(
            Dict("typography" => Dict("min_font_pt" => 6.0, "min_script_pt" => 6.0)),
        )
        @test (equal.min_font_pt, equal.min_script_pt) == (6.0, 6.0)
        lowered = validate_settings(Dict("typography" => Dict("min_font_pt" => 5.0)))
        @test (lowered.min_font_pt, lowered.min_script_pt) == (5.0, 5.0)
        @test_throws "[typography].min_script_pt" validate_settings(
            Dict("typography" => Dict("min_font_pt" => 5.0, "min_script_pt" => 5.5)),
        )
        ocr = validate_settings(
            Dict(
                "ocr" => Dict(
                    "enabled" => false,
                    "tesseract" => "/opt/bin/tesseract",
                    "render_dpi" => 150,
                    "min_confidence" => 0,
                    "min_digit_mm" => 25,
                ),
            ),
        )
        @test (ocr.ocr_enabled, ocr.tesseract) == (false, "/opt/bin/tesseract")
        @test (ocr.ocr_render_dpi, ocr.ocr_min_confidence, ocr.min_digit_mm) ==
              (150, 0, 25.0)
        @test_throws "[raster] must be a table" validate_settings(Dict("raster" => 300))
        @test_throws ArgumentError load_settings(joinpath(TOOL_DIR, "missing.toml"))
    end

    mktempdir() do dir
        build_fixtures(dir)
        fixture(name) = joinpath(dir, name)
        # the fixtures without text are not read by an OCR program here: whether one is
        # installed does not decide the suite, and the check has testsets of its own
        settings = with_settings(
            load_settings(joinpath(TOOL_DIR, "config.toml"));
            ocr_enabled = false,
        )
        audited(name, target_mm; with = settings) =
            audit_figure(fixture(name), with; target_mm)

        @testset "PNG parsing" begin
            fig = png_info(fixture("fig.png"))
            @test (fig.width, fig.height, fig.bit_depth, fig.colour) ==
                  (2100, 1200, 8, "RGBA")
            @test fig.ppu == 11811.0
            small = png_info(fixture("small.png"))
            @test (small.width, small.height, small.bit_depth, small.colour) ==
                  (800, 500, 8, "RGB")
            @test small.ppu === nothing
            mktempdir() do scratch
                for (colour_type, name) in
                    (0 => "greyscale", 3 => "palette", 4 => "greyscale with alpha")
                    file = minimal_png(joinpath(scratch, "$colour_type.png"), colour_type)
                    @test png_info(file).colour == name
                end
            end
            @test_throws UnreadableFigure png_info(fixture("broken.png"))
        end

        @testset "SVG parsing" begin
            single = svg_info(read(fixture("single.svg"), String))
            @test isapprox(single.width_pt / MM, 86; atol = 0.05)
            @test isapprox(single.height_pt / MM, 60; atol = 0.05)
            @test single.texts == 1
            # unitless dimensions are px: a Cairo SVG drawn 86 mm wide reads 0.75 times as wide
            cairo = svg_info(read(fixture("cairo.svg"), String))
            @test isapprox(cairo.width_pt / MM, 0.75 * 86; atol = 0.05)
            @test isapprox(cairo.height_pt / MM, 0.75 * 60; atol = 0.05)
            @test cairo.texts == 0
            root(attributes) = svg_info(
                "<?xml version=\"1.0\"?>\n<svg xmlns=\"http://www.w3.org/2000/svg\" $attributes>\n</svg>\n",
            )
            px = root("width=\"400px\" height=\"300\"")
            @test (px.width_pt, px.height_pt) == (300.0, 225.0)
            @test root("width=\"86mm\" height=\"60mm\"").width_pt / MM ≈ 86
            @test root("width=\"8.6cm\" height=\"6cm\"").width_pt / MM ≈ 86
            @test root("width=\"3.5in\" height=\"2in\"").width_pt ≈ 252
            boxed = root("viewBox=\"0 0 400 300\"")
            @test (boxed.width_pt, boxed.height_pt) == (300.0, 225.0)
            @test root("width=\"100%\"").width_pt === nothing
            counts = svg_info(
                "<svg width=\"10pt\" height=\"10pt\"><text>a</text><g><text>b</text></g>" *
                "<image href=\"p.png\"/></svg>",
            )
            @test (counts.texts, counts.images) == (2, 1)
            @test_throws UnreadableFigure svg_info("<html></html>")
        end

        @testset "PDF introspection" begin
            info = pdf_info(fixture("double.pdf"))
            @test info.pages == 1
            @test isapprox(info.width_pt / MM, 178; atol = 0.05)
            @test isapprox(info.height_pt / MM, 100; atol = 0.05)
            @test occursin("cairo", lowercase(info.producer))
            fonts = pdf_fonts(fixture("double.pdf"))
            @test !isempty(fonts) && all(f -> f.embedded && f.subset, fonts)
            helvetica = only(pdf_fonts(fixture("unembedded.pdf")))
            @test helvetica.name == "Helvetica" && !helvetica.embedded
            runs = pdf_text_runs(fixture("double.pdf"), info.width_pt)
            sizes = sort(unique(run.size for run in runs))
            @test length(sizes) == 2 && all(isapprox.(sizes, [7.5, 9.0]; atol = 0.4))
            @test join((run.text for run in runs if run.size > 8), " ") ==
                  "Frequency f [Hz]"
            # the label was drawn with its baseline 60 pt below the top and 30 pt from
            # the left edge of the page
            first_run = first(run for run in runs if run.size > 8)
            @test isapprox(first_run.left, 30; atol = 1)
            @test first_run.top < 60 < first_run.top + first_run.height + 1
            @test isempty(pdf_text_runs(fixture("notext.pdf"), 86MM))
            image = only(pdf_images(fixture("raster.pdf")))
            @test (image.width, image.height, image.colour) == (400, 300, "rgb")
            @test image.x_ppi ≈ 72 && image.y_ppi ≈ 72
            @test pdf_info(fixture("tall.pdf")).pages == 2
            @test isempty(pdf_fonts(fixture("notext.pdf")))
            @test isempty(pdf_images(fixture("double.pdf")))
            @test_throws UnreadableFigure pdf_info(fixture("broken.pdf"))
        end

        @testset "Checks" begin
            for name in FIGURES
                startswith(name, "broken") && continue
                @test [c.check for c in audited(name, 178).checks] == CHECK_ORDER
            end
            double = audited("double.pdf", 178)
            for (check, status) in (
                :size => :pass,
                :height => :pass,
                :pages => :pass,
                :fonts => :pass,
                :text_size => :pass,
                :raster => :skip,
                :colour => :skip,
            )
                @test status_of(double, check) == status
            end
            @test double.format == :pdf && isapprox(double.scale, 1; atol = 1e-3)
            narrow = audited("narrow.pdf", 178)
            @test status_of(narrow, :size) == :fail
            @test occursin("(LaTeX would scale by 1.187)", detail_of(narrow, :size))
            @test status_of(narrow, :text_size) == :pass
            @test status_of(audited("narrow.pdf", 120), :text_size) == :fail
            tall = audited("tall.pdf", 86)
            @test status_of(tall, :height) == :fail && status_of(tall, :pages) == :warn
            notext = audited("notext.pdf", 86)
            @test status_of(notext, :fonts) == :skip
            @test status_of(notext, :text_size) == :skip
            raster = audited("raster.pdf", 86)
            @test status_of(raster, :raster) == :warn
            @test occursin("400 × 300 px at 72 ppi", detail_of(raster, :raster))
            @test status_of(raster, :colour) == :info
            @test occursin("rgb", detail_of(raster, :colour))
            png = audited("fig.png", 178)
            @test status_of(png, :size) == :pass && occursin("177.8", detail_of(png, :size))
            @test status_of(png, :raster) == :pass
            @test occursin("recorded", detail_of(png, :raster))
            @test status_of(png, :vector) == :warn
            @test occursin("fig.pdf", detail_of(png, :vector))
            @test status_of(png, :colour) == :info
            @test detail_of(png, :colour) == "RGBA, 8 bit"
            small = audited("small.png", 178)
            @test status_of(small, :size) == :skip && status_of(small, :height) == :pass
            @test status_of(small, :raster) == :fail
            @test detail_of(small, :raster) == "114 dpi at 178.0 mm (minimum 300)"
            svg = audited("single.svg", 86)
            @test status_of(svg, :size) == :pass && status_of(svg, :fonts) == :info
            unembedded = audited("unembedded.pdf", 178)
            @test status_of(unembedded, :fonts) == :fail
            @test occursin("Helvetica", detail_of(unembedded, :fonts))
            for name in ("broken.pdf", "broken.png")
                broken = audited(name, 178)
                @test length(broken.checks) == 1
                @test status_of(broken, :readable) == :fail
                @test broken.width_mm === nothing && broken.scale === nothing
            end
            @test detail_of(audited("broken.png", 178), :readable) == "not a PNG file"
            @test_throws "notes.txt" audited("notes.txt", 178)
        end

        @testset "collect_figures" begin
            @test issorted(FIGURES)
            @test collect_figures([dir]) == fixture.(FIGURES)
            @test collect_figures([fixture("fig.png"), fixture("double.pdf")]) ==
                  [fixture("fig.png"), fixture("double.pdf")]
            @test_throws "notes.txt" collect_figures([fixture("notes.txt")])
            @test_throws "not a file or directory" collect_figures([fixture("absent.pdf")])
        end

        @testset "print_report" begin
            reports = [
                audited("double.pdf", 178),
                audited("narrow.pdf", 178),
                audited("fig.png", 178),
            ]
            io = IOBuffer()
            print_report(io, reports)
            lines = split(String(take!(io)), '\n'; keepempty = false)
            @test lines[1] == "PASS  double.pdf"
            @test startswith(lines[2], "FAIL  narrow.pdf  size: 150.0 mm wide, target")
            @test lines[3] == "WARN  fig.png  vector: vector version available: fig.pdf"
            @test lines[4] == "3 figures: 1 failed, 1 with warnings, 1 passed"
            # failed checks come before warnings, whatever the order of the checks
            strict_text = with_settings(settings; max_height_mm = 300.0, min_font_pt = 10.0)
            io = IOBuffer()
            print_report(io, [audited("tall.pdf", 86; with = strict_text)])
            line = first(split(String(take!(io)), '\n'))
            @test startswith(line, "FAIL  tall.pdf  text_size: smallest text 9.0 pt")
            @test endswith(line, "; pages: 2 pages; a figure is one page")
            io = IOBuffer()
            print_report(io, reports[1:1]; verbose = true)
            output = String(take!(io))
            @test occursin(
                "\n    pass   size        178.0 mm wide (target 178.0 ± 1.0 mm)\n",
                output,
            )
            @test occursin("\n    skip   raster      no embedded raster\n", output)
            @test endswith(output, "1 figure: 0 failed, 0 with warnings, 1 passed\n")
        end

        @testset "write_csv" begin
            reports = [audited("narrow.pdf", 178), audited("broken.png", 178)]
            mktempdir() do scratch
                path = write_csv(joinpath(scratch, "out", "checks.csv"), reports)
                lines = readlines(path)
                @test lines[1] ==
                      "figure,format,width_mm,height_mm,scale,check,status,detail"
                @test length(lines) == 1 + sum(length(r.checks) for r in reports)
                row = only(filter(l -> occursin(",size,fail,", l), lines))
                @test occursin(",pdf,150.000,100.000,1.187,size,fail,", row)
                @test endswith(
                    row,
                    ",\"150.0 mm wide, target 178.0 ± 1.0 mm (LaTeX would scale by 1.187)\"",
                )
                @test endswith(lines[end], ",png,,,,readable,fail,not a PNG file")
            end
        end

        @testset "main" begin
            io = IOBuffer()
            result = main([fixture("double.pdf")]; io)
            @test length(result.reports) == 1
            @test !result.failed && result.csv === nothing
            @test startswith(String(take!(io)), "PASS  double.pdf")
            @test main([fixture("narrow.pdf")]; io = IOBuffer()).failed
            @test !main(["--width", "150", fixture("narrow.pdf")]; io = IOBuffer()).failed
            single = main(["--column", "single", fixture("single.svg")]; io = IOBuffer())
            @test !single.failed
            @test !main(["--no-ocr", fixture("fig.png")]; io = IOBuffer()).failed
            @test main(["--no-ocr", "--strict", fixture("fig.png")]; io = IOBuffer()).failed
            unread = main(["--no-ocr", fixture("fig.png")]; io = IOBuffer())
            @test status_of(only(unread.reports), :numerals) == :skip
            @test detail_of(only(unread.reports), :numerals) == "OCR switched off"
            io = IOBuffer()
            main(["--help"]; io)
            @test occursin("--no-ocr", String(take!(io)))
            mktempdir() do scratch
                csv = joinpath(scratch, "audit.csv")
                written = main(["--csv", csv, fixture("double.pdf")]; io = IOBuffer())
                @test written.csv == csv && isfile(csv)
            end
            io = IOBuffer()
            @test main(["--help"]; io) === nothing
            @test occursin("--column", String(take!(io)))
            @test_throws "--width and --column" main(
                ["--width", "120", "--column", "single", fixture("double.pdf")];
                io = IOBuffer(),
            )
            @test_throws "unknown command-line argument" main(["--bogus"]; io = IOBuffer())
            @test_throws "--column must be" main(
                ["--column", "tripled", fixture("double.pdf")];
                io = IOBuffer(),
            )
            @test_throws "--width must be" main(
                ["--width", "-3", fixture("double.pdf")];
                io = IOBuffer(),
            )
            @test_throws "no figure given" main(String[]; io = IOBuffer())
        end

        @testset "Text runs" begin
            # a tick label 10⁻¹² as pdftohtml reports it for a figure drawn by CairoMakie,
            # on a page 1404 units wide at zoom 3, which is 468 pt: the label, its
            # exponent in two runs, another tick label, a blank run and a run with markup
            xml = """
                <?xml version="1.0" encoding="UTF-8"?>
                <pdf2xml producer="poppler" version="26.01.0">
                <page number="1" position="absolute" top="0" left="0" height="1215" width="1404">
                \t<fontspec id="2" size="34" family="A+NewCMMath" color="#000000"/>
                \t<fontspec id="3" size="23" family="B+NewCMMath" color="#000000"/>
                \t<fontspec color="#000000" family="A+NewCMMath" size="23" id="4"/>
                <text top="735" left="67" width="34" height="34" font="2">10</text>
                <text top="731" left="101" width="18" height="23" font="3">−</text>
                <text font="4" height="23" width="23" left="118" top="731"><b>12</b></text>
                <text top="1098" left="166" width="78" height="34" font="2">0.002</text>
                <text top="1098" left="300" width="20" height="34" font="2"> </text>
                <text top="1098" left="400" width="60" height="34" font="2">a &lt; <i>b</i> &amp; c</text>
                </page>
                </pdf2xml>
                """
            runs = parse_text_runs(xml, 468)
            @test [run.text for run in runs] == ["10", "−", "12", "0.002", "a < b & c"]
            # a third of the zoomed lengths: 67 / 3 = 22.333, 735 / 3 = 245, 34 / 3 = 11.333
            first_run = runs[1]
            @test first_run.left ≈ 22.3333 atol = 1.0e-4
            @test first_run.top ≈ 245
            @test first_run.width ≈ 11.3333 atol = 1.0e-4
            @test first_run.height ≈ 11.3333 atol = 1.0e-4
            @test first_run.size ≈ 11.3333 atol = 1.0e-4
            @test runs[3].size ≈ 7.6667 atol = 1.0e-4
            @test runs[3].left ≈ 39.3333 atol = 1.0e-4
            @test script_flags(runs) == [false, true, true, false, false]
            # on a page twice as wide in points everything is twice as large
            @test parse_text_runs(xml, 936)[1].size ≈ 22.6667 atol = 1.0e-4

            @test parse_text_runs("<pdf2xml></pdf2xml>", 468) == TextRun[]
            @test parse_text_runs("", 468) == TextRun[]
            page(attributes, body) = "<pdf2xml><page $attributes>$body</page></pdf2xml>"
            spec = "<fontspec id=\"0\" size=\"30\" family=\"F\" color=\"#000000\"/>"
            text = "<text top=\"10\" left=\"10\" width=\"30\" height=\"30\" font=\"0\">a</text>"
            @test only(parse_text_runs(page("width=\"900\"", spec * text), 300)).size ≈ 10
            # a blank page needs no width; a run does
            @test isempty(parse_text_runs(page("number=\"1\"", spec), 300))
            @test_throws UnreadableFigure parse_text_runs(
                page("number=\"1\"", spec * text),
                300,
            )
            @test_throws UnreadableFigure parse_text_runs(
                page("width=\"0\"", spec * text),
                300,
            )
            # a font without specification, a run without a place
            @test_throws UnreadableFigure parse_text_runs(page("width=\"900\"", text), 300)
            unplaced = "<text top=\"10\" width=\"30\" height=\"30\" font=\"0\">a</text>"
            @test_throws UnreadableFigure parse_text_runs(
                page("width=\"900\"", spec * unplaced),
                300,
            )
            # only the first page is read
            second = "<page width=\"900\">" * replace(text, ">a<" => ">b<") * "</page>"
            two =
                "<pdf2xml><page width=\"900\">" *
                spec *
                text *
                "</page>" *
                second *
                "</pdf2xml>"
            @test [run.text for run in parse_text_runs(two, 300)] == ["a"]
        end

        @testset "Which runs are scripts" begin
            run(left, top, width, height, size) =
                TextRun(left, top, width, height, size, "x")
            # a base 6 wide and 10 high at the origin, at font size 10
            base = run(0, 0, 6, 10, 10)
            # a subscript begins where the base ends, lower on its line
            @test script_flags([base, run(6, 5, 4, 7, 7)]) == [false, true]
            # at most three quarters of the size of the base
            @test script_flags([base, run(6, 5, 4, 7.5, 7.5)]) == [false, true]
            @test script_flags([base, run(6, 5, 4, 7.6, 7.6)]) == [false, false]
            # within 0.35 font sizes of the end of the base, 3.5 here, on either side
            @test script_flags([base, run(9.4, 5, 4, 7, 7)]) == [false, true]
            @test script_flags([base, run(9.7, 5, 4, 7, 7)]) == [false, false]
            @test script_flags([base, run(2.6, 5, 4, 7, 7)]) == [false, true]
            @test script_flags([base, run(2.3, 5, 4, 7, 7)]) == [false, false]
            # on the line of the base: boxes that only touch do not share a line
            @test script_flags([base, run(6, 10, 4, 7, 7)]) == [false, false]
            @test script_flags([base, run(6, -7, 4, 7, 7)]) == [false, false]
            @test script_flags([base, run(6, -6.9, 4, 7, 7)]) == [false, true]
            # and off its baseline, which lies 0.8 of the box height below the top: 8 for
            # the base. Smaller text on that baseline is lettering; a script is shifted
            # by a tenth of the font size of the base or more
            @test script_flags([base, run(6, 2.4, 4, 7, 7)]) == [false, false]
            @test script_flags([base, run(6, 3.3, 4, 7, 7)]) == [false, false]
            @test script_flags([base, run(6, 3.5, 4, 7, 7)]) == [false, true]
            @test script_flags([base, run(6, 1.3, 4, 7, 7)]) == [false, true]
            # a script may stand before its base and end where the base begins
            @test script_flags([run(-4, -2, 4, 7, 7), base]) == [true, false]
            @test script_flags([run(-8, -2, 4, 7, 7), base]) == [false, false]
            # small text alone, or beside text of its own size, is lettering
            @test script_flags([run(0, 0, 20, 7, 7)]) == [false]
            @test script_flags([run(0, 0, 20, 7, 7), run(20, 0, 20, 7, 7)]) ==
                  [false, false]
            # the runs that continue a script on its baseline count with it
            chain = [base, run(6, 5, 4, 7, 7), run(10, 5, 8, 7, 7), run(18, 5, 4, 7.5, 7.5)]
            @test script_flags(chain) == [false, true, true, true]
            # whatever their order in the file
            @test script_flags(reverse(chain)) == [true, true, true, false]
            # but not a run of another size, one further along the line, or one that
            # leaves the baseline of the script
            @test script_flags([base, run(6, 5, 4, 7, 7), run(10, 5, 8, 9, 9)]) ==
                  [false, true, false]
            @test script_flags([base, run(6, 5, 4, 7, 7), run(13, 5, 8, 7, 7)]) ==
                  [false, true, false]
            @test script_flags([base, run(6, 5, 4, 7, 7), run(10, 7, 8, 7, 7)]) ==
                  [false, true, false]
            # turned text has no width; left and top are those of the origin of the
            # string, as if it stood upright there. A script is shifted across the line
            # by a tenth of the font size of its base at least and one font size at most,
            # and lies within the reach of the base along the line, one font size for
            # each of its characters and one more
            turned(left, top, size, text = "x") = TextRun(left, top, 0, size, size, text)
            big = turned(51, 411, 41)
            @test script_flags([big, turned(33, 383, 24)]) == [false, true]
            # along the line: the origins are 0.8 box heights below the tops, 443.8 for
            # the base; a reach of two font sizes, 82, ends at origins of 361.8 and 525.8
            @test script_flags([big, turned(33, 343, 24)]) == [false, true]
            @test script_flags([big, turned(33, 342, 24)]) == [false, false]
            @test script_flags([big, turned(33, 506, 24)]) == [false, true]
            @test script_flags([big, turned(33, 507, 24)]) == [false, false]
            # a longer base reaches further
            word = turned(51, 411, 41, "Amplitude")
            @test script_flags([word, turned(33, 100, 24)]) == [false, true]
            @test script_flags([word, turned(33, 10, 24)]) == [false, false]
            # across the line
            @test script_flags([big, turned(51 + 41, 383, 24)]) == [false, true]
            @test script_flags([big, turned(51 + 42, 383, 24)]) == [false, false]
            @test script_flags([big, turned(51 - 5, 383, 24)]) == [false, true]
            @test script_flags([big, turned(51 - 4, 383, 24)]) == [false, false]
            @test script_flags([big, turned(51, 383, 24)]) == [false, false]
            @test script_flags([big, turned(33, 383, 31)]) == [false, false]
            # a turned run on the baseline of a script continues it
            @test script_flags([big, turned(33, 383, 24), turned(33, 360, 24)]) ==
                  [false, true, true]
            @test script_flags([big, turned(33, 383, 24), turned(51, 360, 24)]) ==
                  [false, true, false]
            # an upright base makes no script of a turned run, nor the reverse
            @test script_flags([run(0, 0, 60, 41, 41), turned(60, 0, 24)]) == [false, false]
            @test script_flags([turned(0, 0, 41), run(0, 0, 10, 24, 24)]) == [false, false]
            @test script_flags(TextRun[]) == falses(0)
        end

        @testset "Scripts against their own floor" begin
            mktempdir() do scratch
                face(cr, pt) = begin
                    select_font_face(
                        cr,
                        "serif",
                        Cairo.FONT_SLANT_NORMAL,
                        Cairo.FONT_WEIGHT_NORMAL,
                    )
                    set_font_size(cr, pt)
                end
                # a label 10⁻⁴: the exponent begins where the base ends, raised
                function exponent_label(cr, x, y, base_pt, script_pt)
                    face(cr, base_pt)
                    advance = text_extents(cr, "10")[5]
                    move_to(cr, x, y)
                    show_text(cr, "10")
                    face(cr, script_pt)
                    move_to(cr, x + advance, y - 0.4 * base_pt)
                    show_text(cr, "-4")
                    return nothing
                end
                scripts = draw_pdf(joinpath(scratch, "scripts.pdf"), 178MM, 100MM) do cr
                    show_label(cr, 9.0, 30, 60, "Frequency f [Hz]")
                    exponent_label(cr, 30, 120, 9.0, 6.0)
                    frame(cr, 178MM, 100MM)
                end
                audit(path, target_mm; with = settings) =
                    audit_figure(path, with; target_mm = Float64(target_mm))
                # at its own width: lettering 9 pt, the exponent 6 pt, above 7 pt and 5.5 pt
                report = audit(scripts, 178)
                @test status_of(report, :text_size) == :pass
                @test detail_of(report, :text_size) ==
                      "text 9.0 to 9.0 pt after scaling by 1.000; sub- and superscripts from 6.0 pt"
                # a size is read from the file to a sixth of a point, times the scale.
                # Printed 160 mm wide the exponent reads 6 × 160 / 178 = 5.39 pt, below
                # its floor by less than 0.15 pt: it may be at the floor, a warning
                report = audit(scripts, 160)
                @test status_of(report, :text_size) == :warn
                @test detail_of(report, :text_size) ==
                      "sub- and superscripts 5.4 pt after scaling by 0.899, within the 0.15 pt to which a size is read of the minimum 5.5 pt"
                # at 158 mm it reads 5.33 pt, more than 0.15 pt below: a failure
                report = audit(scripts, 158)
                @test status_of(report, :text_size) == :fail
                @test detail_of(report, :text_size) ==
                      "sub- and superscripts 5.3 pt after scaling by 0.888 (minimum 5.5 pt)"
                # the lettering alike, with the scripts let through: at 137 mm it reads
                # 9 × 137 / 178 = 6.93 pt against 7 pt and 0.13 pt of resolution, at
                # 135 mm 6.83 pt, which is below by more
                loose = with_settings(settings; min_script_pt = 4.0)
                report = audit(scripts, 137; with = loose)
                @test status_of(report, :text_size) == :warn
                @test detail_of(report, :text_size) ==
                      "smallest text 6.9 pt after scaling by 0.770, within the 0.13 pt to which a size is read of the minimum 7.0 pt"
                @test status_of(audit(scripts, 135; with = loose), :text_size) == :fail
                # a failure of the scripts comes before a warning on the lettering
                report = audit(scripts, 137)
                @test status_of(report, :text_size) == :fail
                @test startswith(
                    detail_of(report, :text_size),
                    "sub- and superscripts 4.6 pt",
                )
                # a size that reads at its minimum passes: 7 pt read as 7.0
                exact = draw_pdf(joinpath(scratch, "exact.pdf"), 178MM, 100MM) do cr
                    show_label(cr, 7.0, 30, 60, "Frequency f [Hz]")
                    frame(cr, 178MM, 100MM)
                end
                @test status_of(audit(exact, 178), :text_size) == :pass
                # the premise of the resolution: pdftohtml reports sizes in thirds of a
                # point, rounded to the nearest. 8.2 pt reads 25/3, 8.5 pt reads 26/3 and
                # 8.8 pt reads 26/3 as well, to the 0.1 % that the whole-numbered page
                # width adds on a figure of this width
                thirds = draw_pdf(joinpath(scratch, "thirds.pdf"), 178MM, 100MM) do cr
                    show_label(cr, 8.2, 30, 30, "Eight point two")
                    show_label(cr, 8.5, 30, 60, "Eight point five")
                    show_label(cr, 8.8, 30, 90, "Eight point eight")
                    frame(cr, 178MM, 100MM)
                end
                read_sizes = Dict(
                    run.text => run.size for
                    run in read_figure(thirds, Val(:pdf)).text_runs
                )
                @test read_sizes["Eight point two"] ≈ 25 / 3 rtol = 1.0e-3
                @test read_sizes["Eight point five"] ≈ 26 / 3 rtol = 1.0e-3
                @test read_sizes["Eight point eight"] ≈ 26 / 3 rtol = 1.0e-3
                # printed 130 mm wide the lettering is 9 × 130 / 178 = 6.6 pt, named first
                report = audit(scripts, 130)
                @test status_of(report, :text_size) == :fail
                @test detail_of(report, :text_size) ==
                      "smallest text 6.6 pt after scaling by 0.730 (minimum 7.0 pt)"
                # the floor of the scripts is a setting
                strict = with_settings(settings; min_script_pt = 6.5)
                @test status_of(audit(scripts, 178; with = strict), :text_size) == :fail
                lenient = with_settings(settings; min_script_pt = 5.0)
                @test status_of(audit(scripts, 160; with = lenient), :text_size) == :pass

                # text of 6 pt that is no script is lettering, and fails as before
                small = draw_pdf(joinpath(scratch, "small.pdf"), 178MM, 100MM) do cr
                    show_label(cr, 9.0, 30, 60, "Frequency f [Hz]")
                    show_label(cr, 6.0, 30, 120, "Note in small type")
                    show_label(cr, 6.0, 200, 60, "aside")
                end
                report = audit(small, 178)
                @test status_of(report, :text_size) == :fail
                @test detail_of(report, :text_size) ==
                      "smallest text 6.0 pt after scaling by 1.000 (minimum 7.0 pt)"

                # review fa-scripts-ocr (2026-12-05): text set smaller on the baseline of
                # a larger run is lettering and fails as such
                inline = draw_pdf(joinpath(scratch, "inline.pdf"), 178MM, 100MM) do cr
                    face(cr, 12.0)
                    advance = text_extents(cr, "Spectrum")[5]
                    move_to(cr, 30, 60)
                    show_text(cr, "Spectrum")
                    face(cr, 6.0)
                    move_to(cr, 30 + advance, 60)
                    show_text(cr, "(normalised)")
                end
                report = audit(inline, 178)
                @test status_of(report, :text_size) == :fail
                @test detail_of(report, :text_size) ==
                      "smallest text 6.0 pt after scaling by 1.000 (minimum 7.0 pt)"
                # a mass number before its symbol is a script
                isotope = draw_pdf(joinpath(scratch, "isotope.pdf"), 178MM, 100MM) do cr
                    face(cr, 6.0)
                    advance = text_extents(cr, "235")[5]
                    move_to(cr, 30, 60 - 3.6)
                    show_text(cr, "235")
                    face(cr, 9.0)
                    move_to(cr, 30 + advance, 60)
                    show_text(cr, "U")
                end
                report = audit(isotope, 178)
                @test status_of(report, :text_size) == :pass
                @test detail_of(report, :text_size) ==
                      "text 9.0 to 9.0 pt after scaling by 1.000; sub- and superscripts from 6.0 pt"
                # an exponent after a whole word in turned text, read upwards or downwards
                for angle in (-π / 2, π / 2)
                    squared = draw_pdf(joinpath(scratch, "squared.pdf"), 178MM, 100MM) do cr
                        Cairo.save(cr)
                        translate(cr, 60, 140)
                        rotate(cr, angle)
                        face(cr, 9.0)
                        advance = text_extents(cr, "Amplitude")[5]
                        move_to(cr, 0, 0)
                        show_text(cr, "Amplitude")
                        face(cr, 6.0)
                        move_to(cr, advance, -3.6)
                        show_text(cr, "2")
                        Cairo.restore(cr)
                    end
                    report = audit(squared, 178)
                    @test status_of(report, :text_size) == :pass
                    @test endswith(
                        detail_of(report, :text_size),
                        "sub- and superscripts from 6.0 pt",
                    )
                end

                # an axis label turned by a quarter, with a unit that carries an exponent
                turned = draw_pdf(joinpath(scratch, "turned.pdf"), 178MM, 100MM) do cr
                    show_label(cr, 9.0, 60, 60, "Time t [s]")
                    Cairo.save(cr)
                    translate(cr, 30, 200)
                    rotate(cr, -π / 2)
                    face(cr, 9.0)
                    advance = text_extents(cr, "PSD [V")[5]
                    move_to(cr, 0, 0)
                    show_text(cr, "PSD [V")
                    face(cr, 6.0)
                    width = text_extents(cr, "2")[5]
                    move_to(cr, advance, -0.4 * 9.0)
                    show_text(cr, "2")
                    face(cr, 9.0)
                    move_to(cr, advance + width, 0)
                    show_text(cr, "]")
                    Cairo.restore(cr)
                end
                runs = read_figure(turned, Val(:pdf)).text_runs
                flags = script_flags(runs)
                @test [run.text for (run, flag) in zip(runs, flags) if flag] == ["2"]
                report = audit(turned, 178)
                @test status_of(report, :text_size) == :pass
                @test endswith(
                    detail_of(report, :text_size),
                    "sub- and superscripts from 6.0 pt",
                )
            end
        end

        @testset "Numerals read by OCR" begin
            hocr = """
                <div class='ocr_page' title='image "render.png"; bbox 0 0 4205 2403; ppageno 0'>
                 <span class='ocr_line' title="bbox 100 100 1200 160">
                  $(hocr_word("0.25", 100, 100, 190, 147, 96))
                  <span class="ocrx_word" title="bbox 300 100 380 148; x_wconf 91"><strong>12</strong></span>
                  $(hocr_word("−3", 500, 101, 560, 147, 88))
                  $(hocr_word("1.5", 700, 100, 780, 150, 80))
                  $(hocr_word("2,5", 600, 100, 680, 162, 99))
                  $(hocr_word("Hz", 800, 100, 860, 160, 95))
                  $(hocr_word("1e5", 900, 100, 990, 147, 95))
                  $(hocr_word("7", 1000, 100, 1020, 147, 79))
                  <span class='ocrx_word' title='bbox 1100 100 1120 147'>8</span>
                 </span>
                </div>
                """
            words = parse_hocr_words(hocr)
            # the word without a confidence is left out
            @test [word.text for word in words] == ["0.25", "12", "−3", "1.5", "2,5", "Hz", "1e5", "7"]
            second = words[2]
            @test (second.x0, second.y0, second.x1, second.y1, second.confidence) ==
                  (300, 100, 380, 148, 91)
            @test isempty(parse_hocr_words("<html><body></body></html>"))
            # a box that is no number an Int holds leaves its word out
            @test isempty(
                parse_hocr_words(hocr_word("5", 0, 0, 10, "99999999999999999999", 95)),
            )
            @test tesseract_version(joinpath(dir, "no-such-program")) == "unknown"
            # a render in which every word of the reading above has a ring of ink, a
            # nought 20 px wide with a stroke of 5 px and as high as its box, 10 px from
            # the left end of the box: a digit as high as its box says
            blocks = [(word.x0, word.y0, word.y1) for word in words]
            push!(blocks, (1100, 100, 147))
            page = fill(0xff, 2400, 1200)
            for (x0, y0, y1) in blocks
                page[(x0 + 11):(x0 + 30), (y0 + 1):y1] .= 0x00
                page[(x0 + 16):(x0 + 25), (y0 + 6):(y1 - 5)] .= 0xff
            end
            # the numerals with a confidence of 80 or more are 47, 48, 46 and 50 px high;
            # at 600 dpi, 47 px are 47 / 600 × 25.4 = 1.98967 mm. The number with a decimal
            # comma, whose box reaches below the digits, is left out; the dash of "−3" is
            # a minus sign whichever dash it was read as
            heights = sort(numeral_heights_mm(words, page, 600, 80))
            @test heights ≈ [46, 47, 48, 50] ./ 600 .* 25.4
            @test heights[2] ≈ 1.98967 atol = 1.0e-5
            @test length(numeral_heights_mm(words, page, 600, 79)) == 5
            @test length(numeral_heights_mm(words, page, 600, 92)) == 1
            @test isempty(numeral_heights_mm(words, page, 600, 97))
            @test sort(numeral_heights_mm(words, page, 300, 80)) ≈ 2 .* heights
            for dash in ("-", "–", "—", "+")
                read = parse_hocr_words(hocr_word(dash * "3", 500, 101, 560, 147, 88))
                @test numeral_heights_mm(read, page, 600, 80) ≈ [46 / 600 * 25.4]
            end
            # a numeral read twice in one place counts once, by the surer reading; where
            # the render shows no ink in its box, it does not count
            twice = vcat(words, words)
            @test sort(numeral_heights_mm(twice, page, 600, 80)) ≈ heights
            shifted = parse_hocr_words(hocr_word("12", 290, 95, 400, 155, 99))
            @test numeral_heights_mm(vcat(words[2:2], shifted), page, 600, 80) ≈
                  [48 / 600 * 25.4]
            @test isempty(numeral_heights_mm(words, fill(0xff, 2400, 1200), 600, 80))

            # the digits of a word in the render: three noughts of 40 px on one baseline
            # with a decimal point, behind a minus sign and under an exponent 28 px high
            # that ends 22 px above the baseline, in a box 3 px larger than the ink
            glyphs!(matrix, ink) = begin
                ground = matrix[1, 1]
                for columns in (21:44, 61:84, 91:114)       # the digits
                    matrix[columns, 31:70] .= ink
                    matrix[(first(columns) + 6):(last(columns) - 6), 37:64] .= ground
                end
                matrix[50:55, 65:70] .= ink                 # the decimal point
                matrix[4:16, 49:51] .= ink                  # the minus sign
                matrix[121:138, 21:48] .= ink               # the exponent
                matrix[126:133, 26:43] .= ground
                matrix
            end
            word_box = (0, 17, 141, 73)
            @test digit_height(glyphs!(fill(0xff, 150, 90), 0x00), word_box) == 40.0
            # light on dark, and grey on white, as far as the contrast carries
            @test digit_height(glyphs!(fill(0x10, 150, 90), 0xf0), word_box) == 40.0
            @test digit_height(glyphs!(fill(0xff, 150, 90), 0x80), word_box) == 40.0
            @test digit_height(glyphs!(fill(0xff, 150, 90), 0xe0), word_box) === nothing
            # the fringe of an edge: a row covered by less than half is ground, one
            # covered by more is ink
            soft = glyphs!(fill(0xff, 150, 90), 0x00)
            for columns in (21:44, 61:84, 91:114)
                soft[columns, 30] .= 0x90
                soft[columns, 71] .= 0x60
            end
            @test digit_height(soft, word_box) == 41.0
            # a rule beside the word is no digit; a rule alone is no numeral
            ruled = glyphs!(fill(0xff, 150, 90), 0x00)
            ruled[146:147, 19:72] .= 0x00
            @test digit_height(ruled, (0, 17, 149, 73)) == 40.0
            alone = fill(0xff, 150, 90)
            alone[70:71, 11:80] .= 0x00
            @test digit_height(alone, (60, 5, 80, 85)) === nothing
            # nor is a tick mark, which Tesseract reads as a 1: a block that fills its
            # box, 3 px wide and 16 px high, alone, and on the spine it stands on, of
            # which the columns of its box hold only its own foot
            tick = fill(0xff, 150, 90)
            tick[70:72, 31:46] .= 0x00
            @test digit_height(tick, (69, 30, 72, 46)) === nothing
            tick[1:150, 47:49] .= 0x00
            @test digit_height(tick, (69, 30, 72, 46)) === nothing
            # the extent of the digits in the rows of the render
            extent = digit_extent(glyphs!(fill(0xff, 150, 90), 0x00), word_box)
            @test (extent.height, extent.top, extent.bottom) == (40.0, 31, 70)
            # an exponent read as a number of its own is no numeral: a nought of 30 px
            # that begins 5 px after a "10" of 50 px and ends 35 px above its end. Beside
            # a word without a digit, or one read with less confidence than a numeral
            # needs, the same nought counts
            power = fill(0xff, 400, 300)
            nought!(columns, rows, stroke) = begin
                power[columns, rows] .= 0x00
                inner_columns = (first(columns) + stroke):(last(columns) - stroke)
                inner_rows = (first(rows) + stroke):(last(rows) - stroke)
                power[inner_columns, inner_rows] .= 0xff
            end
            nought!(101:125, 101:150, 5)
            nought!(131:155, 101:150, 5)
            nought!(166:181, 86:115, 4)
            reading(text, confidence) = parse_hocr_words(
                hocr_word(text, 100, 100, 156, 150, confidence) *
                hocr_word("5", 165, 85, 182, 115, 90),
            )
            @test numeral_heights_mm(reading("10", 95), power, 600, 80) ≈ [50 / 600 * 25.4]
            @test numeral_heights_mm(reading("ab", 95), power, 600, 80) ≈ [30 / 600 * 25.4]
            @test numeral_heights_mm(reading("10", 50), power, 600, 80) ≈ [30 / 600 * 25.4]
            # a number read whole by one reading and digit by digit by the other counts
            # once, by the whole, however sure the parts
            parts = parse_hocr_words(
                hocr_word("10", 100, 100, 156, 150, 90) *
                hocr_word("1", 100, 100, 126, 150, 96) *
                hocr_word("0", 130, 100, 156, 150, 95),
            )
            @test numeral_heights_mm(parts, power, 600, 80) ≈ [50 / 600 * 25.4]
            # and a number whose box reaches over its exponent, read less surely than
            # the exponent, is the numeral of the two: its digits are measured, 50 px
            reaching = parse_hocr_words(
                hocr_word("10", 100, 90, 182, 150, 85) *
                hocr_word("5", 165, 85, 182, 115, 95),
            )
            @test numeral_heights_mm(reaching, power, 600, 80) ≈ [50 / 600 * 25.4]
            # two readings of about one box stay one numeral by the surer reading
            again = parse_hocr_words(
                hocr_word("10", 100, 100, 156, 150, 90) *
                hocr_word("10", 98, 98, 158, 152, 95),
            )
            @test numeral_heights_mm(again, power, 600, 80) ≈ [50 / 600 * 25.4]
            # a box at the edge of the render, and one outside it
            @test digit_height(glyphs!(fill(0xff, 150, 90), 0x00), (-5, -5, 150, 90)) ==
                  40.0
            @test digit_height(fill(0xff, 150, 90), (200, 10, 220, 50)) === nothing

            # the pixels of a PNG as luminance, indexed by column and row from the top
            # left: white, black, and pure red at 0.299 of 255
            mktempdir() do scratch
                surface = CairoRGBSurface(40, 20)
                cr = CairoContext(surface)
                set_source_rgb(cr, 1, 1, 1)
                paint(cr)
                set_source_rgb(cr, 0, 0, 0)
                rectangle(cr, 10, 5, 4, 6)
                fill(cr)
                set_source_rgb(cr, 1, 0, 0)
                rectangle(cr, 30, 15, 2, 2)
                fill(cr)
                png = joinpath(scratch, "pixels.png")
                write_to_png(surface, png)
                luminance = read_luminance(png)
                @test size(luminance) == (40, 20)
                @test luminance[1, 1] == 0xff && luminance[40, 20] == 0xff
                @test all(==(0x00), luminance[11:14, 6:11])
                @test luminance[10, 6] == 0xff && luminance[11, 5] == 0xff
                @test all(==(0x4c), luminance[31:32, 16:17])
                @test read_luminance(fixture("broken.png")) === nothing
                # a transparent ground counts as the white it shows on, and black at
                # half its alpha as the grey halfway
                clear = CairoARGBSurface(40, 20)
                cr = CairoContext(clear)
                set_source_rgba(cr, 0, 0, 0, 1)
                rectangle(cr, 10, 5, 4, 6)
                fill(cr)
                set_source_rgba(cr, 0, 0, 0, 0.5)
                rectangle(cr, 30, 15, 2, 2)
                fill(cr)
                png = joinpath(scratch, "clear.png")
                write_to_png(clear, png)
                luminance = read_luminance(png)
                @test luminance[1, 1] == 0xff && luminance[40, 20] == 0xff
                @test all(==(0x00), luminance[11:14, 6:11])
                @test all(in((0x7f, 0x80)), luminance[31:32, 16:17])
            end

            mktempdir() do scratch
                stub = tesseract_stub(mkpath(joinpath(scratch, "good")), hocr)
                calls() = readlines(joinpath(scratch, "good", "calls.log"))
                ocr = with_settings(settings; ocr_enabled = true, tesseract = stub)
                numerals(name, target_mm; with = ocr) = begin
                    report = audit_figure(fixture(name), with; target_mm = Float64(target_mm))
                    (status_of(report, :numerals), detail_of(report, :numerals))
                end
                # two figures that show the noughts of the render above where the reading
                # has its words. A PNG of 2400 × 1200 px at 600 dpi, 101.6 mm wide, is
                # read as it is; in a PDF of 86 mm × 60 mm a nought is set in points, a
                # pixel of the render at 600 dpi being 0.12 pt
                digits_png = joinpath(scratch, "digits.png")
                surface = CairoRGBSurface(2400, 1200)
                cr = CairoContext(surface)
                set_source_rgb(cr, 1, 1, 1)
                paint(cr)
                set_source_rgb(cr, 0, 0, 0)
                for (x0, y0, y1) in blocks
                    set_source_rgb(cr, 0, 0, 0)
                    rectangle(cr, x0 + 10, y0, 20, y1 - y0)
                    fill(cr)
                    set_source_rgb(cr, 1, 1, 1)
                    rectangle(cr, x0 + 15, y0 + 5, 10, y1 - y0 - 10)
                    fill(cr)
                end
                write_to_png(surface, digits_png)
                insert_phys!(digits_png, UInt32(23622))
                digits_pdf = joinpath(scratch, "digits.pdf")
                draw_pdf(digits_pdf, 86MM, 60MM) do cr
                    for (x0, y0, y1) in blocks
                        set_source_rgb(cr, 0, 0, 0)
                        rectangle(
                            cr,
                            0.12 * (x0 + 10),
                            0.12 * y0,
                            0.12 * 20,
                            0.12 * (y1 - y0),
                        )
                        fill(cr)
                        set_source_rgb(cr, 1, 1, 1)
                        rectangle(
                            cr,
                            0.12 * (x0 + 15),
                            0.12 * (y0 + 5),
                            0.12 * 10,
                            0.12 * (y1 - y0 - 10),
                        )
                        fill(cr)
                    end
                end
                # the median of 46, 47, 48 and 50 px is 47.5 px, 2.01 mm; the smallest
                # 1.95 mm. The render is read twice, and what both readings hold counts once
                @test numerals(digits_png, 101.6) == (
                    :pass,
                    "numerals 2.01 mm high, median of 4 read by OCR (tesseract 9.9.9); smallest 1.95 mm",
                )
                @test calls() ==
                      ["2400 1200 --psm 11 -l eng hocr", "2400 1200 --psm 6 -l eng hocr"]
                @test tesseract_version(stub) == "9.9.9"
                # the PDF: 2031.5 px × 1417.3 px, the same blocks, the same heights
                @test numerals(digits_pdf, 86) == (
                    :pass,
                    "numerals 2.01 mm high, median of 4 read by OCR (tesseract 9.9.9); smallest 1.95 mm",
                )
                width, height = parse.(Int, split(last(calls()))[1:2])
                @test abs(width - 2031.5) <= 1 && abs(height - 1417.3) <= 1
                # printed at half the width, half the pixels
                numerals(digits_pdf, 43)
                width, height = parse.(Int, split(last(calls()))[1:2])
                @test abs(width - 1015.7) <= 1 && abs(height - 708.7) <= 1
                # a median below the floor warns, and the figure does not fail for it
                strict = with_settings(ocr; min_digit_mm = 2.02)
                @test numerals(digits_pdf, 86; with = strict) == (
                    :warn,
                    "numerals 2.01 mm high, median of 4 read by OCR (tesseract 9.9.9; minimum 2.02 mm); smallest 1.95 mm",
                )
                report = audit_figure(digits_pdf, strict; target_mm = 86.0)
                @test worst_status(report) == :warn
                # at the floor itself it passes: compared at the two decimals reported
                at_floor = with_settings(ocr; min_digit_mm = 2.01)
                @test first(numerals(digits_pdf, 86; with = at_floor)) == :pass
                # the render follows the resolution asked: 1200 × 600 px at 300 dpi
                coarse = with_settings(ocr; ocr_render_dpi = 300)
                numerals(digits_png, 101.6; with = coarse)
                @test last(calls()) == "1200 600 --psm 6 -l eng hocr"
                # two numerals with a confidence of 90 or more are too few
                picky = with_settings(ocr; ocr_min_confidence = 90)
                @test numerals(digits_png, 101.6; with = picky) ==
                      (:skip, "fewer than three numerals read")
                # a figure that shows nothing where the reading has its numerals
                @test numerals("fig.png", 178) == (:skip, "fewer than three numerals read")
                @test last(calls()) == "4205 2403 --psm 6 -l eng hocr"
                # a render beyond 200 megapixels is not made: 400 mm at 2400 dpi
                huge = with_settings(ocr; ocr_render_dpi = 2400)
                count = length(calls())
                @test numerals("fig.png", 400; with = huge) ==
                      (:skip, "render of 37795 × 21597 px too large for OCR")
                @test length(calls()) == count
                # the cutoff is a setting: 4205 × 2403 px are 10.1 megapixels
                frugal = with_settings(ocr; ocr_max_megapixels = 10.0)
                @test numerals("fig.png", 178; with = frugal) ==
                      (:skip, "render of 4205 × 2403 px too large for OCR")
                # the language data are a setting
                german = with_settings(ocr; ocr_language = "deu")
                numerals("fig.png", 178; with = german)
                @test calls()[(end - 1):end] ==
                      ["4205 2403 --psm 11 -l deu hocr", "4205 2403 --psm 6 -l deu hocr"]
                # a page is rendered within its CropBox, the box whose width the audit
                # reads: 86 mm × 60 mm here, inside a MediaBox twice as large
                boxed = joinpath(scratch, "boxed.pdf")
                write(
                    boxed,
                    """
                    %PDF-1.4
                    1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
                    2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
                    3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 487.6 340.2] /CropBox [0 0 243.8 170.1] /Contents 4 0 R >> endobj
                    4 0 obj << /Length 22 >> stream
                    10 10 100 100 re S
                    endstream endobj
                    trailer << /Root 1 0 R >>
                    """,
                )
                audit_figure(boxed, ocr; target_mm = 86.0)
                width, height = parse.(Int, split(last(calls()))[1:2])
                @test abs(width - 2031.5) <= 1 && abs(height - 1417.3) <= 1
                count = length(calls())
                # text that the file holds is not read by OCR, nor is an SVG
                @test numerals("double.pdf", 178) ==
                      (:skip, "text sizes are read from the file")
                @test numerals("single.svg", 86) == (:skip, "not read from SVG")
                @test length(calls()) == count
                # a program that fails, one that is not there, and the check switched off
                failing = tesseract_stub(mkpath(joinpath(scratch, "bad")), hocr; status = 1)
                @test numerals(
                    "fig.png",
                    178;
                    with = with_settings(ocr; tesseract = failing),
                ) == (:skip, "tesseract failed; numerals not measured")
                # what the program says of its failure is passed on, its first line
                speaking = tesseract_stub(
                    mkpath(joinpath(scratch, "said")),
                    hocr;
                    status = 1,
                    message = "Error opening data file zzz.traineddata\nPlease make sure",
                )
                @test numerals(
                    "fig.png",
                    178;
                    with = with_settings(ocr; tesseract = speaking),
                ) == (
                    :skip,
                    "tesseract failed (Error opening data file zzz.traineddata); numerals not measured",
                )
                # a program that cannot be started is a failure of the same kind
                broken = joinpath(scratch, "unstartable")
                write(broken, "#!/nonexistent/interpreter\n")
                chmod(broken, 0o755)
                @test numerals(
                    "fig.png",
                    178;
                    with = with_settings(ocr; tesseract = broken),
                ) == (:skip, "tesseract failed; numerals not measured")
                absent = joinpath(scratch, "no-such-program")
                @test numerals(
                    "fig.png",
                    178;
                    with = with_settings(ocr; tesseract = absent),
                ) == (:skip, "tesseract not found; numerals not measured")
                @test numerals(
                    "fig.png",
                    178;
                    with = with_settings(ocr; ocr_enabled = false),
                ) == (:skip, "OCR switched off")
                # nothing is left beside the figures
                @test sort(readdir(dir)) == sort(vcat(FIGURES, ["nested", "notes.txt"]))
            end

            # with Tesseract itself, where it is installed: numerals drawn at a known size
            if Sys.which("tesseract") === nothing
                @info "Tesseract is not installed: the reading of drawn numerals is not tested"
            else
                mktempdir() do scratch
                    surface = CairoRGBSurface(1500, 600)
                    cr = CairoContext(surface)
                    set_source_rgb(cr, 1, 1, 1)
                    paint(cr)
                    set_source_rgb(cr, 0, 0, 0)
                    select_font_face(
                        cr,
                        "sans",
                        Cairo.FONT_SLANT_NORMAL,
                        Cairo.FONT_WEIGHT_NORMAL,
                    )
                    set_font_size(cr, 60)
                    # height of the ink of the digits [px], from the metrics of the font
                    ink = text_extents(cr, "0123456789")[4]
                    for (i, numeral) in enumerate(("1205", "3478", "6902", "5731"))
                        move_to(cr, 150 + 700 * ((i - 1) % 2), 200 + 250 * ((i - 1) ÷ 2))
                        show_text(cr, numeral)
                    end
                    path = joinpath(scratch, "numerals.png")
                    write_to_png(surface, path)
                    # 1500 px printed 127 mm wide are 300 dpi
                    live = with_settings(settings; ocr_enabled = true)
                    report = audit_figure(path, live; target_mm = 127.0)
                    detail = detail_of(report, :numerals)
                    m = match(
                        r"^numerals ([0-9.]+) mm high, median of (\d+) read by OCR \(tesseract [0-9.]+\)",
                        detail,
                    )
                    @test m !== nothing
                    if m !== nothing
                        @test parse(Int, m.captures[2]) >= 3
                        @test isapprox(
                            parse(Float64, m.captures[1]),
                            ink / 1500 * 127;
                            rtol = 0.08,
                        )
                    end
                end
            end
        end

        @testset "Review fixes" begin
            # a name longer than the padded column shifts every later column
            fonts = parse_pdffonts(
                """
                name                                 type              encoding         emb sub uni object ID
                ------------------------------------ ----------------- ---------------- --- --- --- ---------
                WCQNES+NotoSerif-ExtraCondensedExtraLightItalic TrueType          WinAnsi          yes yes yes      7  0
                ABCDEF+DejaVuSans                    CID TrueType      Identity-H       yes yes yes     10  0
                Helvetica                            Type 1            WinAnsi          no  no  no       5  0
                GHIJKL+Füßball                       Type 1C (OT)      Custom           yes yes no      12  0
                [none]                               Type 3            Custom           yes no  no       9  0
                """,
            )
            @test length(fonts) == 5
            @test [f.name for f in fonts] == [
                "WCQNES+NotoSerif-ExtraCondensedExtraLightItalic",
                "ABCDEF+DejaVuSans",
                "Helvetica",
                "GHIJKL+Füßball",
                "[none]",
            ]
            @test [f.type for f in fonts] == ["TrueType", "CID TrueType", "Type 1", "Type 1C (OT)", "Type 3"]
            @test [f.embedded for f in fonts] == [true, true, false, true, true]
            @test [f.subset for f in fonts] == [true, true, false, true, false]
            @test_throws UnreadableFigure parse_pdffonts("no header here\n")

            # an inline image prints one token as its object ID
            images = parse_pdfimages(
                """
                page   num  type   width height color comp bpc  enc interp  object ID x-ppi y-ppi size ratio
                --------------------------------------------------------------------------------------------
                   1     0 image     600   400  rgb     3   8  image  no         8  0   150   151 1.2M  11%
                   1     1 image      10    10  gray    1   8  image  no   [inline]     72   300   12B  12%
                   1     2 smask     600   400  gray    1   8  image  no         9  0   150   150 300K  20%
                """,
            )
            @test length(images) == 2
            @test [(i.x_ppi, i.y_ppi) for i in images] == [(150.0, 151.0), (72.0, 300.0)]
            @test_throws UnreadableFigure parse_pdfimages("")
            unreferenced = parse_pdffonts(
                """
                name                                 type              encoding         emb sub uni object ID
                ------------------------------------ ----------------- ---------------- --- --- --- ---------
                Helvetica                            Type 1            Custom           no  no  no  [none]
                """,
            )
            @test only(unreferenced).name == "Helvetica" && !only(unreferenced).embedded

            mktempdir() do scratch
                plain = minimal_pdf(joinpath(scratch, "plain.pdf"))
                cropped = minimal_pdf(
                    joinpath(scratch, "cropped.pdf");
                    extra = "/CropBox [50 50 350 250]",
                )
                rotated =
                    minimal_pdf(joinpath(scratch, "rotated.pdf"); extra = "/Rotate 90")
                # a CropBox of 300 × 200 pt turned by the rotation; a MediaBox whose
                # origin is not zero; a font written into the page resources, which
                # pdffonts lists with the object ID [none]
                both = minimal_pdf(
                    joinpath(scratch, "both.pdf");
                    extra = "/CropBox [50 50 350 250] /Rotate 90",
                )
                shifted =
                    minimal_pdf(joinpath(scratch, "shifted.pdf"); media = "100 100 700 500")
                direct = minimal_pdf(
                    joinpath(scratch, "direct.pdf");
                    font = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
                )
                @test only(read_figure(direct, Val(:pdf)).fonts).name == "Helvetica"
                for (path, width_pt, height_pt) in (
                    (plain, 600, 400),
                    (cropped, 300, 200),
                    (rotated, 400, 600),
                    (both, 200, 300),
                    (shifted, 600, 400),
                    (direct, 600, 400),
                )
                    figure = read_figure(path, Val(:pdf))
                    @test isapprox(figure.width_mm, width_pt * 25.4 / 72; atol = 0.01)
                    @test isapprox(figure.height_mm, height_pt * 25.4 / 72; atol = 0.01)
                    @test isapprox(
                        only(run.size for run in figure.text_runs),
                        10.0;
                        atol = 0.2,
                    )
                end
            end

            mktempdir() do scratch
                bytes = read(fixture("fig.png"))
                head = joinpath(scratch, "head.png")
                write(head, bytes[1:38])
                @test_throws UnreadableFigure png_info(head)
                no_iend = joinpath(scratch, "no_iend.png")
                write(no_iend, bytes[1:(end - 12)])
                @test_throws UnreadableFigure png_info(no_iend)
                anisotropic = joinpath(scratch, "anisotropic.png")
                write_to_png(CairoRGBSurface(1000, 1500), anisotropic)
                insert_phys!(anisotropic, UInt32(11811), UInt32(5906))
                figure = read_figure(anisotropic, Val(:png))
                @test isapprox(figure_width_mm(figure), 1000 / 11811 * 1000; atol = 0.01)
                @test isapprox(figure_height_mm(figure), 1500 / 5906 * 1000; atol = 0.01)
                tall_png = joinpath(scratch, "tall.png")
                write_to_png(CairoRGBSurface(400, 1200), tall_png)
                # printed height 258 mm against 230 mm
                tall = audit_figure(tall_png, settings; target_mm = 86)
                @test status_of(tall, :height) == :fail
            end

            partial = svg_info("<svg width=\"86mm\" viewBox=\"0 0 8600 6000\"/>")
            @test partial.width_pt ≈ 86 * 72 / 25.4
            @test partial.height_pt ≈ 86 * 72 / 25.4 * 6000 / 8600
            pica = svg_info("<svg width=\"10pc\" height=\"5pc\"/>")
            @test (pica.width_pt, pica.height_pt) == (120.0, 60.0)
            degenerate = svg_info("<svg width=\"0mm\" height=\"0mm\"/>")
            @test degenerate.width_pt === nothing && degenerate.height_pt === nothing
            @test svg_info("<svg height=\"30mm\" viewBox=\"0 0 200 100\"/>").width_pt ≈
                  60 * 72 / 25.4

            subset = validate_settings(Dict("typography" => Dict("require_subset" => true)))
            label = TextRun(30.0, 50.0, 40.0, 9.0, 9.0, "Label")
            font_figure(font) =
                PdfFigure("fonts.pdf", 1, 178.0, 100.0, "", [font], [label], PdfImage[])
            type3 = font_figure(PdfFont("[none]", "Type 3", "Custom", true, false))
            @test check_fonts(type3, subset, 178.0).status == :warn
            arial = font_figure(PdfFont("Arial", "TrueType", "WinAnsi", true, false))
            @test check_fonts(arial, subset, 178.0).status == :fail

            mktempdir() do vacant
                @test_throws ArgumentError main([vacant]; io = IOBuffer())
            end
            mktempdir() do scratch
                csv = joinpath(scratch, "audit.csv")
                write(csv, "kept\n")
                written = main(["--csv", csv, fixture("double.pdf")]; io = IOBuffer())
                @test read(csv, String) == "kept\n"
                @test written.csv == joinpath(scratch, "audit#1.csv")
                @test isfile(written.csv)
            end
        end
    end
end
