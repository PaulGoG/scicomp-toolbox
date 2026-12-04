# Tests of the RunProvenance package. Digests are compared with the test vectors of
# FIPS 180-4 and with a digest of the whole file; the recorded commit with the answer of
# the git command line, which the package does not use. Projects and repositories are
# made in mktempdir().

using RunProvenance
using RunProvenance:
    accelerator,
    accelerator_records,
    environment_record,
    git_record,
    host_record,
    input_record,
    julia_record,
    main,
    manifest_path,
    sha256_hex
using Test
using Aqua
using ExplicitImports
# JET follows the compiler: its analysis runs on the release series this suite was
# written on and later, not on the older ones of the CI matrix
@static if VERSION >= v"1.13"
    using JET
end
using SHA: sha256
using TOML: TOML

# Git reads neither the configuration of the user nor that of the system here.
ENV["GIT_CONFIG_GLOBAL"] = Sys.iswindows() ? "NUL" : "/dev/null"
ENV["GIT_CONFIG_NOSYSTEM"] = "1"

const VALUE_TYPES = Union{String, Int64, Bool, Vector{String}, Vector{Dict{String, Any}}}
const VERSIONED_MANIFEST = "Manifest-v$(VERSION.major).$(VERSION.minor).toml"

function git_run(dir::AbstractString, args::AbstractString...)
    argv = collect(args)
    run(
        pipeline(
            `git -C $dir -c user.name=Test -c user.email=test@example.invalid -c init.defaultBranch=main -c commit.gpgsign=false $argv`;
            stdout = devnull,
            stderr = devnull,
        ),
    )
    return nothing
end

head_of(dir) = String(strip(read(`git -C $dir rev-parse HEAD`, String)))
digest(text) = bytes2hex(sha256(text))

"""
    project_directory(files...) -> String

Temporary directory holding `Project.toml` and the given `name => content` files.
"""
function project_directory(files::Pair...)
    dir = realpath(mktempdir())
    write(joinpath(dir, "Project.toml"), "name = \"Run\"\n")
    for (name, content) in files
        mkpath(dirname(joinpath(dir, name)))
        write(joinpath(dir, name), content)
    end
    return dir
end

"Content whose writing fails after one byte, as on a full disk."
struct FailingContent end
Base.write(io::IO, ::FailingContent) = (write(io, "a"); error("no space left"))

function file_with(content)
    path = joinpath(mktempdir(), "input.bin")
    write(path, content)
    return path
end

@testset "RunProvenance" begin
    @testset "Static QA" begin
        Aqua.test_all(RunProvenance)
        @test ExplicitImports.check_no_implicit_imports(RunProvenance) === nothing
        @test ExplicitImports.check_no_stale_explicit_imports(RunProvenance) === nothing
        @test ExplicitImports.check_all_explicit_imports_via_owners(RunProvenance) ===
              nothing
        @static if VERSION >= v"1.13"
            report = JET.report_package(RunProvenance; target_modules = (RunProvenance,))
            reports = JET.get_reports(report)
            isempty(reports) || show(stdout, MIME"text/plain"(), report)
            @test isempty(reports)
        end
    end

    @testset "SHA-256" begin
        # FIPS 180-4, examples of SHA-256
        @test sha256_hex(file_with("")) ==
              "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        @test sha256_hex(file_with("abc")) ==
              "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        @test sha256_hex(
            file_with("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
        ) == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        # longer than any read buffer, with a remainder
        bytes = UInt8[(i * 31) % 251 for i in 1:(3 * 2 ^ 20 + 7)]
        @test sha256_hex(file_with(bytes)) == bytes2hex(sha256(bytes))
    end

    @testset "host and Julia" begin
        host = host_record()
        @test sort!(collect(keys(host))) == [
            "arch",
            "cpu_model",
            "cpu_threads",
            "hostname",
            "machine",
            "os",
            "total_memory_bytes",
        ]
        @test host["hostname"] == gethostname()
        @test host["cpu_threads"] === Sys.CPU_THREADS
        @test host["total_memory_bytes"] === Int64(Sys.total_memory())
        @test host["cpu_model"] == strip(host["cpu_model"]) && !isempty(host["cpu_model"])
        @test (host["os"], host["arch"], host["machine"]) ==
              (string(Sys.KERNEL), string(Sys.ARCH), Sys.MACHINE)

        julia = julia_record()
        @test sort!(collect(keys(julia))) == [
            "blas_libraries",
            "blas_threads",
            "distributed_workers",
            "julia_commit",
            "julia_interactive_threads",
            "julia_threads",
            "julia_version",
            "versioninfo",
        ]
        @test julia["julia_version"] == string(VERSION)
        @test julia["julia_threads"] === Threads.nthreads(:default)
        @test julia["julia_interactive_threads"] === Threads.nthreads(:interactive)
        @test julia["distributed_workers"] === 0
        @test julia["blas_threads"] isa Int && julia["blas_threads"] >= 1
        @test julia["blas_libraries"] isa Vector{String} &&
              !isempty(julia["blas_libraries"])
        @test all(!occursin('/', name) for name in julia["blas_libraries"])
        @test occursin("Julia Version $(VERSION)", julia["versioninfo"])
    end

    @testset "environment" begin
        bare = project_directory()
        project = joinpath(bare, "Project.toml")
        @test manifest_path(project) === nothing
        @test environment_record(project) == Dict("project_file" => "Project.toml")

        resolved = project_directory("Manifest.toml" => "# resolved\n")
        record = environment_record(joinpath(resolved, "Project.toml"))
        @test record == Dict(
            "project_file" => "Project.toml",
            "manifest_file" => "Manifest.toml",
            "manifest_sha256" => digest("# resolved\n"),
        )
        @test manifest_path(joinpath(resolved, "Project.toml")) ==
              joinpath(resolved, "Manifest.toml")
        # a directory stands for its project file
        @test environment_record(resolved) == record

        # Julia takes the manifest of its own version first
        both = project_directory(
            "Manifest.toml" => "# any\n",
            VERSIONED_MANIFEST => "# this version\n",
        )
        record = environment_record(both)
        @test record["manifest_file"] == VERSIONED_MANIFEST
        @test record["manifest_sha256"] == digest("# this version\n")

        named = project_directory("JuliaProject.toml" => "name = \"Run\"\n")
        @test environment_record(named)["project_file"] == "JuliaProject.toml"

        workspace = project_directory(
            "env/Project.toml" => "name = \"Env\"\n",
            "env/Manifest.toml" => "# env\n",
        )
        nested = environment_record(joinpath(workspace, "env"); root = workspace)
        @test nested["project_file"] == "env/Project.toml"
        @test nested["manifest_file"] == "env/Manifest.toml"

        @test_throws ArgumentError environment_record(joinpath(bare, "absent.toml"))
        @test_throws ArgumentError environment_record(mktempdir())
    end

    @testset "git" begin
        root = realpath(mktempdir())
        @test git_record(root) == Dict{String, Any}()
        git_run(root, "init")
        @test git_record(root) == Dict{String, Any}()
        mkpath(joinpath(root, "src"))
        write(joinpath(root, "src", "a.jl"), "a = 1\n")
        git_run(root, "add", "-A")
        git_run(root, "commit", "-m", "feat: first version")
        commit = head_of(root)
        @test length(commit) == 40
        @test git_record(root) == Dict("gitcommit" => commit)
        @test git_record(joinpath(root, "src")) == Dict("gitcommit" => commit)
        # an untracked file leaves the tree clean, a change to a tracked one does not
        write(joinpath(root, "notes.txt"), "x\n")
        @test git_record(root)["gitcommit"] == commit
        write(joinpath(root, "src", "a.jl"), "a = 2\n")
        @test git_record(root)["gitcommit"] == commit * "-dirty"
        git_run(root, "commit", "-am", "fix: value")
        @test git_record(root)["gitcommit"] == head_of(root) != commit
        # a new file counts once it is staged
        git_run(root, "add", "notes.txt")
        @test git_record(root)["gitcommit"] == head_of(root) * "-dirty"
    end

    @testset "inputs" begin
        root = project_directory("data/catalogue.csv" => "id,mass\n1,1.4\n")
        record = input_record(joinpath(root, "data", "catalogue.csv"); root)
        @test record == Dict(
            "path" => "data/catalogue.csv",
            "bytes" => 14,
            "sha256" => digest("id,mass\n1,1.4\n"),
        )
        outside = file_with("abc")
        @test startswith(input_record(outside; root)["path"], "../")
        @test_throws "absent.csv" input_record(joinpath(root, "absent.csv"); root)
        @test_throws ArgumentError input_record(joinpath(root, "data"); root)
    end

    @testset "provenance" begin
        root = project_directory(
            "Manifest.toml" => "# resolved\n",
            "data/catalogue.csv" => "id,mass\n1,1.4\n",
        )
        git_run(root, "init")
        git_run(root, "add", "-A")
        git_run(root, "commit", "-m", "feat: first version")
        input = joinpath(root, "data", "catalogue.csv")
        record = provenance(; project = joinpath(root, "Project.toml"), inputs = [input])
        @test record isa Dict{String, Any}
        @test all(value isa VALUE_TYPES for value in values(record))
        for part in (host_record(), environment_record(root), git_record(root))
            @test all(record[key] == value for (key, value) in part)
        end
        @test record["julia_version"] == string(VERSION)
        @test record["gitcommit"] == head_of(root)
        @test record["manifest_sha256"] == digest("# resolved\n")
        @test occursin(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$", record["timestamp_utc"])
        @test record["inputs"] == [input_record(input; root)]
        @test record["accelerators"] == Dict{String, Any}[]
        expected = union(
            keys(host_record()),
            keys(julia_record()),
            ["project_file", "manifest_file", "manifest_sha256", "gitcommit"],
            ["timestamp_utc", "inputs", "accelerators"],
        )
        @test sort!(collect(keys(record))) == sort!(collect(expected))
        # the record survives TOML
        @test TOML.parse(sprint(io -> TOML.print(io, record; sorted = true))) == record

        # a directory as project is also the root; inputs may be any iterable
        by_directory = provenance(; project = root, inputs = (input,))
        @test by_directory["project_file"] == "Project.toml"
        @test by_directory["inputs"][1]["path"] == "data/catalogue.csv"
        # one path given as a string is one input
        @test provenance(; project = root, inputs = input)["inputs"] == record["inputs"]
        # another root moves every relative path; a root above the repository, in none
        # itself, keeps the commit of the repository that holds the project
        above = provenance(; project = root, root = dirname(root), inputs = [input])
        @test above["project_file"] == basename(root) * "/Project.toml"
        @test above["inputs"][1]["path"] == basename(root) * "/data/catalogue.csv"
        @test above["gitcommit"] == head_of(root)
        @test !haskey(above, "untracked_sources")
        @test git_record(dirname(root)) == Dict{String, Any}()
        @test git_record(dirname(root); project = joinpath(root, "Project.toml")) ==
              Dict("gitcommit" => head_of(root))
        # a project file the repository does not track is named relative to that root
        mkpath(joinpath(root, "analysis"))
        write(joinpath(root, "analysis", "Project.toml"), "name = \"Analysis\"\n")
        nested = provenance(; project = joinpath(root, "analysis"), root = dirname(root))
        @test nested["gitcommit"] == head_of(root)
        @test nested["untracked_sources"] == [basename(root) * "/analysis/Project.toml"]
        rm(joinpath(root, "analysis"); recursive = true)
        # a root in a repository of its own keeps that repository
        other = realpath(mktempdir())
        git_run(other, "init")
        write(joinpath(other, "notes.txt"), "n\n")
        git_run(other, "add", "-A")
        git_run(other, "commit", "-m", "docs: notes")
        elsewhere = provenance(; project = root, root = other)
        @test elsewhere["gitcommit"] == head_of(other)
        @test elsewhere["gitcommit"] != head_of(root)

        # review rp-011 (2026-12-05). The commit is never that of a repository which
        # neither holds the root nor lies below it: an environment kept in a repository
        # of its own, with the root in no repository, gives the run no commit
        shared = project_directory()
        git_run(shared, "init")
        git_run(shared, "add", "-A")
        git_run(shared, "commit", "-m", "chore: environment")
        nowhere = realpath(mktempdir())
        apart = provenance(; project = shared, root = nowhere)
        @test !haskey(apart, "gitcommit")
        @test !haskey(apart, "untracked_sources")
        @test git_record(nowhere; project = joinpath(shared, "Project.toml")) ==
              Dict{String, Any}()
        # a project file reached through a link from outside the root: the file itself
        # lies below the root, and its repository is taken
        link = joinpath(realpath(mktempdir()), "linked.toml")
        symlink(joinpath(root, "Project.toml"), link)
        linked = provenance(; project = link, root = dirname(root))
        @test linked["gitcommit"] == head_of(root)
        @test linked["project_file"] == basename(root) * "/Project.toml"
        # a root that is a repository without a commit, or a bare one, still leaves the
        # commit to the repository below it
        workspace = realpath(mktempdir())
        git_run(workspace, "init")
        inner = joinpath(workspace, "code")
        mkpath(inner)
        write(joinpath(inner, "Project.toml"), "name = \"Code\"\n")
        git_run(inner, "init")
        git_run(inner, "add", "-A")
        git_run(inner, "commit", "-m", "feat: code")
        unborn = provenance(; project = inner, root = workspace)
        @test unborn["gitcommit"] == head_of(inner)
        # sources below the root that the commit does not hold are named: a script of
        # the workspace outside the repository of the code; one outside the root is not
        mkpath(joinpath(workspace, "utilities"))
        script = joinpath(workspace, "utilities", "run.jl")
        write(script, "println(1)\n")
        far = joinpath(realpath(mktempdir()), "far.jl")
        write(far, "println(2)\n")
        sourced = git_record(
            workspace;
            sources = [joinpath(inner, "Project.toml"), script, far],
            project = joinpath(inner, "Project.toml"),
        )
        @test sourced == Dict(
            "gitcommit" => head_of(inner),
            "untracked_sources" => ["utilities/run.jl"],
        )
        # with the root inside the repository nothing changes: a source outside the
        # repository lies outside the root as well and is passed over
        @test git_record(inner; sources = [script, far]) ==
              Dict("gitcommit" => head_of(inner))
        # a project file outside the root never opens a second repository
        @test git_record(nowhere; project = joinpath(inner, "Project.toml")) ==
              Dict{String, Any}()
        # for a dictionary that DrWatson tags itself
        untagged = provenance(; project = root, git = false)
        @test !haskey(untagged, "gitcommit")
        @test sort!(collect(keys(untagged))) ==
              sort!(setdiff(collect(expected), ["gitcommit"]))
        @test_throws ArgumentError provenance(; project = root, inputs = ["absent.csv"])

        # the active project, without arguments
        active = provenance()
        @test active["inputs"] == Dict{String, Any}[]
        @test active["project_file"] == basename(Base.active_project())
    end

    @testset "accelerators" begin
        # no backend package is loaded in this environment
        @test accelerator(Val(:cuda)) === nothing
        @test accelerator(Val(:unknown)) === nothing
        @test accelerator_records() == Dict{String, Any}[]
    end

    @testset "no active project" begin
        # a session whose load path holds the module but no project: 0 when provenance()
        # throws an ArgumentError, 3 when the session has a project after all
        packages = mktempdir()
        mkpath(joinpath(packages, "RunProvenance", "src"))
        cp(
            pathof(RunProvenance),
            joinpath(packages, "RunProvenance", "src", "RunProvenance.jl"),
        )
        code = """
            using RunProvenance
            Base.active_project() === nothing || exit(3)
            try
                provenance()
            catch err
                exit(err isa ArgumentError ? 0 : 4)
            end
            exit(5)
            """
        environment = copy(ENV)
        environment["JULIA_LOAD_PATH"] =
            join([packages, "@stdlib"], Sys.iswindows() ? ';' : ':')
        delete!(environment, "JULIA_PROJECT")
        command = setenv(`$(Base.julia_cmd()) --startup-file=no -e $code`, environment)
        @test run(ignorestatus(command)).exitcode == 0
    end

    @testset "writing" begin
        record = provenance(; project = project_directory())
        dir = mktempdir()
        path = joinpath(dir, "provenance.toml")
        @test write_provenance(path, record) == abspath(path)
        @test TOML.parsefile(path) == record
        text = read(path, String)
        @test issorted(first.(split.(filter(contains(" = "), split(text, '\n')), " = ")))
        @test_throws "provenance.toml" write_provenance(path, Dict("a" => 1))
        @test read(path, String) == text
        @test_throws ArgumentError write_provenance(
            joinpath(dir, "absent", "p.toml"),
            record,
        )
    end

    @testset "manifest snapshot" begin
        project = project_directory(VERSIONED_MANIFEST => "# this version\n")
        dir = mktempdir()
        copy = snapshot_manifest(dir; project)
        @test copy == joinpath(dir, VERSIONED_MANIFEST)
        @test read(copy, String) == "# this version\n"
        @test snapshot_manifest(dir; project = joinpath(project, "Project.toml")) == copy
        other = project_directory(VERSIONED_MANIFEST => "# another\n")
        @test_throws ArgumentError snapshot_manifest(dir; project = other)
        @test read(copy, String) == "# this version\n"
        @test snapshot_manifest(mktempdir(); project = project_directory()) === nothing
        @test_throws ArgumentError snapshot_manifest(joinpath(dir, "absent"); project)
    end

    @testset "command line" begin
        root = project_directory("data/a.csv" => "1\n", "data/b.csv" => "2\n")
        output(args) =
            (io = IOBuffer(); record = main(args; io); (record, String(take!(io))))
        a, b = joinpath(root, "data", "a.csv"), joinpath(root, "data", "b.csv")
        record, text = output(["--project", root, "--input", a, "--input", b])
        @test TOML.parse(text) == record
        @test [entry["path"] for entry in record["inputs"]] == ["data/a.csv", "data/b.csv"]
        @test record["project_file"] == "Project.toml"
        record, _ =
            output(["--project", joinpath(root, "Project.toml"), "--root", dirname(root)])
        @test record["project_file"] == basename(root) * "/Project.toml"
        # the project of the working directory
        record, _ = cd(() -> output(String[]), joinpath(root, "data"))
        @test record["project_file"] == "Project.toml"

        out = joinpath(mktempdir(), "provenance.toml")
        record, text = output(["--project", root, "--out", out])
        @test occursin("Provenance written to", text) && occursin(out, text)
        @test TOML.parsefile(out) == record
        @test_throws ArgumentError main(["--project", root, "--out", out]; io = devnull)

        _, usage = output(["--help"])
        @test occursin("run-provenance", usage) && occursin("--input", usage)
        @test_throws ArgumentError main(["--colour"]; io = devnull)
        @test_throws ArgumentError main(["--input"]; io = devnull)
        @test_throws ArgumentError main(["--project", root, "extra"]; io = devnull)
        @test_throws ArgumentError main(
            ["--project", joinpath(root, "absent")];
            io = devnull,
        )
        empty = mktempdir()
        if Base.current_project(empty) === nothing
            @test_throws "no project found" cd(() -> main(String[]; io = devnull), empty)
        end
    end

    @testset "review of the first round" begin
        function repository(files::Pair...)
            root = project_directory(".gitignore" => "scratch/\n", files...)
            git_run(root, "init")
            git_run(root, "add", "-A")
            git_run(root, "commit", "-m", "feat: first version")
            return root
        end

        # a project named by its bare file name is still found in its repository
        root = repository()
        cd(root) do
            @test RunProvenance.default_root("Project.toml") == root
            record = provenance(; project = "Project.toml")
            @test record["gitcommit"] == head_of(root)
            @test record["project_file"] == "Project.toml"
        end

        # without the session of the caller
        plain = provenance(; project = root, session = false)
        expected = union(
            keys(host_record()),
            ["project_file", "gitcommit", "timestamp_utc", "inputs"],
        )
        @test sort!(collect(keys(plain))) == sort!(collect(expected))
        @test isempty(intersect(keys(plain), keys(julia_record())))
        # the command line describes a project, not the session of the tool
        io = IOBuffer()
        printed = main(["--project", root]; io)
        @test printed == TOML.parse(String(take!(io)))
        @test sort!(collect(keys(printed))) == sort!(collect(expected))

        # code that the recorded commit does not hold
        mkpath(joinpath(root, "scripts"))
        script = joinpath(root, "scripts", "new.jl")
        write(script, "x = 1\n")
        mkpath(joinpath(root, "scratch"))
        ignored = joinpath(root, "scratch", "Project.toml")
        write(ignored, "name = \"Scratch\"\n")
        tracked = joinpath(root, "Project.toml")
        @test git_record(root; sources = [tracked]) == Dict("gitcommit" => head_of(root))
        sources = [
            script,
            ignored,
            tracked,
            joinpath(root, "absent.jl"),
            file_with("abc"),
            script,
        ]
        @test git_record(root; sources) == Dict(
            "gitcommit" => head_of(root),
            "untracked_sources" => ["scripts/new.jl", "scratch/Project.toml"],
        )
        scratch = provenance(; project = joinpath(root, "scratch"))
        @test scratch["gitcommit"] == head_of(root)
        @test scratch["untracked_sources"] == ["Project.toml"]
        @test !haskey(provenance(; project = root), "untracked_sources")
        # once staged, the script is a change to the tree instead
        git_run(root, "add", "scripts/new.jl")
        @test git_record(root; sources = [script]) ==
              Dict("gitcommit" => head_of(root) * "-dirty")

        # a record that TOML cannot print leaves no file to block the next attempt
        path = joinpath(mktempdir(), "provenance.toml")
        @test_throws Exception write_provenance(path, Dict("a" => 1, "b" => nothing))
        @test !ispath(path)
        @test write_provenance(path, Dict("a" => 1)) == path
        @test read(path, String) == "a = 1\n"

        # paths through a symbolic link are those of the directory it names
        if !Sys.iswindows()
            linked = repository("data/x.csv" => "1\n")
            link = joinpath(mktempdir(), "link")
            symlink(linked, link)
            record = cd(() -> provenance(; project = link, inputs = ["data/x.csv"]), linked)
            @test record["inputs"][1]["path"] == "data/x.csv"
            @test record["project_file"] == "Project.toml"
            @test record["gitcommit"] == head_of(linked)
        end

        # the manifest Julia resolves: of the workspace for a member, or the one named
        workspace = project_directory(
            "Manifest.toml" => "# of the workspace\n",
            "env/Project.toml" => "name = \"Env\"\n",
        )
        write(
            joinpath(workspace, "Project.toml"),
            "name = \"Run\"\n\n[workspace]\nprojects = [\"env\"]\n",
        )
        member = environment_record(joinpath(workspace, "env"))
        @test member["project_file"] == "Project.toml"
        @test member["manifest_file"] == "../Manifest.toml"
        @test member["manifest_sha256"] == digest("# of the workspace\n")
        named = project_directory("Manifest.toml" => "# default\n", "M.toml" => "# named\n")
        write(joinpath(named, "Project.toml"), "name = \"Run\"\nmanifest = \"M.toml\"\n")
        @test environment_record(named)["manifest_file"] == "M.toml"
        @test environment_record(named)["manifest_sha256"] == digest("# named\n")

        # a root that is no directory
        @test_throws "root" environment_record(named; root = joinpath(named, "absent"))
        @test_throws "root" input_record(
            joinpath(named, "M.toml");
            root = joinpath(named, "M.toml"),
        )
    end

    @testset "review of the second round" begin
        function repository(files::Pair...)
            root = project_directory(files...)
            git_run(root, "init")
            git_run(root, "add", "-A")
            git_run(root, "commit", "-m", "feat: first version")
            return root
        end

        # sources that the status query of the repository does not see or that begin
        # with two dots
        root = repository()
        nested = joinpath(root, "sub")
        mkpath(nested)
        git_run(nested, "init")
        write(joinpath(nested, "Project.toml"), "name = \"Sub\"\n")
        mkpath(joinpath(root, "..dir"))
        write(joinpath(root, "..dir", "run.jl"), "x = 1\n")
        sources = [joinpath(nested, "Project.toml"), joinpath(root, "..dir", "run.jl")]
        @test git_record(root; sources)["untracked_sources"] ==
              ["sub/Project.toml", "..dir/run.jl"]

        # the script that runs, also after the working directory has changed
        root = repository()
        mkpath(joinpath(root, "scripts"))
        write(
            joinpath(root, "scripts", "run.jl"),
            """
            using RunProvenance
            cd(mktempdir())
            record = provenance(; project = $(repr(root)))
            print(join(get(record, "untracked_sources", String[]), ","))
            """,
        )
        environment = dirname(Base.active_project())
        command = `$(Base.julia_cmd()) --startup-file=no --project=$environment scripts/run.jl`
        @test read(Cmd(command; dir = root), String) == "scripts/run.jl"
        # a caller that is not the run names no script
        script = joinpath(root, "scripts", "run.jl")
        before = RunProvenance.PROGRAM[]
        try
            RunProvenance.PROGRAM[] = script
            @test provenance(; project = root)["untracked_sources"] == ["scripts/run.jl"]
            @test !haskey(
                provenance(; project = root, session = false),
                "untracked_sources",
            )
            off = provenance(; project = root, git = false)
            @test !haskey(off, "gitcommit") && !haskey(off, "untracked_sources")
        finally
            RunProvenance.PROGRAM[] = before
        end

        # a link to the project file from outside the repository
        if !Sys.iswindows()
            link = joinpath(realpath(mktempdir()), "p.toml")
            symlink(joinpath(root, "Project.toml"), link)
            record = provenance(; project = link)
            @test record["project_file"] == "Project.toml"
            @test record["gitcommit"] == head_of(root)
        end

        # a bare repository holds no work tree to describe
        bare = joinpath(realpath(mktempdir()), "bare.git")
        git_run(root, "clone", "--bare", root, bare)
        @test git_record(bare) == Dict{String, Any}()

        # a change staged and then undone in the work tree is still a change
        write(joinpath(root, "Project.toml"), "name = \"Run\"\nversion = \"2\"\n")
        git_run(root, "add", "Project.toml")
        write(joinpath(root, "Project.toml"), "name = \"Run\"\n")
        @test git_record(root)["gitcommit"] == head_of(root) * "-dirty"

        # a write that fails after the file was created leaves nothing behind
        path = joinpath(mktempdir(), "provenance.toml")
        @test_throws ErrorException RunProvenance.write_new(path, FailingContent())
        @test !ispath(path)
        @test write_provenance(path, Dict("a" => 1)) == path

        # a relative project file gives an absolute manifest
        resolved = project_directory("Manifest.toml" => "# resolved\n")
        @test cd(() -> manifest_path("Project.toml"), resolved) ==
              joinpath(resolved, "Manifest.toml")
        @test host_record()["total_memory_bytes"] isa Int64
    end

    @testset "review of the third round" begin
        function repository(files::Pair...)
            root = project_directory(files...)
            git_run(root, "init")
            git_run(root, "add", "-A")
            git_run(root, "commit", "-m", "feat: first version")
            return root
        end
        environment = dirname(Base.active_project())
        julia = `$(Base.julia_cmd()) --startup-file=no --project=$environment`

        # a write cut short by the file system, here a limit on the file size, raises an
        # error and leaves no file
        if Sys.islinux() && Sys.which("bash") !== nothing
            path = joinpath(realpath(mktempdir()), "short.toml")
            code = """
            using RunProvenance
            try
                RunProvenance.write_new(ARGS[1], repeat("a", 4096))
                print("written")
            catch err
                print(nameof(typeof(err)))
            end
            """
            limited = `bash -c "trap '' XFSZ; ulimit -f 1; exec \"\$0\" \"\$@\"" $julia -e $code $path`
            @test read(limited, String) == "ErrorException"
            @test !ispath(path)
        end

        # an existing file is refused, unchanged, and no temporary file is left beside it
        directory = realpath(mktempdir())
        path = joinpath(directory, "provenance.toml")
        write(path, "a = 1\n")
        @test_throws ArgumentError RunProvenance.write_new(path, "b = 2\n")
        @test read(path, String) == "a = 1\n"
        @test readdir(directory) == ["provenance.toml"]
        RunProvenance.write_new(joinpath(directory, "second.toml"), UInt8[0x61, 0x0a])
        @test read(joinpath(directory, "second.toml"), String) == "a\n"
        @test readdir(directory) == ["provenance.toml", "second.toml"]

        # in a system image the package is initialised before Julia reads the name of
        # the script: the name is then taken at the first record
        root = repository()
        mkpath(joinpath(root, "scripts"))
        write(
            joinpath(root, "scripts", "run.jl"),
            """
            using RunProvenance
            RunProvenance.PROGRAM[] = ""
            record = provenance(; project = $(repr(root)))
            print(join(get(record, "untracked_sources", String[]), ","))
            """,
        )
        @test read(Cmd(`$julia scripts/run.jl`; dir = root), String) == "scripts/run.jl"

        # a project file in the repository that links to an environment kept outside it:
        # the root stays in the repository, which gives the commit
        if !Sys.iswindows()
            root = repository()
            outside = project_directory()
            mkpath(joinpath(root, "env"))
            symlink(
                joinpath(outside, "Project.toml"),
                joinpath(root, "env", "Project.toml"),
            )
            git_run(root, "add", "-A")
            git_run(root, "commit", "-m", "feat: linked environment")
            record = provenance(; project = joinpath(root, "env", "Project.toml"))
            @test record["gitcommit"] == head_of(root)
            @test record["project_file"] == "Project.toml"
            @test !haskey(record, "untracked_sources")
        end
    end
end
