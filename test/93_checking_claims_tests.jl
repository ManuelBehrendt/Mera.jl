# ============================================================================
# 93_checking_claims_tests.jl: every code block of docs/src/checking_claims.md runs
# ============================================================================
# The page "Checking Mera's Claims" says that each of its checks returns `true` on the public test
# simulations. This test holds it to that: it runs the page's ```julia blocks in order, in one
# fresh module, as a reviewer would paste them into one session, and every block whose last line
# ends in `# true` must return `true`. A change to Mera that breaks a claim of the paper, or a
# rename that breaks a block, fails here instead of on a reviewer's laptop.
#
# The page calls `download_testdata("name")`; here the call is pointed at the simulations the
# suite already found, so the test never downloads anything: a block that names a simulation the
# suite does not have is skipped. On GitHub this is the largest one, which only the weekly run
# loads. ```julia-repl blocks (installing, running the tests) are not code to run and are skipped.

@testset "checking claims page: every block runs, every check is true" begin
    page = normpath(joinpath(@__DIR__, "..", "docs", "src", "checking_claims.md"))
    needed = ("sedov3d_amr", "sedov3d_grav_part", "clumps3d", "sinks3d", "stromgren3d")

    if !isfile(page)
        @test_skip "docs/src/checking_claims.md not found (run from a full checkout)"
    else
        text = read(page, String)

        @testset "every linked test file exists" begin
            for m in eachmatch(r"/test/(\d\d_[A-Za-z_]+\.jl)\)", text)
                @test isfile(joinpath(@__DIR__, m.captures[1]))
            end
        end

        if !(PUBLIC_AVAILABLE && all(n -> isdir(joinpath(PUBLIC_PATH, n)), needed))
            @info "93_checking_claims_tests: public test simulations not present, blocks skipped"
            @test_skip "public test simulations not present"
        else
            blocks = [String(m.captures[1]) for m in eachmatch(r"```julia\n(.*?)```"s, text)]
            @test length(blocks) >= 15
            call = r"download_testdata\(\"([a-z0-9_]+)\"\)"
            point_to_suite(code) = replace(code, call =>
                s -> replace(s, ")" => "; dir=$(repr(SIMULATION_PATH)), verbose=false)"))
            simulations(code) = [String(m.captures[1]) for m in eachmatch(call, code)]

            session = Module(:ReviewerPage)
            Core.eval(session, :(using Mera))
            old_verbose, old_progress = Mera.verbose_mode, Mera.showprogress_mode
            verbose(false); showprogress(false)
            try
                for (k, code) in enumerate(blocks)
                    absent = filter(name -> !isdir(joinpath(PUBLIC_PATH, name)), simulations(code))
                    if !isempty(absent)
                        @info "93_checking_claims_tests: block $k skipped, it needs $(join(absent, ", "))"
                        @test_skip "block $k: simulation not present"
                        continue
                    end
                    last_line = strip(last(filter(!isempty, strip.(split(code, '\n')))))
                    value = Base.include_string(session, point_to_suite(code), "checking_claims.md, block $k")
                    if occursin(r"# true", last_line)
                        @test value === true
                        value === true || @warn "checking_claims.md block $k is not true" code
                    end
                end
            finally
                verbose(old_verbose); showprogress(old_progress)
            end
        end
    end
end
