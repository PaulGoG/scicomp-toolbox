# Top-level orchestration: configuration, discovery, verification, benchmark stages and
# exports.

"""
    configure(args, base_dir) -> Union{BenchmarkConfig, Nothing}

Parse the command line on top of the configuration file in `base_dir`. Prints the usage
text and returns `nothing` when `-h` or `--help` is present.
"""
function configure(args::AbstractVector{<:AbstractString}, base_dir::AbstractString)
    if any(argument -> argument in ("-h", "--help"), args)
        print(usage_text())
        return nothing
    end
    return parse_cli_args(args, base_dir)
end

"""
    print_accelerator_report(io, devices, requested::Symbol, loaded::AbstractVector{Symbol})

Accelerator section of the report.
"""
function print_accelerator_report(
    io::IO,
    devices::AbstractVector,
    requested::Symbol,
    loaded::AbstractVector{Symbol},
)
    println(io, "Accelerators")
    println(io, "  Requested backend     : ", requested)
    println(
        io,
        "  Loaded packages       : ",
        isempty(loaded) ? "none" : join(string.(loaded), ", "),
    )
    if isempty(devices)
        println(io, "  Functional devices    : none")
        return nothing
    end
    for device in devices
        println(io, "  ", device.vendor_label, ": ", device.device_name)
        println(io, "    Backend             : ", backend_label(device.backend))
        println(io, "    Driver              : ", device.driver_version)
        device.compute_units > 0 && println(
            io,
            "    Compute units       : ",
            device.compute_units,
            " (",
            device.hardware_threads,
            " resident hardware threads)",
        )
        device.core_clock_mhz > 0 &&
            println(io, "    Core clock          : ", device.core_clock_mhz, " MHz")
        if device.total_memory_bytes > 0
            allocation =
                device.max_alloc_bytes > 0 ?
                " (maximum single allocation $(format_bytes(device.max_alloc_bytes)))" : ""
            println(
                io,
                "    Device memory       : ",
                format_bytes(device.total_memory_bytes),
                allocation,
            )
        end
        for (key, value) in sort(collect(device.attributes))
            println(io, "    ", rpad(key, 20), ": ", value)
        end
    end
    return nothing
end

"""
    run_verification(config, backends, reporter) -> Vector{VerificationOutcome}

Compare every configured kernel engine with the `mul!` reference on every backend and
element type at `verification_size`, returning the outcomes. Element types the library
cannot multiply on a backend are recorded as `"unavailable"`; the check stops at the
first failed engine and leaves the abort to the caller.
"""
function run_verification(
    config::BenchmarkConfig,
    backends::AbstractVector,
    reporter::Reporter,
)
    outcomes = VerificationOutcome[]
    engines = filter(in(KERNEL_ENGINES), config.engines)
    emit(reporter, "")
    emit(
        reporter,
        "Cross-engine verification (N = $(config.verification_size), reference: mul!)",
    )
    if isempty(engines)
        emit(reporter, "  no kernel engine configured")
        return outcomes
    end
    for backend in backends, T in config.target_types
        results = try
            rng = operand_rng(config.seed, T, config.verification_size)
            verify_engines(backend, T, config.verification_size, rng; engines)
        catch err
            err isa InterruptException && rethrow()
            reason = shown_text(first_line(sprint(showerror, err)), config)
            emit(
                reporter,
                @sprintf(
                    "  %-8s %-10s unavailable: %s",
                    backend_label(backend),
                    string(T),
                    reason
                ),
            )
            push!(
                outcomes,
                (;
                    backend = backend_label(backend),
                    type = string(T),
                    engine = "",
                    status = "unavailable",
                    bound_ratio = NaN,
                    max_relative_deviation = NaN,
                    reason,
                ),
            )
            continue
        end
        for result in results
            emit(
                reporter,
                @sprintf(
                    "  %-8s %-10s %-9s deviation %.3g of the rounding-error bound (max relative %.3e) %s",
                    backend_label(backend),
                    string(T),
                    result.engine,
                    result.bound_ratio,
                    result.max_relative_deviation,
                    result.passed ? "passed" : "FAILED"
                ),
            )
            push!(
                outcomes,
                (;
                    backend = backend_label(backend),
                    type = string(T),
                    engine = string(result.engine),
                    status = result.passed ? "passed" : "failed",
                    bound_ratio = Float64(result.bound_ratio),
                    max_relative_deviation = Float64(result.max_relative_deviation),
                    reason = "",
                ),
            )
            result.passed || return outcomes
        end
    end
    return outcomes
end

"""
    shown_path(path::AbstractString, config::BenchmarkConfig) -> String

`path` as the report names it: as it is, or, when the host name is withheld
(`record_hostname = false`), its file name alone. The report goes into the log file, and
a directory can name its user, in the home directory or on a shared file system alike.
"""
shown_path(path::AbstractString, config::BenchmarkConfig) =
    config.record_hostname ? String(path) : String(basename(path))

"""
    shown_text(text::AbstractString, config::BenchmarkConfig) -> String

The text of an error as the report and the output files carry it: as it is, or, when the
host name is withheld, with the home directory written as `~` ([`without_home`](@ref)),
since the message of an error can name a file.
"""
shown_text(text::AbstractString, config::BenchmarkConfig) =
    config.record_hostname ? String(text) : without_home(text)

"""
    run_diagnostics(config::BenchmarkConfig; base_dir = pwd(), loaded_backends = Symbol[])
        -> Vector{BenchmarkRecord}

Execute a run: host and accelerator reports, cross-engine verification, the CPU and
accelerator benchmark stages, with the CSV dataset, TOML sidecar and manifest copy in
the output directory (relative paths resolve against `base_dir`). The TOML sidecar is
written before the stages, with a copy of the manifest of the active environment beside
it, and written again with the verification outcome when verification ends, also when
it fails; the CSV dataset grows by one row per completed point, so an interrupted run
keeps its provenance and its measured points. Report lines go to the console and, when
enabled, to a log file free of terminal escape sequences. Throws `ArgumentError` before
any file is created when the plan is empty (host disabled, no functional accelerator),
when kernel engines are to run on the host and the CPU backend of KernelAbstractions
does not start ([`kernel_thread_count`](@ref)), and when the KernelAbstractions of the
session is not a version the tool runs on
([`check_kernel_abstractions_version`](@ref)).

A backend and element type on which the verification cannot run, a type the device has
no arithmetic for or a kernel that throws, is reported as unverifiable; the kernel
engines are not measured there, and their records carry the reason as `skipped: not
verified (...)`.
"""
function run_diagnostics(
    config::BenchmarkConfig;
    base_dir::AbstractString = pwd(),
    loaded_backends::AbstractVector{Symbol} = Symbol[],
)
    check_kernel_abstractions_version()
    # the CPU backend is asked for its threads only when kernels run on it
    host = host_info(;
        record_hostname = config.record_hostname,
        kernels = config.run_cpu && any(in(KERNEL_ENGINES), config.engines),
    )
    devices = discover_accelerators(config.gpu_backend)
    plan = benchmark_plan(config, host, devices)
    isempty(plan) && throw(
        ArgumentError(
            "nothing to benchmark: the host is disabled and no functional accelerator was found",
        ),
    )

    output_dir =
        isabspath(config.output_directory) ? config.output_directory :
        normpath(joinpath(base_dir, config.output_directory))
    mkpath(output_dir)
    # one instant names the files and dates the sidecar
    started = now()
    stamp = Dates.format(started, "yyyy-mm-dd_HH-MM-SS")
    log_path = safe_filepath(joinpath(output_dir, "hardware_benchmark_$stamp.log"))
    csv_path = safe_filepath(joinpath(output_dir, "hardware_benchmark_$stamp.csv"))
    toml_path = safe_filepath(joinpath(output_dir, "hardware_benchmark_$stamp.toml"))
    log_io = nothing
    reporter = Reporter(IO[stdout]; total = length(plan))
    records = BenchmarkRecord[]
    wall_start = time()
    writer = nothing
    written = Ref(0)
    commit = "unavailable"
    manifest = "unavailable"
    manifest_sha256 = "unavailable"
    unverified = Dict{Tuple{String, String}, String}()
    try
        if config.log_to_file
            log_io = open(log_path, "w")
            push!(reporter.sinks, log_io)
        end
        emit(reporter, rstrip(sprint(print_host_report, host)))
        emit(reporter, "")
        emit(
            reporter,
            rstrip(
                sprint(
                    print_accelerator_report,
                    devices,
                    config.gpu_backend,
                    collect(loaded_backends),
                ),
            ),
        )
        sampling = config.sampling
        emit(reporter, "")
        emit(reporter, "Benchmark")
        emit(
            reporter,
            "  Problem sizes         : $(join(config.problem_sizes, ", ")) ($(config.preset))",
        )
        emit(
            reporter,
            "  Element types         : $(join(string.(config.target_types), ", "))",
        )
        emit(reporter, "  Engines               : $(join(config.engines, ", "))")
        emit(
            reporter,
            @sprintf(
                "  Sampling              : at least %d evaluations and %.3g s per point, at most %d evaluations; points predicted above %.3g s per evaluation are skipped",
                sampling.min_samples,
                sampling.min_sampling_time_s,
                sampling.max_samples,
                sampling.max_point_seconds
            ),
        )
        emit(
            reporter,
            "  Memory budget         : $(config.memory_safety_fraction) of free host memory / device memory",
        )
        emit(reporter, "  Seed                  : $(config.seed)")
        log_io === nothing ||
            emit(reporter, "  Log file              : $(shown_path(log_path, config))")
        if config.export_metadata
            commit = repository_commit(base_dir)
            manifest, manifest_sha256 = copy_manifest(output_dir, stamp)
            export_metadata_to_toml(
                config,
                host,
                devices,
                toml_path;
                loaded_backends = collect(loaded_backends),
                toolbox_commit = commit,
                manifest,
                manifest_sha256,
                timestamp = started,
            )
            emit(reporter, "  Provenance            : $(shown_path(toml_path, config))")
            emit(reporter, "  Manifest              : $manifest")
        end
        if config.export_csv
            writer = DatasetWriter(csv_path)
            emit(reporter, "  Dataset               : $(shown_path(csv_path, config))")
        end
        on_record = function (record)
            writer === nothing && return nothing
            write_record!(writer, record)
            written[] += 1
            return nothing
        end

        if config.verify_kernels
            backends = Any[]
            config.run_cpu && push!(backends, CPU())
            append!(backends, [device.backend for device in devices])
            outcomes = run_verification(config, backends, reporter)
            if config.export_metadata
                export_metadata_to_toml(
                    config,
                    host,
                    devices,
                    toml_path;
                    loaded_backends = collect(loaded_backends),
                    toolbox_commit = commit,
                    verification = outcomes,
                    manifest,
                    manifest_sha256,
                    timestamp = started,
                )
            end
            for outcome in outcomes
                outcome.status == "unavailable" &&
                    (unverified[(outcome.backend, outcome.type)] = outcome.reason)
            end
            failed = findfirst(outcome -> outcome.status == "failed", outcomes)
            if failed !== nothing
                outcome = outcomes[failed]
                error(
                    "cross-engine verification failed for $(outcome.type) with $(outcome.engine) on $(outcome.backend): deviation $(outcome.bound_ratio) times the rounding-error bound",
                )
            end
        end
        append!(
            records,
            run_benchmark_plan(plan, config, host, reporter; on_record, unverified),
        )

        measured = count(record -> record.status == "ok", records)
        emit(reporter, "")
        emit(
            reporter,
            "Completed in $(format_seconds(time() - wall_start)); $measured of $(length(records)) points measured.",
        )
        log_io === nothing ||
            emit(reporter, "  Log                   : $(shown_path(log_path, config))")
    finally
        finish!(reporter)
        if writer !== nothing
            close(writer)
            written[] == 0 && rm(csv_path; force = true)
        end
        log_io === nothing || close(log_io)
    end
    return records
end
