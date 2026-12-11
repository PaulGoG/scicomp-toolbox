"""
    Gallery

Gallery of the `FigureStandard` package: eight figures, one per composition type of the
standard layout and one for two panels side by side, drawn from synthetic data under
`theme_standard` and each exported at the printed width of its canvas. The registry is
[`FIGURES`](@ref), the command line [`main`](@ref).
"""
module Gallery

using CairoMakie
using CairoMakie: Makie
using FigureStandard
using StableRNGs: StableRNG
using PairPlots: PairPlots, pairplot
using SHA: SHA, sha256
using TOML: TOML
using Printf: @sprintf
using Statistics: mean, std

# colours of the series palette of FigureStandard by name; one colour per quantity
const BLUE, ORANGE, GREEN, PURPLE, SKY, VERMILLION, YELLOW, GREY = FigureStandard.PALETTE

# muted annotations and guide lines
const MUTED = :grey40

# opacity of the raw series beneath their smoothed versions
const RAW_ALPHA = 0.45

# pixels per canvas unit of an image of the documentation page: 1200 px for 900 units
const PAGE_PX_PER_UNIT = 4 / 3

# no figure of the gallery is higher than this multiple of its width
const MAX_ASPECT = 1.1

const FORMATS = ("pdf", "png", "svg")
const TABLES = ("print", "data", "output")

# --- settings --------------------------------------------------------------------------

"""
    Settings(dpi, max_megapixels, seed, format)

Validated configuration of the gallery: resolution of a PNG at the printed width of its
canvas [dpi], largest PNG the gallery writes [megapixels], seed of the synthetic data,
and export format (`"pdf"`, `"png"` or `"svg"`).
"""
struct Settings
    dpi::Int
    max_megapixels::Float64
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
`"svg"`. `[print]` holds `dpi` and `max_megapixels` only. Absent keys take the defaults
of the shipped `config.toml`. With the format `"png"`, the resolution at the printed
width of every canvas must stay within `[print].max_megapixels` ([`check_raster`](@ref)).
Every failure is an `ArgumentError` naming the key as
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
    reject_unknown_keys(print_table, ("dpi", "max_megapixels"), "print")
    reject_unknown_keys(data, ("seed",), "data")
    reject_unknown_keys(output, ("format",), "output")

    dpi = bounded_integer(
        print_table,
        "print",
        "dpi",
        300,
        "in [72, 2400]",
        x -> 72 <= x <= 2400,
    )
    max_megapixels = bounded_real(
        print_table,
        "print",
        "max_megapixels",
        100.0,
        "in (0, 1000]",
        x -> 0 < x <= 1000,
    )
    seed = bounded_integer(
        data,
        "data",
        "seed",
        20261127,
        "in [0, 2^63 - 1]",
        x -> 0 <= x <= typemax(Int64),
    )
    format = get(output, "format", "pdf")
    (format isa AbstractString && format in FORMATS) || throw(
        ArgumentError(
            "[output].format must be one of \"pdf\" | \"png\" | \"svg\", " *
            "got $(repr(format))",
        ),
    )
    settings = Settings(dpi, max_megapixels, seed, String(format))
    check_raster(settings)
    return settings
end

"""
    raster_megapixels(settings::Settings) -> Float64

Upper bound of the size [megapixels] of a PNG of the gallery under `settings`: every
canvas of [`FIGURES`](@ref) is exported at its own printed width, `print_width`, and the
resolution `settings.dpi`; the widest image in pixels sets the bound, with a height of
`MAX_ASPECT` times its width.
"""
function raster_megapixels(settings::Settings)
    widths = (figure.canvas[1] for figure in FIGURES)
    pixels = maximum(
        width * px_per_unit(width, print_width(width); dpi = settings.dpi) for
        width in widths
    )
    return MAX_ASPECT * pixels^2 / 1.0e6
end

"""
    check_raster(settings::Settings)

Throw an `ArgumentError` when the format is `"png"` and the largest image the gallery
would write exceeds `settings.max_megapixels` ([`raster_megapixels`](@ref)): four bytes
per pixel are held in memory while a figure is drawn.
"""
function check_raster(settings::Settings)
    settings.format == "png" || return nothing
    megapixels = raster_megapixels(settings)
    megapixels <= settings.max_megapixels || throw(
        ArgumentError(
            "[print].dpi = $(settings.dpi) at the printed widths of the canvases " *
            "asks for a PNG of up to $(round(Int, megapixels)) megapixels, above " *
            "[print].max_megapixels = $(settings.max_megapixels)",
        ),
    )
    return nothing
end

"""
    load_settings(path::AbstractString) -> Settings

Parse the TOML file at `path` and validate it with [`validate_settings`](@ref). A missing,
unreadable or unparsable file is an `ArgumentError`.
"""
function load_settings(path::AbstractString)
    isfile(path) || throw(ArgumentError("configuration file not found: $path"))
    raw = try
        TOML.parsefile(path)
    catch err
        if err isa Union{SystemError, Base.IOError}
            throw(ArgumentError("$path: cannot be read: $(sprint(showerror, err))"))
        end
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

"""
    amplitude_ratio(r, ζ)

Steady-state amplitude of a driven, damped harmonic oscillator relative to its static
response, `G(r, ζ) = |A|/A₀ = 1 / √((1 − r²)² + (2ζr)²)`, at the frequency ratio
`r = ω/ω₀` and the damping ratio `ζ`; all three quantities are dimensionless.
"""
amplitude_ratio(r, ζ) = 1 / sqrt((1 - r^2)^2 + (2ζ * r)^2)

"Index drawn from `rng` with the probabilities `probabilities`, which sum to one."
function draw_category(rng, probabilities::AbstractVector{<:Real})
    u = rand(rng)
    return something(findfirst(>(u), cumsum(probabilities)), length(probabilities))
end

"""
    quantity(name, symbol[, unit]) -> RichText

Axis label of a quantity: its name, its symbol in italics and, when given, its unit
upright in square brackets (`Frequency f [Hz]`). A difference operator that opens the
symbol stays upright (`Δp`: Δ upright, p italic), as ISO 80000-2 sets it.
"""
quantity(name, symbol) = rich(name, " ", symbol_text(symbol))
function quantity(name, symbol, unit)
    return rich(name, " ", symbol_text(symbol), " [", unit, "]")
end

"The symbol of a quantity in italics, a leading `Δ` upright."
function symbol_text(symbol::AbstractString)
    startswith(symbol, 'Δ') || return rich(symbol; font = :italic)
    return rich("Δ", rich(String(chop(symbol; head = 1, tail = 0)); font = :italic))
end

"A symbol given as rich text, already set, as it is: `ω/ω₀` with an upright subscript."
symbol_text(symbol::Makie.RichText) = symbol

"""
    marker_patch(sizes) -> Tuple{Float64, Float64}

Legend patch of an entry that shows a marker alone: a square of 1.5 marker sizes. The
wider patch of the theme is for a line sample.
"""
marker_patch(sizes) = (1.5 * sizes.marker, 1.5 * sizes.marker)

"""
    typographic_minus(text) -> typeof(text)

`text`, a string or rich text, with every hyphen-minus replaced by the minus sign U+2212,
through all levels of rich text.
"""
typographic_minus(text::AbstractString) = replace(text, "-" => "−")
function typographic_minus(text::Makie.RichText)
    children = map(typographic_minus, text.children)
    return Makie.RichText(text.type, children...; text.attributes...)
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
    finished(fig::Figure) -> Figure

The last step of every figure of the gallery: the axis labels of panels that share an
edge are set on one line, and the padding is widened where the ink of a text would come
within half the padding of the theme of the edge of the canvas.
"""
finished(fig::Figure) = fit_margins!(align_labels!(fig))

"""
    draw_time_series(rng, sizes, canvas) -> Figure

Stacked dashboard over 48 h on a canvas of size `canvas`: temperatures of channels A and
B [°C], raw and smoothed over 2 h, with the mean of each smoothed channel at the end of
its line; pressure anomaly [hPa] with relative humidity [%] on a twin axis; samples lost
per hour in a strip. A maintenance window from 18 h to 22 h spans the three panels.
Lengths come from `sizes` (`standard_sizes`).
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
    anomaly = @. 4 * sin(2π * t / 12) + 0.5 * ε_p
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
        ylabel = quantity("Pressure anomaly", "Δp", "hPa"),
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

    lines!(ax_p, t, anomaly; color = GREEN, linewidth = sizes.line)
    lines!(ax_h, t, humidity; color = PURPLE, linewidth = sizes.line)
    ylims!(ax_p, padded_extrema(anomaly, 0.08)...)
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
        ["Channel A", "Channel B"],
    )
    rowsize!(fig.layout, 4, Auto(180 / 350))
    return finished(fig)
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
        color = darker(BLUE),
        linestyle = :dash,
        linewidth = sizes.fit,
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
        offset = (-0.3 * fs, 0.35 * fs),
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
            LineElement(; color = darker(BLUE), linestyle = :dash, linewidth = sizes.fit),
        ],
        ["Error", @sprintf("Slope: %.2f ± %.2f", p, σ_p)],
    )
    rowsize!(fig.layout, 3, Auto(180 / 600))
    return finished(fig)
end

"""
    draw_spectrum(rng, sizes, canvas) -> Figure

Power spectral densities [V² Hz⁻¹] of two channels over 100–200 Hz on a canvas of size
`canvas`: Lorentzian lines on a noise floor with log-normal scatter, the model curves as
the fits, the noise floor, a row with the peak frequency [Hz] of each channel (the
frequency of its largest sample on the 0.5 Hz grid, which one decimal resolves), and a
strip with the ratio of data to fit.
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
        offset = (-0.3 * fs, 0.35 * fs),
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
            linewidth = sizes.fit,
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
    legend = Legend(
        fig[1, 1],
        [
            [
                LineElement(; color = c.color, linewidth = sizes.line),
                LineElement(;
                    color = darker(c.color),
                    linestyle = :dash,
                    linewidth = sizes.fit,
                ),
            ] for c in channels
        ],
        [["Data", "Fit"] for _ in channels],
        [c.name for c in channels],
    )
    rowsize!(fig.layout, 4, Auto(180 / 600))
    fit_legend!(fig, legend)
    return finished(fig)
end

"""
    draw_parameter_plane(rng, sizes, canvas) -> Figure

Square plane of two correlated offsets `δ₁`, `δ₂` (400 samples, standard deviation
1.2×10⁻⁴, dimensionless) over ±3.2×10⁻⁴ on both axes, with a square prior bound at
±2.5×10⁻⁴: samples beyond it are clamped to the bound and classed prior-limited. The
canvas is `canvas[1]` units wide and takes its height from the square panel. Both axes
carry the common factor 10⁻⁴ at their end; the class fractions stand in the legend.
"""
function draw_parameter_plane(rng, sizes, canvas)
    n_samples = 400
    ε₁ = randn(rng, n_samples)
    ε₂ = randn(rng, n_samples)
    bound = 2.5e-4
    # the limits lie beyond the last tick, whose label would otherwise stand beside the
    # common factor at the end of the axis
    limit = 3.2e-4
    δ₁ = 1.2e-4 .* ε₁
    δ₂ = 1.2e-4 .* (0.5 .* ε₁ .+ 0.87 .* ε₂)
    limited = (abs.(δ₁) .> bound) .| (abs.(δ₂) .> bound)
    interior = .!limited
    δ₁ = clamp.(δ₁, -bound, bound)
    δ₂ = clamp.(δ₂, -bound, bound)
    interior_percent = round(Int, 100 * count(interior) / n_samples)
    limited_percent = round(Int, 100 * count(limited) / n_samples)
    n = axis_multiplier(-limit, limit)
    fs = sizes.fontsize
    # a dense cloud takes smaller markers
    markersize = 0.7 * sizes.marker
    # commensurate quantities: the same tick spacing on both axes
    ticks = -3.0e-4:1.0e-4:3.0e-4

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
        [
            @sprintf("Interior: %d %%", interior_percent),
            @sprintf("Prior-limited: %d %%", limited_percent),
        ];
        patchsize = marker_patch(sizes),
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
    limits!(ax, -limit, limit, -limit, limit)

    lines!(
        ax,
        [-bound, bound, bound, -bound, -bound],
        [-bound, -bound, bound, bound, -bound];
        color = MUTED,
        linestyle = :dash,
        linewidth = sizes.guide,
    )
    # above the upper-left corner of the bound
    text!(
        ax,
        -bound,
        bound;
        text = "Prior bound",
        color = MUTED,
        align = (:left, :bottom),
        offset = (0, 0.45 * fs),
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

    # the plane is square: the axis, in row 2, is as high as it is wide
    width = ax.scene.viewport[].widths[1]
    size_to_panels!(fig, 2 => width)
    return finished(fig)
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
        patchsize = marker_patch(sizes),
    )
    return finished(fig)
end

"""
    draw_field(rng, sizes, canvas) -> Figure

Heat map of the potential φ [V] of two opposite line charges at x = ±0.8 m on a grid of
241 × 161 points over [−3, 3] × [−2, 2] m, with equipotential contours and a circular
trajectory of radius 1.2 m from 0.25π to 1.75π, its start marked. The scales of both
axes are equal: the canvas is `canvas[1]` units wide and takes its height from the
panel. `rng` is not used: the field is deterministic.
"""
function draw_field(rng, sizes, canvas)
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
    limits!(ax, -3, 3, -2, 2)

    x = range(-3, 3; length = 241)
    y = range(-2, 2; length = 161)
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
    # equal scales: six units of x by four of y; axis and colour bar are in row 1
    width = ax.scene.viewport[].widths[1]
    size_to_panels!(fig, 1 => width * 4 / 6)
    return finished(fig)
end

"""
    draw_corner(rng, sizes, canvas) -> Figure

Corner plot of 4000 posterior samples of three correlated parameters, chirp mass 𝓜
[M☉], mass ratio q and effective spin χ_eff (both dimensionless), with the injected
values marked, on a canvas of size `canvas`. The layers are the defaults of PairPlots;
the minus signs of the marginal titles are set as U+2212.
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
    # PairPlots writes the lower limit in the title of a marginal with a hyphen-minus
    for block in fig.content
        block isa Axis || continue
        title = block.title[]
        title isa Makie.RichText && (block.title = typographic_minus(title))
    end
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
    return finished(fig)
end

"""
    draw_comparison(rng, sizes, canvas) -> Figure

Steady-state amplitude of a driven, damped harmonic oscillator relative to its static
response, `G(r, ζ) = 1 / √((1 − r²)² + (2ζr)²)` ([`amplitude_ratio`](@ref)), against the
frequency ratio `r = ω/ω₀` over 0.5–1.5 on a canvas of size `canvas`, for the damping
ratios ζ = 0.05 (quality factor Q = 1/(2ζ) = 10) in panel (a) and ζ = 0.20 (Q = 2.5) in
panel (b): 31 synthetic measurements with a log-normal scatter of 5 %, the model curve
and the unity guide of the static response. All quantities are dimensionless. The two
cases stand as two panels of one canvas, side by side, with a shared logarithmic
amplitude axis whose tick labels stand once and one legend above both, in place of two
subfigures.
"""
function draw_comparison(rng, sizes, canvas)
    panels = ((; label = "(a)", ζ = 0.05), (; label = "(b)", ζ = 0.20))
    r = range(0.5, 1.5; length = 31)
    # one draw from rng per panel, in panel order
    measured = [
        amplitude_ratio.(r, panel.ζ) .* exp.(0.05 .* randn(rng, length(r))) for
        panel in panels
    ]
    r_fine = range(0.5, 1.5; length = 400)
    fs = sizes.fontsize
    italic(s) = rich(s; font = :italic)
    frequency =
        quantity("Frequency ratio", rich(italic("ω"), "/", italic("ω"), subscript("0")))
    amplitude = quantity(
        "Amplitude ratio",
        rich("|", italic("A"), "|/", italic("A"), subscript("0")),
    )
    yticks = log_ticks(0.5, 14)
    xticks = 0.6:0.2:1.4

    fig = Figure(size = canvas)
    ax_left = Axis(
        fig[2, 1];
        yscale = log10,
        yticks,
        xticks,
        xlabel = frequency,
        ylabel = amplitude,
    )
    ax_right = Axis(fig[2, 2]; yscale = log10, yticks, xticks, xlabel = frequency)
    linkyaxes!(ax_left, ax_right)
    hideydecorations!(ax_right; grid = false, ticks = false)

    for (ax, panel, data) in zip((ax_left, ax_right), panels, measured)
        Q = 1 / (2 * panel.ζ)
        hlines!(ax, [1.0]; color = MUTED, linestyle = :dash, linewidth = sizes.guide)
        text!(
            ax,
            0.47,
            1.0;
            text = "Static response",
            color = MUTED,
            align = (:left, :top),
            offset = (0.3 * fs, -0.2 * fs),
        )
        # the model in a darker shade of the colour of its data, apart from the guide
        lines!(
            ax,
            r_fine,
            amplitude_ratio.(r_fine, panel.ζ);
            color = darker(BLUE),
            linestyle = :dash,
            linewidth = sizes.fit,
        )
        scatter!(ax, r, data; color = BLUE, marker = :circle, strokecolor = darker(BLUE))
        text!(
            ax,
            0.04,
            0.95;
            text = rich(
                panel.label,
                "  ",
                italic("ζ"),
                @sprintf(" = %.2f,  ", panel.ζ),
                italic("Q"),
                @sprintf(" = %g", Q),
            ),
            space = :relative,
            align = (:left, :top),
        )
        xlims!(ax, 0.47, 1.53)
        ylims!(ax, 0.5, 14)
    end

    legend = Legend(
        fig[1, 1:2],
        [
            MarkerElement(;
                marker = :circle,
                color = BLUE,
                strokecolor = darker(BLUE),
                strokewidth = sizes.stroke,
                markersize = sizes.marker,
            ),
            LineElement(; color = darker(BLUE), linestyle = :dash, linewidth = sizes.fit),
        ],
        ["Measured", "Model"],
    )
    fit_legend!(fig, legend)
    return finished(fig)
end

# --- registry --------------------------------------------------------------------------

"""
    GalleryFigure(name, description, canvas, fitted, draw)

One figure of the gallery: its name (file stem and name on the command line), its
composition type in one line, the canvas it is drawn on in canvas units, whether its
height follows the panel, and `draw(rng, sizes) -> Figure`, called under the theme. A
figure with equal scales on both axes (`fitted`) keeps the width of its canvas and takes
its height from the panel.
"""
struct GalleryFigure
    name::String
    description::String
    canvas::Tuple{Int, Int}
    fitted::Bool
    draw::Function
end

"Registry entry whose `draw(rng, sizes)` calls `draw_canvas(rng, sizes, canvas)`."
function gallery_figure(
    name::AbstractString,
    description::AbstractString,
    canvas::Tuple{Int, Int},
    draw_canvas::Function;
    fitted::Bool = false,
)
    draw = (rng, sizes) -> draw_canvas(rng, sizes, canvas)
    return GalleryFigure(String(name), String(description), canvas, fitted, draw)
end

"""
    FIGURES

The eight figures of the gallery: one per composition type, in the order of the standard
layout, and one for panels side by side.
"""
const FIGURES = GalleryFigure[
    gallery_figure(
        "time-series",
        "Time series, stacked dashboard",
        canvas_size(; panels = 2, strips = 1, wide = true),
        draw_time_series,
    ),
    gallery_figure(
        "scaling",
        "Log–log scaling with theory",
        canvas_size(; strips = 1),
        draw_scaling,
    ),
    gallery_figure(
        "spectrum",
        "Spectra and residuals, families of curves",
        canvas_size(; strips = 1),
        draw_spectrum,
    ),
    gallery_figure(
        "parameter-plane",
        "Two-dimensional parameter plane",
        canvas_size(),
        draw_parameter_plane;
        fitted = true,
    ),
    gallery_figure(
        "state-chart",
        "Categorical state chart",
        canvas_size(; wide = true),
        draw_state_chart,
    ),
    gallery_figure(
        "field",
        "Heat map of a field",
        canvas_size(),
        draw_field;
        fitted = true,
    ),
    gallery_figure(
        "corner",
        "Posterior corner plot",
        (first(canvas_size()), first(canvas_size())),
        draw_corner,
    ),
    gallery_figure(
        "comparison",
        "Two panels side by side on one canvas",
        canvas_size(; wide = true),
        draw_comparison,
    ),
]

# --- rendering -------------------------------------------------------------------------

"""
    render(figure::GalleryFigure, settings::Settings, out_dir::AbstractString) -> String

Draw `figure` from a `StableRNG` seeded with `settings.seed` under `theme_standard` at
the base font size, and export it with `save_figure` to `out_dir/<name>.<format>` at the
printed width of its canvas, `print_width`, and `settings.dpi`. An existing file is kept
as a numbered backup. The active theme is left as it was. Returns the path.
"""
function render(figure::GalleryFigure, settings::Settings, out_dir::AbstractString)
    rng = StableRNG(settings.seed)
    path = joinpath(out_dir, figure.name * "." * settings.format)
    with_theme(theme_standard()) do
        fig = figure.draw(rng, standard_sizes())
        save_figure(path, fig; dpi = settings.dpi)
    end
    return path
end

"""
    render_page_image(figure::GalleryFigure, settings::Settings, out_dir::AbstractString;
                      width_px::Integer) -> String

Draw `figure` as [`render`](@ref) does and write it as a PNG `width_px` pixels wide to
`out_dir/<name>.png`, for the documentation page. `out_dir` is created when missing and
an existing file is replaced, without backup: the images of the documentation are under
version control. The active theme is left as it was. Returns the path.

Throws `ArgumentError` unless `width_px >= 1`.
"""
function render_page_image(
    figure::GalleryFigure,
    settings::Settings,
    out_dir::AbstractString;
    width_px::Integer,
)
    width_px >= 1 || throw(ArgumentError("width_px must be at least 1, got $width_px"))
    rng = StableRNG(settings.seed)
    path = joinpath(out_dir, figure.name * ".png")
    mkpath(out_dir)
    with_theme(theme_standard()) do
        fig = figure.draw(rng, standard_sizes())
        Makie.save(path, fig; px_per_unit = width_px / size(fig.scene)[1])
    end
    return path
end

"""
    png_size(path::AbstractString) -> Tuple{Int, Int}

Width and height in pixels of the PNG at `path`, read from its IHDR chunk: bytes 17 to 24
of the file, two big-endian `UInt32`. Throws an `ArgumentError` unless the file holds at
least 24 bytes, opens with the PNG signature and has `IHDR` as its first chunk type
(bytes 13 to 16).
"""
function png_size(path::AbstractString)
    bytes = open(io -> read(io, 24), path)
    signature = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
    (length(bytes) == 24 && bytes[1:8] == signature && bytes[13:16] == codeunits("IHDR")) ||
        throw(ArgumentError("$path is not a PNG"))
    word(at) = Int(ntoh(only(reinterpret(UInt32, bytes[at:(at + 3)]))))
    return (word(17), word(21))
end

"""
    drawing_sources(tool::AbstractString) -> Vector{String}

Files of the tool the images are drawn from, relative to `tool` and with `/` as separator
on every platform, in a fixed order: every `.jl` file below `src/` at any depth, sorted as
strings, then `gallery/gallery.jl`, `config.toml`, `Project.toml` and
`gallery/Project.toml`.
"""
function drawing_sources(tool::AbstractString)
    sources = String[]
    for (root, _, files) in walkdir(joinpath(tool, "src"))
        for file in files
            endswith(file, ".jl") || continue
            relative = relpath(joinpath(root, file), tool)
            push!(sources, join(splitpath(relative), '/'))
        end
    end
    sort!(sources)
    return vcat(
        sources,
        ["gallery/gallery.jl", "config.toml", "Project.toml", "gallery/Project.toml"],
    )
end

"""
    drawing_digest(tool::AbstractString = <figure-standard>) -> String

SHA-256, in hexadecimal, over the files an image of the gallery is drawn from
([`drawing_sources`](@ref)): the sources of the package (every `.jl` file below `src/`),
`gallery/gallery.jl`, `config.toml`, and the project files `Project.toml` and
`gallery/Project.toml`, which hold the bounds of the dependencies and the source of the
package the images are drawn with; each as its relative path and its bytes, in a fixed
order. Any edit of these files changes it, so an image recorded with another digest may be
older than the code that would draw it.
"""
function drawing_digest(tool::AbstractString = dirname(@__DIR__))
    context = SHA.SHA256_CTX()
    for file in drawing_sources(tool)
        SHA.update!(context, codeunits(replace(file, '\\' => '/')))
        SHA.update!(context, UInt8[0x00])
        SHA.update!(context, read(joinpath(tool, file)))
        SHA.update!(context, UInt8[0x00])
    end
    return bytes2hex(SHA.digest!(context))
end

"""
Digest of the drawing sources as they were when this file was loaded: what this process
draws with.
"""
const LOADED_SOURCES = drawing_digest()

"""
    is_extension(loaded::Module) -> Bool

Whether `loaded` is a package extension: its `pkgdir` holds a `JuliaProject.toml` or
`Project.toml` whose `name` differs from the name of the module, that of the package it
extends. A module without a `pkgdir`, or whose project file cannot be read or names no
package, is not taken for one.
"""
function is_extension(loaded::Module)
    directory = pkgdir(loaded)
    directory === nothing && return false
    # Julia reads JuliaProject.toml in preference to Project.toml
    candidates = joinpath.(directory, ("JuliaProject.toml", "Project.toml"))
    index = findfirst(isfile, candidates)
    index === nothing && return false
    project = try
        TOML.parsefile(candidates[index])
    catch err
        err isa Union{SystemError, Base.IOError, TOML.ParserError} || rethrow()
        return false
    end
    name = get(project, "name", nothing)
    return name isa AbstractString && name != String(nameof(loaded))
end

"""
    loaded_packages() -> Dict{String, Any}

Name => version string of every loaded package that has a version (`pkgversion`), read
from `Base.loaded_modules_array()`, which takes the lock under which packages are loaded.
Extensions are left out ([`is_extension`](@ref)). When two packages of one name are
loaded, the second and later ones are recorded as `"Name [uuid]"`, with the UUID of their
`Base.PkgId`.
"""
function loaded_packages()
    packages = Dict{String, Any}()
    for loaded in Base.loaded_modules_array()
        version = pkgversion(loaded)
        (version === nothing || is_extension(loaded)) && continue
        id = Base.PkgId(loaded)
        name = haskey(packages, id.name) ? "$(id.name) [$(id.uuid)]" : id.name
        packages[name] = string(version)
    end
    return packages
end

"""
    render_documentation(assets_dir::AbstractString, settings::Settings;
                         commit::AbstractString, dirty::Bool,
                         tool::AbstractString = <figure-standard>) -> String

Draw every figure of [`FIGURES`](@ref) into `assets_dir/<name>.png` at
`PAGE_PX_PER_UNIT` pixels per canvas unit ([`render_page_image`](@ref)) and write the
record `assets_dir/PROVENANCE.toml`: under `[render]` the `commit` of the source and
whether its working tree was `dirty`, as the caller found them, the digest of the files
the images are drawn from as this process loaded them ([`LOADED_SOURCES`](@ref)), the
seed, the pixels per unit, the Julia version, the `machine` (`Sys.MACHINE`), the `cpu`
model (as `Sys.cpu_info` gives it, empty where it gives none), the SHA-256 of the
`Manifest.toml` beside the active project file (`manifest_sha256`, empty when there
is none) and the version of every package loaded once the images are drawn
([`loaded_packages`](@ref)), which includes the font, LaTeX and rasterisation libraries;
under `[assets]` the size in bytes, the SHA-256 and the pixel size of every image.
Existing images and an existing record are replaced. Returns the path of the record.

Throws an `ErrorException`, before anything is drawn, when the drawing sources on disk,
those of `tool`, differ from those this process loaded ([`drawing_digest`](@ref)), and,
after the last image and before the record is written, when they changed while the images
were drawn.
"""
function render_documentation(
    assets_dir::AbstractString,
    settings::Settings;
    commit::AbstractString,
    dirty::Bool,
    tool::AbstractString = dirname(@__DIR__),
)
    drawing_digest(tool) == LOADED_SOURCES || error(
        "the drawing sources have changed since this process loaded them; " *
        "start a new process to draw from what is on disk",
    )
    assets = Dict{String, Any}()
    for figure in FIGURES
        width_px = round(Int, PAGE_PX_PER_UNIT * figure.canvas[1])
        path = render_page_image(figure, settings, assets_dir; width_px)
        width, height = png_size(path)
        assets[basename(path)] = Dict{String, Any}(
            "bytes" => filesize(path),
            "sha256" => bytes2hex(open(sha256, path)),
            "width_px" => width,
            "height_px" => height,
        )
    end
    drawing_digest(tool) == LOADED_SOURCES || error(
        "the drawing sources changed while the images were drawn; the images in " *
        "$assets_dir belong to no one state of the sources: draw again",
    )
    project = Base.active_project()
    manifest = project === nothing ? "" : joinpath(dirname(project), "Manifest.toml")
    manifest_sha256 = isfile(manifest) ? bytes2hex(open(sha256, manifest)) : ""
    processors = Sys.cpu_info()
    cpu = isempty(processors) ? "" : String(strip(first(processors).model))
    record = Dict{String, Any}(
        "render" => Dict{String, Any}(
            "commit" => String(commit),
            "dirty" => dirty,
            "sources_sha256" => LOADED_SOURCES,
            "seed" => settings.seed,
            "px_per_unit" => PAGE_PX_PER_UNIT,
            "julia" => string(VERSION),
            "machine" => Sys.MACHINE,
            "cpu" => cpu,
            "manifest_sha256" => manifest_sha256,
            "packages" => loaded_packages(),
        ),
        "assets" => assets,
    )
    path = joinpath(assets_dir, "PROVENANCE.toml")
    open(path, "w") do io
        println(io, "# Record of the images of gallery.md, written by docs/render.jl: the")
        println(io, "# commit, the digest of the drawing sources and the seed they were")
        println(io, "# drawn from, the machine and the versions of the packages that drew")
        println(io, "# them, and each file.")
        println(io)
        TOML.print(io, record; sorted = true)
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
        composition type of the standard layout and one of two panels side by side, from
        synthetic data, each exported at the printed width of its canvas

        Usage:
          julia run.jl figure-standard --out-dir DIR [--format pdf|png|svg] [--only NAME]...
                                       [--config PATH]
          julia run.jl figure-standard --list
          julia run.jl figure-standard --help

          --out-dir DIR     directory of the exports, created when missing
          --format FORMAT   pdf, png or svg (default: [output].format)
          --only NAME       render the figure NAME only; may be repeated (see --list)
          --config PATH     configuration file (default: config.toml next to the tool)
          --list            list the figures: name, canvas (fit: height from the panel),
                            composition type
          -h, --help
        """,
    )
    return nothing
end

"""
Print one line per figure to `io`: name, canvas and composition type. The canvas of a
figure whose height follows its panel reads `900 × fit`: the height is known only once the
figure is drawn.
"""
function print_list(io::IO = stdout)
    for figure in FIGURES
        height = figure.fitted ? "fit" : string(figure.canvas[2])
        println(
            io,
            @sprintf(
                "%-16s %4d × %-4s  %s",
                figure.name,
                figure.canvas[1],
                height,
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
one line per figure to `io`: name, printed width [mm] and path. `--list` and `--help`
print and render nothing. Returns 0. An unknown option,
a missing value, a missing `--out-dir`, an invalid format or an unknown figure name is
an `ArgumentError`, as are, before the first figure is drawn, an `--out-dir` that exists
and is not a directory or cannot be created, and a target file of a selected figure that
is an existing directory. An `ArgumentError` thrown while a figure is drawn or exported is
rethrown as an `ErrorException` naming the figure; other exceptions pass unchanged.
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
    (format === nothing || format in FORMATS) ||
        throw(ArgumentError("--format must be one of pdf, png, svg, got '$format'"))
    selected = select_figures(only)
    if list
        print_list(io)
        return 0
    end
    out_dir === nothing && throw(ArgumentError("--out-dir is required; see --help"))
    settings = load_settings(config_path)
    if format !== nothing
        settings = Settings(settings.dpi, settings.max_megapixels, settings.seed, format)
        # the size of a PNG is checked for the format that is written
        check_raster(settings)
    end
    directory = abspath(out_dir)
    (ispath(directory) && !isdir(directory)) &&
        throw(ArgumentError("--out-dir '$out_dir' exists and is not a directory"))
    try
        mkpath(directory)
    catch err
        err isa Union{SystemError, Base.IOError} || rethrow()
        throw(
            ArgumentError(
                "--out-dir '$out_dir' cannot be created: $(sprint(showerror, err))",
            ),
        )
    end
    # every target is checked before the first figure is drawn
    for figure in selected
        target = joinpath(directory, figure.name * "." * settings.format)
        isdir(target) &&
            throw(ArgumentError("$target is a directory: no figure can be written there"))
    end
    for figure in selected
        # a failure inside the drawing or the export is not a fault of the command line
        path = try
            render(figure, settings, directory)
        catch err
            err isa ArgumentError || rethrow()
            error("drawing $(figure.name) failed: $(err.msg)")
        end
        printed = print_width(figure.canvas[1])
        println(io, @sprintf("%-16s %5.1f mm  %s", figure.name, printed, path))
    end
    return 0
end

end # module Gallery
