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
    # the tolerance carries the upper end of the range to infinity near `floatmax()`; a
    # thousandth of the range bounds it, so that the ticks of a range a few units in the
    # last place wide are held to that range
    slack = NOISE_SPAN_FRACTION * (hi - lo)
    inside(v) =
        isfinite(v) &&
        max(lo * (1 - TICK_TOLERANCE), lo - slack) <=
        v <=
        min(hi * (1 + TICK_TOLERANCE), hi + slack)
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
            # place and a thousandth of the range, so the ticks of a range a few such
            # units wide keep their positions and their spacing
            function denoised(v)
                rounded = round(Float64(v); sigdigits = 12)
                within = min(NOISE_ULPS * eps(Float64(v)), NOISE_SPAN_FRACTION * (hi - lo))
                return abs(rounded - v) <= within ? rounded : Float64(v)
            end
            positions = Float64[denoised(v) for v in linear]
            allunique(positions) || (positions = Float64[Float64(v) for v in linear])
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

The exponent n of the decade in which the label of the positive finite `value` lies, for
[`axis_multiplier`](@ref): 10ⁿ ≤ `value` < 10ⁿ⁺¹, except that a value whose mantissa
`value / 10ⁿ` reads `10` at the nine significant digits of a label
([`mantissa_digits`](@ref)) counts as 10ⁿ⁺¹. The decade is decided on the printed digits,
so that no mantissa prints as 10; this also covers the powers of ten at which `log10`
falls short of the integer.
"""
function decade_exponent(value::Float64)
    k = floor(Int, log10(value))
    startswith(mantissa_digits(value, k), "10.") && (k += 1)
    return k
end

"""
    mantissa_digits(value::Float64, exponent::Integer) -> String

`value / 10^exponent` printed with eight decimals, nine significant digits for a mantissa
between 1 and 10; the quotient is that of [`scaled_values`](@ref).
"""
function mantissa_digits(value::Float64, exponent::Integer)
    return @sprintf("%.*f", MANTISSA_DECIMALS, only(scaled_values((value,), exponent)))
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

"Significant digits at which tick values are read: binary noise lies far beyond them."
const LABEL_DIGITS = 9

"Decimals of a mantissa between 1 and 10 read at `LABEL_DIGITS` significant digits."
const MANTISSA_DECIMALS = LABEL_DIGITS - 1

"""
Largest number of decimals of a label that tells apart ticks which agree in their first
`LABEL_DIGITS` digits: it separates any two `Float64` values of magnitude 10⁻³ or more,
the smallest an axis without multiplier carries.
"""
const MAX_DECIMALS_APART = 20

"Units in the last place within which two values are one tick written with binary noise."
const NOISE_ULPS = 16

"Fraction of the range of the ticks below which such a pair counts as one tick."
const NOISE_SPAN_FRACTION = 1.0e-3

"""
Largest distance of a tick from the value its label states, as a fraction of the
smallest distance between two ticks.
"""
const LABEL_ACCURACY = 0.1

"""
    label_decimals(values::Vector{Float64}, exponent::Integer = 0) -> Int

Decimals of the labels of `values` as multiples of 10^`exponent`. The multiples are read
at `LABEL_DIGITS` significant digits of the largest magnitude, printed as decimals, and
the labels take the fewest decimals that keep every digit read; binary noise such as
0.30000000000000004 lies beyond those digits. The digits are taken as printed, so that no
tolerance on the values themselves decides a label. Ticks that agree in the digits read
and are not the same tick, or whose labels would misstate them by more than a tenth
(`LABEL_ACCURACY`) of the distance to the next tick, the smallest distance between two
ticks, get more decimals until they print apart and close enough, at most
`MAX_DECIMALS_APART`. Two values are the same tick, written with binary noise, when they
lie within `NOISE_ULPS` units in the last place of the largest magnitude and within
`NOISE_SPAN_FRACTION` of the range the values span; the second condition keeps the ticks
of a range a few such units wide apart.

The multiples and what a label states are held in extended precision
([`scaled_values`](@ref)), so the rule holds down to ticks that are neighbouring floats:
the division by the power of ten does not round two of them into one, and a label is
judged against the value itself, not against the float nearest to what it prints.
"""
function label_decimals(values::Vector{Float64}, exponent::Integer = 0)
    isempty(values) && return 0
    scaled = scaled_values(values, exponent)
    # a value that is not finite prints as NaN or Inf and takes no part in the rule
    finite = filter(isfinite, values)
    largest = isempty(finite) ? 0.0 : maximum(abs, finite)
    # decimals that hold the significant digits of the largest magnitude
    read = if largest > 0
        top = maximum(abs, filter(isfinite, scaled))
        clamp(LABEL_DIGITS - 1 - floor(Int, log10(top)), 0, MAX_DECIMALS_APART)
    else
        LABEL_DIGITS
    end
    span = isempty(finite) ? 0.0 : maximum(finite) - minimum(finite)
    noise = min(NOISE_ULPS * eps(largest), NOISE_SPAN_FRACTION * span)
    pairs = [
        (i, j) for i in eachindex(values) for j in eachindex(values) if i < j &&
            isfinite(values[i]) &&
            isfinite(values[j]) &&
            abs(values[i] - values[j]) > noise
    ]
    printed(d) = [signed_label(@sprintf("%.*f", d, c)) for c in scaled]
    apart(labels) = all(((i, j),) -> labels[i] != labels[j], pairs)
    gap =
        isempty(pairs) ? BigFloat(Inf) :
        minimum(((i, j),) -> abs(scaled[i] - scaled[j]), pairs)
    # a label states its tick to within a fraction of the distance to the next
    function accurate(d)
        return all(scaled) do c
            isfinite(c) || return true
            return abs(parse(BigFloat, @sprintf("%.*f", d, c)) - c) <= LABEL_ACCURACY * gap
        end
    end
    faithful(d) = apart(printed(d)) && accurate(d)
    if faithful(read)
        digits = printed(read)
        # trailing zeros shared by every label carry nothing
        spare = minimum(digits) do label
            occursin('.', label) || return 0
            return length(label) - length(rstrip(label, '0'))
        end
        return read - min(spare, read)
    end
    for d in (read + 1):MAX_DECIMALS_APART
        faithful(d) && return d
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
    scaled_values(values, exponent::Integer) -> Vector{BigFloat}

`values` divided by 10^`exponent` in extended precision. A quotient rounded to a
`Float64` would merge neighbouring floats, whose spacing the division does not keep, and
shift a value by a unit in the last place or more; held at 256 bits it is that of the
values themselves, and a power of ten that is no normal float, below `floatmin(Float64)`
or beyond `floatmax(Float64)`, is no special case.
"""
scaled_values(values, exponent::Integer) =
    BigFloat[BigFloat(Float64(v)) / BigFloat(10)^exponent for v in values]

"""
    decimal_labels(values::Vector{Float64}, exponent::Integer = 0) -> Vector{String}

Labels of `values` as multiples of 10^`exponent`, all with the decimals
[`label_decimals`](@ref) finds for them.
"""
function decimal_labels(values::Vector{Float64}, exponent::Integer = 0)
    d = label_decimals(values, exponent)
    return String[
        signed_label(@sprintf("%.*f", d, c)) for c in scaled_values(values, exponent)
    ]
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
    drop_common_zeros(labels::Vector{String}) -> Vector{String}

`labels` without the trailing zeros of the fraction that every label has in common, and
without a decimal point left at the end. A label without a point shares none.

# Example
```julia
drop_common_zeros(["0.50", "1.00"])  # ["0.5", "1.0"]
drop_common_zeros(["1.0"])           # ["1"]
drop_common_zeros(["5", "10"])       # ["5", "10"]
```
"""
function drop_common_zeros(labels::Vector{String})
    isempty(labels) && return String[]
    common = minimum(labels) do label
        occursin('.', label) || return 0
        fraction = last(split(label, '.'))
        return length(fraction) - length(rstrip(fraction, '0'))
    end
    return String[rstrip(chop(label; tail = common), '.') for label in labels]
end

"""
    linear_labels(positions::Vector{Float64}, plain::Bool) -> Vector{Any}

Labels of linear ticks on a logarithmic axis, with as many digits as tell the ticks
apart: plain decimals when `plain`, otherwise mantissas of the power of ten of the
largest tick, `m×10ⁿ`. A power of ten of 10⁻¹, 10⁰ or 10¹ gives plain decimals as well,
so that such a factor is never shown. The digits are those of the mantissas at every
magnitude: a plain decimal is the mantissa with its point moved. The decade is that of
the largest tick as its label reads; the labels of the next decade are the same digits
with the point moved, so that the label of a tick is never rounded twice, and the largest
mantissa prints as at least 1 and less than 10 whatever the number of decimals.
"""
function linear_labels(positions::Vector{Float64}, plain::Bool)
    isempty(positions) && return Any[]
    largest = maximum(positions)
    k = floor(Int, log10(largest))
    mantissas = decimal_labels(positions, k)
    top = mantissas[findlast(==(largest), positions)]
    if top == "10" || startswith(top, "10.")
        # read as its labels state it, the largest tick lies in the next decade: the same
        # digits with the point one place to the left
        k += 1
        mantissas = drop_common_zeros(String[shift_decimal(m, -1) for m in mantissas])
    elseif startswith(top, "0.")
        # log10 fell above the integer just below a power of ten
        k -= 1
        mantissas = drop_common_zeros(String[shift_decimal(m, 1) for m in mantissas])
    end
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
values to labels: each value divided by 10^`exponent` and read at nine significant
digits of the largest, all printed with the fewest decimals that keep those digits, more
(up to 20) where distinct ticks agree in them, the minus sign U+2212, and no sign on zero.
The nine digits are those of the largest value after the division, which is meant to lie
within [10⁻³, 10⁹), as it does when `exponent` is the [`axis_multiplier`](@ref) of the
axis; outside that range the labels are the plain decimals of the values at up to 20
decimals.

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
    return values -> decimal_labels(Float64[Float64(v) for v in values], exponent)
end
