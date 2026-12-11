# Tests of the gallery: its configuration, its registry, the command line, an export of
# every figure, read back with Poppler, the images of the gallery page against their
# record, and the function that draws them and writes the record. The module is included
# by runtests.jl.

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

"""
Font sizes of every text plot of a scene and of the scenes and plots below it that is
visible and holds text; the label plot of a contour without labels is neither.
"""
function text_sizes!(sizes::Vector{Float64}, plot::Makie.AbstractPlot)
    if plot isa Makie.Text && plot.visible[] && !isempty(plot.text[])
        append!(sizes, Float64[plot.fontsize[]...])
    end
    foreach(child -> text_sizes!(sizes, child), plot.plots)
    return sizes
end
function text_sizes!(sizes::Vector{Float64}, scene::Makie.Scene)
    foreach(plot -> text_sizes!(sizes, plot), scene.plots)
    foreach(child -> text_sizes!(sizes, child), scene.children)
    return sizes
end
text_sizes(fig) = text_sizes!(Float64[], fig.scene)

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
        "comparison",
    ]
    # the two figures with equal scales on both axes: their canvas follows the panel
    fitted = ("parameter-plane", "field")

    @testset "Configuration" begin
        defaults = Gallery.validate_settings(Dict{String, Any}())
        @test fieldnames(Gallery.Settings) == (:dpi, :max_megapixels, :seed, :format)
        @test defaults.dpi == 300
        @test defaults.max_megapixels == 100.0
        @test defaults.seed == 20261127
        @test defaults.format == "pdf"
        # the shipped file states the defaults
        loaded = Gallery.load_settings(shipped)
        for field in fieldnames(Gallery.Settings)
            @test getfield(loaded, field) == getfield(defaults, field)
        end
        custom = gallery_settings("""
            [print]
            dpi = 600
            [output]
            format = "svg"
            """)
        @test custom.dpi == 600
        @test custom.format == "svg"
        @test custom.seed == 20261127

        invalid = [
            ("[plot]\nwidth = 1", "[plot]"),
            ("[print]\nsingle_mm = 86.0", "[print].single_mm"),
            ("[print]\nmin_font_pt = 7.0", "[print].min_font_pt"),
            ("[data]\nseeds = 1", "[data].seeds"),
            ("[output]\ndpi = 300", "[output].dpi"),
            # every figure is exported at the width of its canvas: no width to configure
            ("[print]\nwidth_mm = 165.0", "[print].width_mm"),
            ("[print]\ndpi = 300.5", "[print].dpi"),
            ("[print]\ndpi = 71", "[print].dpi"),
            ("[print]\ndpi = 2401", "[print].dpi"),
            ("[print]\ndpi = false", "[print].dpi"),
            ("[print]\nmax_megapixels = 0", "[print].max_megapixels"),
            ("[print]\nmax_megapixels = 1000.5", "[print].max_megapixels"),
            ("[print]\nmax_megapixels = \"100\"", "[print].max_megapixels"),
            # a PNG larger than the threshold: the canvas of 1200 units is 173.33 mm
            # wide in print, 16378 px across at 2400 dpi, 295 megapixels at 1.1 times that
            # in height
            ("[print]\ndpi = 2400\n[output]\nformat = \"png\"", "[print].max_megapixels"),
            (
                "[print]\ndpi = 600\nmax_megapixels = 18\n[output]\nformat = \"png\"",
                "[print].max_megapixels",
            ),
            ("[data]\nseed = -1", "[data].seed"),
            ("[data]\nseed = 1.5", "[data].seed"),
            # TOML reads these as Int128 and UInt64: within ">= 0", outside Int64
            ("[data]\nseed = 9223372036854775808", "[data].seed"),
            ("[data]\nseed = 0x8000000000000000", "[data].seed"),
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
        @test gallery_settings("[print]\ndpi = 72\n[data]\nseed = 0").seed == 0
        @test gallery_settings("[data]\nseed = 9223372036854775807").seed == typemax(Int64)
        @test gallery_settings("[print]\ndpi = 2400").dpi == 2400
        @test gallery_settings("[print]\nmax_megapixels = 1000").max_megapixels == 1000.0

        # the size of a PNG: the widest canvas, 1200 units, at four pixels per unit or at
        # the resolution over its printed width of 173.33 mm, with a height of 1.1 times
        # the width. At 300 dpi the four pixels per unit decide (2047 px would do); at
        # 2400 dpi the resolution does: 1200 / (900 / 130) / 25.4 × 2400 = 16378.0 px
        @test Gallery.raster_megapixels(defaults) ≈ 1.1 * 4800^2 / 1.0e6
        large = "[print]\ndpi = 2400\n"
        @test Gallery.raster_megapixels(gallery_settings(large)) ≈ 1.1 * 16377.95^2 / 1.0e6 rtol =
            1.0e-6
        # 600 dpi gives 4094.5 px, below the 4800 px of four pixels per unit
        @test Gallery.raster_megapixels(gallery_settings("[print]\ndpi = 600\n")) ≈
              1.1 * 4800^2 / 1.0e6
        # a vector format is not bound by it, and the threshold can be raised
        @test gallery_settings(large).dpi == 2400
        raised = large * "max_megapixels = 1000\n[output]\nformat = \"png\""
        @test gallery_settings(raised).format == "png"

        mktempdir() do dir
            @test_throws ArgumentError Gallery.load_settings(joinpath(dir, "missing.toml"))
            broken = joinpath(dir, "broken.toml")
            write(broken, "[print\ndpi = 300")
            @test_throws ArgumentError Gallery.load_settings(broken)
        end
    end

    @testset "Registry" begin
        settings = Gallery.load_settings(shipped)
        @test [figure.name for figure in Gallery.FIGURES] == names
        @test fieldnames(Gallery.GalleryFigure) ==
              (:name, :description, :canvas, :fitted, :draw)
        canvases = Dict(
            "time-series" => (1200, 1130),
            "scaling" => (900, 780),
            "spectrum" => (900, 780),
            "parameter-plane" => (900, 600),
            "state-chart" => (1200, 600),
            "field" => (900, 600),
            "corner" => (900, 900),
            "comparison" => (1200, 600),
        )
        sizes = standard_sizes()
        # the two figures with equal scales take their height from the panel
        @test [figure.name for figure in Gallery.FIGURES if figure.fitted] == ["parameter-plane", "field"]
        for figure in Gallery.FIGURES
            @test figure.canvas == canvases[figure.name]
            @test !isempty(figure.description)
            # at the width of its canvas the smallest text of the theme prints above 7 pt
            # and the base text at body size
            scale = pt_per_unit(figure.canvas[1], print_width(figure.canvas[1]))
            @test sizes.annotation * scale >= 7
            @test 10 < sizes.fontsize * scale < 11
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
                # the bound the size check of a PNG relies on
                @test height <= Gallery.MAX_ASPECT * width
                # no text below the annotation size
                @test minimum(text_sizes(fig)) >= 21
                # base text at the font size of the layout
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
                # nothing is cut and nothing lies on anything else
                @test layout_findings(fig) == LayoutFinding[]
                # no ink of a text outside the axes within half the padding of the theme
                # of the edge of the canvas
                outside =
                    [t.box for t in FigureStandard.drawn_texts(fig) if t.axis === nothing]
                @test all(b -> b[1] >= 4.5 && b[2] >= 4.5, outside)
                @test all(b -> b[3] <= width - 4.5 && b[4] <= height - 4.5, outside)
                # axes whose frames share their left edge have one tick-label space, so
                # their labels stand on one line
                lefts = [
                    (ax.scene.viewport[].origin[1], ax.yticklabelspace[]) for
                    ax in axes if ax.yaxisposition[] == :left &&
                        ax.yticklabelsvisible[] &&
                        ax.ylabelvisible[]
                ]
                for (edge, space) in lefts
                    shared = [s for (e, s) in lefts if abs(e - edge) <= 1]
                    length(shared) > 1 && @test all(==(space), shared)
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

    @testset "Narrow canvas: the legend is fitted" begin
        settings = Gallery.load_settings(shipped)
        with_theme(theme_standard()) do
            # the spectrum on the canvas of one journal column: its two channel groups
            # stand one above the other, within the canvas
            canvas = canvas_size(; column = true, strips = 1)
            fig = Gallery.draw_spectrum(
                Gallery.StableRNG(settings.seed),
                standard_sizes(),
                canvas,
            )
            @test size(fig.scene) == (600, 630)
            legend = only(block for block in fig.content if block isa Legend)
            box = legend.layoutobservables.computedbbox[]
            @test legend.orientation[] == :vertical
            @test legend.nbanks[] == 2
            @test box.origin[1] >= 9.5
            @test box.origin[1] + box.widths[1] <= 600 - 9.5
            @test box.origin[2] >= 0
            @test box.origin[2] + box.widths[2] <= 630
            # on its own canvas the legend stays a row
            fig = gallery_figure("spectrum").draw(
                Gallery.StableRNG(settings.seed),
                standard_sizes(),
            )
            legend = only(block for block in fig.content if block isa Legend)
            @test legend.orientation[] == :horizontal
            @test legend.nbanks[] == 1
        end
    end

    @testset "Two panels on one canvas" begin
        settings = Gallery.load_settings(shipped)
        # amplitude ratio of the driven damped oscillator, by hand: at resonance
        # 1 / (2ζ); at r = 0.5 and ζ = 0.05, 1 / sqrt(0.75² + 0.05²) = 1.33038; at
        # r = 1.5 and ζ = 0.2, 1 / sqrt(1.25² + 0.6²) = 1 / 1.386542 = 0.72122; static limit 1
        @test Gallery.amplitude_ratio(1.0, 0.05) ≈ 10
        @test Gallery.amplitude_ratio(1.0, 0.2) ≈ 2.5
        @test Gallery.amplitude_ratio(0.5, 0.05) ≈ 1.33038 atol = 1.0e-5
        @test Gallery.amplitude_ratio(1.5, 0.2) ≈ 0.72122 atol = 1.0e-5
        @test Gallery.amplitude_ratio(0.0, 0.3) == 1
        with_theme(theme_standard()) do
            figure = gallery_figure("comparison")
            fig = figure.draw(Gallery.StableRNG(settings.seed), standard_sizes())
            @test size(fig.scene) == (1200, 600)
            axes = [block for block in fig.content if block isa Axis]
            @test length(axes) == 2
            left, right = axes
            # one legend for both panels, at the top
            legend = only(block for block in fig.content if block isa Legend)
            @test legend.layoutobservables.computedbbox[].origin[2] >
                  left.scene.viewport[].origin[2] + left.scene.viewport[].widths[2]
            # the panels are equally wide and high and share the amplitude axis, whose
            # tick labels stand once
            @test left.scene.viewport[].widths[1] ≈ right.scene.viewport[].widths[1] atol =
                1
            @test left.scene.viewport[].widths[2] ≈ right.scene.viewport[].widths[2] atol =
                1
            @test left.finallimits[].origin[2] ≈ right.finallimits[].origin[2]
            @test left.finallimits[].widths[2] ≈ right.finallimits[].widths[2]
            @test left.yticklabelsvisible[] && !right.yticklabelsvisible[]
            @test left.xticklabelsvisible[] && right.xticklabelsvisible[]
            # the same frequency axis in both
            @test left.finallimits[].origin[1] ≈ right.finallimits[].origin[1]
            @test left.finallimits[].widths[1] ≈ right.finallimits[].widths[1]
            # the tick labels of the two frequency axes keep clear of each other: the
            # last tick of the left panel and the first of the right one lie at least a
            # tick label (56 units for four characters) inside their panels
            for ax in axes
                limits = ax.finallimits[]
                ticks = ax.xticks[]
                per_unit = ax.scene.viewport[].widths[1] / limits.widths[1]
                @test (first(ticks) - limits.origin[1]) * per_unit >= 28
                @test (limits.origin[1] + limits.widths[1] - last(ticks)) * per_unit >= 28
            end
        end
    end

    @testset "Command line" begin
        status, listing = gallery_main("--list")
        @test status == 0
        lines = split(strip(listing), '\n')
        @test length(lines) == 8
        @test all(occursin(name, line) for (name, line) in zip(names, lines))
        @test occursin("1200 × 1130", lines[1])
        # the two figures with equal scales take their height from the panel
        @test occursin(r"^parameter-plane\s+900 × fit ", lines[4])
        @test occursin(r"^field\s+900 × fit ", lines[6])
        # --list validates what it is given
        @test_throws ArgumentError gallery_main("--list", "--format", "jpg")
        @test_throws ArgumentError gallery_main("--list", "--only", "nothing-of-the-kind")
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
            # a place that cannot take the figures is refused before one is drawn
            occupied = joinpath(dir, "occupied")
            write(occupied, "a file")
            @test_throws "exists and is not a directory" gallery_main("--out-dir", occupied)
            target = joinpath(dir, "taken")
            mkpath(joinpath(target, "scaling.pdf"))
            @test_throws "is a directory: no figure can be written there" gallery_main(
                "--out-dir",
                target,
                "--only",
                "time-series",
                "--only",
                "scaling",
            )
            @test readdir(target) == ["scaling.pdf"]
            sealed = joinpath(dir, "sealed.toml")
            cp(shipped, sealed)
            chmod(sealed, 0o000)
            readable = try
                read(sealed)
                true
            catch
                false
            end
            readable || @test_throws "cannot be read" gallery_main(
                "--out-dir",
                target,
                "--config",
                sealed,
            )
            chmod(sealed, 0o644)
            rm(occupied)
            rm(target; recursive = true)
            rm(sealed)
            # a configuration that holds for a vector format is checked again for PNG
            mktempdir() do other
                config = joinpath(other, "config.toml")
                write(config, "[print]\ndpi = 2400\n")
                args = ("--out-dir", dir, "--only", "scaling", "--config", config)
                @test_throws ArgumentError gallery_main(args..., "--format", "png")
                @test isempty(readdir(dir))
                status, _ = gallery_main(args...)
                @test status == 0
                @test readdir(dir) == ["scaling.pdf"]
            end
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
            @test length(report) == 8
            for (figure, line) in zip(Gallery.FIGURES, report)
                path = joinpath(out, figure.name * ".pdf")
                @test startswith(line, figure.name)
                @test endswith(line, path)
                # every figure at the printed width of its canvas: 130.0 mm for 900 units,
                # 173.3 mm for 1200
                printed_mm = figure.canvas[1] == 900 ? 130.0 : 173.333
                @test occursin(figure.canvas[1] == 900 ? "130.0 mm" : "173.3 mm", line)
                width, height = pdf_page_size(path)
                @test width ≈ points(printed_mm) atol = 0.5
                if !(figure.name in fitted)
                    @test height ≈ points(printed_mm) * figure.canvas[2] / figure.canvas[1] atol =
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
            @test png_width_mm(joinpath(again, "scaling.png")) ≈ 130 atol = 0.05

            # selection, format and a configuration of one's own
            config = joinpath(dir, "config.toml")
            write(config, "[print]\ndpi = 1200\n[output]\nformat = \"png\"\n")
            chosen = joinpath(dir, "chosen")
            status, printed =
                gallery_main("--out-dir", chosen, "--only", "spectrum", "--config", config)
            @test status == 0
            @test readdir(chosen) == ["spectrum.png"]
            # 130 mm at 1200 dpi: 6141.7 px across, 6.824 px per unit, 900 × 780 units
            @test png_pixels(joinpath(chosen, "spectrum.png")) == (6142, 5323)
            @test occursin("130.0 mm", printed)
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
            @test first(pdf_page_size(joinpath(chosen, "scaling.pdf"))) ≈ points(130) atol =
                0.5
        end
    end

    @testset "Images of the gallery page against their record" begin
        docs = joinpath(tool, "docs")
        assets = joinpath(docs, "assets")
        record = TOML.parsefile(joinpath(assets, "PROVENANCE.toml"))
        page = read(joinpath(docs, "gallery.md"), String)
        settings = Gallery.load_settings(shipped)
        # one image per figure, each as its record states it, each shown on the page
        @test sort(filter(endswith(".png"), readdir(assets))) == sort(names .* ".png")
        @test sort(collect(keys(record["assets"]))) == sort(names .* ".png")
        for figure in Gallery.FIGURES
            file = figure.name * ".png"
            path = joinpath(assets, file)
            entry = record["assets"][file]
            @test entry["bytes"] == filesize(path)
            @test entry["sha256"] == bytes2hex(open(sha256, path))
            @test (entry["width_px"], entry["height_px"]) == png_pixels(path)
            @test occursin("](assets/$file)", page)
        end
        render = record["render"]
        @test render["seed"] == settings.seed
        @test occursin(r"^[0-9a-f]{40}$", render["commit"])
        @test render["dirty"] == false
        @test haskey(render, "cpu")
        # drawn from the sources as they are: an image older than its code fails here,
        # and docs/render.jl is due
        @test render["sources_sha256"] == Gallery.drawing_digest()
        # the version drawn is the version of the package: a bump needs docs/render.jl
        @test render["packages"]["FigureStandard"] == string(pkgversion(FigureStandard))
        @test haskey(render["packages"], "CairoMakie")
        # the page gives every image an alternative text
        @test length(collect(eachmatch(r"!\[[^\]]{20,}\]\(assets/", page))) == 8
    end

    @testset "Digest of the drawing sources" begin
        mktempdir() do dir
            copy = joinpath(dir, "figure-standard")
            for file in Gallery.drawing_sources(tool)
                mkpath(dirname(joinpath(copy, file)))
                cp(joinpath(tool, file), joinpath(copy, file))
            end
            digest = Gallery.drawing_digest(copy)
            @test digest == Gallery.drawing_digest()
            @test occursin(r"^[0-9a-f]{64}$", digest)
            # what this process drew with is what is on disk
            @test Gallery.LOADED_SOURCES == digest
            # the sources of the package, then the script, the configuration and the two
            # project files, which hold the bounds and the source of the package
            sources = Gallery.drawing_sources(tool)
            @test sources[(end - 3):end] == [
                "gallery/gallery.jl",
                "config.toml",
                "Project.toml",
                "gallery/Project.toml",
            ]
            @test sources[1:(end - 4)] ==
                  sort!(["src/" * file for file in readdir(joinpath(tool, "src"))])
            # one byte more in any of the sources changes it
            for file in (
                "src/theme.jl",
                "gallery/gallery.jl",
                "config.toml",
                "Project.toml",
                "gallery/Project.toml",
            )
                path = joinpath(copy, file)
                original = read(path)
                write(path, vcat(original, UInt8[0x20]))
                @test Gallery.drawing_digest(copy) != digest
                # sources other than those loaded are not drawn from
                settings = Gallery.load_settings(shipped)
                assets = joinpath(dir, "assets")
                @test_throws "have changed since this process loaded them" Gallery.render_documentation(
                    assets,
                    settings;
                    commit = "0"^40,
                    dirty = false,
                    tool = copy,
                )
                @test !ispath(assets)
                write(path, original)
            end
            @test Gallery.drawing_digest(copy) == digest
            # a source below the first level of src/ counts as well
            mkpath(joinpath(copy, "src", "kinds"))
            write(joinpath(copy, "src", "kinds", "extra.jl"), "# more\n")
            @test "src/kinds/extra.jl" in Gallery.drawing_sources(copy)
            @test issorted(Gallery.drawing_sources(copy)[1:(end - 4)])
            @test Gallery.drawing_digest(copy) != digest
        end
    end

    @testset "Images of a documentation page and their record" begin
        settings = Gallery.load_settings(shipped)
        mktempdir() do dir
            assets = joinpath(dir, "assets")
            commit = "0123456789abcdef0123456789abcdef01234567"
            path = Gallery.render_documentation(assets, settings; commit, dirty = true)
            @test path == joinpath(assets, "PROVENANCE.toml")
            @test sort(readdir(assets)) == sort(vcat(names .* ".png", "PROVENANCE.toml"))
            @test startswith(read(path, String), "# Record of the images")
            record = TOML.parsefile(path)
            @test sort(collect(keys(record["assets"]))) == sort(names .* ".png")
            for figure in Gallery.FIGURES
                file = joinpath(assets, figure.name * ".png")
                entry = record["assets"][figure.name * ".png"]
                @test entry["bytes"] == filesize(file)
                @test entry["sha256"] == bytes2hex(open(sha256, file))
                @test (entry["width_px"], entry["height_px"]) == png_pixels(file)
                # four thirds of a pixel per canvas unit
                @test entry["width_px"] == 4 * figure.canvas[1] ÷ 3
            end
            render = record["render"]
            @test render["commit"] == commit
            @test render["dirty"] == true
            @test render["seed"] == settings.seed
            @test render["px_per_unit"] ≈ 4 / 3
            @test render["julia"] == string(VERSION)
            @test render["sources_sha256"] == Gallery.drawing_digest()
            @test render["machine"] == Sys.MACHINE
            processors = Sys.cpu_info()
            @test render["cpu"] ==
                  (isempty(processors) ? "" : strip(first(processors).model))
            manifest = joinpath(dirname(Base.active_project()), "Manifest.toml")
            @test render["manifest_sha256"] ==
                  (isfile(manifest) ? bytes2hex(open(sha256, manifest)) : "")
            # extensions are no packages: two of one name were recorded as one before
            @test haskey(render["packages"], "StaticArrays")
            @test !any(endswith("Ext"), keys(render["packages"]))
            # every package that drew, the font and rasterisation libraries among them
            for name in
                ("CairoMakie", "FigureStandard", "Makie", "PairPlots", "MathTeXEngine")
                @test VersionNumber(render["packages"][name]) isa VersionNumber
            end
            @test any(startswith("FreeType"), keys(render["packages"]))
            @test render["packages"]["FigureStandard"] == string(pkgversion(FigureStandard))
            # a second run replaces what is there and records it again
            first_digest = record["assets"]["scaling.png"]["sha256"]
            Gallery.render_documentation(assets, settings; commit, dirty = false)
            again = TOML.parsefile(path)
            @test again["render"]["dirty"] == false
            @test again["assets"]["scaling.png"]["sha256"] == first_digest
            @test length(readdir(assets)) == 9
        end
        mktempdir() do dir
            short = joinpath(dir, "short.png")
            write(short, "not a PNG")
            @test_throws ArgumentError Gallery.png_size(short)
            # long enough, and no PNG
            write(short, "not a PNG but long enough!")
            @test_throws "is not a PNG" Gallery.png_size(short)
            # the first 24 bytes of a PNG 300 by 200 pixels, written out: signature,
            # length of the first chunk, its type, width and height
            signature = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
            sizes = UInt8[0x00, 0x00, 0x01, 0x2c, 0x00, 0x00, 0x00, 0xc8]
            write(short, vcat(signature, UInt8[0x00, 0x00, 0x00, 0x0d], b"IHDR", sizes))
            @test Gallery.png_size(short) == (300, 200)
            write(short, vcat(signature, UInt8[0x00, 0x00, 0x00, 0x0d], b"IDAT", sizes))
            @test_throws "is not a PNG" Gallery.png_size(short)
        end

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
