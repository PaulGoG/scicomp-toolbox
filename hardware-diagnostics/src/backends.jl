# Compute backends: the host CPU and the accelerators whose probe methods the package
# extensions add when their GPU package is loaded in the session.

"""
Backend identifiers accepted by the configuration, mapped to the package that provides
them.
"""
const ACCELERATOR_PACKAGES = Dict{Symbol, Symbol}(
    :cuda => :CUDA,
    :amdgpu => :AMDGPU,
    :metal => :Metal,
    :oneapi => :oneAPI,
)

"""
Versions of each backend package this tool runs on, as half-open intervals
`[low, high)`: the series built on KernelAbstractions 0.10. They repeat the `[compat]`
entries of `Project.toml`, which bind the environment the tool runs in; the package is
still found through the load path, so that one taken from another environment on it is
checked as well. The test suite compares the two.
"""
const ACCELERATOR_VERSIONS = Dict(
    :cuda => (v"6.5", v"7"),
    :amdgpu => (v"2.9", v"3"),
    :metal => (v"1.12", v"2"),
    :oneapi => (v"2.10", v"3"),
)

"""
Versions of KernelAbstractions this tool runs on, as the half-open interval
`[low, high)`, repeating the `[compat]` entry of `Project.toml`. Julia does not hold a
package it loads to `[compat]`: a manifest resolved for an earlier version of the tool
still loads the KernelAbstractions it names. The test suite compares the two.
"""
const KERNEL_ABSTRACTIONS_VERSIONS = (v"0.10.9", v"0.11")

"""
    check_kernel_abstractions_version(version = pkgversion(KernelAbstractions)) -> Nothing

Throw an `ArgumentError` when the KernelAbstractions of the session lies outside
[`KERNEL_ABSTRACTIONS_VERSIONS`](@ref): the CPU backend of the 0.9 series runs the
kernels in another way, and what this tool records about their threads would not hold.
A version counts by its release, as `[compat]` reads it; a package without a version
(`nothing`) passes.
"""
function check_kernel_abstractions_version(
    version::Union{VersionNumber, Nothing} = pkgversion(KernelAbstractions),
)
    version === nothing && return nothing
    low, high = KERNEL_ABSTRACTIONS_VERSIONS
    release = VersionNumber(version.major, version.minor, version.patch)
    low <= release < high && return nothing
    throw(
        ArgumentError(
            "KernelAbstractions $version is loaded, outside the versions this tool runs on ($low up to, not including, $high): the manifest of the environment was resolved for another version of the tool; bring it up to date with Pkg.update() in that environment",
        ),
    )
end

"""
Allowed values of the `gpu_backend` setting.
"""
const BACKEND_NAMES = (:none, :auto, :cuda, :amdgpu, :metal, :oneapi)

"""
    AcceleratorDevice{B <: KernelAbstractions.Backend}

Hardware and runtime profile of one functional accelerator, produced by a package
extension probe. `hardware_threads` is the number of concurrently resident hardware
threads (execution units × threads per unit, or multiprocessors × threads per
multiprocessor); `max_alloc_bytes` is the largest single allocation the runtime
permits (0 when unknown).
"""
struct AcceleratorDevice{B <: KernelAbstractions.Backend}
    name::Symbol
    vendor_label::String
    device_name::String
    driver_version::String
    compute_units::Int
    hardware_threads::Int
    core_clock_mhz::Int
    total_memory_bytes::Int
    max_alloc_bytes::Int
    backend::B
    attributes::Dict{String, String}
end

"""
    probe_accelerator(::Val{name}) -> Union{AcceleratorDevice, Nothing}

Profile of the device that backend `name` runs on, or `nothing` when the backend is not
functional. This fallback answers `nothing`; the package extension of each backend adds
the method for its `Val{name}`.
"""
probe_accelerator(::Val) = nothing

"""
    check_accelerator_version(name::Symbol, version, path::AbstractString) -> Nothing

Throw an `ArgumentError` when the GPU package of the backend `name` was loaded at a
`version` outside [`ACCELERATOR_VERSIONS`](@ref); `path` is where it was found, named
in the message with the home directory written as `~` ([`without_home`](@ref)). The GPU
package belongs in the environment the tool runs in, whose `[compat]` bounds it; one
found elsewhere on the load path is not bound by it, and a series built on another
KernelAbstractions fails in the device probe without saying why. A version counts by its release, as `[compat]`
reads it: a pre-release belongs to the series it leads to. A package without a version
(`nothing`) passes.
"""
function check_accelerator_version(
    name::Symbol,
    version::Union{VersionNumber, Nothing},
    path::AbstractString,
)
    version === nothing && return nothing
    low, high = ACCELERATOR_VERSIONS[name]
    release = VersionNumber(version.major, version.minor, version.patch)
    low <= release < high && return nothing
    package = ACCELERATOR_PACKAGES[name]
    throw(
        ArgumentError(
            "$package $version, found at $(without_home(path)), lies outside the versions this tool runs on ($low up to, not including, $high: the series on KernelAbstractions 0.10); install such a version in the environment the tool runs in, or leave the device out with --gpu-backend none",
        ),
    )
end

"Names of the project file of a package, in the order in which Julia looks for them."
const PROJECT_FILES = ("JuliaProject.toml", "Project.toml")

"""
    project_version(entry::AbstractString, package::AbstractString)
        -> Union{VersionNumber, Nothing}

Version in the project file of `package`, whose entry file is `entry`
(`<package>/src/<Package>.jl`, as `Base.find_package` returns it): the first of
`JuliaProject.toml` and `Project.toml` two directories above the entry file, as Julia
reads them. `nothing` when there is no such file, when it does not parse, when it is the
project of something else (its `name` is not `package`, as for a single source file on
the load path) or when it states no version that parses.
"""
function project_version(entry::AbstractString, package::AbstractString)
    root = dirname(dirname(entry))
    for file in PROJECT_FILES
        project = joinpath(root, file)
        isfile(project) || continue
        parsed = TOML.tryparsefile(project)
        parsed isa TOML.ParserError && return nothing
        get(parsed, "name", nothing) == package || return nothing
        version = get(parsed, "version", nothing)
        return version isa AbstractString ? tryparse(VersionNumber, version) : nothing
    end
    return nothing
end

"""
    load_accelerator_packages(requested::Symbol) -> Vector{Symbol}

Load the GPU packages that serve `requested` (`:auto` tries every backend applicable to
this operating system) when they are installed in the load path, so that their
extensions attach. Returns the backend names whose package was loaded. A backend that
was requested by name but is not installed produces a warning; a package that fails to
load raises the underlying error; a package whose version lies outside
[`ACCELERATOR_VERSIONS`](@ref) throws an `ArgumentError` naming the version and the
directory it was found in. The version is read from the project file of the package
before it is loaded, since a series built on another KernelAbstractions may not load at
all and would say less; it is checked again once the package is loaded. A package the
session holds already is judged by the version it was loaded at. A package that loads
without being listed in the active project produces a warning
([`listed_in_active_project`](@ref)).
"""
function load_accelerator_packages(requested::Symbol)
    requested in BACKEND_NAMES || throw(
        ArgumentError("unknown backend :$requested; allowed: $(join(BACKEND_NAMES, ", "))"),
    )
    requested === :none && return Symbol[]
    candidates =
        requested === :auto ? sort(collect(keys(ACCELERATOR_PACKAGES))) : [requested]
    loaded = Symbol[]
    for name in candidates
        applies_to_os(name) || continue
        package = ACCELERATOR_PACKAGES[name]
        entry = Base.find_package(String(package))
        if entry === nothing
            requested === name &&
                @warn "Requested accelerator backend '$name' but $package is not found on the load path; add it to the environment the tool runs in, one that holds the tool and $package together (README, Accelerator backends)."
            continue
        end
        # a package the session holds already is not loaded again, whatever lies ahead
        # of it on the load path: its own version is checked below
        id = Base.identify_package(String(package))
        (id !== nothing && Base.root_module_exists(id)) || check_accelerator_version(
            name,
            project_version(entry, String(package)),
            dirname(dirname(entry)),
        )
        loaded_module = Base.require(Main, package)
        check_accelerator_version(
            name,
            pkgversion(loaded_module),
            something(pkgdir(loaded_module), "an unknown path"),
        )
        listed_in_active_project(String(package)) ||
            @warn "$package comes from further along the load path, not from the environment the tool runs in: the two are not resolved together, and the [compat] bounds of the tool do not reach it. Put the tool and $package into one environment (README, Accelerator backends)."
        push!(loaded, name)
    end
    return loaded
end

"""
    listed_in_active_project(package::AbstractString) -> Bool

Whether the `[deps]` of the active project list `package`. A package that loads without
being listed there was found further along the load path, in an environment that was
not resolved together with the active one.
"""
function listed_in_active_project(package::AbstractString)
    project = Base.active_project()
    (project === nothing || !isfile(project)) && return false
    parsed = TOML.tryparsefile(project)
    parsed isa TOML.ParserError && return false
    deps = get(parsed, "deps", nothing)
    return deps isa AbstractDict && haskey(deps, package)
end

"""
    applies_to_os(name::Symbol) -> Bool

Whether the backend can exist on this operating system (Metal on macOS only; the
others on any other system).
"""
applies_to_os(name::Symbol) = name === :metal ? Sys.isapple() : !Sys.isapple()

"""
    discover_accelerators(requested::Symbol) -> Vector{AcceleratorDevice}

Functional accelerators found by [`probe_accelerator`](@ref): every backend for
`:auto`, the named one otherwise, none for `:none`. A backend requested by name that is
unavailable produces a warning saying whether its extension is not loaded or the device
is not functional.
"""
function discover_accelerators(requested::Symbol)
    requested in BACKEND_NAMES || throw(
        ArgumentError("unknown backend :$requested; allowed: $(join(BACKEND_NAMES, ", "))"),
    )
    devices = AcceleratorDevice[]
    requested === :none && return devices
    names = requested === :auto ? sort(collect(keys(ACCELERATOR_PACKAGES))) : [requested]
    for name in names
        device = probe_accelerator(Val(name))
        device === nothing || push!(devices, device)
    end
    if requested !== :auto && isempty(devices)
        extension = Symbol(:HardwareDiagnostics, ACCELERATOR_PACKAGES[requested], :Ext)
        reason =
            Base.get_extension(@__MODULE__, extension) === nothing ?
            "its package extension is not loaded" : "the device is not functional"
        @warn "Requested accelerator backend '$requested' is unavailable: $reason."
    end
    return devices
end

"""
    to_device(x::AbstractArray, backend) -> AbstractArray

Copy of `x` living on `backend`. The CPU method returns `x` itself for `Array` input;
package extensions add the device array constructors.
"""
to_device(x::Array, ::CPU) = x
to_device(x::AbstractArray, ::CPU) = Array(x)

"""
    reclaim_device_memory!(backend)

Return cached allocations to the driver between benchmark points. The default runs a
host garbage collection; extensions add the device pool reclaim where the runtime has
one.
"""
function reclaim_device_memory!(::KernelAbstractions.Backend)
    GC.gc(false)
    return nothing
end

"""
    release_device_array!(x::AbstractArray)

Free the device memory of `x` now instead of at its finalizer, so that a point that
fails part-way does not leave its operands allocated. A no-op for host arrays;
extensions add the method of their array type.
"""
release_device_array!(::AbstractArray) = nothing

"""
    track!(allocated::Vector, x) -> x

Record `x` in `allocated` for a later [`release_device_array!`](@ref) and return it.
"""
track!(allocated::Vector, x) = (push!(allocated, x); x)

"""
    device_fingerprint(backend) -> String

Driver, runtime and device inventory as reported by the GPU package's `versioninfo`,
for the provenance sidecar. Empty for the CPU.
"""
device_fingerprint(::KernelAbstractions.Backend) = ""

"""
    backend_label(backend) -> String

Short backend name used in tables and datasets (`"CPU"`, `"oneAPI"`, `"CUDA"`, ...).
"""
backend_label(::CPU) = "CPU"
backend_label(b::KernelAbstractions.Backend) = string(nameof(typeof(b)))

"""
    blas_library_label() -> String

Vendor of the BLAS library loaded through libblastrampoline and its integer interface,
e.g. `"OpenBLAS (ILP64)"`.
"""
function blas_library_label()
    libraries = BLAS.get_config().loaded_libs
    isempty(libraries) && return "unknown"
    library = first(libraries)
    return string(
        blas_vendor(basename(library.libname)),
        " (",
        uppercase(string(library.interface)),
        ")",
    )
end

function blas_vendor(libname::AbstractString)
    lower = lowercase(libname)
    occursin("openblas", lower) && return "OpenBLAS"
    occursin("mkl", lower) && return "MKL"
    occursin("blis", lower) && return "BLIS"
    occursin("accelerate", lower) && return "Apple Accelerate"
    return String(libname)
end

"""
    vendor_blas_label(backend) -> String

Name of the linear algebra library that `mul!` reaches on `backend` for the element
types it supports.
"""
vendor_blas_label(::CPU) = blas_library_label()

"""
Element types for which `mul!` reaches the BLAS-class library on the host and on the
accelerators whose vendor library follows the BLAS type set; the remaining types run
through the generic fallbacks of LinearAlgebra (host) or GPUArrays (device).
"""
const BLAS_ELEMENT_TYPES = (Float32, Float64, ComplexF32, ComplexF64)

"""
    vendor_blas_types(backend) -> Tuple

Element types whose `mul!` reaches the vendor library of `backend`;
`BLAS_ELEMENT_TYPES` by default. Extensions whose library covers a different set
override it (Metal).
"""
vendor_blas_types(::KernelAbstractions.Backend) = BLAS_ELEMENT_TYPES

"""
    library_label(engine::Symbol, backend, ::Type{T}) -> String

Library that executes the benchmark point: the KernelAbstractions kernel, the vendor
library, or the generic fallback for element types the library does not cover.
"""
function library_label(
    engine::Symbol,
    backend::KernelAbstractions.Backend,
    ::Type{T},
) where {T}
    engine === :ka && return "KernelAbstractions naive"
    engine === :ka_tiled && return "KernelAbstractions tiled"
    T in vendor_blas_types(backend) && return vendor_blas_label(backend)
    return backend isa CPU ? "LinearAlgebra generic" : "GPUArrays generic"
end
