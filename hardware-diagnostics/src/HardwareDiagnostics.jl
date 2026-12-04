"""
    HardwareDiagnostics

Host and accelerator introspection together with a dual-GEMM throughput benchmark
executed through three engines: `LinearAlgebra.mul!` (OpenBLAS or MKL on the host, the
vendor library on accelerators), a naive KernelAbstractions kernel and a tiled one.
GPU backends attach through the package extensions
`HardwareDiagnostics{CUDA,AMDGPU,Metal,oneAPI}Ext`, which activate when the
corresponding package is loaded in the session.
"""
module HardwareDiagnostics

using Dates: Dates, now
using InteractiveUtils: InteractiveUtils
using KernelAbstractions:
    KernelAbstractions,
    CPU,
    @Const,
    @index,
    @kernel,
    @localmem,
    @private,
    @synchronize,
    @uniform
using LinearAlgebra: BLAS, mul!
using Printf: @sprintf
using Random: AbstractRNG, Xoshiro
using SHA: sha256
using Statistics: median
using TOML: TOML

export AcceleratorDevice, discover_accelerators, load_accelerator_packages
export format_bytes, format_seconds, format_throughput
export dual_gemm_kernel!,
    dual_gemm_tiled_kernel!,
    launch_dual_gemm!,
    launch_dual_gemm_tiled!,
    dual_gemm_blas!,
    evaluate_engine!,
    nominal_ops,
    footprint_bytes,
    create_matrix,
    integer_range_safe,
    verify_engines
export SamplingPolicy, TimingSummary, sample_timings, summarize_timings
export BenchmarkConfig, validate_config, load_config, parse_cli_args, usage_text
export HostInfo, host_info, physical_core_count, thread_sweep
export Reporter
export BenchmarkRecord, BenchmarkPoint, benchmark_plan, run_benchmark_plan
export export_records_to_csv, export_metadata_to_toml, safe_filepath
export DatasetWriter, write_record!, csv_row
export configure, run_diagnostics

include("backends.jl")
include("formatting.jl")
include("kernels.jl")
include("sampling.jl")
include("config.jl")
include("host.jl")
include("reporting.jl")
include("benchmark.jl")
include("export.jl")
include("driver.jl")

end
