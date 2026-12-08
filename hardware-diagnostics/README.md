# hardware-diagnostics

Host and accelerator introspection with a dual-GEMM throughput benchmark. One operation,
D = A·B + A·C on dense N × N operands, is executed through three engines on every
available device: `LinearAlgebra.mul!`, which reaches the BLAS-class library of the
device (OpenBLAS or MKL on the host; oneMKL, cuBLAS, rocBLAS or Metal Performance Shaders
on accelerators), a naive KernelAbstractions kernel, and a tiled KernelAbstractions
kernel with local-memory staging. The package `HardwareDiagnostics` implements the tool;
GPU backends attach through package extensions. Figures are produced by the
`plot-benchmarks` tool.

```
hardware-diagnostics/
├── activate.jl                        # environment activation
├── config.toml                        # parameters, validated on load
├── hardware-diagnostics.jl            # entry point
├── Project.toml                       # package, weak dependencies and extensions
├── README.md
├── ext/
│   ├── HardwareDiagnosticsAMDGPUExt.jl
│   ├── HardwareDiagnosticsCUDAExt.jl
│   ├── HardwareDiagnosticsMetalExt.jl
│   └── HardwareDiagnosticsoneAPIExt.jl
├── src/
│   ├── HardwareDiagnostics.jl         # module, imports, exports, includes
│   ├── backends.jl                    # accelerator probes and loading, labels
│   ├── formatting.jl                  # bytes, durations, throughputs
│   ├── kernels.jl                     # the operation on every engine, operands, verification
│   ├── sampling.jl                    # time-budgeted sampling, min/median/MAD
│   ├── config.jl                      # TOML schema, constraints, command line
│   ├── host.jl                        # CPU topology, thread sweep, host report
│   ├── reporting.jl                   # console and log sinks, progress line
│   ├── benchmark.jl                   # benchmark plan and its execution
│   ├── export.jl                      # CSV dataset, TOML sidecar, collision-free paths
│   └── driver.jl                      # orchestration
└── test/
    ├── Project.toml                   # Aqua, ExplicitImports, JET, Test
    └── runtests.jl
```

## Measurement

**Operation and operation count.** All engines perform the same arithmetic: two
accumulating products, `D = A·B` then `D += A·C`. The library path issues two `mul!`
calls; both kernels accumulate `A[i,k]·B[k,j]` and `A[i,k]·C[k,j]` separately in their
inner loop. Every point is credited with the nominal count 4N³ (16N³ for complex element
types), so throughput ratios between engines compare equal work. The naive kernel (`ka`)
is a plain triple loop reading global memory; the tiled kernel (`ka_tiled`) lets each
16 × 16 work-group stage 16 × 16 tiles of A, B and C in local memory and accumulate tile
by tile, with zero padding for dimensions that are not multiples of 16. The ratio of
either kernel to the vendor library measures the gap between a portable kernel of that
algorithmic class and a tuned library, not compiler quality.

**Verification.** Before benchmarking, every configured kernel engine and the `mul!`
reference run on the same operands of size `verification_size` for every element type on
every device, and each kernel result is compared with the reference entry by entry. In
the standard model of floating-point arithmetic each result lies within
γₘ·|A|(|B| + |C|) of the exact D, with γₘ = mu/(1 − mu), m = 2N + 2 and u the unit
roundoff of T. For complex types m = 4N + 2 and the bound carries a factor √2: the 2N complex products
of an entry put 4N real products into each component, and a kernel may sum them in one
chain, as a library does that accumulates the second product onto D (Higham 2002, §3.1
and §3.6, doi:[10.1137/1.9780898718027](https://doi.org/10.1137/1.9780898718027)).
With these constants the bound holds for any summation order; the kernels `ka` and
`ka_tiled` stay within 2N + 1 roundings per component, and the larger constant is there
for the libraries, whose order of summation is not documented. Two correct results therefore
differ by at most twice the bound, and the log reports the largest deviation as a
fraction of it; integers must agree exactly. A deviation above the bound aborts the run.
The bound is a worst case. Observed deviations are about 1 % of it at N = 88. For
`Float16` it is comparable to the entries of D themselves, so there the check detects
only gross errors, and it grows faster with N than they do: at N = 96 a result of zeros
is still rejected with a margin of about 2, from N ≈ 150 on it would pass. With `Float16`
configured, `verification_size` is therefore at most 96. A backend and element type on
which the check cannot run, a type the device has no arithmetic for or a kernel that
throws, is reported as unverifiable: the kernel engines are not measured there, their
points carry the reason as `skipped: not verified (...)`, and the library point fails or
runs by itself.

The check has to run a kernel the way the benchmark does. The CPU backend of
KernelAbstractions 0.10.9 keeps a launch of at most 32 work-groups on the launching task
until it has timed that grid twice, and hands it to the thread team from the third
launch on; a larger grid goes to the team at once. Each kernel engine is therefore
launched three times, into an array filled with NaN, or with the largest value of an
integer type, so that an entry left unwritten cannot pass for the result of the launch
before; the largest deviation of the three is reported. The default
`verification_size = 88` gives 36 work-groups, so that all three launches run on the
team, and it is not a multiple of the 16 × 16 tile, so that the padded edge tiles of the
tiled kernel and the partial work-groups of the naive kernel are part of the check.

**Sampling.** Each point is evaluated once for compilation and first touch, then
repeatedly until at least `min_samples` evaluations have consumed `min_sampling_time_s`
seconds, at most `max_samples` times. The dataset records the minimum, the median and
the median absolute deviation; throughput is reported from the minimum (peak) and from
the median. Before a point runs, its single-evaluation time is predicted from the
previous problem size of the same series by cubic extrapolation and the point is skipped
when the prediction exceeds `max_point_seconds`. The same cap bounds the sampling time of
a point, so a slow point may stop after a single evaluation; the warm-up evaluation is
timed, and when it alone exceeds the cap the point is recorded from that one evaluation.
A point with one sample carries no dispersion: its `mad_time_ms` and `dispersion_pct`
cells are empty. Points whose four operands exceed
`memory_safety_fraction` of the free host memory, or of the device memory, are skipped, as
are device points with one operand above the device's maximum allocation.

**Operands.** Floating-point and complex entries are standard normal, integer entries
±1 with equal probability, so every partial sum of an entry of D is bounded by 2N in
magnitude. The configuration is rejected when this bound exceeds `typemax(T)` for any
configured size: `Int8` is therefore not offered and `Int16` requires N ≤ 16383. Each
element type and size has its own generator derived from `seed`, so a point multiplies
the same operands on every engine and device, whatever other points the run contains.
Integer points through `mul!` run on the generic fallback of LinearAlgebra (host) or
GPUArrays (device), as the `library` column states; `Float16` on the host likewise.

**Stages.** The run is planned as one list of points and executed in order; the `stage`
column of the dataset names the stage of each row (`thread_sweep`, `element_types`,
`accelerator`).

1. *CPU thread scaling*: Float32 through the library engine over the thread counts of
   the sweep, powers of two up to the ceiling plus the ceiling itself. The default
   ceiling is the physical core count, the number of distinct cores in the sysfs CPU
   topology (Linux, x86 and arm64; the logical count elsewhere). With `thread_sweep_ceiling = "logical"` the sweep continues to the logical
   thread count, and points above the physical count are marked (`*` in the report,
   `exceeds_physical_cores` in the dataset) because they oversubscribe hyper-threads.
   Speedup S(p) = T₁/T_p and parallel efficiency E(p) = S(p)/p, with T_p the time at p
   threads, refer to the one-thread point of the same size and are empty when that
   point was not measured.
2. *CPU element types*: every configured type, the library engine at one thread and at
   the sweep ceiling, the kernel engines on the threads of Julia. On the CPU,
   KernelAbstractions compiles the kernels `ka` and `ka_tiled` through PoCL and runs
   them on Julia's default thread pool, whose size is fixed at process start
   (`julia run.jl --threads N ...`) and recorded in `julia_threads`. A launch uses at
   most as many threads as the backend reports, which the sidecar holds as
   `kernel_threads` and the table shows in the thread column of these engines: the size
   of the pool, or less where the processors of the host, the environment variable
   `JULIA_KA_CPU_THREADS` or a limit of PoCL allow fewer. The variable cannot raise the
   count above the pool, and a value the backend does not accept stops the run before
   anything is written. Throughput of these engines on the CPU is not comparable with
   records made on KernelAbstractions 0.9, where Julia compiled the kernels itself.
3. *Accelerators*: every functional device, every configured engine, with speedups
   against the CPU library points of stage 2 at one thread and at the sweep ceiling.

## Accelerator backends

`Project.toml` lists `CUDA`, `AMDGPU`, `Metal` and `oneAPI` as weak dependencies. The
tool and the GPU package matching the hardware go into one environment, which the
dispatcher then hands to the tool. From the repository root, with a shared environment
of any name, or a directory outside the repository in its place:

```bash
julia --project=@hardware-diagnostics-gpu -e 'using Pkg; Pkg.develop(path = "hardware-diagnostics"); Pkg.add("oneAPI")'
julia run.jl --project @hardware-diagnostics-gpu hardware-diagnostics --gpu-backend oneapi
```

Two environments stacked on the load path are not resolved together, so a GPU package
taken from a second environment can meet versions of GPUCompiler and LLVM.jl it was not
resolved with and fail to precompile. One environment that holds the tool and the GPU
package is resolved as a whole, and the `[compat]` entries of the tool then bound the GPU
package by themselves. Started in an environment whose `[deps]` lists
`HardwareDiagnostics`, the entry point runs there instead of activating its own; it stops
with exit status 2, before anything is loaded, when that environment holds another copy
of the package than the one beside it, or none. This holds for the default environment
of Julia as well, which is the active one when the entry point is started without
`--project`. The dispatcher checks the environment it is given before it starts the
tool: `--project ENV` with an `ENV` that has no project file, or whose `[deps]` does not
list the package, ends with one line and exit status 1.

Up to version 0.4 the GPU package was taken from wherever the load path had it, the
default environment as a rule. A package found that way still loads, with a warning that
it was not resolved together with the tool, and stops the run when its version is not
one of those below: the series on KernelAbstractions 0.9 do not run with this version.
`--gpu-backend none` leaves the device out; the environment above replaces the old
arrangement.

The entry point loads the packages selected by `gpu_backend` when they are present in the
load path (`auto` tries every backend applicable to the operating system), the
corresponding extension adds the device probe of its backend, and functional devices
enter the run. A backend requested by name that is missing or not functional produces a
warning and the run continues on the remaining devices. The provenance sidecar records
the version of the GPU package, and those of GPUArrays, GPUCompiler and every other
loaded package, under `loaded_packages`, together with the package's `versioninfo`
output. The tool runs on KernelAbstractions 0.10, with CUDA from 6.5, AMDGPU from 2.9,
Metal from 1.12 and oneAPI from 2.10. The entry point checks the loaded GPU package
against the same bounds, wherever on the load path it was found: a version outside them
stops the run with one line on stderr and exit status 2. The KernelAbstractions of the
session is checked the same way, since Julia loads what the manifest of an environment
names: an environment of one's own that held version 0.4 of the tool names the 0.9
series until it is updated (`Pkg.update()` in that environment). The tool's own
environment is resolved anew by its activation script when its project file has changed.

| Backend | Package | Status |
| :--- | :--- | :--- |
| NVIDIA CUDA | `CUDA` | run on an RTX 5090, an RTX 5070 Ti, an RTX 2080 Super Max-Q and a Tesla T4 |
| AMD ROCm (HIP) | `AMDGPU` | run on a Radeon Pro W7900 and a Radeon RX 7700 XT |
| Intel oneAPI (Level Zero) | `oneAPI` | run on an Intel Arc integrated GPU (Core Ultra 7 155H) |
| Apple Metal | `Metal` | run on an Apple M4; `Float64` is unsupported by the API |

Every backend has run `--stress` with all three engines, and the cross-engine
verification passed on every device: 158 comparisons, none failed. All five element types
were covered except `Float64` on Metal, which carries no double precision; in those runs
a `Float64` point there failed with the framework's own message and the remaining stages
continued.
The datasets are in `reference-runs/`, whose README records the hardware, the
configuration and the outcome of each run. These runs were made with version 0.3, on
KernelAbstractions 0.9. Version 0.5.0, on KernelAbstractions 0.10, has run on a host CPU
and on the Intel Arc GPU through oneAPI 2.11, with the cross-engine verification passed
on both; the CUDA, AMDGPU and Metal extensions have not run on it.

Which element types reach the vendor library depends on the backend, so
`vendor_blas_types` is a method the extensions override. The BLAS-class
backends cover `Float32`, `Float64`, `ComplexF32` and `ComplexF64`; Metal dispatches
`Float16` to an Apple GEMM and has no `Float64`.

## Usage

```bash
julia run.jl hardware-diagnostics --help
julia run.jl hardware-diagnostics                              # sizes of config.toml, all engines, auto backend
julia run.jl hardware-diagnostics --quick --cpu-only           # N = 512, 1024 on the host
julia run.jl hardware-diagnostics --stress --gpu-backend oneapi
julia run.jl hardware-diagnostics --sizes 512,1024,2048 --types Float32,Float64 --engines ka,ka_tiled
julia run.jl hardware-diagnostics --threads-ceiling logical    # expose hyper-thread oversubscription
julia run.jl hardware-diagnostics --min-time 2 --max-samples 100 --seed 1
julia run.jl hardware-diagnostics --config other.toml --out-dir /scratch/runs --no-hostname
julia hardware-diagnostics/hardware-diagnostics.jl --quick    # without the dispatcher
```

Presets set the problem sizes only (`--quick`: 512, 1024; `--standard`: 1024, 2048;
`--stress`: 1024, 2048, 4096); every other parameter comes from the configuration file
and the remaining options.

## Configuration

`config.toml` next to the entry point is read by default; `--config FILE` replaces it and
the command-line options apply on top. Unknown keys are rejected.

```toml
[benchmark]
engines = ["blas", "ka", "ka_tiled"]  # non-empty subset of: "blas" | "ka" | "ka_tiled"; case and surrounding spaces ignored, repeats merged
problem_sizes = [1024, 2048]  # non-empty list of distinct positive integers, N of the N × N operands; at most 16383 with Int16
target_types = ["Float16", "Float32", "Float64", "Int32", "Int64"]  # non-empty subset without repeats, names as written, of: Float16 | Float32 | Float64 | ComplexF32 | ComplexF64 | Int16 | Int32 | Int64
seed = 20260907  # integer >= 0; seeds the operand generator

[sampling]
min_sampling_time_s = 0.5  # finite number > 0 [s]; sampling continues until this budget and min_samples are both met
min_samples = 3  # integer in [1, 10000]
max_samples = 30  # integer in [min_samples, 10000]
max_point_seconds = 60.0  # finite number > 0 [s]; a point predicted above this per evaluation is skipped; also caps the sampling time of a point, overriding min_samples

[hardware]
run_cpu = true  # boolean; false needs a gpu_backend other than "none"
gpu_backend = "auto"  # one of: "none" | "auto" | "oneapi" | "cuda" | "amdgpu" | "metal"; case and surrounding spaces ignored
thread_sweep_ceiling = "physical"  # one of: "physical" | "logical"; case and surrounding spaces ignored
verify_kernels = true  # boolean; cross-engine check against mul! before benchmarking
verification_size = 88  # integer in [8, 1024]; at most 96 when Float16 is verified

[safety]
memory_safety_fraction = 0.75  # number in (0, 0.95]; usable fraction of free host memory or of device memory

[output]
export_csv = true  # boolean
export_metadata = true  # boolean
output_directory = "data"  # path; a relative path resolves against the tool directory
log_to_file = true  # boolean
record_hostname = true  # boolean
```

## Outputs

A run writes its files, named `hardware_benchmark_<timestamp>*`, into the output
directory: the log when `log_to_file` is set, the CSV dataset when `export_csv` is set,
the TOML sidecar when `export_metadata` is set and, with the sidecar, a copy of the
manifest when Julia resolves one for the active project. An existing file is never
overwritten (`#1`, `#2`, ... suffixes), and a run with nothing to benchmark (host
disabled, no functional accelerator) stops before any file is created. The sidecar is
written before the verification and again with its outcome, also when it fails, and the
dataset grows by one row as each point completes, so an interrupted run keeps its
provenance and every measured point. The CSV is removed when a run stops before its
first point, as after a failed verification. The sidecar is rewritten through a
temporary file renamed over it; this is atomic against an interruption of the process,
not against a loss of power, since nothing is synchronised to disk before the rename.

- `.log`: the report as printed to the console, without progress line or escape
  sequences: host and accelerator sections, verification, the three stages, summary.
- `.csv`: one row per planned point, skipped and failed points included, with the
  columns `stage, device_type, backend, engine, library, device_name, data_type,
  matrix_dim, julia_threads, blas_threads, exceeds_physical_cores, nominal_ops, samples,
  min_time_ms, median_time_ms, mad_time_ms, dispersion_pct, throughput_gops,
  throughput_median_gops, speedup_vs_1t, parallel_efficiency_pct, speedup_vs_cpu_1t,
  speedup_vs_cpu_maxt, status`. Undefined quantities and inapplicable thread counts are
  empty cells; `engine` is `blas`, `ka` or `ka_tiled`; `library` names what executed the
  point (the BLAS library and its integer interface, `LinearAlgebra generic`,
  `GPUArrays generic`, `KernelAbstractions naive` or `KernelAbstractions tiled`);
  `status` is `ok`, `skipped: <reason>` or `failed: <error>`. `mad_time_ms` and
  `dispersion_pct` are empty for single-sample points.
- `.toml`: provenance sidecar with the package version, the host fingerprint (CPU model,
  physical and logical counts, thread pools, BLAS library, memory, ISA flags, Julia and
  KernelAbstractions versions, the most threads a launch of the KernelAbstractions CPU
  backend runs on as `kernel_threads`, 0 in a run without kernel engines on the host,
  toolbox commit), the `versioninfo()` report of Julia, the
  effective configuration, the accelerator inventory including the GPU package's
  `versioninfo` report, the file name of the manifest copy (`manifest`) and its SHA-256
  (`manifest_sha256`), both `"unavailable"` without a manifest, and the table
  `loaded_packages`, name and version of every package and package extension loaded in
  the session whatever environment it came from. The table `verification` holds the outcome per backend,
  element type and engine (status, deviation as a multiple of the rounding-error bound,
  largest relative deviation, or the reason an element type could not be verified); it
  ends at the first failed engine, is empty when no kernel engine is configured, and is
  absent when the verification is switched off or the run ends before it has finished.
  An element type whose comparison raises an error is recorded as `unavailable` with
  the reason. The `versioninfo()` report ends with the `JULIA_*`, `LD_*` and `DYLD_*`
  variables of the session and their values, which can be paths that name the user or
  the site; with `record_hostname = false` (`--no-hostname`) that list is left out
  together with the host name, as are the environment and preference blocks of the GPU
  package's report, and the home directory is written as `~` in both, under the name
  `homedir()` gives it and the one a symbolic link resolves to. The text of an error
  that a failed measurement or verification leaves in the report, the CSV file and the
  sidecar is treated the same way. The report, which the log file keeps, then names its
  output files without their directory. Other paths a GPU package prints in its report,
  such as the locations of the libraries it found, are kept as they are.
- `_Manifest.toml`: copy of the manifest Julia resolves for the active project, the
  tool's own environment or the one given with `--project`, which lists the GPU package
  as well; a package loaded from another environment of the load path is not in it, its
  version is under `loaded_packages` in the sidecar.

## Tests

```bash
julia test.jl hardware-diagnostics
```

The suite runs Aqua, ExplicitImports and, from Julia 1.13 on, JET on the package, then
unit tests of both kernels (against `A*B + A*C`, including sizes that are not multiples
of the tile), the sampling rule, the configuration constraints, the command line, the
host topology, the backend probes, the benchmark plan at N = 32, the accelerator stage
on a host-backed mock device (allocation-limit skip and speedup paths) and an end-to-end
run into a temporary directory.
