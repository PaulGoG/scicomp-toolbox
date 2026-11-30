using <<PKG>>
using Test
using Aqua
using ExplicitImports: check_no_implicit_imports, check_no_stale_explicit_imports

# JET follows the compiler: it runs from the release series this suite was written on,
# and is only installed on the older ones
@static if VERSION >= v"<<STABLE>>"
    using JET: JET
end

@testset "<<PKG>>.jl" begin
    @testset "Static QA" begin
        Aqua.test_all(<<PKG>>)
        @test check_no_implicit_imports(<<PKG>>) === nothing
        @test check_no_stale_explicit_imports(<<PKG>>) === nothing
        @static if VERSION >= v"<<STABLE>>"
            report = JET.report_package(<<PKG>>; target_modules = (<<PKG>>,))
            reports = JET.get_reports(report)
            isempty(reports) || show(stdout, MIME"text/plain"(), report)
            @test isempty(reports)
        end
    end
end
