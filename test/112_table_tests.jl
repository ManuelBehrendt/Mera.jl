# ============================================================================
# 112_table_tests.jl: the table behind `gas.data`
# ============================================================================
# Up to version 1.13 the package IndexedTables made this table. The module Mera.IndexedTables does the same, so scripts
# and files from before stay good. The values in `expected` below were computed with the package, version 1.0.1.

module _TableTests

using Mera, Mera.IndexedTables, Test
const IT = Mera.IndexedTables
const JLD2 = Mera.JLD2

t = table((a=Int32[2, 1, 2, 1, 3, 1, 2, 3, 1], b=[1, 2, 1, 1, 2, 2, 3, 1, 2],
           c=[0.5, NaN, -0.0, 2.5, 1.5, -1.0, 0.0, Inf, 0.5], d=["r", "q", "p", "r", "q", "p", "r", "q", "p"]); pkey=(:a, :b))
a, b, c, d = columns(t)
mask = [true, false, true, true, false, false, true, false, true]

holds(t, cols, key) = isequal(columns(t), cols) && map(eltype, columns(t)) == map(eltype, cols) && pkeynames(t) == key

# a result, its columns, and its key
expected = [
    t => ((a=Int32[1, 1, 1, 1, 2, 2, 2, 3, 3], b=[1, 2, 2, 2, 1, 1, 3, 1, 2], c=[2.5, NaN, -1.0, 0.5, 0.5, -0.0, 0.0, Inf, 1.5], d=["r", "q", "p", "p", "r", "p", "r", "q", "q"]), (:a, :b)),
    # a selection is sorted by the columns of the key that it has
    select(t, (:b, :c)) => ((b=[1, 1, 1, 1, 2, 2, 2, 2, 3], c=[2.5, 0.5, -0.0, Inf, NaN, -1.0, 0.5, 1.5, 0.0]), (:b,)),
    select(t, (:c, :a)) => ((c=c, a=a), (:a,)),
    select(t, (:c, :d)) => ((c=c, d=d), ()),
    select(t, (:n => :b, :d)) => ((n=[1, 1, 1, 1, 2, 2, 2, 2, 3], d=["r", "r", "p", "q", "q", "p", "p", "q", "r"]), (:n,)),
    select(t, (:a, :c => :c => abs)) => ((a=a, c=[2.5, NaN, 1.0, 0.5, 0.5, 0.0, 0.0, Inf, 1.5]), (:a,)),
    select(t, Not(:b)) => ((a=a, c=c, d=d), (:a,)),
    select(t, r"^[ad]") => ((a=a, d=d), (:a,)),
    select(t, Integer) => ((a=a, b=b), (:a, :b)),
    # new values in a column of the key: the rows are sorted again
    transform(t, :b => [3, 2, 1, 3, 2, 1, 3, 2, 1]) => ((a=a, b=[1, 2, 3, 3, 1, 2, 3, 1, 2], c=[-1.0, NaN, 2.5, 0.5, -0.0, 0.5, 0.0, 1.5, Inf], d=["p", "q", "r", "p", "p", "r", "r", "q", "q"]), (:a, :b)),
    transform(t, :e => :b => x -> 2x, :f => (:e, :a) => r -> r.e + r.a) => ((; a, b, c, d, e=[2, 4, 4, 4, 2, 2, 6, 2, 4], f=[3, 5, 5, 5, 4, 4, 8, 5, 7]), (:a, :b)),
    insertcols(t, 2, :w => 1:9) => ((a=a, w=1:9, b=b, c=c, d=d), (:a, :b)),
    rename(t, :b => :z) => ((a=a, z=b, c=c, d=d), (:a, :z)),
    reindex(t, :d) => ((d=["p", "p", "p", "q", "q", "q", "r", "r", "r"], a=Int32[1, 1, 2, 1, 3, 3, 1, 2, 2], b=[2, 2, 1, 2, 1, 2, 1, 1, 3], c=[-1.0, 0.5, -0.0, NaN, Inf, 1.5, 2.5, 0.5, 0.0]), (:d,)),
    filter((:b, :c) => (r -> r.b == 2 && r.c > 0), t) => ((a=Int32[1, 3], b=[2, 2], c=[0.5, 1.5], d=["p", "q"]), (:a, :b)),
    filter((:a => ==(1), :d => ==("p")), t) => ((a=Int32[1, 1], b=[2, 2], c=[-1.0, 0.5], d=["p", "p"]), (:a, :b)),
    t[mask] => ((a=Int32[1, 1, 1, 2, 3], b=[1, 2, 2, 3, 2], c=[2.5, -1.0, 0.5, 0.0, 1.5], d=["r", "p", "p", "r", "q"]), (:a, :b)),
    t[2:4] => ((a=Int32[1, 1, 1], b=[2, 2, 2], c=[NaN, -1.0, 0.5], d=["q", "p", "p"]), (:a, :b)),
    # rows with equal values keep their order
    sort(t, :c) => ((a=Int32[1, 2, 2, 1, 2, 3, 1, 3, 1], b=[2, 1, 3, 2, 1, 2, 1, 1, 2], c=[-1.0, -0.0, 0.0, 0.5, 0.5, 1.5, 2.5, Inf, NaN], d=["p", "p", "r", "p", "r", "q", "r", "q", "q"]), ()),
    sort(t, :c; rev=true) => ((a=Int32[1, 3, 1, 3, 1, 2, 2, 2, 1], b=[2, 1, 1, 2, 2, 1, 3, 1, 2], c=[NaN, Inf, 2.5, 1.5, 0.5, 0.5, 0.0, -0.0, -1.0], d=["q", "q", "r", "q", "p", "r", "r", "p", "p"]), ()),
    sort(t, (:d, :b)) => ((a=Int32[2, 1, 1, 3, 1, 3, 1, 2, 2], b=[1, 2, 2, 1, 2, 2, 1, 1, 3], c=[-0.0, -1.0, 0.5, Inf, NaN, 1.5, 2.5, 0.5, 0.0], d=["p", "p", "p", "q", "q", "q", "r", "r", "r"]), ()),
    sort(t, :d; select=(:d, :c)) => ((d=["p", "p", "p", "q", "q", "q", "r", "r", "r"], c=[-1.0, 0.5, -0.0, NaN, Inf, 1.5, 2.5, 0.5, 0.0]), ()),
    map(r -> (p=r.a + r.b, q=r.c > 0), t) => ((p=[2, 3, 3, 3, 3, 3, 5, 4, 5], q=Bool[1, 0, 0, 1, 1, 0, 0, 1, 1]), ()),
]

@testset "tables" begin
    @testset "the results of the package" begin
        @test all(holds(result, values...) for (result, values) in expected)
        @test map(r -> r.b, t; select=(:b, :d)) == b
        @test reduce(max, t; select=:b) == 3
        @test reduce((lo=min, hi=max), t; select=:b) == (lo=1, hi=3)
        shown(t, size) = sprint(show, t; context=:displaysize => size)
        @test shown(t, (24, 80)) == """
            Table with 9 rows, 4 columns:
            a  b  c     d
            ───────────────
            1  1  2.5   "r"
            1  2  NaN   "q"
            1  2  -1.0  "p"
            1  2  0.5   "p"
            2  1  0.5   "r"
            2  1  -0.0  "p"
            2  3  0.0   "r"
            3  1  Inf   "q"
            3  2  1.5   "q\""""
        @test shown(t, (24, 14)) == """
            Table with 9 rows, 4 columns:
            Columns:
            #  colname  type
            ───────────────────
            1  a        Int32
            2  b        Int64
            3  c        Float64
            4  d        String"""
        @test shown(table((x=1:40, y=(1:40) .^ 2 ./ 8)), (14, 60)) == """
            Table with 40 rows, 2 columns:
            x   y
            ───────────
            1   0.125
            2   0.5
            3   1.125
            4   2.0
            ⋮
            38  180.5
            39  190.125
            40  200.0"""
    end

    @testset "vectors are shared, not copied, and never changed" begin
        given = (x=[3, 1, 2], y=[0.3, 0.1, 0.2])
        @test columns(table(given; copy=false), :y) === given.y !== columns(table(given), :y)
        @test columns(table(given; pkey=:x, copy=false)) == (x=[1, 2, 3], y=[0.1, 0.2, 0.3])
        @test given == (x=[3, 1, 2], y=[0.3, 0.1, 0.2])
        @test select(t, :c) === column(t, :c) === rows(t, 3) === t.columns.c === c
        @test columns(transform(t, :e => mask)).c === c
        @test parent(columns(view(t, mask)).c) === c
        # `columns` and `rows` keep the order of the table, also without the first column of its key
        @test columns(t, (:b, :c)).b === b && rows(t, (:b, :c))[2].b == 2
    end

    @testset "rows" begin
        @test length(t) == lastindex(t) == 9 && ncols(t) == 4 && colnames(t) == (:a, :b, :c, :d)
        @test propertynames(t) == (:columns, :pkey) && propertynames(t.columns) == colnames(t)
        @test t[1] === first(t) === rows(t)[1] && t[end].d == "q" && eltype(t) == typeof(t[1])
        @test [r.b for r in t] == b && collect(pkeys(t))[end] == (a=3, b=2)
        @test isempty(pkeynames(t[[3, 1, 2]])) && t[[3, 1, 2]].columns.d == ["p", "r", "q"]        # not sorted: no key
        @test isequal(t, copy(t)) && t != copy(t) && hash(t) == hash(copy(t))                      # NaN != NaN
        # the second condition is asked only where the first one holds
        @test length(filter((:c => isfinite, :c => x -> isfinite(x) || error("asked")), t)) == 7
        # an answer that is neither true nor false is an error, not a row less
        gaps = table((x=[1, missing],))
        @test_throws TypeError filter(r -> r.x == 1, gaps)
        @test_throws TypeError filter((r -> true, :x => ==(1)), gaps)
        @test length(filter(r -> false, t)) == 0 && isempty(map(r -> r.a, t[1:0]))
        @test colnames(table([1, 2], [3, 4])) == (1, 2) && select(table([1, 2], [3, 4]), 2) == [3, 4]
    end

    @testset "other sources" begin
        @test isequal(table([row for row in t]; pkey=(:a, :b)), t) && isequal(table(rows(t); pkey=(:a, :b)), t)
        @test columns(table([(1, "x"), (2, "y")])) == ([1, 2], ["x", "y"])
        @test isequal(columns(table([(p=1,), (p=missing,)])).p, [1, missing])
        @test IT.Tables.istable(t) && IT.Tables.columntable(t) === columns(t)
        @test isequal(table(IT.Tables.dictcolumntable(t)), select(t, Not(())))
    end

    @testset "mistakes are named" begin
        said(f) = try f(); "" catch e; sprint(showerror, e) end
        @test occursin("no column :rho, it has :a, :b, :c, :d", said(() -> select(t, :rho)))
        for wrong in (() -> select(t, (:a, :rho)), () -> select(t, 5), () -> select(t, r"^v"), () -> rename(t, :rho => :z),
                      () -> insertcols(t, 1, :a => b), () -> table((x=[1],); pkey=:y), () -> table(NamedTuple()))
            @test_throws ArgumentError wrong()
        end
        for wrong in (() -> table((x=[1], y=[1, 2])), () -> transform(t, :e => [1]), () -> t[[mask; true]])
            @test_throws DimensionMismatch wrong()
        end
    end

    @testset "files" begin
        # Mera 1.12 and 1.13 read new files, because they know types with these names and fields
        names = Set{String}()
        noted(file, name, params) = (push!(names, name); JLD2.default_typemap(file, name, params))
        mktempdir() do dir
            file = joinpath(dir, "table.jld2")
            JLD2.jldsave(file; t, inside=(; t), several=Dict("t" => [t, t]))
            read = JLD2.load(file; typemap=noted)
            for back in (read["t"], read["inside"].t, read["several"]["t"][2])
                @test isequal(back, t) && pkeynames(back) == pkeynames(t)
            end
        end
        @test filter(startswith("Mera."), names) == Set("Mera.IndexedTables." .* ["IndexedTable", "StructArray", "Perm"])
        @test fieldnames(IT.IndexedTable) == (:columns, :pkey, :perms, :cardinality, :columns_buffer)
        @test fieldnames(IT.StructArray) == (:fieldarrays,)

        # a table of the package, from a file of Mera 1.7
        old = joinpath(@__DIR__, "fixtures", "mera_1.7", "output_00002.jld2")
        gas = JLD2.load(old, "hydro/data"; typemap=Mera._file_typemap)
        @test gas.data isa IT.IndexedTable && length(gas.data) == 512 && pkeynames(gas.data) == (:level, :cx, :cy, :cz)
        hint = Base.CoreLogging.with_logger(Base.CoreLogging.NullLogger()) do
            try JLD2.jldopen(f -> f["hydro/data"], old); "" catch e; sprint(showerror, e) end
        end
        @test occursin("typemap=Mera._file_typemap", hint)
    end
end

# the package beside Mera: its functions do not know the table, and the error says what to do
module Package
module IndexedTables
select(numbers::Vector{Int}) = numbers
end
end
@testset "a script that still uses the package" begin
    message = try Package.IndexedTables.select(t) catch e; sprint(showerror, e) end
    @test occursin("using Mera.IndexedTables", message)
end

end
