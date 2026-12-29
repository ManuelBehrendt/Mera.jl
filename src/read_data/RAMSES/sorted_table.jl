"""
    sorted_table(cols...; names, pkey, max_threads=Threads.nthreads())

The table the readers return: `cols`, sorted by the key columns `pkey`. The same result as
`IndexedTables.table(cols...; names, pkey)`, bit for bit, but the order is applied to the columns
on up to `max_threads` threads.

`cols` must be vectors nobody else uses: they are not copied if they are in order already.
"""
function sorted_table(cols::AbstractVector...; names, pkey, max_threads::Integer=Threads.nthreads())
    columns = collect(AbstractVector, cols)
    names = collect(Symbol, names)
    key = map(k -> columns[findfirst(==(k), names)], Tuple(pkey))

    perm = IndexedTables.sortorder(key)            # the order `table` itself would use
    if perm !== nothing
        next = Threads.Atomic{Int}(1)
        @sync for _ in 1:clamp(max_threads, 1, min(Threads.nthreads(), length(columns)))
            Threads.@spawn while (j = Threads.atomic_add!(next, 1)) <= length(columns)
                columns[j] = columns[j][perm]
            end
        end
    end
    return table(columns...; names=names, pkey=collect(pkey), presorted=true, copy=false)
end
