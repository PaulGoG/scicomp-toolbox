# Tests of the gallery: its configuration, its registry, the command line, and an export
# of every figure, read back with Poppler. The module is included by runtests.jl.

"Gallery settings of a configuration written as TOML text."
gallery_settings(text) = Gallery.validate_settings(TOML.parse(text))

"Run the gallery command line and return its status and what it printed."
function gallery_main(args...; kwargs...)
    io = IOBuffer()
    status = Gallery.main(String[args...]; io, kwargs...)
    return (status, String(take!(io)))
end

@testset "Gallery" begin
    shipped = joinpath(dirname(@__DIR__), "config.toml")
    names = [
        "time-series",
        "scaling",
        "spectrum",
        "parameter-plane",
        "state-chart",
        "field",
        "corner",
    ]

    @testset "Configuration" begin
        defaults = Gallery.validate_settings(Dict{String, Any}())
        @test defaults.single_mm == 86.0
        @test defaults.double_mm == 178.0
        @test defaults.min_font_pt == 7.0
        @test defaults.dpi == 300
        @test defaults.seed == 20261127
        @test defaults.format == "pdf"
        # the shipped file states the defaults
        loaded = Gallery.load_settings(shipped)
        for field in fieldnames(Gallery.Settings)
            @test getfield(loaded, field) == getfield(defaults, field)
        end
        custom = gallery_settings("""
            [print]
            single_mm = 90
            dpi = 600
            [output]
            format = "svg"
            """)
        @test custom.single_mm === 90.0
        @test custom.dpi == 600
        @test custom.format == "svg"
        @test custom.double_mm == 178.0

        invalid = [
            ("[plot]\nwidth = 1", "[plot]"),
            ("[print]\nwidth_mm = 86.0", "[print].width_mm"),
            ("[data]\nseeds = 1", "[data].seeds"),
            ("[output]\ndpi = 300", "[output].dpi"),
            ("[print]\nsingle_mm = \"86\"", "[print].single_mm"),
            ("[print]\nsingle_mm = true", "[print].single_mm"),
            ("[print]\nsingle_mm = 39.9", "[print].single_mm"),
            ("[print]\ndouble_mm = 400.1", "[print].double_mm"),
            ("[print]\nmin_font_pt = 0", "[print].min_font_pt"),
            ("[print]\nmin_font_pt = 24.5", "[print].min_font_pt"),
            ("[print]\ndpi = 300.5", "[print].dpi"),
            ("[print]\ndpi = 71", "[print].dpi"),
            ("[print]\ndpi = 2401", "[print].dpi"),
            ("[print]\ndpi = false", "[print].dpi"),
            ("[data]\nseed = -1", "[data].seed"),
            ("[data]\nseed = 1.5", "[data].seed"),
            ("[output]\nformat = \"jpg\"", "[output].format"),
            ("[output]\nformat = 3", "[output].format"),
            ("print = 3", "[print]"),
        ]
        for (text, key) in invalid
            err = try
                gallery_settings(text)
                nothing
            catch caught
                caught
            end
            @test err isa ArgumentError
            err isa ArgumentError && @test occursin(key, err.msg)
        end
        # the bounds themselves are allowed
        wide = "[print]\nsingle_mm = 400\ndouble_mm = 400"
        @test gallery_settings(wide).double_mm == 400.0
        @test gallery_settings(wide * "\nmin_font_pt = 24").min_font_pt == 24.0
        @test gallery_settings("[print]\nsingle_mm = 40\nmin_font_pt = 3").single_mm == 40.0
        @test gallery_settings("[print]\ndpi = 72\n[data]\nseed = 0").seed == 0
        @test gallery_settings("[print]\ndpi = 2400").dpi == 2400

        # widths and floor together: the figures are drawn for a font size of at most 34
        # canvas units, and a configuration that asks for more is refused
        for text in (
            "[print]\nsingle_mm = 60",
            "[print]\nmin_font_pt = 7.5",
            "[print]\ndouble_mm = 100",
            "[print]\nsingle_mm = 40",
            "[print]\nmin_font_pt = 24",
        )
            err = try
                gallery_settings(text)
                nothing
            catch caught
                caught
            end
            @test err isa ArgumentError
            err isa ArgumentError && @test occursin("font size", err.msg)
        end
        @test gallery_settings("[print]\nsingle_mm = 82").single_mm == 82.0
        @test gallery_settings("[print]\nmin_font_pt = 5").min_font_pt == 5.0

        mktempdir() do dir
            @test_throws ArgumentError Gallery.load_settings(joinpath(dir, "missing.toml"))
            broken = joinpath(dir, "broken.toml")
            write(broken, "[print\nsingle_mm = 86")
            @test_throws ArgumentError Gallery.load_settings(broken)
        end
    end

    @testset "Registry" begin
        settings = Gallery.load_settings(shipped)
        @test [figure.name for figure in Gallery.FIGURES] == names
        canvases = Dict(
            "time-series" => (1200, 1130),
            "scaling" => (900, 780),
            "spectrum" => (900, 780),
            "parameter-plane" => (900, 600),
            "state-chart" => (1200, 600),
            "field" => (900, 600),
            "corner" => (900, 900),
        )
        double = ("time-series", "state-chart", "corner")
        for figure in Gallery.FIGURES
            @test figure.canvas == canvases[figure.name]
            @test figure.column == (figure.name in double ? :double : :single)
            @test !isempty(figure.description)
            width_mm = figure.name in double ? 178.0 : 86.0
            @test Gallery.column_width(figure, settings) == width_mm
            # the smallest text of the theme prints at the floor or above it
            fontsize = Gallery.fontsize_of(figure, settings)
            @test fontsize >= 26
            @test 0.8 * fontsize * pt_per_unit(figure.canvas[1], width_mm) >= 7 - 1.0e-9
        end
    end

    @testset "Equal scales fill the axis" begin
        # the x-range of the two planes follows from the shape of the axis: one unit of
        # x is as long as one unit of y
        settings = Gallery.load_settings(shipped)
        for figure in Gallery.FIGURES
            figure.name in ("parameter-plane", "field") || continue
            fontsize = Gallery.fontsize_of(figure, settings)
            with_theme(theme_standard(; fontsize)) do
                fig = figure.draw(
                    Gallery.StableRNG(settings.seed),
                    standard_sizes(; fontsize),
                )
                ax = first(block for block in fig.content if block isa Axis)
                width, height = ax.scene.viewport[].widths
                limits = ax.finallimits[]
                @test width / height ≈ limits.widths[1] / limits.widths[2] rtol = 1.0e-3
                # and the axis takes most of the canvas
                @test width * height > 0.45 * prod(figure.canvas)
            end
        end
    end

    @testset "Command line" begin
        status, listing = gallery_main("--list")
        @test status == 0
        lines = split(strip(listing), '\n')
        @test length(lines) == 7
        @test all(occursin(name, line) for (name, line) in zip(names, lines))
        status, help = gallery_main("--help")
        @test status == 0
        @test occursin("--out-dir", help)
        mktempdir() do dir
            for args in (
                String[],
                ["--out-dir"],
                ["--out-dir", dir, "--format"],
                ["--out-dir", dir, "--format", "jpg"],
                ["--out-dir", dir, "--only", "nothing-of-the-kind"],
                ["--out-dir", dir, "--bogus"],
                ["--out-dir", dir, "--config", joinpath(dir, "missing.toml")],
            )
                @test_throws ArgumentError gallery_main(args...)
            end
            # a refused call has drawn nothing
            @test isempty(readdir(dir))
        end
    end

    @testset "Export of every figure" begin
        mktempdir() do dir
            out = joinpath(dir, "gallery")
            before = Makie.theme(:fontsize)[]
            status, printed = gallery_main("--out-dir", out)
            @test status == 0
            @test Makie.theme(:fontsize)[] == before
            @test sort(readdir(out)) == sort(names .* ".pdf")
            report = split(strip(printed), '\n')
            @test length(report) == 7
            settings = Gallery.load_settings(shipped)
            for (figure, line) in zip(Gallery.FIGURES, report)
                path = joinpath(out, figure.name * ".pdf")
                @test startswith(line, figure.name)
                @test endswith(line, path)
                width_mm = Gallery.column_width(figure, settings)
                width, height = pdf_page_size(path)
                @test width ≈ points(width_mm) atol = 0.5
                @test height ≈ points(width_mm) * figure.canvas[2] / figure.canvas[1] atol =
                    0.5
                fonts = pdf_fonts(path)
                @test !isempty(fonts)
                @test all(font -> occursin("NewCM", font.name), fonts)
                @test all(font -> font.embedded && font.subset, fonts)
            end

            # the same data on every run: the figures are drawn from the configured seed
            again = joinpath(dir, "again")
            gallery_main("--out-dir", again, "--only", "scaling", "--format", "png")
            gallery_main("--out-dir", again, "--only", "scaling", "--format", "png")
            @test sort(readdir(again)) == ["scaling.png", "scaling_#1.png"]
            @test read(joinpath(again, "scaling.png")) ==
                  read(joinpath(again, "scaling_#1.png"))

            # selection, format and a configuration of one's own
            config = joinpath(dir, "config.toml")
            write(config, "[print]\nsingle_mm = 120.0\n[output]\nformat = \"png\"\n")
            chosen = joinpath(dir, "chosen")
            status, printed =
                gallery_main("--out-dir", chosen, "--only", "field", "--config", config)
            @test status == 0
            @test readdir(chosen) == ["field.png"]
            @test png_pixels(joinpath(chosen, "field.png")) == (3600, 2400)
            status, printed = gallery_main(
                "--out-dir",
                chosen,
                "--only",
                "scaling",
                "--only",
                "field",
                "--config",
                config,
                "--format",
                "pdf",
            )
            @test sort(readdir(chosen)) == ["field.pdf", "field.png", "scaling.pdf"]
            @test first(pdf_page_size(joinpath(chosen, "scaling.pdf"))) ≈ points(120) atol =
                0.5
        end
    end
end
