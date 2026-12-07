# Command line: input CSV, per-series fit, report, CSV export and figure.

"Directory of the tool; relative configuration paths resolve against it."
const TOOL_DIR = normpath(joinpath(@__DIR__, ".."))

function numeric_column(file::CSV.File, name::Symbol, path::AbstractString)
    column = getproperty(file, name)
    T = eltype(column)
    (T <: Real && !(T <: Bool)) || throw(
        ArgumentError("column \"$name\" of $path must be numeric without missing values"),
    )
    return Float64[x for x in column]
end

"""
    read_series(path::AbstractString)
        -> Tuple{Vector{Float64}, Vector{Pair{String, Vector{Float64}}}}

Read a convergence table: a header row and one row per level, with the step sizes in the
column named `h` and one series in every other column, each numeric without missing
cells.

Returns the step sizes and the series as `name => values` pairs in column order. Throws
`ArgumentError` naming the file or the column when the file is missing, lacks the
column `h`, holds fewer than two rows or no series, or has a non-numeric column.
"""
function read_series(path::AbstractString)
    isfile(path) || throw(ArgumentError("input file not found: $path"))
    file = CSV.File(path)
    columns = propertynames(file)
    :h in columns || throw(ArgumentError("$path has no column named \"h\""))
    length(file) >= 2 ||
        throw(ArgumentError("$path must hold at least two rows, got $(length(file))"))
    h = numeric_column(file, :h, path)
    series = Pair{String, Vector{Float64}}[]
    for name in columns
        name === :h && continue
        push!(series, String(name) => numeric_column(file, name, path))
    end
    isempty(series) &&
        throw(ArgumentError("$path holds no series besides the column \"h\""))
    return h, series
end

csv_text(value::AbstractString) = "\"" * replace(value, "\"" => "\"\"") * "\""

"""
    write_csv(path, estimates) -> path

The levels of every estimate as a tidy CSV file with the columns
`series,h,error,order,fitted`; the order of the coarsest level is empty.
"""
function write_csv(path::AbstractString, estimates::Vector{Pair{String, OrderEstimate}})
    open(path, "w") do out
        println(out, "series,h,error,order,fitted")
        for (name, estimate) in estimates, level in estimate.levels
            order = level.order
            println(
                out,
                join(
                    (
                        csv_text(name),
                        string(level.h),
                        string(level.error),
                        order === nothing ? "" : string(order),
                        string(level.fitted),
                    ),
                    ",",
                ),
            )
        end
    end
    return path
end

"""
    write_grid_csv(path, grids; safety_factor::Real,
                   formal_order::Union{Real, Nothing} = nothing) -> path

The results of the three-grid procedure of every series as a CSV file with the columns
`series,h1,h2,h3,value1,value2,value3,r21,r32,order,extrapolated,relative_error,
extrapolated_relative_error,gci_fine,gci_medium,asymptotic_ratio,oscillatory,
safety_factor,formal_order,formal_ratio`, one row per series; fine, medium and coarse
grid in that order, the relative errors and indices as fractions. `asymptotic_ratio` is
GCI₃₂ / (r₂₁ᵖ GCI₂₁), equal to |φ₁/φ₂| for a monotone series
([`GridConvergence`](@ref)); `safety_factor` is the factor F_s of the two indices, the
value passed to [`grid_convergence`](@ref) for the run. `formal_order` is the formal
order p_f of the scheme and `formal_ratio` the same ratio with both indices at p_f,
[`asymptotic_ratio`](@ref)`(grid, formal_order)`; both are `NaN` without a formal order.

Throws an `ArgumentError` before anything is written when `safety_factor` is a `Bool`,
not finite or below 1, and under the conditions of [`asymptotic_ratio`](@ref).
"""
function write_grid_csv(
    path::AbstractString,
    grids::Vector{Pair{String, GridConvergence}};
    safety_factor::Real,
    formal_order::Union{Real, Nothing} = nothing,
)
    (safety_factor isa Bool || !isfinite(safety_factor) || safety_factor < 1) && throw(
        ArgumentError(
            "safety_factor must be a finite number of at least 1, got $(safety_factor)",
        ),
    )
    # computed before the file is opened, so that an invalid order writes nothing
    formal_ratios = Float64[
        formal_order === nothing ? NaN : asymptotic_ratio(grid, formal_order) for
        (_, grid) in grids
    ]
    formal_column = string(formal_order === nothing ? NaN : Float64(formal_order))
    header = join(
        (
            "series",
            "h1",
            "h2",
            "h3",
            "value1",
            "value2",
            "value3",
            "r21",
            "r32",
            "order",
            "extrapolated",
            "relative_error",
            "extrapolated_relative_error",
            "gci_fine",
            "gci_medium",
            "asymptotic_ratio",
            "oscillatory",
            "safety_factor",
            "formal_order",
            "formal_ratio",
        ),
        ",",
    )
    open(path, "w") do out
        println(out, header)
        for ((name, grid), formal_ratio) in zip(grids, formal_ratios)
            println(
                out,
                join(
                    (
                        csv_text(name),
                        string(grid.h[1]),
                        string(grid.h[2]),
                        string(grid.h[3]),
                        string(grid.values[1]),
                        string(grid.values[2]),
                        string(grid.values[3]),
                        string(grid.refinement_ratios[1]),
                        string(grid.refinement_ratios[2]),
                        string(grid.order),
                        string(grid.extrapolated),
                        string(grid.relative_error),
                        string(grid.extrapolated_relative_error),
                        string(grid.gci_fine),
                        string(grid.gci_medium),
                        string(grid.asymptotic_ratio),
                        string(grid.oscillatory),
                        string(safety_factor),
                        formal_column,
                        string(formal_ratio),
                    ),
                    ",",
                ),
            )
        end
    end
    return path
end

"""
    paired_paths(directory, stem, stamp) -> (levels_path, grid_path)

Paths of the two CSV files of a run, named as a pair:
`convergence_<stem>_<stamp><suffix>.csv` for the levels and
`convergence_<stem>_<stamp><suffix>_three-grid.csv` for the three-grid results, with
`<suffix>` empty for k = 0 and `#k` otherwise, where k ≥ 0 is the smallest integer for
which neither path is taken. Both files therefore carry the same suffix whichever of them
is written. A path is taken when anything exists there, a dangling symbolic link
included, so that no link is written through. Two runs started within the same second on
the same input can still choose the same pair.
"""
function paired_paths(
    directory::AbstractString,
    stem::AbstractString,
    stamp::AbstractString,
)
    taken(path) = ispath(path) || islink(path)
    k = 0
    while true
        suffix = k == 0 ? "" : "#$(k)"
        base = "convergence_$(stem)_$(stamp)$(suffix)"
        levels_path = joinpath(directory, "$(base).csv")
        grid_path = joinpath(directory, "$(base)_three-grid.csv")
        (taken(levels_path) || taken(grid_path)) || return levels_path, grid_path
        k += 1
    end
end

function usage(io::IO = stdout)
    print(
        io,
        """
        convergence — observed order of accuracy from an error sequence

        Usage:
          julia run.jl convergence FILE [options]

          FILE                    CSV file: one column h with the step sizes and one error
                                  column per series, numeric without missing cells
          --skip N                coarsest levels left out of the fit, integer >= 0
                                  (default: [fit].skip_coarsest)
          --confidence X          level of the t-interval of the fitted order, in (0, 1)
                                  (default: [fit].confidence_level)
          --quantity              the series hold values of a quantity of interest: the
                                  three finest levels give the order, the extrapolated
                                  value and the grid convergence index, and the error of
                                  each level is its distance from the extrapolated value;
                                  the results of the procedure go to a second CSV file;
                                  no fit is made, so --skip and --confidence are refused
          --formal-order P        formal order of the scheme, real > 0, with --quantity: the
                                  report and the three-grid CSV give the ratio
                                  GCI32 / (r21^p GCI21) at that order, which is |q1/q2|
                                  in the asymptotic range of a monotone series
                                  (default: [fit].formal_order, none)
          --reference-orders L    comma-separated slopes > 0 of the reference lines
                                  (default: [figures].reference_orders)
          --xlabel TEXT           x-axis label (default: [figures].xlabel)
          --ylabel TEXT           y-axis label (default: [figures].ylabel)
          --format FMT            pdf | png | svg (default: [figures].format)
          --out-dir DIR           directory of the CSV files and the figure, relative to
                                  the working directory (default: [output].csv_directory
                                  and [figures].output_directory, relative to the tool)
          --no-csv                write no CSV file (neither the levels nor, with
                                  --quantity, the three-grid results)
          --no-figure             write no figure
          --config PATH           configuration file (default: config.toml next to the tool)
          -h, --help
        """,
    )
    return nothing
end

function option_value(args::Vector{String}, i::Int, flag::AbstractString)
    i < length(args) || throw(ArgumentError("$flag requires a value"))
    return args[i + 1]
end

function parse_orders(text::AbstractString)
    orders = Float64[]
    for item in split(text, ',')
        value = tryparse(Float64, strip(item))
        (value === nothing || !isfinite(value) || value <= 0) && throw(
            ArgumentError(
                "--reference-orders must be a comma-separated list of reals > 0, got '$text'",
            ),
        )
        push!(orders, value)
    end
    return orders
end

function nonempty_text(text::AbstractString, flag::AbstractString)
    isempty(strip(text)) && throw(ArgumentError("$flag must not be empty"))
    return String(text)
end

"""
    main(args::Vector{String} = ARGS; io::IO = stdout) -> Union{NamedTuple, Nothing}

Parse the command line (see `--help`), fit the order of every series of the input CSV,
print the tables to `io`, write the CSV of the levels, `convergence_<stem>_<stamp>#k.csv`,
and the figure. With `--quantity` the three finest levels of each series go through
[`grid_convergence`](@ref), whose report is printed; the results of the three-grid
procedure of every series, oscillatory ones included, go to
`convergence_<stem>_<stamp>#k_three-grid.csv` beside the levels CSV, with the same
suffix `#k` ([`paired_paths`](@ref)), and the levels are tabulated by [`extrapolated_estimate`](@ref): the errors are the
distances |q - q_ext| from the extrapolated value and the order is that of the three-grid
procedure, without a fit. A series that converges in an oscillatory manner gets the
three-grid report and its row of the three-grid CSV only.

Returns `(; estimates, grids, csv, grid_csv, figure)`: the estimates and three-grid
results as `name => result` pairs (`grids` empty without `--quantity`) and the paths
written (`grid_csv` is the path of the three-grid CSV, `nothing` without `--quantity`,
with `--no-csv`, or when nothing was written; `nothing` for any other output not written);
`nothing` after `--help`. Invalid arguments, configurations and inputs throw an
`ArgumentError`.
"""
function main(args::Vector{String} = ARGS; io::IO = stdout)
    config_path = joinpath(TOOL_DIR, "config.toml")
    file = nothing
    skip = nothing
    confidence = nothing
    quantity = false
    formal_order = nothing
    reference_orders = nothing
    xlabel = nothing
    ylabel = nothing
    format = nothing
    out_dir = nothing
    write_table = true
    draw_figure = true
    i = 1
    while i <= length(args)
        argument = args[i]
        if argument in ("-h", "--help")
            usage(io)
            return nothing
        elseif argument == "--skip"
            text = option_value(args, i, argument)
            skip = tryparse(Int, text)
            (skip === nothing || skip < 0) &&
                throw(ArgumentError("--skip must be an integer >= 0, got '$text'"))
            i += 1
        elseif argument == "--confidence"
            text = option_value(args, i, argument)
            confidence = tryparse(Float64, text)
            (confidence === nothing || !(0 < confidence < 1)) &&
                throw(ArgumentError("--confidence must lie in (0, 1), got '$text'"))
            i += 1
        elseif argument == "--quantity"
            quantity = true
        elseif argument == "--formal-order"
            text = option_value(args, i, argument)
            formal_order = tryparse(Float64, text)
            valid = formal_order !== nothing && isfinite(formal_order) && formal_order > 0
            valid || throw(
                ArgumentError("--formal-order must be a real number > 0, got '$text'"),
            )
            i += 1
        elseif argument == "--reference-orders"
            reference_orders = parse_orders(option_value(args, i, argument))
            i += 1
        elseif argument == "--xlabel"
            xlabel = nonempty_text(option_value(args, i, argument), argument)
            i += 1
        elseif argument == "--ylabel"
            ylabel = nonempty_text(option_value(args, i, argument), argument)
            i += 1
        elseif argument == "--format"
            text = lowercase(option_value(args, i, argument))
            text in FORMATS || throw(
                ArgumentError(
                    "--format must be one of: $(join(FORMATS, " | ")), got '$text'",
                ),
            )
            format = text
            i += 1
        elseif argument == "--out-dir"
            out_dir = option_value(args, i, argument)
            i += 1
        elseif argument == "--no-csv"
            write_table = false
        elseif argument == "--no-figure"
            draw_figure = false
        elseif argument == "--config"
            config_path = option_value(args, i, argument)
            i += 1
        elseif startswith(argument, "-")
            throw(ArgumentError("unknown command-line argument '$argument'; see --help"))
        elseif file === nothing
            file = argument
        else
            throw(ArgumentError("only one input file may be given, got '$argument'"))
        end
        i += 1
    end
    file === nothing && throw(ArgumentError("an input CSV file is required; see --help"))
    # options of the fit, which --quantity does not make
    (quantity && (skip !== nothing || confidence !== nothing)) && throw(
        ArgumentError(
            "--skip and --confidence apply to the fit of an error series; --quantity makes none",
        ),
    )
    (formal_order !== nothing && !quantity) &&
        throw(ArgumentError("--formal-order applies to --quantity only"))

    configured = load_settings(config_path)
    settings = StudySettings(
        something(confidence, configured.confidence_level),
        something(skip, configured.skip_coarsest),
        configured.safety_factor,
        something(format, configured.format),
        configured.width_mm,
        configured.px_per_unit,
        configured.fontsize_pt,
        something(reference_orders, configured.reference_orders),
        something(xlabel, configured.xlabel),
        something(ylabel, configured.ylabel),
        configured.figure_directory,
        configured.csv_directory,
        formal_order === nothing ? configured.formal_order : formal_order,
    )
    h, series = read_series(file)

    estimates = Pair{String, OrderEstimate}[]
    grids = Pair{String, GridConvergence}[]
    for (k, (name, values)) in enumerate(series)
        k > 1 && println(io)
        if quantity
            length(h) >= 3 || throw(
                ArgumentError(
                    "--quantity requires at least three levels, got $(length(h))",
                ),
            )
            finest = sortperm(h)[1:3]
            grid = try
                grid_convergence(
                    h[finest],
                    values[finest];
                    safety_factor = settings.safety_factor,
                )
            catch err
                err isa ArgumentError || rethrow()
                throw(ArgumentError("column '$name': $(err.msg)"))
            end
            push!(grids, name => grid)
            convergence_table(io, grid; label = name, formal_order = settings.formal_order)
            if grid.oscillatory
                println(
                    io,
                    "No error table for $name: the distances from the extrapolated value are not errors under oscillatory convergence.",
                )
                continue
            end
            println(io)
            estimate = extrapolated_estimate(h, values, grid)
        else
            estimate = fit_order(
                h,
                values;
                confidence = settings.confidence_level,
                skip = settings.skip_coarsest,
            )
        end
        push!(estimates, name => estimate)
        convergence_table(io, estimate; label = name)
    end

    # configuration paths resolve against the tool directory, command-line paths against
    # the working directory
    resolve(path) = isabspath(path) ? path : normpath(joinpath(TOOL_DIR, path))
    csv_directory = out_dir === nothing ? resolve(settings.csv_directory) : abspath(out_dir)
    figure_directory =
        out_dir === nothing ? resolve(settings.figure_directory) : abspath(out_dir)
    stem = first(splitext(basename(file)))
    stamp = Libc.strftime("%Y-%m-%d_%H-%M-%S", time())
    csv_path = nothing
    grid_csv = nothing
    # one suffix for both files, so that the levels and the three-grid results pair up
    levels_target, grid_target = paired_paths(csv_directory, stem, stamp)
    write_table && !(isempty(estimates) && isempty(grids)) && mkpath(csv_directory)
    if write_table && !isempty(estimates)
        csv_path = write_csv(levels_target, estimates)
        println(io)
        println(io, "CSV written to ", csv_path)
    end
    if write_table && !isempty(grids)
        grid_csv = write_grid_csv(
            grid_target,
            grids;
            safety_factor = settings.safety_factor,
            formal_order = settings.formal_order,
        )
        csv_path === nothing && println(io)
        println(io, "Three-grid results written to ", grid_csv)
    end
    figure_path = nothing
    if draw_figure && !isempty(estimates)
        mkpath(figure_directory)
        fig = convergence_figure(
            estimates;
            reference_orders = settings.reference_orders,
            xlabel = settings.xlabel,
            ylabel = settings.ylabel,
            width_mm = settings.width_mm,
            fontsize_pt = settings.fontsize_pt,
        )
        target = joinpath(figure_directory, "convergence_$(stem).$(settings.format)")
        figure_path = save_figure(fig, target, settings)
        csv_path === nothing && println(io)
        println(io, "Figure written to ", figure_path)
    end
    return (; estimates, grids, csv = csv_path, grid_csv, figure = figure_path)
end
