# Observed order of accuracy: pairwise orders, least-squares fit with a t-interval,
# Richardson extrapolation and the three-grid procedure of Celik et al. (2008).

"""
    ConvergenceLevel

One level of a convergence study: step size `h`, error `error`, pairwise observed order
`order` with respect to the previous, coarser level (`nothing` for the coarsest), and
`fitted`, whether the level entered the least-squares fit.
"""
struct ConvergenceLevel
    h::Float64
    error::Float64
    order::Union{Float64, Nothing}
    fitted::Bool
end

"""
    OrderEstimate

Estimate of the order p in e ≈ C hᵖ: the order `order`, its standard error
`standard_error`, the two-sided Student-t interval `confidence_interval` at
`confidence_level`, the constant `constant` (C) and the levels of the study `levels`,
sorted by decreasing h (coarsest first).

The interval is that of the regression slope: it measures the scatter of the fitted
levels about one power law. Discretisation errors are deterministic, so it is not a
confidence interval for the asymptotic order, which pre-asymptotic levels bias beyond it.

An estimate taken from the three-grid procedure ([`extrapolated_estimate`](@ref)) has no
interval: `standard_error`, `confidence_interval` and `confidence_level` are `NaN`.
"""
struct OrderEstimate
    order::Float64
    standard_error::Float64
    confidence_interval::Tuple{Float64, Float64}
    confidence_level::Float64
    constant::Float64
    levels::Vector{ConvergenceLevel}
end

"""
    GridConvergence

Result of the three-grid procedure: step sizes `h` and values `values` of the quantity
on the fine, medium and coarse grids, refinement ratios `refinement_ratios` (r₂₁ = h₂/h₁,
r₃₂ = h₃/h₂), observed order `order`, extrapolated value `extrapolated`, approximate
relative error e_a = `relative_error`, extrapolated relative error e_ext =
`extrapolated_relative_error`, grid convergence indices of the fine and medium grids
`gci_fine` and `gci_medium` (fractions), `asymptotic_ratio` GCI₃₂ / (r₂₁ᵖ GCI₂₁), which
for a monotone series equals |φ₁/φ₂| identically, since p is the order observed on these
same grids: it compares the magnitudes of the two finest values, whatever their signs,
and is no test of the asymptotic range, and `oscillatory`, set when the differences
between successive grids change sign.

For an oscillatory series (s = -1) `asymptotic_ratio` equals
|φ₁/φ₂| tanh((p/2) ln r₂₁) / tanh((p/2) ln r₃₂), which is |φ₁/φ₂| again at a constant
refinement ratio; three levels fix the three unknowns of φ₀ + C (-1)ᵏ hₖᵖ as well, whose
limit φ₀ is not the φ_ext of the formulas, so it is no test there either, and its
departure from |φ₁/φ₂| at unequal ratios comes from the formulas of the indices, which
keep rᵖ - 1 where the order equation has rᵖ + 1.
"""
struct GridConvergence
    h::NTuple{3, Float64}
    values::NTuple{3, Float64}
    refinement_ratios::NTuple{2, Float64}
    order::Float64
    extrapolated::Float64
    relative_error::Float64
    extrapolated_relative_error::Float64
    gci_fine::Float64
    gci_medium::Float64
    asymptotic_ratio::Float64
    oscillatory::Bool
end

"""
    sorted_levels(h, errors) -> (Vector{Float64}, Vector{Float64})

Step sizes and errors as `Float64` vectors sorted by decreasing h. Every h must be
positive and finite, every error non-negative and finite, and the step sizes distinct;
an `ArgumentError` names the offending index.
"""
function sorted_levels(h::AbstractVector{<:Real}, errors::AbstractVector{<:Real})
    length(h) == length(errors) || throw(
        DimensionMismatch(
            "h has $(length(h)) entries but the errors have $(length(errors))",
        ),
    )
    for (k, (hk, ek)) in enumerate(zip(h, errors))
        (isfinite(hk) && hk > 0) ||
            throw(ArgumentError("h[$k] must be positive and finite, got $hk"))
        (isfinite(ek) && ek >= 0) ||
            throw(ArgumentError("errors[$k] must be non-negative and finite, got $ek"))
    end
    allunique(h) || throw(ArgumentError("the step sizes h must be distinct"))
    permutation = sortperm(collect(h); rev = true)
    hs = Float64[h[k] for k in permutation]
    es = Float64[errors[k] for k in permutation]
    check_float_levels(hs, es)
    return hs, es
end

"Whether `x` is finite and not below the smallest normal number of a `Float64`."
normal(x::Float64) = isfinite(x) && abs(x) >= floatmin(Float64)

"""
    check_float_levels(hs, values)

The levels are held as `Float64`. Step sizes given in another type that leave its range,
or differ only beyond its precision, and values that leave its range are refused with an
`ArgumentError`: two levels of one step size have no order. So is a step size below the
smallest normal number ([`check_normal`](@ref)).
"""
function check_float_levels(hs, values)
    (all(hk -> isfinite(hk) && hk > 0, hs) && allunique(hs)) || throw(
        ArgumentError(
            "the step sizes h must be positive, finite and distinct as Float64 values",
        ),
    )
    all(isfinite, values) || throw(ArgumentError("the values must be finite as Float64"))
    check_normal(hs)
    return nothing
end

"""
    check_normal(numbers)

Throw `ArgumentError` when one of the step sizes or values given by a caller lies below
the smallest normal number without being 0. A `Float64` keeps only some of its digits
there: what was given in another type has lost the others, and a result of the size of
such a value, like φ_ext beside a fine value of a few units of the smallest subnormal,
cannot be held to more. Nothing in the results would show it. The distances
|φ - φ_ext| that [`extrapolated_estimate`](@ref) forms are not held to this: they are
exact differences of the values.
"""
function check_normal(numbers)
    any(issubnormal, numbers) && throw(
        ArgumentError(
            "a step size or a value lies below the smallest normal Float64, $(floatmin(Float64)), where it keeps only some of its digits",
        ),
    )
    return nothing
end

"""
Residual sum of squares of log e below which a fit is reported as an exact power law:
residuals of 10⁻¹² in log e, above round-off and below any genuine misfit.
"""
const EXACT_RESIDUAL = 1e-24

function check_nonzero(hs::Vector{Float64}, es::Vector{Float64})
    k = findfirst(iszero, es)
    k === nothing ||
        throw(ArgumentError("the error vanishes at h = $(hs[k]); no order can be formed"))
    return nothing
end

"Pairwise orders of levels already sorted by decreasing h."
consecutive_orders(hs::Vector{Float64}, es::Vector{Float64}) =
    Float64[log(es[k] / es[k + 1]) / log(hs[k] / hs[k + 1]) for k in 1:(length(hs) - 1)]

"""
    pairwise_orders(h::AbstractVector{<:Real}, errors::AbstractVector{<:Real})
        -> Vector{Float64}

Observed orders of successive levels. After sorting by decreasing h, element k is
log(eₖ / eₖ₊₁) / log(hₖ / hₖ₊₁), so the result has one entry fewer than the levels.

Throws `ArgumentError` for fewer than two levels, for a vanishing error and for the
conditions of the level validation (positive, finite, distinct h; non-negative, finite
errors; no step size or error below the smallest normal number, [`check_normal`](@ref)).

# Example
```julia
pairwise_orders([0.1, 0.05, 0.025], [1e-2, 2.5e-3, 6.25e-4])  # [2.0, 2.0]
```
"""
function pairwise_orders(h::AbstractVector{<:Real}, errors::AbstractVector{<:Real})
    hs, es = sorted_levels(h, errors)
    check_normal(es)
    length(hs) >= 2 ||
        throw(ArgumentError("at least two levels are required, got $(length(hs))"))
    check_nonzero(hs, es)
    return consecutive_orders(hs, es)
end

"""
    fit_order(h, errors; confidence::Real = 0.95, skip::Integer = 0) -> OrderEstimate

Order p and constant C of e ≈ C hᵖ by ordinary least squares of y = log e on x = log h.
The levels are sorted by decreasing h and the `skip` coarsest are left out of the fit,
which then runs over m = n - skip ≥ 3 levels: p = Sxy / Sxx, log C = ȳ - p x̄. With the
residual sum of squares SSR and s² = SSR / (m - 2), the standard error of p is
(s² / Sxx)^(1/2) and the interval is p ± t s_p with t the 1 - (1 - confidence)/2
quantile of Student's t distribution with m - 2 degrees of freedom. An exact power law
(SSR at the level of round-off, below [`EXACT_RESIDUAL`](@ref)) gives a zero standard
error and the interval (p, p). The interval describes the scatter of the levels about
the fitted power law, not the uncertainty of the asymptotic order
([`OrderEstimate`](@ref)).

Every level carries its pairwise order with respect to the next coarser one, whether it
entered the fit or not.

Returns an [`OrderEstimate`](@ref). Throws `ArgumentError` for a confidence outside
(0, 1), a negative `skip`, fewer than three fitted levels, a vanishing error, or invalid
levels, as for [`pairwise_orders`](@ref).

# Example
```julia
h = [0.2, 0.1, 0.05, 0.025]
fit_order(h, 0.3 .* h .^ 2)  # order 2, constant 0.3
```
"""
function fit_order(
    h::AbstractVector{<:Real},
    errors::AbstractVector{<:Real};
    confidence::Real = 0.95,
    skip::Integer = 0,
)
    0 < confidence < 1 ||
        throw(ArgumentError("the confidence level must lie in (0, 1), got $confidence"))
    skip >= 0 || throw(ArgumentError("skip must be an integer >= 0, got $skip"))
    hs, es = sorted_levels(h, errors)
    check_normal(es)
    n = length(hs)
    m = n - skip
    m >= 3 || throw(ArgumentError("at least three levels must enter the fit, got $m"))
    check_nonzero(hs, es)
    x = log.(hs[(skip + 1):n])
    y = log.(es[(skip + 1):n])
    x̄ = mean(x)
    ȳ = mean(y)
    Sxx = sum(abs2(xk - x̄) for xk in x)
    Sxy = sum((xk - x̄) * (yk - ȳ) for (xk, yk) in zip(x, y))
    p = Sxy / Sxx
    b = ȳ - p * x̄
    SSR = sum(abs2(yk - (b + p * xk)) for (xk, yk) in zip(x, y))
    # residuals of log e at the level of round-off mean an exact power law
    SSR <= EXACT_RESIDUAL && (SSR = 0.0)
    s_p = SSR == 0 ? 0.0 : sqrt(SSR / (m - 2) / Sxx)
    t = quantile(TDist(m - 2), 1 - (1 - confidence) / 2)
    orders = consecutive_orders(hs, es)
    levels = ConvergenceLevel[
        ConvergenceLevel(hs[k], es[k], k == 1 ? nothing : orders[k - 1], k > skip) for
        k in 1:n
    ]
    return OrderEstimate(
        p,
        s_p,
        (p - t * s_p, p + t * s_p),
        Float64(confidence),
        exp(b),
        levels,
    )
end

function check_extrapolation(r::Real, p::Real)
    (isfinite(r) && r > 1) ||
        throw(ArgumentError("the refinement ratio must be finite and exceed 1, got $r"))
    (isfinite(p) && p > 0) ||
        throw(ArgumentError("the order must be positive and finite, got $p"))
    return nothing
end

"""
    richardson_extrapolate(fine, coarse, r::Real, p::Real)

Richardson extrapolation (rᵖ f_fine - f_coarse) / (rᵖ - 1) of two solutions of a scheme
of order `p` on grids with refinement ratio `r` = h_coarse / h_fine. `fine` and
`coarse` are two numbers or two arrays of equal size, extrapolated entry by entry.

Returns a number or an array. Throws `ArgumentError` unless r > 1 and p > 0, and
`DimensionMismatch` for arrays of different size. The range of the values is not
checked, as [`grid_convergence`](@ref) checks it: entries below the smallest normal
number, which a field can hold, give a result rounded to the few digits they keep.

# Example
```julia
richardson_extrapolate(1.0025, 1.01, 2, 2)  # 1.0
```
"""
function richardson_extrapolate(fine::Number, coarse::Number, r::Real, p::Real)
    check_extrapolation(r, p)
    rᵖ = float(r)^p
    return (rᵖ * fine - coarse) / (rᵖ - 1)
end

function richardson_extrapolate(
    fine::AbstractArray,
    coarse::AbstractArray,
    r::Real,
    p::Real,
)
    check_extrapolation(r, p)
    size(fine) == size(coarse) || throw(
        DimensionMismatch("fine has size $(size(fine)), coarse has size $(size(coarse))"),
    )
    rᵖ = float(r)^p
    return (rᵖ .* fine .- coarse) ./ (rᵖ - 1)
end

"""
    order_threshold(r21, r32, s) -> Float64

Value that R = |ε₃₂/ε₂₁| must exceed for a positive order to exist: the limit of
r₂₁ᵖ (r₃₂ᵖ - s) / (r₂₁ᵖ - s) as p → 0, which is ln r₃₂ / ln r₂₁ for monotone convergence
(s = 1; 1 for a constant ratio) and 1 for oscillatory convergence (s = -1).
"""
order_threshold(r21::Float64, r32::Float64, s::Float64) = s > 0 ? log(r32) / log(r21) : 1.0

"""
    observed_order(ratio, r21, r32, s) -> Float64

Order of the three-grid procedure from R = |ε₃₂/ε₂₁| = `ratio` and the sign `s` of
ε₃₂/ε₂₁. Three values that follow φₖ = φ₀ + C (±1)ᵏ hₖᵖ satisfy

    R = r₂₁ᵖ (r₃₂ᵖ - s) / (r₂₁ᵖ - s),

which is p ln r₂₁ = ln R + q(p) with q(p) = ln((r₂₁ᵖ - s) / (r₃₂ᵖ - s)), the equation of
Celik et al. without its absolute value. The right-hand side of the first form increases
strictly with p from [`order_threshold`](@ref) to ∞, so the order is unique; it is
ln R / ln r for a constant ratio r, one whose two values agree to the rounding of their
quotients (2 eps), and is found by bisection otherwise, to 10⁻¹³ of its value or to what
the rounding of the terms of the equation allows: an order of the size of eps / ln r and
below is not resolved, and [`grid_convergence`](@ref) refuses it
([`order_uncertainty`](@ref)). The fixed-point iteration of the paper diverges on such
grids once r₃₂ is well above r₂₁.

Throws `ArgumentError` when R does not exceed the threshold, where no positive order
exists (for a constant ratio, the differences between the grids do not shrink under
refinement), and when R is not finite or the order would exceed 1024. The absolute value
of the published equation would return a positive order there.
"""
function observed_order(ratio::Float64, r21::Float64, r32::Float64, s::Float64)
    isfinite(ratio) || throw(
        ArgumentError(
            "|ε32/ε21| overflows: the differences between the grids span more than the range of a Float64",
        ),
    )
    threshold = order_threshold(r21, r32, s)
    ratio > threshold || throw(
        ArgumentError(
            "no positive order exists: |ε32/ε21| = $ratio does not exceed $threshold, so the differences between the grids do not shrink fast enough under refinement",
        ),
    )
    a, b = log(r21), log(r32)
    # one ratio: the two quotients of the step sizes agree to their rounding. Ratios
    # further apart are two ratios, since at a small order the root moves by their
    # difference over ln² r
    if isapprox(r21, r32; rtol = 2 * eps())
        p = log(ratio) / a
        # the threshold of two ratios an ulp apart can lie an ulp below 1
        p > 0 || throw(
            ArgumentError(
                "no positive order exists: |ε32/ε21| = $ratio does not exceed 1, so the differences between the grids do not shrink under refinement",
            ),
        )
        p <= 1024 || throw(ArgumentError("the observed order exceeds 1024"))
        return p
    end
    # ln((1 - s e⁻ᵇᵖ) / (1 - s e⁻ᵃᵖ)) without overflow at a large order. For s = 1 it is
    # one logarithm of the quotient: taken apart, the two grow like ln(1/p) at a small
    # order and their difference loses the digits the order is read from
    tails(p) =
        s > 0 ? log(expm1(-b * p) / expm1(-a * p)) : log1p(exp(-b * p)) - log1p(exp(-a * p))
    residual(p) = b * p + tails(p) - log(ratio)
    low, high = 0.0, 1.0
    while residual(high) < 0
        high *= 2
        high <= 1024 || throw(ArgumentError("the observed order exceeds 1024"))
    end
    # to 10⁻¹³ of the order itself: at an absolute width an order below it would be
    # returned many times too large and pass for one above the round-off
    while high - low > 1e-13 * high
        middle = (low + high) / 2
        low < middle < high || break
        residual(middle) < 0 ? (low = middle) : (high = middle)
    end
    return (low + high) / 2
end

"""
    order_uncertainty(p, (φ1, φ2, φ3), r21, r32, s) -> Float64

Most that the rounding of the values and of the refinement ratios can change the observed
order `p`, to first order in the change of ln R and of the ratios. With a = ln r₂₁ and
b = ln r₃₂ the order solves

    ln R = a p + ln(eᵇᵖ - s) - ln(eᵃᵖ - s) = g(p),

so that dp = (d ln R + s p da/(eᵃᵖ - s) - p eᵇᵖ db/(eᵇᵖ - s)) / g′(p) with
g′(p) = b eᵇᵖ/(eᵇᵖ - s) - s a/(eᵃᵖ - s). That slope is at least b/2 for either sign, and
b/2 is what is divided by: it is the slope of two equal ratios at a small order within a
factor 2, which leaves room for the rounding of the solution itself.

Each value is known to a unit in its last place, so that a difference of two has the
relative error δ = eps (|φᵢ| + |φⱼ|) / |εᵢⱼ|. ln R then changes by up to
-ln(1 - δ₂₁) - ln(1 - δ₃₂), and without bound once a δ reaches 1: the true difference may
be zero, and the result is `Inf`. The step sizes are known to a unit in their last place
as well: their quotient and its logarithm are off by up to da = (5 + a) eps / 2, and db
likewise. Where that reaches the logarithm itself the two step sizes may be one, and the
result is `Inf`. The part of the ratios grows as p db / b at a large order, which counts
where the step sizes differ in their last digits only, and is taken at a - da and b - db,
where it is largest for s = 1; at a small order it stays finite for s = 1, where the order
is read from the small excess of R over its threshold b/a.
"""
function order_uncertainty(p::Float64, values, r21::Float64, r32::Float64, s::Float64)
    φ1, φ2, φ3 = values
    δ21 = eps() * (abs(φ1) + abs(φ2)) / abs(φ2 - φ1)
    δ32 = eps() * (abs(φ2) + abs(φ3)) / abs(φ3 - φ2)
    (δ21 < 1 && δ32 < 1) || return Inf
    a, b = log(r21), log(r32)
    # 1/(eᵃᵖ - s) and eᵇᵖ/(eᵇᵖ - s) without overflow, and without cancellation for s = 1
    decay(x) = s > 0 ? -exp(-x) / expm1(-x) : exp(-x) / (1 + exp(-x))
    whole(x) = s > 0 ? -1 / expm1(-x) : 1 / (1 + exp(-x))
    # two step sizes, their quotient and its logarithm
    da, db = eps() * (5 + a) / 2, eps() * (5 + b) / 2
    (da < a && db < b) || return Inf
    from_values = -log1p(-δ21) - log1p(-δ32)
    from_ratios = p * (da * decay((a - da) * p) + db * whole((b - db) * p))
    return 2 * (from_values + from_ratios) / (b - db)
end

"""
    grid_convergence(h::AbstractVector{<:Real}, values::AbstractVector{<:Real};
                     safety_factor::Real = 1.25) -> GridConvergence

Three-grid procedure of Celik et al. for a scalar quantity φ computed on three grids.
The levels are sorted by increasing h into fine, medium and coarse (h₁ < h₂ < h₃), with
r₂₁ = h₂/h₁, r₃₂ = h₃/h₂, ε₂₁ = φ₂ - φ₁, ε₃₂ = φ₃ - φ₂ and s = sign(ε₃₂/ε₂₁); s < 0
marks oscillatory convergence. The order solves p ln r₂₁ = ln|ε₃₂/ε₂₁| + q(p) with
q(p) = ln((r₂₁ᵖ - s) / (r₃₂ᵖ - s)) ([`observed_order`](@ref)). Then

    φ_ext = (r₂₁ᵖ φ₁ - φ₂) / (r₂₁ᵖ - 1)
    e_a = |(φ₁ - φ₂) / φ₁|,  e_ext = |(φ_ext - φ₁) / φ_ext|
    GCI₂₁ = F_s e_a / (r₂₁ᵖ - 1),  GCI₃₂ = F_s |(φ₂ - φ₃) / φ₂| / (r₃₂ᵖ - 1)

with the safety factor F_s = `safety_factor` (1.25 in Celik et al. for three grids), and
the asymptotic ratio GCI₃₂ / (r₂₁ᵖ GCI₂₁), which for a monotone series equals |φ₁/φ₂|
identically because p is observed on the same three grids, and so is no test of the
asymptotic range. `e_ext` is `Inf` when φ_ext vanishes.

Under oscillatory convergence φ_ext, e_ext and the indices are those of the published
formulas, which assume a monotone error; an alternating error would place the limit
between φ₁ and φ₂. The asymptotic ratio then equals
|φ₁/φ₂| tanh((p/2) ln r₂₁) / tanh((p/2) ln r₃₂), which is |φ₁/φ₂| again at a constant
refinement ratio; three levels fix the three unknowns of φ₀ + C (-1)ᵏ hₖᵖ as well, whose
limit φ₀ is not φ_ext, so it is no test there either, and its departure from |φ₁/φ₂| at
unequal ratios comes from the formulas of the indices, which keep rᵖ - 1 where the order
equation has rᵖ + 1.

The differences rᵖ - 1 are taken as expm1(p ln r) and φ_ext as φ₁ - ε₂₁ / (r₂₁ᵖ - 1), the
same value without the product r₂₁ᵖ φ₁, so that a small order loses no digits and a large
one does not overflow before r₂₁ᵖ does. e_ext is taken as |ε₂₁/φ_ext| / (r₂₁ᵖ - 1): the
difference φ_ext - φ₁ would lose the digits of an e_ext near the rounding of φ₁ and
return 0 below it, and ε₂₁ / (r₂₁ᵖ - 1) by itself underflows for values of the size of
10⁻³⁰⁰. Nothing is rescaled: values so large, or so far apart, that a difference, φ_ext,
e_a, e_ext or an index leaves the range of a Float64 are refused, since the results that
stay finite would be wrong beside them (10³⁰⁷ at a small order, φ₁ = 10⁻²⁰⁰ beside
φ₂ = 10¹¹⁰). For e_a, e_ext, the indices and their ratio the range ends at the smallest
normal number: an index or an e_ext below it, as at an order near 1024, keeps a digit or
none, and the ratio of the indices is then 1.4 or infinite where it is 1. The values
themselves have to be normal numbers or 0 for the same reason: with φ₁ of a few units of
the smallest subnormal the correction ε₂₁ / (r₂₁ᵖ - 1) is rounded to such a unit, and
φ_ext and e_ext are wrong in their first digit. A φ_ext below the normal numbers is
refused as well, 0 excepted: it keeps a few digits, and e_ext, formed with it, no more. A
difference below them is admitted beside normal values, since the subtraction that gives
it is exact. e_ext is infinite where φ_ext is 0, which is no fault of the range.

References: I. B. Celik, U. Ghia, P. J. Roache, C. J. Freitas, H. Coleman and
P. E. Raad, J. Fluids Eng. 130(7), 078001 (2008), doi:10.1115/1.2960953;
P. J. Roache, J. Fluids Eng. 116(3), 405–413 (1994), doi:10.1115/1.2910291.

Returns a [`GridConvergence`](@ref). Throws `ArgumentError` unless exactly three levels
with distinct, positive, finite h and finite values are given; for an F_s that is not
finite, below 1 or a `Bool`; when the
quantity does not change between two grids; when φ₁ or φ₂ vanishes; when no positive
order exists or the order is beyond 1024 ([`observed_order`](@ref)); when r₂₁ᵖ or r₃₂ᵖ
overflows; when a step size or a value is below the smallest normal number without
being 0; when a difference between two values or one of the results leaves the range
of a Float64; and when the differences are so close to round-off that their rounding
error, with that of the two refinement ratios, could change the order by more than half
its value ([`order_uncertainty`](@ref)), which holds for every difference of one or two
units in the last place.

# Example
```julia
grid_convergence([0.01, 0.02, 0.04], [1.0001, 1.0004, 1.0016])  # order 2, φ_ext = 1
```
"""
function grid_convergence(
    h::AbstractVector{<:Real},
    values::AbstractVector{<:Real};
    safety_factor::Real = 1.25,
)
    (length(h) == 3 && length(values) == 3) || throw(
        ArgumentError(
            "the three-grid procedure takes exactly three levels, got $(length(h)) step sizes and $(length(values)) values",
        ),
    )
    (!(safety_factor isa Bool) && isfinite(safety_factor) && safety_factor >= 1) || throw(
        ArgumentError("the safety factor must be finite and >= 1, got $safety_factor"),
    )
    all(hk -> isfinite(hk) && hk > 0, h) ||
        throw(ArgumentError("the step sizes h must be positive and finite"))
    allunique(h) || throw(ArgumentError("the step sizes h must be distinct"))
    all(isfinite, values) || throw(ArgumentError("the values must be finite"))
    fine, medium, coarse = sortperm(collect(h))
    factor = Float64(safety_factor)
    isfinite(factor) || throw(
        ArgumentError("the safety factor must be finite as Float64, got $safety_factor"),
    )
    h1, h2, h3 = Float64(h[fine]), Float64(h[medium]), Float64(h[coarse])
    φ1, φ2, φ3 = Float64(values[fine]), Float64(values[medium]), Float64(values[coarse])
    check_float_levels((h1, h2, h3), (φ1, φ2, φ3))
    check_normal((φ1, φ2, φ3))
    r21 = h2 / h1
    r32 = h3 / h2
    ε21 = φ2 - φ1
    ε32 = φ3 - φ2
    (isfinite(ε21) && isfinite(ε32)) || throw(
        ArgumentError(
            "the difference between the values of two grids leaves the range of a Float64; the values are too large for the procedure in double precision",
        ),
    )
    (iszero(ε21) || iszero(ε32)) &&
        throw(ArgumentError("the quantity does not change between two of the grids"))
    (φ1 == 0 || φ2 == 0) && throw(
        ArgumentError(
            "the fine- or medium-grid value vanishes; the relative errors are undefined",
        ),
    )
    s = sign(ε32 / ε21)
    ratio = abs(ε32 / ε21)
    p = observed_order(ratio, r21, r32, s)
    uncertainty = order_uncertainty(p, (φ1, φ2, φ3), r21, r32, s)
    uncertainty > p / 2 && throw(
        ArgumentError(
            "the round-off of the differences between the grids could change the observed order $p by up to $uncertainty, more than half of it",
        ),
    )
    # r^p - 1, exact to rounding at a small order, where r^p is 1 but for its last digits
    growth21, growth32 = expm1(p * log(r21)), expm1(p * log(r32))
    # the order is at most 1024, yet r^p can still leave the range of a Float64
    (isfinite(growth21) && isfinite(growth32)) || throw(
        ArgumentError(
            "r21^p or r32^p overflows at the observed order $p; the results are undefined",
        ),
    )
    correction = ε21 / growth21
    extrapolated = φ1 - correction
    relative_error = abs((φ1 - φ2) / φ1)
    extrapolated_relative_error = abs(ε21 / extrapolated) / growth21
    gci_fine = factor * relative_error / growth21
    gci_medium = factor * abs((φ2 - φ3) / φ2) / growth32
    ratio_of_indices = gci_medium / ((growth21 + 1) * gci_fine)
    # values of the size of 10³⁰⁷, or 300 decades apart, take ε21 / (r21^p - 1), e_a or an
    # index out of the range, and an order near 1024 takes the fine index and e_ext below
    # the normal numbers, where they keep a digit or none: the other results would then
    # be wrong without a sign of it. e_ext alone may be infinite, where the series tends
    # to 0
    in_range =
        (normal(extrapolated) || iszero(extrapolated)) &&
        all(normal, (relative_error, gci_fine, gci_medium, ratio_of_indices)) &&
        (normal(extrapolated_relative_error) || iszero(extrapolated))
    in_range || throw(
        ArgumentError(
            "a result of the three-grid procedure leaves the range of a Float64 (φ_ext = $extrapolated, e_a = $relative_error, e_ext = $extrapolated_relative_error, GCI = $gci_fine and $gci_medium, their ratio $ratio_of_indices); the values are too large, or their differences too far apart, for the procedure in double precision",
        ),
    )
    return GridConvergence(
        (h1, h2, h3),
        (φ1, φ2, φ3),
        (r21, r32),
        p,
        extrapolated,
        relative_error,
        extrapolated_relative_error,
        gci_fine,
        gci_medium,
        ratio_of_indices,
        s < 0,
    )
end

"""
    asymptotic_ratio(grid::GridConvergence, formal_order::Real) -> Float64

Ratio GCI₃₂ / (r₂₁^p_f GCI₂₁) of the three-grid result `grid` with both indices evaluated
at the formal order p_f = `formal_order` of the scheme instead of the observed order. The
safety factor cancels, and the ratio is

    |φ₁/φ₂| |ε₃₂/ε₂₁| (r₂₁^p_f - 1) / (r₂₁^p_f (r₃₂^p_f - 1)),

which at a constant refinement ratio r is |φ₁/φ₂| r^(p - p_f), with p the observed
order, for a monotone and for an oscillatory series alike.

In the asymptotic range of a scheme of order p_f a monotone series gives |φ₁/φ₂|. That
is 1 to within the last correction unless the quantity itself tends to 0, where it is
r₂₁^(-p_f). An oscillatory series gives
|φ₁/φ₂| tanh((p_f/2) ln r₂₁) / tanh((p_f/2) ln r₃₂): the same at a constant ratio, and
another number at unequal ratios, since the indices keep rᵖ - 1 where an alternating
error has rᵖ + 1. A value away from these says that the three grids are not in the
asymptotic range, or that the scheme does not have that order. With the observed order
in place of p_f the ratio is the field `asymptotic_ratio` of the result, which takes
these values identically and so is no test.

Reference: P. J. Roache, J. Fluids Eng. 116(3), 405–413 (1994), doi:10.1115/1.2910291.

Throws `ArgumentError` for a formal order that is a `Bool`, not finite or not positive,
when r₃₂^p_f overflows, and when the ratio, one of its factors or a product of them on
the way is not a normal number, infinite or below the smallest one: as for an observed
order of 10 against a formal order of 0.01 on values 305 decades apart, and for a formal
order so small that p_f ln r lies below the normal numbers. A product that goes below
them keeps only some of its digits, and the next factor can bring it back among the
normal numbers with those digits wrong. A formal order of some hundreds, at which the
quotient of the powers is below them, is refused as well, also where the ratio itself
would not be. The formal order is taken as a `Float64`.
(r₂₁^p_f - 1) / r₂₁^p_f is taken as -expm1(-p_f ln r₂₁) and divided by r₃₂^p_f - 1 before
the values enter, so that the product of the two powers is never formed.

# Example
```julia
grid = grid_convergence([0.01, 0.02, 0.04], [1.0001, 1.0004, 1.0016])  # order 2
asymptotic_ratio(grid, 2)  # 0.9997, |φ₁/φ₂|
asymptotic_ratio(grid, 1)  # 1.9994, twice that: not the range of a first-order scheme
```
"""
function asymptotic_ratio(grid::GridConvergence, formal_order::Real)
    (!(formal_order isa Bool) && isfinite(formal_order) && formal_order > 0) || throw(
        ArgumentError("the formal order must be positive and finite, got $formal_order"),
    )
    φ1, φ2, φ3 = grid.values
    r21, r32 = grid.refinement_ratios
    ε21 = φ2 - φ1
    ε32 = φ3 - φ2
    # 1 - r21^-p and r32^p - 1 at the formal order: their quotient without r21^p r32^p,
    # which leaves the range of a Float64 long before either power does
    order = Float64(formal_order)
    shrink21 = -expm1(-order * log(r21))
    growth32 = expm1(order * log(r32))
    isfinite(growth32) ||
        throw(ArgumentError("r32^p overflows at the formal order $formal_order"))
    # the factors and the products on the way have to be normal numbers, like the ratio:
    # one that goes below them keeps only some of its digits, and the next factor can
    # bring it back among the normal numbers with those digits wrong
    powers = shrink21 / growth32
    values = abs(φ1 / φ2) * abs(ε32 / ε21)
    ratio = values * powers
    all(normal, (shrink21, growth32, powers, φ1 / φ2, ε32 / ε21, values, ratio)) || throw(
        ArgumentError(
            "the ratio of the indices at the formal order $formal_order, or a factor of it, leaves the range of a Float64",
        ),
    )
    return ratio
end

"""
    extrapolated_estimate(h, values, grid::GridConvergence) -> OrderEstimate

Levels of a quantity of interest without an exact value, measured against the
extrapolated value of the three-grid procedure: the error of each level is
|φ - φ_ext|, the order is `grid.order` and the constant is that of the power law through
the finest level. The three levels of `grid` are marked as fitted; they lie on that power
law by construction, so no least-squares fit is made and the estimate carries no interval
(`NaN`). Coarser levels show whether the sequence had reached that power law earlier.

Throws `ArgumentError` for oscillatory convergence, where the distances from the
extrapolated value are not errors; when the three finest levels of `h` and `values` are
not those of `grid`; for a value below the smallest normal number
([`check_normal`](@ref)); when the constant is not a normal number, as for distances
below the normal numbers over a step size of 1 and more; and under the conditions of the
level validation.
"""
function extrapolated_estimate(
    h::AbstractVector{<:Real},
    values::AbstractVector{<:Real},
    grid::GridConvergence,
)
    grid.oscillatory && throw(
        ArgumentError(
            "under oscillatory convergence the distances from the extrapolated value are not errors",
        ),
    )
    length(h) == length(values) || throw(
        DimensionMismatch(
            "h has $(length(h)) entries but the values have $(length(values))",
        ),
    )
    finest = sortperm(collect(h))[1:min(3, length(h))]
    (
        Tuple(Float64.(h[finest])) == grid.h &&
        Tuple(Float64.(values[finest])) == grid.values
    ) || throw(
        ArgumentError("the three finest levels are not those of the three-grid result"),
    )
    check_normal(Float64.(values))
    hs, es = sorted_levels(h, abs.(Float64.(values) .- grid.extrapolated))
    check_nonzero(hs, es)
    orders = consecutive_orders(hs, es)
    n = length(hs)
    levels = ConvergenceLevel[
        ConvergenceLevel(hs[k], es[k], k == 1 ? nothing : orders[k - 1], hs[k] in grid.h) for k in 1:n
    ]
    constant = es[n] / hs[n]^grid.order
    # a distance below the normal numbers over a large h^p, or any distance over a tiny
    # one, takes the constant out of the range, to a few digits, to 0 or to infinity
    normal(constant) || throw(
        ArgumentError(
            "the constant of the power law through the finest level, $constant, leaves the range of a Float64",
        ),
    )
    return OrderEstimate(grid.order, NaN, (NaN, NaN), NaN, constant, levels)
end

"""
    convergence_study(error_of_h, h::AbstractVector{<:Real}; kwargs...) -> OrderEstimate
    convergence_study(solve, exact, h::AbstractVector{<:Real}; norm::Symbol = :L2,
                      measure = identity, kwargs...) -> OrderEstimate

Evaluate a scheme at every step size of `h` and fit its order with
[`fit_order`](@ref), to which `kwargs` (`confidence`, `skip`) are passed.

In the first form `error_of_h(h)` returns the error at step size h. In the second,
`solve(h)` and `exact(h)` return the numerical and the exact solution on the grid of
step size h, and the error is [`error_norm`](@ref)`(solve(h), exact(h), norm;
measure = measure(h))`; `measure` maps h to the cell measure (h in one dimension, h² in
two), and the default `identity` suits one-dimensional grids.

Returns an [`OrderEstimate`](@ref).

# Example
```julia
euler(h) = (1 - h)^round(Int, 1 / h)    # forward Euler for y' = -y, y(0) = 1, at t = 1
convergence_study(h -> abs(euler(h) - exp(-1)), [0.1, 0.05, 0.025, 0.0125])
```
"""
function convergence_study(error_of_h, h::AbstractVector{<:Real}; kwargs...)
    errors = [Float64(error_of_h(hk)) for hk in h]
    return fit_order(h, errors; kwargs...)
end

function convergence_study(
    solve,
    exact,
    h::AbstractVector{<:Real};
    norm::Symbol = :L2,
    measure = identity,
    kwargs...,
)
    errors = [error_norm(solve(hk), exact(hk), norm; measure = measure(hk)) for hk in h]
    return fit_order(h, errors; kwargs...)
end
