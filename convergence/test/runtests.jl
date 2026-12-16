# Tests of the Convergence package. The numerical cases are schemes of known order on
# problems with closed-form solutions; the three-grid procedure is checked against the
# worked example of Celik et al. (2008), so the suite needs no data files.

using Convergence
using Convergence: StudySettings, load_settings, main, read_series, validate_settings
using Test
using Aqua
using ExplicitImports
# JET follows the compiler: its analysis runs on the release series this suite was
# written on and later, not on the older ones of the CI matrix
@static if VERSION >= v"1.13"
    using JET
end
using LinearAlgebra: diag

const TOOL_DIR = normpath(joinpath(@__DIR__, ".."))

"Global error of forward Euler on y' = -y, y(0) = 1, at t = 1 with step h."
function euler_error(h)
    y = 1.0
    for _ in 1:round(Int, 1 / h)
        y -= h * y
    end
    return abs(y - exp(-1))
end

"Global error of the classical Runge-Kutta scheme on the same problem."
function rk4_error(h)
    y = 1.0
    f(y) = -y
    for _ in 1:round(Int, 1 / h)
        k1 = f(y)
        k2 = f(y + h / 2 * k1)
        k3 = f(y + h / 2 * k2)
        k4 = f(y + h * k3)
        y += h / 6 * (k1 + 2k2 + 2k3 + k4)
    end
    return abs(y - exp(-1))
end

"Error of the central difference of sin at x = 1."
central_error(h) = abs(cos(1.0) - (sin(1 + h) - sin(1 - h)) / (2h))

"Error of the trapezoidal rule on the integral of exp over [0, 1]."
function trapezoid_error(h)
    N = round(Int, 1 / h)
    s = (exp(0.0) + exp(1.0)) / 2 + sum(exp(j * h) for j in 1:(N - 1))
    return abs(h * s - (exp(1.0) - 1))
end

"Central difference of exp on the interior nodes of a grid of spacing h over [0, 1]."
function central_difference(h)
    N = round(Int, 1 / h)
    return [(exp(j * h + h) - exp(j * h - h)) / (2h) for j in 1:(N - 1)]
end

exact_derivative(h) = [exp(j * h) for j in 1:(round(Int, 1 / h) - 1)]

# Three-grid synthetic quantity with an exact power law: q(h) = 1.5 + 0.8 h^1.7.
synthetic_quantity(h) = 1.5 + 0.8 * h^1.7

"""
Slope, intercept and standard error of the slope of the least-squares line through
(log h, log e), from the normal equations in extended precision: the reference for
`fit_order`, which forms the same quantities from centred sums.
"""
function reference_fit(h, e)
    X = hcat(log.(big.(h)), ones(BigFloat, length(h)))
    y = log.(big.(e))
    β = (X' * X) \ (X' * y)
    residual = y - X * β
    variance = sum(abs2, residual) / (length(h) - 2)
    return Float64(β[1]), Float64(exp(β[2])), Float64(sqrt(variance * diag(inv(X' * X))[1]))
end

@testset "Convergence" begin
    @testset "Static QA" begin
        Aqua.test_all(Convergence)
        @test ExplicitImports.check_no_implicit_imports(Convergence) === nothing
        @test ExplicitImports.check_no_stale_explicit_imports(Convergence) === nothing
        @test ExplicitImports.check_all_explicit_imports_via_owners(Convergence) === nothing
        @static if VERSION >= v"1.13"
            report = JET.report_package(Convergence; target_modules = (Convergence,))
            reports = JET.get_reports(report)
            isempty(reports) || show(stdout, MIME"text/plain"(), report)
            @test isempty(reports)
        end
    end

    @testset "Error norms" begin
        u = [1.0, 2.0, 3.0]
        v = [1.0, 2.0, 5.0]
        @test error_norm(u, v, :L1; measure = 0.5) ≈ 1.0
        @test error_norm(u, v, :L2; measure = 0.5) ≈ sqrt(2)
        @test error_norm(u, v, :Linf) ≈ 2.0
        @test error_norm(u, v, :relative) ≈ 2 / sqrt(30)
        @test error_norm(u, v) == error_norm(u, v, :L2)
        @test error_norm(Float32[1, 2, 3], Float32[1, 2, 5], :L2) isa Float64
        @test error_norm(reshape(u, 1, 3), reshape(v, 1, 3), :Linf) ≈ 2.0
        @test error_norm(2.0, 3.0) == 1.0
        @test error_norm(1.5, 1.0, :relative) == 0.5
        @test error_norm(1.5, 1.0, :L1; measure = 7) == 0.5
        # scaled: squares of 10⁻¹⁷⁰ underflow, those of 10²⁰⁰ overflow
        @test error_norm([1.0e-170], [0.0], :L2) ≈ 1.0e-170
        @test error_norm([3.0e-170, 0.0], [0.0, 4.0e-170], :L2) ≈ 5.0e-170
        @test error_norm([2.0e200], [1.0e200], :relative) ≈ 1.0
        @test error_norm([2.0e200, 0.0], [1.0e200, 0.0], :L2; measure = 4) ≈ 2.0e200
        @test_throws DimensionMismatch error_norm(u, [1.0, 2.0])
        @test_throws ArgumentError error_norm(u, v, :H1)
        @test_throws ArgumentError error_norm(u, v, :L2; measure = 0)
        @test_throws ArgumentError error_norm(u, zeros(3), :relative)
        @test_throws ArgumentError error_norm(1.0, 0.0, :relative)
        @test_throws ArgumentError error_norm(1.0, 2.0, :H1)
        @test_throws ArgumentError error_norm(u, v, :L2; measure = Inf)
        @test error_norm(ComplexF32[1 + 2im], ComplexF32[1 - 2im], :Linf) == 4.0
        # entries wider than Float64 keep their precision until the norm is returned
        @test error_norm([big"1" + big"1e-30"], [big"1"], :Linf) ≈ 1e-30 rtol = 1e-12
        @test error_norm(big"1" + big"1e-30", big"1") ≈ 1e-30 rtol = 1e-12
        @test error_norm([big"1" + big"1e-30"], [big"1"], :L2; measure = 0.25) ≈ 5e-31 rtol =
            1e-12
    end

    @testset "Pairwise orders" begin
        h = [0.4, 0.2, 0.1, 0.05, 0.025]
        e = 3 .* h .^ 2
        @test pairwise_orders(h, e) ≈ fill(2.0, 4)
        @test pairwise_orders(reverse(h), reverse(e)) ≈ fill(2.0, 4)
        @test pairwise_orders([0.2, 0.1], [0.2, 0.05]) ≈ [2.0]
        @test_throws ArgumentError pairwise_orders([0.1], [0.1])
        @test_throws ArgumentError pairwise_orders([0.2, 0.1], [0.2, 0.0])
        @test_throws ArgumentError pairwise_orders([0.2, 0.2], [0.2, 0.1])
        @test_throws ArgumentError pairwise_orders([0.2, -0.1], [0.2, 0.1])
        @test_throws DimensionMismatch pairwise_orders([0.2, 0.1], [0.2])
        # levels are held as Float64: step sizes that are distinct only beyond its
        # precision are one level, and one that leaves its range is none
        close = BigFloat[1, 1 + big"1e-30"]
        @test allunique(close)
        @test_throws ArgumentError pairwise_orders(close, [0.2, 0.1])
        @test_throws ArgumentError pairwise_orders(BigFloat[1, big"1e-400"], [0.2, 0.1])
        @test_throws ArgumentError pairwise_orders([0.2, 0.1], BigFloat[big"1e400", 0.1])
        @test_throws ArgumentError fit_order(
            BigFloat[4, 2, 1, 1 + big"1e-30"],
            [1.6, 0.4, 0.1, 0.1],
        )
    end

    @testset "Exact power law" begin
        h = [0.1, 0.4, 0.025, 0.2, 0.05]
        e = 3 .* h .^ 2
        est = fit_order(h, e)
        @test est.order ≈ 2.0 atol = 1e-10
        @test est.constant ≈ 3.0 rtol = 1e-8
        # round-off residuals are reported as an exact power law
        @test est.standard_error == 0.0
        @test est.confidence_interval[1] == est.order == est.confidence_interval[2]
        @test est.confidence_level == 0.95
        @test [l.h for l in est.levels] == [0.4, 0.2, 0.1, 0.05, 0.025]
        @test est.levels[1].order === nothing
        @test all(l.order ≈ 2.0 for l in est.levels[2:end])
        @test all(l.fitted for l in est.levels)
        @test occursin("p = 2", sprint(show, MIME"text/plain"(), est))
    end

    @testset "Skipped levels and the interval" begin
        h = [0.4, 0.2, 0.1, 0.05, 0.025]
        e = 3 .* h .^ 2
        e[1] *= 3  # a pre-asymptotic coarsest level
        biased = fit_order(h, e)
        @test abs(biased.order - 2) > 0.1
        est = fit_order(h, e; skip = 1)
        @test est.order ≈ 2.0 atol = 1e-10
        @test est.levels[1].fitted == false
        @test all(l.fitted for l in est.levels[2:end])
        @test est.levels[2].order ≈ 2 + log(3) / log(2)
        # a fit over three levels has one degree of freedom, where the quantile of
        # Student's t has the closed form t(1, P) = tan(π (P - 1/2))
        noisy = fit_order([0.4, 0.2, 0.1], [1.0, 0.3, 0.06])
        slope, constant, deviation = reference_fit([0.4, 0.2, 0.1], [1.0, 0.3, 0.06])
        @test noisy.order ≈ slope rtol = 1e-12
        @test noisy.constant ≈ constant rtol = 1e-12
        @test noisy.standard_error ≈ deviation rtol = 1e-10
        @test noisy.confidence_interval[2] - noisy.order ≈
              tan(0.475π) * noisy.standard_error rtol = 1e-10
        @test noisy.order - noisy.confidence_interval[1] ≈
              tan(0.475π) * noisy.standard_error rtol = 1e-10
        wider = fit_order([0.4, 0.2, 0.1], [1.0, 0.3, 0.06]; confidence = 0.99)
        @test wider.confidence_interval[2] > noisy.confidence_interval[2]
        @test wider.confidence_level == 0.99
        @test_throws ArgumentError fit_order(h, e; skip = 3)
        @test_throws ArgumentError fit_order(h, e; skip = -1)
        @test_throws ArgumentError fit_order(h, e; confidence = 1.0)
        @test_throws ArgumentError fit_order(h, e; confidence = 0.0)
        @test_throws ArgumentError fit_order([0.2, 0.1], [0.2, 0.05])
        @test_throws ArgumentError fit_order(h, [1.0, 0.5, 0.0, 0.1, 0.05])
        @test_throws ArgumentError fit_order([0.4, 0.4, 0.1], [1.0, 0.3, 0.06])
        @test_throws ArgumentError fit_order([0.4, 0.2, Inf], [1.0, 0.3, 0.06])
        @test_throws DimensionMismatch fit_order([0.4, 0.2], [1.0, 0.3, 0.06])
    end

    @testset "Schemes of known order" begin
        steps = 2.0 .^ -(3:8)
        euler = convergence_study(euler_error, steps)
        @test 0.98 < euler.order < 1.05
        @test all(1.0 < l.order < 1.05 for l in euler.levels[2:end])
        slope, constant, deviation = reference_fit(steps, euler_error.(steps))
        @test euler.order ≈ slope rtol = 1e-10
        @test euler.constant ≈ constant rtol = 1e-10
        @test euler.standard_error ≈ deviation rtol = 1e-8
        # e = (h / 2e)(1 + 5h/12 + ...): the constant tends to 1/(2e) from above
        @test exp(-1) / 2 < euler.constant < 1.1 * exp(-1) / 2
        # the residuals are the next term of the expansion, not noise: the interval of
        # the slope lies above the formal order
        @test euler.confidence_interval[1] > 1
        rk4 = convergence_study(rk4_error, 2.0 .^ -(1:5))
        @test 3.9 < rk4.order < 4.3
        steps = 2.0 .^ -(2:7)
        central = convergence_study(central_error, steps)
        @test central.order ≈ 2.0 atol = 0.01
        @test central.constant ≈ cos(1.0) / 6 rtol = 0.02
        @test central.standard_error ≈ last(reference_fit(steps, central_error.(steps))) rtol =
            1e-8
        trapezoid = convergence_study(trapezoid_error, 2.0 .^ -(2:7))
        @test trapezoid.order ≈ 2.0 atol = 0.01
        @test trapezoid.constant ≈ (exp(1.0) - 1) / 12 rtol = 0.02
        l2 = convergence_study(
            central_difference,
            exact_derivative,
            2.0 .^ -(3:8);
            norm = :L2,
            measure = identity,
        )
        @test 1.95 < l2.order < 2.0
        linf = convergence_study(
            central_difference,
            exact_derivative,
            2.0 .^ -(3:8);
            norm = :Linf,
        )
        @test 1.9 < linf.order < 2.05
        skipped = convergence_study(euler_error, 2.0 .^ -(3:8); skip = 2)
        @test count(l -> l.fitted, skipped.levels) == 4
    end

    @testset "Three-grid procedure" begin
        # Celik et al. (2008), doi:10.1115/1.2960953, Table 1, first column: reattachment
        # length on 18000, 8000 and 4500 cells in two dimensions (h ∝ N^(-1/2)); the paper
        # gives r21 = 1.5, r32 = 1.333, p = 1.53, φ_ext = 6.1685, e_a = 1.5 %,
        # e_ext = 1.7 %, GCI = 2.2 %
        celik = grid_convergence([18000, 8000, 4500] .^ -0.5, [6.063, 5.972, 5.863])
        @test collect(celik.refinement_ratios) ≈ [1.5, 4 / 3]
        @test celik.order ≈ 1.53 atol = 0.005
        @test celik.extrapolated ≈ 6.1685 atol = 5e-5
        @test 100 * celik.relative_error ≈ 1.5 atol = 0.05
        @test 100 * celik.extrapolated_relative_error ≈ 1.7 atol = 0.05
        @test 100 * celik.gci_fine ≈ 2.2 atol = 0.05
        @test !celik.oscillatory
        reattachment = celik
        # second and third columns: axial velocity on 18000, 4500 and 980 cells
        # (r21 = 2.0, r32 = 2.143), monotone with p < 1 and oscillatory. The paper gives
        # p = 0.75, φ_ext = 10.8801, e_a = 0.6 %, e_ext = 0.9 %, GCI = 1.1 % and
        # p = 1.51, φ_ext = 6.0269, e_a = 0.7 %, e_ext = 0.4 %, GCI = 0.5 %. Its e_ext of
        # 0.9 % does not follow from its own φ_ext (0.85 %), hence the wider tolerance.
        cells = [18000, 4500, 980] .^ -0.5
        slow = grid_convergence(cells, [10.7880, 10.7250, 10.6050])
        @test collect(slow.refinement_ratios) ≈ [2.0, 2.143] atol = 5e-4
        @test slow.order ≈ 0.75 atol = 0.005
        @test slow.extrapolated ≈ 10.8801 atol = 5e-5
        @test 100 * slow.relative_error ≈ 0.6 atol = 0.05
        @test 100 * slow.extrapolated_relative_error ≈ 0.9 atol = 0.06
        @test 100 * slow.gci_fine ≈ 1.1 atol = 0.05
        @test !slow.oscillatory
        swinging = grid_convergence(cells, [6.0042, 5.9624, 6.0909])
        @test swinging.oscillatory
        @test swinging.order ≈ 1.51 atol = 0.005
        @test swinging.extrapolated ≈ 6.0269 atol = 5e-5
        @test 100 * swinging.relative_error ≈ 0.7 atol = 0.05
        @test 100 * swinging.extrapolated_relative_error ≈ 0.4 atol = 0.05
        @test 100 * swinging.gci_fine ≈ 0.5 atol = 0.05

        # exact power law q = 1.5 + 0.8 h^1.7, constant ratio 2: closed forms
        h = [0.1, 0.2, 0.4]
        q1, q2, q3 = synthetic_quantity.(h)
        grid = grid_convergence(h, [q1, q2, q3])
        @test grid.h == (0.1, 0.2, 0.4)
        @test grid.refinement_ratios == (2.0, 2.0)
        @test grid.order ≈ 1.7 atol = 1e-10
        @test grid.extrapolated ≈ 1.5 atol = 1e-10
        @test grid.relative_error ≈ (q2 - q1) / q1 rtol = 1e-12
        @test grid.extrapolated_relative_error ≈ (q1 - 1.5) / 1.5 rtol = 1e-9
        @test grid.gci_fine ≈ 1.25 * (q2 - q1) / q1 / (2^1.7 - 1) rtol = 1e-9
        @test grid.gci_medium ≈ 1.25 * (q3 - q2) / q2 / (2^1.7 - 1) rtol = 1e-9
        # GCI32 / (r^p GCI21) = φ1 / φ2 on an exact power law
        @test grid.asymptotic_ratio ≈ q1 / q2 rtol = 1e-9
        # the ratio of the indices is |q1/q2| for every monotone triplet, on a power law
        # or not, with equal refinement ratios or not: the order comes from the same three
        # levels, which leaves nothing to test. Here an order of 3 is observed on a
        # sequence whose asymptotic order is 1 (limit 1, extrapolated 1.0008)
        off_law(h) = 1 + 0.01h + 0.5h^4
        mixed = grid_convergence([0.1, 0.2, 0.4], off_law.([0.1, 0.2, 0.4]))
        @test mixed.order ≈ 3 atol = 1e-9
        @test mixed.extrapolated ≈ 1.0008 atol = 1e-9
        @test mixed.asymptotic_ratio ≈ off_law(0.1) / off_law(0.2) rtol = 1e-12
        for (h, q) in (
            ([0.1, 0.125, 0.25], [2.0, 3.0, 10.0]),
            ([0.05, 0.08, 0.2], [1.0, 1.02, 1.3]),
            ([1.0, 1.5, 4.0], [-3.0, -2.5, 4.0]),
        )
            triplet = grid_convergence(h, q)
            @test !triplet.oscillatory
            @test triplet.asymptotic_ratio ≈ abs(q[1] / q[2]) rtol = 1e-9
        end
        @test !grid.oscillatory
        shuffled = grid_convergence([0.4, 0.1, 0.2], synthetic_quantity.([0.4, 0.1, 0.2]))
        @test shuffled.order ≈ grid.order
        safer = grid_convergence(h, [q1, q2, q3]; safety_factor = 3.0)
        @test safer.gci_fine ≈ 3 / 1.25 * grid.gci_fine

        # unequal ratios, including r32 well above r21, where the fixed-point iteration
        # of the paper diverges
        for steps in
            ([0.1, 0.2, 0.3], [0.1, 0.125, 0.25], [0.1, 0.15, 0.45], [1.0, 1.3, 2.6])
            uneven = grid_convergence(steps, synthetic_quantity.(steps))
            @test uneven.order ≈ 1.7 atol = 1e-9
            @test uneven.extrapolated ≈ 1.5 atol = 1e-9
        end
        linear = grid_convergence([1.0, 1.3, 2.6], 1 .+ 0.01 .* [1.0, 1.3, 2.6])
        @test linear.order ≈ 1.0 atol = 1e-9
        @test linear.extrapolated ≈ 1.0 atol = 1e-9

        # alternating error q = 1.5 + 0.8 (-1)^k h^1.7: same order, flagged
        for steps in ([0.1, 0.2, 0.4], [0.1, 0.2, 0.3])
            alternating =
                grid_convergence(steps, [1.5 + 0.8 * (-1)^k * steps[k]^1.7 for k in 1:3])
            @test alternating.oscillatory
            @test alternating.order ≈ 1.7 atol = 1e-9
        end
        # the extrapolated value is that of the published, monotone formula there, not
        # the limit 1.5 of the alternating sequence
        a1, a2, a3 = (1.5 + 0.8 * (-1)^k * h[k]^1.7 for k in 1:3)
        alternating = grid_convergence(h, [a1, a2, a3])
        @test alternating.extrapolated ≈ (2^1.7 * a1 - a2) / (2^1.7 - 1) rtol = 1e-9
        @test abs(alternating.extrapolated - 1.5) > 0.04
        io = IOBuffer()
        convergence_table(io, alternating)
        @test occursin("assume a monotone error", String(take!(io)))

        # no positive order: differences that grow or stay equal under refinement
        @test_throws "no positive order" grid_convergence(h, [1.0, 1.2, 1.3])
        @test_throws "no positive order" grid_convergence(h, [1.0, 1.2, 1.1])
        @test_throws "no positive order" grid_convergence(h, [1.0, 2.0, 3.0])
        @test_throws ArgumentError grid_convergence(h, [1.0, 1.1, 1.2])
        # monotone with unequal ratios: |ε32/ε21| = 1.5 does not exceed ln 4 / ln 2 = 2
        @test_throws "no positive order" grid_convergence([0.1, 0.2, 0.8], [1.0, 1.2, 1.5])
        # differences at the level of round-off: one ulp above the threshold, where the
        # unguarded order would be 6e-16, and ε21 = eps with ε32 = 99 eps, where it would
        # be log2(99) on a ratio known to a factor 7
        @test_throws "round-off" grid_convergence(h, [1.0, 2.0, nextfloat(3.0)])
        @test_throws "round-off" grid_convergence(h, [1.0, nextfloat(1.0), 1 + 100 * eps()])
        # the order of unequal ratios against the equation it solves, evaluated at 512
        # bits: R(p) = r21^p (r32^p - s) / (r21^p - s) rounded to a Float64 fixes p to
        # about 10⁻¹⁶, so an order of 10⁻¹² is found to its third digit and better
        model_ratio(p, s, r21, r32) = setprecision(BigFloat, 512) do
            lower, upper = BigFloat(r21)^BigFloat(p), BigFloat(r32)^BigFloat(p)
            return Float64(lower * (upper - s) / (lower - s))
        end
        # ratios apart, the larger first, both close to 1, and 10⁻¹³ from equal, which
        # are two ratios and not one. The rounding of R moves a small order by about
        # eps over the slope (ln r21 + ln r32) / 2 of ln R
        for (r21, r32) in ((2.0, 3.0), (3.0, 2.0), (1.1, 1.2), (2.0, 2.0 * (1 + 1.0e-13)))
            slope = (log(r21) + log(r32)) / 2
            for s in (1.0, -1.0), p in (1.0e-12, 1.0e-9, 1.0e-6, 1.0e-3, 0.5, 2.0, 7.0)
                found = Convergence.observed_order(model_ratio(p, s, r21, r32), r21, r32, s)
                @test abs(found - p) <= 4 * eps() / slope + 1.0e-12 * p
            end
        end
        # at the threshold of unequal ratios the order is within round-off of zero and
        # is refused, monotone and oscillatory, where an order of 3 × 10⁻¹⁴ and an
        # index of 10¹³ were returned
        uneven_steps = [1.0, 2.0, 6.0]
        at_threshold = [1.0, 2.0, nextfloat(2.0 + log(3) / log(2))]
        @test_throws "round-off" grid_convergence(uneven_steps, at_threshold)
        @test_throws "round-off" grid_convergence(uneven_steps, [2.0, 1.0, nextfloat(2.0)])
        # ratios 4 × 10⁻¹³ apart are two ratios: the order of this triplet is 9 × 10⁻¹⁵,
        # within round-off, where the order of one ratio, 2 × 10⁻¹³, was returned
        @test_throws "round-off" grid_convergence(
            [1.0, 2.0, 4.0 + 4.0e-13],
            [1.0, 2.0, 3.0 + 1.5e-13],
        )
        # the rounding of the ratios counts: at r21 = 1.05 and r32 = 1.12 / 1.05 it moves
        # a small order by up to 2 eps / (ln r21 ln r32) = 1.4 × 10⁻¹³, more than half of
        # the order 2 × 10⁻¹³ of these values, whose own rounding moves it by 2 × 10⁻¹⁴
        close_steps = [1.0, 1.05, 1.12]
        threshold = log(1.12 / 1.05) / log(1.05)
        @test_throws "round-off" grid_convergence(
            close_steps,
            [-1.0, 1.0, 1.0 + 2 * threshold * (1 + 1.2e-14)],
        )
        # ten times that order is accepted
        tenfold =
            grid_convergence(close_steps, [-1.0, 1.0, 1.0 + 2 * threshold * (1 + 1.2e-13)])
        @test 1.5e-12 < tenfold.order < 2.7e-12
        # a difference of one or two units in the last place can be nothing but rounding:
        # 1 + eps/2 - 10⁻²⁵ + 2 × 10⁻²⁵ (h/2)⁴⁵ at h = 1, 2, 4 is rounded to these values,
        # and the order 15 was returned for 45
        @test_throws "round-off" grid_convergence(h, [1.0, 1.0 + eps(), 1.000000000007037])
        @test_throws "round-off" grid_convergence(
            [1.0, 1.0e3, 1.0e6],
            [1.0, 1.0 + eps(), 1.0 + 2.0e-10],
        )
        # with ten units the rounding leaves half of an order of 2 known
        @test grid_convergence(h, [1.0, 1 + 10 * eps(), 1 + 50 * eps()]).order ≈ 2 rtol =
            0.2
        # the rounding of the ratios counts at a large order and for both signs: of step
        # sizes an ulp or two apart the quotient h₃/h₂ = 1 + eps/2 is held as 1 + eps, and
        # the order 100 was returned for 200, 75 for 150
        near, nearer = prevfloat(2.0, 2), prevfloat(2.0)
        @test_throws "round-off" grid_convergence(
            [0.1, nearer, 2.0],
            [-1.0, 1.0e-14, 1.0e-14 + 100 * eps()],
        )
        @test_throws "round-off" grid_convergence(
            [near, nearer, 2.0],
            [-(near / 2)^150, (nearer / 2)^150, -1.0],
        )
        # step sizes two and three ulps apart, which their own rounding can make one: the
        # orders 2.9 and 29.75 were returned where 1.3 and 46.6 are as good
        @test_throws "round-off" grid_convergence(
            [1.0, 1.0 + 2 * eps(), 2.0 * (1.0 + 2 * eps())],
            [1.0, 2.0, 5.019389075294120e15],
        )
        @test_throws "round-off" grid_convergence(
            [1.0, 8.0, 8.0 * (1.0 + 3 * eps())],
            [1.0, 2.0, -1.9984014443252818e-14],
        )
        # the bound against the order solved at 256 bits with every value moved by a unit
        # in its last place and the ratios by eps, at ratios apart and for both signs
        moved_order(R, r21, r32, s) = setprecision(BigFloat, 256) do
            value(p) = r21^p * (r32^p - s) / (r21^p - s)
            low, high = big(1.0e-6), big(64.0)
            for _ in 1:220
                middle = (low + high) / 2
                value(middle) < R ? (low = middle) : (high = middle)
            end
            return low
        end
        for s in (1.0, -1.0), p in (0.5, 2.0, 6.0), (r21, r32) in ((2.0, 3.0), (1.3, 1.1))
            φ1 = 1.0
            φ2 = φ1 + 1.0e-11
            φ3 = φ2 + s * model_ratio(p, s, r21, r32) * (φ2 - φ1)
            found = Convergence.observed_order(abs((φ3 - φ2) / (φ2 - φ1)), r21, r32, s)
            bound = Convergence.order_uncertainty(found, (φ1, φ2, φ3), r21, r32, s)
            unit = big(eps())
            changes = [
                abs(
                    moved_order(
                        abs(
                            (φ3 * (1 + k * unit) - φ2 * (1 + j * unit)) /
                            (φ2 * (1 + j * unit) - φ1 * (1 + i * unit)),
                        ),
                        r21 * (1 + m * unit),
                        r32 * (1 + n * unit),
                        s,
                    ) - found,
                ) for
                i in (-1, 1), j in (-1, 1), k in (-1, 1), m in (-1, 1), n in (-1, 1)
            ]
            # an upper bound, and within a factor 10 of the worst of these cases
            @test bound / 10 < maximum(changes) < bound + 1.0e-12 * found
        end
        # the equal-ratio branch returns no order below zero where the threshold of two
        # ratios an ulp apart lies an ulp below 1
        @test_throws "no positive order" Convergence.observed_order(
            1.0,
            1.001,
            prevfloat(1.001),
            1.0,
        )
        # a φ_ext below the normal numbers keeps a digit or two, and so does e_ext
        smallest = floatmin(Float64)
        fourfold = prevfloat(4 * smallest)
        @test_throws "leaves the range" grid_convergence(
            h,
            [smallest, fourfold, fourfold + 4 * (fourfold - smallest)],
        )
        # a safety factor of another type, and one that overflows a Float64
        @test grid_convergence(h, [1.0, 2.0, 5.0]; safety_factor = big"1.25").gci_fine ==
              grid_convergence(h, [1.0, 2.0, 5.0]; safety_factor = 1.25).gci_fine
        @test_throws "as Float64" grid_convergence(
            h,
            [1.0, 2.0, 5.0];
            safety_factor = big"1e400",
        )
        # a small order above the round-off keeps the identity of the ratio, |φ₁/φ₂|
        # for a monotone series: 0.5 here, to the digits the order is known to
        barely = grid_convergence(
            uneven_steps,
            [1.0, 2.0, 2.0 + (log(3) / log(2)) * (1 + 1.0e-12)],
        )
        @test 1.0e-12 < barely.order < 1.3e-12
        @test barely.asymptotic_ratio ≈ 0.5 rtol = 1.0e-9
        @test barely.gci_medium ≈ barely.gci_fine * 2^barely.order / 2 rtol = 1.0e-9
        # a large order on values a Float64 holds exactly: ε21 = 2⁹⁵⁰ and ε32 = 2⁹⁹⁰ at
        # r = 2 give the order 40, and φ_ext = φ₁ - ε21 / (2⁴⁰ - 1) is φ₁ to rounding,
        # where the product r21^p φ₁ = 2¹⁰³⁰ of the published form overflows
        top = 2.0^990
        steep = grid_convergence(
            [1.0, 2.0, 4.0],
            [top, top * (1 + 2.0^-40), top * (2 + 2.0^-40)],
        )
        @test steep.order ≈ 40 rtol = 1.0e-13
        @test steep.extrapolated ≈ top rtol = 1.0e-13
        @test steep.gci_fine ≈ 1.25 * 2.0^-40 / (2.0^40 - 1) rtol = 1.0e-12
        @test_throws ArgumentError grid_convergence(
            h,
            [1.0, 1.1, 1.4];
            safety_factor = true,
        )
        @test_throws ArgumentError grid_convergence([0.1, 0.2], [1.0, 1.1])
        @test_throws ArgumentError grid_convergence(h, [1.0, 1.0, 1.2])
        @test_throws ArgumentError grid_convergence(h, [0.0, 1.0, 3.0])
        @test_throws ArgumentError grid_convergence(h, [-1.0, 0.0, 3.0])
        @test_throws "finite" grid_convergence(h, [1.0, NaN, 2.0])
        @test_throws "finite" grid_convergence(h, [1.0, 2.0, Inf])
        # finite values whose differences overflow the ratio or the powers r^p
        @test_throws "overflows" grid_convergence(h, [1.0e-300, 2.0e-300, 1.0e300])
        @test_throws ArgumentError grid_convergence(h, [1.0, 1 + 1.0e-10, 1.0e300])
        # a constant ratio of 1.1 and |ε32/ε21| = 10⁹⁹: an order of about 2400
        @test_throws "exceeds 1024" grid_convergence(
            [1.0, 1.1, 1.21],
            [1.0, 1 + 1.0e-10, 1.0e89],
        )
        # equal differences give the order 1 where r32 < r21: ε32/ε21 = 1 lies above the
        # threshold ln r32 / ln r21
        even = grid_convergence([1.0, 2.0, 3.0], [2.0, 3.0, 4.0])
        @test even.order ≈ 1.0 atol = 1e-9
        @test even.extrapolated ≈ 1.0 atol = 1e-9
        @test_throws ArgumentError grid_convergence(h, [1.0, 1.1, 1.4]; safety_factor = 0.9)
        @test_throws "distinct" grid_convergence([0.1, 0.1, 0.4], [1.0, 1.1, 1.4])
        # φ_ext = 0 for q = h²: the extrapolated relative error is infinite, the rest finite
        vanishing = grid_convergence(h, h .^ 2)
        @test vanishing.extrapolated == 0 && isinf(vanishing.extrapolated_relative_error)
        @test vanishing.order ≈ 2.0
        # the ratio of the indices, by hand. A limit of zero: q = h² at r = 2 gives
        # |q1/q2| = 1/4 = r^(−p), not 1
        zero_limit = grid_convergence([0.1, 0.2, 0.4], [0.01, 0.04, 0.16])
        @test zero_limit.asymptotic_ratio ≈ 0.25 rtol = 1e-12
        # oscillatory series at unequal ratios: with r^p + 1 in the order equation and
        # r^p − 1 in the indices the ratio is |q1/q2| tanh(p ln r21 / 2) / tanh(p ln r32 / 2);
        # the data are those of Celik et al. (2008), Table 1, third column
        # (doi:10.1115/1.2960953): N = 18000, 4500, 980 cells in two dimensions
        h_celik = [18000, 4500, 980] .^ -0.5
        q_celik = [6.0042, 5.9624, 6.0909]
        celik = grid_convergence(h_celik, q_celik)
        @test celik.oscillatory
        r21, r32 = h_celik[2] / h_celik[1], h_celik[3] / h_celik[2]
        @test celik.asymptotic_ratio ≈
              abs(q_celik[1] / q_celik[2]) * tanh(celik.order / 2 * log(r21)) /
              tanh(celik.order / 2 * log(r32)) rtol = 1e-10
        @test !isapprox(celik.asymptotic_ratio, abs(q_celik[1] / q_celik[2]); rtol = 1e-2)
        # at a constant ratio it is |q1/q2| again: r = 2, q = 1.0, 0.9, 1.3 gives 10/9
        @test grid_convergence([0.1, 0.2, 0.4], [1.0, 0.9, 1.3]).asymptotic_ratio ≈ 10 / 9 rtol =
            1e-12
        # with the formal order in place of the observed one the ratio is a test: for
        # q = 1 + 0.01 h + 0.5 h⁴ at r = 2 the observed order is 3, and the indices
        # recomputed with p_f = 1 give |q1/q2| 2^(3 − 1)
        q_mixed = [1 + 0.01 * hk + 0.5 * hk^4 for hk in (0.1, 0.2, 0.4)]
        mixed = grid_convergence([0.1, 0.2, 0.4], q_mixed)
        @test mixed.order ≈ 3 atol = 1e-9
        gci(e, r, p) = 1.25 * e / (r^p - 1)
        e21 = abs((q_mixed[1] - q_mixed[2]) / q_mixed[1])
        e32 = abs((q_mixed[2] - q_mixed[3]) / q_mixed[2])
        @test gci(e32, 2, 1) / (2^1 * gci(e21, 2, 1)) ≈
              abs(q_mixed[1] / q_mixed[2]) * 2^(mixed.order - 1) rtol = 1e-9
        @test gci(e32, 2, 1) / (2^1 * gci(e21, 2, 1)) ≈ 3.993019545 rtol = 1e-9
        # the same ratio from the result: both indices at the formal order
        @test asymptotic_ratio(mixed, 1) ≈ 3.993019545 rtol = 1e-9
        # at the observed order it is the field of the result, for a monotone and for an
        # oscillatory series
        for result in (mixed, reattachment, slow, swinging)
            @test asymptotic_ratio(result, result.order) ≈ result.asymptotic_ratio rtol =
                1e-12
        end
        # φ = 1 + h² at a constant ratio of 2: |φ₁/φ₂| r^(p − p_f)
        square = grid_convergence([0.01, 0.02, 0.04], [1.0001, 1.0004, 1.0016])
        for formal in (0.5, 1, 2, 3, 4.5)
            @test asymptotic_ratio(square, formal) ≈ 1.0001 / 1.0004 * 2.0^(2 - formal) rtol =
                1e-9
        end
        # unequal ratios, from the definition of the two indices in 512 bits, and Celik's
        # reattachment length at a formal order of 2 by hand: r21 = 1.5, r32 = 4/3,
        # ε21 = −0.091, ε32 = −0.109, (r21² − 1) / (r21² (r32² − 1)) = 1.25 / 1.75
        from_indices(result, formal) = setprecision(BigFloat, 512) do
            φ1, φ2, φ3 = big.(result.values)
            r21, r32 = big.(result.refinement_ratios)
            index(fine, coarse, r) =
                big"1.25" * abs((fine - coarse) / fine) / (r^formal - 1)
            return Float64(index(φ2, φ3, r32) / (r21^formal * index(φ1, φ2, r21)))
        end
        @test asymptotic_ratio(reattachment, 2) ≈
              6.063 / 5.972 * (0.109 / 0.091) * 1.25 / 1.75 rtol = 1e-9
        cases = ((reattachment, 2), (reattachment, 1.53), (slow, 1), (swinging, 2))
        for (result, formal) in cases
            @test asymptotic_ratio(result, formal) ≈ from_indices(result, formal) rtol =
                1e-12
        end
        @test asymptotic_ratio(square, 2.0f0) isa Float64
        for formal in (0, -1, NaN, Inf, true)
            @test_throws ArgumentError asymptotic_ratio(square, formal)
        end
        # 2^p beyond the range of a Float64; below it the two powers are not multiplied:
        # 2^600 is finite and 2^1200 is not
        @test_throws ArgumentError asymptotic_ratio(square, 2000)
        @test asymptotic_ratio(square, 600) ≈ 1.0001 / 1.0004 * 2.0^-598 rtol = 1e-9
        # what the asymptotic range gives is not always 1. An alternating error of order
        # 2 on h = 1, 1.1, 3.3, φ = 1 + 0.001 (−1)ᵏ hₖ²: the order equation holds exactly
        # and the indices, which keep r² − 1, give |φ₁/φ₂| tanh(ln 1.1) / tanh(ln 3)
        alternating = grid_convergence([1.0, 1.1, 3.3], [0.999, 1.00121, 0.98911])
        @test alternating.oscillatory
        @test alternating.order ≈ 2 atol = 1e-9
        @test asymptotic_ratio(alternating, 2) ≈
              0.999 / 1.00121 * tanh(log(1.1)) / tanh(log(3.0)) rtol = 1e-9
        # a quantity that vanishes like h²: r^(−p_f) at the true order
        vanishing = grid_convergence([1.0, 2.0, 4.0], [1.0, 4.0, 16.0])
        @test asymptotic_ratio(vanishing, 2) ≈ 0.25 rtol = 1e-12
        # the report says which: the note of a monotone series, and for an oscillatory
        # one the value an alternating error gives, after the note on the ratio above
        told(result) = (
            io = IOBuffer();
            convergence_table(io, result; formal_order = 2);
            String(take!(io))
        )
        @test occursin("1 unless the limit is 0", told(square))
        @test !occursin("alternating error", told(square))
        wavy_text = told(alternating)
        @test occursin("= 0.1185)", wavy_text) && !occursin("1 unless", wavy_text)
        @test findfirst("the ratio above is no test", wavy_text)[1] <
              findfirst("at the formal order", wavy_text)[1]
        # e_ext near the rounding of φ1: a high order on a wide ratio puts φ_ext within
        # 4 × 10⁻¹⁹ of φ1, and the difference of the two is 0 in Float64. The reference
        # is the published formula in 512 bits, at the order returned
        tight = grid_convergence(
            [1.0, 7.5652364863141175, 7.5652364863141175 * 1.3776728533689817],
            [0.0013771199967253591, 0.0013771215017056497, 0.0013772610883765162],
        )
        published_e_ext(result) = setprecision(BigFloat, 512) do
            φ1, φ2 = big(result.values[1]), big(result.values[2])
            growth = big(result.refinement_ratios[1])^big(result.order)
            φ_ext = (growth * φ1 - φ2) / (growth - 1)
            return Float64(abs((φ_ext - φ1) / φ_ext))
        end
        @test tight.extrapolated == tight.values[1]
        @test 1e-19 < published_e_ext(tight) < 1e-18
        @test tight.extrapolated_relative_error ≈ published_e_ext(tight) rtol = 1e-12
        # and one of 10⁻⁹, which the difference gave to seven digits
        near = grid_convergence(
            [1.0, 3.329037897817296, 3.329037897817296 * 1.1964588541281322],
            [1.6172324245841143, 1.6166946943142624, 1.6138990066829058],
        )
        @test near.extrapolated_relative_error ≈ published_e_ext(near) rtol = 1e-12
        @test reattachment.extrapolated_relative_error ≈ published_e_ext(reattachment) rtol =
            1e-12
        # values of the size of 10⁻³⁰⁰: ε21 / (r21^p − 1) by itself is 10⁻³³⁰ and
        # underflows, e_ext is 10⁻³⁰
        faint = grid_convergence(
            [1.0, 2.0, 4.0],
            [1.0e-300, 1.0e-300 + 1.0e-310, 1.0e-300 + 1.0e-310 + 1.0e-290],
        )
        @test 1e-31 < published_e_ext(faint) < 1e-29
        @test faint.extrapolated_relative_error ≈ published_e_ext(faint) rtol = 1e-9
        # Nothing is rescaled, and what leaves the range of a Float64 is refused, since
        # the results that stay finite would be wrong beside it. Values 310 decades
        # apart: e_a = |ε21/φ1| is 10³¹⁰
        @test_throws "leaves the range of a Float64" grid_convergence(
            [1.0, 2.0, 4.0],
            [1e-200, 1e110, 3e110],
        )
        # values of 10³⁰⁷ at an order of 10⁻¹⁰: ε21 / (r21^p − 1) is 3 × 10³¹⁷, which gave
        # φ_ext = −Inf and e_ext = 0 where e_ext is 1 + 3.5 × 10⁻¹¹
        @test_throws "leaves the range of a Float64" grid_convergence(
            [1.0, 2.0, 4.0],
            [1e307, 3e307, 3e307 + 2e307 * exp2(1e-10)],
        )
        # two values three and four units in the last place apart beside one of 10²⁹³: at
        # an order of 1023 the fine index is one or two units of the subnormal numbers,
        # 5 × 10⁻³²⁴ each, and the ratio of the indices, |φ1/φ2| = 1, is wrong in its
        # first digit
        for (units, coarse) in ((3, 1.1e293), (4, 1.5e293))
            @test_throws "leaves the range of a Float64" grid_convergence(
                [1.0, 2.0, 4.0],
                [1.0, 1 + units * eps(), coarse],
            )
        end
        # a grid within the range whose ratio at a formal order is not: an observed order
        # of 10 on values 305 decades apart, asked for a formal order of 0.01
        distant = grid_convergence([1.0, 100.0, 200.0], [1.0, 1e-305, 1e-305 - 1023])
        @test distant.order ≈ 10 rtol = 1e-6
        @test isfinite(distant.asymptotic_ratio)
        @test_throws "leaves the range of a Float64" asymptotic_ratio(distant, 0.01)
        @test asymptotic_ratio(distant, 10) ≈ distant.asymptotic_ratio rtol = 1e-9
        # e_ext alone below the normal numbers, 10⁻³¹⁰, with a safety factor that keeps
        # both indices and their ratio among them
        @test_throws "leaves the range of a Float64" grid_convergence(
            [1.0, 2.0, 4.0],
            [1.0, 1 + 3 * eps(), 4.4e279];
            safety_factor = 1.0e3,
        )
        # the ratio of the indices alone below them: |φ1/φ2| = 10⁻³⁰⁸ at an order of 1,
        # where e_a is 10³⁰⁸, the fine index of that size, and the medium index and
        # e_ext of ordinary size
        @test_throws "leaves the range of a Float64" grid_convergence(
            [1.0, 2.0, 4.0],
            [1.0e-10, 1.0e298, 3.0e298],
        )
        # values of a few units of the smallest subnormal keep one digit. With 10, 32 and
        # 164 of them the order is log₂ 6 and φ_ext is 10 − 22/5 = 5.6 units; the
        # correction was rounded to 4 and φ_ext came out as 6, e_ext as 0.733 for 0.786
        unit = nextfloat(0.0)
        for values in (
            [10unit, 32unit, 164unit],
            [1.0, 2.0, 4unit],
            [prevfloat(floatmin(Float64)), 1.0, 3.0],
        )
            @test_throws "below the smallest normal Float64" grid_convergence(
                [1.0, 2.0, 4.0],
                values,
            )
        end
        @test_throws "below the smallest normal Float64" grid_convergence(
            [unit, 2.0, 4.0],
            [1.0, 2.0, 4.0],
        )
        @test_throws "below the smallest normal Float64" pairwise_orders(
            [1.0, 2.0],
            [3unit, 1.0],
        )
        @test_throws "below the smallest normal Float64" fit_order(
            [1.0, 2.0, 4.0],
            [3unit, 1.0, 2.0],
        )
        # the smallest normal number is a value like another, and so is a coarse value
        # of 0: 4.5 − h^(log₂ 3) / 2 at h = 1, 2, 4
        edge = floatmin(Float64)
        @test grid_convergence([1.0, 2.0, 4.0], [edge, 2edge, 4edge]).order ≈ 1
        crossing = grid_convergence([1.0, 2.0, 4.0], [4.0, 3.0, 0.0])
        @test crossing.order ≈ log2(3)
        @test crossing.extrapolated ≈ 4.5
        # the distances from φ_ext that extrapolated_estimate forms are exact differences
        # of the values and may lie below the normal numbers: values of 10⁻³⁰⁰ that are
        # 3 × 10⁻³¹⁰ and 9 × 10⁻³¹⁰ above the finest, an order of 1, on step sizes of
        # 10⁻³, where the constant of the power law, 3 × 10⁻³⁰⁷, is a normal number. On
        # step sizes of 1 the constant is the distance itself, and on 10¹⁵ it is
        # 3 × 10⁻³²⁵ and came out as 0: both are refused. A value given below the normal
        # numbers, here on a fourth level, is refused as well
        low = [1.0e-300, 1.0e-300 + 3.0e-310, 1.0e-300 + 9.0e-310]
        fine = [1.0e-3, 2.0e-3, 4.0e-3]
        distances = extrapolated_estimate(fine, low, grid_convergence(fine, low))
        @test all(level -> issubnormal(level.error), distances.levels)
        @test [level.order for level in distances.levels[2:end]] ≈ [1, 1] rtol = 1e-4
        @test distances.constant ≈ 3.0e-307 rtol = 1e-4
        for scale in (1.0, 1.0e15)
            coarse = scale .* [1.0, 2.0, 4.0]
            @test_throws "constant of the power law" extrapolated_estimate(
                coarse,
                low,
                grid_convergence(coarse, low),
            )
        end
        @test_throws "below the smallest normal Float64" extrapolated_estimate(
            [1.0, 2.0, 4.0, 8.0],
            [4.0, 3.0, 0.0, 3unit],
            crossing,
        )
        # at a constant ratio r the ratio at a formal order p_f is |φ1/φ2| |ε32/ε21| / r^p_f.
        # At p_f = 2 × 10⁻²⁴ the product of the first two with 1 − r^(−p_f) was
        # 2.8 × 10⁻³²⁴, held as one unit of the subnormal numbers, and the ratio came out
        # as 3.56 × 10⁻³⁰⁰ for 2 × 10⁻³⁰⁰
        far = grid_convergence([1.0, 2.0, 4.0], [1.0, 1.0e300, 3.0e300])
        @test asymptotic_ratio(far, 2.0e-24) ≈ 2.0e-300 rtol = 1e-12
        @test asymptotic_ratio(far, 3) ≈ 2.0e-300 / 8 rtol = 1e-12
        # a formal order at which p_f ln r is below the normal numbers gave 1 on the
        # Celik case, where the limit of the ratio for p_f → 0 is 1.714
        @test_throws "leaves the range of a Float64" asymptotic_ratio(
            reattachment,
            1.0e-323,
        )
        # the ratio itself below them with every power finite: 2^(−1023.5) on 1, 4, 16,
        # where it is 1/4 at a formal order of 2
        square = grid_convergence([1.0, 2.0, 4.0], [1.0, 4.0, 16.0])
        @test asymptotic_ratio(square, 2) ≈ 0.25
        @test_throws "leaves the range of a Float64" asymptotic_ratio(square, 1023.5)
        # p_f ln r below the normal numbers for one of the two ratios only: a formal
        # order of 10⁻³⁰⁷ on ratios of 1.1 and 4, in either order
        for h in ([1.0, 1.1, 4.4], [1.0, 4.0, 4.4])
            uneven = grid_convergence(h, 1 .+ h .^ 2)
            @test uneven.order ≈ 2 rtol = 1e-6
            @test_throws "leaves the range of a Float64" asymptotic_ratio(uneven, 1.0e-307)
        end
        # a difference of 2 × 10³⁰⁸, which was refused as leaving no positive order
        @test_throws "difference between the values of two grids leaves the range" grid_convergence(
            [1.0, 1e6, 2e6],
            [-1e308, 1e308, 1.7e308],
        )
        # a unit that brings the values to ordinary size changes nothing else: the
        # procedure is homogeneous in the values, and under a power of two the results
        # of the Celik case are the same to the last bit, φ_ext carrying the factor
        for factor in (exp2(-300), exp2(300))
            moved = grid_convergence(
                collect(reattachment.h),
                collect(reattachment.values) .* factor,
            )
            @test moved.extrapolated == reattachment.extrapolated * factor
            for field in (
                :order,
                :relative_error,
                :extrapolated_relative_error,
                :gci_fine,
                :gci_medium,
                :asymptotic_ratio,
            )
                @test getfield(moved, field) === getfield(reattachment, field)
            end
            @test asymptotic_ratio(moved, 2) === asymptotic_ratio(reattachment, 2)
        end
        # every result a grid carries is finite, so the report has numbers to print
        for grid in (reattachment, tight, near, faint)
            @test all(
                isfinite,
                (
                    grid.order,
                    grid.extrapolated,
                    grid.relative_error,
                    grid.extrapolated_relative_error,
                    grid.gci_fine,
                    grid.gci_medium,
                    grid.asymptotic_ratio,
                ),
            )
        end
        # step sizes distinct only beyond Float64 are one level
        @test_throws "as Float64" grid_convergence(
            BigFloat[1, 1 + big"1e-30", 2],
            [1.0, 1.1, 1.3],
        )
        @test_throws "as Float64" grid_convergence(
            [0.1, 0.2, 0.4],
            BigFloat[1, big"1e400", 3],
        )
        # a safety factor that is not finite is refused as one below 1 is
        @test_throws ArgumentError grid_convergence(
            [0.1, 0.2, 0.4],
            [1.0, 1.1, 1.4];
            safety_factor = Inf,
        )
        @test_throws ArgumentError grid_convergence(
            [0.1, 0.2, 0.4],
            [1.0, 1.1, 1.4];
            safety_factor = NaN,
        )

        io = IOBuffer()
        convergence_table(io, grid)
        text = String(take!(io))
        @test occursin("GCI", text)
        @test occursin("1.7", text)
        @test occursin("1.5", text)
    end

    @testset "Quantity without an exact value" begin
        # q = 10, 3, 2 at h = 0.4, 0.2, 0.1: ε21 = 1, ε32 = 7, so p = log2(7) and
        # q_ext = (7·2 - 3) / 6 = 11/6
        grid = grid_convergence([0.4, 0.2, 0.1], [10.0, 3.0, 2.0])
        @test grid.order ≈ log2(7)
        @test grid.extrapolated ≈ 11 / 6
        estimate = extrapolated_estimate([0.4, 0.2, 0.1], [10.0, 3.0, 2.0], grid)
        @test estimate.order == grid.order
        @test isnan(estimate.standard_error)
        @test all(isnan, estimate.confidence_interval)
        @test [l.error for l in estimate.levels] ≈ [10 - 11 / 6, 3 - 11 / 6, 2 - 11 / 6]
        @test all(l.fitted for l in estimate.levels)
        @test estimate.constant ≈ (2 - 11 / 6) / 0.1^log2(7)
        # a fourth, coarser level is tabulated but did not determine the estimate
        h = [0.8, 0.4, 0.2, 0.1]
        q = synthetic_quantity.(h)
        grid = grid_convergence(h[2:4], q[2:4])
        estimate = extrapolated_estimate(h, q, grid)
        @test [l.fitted for l in estimate.levels] == [false, true, true, true]
        @test estimate.levels[1].error ≈ 0.8 * 0.8^1.7 rtol = 1e-8
        @test estimate.levels[2].order ≈ 1.7 atol = 1e-7
        io = IOBuffer()
        convergence_table(io, estimate)
        text = String(take!(io))
        @test occursin("three-grid", text)
        @test !occursin("exact power law", text) && !occursin("±", text)
        @test Convergence.fit_label("q", estimate) == "q: p = 1.70"
        # the estimate belongs to the grids it was computed from
        @test_throws "three finest levels" extrapolated_estimate(
            [0.05, 0.1, 0.2, 0.4],
            [9.0, q[4], q[3], q[2]],
            grid,
        )
        @test_throws "three finest levels" extrapolated_estimate(h, reverse(q), grid)
        oscillating = grid_convergence([0.1, 0.2, 0.4], [1.0, 0.9, 1.3])
        @test oscillating.oscillatory
        @test_throws ArgumentError extrapolated_estimate(
            [0.1, 0.2, 0.4],
            [1.0, 0.9, 1.3],
            oscillating,
        )
    end

    @testset "Richardson extrapolation" begin
        c = 0.37
        @test richardson_extrapolate(1 + 0.25c, 1 + c, 2, 2) ≈ 1.0
        @test richardson_extrapolate([1 + 0.25c, 2 + 0.25c], [1 + c, 2 + c], 2, 2) ≈
              [1.0, 2.0]
        @test richardson_extrapolate(1 + c / 2^1.7, 1 + c, 2, 1.7) ≈ 1.0
        @test_throws ArgumentError richardson_extrapolate(1.0, 2.0, 1.0, 2)
        @test_throws ArgumentError richardson_extrapolate(1.0, 2.0, 2.0, 0)
        @test_throws ArgumentError richardson_extrapolate(1.0, 2.0, Inf, 2)
        # integer r and p: 2^64 overflows Int64, the result is 1 - 1/(2^64 - 1)
        @test richardson_extrapolate(1.0, 2.0, 2, 64) ≈ 1.0 atol = 1e-15
        @test_throws DimensionMismatch richardson_extrapolate([1.0, 2.0], [1.0], 2, 2)
    end

    @testset "Settings" begin
        shipped = load_settings(joinpath(TOOL_DIR, "config.toml"))
        defaults = validate_settings(Dict{String, Any}())
        for name in fieldnames(StudySettings)
            @test getfield(shipped, name) == getfield(defaults, name)
        end
        bad(d) = validate_settings(d)
        @test_throws "unknown key 'extra'" bad(Dict("extra" => Dict()))
        @test_throws "confidence_level" bad(Dict("fit" => Dict("confidence_level" => 1.0)))
        @test_throws "confidence_level" bad(Dict("fit" => Dict("confidence_level" => true)))
        @test_throws "skip_coarsest" bad(Dict("fit" => Dict("skip_coarsest" => -1)))
        @test_throws "safety_factor" bad(Dict("fit" => Dict("safety_factor" => 0.5)))
        # the formal order of the scheme: none unless given, a real number > 0 when given
        @test defaults.formal_order === nothing
        @test validate_settings(Dict("fit" => Dict("formal_order" => 2))).formal_order ===
              2.0
        for value in (0, -1.0, Inf, NaN, true, "2")
            @test_throws "[fit].formal_order" bad(
                Dict("fit" => Dict("formal_order" => value)),
            )
        end
        @test_throws "format" bad(Dict("figures" => Dict("format" => "jpg")))
        @test_throws "width_mm" bad(Dict("figures" => Dict("width_mm" => 10)))
        @test_throws "px_per_unit" bad(Dict("figures" => Dict("px_per_unit" => 0)))
        @test_throws "fontsize_pt" bad(Dict("figures" => Dict("fontsize_pt" => 20)))
        @test_throws "reference_orders" bad(
            Dict("figures" => Dict("reference_orders" => [0])),
        )
        @test_throws "xlabel" bad(Dict("figures" => Dict("xlabel" => "")))
        @test_throws "csv_directory" bad(Dict("output" => Dict("csv_directory" => "")))
        @test validate_settings(Dict("fit" => Dict("confidence_level" => 0.9))).confidence_level ==
              0.9
        @test validate_settings(Dict("figures" => Dict("reference_orders" => [1, 2.5]))).reference_orders ==
              [1.0, 2.5]
        @test_throws ArgumentError load_settings(joinpath(TOOL_DIR, "missing.toml"))
        mktempdir() do dir
            path = joinpath(dir, "broken.toml")
            write(path, "[fit\n")
            @test_throws path load_settings(path)
        end
    end

    @testset "Report and figure" begin
        h = [0.4, 0.2, 0.1, 0.05, 0.025]
        exact = fit_order(h, 3 .* h .^ 2)
        noisy = fit_order(h, [1.0, 0.3, 0.06, 0.02, 0.004]; skip = 1)
        io = IOBuffer()
        convergence_table(io, exact; label = "L2")
        text = String(take!(io))
        @test occursin("L2", text)
        @test occursin("exact power law", text)
        convergence_table(io, noisy)
        text = String(take!(io))
        @test occursin("±", text)
        @test occursin("95 % interval", text)
        @test occursin("4 levels", text)
        # order and interval carry the decimals of the standard error
        steps = 2.0 .^ -(3:8)
        convergence_table(io, convergence_study(euler_error, steps))
        @test occursin(
            r"p = 1\.01\d\d ± 0\.00\d\d \(95 % interval \[1\.00\d\d, 1\.02\d\d\]\)",
            String(take!(io)),
        )
        convergence_table(
            io,
            fit_order(h, [1.0, 0.3, 0.06, 0.02, 0.004]; confidence = 0.999),
        )
        @test occursin("99.9 % interval", String(take!(io)))
        # legend: a standard error below the fourth decimal is not printed as zero
        tiny = fit_order([0.4, 0.2, 0.1], [0.16, 0.04, 0.01 * (1 + 1e-5)])
        @test 0 < tiny.standard_error < 5e-5
        @test Convergence.fit_label("s", tiny) == "s: p = 2.0000"
        # the printed report gives a small standard error two significant digits, and the
        # interval as many decimals
        io = IOBuffer()
        steps = 2.0 .^ -(2:7)
        convergence_table(io, fit_order(steps, steps .^ 2 .* (1 .+ 3.0e-4 .* steps)))
        printed = String(take!(io))
        @test occursin(r"± 0\.0*[1-9][0-9] \(", printed)
        bounds = match(r"interval \[([0-9.]+), ([0-9.]+)\]", printed)
        @test bounds.captures[1] != bounds.captures[2]
        # grid values close together are printed with the digits that tell them apart
        close = grid_convergence([0.01, 0.02, 0.04], [1.00001, 1.00004, 1.00016])
        convergence_table(io, close)
        printed = String(take!(io))
        values = [
            match(Regex("$grid grid .* = ([0-9.]+)\$"), line) for
            grid in ("fine", "medium", "coarse") for
            line in split(printed, '\n') if occursin("$grid grid", line)
        ]
        @test allunique(m.captures[1] for m in values)
        extrapolated = match(r"extrapolated value\s+(\S+)\n", printed).captures[1]
        @test parse(Float64, extrapolated) ≈ 1.0 atol = 1.0e-7
        @test extrapolated != values[1].captures[1]
        @test Convergence.fit_label("L2", exact) == "L2: p = 2.00"
        @test occursin(
            r"^Linf: p = \d\.\d+ ± 0\.\d+$",
            Convergence.fit_label("Linf", noisy),
        )
        # x ticks: plain decimals at the step sizes when their labels fit
        ticks = Convergence.step_ticks([0.0125, 0.025, 0.05, 0.1], (0.011, 0.11), 190, 9)
        @test ticks == ([0.0125, 0.025, 0.05, 0.1], ["0.0125", "0.025", "0.05", "0.1"])
        @test Convergence.step_ticks(2.0 .^ -(9:-1:2), (0.0018, 0.27), 190, 9) === nothing
        @test Convergence.step_ticks([500.0, 1000.0, 2000.0], (450.0, 2200.0), 190, 9) ==
              ([500.0, 1000.0, 2000.0], ["500", "1000", "2000"])
        @test Convergence.step_ticks([1e-4, 2e-4], (9e-5, 2.2e-4), 190, 9) === nothing
        @test Convergence.log_label(1.0, false) == "1"
        @test Convergence.log_label(10.0, false) == "10"
        @test Convergence.log_label(0.01, true) == "0.01"
        makie = parentmodule(Convergence.Figure)
        theme_before = makie.current_default_theme().fontsize[]
        fig = convergence_figure(exact)
        @test fig isa Convergence.Figure
        # the figure is drawn under its own theme and leaves the active one alone
        @test makie.current_default_theme().fontsize[] == theme_before
        axis = first(block for block in fig.content if block isa makie.Axis)
        @test axis.xgridstyle[] == :dash
        @test axis.xminorticksvisible[] == false
        both = convergence_figure(
            ["L2" => exact, "Linf" => noisy];
            reference_orders = [1, 2],
            xlabel = "Spacing h",
            ylabel = "Discrete error",
        )
        @test both isa Convergence.Figure
        settings = validate_settings(Dict{String, Any}())
        mktempdir() do dir
            pdf = Convergence.save_figure(both, joinpath(dir, "fig.pdf"), settings)
            @test isfile(pdf) && filesize(pdf) > 1000
            again = Convergence.save_figure(both, joinpath(dir, "fig.pdf"), settings)
            @test again == joinpath(dir, "fig#1.pdf")
            # a name taken by a link that leads nowhere, or by a directory, is taken:
            # written to, the link would put the figure where it points
            if Sys.isunix()
                elsewhere = joinpath(dir, "elsewhere.pdf")
                symlink(elsewhere, joinpath(dir, "linked.pdf"))
                mkdir(joinpath(dir, "linked#1.pdf"))
                @test Convergence.safe_filepath(joinpath(dir, "linked.pdf")) ==
                      joinpath(dir, "linked#2.pdf")
                @test Convergence.save_figure(fig, joinpath(dir, "linked.pdf"), settings) ==
                      joinpath(dir, "linked#2.pdf")
                @test !ispath(elsewhere) && islink(joinpath(dir, "linked.pdf"))
            end
            png_settings = validate_settings(Dict("figures" => Dict("format" => "png")))
            png = Convergence.save_figure(fig, joinpath(dir, "fig.png"), png_settings)
            @test isfile(png) && filesize(png) > 1000
        end
    end

    @testset "Command line" begin
        mktempdir() do dir
            h = [0.4, 0.2, 0.1, 0.05, 0.025]
            path = joinpath(dir, "errors.csv")
            open(path, "w") do io
                println(io, "h,L2,Linf")
                for (hk, e2, einf) in zip(h, 3 .* h .^ 2, 0.5 .* h)
                    println(io, "$hk,$e2,$einf")
                end
            end
            hs, series = read_series(path)
            @test hs == h
            @test first.(series) == ["L2", "Linf"]
            io = IOBuffer()
            result = main([path, "--out-dir", dir, "--format", "png"]; io)
            @test first.(result.estimates) == ["L2", "Linf"]
            @test result.estimates[1].second.order ≈ 2.0 atol = 1e-8
            @test result.estimates[2].second.order ≈ 1.0 atol = 1e-8
            @test isempty(result.grids)
            @test isfile(result.csv) && dirname(result.csv) == dir
            @test startswith(basename(result.csv), "convergence_errors_")
            @test result.figure == joinpath(dir, "convergence_errors.png")
            @test isfile(result.figure)
            text = String(take!(io))
            @test occursin("CSV written to", text)
            @test occursin("Figure written to", text)
            @test occursin("exact power law", text)
            lines = readlines(result.csv)
            @test lines[1] == "series,h,error,order,fitted"
            @test length(lines) == 11
            @test endswith(lines[2], ",true")
            @test count(==(','), lines[2]) == 4
            quiet = main(
                [
                    path,
                    "--no-csv",
                    "--no-figure",
                    "--skip",
                    "1",
                    "--confidence",
                    "0.9",
                    "--reference-orders",
                    "1,2",
                ];
                io = IOBuffer(),
            )
            @test quiet.csv === nothing && quiet.figure === nothing
            @test quiet.estimates[1].second.confidence_level == 0.9
            @test quiet.estimates[1].second.levels[1].fitted == false
            quantity = joinpath(dir, "quantity.csv")
            open(quantity, "w") do io
                println(io, "h,energy")
                for hk in [0.4, 0.2, 0.1, 0.05, 0.025]
                    println(io, "$hk,$(synthetic_quantity(hk))")
                end
            end
            io = IOBuffer()
            studied = main([quantity, "--quantity", "--out-dir", dir, "--no-figure"]; io)
            @test length(studied.grids) == 1
            @test studied.grids[1].first == "energy"
            @test studied.grids[1].second.order ≈ 1.7 atol = 1e-8
            @test studied.grids[1].second.extrapolated ≈ 1.5 atol = 1e-8
            @test studied.estimates[1].second.order == studied.grids[1].second.order
            @test isnan(studied.estimates[1].second.standard_error)
            text = String(take!(io))
            @test occursin("GCI", text) && occursin("three-grid", text)
            @test !occursin("exact power law", text)
            # the three-grid results go to their own file, stamped as the levels file
            @test basename(studied.grid_csv) ==
                  replace(basename(studied.csv), ".csv" => "_three-grid.csv")
            header, row = readlines(studied.grid_csv)
            @test header ==
                  "series,h1,h2,h3,value1,value2,value3,r21,r32,order,extrapolated," *
                  "relative_error,extrapolated_relative_error,gci_fine,gci_medium," *
                  "asymptotic_ratio,oscillatory,safety_factor,formal_order,formal_ratio"
            cells = split(row, ',')
            @test length(cells) == 20 && cells[1] == "\"energy\"" && cells[17] == "false"
            # the safety factor of the two indices, 1.25 unless configured
            @test parse(Float64, cells[18]) == 1.25
            # no formal order given: none in the file, and no line of the report
            @test cells[19] == "NaN" && cells[20] == "NaN"
            @test !occursin("formal order", text)
            # with the formal order of the scheme, the ratio of the indices at that order:
            # the series is 1.5 + C h^1.7 at a ratio of 2, so |φ₁/φ₂| 2^(1.7 − p_f)
            expected(formal) =
                synthetic_quantity(0.025) / synthetic_quantity(0.05) * 2.0^(1.7 - formal)
            io = IOBuffer()
            formal = main(
                [
                    quantity,
                    "--quantity",
                    "--formal-order",
                    "2",
                    "--out-dir",
                    dir,
                    "--no-figure",
                ];
                io,
            )
            cells = split(readlines(formal.grid_csv)[2], ',')
            @test parse(Float64, cells[19]) == 2.0
            @test parse(Float64, cells[20]) ≈ expected(2) rtol = 1e-8
            lines = split(String(take!(io)), '\n')
            at = findfirst(startswith("  GCI32 / (r21^p GCI21)"), lines)
            below = findfirst(startswith("  at the formal order p_f = 2"), lines)
            @test below > at
            # the two values stand in one column
            column(line) = findlast(' ', line) + 1
            @test column(lines[below]) == column(lines[at])
            @test parse(Float64, lines[below][column(lines[below]):end]) ≈ expected(2) rtol =
                1e-3
            @test any(occursin("1 unless the limit is 0"), lines)
            # from the configuration file, and the command line before it
            ordered = joinpath(dir, "formal.toml")
            write(ordered, "[fit]\nformal_order = 1.0\n")
            for (arguments, order) in ((String[], 1.0), (["--formal-order", "3"], 3.0))
                configured = main(
                    [
                        quantity,
                        "--quantity",
                        arguments...,
                        "--config",
                        ordered,
                        "--out-dir",
                        dir,
                        "--no-figure",
                    ];
                    io = IOBuffer(),
                )
                cells = split(readlines(configured.grid_csv)[2], ',')
                @test parse(Float64, cells[19]) == order
                @test parse(Float64, cells[20]) ≈ expected(order) rtol = 1e-8
            end
            # refused: not a number > 0, and without --quantity, before anything is read
            for value in ("0", "-2", "two", "Inf", "NaN")
                @test_throws "--formal-order must be" main(
                    [
                        quantity,
                        "--quantity",
                        "--formal-order",
                        value,
                        "--no-csv",
                        "--no-figure",
                    ];
                    io = IOBuffer(),
                )
            end
            @test_throws "--formal-order applies to --quantity only" main(
                [
                    joinpath(dir, "absent.csv"),
                    "--formal-order",
                    "2",
                    "--no-csv",
                    "--no-figure",
                ];
                io = IOBuffer(),
            )
            # the report says what the ratio of the indices is
            @test occursin("GCI32 / (r21^p GCI21)", text)
            @test occursin("equals |q1/q2| by construction", text)
            numbers = parse.(Float64, cells[2:16])
            q1, q2, q3 = synthetic_quantity.([0.025, 0.05, 0.1])
            @test numbers[1:3] == [0.025, 0.05, 0.1]
            @test numbers[4:6] == [q1, q2, q3]
            @test numbers[7:8] == [2.0, 2.0]
            @test numbers[9] ≈ 1.7 atol = 1e-8
            @test numbers[10] ≈ 1.5 atol = 1e-8
            @test numbers[11] ≈ (q2 - q1) / q1 rtol = 1e-12
            @test numbers[12] ≈ (q1 - 1.5) / 1.5 rtol = 1e-6
            @test numbers[13] ≈ 1.25 * (q2 - q1) / q1 / (2^1.7 - 1) rtol = 1e-6
            @test numbers[14] ≈ 1.25 * (q3 - q2) / q2 / (2^1.7 - 1) rtol = 1e-6
            @test numbers[15] ≈ q1 / q2 rtol = 1e-6
            # three arbitrary monotone levels are not reported as an exact power law
            arbitrary = joinpath(dir, "arbitrary.csv")
            write(arbitrary, "h,q\n0.4,10.0\n0.2,3.0\n0.1,2.0\n")
            io = IOBuffer()
            three = main([arbitrary, "--quantity", "--no-csv", "--no-figure"]; io)
            @test three.grids[1].second.extrapolated ≈ 11 / 6
            @test three.grid_csv === nothing
            @test !occursin("exact power law", String(take!(io)))
            # oscillatory convergence: the three-grid report and its row, no other output
            wavy = joinpath(dir, "wavy.csv")
            write(wavy, "h,q\n0.4,1.3\n0.2,0.9\n0.1,1.0\n")
            io = IOBuffer()
            waved = main([wavy, "--quantity", "--out-dir", dir]; io)
            @test waved.grids[1].second.oscillatory
            @test isempty(waved.estimates) &&
                  waved.csv === nothing &&
                  waved.figure === nothing
            _, row = readlines(waved.grid_csv)
            @test startswith(row, "\"q\",0.1,0.2,0.4,1.0,0.9,1.3,2.0,2.0,")
            @test endswith(row, ",true,1.25,NaN,NaN")
            # by hand, with r = 2 and the differences −0.1 and 0.4: p = ln 4 / ln 2 = 2,
            # q_ext = (4 × 1.0 − 0.9) / 3 = 31/30, e_a = 0.1, e_ext = (1/30) / (31/30) =
            # 1/31, GCI fine = 1.25 × 0.1 / 3 = 1/24, GCI medium = 1.25 × (0.4 / 0.9) / 3 =
            # 5/27, their ratio (5/27) / (4 / 24) = 10/9
            wavy_numbers = parse.(Float64, split(row, ',')[10:16])
            @test wavy_numbers ≈ [2, 31 / 30, 0.1, 1 / 31, 1 / 24, 5 / 27, 10 / 9] rtol =
                1e-9
            wavy_text = String(take!(io))
            @test occursin("oscillatory convergence", wavy_text)
            @test !occursin("by construction", wavy_text)
            @test occursin(
                "the ratio above is no test of the asymptotic range either",
                wavy_text,
            )
            # unequal refinement ratios keep their columns apart: h = 0.1, 0.125, 0.25
            uneven = joinpath(dir, "uneven.csv")
            open(uneven, "w") do io
                println(io, "h,energy")
                for hk in [0.25, 0.125, 0.1]
                    println(io, "$hk,$(synthetic_quantity(hk))")
                end
            end
            ratios = main(
                [uneven, "--quantity", "--out-dir", dir, "--no-figure"];
                io = IOBuffer(),
            )
            cells = split(readlines(ratios.grid_csv)[2], ',')
            @test parse.(Float64, cells[2:4]) == [0.1, 0.125, 0.25]
            @test parse.(Float64, cells[8:9]) == [1.25, 2.0]
            @test parse(Float64, cells[10]) ≈ 1.7 atol = 1e-8
            @test parse(Float64, cells[11]) ≈ 1.5 atol = 1e-8
            # the two files of a run are named as a pair, also when a name is taken
            stamp = "2026-01-01_00-00-00"
            pair = Convergence.paired_paths(dir, "pair", stamp)
            @test basename.(pair) == (
                "convergence_pair_$stamp.csv",
                "convergence_pair_$(stamp)_three-grid.csv",
            )
            write(pair[2], "taken\n")
            pair = Convergence.paired_paths(dir, "pair", stamp)
            @test basename.(pair) == (
                "convergence_pair_$stamp#1.csv",
                "convergence_pair_$stamp#1_three-grid.csv",
            )
            write(pair[1], "taken\n")
            pair = Convergence.paired_paths(dir, "pair", stamp)
            @test basename.(pair) == (
                "convergence_pair_$stamp#2.csv",
                "convergence_pair_$stamp#2_three-grid.csv",
            )
            # a dangling symbolic link at one of the names counts as taken, so that
            # nothing is written through it
            free = Convergence.paired_paths(dir, "dangling", stamp)
            symlink(joinpath(dir, "no-such-target"), free[1])
            @test islink(free[1]) && !ispath(free[1])
            @test basename.(Convergence.paired_paths(dir, "dangling", stamp)) == (
                "convergence_dangling_$stamp#1.csv",
                "convergence_dangling_$stamp#1_three-grid.csv",
            )
            # the safety factor of a configured run is the eighteenth column, and the index of
            # the fine grid gives it back: GCI21 (r21^p − 1) / e_a = F_s
            configured = joinpath(dir, "safety.toml")
            shipped_text = read(joinpath(TOOL_DIR, "config.toml"), String)
            @test occursin("safety_factor = 1.25", shipped_text)
            write(
                configured,
                replace(shipped_text, "safety_factor = 1.25" => "safety_factor = 3.0"),
            )
            factored = main(
                [
                    quantity,
                    "--quantity",
                    "--out-dir",
                    dir,
                    "--no-figure",
                    "--config",
                    configured,
                ];
                io = IOBuffer(),
            )
            cells = split(readlines(factored.grid_csv)[2], ',')
            @test parse(Float64, cells[18]) == 3.0
            order, e_a, gci_fine = parse.(Float64, cells[[10, 12, 14]])
            @test gci_fine * (2^order - 1) / e_a ≈ 3.0 rtol = 1e-12
            # a factor that no index was computed with is not written
            refused = joinpath(dir, "refused.csv")
            for factor in (0.5, NaN, Inf, true)
                @test_throws ArgumentError Convergence.write_grid_csv(
                    refused,
                    factored.grids;
                    safety_factor = factor,
                )
            end
            @test !ispath(refused)
            io = IOBuffer()
            main(["--help"]; io)
            help = String(take!(io))
            @test occursin("neither the levels", help) &&
                  occursin("CSV files and the figure", help)
            # differences that grow under refinement are refused
            growing = joinpath(dir, "growing.csv")
            write(growing, "h,q\n0.4,1.3\n0.2,1.2\n0.1,1.0\n")
            @test_throws "no positive order" main(
                [growing, "--quantity", "--no-csv", "--no-figure"];
                io = IOBuffer(),
            )
            # the error names the column it came from
            @test_throws "column 'q'" main(
                [growing, "--quantity", "--no-csv", "--no-figure"];
                io = IOBuffer(),
            )
            # options of a fit that --quantity does not make are refused
            for option in (["--skip", "1"], ["--confidence", "0.9"])
                @test_throws "--quantity makes none" main(
                    [arbitrary, "--quantity", option..., "--no-csv", "--no-figure"];
                    io = IOBuffer(),
                )
            end
            custom = joinpath(dir, "custom.toml")
            write(custom, "[fit]\nskip_coarsest = 2\n[figures]\nformat = \"svg\"\n")
            configured = main(
                [path, "--config", custom, "--out-dir", dir, "--no-csv"];
                io = IOBuffer(),
            )
            @test count(l -> l.fitted, configured.estimates[1].second.levels) == 3
            @test endswith(configured.figure, ".svg")
            @test main(["--help"]; io = IOBuffer()) === nothing
            io = IOBuffer()
            main(["-h"]; io)
            @test occursin("--quantity", String(take!(io)))
            noh = joinpath(dir, "noh.csv")
            write(noh, "x,L2\n0.1,1\n0.05,0.25\n0.025,0.0625\n")
            @test_throws ArgumentError main(
                [noh, "--no-csv", "--no-figure"];
                io = IOBuffer(),
            )
            text_column = joinpath(dir, "text.csv")
            write(text_column, "h,L2,note\n0.1,1,a\n0.05,0.25,b\n0.025,0.0625,c\n")
            @test_throws "note" main(
                [text_column, "--no-csv", "--no-figure"];
                io = IOBuffer(),
            )
            short = joinpath(dir, "short.csv")
            write(short, "h,L2\n0.1,1\n0.05,0.25\n")
            @test_throws ArgumentError main(
                [short, "--quantity", "--no-csv", "--no-figure"];
                io = IOBuffer(),
            )
            @test_throws "unknown command-line argument" main(
                [path, "--bogus"];
                io = IOBuffer(),
            )
            @test_throws "--skip" main([path, "--skip", "-1"]; io = IOBuffer())
            @test_throws "--confidence" main([path, "--confidence", "1"]; io = IOBuffer())
            @test_throws "--format" main([path, "--format", "jpg"]; io = IOBuffer())
            @test_throws "requires a value" main([path, "--skip"]; io = IOBuffer())
            @test_throws ArgumentError main([path, path]; io = IOBuffer())
            @test_throws ArgumentError main(String[]; io = IOBuffer())
            @test_throws ArgumentError main([joinpath(dir, "absent.csv")]; io = IOBuffer())
        end
    end
end
