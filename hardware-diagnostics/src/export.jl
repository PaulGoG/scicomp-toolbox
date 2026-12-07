# Tidy CSV dataset, TOML provenance sidecar and collision-free output paths.

"""
    csv_header() -> String

Column names of the dataset: the fields of [`BenchmarkRecord`](@ref) in order.
"""
csv_header() = join(string.(fieldnames(BenchmarkRecord)), ",")

csv_cell(value::AbstractString) = "\"" * replace(value, "\"" => "\"\"") * "\""
csv_cell(value::Bool) = string(value)
csv_cell(value::Integer) = string(value)
csv_cell(value::AbstractFloat) = isfinite(value) ? @sprintf("%.10g", value) : ""

"""
    csv_row(record::BenchmarkRecord) -> String

One CSV line of the dataset: the fields of `record` in order, strings quoted, undefined
quantities (`NaN`) and inapplicable thread counts (0) as empty cells. `nominal_ops`, an
integer count stored as `Float64` (exact while N³ < 2⁵³), is written with all its digits
rather than to ten significant ones.
"""
function csv_row(record::BenchmarkRecord)
    cells = String[]
    for name in fieldnames(BenchmarkRecord)
        value = getfield(record, name)
        cell = if name === :blas_threads && value == 0
            ""
        elseif name === :nominal_ops && isfinite(record.nominal_ops)
            @sprintf("%.0f", record.nominal_ops)
        else
            csv_cell(value)
        end
        push!(cells, cell)
    end
    return join(cells, ",")
end

"""
    DatasetWriter(filepath::AbstractString)

Open `filepath`, write the CSV header and keep the stream open for `write_record!`;
every row is flushed as it is written, so an interrupted run leaves a complete prefix of
the dataset. `close` the writer when the run ends.
"""
struct DatasetWriter
    io::IO
    path::String
end

function DatasetWriter(filepath::AbstractString)
    io = open(filepath, "w")
    println(io, csv_header())
    flush(io)
    return DatasetWriter(io, String(filepath))
end

"""
    write_record!(writer::DatasetWriter, record::BenchmarkRecord) -> nothing

Append the row of `record` to the dataset and flush it.
"""
function write_record!(writer::DatasetWriter, record::BenchmarkRecord)
    println(writer.io, csv_row(record))
    flush(writer.io)
    return nothing
end

Base.close(writer::DatasetWriter) = close(writer.io)

"""
    export_records_to_csv(records, filepath) -> filepath

Write the records as a tidy CSV file. Strings are quoted, undefined quantities (`NaN`)
and inapplicable thread counts (0) are written as empty cells.
"""
function export_records_to_csv(
    records::AbstractVector{BenchmarkRecord},
    filepath::AbstractString,
)
    open(filepath, "w") do io
        println(io, csv_header())
        for record in records
            println(io, csv_row(record))
        end
    end
    return filepath
end

"""
    VerificationOutcome

One line of the cross-engine verification: backend label, element type, engine, status
(`"passed"`, `"failed"` or `"unavailable"`), the deviation as a multiple of the
rounding-error bound and the largest relative deviation (`NaN` when unavailable), and
the reason an element type could not be verified (`""` otherwise).
"""
const VerificationOutcome = @NamedTuple{
    backend::String,
    type::String,
    engine::String,
    status::String,
    bound_ratio::Float64,
    max_relative_deviation::Float64,
    reason::String,
}

"""
    active_manifest() -> Union{String, Nothing}

Path of the manifest Julia resolves for the active project
(`Base.project_file_manifest_path`): its versioned or plain manifest, the file a
`manifest` key names, or the manifest of the workspace of a member project; `nothing` when
there is no active project, no such file, or the Julia release lacks that function.
"""
function active_manifest()
    project = Base.active_project()
    (project === nothing || !isfile(project)) && return nothing
    # Julia's own rule: versioned manifest, a `manifest` key, the manifest of a workspace
    isdefined(Base, :project_file_manifest_path) || return nothing
    path = Base.project_file_manifest_path(project)
    return (path === nothing || !isfile(path)) ? nothing : String(path)
end

"""
    copy_manifest(directory::AbstractString, stamp::AbstractString) -> Tuple{String, String}

Copy the manifest of the active environment to
`hardware_benchmark_<stamp>_Manifest.toml` in `directory` (a collision-free path from
[`safe_filepath`](@ref)) and return the file name of the copy and the lower-case
hexadecimal SHA-256 of the bytes copied, or `("unavailable", "unavailable")` when
[`active_manifest`](@ref) finds none; a manifest that is a symbolic link is copied as the
file it points to.
"""
function copy_manifest(directory::AbstractString, stamp::AbstractString)
    source = active_manifest()
    source === nothing && return ("unavailable", "unavailable")
    target = safe_filepath(joinpath(directory, "hardware_benchmark_$(stamp)_Manifest.toml"))
    # read once, so that the digest is that of the bytes written; `read` follows links
    bytes = read(source)
    write(target, bytes)
    return (basename(target), bytes2hex(sha256(bytes)))
end

"""
    loaded_package_versions() -> Dict{String, String}

Name and version of every package and package extension loaded in the session whose
`pkgversion` is known, whatever environment of the load path it came from; an extension
carries the version of its package. A package found in an environment other than the
active one, such as a GPU package taken from elsewhere on the load path together with
GPUArrays and GPUCompiler, is named here although the manifest copy does not list it.
"""
function loaded_package_versions()
    loaded = NTuple{3, String}[]
    # loaded_modules_array takes the lock under which packages are loaded
    for loaded_module in Base.loaded_modules_array()
        version = pkgversion(loaded_module)
        version === nothing && continue
        id = Base.PkgId(loaded_module)
        push!(loaded, (id.name, string(something(id.uuid, "")), string(version)))
    end
    return version_table(loaded)
end

"""
    version_table(loaded) -> Dict{String, String}

Versions by name, from entries `(name, uuid, version)`. Two packages of one name, which
a session can hold when they differ in their identifier, are both kept, each under
`name [uuid]`; the result does not depend on the order of the entries.
"""
function version_table(loaded)
    entries = sort!(unique(loaded))
    versions = Dict{String, String}()
    for (name, uuid, version) in entries
        shared = count(entry -> first(entry) == name, entries) > 1
        versions[shared ? "$name [$uuid]" : name] = version
    end
    return versions
end

"""
    versioninfo_report(; environment::Bool) -> String

The `versioninfo()` report of Julia. With `environment = false` it is given through
[`without_environment`](@ref): its `Environment:` section lists the `JULIA_*`, `LD_*`
and `DYLD_*` variables of the session with their values, paths that can name the user or
the site.
"""
function versioninfo_report(; environment::Bool)
    report = sprint(InteractiveUtils.versioninfo)
    return environment ? report : without_environment(report)
end

"""
    without_home(text::AbstractString) -> String

`text` with the home directory of the user written as `~`: the directory as `homedir()`
gives it and as `realpath` resolves it, which differ where it is reached through a
symbolic link. A longer name that begins like the home directory, `/home/ann` in
`/home/anna`, is no occurrence of it. A home directory that is the root of the file
system is left alone.
"""
function without_home(text::AbstractString)
    home = homedir()
    forms = String[rstrip(home, ('/', '\\'))]
    ispath(home) && push!(forms, rstrip(realpath(home), ('/', '\\')))
    result = String(text)
    # the longer form first, where one is the beginning of the other
    for form in
        sort!(unique!(filter!(form -> length(form) > 1, forms)); by = length, rev = true)
        quoted = "\\Q" * replace(form, "\\E" => "\\E\\\\E\\Q") * "\\E"
        result = replace(result, Regex(quoted * "(?![\\w-])") => "~")
    end
    return result
end

"""
    without_environment(report::AbstractString) -> String

`report`, the `versioninfo` text of Julia or of a GPU package, without what can name the
user or the site: the blocks headed `Environment:` and `Preferences:`, and with the home
directory written as `~` wherever it occurs ([`without_home`](@ref)). A block reaches
from its heading through its items, the lines that are indented or begin with a dash,
and the empty line after them; any other line ends it and is kept. Paths the report
gives elsewhere, such as the locations of the libraries a GPU package has found, stay.
"""
function without_environment(report::AbstractString)
    kept = SubString{String}[]
    withheld = false
    for line in split(String(report), '\n')
        if occursin(r"^(Environment|Preferences)\b.*:\s*$", line)
            withheld = true
            continue
        end
        if withheld
            # the empty line that ends a block goes with it
            if isempty(strip(line))
                withheld = false
                continue
            end
            # an item of the block; any other line belongs to what follows
            occursin(r"^(\s|-)", line) && continue
            withheld = false
        end
        push!(kept, line)
    end
    return without_home(join(kept, '\n'))
end

"""
    export_metadata_to_toml(
        config,
        host,
        devices,
        filepath;
        loaded_backends = Symbol[],
        toolbox_commit = "unavailable",
        verification = nothing,
        manifest = "unavailable",
        manifest_sha256 = "unavailable",
        timestamp = now(),
    ) -> filepath

Write the provenance sidecar: host fingerprint, including the KernelAbstractions version
and the number of threads its CPU backend runs kernels on (`kernel_threads`), the
`versioninfo()` report of Julia
(without its list of environment variables when `config.record_hostname` is `false`, as
the report of a GPU package then is),
package version, run configuration, accelerator inventory, file name and SHA-256 of the
manifest copy, the table `loaded_packages` from [`loaded_package_versions`](@ref) and,
once the verification has run, its outcome per backend, element type and engine, all
integers in decimal notation.
`timestamp` is the start of the run, so that a rewritten sidecar keeps it. The file is
written to a temporary file in the same directory and renamed over `filepath`, which
replaces it atomically on POSIX file systems, so that an interrupted rewrite leaves the
previous sidecar.
"""
function export_metadata_to_toml(
    config::BenchmarkConfig,
    host::HostInfo,
    devices::AbstractVector,
    filepath::AbstractString;
    loaded_backends::AbstractVector{Symbol} = Symbol[],
    toolbox_commit::AbstractString = "unavailable",
    verification::Union{Nothing, AbstractVector{VerificationOutcome}} = nothing,
    manifest::AbstractString = "unavailable",
    manifest_sha256::AbstractString = "unavailable",
    timestamp::Dates.DateTime = now(),
)
    provenance = Dict{String, Any}(
        "timestamp" => Dates.format(timestamp, "yyyy-mm-ddTHH:MM:SS"),
        "package_version" => string(pkgversion(@__MODULE__)),
        "toolbox_commit" => String(toolbox_commit),
        "manifest" => String(manifest),
        "manifest_sha256" => String(manifest_sha256),
        "versioninfo" => versioninfo_report(; environment = config.record_hostname),
        "hostname" => host.hostname,
        "julia_version" => host.julia_version,
        "julia_commit" => host.julia_commit,
        "os" => host.os,
        "machine" => host.machine,
        "word_size" => host.word_size,
        "cpu_model" => host.cpu_model,
        "physical_cores" => host.physical_cores,
        "logical_threads" => host.logical_threads,
        "topology_source" => host.topology_source,
        "julia_threads" => host.julia_threads,
        "interactive_threads" => host.interactive_threads,
        "gc_threads" => host.gc_threads,
        "blas_library" => host.blas_library,
        "blas_threads" => host.blas_threads,
        "total_memory_bytes" => host.total_memory_bytes,
        "free_memory_bytes" => host.free_memory_bytes,
        "isa_features" => host.isa_features,
        "cpu_frequency_mhz" => collect(host.cpu_frequency_mhz),
        "kernel_abstractions_version" => host.kernel_abstractions_version,
        "kernel_threads" => host.kernel_threads,
        "loaded_accelerator_packages" => String.(loaded_backends),
    )
    sampling = config.sampling
    configuration = Dict{String, Any}(
        "preset" => config.preset,
        "engines" => string.(config.engines),
        "problem_sizes" => config.problem_sizes,
        "target_types" => string.(config.target_types),
        "seed" => config.seed,
        "sampling" => Dict{String, Any}(
            "min_sampling_time_s" => sampling.min_sampling_time_s,
            "min_samples" => sampling.min_samples,
            "max_samples" => sampling.max_samples,
            "max_point_seconds" => sampling.max_point_seconds,
        ),
        "run_cpu" => config.run_cpu,
        "gpu_backend" => string(config.gpu_backend),
        "thread_sweep_ceiling" => string(config.thread_sweep_ceiling),
        "verify_kernels" => config.verify_kernels,
        "verification_size" => config.verification_size,
        "memory_safety_fraction" => config.memory_safety_fraction,
    )
    accelerators = Any[
        Dict{String, Any}(
            "backend" => string(device.name),
            "vendor" => device.vendor_label,
            "device_name" => device.device_name,
            "driver_version" => device.driver_version,
            "compute_units" => device.compute_units,
            "hardware_threads" => device.hardware_threads,
            "core_clock_mhz" => device.core_clock_mhz,
            "total_memory_bytes" => device.total_memory_bytes,
            "max_alloc_bytes" => device.max_alloc_bytes,
            "ka_backend" => backend_label(device.backend),
            "attributes" => device.attributes,
            "fingerprint" =>
                config.record_hostname ? device_fingerprint(device.backend) :
                without_environment(device_fingerprint(device.backend)),
        ) for device in devices
    ]
    payload = Dict{String, Any}(
        "provenance" => provenance,
        "loaded_packages" => loaded_package_versions(),
        "configuration" => configuration,
        "accelerators" => accelerators,
    )
    if verification !== nothing
        entries = Dict{String, Any}[]
        for outcome in verification
            entry = Dict{String, Any}(
                "backend" => outcome.backend,
                "type" => outcome.type,
                "engine" => outcome.engine,
                "status" => outcome.status,
            )
            if outcome.status == "unavailable"
                entry["reason"] = outcome.reason
            else
                entry["bound_ratio"] = outcome.bound_ratio
                entry["max_relative_deviation"] = outcome.max_relative_deviation
            end
            push!(entries, entry)
        end
        payload["verification"] = entries
    end
    # a temporary file renamed over the sidecar: a failed rewrite leaves the earlier one;
    # opened like the other outputs, so that the umask sets its mode
    temporary = tempname(dirname(abspath(filepath)); cleanup = false)
    try
        open(io -> TOML.print(io, payload; sorted = true), temporary, "w")
        Base.rename(temporary, filepath)
    catch
        rm(temporary; force = true)
        rethrow()
    end
    return filepath
end

"""
    safe_filepath(path) -> String

`path` when no file exists there, otherwise the first free one of `stem#1.ext`,
`stem#2.ext`, ...
"""
function safe_filepath(path::AbstractString)
    isfile(path) || return String(path)
    stem, extension = splitext(basename(path))
    directory = dirname(path)
    k = 1
    while true
        candidate = joinpath(directory, "$(stem)#$(k)$(extension)")
        isfile(candidate) || return candidate
        k += 1
    end
end

"""
    repository_commit(dir) -> String

Short commit of the git checkout containing `dir`, suffixed with `-dirty` when the
working tree has modifications; `"unavailable"` without git or outside a repository.
"""
function repository_commit(dir::AbstractString)
    Sys.which("git") === nothing && return "unavailable"
    commit = IOBuffer()
    success(
        pipeline(`git -C $dir rev-parse --short HEAD`; stdout = commit, stderr = devnull),
    ) || return "unavailable"
    status = IOBuffer()
    success(
        pipeline(`git -C $dir status --porcelain`; stdout = status, stderr = devnull),
    ) || return "unavailable"
    revision = String(strip(String(take!(commit))))
    return isempty(strip(String(take!(status)))) ? revision : revision * "-dirty"
end
