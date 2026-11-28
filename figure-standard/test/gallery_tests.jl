# Tests of the gallery: its configuration, its registry, the command line, an export of
# every figure, read back with Poppler, and the images of the documentation page against
# their record. The module is included by runtests.jl.

"Gallery settings of a configuration written as TOML text."
gallery_settings(text) = Gallery.validate_settings(TOML.parse(text))

"Run the gallery command line and return its status and what it printed."
function gallery_main(args...; kwargs...)
    io = IOBuffer()
    status = Gallery.main(String[args...]; io, kwargs...)
    return (status, String(take!(io)))
end

"The figure of the registry called `name`."
gallery_figure(name) = only(figure for figure in Gallery.FIGURES if figure.name == name)

"The first axis of a figure."
first_axis(fig) = first(block for block in fig.content if block isa Axis)

@testset "Gallery" begin
    tool = dirname(@__DIR__)
    shipped = joinpath(tool, "config.toml")
    names = [
        "time-series",
        "scaling",
        "spectrum",
        "parameter-plane",
        "state-chart",
        "field",
        "corner",
    ]
    # the two figures with equal scales on both axes: their canvas follows the panel
    fitted = ("parameter-plane", "field")

    @testset "Configuration" begin
        defaults = Gallery.validate_settings(Dict{String, Any}())
        @test fieldnames(Gallery.Settings) == (:width_mm, :dpi, :seed, :format)
        @test defaults.width_mm == 165.0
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
            width_mm = 86
            dpi = 600
            [output]
            format = "svg"
            """)
        @test custom.width_mm === 86.0
        @test custom.dpi == 600
        @test custom.format == "svg"
        @test custom.seed == 20261127

        invalid = [
            ("[plot]\nwidth = 1", "[plot]"),
            ("[print]\nsingle_mm = 86.0", "[print].single_mm"),
            ("[print]\nmin_font_pt = 7.0", "[print].min_font_pt"),
            ("[data]\nseeds = 1", "[data].seeds"),
            ("[output]\ndpi = 300", "[output].dpi"),
            ("[print]\nwidth_mm = \"86\"", "[print].width_mm"),
            ("[print]\nwidth_mm = true", "[print].width_mm"),
            ("[print]\nwidth_mm = 39.9", "[print].width_mm"),
            ("[print]\nwidth_mm = 400.1", "[print].width_mm"),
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
        @test gallery_settings("[print]\nwidth_mm = 40").width_mm == 40.0
        @test gallery_settings("[print]\nwidth_mm = 400").width_mm == 400.0
        @test gallery_settings("[print]\ndpi = 72\n[data]\nseed = 0").seed == 0
        @test gallery_settings("[print]\ndpi = 2400").dpi == 2400

        mktempdir() do dir
            @test_throws ArgumentError Gallery.load_settings(joinpath(dir, "missing.toml"))
            broken = joinpath(dir, "broken.toml")
            write(broken, "[print\nwidth_mm = 86")
            @test_throws ArgumentError Gallery.load_settings(broken)
        end
    end

    @testset "Registry" begin
        settings = Gallery.load_settings(shipped)
        @test [figure.name for figure in Gallery.FIGURES] == names
        @test fieldnames(Gallery.GalleryFigure) == (:name, :description, :canvas, :draw)
        canvases = Dict(
            "time-series" => (1200, 1130),
            "scaling" => (900, 780),
            "spectrum" => (900, 780),
            "parameter-plane" => (900, 600),
            "state-chart" => (1200, 600),
            "field" => (900, 600),
            "corner" => (900, 900),
        )
        sizes = standard_sizes()
        for figure in Gallery.FIGURES
            @test figure.canvas == canvases[figure.name]
            @test !isempty(figure.description)
            # at the shipped width the smallest text of the theme prints above 7 pt
            @test sizes.annotation * pt_per_unit(figure.canvas[1], settings.width_mm) >= 7
        end
    end

    @testset "Every figure at the standard layout" begin
        settings = Gallery.load_settings(shipped)
        sizes = standard_sizes()
        with_theme(theme_standard()) do
            for figure in Gallery.FIGURES
                fig = figure.draw(Gallery.StableRNG(settings.seed), sizes)
                width, height = size(fig.scene)
                # the width of the canvas is that of the registry; so is the height,
                # unless the canvas follows a panel with equal scales
                @test width == figure.canvas[1]
                figure.name in fitted || @test height == figure.canvas[2]
                # base text at the font size of the layout, nothing set below the
                # annotation size
                axes = [block for block in fig.content if block isa Axis]
                @test !isempty(axes)
                if figure.name != "corner"
                    @test all(ax -> ax.xlabelsize[] == 26 && ax.ylabelsize[] == 26, axes)
                    @test all(ax -> ax.xticklabelsize[] == 22, axes)
                end
                legends = [block for block in fig.content if block isa Legend]
                @test all(legend -> legend.labelsize[] == 26, legends)
                # no legend reaches beyond the canvas
                for legend in legends
                    box = legend.layoutobservables.computedbbox[]
                    @test box.origin[1] >= 0
                    @test box.origin[1] + box.widths[1] <= width
                    @test box.origin[2] >= 0
                    @test box.origin[2] + box.widths[2] <= height
                end
                if figure.name == "corner"
                    # the titles of the marginals: three of them, their minus signs set
                    # as such
                    titles = [flat(ax.title[]) for ax in axes if !isempty(flat(ax.title[]))]
                    @test length(titles) == 3
                    @test all(title -> !occursin('-', title), titles)
                    @test any(title -> occursin('−', title), titles)
                end
            end
        end
    end

    @testset "Equal scales: the canvas follows the panel" begin
        settings = Gallery.load_settings(shipped)
        with_theme(theme_standard()) do
            for name in fitted
                figure = gallery_figure(name)
                fig = figure.draw(Gallery.StableRNG(settings.seed), standard_sizes())
                ax = first_axis(fig)
                width, height = ax.scene.viewport[].widths
                limits = ax.finallimits[]
                # one unit of x is as long as one unit of y
                @test width / height ≈ limits.widths[1] / limits.widths[2] rtol = 5.0e-3
                # and the panel takes most of the canvas
                @test width * height > 0.55 * prod(size(fig.scene))
            end

            # the plane is square and symmetric about zero, with the data inside
            plane = gallery_figure("parameter-plane").draw(
                Gallery.StableRNG(settings.seed),
                standard_sizes(),
            )
            limits = first_axis(plane).finallimits[]
            @test limits.widths[1] ≈ limits.widths[2]
            @test limits.origin[1] ≈ -limits.widths[1] / 2
            @test limits.origin[2] ≈ -limits.widths[2] / 2
            # no tick at the end of an axis, where the common factor stands
            ticks = first_axis(plane).yticks[]
            @test maximum(abs, ticks) < limits.widths[2] / 2
            @test size(plane.scene)[2] > 800

            # the field keeps the three-to-two shape of its domain
            field = gallery_figure("field").draw(
                Gallery.StableRNG(settings.seed),
                standard_sizes(),
            )
            limits = first_axis(field).finallimits[]
            @test limits.widths[1] / limits.widths[2] ≈ 1.5
            bar = only(block for block in field.content if block isa Colorbar)
            box = first_axis(field).scene.viewport[]
            # the colour bar is as high as the axis
            @test bar.layoutobservables.computedbbox[].widths[2] ≈ box.widths[2] atol = 1
        end
    end

    @testset "Command line" begin
        status, listing = gallery_main("--list")
        @test status == 0
        lines = split(strip(listing), '\n')
        @test length(lines) == 7
        @test all(occursin(name, line) for (name, line) in zip(names, lines))
        @test occursin("1200 × 1130", lines[1])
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
            for (figure, line) in zip(Gallery.FIGURES, report)
                path = joinpath(out, figure.name * ".pdf")
                @test startswith(line, figure.name)
                @test endswith(line, path)
                @test occursin("165.0 mm", line)
                # every figure at the one printed width
                width, height = pdf_page_size(path)
                @test width ≈ points(165) atol = 0.5
                if !(figure.name in fitted)
                    @test height ≈ points(165) * figure.canvas[2] / figure.canvas[1] atol =
                        0.5
                end
                fonts = pdf_fonts(path)
                @test !isempty(fonts)
                @test all(font -> occursin("NewCM", font.name), fonts)
                @test all(font -> font.embedded && font.subset, fonts)
            end
            # the square plane is about as high as it is wide
            width, height = pdf_page_size(joinpath(out, "parameter-plane.pdf"))
            @test 0.9 < height / width < 1.1

            # the same data on every run: the figures are drawn from the configured seed
            again = joinpath(dir, "again")
            gallery_main("--out-dir", again, "--only", "scaling", "--format", "png")
            gallery_main("--out-dir", again, "--only", "scaling", "--format", "png")
            @test sort(readdir(again)) == ["scaling.png", "scaling_#1.png"]
            @test read(joinpath(again, "scaling.png")) ==
                  read(joinpath(again, "scaling_#1.png"))
            @test png_pixels(joinpath(again, "scaling.png")) == (3600, 3120)
            @test png_width_mm(joinpath(again, "scaling.png")) ≈ 165 atol = 0.05

            # selection, format and a configuration of one's own
            config = joinpath(dir, "config.toml")
            write(config, "[print]\nwidth_mm = 120.0\n[output]\nformat = \"png\"\n")
            chosen = joinpath(dir, "chosen")
            status, printed =
                gallery_main("--out-dir", chosen, "--only", "spectrum", "--config", config)
            @test status == 0
            @test readdir(chosen) == ["spectrum.png"]
            @test png_pixels(joinpath(chosen, "spectrum.png")) == (3600, 3120)
            @test occursin("120.0 mm", printed)
            status, printed = gallery_main(
                "--out-dir",
                chosen,
                "--only",
                "scaling",
                "--only",
                "spectrum",
                "--config",
                config,
                "--format",
                "pdf",
            )
            @test sort(readdir(chosen)) == ["scaling.pdf", "spectrum.pdf", "spectrum.png"]
            @test first(pdf_page_size(joinpath(chosen, "scaling.pdf"))) ≈ points(120) atol =
                0.5
        end
    end

    @testset "Image of a documentation page" begin
        settings = Gallery.load_settings(shipped)
        # the requested width in pixels, an existing file replaced
        mktempdir() do dir
            figure = gallery_figure("scaling")
            path = Gallery.render_page_image(figure, settings, dir; width_px = 600)
            @test path == joinpath(dir, "scaling.png")
            @test png_pixels(path) == (600, 520)
            Gallery.render_page_image(figure, settings, dir; width_px = 300)
            @test readdir(dir) == ["scaling.png"]
            @test png_pixels(path) == (300, 260)
            for width_px in (0, -600)
                @test_throws ArgumentError Gallery.render_page_image(
                    figure,
                    settings,
                    dir;
                    width_px,
                )
            end
        end
    end
end
