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

Throws `ArgumentError` when `value` is not positive and finite.

# Example
```julia
power_label(20)      # "20"
power_label(0.1)     # 10⁻¹
power_label(2.5e-4)  # 2.5×10⁻⁴
power_label(9.996)   # "10"
```
"""
function power_label(value::Real; plain::Bool = false)
    (isfinite(value) && value > 0) ||
        throw(ArgumentError("value must be positive and finite, got $value"))
    m, k = decompose(Float64(value))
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
    log_ticks(low::Real, high::Real) -> Tuple{Vector{Float64}, Vector{Any}}

Tick positions, ascending, and labels of a logarithmic axis holding `[low, high]`, in
the form `Axis(...; xticks = log_ticks(low, high))` takes. A range of three decades or
more is ticked at its decades, thinned evenly in the exponent to at most seven. A
shorter range is ticked at 1, 2 and 5 times its decades, without the 2× values when
there would be more than seven ticks. When fewer than two of those fall inside, the
ticks are linear (Wilkinson's algorithm, three to about five of them) and their labels
carry as many digits as tell them apart, with a common power of ten outside the range of
plain decimals. The labels keep one style for the whole axis: plain decimals while every
tick lies within `[10⁻³, 10⁴]`, [`power_label`](@ref) otherwise.

Throws `ArgumentError` unless `low` and `high` are finite with `0 < low < high`.

# Example
```julia
log_ticks(0.01, 100)  # 0.01, 0.1, 1, 10, 100
log_ticks(1, 50)      # 1, 2, 5, 10, 20, 50
log_ticks(1e-2, 1e6)  # 10⁻², 1, 10², 10⁴, 10⁶
```
"""
function log_ticks(low::Real, high::Real)
    (isfinite(low) && isfinite(high) && 0 < low < high) ||
        throw(ArgumentError("need finite 0 < low < high, got low = $low, high = $high"))
    lo = Float64(low)
    hi = Float64(high)
    inside(v) = lo * (1 - TICK_TOLERANCE) <= v <= hi * (1 + TICK_TOLERANCE)
    in_plain_window(v) = 1.0e-3 * (1 - TICK_TOLERANCE) <= v <= 1.0e4 * (1 + TICK_TOLERANCE)
    positions = Float64[]
    # the tolerance keeps a range of exactly three decades on this side whatever the
    # last bit of its logarithms
    if log10(hi) - log10(lo) >= 3 - TICK_TOLERANCE
        first_decade = ceil(Int, log10(lo) - TICK_TOLERANCE)
        last_decade = floor(Int, log10(hi) + TICK_TOLERANCE)
        exponents = first_decade:last_decade
        step = max(1, ceil(Int, length(exponents) / 7))
        for k in exponents
            mod(k, step) == 0 && push!(positions, 10.0^k)
        end
    else
        ladder = Tuple{Float64, Float64}[]
        for k in floor(Int, log10(lo)):ceil(Int, log10(hi)), mantissa in (1.0, 2.0, 5.0)
            v = mantissa * 10.0^k
            inside(v) && push!(ladder, (v, mantissa))
        end
        # at most seven labels here as well: a longer ladder gives up its 2× values
        length(ladder) > 7 && filter!(entry -> last(entry) != 2.0, ladder)
        positions = Float64[first(entry) for entry in ladder]
        if length(positions) < 2
            # binary noise of the linear ticks, such as 1.2000000000000002, is dropped
            linear = Makie.get_tickvalues(Makie.WilkinsonTicks(5; k_min = 3), lo, hi)
            positions = Float64[round(v; sigdigits = 12) for v in linear]
            sort!(filter!(inside, positions))
            return (positions, linear_labels(positions, all(in_plain_window, positions)))
        end
    end
    sort!(positions)
    plain = all(in_plain_window, positions)
    labels = Any[power_label(v; plain) for v in positions]
    return (positions, labels)
end

"""
    axis_multiplier(low::Real, high::Real) -> Int

Exponent `n` of the common factor 10ⁿ to take out of the tick labels of a linear axis
holding `[low, high]`: 0 when the larger magnitude `max(|low|, |high|)` is zero or lies
within `[10⁻³, 10⁴)`, where the values read well as they are; otherwise the decade of
that magnitude. The result is never 1, so neither ×10⁰ nor ×10¹ is ever shown.

Throws `ArgumentError` when `low` or `high` is not finite.

# Example
```julia
n = axis_multiplier(0, 8e-4)  # -4
Axis(fig[1, 1]; ytickformat = multiplier_format(n))
```
"""
function axis_multiplier(low::Real, high::Real)
    (isfinite(low) && isfinite(high)) ||
        throw(ArgumentError("low and high must be finite, got $low and $high"))
    m = Float64(max(abs(low), abs(high)))
    m == 0 && return 0
    1.0e-3 <= m < 1.0e4 && return 0
    k = floor(Int, log10(m))
    # an exact power of ten whose log10 falls short of the integer
    m >= 10.0^(k + 1) * (1 - 1.0e-12) && (k += 1)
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

"Decimals, at most `MAX_DECIMALS`, at which every value of `values` is printed exactly."
function label_decimals(values::Vector{Float64})
    for d in 0:MAX_DECIMALS
        exact(c) = abs(round(c; digits = d) - c) <= TICK_TOLERANCE * max(1, abs(c))
        all(exact, values) && return d
    end
    return MAX_DECIMALS
end

"A printed number with the minus sign U+2212, and a negative zero without sign."
function signed_label(text::String)
    if startswith(text, "-") && all(ch -> ch == '0' || ch == '.', SubString(text, 2))
        return String(SubString(text, 2))
    end
    return minus_sign(text)
end

"Labels of the tick values `values` divided by `scale`, all with the same decimals."
function scaled_labels(values, scale::Float64)
    scaled = Float64[Float64(v) / scale for v in values]
    d = label_decimals(scaled)
    return String[signed_label(@sprintf("%.*f", d, c)) for c in scaled]
end

"""
    linear_labels(positions::Vector{Float64}, plain::Bool) -> Vector{Any}

Labels of linear ticks on a logarithmic axis, with as many decimals as tell the ticks
apart: plain decimals when `plain`, otherwise mantissas of the power of ten of the
largest tick, `m×10ⁿ`.
"""
function linear_labels(positions::Vector{Float64}, plain::Bool)
    (plain || isempty(positions)) && return Any[scaled_labels(positions, 1.0)...]
    k = last(decompose(maximum(positions)))
    exponent = minus_sign(string(k))
    labels = Any[]
    for mantissa in scaled_labels(positions, 10.0^k)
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
decimals (at most nine) that represent every one of them, the minus sign U+2212, and no
sign on zero.

Throws `ArgumentError` for `exponent = 1`, which is folded into the tick values.

# Example
```julia
multiplier_format(-4)([2.5e-4, 5e-4])  # ["2.5", "5.0"]
```
"""
function multiplier_format(exponent::Integer)
    exponent == 1 &&
        throw(ArgumentError("exponent must not be 1, which is folded into the tick values"))
    scale = 10.0^exponent
    return values -> scaled_labels(values, scale)
end
