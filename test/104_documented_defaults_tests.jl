# 104_documented_defaults_tests.jl: the defaults that the docstrings name are those of the code
# ==================================================================================================
# A docstring with a wrong default misleads people and AI assistants alike, and nothing else notices:
# `velocitydispersion` still named `mu=1.0, Tvar=:T` long after the code had changed to `:auto` and
# `:T_rt`. docs/function_index.jl reads the defaults from the source code, and writes the list
# docs/src/llms-functions.txt from them. Test 88 checks that every keyword is named at all.

include(joinpath(pkgdir(Mera), "docs", "function_index.jl"))

@testset "the defaults in the docstrings are those of the code" begin
    compared, wrong = FunctionIndex.check_documented_defaults()
    isempty(wrong) || @info "Defaults to correct in a docstring:\n  " * join(wrong, "\n  ")
    @test isempty(wrong)
    @test compared > 700                                       # the docstrings are still understood
end

@testset "the list of all functions with their defaults" begin
    file = tempname()
    listed = FunctionIndex.write_index(file)
    lines = readlines(file)
    entry(start) = (i = findfirst(startswith(start), lines);
                    join(lines[i:something(findnext(!startswith("  "), lines, i + 1), length(lines) + 1)-1], '\n'))

    exported = [n for n in names(Mera) if n !== :Mera && getfield(Mera, n) isa Function]
    @test listed >= length(exported) > 100
    @test all(n -> any(startswith(string(n)), lines), exported)

    # one entry for each kind of input, with the defaults that belong to it
    @test occursin("weight=:mass", entry("profile(dataobject"))
    @test occursin("weight=:none", entry("profile(m::DataMapsType"))
    @test occursin("split=true (PartDataType: false)", entry("subregion(data, region)"))
    # a method for cells and for particles belongs to both entries
    @test all(start -> occursin("unit=:standard", entry(start)), ("projection(data", "projection(part::PartDataType"))
    # a keyword that is only handed on is taken from the docstring, one that must be given is in the call
    @test occursin("center=[:bc], range_unit=:kpc", entry("sphere(radius)"))
    @test startswith(entry("clumpfind(obj::HydroPartType, field"), "clumpfind(obj::HydroPartType, field=:rho; threshold, linking_length)")
    # the quantities and the units are there too
    @test any(contains(":jeanslength"), lines) && any(contains(":σlos"), lines) && any(contains("Msol_pc2"), lines)
end
