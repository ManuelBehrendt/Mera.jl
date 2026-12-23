# 94_sorted_table_tests.jl: the table the RAMSES readers return.
#
# `Mera.sorted_table` replaces `IndexedTables.table(...; pkey, presorted=false)`, which reorders
# whole rows and becomes about ten times slower from 11 columns on. The old call is the oracle:
# names, key, column types and every bit must agree, also the order among equal keys.

using Random

@testset "sorted_table equals IndexedTables.table" begin
    rng = Random.MersenneTwister(94)
    same(a, b) = begin
        ca, cb = Mera.IndexedTables.columns(a), Mera.IndexedTables.columns(b)
        typeof(a) == typeof(b) && a.pkey == b.pkey && keys(ca) == keys(cb) &&
            all(k -> typeof(ca[k]) == typeof(cb[k]) && isequal(ca[k], cb[k]), keys(ca))
    end
    n = 5000
    @testset "$nv values, key $(length(key)) columns" for nv in (1, 6, 7, 14), key in ([:level, :cx, :cy, :cz], [:cx, :cy, :cz])
        # few distinct positions, so many keys are equal; a column between the keys, as with :cpu
        pos = Dict(:level => rand(rng, 6:9, n), :cx => rand(rng, 1:8, n), :cy => rand(rng, 1:8, n), :cz => rand(rng, 1:8, n))
        names = [key[1]; :cpu; key[2:end]; [Symbol("v$i") for i in 1:nv]]
        cols() = AbstractVector[copy(pos[key[1]]), Int32.(1:n), (copy(pos[k]) for k in key[2:end])..., (Float64.((1:n) .* i) for i in 1:nv)...]
        old = Mera.IndexedTables.table(cols()...; names=names, pkey=key, presorted=false)
        for t in (1, 2, 100)
            @test same(Mera.sorted_table(cols()...; names=names, pkey=key, max_threads=t), old)
        end
        # data in order already is left alone
        s = Mera.IndexedTables.columns(old)
        @test same(Mera.sorted_table((copy(c) for c in s)...; names=names, pkey=key), old)
    end
    empty = Mera.sorted_table(Int[], Int[], Int[], Float64[]; names=[:cx, :cy, :cz, :rho], pkey=[:cx, :cy, :cz])
    @test length(empty) == 0 && empty.pkey == [1, 2, 3]
    odd = Mera.sorted_table([2, 1], [1, 1], Union{Missing,Float64}[missing, 3.0], [NaN, -0.0]; names=[:x, :y, :a, :b], pkey=[:x, :y])
    @test isequal(collect(Mera.IndexedTables.select(odd, :a)), [3.0, missing]) && isequal(collect(Mera.IndexedTables.select(odd, :b)), [-0.0, NaN])
end
