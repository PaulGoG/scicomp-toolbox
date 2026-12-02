# Tick labels under the power-of-ten rules of the standard layout: 10⁰ reads 1
# and 10¹ reads 10, a product with 10⁻¹, 10⁰ or 10¹ is written out, 1×10ⁿ reads 10ⁿ, and
# no label is in computer notation. Minus signs are U+2212 throughout.

"Relative tolerance of the comparisons of tick positions with the limits of an axis."
const TICK_TOLERANCE = 1.0e-9

"`text` with every hyphen-minus replaced by the minus sign U+2212."
minus_sign(text::AbstractString) = replace(text, "-" => "−")

"""
    decompose(value::Float64) -> Tuple{Float64, Int}

Mantissa `m` with `1 <= m < 10` and exponent `k` of `value` rounded to three significant
digits, `value ≈ m × 10^k`; robust for powers of ten that are inexact in binary and for
subnormal and very large values.
"""
function decompose(value::Float64)
    if !(1.0e-300 <= value <= 1.0e300)
        # 10.0^k underflows or overflows out here; the mantissa comes from the logarithm
        k = floor(Int, log10(value))
        m = round(exp10(log10(value) - k); sigdigits = 3)
        return m >= 10 ? (m / 10, k + 1) : (m, k)
    end
    rounded = round(value; sigdigits = 3)
    k = floor(Int, log10(rounded))
    m = round(rounded / 10.0^k; sigdigits = 3)
    # log10 of an inexact power of ten can land on either side of the integer
    if m >= 10
        m /= 10
        k += 1
    elseif m < 1
        m = round(m * 10; sigdigits = 3)
        k -= 1
    end
    return (m, k)
end

"""
    plain_decimal(m::Float64, k::Int) -> String

`m × 10^k` in fixed notation, without exponent, trailing zeros or trailing point. The
digits are those of the three-digit mantissa, so that a large value reads `1000…` and not
the binary expansion a float prints.
"""
function plain_decimal(m::Float64, k::Int)
    digits = string(round(Int, 100 * m))
    k >= 2 && return digits * "0"^(k - 2)
    # the decimal point stands 2 - k places from the right
    places = 2 - k
    padded = lpad(digits, places + 1, '0')
    whole = padded[1:(end - places)]
    fraction = rstrip(padded[(end - places + 1):end], '0')
    return isempty(fraction) ? String(whole) : string(whole, ".", fraction)
end

"""
    power_label(value::Real; plain::Bool = false) -> Union{String, Makie.RichText}

Tick label of the positive magnitude `value`, rounded to three significant digits. With
`plain = true` the label is a plain decimal (`0.001`, `0.25`, `25`, `10000`). Otherwise
10⁰ reads `1` and 10¹ reads `10`; a product with 10⁻¹, 10⁰ or 10¹ is written out (`0.2`,
`5`, `20`); any other power of ten reads `10ⁿ`, and any other product `m×10ⁿ` (`2×10²`,
`2.5×10⁻⁴`), with the exponent as a superscript and the minus sign U+2212. A written-out
label is a `String`, a power of ten `Makie.RichText`.

Throws `ArgumentError` unless `value` converted to `Float64` is positive and finite.

# Example
```julia
power_label(20)      # "20"
power_label(0.1)     # 10⁻¹
power_label(2.5e-4)  # 2.5×10⁻⁴
power_label(9.996)   # "10"
```
"""
function power_label(value::Real; plain::Bool = false)
    v = Float64(value)
    (isfinite(v) && v > 0) ||
        throw(ArgumentError("value must be positive and finite as a Float64, got $value"))
    m, k = decompose(v)
    plain && return plain_decimal(m, k)
    exponent = minus_sign(string(k))
    if m == 1
        k == 0 && return "1"
        k == 1 && return "10"
        return rich("10", superscript(exponent))
    end
    k in (-1, 0, 1) && return plain_decimal(m, k)
    return rich(plain_decimal(m, 0) * "×10", superscript(exponent))
end

"""
    log_ticks(low::Real, high::Real; style::Symbol = :auto)
        -> Tuple{Vector{Float64}, Vector{Any}}

Tick positions, ascending, and labels of a logarithmic axis holding `[low, high]`, in
the form `Axis(...; xticks = log_ticks(low, high))` takes. With three or more decades
inside the range, the ticks are its decades, thinned evenly in the exponent to at most
seven. With at most two, they are 1, 2 and 5 times the decades, at most eight ticks.
When fewer than three of those fall inside, the ticks are linear (Wilkinson's algorithm,
three to six of them) and their labels carry as many digits as tell them apart,
with a common power of ten unless that factor would be 10⁻¹, 10⁰ or 10¹.

The labels keep one style for the whole axis. Under `style = :auto` they are plain
decimals when every tick lies within `[10⁻³, 10⁴]` and the ticks span at most four
decades, and [`power_label`](@ref) otherwise; `style = :plain` or `:power` fixes the
style, for the sibling figures of a set. On an axis of powers that carries a 2× or 5×
value, the decade 10⁻¹ is written `0.1`, like its neighbours `0.2` and `0.5`; on an axis
of decades alone it stays 10⁻¹.

Throws `ArgumentError` unless `low` and `high` converted to `Float64` are finite with
`0 < low < high`, and for a `style` other than `:auto`, `:plain` and `:power`.

# Example
```julia
log_ticks(0.01, 100)                  # 0.01, 0.1, 1, 10, 100
log_ticks(1, 50)                      # 1, 2, 5, 10, 20, 50
log_ticks(1e-2, 1e6)                  # 10⁻², 1, 10², 10⁴, 10⁶
log_ticks(0.01, 100; style = :power)  # 10⁻², 10⁻¹, 1, 10, 10²
```
"""
function log_ticks(low::Real, high::Real; style::Symbol = :auto)
    lo = Float64(low)
    hi = Float64(high)
    (isfinite(lo) && isfinite(hi) && 0 < lo < hi) || throw(
        ArgumentError(
            "need finite 0 < low < high as Float64, got low = $low, high = $high",
        ),
    )
    style in (:auto, :plain, :power) || throw(
        ArgumentError("style must be one of :auto, :plain, :power, got $(repr(style))"),
    )
    # the tolerance carries the upper end of the range to infinity near `floatmax()`
    inside(v) = isfinite(v) && lo * (1 - TICK_TOLERANCE) <= v <= hi * (1 + TICK_TOLERANCE)
    in_plain_window(v) = 1.0e-3 * (1 - TICK_TOLERANCE) <= v <= 1.0e4 * (1 + TICK_TOLERANCE)
    function plain_style(positions)
        style == :plain && return true
        (style == :auto && !isempty(positions)) || return false
        all(in_plain_window, positions) || return false
        return log10(maximum(positions) / minimum(positions)) <= 4 + TICK_TOLERANCE
    end
    # the scan covers every decade within the tolerance of either end, whatever the
    # last bit of the logarithms; `inside` decides
    scan = floor(Int, log10(lo) - TICK_TOLERANCE):ceil(Int, log10(hi) + TICK_TOLERANCE)
    decades = Int[k for k in scan if inside(10.0^k)]
    # value, mantissa and exponent of every tick
    ticks = Tuple{Float64, Float64, Int}[]
    if length(decades) >= 3
        step = max(1, ceil(Int, length(decades) / 7))
        for k in decades
            mod(k, step) == 0 && push!(ticks, (10.0^k, 1.0, k))
        end
    else
        for k in floor(Int, log10(lo)):ceil(Int, log10(hi)), mantissa in (1.0, 2.0, 5.0)
            v = mantissa * 10.0^k
            inside(v) && push!(ticks, (v, mantissa, k))
        end
        # two labels do not make a scale
        if length(ticks) < 3
            locator = Makie.WilkinsonTicks(5; k_min = 3, k_max = 6)
            linear = Makie.get_tickvalues(locator, lo, hi)
            # binary noise of the linear ticks, such as 1.2000000000000002, is dropped:
            # a tick moves to its rounding to 12 digits only within 16 units in the last
            # place, so the ticks of a very narrow range keep their positions
            function denoised(v)
                rounded = round(Float64(v); sigdigits = 12)
                return abs(rounded - v) <= 16 * eps(Float64(v)) ? rounded : Float64(v)
            end
            positions = Float64[denoised(v) for v in linear]
            sort!(filter!(inside, positions))
            return (positions, linear_labels(positions, plain_style(positions)))
        end
    end
    sort!(ticks; by = first)
    positions = Float64[first(tick) for tick in ticks]
    plain = plain_style(positions)
    # beside 0.2 and 0.5 the decade 10⁻¹ reads 0.1 as well
    intermediates = any(tick -> tick[2] != 1.0, ticks)
    labels = Any[]
    for (v, mantissa, k) in ticks
        if plain
            push!(labels, power_label(v; plain = true))
        elseif intermediates && mantissa == 1.0 && k == -1
            push!(labels, "0.1")
        else
            push!(labels, power_label(v))
        end
    end
    return (positions, labels)
end

"""
    axis_multiplier(low::Real, high::Real) -> Int

Exponent `n` of the common factor 10ⁿ to take out of the tick labels of a linear axis
holding `[low, high]`: 0 when the larger magnitude `max(|low|, |high|)` is zero or lies
within `[10⁻³, 10⁴)`, where the values read well as they are; otherwise the decade of
that magnitude as [`decade_exponent`](@ref) counts it. The result is never 1, so neither
×10⁰ nor ×10¹ is ever shown.

Throws `ArgumentError` when `low` or `high` converted to `Float64` is not finite.

# Example
```julia
n = axis_multiplier(0, 8e-4)  # -4
Axis(fig[1, 1]; ytickformat = multiplier_format(n))
```
"""
function axis_multiplier(low::Real, high::Real)
    (isfinite(low) && isfinite(high)) ||
        throw(ArgumentError("low and high must be finite, got $low and $high"))
    m = max(abs(Float64(low)), abs(Float64(high)))
    isfinite(m) || throw(
        ArgumentError(
            "low and high must lie within the range of Float64, got $low and $high",
        ),
    )
    m == 0 && return 0
    1.0e-3 <= m < 1.0e4 && return 0
    return decade_exponent(m)
end

"""
    decade_exponent(value::Float64) -> Int

The exponent n with 10ⁿ ≤ `value` < 10ⁿ⁺¹ for a positive finite `value`, where a value
less than a relative `TICK_TOLERANCE` below 10ⁿ⁺¹ counts as 10ⁿ⁺¹. The margin covers the
powers of ten, at which `log10` may fall short of the integer, and the values that the
labels, which round at the same tolerance, would print as 10ⁿ⁺¹: a mantissa that prints
as 10 is never produced. The quotient `value / 10ⁿ⁺¹` is that of
[`scaled_values`](@ref), exact also where 10ⁿ⁺¹ is not a normal float.
"""
function decade_exponent(value::Float64)
    k = floor(Int, log10(value))
    only(scaled_values((value,), k + 1)) >= 1 - TICK_TOLERANCE && (k += 1)
    return k
end

"""
    multiplier_label(exponent::Integer) -> Makie.RichText

Label `×10ⁿ` of the common factor of a linear axis, with the exponent as a superscript
and the minus sign U+2212, to be placed at the end of the axis.

Throws `ArgumentError` for `exponent` 0 or 1: a ×10⁰ multiplier is never shown, and ×10¹
is folded into the tick values.

# Example
```julia
n = axis_multiplier(0, 8e-4)
Label(fig[1, 1, Top()], multiplier_label(n); halign = :left)
```
"""
function multiplier_label(exponent::Integer)
    exponent in (0, 1) && throw(ArgumentError("exponent must not be 0 or 1, got $exponent"))
    return rich("×10", superscript(minus_sign(string(exponent))))
end

"Largest number of decimals of a tick label; the tolerance of the ticks ends there."
const MAX_DECIMALS = 9

"Largest number of decimals of a label that tells ticks closer than the tolerance apart."
const MAX_DECIMALS_APART = 17

"""
    label_decimals(values::Vector{Float64}) -> Int

Decimals at which every value of `values` is printed exactly within the tolerance, at most
`MAX_DECIMALS`, and at which values that are not the same tick print different labels,
if need be with up to `MAX_DECIMALS_APART` decimals. Values within 16 units in the last
place of the largest magnitude count as the same tick written with binary noise.
"""
function label_decimals(values::Vector{Float64})
    noise = 16 * eps(maximum(abs, values; init = 0.0))
    pairs = [
        (i, j) for i in eachindex(values) for
        j in eachindex(values) if i < j && abs(values[i] - values[j]) > noise
    ]
    # compared as printed, since `round` and `@sprintf` may round a halfway value
    # differently, and after the sign of a zero is dropped
    function apart(d)
        labels = [signed_label(@sprintf("%.*f", d, c)) for c in values]
        return all(((i, j),) -> labels[i] != labels[j], pairs)
    end
    for d in 0:MAX_DECIMALS
        exact(c) = abs(round(c; digits = d) - c) <= TICK_TOLERANCE * max(1, abs(c))
        all(exact, values) && apart(d) && return d
    end
    # ticks that share a label at MAX_DECIMALS, which always prints exactly within the
    # tolerance: more decimals until they print apart
    for d in MAX_DECIMALS:MAX_DECIMALS_APART
        apart(d) && return d
    end
    return MAX_DECIMALS_APART
end

"A printed number with the minus sign U+2212, and a negative zero without sign."
function signed_label(text::String)
    if startswith(text, "-") && all(ch -> ch == '0' || ch == '.', SubString(text, 2))
        return String(SubString(text, 2))
    end
    return minus_sign(text)
end

"""
    scaled_values(values, exponent::Integer) -> Vector{Float64}

`values` divided by 10^`exponent`, in two steps where 10^`exponent` is not a normal
float (below `floatmin(Float64)` or beyond `floatmax(Float64)`), so that the quotient
keeps full precision.
"""
function scaled_values(values, exponent::Integer)
    scale = 10.0^exponent
    floatmin(Float64) <= scale <= floatmax(Float64) &&
        return Float64[Float64(v) / scale for v in values]
    half = exponent ÷ 2
    return Float64[Float64(v) / 10.0^half / 10.0^(exponent - half) for v in values]
end

"Labels of `values`, all with the same decimals: the fewest that represent every value."
function decimal_labels(values::Vector{Float64})
    d = label_decimals(values)
    return String[signed_label(@sprintf("%.*f", d, c)) for c in values]
end

"""
    shift_decimal(text::AbstractString, places::Integer) -> String

The unsigned decimal number `text` multiplied by 10^`places`, by moving its point and
filling with zeros. No arithmetic is involved, so a large or small value keeps the
digits of `text` instead of the binary expansion a float would print.
"""
function shift_decimal(text::AbstractString, places::Integer)
    whole, fraction = occursin('.', text) ? split(text, '.') : (text, "")
    digits = whole * fraction
    # digits to the left of the point after the shift
    point = length(whole) + places
    point <= 0 && return "0." * "0"^(-point) * digits
    if point >= length(digits)
        number = lstrip(digits * "0"^(point - length(digits)), '0')
        return isempty(number) ? "0" : String(number)
    end
    left = lstrip(digits[1:point], '0')
    return (isempty(left) ? "0" : left) * "." * digits[(point + 1):end]
end

"""
    linear_labels(positions::Vector{Float64}, plain::Bool) -> Vector{Any}

Labels of linear ticks on a logarithmic axis, with as many digits as tell the ticks
apart: plain decimals when `plain`, otherwise mantissas of the power of ten of the
largest tick, `m×10ⁿ`. A power of ten of 10⁻¹, 10⁰ or 10¹ gives plain decimals as well,
so that such a factor is never shown. The digits are those of the mantissas at every
magnitude: a plain decimal is the mantissa with its point moved.
"""
function linear_labels(positions::Vector{Float64}, plain::Bool)
    isempty(positions) && return Any[]
    # the decade of the largest tick itself: rounded to three digits first, 99980 would
    # count as 10⁵ and give mantissas below one
    k = decade_exponent(maximum(positions))
    mantissas = decimal_labels(scaled_values(positions, k))
    (plain || k in (-1, 0, 1)) && return Any[shift_decimal(m, k) for m in mantissas]
    exponent = minus_sign(string(k))
    labels = Any[]
    for mantissa in mantissas
        base = mantissa == "1" ? "10" : mantissa * "×10"
        push!(labels, rich(base, superscript(exponent)))
    end
    return labels
end

"""
    multiplier_format(exponent::Integer) -> Function

Tick format of a linear axis whose labels carry the common factor 10^`exponent`, for
`Axis(...; ytickformat = multiplier_format(n))`. The returned function maps the tick
values to labels: each value divided by 10^`exponent`, all printed with the fewest
decimals (at most nine) that represent every one of them and tell distinct values apart,
more where ticks lie closer than that, the minus sign U+2212, and no sign on zero.

Throws `ArgumentError` for `exponent = 1`, which is folded into the tick values, and for
an exponent outside −324 to 308, the decades of `Float64`.

# Example
```julia
multiplier_format(-4)([2.5e-4, 5e-4])  # ["2.5", "5.0"]
```
"""
function multiplier_format(exponent::Integer)
    exponent == 1 &&
        throw(ArgumentError("exponent must not be 1, which is folded into the tick values"))
    -324 <= exponent <= 308 || throw(
        ArgumentError(
            "exponent must lie within -324 and 308, the decades of Float64, got $exponent",
        ),
    )
    return values -> decimal_labels(scaled_values(values, exponent))
end
