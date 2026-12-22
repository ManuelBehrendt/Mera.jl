"""
    sorted_table(cols...; names, pkey, max_threads=Threads.nthreads())

The table the readers return: `cols`, sorted by the key columns `pkey`. The same result as
`IndexedTables.table(cols...; names, pkey, presorted=false)`, bit for bit, but the order is
applied to one column after the other (on up to `max_threads` threads) and not row by row.

Row by row, a table with more than 10 columns falls off the compiler's fast path for tuples:
every row is then built with run-time dispatch. For hydro data with level, cx, cy, cz that
begins at 7 variables, and sorting took most of the loading time from there on.

`cols` must be vectors nobody else uses: they are not copied if they are in order already.
"""
function sorted_table(cols::AbstractVector...; names, pkey, max_threads::Integer=Threads.nthreads())
    columns = collect(AbstractVector, cols)
    names = collect(Symbol, names)
    keycols = map(k -> columns[findfirst(==(k), names)], Tuple(pkey))
    keys = StructArray(NamedTuple{Tuple(pkey)}(keycols))

    if !issorted(keys)
        perm = sortperm(keys)            # the order `table` itself would use, also among equal keys
        next = Threads.Atomic{Int}(1)
        @sync for _ in 1:clamp(max_threads, 1, min(Threads.nthreads(), length(columns)))
            Threads.@spawn while (j = Threads.atomic_add!(next, 1)) <= length(columns)
                columns[j] = columns[j][perm]
            end
        end
    end
    return table(columns...; names=names, pkey=collect(pkey), presorted=true, copy=false)
end
