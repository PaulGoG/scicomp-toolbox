"""
    Gallery

Gallery of the `FigureStandard` package: seven figures, one per composition type of the
standard layout, drawn from synthetic data under `theme_standard` and exported
at the printed width of their column. The registry is [`FIGURES`](@ref), the command line
[`main`](@ref).
"""
module Gallery

using CairoMakie
using CairoMakie: Makie
using FigureStandard
using StableRNGs: StableRNG
using PairPlots: PairPlots, pairplot
using TOML: TOML
using Printf: @sprintf
using Statistics: mean, std

# palette of Wong (2011), doi:10.1038/nmeth.1618, by name; one colour per quantity
const BLUE, ORANGE, GREEN, PURPLE, SKY, VERMILLION, YELLOW = Makie.wong_colors()

# muted annotations and guide lines
const MUTED = :grey40

# opacity of the raw series beneath their smoothed versions
const RAW_ALPHA = 0.45

# largest font size [canvas units] the figures are drawn and inspected for
const MAX_FONTSIZE = 34.0

const FORMATS = ("pdf", "png", "svg")
const TABLES = ("print", "data", "output")

# --- settings --------------------------------------------------------------------------

"""
    Settings(single_mm, double_mm, min_font_pt, dpi, seed, format)

Validated configuration of the gallery: single- and double-column widths [mm], smallest
text of the theme at the printed size [pt], resolution of a PNG at the printed width
[dpi], seed of the synthetic data, and export format (`"pdf"`, `"png"` or `"svg"`).
"""
struct Settings
    single_mm::Float64
    double_mm::Float64
    min_font_pt::Float64
    dpi::Int
    seed::Int
    format::String
end

"Throw an `ArgumentError` for a key of the table `[context]` outside `known`."
function reject_unknown_keys(table::AbstractDict, known, context::AbstractString)
    for (key, value) in table
        key in known || throw(
            ArgumentError(
                "unknown key [$context].$key = $(repr(value)); " *
                "allowed: $(join(known, ", "))",
            ),
        )
    end
    return nothing
end

"The table `name` of `raw`, empty when absent; an `ArgumentError` when not a table."
function section(raw::AbstractDict, name::AbstractString)
    table = get(raw, name, Dict{String, Any}())
    table isa AbstractDict ||
        throw(ArgumentError("[$name] must be a table, got $(repr(table))"))
    return table
end

"Value of `[context].key` as a `Float64` (`default` when absent), checked by `valid`."
function bounded_real(
    table::AbstractDict,
    context::AbstractString,
    key::AbstractString,
    default::Float64,
    bounds::AbstractString,
    valid::Function,
)
    value = get(table, key, default)
    (value isa Real && !(value isa Bool) && isfinite(value) && valid(value)) ||
        throw(ArgumentError("[$context].$key must be a number $bounds, got $(repr(value))"))
    return Float64(value)
end

"Value of `[context].key` as an `Int` (`default` when absent), checked by `valid`."
function bounded_integer(
    table::AbstractDict,
    context::AbstractString,
    key::AbstractString,
    default::Int,
    bounds::AbstractString,
    valid::Function,
)
    value = get(table, key, default)
    (value isa Integer && !(value isa Bool) && valid(value)) || throw(
        ArgumentError("[$context].$key must be an integer $bounds, got $(repr(value))"),
    )
    return Int(value)
end

"""
    validate_settings(raw::AbstractDict) -> Settings

Enforce the schema of the tables `[print]`, `[data]` and `[output]`: unknown tables and
keys are rejected, numbers must lie within the bounds stated in `config.toml` and are
never `Bool`, `dpi` and `seed` must be integers, `format` one of `"pdf"`, `"png"`,
`"svg"`. Absent keys take the defaults of the shipped `config.toml`. Widths and text
floor together must keep the font size of every figure within `MAX_FONTSIZE`
([`check_font_sizes`](@ref)). Every failure is an `ArgumentError` naming the key as
`[table].key` and the offending value.
"""
function validate_settings(raw::AbstractDict)
    for key in keys(raw)
        key in TABLES ||
            throw(ArgumentError("unknown table [$key]; allowed: [print], [data], [output]"))
    end
    print_table = section(raw, "print")
    data = section(raw, "data")
    output = section(raw, "output")
    reject_unknown_keys(
        print_table,
        ("single_mm", "double_mm", "min_font_pt", "dpi"),
        "print",
    )
    reject_unknown_keys(data, ("seed",), "data")
    reject_unknown_keys(output, ("format",), "output")

    width(key, default) = bounded_real(
        print_table,
        "print",
        key,
        default,
        "in [40, 400]",
        x -> 40 <= x <= 400,
    )
    single_mm = width("single_mm", 86.0)
    double_mm = width("double_mm", 178.0)
    min_font_pt = bounded_real(
        print_table,
        "print",
        "min_font_pt",
        7.0,
        "in (0, 24]",
        x -> 0 < x <= 24,
    )
    dpi = bounded_integer(
        print_table,
        "print",
        "dpi",
        300,
        "in [72, 2400]",
        x -> 72 <= x <= 2400,
    )
    seed = bounded_integer(data, "data", "seed", 20261127, ">= 0", x -> x >= 0)
    format = get(output, "format", "pdf")
    (format isa AbstractString && format in FORMATS) || throw(
        ArgumentError(
            "[output].format must be one of \"pdf\" | \"png\" | \"svg\", " *
            "got $(repr(format))",
        ),
    )
    settings = Settings(single_mm, double_mm, min_font_pt, dpi, seed, String(format))
    check_font_sizes(settings)
    return settings
end

"""
    check_font_sizes(settings::Settings)

Throw an `ArgumentError` when a figure of [`FIGURES`](@ref) would need a font size above
`MAX_FONTSIZE` canvas units to print its annotations at `settings.min_font_pt` in its
column: the annotations and tick labels are placed for font sizes up to there.
"""
function check_font_sizes(settings::Settings)
    for figure in FIGURES
        fontsize = fontsize_of(figure, settings)
        fontsize <= MAX_FONTSIZE && continue
        key = figure.column == :single ? "single_mm" : "double_mm"
        throw(
            ArgumentError(
                "[print].min_font_pt = $(settings.min_font_pt) at [print].$key = " *
                "$(column_width(figure, settings)) asks for a font size of " *
                "$(round(fontsize; digits = 1)) units in the figure '$(figure.name)'; " *
                "the gallery is drawn for at most $MAX_FONTSIZE",
            ),
        )
    end
    return nothing
end

"""
    load_settings(path::AbstractString) -> Settings

Parse the TOML file at `path` and validate it with [`validate_settings`](@ref). A missing
or unparsable file is an `ArgumentError`.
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

# --- helpers ---------------------------------------------------------------------------

"Extrema of `values` widened by `fraction` of their range on either side."
function padded_extrema(values, fraction::Real)
    low, high = extrema(values)
    pad = fraction * (high - low)
    return (low - pad, high + pad)
end

"Centred moving mean of `values` over `2k + 1` samples, the window truncated at the ends."
function moving_mean(values::AbstractVector{<:Real}, k::Integer)
    k >= 0 || throw(ArgumentError("half-width must be non-negative, got $k"))
    n = length(values)
    return [mean(@view values[max(1, i - k):min(n, i + k)]) for i in 1:n]
end

"""
    power_law_fit(h, ε) -> (p, σ_p, C)

Least-squares fit of `log ε = log C + p log h` over the points `(h, ε)`, both positive:
the order `p`, the standard error `σ_p` of the slope from the residual variance with
`n − 2` degrees of freedom, and the prefactor `C` in the units of `ε / h^p`. Needs at
least three points.
"""
function power_law_fit(h::AbstractVector{<:Real}, ε::AbstractVector{<:Real})
    n = length(h)
    n == length(ε) || throw(DimensionMismatch("h has $n points, ε has $(length(ε))"))
    n >= 3 || throw(ArgumentError("the fit needs at least three points, got $n"))
    x = log.(h)
    y = log.(ε)
    x̄ = mean(x)
    ȳ = mean(y)
    sxx = sum(abs2, x .- x̄)
    p = sum((x .- x̄) .* (y .- ȳ)) / sxx
    intercept = ȳ - p * x̄
    residual = y .- (intercept .+ p .* x)
    σ_p = sqrt(sum(abs2, residual) / (n - 2) / sxx)
    return (p, σ_p, exp(intercept))
end

"Lorentzian line of amplitude `A` at `f0` with half-width `γ` on the floor `N` [V² Hz⁻¹]."
lorentzian(f, A, f0, γ, N) = A / (1 + ((f - f0) / γ)^2) + N

"Index drawn from `rng` with the probabilities `probabilities`, which sum to one."
function draw_category(rng, probabilities::AbstractVector{<:Real})
    u = rand(rng)
    return something(findfirst(>(u), cumsum(probabilities)), length(probabilities))
end

"""
    quantity(name, symbol[, unit]) -> RichText

Axis label of a quantity: its name, its symbol in italics and, when given, its unit
upright in square brackets (`Frequency f [Hz]`).
"""
quantity(name, symbol) = rich(name, " ", rich(symbol; font = :italic))
function quantity(name, symbol, unit)
    return rich(name, " ", rich(symbol; font = :italic), " [", unit, "]")
end

"Rich text `name: f₀ = … Hz` in `color`, with the peak frequency `f0` [Hz]."
function peak_text(name::AbstractString, f0::Real, color)
    return rich(
        name * ": ",
        rich("f"; font = :italic),
        subscript("0"),
        @sprintf(" = %.1f Hz", f0);
        color,
    )
end

# --- figures ---------------------------------------------------------------------------

"""
    draw_time_series(rng, sizes, canvas) -> Figure

Stacked dashboard over 48 h on a canvas of size `canvas`: temperatures of channels A and
B [°C], raw and smoothed over 2 h, with the mean of each smoothed channel at the end of
its line; pressure [hPa] with relative humidity [%] on a twin axis; samples lost per hour
in a strip. A maintenance window from 18 h to 22 h spans the three panels. Lengths come
from `sizes` (`standard_sizes`).
"""
function draw_time_series(rng, sizes, canvas)
    t = 0:0.1:48
    n = length(t)
    ε_a = randn(rng, n)
    ε_b = randn(rng, n)
    ε_p = randn(rng, n)
    ε_h = randn(rng, n)
    temperature_a = @. 20 + 3 * sin(2π * t / 24) + 0.4 * ε_a
    temperature_b = @. 18 + 2 * sin(2π * (t - 3) / 24) + 0.4 * ε_b
    pressure = @. 1013 + 4 * sin(2π * t / 12) + 0.5 * ε_p
    humidity = @. 55 - 10 * sin(2π * t / 24) + 1.5 * ε_h
    lost = floor.(Int, -2 .* log.(rand(rng, 48)))
    # half-width of the 2 h window in samples
    window = round(Int, 1 / step(t))
    smooth_a = moving_mean(temperature_a, window)
    smooth_b = moving_mean(temperature_b, window)
    event = (18.0, 22.0)
    # room on the right for the end-of-line means
    x_limits = (first(t) - 0.5, last(t) + 5.5)
    xticks = 0:6:48
    fs = sizes.fontsize

    fig = Figure(size = canvas)
    ax_t = Axis(fig[2, 1]; ylabel = quantity("Temperature", "T", "°C"), xticks)
    ax_p = Axis(
        fig[3, 1];
        ylabel = quantity("Pressure", "p", "hPa"),
        ylabelcolor = GREEN,
        yticklabelcolor = GREEN,
        xticks,
    )
    ax_h = Axis(
        fig[3, 1];
        yaxisposition = :right,
        ylabel = "Relative humidity [%]",
        ylabelcolor = PURPLE,
        yticklabelcolor = PURPLE,
        ygridvisible = false,
        xticks,
    )
    ax_l = Axis(
        fig[4, 1];
        xlabel = quantity("Time", "t", "h"),
        ylabel = "Lost per hour",
        xticks,
    )
    hidespines!(ax_h)
    hidexdecorations!(ax_h)
    hidexdecorations!(ax_t; grid = false, ticks = false)
    hidexdecorations!(ax_p; grid = false, ticks = false)
    linkxaxes!(ax_t, ax_p, ax_h, ax_l)

    for ax in (ax_t, ax_p, ax_l)
        vspan!(ax, event[1], event[2]; color = (:grey, 0.15))
        vlines!(
            ax,
            collect(event);
            color = MUTED,
            linestyle = :dash,
            linewidth = sizes.guide,
        )
    end

    series = ((temperature_a, smooth_a, BLUE), (temperature_b, smooth_b, ORANGE))
    for (raw, smooth, color) in series
        lines!(ax_t, t, raw; color = (color, RAW_ALPHA), linewidth = 0.5 * sizes.line)
        lines!(ax_t, t, smooth; color, linewidth = sizes.line)
        text!(
            ax_t,
            last(t),
            last(smooth);
            text = @sprintf("%.1f °C", mean(smooth)),
            color,
            align = (:left, :center),
            offset = (0.3 * fs, 0),
        )
    end
    t_low, t_high = padded_extrema(vcat(temperature_a, temperature_b), 0.05)
    ylims!(ax_t, t_low, t_high)
    # vertical, hanging from the upper edge of the band, where the channels are at a minimum
    text!(
        ax_t,
        sum(event) / 2,
        maximum(vcat(temperature_a, temperature_b));
        text = "Maintenance",
        color = MUTED,
        rotation = π / 2,
        align = (:right, :center),
    )

    lines!(ax_p, t, pressure; color = GREEN, linewidth = sizes.line)
    lines!(ax_h, t, humidity; color = PURPLE, linewidth = sizes.line)
    ylims!(ax_p, padded_extrema(pressure, 0.08)...)
    ylims!(ax_h, padded_extrema(humidity, 0.08)...)

    stairs!(
        ax_l,
        0:48,
        vcat(lost, last(lost));
        step = :post,
        color = VERMILLION,
        linewidth = sizes.line,
    )
    lost_top = 1.6 * max(maximum(lost), 1)
    ylims!(ax_l, -0.05 * lost_top, lost_top)
    total = sum(lost)
    text!(
        ax_l,
        x_limits[2],
        lost_top;
        text = @sprintf("%d lost (%.1f %%)", total, 100 * total / n),
        color = VERMILLION,
        align = (:right, :top),
        offset = (-0.3 * fs, -0.3 * fs),
    )

    for ax in (ax_t, ax_p, ax_h, ax_l)
        xlims!(ax, x_limits...)
    end

    raw_element(color) =
        LineElement(; color = (color, RAW_ALPHA), linewidth = 0.5 * sizes.line)
    smooth_element(color) = LineElement(; color, linewidth = sizes.line)
    Legend(
        fig[1, 1],
        [
            [raw_element(BLUE), smooth_element(BLUE)],
            [raw_element(ORANGE), smooth_element(ORANGE)],
        ],
        [["Raw", "Smoothed"], ["Raw", "Smoothed"]],
        ["Channel A", "Channel B"];
        titleposition = :left,
    )
    rowsize!(fig.layout, 4, Auto(180 / 350))
    return fig
end

"""
    draw_scaling(rng, sizes, canvas) -> Figure

Log–log convergence plot on a canvas of size `canvas`: the error `ε(h)` of a fourth-order
scheme over the step sizes `h = 2⁻²…2⁻⁹` with a roundoff floor of 2×10⁻¹³, the theory
line `0.8 h⁴`, a power-law fit over the points above 10⁻¹¹ with its slope and standard
error, and a strip with the ratio of the error to the theory line.
"""
function draw_scaling(rng, sizes, canvas)
    h = 2.0 .^ -(2:9)
    roundoff = 2.0e-13
    theory(x) = 0.8 * x^4
    ε = theory.(h) .* (1 .+ 0.06 .* randn(rng, length(h))) .+ roundoff
    fitted = ε .> 1.0e-11
    p, σ_p, C = power_law_fit(h[fitted], ε[fitted])
    ratio = ε ./ theory.(h)
    # room on the right for the labels of the guide lines; the limit lies between two
    # ticks, since a tick label at the end of the axis would leave the canvas
    x_low, x_high = minimum(h) / 1.25, 1.8 * maximum(h)
    y_low, y_high = roundoff / 10, 100 * theory(x_high)
    xticks = log_ticks(x_low, x_high)
    fs = sizes.fontsize

    fig = Figure(size = canvas)
    ax = Axis(
        fig[2, 1];
        xscale = log10,
        yscale = log10,
        xticks,
        yticks = log_ticks(y_low, y_high),
        ylabel = L"Error $\varepsilon$",
    )
    ax_r = Axis(
        fig[3, 1];
        xscale = log10,
        xticks,
        xlabel = quantity("Step size", "h"),
        ylabel = "Ratio",
    )
    hidexdecorations!(ax; grid = false, ticks = false)
    linkxaxes!(ax, ax_r)

    h_all = exp.(range(log(x_low), log(x_high); length = 64))
    lines!(
        ax,
        h_all,
        theory.(h_all);
        color = MUTED,
        linestyle = :dash,
        linewidth = sizes.guide,
    )
    text!(
        ax,
        x_high,
        theory(x_high);
        text = "Order 4",
        color = MUTED,
        align = (:right, :bottom),
        offset = (-0.3 * fs, 0.5 * fs),
    )
    hlines!(ax, [roundoff]; color = MUTED, linestyle = :dash, linewidth = sizes.guide)
    text!(
        ax,
        x_high,
        roundoff;
        text = "Roundoff floor",
        color = MUTED,
        align = (:right, :bottom),
        offset = (-0.3 * fs, 0.2 * fs),
    )
    h_fit = exp.(range(log(minimum(h[fitted])), log(maximum(h[fitted])); length = 64))
    lines!(
        ax,
        h_fit,
        C .* h_fit .^ p;
        color = BLUE,
        linestyle = :dash,
        linewidth = sizes.line,
    )
    scatter!(ax, h, ε; color = BLUE, marker = :circle, strokecolor = darker(BLUE))
    xlims!(ax, x_low, x_high)
    ylims!(ax, y_low, y_high)

    δ = 1.3 * maximum(abs.(ratio .- 1))
    hlines!(ax_r, [1.0]; color = MUTED, linestyle = :dash, linewidth = sizes.guide)
    text!(
        ax_r,
        x_high,
        1.0;
        text = "Unity",
        color = MUTED,
        align = (:right, :bottom),
        offset = (-0.3 * fs, 0.15 * fs),
    )
    scatter!(ax_r, h, ratio; color = BLUE, marker = :circle, strokecolor = darker(BLUE))
    xlims!(ax_r, x_low, x_high)
    ylims!(ax_r, 1 - δ, 1 + δ)

    Legend(
        fig[1, 1],
        [
            MarkerElement(;
                marker = :circle,
                color = BLUE,
                strokecolor = darker(BLUE),
                strokewidth = sizes.stroke,
                markersize = sizes.marker,
            ),
            LineElement(; color = BLUE, linestyle = :dash, linewidth = sizes.line),
        ],
        ["Error", @sprintf("Slope: %.2f ± %.2f", p, σ_p)],
    )
    rowsize!(fig.layout, 3, Auto(180 / 600))
    return fig
end

"""
    draw_spectrum(rng, sizes, canvas) -> Figure

Power spectral densities [V² Hz⁻¹] of two channels over 100–200 Hz on a canvas of size
`canvas`: Lorentzian lines on a noise floor with log-normal scatter, the model curves as
the fits, the noise floor, a row with the peak frequency [Hz] of each channel estimated
from the data, and a strip with the ratio of data to fit.
"""
function draw_spectrum(rng, sizes, canvas)
    f = 100:0.5:200
    # amplitude A and floor N [V² Hz⁻¹], line centre f0 and half-width γ [Hz]
    channels = (
        (; name = "Channel A", color = BLUE, A = 4.0e-9, f0 = 152.3, γ = 1.6, N = 2e-12),
        (; name = "Channel B", color = ORANGE, A = 1.5e-9, f0 = 148.0, γ = 2.4, N = 2e-12),
    )
    models = [lorentzian.(f, c.A, c.f0, c.γ, c.N) for c in channels]
    data = [model .* exp.(0.12 .* randn(rng, length(f))) for model in models]
    residuals = [d ./ model for (d, model) in zip(data, models)]
    peaks = [f[argmax(d)] for d in data]
    # both channels share the noise floor
    noise_floor = first(channels).N
    span = last(f) - first(f)
    # room on the right for the labels of the guide lines
    x_low, x_high = first(f) - 0.01 * span, last(f) + 0.12 * span
    all_data = reduce(vcat, data)
    y_low = min(noise_floor / 4, minimum(all_data) / 2)
    y_high = 2.5 * maximum(all_data)
    fs = sizes.fontsize

    fig = Figure(size = canvas)
    ax = Axis(
        fig[2, 1];
        yscale = log10,
        yticks = log_ticks(y_low, y_high),
        ylabel = L"PSD $S_V\ [\mathrm{V^2\,Hz^{-1}}]$",
    )
    ax_r = Axis(fig[4, 1]; xlabel = quantity("Frequency", "f", "Hz"), ylabel = "Data / fit")
    hidexdecorations!(ax; grid = false, ticks = false)
    linkxaxes!(ax, ax_r)

    hlines!(ax, [noise_floor]; color = MUTED, linestyle = :dash, linewidth = sizes.guide)
    text!(
        ax,
        x_high,
        noise_floor;
        text = "Noise floor",
        color = MUTED,
        align = (:right, :top),
        offset = (-0.3 * fs, -0.2 * fs),
    )
    hlines!(ax_r, [1.0]; color = MUTED, linestyle = :dash, linewidth = sizes.guide)
    text!(
        ax_r,
        x_high,
        1.0;
        text = "Unity",
        color = MUTED,
        align = (:right, :bottom),
        offset = (-0.3 * fs, 0.15 * fs),
    )
    for (c, model, d, r) in zip(channels, models, data, residuals)
        lines!(ax, f, d; color = c.color, linewidth = sizes.line)
        # the fit lies on its data: a darker shade of the family colour keeps it visible
        lines!(
            ax,
            f,
            model;
            color = darker(c.color),
            linestyle = :dash,
            linewidth = sizes.guide,
        )
        lines!(ax_r, f, r; color = c.color, linewidth = 0.5 * sizes.line)
    end
    δ = 1.1 * maximum(maximum(abs.(r .- 1)) for r in residuals)
    for a in (ax, ax_r)
        xlims!(a, x_low, x_high)
    end
    ylims!(ax, y_low, y_high)
    ylims!(ax_r, 1 - δ, 1 + δ)
    # three ticks, symmetric about the unity guide
    tick_step = floor(0.8 * δ; digits = 1)
    ax_r.yticks = [1 - tick_step, 1.0, 1 + tick_step]

    Label(
        fig[3, 1],
        rich(
            peak_text(channels[1].name, peaks[1], channels[1].color),
            "    ",
            peak_text(channels[2].name, peaks[2], channels[2].color),
        );
        fontsize = sizes.annotation,
        tellwidth = false,
    )
    Legend(
        fig[1, 1],
        [
            [
                LineElement(; color = c.color, linewidth = sizes.line),
                LineElement(;
                    color = darker(c.color),
                    linestyle = :dash,
                    linewidth = sizes.guide,
                ),
            ] for c in channels
        ],
        [["Data", "Fit"] for _ in channels],
        [c.name for c in channels];
        titleposition = :left,
    )
    rowsize!(fig.layout, 4, Auto(180 / 600))
    return fig
end

"""
    draw_parameter_plane(rng, sizes, canvas) -> Figure

Plane of two correlated offsets `δ₁`, `δ₂` (400 samples, standard deviation 1.2×10⁻⁴,
dimensionless) on a canvas of size `canvas`, with a square prior bound at ±2.5×10⁻⁴:
samples beyond it are clamped to the bound and classed prior-limited. Both axes carry
the common factor 10⁻⁴ at their end; the class fractions stand beside the plane.
"""
function draw_parameter_plane(rng, sizes, canvas)
    n_samples = 400
    ε₁ = randn(rng, n_samples)
    ε₂ = randn(rng, n_samples)
    bound = 2.5e-4
    limit = 3.2e-4
    δ₁ = 1.2e-4 .* ε₁
    δ₂ = 1.2e-4 .* (0.5 .* ε₁ .+ 0.87 .* ε₂)
    limited = (abs.(δ₁) .> bound) .| (abs.(δ₂) .> bound)
    interior = .!limited
    δ₁ = clamp.(δ₁, -bound, bound)
    δ₂ = clamp.(δ₂, -bound, bound)
    n = axis_multiplier(-limit, limit)
    fs = sizes.fontsize
    # a dense cloud takes smaller markers
    markersize = 0.7 * sizes.marker
    # commensurate quantities: the same tick spacing on both axes
    ticks = -6.0e-4:2.0e-4:6.0e-4

    fig = Figure(size = canvas)
    ax = Axis(
        fig[2, 1];
        xlabel = L"Offset $\delta_1$",
        ylabel = L"Offset $\delta_2$",
        xticks = ticks,
        yticks = ticks,
        xtickformat = multiplier_format(n),
        ytickformat = multiplier_format(n),
    )
    marker_element(color, marker) = MarkerElement(;
        marker,
        color,
        strokecolor = darker(color),
        strokewidth = sizes.stroke,
        markersize,
    )
    Legend(
        fig[1, 1],
        [marker_element(BLUE, :circle), marker_element(VERMILLION, :rect)],
        ["Interior", "Prior-limited"],
    )
    Label(
        fig[2, 1, Top()],
        multiplier_label(n);
        fontsize = sizes.ticklabel,
        halign = :left,
        padding = (0, 0, 0.2 * fs, 0),
    )
    Label(
        fig[2, 1, Bottom()],
        multiplier_label(n);
        fontsize = sizes.ticklabel,
        halign = :right,
        valign = :bottom,
    )
    # Equal scales on both axes without an unused part of the canvas: the y-range is
    # given, and the x-range follows from the shape the layout has given the axis. The
    # regions beside the prior bound hold the annotations.
    ylims!(ax, -limit, limit)
    width, height = ax.scene.viewport[].widths
    half_width = limit * width / height
    xlims!(ax, -half_width, half_width)

    lines!(
        ax,
        [-bound, bound, bound, -bound, -bound],
        [-bound, -bound, bound, bound, -bound];
        color = MUTED,
        linestyle = :dash,
        linewidth = sizes.guide,
    )
    text!(
        ax,
        -bound,
        bound;
        text = "Prior bound",
        color = MUTED,
        align = (:right, :top),
        offset = (-0.4 * fs, 0),
    )
    scatter!(
        ax,
        δ₁[interior],
        δ₂[interior];
        color = BLUE,
        marker = :circle,
        markersize,
        strokecolor = darker(BLUE),
    )
    scatter!(
        ax,
        δ₁[limited],
        δ₂[limited];
        color = VERMILLION,
        marker = :rect,
        markersize,
        strokecolor = darker(VERMILLION),
    )

    interior_percent = round(Int, 100 * count(interior) / n_samples)
    limited_percent = round(Int, 100 * count(limited) / n_samples)
    notes = (
        (@sprintf("%d %% interior", interior_percent), BLUE),
        (@sprintf("%d %% prior-limited", limited_percent), VERMILLION),
    )
    for (line, (text, color)) in enumerate(notes)
        text!(
            ax,
            half_width,
            limit;
            text,
            color,
            align = (:right, :top),
            offset = (-0.4 * fs, -0.4 * fs - (line - 1) * 1.2 * sizes.annotation),
        )
    end
    return fig
end

"""
    draw_state_chart(rng, sizes, canvas) -> Figure

State chart of 60 runs on a canvas of size `canvas`: the partition of each run on the
y-axis against the run index, the discipline of the job as marker shape and its state as
colour, a failed run drawn hollow so that it also stands out without colour. The legend
has one group per encoding; the count of failed runs is annotated.
"""
function draw_state_chart(rng, sizes, canvas)
    partitions = ["Debug", "Short", "Long", "Large memory", "Accelerator"]
    partition_shares = [0.1, 0.35, 0.3, 0.1, 0.15]
    disciplines = ["Simulation", "Analysis", "Training"]
    discipline_markers = [:circle, :rect, :utriangle]
    states = ["Done", "Running", "Failed"]
    state_shares = [0.75, 0.13, 0.12]
    state_colors = [BLUE, ORANGE, VERMILLION]
    failed = findfirst(==("Failed"), states)
    runs = 1:60
    offset = rand(rng, 0:2)
    discipline = [mod1(offset + i, length(disciplines)) for i in runs]
    partition = [draw_category(rng, partition_shares) for _ in runs]
    state = [draw_category(rng, state_shares) for _ in runs]
    n_failed = count(==(failed), state)
    x_low, x_high = first(runs) - 1, last(runs) + 1
    fs = sizes.fontsize
    # a failed run is hollow: the stroke carries its colour
    fill_of(k) = k == failed ? :transparent : state_colors[k]
    stroke_of(k) = k == failed ? state_colors[k] : darker(state_colors[k])
    strokewidth_of(k) = k == failed ? 2 * sizes.stroke : sizes.stroke

    fig = Figure(size = canvas)
    ax = Axis(fig[2, 1]; xlabel = "Run index", yticks = (1:length(partitions), partitions))
    for k in eachindex(states), (j, marker) in enumerate(discipline_markers)
        selected = [i for i in runs if state[i] == k && discipline[i] == j]
        isempty(selected) && continue
        scatter!(
            ax,
            selected,
            partition[selected];
            color = fill_of(k),
            marker,
            strokecolor = stroke_of(k),
            strokewidth = strokewidth_of(k),
        )
    end
    # headroom above the top row for the annotation
    y_high = length(partitions) + 1.0
    text!(
        ax,
        x_high,
        y_high;
        text = @sprintf("%d failed (%.0f %%)", n_failed, 100 * n_failed / length(runs)),
        color = state_colors[failed],
        align = (:right, :top),
        offset = (-0.4 * fs, -0.3 * fs),
    )
    xlims!(ax, x_low, x_high)
    ylims!(ax, 0.5, y_high)

    state_elements = [
        MarkerElement(;
            marker = :circle,
            color = fill_of(k),
            strokecolor = stroke_of(k),
            strokewidth = strokewidth_of(k),
            markersize = sizes.marker,
        ) for k in eachindex(states)
    ]
    discipline_elements = [
        MarkerElement(;
            marker,
            color = MUTED,
            strokecolor = darker(MUTED),
            strokewidth = sizes.stroke,
            markersize = sizes.marker,
        ) for marker in discipline_markers
    ]
    Legend(
        fig[1, 1],
        [state_elements, discipline_elements],
        [states, disciplines],
        ["State", "Discipline"];
        titleposition = :left,
    )
    return fig
end

"""
    draw_field(rng, sizes, canvas) -> Figure

Heat map of the potential φ [V] of two opposite line charges at x = ±0.8 m on a grid of
161 × 161 points over [−2, 2] m², on a canvas of size `canvas`, with equipotential
contours and a circular trajectory of radius 1.2 m from 0.25π to 1.75π, its start
marked. `rng` is not used: the field is deterministic.
"""
function draw_field(rng, sizes, canvas)
    half_height = 2.0
    half_separation = 0.8
    core = 0.05
    function potential(x, y)
        near = hypot(x - half_separation, y) + core
        far = hypot(x + half_separation, y) + core
        return 2.0 * (log(far) - log(near))
    end
    # the potential is extremal at the two charges
    φ_max = potential(half_separation, 0.0)
    radius = 1.2
    θ = range(0.25π, 1.75π; length = 181)
    start = (radius * cos(first(θ)), radius * sin(first(θ)))
    fs = sizes.fontsize

    fig = Figure(size = canvas)
    ax = Axis(
        fig[1, 1];
        xlabel = quantity("Position", "x", "m"),
        ylabel = quantity("Position", "y", "m"),
    )
    Colorbar(
        fig[1, 2];
        colormap = :viridis,
        limits = (-φ_max, φ_max),
        label = L"Potential $\varphi$ [V]",
    )
    # Equal scales on both axes without an unused part of the canvas: the y-range is
    # given, and the x-range follows from the shape the layout has given the axis.
    ylims!(ax, -half_height, half_height)
    width, height = ax.scene.viewport[].widths
    half_width = half_height * width / height
    xlims!(ax, -half_width, half_width)

    y = range(-half_height, half_height; length = 161)
    x = range(-half_width, half_width; length = round(Int, 160 * width / height) + 1)
    φ = [potential(xi, yj) for xi in x, yj in y]
    heatmap!(ax, x, y, φ; colormap = :viridis, colorrange = (-φ_max, φ_max))
    contour!(
        ax,
        x,
        y,
        φ;
        levels = -6:1:6,
        color = :white,
        linewidth = sizes.guide,
        linestyle = :dash,
    )
    lines!(ax, radius .* cos.(θ), radius .* sin.(θ); color = :white, linewidth = sizes.line)
    scatter!(
        ax,
        [start[1]],
        [start[2]];
        color = :white,
        marker = :circle,
        strokecolor = darker(:white),
    )
    text!(
        ax,
        start[1],
        start[2];
        text = "Trajectory",
        color = :white,
        align = (:left, :bottom),
        offset = (0.4 * fs, 0.4 * fs),
    )
    return fig
end

"""
    draw_corner(rng, sizes, canvas) -> Figure

Corner plot of 4000 posterior samples of three correlated parameters, chirp mass 𝓜
[M☉], mass ratio q and effective spin χ_eff (both dimensionless), with the injected
values marked, on a canvas of size `canvas`. PairPlots defaults otherwise.
"""
function draw_corner(rng, sizes, canvas)
    n_samples = 4000
    ε₁ = randn(rng, n_samples)
    ε₂ = randn(rng, n_samples)
    ε₃ = randn(rng, n_samples)
    a = ε₁
    b = 0.6 .* ε₁ .+ 0.8 .* ε₂
    c = 0.3 .* ε₃ .- 0.5 .* b
    table = (; chirp = 1.2 .+ 0.02 .* a, ratio = 0.8 .+ 0.05 .* b, spin = 0.1 .* c)
    truth = (; chirp = 1.2, ratio = 0.8, spin = 0.0)
    # Three ticks per parameter, at the injected value and two standard deviations (to
    # one significant digit) on either side: the labels of neighbouring panels stay apart.
    axis = Dict(
        name => (;
            ticks = truth[name] .+ round(2 * std(table[name]); sigdigits = 1) .* (-1:1)
        ) for name in keys(table)
    )

    fig = Figure(size = canvas)
    pairplot(
        fig[1, 1],
        table,
        PairPlots.Truth(truth; color = VERMILLION);
        labels = Dict(
            :chirp => L"\mathcal{M}\ [M_\odot]",
            :ratio => L"q",
            :spin => L"\chi_{\mathrm{eff}}",
        ),
        axis,
    )
    # the legend takes the free triangle above the diagonal
    Legend(
        fig[1, 1],
        [LineElement(; color = VERMILLION, linewidth = sizes.line)],
        ["Injected"];
        tellwidth = false,
        tellheight = false,
        halign = :right,
        valign = :top,
    )
    return fig
end

# --- registry --------------------------------------------------------------------------

"""
    GalleryFigure(name, description, column, canvas, draw)

One figure of the gallery: its name (file stem and name on the command line), its
composition type in one line, the column whose width it is printed at (`:single` or
`:double`), its canvas in canvas units, and `draw(rng, sizes) -> Figure`, called under
the theme.
"""
struct GalleryFigure
    name::String
    description::String
    column::Symbol
    canvas::Tuple{Int, Int}
    draw::Function
end

"Registry entry whose `draw(rng, sizes)` calls `draw_canvas(rng, sizes, canvas)`."
function gallery_figure(
    name::AbstractString,
    description::AbstractString,
    column::Symbol,
    canvas::Tuple{Int, Int},
    draw_canvas::Function,
)
    column in (:single, :double) ||
        throw(ArgumentError("column must be :single or :double, got $(repr(column))"))
    draw = (rng, sizes) -> draw_canvas(rng, sizes, canvas)
    return GalleryFigure(String(name), String(description), column, canvas, draw)
end

"""
    FIGURES

The seven figures of the gallery, one per composition type, in the order of the
standard layout.
"""
const FIGURES = GalleryFigure[
    gallery_figure(
        "time-series",
        "Time series, stacked dashboard",
        :double,
        canvas_size(; panels = 2, strips = 1, wide = true),
        draw_time_series,
    ),
    gallery_figure(
        "scaling",
        "Log–log scaling with theory",
        :single,
        canvas_size(; strips = 1),
        draw_scaling,
    ),
    gallery_figure(
        "spectrum",
        "Spectra and residuals, families of curves",
        :single,
        canvas_size(; strips = 1),
        draw_spectrum,
    ),
    gallery_figure(
        "parameter-plane",
        "Two-dimensional parameter plane",
        :single,
        canvas_size(),
        draw_parameter_plane,
    ),
    gallery_figure(
        "state-chart",
        "Categorical state chart",
        :double,
        canvas_size(; wide = true),
        draw_state_chart,
    ),
    gallery_figure("field", "Heat map of a field", :single, canvas_size(), draw_field),
    gallery_figure(
        "corner",
        "Posterior corner plot",
        :double,
        (first(canvas_size()), first(canvas_size())),
        draw_corner,
    ),
]

# --- rendering -------------------------------------------------------------------------

"""
    column_width(figure::GalleryFigure, settings::Settings) -> Float64

Printed width [mm] of `figure`: the single- or double-column width of `settings`.
"""
column_width(figure::GalleryFigure, settings::Settings) =
    figure.column == :single ? settings.single_mm : settings.double_mm

"""
    fontsize_of(figure::GalleryFigure, settings::Settings) -> Float64

Font size [canvas units] at which the smallest text of the theme prints at
`settings.min_font_pt` when the canvas of `figure` is exported at its column width:
`legible_fontsize` of that width for the canvas width of `figure`.
"""
function fontsize_of(figure::GalleryFigure, settings::Settings)
    return legible_fontsize(
        column_width(figure, settings);
        canvas_width = figure.canvas[1],
        min_font_pt = settings.min_font_pt,
    )
end

"""
    render(figure::GalleryFigure, settings::Settings, out_dir::AbstractString) -> String

Draw `figure` from a `StableRNG` seeded with `settings.seed` under `theme_standard` at
[`fontsize_of`](@ref)`(figure, settings)`, and export it with `save_figure` to
`out_dir/<name>.<format>` at its column width [mm] and `settings.dpi`. An existing file
is kept as a numbered backup. The active theme is left as it was. Returns the path.
"""
function render(figure::GalleryFigure, settings::Settings, out_dir::AbstractString)
    rng = StableRNG(settings.seed)
    fontsize = fontsize_of(figure, settings)
    sizes = standard_sizes(; fontsize)
    width_mm = column_width(figure, settings)
    path = joinpath(out_dir, figure.name * "." * settings.format)
    with_theme(theme_standard(; fontsize)) do
        fig = figure.draw(rng, sizes)
        save_figure(path, fig; width_mm, dpi = settings.dpi)
    end
    return path
end

# --- command line ----------------------------------------------------------------------

"Print the usage to `io`."
function usage(io::IO = stdout)
    print(
        io,
        """
        figure-standard — gallery of the FigureStandard package: one figure per
        composition type of the standard layout, from synthetic data

        Usage:
          julia run.jl figure-standard --out-dir DIR [--format pdf|png|svg] [--only NAME]...
                                       [--config PATH]
          julia run.jl figure-standard --list
          julia run.jl figure-standard --help

          --out-dir DIR     directory of the exports, created when missing
          --format FORMAT   pdf, png or svg (default: [output].format)
          --only NAME       render the figure NAME only; may be repeated (see --list)
          --config PATH     configuration file (default: config.toml next to the tool)
          --list            list the figures: name, column, canvas, composition type
          -h, --help
        """,
    )
    return nothing
end

"Print one line per figure to `io`: name, column, canvas and composition type."
function print_list(io::IO = stdout)
    for figure in FIGURES
        println(
            io,
            @sprintf(
                "%-16s %-6s %4d × %-4d  %s",
                figure.name,
                String(figure.column),
                figure.canvas[1],
                figure.canvas[2],
                figure.description
            ),
        )
    end
    return nothing
end

"Figures of [`FIGURES`](@ref) named in `names`, in registry order; all when empty."
function select_figures(names::Vector{String})
    isempty(names) && return FIGURES
    known = [figure.name for figure in FIGURES]
    for name in names
        name in known ||
            throw(ArgumentError("unknown figure '$name'; known: $(join(known, ", "))"))
    end
    return GalleryFigure[figure for figure in FIGURES if figure.name in names]
end

"""
    main(args::Vector{String} = ARGS; io::IO = stdout,
         config::AbstractString = <figure-standard>/config.toml) -> Int

Parse the command line and render the selected figures into `--out-dir`, which is
created when missing (a relative path resolves against the working directory). Prints
one line per figure to `io`: name, canvas, font size [canvas units], printed width [mm]
and path. `--list` and `--help` print and render nothing. Returns 0. An unknown option,
a missing value, a missing `--out-dir`, an invalid format or an unknown figure name is
an `ArgumentError`.
"""
function main(
    args::Vector{String} = ARGS;
    io::IO = stdout,
    config::AbstractString = joinpath(dirname(@__DIR__), "config.toml"),
)
    config_path = String(config)
    out_dir = nothing
    format = nothing
    only = String[]
    list = false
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
            return 0
        elseif argument == "--list"
            list = true
        elseif argument == "--out-dir"
            out_dir = value_of(argument)
        elseif argument == "--format"
            format = value_of(argument)
        elseif argument == "--only"
            push!(only, value_of(argument))
        elseif argument == "--config"
            config_path = value_of(argument)
        else
            throw(ArgumentError("unknown command-line argument '$argument'; see --help"))
        end
        i += 1
    end
    if list
        print_list(io)
        return 0
    end
    out_dir === nothing && throw(ArgumentError("--out-dir is required; see --help"))
    (format === nothing || format in FORMATS) ||
        throw(ArgumentError("--format must be one of pdf, png, svg, got '$format'"))
    selected = select_figures(only)
    settings = load_settings(config_path)
    if format !== nothing
        settings = Settings(
            settings.single_mm,
            settings.double_mm,
            settings.min_font_pt,
            settings.dpi,
            settings.seed,
            format,
        )
    end
    directory = abspath(out_dir)
    mkpath(directory)
    for figure in selected
        path = render(figure, settings, directory)
        println(
            io,
            @sprintf(
                "%-16s %4d × %-4d  font %5.1f  %5.1f mm  %s",
                figure.name,
                figure.canvas[1],
                figure.canvas[2],
                fontsize_of(figure, settings),
                column_width(figure, settings),
                path
            ),
        )
    end
    return 0
end

end # module Gallery
