# Text report of an order estimate and of the three-grid procedure, and collision-free
# output paths.

const TABLE_FORMAT = TextTableFormat(;
    borders = text_table_borders__compact,
    horizontal_line_at_beginning = false,
    horizontal_line_after_data_rows = false,
    vertical_line_at_beginning = false,
    vertical_lines_at_data_columns = :none,
    vertical_line_after_data_columns = false,
)

"Three significant digits."
g3(x::Real) = @sprintf("%.3g", x)

"Four significant digits."
g4(x::Real) = @sprintf("%.4g", x)

fitted_count(estimate::OrderEstimate) = count(level -> level.fitted, estimate.levels)

"""
Decimals that show a standard error `σ` with two significant digits, from two to `most`
(four in a legend, nine in the printed report).
"""
order_decimals(σ::Real; most::Integer = 4) = clamp(ceil(Int, -log10(σ)) + 1, 2, most)

"""
    resolving(x, values...) -> String

`x` with as many significant digits as tell apart the numbers `values` it is printed
beside: at least four, and two more than the ratio of the largest magnitude among them
to their smallest difference needs, up to seventeen.
"""
function resolving(x::Real, values::Real...)
    largest = maximum(abs, (x, values...))
    gaps = [abs(a - b) for a in (x, values...), b in (x, values...) if a != b]
    digits = 4
    if !isempty(gaps) && largest > 0
        digits = clamp(ceil(Int, log10(largest / minimum(gaps))) + 2, 4, 17)
    end
    return @sprintf("%.*g", digits, x)
end

"""
    convergence_table(io::IO, estimate::OrderEstimate; label::AbstractString = "error")
    convergence_table(io::IO, grid::GridConvergence; label::AbstractString = "quantity",
                      formal_order::Union{Real, Nothing} = nothing)

Print a convergence study to `io`.

For an [`OrderEstimate`](@ref), a table of the levels with the columns `h`, `label`,
`order` (pairwise, with respect to the next coarser level) and `fit` (`*` for the levels
that entered the fit), followed by the fitted order with its interval and the constant
of e ≈ C hᵖ, the order and the interval printed with the decimals of the standard error;
the order alone when the levels follow an exact power law or when it comes from the
three-grid procedure.

For a [`GridConvergence`](@ref), the step size and value of the quantity `label` on each
grid, the refinement ratios, the observed order, the extrapolated value, the approximate
and extrapolated relative errors, the grid convergence indices of the fine and medium
grids in percent and the ratio GCI₃₂ / (r₂₁ᵖ GCI₂₁). For a monotone series a note
follows that this ratio equals |φ₁/φ₂| by construction, since three levels fix the
order, the constant and the limit and leave no test of the asymptotic range; an
oscillatory series gets instead a final note that the extrapolated value and the indices
assume a monotone error and that the ratio is no test of the asymptotic range there
either. With a `formal_order` p_f these notes are followed by the same ratio with both
indices at p_f, [`asymptotic_ratio`](@ref)`(grid, formal_order)`, and by what that ratio
is in the asymptotic range of a scheme of that order: |q1/q2| for a monotone series, 1
unless the limit is 0, and for an oscillatory series the value an alternating error
gives, which is printed.

Returns `nothing`. Throws `ArgumentError` under the conditions of
[`asymptotic_ratio`](@ref).
"""
function convergence_table(io::IO, estimate::OrderEstimate; label::AbstractString = "error")
    levels = estimate.levels
    rows = Matrix{String}(undef, length(levels), 4)
    for (k, level) in enumerate(levels)
        order = level.order
        rows[k, 1] = g4(level.h)
        rows[k, 2] = g4(level.error)
        rows[k, 3] = order === nothing ? "" : @sprintf("%.3f", order)
        rows[k, 4] = level.fitted ? "*" : ""
    end
    pretty_table(
        io,
        rows;
        column_labels = String["h", String(label), "order", "fit"],
        alignment = [:r, :r, :r, :c],
        table_format = TABLE_FORMAT,
        fit_table_in_display_horizontally = false,
        fit_table_in_display_vertically = false,
    )
    m = fitted_count(estimate)
    p = estimate.order
    σ = estimate.standard_error
    if isnan(σ)
        println(
            io,
            "Order p = $(g3(p)) from the three-grid procedure; errors against the extrapolated value, no interval",
        )
    elseif σ == 0
        println(io, "Order p = $(g3(p)) (exact power law over $m levels)")
    else
        low, high = estimate.confidence_interval
        d = order_decimals(σ; most = 9)
        # a standard error below the last printed decimal keeps two significant digits
        deviation = σ < 0.5 * 10.0^-d ? @sprintf("%.1e", σ) : @sprintf("%.*f", d, σ)
        println(
            io,
            @sprintf(
                "Order p = %.*f ± %s (%g %% interval [%.*f, %.*f]); e ≈ %s h^p over %d levels",
                d,
                p,
                deviation,
                100 * estimate.confidence_level,
                d,
                low,
                d,
                high,
                g3(estimate.constant),
                m
            ),
        )
    end
    return nothing
end

function convergence_table(
    io::IO,
    grid::GridConvergence;
    label::AbstractString = "quantity",
    formal_order::Union{Real, Nothing} = nothing,
)
    h1, h2, h3 = grid.h
    φ1, φ2, φ3 = grid.values
    r21, r32 = grid.refinement_ratios
    println(io, "Three-grid procedure (Celik et al. 2008) for $label")
    # the values and the extrapolated one with the digits that tell them apart
    shown(x) = resolving(x, φ1, φ2, φ3, grid.extrapolated)
    println(io, "  fine grid      h = $(g4(h1)), $label = $(shown(φ1))")
    println(io, "  medium grid    h = $(g4(h2)), $label = $(shown(φ2))")
    println(io, "  coarse grid    h = $(g4(h3)), $label = $(shown(φ3))")
    println(io, "  refinement ratios                r21 = $(g3(r21)), r32 = $(g3(r32))")
    println(io, "  observed order                   p = $(g3(grid.order))")
    println(io, "  extrapolated value               $(shown(grid.extrapolated))")
    println(io, "  approximate relative error       e_a = $(g3(grid.relative_error))")
    println(
        io,
        "  extrapolated relative error      e_ext = $(g3(grid.extrapolated_relative_error))",
    )
    println(io, "  GCI fine                         $(g3(100 * grid.gci_fine)) %")
    println(io, "  GCI medium                       $(g3(100 * grid.gci_medium)) %")
    println(io, "  GCI32 / (r21^p GCI21)            $(g4(grid.asymptotic_ratio))")
    grid.oscillatory || println(
        io,
        "  (equals |q1/q2| by construction: three levels fix the order, the constant and the\n",
        "   limit, and leave no test of the asymptotic range)",
    )
    grid.oscillatory && println(
        io,
        "  oscillatory convergence: the extrapolated value and the indices assume a monotone error;\n",
        "   the ratio above is no test of the asymptotic range either",
    )
    if formal_order !== nothing
        # the value in the column of the lines above, 35 characters in
        heading = "  at the formal order p_f = $(g3(formal_order))"
        length(heading) < 35 || (heading = "  same at formal order $(g3(formal_order))")
        println(io, rpad(heading, 35), g4(asymptotic_ratio(grid, formal_order)))
        if grid.oscillatory
            # what an alternating error of that order gives: the indices keep r^p - 1
            limit =
                abs(φ1 / φ2) * tanh(formal_order * log(r21) / 2) /
                tanh(formal_order * log(r32) / 2)
            println(
                io,
                "  (in the asymptotic range of a scheme of that order an alternating error gives\n",
                "   |q1/q2| tanh(p_f ln r21 / 2) / tanh(p_f ln r32 / 2) = $(g4(limit)))",
            )
        else
            println(
                io,
                "  (|q1/q2| in the asymptotic range of a scheme of that order: 1 unless the limit is 0)",
            )
        end
    end
    return nothing
end

"""
    show(io::IO, ::MIME"text/plain", estimate::OrderEstimate)

One line with the order, its standard error when it has one and the number of fitted
levels.
"""
function Base.show(io::IO, ::MIME"text/plain", estimate::OrderEstimate)
    σ = estimate.standard_error
    spread = isnan(σ) ? "" : @sprintf(" ± %.2g", σ)
    print(
        io,
        @sprintf(
            "OrderEstimate: p = %.2f%s over %d levels",
            estimate.order,
            spread,
            fitted_count(estimate)
        ),
    )
    return nothing
end

"""
    safe_filepath(path) -> String

`path` when nothing stands there, otherwise the first free `stem#k.ext`. A directory and
a symbolic link take a name as a file does, the link also when it leads nowhere: a file
written to its name would land where the link points.
"""
function safe_filepath(path::AbstractString)
    taken(name) = ispath(name) || islink(name)
    taken(path) || return String(path)
    stem, extension = splitext(basename(path))
    k = 1
    while true
        candidate = joinpath(dirname(path), "$(stem)#$(k)$(extension)")
        taken(candidate) || return candidate
        k += 1
    end
end
