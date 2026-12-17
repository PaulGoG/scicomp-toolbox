# Tests of the FigureStandard package. The expected values are those of the standard
# layout, written out below as a literal theme and as a table of lengths, of Makie's own
# defaults for the few lengths the theme leaves to it, of the palette table of Wong,
# Nature Methods 8, 441 (2011), doi:10.1038/nmeth.1618, and of hand arithmetic for the
# export scales. Exported
# files are read back independently of Makie: page size and fonts of a PDF with Poppler,
# the size of an SVG from its root element, of an EPS from its bounding box and of a PNG
# from its header. Cairo sizes a page in whole points and an SVG in whole pixels, hence
# the tolerance of half a point on an exported width.

using FigureStandard
using Test
using Aqua
using ExplicitImports
# JET follows the compiler: its analysis runs on the release series this suite was
# written on and later, not on the older ones of the CI matrix
@static if VERSION >= v"1.13"
    using JET
end
using CairoMakie
using Logging: Logging
using MathTeXEngine: texfont
using Poppler_jll: pdffonts, pdfinfo
using SHA: sha256
using StableRNGs: StableRNG
using TOML: TOML

# the gallery is a script beside the package; its module is judged with it
include(joinpath(dirname(@__DIR__), "gallery", "gallery.jl"))

const MM_PER_INCH = 25.4
const PT_PER_INCH = 72

"Printed width in points of a width in millimetres."
points(width_mm) = width_mm / MM_PER_INCH * PT_PER_INCH

"Value stored under the keys `path` of a theme."
value(theme, path...) = Makie.to_value(foldl((node, key) -> node[key], path; init = theme))

"A length or a tuple of lengths as a vector."
numbers(x) = Float64[x...]

"Rich text written out, with a superscript as `^{...}`."
flat(text::AbstractString) = String(text)
function flat(text::Makie.RichText)
    inner = join(flat.(text.children))
    return text.type === :sup ? "^{" * inner * "}" : inner
end

"Bytes of a file as a string of the same length, one character per byte."
latin1(path) = String(map(Char, read(path)))

"Width and height of the first page of a PDF in points, as `pdfinfo` reports them."
function pdf_page_size(path)
    m = match(r"Page size:\s+([0-9.]+) x ([0-9.]+) pts", read(`$(pdfinfo()) $path`, String))
    return (parse(Float64, m[1]), parse(Float64, m[2]))
end

"Font rows of `pdffonts`: name, and whether the font is embedded and subset."
function pdf_fonts(path)
    rows = split(read(`$(pdffonts()) $path`, String), '\n'; keepempty = false)[3:end]
    return map(rows) do row
        m = match(r"^(\S+)\s.*\s(yes|no)\s+(yes|no)\s+(yes|no)\s+\d+\s+\d+\s*$", row)
        (name = String(m[1]), embedded = m[2] == "yes", subset = m[3] == "yes")
    end
end

"Width and height of an SVG in points; Cairo writes them in pixels of 0.75 pt."
function svg_page_size(path)
    m = match(r"<svg[^>]*\swidth=\"([0-9.]+)\"[^>]*\sheight=\"([0-9.]+)\"", latin1(path))
    return (0.75 * parse(Float64, m[1]), 0.75 * parse(Float64, m[2]))
end

function eps_page_size(path)
    m = match(r"%%BoundingBox:\s*(-?\d+)\s+(-?\d+)\s+(-?\d+)\s+(-?\d+)", latin1(path))
    x0, y0, x1, y1 = parse.(Int, m.captures)
    return (x1 - x0, y1 - y0)
end

"CRC-32 of PNG and zlib, bit by bit; `crc32(codeunits(\"123456789\")) == 0xcbf43926`."
function crc32(bytes)
    crc = 0xffffffff
    for byte in bytes
        crc ⊻= byte
        for _ in 1:8
            crc = isodd(crc) ? (crc >> 1) ⊻ 0xedb88320 : crc >> 1
        end
    end
    return ~crc
end

"Chunks of a PNG as `(type, data, crc_ok)`, in file order."
function png_chunks(path)
    bytes = read(path)
    word(at) = Int(ntoh(only(reinterpret(UInt32, bytes[at:(at + 3)]))))
    chunks = Tuple{String, Vector{UInt8}, Bool}[]
    at = 9
    while at <= length(bytes)
        len = word(at)
        body = bytes[(at + 4):(at + 7 + len)]
        stored = ntoh(only(reinterpret(UInt32, bytes[(at + 8 + len):(at + 11 + len)])))
        push!(chunks, (String(body[1:4]), body[5:end], crc32(body) == stored))
        at += 12 + len
    end
    return chunks
end

"Physical width of a PNG in millimetres, from its pHYs chunk."
function png_width_mm(path)
    data = only(data for (type, data, _) in png_chunks(path) if type == "pHYs")
    per_metre = Int(ntoh(only(reinterpret(UInt32, data[1:4]))))
    @assert data[9] == 0x01
    return 1000 * first(png_pixels(path)) / per_metre
end

"Pixel width and height of a PNG, from its IHDR chunk."
function png_pixels(path)
    bytes = read(path)
    word(at) = Int(ntoh(only(reinterpret(UInt32, bytes[at:(at + 3)]))))
    return (word(17), word(21))
end

# The base of the standard layout written out value by value, with the lengths it names
# multiplied by `scale`. The package adds the lengths of the table below.
function literal_theme(scale = 1)
    return Theme(
        fonts = (;
            regular = texfont(:text),
            bold = texfont(:bold),
            italic = texfont(:italic),
        ),
        fontsize = 26 * scale,
        figure_padding = 10 * scale,
        linewidth = 3 * scale,
        markersize = 14 * scale,
        Axis = (
            spinewidth = 1.5 * scale,
            xticklabelsize = 22 * scale,
            yticklabelsize = 22 * scale,
            xgridstyle = :dash,
            ygridstyle = :dash,
            xgridcolor = (:grey, 0.12),
            ygridcolor = (:grey, 0.12),
            xminorticksvisible = false,
            yminorticksvisible = false,
            xtickalign = 1,
            ytickalign = 1,
        ),
        Scatter = (strokewidth = 1.5 * scale,),
        Legend = (framevisible = false, orientation = :horizontal, titlefont = :bold),
    )
end

# Lengths of the theme at the base font size 26, in canvas units: the base of the layout,
# its gaps and pads, the tick, legend and colour-bar lengths the package sets, and the
# lengths left at Makie's defaults (grid width, patch-label gap, column and title gaps,
# frame width, ticks and tick-label pad of the colour bar).
const LENGTHS = [
    ((:fontsize,), 26),
    # left, right, bottom, top: the right side holds half of the last tick label
    ((:figure_padding,), (10, 28, 10, 13)),
    ((:linewidth,), 3),
    ((:markersize,), 14),
    ((:Axis, :spinewidth), 1.5),
    ((:Axis, :xticklabelsize), 22),
    ((:Axis, :yticklabelsize), 22),
    ((:Scatter, :strokewidth), 1.5),
    ((:ScatterLines, :strokewidth), 1.5),
    ((:rowgap,), 10),
    ((:colgap,), 10),
    ((:Axis, :xlabelpadding), 8),
    ((:Axis, :ylabelpadding), 8),
    ((:Colorbar, :labelpadding), 8),
    ((:Colorbar, :spinewidth), 1.5),
    ((:Colorbar, :ticklabelsize), 22),
    ((:Text, :fontsize), 21),
    ((:Axis, :xticksize), 9),
    ((:Axis, :yticksize), 9),
    ((:Axis, :xtickwidth), 1.5),
    ((:Axis, :ytickwidth), 1.5),
    ((:Axis, :xgridwidth), 1),
    ((:Axis, :ygridwidth), 1),
    ((:Axis, :xticklabelpad), 5),
    ((:Axis, :yticklabelpad), 6),
    ((:Axis, :titlegap), 4),
    ((:Legend, :patchsize), (35, 20)),
    ((:Legend, :patchlabelgap), 5),
    ((:Legend, :rowgap), 4),
    ((:Legend, :colgap), 16),
    ((:Legend, :groupgap), 30),
    ((:Legend, :titlegap), 8),
    ((:Legend, :padding), (0, 0, 0, 0)),
    ((:Legend, :framewidth), 1),
    ((:Colorbar, :size), 18),
    ((:Colorbar, :ticksize), 5),
    ((:Colorbar, :tickwidth), 1.5),
    ((:Colorbar, :ticklabelpad), 3),
]

"Rectangles of two axes, a colorbar and a legend of one figure, as a flat vector."
function layout_rectangles(theme, size)
    return with_theme(theme) do
        fig = Figure(; size)
        ax = Axis(fig[2, 1]; xlabel = "Time t [s]", ylabel = "Amplitude A [V]")
        x = range(0, 2π; length = 40)
        lines!(ax, x, sin.(x); label = "Sine")
        scatter!(ax, x[1:4:end], cos.(x[1:4:end]); label = "Cosine")
        field = Axis(fig[2, 2]; xlabel = "Position x [m]", ylabel = "Position y [m]")
        hm = heatmap!(field, 1:10, 1:10, [sin(i / 3) * cos(j / 4) for i in 1:10, j in 1:10])
        colorbar = Colorbar(fig[2, 3], hm; label = "Field B [T]")
        legend = Legend(fig[1, 1:3], ax)
        flatten(box) = Float64[box.origin..., box.widths...]
        vcat(
            flatten(ax.scene.viewport[]),
            flatten(field.scene.viewport[]),
            flatten(colorbar.layoutobservables.computedbbox[]),
            flatten(legend.layoutobservables.computedbbox[]),
        )
    end
end

"A figure with one axis and one line on the canvas `size`."
function simple_figure(size = canvas_size())
    fig = Figure(; size)
    ax = Axis(fig[1, 1]; xlabel = "Time t [s]", ylabel = "Amplitude A [V]")
    lines!(ax, 0:0.1:6, sin)
    return fig
end

"""
Run `f` with warnings left out of the log. The exports of the testsets on the export
scale are made at widths chosen for their arithmetic, most of them outside the band of
printed widths `save_figure` warns about; the warning has a testset of its own.
"""
without_warnings(f) = Logging.with_logger(f, Logging.ConsoleLogger(stderr, Logging.Error))

@testset "FigureStandard" begin
    @testset "Static QA" begin
        Aqua.test_all(FigureStandard)
        @test ExplicitImports.check_no_implicit_imports(FigureStandard) === nothing
        @test ExplicitImports.check_no_stale_explicit_imports(FigureStandard) === nothing
        @static if VERSION >= v"1.13"
            report = JET.report_package(FigureStandard; target_modules = (FigureStandard,))
            reports = JET.get_reports(report)
            isempty(reports) || show(stdout, MIME"text/plain"(), report)
            @test isempty(reports)
        end
    end

    @testset "Loading the package leaves the active theme alone" begin
        @test Makie.theme(:fontsize)[] != 26
        @test Makie.theme(:figure_padding)[] != 10
    end

    @testset "Canvas" begin
        @test canvas_size() === (900, 600)
        @test canvas_size(; panels = 2) === (900, 950)
        @test canvas_size(; strips = 1) === (900, 780)
        @test canvas_size(; panels = 3, strips = 2) === (900, 1660)
        @test canvas_size(; wide = true) === (1200, 600)
        @test canvas_size(; panels = 2, strips = 1, wide = true) === (1200, 1130)
        @test_throws ArgumentError canvas_size(; panels = 0)
        @test_throws ArgumentError canvas_size(; strips = -1)
        # true is no number of panels and no length
        @test_throws ArgumentError canvas_size(; panels = true)
        @test_throws ArgumentError canvas_size(; strips = true)
        @test_throws ArgumentError print_width(true)
        # one column of a two-column journal: 600 units, the main panel 4:3
        @test canvas_size(; column = true) === (600, 450)
        @test canvas_size(; column = true, strips = 1) === (600, 630)
        @test canvas_size(; column = true, panels = 2) === (600, 800)
        # the canvas of a printed width, 900 units per 130 mm; by hand:
        # 110 mm → 761.54 → 762 units, main panel 571.5 → 572; 86.5 mm → 598.85 → 599,
        # 449.25 → 449; 115.6 mm → 800.31 → 800, where the panel reaches 600;
        # 100 mm → 692.31 → 692, 519 + 2 × 180
        @test canvas_size(; width_mm = 130) === (900, 600)
        @test canvas_size(; width_mm = 110) === (762, 572)
        @test canvas_size(; width_mm = 86.5) === (599, 449)
        @test canvas_size(; width_mm = 115.6) === (800, 600)
        @test canvas_size(; width_mm = 173.4) === (1200, 600)
        @test canvas_size(; width_mm = 100, strips = 2) === (692, 879)
        @test canvas_size(; width_mm = 130, panels = 2, strips = 1) === (900, 1130)
        @test_throws ArgumentError canvas_size(; wide = true, column = true)
        @test_throws ArgumentError canvas_size(; wide = true, width_mm = 120)
        @test_throws ArgumentError canvas_size(; column = true, width_mm = 86)
        for width_mm in (0, -86, Inf, NaN, true, 0.05, 1.0e19)
            @test_throws ArgumentError canvas_size(; width_mm)
        end
        # a slide under a one-line title
        @test slide_size() === (900, 500)
        @test slide_size(; aspect = 16 // 9) === (900, 500)
        @test slide_size(; aspect = 4 // 3) === (750, 560)
        @test_throws ArgumentError slide_size(; aspect = 3 // 2)
        @test_throws ArgumentError slide_size(; aspect = 9 // 16)
        # at the text width of a beamer frame (140 mm and 108 mm) the figure is no higher
        # than what a one-line title leaves (80 mm and 86 mm)
        for (aspect, text_width_mm, free_height_mm) in
            ((16 // 9, 140, 80), (4 // 3, 108, 86))
            width, height = slide_size(; aspect)
            @test height / width * text_width_mm <= free_height_mm
        end
    end

    @testset "Printed width of a canvas" begin
        @test UNITS_PER_MM == 900 / 130
        @test print_width(900) ≈ 130
        @test print_width(600) ≈ 86.6667 atol = 1.0e-4
        @test print_width(1200) ≈ 173.3333 atol = 1.0e-4
        @test print_width(simple_figure()) ≈ 130
        @test print_width(simple_figure(canvas_size(; wide = true))) ≈ 173.3333 atol =
            1.0e-4
        # canvas and printed width are inverse within the rounding of the canvas to a unit
        for width_mm in (80, 86, 110, 130, 150, 173.3, 190)
            canvas = first(canvas_size(; width_mm))
            @test abs(print_width(canvas) - width_mm) <= 0.5 / UNITS_PER_MM + 1.0e-9
        end
        for canvas in (0, -900, NaN, Inf)
            @test_throws ArgumentError print_width(canvas)
        end
        # at that width the type prints at body size; by hand, 130 / 25.4 × 72 / 900 =
        # 0.409449 pt per unit: 26 units at 10.646 pt, 22 at 9.008 pt, 21 at 8.598 pt
        scale = pt_per_unit(900, print_width(900))
        @test 26 * scale ≈ 10.646 atol = 1.0e-3
        @test 22 * scale ≈ 9.008 atol = 1.0e-3
        @test 21 * scale ≈ 8.598 atol = 1.0e-3
        # and so on every canvas made for a printed width
        for width_mm in (86.5, 120, 173.4)
            canvas = first(canvas_size(; width_mm))
            @test 26 * pt_per_unit(canvas, width_mm) ≈ 10.646 atol = 0.02
        end

        # the band of printed widths. Narrow end: the exponents of tick labels, 0.66 of
        # 22 units, at 5.5 pt, which puts the tick labels at 8.333 pt, above their own
        # floor of 8 pt; wide end: base text of 26 units at 12 pt. By hand, with
        # 25.4 / 72 = 0.352778 mm per point: 8.3333 / 22 × 900 × 0.352778 = 120.27 mm
        # and 12 / 26 × 900 × 0.352778 = 146.54 mm
        for (canvas, low, high) in
            ((600, 80.18, 97.69), (900, 120.27, 146.54), (1200, 160.35, 195.38))
            narrowest, widest = print_width_band(canvas)
            @test narrowest ≈ low atol = 0.01
            @test widest ≈ high atol = 0.01
            @test narrowest < print_width(canvas) < widest
            @test 0.66 * 22 * pt_per_unit(canvas, narrowest) ≈ 5.5
            @test 22 * pt_per_unit(canvas, narrowest) > 8
            @test 26 * pt_per_unit(canvas, widest) ≈ 12
        end
        # at half the font size the same canvas is composed for twice the width
        narrowest, widest = print_width_band(900; fontsize = 13)
        @test narrowest ≈ 240.53 atol = 0.01
        @test widest ≈ 293.08 atol = 0.01
        # tick labels of another size move the narrow end alone: at 26 units,
        # 8.3333 / 26 × 900 × 0.352778 = 101.76 mm
        narrowest, widest = print_width_band(900; ticklabelsize = 26)
        @test narrowest ≈ 101.76 atol = 0.01
        @test widest ≈ 146.54 atol = 0.01
        # of a figure: its canvas and the sizes its axes carry
        with_theme(theme_standard()) do
            @test collect(print_width_band(simple_figure())) ≈
                  collect(print_width_band(900))
            column = simple_figure(canvas_size(; column = true))
            @test collect(print_width_band(column)) ≈ collect(print_width_band(600))
            # a font size given to the figure reaches the axis labels, not the tick
            # labels the theme sets: the labels, at 20 units, are then the smallest
            # lettering, (5.5 / 0.66) / 20 × 900 × 0.352778 = 132.29 mm, and the tick
            # labels, at 22, the largest, 12 / 22 × 900 × 0.352778 = 173.18 mm
            fig = Figure(; size = canvas_size(), fontsize = 20)
            Axis(fig[1, 1]; xlabel = "x", ylabel = "y")
            narrowest, widest = print_width_band(fig)
            @test narrowest ≈ 132.29 atol = 0.01
            @test widest ≈ 173.18 atol = 0.01
            # tick labels that are not shown do not count, nor do labels an axis does
            # not have: the x tick labels, at 22 units, are all the lettering there is
            fig = Figure(; size = canvas_size())
            Axis(fig[1, 1]; yticklabelsize = 5, yticklabelsvisible = false)
            @test collect(print_width_band(fig)) ≈
                  collect(print_width_band(900; fontsize = 22, ticklabelsize = 22))
            fig = Figure(; size = canvas_size())
            Axis(fig[1, 1]; yticklabelsize = 11)
            @test first(print_width_band(fig)) ≈ 240.53 atol = 0.01
            # a figure without axes: the sizes of the theme
            @test collect(print_width_band(Figure(; size = canvas_size()))) ≈
                  collect(print_width_band(900))
        end
        with_theme(theme_standard(; fontsize = 13)) do
            @test collect(print_width_band(simple_figure())) ≈
                  collect(print_width_band(900; fontsize = 13))
        end
        # outside the theme the sizes are Makie's: canvas 600 × 450, every text at 14
        # units; 8.3333 / 14 × 600 × 0.352778 = 125.99 mm, 12 / 14 × 600 × 0.352778 =
        # 181.43 mm
        plain = Figure()
        Axis(plain[1, 1]; xlabel = "x", ylabel = "y")
        narrowest, widest = print_width_band(plain)
        @test narrowest ≈ 125.99 atol = 0.01
        @test widest ≈ 181.43 atol = 0.01
        @test_throws ArgumentError print_width_band(0)
        @test_throws ArgumentError print_width_band(900; fontsize = 0)
        @test_throws ArgumentError print_width_band(900; fontsize = NaN)
        @test_throws ArgumentError print_width_band(900; ticklabelsize = 0)
    end

    @testset "Sizes of the layout" begin
        sizes = standard_sizes()
        @test sizes.fontsize == 26
        @test sizes.ticklabel == 22
        @test sizes.annotation == 21
        @test sizes.line == 3
        @test sizes.fit == 2
        @test sizes.guide == 1.5
        @test sizes.marker == 14
        @test sizes.stroke == 1.5
        @test sizes.fill_edge == 2.5
        @test sizes.spine == 1.5
        @test sizes.padding == 10
        @test sizes.gap == 10
        @test sizes.labelpad == 8
        half = standard_sizes(; fontsize = 13)
        for key in keys(sizes)
            @test half[key] ≈ sizes[key] / 2
        end
        @test FILL_ALPHA == 0.35
        @test_throws ArgumentError standard_sizes(; fontsize = 0)
        @test_throws ArgumentError standard_sizes(; fontsize = NaN)
    end

    @testset "Theme: the values of the layout" begin
        theme = theme_standard()
        @test theme isa Theme
        @test value(theme, :fonts, :regular) === texfont(:text)
        @test value(theme, :fonts, :bold) === texfont(:bold)
        @test value(theme, :fonts, :italic) === texfont(:italic)
        literal = literal_theme()
        for key in (:fontsize, :linewidth, :markersize)
            @test value(theme, key) == value(literal, key)
        end
        # the padding of the layout on two sides, room for half a tick label on the right
        # and, with the margin above it, at the top
        @test numbers(value(theme, :figure_padding)) == [10, 28, 10, 13]
        for key in keys(literal.Axis)
            expected = value(literal, :Axis, key)
            if key in (:xgridcolor, :ygridcolor)
                @test Makie.to_color(value(theme, :Axis, key)) == Makie.to_color(expected)
            else
                @test value(theme, :Axis, key) == expected
            end
        end
        @test value(theme, :Scatter, :strokewidth) == 1.5
        @test value(theme, :Legend, :framevisible) == false
        @test value(theme, :Legend, :orientation) == :horizontal
        @test value(theme, :Legend, :titlefont) == :bold
        @test value(theme, :Legend, :titleposition) == :left
        @test value(theme, :Colorbar, :minorticksvisible) == false
    end

    @testset "Theme: every length follows the font size" begin
        base = theme_standard()
        for (path, expected) in LENGTHS
            @test numbers(value(base, path...)) ≈ numbers(expected)
        end
        for fontsize in (13, 39, 9.0)
            theme = theme_standard(; fontsize)
            for (path, expected) in LENGTHS
                @test numbers(value(theme, path...)) ≈ numbers(expected) .* (fontsize / 26)
            end
            # ratios, colours and switches stay as they are
            @test value(theme, :Axis, :xtickalign) == 1
            @test value(theme, :Axis, :ytickalign) == 1
            @test Makie.to_color(value(theme, :Axis, :xgridcolor)) ==
                  Makie.to_color((:grey, 0.12))
            @test value(theme, :Legend, :orientation) == :horizontal
        end
        @test_throws ArgumentError theme_standard(; fontsize = 0)
        @test_throws ArgumentError theme_standard(; fontsize = -3)
        @test_throws ArgumentError theme_standard(; fontsize = Inf)
    end

    @testset "Theme: the open lengths are those of the resolved Makie" begin
        # the lengths the theme leaves to Makie are written out in the package, so that
        # they scale with the rest; a Makie release that changes one of them shows here
        theme = theme_standard()
        open_lengths = (
            Axis => (:xgridwidth, :ygridwidth, :titlegap),
            Legend => (:patchlabelgap, :colgap, :titlegap, :framewidth),
            Colorbar => (:ticksize, :ticklabelpad),
        )
        for (block, keys) in open_lengths
            defaults = Makie.default_attribute_values(block, nothing)
            for key in keys
                @test numbers(value(theme, nameof(block), key)) ≈ numbers(defaults[key])
            end
        end
    end

    @testset "Theme: the layout is the same at every font size" begin
        base = layout_rectangles(theme_standard(), (900, 600))
        half = layout_rectangles(theme_standard(; fontsize = 13), (450, 300))
        double = layout_rectangles(theme_standard(; fontsize = 52), (1800, 1200))
        # rectangles are rounded to whole units, hence the tolerance of two
        @test maximum(abs.(base .- 2 .* half)) <= 2
        @test maximum(abs.(double .- 2 .* base)) <= 2
        # the named lengths alone, with Makie's absolute defaults around them, do not scale
        literal = layout_rectangles(literal_theme(), (900, 600))
        literal_half = layout_rectangles(literal_theme(0.5), (450, 300))
        @test maximum(abs.(literal .- 2 .* literal_half)) > 10
    end

    @testset "Theme: palette and cycles" begin
        theme = theme_standard()
        # Wong (2011), Figure 2, without black, and a dark grey; RGB in 0–255
        table = [
            (0, 114, 178),
            (230, 159, 0),
            (0, 158, 115),
            (204, 121, 167),
            (86, 180, 233),
            (213, 94, 0),
            (240, 228, 66),
            (89, 89, 89),
        ]
        colors = Makie.to_color.(value(theme, :palette, :color))
        @test length(colors) == 8
        for (color, (r, g, b)) in zip(colors, table)
            @test round.(Int, 255 .* (color.r, color.g, color.b)) == (r, g, b)
            @test color.alpha == 1
        end
        @test Makie.to_color.(collect(PALETTE)) == colors
        @test PALETTE isa Tuple
        @test MARKERS ==
              (:circle, :rect, :utriangle, :diamond, :dtriangle, :pentagon, :star5)
        @test collect(value(theme, :palette, :marker)) == collect(MARKERS)
        # eight colours against seven markers: no pair comes twice in 56 series
        @test gcd(length(PALETTE), length(MARKERS)) == 1

        with_theme(theme) do
            fig = Figure(; size = canvas_size())
            ax = Axis(fig[1, 1])
            cycled = [scatter!(ax, 1:3, fill(k, 3)) for k in 1:3]
            reference = Axis(fig[1, 2])
            for (k, plot) in enumerate(cycled)
                explicit = scatter!(reference, 1:3, fill(k, 3); marker = MARKERS[k])
                @test Makie.to_color(plot.color[]) == colors[k]
                @test repr(plot.marker[]) == repr(explicit.marker[])
                @test plot.strokewidth[] == 1.5
                @test all(==(14), plot.markersize[])
                # the stroke colour is not cycled: it stays the default under any colour
                @test Makie.to_color(plot.strokecolor[]) ==
                      Makie.to_color(explicit.strokecolor[])
            end
            manual = scatter!(ax, 1:3, fill(0, 3); color = :black)
            @test Makie.to_color(manual.strokecolor[]) ==
                  Makie.to_color(first(cycled).strokecolor[])
            paired = [scatterlines!(ax, 1:3, fill(-k, 3)) for k in 1:2]
            @test repr(paired[1].marker[]) != repr(paired[2].marker[])
            @test ax.xticklabelsize[] == 22
            @test ax.xtickwidth[] == 1.5
            @test ax.yticksize[] == 9
            annotation = text!(ax, 1, 1; text = "Slope: 3.98")
            @test annotation.fontsize[] == 21
            curve = lines!(ax, 1:3, 1:3)
            @test curve.linewidth[] == 3

            many = Axis(fig[2, 1])
            series = [scatter!(many, 1:2, fill(k, 2)) for k in 1:57]
            pairs = [(Makie.to_color(p.color[]), repr(p.marker[])) for p in series]
            @test allunique(pairs[1:56])
            @test pairs[57] == pairs[1]
            @test first(pairs[8]) == colors[8]
            @test last(pairs[8]) == last(pairs[1])

            # a legend of two families: titles to the left, no padding around it
            legend = Legend(
                fig[0, 1:2],
                [[LineElement(; color = colors[1])], [LineElement(; color = colors[2])]],
                [["Data"], ["Data"]],
                ["Channel A", "Channel B"],
            )
            @test legend.titleposition[] == :left
            @test legend.orientation[] == :horizontal
            @test numbers(legend.padding[]) == zeros(4)
            @test numbers(legend.patchsize[]) == [35, 20]
            bar = Colorbar(fig[2, 2]; limits = (0, 1))
            @test bar.size[] == 18
        end
    end

    @testset "Darker colour of the same hue" begin
        @test darker(Makie.RGBf(1, 0.5, 0)) ≈ Makie.RGBAf(0.65, 0.325, 0, 1)
        @test darker(:white) ≈ Makie.RGBAf(0.65, 0.65, 0.65, 1)
        @test darker("#0072B2") ≈ Makie.RGBAf(0, 0.65 * 114 / 255, 0.65 * 178 / 255, 1)
        @test darker((:white, 0.5)).alpha ≈ 0.5
        @test darker(:white; factor = 0.5) ≈ Makie.RGBAf(0.5, 0.5, 0.5, 1)
        @test darker(:white; factor = 1) ≈ Makie.RGBAf(1, 1, 1, 1)
        @test_throws ArgumentError darker(:white; factor = 1.5)
        @test_throws ArgumentError darker(:white; factor = -0.1)
    end

    @testset "Export scale" begin
        @test pt_per_unit(900, 86) ≈ points(86) / 900
        @test pt_per_unit(900, 86) ≈ 0.2708661 atol = 1.0e-7
        @test pt_per_unit(1200, 178) ≈ 0.4204724 atol = 1.0e-7
        @test pt_per_unit(points(86), 86) ≈ 1
        fig = simple_figure()
        @test pt_per_unit(fig, 86) ≈ pt_per_unit(900, 86)
        @test pt_per_unit(simple_figure(canvas_size(; wide = true)), 178) ≈
              pt_per_unit(1200, 178)
        for (canvas, width) in
            ((0, 86), (-900, 86), (900, 0), (900, -1), (900, NaN), (Inf, 86))
            @test_throws ArgumentError pt_per_unit(canvas, width)
        end

        # 300 dpi at the printed width, and never below four pixels per unit
        @test px_per_unit(900, 86) == 4
        @test px_per_unit(900, 178) == 4
        @test px_per_unit(points(86), 86) ≈ 300 / PT_PER_INCH
        @test px_per_unit(900, 178; dpi = 600) ≈ 600 * (178 / MM_PER_INCH) / 900
        @test px_per_unit(fig, 86) == 4
        @test_throws ArgumentError px_per_unit(900, 86; dpi = 0)
        @test_throws ArgumentError px_per_unit(0, 86)
        @test_throws ArgumentError px_per_unit(900, -86)
    end

    @testset "Font size that stays legible in print" begin
        # the smallest text of the theme, the annotations at 21/26 of the font size, at 7 pt
        @test legible_fontsize(86) ≈ 7 / (21 / 26) * 900 / points(86)
        @test legible_fontsize(86) ≈ 31.9961 atol = 1.0e-4
        @test legible_fontsize(86; canvas_width = 1200) ≈ 7 / (21 / 26) * 1200 / points(86)
        @test legible_fontsize(86; min_font_pt = 6) ≈ 6 / (21 / 26) * 900 / points(86)
        # never below the base size of the layout
        @test legible_fontsize(165) == 26
        @test legible_fontsize(178) == 26
        @test legible_fontsize(120) == 26
        @test legible_fontsize(178; canvas_width = 1200) == 26
        # the printed size of the smallest text is the floor
        fontsize = legible_fontsize(86)
        @test standard_sizes(; fontsize).annotation * pt_per_unit(900, 86) ≈ 7
        # scripts are drawn at about two thirds of their text; a floor for them as well
        @test legible_fontsize(86; smallest = 0.8 * 0.66) ≈
              7 / (0.8 * 0.66) * 900 / points(86)
        @test legible_fontsize(178; smallest = 0.8 * 0.66) == 26
        @test legible_fontsize(60; smallest = 1) ≈ 7 * 900 / points(60)
        @test_throws ArgumentError legible_fontsize(86; smallest = 0)
        @test_throws ArgumentError legible_fontsize(86; smallest = 1.5)
        @test_throws ArgumentError legible_fontsize(0)
        @test_throws ArgumentError legible_fontsize(86; canvas_width = 0)
        @test_throws ArgumentError legible_fontsize(86; min_font_pt = 0)
    end

    @testset "Canvas that follows its panels" begin
        with_theme(theme_standard()) do
            fig = Figure(; size = canvas_size())
            ax = Axis(fig[2, 1]; xlabel = "Position x [m]", ylabel = "Position y [m]")
            Legend(fig[1, 1], [LineElement(; color = :black)], ["Trajectory"])
            limits!(ax, -3, 3, -2, 2)
            @test size_to_panels!(fig, 2 => 400) === fig
            @test size(fig.scene)[1] == 900
            @test ax.scene.viewport[].widths[2] ≈ 400 atol = 1
            taller = size(fig.scene)[2]
            @test taller > 400
            size_to_panels!(fig, 2 => 300)
            @test size(fig.scene)[2] ≈ taller - 100 atol = 2

            # equal scales: six units of x by four of y on a box of the same shape
            box_width = ax.scene.viewport[].widths[1]
            size_to_panels!(fig, 2 => box_width * 4 / 6)
            width, height = ax.scene.viewport[].widths
            @test width / height ≈ 6 / 4 rtol = 5.0e-3
            @test width ≈ box_width atol = 1
            @test size(fig.scene)[1] == 900

            # a refused call changes nothing: afterwards the call that set the present
            # heights gives the present canvas again
            before = size(fig.scene)
            for height in (0, -5, NaN, Inf)
                @test_throws ArgumentError size_to_panels!(fig, 2 => height)
            end
            for rows in (
                (1 => 50, 2 => -1),      # the second height is refused after the first row
                (2 => 300, 9 => 100),    # no such row
                (2 => 300, 0 => 100),
                (2 => 300, 2 => 400),    # a row listed twice
                (),
            )
                @test_throws ArgumentError size_to_panels!(fig, rows...)
                @test size(fig.scene) == before
                size_to_panels!(fig, 2 => height)
                @test size(fig.scene) == before
            end
            @test ax.scene.viewport[].widths[2] ≈ height atol = 1

            # a row of axes that is left out would take up the change in place of the
            # canvas: refused, with nothing changed
            open = Figure(; size = canvas_size(; strips = 1))
            upper = Axis(open[1, 1])
            lower = Axis(open[2, 1])
            Makie.update_state_before_display!(open)
            lower_height = lower.scene.viewport[].widths[2]
            @test_throws ArgumentError size_to_panels!(open, 1 => 700)
            @test size(open.scene) == (900, 780)
            @test lower.scene.viewport[].widths[2] == lower_height
            size_to_panels!(open, 1 => 700, 2 => 180)
            @test upper.scene.viewport[].widths[2] ≈ 700 atol = 1
            @test lower.scene.viewport[].widths[2] ≈ 180 atol = 1
            @test size(open.scene)[2] > 880

            # rows are counted as in fig[row, column]: a legend added above is row 0
            grown = Figure(; size = canvas_size())
            panel = Axis(grown[1, 1])
            Legend(grown[0, 1], [LineElement(; color = :black)], ["Trajectory"])
            size_to_panels!(grown, 1 => 420)
            @test panel.scene.viewport[].widths[2] ≈ 420 atol = 1
            @test_throws ArgumentError size_to_panels!(grown, 2 => 420)
            @test_throws ArgumentError size_to_panels!(grown, -1 => 420)
            # the row of the legend, row 0 of the grown layout, can be fixed as well
            unfixed = size(grown.scene)[2]
            size_to_panels!(grown, 0 => 60, 1 => 420)
            @test size(grown.scene)[2] > unfixed + 20
            @test panel.scene.viewport[].widths[2] ≈ 420 atol = 1

            # a label and a horizontal colour bar settle the height of their row; an empty
            # row and a vertical colour bar alone do not, and a call that leaves them out
            # is refused with nothing changed
            for (content!, settled) in (
                (f -> Label(f[1, 1], "Run 12"), true),
                (f -> Colorbar(f[1, 1]; vertical = false, limits = (0, 1)), true),
                (f -> nothing, false),
                (f -> Colorbar(f[1, 1]; limits = (0, 1)), false),
            )
                other = Figure(; size = canvas_size())
                content!(other)
                lower = Axis(other[2, 1])
                Makie.update_state_before_display!(other)
                if settled
                    size_to_panels!(other, 2 => 300)
                else
                    rowsizes = copy(other.layout.rowsizes)
                    offsets = other.layout.offsets
                    canvas = size(other.scene)
                    @test_throws ArgumentError size_to_panels!(other, 2 => 300)
                    @test other.layout.rowsizes == rowsizes
                    @test other.layout.offsets == offsets
                    @test size(other.scene) == canvas
                    size_to_panels!(other, 1 => 40, 2 => 300)
                end
                @test lower.scene.viewport[].widths[2] ≈ 300 atol = 1
            end

            # the width of the canvas stays where the layout settles a width of its own
            narrow = Figure(; size = canvas_size())
            Axis(narrow[1, 1]; width = 500)
            size_to_panels!(narrow, 1 => 300)
            @test size(narrow.scene)[1] == 900

            # two panels and a strip, each at its own height
            stacked = Figure(; size = canvas_size(; panels = 2, strips = 1))
            axes = [Axis(stacked[row, 1]) for row in 1:3]
            size_to_panels!(stacked, 1 => 380, 2 => 380, 3 => 150)
            @test [a.scene.viewport[].widths[2] for a in axes] ≈ [380, 380, 150] atol = 1
            @test size(stacked.scene)[1] == 900
        end
    end

    @testset "Export at the printed size" begin
        without_warnings() do
            mktempdir() do dir
                with_theme(theme_standard()) do
                    fig = simple_figure()
                    for width_mm in (86, 178)
                        path = joinpath(dir, "single_$width_mm.pdf")
                        @test save_figure(path, fig; width_mm) == path
                        width, height = pdf_page_size(path)
                        @test width ≈ points(width_mm) atol = 0.5
                        @test height ≈ points(width_mm) * 600 / 900 atol = 0.5
                        # Computer Modern, embedded as subsets
                        fonts = pdf_fonts(path)
                        @test !isempty(fonts)
                        @test all(font -> occursin("NewCM", font.name), fonts)
                        @test all(font -> font.embedded && font.subset, fonts)
                    end

                    svg = save_figure(joinpath(dir, "single.svg"), fig; width_mm = 86)
                    @test first(svg_page_size(svg)) ≈ points(86) atol = 0.5

                    eps = save_figure(joinpath(dir, "single.eps"), fig; width_mm = 86)
                    @test first(eps_page_size(eps)) ≈ points(86) atol = 1

                    png = save_figure(joinpath(dir, "single.png"), fig; width_mm = 86)
                    @test png_pixels(png) == (3600, 2400)
                    # the file states its printed width, in a chunk that stands before the
                    # image data, and every chunk still carries a valid checksum
                    @test crc32(codeunits("123456789")) == 0xcbf43926
                    @test png_width_mm(png) ≈ 86 atol = 0.05
                    types = first.(png_chunks(png))
                    @test count(==("pHYs"), types) == 1
                    @test findfirst(==("pHYs"), types) < findfirst(==("IDAT"), types)
                    @test all(last, png_chunks(png))
                    # a PNG without the chunk receives one, before the image data
                    bare = joinpath(dir, "single-bare.png")
                    bytes = read(png)
                    at = 9
                    while at <= length(bytes)
                        len = Int(ntoh(only(reinterpret(UInt32, bytes[at:(at + 3)]))))
                        if String(bytes[(at + 4):(at + 7)]) == "pHYs"
                            deleteat!(bytes, at:(at + 11 + len))
                            break
                        end
                        at += 12 + len
                    end
                    write(bare, bytes)
                    @test !("pHYs" in first.(png_chunks(bare)))
                    FigureStandard.set_png_width!(bare, 86)
                    types = first.(png_chunks(bare))
                    @test count(==("pHYs"), types) == 1
                    @test findfirst(==("pHYs"), types) < findfirst(==("IDAT"), types)
                    @test all(last, png_chunks(bare))
                    @test png_width_mm(bare) ≈ 86 atol = 0.05
                    # a width at which the density no longer fits the chunk is refused before
                    # anything is drawn
                    listing = readdir(dir)
                    @test_throws ArgumentError save_figure(
                        joinpath(dir, "speck.png"),
                        fig;
                        width_mm = 1.0e-4,
                    )
                    @test readdir(dir) == listing
                    # a resolution beyond the integers is refused the same way
                    @test_throws ArgumentError save_figure(
                        joinpath(dir, "dense.png"),
                        fig;
                        dpi = 1.0e25,
                    )
                    @test readdir(dir) == listing
                    fine = save_figure(
                        joinpath(dir, "fine.png"),
                        fig;
                        width_mm = 178,
                        dpi = 600,
                    )
                    @test first(png_pixels(fine)) / (178 / MM_PER_INCH) >= 599.5
                    @test png_width_mm(fine) ≈ 178 atol = 0.05

                    # a canvas in points at the printed size is exported one to one
                    printed = simple_figure((244, 163))
                    native =
                        save_figure(joinpath(dir, "native.pdf"), printed; width_mm = 86)
                    @test first(pdf_page_size(native)) ≈ points(86) atol = 0.5
                    raster =
                        save_figure(joinpath(dir, "native.png"), printed; width_mm = 86)
                    @test first(png_pixels(raster)) / (86 / MM_PER_INCH) >= 299.5
                    @test png_width_mm(raster) ≈ 86 atol = 0.05

                    # the directory is made, the extension decides the format
                    nested = joinpath(dir, "a", "b", "nested.pdf")
                    @test save_figure(nested, fig; width_mm = 86) == nested
                    @test isfile(nested)
                    @test_throws ArgumentError save_figure(
                        joinpath(dir, "single.jpg"),
                        fig;
                        width_mm = 86,
                    )
                    @test_throws ArgumentError save_figure(
                        joinpath(dir, "single"),
                        fig;
                        width_mm = 86,
                    )
                    @test !isfile(joinpath(dir, "single.jpg"))
                    @test_throws ArgumentError save_figure(
                        joinpath(dir, "bad.pdf"),
                        fig;
                        width_mm = 0,
                    )
                    @test_throws ArgumentError save_figure(
                        joinpath(dir, "bad.png"),
                        fig;
                        width_mm = 86,
                        dpi = -1,
                    )
                    @test !isfile(joinpath(dir, "bad.pdf"))
                    # the resolution is checked for a vector format as well, and a refused
                    # export leaves no directory behind
                    @test_throws ArgumentError save_figure(
                        joinpath(dir, "bad.pdf"),
                        fig;
                        width_mm = 86,
                        dpi = -1,
                    )
                    @test !isfile(joinpath(dir, "bad.pdf"))
                    for (name, width_mm) in (("refused.pdf", 0), ("refused.jpg", 86))
                        @test_throws ArgumentError save_figure(
                            joinpath(dir, "refused", name),
                            fig;
                            width_mm,
                        )
                    end
                    @test !ispath(joinpath(dir, "refused"))
                    # nothing but the figures is left in the directory
                    @test all(
                        name -> occursin(r"^(single|fine|native)", name) || name == "a",
                        readdir(dir),
                    )
                end
            end
        end
    end

    @testset "Type size on export" begin
        mktempdir() do dir
            with_theme(theme_standard()) do
                fig = simple_figure()
                # without a width, the one the canvas is composed for: 130 mm for 900
                # units, 173.3 mm for 1200, 86.7 mm for 600
                default = @test_logs save_figure(joinpath(dir, "default.pdf"), fig)
                @test first(pdf_page_size(default)) ≈ points(130) atol = 0.5
                wide = simple_figure(canvas_size(; wide = true))
                path = @test_logs save_figure(joinpath(dir, "wide.pdf"), wide)
                @test first(pdf_page_size(path)) ≈ points(173.333) atol = 0.5
                column = simple_figure(canvas_size(; column = true))
                path = @test_logs save_figure(joinpath(dir, "column.pdf"), column)
                @test first(pdf_page_size(path)) ≈ points(86.667) atol = 0.5
                raster = @test_logs save_figure(joinpath(dir, "default.png"), fig)
                @test png_width_mm(raster) ≈ 130 atol = 0.05
                # no warning within the band, its ends included (120.27 mm to 146.54 mm)
                narrowest, widest = print_width_band(fig)
                for width_mm in (narrowest, 125, 140, widest)
                    @test_logs save_figure(joinpath(dir, "band.pdf"), fig; width_mm)
                end
                # beyond it one warning states the printed sizes, and the export is made.
                # By hand: 165 mm → 0.519685 pt per unit, 26 units at 13.51 pt, 22 at
                # 11.43 pt; 86 mm → 0.270866 pt per unit, 7.04 pt and 5.96 pt
                limits =
                    "between 120.27 and 146.54 mm the largest stays at 12 pt or less, " *
                    "the smallest at 8 pt or more and its exponents at 5.5 pt or more"
                large = joinpath(dir, "large.pdf")
                message =
                    "large.pdf: at 165.00 mm the canvas of 900 units prints its largest " *
                    "lettering at 13.51 pt and its smallest at 11.43 pt; " *
                    limits
                @test_logs (:warn, message) save_figure(large, fig; width_mm = 165)
                @test first(pdf_page_size(large)) ≈ points(165) atol = 0.5
                small = joinpath(dir, "small.png")
                message =
                    "small.png: at 86.00 mm the canvas of 900 units prints its largest " *
                    "lettering at 7.04 pt and its smallest at 5.96 pt; " *
                    limits
                @test_logs (:warn, message) save_figure(small, fig; width_mm = 86)
                @test png_width_mm(small) ≈ 86 atol = 0.05
                for width_mm in
                    (prevfloat(narrowest, 4), 120.2, 146.6, nextfloat(widest, 4))
                    @test_logs (:warn, r"its exponents at 5\.5 pt or more$") save_figure(
                        joinpath(dir, "edge.pdf"),
                        fig;
                        width_mm,
                    )
                end
                # a refused export says nothing
                @test_logs (@test_throws ArgumentError save_figure(
                    joinpath(dir, "refused.jpg"),
                    fig;
                    width_mm = 165,
                ))
                @test_logs (@test_throws ArgumentError save_figure(
                    joinpath(dir, "refused.pdf"),
                    fig;
                    width_mm = 165,
                    dpi = 0,
                ))
            end
            # the band is that of the font size the figure was made under: at 13 the
            # canvas of 900 units is composed for 230.9 mm to 293.1 mm, and at its default
            # width of 130 mm the base text prints at 13 × 0.409449 = 5.3 pt
            with_theme(theme_standard(; fontsize = 13)) do
                half = simple_figure()
                @test_logs (
                    :warn,
                    r"largest lettering at 5\.32 pt and its smallest at 4\.50 pt",
                ) save_figure(joinpath(dir, "half.pdf"), half)
                @test_logs save_figure(joinpath(dir, "half.pdf"), half; width_mm = 260)
            end
            # a figure made outside the theme is judged by its own sizes: Makie's canvas
            # of 600 units at 86.67 mm prints every text of 14 units at 5.73 pt
            plain = Figure()
            lines!(Axis(plain[1, 1]; xlabel = "x", ylabel = "y"), 1:3, 1:3)
            message =
                r"^plain\.pdf: at 86\.67 mm the canvas of 600 units prints its largest lettering at 5\.73 pt and its smallest at 5\.73 pt; between 125\.99 and 181\.43 mm"
            @test_logs (:warn, message) save_figure(joinpath(dir, "plain.pdf"), plain)
        end
    end

    @testset "Legend fitted to the canvas" begin
        channels() = (
            [
                [LineElement(; color), LineElement(; color, linestyle = :dash)] for
                color in PALETTE[1:2]
            ],
            [["Data", "Fit"] for _ in 1:2],
            ["Channel A", "Channel B"],
        )
        # a figure with an axis under a legend of two groups, and that legend
        function grouped(size)
            fig = Figure(; size)
            ax = Axis(fig[2, 1]; xlabel = "Frequency f [Hz]", ylabel = "PSD")
            lines!(ax, 1:10, sin.(1:10))
            return (fig, Legend(fig[1, 1], channels()...))
        end
        # a figure with six labelled series under their legend, and that legend
        function plain(size)
            fig = Figure(; size)
            ax = Axis(fig[2, 1]; xlabel = "Step size h", ylabel = "Error")
            for (i, name) in enumerate(("Euler", "Heun", "RK4", "Tsit5", "Vern7", "Vern9"))
                scatterlines!(ax, 1:10, (1:10) .^ (-i / 2); label = name)
            end
            return (fig, Legend(fig[1, 1], ax))
        end
        box(legend) = legend.layoutobservables.computedbbox[]
        left(legend) = box(legend).origin[1]
        right(legend) = box(legend).origin[1] + box(legend).widths[1]
        # clear of both edges of the canvas by the padding of the layout, 10 units at
        # the base font size
        clear(fig, legend; margin = 10) =
            left(legend) >= margin - 0.5 &&
            right(legend) <= size(fig.scene)[1] - margin + 0.5
        state(legend) = (
            legend.orientation[],
            legend.nbanks[],
            legend.groupgap[],
            legend.tellheight[],
            legend.tellwidth[],
        )

        with_theme(theme_standard()) do
            # on the canvas of 900 units the row of groups fits and stays as it is
            fig, legend = grouped(canvas_size())
            before = state(legend)
            @test clear(fig, legend)
            @test fit_legend!(fig, legend) === legend
            @test state(legend) == before
            @test legend.orientation[] == :horizontal

            # on the column canvas it reaches beyond both edges; fitted, it has one row
            # per group, the entries of a group side by side
            fig, legend = grouped(canvas_size(; column = true))
            @test !clear(fig, legend)
            @test left(legend) < 0 && right(legend) > 600
            row_height = box(legend).widths[2]
            @test fit_legend!(fig, legend) === legend
            @test clear(fig, legend)
            @test legend.orientation[] == :vertical
            @test legend.nbanks[] == 2
            @test legend.tellheight[] == true
            @test legend.tellwidth[] == false
            @test legend.groupgap[] == legend.rowgap[]
            # two rows of the height of the one before, the row gap between them
            @test box(legend).widths[2] ≈ 2 * row_height + legend.rowgap[] atol = 0.5
            # the axis keeps the width of the canvas: the legend does not set the column
            axis = only(block for block in fig.content if block isa Axis)
            @test axis.scene.viewport[].widths[1] > 400
            # a second call changes nothing
            after = state(legend)
            fit_legend!(fig, legend)
            @test state(legend) == after
            # a grouped legend that is set vertically already is not the subject
            fig = Figure(; size = (300, 450))
            lines!(Axis(fig[2, 1]), 1:3, 1:3)
            legend = Legend(fig[1, 1], channels()...; orientation = :vertical, nbanks = 3)
            before = state(legend)
            fit_legend!(fig, legend)
            @test state(legend) == before

            # Makie settles the limits of an axis when the figure is shown or saved, and
            # the tick labels, with them the place of the legend, follow the limits:
            # the legend is judged where the export will draw it
            for scale in (1.0e-4, 1.0, 12345.0), width in 520:20:700
                fig = Figure(; size = (width, 450))
                ax = Axis(fig[2, 1]; xlabel = "Step size h", ylabel = "Error")
                for (i, name) in enumerate(("Euler", "Heun", "RK4", "Tsit5", "Vern7"))
                    scatterlines!(ax, 1:10, scale .* ((1:10) .+ i); label = name)
                end
                legend = Legend(fig[1, 1], ax)
                fit_legend!(fig, legend)
                # the limits are those of the data, 2 to 15 times the scale with Makie's
                # margin of a twentieth on either side, not the default 0 to 10
                @test ax.finallimits[].widths[2] ≈ 14.3 * scale rtol = 0.01
                fitted = (state(legend), box(legend))
                Makie.update_state_before_display!(fig)
                @test (state(legend), box(legend)) == fitted
                @test clear(fig, legend) || legend.nbanks[] == 5
            end

            # a legend of one group wraps its entries into rows
            fig, legend = plain(canvas_size())
            @test clear(fig, legend)
            fit_legend!(fig, legend)
            @test (legend.orientation[], legend.nbanks[]) == (:horizontal, 1)
            fig, legend = plain(canvas_size(; column = true))
            @test !clear(fig, legend)
            fit_legend!(fig, legend)
            @test clear(fig, legend)
            @test (legend.orientation[], legend.nbanks[]) == (:horizontal, 2)
            # and into as many rows as it takes, at most one entry per row
            fig, legend = plain((330, 450))
            fit_legend!(fig, legend)
            @test clear(fig, legend)
            @test 2 < legend.nbanks[] <= 6
            # a canvas narrower than one entry: one entry per row, and still too wide
            fig = Figure(; size = (100, 300))
            entries = [LineElement(; color) for color in PALETTE[1:6]]
            names = ["Euler", "Heun", "RK4", "Tsit5", "Vern7", "Vern9"]
            legend = Legend(fig[1, 1], entries, names)
            fit_legend!(fig, legend)
            @test legend.nbanks[] == 6
            @test !clear(fig, legend)
            # a legend given the width of its cell keeps its box inside the canvas and
            # lets its entries run beyond it, from -149 to 499 on 300 units: it is
            # wrapped as well, until its entries fit its box
            fig, legend = plain((300, 450))
            legend.width = Relative(1)
            Makie.update_state_before_display!(fig)
            @test clear(fig, legend)
            entries = ("Euler", "Heun", "RK4", "Tsit5", "Vern7", "Vern9")
            reach(fig) = extrema(
                vcat(
                    [
                        [t.box[1], t.box[3]] for
                        t in FigureStandard.drawn_texts(fig) if t.string in entries
                    ]...,
                ),
            )
            @test first(reach(fig)) < 0 && last(reach(fig)) > 300
            fit_legend!(fig, legend)
            @test 1 < legend.nbanks[] <= 6
            @test first(reach(fig)) >= 10 && last(reach(fig)) <= 290
            @test !(:canvas in [f.kind for f in layout_findings(fig)])
            # groups too wide side by side lose banks down to one entry per row
            fig, legend = grouped((300, 450))
            fit_legend!(fig, legend)
            @test legend.orientation[] == :vertical
            @test legend.nbanks[] == 1
            # a legend of one group set vertically is not the subject and is left alone
            fig = Figure(; size = (200, 450))
            ax = Axis(fig[1, 1])
            lines!(ax, 1:3, 1:3; label = "A series with a long name")
            legend = Legend(fig[1, 2], ax; orientation = :vertical)
            before = state(legend)
            fit_legend!(fig, legend)
            @test state(legend) == before

            # the margin is the padding of the layout. A legend alone on a canvas W wide
            # is centred in the layout area, which starts 10 units from the left edge and
            # ends 28 from the right one: for a legend w wide its left edge is at
            # 10 + (W - 38 - w) / 2, which is within half a unit of the margin of 10 for
            # W >= w + 37 and beyond it for W < w + 37
            elements = [LineElement(; color) for color in PALETTE[1:4]]
            labels = ["First", "Second", "Third", "Fourth"]
            probe = Figure(; size = (2000, 200))
            w = Legend(probe[1, 1], elements, labels).layoutobservables.autosize[][1]
            fits = Figure(; size = (ceil(Int, w) + 38, 200))
            legend = Legend(fits[1, 1], elements, labels)
            fit_legend!(fits, legend)
            @test legend.nbanks[] == 1
            tight = Figure(; size = (floor(Int, w) + 35, 200))
            legend = Legend(tight[1, 1], elements, labels)
            @test 0 < left(legend) < 9.5
            fit_legend!(tight, legend)
            @test legend.nbanks[] == 2
        end
        # every length follows the font size: at half of it, half the canvas
        with_theme(theme_standard(; fontsize = 13)) do
            fig, legend = grouped((450, 300))
            fit_legend!(fig, legend)
            @test legend.orientation[] == :horizontal
            fig, legend = grouped((300, 225))
            @test !clear(fig, legend; margin = 5)
            fit_legend!(fig, legend)
            @test clear(fig, legend; margin = 5)
            @test (legend.orientation[], legend.nbanks[]) == (:vertical, 2)
        end
    end

    @testset "Layout: ink of the text, labels in line, margins, findings" begin
        FS = FigureStandard
        ink(fig, string) = only(t.box for t in FS.drawn_texts(fig) if t.string == string)
        kinds(findings) = [finding.kind for finding in findings]
        of_kind(findings, kind) = [f for f in findings if f.kind === kind]
        padding(fig) = fig.layout.alignmode[].padding
        frame(axis) = (
            r = axis.scene.viewport[];
            (
                r.origin[1],
                r.origin[2],
                r.origin[1] + r.widths[1],
                r.origin[2] + r.widths[2],
            )
        )
        # box of the dark pixels of a figure as CairoMakie draws it, in canvas units: the
        # reference for the ink boxes, which are computed from the metrics of the glyphs
        function drawn_ink(fig)
            image = Makie.colorbuffer(fig; px_per_unit = 1)
            dark = [
                Float64(Makie.Colors.red(c)) +
                Float64(Makie.Colors.green(c)) +
                Float64(Makie.Colors.blue(c)) < 1.5 for c in image
            ]
            rows = findall(vec(any(dark; dims = 2)))
            columns = findall(vec(any(dark; dims = 1)))
            height = size(image, 1)
            return (
                first(columns) - 1.0,
                height - last(rows) + 0.0,
                last(columns) + 0.0,
                height - first(rows) + 1.0,
            )
        end
        function lone_text(string, rotation, fontsize; offset = (0.0, 0.0))
            fig = Figure(; size = (600, 450))
            ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
            hidedecorations!(ax)
            hidespines!(ax)
            text!(
                ax,
                0.5,
                0.5;
                text = string,
                rotation,
                fontsize,
                offset,
                align = (:center, :center),
                color = :black,
            )
            Makie.update_state_before_display!(fig)
            return fig
        end

        with_theme(theme_standard()) do
            @testset "ink boxes are those of the drawn pixels" begin
                # upright and quarter-turned strings: the box of the glyph outlines is that
                # of the pixels to within one canvas unit (antialiasing and the pixel grid)
                for (string, rotation, fontsize) in (
                    ("2", 0.0, 100),
                    ("xg[", 0.0, 100),
                    (L"10^{-3}", 0.0, 100),
                    ("−2", 0.0, 60),
                    (rich("f", subscript("0"), " [Hz]"), 0.0, 60),
                    ("Amplitude [m]", pi / 2, 40),
                    ("Slope: 3.98", -pi / 2, 40),
                )
                    fig = lone_text(string, rotation, fontsize)
                    computed = only(FS.drawn_texts(fig)).box
                    @test maximum(abs.(computed .- drawn_ink(fig))) <= 1.0
                end
                # the offset of a text moves its ink with it
                for (string, rotation, offset) in
                    (("20.0 °C", 0.0, (7.8, 0.0)), ("Turned", pi / 2, (-30.0, 12.0)))
                    fig = lone_text(string, rotation, 60; offset)
                    computed = only(FS.drawn_texts(fig)).box
                    @test maximum(abs.(computed .- drawn_ink(fig))) <= 1.0
                    plain = only(FS.drawn_texts(lone_text(string, rotation, 60))).box
                    @test collect(computed .- plain) ≈ [offset..., offset...] atol = 1.0e-3
                end
                # an outline is drawn astride the contour of a glyph: the ink is larger by
                # half its width on every side, whatever the size and the turn; at a
                # pointed end the join of the stroke reaches a little further
                for (string, rotation, fontsize) in (
                        ("xg[", 0.0, 100),
                        (L"10^{-3}", 0.0, 100),
                        ("Slope: 3.98", pi / 2, 40),
                    ),
                    width in (4, 8)

                    fig = Figure(; size = (600, 450))
                    ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                    hidedecorations!(ax)
                    hidespines!(ax)
                    stroke = (; strokewidth = width, strokecolor = :black)
                    centred = (; rotation, fontsize, align = (:center, :center))
                    text!(ax, 0.5, 0.5; text = string, centred..., stroke...)
                    Makie.update_state_before_display!(fig)
                    computed = only(FS.drawn_texts(fig)).box
                    @test maximum(abs.(computed .- drawn_ink(fig))) <= 1.5
                    fig = Figure(; size = (600, 450))
                    ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                    hidedecorations!(ax)
                    hidespines!(ax)
                    text!(ax, 0.5, 0.5; text = string, centred...)
                    Makie.update_state_before_display!(fig)
                    plain = only(FS.drawn_texts(fig)).box
                    @test collect(computed .- plain) ≈ [-1, -1, 1, 1] .* (width / 2) atol =
                        1.0e-3
                end
                # the line box Makie reports for "2" at 100 units is 100 high; its ink is
                # the height of a figure of Computer Modern, about two thirds of the size
                box = only(FS.drawn_texts(lone_text("2", 0.0, 100))).box
                @test 60 < box[4] - box[2] < 70
                # an oblique string: the box holds the ink and exceeds it by less than
                # 0.15 of the font size on any side
                fig = lone_text("0.25", pi / 4, 60)
                computed = only(FS.drawn_texts(fig)).box
                drawn = drawn_ink(fig)
                @test computed[1] <= drawn[1] + 1 && computed[2] <= drawn[2] + 1
                @test computed[3] >= drawn[3] - 1 && computed[4] >= drawn[4] - 1
                @test maximum(abs.(computed .- drawn)) <= 0.15 * 60
                # strings without ink, hidden text and text sized in data units are left out
                fig = Figure(; size = (600, 450))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                hidedecorations!(ax)
                text!(ax, 0.5, 0.5; text = " ")
                text!(ax, 0.5, 0.5; text = "hidden", visible = false)
                text!(
                    ax,
                    0.5,
                    0.5;
                    text = "in data units",
                    markerspace = :data,
                    fontsize = 0.1,
                )
                Makie.update_state_before_display!(fig)
                @test isempty(FS.drawn_texts(fig))
                @test isempty(FS.lettering_sizes(fig))
            end

            @testset "a figure of the standard has no findings" begin
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[2, 1]; xlabel = "Step size h", ylabel = "Error")
                scatterlines!(ax, 1:10, x -> 2.0 * x; label = "Data")
                lines!(ax, 1:10, x -> 2.0 * x + 3; label = "Fit")
                text!(ax, 1.2, 20; text = "Slope: 2.00")
                Legend(fig[1, 1], ax)
                @test layout_findings(fig) == LayoutFinding[]
                before = padding(fig)
                @test fit_margins!(fig) === fig
                @test padding(fig) == before
                @test_throws ArgumentError layout_findings(fig; clearance = -1)
                @test_throws ArgumentError layout_findings(fig; clearance = NaN)
                @test_throws ArgumentError layout_findings(fig; clearance = true)
                @test_throws ArgumentError fit_margins!(fig; margin = -1)
                @test_throws ArgumentError fit_margins!(fig; margin = Inf)
                @test_throws ArgumentError fit_margins!(fig; margin = true)
            end

            @testset "text cut by the frame, by the canvas, and markers cut by the frame" begin
                # the annotation starts at 0.9 of an axis 494 units wide and is longer than
                # the 49 units left to its frame
                fig = Figure(; size = canvas_size(; column = true))
                ax = Axis(fig[1, 1]; xlabel = "x", ylabel = "y", limits = (0, 1, 0, 1))
                text!(ax, 0.9, 0.5; text = "Long annotation that leaves the axis")
                findings = layout_findings(fig)
                @test kinds(findings) == [:frame]
                @test only(findings).message ==
                      "annotation \"Long annotation that leaves the axis\" is cut by the frame of axis 1"
                @test only(findings).box[3] > frame(ax)[3]

                # tight limits on the column canvas: the last tick label, six figures of
                # 11 units centred on the right end of the axis, 28 units from the edge,
                # reaches 33 - 28 = 5 units beyond the canvas less its side bearing; the
                # markers at two corners of the frame are cut in half
                fig = Figure(; size = canvas_size(; column = true))
                ax = Axis(
                    fig[1, 1];
                    xlabel = "Frequency f [Hz]",
                    ylabel = "Power",
                    limits = (0, 1.0e5, 0, 1),
                    xticks = [0, 50000, 100000],
                    xtickformat = xs -> string.(Int.(xs)),
                )
                scatter!(ax, [0, 5.0e4, 1.0e5], [0, 0.5, 1])
                findings = layout_findings(fig)
                @test kinds(findings) == [:canvas, :marker]
                @test findings[1].message == "\"100000\" reaches beyond the canvas"
                @test 600 + 3 < findings[1].box[3] < 600 + 5
                @test findings[2].message == "2 markers of axis 1 are cut by its frame"
                # the margins follow: every string outside the axes keeps 5 units, half
                # the padding of the theme, and only the padding that had to grow has grown
                before = padding(fig)
                fit_margins!(fig)
                after = padding(fig)
                @test after.left == before.left && after.bottom == before.bottom
                @test after.right > before.right + 8
                width, height = size(fig.scene)
                @test (width, height) == (600, 450)
                for t in FS.drawn_texts(fig)
                    t.axis === nothing || continue
                    @test t.box[1] >= 5 - 0.5 && t.box[2] >= 5 - 0.5
                    @test t.box[3] <= width - 5 + 0.5 && t.box[4] <= height - 5 + 0.5
                end
                @test kinds(layout_findings(fig)) == [:marker]
                # a second call changes nothing
                settled = padding(fig)
                fit_margins!(fig)
                @test padding(fig) == settled
                # a wider margin is kept as well
                fit_margins!(fig; margin = 20)
                @test all(
                    t -> t.axis !== nothing || t.box[3] <= 600 - 20 + 0.5,
                    FS.drawn_texts(fig),
                )
                # a layout that does not carry its padding as Outside is refused
                inside = Figure(; size = canvas_size())
                Axis(inside[1, 1])
                inside.layout.alignmode = Makie.GridLayoutBase.Inside()
                @test_throws ArgumentError fit_margins!(inside; margin = 40)
                # where nothing is to be widened, such a layout is left alone
                @test fit_margins!(inside; margin = 0) === inside
            end

            @testset "margins of a canvas whose rows are fixed" begin
                # the top tick label is centred on the frame, and its ink, half of 0.67 to
                # 0.72 × 22 units, reaches 7.4 to 7.9 units above it. Under a top padding
                # of 10 it comes within 2.1 to 2.6 units of the edge; the row cannot
                # shrink, so the canvas grows by what the padding grows and the axis
                # keeps its 400 units
                top(fig) =
                    size(fig.scene)[2] - maximum(t.box[4] for t in FS.drawn_texts(fig))
                fixed(; given...) = begin
                    fig = Figure(; size = canvas_size(), given...)
                    ax = Axis(fig[1, 1]; xlabel = "x", ylabel = "y", limits = (0, 1, 0, 1))
                    lines!(ax, 0:0.1:1, x -> x)
                    size_to_panels!(fig, 1 => 400)
                    Makie.update_state_before_display!(fig)
                    fig, ax
                end
                # the 13 units of the theme leave the margin of 5 above that label: a
                # figure of the standard is not changed
                fig, ax = fixed()
                @test 5.0 <= top(fig) < 5.7
                asis = (padding(fig), size(fig.scene))
                fit_margins!(fig)
                @test (padding(fig), size(fig.scene)) == asis
                fig, ax = fixed(; figure_padding = (10, 28, 10, 10))
                height = size(fig.scene)[2]
                gap = top(fig)
                @test 1.5 < gap < 3.5
                fit_margins!(fig)
                @test isapprox(top(fig), 5; atol = 0.5)
                @test isapprox(size(fig.scene)[2] - height, 5 - gap; atol = 1.0)
                @test size(fig.scene)[1] == 900
                @test ax.scene.viewport[].widths[2] == 400
                @test isapprox(padding(fig).top, 10 + 5 - gap; atol = 0.5)
            end

            @testset "text on text" begin
                fig = Figure(; size = canvas_size(; column = true))
                ax = Axis(fig[1, 1]; xlabel = "x", ylabel = "y", limits = (0, 1, 0, 1))
                text!(ax, 0.2, 0.8; text = "First note")
                text!(ax, 0.25, 0.8; text = "Second note")
                text!(ax, 0.2, 0.3; text = "Third note")
                findings = layout_findings(fig)
                @test kinds(findings) == [:text]
                @test only(findings).message == "\"First note\" overlaps \"Second note\""
                first_box, second_box = ink(fig, "First note"), ink(fig, "Second note")
                @test only(findings).box[1] == max(first_box[1], second_box[1])
                @test only(findings).box[3] == min(first_box[3], second_box[3])
                # twenty-one tick labels of four figures on 494 units collide pairwise
                crowded = Figure(; size = canvas_size(; column = true))
                Axis(
                    crowded[1, 1];
                    xticks = 0:0.05:1,
                    xtickformat = xs -> [string(round(x; digits = 2)) for x in xs],
                    limits = (0, 1, 0, 1),
                )
                @test count(==(:text), kinds(layout_findings(crowded))) == 20
                # text in two axes is cut apart by their frames and is not compared
                apart = Figure(; size = canvas_size(; wide = true))
                left_axis = Axis(apart[1, 1]; limits = (0, 1, 0, 1))
                right_axis = Axis(apart[1, 2]; limits = (0, 1, 0, 1))
                text!(left_axis, 0.95, 0.5; text = "Leaves on the right")
                text!(
                    right_axis,
                    0.02,
                    0.5;
                    text = "Starts on the left",
                    align = (:right, :center),
                    offset = (120, 0),
                )
                @test kinds(layout_findings(apart)) == [:frame, :frame]
                # however much room is asked between strings, the two are not compared
                together(f) = occursin("Leaves", f.message) && occursin("Starts", f.message)
                @test !any(together, layout_findings(apart; clearance = 400))
                @test any(f -> f.kind === :text, layout_findings(apart; clearance = 400))
                # an annotation that lies wholly outside its frame is not drawn: set one
                # unit left of the frame, on the y tick label "0.5", it has its `:frame`
                # finding and no other, whatever room is asked between strings
                fig = Figure(; size = (600, 400))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1), yticks = [0.5], xticks = [0.5])
                Makie.update_state_before_display!(fig)
                tick = only(t for t in FS.drawn_texts(fig) if t.box[3] < frame(ax)[1])
                width = frame(ax)[3] - frame(ax)[1]
                text!(
                    ax,
                    -1 / width,
                    0.5;
                    text = "Cut away",
                    align = (:right, :center),
                    fontsize = 12,
                )
                Makie.update_state_before_display!(fig)
                note = only(t for t in FS.drawn_texts(fig) if t.string == "Cut away")
                @test note.box[3] ≈ frame(ax)[1] - 1 atol = 1.0
                @test FS.overlaps(note.box, tick.box)
                for clearance in (0, 3, 20)
                    @test kinds(layout_findings(fig; clearance)) == [:frame]
                end
                # the tolerance is a depth: a rectangle thinner than it that lies inside
                # another meets it; two that share a strip of 0.3 units do not, of 0.7 do
                wide = (0.0, 0.0, 10.0, 10.0)
                @test FS.rectangles_meet((5.0, 2.0, 5.4, 8.0), 0.0, wide, 0.0)
                @test FS.overlaps((2.0, 5.0, 8.0, 5.4), wide)
                @test !FS.rectangles_meet((9.7, 2.0, 15.0, 8.0), 0.0, wide, 0.0)
                @test FS.rectangles_meet((9.3, 2.0, 15.0, 8.0), 0.0, wide, 0.0)
                @test !FS.overlaps((2.0, 9.7, 8.0, 15.0), wide)
                @test FS.overlaps((2.0, 9.3, 8.0, 15.0), wide)
                # the same for a rectangle turned by a quarter and by an eighth: a
                # square of side 4 about (12, 5) turned by 45° reaches to
                # x = 12 - 2√2 = 9.17, 0.83 into the box; about (12.5, 5) to 9.67, 0.33
                turned_about(x, y) = begin
                    centre = FS.turned((x, y), -pi / 4)
                    (centre[1] - 2, centre[2] - 2, centre[1] + 2, centre[2] + 2)
                end
                @test FS.rectangles_meet(turned_about(12.0, 5.0), pi / 4, wide, 0.0)
                @test !FS.rectangles_meet(turned_about(12.5, 5.0), pi / 4, wide, 0.0)
                # at a tolerance of 0 two rectangles 5e-14 apart do not meet, and a
                # rectangle of no width inside another does
                @test !FS.rectangles_meet(
                    (0.0, 0.0, 1000.0, 10.0),
                    0.0,
                    (0.0, 10 + 5.0e-14, 1000.0, 20.0),
                    0.0;
                    tol = 0.0,
                )
                @test FS.rectangles_meet((5.0, 0.0, 5.0, 10.0), 0.0, wide, 0.0; tol = 0.0)
                # a minus of 10 units has ink 0.4 units high, less than the tolerance:
                # set on a word and on a marker, it is found
                fig = Figure(; size = (600, 300))
                ax = Axis(fig[1, 1]; limits = (0, 6, 0, 3))
                text!(
                    ax,
                    3,
                    1.5;
                    text = "Hxxxxxxxxx",
                    fontsize = 40,
                    align = (:center, :center),
                )
                text!(ax, 3, 1.5; text = "−", fontsize = 10, align = (:center, :center))
                thin = only(t for t in FS.drawn_texts(fig) if t.string == "−")
                @test thin.box[4] - thin.box[2] < FS.LAYOUT_TOLERANCE
                @test count(==(:text), kinds(layout_findings(fig))) == 1
                fig = Figure(; size = (600, 300))
                ax = Axis(fig[1, 1]; limits = (0, 6, 0, 3))
                scatter!(ax, [3], [1.5]; markersize = 30)
                text!(ax, 3, 1.5; text = "−", fontsize = 10, align = (:center, :center))
                @test only(layout_findings(fig)).message ==
                      "annotation \"−\" lies on 1 marker of axis 1"
            end

            @testset "text and legends on lines and markers" begin
                # an annotation centred on a point of the line, on a reversed logarithmic
                # axis, which the positions have to follow
                fig = Figure(; size = canvas_size(; wide = true))
                a = Axis(
                    fig[1, 1];
                    xlabel = "Left x",
                    ylabel = "y",
                    xreversed = true,
                    xscale = log10,
                )
                b = Axis(fig[1, 2]; xlabel = "Right x", ylabel = "y")
                lines!(a, 10.0 .^ (0:0.1:3), x -> log10(x))
                lines!(b, 0:10, x -> x^2)
                text!(a, 10.0^1.5, 1.5; text = "On the line", align = (:center, :center))
                text!(b, 2, 60; text = "Clear of the line")
                findings = layout_findings(fig)
                @test kinds(findings) == [:data]
                @test only(findings).message ==
                      "annotation \"On the line\" lies on a line of axis 1"
                @test only(findings).box == ink(fig, "On the line")

                # the same in the second axis is named as axis 2; markers are counted
                fig = Figure(; size = canvas_size(; wide = true))
                a = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                Label(fig[0, 1:2], "A label above both panels")
                b = Axis(fig[1, 2]; limits = (0, 1, 0, 1))
                scatter!(b, [0.3, 0.32, 0.8], [0.5, 0.5, 0.2])
                text!(b, 0.31, 0.5; text = "On two markers", align = (:center, :center))
                findings = layout_findings(fig)
                @test kinds(findings) == [:data]
                @test only(findings).message ==
                      "annotation \"On two markers\" lies on 2 markers of axis 2"

                # a second axis over the same frame: its line under a note of the first
                fig = Figure(; size = canvas_size(; column = true))
                main_axis = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                twin = Axis(fig[1, 1]; limits = (0, 1, 0, 100), yaxisposition = :right)
                hidexdecorations!(twin)
                hidespines!(twin)
                lines!(twin, [0, 1], [50, 50])
                text!(
                    main_axis,
                    0.5,
                    0.5;
                    text = "Over the other axis",
                    align = (:center, :center),
                )
                @test [f.message for f in layout_findings(fig)] == ["annotation \"Over the other axis\" lies on a line of axis 2"]

                # a legend inside the axis across the diagonal
                fig = Figure(; size = canvas_size(; column = true))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                lines!(ax, 0:0.01:1, x -> x; label = "Diagonal")
                axislegend(ax; position = :cc)
                @test [f.message for f in of_kind(layout_findings(fig), :data)] == ["legend lies on a line of axis 1"]

                # what is not drawn or is no line does not count: a hidden line, a line of
                # width zero, a filled band
                fig = Figure(; size = canvas_size(; column = true))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                lines!(ax, [0, 1], [0.5, 0.5]; visible = false)
                lines!(ax, [0, 1], [0.5, 0.5]; linewidth = 0)
                band!(ax, [0, 1], [0.3, 0.3], [0.7, 0.7])
                # nor do markers sized in the units of the data, or a line placed in
                # another space than that of the data
                scatter!(ax, [0.5], [0.5]; markerspace = :data, markersize = 0.2)
                lines!(ax, [0, 1], [0.5, 0.5]; space = :relative)
                text!(ax, 0.5, 0.5; text = "Over a band", align = (:center, :center))
                @test layout_findings(fig) == LayoutFinding[]

                # clearance: a horizontal line 3 units wide at y = 0.5 and an annotation
                # whose line box stands 12 units above it. "Above" has no descender, so its
                # ink begins at the baseline, 0.194 × 21 = 4.1 units higher, and the gap to
                # the edge of the line is 12 + 4.1 - 1.5 = 14.6 units, less the rounding of
                # the frame to whole units; the finding appears once more is asked
                fig = Figure(; size = canvas_size(; column = true))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                lines!(ax, [0, 1], [0.5, 0.5]; linewidth = 3)
                text!(
                    ax,
                    0.5,
                    0.5;
                    text = "Above",
                    align = (:center, :bottom),
                    offset = (0, 12),
                )
                Makie.update_state_before_display!(fig)
                bottom, top = frame(ax)[2], frame(ax)[4]
                line_edge = bottom + 0.5 * (top - bottom) + 1.5
                gap = ink(fig, "Above")[2] - line_edge
                @test 13.5 < gap < 15.5
                @test layout_findings(fig) == LayoutFinding[]
                @test isempty(of_kind(layout_findings(fig; clearance = gap - 1), :data))
                @test length(of_kind(layout_findings(fig; clearance = gap + 1), :data)) == 1
                # at such a clearance the first tick labels of the two axes, a few units
                # apart at the corner of the frame, are too close as well; the place named
                # is where the widened boxes meet
                close = only(of_kind(layout_findings(fig; clearance = gap + 1), :text))
                @test close.message == "\"0.0\" overlaps \"0.0\""
                @test close.box[3] > close.box[1] && close.box[4] > close.box[2]
            end

            @testset "axis labels in line" begin
                # the far side of a label turned by a quarter; both labels end in the
                # same bracket, the tallest glyph, so the ink of both begins on one line
                # when their baselines do
                near_y(fig, string) = ink(fig, string)[1]
                # stacked panels whose tick labels differ in width
                fig = Figure(; size = canvas_size(; panels = 2))
                top_axis = Axis(fig[1, 1]; ylabel = "Amplitude [m]")
                bottom_axis =
                    Axis(fig[2, 1]; xlabel = "Time t [s]", ylabel = "Residual [m]")
                lines!(top_axis, 0:0.1:10, x -> 1.0e4 * sin(x))
                scatter!(bottom_axis, 1:10, x -> 0.1 * x)
                Makie.update_state_before_display!(fig)
                wide_before = near_y(fig, "Amplitude [m]")
                @test near_y(fig, "Residual [m]") - wide_before > 5
                frames = (frame(top_axis), frame(bottom_axis))
                @test align_labels!(fig) === fig
                @test isapprox(
                    near_y(fig, "Residual [m]"),
                    near_y(fig, "Amplitude [m]");
                    atol = 0.5,
                )
                # the label of the panel with the widest tick labels stays where it was,
                # and so do the frames
                @test isapprox(near_y(fig, "Amplitude [m]"), wide_before; atol = 0.5)
                @test (frame(top_axis), frame(bottom_axis)) == frames
                @test top_axis.yticklabelspace[] == bottom_axis.yticklabelspace[]
                # the x-axes stand on different edges: each is a group of one, left alone
                @test bottom_axis.xticklabelspace[] == Makie.automatic
                # a second call changes nothing
                space = top_axis.yticklabelspace[]
                align_labels!(fig)
                @test top_axis.yticklabelspace[] == space
                @test layout_findings(fig) == LayoutFinding[]

                # side by side, one panel with turned tick labels: the x labels in line
                fig = Figure(; size = canvas_size(; wide = true))
                a = Axis(
                    fig[1, 1];
                    xlabel = "Left x",
                    ylabel = "Left y",
                    xticklabelrotation = pi / 4,
                )
                b = Axis(fig[1, 2]; xlabel = "Right x", ylabel = "Right y")
                lines!(a, 1000:1000:10000, x -> x)
                lines!(b, 0:10, x -> x^2)
                Makie.update_state_before_display!(fig)
                near_x(string) = ink(fig, string)[4]
                @test near_x("Right x") - near_x("Left x") > 5
                align_labels!(fig)
                @test isapprox(near_x("Right x"), near_x("Left x"); atol = 0.5)
                # the y-axes stand on different edges and keep their own space
                @test a.yticklabelspace[] == Makie.automatic
                @test b.yticklabelspace[] == Makie.automatic

                # an axis whose tick labels are hidden is left out of its group
                fig = Figure(; size = canvas_size(; panels = 2))
                a = Axis(fig[1, 1]; ylabel = "Hidden ticks", yticklabelsvisible = false)
                b = Axis(fig[2, 1]; ylabel = "Shown ticks")
                align_labels!(fig)
                @test a.yticklabelspace[] == Makie.automatic
                @test b.yticklabelspace[] == Makie.automatic

                # colour bars one above the other
                fig = Figure(; size = canvas_size(; panels = 2))
                a = Axis(fig[1, 1]; ylabel = "y [m]")
                b = Axis(fig[2, 1]; xlabel = "x [m]", ylabel = "y [m]")
                first_map = heatmap!(a, 1:10, 1:10, [i + j for i in 1:10, j in 1:10])
                second_map =
                    heatmap!(b, 1:10, 1:10, [1.0e-4 * (i - j) for i in 1:10, j in 1:10])
                Colorbar(fig[1, 2], first_map; label = "Field A [T]")
                Colorbar(fig[2, 2], second_map; label = "Field B [T]")
                Makie.update_state_before_display!(fig)
                @test ink(fig, "Field B [T]")[1] - ink(fig, "Field A [T]")[1] > 5
                align_labels!(fig)
                @test isapprox(
                    ink(fig, "Field A [T]")[1],
                    ink(fig, "Field B [T]")[1];
                    atol = 0.5,
                )
            end

            @testset "ink: strokes, turned strings, what is not measured" begin
                # the rules of a fraction and of a root are ink of their string
                for string in (L"\frac{1}{100}", L"\sqrt{x}", "Ab\nA")
                    fig = lone_text(string, 0.0, 100)
                    computed = only(FS.drawn_texts(fig)).box
                    @test maximum(abs.(computed .- drawn_ink(fig))) <= 1.0
                end
                # in a label as well, and so in tick labels, axis labels and titles, whose
                # scenes hold their glyphs and strokes in their own units. The bar of 1/1
                # is wider than its digits
                for string in (L"\frac{1}{1}", L"\sqrt{x}")
                    fig = Figure(; size = (400, 300), backgroundcolor = :white)
                    Label(fig[1, 1], string; fontsize = 100)
                    computed = only(FS.drawn_texts(fig)).box
                    @test maximum(abs.(computed .- drawn_ink(fig))) <= 1.0
                end
                # a stroke belongs to the string it was drawn for, also where another
                # string of the plot lies nearer to it, as the next line above an overline
                function boxes(positions, strings)
                    fig = Figure(; size = (400, 300))
                    ax = Axis(fig[1, 1]; limits = (0, 400, 0, 300))
                    hidedecorations!(ax)
                    text!(ax, positions; text = strings, fontsize = 30)
                    return [text.box for text in FS.drawn_texts(fig)]
                end
                lines_of_text = [Point2f(100, 100), Point2f(100, 130)]
                formulas = [L"\overline{x}", L"y"]
                together = boxes(lines_of_text, formulas)
                for k in 1:2
                    alone = only(boxes(lines_of_text[k:k], formulas[k:k]))
                    @test all(isapprox.(together[k], alone; atol = 0.01))
                end
                # a string at 45°: its ink is a rectangle turned with it, of about half
                # the area of the box around it, and the box is that of the rectangle
                fig = lone_text("Sample 10000", pi / 4, 40)
                text = only(FS.drawn_texts(fig))
                @test text.angle ≈ pi / 4 atol = 1.0e-6
                area(b) = (b[3] - b[1]) * (b[4] - b[2])
                @test area(text.ink) < 0.4 * area(text.box)
                @test collect(FS.hull(text.ink, text.angle)) ≈ collect(text.box)
                # length and height of the rectangle: twelve characters of 40 units, about
                # half the size each, and one line from the descender of the p to the top
                # of the capital, 0.19 + 0.68 of the size
                @test 200 < text.ink[3] - text.ink[1] < 280
                @test 33 < text.ink[4] - text.ink[2] < 38
                # the size of a string is that of its largest glyph: a size given to rich
                # text counts, an exponent does not lower it
                fig = lone_text(rich("Slope 3.98"; fontsize = 12), 0.0, 60)
                @test FS.lettering_sizes(fig) == [12.0]
                @test only(FS.drawn_texts(fig)).fontsize == 12.0
                @test FS.lettering_sizes(lone_text(L"10^{-3}", 0.0, 60)) == [60.0]
                # a scale held once for all glyphs is one value, not an entry per glyph
                @test FS.per_glyph(Vec2f(10, 20), 3) == Vec2f(10, 20)
                @test FS.per_glyph((; sv = Vec2f(10, 20)), 1) == Vec2f(10, 20)
                @test FS.per_glyph([Vec2f(1, 2), Vec2f(3, 4)], 2) == Vec2f(3, 4)
                # not drawn, not measured: a hidden block with all it holds
                fig = Figure(; size = (600, 450))
                shown = Axis(fig[1, 1]; xlabel = "Shown")
                hidden = Axis(fig[1, 2]; xlabel = "Not shown", xlabelsize = 40)
                text!(hidden, 0.5, 0.5; text = "Hidden", fontsize = 50)
                Makie.hide!(hidden)
                Makie.update_state_before_display!(fig)
                strings = [t.string for t in FS.drawn_texts(fig)]
                @test "Shown" in strings
                @test !("Hidden" in strings) && !("Not shown" in strings)
                @test sort(unique(FS.lettering_sizes(fig))) == [22.0, 26.0]
                # the scene that holds a plot decides: CairoMakie draws a visible scene
                # below a hidden one, as the pixels show
                fig = lone_text("Annotation", 0.0, 60)
                ax = only(block for block in fig.content if block isa Axis)
                ax.blockscene.visible[] = false
                @test ax.scene.visible[]
                computed = only(FS.drawn_texts(fig)).box
                @test maximum(abs.(computed .- drawn_ink(fig))) <= 1.0
                Makie.hide!(ax)
                @test isempty(FS.drawn_texts(fig))
                # no ink: a string of size 0, a string drawn fully transparent or with an
                # alpha of 0; an outline around a transparent face is ink
                fig = Figure(; size = (600, 450))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                hidedecorations!(ax)
                text!(ax, 2, 0.5; text = "Of no size, outside the frame", fontsize = 0)
                text!(ax, 0.5, 0.5; text = "Transparent", color = (:black, 0.0))
                text!(ax, 0.5, 0.2; text = "No face", alpha = 0)
                text!(
                    ax,
                    0.5,
                    0.8;
                    text = "Outline",
                    color = :transparent,
                    strokecolor = :black,
                    strokewidth = 1,
                )
                Makie.update_state_before_display!(fig)
                @test [t.string for t in FS.drawn_texts(fig)] == ["Outline"]
                @test FS.lettering_sizes(fig) == [21.0]
                @test layout_findings(fig) == LayoutFinding[]
                # a glyph counts by its own colour: a part of rich text drawn transparent
                # to hold a place leaves no ink, as the pixels show
                phantom = rich("Seen", rich(" and not seen"; color = :transparent))
                fig = lone_text(phantom, 0.0, 40)
                computed = only(FS.drawn_texts(fig)).box
                @test maximum(abs.(computed .- drawn_ink(fig))) <= 1.0
                @test computed[3] - computed[1] < 110
                small = rich("Seen", rich(" not seen"; color = :transparent, fontsize = 9))
                @test FS.lettering_sizes(lone_text(small, 0.0, 40)) == [40.0]
                # nor does a string in a transparent colour of its own beside one that is
                # drawn; the outline of the plot, which the colour does not reach, is ink
                fig = Figure(; size = (600, 450))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                hidedecorations!(ax)
                hidespines!(ax)
                pair = text!(
                    ax,
                    [Point2f(0.1, 0.7), Point2f(0.5, 0.3)];
                    text = ["Seen", "Not seen"],
                    fontsize = [40, 9],
                    color = [Makie.RGBAf(0, 0, 0, 1), Makie.RGBAf(0, 0, 0, 0)],
                )
                Makie.update_state_before_display!(fig)
                @test only(FS.drawn_texts(fig)).string == "Seen"
                @test maximum(abs.(only(FS.drawn_texts(fig)).box .- drawn_ink(fig))) <= 1.0
                @test FS.lettering(pair) == [40.0]
                @test isequal(FS.string_sizes(pair), [40.0, NaN])
                pair.strokewidth = 1
                pair.strokecolor = :black
                Makie.update_state_before_display!(fig)
                @test [t.string for t in FS.drawn_texts(fig)] == ["Seen", "Not seen"]
                @test FS.lettering(pair) == [40.0, 9.0]
                pair.strokecolor = (:black, 0.0)
                Makie.update_state_before_display!(fig)
                @test [t.string for t in FS.drawn_texts(fig)] == ["Seen"]
                # an outline given per string counts for its string alone, in width and
                # in colour, as the pixels show
                outlines(; stroke...) = begin
                    fig = Figure(; size = (600, 450))
                    ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                    hidedecorations!(ax)
                    hidespines!(ax)
                    text!(
                        ax,
                        [Point2f(0.1, 0.7), Point2f(0.5, 0.3)];
                        text = ["Seen", "Not seen"],
                        fontsize = [40, 9],
                        color = [Makie.RGBAf(0, 0, 0, 1), Makie.RGBAf(0, 0, 0, 0)],
                        stroke...,
                    )
                    Makie.update_state_before_display!(fig)
                    fig
                end
                fig = outlines(; strokewidth = [1, 0], strokecolor = :black)
                @test only(FS.drawn_texts(fig)).string == "Seen"
                @test maximum(abs.(only(FS.drawn_texts(fig)).box .- drawn_ink(fig))) <= 1.5
                fig = outlines(; strokewidth = [0, 1], strokecolor = :black)
                @test [t.string for t in FS.drawn_texts(fig)] == ["Seen", "Not seen"]
                fig = outlines(;
                    strokewidth = 1,
                    strokecolor = [Makie.RGBAf(0, 0, 0, 1), Makie.RGBAf(0, 0, 0, 0)],
                )
                @test only(FS.drawn_texts(fig)).string == "Seen"
                @test maximum(abs.(only(FS.drawn_texts(fig)).box .- drawn_ink(fig))) <= 1.5
                # rich text is drawn without an outline whatever stroke its plot holds, as
                # the pixels show: a part set transparent to hold a place leaves no ink
                # there either, and a string transparent as a whole leaves none
                blank(fig) = all(Makie.colorbuffer(fig; px_per_unit = 1)) do c
                    return Float64(Makie.Colors.red(c)) +
                           Float64(Makie.Colors.green(c)) +
                           Float64(Makie.Colors.blue(c)) >= 1.5
                end
                stroked(string; attributes...) = begin
                    fig = Figure(; size = (600, 450))
                    ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                    hidedecorations!(ax)
                    hidespines!(ax)
                    text!(
                        ax,
                        0.5,
                        0.5;
                        text = string,
                        fontsize = 40,
                        align = (:center, :center),
                        strokewidth = 2,
                        strokecolor = :black,
                        attributes...,
                    )
                    Makie.update_state_before_display!(fig)
                    fig
                end
                fig = stroked(phantom; color = :black)
                computed = only(FS.drawn_texts(fig)).box
                @test maximum(abs.(computed .- drawn_ink(fig))) <= 1.0
                @test computed[3] - computed[1] < 110
                for attributes in ((; color = :transparent), (; color = :black, alpha = 0))
                    fig = stroked(rich("Not seen"); attributes...)
                    @test blank(fig)
                    @test isempty(FS.drawn_texts(fig))
                    @test isempty(FS.lettering_sizes(fig))
                end
                # the same plot draws the outline of a plain string
                fig = stroked("Outline"; color = :transparent)
                @test !blank(fig)
                @test only(FS.drawn_texts(fig)).string == "Outline"
                @test maximum(abs.(only(FS.drawn_texts(fig)).box .- drawn_ink(fig))) <= 2.0
                # the bar of a fraction takes the colour of its string and has no
                # outline: where the glyphs are outlined in a colour of their own, it
                # is not drawn
                fig = stroked(L"\frac{a}{b}"; color = :transparent, strokewidth = 1)
                @test maximum(abs.(only(FS.drawn_texts(fig)).box .- drawn_ink(fig))) <= 1.5
                fig = stroked(L"\frac{a}{b}"; color = :black, alpha = 0, strokewidth = 1)
                @test maximum(abs.(only(FS.drawn_texts(fig)).box .- drawn_ink(fig))) <= 1.5
                # nor is the bar of a string drawn transparent ink of the string beside it
                fig = Figure(; size = (600, 450))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                hidedecorations!(ax)
                hidespines!(ax)
                text!(
                    ax,
                    [Point2f(0.2, 0.5), Point2f(0.7, 0.5)];
                    text = [L"A", L"\frac{a}{b}"],
                    fontsize = 40,
                    color = [Makie.RGBAf(0, 0, 0, 1), Makie.RGBAf(0, 0, 0, 0)],
                )
                Makie.update_state_before_display!(fig)
                @test only(FS.drawn_texts(fig)).string == "\$A\$"
                @test maximum(abs.(only(FS.drawn_texts(fig)).box .- drawn_ink(fig))) <= 1.0
                # not measurable, left out: text of a three-dimensional scene, text turned
                # out of the plane of the canvas, text that follows the transformation of
                # the data
                fig = Figure(; size = (600, 450))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                hidedecorations!(ax)
                scene = LScene(fig[1, 2]; show_axis = false)
                text!(scene, Point3f(0); text = "In a volume")
                text!(
                    ax,
                    0.5,
                    0.5;
                    text = "Tilted",
                    rotation = Makie.qrotation(Vec3f(1, 0, 0), 0.5),
                )
                text!(ax, 0.5, 0.2; text = "With the data", transform_marker = true)
                text!(ax, 0.5, 0.8; text = "Measured")
                Makie.update_state_before_display!(fig)
                @test [t.string for t in FS.drawn_texts(fig)] == ["Measured"]
                # where a string lies may be beyond measuring; its size is not: the four
                # strings of this figure are lettering of 21 units
                @test FS.lettering_sizes(fig) == fill(21.0, 4)
            end

            @testset "turned text is judged by its own rectangle" begin
                # twelve tick labels at 45° on 900 units: the boxes around neighbours
                # overlap by tens of units, the labels are clear of each other
                fig = Figure(; size = (900, 600))
                Axis(
                    fig[1, 1];
                    xticks = (1:12, ["Sample $(i)0000" for i in 1:12]),
                    xticklabelrotation = pi / 4,
                    limits = (0, 13, 0, 1),
                )
                Makie.update_state_before_display!(fig)
                labels = [t for t in FS.drawn_texts(fig) if startswith(t.string, "Sample")]
                @test length(labels) == 12
                @test FS.overlaps(labels[1].box, labels[2].box)
                @test isempty(of_kind(layout_findings(fig), :text))
                # three times as many do run into each other
                crowded = Figure(; size = (900, 600))
                Axis(
                    crowded[1, 1];
                    xticks = (1:36, ["Sample $(i)0000" for i in 1:36]),
                    xticklabelrotation = pi / 4,
                    limits = (0, 37, 0, 1),
                )
                @test count(==(:text), kinds(layout_findings(crowded))) >= 30
                # a note set along a sloped line, a few units off it: the box around the
                # note is crossed by the line, the note is not
                fig = Figure(; size = (600, 600))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1), aspect = 1)
                hidedecorations!(ax)
                lines!(ax, [0, 1], [0, 1])
                text!(
                    ax,
                    0.5,
                    0.5;
                    text = "Along the line",
                    rotation = pi / 4,
                    align = (:center, :bottom),
                    offset = (-8, 8),
                )
                @test layout_findings(fig) == LayoutFinding[]
                note = only(FS.drawn_texts(fig))
                middle = ((note.box[1] + note.box[3]) / 2, (note.box[2] + note.box[4]) / 2)
                f = frame(ax)
                # the diagonal of the frame runs through the box of the note
                @test abs((middle[1] - f[1]) - (middle[2] - f[2])) <
                      (note.box[3] - note.box[1]) / 2
                # asked to keep 30 units, it is too close
                @test kinds(layout_findings(fig; clearance = 30)) == [:data]
            end

            @testset "data: what counts, what is merged, what is cut apart" begin
                # a stroke width per marker is read per marker
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1])
                scatter!(ax, 1:3, 1:3; strokewidth = [0, 3, 6])
                @test layout_findings(fig) == LayoutFinding[]
                # two scatter plots with two cut markers each: four markers, one finding
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                scatter!(ax, [0, 1], [0, 1])
                scatter!(ax, [0, 1], [1, 0])
                @test [f.message for f in layout_findings(fig)] == ["4 markers of axis 1 are cut by its frame"]
                # three lines under one note are one finding
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                foreach(_ -> lines!(ax, [0, 1], [0.5, 0.5]), 1:3)
                text!(ax, 0.5, 0.5; text = "On three lines", align = (:center, :center))
                @test [f.message for f in layout_findings(fig)] == ["annotation \"On three lines\" lies on a line of axis 1"]
                # an inset is a frame of its own: its line, cut at its frame, does not
                # reach a note of the main axis at the same height, and does reach its own
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1]; limits = (0, 10, 0, 10))
                inset = Axis(
                    fig[1, 1];
                    width = Relative(0.3),
                    height = Relative(0.3),
                    halign = 0.95,
                    valign = 0.05,
                    limits = (4.9, 5.1, 4.9, 5.1),
                )
                hidedecorations!(inset)
                lines!(inset, [0, 10], [5, 5])
                Makie.update_state_before_display!(fig)
                level = (frame(inset)[2] + frame(inset)[4]) / 2
                y = (level - frame(ax)[2]) / (frame(ax)[4] - frame(ax)[2]) * 10
                text!(ax, 0.5, y; text = "Far from the inset", align = (:left, :center))
                @test layout_findings(fig) == LayoutFinding[]
                text!(inset, 5.0, 5.0; text = "In it", align = (:center, :center))
                @test [f.message for f in layout_findings(fig)] == ["annotation \"In it\" lies on a line of axis 2"]
                # a gap in a line is no line: line segments in pairs, a line with a NaN
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                linesegments!(ax, [0, 0.3, 0.7, 1], [0.5, 0.5, 0.5, 0.5])
                lines!(ax, [0, 0.3, NaN, 0.7, 1], [0.5, 0.5, NaN, 0.5, 0.5])
                text!(ax, 0.5, 0.5; text = "In the gap", align = (:center, :center))
                @test layout_findings(fig) == LayoutFinding[]
                lines!(ax, [0.3, 0.7], [0.5, 0.5])
                @test kinds(layout_findings(fig)) == [:data]
                # markers of unequal size: the large one reaches the note, the small one,
                # at the same distance on the other side, does not
                fig = Figure(; size = canvas_size(; column = true))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                hidedecorations!(ax)
                text!(ax, 0.5, 0.5; text = "Between", align = (:center, :center))
                Makie.update_state_before_display!(fig)
                note = ink(fig, "Between")
                unit = (frame(ax)[3] - frame(ax)[1])
                reach = 25 / unit
                left = (note[1] - frame(ax)[1]) / unit - reach
                right = (note[3] - frame(ax)[1]) / unit + reach
                scatter!(ax, [left, right], [0.5, 0.5]; markersize = [10, 80])
                @test [f.message for f in layout_findings(fig)] == ["annotation \"Between\" lies on 1 marker of axis 1"]
                # what is not drawn or not cut: a line of full transparency, and the
                # whisker of an error bar, 12 units wide and 3 high, 3 units below the frame
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                lines!(ax, [0, 1], [0.5, 0.5]; color = (:black, 0))
                text!(ax, 0.5, 0.5; text = "Over nothing", align = (:center, :center))
                Makie.update_state_before_display!(fig)
                height = frame(ax)[4] - frame(ax)[2]
                errorbars!(ax, [0.5], [0.9], [0.1 - 3 / height]; whiskerwidth = 12)
                @test layout_findings(fig) == LayoutFinding[]
                # the same whisker one unit below the frame is cut by half a unit of its
                # stroke: 1.5 + 0.75 - 1 = 1.25 > 0.5
                errorbars!(ax, [0.3], [0.9], [0.1 - 1 / height]; whiskerwidth = 12)
                @test kinds(layout_findings(fig)) == [:marker]
            end

            @testset "legends that do not count, line widths that are not finite" begin
                # a legend on a line counts; hidden, it does not
                on_line() = begin
                    fig = Figure(; size = (600, 400))
                    ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                    lines!(ax, [0, 1], [0.9, 0.9]; label = "Series")
                    (fig, axislegend(ax; position = :rt))
                end
                fig, legend = on_line()
                @test [f.message for f in layout_findings(fig)] == ["legend lies on a line of axis 1"]
                Makie.hide!(legend)
                @test layout_findings(fig) == LayoutFinding[]
                fig, legend = on_line()
                legend.blockscene.visible[] = false
                @test layout_findings(fig) == LayoutFinding[]
                # a legend beside the axis, flush with its right spine, reaches a fifth
                # of a unit into the frame by the rounding of the layout: a line that
                # ends at the spine is not under it
                fig = Figure(; size = (700, 400))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                lines!(ax, [0, 1], [0.5, 0.5]; label = "Series")
                legend = Legend(
                    fig[1, 2],
                    ax;
                    orientation = :vertical,
                    margin = (0, 0, 0, 0),
                    padding = (0, 0, 0, 0),
                    halign = :left,
                )
                colgap!(fig.layout, 0)
                Makie.update_state_before_display!(fig)
                inside = frame(ax)[3] - legend.layoutobservables.computedbbox[].origin[1]
                @test 0 <= inside <= FS.LAYOUT_TOLERANCE
                @test !(:data in kinds(layout_findings(fig)))
                # a line whose width is NaN at its gap is drawn, and found under a note
                fig = Figure(; size = (600, 400))
                ax = Axis(fig[1, 1]; limits = (0, 3, -1, 1))
                lines!(
                    ax,
                    [0, 1, NaN, 2, 3],
                    [0, 0, NaN, 0, 0];
                    linewidth = [2, 2, NaN, 2, 2],
                )
                text!(ax, 0.5, 0; text = "On the line", align = (:center, :center))
                @test [f.message for f in layout_findings(fig)] == ["annotation \"On the line\" lies on a line of axis 1"]
                # a note on a line of an axis and on one of its twin: a finding per axis
                fig = Figure(; size = (600, 400))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                twin = Axis(fig[1, 1]; limits = (0, 1, 0, 10), yaxisposition = :right)
                hidexdecorations!(twin)
                lines!(ax, [0, 1], [0.5, 0.5])
                lines!(twin, [0, 1], [5, 5])
                text!(ax, 0.5, 0.5; text = "On both", align = (:center, :center))
                @test [f.message for f in layout_findings(fig)] == [
                    "annotation \"On both\" lies on a line of axis 1",
                    "annotation \"On both\" lies on a line of axis 2",
                ]
            end

            @testset "markers: hollow, on the limit, beyond it, against turned strings" begin
                # markers drawn hollow are drawn: a transparent face inside a stroke.
                # The third lies on the right limit and is cut in half, the second under
                # the note
                rings(; keywords...) = begin
                    fig = Figure(; size = (600, 300))
                    ax = Axis(fig[1, 1]; limits = (0, 6, 0, 3))
                    scatter!(ax, [1, 3, 6], [1.5, 1.5, 1.5]; markersize = 40, keywords...)
                    text!(ax, 3, 1.5; text = "Note", align = (:center, :center))
                    [f.message for f in layout_findings(fig)]
                end
                both = [
                    "1 marker of axis 1 is cut by its frame",
                    "annotation \"Note\" lies on 1 marker of axis 1",
                ]
                @test rings(; color = :black) == both
                @test rings(;
                    color = :transparent,
                    strokecolor = :black,
                    strokewidth = 2,
                ) == both
                @test rings(; color = :black, alpha = 0, strokecolor = :black) == both
                # neither face nor outline: nothing is drawn
                @test rings(; color = :transparent, strokewidth = 0) == String[]
                @test rings(; color = :transparent, strokecolor = (:black, 0.0)) == String[]
                # the centre of a marker on the limit is inside the frame although the
                # projection may put it a hair outside; one unit outside it is not
                frame_box = (0.0, 0.0, 100.0, 100.0)
                ten = _ -> (10.0, 10.0)
                cut_at(x, y) = first(
                    FS.markers_on_covers!(Int[], [(x, y)], ten, frame_box, FS.Cover[], 0.0),
                )
                @test cut_at(100.00001, 50.0) == 1
                @test cut_at(50.0, -0.00001) == 1
                @test cut_at(101.0, 50.0) == 0
                @test cut_at(50.0, 50.0) == 0
                # a marker of no extent is not drawn
                @test first(
                    FS.markers_on_covers!(
                        Int[],
                        [(100.0, 50.0)],
                        _ -> (0.0, 0.0),
                        frame_box,
                        FS.Cover[],
                        0.0,
                    ),
                ) == 0
                # against a note a marker counts by what the frame leaves of it: centred
                # 1 unit outside the frame, 9 units of it are drawn under a note that
                # begins 2 units inside; centred 9.8 units outside, a sliver of 0.2 is not
                note = FS.Cover[(
                    (2.0, 40.0, 60.0, 60.0),
                    (2.0, 40.0, 60.0, 60.0),
                    0.0,
                    "note",
                )]
                on(points, reaches, covers) = begin
                    counts = zeros(Int, length(covers))
                    FS.markers_on_covers!(counts, points, reaches, frame_box, covers, 0.0)
                    only(counts)
                end
                @test on([(-1.0, 50.0)], ten, note) == 1
                @test on([(-9.8, 50.0)], ten, note) == 0
                # a turned string. In its own frame, turned by 45°, its rectangle begins
                # 11 units above the origin: the corner of a square marker of half side
                # 10 at the origin reaches 10√2 = 14.1 and is on it; a marker of half
                # side 7, reaching 9.9, is not
                turned_note(ink, angle) =
                    FS.Cover[(FS.hull(ink, angle), ink, angle, "note")]
                wide_frame = (-1000.0, -1000.0, 1000.0, 1000.0)
                on_wide(points, reaches, covers) = begin
                    counts = zeros(Int, length(covers))
                    FS.markers_on_covers!(counts, points, reaches, wide_frame, covers, 0.0)
                    only(counts)
                end
                slanted = turned_note((-20.0, 11.0, 20.0, 20.0), pi / 4)
                @test on_wide([(0.0, 0.0)], ten, slanted) == 1
                @test on_wide([(0.0, 0.0)], _ -> (7.0, 7.0), slanted) == 0
                # a flat marker, 40 × 2, 19 units off a string at 0.05 rad is clear of
                # it (its box in the frame of the string is 2 + 40 sin 0.05 = 4 high);
                # 2 units off, it is on it
                flat_marker = _ -> (20.0, 1.0)
                slightly = turned_note((0.0, -1.0, 600.0, 1.0), 0.05)
                @test on_wide([FS.turned((100.0, 20.0), 0.05)], flat_marker, slightly) == 0
                @test on_wide([FS.turned((100.0, 2.0), 0.05)], flat_marker, slightly) == 1
                # a path that is not centred on its point counts on its farther side: a
                # bar from the point to one size to the right, 0.4 sizes high
                bar = Makie.BezierPath([
                    Makie.MoveTo(Point2f(0, -0.2)),
                    Makie.LineTo(Point2f(1, -0.2)),
                    Makie.LineTo(Point2f(1, 0.2)),
                    Makie.LineTo(Point2f(0, 0.2)),
                    Makie.ClosePath(),
                ])
                fig = Figure(; size = (600, 300))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                plot = scatter!(
                    ax,
                    [0.5],
                    [0.5];
                    marker = bar,
                    markersize = 100,
                    strokewidth = 0,
                )
                @test collect(FS.marker_reaches(plot)(1)) ≈ [100.0, 20.0] atol = 1.0e-4
                # sizes given per marker and empty: Makie draws no marker, and none counts
                # (below); a marker thinner than the tolerance, uncut by the frame, counts
                # on a note whatever the rounding of its edges; cut by the frame and
                # centred inside it, it counts within the clearance asked
                room = (50.0, 50.0, 500.0, 400.0)
                thin = _ -> (0.2, 10.0)
                under = FS.Cover[(
                    (290.0, 190.0, 310.0, 210.0),
                    (290.0, 190.0, 310.0, 210.0),
                    0.0,
                    "note",
                )]
                @test all(50.0:0.7:480.0) do x
                    counts = [0]
                    place = (x - 10, 190.0, x + 10, 210.0)
                    FS.markers_on_covers!(
                        counts,
                        [(x, 200.0)],
                        thin,
                        room,
                        FS.Cover[(place, place, 0.0, "note")],
                        0.0,
                    )
                    counts == [1]
                end
                counts = [0]
                FS.markers_on_covers!(counts, [(300.0, 200.0)], thin, room, under, 0.0)
                @test counts == [1]
                beside = FS.Cover[(
                    (52.0, 190.0, 80.0, 210.0),
                    (52.0, 190.0, 80.0, 210.0),
                    0.0,
                    "note",
                )]
                counts = [0]
                FS.markers_on_covers!(
                    counts,
                    [(50.1, 200.0)],
                    _ -> (0.3, 10.0),
                    room,
                    beside,
                    4.0,
                )
                @test counts == [1]
                # a marker without face and without outline is not drawn: of two markers
                # with an alpha of 0, the one with a stroke of 0; a stroke of a fully
                # transparent colour adds nothing to the reach
                fig = Figure(; size = (600, 300))
                ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
                faint = scatter!(
                    ax,
                    [0.5, 0.9],
                    [0.5, 0.9];
                    alpha = 0,
                    strokewidth = [0.0, 2.0],
                    strokecolor = :black,
                    marker = :circle,
                    markersize = 40,
                )
                @test FS.marker_reaches(faint)(1) == (0.0, 0.0)
                @test collect(FS.marker_reaches(faint)(2)) ≈ fill(0.5 * 0.705 * 40 + 1, 2) atol =
                    1.0e-3
                bare = scatter!(
                    ax,
                    [0.2],
                    [0.2];
                    color = :black,
                    strokecolor = :transparent,
                    strokewidth = 4,
                    marker = :circle,
                    markersize = 40,
                )
                @test collect(FS.marker_reaches(bare)(1)) ≈ fill(0.5 * 0.705 * 40, 2) atol =
                    1.0e-3
                text!(ax, 0.5, 0.5; text = "On nothing", align = (:center, :center))
                @test layout_findings(fig) == LayoutFinding[]
                fig = Figure(; size = (600, 300))
                ax = Axis(fig[1, 1]; limits = (0, 6, 0, 3))
                hidedecorations!(ax)
                hidespines!(ax)
                scatter!(
                    ax,
                    [1, 3, 6],
                    [1.5, 1.5, 1.5];
                    markersize = Float64[],
                    color = :black,
                )
                Makie.update_state_before_display!(fig)
                @test all(
                    c -> Makie.Colors.red(c) > 0.5,
                    Makie.colorbuffer(fig; px_per_unit = 1),
                )
                text!(ax, 3, 1.5; text = "Note", align = (:center, :center))
                @test layout_findings(fig) == LayoutFinding[]
                # a marker given by name is held as a path: the circle spans 0.705 of
                # its size
                plot = scatter!(
                    ax,
                    [0.5],
                    [0.5];
                    marker = :circle,
                    markersize = 40,
                    strokewidth = 2,
                )
                @test collect(FS.marker_reaches(plot)(1)) ≈
                      [0.5 * 0.705 * 40 + 1, 0.5 * 0.705 * 40 + 1] atol = 1.0e-3
            end

            @testset "positions on the canvas" begin
                # the place of a point of a linear axis follows from limits and frame
                expected(ax, x, y) = begin
                    limits, f = ax.finallimits[], frame(ax)
                    (
                        f[1] + (x - limits.origin[1]) / limits.widths[1] * (f[3] - f[1]),
                        f[2] + (y - limits.origin[2]) / limits.widths[2] * (f[4] - f[2]),
                    )
                end
                worst(ax, plot, xs, ys) = begin
                    positions = FS.canvas_positions(plot, ax.scene)
                    maximum(eachindex(xs)) do k
                        maximum(abs.(positions[k] .- expected(ax, xs[k], ys[k])))
                    end
                end
                # data far from the origin, and a view far into the data: 50 of 10⁶
                # points, held in Float64 and in Float32
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1])
                xs = 1.0e9 .+ collect(0.0:10)
                plot = lines!(ax, xs, collect(0.0:10))
                Makie.update_state_before_display!(fig)
                @test worst(ax, plot, xs, collect(0.0:10)) < 1.0e-3
                for T in (Float64, Float32)
                    fig = Figure(; size = canvas_size())
                    ax = Axis(fig[1, 1]; limits = (500_000, 500_050, -1, 1))
                    xs = T.(1:1_000_000)
                    ys = T.(sin.(0.3 .* (1:1_000_000)))
                    plot = lines!(ax, xs, ys)
                    Makie.update_state_before_display!(fig)
                    positions = FS.canvas_positions(plot, ax.scene)
                    off = maximum(500_000:500_050) do k
                        place = expected(ax, Float64(xs[k]), Float64(ys[k]))
                        maximum(abs.(positions[k] .- place))
                    end
                    @test off < 1.0e-3
                end
                # one point, one x for all points, no finite point, no point at all
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1])
                plot = scatter!(ax, [2.0], [5.0])
                Makie.update_state_before_display!(fig)
                @test worst(ax, plot, [2.0], [5.0]) < 1.0e-3
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1])
                plot = lines!(ax, fill(3.0, 5), collect(1.0:5))
                Makie.update_state_before_display!(fig)
                @test worst(ax, plot, fill(3.0, 5), collect(1.0:5)) < 1.0e-3
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1])
                empty_plot = lines!(ax, Float64[], Float64[])
                nan_plot = lines!(ax, [NaN, NaN], [NaN, NaN])
                @test isempty(FS.canvas_positions(empty_plot, ax.scene))
                @test all(p -> all(isnan, p), FS.canvas_positions(nan_plot, ax.scene))
                @test layout_findings(fig) == LayoutFinding[]
                # a depth that is not finite: that point has no place, the others keep
                # theirs, whichever comes first
                for points in (
                    [Point3f(0, 0, NaN), Point3f(1, 1, 0), Point3f(2, 2, 0)],
                    [Point3f(1, 1, 0), Point3f(0, 0, NaN), Point3f(2, 2, 0)],
                )
                    fig = Figure(; size = canvas_size())
                    ax = Axis(fig[1, 1]; limits = (-1, 3, -1, 3))
                    plot = scatter!(ax, points)
                    Makie.update_state_before_display!(fig)
                    positions = FS.canvas_positions(plot, ax.scene)
                    for (k, point) in enumerate(points)
                        if isnan(point[3])
                            @test all(isnan, positions[k])
                        else
                            @test maximum(
                                abs.(positions[k] .- expected(ax, point[1], point[2])),
                            ) < 1.0e-3
                        end
                    end
                end
            end

            @testset "labels in line: sides, colour bars, what is left alone" begin
                # y-axes on the right, x-axes at the top
                fig = Figure(; size = canvas_size(; panels = 2))
                a = Axis(fig[1, 1]; ylabel = "Amplitude [m]", yaxisposition = :right)
                b = Axis(fig[2, 1]; ylabel = "Residual [m]", yaxisposition = :right)
                lines!(a, 0:10, x -> 1.0e4 * x)
                lines!(b, 0:10, x -> 0.1 * x)
                Makie.update_state_before_display!(fig)
                @test abs(ink(fig, "Amplitude [m]")[1] - ink(fig, "Residual [m]")[1]) > 5
                align_labels!(fig)
                @test isapprox(
                    ink(fig, "Amplitude [m]")[1],
                    ink(fig, "Residual [m]")[1];
                    atol = 0.5,
                )
                fig = Figure(; size = canvas_size(; wide = true))
                a = Axis(
                    fig[1, 1];
                    xlabel = "Left x [m]",
                    xaxisposition = :top,
                    xticklabelrotation = pi / 4,
                )
                b = Axis(fig[1, 2]; xlabel = "Right x [m]", xaxisposition = :top)
                lines!(a, 1000:1000:10000, x -> x)
                lines!(b, 0:10, x -> x)
                Makie.update_state_before_display!(fig)
                @test abs(ink(fig, "Left x [m]")[2] - ink(fig, "Right x [m]")[2]) > 5
                align_labels!(fig)
                @test isapprox(
                    ink(fig, "Left x [m]")[2],
                    ink(fig, "Right x [m]")[2];
                    atol = 0.5,
                )

                # colour bars below two panels, their ticks below them
                fig = Figure(; size = canvas_size(; wide = true))
                a = Axis(fig[1, 1])
                b = Axis(fig[1, 2])
                first_map = heatmap!(a, 1:10, 1:10, [i + j for i in 1:10, j in 1:10])
                second_map = heatmap!(b, 1:10, 1:10, [i - j for i in 1:10, j in 1:10])
                Colorbar(
                    fig[2, 1],
                    first_map;
                    vertical = false,
                    flipaxis = false,
                    label = "Field A [T]",
                )
                Colorbar(
                    fig[2, 2],
                    second_map;
                    vertical = false,
                    flipaxis = false,
                    label = "Field B [T]",
                    ticklabelrotation = pi / 4,
                )
                Makie.update_state_before_display!(fig)
                @test abs(ink(fig, "Field A [T]")[4] - ink(fig, "Field B [T]")[4]) > 3
                align_labels!(fig)
                @test isapprox(
                    ink(fig, "Field A [T]")[4],
                    ink(fig, "Field B [T]")[4];
                    atol = 0.5,
                )

                # a space given before is kept when it is the larger one
                fig = Figure(; size = canvas_size(; panels = 2))
                a = Axis(fig[1, 1]; ylabel = "Amplitude [m]", yticklabelspace = 120.0)
                b = Axis(fig[2, 1]; ylabel = "Residual [m]")
                align_labels!(fig)
                @test a.yticklabelspace[] == 120 && b.yticklabelspace[] == 120
                # left out: a hidden label, an empty label, an axis without ticks
                fig = Figure(; size = canvas_size(; panels = 3))
                a = Axis(fig[1, 1]; ylabel = "Hidden label", ylabelvisible = false)
                b = Axis(fig[2, 1])
                c = Axis(fig[3, 1]; ylabel = "The only one")
                align_labels!(fig)
                @test all(ax -> ax.yticklabelspace[] == Makie.automatic, (a, b, c))
                fig = Figure(; size = canvas_size(; panels = 2))
                a = Axis(fig[1, 1]; ylabel = "Without ticks", yticks = Float64[])
                b = Axis(fig[2, 1]; ylabel = "With ticks")
                align_labels!(fig)
                @test a.yticklabelspace[] == Makie.automatic
                @test b.yticklabelspace[] == Makie.automatic
                @test "Without ticks" in [t.string for t in FS.drawn_texts(fig)]
                # a group is a run of edges that follow each other within a unit: 100.0,
                # 100.9 and 101.8 are one group, in any order and from either side; an
                # edge two units further is another; a member that measures nothing is
                # left out before the groups are made and does not part the others
                member(edge, measure) = (; edge, measure, space = Ref{Any}(Makie.automatic))
                measure!(m) = (isfinite(m.measure) && (m.space[] = m.measure); m.measure)
                spaces(members) = begin
                    FS.common_space!(members, m -> m.edge, m -> m.space, measure!)
                    [m.space[] for m in members]
                end
                run = [member(100.0, 10.0), member(100.9, 20.0), member(101.8, 30.0)]
                @test spaces(run) == [30.0, 30.0, 30.0]
                @test spaces(reverse(run)) == [30.0, 30.0, 30.0]
                @test spaces([member(400 - m.edge, m.measure) for m in run]) == [30.0, 30.0, 30.0]
                apart = [
                    member(100.0, 10.0),
                    member(100.2, 20.0),
                    member(103.8, 5.0),
                    member(104.0, 30.0),
                ]
                @test spaces(apart) == [20.0, 20.0, 30.0, 30.0]
                @test spaces(apart[[3, 1, 4, 2]]) == [30.0, 20.0, 30.0, 20.0]
                @test spaces([member(100.0, 10.0), member(102.0, 20.0)]) ==
                      [Makie.automatic, Makie.automatic]
                @test spaces([
                    member(100.0, -Inf),
                    member(100.9, 20.0),
                    member(101.8, 30.0),
                ]) == [Makie.automatic, 30.0, 30.0]
                # a space held before that is no finite number does not enter
                held = [member(100.0, 10.0), member(100.0, 20.0)]
                held[1].space[] = NaN
                @test spaces(held) == [20.0, 20.0]
                @test spaces([member(100.0, 25.0)]) == [Makie.automatic]
                @test spaces(typeof(member(0.0, 0.0))[]) == []
                # an inset is no panel: flush with the left edge of its parent, it keeps
                # its label beside its own tick labels, and the parent, alone, its space
                fig = Figure(; size = canvas_size())
                parent_axis = Axis(fig[1, 1]; ylabel = "Main", limits = (0, 1, 0, 0.004))
                inset = Axis(
                    fig[1, 1];
                    width = Relative(0.35),
                    height = Relative(0.35),
                    halign = :left,
                    valign = :top,
                    ylabel = "In",
                    limits = (0, 1, 0, 1),
                )
                Makie.update_state_before_display!(fig)
                @test frame(parent_axis)[1] == frame(inset)[1]
                before = ink(fig, "In")
                align_labels!(fig)
                @test ink(fig, "In") == before
                @test inset.yticklabelspace[] == Makie.automatic
                @test parent_axis.yticklabelspace[] == Makie.automatic
                # two insets of one axis are panels to each other: their labels in line,
                # the axis around them left as it was
                fig = Figure(; size = canvas_size())
                around = Axis(fig[1, 1]; ylabel = "Around", limits = (0, 1, 0, 1))
                upper = Axis(
                    fig[1, 1];
                    width = Relative(0.4),
                    height = Relative(0.3),
                    halign = 0.8,
                    valign = 0.9,
                    ylabel = "Upper [m]",
                )
                lower = Axis(
                    fig[1, 1];
                    width = Relative(0.4),
                    height = Relative(0.3),
                    halign = 0.8,
                    valign = 0.2,
                    ylabel = "Lower [m]",
                )
                lines!(upper, 0:10, x -> 1.0e4 * x)
                lines!(lower, 0:10, x -> 0.1 * x)
                Makie.update_state_before_display!(fig)
                @test abs(ink(fig, "Upper [m]")[1] - ink(fig, "Lower [m]")[1]) > 5
                align_labels!(fig)
                @test ink(fig, "Upper [m]")[1] ≈ ink(fig, "Lower [m]")[1] atol = 0.5
                @test upper.yticklabelspace[] == lower.yticklabelspace[]
                @test around.yticklabelspace[] == Makie.automatic
                # the insets of an axis that carries no label on the side are insets all
                # the same: a panel outside whose edge is theirs is not of their group
                for label in ("", "Around")
                    fig = Figure(; size = canvas_size(; panels = 2))
                    around = Axis(fig[1, 1:2]; ylabel = label, limits = (0, 1, 0, 1))
                    Axis(fig[2, 1]; limits = (0, 1, 0, 1))
                    outside = Axis(
                        fig[2, 2];
                        ylabel = "Outside",
                        limits = (0, 1, -1, 1),
                        yticks = ([0], ["100000"]),
                    )
                    Makie.update_state_before_display!(fig)
                    a, b = frame(around), frame(outside)
                    boxes = (
                        Makie.BBox(b[1], b[1] + 220, a[4] - 170, a[4] - 30),
                        Makie.BBox(b[1], b[1] + 220, a[2] + 50, a[2] + 190),
                    )
                    single =
                        Axis(fig; bbox = boxes[1], ylabel = "In", limits = (0, 1, 0, 1))
                    Makie.update_state_before_display!(fig)
                    @test frame(single)[1] == frame(outside)[1]
                    before = (ink(fig, "In"), ink(fig, "Outside"))
                    align_labels!(fig)
                    @test (ink(fig, "In"), ink(fig, "Outside")) == before
                    @test single.yticklabelspace[] == Makie.automatic
                    @test outside.yticklabelspace[] == Makie.automatic
                    second = Axis(
                        fig;
                        bbox = boxes[2],
                        ylabel = "In too",
                        limits = (0, 1, 0, 1000),
                    )
                    Makie.update_state_before_display!(fig)
                    @test abs(ink(fig, "In")[1] - ink(fig, "In too")[1]) > 5
                    align_labels!(fig)
                    @test ink(fig, "In")[1] ≈ ink(fig, "In too")[1] atol = 0.5
                    @test single.yticklabelspace[] == second.yticklabelspace[]
                    @test single.yticklabelspace[] < 60
                    @test ink(fig, "Outside") == before[2]
                    @test outside.yticklabelspace[] == Makie.automatic
                end
                # nor are two axes over one frame on the same side, whose labels would
                # be set on one another; the panel below, then alone, is left as well
                fig = Figure(; size = canvas_size(; panels = 2))
                first_axis = Axis(fig[1, 1]; ylabel = "First", limits = (0, 1, 0, 1))
                second_axis = Axis(
                    fig[1, 1];
                    ylabel = "Second",
                    limits = (0, 1, 0, 50),
                    yticklabelspace = 150.0,
                )
                hidexdecorations!(second_axis)
                below = Axis(fig[2, 1]; ylabel = "Below", limits = (0, 1, 0, 1))
                Makie.update_state_before_display!(fig)
                apart = ink(fig, "First")[1] - ink(fig, "Second")[1]
                @test apart > 100
                align_labels!(fig)
                @test ink(fig, "First")[1] - ink(fig, "Second")[1] == apart
                @test first_axis.yticklabelspace[] == Makie.automatic
                @test second_axis.yticklabelspace[] == 150
                @test below.yticklabelspace[] == Makie.automatic
                # stacked panels with a twin on the right each: the left axes in line,
                # the twins in line
                fig = Figure(; size = canvas_size(; panels = 2))
                lefts = [Axis(fig[row, 1]; ylabel = "Left $row [m]") for row in 1:2]
                twins = [
                    Axis(fig[row, 1]; ylabel = "Right $row [m]", yaxisposition = :right) for row in 1:2
                ]
                foreach(hidexdecorations!, twins)
                lines!(lefts[1], 0:10, x -> 1.0e4 * x)
                lines!(lefts[2], 0:10, x -> 0.1 * x)
                lines!(twins[1], 0:10, x -> 0.1 * x)
                lines!(twins[2], 0:10, x -> 1.0e4 * x)
                align_labels!(fig)
                @test ink(fig, "Left 1 [m]")[1] ≈ ink(fig, "Left 2 [m]")[1] atol = 0.5
                @test ink(fig, "Right 1 [m]")[1] ≈ ink(fig, "Right 2 [m]")[1] atol = 0.5
                @test layout_findings(fig) == LayoutFinding[]
                # x-axes at the top without a label, under titles: the titles stand above
                # the tick labels and come into line with them, turned or not
                fig = Figure(; size = canvas_size(; wide = true))
                upright = Axis(fig[1, 1]; title = "First", xaxisposition = :top)
                turned = Axis(
                    fig[1, 2];
                    title = "Second",
                    xaxisposition = :top,
                    limits = (0, 100000, 0, 1),
                    xticklabelrotation = pi / 4,
                )
                Makie.update_state_before_display!(fig)
                @test ink(fig, "Second")[2] - ink(fig, "First")[2] > 20
                align_labels!(fig)
                @test ink(fig, "First")[2] ≈ ink(fig, "Second")[2] atol = 0.5
                @test upright.xticklabelspace[] == turned.xticklabelspace[]
                # with the x-axes at the bottom the titles are in line as they are
                fig = Figure(; size = canvas_size(; wide = true))
                below = [Axis(fig[1, k]; title = "Panel $k") for k in 1:2]
                below[2].xticklabelrotation = pi / 4
                align_labels!(fig)
                @test ink(fig, "Panel 1")[2] ≈ ink(fig, "Panel 2")[2] atol = 0.5
                @test all(ax -> ax.xticklabelspace[] == Makie.automatic, below)
                # nor is an axis without spines and tick labels, laid behind two of three
                # panels for a label they share: the three stay one group
                fig = Figure(; size = canvas_size(; panels = 3))
                stacked = [Axis(fig[row, 1]; ylabel = "Panel $row") for row in 1:3]
                lines!(stacked[1], 0:10, x -> 1.0e5 * x)
                lines!(stacked[2], 0:10, x -> 0.1 * x)
                lines!(stacked[3], 0:10, x -> 1.0e3 * x)
                behind = Axis(fig[1:2, 1])
                hidedecorations!(behind)
                hidespines!(behind)
                Makie.update_state_before_display!(fig)
                @test abs(ink(fig, "Panel 1")[1] - ink(fig, "Panel 2")[1]) > 5
                align_labels!(fig)
                @test allequal(ax.yticklabelspace[] for ax in stacked)
                @test ink(fig, "Panel 1")[1] ≈ ink(fig, "Panel 3")[1] atol = 0.5
                @test ink(fig, "Panel 2")[1] ≈ ink(fig, "Panel 3")[1] atol = 0.5
                # a twin over the frame of one panel only is no frame around that panel:
                # the left axes of the two panels stay one group
                fig = Figure(; size = canvas_size(; panels = 2))
                lefts = [Axis(fig[row, 1]; ylabel = "Left $row [m]") for row in 1:2]
                twin = Axis(fig[1, 1]; ylabel = "Right [m]", yaxisposition = :right)
                hidexdecorations!(twin)
                lines!(lefts[1], 0:10, x -> 1.0e4 * x)
                lines!(lefts[2], 0:10, x -> 0.1 * x)
                lines!(twin, 0:10, x -> 0.1 * x)
                Makie.update_state_before_display!(fig)
                @test abs(ink(fig, "Left 1 [m]")[1] - ink(fig, "Left 2 [m]")[1]) > 5
                align_labels!(fig)
                @test ink(fig, "Left 1 [m]")[1] ≈ ink(fig, "Left 2 [m]")[1] atol = 0.5
                @test twin.yticklabelspace[] == Makie.automatic
                # the limit of the method: a label padding changed on one axis stays as
                # a difference of the two labels, 14 - 4 = 10 units
                fig = Figure(; size = canvas_size(; panels = 2))
                a = Axis(fig[1, 1]; ylabel = "Amplitude [m]", ylabelpadding = 4)
                b = Axis(fig[2, 1]; ylabel = "Residual [m]", ylabelpadding = 14)
                lines!(a, 0:10, x -> 1.0e4 * x)
                lines!(b, 0:10, x -> 0.1 * x)
                align_labels!(fig)
                @test ink(fig, "Amplitude [m]")[1] - ink(fig, "Residual [m]")[1] ≈ 10 atol =
                    0.5
            end

            @testset "margins: what padding cannot give" begin
                # a label wider than the canvas is centred on its frame: padding on both
                # sides does not move it, so it is taken back and the label is reported
                fig = Figure(; size = canvas_size(; column = true))
                ax = Axis(fig[1, 1]; xlabel = repeat("Wide label ", 6))
                Makie.update_state_before_display!(fig)
                before, width = padding(fig), frame(ax)[3] - frame(ax)[1]
                fit_margins!(fig)
                @test padding(fig).left == before.left && padding(fig).right == before.right
                @test frame(ax)[3] - frame(ax)[1] == width
                @test :canvas in kinds(layout_findings(fig))
                # a column of fixed width does not give way either
                fig = Figure(; size = canvas_size(; column = true))
                ax = Axis(
                    fig[1, 1];
                    limits = (0, 1.0e5, 0, 1),
                    xticks = [0, 50000, 100000],
                    xtickformat = xs -> string.(Int.(xs)),
                )
                colsize!(fig.layout, 1, Fixed(560))
                Makie.update_state_before_display!(fig)
                before = padding(fig)
                fit_margins!(fig)
                @test padding(fig).right == before.right
                @test size(fig.scene) == (600, 450)
                @test :canvas in kinds(layout_findings(fig))
                # tick labels beyond the left edge, when their space was fixed too small:
                # the left padding grows until they keep 5 units
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1]; ylabel = "", yticklabelspace = 20.0)
                lines!(ax, 0:10, x -> 1.0e6 * x)
                Makie.update_state_before_display!(fig)
                @test minimum(t.box[1] for t in FS.drawn_texts(fig)) < 0
                fit_margins!(fig)
                @test isapprox(
                    minimum(t.box[1] for t in FS.drawn_texts(fig)),
                    5;
                    atol = 0.5,
                )
                @test layout_findings(fig) == LayoutFinding[]
                # a canvas higher than its fixed row needs: it is not made lower when
                # only the right side is widened
                fig = Figure(; size = (900, 675))
                ax = Axis(
                    fig[1, 1];
                    limits = (0, 1.0e5, 0, 1),
                    xticks = [0, 50000, 100000],
                    xtickformat = xs -> "tick " .* string.(Int.(xs)),
                )
                rowsize!(fig.layout, 1, Fixed(400))
                Makie.update_state_before_display!(fig)
                @test :canvas in kinds(layout_findings(fig))
                fit_margins!(fig)
                @test size(fig.scene) == (900, 675)
                @test !(:canvas in kinds(layout_findings(fig)))
            end
            @testset "margins: a block of set width stays on the canvas" begin
                # A block whose width is set stands in the middle of what the padding
                # leaves it, or at its left under halign = :left: padding added on the
                # left moves it right by half of that, or by all of it. A string beyond
                # the left edge by e is served by moving the frame e to the right, and so
                # only while the frame has that much room before the right edge.
                labels = ["a considerably longer tick label $k" for k in 0:2:10]
                turned = (; xticklabelrotation = π / 4, xticks = (0:2:10, labels))
                builders = (
                    # a width of its own, a column of fixed width, the same at the left
                    fig -> Axis(fig[1, 1]; turned..., width = 520),
                    fig -> begin
                        axis = Axis(fig[1, 1]; turned...)
                        colsize!(fig.layout, 1, Fixed(520))
                        axis
                    end,
                    fig -> begin
                        axis = Axis(fig[1, 1]; turned...)
                        colsize!(fig.layout, 1, Fixed(520))
                        fig.layout.halign = :left
                        axis
                    end,
                    # a cell over two open columns, whose widths say nothing of the block
                    fig -> Axis(fig[1, 1:2]; turned..., width = 520),
                    fig -> begin
                        axis = Axis(fig[1, 1:2]; turned..., width = 520)
                        Axis(fig[2, 1])
                        Axis(fig[2, 2])
                        axis
                    end,
                    # a layout nested in such a cell, with a column of fixed width
                    fig -> begin
                        inner = GridLayout(fig[1, 1:2])
                        axis = Axis(inner[1, 1]; turned...)
                        colsize!(inner, 1, Fixed(520))
                        axis
                    end,
                )
                # the first label is further beyond the edge than the frame has room to
                # move: served, it would leave the frame cut at the right edge
                for build in builders
                    fig = Figure(; size = (700, 700))
                    ax = build(fig)
                    lines!(ax, 0:10, 0:10)
                    xlims!(ax, 0, 20)
                    Makie.update_state_before_display!(fig)
                    before = padding(fig)
                    room = 700 - frame(ax)[3]
                    excess = FS.margin_excess(fig, 5.0)[1]
                    @test 0 < room < excess
                    fit_margins!(fig)
                    @test frame(ax)[1] >= 0 && frame(ax)[3] <= 700
                    @test frame(ax)[3] - frame(ax)[1] == 520
                    @test all(reach -> all(iszero, reach), FS.frames_reach(fig))
                    @test padding(fig).left >= before.left
                    @test padding(fig).right == before.right
                    @test :canvas in kinds(layout_findings(fig))
                    state = (padding(fig), size(fig.scene))
                    fit_margins!(fig)
                    @test (padding(fig), size(fig.scene)) == state
                end
                # with room for the frame to move by the excess of the string it is
                # served: by twice its excess of padding where the block is centred, by
                # its excess where it stands at the left. The frame may then stand in
                # what was padding on the right
                for (halign, factor) in ((:center, 2), (:left, 1)), space in (20.0, 6.0)
                    fig = Figure(; size = (620, 400))
                    ax = Axis(fig[1, 1]; width = 520, ylabel = "", yticklabelspace = space)
                    hidexdecorations!(ax)
                    lines!(ax, 0:10, x -> 1.0e6 * x)
                    fig.layout.halign = halign
                    Makie.update_state_before_display!(fig)
                    before, left = padding(fig), frame(ax)[1]
                    room = 620 - frame(ax)[3]
                    excess = FS.margin_excess(fig, 5.0)[1]
                    @test 0 < excess < room - 1
                    fit_margins!(fig)
                    @test isapprox(
                        padding(fig).left - before.left,
                        factor * excess;
                        atol = 1,
                    )
                    @test isapprox(frame(ax)[1] - left, excess; atol = 1)
                    @test frame(ax)[3] <= 619
                    # the string keeps its 5 units, to the unit on which a frame stands
                    @test isapprox(
                        minimum(t.box[1] for t in FS.drawn_texts(fig)),
                        5;
                        atol = 1,
                    )
                    @test layout_findings(fig) == LayoutFinding[]
                end
                # a block already beyond the canvas does not hide a frame that is moved
                # out: the frames are compared one by one
                fig = Figure(; size = (700, 700))
                ax = Axis(fig[1, 1]; turned..., width = 520)
                lines!(ax, 0:10, 0:10)
                xlims!(ax, 0, 20)
                hidedecorations!(Axis(fig; bbox = Makie.BBox(650, 750, 600, 690)))
                Makie.update_state_before_display!(fig)
                @test 700 - frame(ax)[3] < FS.margin_excess(fig, 5.0)[1]
                fit_margins!(fig)
                @test frame(ax)[3] <= 700
                @test FS.frames_reach(fig) == [(0.0, 0.0, 0.0, 0.0), (0.0, 51.0, 0.0, 0.0)]
                # What moves with a block of set width can be a string: the tick labels of
                # a colour bar beside it. A pass on the left is kept where the excess of
                # both sides goes down together, by what the labels on the right had to
                # spare, and they end beyond the edge, which no pass on the right can
                # mend. The left and right padding are then given back as they were.
                fig = Figure(; size = (700, 400))
                short_labels = ["a rather long tick label $k" for k in 0:2:10]
                ax = Axis(
                    fig[1, 1];
                    width = 480,
                    xticklabelrotation = π / 4,
                    xticks = (0:2:10, short_labels),
                )
                hm = heatmap!(ax, 0:20, 0:10, [1.0e5 * i * j for i in 0:20, j in 0:10])
                xlims!(ax, 0, 20)
                Colorbar(fig[1, 2], hm)
                Makie.update_state_before_display!(fig)
                rightmost(fig) = maximum(t.box[3] for t in FS.drawn_texts(fig))
                before, excess = padding(fig), FS.margin_excess(fig, 5.0)
                spare, right = 695 - rightmost(fig), rightmost(fig)
                # the trade a pass would make: kept, and the labels on the right cut
                @test excess[2] == 0 && 2 * spare + 10 < excess[1] <= 4 * spare
                fit_margins!(fig)
                @test (padding(fig).left, padding(fig).right) == (before.left, before.right)
                @test rightmost(fig) ≈ right atol = 0.5
                @test FS.margin_excess(fig, 5.0)[2] == 0
                @test :canvas in kinds(layout_findings(fig))
                state = (padding(fig), size(fig.scene))
                fit_margins!(fig)
                @test (padding(fig), size(fig.scene)) == state
                # a legend of its own width over open columns moves with the padding as
                # well, and its boxes are no frames: a pass on the left may bring it to
                # the right edge, where the pass on the right mends it. Both sides served
                for names in
                    ("A series with a long name", "A series with quite a long name")
                    fig = Figure(; size = (900, 600))
                    categories = ["a considerably longer category $k" for k in 1:6]
                    ax = Axis(
                        fig[1, 1];
                        xticklabelrotation = π / 4,
                        xticks = (1:6, categories),
                    )
                    for k in 1:5
                        lines!(ax, 1:6, (1:6) .* k; label = "$names $k")
                    end
                    legend = Legend(fig[0, 1], ax)
                    fit_legend!(fig, legend)
                    Makie.update_state_before_display!(fig)
                    @test FS.margin_excess(fig, 5.0)[1] > 100
                    fit_margins!(fig)
                    @test all(<=(0.5), FS.margin_excess(fig, 5.0))
                    @test layout_findings(fig) == LayoutFinding[]
                end
                # the measure, frame by frame: nothing for a figure of the standard; an
                # inset given a place beyond the right edge reaches beyond it by that
                # much, less the unit a frame keeps from the edge; a colour bar counts
                # with the ticks it draws outwards
                fig = Figure(; size = (700, 400))
                Axis(fig[1, 1])
                @test FS.frames_reach(fig) == [(0.0, 0.0, 0.0, 0.0)]
                Axis(fig; bbox = Makie.BBox(650, 750, 100, 200))
                Axis(fig; bbox = Makie.BBox(-20, 80, -7, 200))
                bar = Colorbar(fig; bbox = Makie.BBox(690, 710, 100, 300))
                Label(fig, "beyond"; bbox = Makie.BBox(690, 800, 300, 350))
                ticks = Float64(bar.ticksize[])
                @test ticks > 0
                box = bar.layoutobservables.computedbbox[]
                beyond = Float64(box.origin[1] + box.widths[1]) - 699
                @test 5 < beyond <= 11
                @test FS.frames_reach(fig) == [
                    (0.0, 0.0, 0.0, 0.0),
                    (0.0, 51.0, 0.0, 0.0),
                    (21.0, 0.0, 8.0, 0.0),
                    (0.0, beyond + ticks, 0.0, 0.0),
                ]
                # the ticks stand on the side of the labels and on no other, and as far
                # outside the bar as they are not turned into it
                reach_of(bar) = (
                    Makie.update_state_before_display!(fig);
                    box = FS.corners(bar.layoutobservables.computedbbox[]);
                    FS.with_ticks(bar) .- box
                )
                @test reach_of(bar) == (0.0, 0.0, ticks, 0.0)
                bar.flipaxis[] = false
                @test reach_of(bar) == (-ticks, 0.0, 0.0, 0.0)
                bar.tickalign[] = 1
                @test reach_of(bar) == (0.0, 0.0, 0.0, 0.0)
                lying = Colorbar(fig; bbox = Makie.BBox(100, 300, 50, 68), vertical = false)
                @test reach_of(lying) == (0.0, 0.0, 0.0, ticks)
                lying.ticksvisible[] = false
                @test reach_of(lying) == (0.0, 0.0, 0.0, 0.0)
                @test FS.further_out([(0.0, 3.0, 0.0, 0.0)], [(0.0, 2.0, 0.0, 0.0)])
                @test !FS.further_out([(0.0, 3.0, 0.0, 0.0)], [(0.0, 2.0, 0.0, 0.0)], 3:4)
                @test !FS.further_out([(0.0, 2.4, 0.0, 0.0)], [(0.0, 2.0, 0.0, 0.0)])
                @test FS.further_out(
                    [(0.0, 51.0, 0.0, 0.0), (0.0, 48.0, 0.0, 0.0)],
                    [(0.0, 51.0, 0.0, 0.0), (0.0, 0.0, 0.0, 0.0)],
                )
            end
            @testset "margins: the marks of a legend count like its labels" begin
                # each entry draws its mark to the left of its label. With the tick labels
                # turned the other way the right side needs the room, and its passes move
                # a legend of its own width to the left: they kept the labels within the
                # margin and took the first mark to -36 on the canvas, with nothing
                # reported. Both sides are widened now and the legend stays whole
                legend_right = function ()
                    fig = Figure(; size = (900, 600))
                    categories = ["a considerably longer category $k" for k in 1:6]
                    ax = Axis(
                        fig[1, 1];
                        xticklabelrotation = -π / 4,
                        xticks = (1:6, categories),
                    )
                    for k in 1:5
                        lines!(
                            ax,
                            1:6,
                            (1:6) .* k;
                            label = "A series with quite a long name $k",
                        )
                    end
                    legend = Legend(fig[0, 1], ax)
                    fit_legend!(fig, legend)
                    Makie.update_state_before_display!(fig)
                    return fig
                end
                marks(fig) =
                    [box for (_, found) in FS.legend_marks(fig) for (_, box) in found]
                leftmost_mark(fig) = minimum(box[1] for box in marks(fig))
                fig = legend_right()
                @test length(marks(fig)) == 5
                @test leftmost_mark(fig) > 5
                @test FS.margin_excess(fig, 5.0)[2] > 150
                fit_margins!(fig)
                @test leftmost_mark(fig) >= 4.5
                @test all(<=(1.0), FS.margin_excess(fig, 5.0))
                @test layout_findings(fig) == LayoutFinding[]
                # where the axis has not the room for both, the legend, which stood whole,
                # is kept whole, and the tick label it would cost is left and reported
                for share in (0.7, 0.8)
                    fig = legend_right()
                    fit_margins!(fig; least_panel = share)
                    @test leftmost_mark(fig) >= 4.5
                    @test FS.margin_excess(fig, 5.0)[2] > 100
                    @test [finding.kind for finding in layout_findings(fig)] == [:canvas]
                    kept = FS.layout_padding(fig)
                    fit_margins!(fig; least_panel = share)
                    @test FS.layout_padding(fig) == kept
                end
                # the box of a legend is not what it draws. One given a width larger than
                # its entries has blank on either side of them: its box reaches 60 units
                # beyond the edge, its marks and labels are far inside, and the figure is
                # neither widened nor reported
                fig = Figure(; size = (900, 600))
                a = Axis(fig[1, 1])
                Axis(fig[1, 2])
                lines!(a, 1:3; label = "Series one")
                lines!(a, 3:-1:1; label = "Series two")
                wide = Legend(fig[0, 1], a; width = 600, tellwidth = false)
                Makie.update_state_before_display!(fig)
                @test only(last.(FS.legend_boxes(fig)))[1] < -50
                @test leftmost_mark(fig) > 50
                @test layout_findings(fig) == LayoutFinding[]
                before = FS.layout_padding(fig)
                fit_margins!(fig)
                @test FS.layout_padding(fig) == before
                # nor has a legend inside an axis that fills the canvas, whose box holds
                # its own margin
                fig = Figure(; size = (700, 400), figure_padding = 0)
                ax = Axis(fig[1, 1])
                hidedecorations!(ax)
                lines!(ax, 1:3; label = "Series one")
                axislegend(ax; position = :lt)
                fit_margins!(fig)
                @test FS.layout_padding(fig) == zeros(4)
                # the measure. A line runs across its patch, 35 wide in the standard, and
                # is as high as it is thick; a marker stands in the middle of it; a fill
                # covers it; what is not drawn has no mark
                fig = Figure(; size = (900, 300))
                entries = [
                    LineElement(; linewidth = 4),
                    MarkerElement(; marker = :rect, markersize = 10, strokewidth = 2),
                    PolyElement(; color = :black),
                    LineElement(; linewidth = 0),
                    MarkerElement(;
                        marker = :circle,
                        color = :transparent,
                        strokewidth = 0,
                    ),
                ]
                legend = Legend(fig[1, 1], entries, ["a", "b", "c", "d", "e"])
                Makie.update_state_before_display!(fig)
                drawn = marks(fig)
                @test length(drawn) == 3
                extent(box) = (box[3] - box[1], box[4] - box[2])
                @test collect(extent(drawn[1])) ≈ [35, 4] atol = 0.01
                # Makie's square marker is drawn at 0.89 of its size or less: the stroke
                # of 2 and the face together stay below 12 and above 2
                @test all(2 .< extent(drawn[2]) .<= 12)
                @test collect(extent(drawn[3])) ≈ [35, 20] atol = 0.01
                legend.framevisible[] = true
                legend.padding[] = (6, 6, 6, 6)
                Makie.update_state_before_display!(fig)
                @test length(marks(fig)) > 3
                @test leftmost_mark(fig) ≈ only(last.(FS.legend_boxes(fig)))[1] atol = 1.0
                legend.blockscene.visible[] = false
                @test isempty(FS.legend_marks(fig))
                # the excess of a mark goes under its plot; a legend cut by the edge is
                # reported once, and with two legends each by its place among them
                fig = Figure(; size = (700, 400))
                ax = Axis(fig[1, 1])
                lines!(ax, 1:3; label = "Series")
                beyond = Legend(fig, ax; bbox = Makie.BBox(650, 800, 100, 150))
                Makie.update_state_before_display!(fig)
                (id, box) = only(last(only(FS.legend_marks(fig))))
                @test box[3] > 705
                excess = Dict(FS.outside_excess(fig, 5.0))
                @test excess[(id, 0, "legend")] == (0.0, box[3] - 695, 0.0, 0.0)
                reported = [
                    finding for finding in layout_findings(fig) if
                    finding.message == "the legend reaches beyond the canvas"
                ]
                @test only(reported).box == box
                Legend(fig, ax; bbox = Makie.BBox(-60, 40, 300, 350))
                messages = [
                    finding.message for
                    finding in layout_findings(fig) if finding.kind == :canvas
                ]
                @test "legend 1 reaches beyond the canvas" in messages
                @test "legend 2 reaches beyond the canvas" in messages
                @test !("the legend reaches beyond the canvas" in messages)
            end

            @testset "margins: what stood whole on the canvas is not cut" begin
                # three labels: A, centred over an open column, is cut by the left edge and
                # moves by half of what is added there; B stands at the left end of that
                # column and moves by all of it, whole on the canvas, with less than the
                # margin to the right edge; C stands over a column of set width, cut by the
                # right edge by more than B lacks, and hides what becomes of B from the
                # sum of the two sides. The pass that serves A took B 12 units beyond
                # the edge
                ink_of(fig, letter) = only(
                    t.box for t in FS.drawn_texts(fig) if startswith(t.string, letter^3)
                )
                # as many letters as come closest to `width` canvas units
                function spelled(letter, width)
                    probe = Figure(; size = (2000, 200))
                    Label(probe[1, 1], letter^40; fontsize = 12, tellwidth = false)
                    Makie.update_state_before_display!(probe)
                    box = ink_of(probe, letter)
                    return letter^round(Int, 40 * width / (box[3] - box[1]))
                end
                fig = Figure(; size = (600, 400), figure_padding = (40, 40, 20, 20))
                hidedecorations!(Axis(fig[2, 1]))
                Box(fig[2, 2]; width = 180, visible = false)
                colgap!(fig.layout, 0)
                small = (; fontsize = 12, tellwidth = false)
                Label(fig[1, 1], spelled("A", 440); small...)
                Label(fig[3, 1], spelled("B", 553); small..., halign = :left)
                Label(fig[4, 2], spelled("C", 278); small...)
                Makie.update_state_before_display!(fig)
                @test ink_of(fig, "A")[1] < -5
                @test 590.5 < ink_of(fig, "B")[3] < 599
                @test ink_of(fig, "C")[3] > 602
                fit_margins!(fig; margin = 10)
                @test ink_of(fig, "B")[3] <= 600.5
                state = (padding(fig), size(fig.scene))
                fit_margins!(fig; margin = 10)
                @test (padding(fig), size(fig.scene)) == state
                # a string that fits the canvas but not between the margins counts for
                # nothing in what a pass is made for, and is not cut all the same
                fig = Figure(; size = (600, 200), figure_padding = (0, 0, 10, 10))
                Label(fig[1, 1], spelled("B", 594); small...)
                before = FS.standing(fig, 5.0)
                @test ink_of(fig, "B")[1] > 0 && ink_of(fig, "B")[3] < 600
                @test all(iszero, last(only(FS.outside_excess(fig, 5.0))))
                FS.set_padding!(fig, (20.0, 0.0, 10.0, 10.0), 200)
                @test ink_of(fig, "B")[3] > 605
                @test all(iszero, last(only(FS.outside_excess(fig, 5.0))))
                @test FS.worse(FS.standing(fig, 5.0), before, 1:2)
                @test !FS.worse(FS.standing(fig, 5.0), before, 3:4)
                # one that overlaps both edges by a hair stands whole as well
                width = ceil(Int, ink_of(fig, "B")[3] - ink_of(fig, "B")[1]) - 1
                fig = Figure(; size = (width, 200), figure_padding = (0, 0, 10, 10))
                Label(fig[1, 1], spelled("B", 594); small...)
                before = FS.standing(fig, 5.0)
                @test 0 < ink_of(fig, "B")[3] - width <= 0.5
                FS.set_padding!(fig, (20.0, 0.0, 10.0, 10.0), 200)
                @test FS.worse(FS.standing(fig, 5.0), before, 1:2)
                # the comparison itself, for one string on a canvas of 600 by 300 and a
                # margin of 10: within the margin and then beyond it; whole and then
                # cut; cut and then further cut, or less; new
                state_of(box; canvas = (600, 300)) = (;
                    padding = nothing,
                    strings = Dict(
                        (UInt(1), 1, "s") =>
                            (FS.beyond(box, canvas, 10.0), FS.beyond(box, canvas, 0.0)),
                    ),
                    reaches = NTuple{4, Float64}[],
                    short = false,
                )
                moved(from, to; sides = 1:2) = FS.worse(state_of(to), state_of(from), sides)
                @test moved((20, 50, 100, 60), (8, 50, 88, 60))
                @test !moved((20, 50, 100, 60), (12, 50, 92, 60))
                @test moved((5, 50, 85, 60), (-1, 50, 79, 60))
                @test !moved((5, 50, 85, 60), (1, 50, 81, 60))
                @test !moved((-5, 50, 75, 60), (-9, 50, 71, 60))
                @test !moved((-5, 50, 75, 60), (5, 50, 85, 60))
                @test !moved((20, 50, 100, 60), (8, 50, 88, 60); sides = 3:4)
                @test FS.worse(
                    state_of((5, 50, 85, 60)),
                    (;
                        padding = nothing,
                        strings = Dict(),
                        reaches = NTuple{4, Float64}[],
                        short = false,
                    ),
                    1:2,
                )
                # a margin lost is held against the figure only where nothing was mended
                # for it: of two strings, one keeps the margin and loses it, whole; the
                # other was cut on the side across and is made whole, or stays cut, or
                # was not cut
                function pair_of(one, other)
                    a, b = state_of(one), state_of(other)
                    held = Dict(
                        (UInt(1), 1, "s") => only(values(a.strings)),
                        (UInt(2), 1, "t") => only(values(b.strings)),
                    )
                    return (; a..., strings = held)
                end
                kept, lost = (500, 50, 585, 60), (510, 50, 595, 60)
                gone = (520, 50, 605, 60)
                cut_left, mended = (-20, 80, 60, 90), (12, 80, 92, 90)
                still_cut, whole = (-10, 80, 70, 90), (5, 80, 85, 90)
                @test !FS.worse(pair_of(lost, mended), pair_of(kept, cut_left), 1:2)
                @test FS.worse(pair_of(lost, still_cut), pair_of(kept, cut_left), 1:2)
                @test FS.worse(pair_of(lost, mended), pair_of(kept, whole), 1:2)
                @test FS.worse(pair_of(gone, mended), pair_of(kept, cut_left), 1:2)
                # in a figure: a long x label under the left of two panels is cut by 50
                # units, a title over the right one keeps the margin. Room for the label
                # brings the title within the margin and not to the edge; the check used
                # to give the padding back for that and left the label cut
                fig = Figure(; size = (1000, 420))
                a = Axis(fig[1, 1]; xlabel = "x"^46)
                b = Axis(fig[1, 2]; title = "T"^23)
                lines!(a, 1:3)
                lines!(b, 1:3)
                Makie.update_state_before_display!(fig)
                @test ink_of(fig, "x")[1] < -40
                @test ink_of(fig, "T")[3] < 995
                fit_margins!(fig)
                @test ink_of(fig, "x")[1] >= -0.5
                @test 995.5 < ink_of(fig, "T")[3] <= 1000.5
                @test layout_findings(fig) == LayoutFinding[]
                # rows left higher than the canvas count against the bottom and top: open
                # rows of shares 1 to 16 under a fixed one, where the canvas follows a
                # padding reached in small steps and not the same one set at once
                fig = Figure(; size = (700, 260), figure_padding = 10)
                Axis(fig[1, 1]; height = 180)
                for (row, share) in ((2, 1), (3, 16))
                    Label(fig[row, 1], ""; tellheight = false)
                    rowsize!(fig.layout, row, Auto(false, share))
                end
                before = FS.standing(fig, 5.0)
                @test !before.short
                FS.set_padding!(fig, (10.0, 10.0, 10.0, 30.0), 260)
                @test FS.layout_height(fig) > size(fig.scene)[2]
                @test FS.worse(FS.standing(fig, 5.0), before, 3:4)
                @test !FS.worse(FS.standing(fig, 5.0), before, 1:2)
                # the canvas goes back with the bottom and top padding. A title asks for
                # room at the top, which raises the canvas once the open row below is
                # used up, and cuts a turned label nearly as high as the canvas: the
                # padding was given back, and the open row kept the canvas 18 units higher
                function over_an_open_row()
                    fig = Figure(; size = (900, 254), figure_padding = 10)
                    Axis(fig[1, 1]; width = 300, height = 150, title = "Title")
                    Label(fig[2, 1], ""; tellheight = false)
                    Label(
                        fig[1:2, 2],
                        spelled("l", 203);
                        fontsize = 12,
                        rotation = π / 2,
                        tellheight = false,
                    )
                    Makie.update_state_before_display!(fig)
                    return fig
                end
                fig = over_an_open_row()
                given = FS.layout_padding(fig)
                @test FS.margin_excess(fig, 45.0)[4] > 10
                fit_margins!(fig; margin = 45)
                @test FS.layout_padding(fig)[3:4] == given[3:4]
                @test size(fig.scene) == (900, 254)
                # a string higher than the canvas at the call, which has grown since, was
                # cut then and is not held against the figure now
                tall = Figure(; size = (300, 200), figure_padding = (10, 10, 0, 0))
                Label(tall[1, 1], spelled("B", 210); small..., rotation = π / 2)
                before = FS.standing(tall, 5.0)
                @test only(values(before.strings))[2][3:4] == (Inf, Inf)
                resize!(tall, 300, 216)
                @test !FS.worse(FS.standing(tall, 5.0), before, 3:4)
            end

            @testset "a block the figure does not hold" begin
                labels = ["a considerably longer tick label $k" for k in 0:2:10]
                turned = (; xticklabelrotation = π / 4, xticks = (0:2:10, labels))
                build(by_hand) = begin
                    fig = Figure(; size = (700, 400))
                    a = Axis(fig[1, 2]; turned..., width = 520)
                    lines!(a, 0:10, 0:10)
                    xlims!(a, 0, 20)
                    b = by_hand ? Axis(fig.scene) : Axis(fig[1, 1])
                    by_hand && (fig.layout[1, 1] = b)
                    Makie.update_state_before_display!(fig)
                    fig, a, b
                end
                fig, a, b = build(false)
                @test !FS.placed_by_hand(fig)
                @test length(FS.figure_axes(fig)) == 2
                # made on the scene and put into its cell by hand, the second axis is not
                # among the blocks of the figure: the figure is left as it is, and the
                # axis keeps the width it had, where a widening took it to one unit
                fig, a, b = build(true)
                @test FS.placed_by_hand(fig)
                @test length(FS.figure_axes(fig)) == 1
                state = (padding(fig), size(fig.scene), frame(a), frame(b))
                @test frame(b)[3] - frame(b)[1] > 50
                fit_margins!(fig)
                @test (padding(fig), size(fig.scene), frame(a), frame(b)) == state
                @test :canvas in kinds(layout_findings(fig))
                # the heights of its rows are not fixed either
                @test_throws "does not hold among its blocks" size_to_panels!(fig, 1 => 200)
                @test (padding(fig), size(fig.scene), frame(a), frame(b)) == state
                # an inset placed by a bounding box stands in no cell and changes nothing
                fig, a, b = build(false)
                Axis(fig; bbox = Makie.BBox(200, 300, 200, 300))
                @test !FS.placed_by_hand(fig)
            end

            @testset "margins: sides that interact, and the canvas given back as it was" begin
                # distance of the ink outside the axes from the left, right, bottom and
                # top edge of the canvas
                clear_of_edges(fig) = begin
                    Makie.update_state_before_display!(fig)
                    width, height = size(fig.scene)
                    outside = [t.box for t in FS.drawn_texts(fig) if t.axis === nothing]
                    (
                        minimum(b[1] for b in outside),
                        width - maximum(b[3] for b in outside),
                        minimum(b[2] for b in outside),
                        height - maximum(b[4] for b in outside),
                    )
                end
                title = "A title that is longer than its panel is wide"
                # a title centred on its panel and wider than it, which fits the canvas:
                # it moves by half of what is added on the right, so the padding grows
                # by twice the excess
                fig = Figure(; size = canvas_size(; column = true))
                Axis(
                    fig[1, 1];
                    ylabel = "Ordinate y [m]",
                    title,
                    titlesize = 26,
                    limits = (0, 1, 0, 1),
                )
                Makie.update_state_before_display!(fig)
                before = padding(fig)
                excess = ink(fig, title)[3] - (600 - 5)
                @test 5 < excess < 20 && ink(fig, title)[1] > 5 + excess
                fit_margins!(fig)
                @test ink(fig, title)[3] ≈ 595 atol = 0.5
                @test padding(fig).right ≈ before.right + 2 * excess atol = 1.0
                @test padding(fig).left == before.left
                settled = padding(fig)
                fit_margins!(fig)
                @test padding(fig) == settled
                # a label wider than the canvas cannot be helped and a tick label near
                # the top edge can: the top is widened although left and right are given
                # up, and the label is reported
                # (under a top padding of 10: the 13 of the theme hold that label)
                fig = Figure(;
                    size = canvas_size(; column = true),
                    figure_padding = (10, 28, 10, 10),
                )
                Axis(fig[1, 1]; xlabel = repeat("Wide label ", 6), limits = (0, 1, 0, 1))
                size_to_panels!(fig, 1 => 300)
                before = padding(fig)
                @test clear_of_edges(fig)[4] < 4 && clear_of_edges(fig)[1] < 0
                fit_margins!(fig)
                @test clear_of_edges(fig)[4] ≈ 5 atol = 0.5
                @test (padding(fig).left, padding(fig).right) == (before.left, before.right)
                @test :canvas in kinds(layout_findings(fig))
                # tick labels beyond the left edge and a title wider than the canvas:
                # the tick labels are given their room, the right side is left as it was
                fig = Figure(; size = canvas_size(; column = true))
                Axis(
                    fig[1, 1];
                    ylabel = "",
                    yticklabelspace = 20.0,
                    title,
                    titlesize = 30,
                    limits = (0, 1, 0, 1),
                    ytickformat = ys -> ["tick $(round(y; digits = 1))" for y in ys],
                )
                Makie.update_state_before_display!(fig)
                before = padding(fig)
                @test ink(fig, "tick 0.5")[1] < -30
                @test ink(fig, title)[3] - ink(fig, title)[1] > 600
                fit_margins!(fig)
                @test ink(fig, "tick 0.5")[1] ≈ 5 atol = 0.5
                @test padding(fig).right == before.right
                @test padding(fig).left > before.left + 30
                # a canvas lower than its fixed row needs takes the height of its layout
                # first; what is then missing at the top, 2.9 units, is all the padding
                # that is added
                fig = Figure(; size = (600, 300))
                ax = Axis(fig[1, 1]; xlabel = "Abscissa x [m]", ylabel = "Ordinate y [m]")
                rowsize!(fig.layout, 1, Fixed(400))
                before = padding(fig)
                fit_margins!(fig)
                @test ax.scene.viewport[].widths[2] == 400
                @test 450 < size(fig.scene)[2] < 500 && size(fig.scene)[1] == 600
                @test clear_of_edges(fig)[3] >= 5 - 0.5 && clear_of_edges(fig)[4] >= 5 - 0.5
                @test padding(fig).bottom == before.bottom
                @test padding(fig).top - before.top < 5
                # what cannot be helped leaves padding and canvas exactly as they were,
                # also where a row is fixed and the canvas would be measured again
                fig = Figure(; size = canvas_size(; column = true))
                Axis(fig[1, 1]; xlabel = repeat("Wide label ", 6), limits = (0, 1, 0, 1))
                size_to_panels!(fig, 1 => 300)
                fit_margins!(fig)
                state = (padding(fig), size(fig.scene))
                fit_margins!(fig)
                @test (padding(fig), size(fig.scene)) == state
            end

            @testset "margins: room is not bought with the panels" begin
                widths(fig) = [
                    block.scene.viewport[].widths[1] for
                    block in fig.content if block isa Axis
                ]
                state(fig) = (padding(fig), size(fig.scene), widths(fig))
                long(fig, string) = (box = ink(fig, string); box[3] - box[1])
                # two columns under titles longer than a column and shorter than the
                # canvas. A title moves with the centre of its panel, by three quarters
                # of what is added on its side and a quarter of what is added across:
                # either title alone comes in for less than half of its panel, and
                # bringing in both would take the panels whole. One is brought in, the
                # panels keep half and more, and the other is left to the findings
                titles = ("First of two long titles here", "Second of two long titles")
                side_by_side() = begin
                    fig = Figure(; size = (600, 400))
                    foreach(1:2) do k
                        return Axis(fig[1, k]; title = titles[k], titlesize = 36)
                    end
                    Makie.update_state_before_display!(fig)
                    fig
                end
                fig = side_by_side()
                @test all(400 < long(fig, title) <= 590 for title in titles)
                @test all(FS.margin_excess(fig, 5.0)[1:2] .> 50)
                before = state(fig)
                @test all(before[3] .> 200)
                @test fit_margins!(fig) === fig
                kept(title) = (box = ink(fig, title); box[1] >= 4.5 && box[3] <= 595.5)
                @test count(kept, titles) == 1
                @test all(widths(fig) .>= 0.5 .* before[3])
                @test :canvas in [finding.kind for finding in layout_findings(fig)]
                settled = state(fig)
                fit_margins!(fig)
                @test state(fig) == settled
                # the share is the caller's: with none kept the titles are brought in
                # and the panels given up, with all of it kept nothing is widened at all
                fig = side_by_side()
                fit_margins!(fig; least_panel = 0)
                @test sum(FS.margin_excess(fig, 5.0)[1:2]) < 60
                @test all(widths(fig) .< 0.5 .* before[3])
                # one panel far to the right under a title of 500 units: the title is
                # inside the canvas only with its centre left of 345, the frame begins
                # at 376
                fig = Figure(; size = (600, 400))
                title = "A title of five hundred units"
                Axis(fig[1, 1]; title, titlesize = 35, yticklabelspace = 360.0)
                Makie.update_state_before_display!(fig)
                @test 480 < long(fig, title) < 520
                @test FS.margin_excess(fig, 5.0)[2] > 100
                before = state(fig)
                fit_margins!(fig)
                @test state(fig) == before
                # such a title is set aside and what can be helped beside it is helped:
                # the last tick label of the x-axis, which ends beyond the right edge
                # and moves with its panel, is brought to the margin by as much padding
                # as it was beyond it, and the title is moved no further out
                integers(values) = [string(round(Int, v)) for v in values]
                fig = Figure(; size = (600, 400))
                Axis(
                    fig[1, 1];
                    title,
                    titlesize = 35,
                    yticklabelspace = 360.0,
                    limits = (0, 1.0e6, 0, 1),
                    xticks = [0, 1.0e6],
                    xtickformat = integers,
                )
                Makie.update_state_before_display!(fig)
                beyond = ink(fig, "1000000")[3] - 595
                @test 10 < beyond < 20
                before = (state(fig), ink(fig, title))
                fit_margins!(fig)
                @test ink(fig, "1000000")[3] ≈ 595 atol = 0.5
                @test padding(fig).right - before[1][1].right ≈ beyond atol = 0.5
                @test padding(fig).left == before[1][1].left
                @test only(widths(fig)) ≈ only(before[1][3]) - beyond atol = 1.0
                @test 595 < ink(fig, title)[3] <= before[2][3] + 0.5
                settled = state(fig)
                fit_margins!(fig)
                @test state(fig) == settled
                # the same across the two sides: tick labels beyond the left edge are
                # given their room although the title over the fixed column on the
                # right, which stays where it is, cannot be given its own; nor do seven
                # more strings over that column, each further out than the last, keep
                # the tick labels from it
                over = "A title over the fixed column"
                fig = Figure(; size = (600, 400))
                Axis(
                    fig[1, 1];
                    yticklabelspace = 5.0,
                    limits = (0, 1, 0, 1.0e6),
                    ytickformat = integers,
                )
                narrow = Axis(fig[1, 2]; title = over, titlesize = 36)
                hideydecorations!(narrow)
                colsize!(fig.layout, 2, Fixed(300))
                Makie.update_state_before_display!(fig)
                excess = FS.margin_excess(fig, 5.0)
                @test long(fig, over) <= 590
                @test excess[1] > 60 && excess[2] > 60
                @test excess[1] + excess[2] > first(widths(fig)) / 2
                before = (state(fig), ink(fig, over))
                fit_margins!(fig)
                @test padding(fig).left - before[1][1].left ≈ excess[1] atol = 0.5
                @test padding(fig).right == before[1][1].right
                @test FS.margin_excess(fig, 5.0)[1] <= 0.5
                @test ink(fig, over) == before[2]
                @test first(widths(fig)) >= first(before[1][3]) / 2
                foreach(1:7) do k
                    text = "Line $k over the column " * "m"^(8 + 2 * k)
                    return Label(fig[1 - k, 2], text; fontsize = 24, tellwidth = false)
                end
                fit_margins!(fig)
                @test FS.margin_excess(fig, 5.0)[1] <= 0.5
                @test FS.margin_excess(fig, 5.0)[2] > 60
                @test padding(fig).right == before[1][1].right
                # tick labels 66 units beyond the left edge take 66 of 551 units of
                # their panel: given by default. A panel that is to keep all of its
                # width and height gives nothing, to no side
                # (a top padding of 10, under which the tick label at the upper end of the
                # y-axis is short of its margin as well)
                crowded() = begin
                    fig = Figure(; size = (600, 400), figure_padding = (10, 28, 10, 10))
                    Axis(
                        fig[1, 1];
                        yticklabelspace = 5.0,
                        limits = (0, 1, 0, 1.0e6),
                        ytickformat = values -> [string(round(Int, v)) for v in values],
                    )
                    Makie.update_state_before_display!(fig)
                    fig
                end
                fig = crowded()
                excess = FS.margin_excess(fig, 5.0)
                @test excess[1] > 60 && 2 < excess[4] < 4
                before = state(fig)
                fit_margins!(fig; least_panel = 1)
                @test state(fig) == before
                @test FS.margin_excess(fig, 5.0) ≈ excess atol = 0.5
                fig = crowded()
                fit_margins!(fig)
                @test maximum(FS.margin_excess(fig, 5.0)) <= 0.5
                @test padding(fig).left - before[1].left ≈ excess[1] atol = 0.5
                @test only(widths(fig)) ≈ only(before[3]) - excess[1] atol = 1.0
                # the figure is left settled: nothing follows at the next update
                limits = [block.finallimits[] for block in fig.content if block isa Axis]
                Makie.update_state_before_display!(fig)
                @test [block.finallimits[] for block in fig.content if block isa Axis] == limits
                @test_throws ArgumentError fit_margins!(fig; least_panel = -0.1)
                @test_throws ArgumentError fit_margins!(fig; least_panel = 1.5)
                @test_throws ArgumentError fit_margins!(fig; least_panel = NaN)
                @test_throws ArgumentError fit_margins!(fig; least_panel = true)
                # frames stand on whole units: for the last unit of an excess an axis can
                # lose a unit to rounding, and a string all but served is not set aside
                # for it. The last tick label of the x-axis moves with the frame. With
                # the floors at the sizes the axes have and the margin set 0.8 units
                # beyond where the label ends, a widening by 0.8 from a padding of 28
                # makes the frame a unit narrower: the pass is refused, and no string is
                # returned to be set aside. At 3 units beyond, the label is returned
                beyond(excess) = begin
                    fig = Figure(; size = (600, 400))
                    Axis(
                        fig[1, 1];
                        limits = (0, 1, 0, 1),
                        xticks = [0, 1],
                        xtickformat = values -> ["0", "1000000"],
                    )
                    Makie.update_state_before_display!(fig)
                    reach = 100 - FS.margin_excess(fig, 100.0)[2]
                    margin = reach + excess
                    @test FS.margin_excess(fig, margin)[2] ≈ excess atol = 1.0e-6
                    before = state(fig)
                    returned = FS.widen_side!(
                        fig,
                        margin,
                        2,
                        400,
                        FS.panel_sizes(fig),
                        Set{Tuple{UInt, Int, String}}(),
                    )
                    @test state(fig) == before
                    [key[3] for key in returned]
                end
                @test isempty(beyond(0.8))
                @test isempty(beyond(1.0))
                @test beyond(3.0) == ["1000000"]
                # a canvas too small for what it holds leaves its axes a unit wide or
                # high: there is no room to give, the figure is refused and left as it is
                fig = Figure(; size = (320, 260))
                for row in 1:3, column in 1:2
                    Axis(
                        fig[row, column];
                        xlabel = "Abscissa x [m]",
                        ylabel = "Ordinate y [m]",
                        title = "Title",
                    )
                end
                Makie.update_state_before_display!(fig)
                @test all(panel -> minimum(panel) <= 2, FS.panel_sizes(fig))
                before = state(fig)
                @test_throws ArgumentError fit_margins!(fig)
                @test state(fig) == before
                # the least an axis has to be left is the padding of the standard, 10
                # units at the base size, where the layout settles its size: an axis
                # above a strip of fixed height is left the rest of the canvas,
                # 450 − 10 − 13 of padding − 10 of gap − 409 = 8 units, and 12 above a
                # strip of 405
                above(strip) = begin
                    fig = Figure(; size = (600, 450))
                    hidedecorations!(Axis(fig[1, 1]))
                    hidedecorations!(Axis(fig[2, 1]; height = strip))
                    Makie.update_state_before_display!(fig)
                    fig
                end
                fig = above(409)
                @test first(FS.panel_sizes(fig))[2] == 8
                before = state(fig)
                @test_throws ArgumentError fit_margins!(fig)
                @test state(fig) == before
                fig = above(405)
                @test first(FS.panel_sizes(fig))[2] == 12
                @test fit_margins!(fig) isa Figure
                # an axis made thin on purpose is not one the canvas has left too little:
                # a height or a width of its own, a row of fixed height
                thin(place, given, fix) = begin
                    fig = Figure(; size = (600, 450))
                    Axis(fig[1, 1])
                    hidedecorations!(Axis(fig[place...]; given...))
                    fix(fig)
                    Makie.update_state_before_display!(fig)
                    fig
                end
                for fig in (
                    thin((2, 1), (; height = 8), identity),
                    thin((1, 2), (; width = 8), identity),
                    thin((2, 1), (;), fig -> rowsize!(fig.layout, 2, Fixed(8))),
                )
                    @test minimum(last(FS.panel_sizes(fig))) == 8
                    @test fit_margins!(fig) isa Figure
                    @test minimum(last(FS.panel_sizes(fig))) == 8
                end
                # a locked aspect decides the frame inside its cell: under equal scales, data
                # 10⁵ wide and 2 high leave a frame without height in a row of 300 units,
                # which is no frame made thin on purpose
                fig = Figure(; size = (600, 450))
                flat = Axis(fig[1, 1]; aspect = DataAspect())
                lines!(flat, [0, 1.0e5], [0, 2])
                rowsize!(fig.layout, 1, Fixed(300))
                Makie.update_state_before_display!(fig)
                @test only(FS.panel_sizes(fig))[2] < 2
                @test_throws ArgumentError fit_margins!(fig)
                # the same of a number given as aspect, in the dimension it takes from the
                # other one: a width of 4 under a row fixed at 40 and an aspect of 0.1
                fig = Figure(; size = (600, 450))
                Axis(fig[1, 1]; aspect = AxisAspect(0.1))
                rowsize!(fig.layout, 1, Fixed(40))
                Makie.update_state_before_display!(fig)
                @test only(FS.panel_sizes(fig)) == (4, 40)
                @test_throws ArgumentError fit_margins!(fig)
                # and of a square under an aspect of 1 in a row fixed at 8: the width is
                # the aspect's doing. A square strip is made with a width and a height of
                # its own, or with a column tied to the row, as below
                fig = thin(
                    (2, 1),
                    (; aspect = AxisAspect(1)),
                    fig -> rowsize!(fig.layout, 2, Fixed(8)),
                )
                @test last(FS.panel_sizes(fig)) == (8, 8)
                @test_throws ArgumentError fit_margins!(fig)
                fig = thin(
                    (2, 2),
                    (; width = 8, height = 8, aspect = AxisAspect(1)),
                    identity,
                )
                @test last(FS.panel_sizes(fig)) == (8, 8)
                @test fit_margins!(fig) isa Figure
                # while the dimension in which the frame fills a cell made small on
                # purpose is not refused under an aspect either: a strip 32 by 8
                fig = thin(
                    (2, 1),
                    (; aspect = AxisAspect(4)),
                    fig -> rowsize!(fig.layout, 2, Fixed(8)),
                )
                @test last(FS.panel_sizes(fig)) == (32, 8)
                @test fit_margins!(fig) isa Figure
                @test last(FS.panel_sizes(fig)) == (32, 8)
                # a column whose width is an Aspect of a row of fixed height is fixed
                # with it: 8 units square
                fig = thin((2, 1), (;), fig -> begin
                    rowsize!(fig.layout, 2, Fixed(8))
                    colsize!(fig.layout, 1, Aspect(2, 1.0))
                end)
                @test last(FS.panel_sizes(fig)) == (8, 8)
                @test fit_margins!(fig) isa Figure
                # the same with a ratio that is no power of two, for the strip and for
                # its column: the layout keeps the cell in single precision, 8.80000019
                # wide, and the frame of 8.8 fills it
                fig = thin(
                    (2, 1),
                    (; aspect = AxisAspect(1.1)),
                    fig -> begin
                        rowsize!(fig.layout, 2, Fixed(8))
                        colsize!(fig.layout, 1, Aspect(2, 1.1))
                    end,
                )
                @test FS.frame_in_cell(last(FS.figure_axes(fig)))[3] == (false, false)
                @test fit_margins!(fig) isa Figure
                # and so is a layout with a height of its own: two strips of 5 units
                fig = Figure(; size = (600, 450))
                Axis(fig[1, 1])
                strips = GridLayout(fig[2, 1]; height = 20)
                hidedecorations!(Axis(strips[1, 1]))
                hidedecorations!(Axis(strips[2, 1]))
                Makie.update_state_before_display!(fig)
                @test last(FS.panel_sizes(fig))[2] == 5
                @test fit_margins!(fig) isa Figure
                # a row of fixed height counts at whatever level of nested layouts it
                # stands: two strips of 5 units in a layout of their own, in a row of 20
                fig = Figure(; size = (600, 450))
                Axis(fig[1, 1])
                strips = GridLayout(fig[2, 1])
                hidedecorations!(Axis(strips[1, 1]))
                hidedecorations!(Axis(strips[2, 1]))
                rowsize!(fig.layout, 2, Fixed(20))
                Makie.update_state_before_display!(fig)
                @test last(FS.panel_sizes(fig))[2] == 5
                @test fit_margins!(fig) isa Figure
                # and in a layout grown upwards and to the left, where rows are counted
                # from 0: a legend above, a label beside, a strip in a row fixed at 8
                fig = Figure(; size = (600, 450))
                main = Axis(fig[1, 1])
                lines!(main, 0:1, 0:1; label = "Series")
                Legend(fig[0, 1], main)
                Label(fig[1, 0], "Side"; rotation = pi / 2, tellheight = false)
                hidedecorations!(Axis(fig[2, 1]))
                rowsize!(fig.layout, 2, Fixed(8))
                Makie.update_state_before_display!(fig)
                @test fig.layout.offsets == (-1, -1)
                @test last(FS.panel_sizes(fig))[2] == 8
                @test fit_margins!(fig) isa Figure
                # size_to_panels! gives rows their height and cannot mend a width: panels
                # left a unit high by a low canvas are what it is for, panels left
                # without width are refused, and the figure stays as it is
                fig = Figure(; size = (320, 260))
                for row in 1:3, column in 1:2
                    Axis(fig[row, column]; xlabel = "x", ylabel = "y", title = "Title")
                end
                Makie.update_state_before_display!(fig)
                @test all(panel -> panel[1] > 10 && panel[2] <= 2, FS.panel_sizes(fig))
                size_to_panels!(fig, 1 => 100, 2 => 100, 3 => 100)
                @test all(panel -> panel[2] == 100, FS.panel_sizes(fig))
                fig = Figure(; size = (220, 400))
                for column in 1:2
                    Axis(
                        fig[1, column];
                        ylabel = "Ordinate y [m]",
                        limits = (0, 1, 0, 1.0e6),
                    )
                end
                Makie.update_state_before_display!(fig)
                @test all(panel -> panel[1] < 10, FS.panel_sizes(fig))
                before = state(fig)
                @test_throws ArgumentError size_to_panels!(fig, 1 => 200)
                @test state(fig) == before
                # under a locked aspect a frame is as narrow as its row is low. Heights
                # would mend it, and the figure is refused all the same: fixing the rows
                # of a figure whose frames an aspect has collapsed is where the layout
                # of Makie overflows (with equal scales and data 10 wide by 2 × 10⁴ high
                # on this canvas it did, in a process of its own)
                fig = Figure(; size = (320, 260))
                for row in 1:3, column in 1:2
                    Axis(
                        fig[row, column];
                        xlabel = "x",
                        ylabel = "y",
                        title = "Title",
                        aspect = AxisAspect(1),
                    )
                end
                Makie.update_state_before_display!(fig)
                @test all(panel -> maximum(panel) <= 2, FS.panel_sizes(fig))
                before = state(fig)
                @test_throws ArgumentError size_to_panels!(
                    fig,
                    1 => 100,
                    2 => 100,
                    3 => 100,
                )
                @test state(fig) == before
                low(aspect) = begin
                    fig = Figure(; size = (400, 100))
                    for row in 1:2, column in 1:2
                        axis = Axis(fig[row, column]; xlabel = "x", ylabel = "y", aspect)
                        lines!(axis, range(0, 10; length = 20), x -> 1.0e4 * sin(x))
                    end
                    Makie.update_state_before_display!(fig)
                    fig
                end
                for aspect in (AxisAspect(0.02), AxisAspect(0.2), DataAspect())
                    fig = low(aspect)
                    before = state(fig)
                    @test_throws ArgumentError size_to_panels!(fig, 1 => 300, 2 => 300)
                    @test state(fig) == before
                end
                # without an aspect the same canvas is what the function is for
                fig = low(nothing)
                @test all(panel -> panel[1] > 10 && panel[2] <= 2, FS.panel_sizes(fig))
                size_to_panels!(fig, 1 => 300, 2 => 300)
                @test all(panel -> panel[2] == 300, FS.panel_sizes(fig))
                # a frame that the aspect holds without height is refused as one without
                # width is, before anything is changed: equal scales, data 10⁵ by 2
                fig = Figure(; size = (600, 450))
                flat = Axis(fig[1, 1]; aspect = DataAspect())
                lines!(flat, [0, 1.0e5], [0, 2])
                Makie.update_state_before_display!(fig)
                @test only(FS.panel_sizes(fig))[2] < 2
                before = state(fig)
                @test_throws ArgumentError size_to_panels!(fig, 1 => 300)
                @test state(fig) == before
                # so is one under an axis with a height of its own, 4 by 40
                fig = Figure(; size = (600, 450))
                Axis(fig[1, 1]; height = 40, aspect = AxisAspect(0.1))
                Makie.update_state_before_display!(fig)
                @test only(FS.panel_sizes(fig)) == (4, 40)
                @test_throws ArgumentError size_to_panels!(fig, 1 => 300)
                # a column of fixed width does not excuse a frame the aspect holds at 150
                # × 0.02-th of its height, while a column made 8 units wide on purpose is
                # left alone
                narrow(width, aspect) = begin
                    fig = Figure(; size = (600, 450))
                    Axis(fig[1, 1]; aspect)
                    Axis(fig[1, 2])
                    colsize!(fig.layout, 1, Fixed(width))
                    Makie.update_state_before_display!(fig)
                    fig
                end
                @test_throws ArgumentError size_to_panels!(
                    narrow(150, AxisAspect(0.02)),
                    1 => 200,
                )
                fig = narrow(8, nothing)
                size_to_panels!(fig, 1 => 200)
                @test first(FS.panel_sizes(fig)) == (8, 200)
                # a row given a height holds no axis with a locked aspect: its frame
                # follows the height in width as well. Frames in order at the call, 40 by
                # 400, would be 4 by 40 after it
                fig = Figure(; size = (600, 450))
                Axis(fig[1, 1]; aspect = AxisAspect(0.1))
                Makie.update_state_before_display!(fig)
                @test all(>=(10), only(FS.panel_sizes(fig)))
                before = state(fig)
                @test_throws "locked aspect" size_to_panels!(fig, 1 => 40)
                @test state(fig) == before
                # the same through a layout nested in the row, and for an axis that
                # spans a listed row among others
                fig = Figure(; size = (600, 450))
                inner = GridLayout(fig[1, 1])
                Axis(inner[1, 1])
                Axis(inner[1, 2]; aspect = DataAspect())
                Axis(fig[2, 1])
                @test_throws "locked aspect" size_to_panels!(fig, 1 => 200, 2 => 100)
                fig = Figure(; size = (600, 450))
                Axis(fig[1:2, 1]; aspect = AxisAspect(1))
                Axis(fig[1, 2])
                Axis(fig[2, 2])
                rowsize!(fig.layout, 1, Fixed(150))
                @test_throws "locked aspect" size_to_panels!(fig, 2 => 150)
                # an aspect in a row that is left out, with a height of its own, stays
                # as it is while the other rows are sized
                fig = Figure(; size = (600, 450))
                Axis(fig[1, 1]; aspect = AxisAspect(2))
                Axis(fig[2, 1])
                rowsize!(fig.layout, 1, Fixed(120))
                Makie.update_state_before_display!(fig)
                held = first(FS.panel_sizes(fig))
                @test held == (240, 120)
                size_to_panels!(fig, 2 => 90)
                @test FS.panel_sizes(fig) == [held, (last(FS.panel_sizes(fig))[1], 90)]
                # a row or column that follows another through an Aspect size takes its
                # room from its neighbours when a row is raised: refused at any depth
                fig = Figure(; size = (900, 450))
                Axis(fig[1, 1])
                Axis(fig[1, 2])
                colsize!(fig.layout, 1, Aspect(1, 0.5))
                Makie.update_state_before_display!(fig)
                @test all(panel -> minimum(panel) > 100, FS.panel_sizes(fig))
                before = state(fig)
                @test_throws "Aspect size" size_to_panels!(fig, 1 => 1700)
                @test state(fig) == before
                fig = Figure(; size = (600, 450))
                inner = GridLayout(fig[1, 1])
                Axis(inner[1, 1])
                Axis(inner[1, 2])
                colsize!(inner, 1, Aspect(1, 0.5))
                @test FS.aspect_sized(fig.layout)
                @test_throws "Aspect size" size_to_panels!(fig, 1 => 200)
                @test !FS.aspect_sized(Figure().layout)
                # the pieces: the ratio as Makie reads the aspect, and the frame it leaves
                # in the cell, which is the frame Makie draws to within its rounding
                fig = Figure(; size = (600, 450))
                plain = Axis(fig[1, 1])
                locked = Axis(fig[2, 1]; aspect = AxisAspect(2.5))
                equal = Axis(fig[3, 1]; aspect = DataAspect(), limits = (0, 6, 0, 4))
                number = Axis(fig[1:3, 2]; aspect = 0.5)
                decades = Axis(
                    fig[4, 1:2];
                    aspect = DataAspect(),
                    xscale = log10,
                    limits = (1, 1000, 0, 400),
                )
                Makie.update_state_before_display!(fig)
                @test FS.locked_ratio(plain) === nothing
                @test FS.locked_ratio(locked) == 2.5
                @test FS.locked_ratio(equal) == 1.5
                @test FS.locked_ratio(number) == 0.5
                for axis in (plain, locked, equal, number, decades)
                    frame, cell, held = FS.frame_in_cell(axis)
                    drawn = Float64.(axis.scene.viewport[].widths)
                    @test all(abs.(frame .- drawn) .<= 1)
                    @test all(frame .<= cell)
                    @test held == (
                        frame[1] < cell[1] - FS.HELD_TOLERANCE,
                        frame[2] < cell[2] - FS.HELD_TOLERANCE,
                    )
                end
                @test FS.frame_in_cell(plain)[3] == (false, false)
                @test count(FS.frame_in_cell(locked)[3]) == 1
                # a polar axis is taken as it stands
                fig = Figure(; size = (600, 450))
                polar = PolarAxis(fig[1, 1])
                Makie.update_state_before_display!(fig)
                @test FS.frame_in_cell(polar)[3] == (false, false)
                # No pass of fit_margins! takes more than the axis with the least to give
                # could give alone: a widening that collapses an axis is taken back, but
                # the layout of Makie may not come to rest on the way there. Beside a
                # column fixed at 560 the other one is all there is to take from
                fig = Figure(; size = (700, 450))
                wide = Axis(fig[1, 1])
                slim = Axis(fig[1, 2])
                colsize!(fig.layout, 1, Fixed(560))
                Makie.update_state_before_display!(fig)
                slim_width, slim_height = FS.frame_in_cell(slim)[2]
                @test 20 < slim_width < 120
                @test FS.spare_room(fig, 1) ≈ slim_width - 10
                @test FS.spare_room(fig, 2) ≈ slim_width - 10
                @test FS.spare_room(fig, 3) ≈ slim_height - 10
                # rows of fixed height are not counted: the canvas grows instead
                rowsize!(fig.layout, 1, Fixed(200))
                @test FS.spare_room(fig, 4) == Inf
                # under a locked ratio of 4 the height follows the width, so the axis
                # keeps 40 units of width for 10 of height
                fig = Figure(; size = (700, 450))
                locked = Axis(fig[1, 1]; aspect = AxisAspect(4))
                Makie.update_state_before_display!(fig)
                cell = FS.frame_in_cell(locked)[2]
                @test FS.spare_room(fig, 1) ≈ cell[1] - 40
                @test FS.spare_room(fig, 3) ≈ cell[2] - 10
                @test FS.spare_room(Figure(), 1) == Inf
                # a row tied to a column by an Aspect size follows it by a ratio the
                # bound does not know: a pass of the whole spare of the column would
                # leave the row 4 units high (16 before). Such a figure is not widened
                fig = Figure(; size = (700, 450))
                Axis(fig[1, 1])
                Axis(fig[1, 2])
                colsize!(fig.layout, 1, Fixed(560))
                Makie.update_state_before_display!(fig)
                @test FS.spare_room(fig, 1) > 10
                rowsize!(fig.layout, 1, Aspect(2, 0.4))
                Makie.update_state_before_display!(fig)
                @test all(panel -> panel[2] >= 10, FS.panel_sizes(fig))
                @test all(side -> FS.spare_room(fig, side) == 0, 1:4)
                before = state(fig)
                @test fit_margins!(fig; margin = 40) isa Figure
                @test state(fig) == before
                # A figure with an Aspect size is left as it is, and no frame of it
                # changes on the way. The floors of a widening are measured without
                # padding, and without it a column that is an Aspect of its row grows
                # with the row: beside one of ratio 3 the first axis, 26 units wide, was
                # left 1 unit on the way. The frame of that axis is watched during the
                # call; that a change of the layout reaches the watcher is shown after
                # it, with 5 units more padding on the left
                fig = Figure(; size = (880, 300))
                thin = Axis(fig[1, 1])
                Axis(fig[1, 2])
                colsize!(fig.layout, 2, Aspect(1, 3))
                Makie.update_state_before_display!(fig)
                width = FS.panel_sizes(fig)[1][1]
                @test 20 < width < 30
                seen = Float64[]
                Makie.on(frame -> push!(seen, frame.widths[1]), thin.scene.viewport)
                before = state(fig)
                @test fit_margins!(fig; margin = 40) isa Figure
                @test state(fig) == before
                @test isempty(seen)
                start, canvas = FS.layout_padding(fig), size(fig.scene)
                fig.layout.alignmode =
                    Makie.GridLayoutBase.Outside((start .+ [5, 0, 0, 0])...)
                Makie.GridLayoutBase.update!(fig.layout)
                @test !isempty(seen) && all(w -> abs(w - (width - 5)) <= 1, seen)
                FS.restore_padding!(fig, start, canvas)
                @test state(fig) == before
                # Its canvas is not raised to the height of its rows either. Under a row
                # fixed at 400 on a canvas 300 high a Relative row grows with the canvas,
                # and the column that is an Aspect of it took the width of the one beside
                # it: the call returned a canvas 886 high with two frames 1 unit wide,
                # where they were 383
                fig = Figure(; size = (700, 300))
                Axis(fig[1, 1])
                beside = Axis(fig[2, 1])
                Axis(fig[2, 2])
                rowsize!(fig.layout, 1, Fixed(400))
                rowsize!(fig.layout, 2, Relative(0.5))
                colsize!(fig.layout, 2, Aspect(2, 2))
                Makie.update_state_before_display!(fig)
                @test all(panel -> all(>=(100), panel), FS.panel_sizes(fig))
                seen = Float64[]
                Makie.on(frame -> push!(seen, frame.widths[1]), beside.scene.viewport)
                before = state(fig)
                for margin in (5, 40)
                    @test fit_margins!(fig; margin) isa Figure
                    @test state(fig) == before
                end
                @test isempty(seen)
                # and a row that is an Aspect of a column fixed at 500, 400 high on a canvas
                # of 300, stays cut off. Of that layout_findings reports the tick labels
                # that reach beyond the canvas
                fig = Figure(; size = (700, 300))
                Axis(fig[1, 1])
                colsize!(fig.layout, 1, Fixed(500))
                rowsize!(fig.layout, 1, Aspect(1, 0.8))
                Makie.update_state_before_display!(fig)
                before = state(fig)
                @test fit_margins!(fig) isa Figure
                @test state(fig) == before
                @test size(fig.scene) == (700, 300)
                @test any(finding -> finding.kind == :canvas, layout_findings(fig))
                # Under padding that is not Outside such a figure is returned as well:
                # nothing of it is to be widened. Without the Aspect size the call is
                # refused there
                fig = Figure(; size = (1300, 300))
                Axis(fig[1, 1])
                Axis(fig[1, 2])
                fig.layout.alignmode = Makie.GridLayoutBase.Inside()
                Makie.GridLayoutBase.update!(fig.layout)
                @test_throws "does not carry it as Outside padding" fit_margins!(
                    fig;
                    margin = 40,
                )
                colsize!(fig.layout, 2, Aspect(1, 2))
                Makie.update_state_before_display!(fig)
                @test all(panel -> all(>=(100), panel), FS.panel_sizes(fig))
                @test fit_margins!(fig; margin = 40) isa Figure
                # A label wrapped to its width makes the height of its row follow the width
                # of its column: with more padding on the left this one took a fourth line,
                # and the axis below it, 22 units high, was left 1 unit on the way. Such a
                # figure is left as it is, and the frame of the axis is watched during the
                # call; that a change of the layout reaches the watcher is shown after it,
                # with 5 units more padding below, which leaves the width of the label alone
                fig = Figure(; size = (500, 170))
                Label(fig[1, 1], repeat("word ", 18); word_wrap = true)
                low = Axis(fig[2, 1])
                Makie.update_state_before_display!(fig)
                height = FS.panel_sizes(fig)[1][2]
                @test 15 < height < 30
                seen = Float64[]
                Makie.on(frame -> push!(seen, frame.widths[2]), low.scene.viewport)
                before = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig; margin = 40) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == before
                @test isempty(seen)
                start, canvas = FS.layout_padding(fig), size(fig.scene)
                fig.layout.alignmode =
                    Makie.GridLayoutBase.Outside((start .+ [0, 0, 5, 0])...)
                Makie.GridLayoutBase.update!(fig.layout)
                @test !isempty(seen) && all(h -> abs(h - (height - 5)) <= 1, seen)
                FS.restore_padding!(fig, start, canvas)
                @test (state(fig), FS.panel_sizes(fig)) == before
                # A row of Relative size is a share of what the canvas leaves its rows, and
                # the canvas takes the height of its rows where they are higher: the two
                # follow one another. Under a row fixed at 400 and one of half the height,
                # on a canvas 300 high, four calls returned canvases 885, 941, 969 and 983
                # high, with 76 and 58 units of padding below and above; under a legend and
                # two rows of half the height the canvas grew by 26 units with every call.
                # Such a figure is left as it is
                fig = Figure(; size = (700, 300))
                Axis(fig[1, 1])
                Axis(fig[2, 1])
                Axis(fig[2, 2])
                rowsize!(fig.layout, 1, Fixed(400))
                rowsize!(fig.layout, 2, Relative(0.5))
                Makie.update_state_before_display!(fig)
                before = (state(fig), FS.panel_sizes(fig))
                for _ in 1:2
                    @test fit_margins!(fig) isa Figure
                    @test (state(fig), FS.panel_sizes(fig)) == before
                end
                fig = Figure(; size = (700, 300))
                upper = Axis(fig[1, 1])
                lines!(upper, 1:3; label = "Series")
                Axis(fig[2, 1])
                Legend(fig[0, 1], upper)
                rowsize!(fig.layout, 1, Relative(0.5))
                rowsize!(fig.layout, 2, Relative(0.5))
                Makie.update_state_before_display!(fig)
                before = (state(fig), FS.panel_sizes(fig))
                for _ in 1:2
                    @test fit_margins!(fig) isa Figure
                    @test (state(fig), FS.panel_sizes(fig)) == before
                end
                # also beside a row left open, where the canvas would not move: one rule for
                # the rows of Relative size. The same strip sized in proportion to the open
                # row is served, here with turned tick labels that end beyond the left edge
                strip_under_open_row(size) = begin
                    fig = Figure(; size = (700, 400))
                    Axis(fig[1, 1])
                    Axis(
                        fig[2, 1];
                        xticklabelrotation = pi / 4,
                        xticks = (0:2:10, ["a rather long tick label $k" for k in 0:2:10]),
                    )
                    rowsize!(fig.layout, 2, size)
                    Makie.update_state_before_display!(fig)
                    fig
                end
                fig = strip_under_open_row(Relative(0.3))
                before = (state(fig), FS.panel_sizes(fig))
                @test any(finding -> finding.kind == :canvas, layout_findings(fig))
                @test fit_margins!(fig) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == before
                fig = strip_under_open_row(Auto(0.43))
                @test any(finding -> finding.kind == :canvas, layout_findings(fig))
                @test fit_margins!(fig) isa Figure
                @test !any(finding -> finding.kind == :canvas, layout_findings(fig))
                @test FS.layout_padding(fig)[1] > 100
                @test size(fig.scene) == (700, 400)
                served = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == served
                # A gap of Relative size between the rows is a share of the canvas as well:
                # between a row fixed at 400 and an open row without an axis, on a canvas
                # 300 high, four calls returned canvases 618, 645, 653 and 656 high. With a
                # gap of fixed size the canvas takes the height of its rows at the first
                # call and keeps it
                gapped(gap) = begin
                    fig = Figure(; size = (700, 300))
                    Axis(fig[1, 1])
                    Box(fig[2, 1])
                    rowsize!(fig.layout, 1, Fixed(400))
                    rowgap!(fig.layout, 1, gap)
                    Makie.update_state_before_display!(fig)
                    fig
                end
                fig = gapped(Relative(0.3))
                before = (state(fig), FS.panel_sizes(fig))
                for _ in 1:2
                    @test fit_margins!(fig) isa Figure
                    @test (state(fig), FS.panel_sizes(fig)) == before
                end
                fig = gapped(Fixed(24))
                @test fit_margins!(fig) isa Figure
                @test size(fig.scene)[1] == 700
                @test size(fig.scene)[2] > 400
                raised = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == raised
                # Rows of Relative size in a layout nested in that of the figure do not move
                # its canvas, and such a figure is served: here turned tick labels that end
                # beyond the left edge
                fig = Figure(; size = (700, 480))
                inner = GridLayout(fig[1, 1])
                Axis(inner[1, 1])
                Axis(inner[2, 1])
                rowsize!(inner, 1, Fixed(120))
                rowsize!(inner, 2, Relative(0.4))
                Axis(
                    fig[2, 1];
                    height = 100,
                    xticklabelrotation = pi / 4,
                    xticks = (0:2:10, ["a rather long tick label $k" for k in 0:2:10]),
                )
                Makie.update_state_before_display!(fig)
                @test !FS.follows_another(fig)
                @test fit_margins!(fig) isa Figure
                @test FS.layout_padding(fig)[1] > 100
                @test size(fig.scene) == (700, 480)
                served = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == served
                # A wrapped label is found whatever its place: in a nested layout and
                # without a say in the height of its row, and made on the scene of the
                # figure and placed by hand, where the figure does not hold it among its
                # blocks. Below the second one the axis was left 1 unit high on the way, as
                # above
                fig = Figure(; size = (500, 300))
                inner = GridLayout(fig[1, 1])
                Label(
                    inner[1, 1],
                    repeat("word ", 18);
                    word_wrap = true,
                    tellheight = false,
                )
                Axis(fig[2, 1])
                Makie.update_state_before_display!(fig)
                before = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig; margin = 40) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == before
                fig = Figure(; size = (500, 170))
                label = Label(fig.scene, repeat("word ", 18); word_wrap = true)
                fig[1, 1] = label
                low = Axis(fig[2, 1])
                Makie.update_state_before_display!(fig)
                @test !any(block -> block === label, fig.content)
                seen = Float64[]
                Makie.on(frame -> push!(seen, frame.widths[2]), low.scene.viewport)
                before = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig; margin = 40) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == before
                @test isempty(seen)
                # An axis whose limits follow its frame has other tick labels at another
                # height, and the column beside it takes or gives their width: with more
                # padding below, the narrow axis here, 16 units wide, was left 1 unit wide
                # on the way. Such a figure is left as it is
                fig = Figure(; size = (235, 350))
                wide = Axis(fig[1, 1]; autolimitaspect = 1)
                lines!(wide, [0, 1], [0, 1])
                hidexdecorations!(wide)
                narrow = Axis(fig[1, 2]; yticklabelsvisible = false)
                hidexdecorations!(narrow)
                colsize!(fig.layout, 1, Fixed(120))
                Makie.update_state_before_display!(fig)
                @test 10 < FS.panel_sizes(fig)[2][1] < 25
                seen = Float64[]
                Makie.on(frame -> push!(seen, frame.widths[1]), narrow.scene.viewport)
                before = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig; margin = 40) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == before
                @test isempty(seen)
                # A row under half a unit high beside open rows is held at one unit by
                # GridLayoutBase once the rows are solved, and the layout then measures a
                # unit more than the canvas has, whatever its height: every call raised the
                # canvas by a unit. The canvas takes a height only where the layout measures
                # that height again; the unit by which the rows then pass the canvas can
                # still cost a tick label its margin, which padding serves
                thin_row(height) = begin
                    fig = Figure(; size = (700, 300))
                    Axis(fig[1, 1])
                    Axis(fig[3, 1])
                    rowsize!(fig.layout, 2, Fixed(height))
                    Makie.update_state_before_display!(fig)
                    fig
                end
                @test FS.layout_height(thin_row(0)) == 301
                for height in (0, 0.3, 0.7)
                    fig = thin_row(height)
                    @test !FS.follows_another(fig)
                    before = (state(fig), FS.panel_sizes(fig))
                    for _ in 1:2
                        @test fit_margins!(fig) isa Figure
                        @test (state(fig), FS.panel_sizes(fig)) == before
                    end
                end
                # A raise that is at rest is taken as before, also over a layout nested in
                # an open row that holds a row of Relative size: the rows of the figure do
                # not follow it
                fig = Figure(; size = (700, 300))
                Axis(fig[1, 1])
                rowsize!(fig.layout, 1, Fixed(400))
                inner = GridLayout(fig[2, 1])
                Axis(inner[1, 1])
                Box(inner[2, 1])
                rowsize!(inner, 1, Fixed(50))
                rowsize!(inner, 2, Relative(0.5))
                Makie.update_state_before_display!(fig)
                @test !FS.follows_another(fig)
                @test fit_margins!(fig) isa Figure
                @test size(fig.scene)[1] == 700
                @test size(fig.scene)[2] > 400
                raised = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == raised
                # A wrapped label placed by hand in a nested layout is found there
                fig = Figure(; size = (500, 300))
                inner = GridLayout(fig[1, 1])
                label = Label(fig.scene, repeat("word ", 18); word_wrap = true)
                inner[1, 1] = label
                Axis(fig[2, 1])
                Makie.update_state_before_display!(fig)
                @test !any(block -> block === label, fig.content)
                @test FS.follows_another(fig)
                before = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig; margin = 40) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == before
                # The raise follows the layout for up to four steps. Under a first row fixed
                # at 400 on a canvas 300 high, two open rows without axes that share what is
                # left as 1 to 2 leave the layout at rest at the height it first measures.
                # Shared as 1 to 4, the layout measures a unit more at that height and rests
                # there, a second step. Shared as 1 to 16, the row of the smaller share
                # stays at its least height for more steps than four: the canvas is set
                # back, and the figure is left as it is, with the strings beyond its canvas
                # reported
                open_rows(share; first = 400, canvas_height = 300) = begin
                    fig = Figure(; size = (700, canvas_height))
                    Axis(fig[1, 1])
                    Box(fig[2, 1])
                    Box(fig[3, 1])
                    rowsize!(fig.layout, 1, Fixed(first))
                    rowsize!(fig.layout, 3, Auto(share))
                    Makie.update_state_before_display!(fig)
                    fig
                end
                fig = open_rows(2)
                measured = FS.layout_height(fig)
                @test measured > 400
                start = FS.layout_padding(fig)
                @test fit_margins!(fig) isa Figure
                @test size(fig.scene) == (700, measured)
                @test FS.layout_height(fig) == measured
                @test FS.layout_padding(fig) == start
                @test !any(finding -> finding.kind == :canvas, layout_findings(fig))
                raised = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == raised
                fig = open_rows(4)
                measured = FS.layout_height(fig)
                resize!(fig, 700, measured)
                @test FS.layout_height(fig) == measured + 1
                resize!(fig, 700, measured + 1)
                @test FS.layout_height(fig) == measured + 1
                resize!(fig, 700, 300)
                @test fit_margins!(fig) isa Figure
                @test size(fig.scene) == (700, measured + 1)
                @test FS.layout_padding(fig) == start
                @test !any(finding -> finding.kind == :canvas, layout_findings(fig))
                raised = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == raised
                fig = open_rows(16)
                before = (state(fig), FS.panel_sizes(fig))
                for _ in 1:2
                    @test fit_margins!(fig) isa Figure
                    @test (state(fig), FS.panel_sizes(fig)) == before
                end
                @test any(finding -> finding.kind == :canvas, layout_findings(fig))
                # No padding is widened for a height that is missing. With a first row of
                # 400.5 and shares of 1 to 3 the first measure was turned down under the
                # rule of one step, the strings beyond the canvas were taken for a matter of
                # padding, and the figure came back 586 high with 123 units of padding
                # below, where the raise happened to rest
                fig = open_rows(3; first = 400.5)
                @test fit_margins!(fig) isa Figure
                @test FS.layout_padding(fig) == start
                @test size(fig.scene)[2] == FS.layout_height(fig)
                @test !any(finding -> finding.kind == :canvas, layout_findings(fig))
                raised = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == raised
                # Nor is a pass kept that leaves the rows higher than the canvas. With
                # shares of 1 to 16 on a canvas 490 high the figure is at rest, its open
                # rows a few units high. A margin of 40 asks for 35 units more padding
                # above, the open rows are then at their least height, and the canvas cannot
                # follow within its steps: that pass was kept, with the rows 17 units beyond
                # the canvas
                fig = open_rows(16; canvas_height = 490)
                @test FS.layout_height(fig) == 490
                @test fit_margins!(fig; margin = 40) isa Figure
                @test size(fig.scene) == (700, 490)
                @test FS.layout_height(fig) <= 490
                @test FS.layout_padding(fig)[4] == start[4]
                settled = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig; margin = 40) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == settled
                # An axis placed by a bounding box of its own stands in no cell, and no
                # column follows its tick labels: with autolimitaspect on such an inset the
                # figure is served
                fig = Figure(; size = (700, 400))
                Axis(
                    fig[1, 1];
                    xticklabelrotation = pi / 4,
                    xticks = (0:2:10, ["a rather long tick label $k" for k in 0:2:10]),
                )
                inset =
                    Axis(fig; bbox = Makie.BBox(400, 600, 200, 350), autolimitaspect = 1)
                lines!(inset, [0, 1], [0, 1])
                Makie.update_state_before_display!(fig)
                @test !FS.follows_another(fig)
                @test fit_margins!(fig) isa Figure
                @test FS.layout_padding(fig)[1] > 100
                served = (state(fig), FS.panel_sizes(fig))
                @test fit_margins!(fig) isa Figure
                @test (state(fig), FS.panel_sizes(fig)) == served
                # a frame that fills a thin cell at the far side of a wide canvas, where
                # the single precision of the edges of the cell is coarsest, is not taken
                # for one its aspect holds. The cell has the ratio of the aspect, by a
                # row of fixed height and a column that is an Aspect of it; the rule of
                # before, relative to the cell, read each of these as held
                for height in (13.06, 16.02, 22.31)
                    fig = Figure(; size = (8000, 400))
                    Axis(fig[1, 1])
                    far = Axis(fig[1, 2]; aspect = AxisAspect(0.5))
                    rowsize!(fig.layout, 1, Fixed(height))
                    colsize!(fig.layout, 2, Aspect(1, 0.5))
                    Makie.update_state_before_display!(fig)
                    frame, cell, held = FS.frame_in_cell(far)
                    below = cell .- frame
                    @test held == (false, false)
                    @test any(below .> cell .* 1.0e-5)
                    @test maximum(below) < FS.HELD_TOLERANCE / 10
                end
                # tick labels far wider than the space they are given stand 100 units
                # and more beyond the left edge, and the column beside the fixed one has
                # less than that to give: the call takes what that column can spare,
                # finds the axis pressed, puts the padding back and leaves the labels to
                # layout_findings. No frame is collapsed on the way
                fig = Figure(; size = (700, 450))
                wide = Axis(
                    fig[1, 1];
                    yticklabelspace = 20.0,
                    ytickformat = values ->
                        ["tick label $(round(v; digits = 2))" for v in values],
                )
                slim = Axis(fig[1, 2])
                colsize!(fig.layout, 1, Fixed(560))
                Makie.update_state_before_display!(fig)
                @test FS.margin_excess(fig, 5.0)[1] > FS.spare_room(fig, 1) > 10
                before = state(fig)
                @test fit_margins!(fig) isa Figure
                after = state(fig)
                @test after[1].left == before[1].left
                @test (after[2], after[3]) == (before[2], before[3])
                @test FS.margin_excess(fig, 5.0)[1] > 50
                # the canvas takes the height resize_to_layout! would give it, to the unit
                twin() = begin
                    fig = Figure(; size = canvas_size())
                    Axis(fig[1, 1]; xlabel = "x", ylabel = "y", title = "Title")
                    Legend(fig[0, 1], [LineElement()], ["Series"])
                    fig
                end
                for height in (200, 333.3, 333.5, 412.75)
                    by_makie = twin()
                    rowsize!(by_makie.layout, 1, Fixed(height))
                    Makie.resize_to_layout!(by_makie)
                    ours = size_to_panels!(twin(), 1 => height)
                    @test size(ours.scene) == (900, size(by_makie.scene)[2])
                end
                # a second call where the first has pressed as far as it may: with a
                # margin of 80 and no share kept, the axis of a small figure gives all but
                # the room for the top; nothing is left below the least, and the second
                # call neither refuses the figure nor changes it
                fig = Figure(; size = (300, 200))
                Axis(fig[1, 1]; xlabel = "x", ylabel = "y")
                fit_margins!(fig; margin = 80, least_panel = 0)
                pressed_to = state(fig)
                @test all(>=(10), only(FS.panel_sizes(fig)))
                @test only(FS.panel_sizes(fig))[1] < 100
                fit_margins!(fig; margin = 80, least_panel = 0)
                @test state(fig) == pressed_to
            end

            @testset "margins: what holds for any figure" begin
                # figures drawn at random from the elements of the standard: the padding
                # is never lowered, the width kept, the height never lowered, no side
                # and its opposite left with more excess than before, no axis left with
                # less than half its width or height, and a second call changes nothing
                rng = StableRNG(20261206)
                room(fig) = fig.layout.alignmode[].padding
                sides(fig) = (p = room(fig); [p.left, p.right, p.bottom, p.top])
                for _ in 1:40
                    fig = Figure(;
                        size = rand(
                            rng,
                            (canvas_size(), canvas_size(; column = true), (450, 400)),
                        ),
                    )
                    rows, columns = rand(rng, 1:2), rand(rng, 1:2)
                    for row in 1:rows, column in 1:columns
                        ax = Axis(
                            fig[row, column];
                            xlabel = rand(
                                rng,
                                (
                                    "x",
                                    "Abscissa x [m]",
                                    repeat("Long label ", rand(rng, 1:7)),
                                ),
                            ),
                            ylabel = rand(
                                rng,
                                ("", "Ordinate y [m]", repeat("Long ", rand(rng, 1:9))),
                            ),
                            xticklabelrotation = rand(rng, (0.0, pi / 4)),
                            title = rand(rng, ("", repeat("Title ", rand(rng, 1:12)))),
                            yticklabelspace = rand(rng, (Makie.automatic, 10.0, 60.0)),
                        )
                        lines!(ax, 0:10, x -> 10.0^rand(rng, -4:6) * x)
                    end
                    rand(rng) < 0.4 &&
                        size_to_panels!(fig, (row => 200 for row in 1:rows)...)
                    rand(rng) < 0.3 && colsize!(fig.layout, 1, Fixed(rand(rng, (200, 400))))
                    before = (sides(fig), size(fig.scene), FS.margin_excess(fig, 5.0))
                    panels = FS.panel_sizes(fig)
                    fit_margins!(fig)
                    after = (sides(fig), size(fig.scene), FS.margin_excess(fig, 5.0))
                    @test all(
                        all(left .>= 0.5 .* panel .- 0.5) for
                        (left, panel) in zip(FS.panel_sizes(fig), panels)
                    )
                    @test all(after[1] .>= before[1])
                    @test after[2][1] == before[2][1] && after[2][2] >= before[2][2]
                    @test after[3][1] + after[3][2] <= before[3][1] + before[3][2] + 0.5
                    @test after[3][3] + after[3][4] <= before[3][3] + before[3][4] + 0.5
                    fit_margins!(fig)
                    @test (sides(fig), size(fig.scene)) == (after[1], after[2])
                end
            end

            @testset "text inside the axes in the printed-width band" begin
                # annotations are 21 units under the theme, smaller than the tick labels of
                # 22: their exponents, two thirds of them, print at 5.5 pt at
                # (5.5 / 0.66) / 21 × 900 × 25.4 / 72 = 125.99 mm
                fig = Figure(; size = canvas_size())
                ax = Axis(fig[1, 1]; xlabel = "x", ylabel = "y")
                @test collect(print_width_band(fig)) ≈ [120.265, 146.538] atol = 1.0e-3
                text!(ax, 1, 1; text = "A note")
                @test sort(unique(FS.lettering_sizes(fig))) == [21.0, 22.0, 26.0]
                @test collect(FS.figure_type_sizes(fig)) == [21.0, 26.0]
                @test collect(print_width_band(fig)) ≈ [125.992, 146.538] atol = 1.0e-3
                # a larger note is the largest lettering: 12 pt at 12 / 40 × 900 × 25.4 / 72
                text!(ax, 2, 2; text = "A large note", fontsize = 40)
                @test collect(FS.figure_type_sizes(fig)) == [21.0, 40.0]
                @test last(print_width_band(fig)) ≈ 95.25 atol = 1.0e-3
                # with lettering of 21 and 40 units no width keeps both ends, and the
                # warning says so
                mktempdir() do dir
                    pattern =
                        r"prints its largest lettering at 16\.38 pt and its smallest at 8\.60 pt; at no width does the largest stay at 12 pt or less \(up to 95\.25 mm\) while the smallest stays at 8 pt or more and its exponents at 5\.5 pt or more \(from 125\.99 mm\)$"
                    @test_logs (:warn, pattern) save_figure(
                        joinpath(dir, "span.pdf"),
                        fig;
                        check = false,
                    )
                end
                # labels beside the axes and titles are lettering as well
                lettered = Figure(; size = canvas_size())
                Axis(
                    lettered[1, 1];
                    xlabel = "x",
                    ylabel = "y",
                    title = "A title",
                    titlesize = 30,
                )
                @test collect(FS.figure_type_sizes(lettered)) == [22.0, 30.0]
                Label(lettered[0, :], "(a)"; fontsize = 40)
                Label(lettered[2, :], " "; fontsize = 5)
                @test collect(FS.figure_type_sizes(lettered)) == [22.0, 40.0]
                # hidden and empty text is no lettering
                text!(ax, 3, 3; text = "Hidden", fontsize = 5, visible = false)
                text!(ax, 3, 3; text = "", fontsize = 5)
                @test collect(FS.figure_type_sizes(fig)) == [21.0, 40.0]
                # every string that is shown counts at both ends, whatever block it
                # belongs to: tick labels larger than the labels, a small axis label,
                # small legend entries, a subtitle and the title of a legend
                large_ticks = Figure(; size = canvas_size())
                Axis(
                    large_ticks[1, 1];
                    xlabel = "x",
                    ylabel = "y",
                    xticklabelsize = 34,
                    yticklabelsize = 34,
                )
                @test collect(FS.figure_type_sizes(large_ticks)) == [26.0, 34.0]
                small_label = Figure(; size = canvas_size())
                Axis(small_label[1, 1]; xlabel = "x", xlabelsize = 16, ylabel = "y")
                @test collect(FS.figure_type_sizes(small_label)) == [16.0, 26.0]
                # 16 units keep their exponents at 5.5 pt from
                # (5.5 / 0.66) / 16 × 900 × 25.4 / 72 = 165.36 mm on, beyond the 146.54 mm
                # at which 26 units reach 12 pt: no width serves both
                @test collect(print_width_band(small_label)) ≈ [165.365, 146.538] atol =
                    1.0e-3
                titled = Figure(; size = canvas_size())
                ax = Axis(
                    titled[2, 1];
                    xlabel = "x",
                    ylabel = "y",
                    subtitle = "Subtitle",
                    subtitlesize = 14,
                )
                lines!(ax, 1:2, 1:2; label = "Entry")
                Legend(titled[1, 1], ax, "Title"; titlesize = 36, labelsize = 18)
                @test collect(FS.figure_type_sizes(titled)) == [14.0, 36.0]
                @test 18.0 in FS.lettering_sizes(titled)
                # what is hidden or empty is no lettering: a hidden label, the labels an
                # axis does not have, the hidden ticks and the empty label of a colour bar
                quiet = Figure(; size = canvas_size())
                Axis(quiet[1, 1]; xlabel = "x", xlabelvisible = false, xlabelsize = 40)
                @test collect(FS.figure_type_sizes(quiet)) == [22.0, 22.0]
                Colorbar(
                    quiet[1, 2];
                    limits = (0, 1),
                    labelsize = 40,
                    ticklabelsize = 10,
                    ticklabelsvisible = false,
                )
                @test collect(FS.figure_type_sizes(quiet)) == [22.0, 22.0]
                # a figure without a string: the sizes of the theme
                @test collect(FS.figure_type_sizes(Figure())) == [22.0, 26.0]
                # a part of rich text set smaller on the line is lettering of its own
                # size; a subscript stands off the line and an exponent in a fraction
                # beside full-size glyphs, and neither lowers the size of its string
                noted = Figure(; size = canvas_size())
                Label(noted[1, 1], rich("A title ", rich("and a note"; fontsize = 12)))
                @test collect(FS.figure_type_sizes(noted)) == [12.0, 26.0]
                scripted = Figure(; size = canvas_size())
                Label(scripted[1, 1], rich("f", subscript("0"), " [Hz]"))
                Label(scripted[2, 1], L"\frac{a}{b} x^2")
                Label(scripted[3, 1], rich("10", superscript("−3")); rotation = pi / 2)
                @test collect(FS.figure_type_sizes(scripted)) == [26.0, 26.0]
                # a second line set smaller is lettering of its size; the subscript of a
                # small part is none, however large the part beside it
                lined = Figure(; size = canvas_size())
                Label(lined[1, 1], rich("Title\n", rich("subtitle"; fontsize = 12)))
                @test collect(FS.figure_type_sizes(lined)) == [12.0, 26.0]
                mixed = Figure(; size = canvas_size())
                Label(
                    mixed[1, 1],
                    rich(
                        rich("x", subscript("i"); fontsize = 12),
                        " ",
                        rich("BIG"; fontsize = 65),
                    ),
                )
                @test collect(FS.figure_type_sizes(mixed)) == [12.0, 65.0]
                # scripts alone: the size of the largest glyph
                lone = Figure(; size = canvas_size())
                Label(lone[1, 1], rich(superscript("only a script")))
                @test collect(FS.figure_type_sizes(lone)) ≈ [0.66 * 26, 0.66 * 26] atol =
                    0.1
                # the text of other kinds of axes is lettering as well
                spatial = Figure(; size = canvas_size())
                Axis3(spatial[1, 1]; xlabel = "Abscissa", xlabelsize = 40, title = "")
                @test last(FS.figure_type_sizes(spatial)) == 40.0
                # strings in a colour per string, all of them transparent, are not drawn
                ghosts = Figure(; size = canvas_size())
                ax = Axis(ghosts[1, 1]; xlabel = "x", ylabel = "y")
                text!(
                    ax,
                    [1, 2],
                    [1, 2];
                    text = ["a", "b"],
                    color = fill(Makie.RGBAf(0, 0, 0, 0), 2),
                    fontsize = 10,
                )
                @test collect(FS.figure_type_sizes(ghosts)) == [22.0, 26.0]
            end

            @testset "the export reports what the layout leaves" begin
                mktempdir() do dir
                    fig = Figure(; size = canvas_size(; column = true))
                    ax = Axis(fig[1, 1]; xlabel = "x", ylabel = "y", limits = (0, 1, 0, 1))
                    text!(ax, 0.9, 0.5; text = "Long annotation that leaves the axis")
                    one = "one.pdf: 1 layout finding: annotation \"Long annotation that leaves the axis\" is cut by the frame of axis 1"
                    @test_logs (:warn, one) save_figure(joinpath(dir, "one.pdf"), fig)
                    @test_logs save_figure(joinpath(dir, "quiet.pdf"), fig; check = false)
                    @test isfile(joinpath(dir, "one.pdf")) &&
                          isfile(joinpath(dir, "quiet.pdf"))
                    # seven notes on one spot overlap in 21 pairs: five are named
                    many = Figure(; size = canvas_size(; column = true))
                    ax = Axis(many[1, 1]; limits = (0, 1, 0, 1))
                    foreach(k -> text!(ax, 0.3, 0.5; text = "Note $k"), 1:7)
                    @test length(layout_findings(many)) == 21
                    pattern =
                        r"^many\.pdf: 21 layout findings: (\"Note \d\" overlaps \"Note \d\"; ){4}\"Note \d\" overlaps \"Note \d\" \(and 16 more\)$"
                    @test_logs (:warn, pattern) save_figure(joinpath(dir, "many.pdf"), many)
                    # a check that throws is reported and does not stand in the way of
                    # (below). The steps that judge a figure give their result, or a
                    # warning with the first line of the error and nothing
                    @test FS.advisory(() -> 3, "dir/figure.pdf", "not done") == 3
                    @test (@test_logs (:warn, "figure.pdf: not done (first line)") FS.advisory(
                        () -> error("first line\nsecond line"),
                        "dir/figure.pdf",
                        "not done",
                    )) === nothing
                    @test_throws InterruptException FS.advisory(
                        () -> throw(InterruptException()),
                        "dir/figure.pdf",
                        "not done",
                    )
                    # the export. Two strings at one position are a text Makie accepts
                    # and cannot lay out: the check fails on it, says so, and the error
                    # of the export itself is Makie's
                    broken = Figure(; size = canvas_size())
                    ax = Axis(broken[1, 1]; xlabel = "x", ylabel = "y")
                    text!(ax, 0, 0; text = ["a", "b"])
                    @test_throws Exception layout_findings(broken)
                    @test_logs (:warn, r"^broken\.pdf: the layout could not be checked \(") (@test_throws Exception save_figure(
                        joinpath(dir, "broken.pdf"),
                        broken,
                    ))
                end
            end
        end
    end

    @testset "Export keeps what was there" begin
        without_warnings() do
            mktempdir() do dir
                path = joinpath(dir, "figure.pdf")
                first_backup = joinpath(dir, "figure_#1.pdf")
                second_backup = joinpath(dir, "figure_#2.pdf")
                save_figure(path, simple_figure(); width_mm = 86)
                first_bytes = read(path)
                @test !isfile(first_backup)

                save_figure(path, simple_figure(); width_mm = 120)
                second_bytes = read(path)
                @test first(pdf_page_size(path)) ≈ points(120) atol = 0.5
                @test read(first_backup) == first_bytes
                @test !isfile(second_backup)

                # the newest backup is number one, as with DrWatson's safesave
                save_figure(path, simple_figure(); width_mm = 178)
                @test first(pdf_page_size(path)) ≈ points(178) atol = 0.5
                @test read(first_backup) == second_bytes
                @test read(second_backup) == first_bytes

                save_figure(path, simple_figure(); width_mm = 86, backup = false)
                @test first(pdf_page_size(path)) ≈ points(86) atol = 0.5
                @test read(first_backup) == second_bytes
                @test read(second_backup) == first_bytes
                @test !isfile(joinpath(dir, "figure_#3.pdf"))

                # a refused export leaves the file and its backups as they were
                before = read(path)
                @test_throws ArgumentError save_figure(path, simple_figure(); width_mm = -5)
                @test read(path) == before
                @test read(first_backup) == second_bytes

                # a directory at the target is refused with what it holds, backup or not
                occupied = joinpath(dir, "occupied.pdf")
                mkpath(joinpath(occupied, "inner"))
                write(joinpath(occupied, "inner", "kept.txt"), "data")
                for backup in (true, false)
                    @test_throws ArgumentError save_figure(
                        occupied,
                        simple_figure();
                        width_mm = 86,
                        backup,
                    )
                end
                @test read(joinpath(occupied, "inner", "kept.txt"), String) == "data"
                @test !ispath(joinpath(dir, "occupied_#1.pdf"))

                # so does one that fails while the figure is drawn, and it leaves no partial
                # file beside them
                broken = simple_figure()
                plot = lines!(Axis(broken[1, 2]), 1:3, 1:3)
                plot.color = :not_a_colour
                listing = sort(readdir(dir))
                @test_throws Exception save_figure(path, broken; width_mm = 86)
                @test read(path) == before
                @test read(first_backup) == second_bytes
                @test sort(readdir(dir)) == listing
            end
        end
    end

    @testset "Power-of-ten labels" begin
        # the rules, case by case
        @test power_label(1) == "1"
        @test power_label(10) == "10"
        @test power_label(5) == "5"
        @test power_label(20) == "20"
        @test power_label(0.2) == "0.2"
        @test flat(power_label(1.0e5)) == "10^{5}"
        @test flat(power_label(1.0e-4)) == "10^{−4}"
        # further cases under the same rules
        @test power_label(0.5) == "0.5"
        @test power_label(50) == "50"
        @test power_label(2.5) == "2.5"
        @test power_label(25) == "25"
        @test power_label(0.25) == "0.25"
        @test flat(power_label(100)) == "10^{2}"
        @test flat(power_label(0.1)) == "10^{−1}"
        @test flat(power_label(0.01)) == "10^{−2}"
        @test flat(power_label(2.0e-4)) == "2×10^{−4}"
        @test flat(power_label(5.0e3)) == "5×10^{3}"
        @test flat(power_label(2.5e-4)) == "2.5×10^{−4}"
        @test flat(power_label(200)) == "2×10^{2}"
        @test flat(power_label(0.02)) == "2×10^{−2}"
        # a collapsed label is a string, a power is rich text with the exponent raised
        @test power_label(20) isa String
        @test power_label(1.0e5) isa Makie.RichText
        # two to three significant digits
        @test flat(power_label(1.2345e6)) == "1.23×10^{6}"
        @test power_label(0.30000000000000004) == "0.3"
        @test flat(power_label(9.999e5)) == "10^{6}"
        @test power_label(9.996) == "10"
        # powers of ten that are not exact in binary
        @test flat(power_label(1.0e23)) == "10^{23}"
        @test flat(power_label(10.0^-5)) == "10^{−5}"
        @test flat(power_label(1.0e-7)) == "10^{−7}"
        @test flat(power_label(0.1 * 3)) == "0.3"
        # the ends of the floating-point range
        @test power_label(1.0e23; plain = true) == "1" * "0"^23
        @test power_label(1.0e25; plain = true) == "1" * "0"^25
        @test power_label(1.23e20; plain = true) == "123" * "0"^18
        @test power_label(1.5e-7; plain = true) == "0.00000015"
        @test flat(power_label(5.0e-324)) == "4.94×10^{−324}"
        @test flat(power_label(1.0e-310)) == "10^{−310}"
        @test flat(power_label(floatmin())) == "2.23×10^{−308}"
        @test flat(power_label(floatmax())) == "1.8×10^{308}"
        # plain decimals on request
        @test power_label(0.01; plain = true) == "0.01"
        @test power_label(0.001; plain = true) == "0.001"
        @test power_label(100; plain = true) == "100"
        @test power_label(10000; plain = true) == "10000"
        @test power_label(0.25; plain = true) == "0.25"
        # never computer notation
        for exponent in -12:12, mantissa in (1, 2, 5)
            label = flat(power_label(mantissa * 10.0^exponent))
            @test !occursin(r"[eE]", label)
        end
        for exponent in -3:4, mantissa in (1, 2, 5)
            label = power_label(mantissa * 10.0^exponent; plain = true)
            @test label isa String
            @test !occursin(r"[eE]", label)
            @test parse(Float64, label) ≈ mantissa * 10.0^exponent
        end
        for bad in (0, -1, NaN, Inf)
            @test_throws ArgumentError power_label(bad)
        end
        @test_throws ArgumentError power_label(big"1e400")
        @test_throws ArgumentError power_label(big"1e-400")
    end

    @testset "Ticks of a logarithmic axis" begin
        # few decades: plain decimals throughout
        positions, labels = log_ticks(0.01, 100)
        @test positions ≈ [0.01, 0.1, 1, 10, 100]
        @test labels == ["0.01", "0.1", "1", "10", "100"]

        # sparse decades, at most two inside the range, take the 2× and 5× intermediates
        positions, labels = log_ticks(1, 50)
        @test positions ≈ [1, 2, 5, 10, 20, 50]
        @test labels == ["1", "2", "5", "10", "20", "50"]
        @test first(log_ticks(0.8, 60)) ≈ [1, 2, 5, 10, 20, 50]
        @test first(log_ticks(1, 99)) ≈ [1, 2, 5, 10, 20, 50]
        positions, labels = log_ticks(1.5, 900)
        @test positions ≈ [2, 5, 10, 20, 50, 100, 200, 500]
        @test labels == ["2", "5", "10", "20", "50", "100", "200", "500"]
        @test first(log_ticks(0.002, 0.25)) ≈ [0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2]

        # three decades inside are an axis of decades, whatever lies between them
        @test first(log_ticks(1, 100)) ≈ [1, 10, 100]
        @test first(log_ticks(1, 150)) ≈ [1, 10, 100]
        @test first(log_ticks(1, 999)) ≈ [1, 10, 100]
        @test first(log_ticks(0.5, 500)) ≈ [1, 10, 100]
        for high in (40, 60, 99, 150, 400, 700, 999), low in (0.7, 1, 1.6)
            @test 2 <= length(first(log_ticks(low, high))) <= 8
        end

        # powers of ten outside the range of short decimals
        positions, labels = log_ticks(1.0e-8, 1.0e-2)
        @test positions ≈ 10.0 .^ (-8:-2)
        @test flat.(labels) == ["10^{−$k}" for k in 8:-1:2]

        # 10⁰ and 10¹ read 1 and 10 on an axis of powers as well
        positions, labels = log_ticks(1.0e-3, 1.0e6)
        @test positions ≈ 10.0 .^ (-2:2:6)
        @test flat.(labels) == ["10^{−2}", "1", "10^{2}", "10^{4}", "10^{6}"]
        @test all(l -> !occursin(r"10\^\{[01]\}", l), flat.(labels))

        # wide ranges are thinned to at most seven labels, evenly in the exponent
        positions, labels = log_ticks(1.0e-2, 1.0e6)
        @test positions ≈ 10.0 .^ (-2:2:6)
        @test flat.(labels) == ["10^{−2}", "1", "10^{2}", "10^{4}", "10^{6}"]

        positions, labels = log_ticks(1.0e-4, 1.0e3)
        @test positions ≈ [1.0e-4, 1.0e-2, 1, 100]
        @test flat.(labels) == ["10^{−4}", "10^{−2}", "1", "10^{2}"]
        @test length(first(log_ticks(1.0e-30, 1.0e30))) <= 7

        # plain decimals hold from 10⁻³ to 10⁴ and over four decades at most
        @test last(log_ticks(1.0e-3, 1)) == ["0.001", "0.01", "0.1", "1"]
        @test last(log_ticks(1.0e-3, 10)) == ["0.001", "0.01", "0.1", "1", "10"]
        @test last(log_ticks(10, 1.0e4)) == ["10", "100", "1000", "10000"]
        @test last(log_ticks(1, 1.0e4)) == ["1", "10", "100", "1000", "10000"]
        @test last(log_ticks(1, 5000)) == ["1", "10", "100", "1000"]
        @test flat.(last(log_ticks(10, 1.0e5))) ==
              ["10", "10^{2}", "10^{3}", "10^{4}", "10^{5}"]
        # five decades inside the window are written as powers; 10⁻¹ keeps its exponent
        # on an axis of decades
        @test flat.(last(log_ticks(1.0e-3, 100))) ==
              ["10^{−3}", "10^{−2}", "10^{−1}", "1", "10", "10^{2}"]
        @test flat.(last(log_ticks(0.1, 1.0e4))) ==
              ["10^{−1}", "1", "10", "10^{2}", "10^{3}", "10^{4}"]
        @test flat.(last(log_ticks(1.0e-3, 1.0e4))) == ["10^{−2}", "1", "10^{2}", "10^{4}"]
        @test flat.(last(log_ticks(1.0e-4, 1))) ==
              ["10^{−4}", "10^{−3}", "10^{−2}", "10^{−1}", "1"]

        positions, labels = log_ticks(2.0e-6, 6.0e-5)
        @test positions ≈ [2.0e-6, 5.0e-6, 1.0e-5, 2.0e-5, 5.0e-5]
        @test flat.(labels) ==
              ["2×10^{−6}", "5×10^{−6}", "10^{−5}", "2×10^{−5}", "5×10^{−5}"]

        # one style on request, for the sibling figures of a set
        @test flat.(last(log_ticks(0.01, 100; style = :power))) ==
              ["10^{−2}", "10^{−1}", "1", "10", "10^{2}"]
        @test last(log_ticks(1.0e-3, 100; style = :plain)) ==
              ["0.001", "0.01", "0.1", "1", "10", "100"]
        @test last(log_ticks(2.0e-6, 6.0e-5; style = :plain)) ==
              ["0.000002", "0.000005", "0.00001", "0.00002", "0.00005"]
        @test last(log_ticks(1.0e-6, 1.0e-4; style = :plain)) ==
              ["0.000001", "0.00001", "0.0001"]
        @test last(log_ticks(1, 50; style = :power)) == ["1", "2", "5", "10", "20", "50"]
        @test last(log_ticks(0.01, 100; style = :auto)) == last(log_ticks(0.01, 100))
        # beside 0.2 and 0.5 the decade 10⁻¹ is written out as well
        positions, labels = log_ticks(0.05, 5; style = :power)
        @test positions ≈ [0.05, 0.1, 0.2, 0.5, 1, 2, 5]
        @test flat.(labels) == ["5×10^{−2}", "0.1", "0.2", "0.5", "1", "2", "5"]
        @test flat.(last(log_ticks(0.02, 0.5; style = :power))) ==
              ["2×10^{−2}", "5×10^{−2}", "0.1", "0.2", "0.5"]
        for style in (:decimal, :powers, :none)
            @test_throws ArgumentError log_ticks(1, 100; style)
        end

        # a range that the 1–2–5 ladder misses still gets ticks, all of them inside
        positions, labels = log_ticks(3, 4)
        @test length(positions) >= 2
        @test all(p -> 3 <= p <= 4, positions)
        @test issorted(positions)
        @test parse.(Float64, labels) ≈ positions
        # a single value of the ladder inside is not an axis either
        positions, labels = log_ticks(1.5, 3)
        @test length(positions) >= 2
        @test all(p -> 1.5 <= p <= 3, positions)
        positions, labels = log_ticks(3.0e-7, 4.0e-7)
        @test length(positions) >= 2
        @test all(p -> 3.0e-7 <= p <= 4.0e-7, positions)
        @test all(l -> endswith(l, "×10^{−7}"), flat.(labels))
        # and takes the style asked for; a factor of 10⁻¹, 10⁰ or 10¹ is never shown
        @test parse.(Float64, last(log_ticks(3.0e-7, 4.0e-7; style = :plain))) ≈
              first(log_ticks(3.0e-7, 4.0e-7))
        @test all(
            l -> endswith(l, "×10^{2}"),
            flat.(last(log_ticks(300, 400; style = :power))),
        )
        for (low, high) in ((3, 4), (30, 40), (0.3, 0.4))
            positions, labels = log_ticks(low, high; style = :power)
            @test all(l -> l isa String, labels)
            @test parse.(Float64, labels) ≈ positions rtol = 1.0e-12
        end

        # linear ticks are labelled to their last digit, every label once
        for (low, high) in
            ((1000, 1005), (1.01, 1.02), (0.501, 0.509), (250, 260), (1.2, 1.9), (3, 4))
            positions, labels = log_ticks(low, high)
            @test length(positions) >= 2
            @test allunique(labels)
            @test parse.(Float64, labels) ≈ positions rtol = 1.0e-12
        end
        positions, labels = log_ticks(3.01e-7, 3.02e-7)
        @test length(positions) >= 2
        @test allunique(flat.(labels))
        @test all(l -> endswith(l, "×10^{−7}"), flat.(labels))
        @test parse.(Float64, first.(split.(flat.(labels), "×"))) .* 1.0e-7 ≈ positions rtol =
            1.0e-12

        # three decades between ends that are no powers of ten, also where the
        # logarithms differ by a little less than three in floating point
        for low in (2, 5, 0.2, 0.808, 0.926, 0.936, 6.0e-7)
            positions, labels = log_ticks(low, 1000 * low)
            @test length(positions) == 3
            @test all(p -> isapprox(log10(p), round(log10(p)); atol = 1.0e-9), positions)
        end

        for (low, high) in
            ((0.01, 100), (1, 50), (1.0e-8, 1.0e-2), (2.0e-6, 6.0e-5), (3, 4), (1.5, 900))
            positions, labels = log_ticks(low, high)
            @test length(positions) == length(labels)
            @test issorted(positions)
            @test all(p -> low * (1 - 1.0e-9) <= p <= high * (1 + 1.0e-9), positions)
        end
        for (low, high) in ((0, 1), (-1, 1), (2, 2), (5, 1), (NaN, 1), (1, Inf))
            @test_throws ArgumentError log_ticks(low, high)
        end

        # two values of the ladder do not make a scale: such a range is ticked linearly
        @test first(log_ticks(1, 5)) ≈ [1, 2, 5]
        @test first(log_ticks(5, 20)) ≈ [5, 10, 20]
        for (low, high) in ((1.5, 6), (2, 5), (4, 12), (0.15, 0.6), (1.2, 1.9), (3, 4))
            positions, labels = log_ticks(low, high)
            # three to six linear ticks
            @test 3 <= length(positions) <= 6
            @test all(p -> low <= p <= high, positions)
            @test parse.(Float64, labels) ≈ positions rtol = 1.0e-12
        end

        # plain decimals of linear ticks far from unity: the digits of the ticks, every
        # label once, no binary expansion
        positions, labels = log_ticks(3.0e-10, 4.0e-10; style = :plain)
        @test positions ≈ [3.0e-10, 3.5e-10, 4.0e-10]
        @test labels == ["0.00000000030", "0.00000000035", "0.00000000040"]
        positions, labels = log_ticks(3.01e-7, 3.02e-7; style = :plain)
        @test allunique(labels)
        @test all(l -> startswith(l, "0.00000030"), labels)
        @test parse.(Float64, labels) ≈ positions rtol = 1.0e-12
        positions, labels = log_ticks(3.0e25, 4.0e25; style = :plain)
        @test allunique(labels)
        @test all(l -> occursin(r"^[34][0-9]0{24}$", l), labels)
        @test parse.(BigFloat, labels) ≈ positions rtol = 1.0e-12
        @test last(log_ticks(1000, 1005; style = :plain)) == last(log_ticks(1000, 1005))

        # an end within the tolerance of a power of ten keeps that decade
        @test first(log_ticks(1.0000000001e-3, 1)) ≈ [1.0e-3, 0.01, 0.1, 1]
        @test first(log_ticks(1, 999.9999999)) ≈ [1, 10, 100, 1000]
        @test first(log_ticks(1.0e20, 1.0e23)) ≈ [1.0e20, 1.0e21, 1.0e22, 1.0e23]
        # and the range may end at the largest float
        positions, labels = log_ticks(1.0e300, floatmax())
        @test positions ≈ 10.0 .^ (300:2:308)
        @test length(labels) == 5
        # six decades below the largest float: the infinite seventh is not a tick
        positions, labels = log_ticks(1.0e303, floatmax())
        @test positions ≈ 10.0 .^ (303:308)
        @test length(labels) == 6
        # linear ticks just below a power of ten: the mantissas stay in [1, 10)
        positions, labels = log_ticks(99910, 99990)
        @test all(p -> 99910 <= p <= 99990, positions)
        @test all(l -> occursin(r"^9\.99[0-9]*×10\^\{4\}$", l), flat.(labels))
        positions, labels = log_ticks(99.91, 99.99; style = :power)
        @test all(l -> l isa AbstractString && startswith(l, "99.9"), labels)

        # the pair is what an axis takes
        with_theme(theme_standard()) do
            fig = Figure(; size = canvas_size())
            ax = Axis(fig[1, 1]; yscale = log10, yticks = log_ticks(1.0e-8, 1.0e-2))
            lines!(ax, 1:7, 10.0 .^ (-8:-2))
            mktempdir() do dir
                @test isfile(save_figure(joinpath(dir, "log.pdf"), fig))
            end
        end
        # review fs-ticks-b: a very narrow range keeps distinct ticks and labels
        for high in (1.0 + 1.0e-9, 1.0 + 1.0e-13)
            positions, labels = log_ticks(1.0, high)
            @test allunique(positions)
            @test allunique(flat.(labels))
            # each label states its tick to within a hundredth of the step
            step = minimum(diff(positions))
            @test all(abs.(parse.(Float64, labels) .- positions) .<= 0.01 * step)
        end
        # review fs-ticks-fix-h: a range a few units in the last place wide (16 of them
        # at 8 are 2.8×10⁻¹⁴) keeps distinct positions and labels in ascending order
        for width in (2.0e-14, 5.0e-14, 1.0e-13)
            positions, labels = log_ticks(8.0, 8.0 + width)
            @test allunique(positions)
            @test issorted(positions)
            @test allunique(flat.(labels))
            parsed = parse.(Float64, labels)
            @test issorted(parsed)
            # each label within a tenth of a step of its tick (and a unit in the last
            # place of the tick, which the parsing of the label may add)
            step = minimum(diff(positions))
            @test all(abs.(parsed .- positions) .<= 0.1 * step + eps(8.0))
        end
        # the same just below a power of ten, where the nine digits read 10
        positions, labels = log_ticks(9.999999997, 9.9999999975)
        @test allunique(positions) && allunique(labels)
        step = minimum(diff(positions))
        @test all(abs.(parse.(Float64, labels) .- positions) .<= 0.1 * step + eps(10.0))
        @test all(label -> startswith(label, "9.99999999"), labels)
        @test_throws ArgumentError log_ticks(big"1e-400", big"1e-350")
        @test_throws ArgumentError log_ticks(1, big"1e400")

        # the rule of the tenth, judged without rounding: what a label states, read at
        # 1024 bits, against the tick itself and the smallest distance of two ticks
        stated(label) = begin
            text = replace(flat(label), '−' => '-')
            m = match(r"^(?:(-?[0-9.]+)×)?10\^\{(-?[0-9]+)\}$", text)
            m === nothing && return parse(BigFloat, text)
            mantissa =
                m.captures[1] === nothing ? big(1.0) : parse(BigFloat, m.captures[1])
            mantissa * big(10.0)^parse(Int, m.captures[2])
        end
        misstated(labels, ticks) = begin
            gap = minimum(abs(big(a) - big(b)) for a in ticks for b in ticks if a != b)
            maximum(
                abs(stated(label) - big(tick)) / gap for
                (label, tick) in zip(labels, ticks)
            )
        end
        faithful(labels, ticks) =
            allunique(flat.(labels)) && misstated(labels, ticks) <= big"0.1"
        setprecision(BigFloat, 1024) do
            # neighbouring floats: the division by the power of ten keeps them apart
            near = [nextfloat(1000.0), nextfloat(1000.0, 2)]
            @test FigureStandard.linear_labels(near, true) ==
                  ["1000.00000000000011", "1000.00000000000023"]
            @test faithful(FigureStandard.linear_labels(near, true), near)
            @test faithful(
                FigureStandard.linear_labels(vcat(1000.0, near), false),
                vcat(1000.0, near),
            )
            thousandths = multiplier_format(3)(near)
            @test allunique(thousandths)
            @test maximum(
                abs(1000 * stated(label) - big(tick)) / abs(big(near[2]) - big(near[1])) for
                (label, tick) in zip(thousandths, near)
            ) <= big"0.1"
            # a label is judged against its tick, not against the float nearest to what
            # it prints: 15 decimals would put these at 0.50 and 0.15 of their step
            for ticks in (
                [4.0 + 5 * eps(4.0), 4.0 + 6 * eps(4.0)],
                [1.0 + 5 * eps(1.0), 1.0 + 15 * eps(1.0)],
                [0.001, nextfloat(0.001)],
                [1000.0, 1000.0 + 30 * eps(1000.0), 1001.0],
            )
                @test faithful(FigureStandard.linear_labels(ticks, true), ticks)
                @test faithful(FigureStandard.linear_labels(ticks, false), ticks)
            end
            # steps of 1 to 1000 units in the last place, at magnitudes across the
            # range of the floats, in both styles
            for magnitude in (1.0, 4.0, 1000.0, 123456.789, 7.0e-192, 9.4e-238, 3.3e150),
                ulps in (1, 2, 3, 5, 10, 16, 17, 100, 1000),
                count in (2, 5),
                plain in (false, true)

                ticks = [magnitude + n * ulps * eps(magnitude) for n in 0:(count - 1)]
                @test faithful(FigureStandard.linear_labels(ticks, plain), ticks)
            end
            # just below a power of ten the decade is that of the labels: ×10²⁹⁹ for
            # ticks a few parts in 10¹⁴ below 10³⁰⁰, plain decimals below 100 and 0.1
            below = [1.0e300 * (1 - 4.0e-14), 1.0e300 * (1 - 1.0e-14)]
            labels = FigureStandard.linear_labels(below, false)
            @test all(label -> endswith(flat(label), "×10^{299}"), labels)
            @test all(label -> startswith(flat(label), "9.999999999999"), labels)
            @test faithful(labels, below)
            # the decade below 100 is 10¹, which is never shown: plain decimals
            below = [prevfloat(100.0, 2), prevfloat(100.0)]
            labels = FigureStandard.linear_labels(below, false)
            @test all(label -> label isa String && startswith(label, "99.9999"), labels)
            @test faithful(labels, below)
            # the decade below 0.1 is 10⁻²
            below = [prevfloat(0.1, 2), prevfloat(0.1)]
            labels = FigureStandard.linear_labels(below, false)
            @test all(label -> endswith(flat(label), "×10^{−2}"), labels)
            @test faithful(labels, below)
        end
        # a value that is not finite takes no part: the finite ticks keep their labels
        @test multiplier_format(0)([1.0, 1.0000000001, Inf]) ==
              ["1.0000000000", "1.0000000001", "Inf"]
        @test multiplier_format(0)([1.0, 1.0000000001, NaN])[1:2] ==
              ["1.0000000000", "1.0000000001"]
        # ranges 6 to 30 units in the last place wide: every tick inside its range,
        # the steps even
        for k in 1:20, w in 6:30
            lo, hi = 8.0 + k * eps(8.0), 8.0 + (k + w) * eps(8.0)
            positions, labels = log_ticks(lo, hi)
            @test all(p -> lo <= p <= hi, positions)
            steps = diff(positions)
            @test isempty(steps) || maximum(steps) <= 1.5 * minimum(steps)
            @test allunique(flat.(labels))
        end
    end

    @testset "Multiplier of a linear axis" begin
        @test axis_multiplier(2.0e-4, 8.0e-4) == -4
        @test axis_multiplier(-3.0e5, 2.0e5) == 5
        @test axis_multiplier(0, 12000) == 4
        @test axis_multiplier(0, 9.9e-4) == -4
        @test axis_multiplier(-2.0e-7, 1.0e-8) == -7
        # values that read well as they are take none; ×10⁰ and ×10¹ never appear
        @test axis_multiplier(0, 50) == 0
        @test axis_multiplier(0, 5) == 0
        @test axis_multiplier(0.002, 0.009) == 0
        @test axis_multiplier(0, 9999) == 0
        @test axis_multiplier(-1, 1) == 0
        @test axis_multiplier(0, 0) == 0
        for low in (-3.0e5, 0.0, 1.0e-9), high in (2.0e-4, 0.5, 7.0, 42.0, 3.0e5, 6.0e9)
            @test !(axis_multiplier(low, high) in (1,))
        end
        @test_throws ArgumentError axis_multiplier(NaN, 1)
        @test_throws ArgumentError axis_multiplier(0, Inf)

        @test flat(multiplier_label(-4)) == "×10^{−4}"
        @test flat(multiplier_label(5)) == "×10^{5}"
        @test multiplier_label(-4) isa Makie.RichText
        @test_throws ArgumentError multiplier_label(0)
        @test_throws ArgumentError multiplier_label(1)

        @test multiplier_format(-4)([2.0e-4, 4.0e-4, 6.0e-4]) == ["2", "4", "6"]
        @test multiplier_format(-4)([2.5e-4, 5.0e-4]) == ["2.5", "5.0"]
        @test multiplier_format(5)([-3.0e5, 0.0, 1.5e5]) == ["−3.0", "0.0", "1.5"]
        @test multiplier_format(0)([0.0, 0.25, 0.5]) == ["0.00", "0.25", "0.50"]
        @test multiplier_format(0)([-20.0, 0.0, 20.0]) == ["−20", "0", "20"]
        @test multiplier_format(-4)(Float64[]) == String[]
        # as many decimals as tell the values apart, up to nine
        @test multiplier_format(0)([1.0, 1.0000001]) == ["1.0000000", "1.0000001"]
        @test allunique(multiplier_format(-3)([1.00001e-3, 1.00002e-3, 1.00003e-3]))
        # a zero carries no sign, whether it is one or rounds to one
        @test multiplier_format(0)([-0.0, 0.5]) == ["0.0", "0.5"]
        @test multiplier_format(0)([-1.0e-17, 1.0, 2.0]) == ["0", "1", "2"]
        @test multiplier_format(-4)([-5.0e-21, 2.5e-4]) == ["0.0", "2.5"]
        # binary noise in the scaled values does not reach the labels
        @test multiplier_format(-4)([1.0e-4, 2.0e-4, 3.0000000000000003e-4]) ==
              ["1", "2", "3"]
        @test multiplier_format(-1)([0.1, 0.2, 0.30000000000000004]) == ["1", "2", "3"]
        # review fs-ticks-b (2026-12-02); expected values derived by hand
        # F1: a power of ten that is no normal float is divided out in two steps;
        # 5.0e-324 is 2⁻¹⁰⁷⁴ = 4.9406564584124654e-324
        tiny = multiplier_format(axis_multiplier(0, 5.0e-324))([0.0, 5.0e-324])
        @test !any(l -> occursin("NaN", l) || occursin("Inf", l), tiny)
        @test startswith(tiny[2], "4.94")
        # 3.0e-322 is stored as 61 × 2⁻¹⁰⁷⁴ = 3.0138e-322, 4.0e-322 as 81 × 2⁻¹⁰⁷⁴ =
        # 4.0019e-322; the labels show those values, not the 1.2 % error of 10.0^-322
        sub = flat.(FigureStandard.linear_labels([3.0e-322, 3.5e-322, 4.0e-322], false))
        @test startswith(sub[1], "3.01") && startswith(sub[3], "4.00")
        @test all(l -> endswith(l, "×10^{−322}"), sub)
        # F3: ticks closer than the tolerance still get distinct labels
        @test multiplier_format(0)([
            8.0,
            8.000000005,
            8.00000001,
            8.000000015,
            8.00000002,
        ]) == ["8.000000000", "8.000000005", "8.000000010", "8.000000015", "8.000000020"]
        @test multiplier_format(0)([
            8000.0,
            8000.000005,
            8000.00001,
            8000.000015,
            8000.00002,
        ]) == ["8000.000000", "8000.000005", "8000.000010", "8000.000015", "8000.000020"]
        @test FigureStandard.linear_labels(
            [8.0, 8.000000005, 8.00000001, 8.000000015, 8.00000002],
            true,
        ) == ["8.000000000", "8.000000005", "8.000000010", "8.000000015", "8.000000020"]
        # F2: the near-power margin of the decade, as documented
        @test FigureStandard.decade_exponent(1000.0) == 3
        @test FigureStandard.decade_exponent(99999.9) == 4
        @test FigureStandard.decade_exponent(99999.99999999) == 5
        # F5: values beyond the range of Float64
        @test_throws ArgumentError axis_multiplier(0, big"1e400")
        @test axis_multiplier(0, big"1e-400") == 0
        # values within binary noise of each other are one tick and may share a label
        @test multiplier_format(0)([-1.0e-17, 0.0, 1.0]) == ["0", "0", "1"]
        # review fs-ticks-fix: 1.0e-322 is stored as 20 × 2⁻¹⁰⁷⁴ = 9.8813129168e-323, a
        # decade below the literal; the label states the stored value, mantissa above one
        @test flat.(FigureStandard.linear_labels([1.0e-322], false)) ==
              ["9.88131292×10^{−323}"]
        # within the label tolerance below a decade the tick takes that decade, so no
        # mantissa prints as 10: 99999.99999 is 10⁻¹⁰ below 10⁵, 99999.999 is 10⁻⁸ below
        @test FigureStandard.decade_exponent(99999.99999) == 5
        @test FigureStandard.decade_exponent(99999.999) == 4
        @test flat.(FigureStandard.linear_labels([5.0e4, 99999.99999], false)) ==
              ["0.5×10^{5}", "1.0×10^{5}"]
        # ticks that share a label at nine decimals get more
        @test multiplier_format(0)([1.0, 1.0000000001]) == ["1.0000000000", "1.0000000001"]
        # around the smallest normal float: 10.0^-308 is subnormal, 10.0^-307 is not
        @test multiplier_format(-308)([1.0e-308, 2.0e-308]) == ["1", "2"]
        @test multiplier_format(-307)([1.0e-307, 2.0e-307]) == ["1", "2"]
        @test multiplier_format(308)([1.0e308]) == ["1"]
        @test_throws ArgumentError multiplier_format(309)
        @test_throws ArgumentError multiplier_format(-325)
        # the magnitude is taken after the conversion to Float64
        @test axis_multiplier(typemin(Int), 0) == 18
        @test axis_multiplier(typemin(Int) // 1, 0) == 18
        @test_throws ArgumentError multiplier_format(1)
        # review fs-ticks-fix-h (2026-12-04); expected values derived by hand.
        # The decade is decided on the nine digits a label prints: 9.99999999 keeps its
        # decade, 9.999999996 reads 10.0000000 and takes the next one
        @test FigureStandard.decade_exponent(9.99999999e35) == 35
        @test FigureStandard.decade_exponent(9.999999996e35) == 36
        @test flat.(FigureStandard.linear_labels([5.0e35, 9.99999999e35], false)) ==
              ["5.00000000×10^{35}", "9.99999999×10^{35}"]
        @test flat.(FigureStandard.linear_labels([5.0e35, 9.999999996e35], false)) ==
              ["0.5×10^{36}", "1.0×10^{36}"]
        # at every magnitude the largest mantissa prints within [1, 10) and the label
        # states its tick to nine digits
        mantissa_and_exponent(label) = begin
            m = match(r"^(?:([0-9.]+)×)?10\^\{(−?[0-9]+)\}$", label)
            m === nothing && return (parse(Float64, label), 0)
            mantissa = m.captures[1] === nothing ? 1.0 : parse(Float64, m.captures[1])
            (mantissa, parse(Int, replace(m.captures[2], "−" => "-")))
        end
        for k in -300:25:300,
            digits in (
                "9.99999999",
                "9.999999994",
                "9.999999995",
                "9.999999996",
                "9.9999999999",
                "1.0",
                "1.00000001",
                "2.5",
            )

            v = parse(Float64, "$(digits)e$k")
            labels = flat.(FigureStandard.linear_labels([v / 2, v], false))
            mantissa, exponent = mantissa_and_exponent(last(labels))
            if exponent == 0
                # a decade of 10⁻¹, 10⁰ or 10¹ is written out
                @test isapprox(mantissa, v; rtol = 1.0e-8)
            else
                @test 1 <= mantissa < 10
                @test isapprox(big(mantissa) * big(10.0)^exponent, big(v); rtol = 1.0e-8)
            end
        end
        # review fs-ticks-r3 (2026-12-05): two ticks 5×10⁻¹⁰ apart just below ten agree
        # in nine digits, read 10.00000000 there, and need ten decimals: each keeps its
        # own value, and the larger is not labelled as the power of ten
        @test FigureStandard.linear_labels([9.999999997, 9.9999999975], true) ==
              ["9.9999999970", "9.9999999975"]
        @test flat.(
            FigureStandard.linear_labels([9.999999997e35, 9.9999999975e35], false),
        ) == ["9.9999999970×10^{35}", "9.9999999975×10^{35}"]
        # a label lies within a tenth of the smallest tick distance of its tick: eight
        # decimals would tell these two apart and misstate each by a third of a step
        @test multiplier_format(0)([1.000000004, 1.000000016]) ==
              ["1.000000004", "1.000000016"]
        @test FigureStandard.drop_common_zeros(["0.50", "1.00"]) == ["0.5", "1.0"]
        @test FigureStandard.drop_common_zeros(["1.0"]) == ["1"]
        @test FigureStandard.drop_common_zeros(["5", "10"]) == ["5", "10"]
        @test FigureStandard.drop_common_zeros(["0.25", "1.50"]) == ["0.25", "1.50"]
        @test FigureStandard.drop_common_zeros(String[]) == String[]
        # a range 20 units in the last place wide near 0.001, which takes no multiplier:
        # 0.001 is stored as 0.00100000000000000002…, the other end 4.3368e-18 above it;
        # the labels first differ at the eighteenth decimal
        @test multiplier_format(0)([0.001, 0.001 + 20 * eps(0.001)]) ==
              ["0.001000000000000000", "0.001000000000000004"]
        # a printed label is its value rounded at the decimals shown
        for values in (
            [0.1, 0.2, 0.30000000000000004],
            [1.0, 1.5, 2.0],
            [0.0, 1234.5, 2469.0],
            [-7.25, -3.625, 0.0],
            [0.001, 0.0015, 0.002],
        )
            labels = multiplier_format(0)(values)
            shown = [occursin('.', l) ? length(last(split(l, '.'))) : 0 for l in labels]
            @test allequal(shown)
            parsed = parse.(Float64, replace.(labels, "−" => "-"))
            @test all(abs.(parsed .- values) .<= 0.5 * 10.0^(-first(shown)))
            @test allunique(labels)
        end

        # as tick format of an axis
        with_theme(theme_standard()) do
            fig = Figure(; size = canvas_size())
            exponent = axis_multiplier(0, 8.0e-4)
            ax = Axis(fig[1, 1]; ytickformat = multiplier_format(exponent))
            lines!(ax, 0:8, (0:8) .* 1.0e-4)
            Label(fig[1, 1, Top()], multiplier_label(exponent); halign = :left)
            mktempdir() do dir
                @test isfile(save_figure(joinpath(dir, "linear.pdf"), fig))
            end
        end
    end

    include("gallery_tests.jl")
end
