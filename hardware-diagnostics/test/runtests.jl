using HardwareDiagnostics
using Test
using Aqua
using ExplicitImports
# JET follows the compiler: its analysis runs on the release series this suite was
# written on and later, not on the older ones of the CI matrix
@static if VERSION >= v"1.13"
    using JET
end
using KernelAbstractions: KernelAbstractions, CPU
using LinearAlgebra: BLAS
using Pkg: Pkg
using Random: Xoshiro
using SHA: sha256
using TOML: TOML

const HD = HardwareDiagnostics
const TOOL_DIR = normpath(joinpath(@__DIR__, ".."))

"Configuration dictionary of a fast CPU-only run on 32 × 32 operands."
function base_config_dict()
    return Dict{String, Any}(
        "benchmark" => Dict{String, Any}(
            "engines" => ["blas", "ka", "ka_tiled"],
            "problem_sizes" => [32],
            "target_types" => ["Float32", "Int32"],
            "seed" => 7,
        ),
        "sampling" => Dict{String, Any}(
            "min_sampling_time_s" => 1e-3,
            "min_samples" => 2,
            "max_samples" => 4,
            "max_point_seconds" => 10.0,
        ),
        "hardware" => Dict{String, Any}(
            "run_cpu" => true,
            "gpu_backend" => "none",
            "thread_sweep_ceiling" => "physical",
            "verify_kernels" => true,
            "verification_size" => 16,
        ),
        "safety" => Dict{String, Any}("memory_safety_fraction" => 0.5),
        "output" => Dict{String, Any}(
            "export_csv" => true,
            "export_metadata" => true,
            "output_directory" => ".",
            "log_to_file" => true,
            "record_hostname" => false,
        ),
    )
end

function altered(mutate!)
    dictionary = base_config_dict()
    mutate!(dictionary)
    return dictionary
end

"Run `f` with stdout captured to a string."
function capture_stdout(f)
    return mktempdir() do dir
        path = joinpath(dir, "stdout.txt")
        result = open(path, "w") do io
            redirect_stdout(f, io)
        end
        return result, read(path, String)
    end
end

"""
Backend of the tests: the arrays of the host, the engines of the host, and a tiled kernel
whose first entry is wrong or, with `FAULT[] = :throws`, that throws. It reaches
`run_diagnostics` through the probe of a backend whose package the suite never loads; the
probe answers `nothing`, as the fallback does, unless a test sets a device in
`STAND_IN_DEVICE` for it to answer with.
"""
struct FaultyBackend <: KernelAbstractions.Backend end
const STAND_IN_DEVICE = Ref{Union{Nothing, AcceleratorDevice}}(nothing)
const FAULT = Ref(:wrong)
HD.to_device(x::AbstractArray, ::FaultyBackend) = Array(x)
HD.dual_gemm_blas!(::FaultyBackend, D, A, B, C) = HD.dual_gemm_blas!(CPU(), D, A, B, C)
HD.vendor_blas_label(::FaultyBackend) = "library of the host"
function HD.evaluate_engine!(engine::Symbol, ::FaultyBackend, D, A, B, C)
    (engine === :ka_tiled && FAULT[] === :throws) &&
        error("the tiled kernel does not build")
    HD.evaluate_engine!(engine, CPU(), D, A, B, C)
    engine === :ka_tiled && (D[1, 1] += one(eltype(D)))
    return D
end

"""
Backend of the tests whose kernels write their result on the first launch only: every
later launch returns the array as it was handed over. `LAUNCHES` counts them.
"""
struct OnceBackend <: KernelAbstractions.Backend end
const LAUNCHES = Ref(0)
HD.to_device(x::AbstractArray, ::OnceBackend) = Array(x)
HD.dual_gemm_blas!(::OnceBackend, D, A, B, C) = HD.dual_gemm_blas!(CPU(), D, A, B, C)
function HD.evaluate_engine!(engine::Symbol, ::OnceBackend, D, A, B, C)
    LAUNCHES[] += 1
    LAUNCHES[] == 1 && HD.evaluate_engine!(engine, CPU(), D, A, B, C)
    return D
end
faulty_device() = AcceleratorDevice(
    :metal,
    "Host-backed mock",
    "CPU with a wrong tiled kernel",
    "none",
    0,
    0,
    0,
    2^40,
    2^40,
    FaultyBackend(),
    Dict{String, String}(),
)
if Base.get_extension(HD, :HardwareDiagnosticsMetalExt) === nothing
    HD.probe_accelerator(::Val{:metal}) = STAND_IN_DEVICE[]
end

@testset "HardwareDiagnostics" begin
    @testset "Static QA" begin
        Aqua.test_all(HardwareDiagnostics)
        @test ExplicitImports.check_no_implicit_imports(HardwareDiagnostics) === nothing
        @test ExplicitImports.check_no_stale_explicit_imports(HardwareDiagnostics) ===
              nothing
        @test ExplicitImports.check_all_explicit_imports_via_owners(HardwareDiagnostics) ===
              nothing
        @static if VERSION >= v"1.13"
            report = JET.report_package(
                HardwareDiagnostics;
                target_modules = (HardwareDiagnostics,),
            )
            # The launch of a KernelAbstractions kernel on a GPU backend has no method
            # until a GPU package is loaded (the backend packages define it), so JET
            # reports the GPU branch of the `Kernel{<:Backend}` union split in
            # `launch_dual_gemm!` as a missing method. That branch is unreachable without
            # a loaded backend and is the one accepted artifact per kernel engine.
            reports = filter(JET.get_reports(report)) do r
                !(
                    r isa JET.MethodErrorReport &&
                    occursin("KernelAbstractions.Kernel", sprint(show, r))
                )
            end
            isempty(reports) || show(stdout, MIME"text/plain"(), report)
            @test isempty(reports)
            @test length(JET.get_reports(report)) <= length(HD.KERNEL_ENGINES)
        end
    end

    @testset "Formatting" begin
        @test format_bytes(0) == "0.00 B"
        @test format_bytes(1023) == "1023.00 B"
        @test format_bytes(1024) == "1.00 KiB"
        @test format_bytes(1024^2) == "1.00 MiB"
        @test format_bytes(1024^3) == "1.00 GiB"
        @test format_bytes(1024^4) == "1.00 TiB"
        @test format_seconds(0.5) == "0.500 s"
        @test format_seconds(65.0) == "01m 05s"
        @test format_seconds(125.0) == "02m 05s"
        @test format_seconds(-1.0) == "--:--"
        @test format_seconds(NaN) == "--:--"
        @test format_seconds(Inf) == "--:--"
        @test format_throughput(500.0, Float32) == "500.00 GFLOP/s"
        @test format_throughput(1500.0, Float64) == "1.50 TFLOP/s"
        @test format_throughput(500.0, Int32) == "500.00 GOP/s"
        @test format_throughput(1500.0, Int64) == "1.50 TOP/s"
        @test format_throughput(2.0, ComplexF32) == "2.00 GFLOP/s"
    end

    @testset "Kernels and operation counts" begin
        @test nominal_ops(Float32, 1024) == 4.0 * 1024^3
        @test nominal_ops(ComplexF32, 512) == 16.0 * 512^3
        @test footprint_bytes(1024, Float32) == 4 * 1024 * 1024 * 4
        @test footprint_bytes(512, Int8) == 4 * 512 * 512
        @test HD.integer_accumulation_bound(1000) == 2000
        @test integer_range_safe(Int16, 16383)
        @test !integer_range_safe(Int16, 16384)
        @test integer_range_safe(Int8, 63)
        @test !integer_range_safe(Int8, 64)
        @test integer_range_safe(Int32, 4096)
        @test integer_range_safe(Float16, 100_000)

        rng = Xoshiro(1)
        cpu = CPU()
        for (T, N, rtol) in ((Float32, 64, 1e-4), (Float64, 64, 1e-10), (Float32, 50, 1e-4))
            A, B, C = (create_matrix(rng, T, N) for _ in 1:3)
            reference = A * B + A * C
            @test isapprox(launch_dual_gemm!(cpu, similar(A), A, B, C), reference; rtol)
            @test isapprox(
                launch_dual_gemm_tiled!(cpu, similar(A), A, B, C),
                reference;
                rtol,
            )
            @test isapprox(dual_gemm_blas!(cpu, similar(A), A, B, C), reference; rtol)
        end
        for (T, N) in ((Int32, 64), (Int64, 40), (Int32, 17), (Int64, 100))
            A, B, C = (create_matrix(rng, T, N) for _ in 1:3)
            reference = A * B + A * C
            @test launch_dual_gemm!(cpu, similar(A), A, B, C) == reference
            @test launch_dual_gemm_tiled!(cpu, similar(A), A, B, C) == reference
            @test evaluate_engine!(:ka_tiled, cpu, similar(A), A, B, C) == reference
            @test dual_gemm_blas!(cpu, similar(A), A, B, C) == reference
        end
        for T in (Float16, Float32, Float64, ComplexF32, ComplexF64, Int32, Int64)
            results = verify_engines(cpu, T, 64, rng)
            @test length(results) == 2
            @test [r.engine for r in results] == [:ka, :ka_tiled]
            @test all(r -> r.passed && 0 <= r.bound_ratio <= 1, results)
        end
        @test HD.rounding_error_bound(Int32, 64) == 0.0
        @test HD.TILE == 16
        @test_throws ArgumentError verify_engines(cpu, Float32, 32, rng; engines = (:blas,))
        @test_throws ArgumentError evaluate_engine!(
            :cublas,
            cpu,
            zeros(2, 2),
            zeros(2, 2),
            zeros(2, 2),
            zeros(2, 2),
        )
        @test length(verify_engines(cpu, Float64, 40, rng; engines = (:ka_tiled,))) == 1
        # every launch of an engine is compared, each into an array that holds no result:
        # a kernel that writes on its first launch alone fails, in every element type
        @test HD.VERIFICATION_LAUNCHES == 3
        for T in (Float16, Float32, Float64, ComplexF32, ComplexF64, Int16, Int32, Int64)
            LAUNCHES[] = 0
            once = only(verify_engines(OnceBackend(), T, 24, rng; engines = (:ka,)))
            @test LAUNCHES[] == HD.VERIFICATION_LAUNCHES
            @test !once.passed
            @test !(once.bound_ratio <= 1)
            filled = HD.unwritten(T)
            @test filled isa T
            @test T <: Integer ? filled == typemax(T) :
                  (isnan(real(filled)) && (T <: Real || isnan(imag(filled))))
            # no entry of D holds the value the array is filled with: the sums of 2N
            # terms ±1 are even, the largest value of a signed integer type is odd
            T <: Integer && @test isodd(filled) && iseven(HD.integer_accumulation_bound(24))
        end
        @test isnan(HD.worse(0.5, NaN)) && isnan(HD.worse(NaN, 0.5))
        @test HD.worse(0.5, 2.0) == 2.0 && HD.worse(2.0, 0.5) == 2.0
        @test HD.rounding_error_bound(Float64, 72) ≈ 1.6209256159527547e-14 rtol = 1e-15
        @test HD.rounding_error_bound(Float32, 72) ≈ 8.702353867510834e-6 rtol = 1e-15
        @test HD.rounding_error_bound(Float16, 1022) == 1023.0
        @test HD.rounding_error_bound(ComplexF32, 72) ≈ 2.4445594686904952e-5 rtol = 1e-15
        @test HD.rounding_error_bound(ComplexF64, 72) ≈ 4.553268130183094e-14 rtol = 1e-15
        @test HD.rounding_error_bound(Int32, 72) == 0.0
        @test_throws ArgumentError HD.rounding_error_bound(Float16, 1023)
        # an error far above rounding level fails, a rounding-level error passes
        rng16 = HD.operand_rng(1, Float32, 16)
        A, B, C = (create_matrix(rng16, Float32, 16) for _ in 1:3)
        exact = Float64.(A) * Float64.(B) + Float64.(A) * Float64.(C)
        scale = 2 * HD.rounding_error_bound(Float32, 16) .* (abs.(A) * (abs.(B) .+ abs.(C)))
        rounded = A * B + A * C
        @test HD.bound_ratio(rounded, Float32.(exact), scale) <= 1
        corrupted = copy(rounded)
        corrupted[3, 5] += 1.0f-2 * abs(corrupted[3, 5]) + 1.0f-3
        @test HD.bound_ratio(corrupted, rounded, scale) > 1
        @test HD.bound_ratio([1, 2], [1, 3], [0.0, 0.0]) == Inf
        @test HD.bound_ratio([1, 2], [1, 2], [0.0, 0.0]) == 0.0
        @test all(in((-1, 1)), create_matrix(rng, Int8, 16))
        same = HD.operand_rng(7, Float32, 32)
        @test create_matrix(same, Float32, 32) ==
              create_matrix(HD.operand_rng(7, Float32, 32), Float32, 32)
        @test rand(HD.operand_rng(7, Float32, 32)) != rand(HD.operand_rng(7, Float32, 33))
        @test rand(HD.operand_rng(7, Float32, 32)) != rand(HD.operand_rng(7, Float64, 32))
        @test rand(HD.operand_rng(7, Float32, 32)) != rand(HD.operand_rng(8, Float32, 32))
        @test eltype(create_matrix(rng, ComplexF64, 4)) === ComplexF64
    end

    @testset "Sampling" begin
        policy = SamplingPolicy(;
            min_sampling_time_s = 1e-6,
            min_samples = 3,
            max_samples = 10,
            max_point_seconds = 10.0,
        )
        @test 3 <= length(sample_timings(() -> nothing, policy)) <= 10
        capped = SamplingPolicy(;
            min_sampling_time_s = 100.0,
            min_samples = 1,
            max_samples = 4,
            max_point_seconds = 100.0,
        )
        @test length(sample_timings(() -> nothing, capped)) == 4
        budget = SamplingPolicy(;
            min_sampling_time_s = 100.0,
            min_samples = 50,
            max_samples = 100,
            max_point_seconds = 0.02,
        )
        @test length(sample_timings(() -> sleep(0.011), budget)) <= 3
        summary = summarize_timings([1.0, 2.0, 3.0, 4.0, 100.0])
        @test summary.samples == 5
        @test summary.min_s == 1.0
        @test summary.median_s == 3.0
        @test summary.mad_s == 1.0
        single = summarize_timings([0.25])
        @test single.samples == 1
        @test isnan(single.mad_s)
        single_record = BenchmarkRecord(;
            stage = "thread_sweep",
            device_type = "CPU",
            backend = "CPU",
            engine = "blas",
            library = "OpenBLAS (ILP64)",
            device_name = "Mock",
            data_type = "Float32",
            matrix_dim = 32,
            julia_threads = 1,
            nominal_ops = nominal_ops(Float32, 32),
            summary = single,
        )
        @test isnan(single_record.dispersion_pct)
        @test isnan(single_record.mad_time_ms)
        @test summarize_timings([0.2, 0.3]).mad_s ≈ 0.05
        @test_throws ArgumentError summarize_timings(Float64[])
        @test_throws ArgumentError SamplingPolicy(;
            min_sampling_time_s = 0.0,
            min_samples = 1,
            max_samples = 1,
            max_point_seconds = 1.0,
        )
        @test_throws ArgumentError SamplingPolicy(;
            min_sampling_time_s = 1.0,
            min_samples = 5,
            max_samples = 4,
            max_point_seconds = 1.0,
        )
    end

    @testset "Configuration" begin
        config = validate_config(base_config_dict())
        @test config isa BenchmarkConfig
        @test config.problem_sizes == [32]
        @test config.preset == "config"
        @test config.engines == [:blas, :ka, :ka_tiled]
        @test config.target_types == [Float32, Int32]
        @test config.gpu_backend === :none
        @test config.sampling.max_samples == 4
        @test config.output_directory == "."
        @test !config.record_hostname

        @test_throws ArgumentError validate_config(
            altered(d -> d["benchmark"]["engines"] = ["cuda"]),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["benchmark"]["engines"] = String[]),
        )
        @test validate_config(altered(d -> d["benchmark"]["engines"] = ["ka", "KA"])).engines ==
              [:ka]
        @test_throws ArgumentError validate_config(
            altered(d -> d["hardware"]["gpu_backend"] = "all"),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["benchmark"]["problem_sizes"] = [-512]),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["benchmark"]["problem_sizes"] = Int[]),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["benchmark"]["problem_sizes"] = [512.5]),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["benchmark"]["target_types"] = ["Float128"]),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["benchmark"]["seed"] = -1),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["sampling"]["max_samples"] = 1),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["sampling"]["min_sampling_time_s"] = 0.0),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["safety"]["memory_safety_fraction"] = 1.5),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["hardware"]["run_cpu"] = "yes"),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["hardware"]["thread_sweep_ceiling"] = "all"),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["hardware"]["verification_size"] = 4),
        )
        half(size, verify) = altered(d -> begin
            d["benchmark"]["target_types"] = ["Float16", "Float32"]
            d["hardware"]["verification_size"] = size
            d["hardware"]["verify_kernels"] = verify
        end)
        # beyond the limit a result of zeros would pass the Float16 check
        limit = HD.FLOAT16_VERIFICATION_LIMIT
        @test_throws "above $limit" validate_config(half(limit + 1, true))
        @test validate_config(half(limit, true)).verification_size == limit
        @test validate_config(half(1023, false)).verification_size == 1023
        let rng = Xoshiro(1), M(X) = Float64.(abs.(X))
            A, B, C = (create_matrix(rng, Float16, limit) for _ in 1:3)
            R = evaluate_engine!(:blas, CPU(), similar(A), A, B, C)
            tolerance =
                2 * HD.rounding_error_bound(Float16, limit) .* (M(A) * (M(B) .+ M(C)))
            @test HD.bound_ratio(zeros(Float16, limit, limit), R, tolerance) > 1
        end
        @test_throws ArgumentError validate_config(
            altered(d -> d["hardware"]["run_cpu"] = false),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["benchmark"]["trials"] = 3),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["extra"] = Dict{String, Any}()),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["benchmark"]["target_types"] = ["Int8"]),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> begin
                d["benchmark"]["target_types"] = ["Int16"]
                d["benchmark"]["problem_sizes"] = [16384]
            end),
        )
        @test validate_config(
            altered(d -> begin
                d["benchmark"]["target_types"] = ["Int16"]
                d["benchmark"]["problem_sizes"] = [1024, 2048, 4096]
            end),
        ) isa BenchmarkConfig
        @test validate_config(altered(d -> begin
            d["hardware"]["run_cpu"] = false
            d["hardware"]["gpu_backend"] = "auto"
        end)).run_cpu == false

        shipped = load_config(joinpath(TOOL_DIR, "config.toml"))
        @test shipped.problem_sizes == [1024, 2048]
        @test shipped.gpu_backend === :auto
        @test shipped.output_directory == "data"
        @test_throws ArgumentError load_config(joinpath(TOOL_DIR, "missing.toml"))
    end

    @testset "Command line" begin
        @test parse_cli_args(["--quick"], TOOL_DIR).problem_sizes == [512, 1024]
        @test parse_cli_args(["--quick"], TOOL_DIR).preset == "quick"
        @test parse_cli_args(["--standard"], TOOL_DIR).preset == "standard"
        @test parse_cli_args(["--stress"], TOOL_DIR).problem_sizes == [1024, 2048, 4096]
        @test parse_cli_args(String[], TOOL_DIR).preset == "config"
        custom = parse_cli_args(
            [
                "--sizes",
                "256, 512",
                "--max-samples",
                "7",
                "--min-samples",
                "2",
                "--min-time",
                "0.25",
                "--max-point-seconds",
                "5",
                "--seed",
                "3",
            ],
            TOOL_DIR,
        )
        @test custom.problem_sizes == [256, 512]
        @test custom.preset == "custom"
        @test custom.sampling.max_samples == 7
        @test custom.sampling.min_samples == 2
        @test custom.sampling.min_sampling_time_s == 0.25
        @test custom.sampling.max_point_seconds == 5.0
        @test custom.seed == 3
        @test parse_cli_args(["--ka-only"], TOOL_DIR).engines == [:ka, :ka_tiled]
        @test parse_cli_args(["--blas-only"], TOOL_DIR).engines == [:blas]
        @test parse_cli_args(["--engines", "blas, ka_tiled"], TOOL_DIR).engines ==
              [:blas, :ka_tiled]
        @test_throws ArgumentError parse_cli_args(["--engines", "cublas"], TOOL_DIR)
        @test parse_cli_args(["--gpu-backend", "oneapi"], TOOL_DIR).gpu_backend === :oneapi
        cpu_only = parse_cli_args(["--cpu-only"], TOOL_DIR)
        @test cpu_only.run_cpu && cpu_only.gpu_backend === :none
        gpu_only = parse_cli_args(["--gpu-only"], TOOL_DIR)
        @test !gpu_only.run_cpu && gpu_only.gpu_backend === :auto
        @test parse_cli_args(["--types", "Float32,Int32"], TOOL_DIR).target_types ==
              [Float32, Int32]
        @test parse_cli_args(["--threads-ceiling", "logical"], TOOL_DIR).thread_sweep_ceiling ===
              :logical
        @test !parse_cli_args(["--no-verify"], TOOL_DIR).verify_kernels
        flags = parse_cli_args(
            [
                "--no-csv",
                "--no-metadata",
                "--no-log",
                "--no-hostname",
                "--out-dir",
                "/tmp/x",
            ],
            TOOL_DIR,
        )
        @test !flags.export_csv && !flags.export_metadata && !flags.log_to_file
        @test !flags.record_hostname && flags.output_directory == "/tmp/x"
        @test_throws ArgumentError parse_cli_args(["--unknown-flag"], TOOL_DIR)
        @test_throws ArgumentError parse_cli_args(["--sizes"], TOOL_DIR)
        @test_throws ArgumentError parse_cli_args(["--sizes", "abc"], TOOL_DIR)
        @test_throws ArgumentError HD.option_value(Int, "--seed", "abc")
        @test_throws "--seed" HD.option_value(Int, "--seed", "abc")
        @test_throws ArgumentError parse_cli_args(["--sizes", "1024,"], TOOL_DIR)
        @test_throws "--sizes" parse_cli_args(["--sizes", "1024,"], TOOL_DIR)
        @test_throws ArgumentError parse_cli_args(["--sizes", "1024,1024"], TOOL_DIR)
        @test_throws ArgumentError parse_cli_args(["--cpu-only", "--gpu-only"], TOOL_DIR)
        @test_throws ArgumentError parse_cli_args(
            ["--config", joinpath(TOOL_DIR, "missing.toml")],
            TOOL_DIR,
        )
        mktempdir() do dir
            path = joinpath(dir, "alternative.toml")
            write(
                path,
                "[benchmark]\nproblem_sizes = [128]\n[hardware]\ngpu_backend = \"none\"\n",
            )
            alternative = parse_cli_args(["--config", path], TOOL_DIR)
            @test alternative.problem_sizes == [128]
            @test alternative.gpu_backend === :none
            @test alternative.output_directory == "data"
            @test parse_cli_args(["--config", path, "--quick"], TOOL_DIR).problem_sizes ==
                  [512, 1024]
            write(path, "benchmark = 3\n")
            @test_throws ArgumentError parse_cli_args(["--config", path], TOOL_DIR)
            @test_throws ArgumentError parse_cli_args(
                ["--config", path, "--quick"],
                TOOL_DIR,
            )
            write(path, "[benchmark\nseed = 1\n")
            @test_throws ArgumentError parse_cli_args(["--config", path], TOOL_DIR)
            @test_throws path parse_cli_args(["--config", path], TOOL_DIR)
            @test_throws path load_config(path)
            @test_throws ArgumentError parse_cli_args(String[], dir)
        end
        @test occursin("--gpu-backend", usage_text())
        result, text = capture_stdout(() -> configure(["--help"], TOOL_DIR))
        @test result === nothing
        @test occursin("Usage", text)
        @test configure(["--cpu-only", "--sizes", "16"], TOOL_DIR).problem_sizes == [16]
    end

    @testset "Entry point in an environment that holds the package" begin
        # An environment whose [deps] lists HardwareDiagnostics runs the tool: the entry
        # point does not activate its own, and the copy held there has to be the one
        # beside the entry point, which is asked before anything is loaded.
        tool = pkgdir(HardwareDiagnostics)
        entry = joinpath(tool, "hardware-diagnostics.jl")
        dispatcher = joinpath(dirname(tool), "run.jl")
        uuid = TOML.parsefile(joinpath(tool, "Project.toml"))["uuid"]
        julia = `$(Base.julia_cmd()) --startup-file=no`
        # the children see the load path of a session started by hand, without the default
        # environment of the user, which may hold a copy of the package of its own
        function outcome(command; offline = false, load_path = "@:@stdlib")
            out, err = IOBuffer(), IOBuffer()
            process = withenv(
                "JULIA_LOAD_PATH" => load_path,
                "JULIA_PROJECT" => nothing,
                "JULIA_PKG_OFFLINE" => offline ? "true" : nothing,
            ) do
                return run(pipeline(ignorestatus(command); stdout = out, stderr = err))
            end
            return process.exitcode, String(take!(out)), String(take!(err))
        end
        one_line(text) = count(==('\n'), text) == 1 && endswith(text, '\n')
        mktempdir() do dir
            # this copy, developed into an environment of its own: the route of the
            # README. The versions installed for this suite serve it, so nothing is fetched
            held = joinpath(dir, "held")
            develop = "using Pkg; Pkg.develop(path = $(repr(tool)); io = devnull)"
            @test first(outcome(`$julia --project=$held -e $develop`; offline = true)) == 0
            for command in (
                `$julia --project=$held $entry --help`,
                `$julia $dispatcher --threads 2 --project $held hardware-diagnostics --help`,
                `$julia $dispatcher --project $held --threads 2 hardware-diagnostics --help`,
                `$julia $dispatcher --project=$held hardware-diagnostics --help`,
            )
                status, help, said = outcome(command)
                @test status == 0
                @test occursin("--gpu-backend", help)
                @test !occursin("another copy", said)
            end
            # a directory relative to where the dispatcher is called
            status, help, _ = outcome(
                Cmd(`$julia $dispatcher --project held hardware-diagnostics --help`; dir),
            )
            @test status == 0
            @test occursin("--gpu-backend", help)

            # a stand-in of the same name and uuid: another copy, refused without being
            # loaded, so that its source, which throws, never runs
            stub = joinpath(dir, "HardwareDiagnostics")
            mkpath(joinpath(stub, "src"))
            write(
                joinpath(stub, "Project.toml"),
                "name = \"HardwareDiagnostics\"\nuuid = \"$uuid\"\nversion = \"0.0.1\"\n",
            )
            write(
                joinpath(stub, "src", "HardwareDiagnostics.jl"),
                "module HardwareDiagnostics\nerror(\"the other copy was loaded\")\nend\n",
            )
            holding = joinpath(dir, "holding")
            develop = "using Pkg; Pkg.develop(path = $(repr(stub)); io = devnull)"
            @test first(outcome(`$julia --project=$holding -e $develop`; offline = true)) ==
                  0
            for command in (
                `$julia --project=$holding $entry --help`,
                `$julia $dispatcher --project $holding hardware-diagnostics --help`,
            )
                status, _, said = outcome(command)
                @test status == 2
                @test occursin("holds another copy of HardwareDiagnostics, at $stub", said)
                @test !occursin("the other copy was loaded", said)
                @test one_line(said)
            end
            # listed, and no copy behind it: a project file without a manifest
            listed = joinpath(dir, "listed")
            mkpath(listed)
            write(
                joinpath(listed, "Project.toml"),
                "[deps]\nHardwareDiagnostics = \"$uuid\"\n",
            )
            status, _, said = outcome(`$julia --project=$listed $entry --help`)
            @test status == 2
            @test occursin("lists HardwareDiagnostics and holds no copy of it", said)
            @test one_line(said)
            # a copy that an environment further along the load path holds, this one
            # even, is not the project's own: the run would take its versions from there
            status, _, said = outcome(
                `$julia --project=$listed $entry --help`;
                load_path = "@:$held:@stdlib",
            )
            @test status == 2
            @test occursin("lists HardwareDiagnostics and holds no copy of it", said)

            # an environment that does not hold the package: the entry point activates the
            # tool's own, and the dispatcher, asked to hand such an environment on, stops
            bare = joinpath(dir, "bare")
            mkpath(bare)
            write(joinpath(bare, "Project.toml"), "")
            status, help, _ = outcome(`$julia --project=$bare $entry --help`)
            @test status == 0
            @test occursin("--gpu-backend", help)
            for environment in
                (bare, joinpath(dir, "absent"), "@no-such-environment-of-the-suite")
                status, printed, said = outcome(
                    `$julia $dispatcher --project $environment hardware-diagnostics --help`,
                )
                @test status == 1
                @test isempty(printed)
                @test occursin("does not hold hardware-diagnostics", said)
                @test one_line(said)
            end
            # and through the dispatcher without --project, as before
            status, help, _ = outcome(`$julia $dispatcher hardware-diagnostics --help`)
            @test status == 0
            @test occursin("--gpu-backend", help)

            # what the dispatcher refuses in its own options, one line each
            for (arguments, message) in (
                (["--project"], "--project requires an environment"),
                (["--project="], "--project requires an environment"),
                (
                    ["--project", "--threads", "8", "hardware-diagnostics"],
                    "--project requires an environment",
                ),
                (
                    ["--project", held, "--project", holding, "hardware-diagnostics"],
                    "--project is given twice",
                ),
                (["--threads"], "--threads requires a thread count"),
                (
                    ["--threads", "--project", held, "sysinfo"],
                    "--threads requires a thread count",
                ),
                (
                    ["--project", held, "convergence", "--help"],
                    "--project does not apply to convergence",
                ),
            )
                status, printed, said = outcome(`$julia $dispatcher $arguments`)
                @test status == 1
                @test isempty(printed)
                @test occursin(message, said)
                @test one_line(said)
            end
        end
    end

    @testset "Host" begin
        physical, source = physical_core_count()
        @test 1 <= physical <= Sys.CPU_THREADS
        @test !isempty(source)
        if Sys.islinux()
            # synthetic sysfs trees: one directory per logical CPU listing its core
            function cpu_tree(dir, siblings; file = "core_cpus_list")
                for (cpu, list) in enumerate(siblings)
                    topology = joinpath(dir, "cpu$(cpu - 1)", "topology")
                    mkpath(topology)
                    write(joinpath(topology, file), list * "\n")
                end
                mkpath(joinpath(dir, "cpufreq"))
                mkpath(joinpath(dir, "cpu$(length(siblings))"))  # offline: no topology
                return dir
            end
            smt = ["0,4", "1,5", "2,6", "3,7", "0,4", "1,5", "2,6", "3,7"]
            @test physical_core_count(cpu_tree(mktempdir(), smt)) ==
                  (4, "sysfs CPU topology")
            arm = string.(0:5)
            @test first(
                physical_core_count(
                    cpu_tree(mktempdir(), arm; file = "thread_siblings_list"),
                ),
            ) == 6
            @test physical_core_count(mktempdir()) ==
                  (Sys.CPU_THREADS, "logical thread count; physical topology unavailable")
            @test source == "sysfs CPU topology"
        end
        @test thread_sweep(16, 22, :physical) == [1, 2, 4, 8, 16]
        @test thread_sweep(16, 22, :logical) == [1, 2, 4, 8, 16, 22]
        @test thread_sweep(6, 12, :physical) == [1, 2, 4, 6]
        @test thread_sweep(6, 12, :logical) == [1, 2, 4, 6, 8, 12]
        @test thread_sweep(1, 1, :physical) == [1]
        @test thread_sweep(8, 8, :logical) == [1, 2, 4, 8]
        @test_throws ArgumentError thread_sweep(4, 8, :all)
        @test_throws ArgumentError thread_sweep(0, 8, :physical)
        host = host_info(; record_hostname = false)
        @test host.hostname == ""
        @test host_info().hostname == gethostname()
        @test host.physical_cores == physical
        @test host.logical_threads == Sys.CPU_THREADS
        @test host.julia_threads == Threads.nthreads()
        @test host.total_memory_bytes > 0
        @test host.kernel_abstractions_version == string(pkgversion(KernelAbstractions))
        # the record holds the thread count the CPU backend of KernelAbstractions reports,
        # which is at most the size of Julia's default pool; 0 when it is not asked
        reported = KernelAbstractions.KernelInterface.multiprocessor_count(CPU())
        @test HD.kernel_thread_count() == reported
        @test host.kernel_threads == reported
        @test 1 <= host.kernel_threads <= Threads.nthreads(:default)
        unasked = host_info(; record_hostname = false, kernels = false)
        @test unasked.kernel_threads == 0
        @test occursin("not asked", sprint(HD.print_host_report, unasked))
        # The backend reads its settings once, when it starts, so each is a process of its
        # own, with a pool of two threads. JULIA_KA_CPU_THREADS lowers the count and
        # cannot raise it above the pool (KernelAbstractions.jl#906, the API page of the
        # documentation); a value outside 1 and above is refused by the backend, which
        # the tool reports as an ArgumentError.
        asked(value) =
            let script = "using HardwareDiagnostics; print(HardwareDiagnostics.kernel_thread_count())",
                command = `$(Base.julia_cmd()) --startup-file=no --threads=2 --project=$(Base.active_project()) -e $script`,
                out = IOBuffer(),
                err = IOBuffer()

                process = run(
                    pipeline(
                        ignorestatus(addenv(command, "JULIA_KA_CPU_THREADS" => value));
                        stdout = out,
                        stderr = err,
                    ),
                )
                (process.exitcode, String(take!(out)), String(take!(err)))
            end
        status, count, _ = asked("1")
        @test status == 0 && count == "1"
        status, count, _ = asked("16")
        @test status == 0 && 1 <= parse(Int, count) <= 2
        status, _, said = asked("0")
        @test status != 0
        @test occursin(
            "ArgumentError: the CPU backend of KernelAbstractions does not start",
            said,
        )
        report = sprint(HD.print_host_report, host)
        @test occursin("Kernel threads (CPU)  : at most $reported", report)
        @test occursin("Physical cores", report)
        @test occursin("BLAS", report)
        @test !occursin("Hostname", report)
        @test occursin("Hostname", sprint(HD.print_host_report, host_info()))
    end

    @testset "Backends" begin
        @test discover_accelerators(:none) == AcceleratorDevice[]
        @test discover_accelerators(:auto) isa Vector{AcceleratorDevice}
        if Base.get_extension(HD, :HardwareDiagnosticsCUDAExt) === nothing
            @test (@test_logs (:warn, r"extension is not loaded") discover_accelerators(
                :cuda,
            )) == AcceleratorDevice[]
        end
        @test_throws ArgumentError discover_accelerators(:all)
        @test load_accelerator_packages(:none) == Symbol[]
        @test_throws ArgumentError load_accelerator_packages(:all)
        # the versions a GPU package is supported at repeat [compat] of Project.toml
        compat =
            TOML.parsefile(joinpath(pkgdir(HardwareDiagnostics), "Project.toml"))["compat"]
        @test sort!(collect(keys(HD.ACCELERATOR_VERSIONS))) ==
              sort!(collect(keys(HD.ACCELERATOR_PACKAGES)))
        # a version is admitted exactly when [compat] holds it, pre-releases included:
        # one of the series after the last belongs to that series, one of the first
        # version to the first
        admitted(name, version) =
            try
                HD.check_accelerator_version(name, version, "/depot") === nothing
            catch err
                err isa ArgumentError || rethrow()
                false
            end
        for (name, package) in HD.ACCELERATOR_PACKAGES
            spec = Pkg.Types.semver_spec(compat[String(package)])
            low, high = HD.ACCELERATOR_VERSIONS[name]
            versions = [VersionNumber(a, b, c) for a in 0:8 for b in 0:15 for c in (0, 7)]
            @test all(v -> (low <= v < high) == (v in spec), versions)
            early = [
                VersionNumber(v.major, v.minor, v.patch, tag) for v in versions for
                tag in (("rc", 1), ("DEV",))
            ]
            @test all(v -> admitted(name, v) == (v in spec), vcat(versions, early))
        end
        @test !admitted(:cuda, v"7.0.0-rc.1") && !admitted(:oneapi, v"3.0.0-DEV")
        # KernelAbstractions itself: Julia loads what the manifest names, whatever
        # [compat] says, so the session is checked against the same interval
        spec = Pkg.Types.semver_spec(compat["KernelAbstractions"])
        low, high = HD.KERNEL_ABSTRACTIONS_VERSIONS
        for version in [VersionNumber(0, b, c) for b in 8:12 for c in 0:12]
            runs = try
                HD.check_kernel_abstractions_version(version) === nothing
            catch err
                err isa ArgumentError || rethrow()
                false
            end
            @test runs == (version in spec) == (low <= version < high)
        end
        @test HD.check_kernel_abstractions_version() === nothing
        @test HD.check_kernel_abstractions_version(nothing) === nothing
        @test_throws "KernelAbstractions 0.9.48 is loaded, outside the versions" HD.check_kernel_abstractions_version(
            v"0.9.48",
        )
        @test admitted(:cuda, v"6.5.0-rc.1")
        # the series built on KernelAbstractions 0.10 begin at CUDA 6.5, AMDGPU 2.9,
        # Metal 1.12 and oneAPI 2.10 (General registry, 2026-12-07); the last releases
        # before them are refused
        for (name, first_on, last_before) in (
            (:cuda, v"6.5.0", v"6.4.2"),
            (:amdgpu, v"2.9.0", v"2.8.9"),
            (:metal, v"1.12.0", v"1.11.9"),
            (:oneapi, v"2.10.0", v"2.9.3"),
        )
            @test admitted(name, first_on)
            @test !admitted(name, last_before)
        end
        # a GPU package found anywhere on the load path is refused outside them
        @test HD.check_accelerator_version(:oneapi, v"2.11.0", "/depot/oneAPI") === nothing
        @test HD.check_accelerator_version(:cuda, nothing, "/depot/CUDA") === nothing
        @test_throws "oneAPI 2.9.3, found at /depot/oneAPI, lies outside the versions" HD.check_accelerator_version(
            :oneapi,
            v"2.9.3",
            "/depot/oneAPI",
        )
        @test_throws "KernelAbstractions 0.10" HD.check_accelerator_version(
            :oneapi,
            v"2.9.3",
            "/depot/oneAPI",
        )
        @test_throws ArgumentError HD.check_accelerator_version(:oneapi, v"3.0.0", "/depot")
        # the message names the place with the home directory written as ~
        @test_throws "oneAPI 2.9.3, found at $(joinpath("~", "depot", "oneAPI")), lies" HD.check_accelerator_version(
            :oneapi,
            v"2.9.3",
            joinpath(homedir(), "depot", "oneAPI"),
        )
        @test_throws ArgumentError HD.check_accelerator_version(:cuda, v"7.0.0", "/depot")
        @test_throws ArgumentError HD.check_accelerator_version(:metal, v"2.0.0", "/depot")
        @test_throws ArgumentError HD.check_accelerator_version(:amdgpu, v"3.0.0", "/depot")
        if Base.find_package("CUDA") === nothing && !Sys.isapple()
            @test (@test_logs (:warn, r"not found on the load path") load_accelerator_packages(
                :cuda,
            )) == Symbol[]
        end
        # the version of a package is read from its project file before it is loaded
        mktempdir() do depot
            source = mkpath(joinpath(depot, "Stub", "src"))
            entry = joinpath(source, "Stub.jl")
            write(entry, "module Stub end\n")
            @test HD.project_version(entry, "Stub") === nothing
            project = joinpath(depot, "Stub", "Project.toml")
            write(project, "name = \"Stub\"\nversion = \"2.10.0\"\n")
            @test HD.project_version(entry, "Stub") == v"2.10.0"
            # the project of something else, as beside a single source file
            @test HD.project_version(entry, "Other") === nothing
            write(project, "name = \"Stub\"\n")
            @test HD.project_version(entry, "Stub") === nothing
            write(project, "name = \"Stub\"\nversion = \"two\"\n")
            @test HD.project_version(entry, "Stub") === nothing
            write(project, "name = \"Stub\nversion = ")
            @test HD.project_version(entry, "Stub") === nothing
            # JuliaProject.toml comes first, as for Julia itself
            write(project, "name = \"Stub\"\nversion = \"7.0.0\"\n")
            write(
                joinpath(depot, "Stub", "JuliaProject.toml"),
                "name = \"Stub\"\nversion = \"6.4.0\"\n",
            )
            @test HD.project_version(entry, "Stub") == v"6.4.0"
        end
        # a package outside its versions is refused before it is loaded: this one would
        # fail on loading and say nothing of its version
        name = Sys.isapple() ? :metal : :cuda
        package = String(HD.ACCELERATOR_PACKAGES[name])
        if Base.find_package(package) === nothing
            mktempdir() do depot
                high = last(HD.ACCELERATOR_VERSIONS[name])
                beyond = "$(high.major).$(high.minor).0"
                source = mkpath(joinpath(depot, package, "src"))
                write(
                    joinpath(depot, package, "Project.toml"),
                    "name = \"$package\"\nuuid = \"0f0f0f0f-0000-4000-8000-00000000c0de\"\nversion = \"$beyond\"\n",
                )
                write(
                    joinpath(source, "$package.jl"),
                    "module $package\nerror(\"loaded before its version was read\")\nend\n",
                )
                push!(LOAD_PATH, depot)
                try
                    @test_throws "$package $beyond, found at" load_accelerator_packages(
                        name,
                    )
                    @test_throws ArgumentError load_accelerator_packages(name)
                finally
                    filter!(!=(depot), LOAD_PATH)
                end
            end
            # a package the session holds already is judged by the version it was
            # loaded at: a stub of the first admitted version is loaded, and a copy of
            # a series beyond, put ahead of it on the load path, changes nothing
            mktempdir() do depot
                low, high = HD.ACCELERATOR_VERSIONS[name]
                stub(directory, version, body) = begin
                    source = mkpath(joinpath(directory, package, "src"))
                    write(
                        joinpath(directory, package, "Project.toml"),
                        "name = \"$package\"\nuuid = \"0f0f0f0f-0000-4000-8000-00000000c0de\"\nversion = \"$version\"\n",
                    )
                    write(joinpath(source, "$package.jl"), "module $package\n$body\nend\n")
                    directory
                end
                admitted =
                    stub(joinpath(depot, "admitted"), "$(low.major).$(low.minor).0", "")
                ahead = stub(
                    joinpath(depot, "ahead"),
                    "$(high.major).$(high.minor).0",
                    "error(\"loaded a second time\")",
                )
                push!(LOAD_PATH, admitted)
                try
                    # the active project does not list the package: it loads, and the
                    # warning says that it was not resolved together with the tool
                    @test !HD.listed_in_active_project(package)
                    stacked = r"further along the load path"
                    @test (@test_logs (:warn, stacked) load_accelerator_packages(name)) ==
                          [name]
                    pushfirst!(LOAD_PATH, ahead)
                    @test (@test_logs (:warn, stacked) load_accelerator_packages(name)) ==
                          [name]
                finally
                    filter!(path -> path != admitted && path != ahead, LOAD_PATH)
                end
            end
        end
        @test HD.listed_in_active_project("HardwareDiagnostics")
        @test !HD.listed_in_active_project("NoSuchPackage")
        @test HD.backend_label(CPU()) == "CPU"
        @test occursin("(", HD.blas_library_label())
        @test HD.library_label(:ka, CPU(), Float32) == "KernelAbstractions naive"
        @test HD.library_label(:ka_tiled, CPU(), Float32) == "KernelAbstractions tiled"
        @test HD.library_label(:blas, CPU(), Float32) == HD.vendor_blas_label(CPU())
        @test HD.library_label(:blas, CPU(), Int32) == "LinearAlgebra generic"
        @test HD.library_label(:blas, CPU(), Float16) == "LinearAlgebra generic"
        # vendor coverage is a backend property; the host follows the BLAS type set
        @test HD.vendor_blas_types(CPU()) == HD.BLAS_ELEMENT_TYPES
        @test Float16 ∉ HD.vendor_blas_types(CPU())
        @test HD.blas_vendor("libopenblas64_.so") == "OpenBLAS"
        @test HD.blas_vendor("libmkl_rt.so") == "MKL"
        @test HD.blas_vendor("libcustom.so") == "libcustom.so"
        x = rand(Float32, 4, 4)
        @test HD.to_device(x, CPU()) === x
        @test HD.to_device(view(x, 1:2, 1:2), CPU()) isa Matrix{Float32}
        @test HD.device_fingerprint(CPU()) == ""
        @test HD.reclaim_device_memory!(CPU()) === nothing
        @test HD.release_device_array!(x) === nothing
        tracked = AbstractArray[]
        @test HD.track!(tracked, x) === x && only(tracked) === x
        @test HD.applies_to_os(:metal) == Sys.isapple()
    end

    @testset "Benchmark plan on the host and on mock devices (N = 32)" begin
        config = validate_config(base_config_dict())
        host = host_info(; record_hostname = false)
        rng = Xoshiro(config.seed)
        counts = thread_sweep(host.physical_cores, host.logical_threads, :physical)
        reference = unique([1, last(counts)])
        n_type_points = 2 * (length(reference) + 2)
        n_device_points =
            length(config.problem_sizes) *
            length(config.target_types) *
            length(config.engines)
        mock_device(total_memory_bytes, max_alloc_bytes) = AcceleratorDevice(
            :mock,
            "Host-backed mock",
            "CPU",
            "none",
            0,
            0,
            0,
            total_memory_bytes,
            max_alloc_bytes,
            CPU(),
            Dict{String, String}(),
        )
        limited = mock_device(0, 1024)
        ample = mock_device(2^40, 2^40)
        @test 1024 < HD.matrix_bytes(32, Float32)

        plan = benchmark_plan(config, host, [limited, ample])
        @test [p.stage for p in plan] == vcat(
            fill(:thread_sweep, length(counts)),
            fill(:element_types, n_type_points),
            fill(:accelerator, 2 * n_device_points),
        )
        @test length(benchmark_plan(config, host, AcceleratorDevice[])) ==
              length(counts) + n_type_points
        gpu_only = validate_config(altered(d -> begin
            d["hardware"]["run_cpu"] = false
            d["hardware"]["gpu_backend"] = "auto"
        end))
        @test isempty(benchmark_plan(gpu_only, host, AcceleratorDevice[]))

        reporter = Reporter(IO[devnull]; total = length(plan), console = devnull)
        seen = BenchmarkRecord[]
        records = run_benchmark_plan(
            plan,
            config,
            host,
            reporter;
            on_record = r -> push!(seen, r),
        )
        @test seen == records
        @test [r.stage for r in records] == [string(p.stage) for p in plan]
        @test reporter.progress.current == length(plan)
        @test BLAS.get_num_threads() == host.blas_threads

        sweep = filter(r -> r.stage == "thread_sweep", records)
        @test length(sweep) == length(counts)
        @test all(r -> r.status == "ok", sweep)
        @test all(
            r -> r.engine == "blas" && r.data_type == "Float32" && r.matrix_dim == 32,
            sweep,
        )
        @test sweep[1].blas_threads == 1
        @test sweep[1].speedup_vs_1t ≈ 1.0
        @test sweep[1].parallel_efficiency_pct ≈ 100.0
        @test all(r -> isnan(r.speedup_vs_cpu_1t) && isnan(r.speedup_vs_cpu_maxt), sweep)
        @test all(r -> r.throughput_gops > 0 && r.samples >= 2, sweep)
        @test all(r -> !r.exceeds_physical_cores, sweep)

        multitype = filter(r -> r.stage == "element_types", records)
        @test length(multitype) == n_type_points
        ka = filter(r -> r.engine in ("ka", "ka_tiled"), multitype)
        @test length(ka) == 4
        @test all(r -> r.blas_threads == 0 && r.julia_threads == Threads.nthreads(), ka)
        @test all(r -> startswith(r.library, "KernelAbstractions"), ka)
        @test count(r -> r.library == "KernelAbstractions tiled", ka) == 2
        @test any(
            r -> r.library == "LinearAlgebra generic" && r.data_type == "Int32",
            multitype,
        )
        @test all(
            r -> isnan(r.speedup_vs_1t) && isnan(r.parallel_efficiency_pct),
            multitype,
        )
        @test HD.reference_time_ms(records, :element_types, Float32, 32, 1) > 0
        @test isnan(HD.reference_time_ms(records, :element_types, Float64, 32, 1))
        # both CPU stages measure Float32 through the library at one thread; the stage
        # column keeps the two rows apart
        @test count(
            r -> r.engine == "blas" && r.data_type == "Float32" && r.blas_threads == 1,
            records,
        ) == 2

        devices = filter(r -> r.stage == "accelerator", records)
        limited_records = devices[1:n_device_points]
        ample_records = devices[(n_device_points + 1):end]
        @test all(
            r ->
                startswith(r.status, "skipped") &&
                occursin("maximum device allocation", r.status) &&
                r.samples == 0,
            limited_records,
        )
        @test all(r -> r.status == "ok" && r.device_type == "GPU", ample_records)
        @test all(
            r ->
                isfinite(r.speedup_vs_cpu_1t) &&
                r.speedup_vs_cpu_1t > 0 &&
                isfinite(r.speedup_vs_cpu_maxt) &&
                r.speedup_vs_cpu_maxt > 0,
            ample_records,
        )

        tight = validate_config(altered(d -> d["safety"]["memory_safety_fraction"] = 1e-12))
        tight_plan = benchmark_plan(tight, host, AcceleratorDevice[])
        tight_reporter =
            Reporter(IO[devnull]; total = length(tight_plan), console = devnull)
        tight_records = run_benchmark_plan(tight_plan, tight, host, tight_reporter)
        skipped = filter(r -> r.stage == "thread_sweep", tight_records)
        @test [r.blas_threads for r in skipped] == counts
        @test all(
            r -> startswith(r.status, "skipped") && r.samples == 0 && isnan(r.min_time_ms),
            skipped,
        )
        skipped_types = filter(r -> r.stage == "element_types", tight_records)
        @test length(skipped_types) == n_type_points
        @test all(r -> startswith(r.status, "skipped"), skipped_types)
        @test [r.blas_threads for r in skipped_types if r.engine == "blas"] == vcat(reference, reference)
        @test all(r -> r.blas_threads == 0, filter(r -> r.engine != "blas", skipped_types))
        @test tight_reporter.progress.current == tight_reporter.progress.total

        # every series is extrapolated from its own previous size: with a negligible cap
        # each first size runs once and each second size is predicted out
        capped = validate_config(altered(d -> begin
            d["benchmark"]["problem_sizes"] = [16, 32]
            d["sampling"]["max_point_seconds"] = 1e-9
        end))
        capped_plan = benchmark_plan(capped, host, [ample])
        capped_records = run_benchmark_plan(
            capped_plan,
            capped,
            host,
            Reporter(IO[devnull]; total = length(capped_plan), console = devnull),
        )
        @test all(
            r -> r.status == "ok" && r.samples == 1,
            filter(r -> r.matrix_dim == 16, capped_records),
        )
        @test all(
            r -> occursin("predicted", r.status),
            filter(r -> r.matrix_dim == 32, capped_records),
        )

        @test HD.prediction_reason((32, 2.0), 64, 10.0) !== nothing
        @test HD.prediction_reason((32, 1.0), 64, 10.0) === nothing
        @test HD.prediction_reason(nothing, 64, 10.0) === nothing
        @test HD.memory_reason(32, Float32, 1.0) !== nothing
        @test HD.memory_reason(32, Float32, Inf) === nothing
        summary, status = HD.try_measure(:ka, CPU(), Float32, 16, rng, config.sampling)
        @test summary isa TimingSummary && status == "ok"
        @test_throws ArgumentError HD.measure_point(
            :none,
            CPU(),
            Float32,
            16,
            rng,
            config.sampling,
        )

        # a warm-up above max_point_seconds is the only evaluation of the point
        slow = SamplingPolicy(;
            min_sampling_time_s = 1e-3,
            min_samples = 2,
            max_samples = 4,
            max_point_seconds = 0.05,
        )
        warm = HD.warm_up_and_sample(() -> sleep(0.1), slow)
        @test warm.samples == 1 && warm.min_s > 0.05 && isnan(warm.mad_s)
        tiny = SamplingPolicy(;
            min_sampling_time_s = 1e-3,
            min_samples = 2,
            max_samples = 4,
            max_point_seconds = 1e-9,
        )
        @test HD.measure_point(:blas, CPU(), Float32, 32, rng, tiny).samples == 1

        # discovery dispatches on the backend name; the test environment never loads
        # Metal, so its probe method stands in for an extension
        STAND_IN_DEVICE[] = ample
        try
            discovered = discover_accelerators(:auto)
            @test count(d -> d.name === :mock, discovered) == 1
            @test only(discover_accelerators(:metal)).name === :mock
            @test isempty(discover_accelerators(:none))
        finally
            STAND_IN_DEVICE[] = nothing
        end
        @test HD.probe_accelerator(Val(:metal)) === nothing
    end

    @testset "Export" begin
        config = validate_config(base_config_dict())
        host = host_info(; record_hostname = false)
        measured = BenchmarkRecord(;
            stage = "thread_sweep",
            device_type = "CPU",
            backend = "CPU",
            engine = "blas",
            library = "OpenBLAS (ILP64)",
            device_name = "Mock, CPU",
            data_type = "Float32",
            matrix_dim = 64,
            julia_threads = 4,
            blas_threads = 2,
            nominal_ops = nominal_ops(Float32, 64),
            summary = summarize_timings([0.002, 0.003, 0.0025]),
            speedup_vs_1t = 1.5,
            parallel_efficiency_pct = 75.0,
        )
        skipped = BenchmarkRecord(;
            stage = "element_types",
            device_type = "CPU",
            backend = "CPU",
            engine = "ka",
            library = "KernelAbstractions",
            device_name = "Mock",
            data_type = "Int32",
            matrix_dim = 64,
            julia_threads = 4,
            nominal_ops = nominal_ops(Int32, 64),
            status = "skipped: test",
        )
        @test measured.throughput_gops ≈ nominal_ops(Float32, 64) / 0.002 / 1e9
        @test measured.dispersion_pct ≈ 100 * 0.0005 / 0.0025
        @test isnan(skipped.min_time_ms) && skipped.samples == 0
        mktempdir() do dir
            path = joinpath(dir, "records.csv")
            export_records_to_csv([measured, skipped], path)
            lines = readlines(path)
            @test length(lines) == 3
            @test lines[1] == join(string.(fieldnames(BenchmarkRecord)), ",")
            @test occursin("\"Mock, CPU\"", lines[2])
            @test occursin(",,", lines[3])
            @test !occursin("NaN", lines[3])
            @test count(==(','), lines[3]) == length(fieldnames(BenchmarkRecord)) - 1
            @test HD.csv_row(measured) == lines[2]

            streamed = joinpath(dir, "streamed.csv")
            writer = HD.DatasetWriter(streamed)
            @test readlines(streamed) == [lines[1]]
            HD.write_record!(writer, measured)
            @test HD.write_record!(writer, skipped) === nothing
            close(writer)
            @test read(streamed, String) == read(path, String)

            metadata = joinpath(dir, "metadata.toml")
            export_metadata_to_toml(
                config,
                host,
                AcceleratorDevice[],
                metadata;
                loaded_backends = Symbol[],
                toolbox_commit = "abc1234",
            )
            text = read(metadata, String)
            @test !occursin("0x", text)
            parsed = TOML.parsefile(metadata)
            @test parsed["provenance"]["toolbox_commit"] == "abc1234"
            @test parsed["provenance"]["hostname"] == ""
            @test parsed["provenance"]["total_memory_bytes"] == host.total_memory_bytes
            @test parsed["provenance"]["physical_cores"] == host.physical_cores
            @test parsed["provenance"]["julia_threads"] == Threads.nthreads()
            @test parsed["configuration"]["sampling"]["max_samples"] == 4
            @test parsed["configuration"]["gpu_backend"] == "none"
            @test parsed["configuration"]["target_types"] == ["Float32", "Int32"]
            @test parsed["accelerators"] == []
            # package version and manifest; no verification table before it has run
            @test parsed["provenance"]["package_version"] ==
                  string(pkgversion(HardwareDiagnostics))
            @test parsed["provenance"]["manifest"] == "unavailable"
            @test parsed["provenance"]["manifest_sha256"] == "unavailable"
            @test !haskey(parsed, "verification")
            # the report of the Julia build, and every package of the session with its
            # version, whatever environment it was loaded from
            @test occursin("Julia Version $VERSION", parsed["provenance"]["versioninfo"])
            # the configuration withholds the host name: the report of Julia then ends
            # before its list of environment variables, whose values can be paths
            @test !config.record_hostname
            @test !occursin("Environment:", parsed["provenance"]["versioninfo"])
            full, short = withenv("JULIA_HD_SUITE_PATH" => "/home/someone/depot") do
                (
                    HD.versioninfo_report(; environment = true),
                    HD.versioninfo_report(; environment = false),
                )
            end
            @test occursin("JULIA_HD_SUITE_PATH = /home/someone/depot", full)
            # the report of a GPU package: its blocks of environment and preferences
            # go, the rest stays, and the home directory is written as ~
            report = """
                CUDA runtime 12.6, artifact installation
                Toolchain:
                - Julia: 1.13.4

                Environment:
                - JULIA_CUDA_MEMORY_POOL: none
                - CUDA_HOME: /opt/site/cuda

                Preferences:
                - CUDA_Runtime_jll.local: true

                1 device:
                  0: A device (cache in $(homedir())/.cache/kernels)"""
            @test HD.without_environment(report) == """
                CUDA runtime 12.6, artifact installation
                Toolchain:
                - Julia: 1.13.4

                1 device:
                  0: A device (cache in ~/.cache/kernels)"""
            @test HD.without_environment("") == ""
            # a block ends where a line follows that is no item of it, with or without
            # an empty line between: what comes after the block stays
            adjoining = "Preferences:\n- CUDA_Runtime_jll.local: true\n1 device:\n  0: GPU"
            @test HD.without_environment(adjoining) == "1 device:\n  0: GPU"
            julia_like = "Platform Info:\n  OS: Linux\nEnvironment:\n  JULIA_X = /a/b\nThreads: 4"
            @test HD.without_environment(julia_like) ==
                  "Platform Info:\n  OS: Linux\nThreads: 4"
            @test HD.without_environment("Environment:\n- A: b\nPreferences:\n- c: d") == ""
            # the home directory as a path begins with it, not as the beginning of a
            # longer name; where it is reached through a link, both of its names go
            home = rstrip(homedir(), ('/', '\\'))
            @test HD.without_home("in $(joinpath(home, "depot")), not $(home)x/depot") ==
                  "in $(joinpath("~", "depot")), not $(home)x/depot"
            @test HD.without_home("at $home.") == "at ~."
            @test HD.without_home("nothing to withhold") == "nothing to withhold"
            if Sys.isunix()
                mktempdir() do scratch
                    target = realpath(mkdir(joinpath(scratch, "target")))
                    link = joinpath(scratch, "link")
                    symlink(target, link)
                    withenv("HOME" => link * "/") do
                        @test homedir() != target
                        @test HD.without_home("$target/a and $link/b, $(target)2/c") ==
                              "~/a and ~/b, $(target)2/c"
                    end
                end
                # a home directory that is the root of the file system is no name
                withenv("HOME" => "/") do
                    @test HD.without_home("/usr/lib/a") == "/usr/lib/a"
                end
            end
            # versions by name; two packages of one name are kept apart, in any order
            entries = [("B", "u2", "2.0.0"), ("A", "u1", "1.0.0"), ("B", "u3", "3.0.0")]
            table = Dict("A" => "1.0.0", "B [u2]" => "2.0.0", "B [u3]" => "3.0.0")
            @test HD.version_table(entries) == table
            @test HD.version_table(reverse(entries)) == table
            @test HD.version_table(vcat(entries, entries)) == table
            @test !occursin("someone", short) && !occursin("Environment:", short)
            @test startswith(full, short) && occursin("Julia Version $VERSION", short)
            @test parsed["loaded_packages"]["HardwareDiagnostics"] ==
                  string(pkgversion(HardwareDiagnostics))
            @test parsed["loaded_packages"]["KernelAbstractions"] ==
                  string(pkgversion(KernelAbstractions))
            @test HD.loaded_package_versions() == parsed["loaded_packages"]
            outcomes = HD.VerificationOutcome[
                (;
                    backend = "CPU",
                    type = "Float32",
                    engine = "ka",
                    status = "passed",
                    bound_ratio = 0.25,
                    max_relative_deviation = 1.5e-7,
                    reason = "",
                ),
                (;
                    backend = "CPU",
                    type = "Float16",
                    engine = "ka_tiled",
                    status = "failed",
                    bound_ratio = Inf,
                    max_relative_deviation = 0.5,
                    reason = "",
                ),
                (;
                    backend = "CPU",
                    type = "Int8",
                    engine = "",
                    status = "unavailable",
                    bound_ratio = NaN,
                    max_relative_deviation = NaN,
                    reason = "no method",
                ),
            ]
            export_metadata_to_toml(
                config,
                host,
                AcceleratorDevice[],
                metadata;
                toolbox_commit = "abc1234",
                verification = outcomes,
                manifest = "run_Manifest.toml",
                manifest_sha256 = "0f1e",
            )
            parsed = TOML.parsefile(metadata)
            @test parsed["provenance"]["manifest"] == "run_Manifest.toml"
            @test parsed["provenance"]["manifest_sha256"] == "0f1e"
            # rewritten through a renamed temporary file, its mode set by the umask
            @test !any(startswith("jl_"), readdir(dir))
            # the mode is the one the umask gives any new file
            reference = joinpath(dir, "reference")
            write(reference, "")
            @test filemode(metadata) & 0o777 == filemode(reference) & 0o777
            rm(reference)
            # a rewrite that fails leaves the earlier sidecar and no temporary file
            before = read(metadata, String)
            broken = (;
                name = :mock,
                vendor_label = "",
                device_name = "",
                driver_version = "",
                compute_units = 0,
                hardware_threads = 0,
                core_clock_mhz = 0,
                total_memory_bytes = 0,
                max_alloc_bytes = 0,
                backend = CPU(),
                attributes = Dict{String, Any}("unwritable" => nothing),
            )
            @test_throws ErrorException export_metadata_to_toml(
                config,
                host,
                [broken],
                metadata,
            )
            @test read(metadata, String) == before
            @test !any(startswith("jl_"), readdir(dir))
            # a directory in the sidecar's place is refused, not replaced
            occupied = mkpath(joinpath(dir, "occupied.toml"))
            write(joinpath(occupied, "kept"), "x")
            @test_throws Base.IOError export_metadata_to_toml(
                config,
                host,
                AcceleratorDevice[],
                occupied,
            )
            @test read(joinpath(occupied, "kept"), String) == "x"
            @test !any(startswith("jl_"), readdir(dir))
            # under a restrictive umask the sidecar is private, like the other outputs
            if Sys.isunix()
                previous = ccall(:umask, Cuint, (Cuint,), 0o077)
                try
                    private = joinpath(dir, "private.toml")
                    export_metadata_to_toml(config, host, AcceleratorDevice[], private)
                    @test filemode(private) & 0o777 == 0o600
                finally
                    ccall(:umask, Cuint, (Cuint,), previous)
                end
            end
            export_metadata_to_toml(
                config,
                host,
                AcceleratorDevice[],
                metadata;
                timestamp = HD.Dates.DateTime(2026, 12, 2, 1, 2, 3),
            )
            @test TOML.parsefile(metadata)["provenance"]["timestamp"] ==
                  "2026-12-02T01:02:03"
            @test parsed["verification"] == [
                Dict(
                    "backend" => "CPU",
                    "type" => "Float32",
                    "engine" => "ka",
                    "status" => "passed",
                    "bound_ratio" => 0.25,
                    "max_relative_deviation" => 1.5e-7,
                ),
                Dict(
                    "backend" => "CPU",
                    "type" => "Float16",
                    "engine" => "ka_tiled",
                    "status" => "failed",
                    "bound_ratio" => Inf,
                    "max_relative_deviation" => 0.5,
                ),
                Dict(
                    "backend" => "CPU",
                    "type" => "Int8",
                    "engine" => "",
                    "status" => "unavailable",
                    "reason" => "no method",
                ),
            ]

            existing = joinpath(dir, "run.log")
            write(existing, "x")
            @test safe_filepath(existing) == joinpath(dir, "run#1.log")
            write(joinpath(dir, "run#1.log"), "y")
            @test safe_filepath(existing) == joinpath(dir, "run#2.log")
            @test safe_filepath(joinpath(dir, "fresh.log")) == joinpath(dir, "fresh.log")
        end
        @test HD.repository_commit(TOOL_DIR) isa String
        # the manifest Julia resolves: a `manifest` key, a workspace, a symbolic link
        mktempdir() do dir
            keyed = mkpath(joinpath(dir, "keyed"))
            write(joinpath(keyed, "Project.toml"), "manifest = \"custom.toml\"\n")
            write(joinpath(keyed, "custom.toml"), "# keyed\n")
            member = mkpath(joinpath(dir, "workspace", "member"))
            write(
                joinpath(dir, "workspace", "Project.toml"),
                "[workspace]\nprojects = [\"member\"]\n",
            )
            write(joinpath(dir, "workspace", "Manifest.toml"), "# workspace\n")
            write(joinpath(member, "Project.toml"), "name = \"Member\"\n")
            linked = mkpath(joinpath(dir, "linked"))
            write(joinpath(linked, "Project.toml"), "")
            write(joinpath(dir, "shared.toml"), "# shared\n")
            symlink(joinpath("..", "shared.toml"), joinpath(linked, "Manifest.toml"))
            out = mkpath(joinpath(dir, "out"))
            # the child loads the package from this test environment, behind its own
            load_path = join(["@", dirname(Base.active_project()), "@stdlib"], ':')
            script = """
                using HardwareDiagnostics: active_manifest, copy_manifest
                println(something(active_manifest(), "none"))
                foreach(println, copy_manifest(ARGS[1], "s"))
                """
            function child(project)
                command = `$(Base.julia_cmd()) --startup-file=no --project=$project -e $script $out`
                return readlines(addenv(command, "JULIA_LOAD_PATH" => load_path))
            end
            @test child(keyed) == [
                joinpath(keyed, "custom.toml"),
                "hardware_benchmark_s_Manifest.toml",
                bytes2hex(sha256(read(joinpath(keyed, "custom.toml")))),
            ]
            @test first(child(member)) == joinpath(dir, "workspace", "Manifest.toml")
            _, copied, digest = child(linked)
            @test digest == bytes2hex(sha256("# shared\n"))
            @test copied == "hardware_benchmark_s_Manifest#2.toml"
            @test !islink(joinpath(out, copied))
            @test read(joinpath(out, copied), String) == "# shared\n"
        end
        @test HD.repository_commit(tempdir()) == "unavailable"
    end

    @testset "End-to-end run on the host (N = 32)" begin
        mktempdir() do dir
            raw = base_config_dict()
            raw["output"]["output_directory"] = dir
            config = validate_config(raw)
            # the configuration withholds the host name: the report names its output
            # files without their directory, on the console and in the log file
            records, console =
                capture_stdout(() -> run_diagnostics(config; base_dir = TOOL_DIR))
            @test !isempty(records)
            @test all(r -> r.status == "ok", records)
            @test !occursin(dir, console)
            @test occursin("  Dataset               : hardware_benchmark_", console)
            named =
                validate_config(altered(raw -> (raw["output"]["record_hostname"] = true)))
            @test HD.shown_path(joinpath(dir, "runs", "a.csv"), named) ==
                  joinpath(dir, "runs", "a.csv")
            @test HD.shown_path(joinpath(dir, "runs", "a.csv"), config) == "a.csv"
            # the text of an error, which can name a file, loses the home directory
            failure = "failed: SystemError: opening file \"$(joinpath(homedir(), "x"))\""
            @test HD.shown_text(failure, named) == failure
            @test HD.shown_text(failure, config) ==
                  "failed: SystemError: opening file \"$(joinpath("~", "x"))\""
            @test occursin("Cross-engine verification", console)
            @test occursin("CPU thread scaling", console)
            @test occursin("throughput", console)
            @test occursin("Completed in", console)
            @test !occursin("\e[", console)
            files = readdir(dir)
            @test count(endswith(".log"), files) == 1
            @test count(endswith(".csv"), files) == 1
            sidecars =
                filter(f -> endswith(f, ".toml") && !endswith(f, "_Manifest.toml"), files)
            manifests = filter(endswith("_Manifest.toml"), files)
            @test length(sidecars) == 1 && length(manifests) == 1
            log_text = read(joinpath(dir, only(filter(endswith(".log"), files))), String)
            @test occursin("CPU thread scaling", log_text)
            @test !occursin("\e[", log_text)
            @test !occursin(dir, log_text)
            csv_lines = readlines(joinpath(dir, only(filter(endswith(".csv"), files))))
            @test length(csv_lines) == length(records) + 1
            metadata = TOML.parsefile(joinpath(dir, only(sidecars)))
            # the sidecar is dated by the instant that names the files
            stamp = match(r"^hardware_benchmark_(.+)\.toml$", only(sidecars))[1]
            @test replace(metadata["provenance"]["timestamp"], 'T' => '_', ':' => '-') ==
                  stamp
            # the manifest copy is the manifest of the environment running the suite
            @test metadata["provenance"]["manifest"] == only(manifests)
            @test read(joinpath(dir, only(manifests))) == read(HD.active_manifest())
            @test metadata["provenance"]["manifest_sha256"] ==
                  bytes2hex(sha256(read(joinpath(dir, only(manifests)))))
            @test occursin("Julia Version", metadata["provenance"]["versioninfo"])
            @test haskey(metadata["loaded_packages"], "HardwareDiagnostics")
            @test metadata["provenance"]["package_version"] ==
                  string(pkgversion(HardwareDiagnostics))
            # every kernel engine against mul! on the CPU, for both element types
            verification = metadata["verification"]
            @test sort!([(v["type"], v["engine"]) for v in verification]) == [
                ("Float32", "ka"),
                ("Float32", "ka_tiled"),
                ("Int32", "ka"),
                ("Int32", "ka_tiled"),
            ]
            @test all(v -> v["backend"] == "CPU" && v["status"] == "passed", verification)
            @test all(v -> 0 <= v["bound_ratio"] <= 1, verification)
            @test metadata["configuration"]["preset"] == "config"
            @test metadata["provenance"]["hostname"] == ""
        end
        mktempdir() do dir
            raw = base_config_dict()
            raw["output"]["output_directory"] = dir
            raw["output"]["log_to_file"] = false
            raw["output"]["export_csv"] = false
            raw["output"]["export_metadata"] = false
            raw["hardware"]["verify_kernels"] = false
            raw["benchmark"]["engines"] = ["ka"]
            records, console = capture_stdout(
                () -> run_diagnostics(validate_config(raw); base_dir = TOOL_DIR),
            )
            @test occursin("min [ms]", console)
            @test !occursin("Cross-engine verification", console)
            @test all(
                r -> r.engine == "ka",
                filter(r -> r.matrix_dim == 32 && r.data_type == "Int32", records),
            )
            @test isempty(readdir(dir))
        end
    end

    @testset "An engine the verification cannot run is not measured (N = 32)" begin
        # the tiled kernel of the mock device throws: the backend and type are reported
        # as unverifiable, the kernel engines are skipped there with the reason, and the
        # library engine is measured by itself
        mktempdir() do dir
            raw = base_config_dict()
            raw["output"]["output_directory"] = dir
            raw["benchmark"]["target_types"] = ["Float32"]
            raw["hardware"]["run_cpu"] = false
            raw["hardware"]["gpu_backend"] = "metal"
            config = validate_config(raw)
            STAND_IN_DEVICE[] = faulty_device()
            FAULT[] = :throws
            records, console = try
                capture_stdout() do
                    run_diagnostics(config; base_dir = TOOL_DIR, loaded_backends = [:metal])
                end
            finally
                STAND_IN_DEVICE[] = nothing
                FAULT[] = :wrong
            end
            @test occursin("unavailable: the tiled kernel does not build", console)
            @test occursin("Completed in", console)
            @test !isempty(records)
            kernels = filter(r -> r.engine in ("ka", "ka_tiled"), records)
            library = filter(r -> r.engine == "blas", records)
            @test !isempty(kernels) && !isempty(library)
            @test all(
                r ->
                    r.status == "skipped: not verified (the tiled kernel does not build)" &&
                    r.samples == 0,
                kernels,
            )
            @test all(r -> r.status == "ok" && r.samples > 0, library)
            sidecar = only(
                filter(
                    f -> endswith(f, ".toml") && !endswith(f, "_Manifest.toml"),
                    readdir(dir),
                ),
            )
            verification = TOML.parsefile(joinpath(dir, sidecar))["verification"]
            @test [(v["backend"], v["type"], v["status"]) for v in verification] == [("FaultyBackend", "Float32", "unavailable")]
            # a run without kernel engines on the host does not ask the CPU backend
            @test TOML.parsefile(joinpath(dir, sidecar))["provenance"]["kernel_threads"] ==
                  0
        end
        # the reason reaches the record of a point through run_point alone as well
        unverified = Dict(("CPU", "Float32") => "no such arithmetic")
        point = only(
            filter(
                p ->
                    p.engine === :ka && p.element_type === Float32 && p.matrix_dim == 32,
                HD.benchmark_plan(
                    validate_config(base_config_dict()),
                    host_info(),
                    AcceleratorDevice[],
                ),
            ),
        )
        skipped = HD.run_point(
            point,
            Inf,
            Dict{HD.SeriesKey, Tuple{Int, Float64}}(),
            BenchmarkRecord[],
            validate_config(base_config_dict()),
            host_info();
            unverified,
        )
        @test skipped.status == "skipped: not verified (no such arithmetic)"
        @test skipped.samples == 0
    end

    @testset "A failed verification ends the run and stays on record (N = 32)" begin
        # the tiled kernel of the mock device returns D[1, 1] + 1: the run must stop
        # after the verification, with the outcome in the sidecar and no dataset
        @test Base.get_extension(HD, :HardwareDiagnosticsMetalExt) === nothing
        mktempdir() do dir
            raw = base_config_dict()
            raw["output"]["output_directory"] = dir
            raw["benchmark"]["target_types"] = ["Float32"]
            raw["hardware"]["run_cpu"] = false
            raw["hardware"]["gpu_backend"] = "metal"
            config = validate_config(raw)
            STAND_IN_DEVICE[] = faulty_device()
            failure, console = try
                capture_stdout() do
                    try
                        run_diagnostics(config; base_dir = TOOL_DIR, loaded_backends = [:metal])
                        nothing
                    catch err
                        err
                    end
                end
            finally
                STAND_IN_DEVICE[] = nothing
            end
            @test failure isa ErrorException
            @test startswith(
                failure.msg,
                "cross-engine verification failed for Float32 with ka_tiled on FaultyBackend: deviation ",
            )
            @test occursin("FAILED", console)
            @test !occursin("Completed in", console)
            files = readdir(dir)
            # no measured point: the dataset is not left behind; log, sidecar and manifest are
            @test count(endswith(".csv"), files) == 0
            @test count(endswith(".log"), files) == 1
            sidecars =
                filter(f -> endswith(f, ".toml") && !endswith(f, "_Manifest.toml"), files)
            @test length(sidecars) == 1
            @test count(endswith("_Manifest.toml"), files) == 1
            @test !any(endswith(".tmp"), files)
            metadata = TOML.parsefile(joinpath(dir, only(sidecars)))
            verification = metadata["verification"]
            # the naive kernel passed, the tiled one failed, and the check stopped there
            @test [
                (v["backend"], v["type"], v["engine"], v["status"]) for v in verification
            ] == [
                ("FaultyBackend", "Float32", "ka", "passed"),
                ("FaultyBackend", "Float32", "ka_tiled", "failed"),
            ]
            @test verification[1]["bound_ratio"] <= 1
            # an error of 1 in an entry whose rounding-error bound is of the order of
            # 16 units in the last place of single precision
            @test verification[2]["bound_ratio"] > 1.0e3
            @test metadata["accelerators"][1]["device_name"] ==
                  "CPU with a wrong tiled kernel"
            log_text = read(joinpath(dir, only(filter(endswith(".log"), files))), String)
            @test occursin("FAILED", log_text)
        end
        # the probe is back to the fallback's answer
        @test isempty(discover_accelerators(:metal))
    end

    @testset "Bounds, operand shapes, budgets and operation counts" begin
        # a fused, componentwise complex accumulation exceeds the (2N + 2)·u constant and
        # stays within the (4N + 2)·u one
        let
            N = 72
            s = Float32(2.0^-23 - 2.0^-27)
            z = fill(ComplexF32(1, 1), 2N)
            w = vcat(ComplexF32(1, -1), fill(s * ComplexF32(1, -1), 2N - 1))
            re, im = 0.0f0, 0.0f0
            for (zk, wk) in zip(z, w)
                re = fma(-imag(zk), imag(wk), fma(real(zk), real(wk), re))
                im = fma(imag(zk), real(wk), fma(real(zk), imag(wk), im))
            end
            exact = sum(ComplexF64.(z) .* ComplexF64.(w))
            magnitude = sum(abs.(ComplexF64.(z)) .* abs.(ComplexF64.(w)))
            deviation = abs(ComplexF64(ComplexF32(re, im)) - exact)
            @test deviation <= HD.rounding_error_bound(ComplexF32, N) * magnitude
            u = Float64(eps(Float32)) / 2
            @test deviation > sqrt(2) * (2N + 2) * u / (1 - (2N + 2) * u) * magnitude
        end

        # kernel engines against a reference formed in a wider type
        cpu = CPU()
        rng = Xoshiro(3)
        for (T, W) in (
                (Float16, Float64),
                (ComplexF32, Complex{BigFloat}),
                (ComplexF64, Complex{BigFloat}),
            ),
            N in (17, 50)

            A, B, C = (create_matrix(rng, T, N) for _ in 1:3)
            Aw, Bw, Cw = W.(A), W.(B), W.(C)
            reference = Aw * Bw + Aw * Cw
            bound = HD.rounding_error_bound(T, N) .* (abs.(Aw) * (abs.(Bw) .+ abs.(Cw)))
            # mul! as well: it is the reference of the verification
            for engine in HD.ENGINES
                D = evaluate_engine!(engine, cpu, similar(A), A, B, C)
                @test all(abs.(D .- reference) .<= bound)
            end
        end
        for N in (17, 50)
            A, B, C = (create_matrix(rng, Int16, N) for _ in 1:3)
            reference = Int64.(A) * Int64.(B) + Int64.(A) * Int64.(C)
            for engine in HD.ENGINES
                @test evaluate_engine!(engine, cpu, similar(A), A, B, C) == reference
            end
        end

        # verification at a size that is not a multiple of the tile
        results = verify_engines(cpu, Float32, 40, rng)
        @test !isempty(results)
        @test all(r -> r.passed, results)
        @test all(r -> 0 <= r.bound_ratio <= 1, results)

        for engine in (:blas, :ka, :ka_tiled)
            @test_throws DimensionMismatch evaluate_engine!(
                engine,
                cpu,
                zeros(2, 2),
                zeros(4, 4),
                zeros(4, 4),
                zeros(4, 4),
            )
        end

        # the launch functions check the operands themselves: the kernels index without
        # bounds checks, and mismatched B and C would be read out of bounds
        for launch in (HD.launch_dual_gemm!, HD.launch_dual_gemm_tiled!)
            @test_throws DimensionMismatch launch(
                cpu,
                zeros(4, 4),
                zeros(4, 4),
                zeros(2, 2),
                zeros(2, 2),
            )
        end
        # a NaN anywhere in the result fails the verification
        @test isnan(HD.bound_ratio([NaN], [1.0], [1.0]))
        @test isnan(HD.bound_ratio([1.0, NaN], [1.0, 1.0], [1.0, 1.0]))

        @test_throws ArgumentError validate_config(
            altered(d -> d["sampling"]["min_sampling_time_s"] = Inf),
        )
        @test_throws ArgumentError validate_config(
            altered(d -> d["sampling"]["max_point_seconds"] = Inf),
        )
        @test_throws ArgumentError parse_cli_args(["--min-time", "Inf"], TOOL_DIR)
        @test_throws ArgumentError SamplingPolicy(;
            min_sampling_time_s = Inf,
            min_samples = 1,
            max_samples = 1,
            max_point_seconds = 1,
        )
        @test_throws ArgumentError SamplingPolicy(;
            min_sampling_time_s = 1,
            min_samples = 1,
            max_samples = 1,
            max_point_seconds = NaN,
        )

        # an empty plan fails before any output file exists
        mktempdir() do dir
            raw = base_config_dict()
            raw["output"]["output_directory"] = dir
            valid = validate_config(raw)
            idle = BenchmarkConfig(
                (
                    name === :run_cpu ? false : getfield(valid, name) for
                    name in fieldnames(BenchmarkConfig)
                )...,
            )
            @test !idle.run_cpu && idle.gpu_backend === :none
            @test_throws ArgumentError run_diagnostics(idle; base_dir = TOOL_DIR)
            @test isempty(readdir(dir))
        end

        record = BenchmarkRecord(;
            stage = "accelerator",
            device_type = "GPU",
            backend = "CPU",
            engine = "blas",
            library = "OpenBLAS (ILP64)",
            device_name = "Mock",
            data_type = "Float32",
            matrix_dim = 4096,
            julia_threads = 1,
            nominal_ops = 4 * 4096^3,
        )
        @test occursin("274877906944", csv_row(record))
        # 16 N³ at N = 900000 exceeds Int64 and is written with the digits of its Float64
        beyond = BenchmarkRecord(;
            stage = "element_types",
            device_type = "CPU",
            backend = "CPU",
            engine = "blas",
            library = "OpenBLAS (ILP64)",
            device_name = "Mock",
            data_type = "ComplexF64",
            matrix_dim = 900_000,
            julia_threads = 1,
            nominal_ops = 16 * 900_000.0^3,
            status = "skipped: footprint",
        )
        @test occursin("11664000000000000000", csv_row(beyond))
    end
end
