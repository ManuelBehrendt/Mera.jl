# The code is Mera's own. The names of the functions, types and stored fields, and some short methods, follow the
# packages IndexedTables.jl and StructArrays.jl. Both are under the MIT license, their notices are in NOTICE.md.

"""
    Mera.IndexedTables

The table behind `gas.data`: one vector per quantity, and the key, the columns by which the rows are sorted.

This module is a part of Mera. Up to version 1.13 the table came from the package IndexedTables. The module has the
same name, and its functions do the same, so scripts with `using Mera.IndexedTables` run as before. It holds what works
on one table. To join tables or to group rows, hand the table to a package made for that, for example with
`DataFrame(gas.data)`.
"""
module IndexedTables

import StructArrays, Tables
import StatsBase: transform
using InvertedIndices: Not, NotMultiIndex
using StructArrays: StructVector
using ..Mera: _on_threads, _row_parts

export AbstractIndexedTable, Not, colnames, column, columns, insertcols, ncols, pkeynames, pkeys, reindex, rename,
       rows, select, table, transform

const Vectors = Union{Tuple,NamedTuple}               # the columns, without or with names
const Rows = Union{StructVector,AbstractVector{<:Vectors}}
const Name = Union{Symbol,Integer}                    # a column is called by its name or by its number
const Rule = Union{Not,Regex,Type,Function}           # says which columns, instead of naming them

abstract type AbstractIndexedTable end

# How a table is kept, in memory and in files. JLD2 finds the type of an object in a file by its name. So these three
# types have the names and the fields of the packages IndexedTables and StructArrays 0.4, which made the tables of
# Mera up to 1.13. So Mera 1.12 and 1.13 can read the files of this version, and it can read theirs (see types.jl).
struct StructArray{T,N,C<:Vectors,I}
    fieldarrays::C
end

struct Perm{X}
    columns::Vector{Int}
    perm::X
end

"A table; [`table`](@ref) makes one."
struct IndexedTable{C<:StructArray} <: AbstractIndexedTable
    columns::C                                        # the vectors, one for each column
    pkey::Vector{Int}                                 # the numbers of the columns by which the rows are sorted
    perms::Vector{Perm}                               # this and what follows is not used any more
    cardinality::Vector{Union{Float64,Missing}}
    columns_buffer::Any
end

function IndexedTable(cols::Vectors, pkey::Vector{Int})
    vectors = StructArray{eltype(asrows(cols)),1,typeof(cols),Int}(cols)
    return IndexedTable(vectors, pkey, Perm[], Vector{Union{Float64,Missing}}(missing, length(cols)), nothing)
end

# `t.columns` is the vector of rows, and `t.columns.rho` one of the vectors in it
Base.getproperty(t::IndexedTable, name::Symbol) = name === :columns ? rows(t) : getfield(t, name)
Base.propertynames(::IndexedTable) = (:columns, :pkey)

# ---- make a table ---------------------------------------------------------------------------------------------

"""
    table(columns; pkey=(), presorted=false, copy=true)
    table(vectors...; names, pkey=(), presorted=false, copy=true)
    table(source; pkey=(), presorted=false, copy=false)

A table from a named tuple of vectors, from vectors and their `names`, or from another source: a vector of named
tuples, one for each row, or all that Tables.jl can read, such as a data frame.

- `pkey`: the key, one name or several. The rows are sorted by these columns, the first one counting most.
- `presorted=true`: the rows are in this order already, so do not check it.
- `copy=false`: put the given vectors into the table, not copies of them. They are never changed.

# Examples
```julia
julia> table((x=[2, 1, 3], y=[0.2, 0.1, 0.3]); pkey=:x)
Table with 3 rows, 2 columns:
x  y
──────
1  0.1
2  0.2
3  0.3
```
"""
function table(cols::Vectors; pkey=(), presorted::Bool=false, copy::Bool=true)
    isempty(cols) && throw(ArgumentError("a table needs at least one column"))
    allequal(map(length, cols)) ||
        throw(DimensionMismatch("the columns of a table need the same length, here they have $(map(length, cols))"))
    key = Int[number(cols, name) for name in (pkey isa Name ? (pkey,) : pkey)]
    order = presorted || isempty(key) ? nothing : sortorder(Tuple(cols)[key])
    order === nothing || return IndexedTable(map(c -> c[order], cols), key)
    return IndexedTable(copy ? map(c -> copyto!(similar(c), c), cols) : cols, key)
end
table(cols::AbstractVector...; names=nothing, kwargs...) =
    table(names === nothing ? cols : NamedTuple{Tuple(names)}(cols); kwargs...)
table(rows::Rows; copy::Bool=rows isa StructVector, kwargs...) = table(columns(rows); copy, kwargs...)
table(t::IndexedTable; pkey=t.pkey, kwargs...) = table(columns(t); pkey, kwargs...)
table(source; copy::Bool=false, kwargs...) = table(Tables.columntable(source); copy, kwargs...)

"""
    sortorder(key) -> Vector{Int} or nothing

The order that sorts rows by the vectors in the tuple `key`, the first one counting most, or `nothing` if they are
sorted already. Rows with equal keys keep their order.
"""
function sortorder(key::Tuple)
    rows = asrows(key)
    return issorted(rows) ? nothing : sortperm(rows)
end

# the number of a column
function number(cols::Vectors, name::Name)
    i = name isa Symbol ? findfirst(==(name), keys(cols)) : Int(name)
    return i !== nothing && 1 <= i <= length(cols) ? i : nocolumn(cols, name)
end
nocolumn(cols, name) =
    throw(ArgumentError("the table has no column $(repr(name)), it has $(join(map(repr, keys(cols)), ", "))"))

# ---- choose columns -------------------------------------------------------------------------------------------

"""
    columns(t)                       # all columns, a named tuple of vectors
    columns(t, :rho)                 # one column
    columns(t, (:cx, :cy, :rho))     # several columns, a named tuple

The vectors in the table, not copies of them. The second argument can be all that [`select`](@ref) takes.
"""
columns(t::IndexedTable) = getfield(t, :columns).fieldarrays
columns(rows::Rows) = vectors(rows isa StructVector ? rows : StructArrays.StructArray(row for row in rows))
@inline function columns(t::AbstractIndexedTable, name::Name)
    cols = columns(t)
    return isdefined(cols, name) ? getfield(cols, name) : nocolumn(cols, name)
end
columns(t::AbstractIndexedTable, values::AbstractVector) = length(values) == length(t) ? values :
    throw(DimensionMismatch("$(length(values)) values for a table with $(length(t)) rows"))
columns(t::AbstractIndexedTable, (sel, f)::Pair{<:Any,<:Base.Callable}) = [f(x) for x in rows(t, sel)]
columns(t::AbstractIndexedTable, (_, sel)::Pair) = columns(t, sel)
columns(t::AbstractIndexedTable, rule::Rule) = columns(t, numbers(t, rule))
function columns(t::AbstractIndexedTable, sel::Tuple)
    isempty(sel) && throw(ArgumentError("no column fits; the table has $(join(colnames(t), ", "))"))
    names = map(s -> newname(t, s), sel)
    cols = map(s -> rows(t, s), sel)
    return names isa Tuple{Vararg{Symbol}} ? NamedTuple{names}(cols) : cols
end

"""
    rows(t)                          # all rows, each a named tuple
    rows(t, (:cx, :cy))              # with these columns only

The rows as a vector. They are read from the columns one by one, nothing is copied. For one column it is this column.
"""
rows(t::AbstractIndexedTable) = asrows(columns(t))
rows(t::AbstractIndexedTable, sel) = asrows(columns(t, sel))
asrows(cols::Vectors) = StructArrays.StructArray(cols)
asrows(col::AbstractVector) = col

# the vectors that such rows are read from; before StructArrays 0.5 this function was called `fieldarrays`
const vectors = isdefined(StructArrays, :components) ? StructArrays.components : StructArrays.fieldarrays

"""
    column(t, :rho)

One column, a vector. The same as `select(t, :rho)`.
"""
column(t::AbstractIndexedTable, sel) = rows(t, sel)

"""
    select(t, :rho)                  # one column, the vector in the table
    select(t, :rho => log10)         # a function of a column
    select(t, (:rho, :level) => p -> p.rho / 8^p.level)      # a function of several

    select(t, (:cx, :cy, :rho))      # a new table with these columns
    select(t, (:cx, :lg => :rho => log10))                   # one of them new, with the name lg
    select(t, Not(:rho))             # all columns but this one; `Not((:rho, :p))` for several
    select(t, r"^v")                 # the columns whose names fit, here vx, vy, vz

Columns from a table. A column can be given by its number, too. Instead of names, a type such as `Integer` takes the
columns with such values, and a function those whose names it answers with `true`.

A new table keeps those columns of the key that it still has, and is sorted by them.
"""
@inline select(t::IndexedTable, name::Name) = columns(t, name)
select(t::AbstractIndexedTable, rule::Rule) = select(t, numbers(t, rule))
function select(t::AbstractIndexedTable, sel)
    cols = columns(t, sel)
    cols isa AbstractVector && return cols
    from = [source(t, s) for s in sel]
    return table(cols; pkey=Int[i for i in indexin(t.pkey, from) if i !== nothing])
end

# the name that an entry of a selection gives to its column
newname(t, name::Name) = colnames(t)[number(columns(t), name)]
newname(t, (name, _)::Pair) = name
newname(t, _) = 0

# the number of the column that an entry of a selection takes or changes; 0: it is a new column
source(t, name::Name) = number(columns(t), name)
source(t, (sel, _)::Pair{<:Any,<:Base.Callable}) = source(t, sel)
source(t, (_, sel)::Pair) = source(t, sel)
source(t, _) = 0

# the numbers of the columns that a rule means
numbers(t, rule::Not) = Tuple(setdiff(1:ncols(t), numbers(t, rule.skip)))
numbers(t, names::NotMultiIndex) = numbers(t, names.indices)
numbers(t, names::Union{Tuple,AbstractVector}) = map(name -> number(columns(t), name), Tuple(names))
numbers(t, name::Name) = numbers(t, (name,))
numbers(t, fits::Regex) = numbers(t, name -> occursin(fits, string(name)))
numbers(t, fits::Function) = Tuple(findall(fits, collect(colnames(t))))
numbers(t, T::Type) = Tuple(findall(c -> eltype(c) <: T, collect(Tuple(columns(t)))))

"""
    colnames(t)

The names of the columns, a tuple.
"""
colnames(t::AbstractIndexedTable) = Tuple(keys(columns(t)))

"""
    ncols(t)

The number of columns.
"""
ncols(t::AbstractIndexedTable) = length(columns(t))

"""
    pkeynames(t)

The names of the columns by which the rows are sorted, a tuple.
"""
pkeynames(t::AbstractIndexedTable) = Tuple(colnames(t)[i] for i in t.pkey)

"""
    pkeys(t)

The key of each row; without a key it is the number of the row.
"""
pkeys(t::AbstractIndexedTable) = isempty(t.pkey) ? asrows((Base.OneTo(length(t)),)) : rows(t, pkeynames(t))

# ---- change columns -------------------------------------------------------------------------------------------

"""
    transform(t, :mach => values)                 # a vector with one value for each row
    transform(t, :rho => :rho => log10, ...)      # what `select` takes for one column

The table with new columns, or with others in place of the old ones. The changes are made one after the other, so each
can use the result of the one before. The other columns are shared with `t`, not copied.
"""
transform(t::AbstractIndexedTable, changes::Pair...) = transform(t, changes)
function transform(t::AbstractIndexedTable, changes::Union{Tuple,AbstractVector})
    cols = columns(t)
    for (name, new) in changes
        values = rows(IndexedTable(cols, Int[]), new)
        cols = Base.setindex(cols, values, name isa Integer ? keys(cols)[name] : name)
    end
    return table(cols; pkey=t.pkey, copy=false)
end

"""
    insertcols(t, 2, :w => values)

The table with new columns, the first of them as column 2.
"""
function insertcols(t::AbstractIndexedTable, place::Integer, new::Pair...)
    old, names = colnames(t), map(first, new)
    isdisjoint(old, names) || throw(ArgumentError("the table has a column $(repr(first(intersect(names, old)))) already"))
    cols = columns(transform(t, new...), (old[1:place-1]..., names..., old[place:end]...))
    return table(cols; pkey=pkeynames(t), presorted=true, copy=false)
end

"""
    rename(t, :rho => :density)

The table with other names for some columns.
"""
function rename(t::AbstractIndexedTable, changes::Pair...)
    names = collect(Any, colnames(t))
    for (old, new) in changes
        names[number(columns(t), old)] = new
    end
    return IndexedTable(NamedTuple{Tuple(names)}(Tuple(columns(t))), copy(t.pkey))
end

"""
    reindex(t, :rho)

The table sorted by other columns; they come first.
"""
function reindex(t::AbstractIndexedTable, by)
    key = columns(t, by isa Name ? (by,) : by)
    return table(merge(key, columns(t, Not(keys(key)))); pkey=eachindex(keys(key)))
end

# ---- choose rows ----------------------------------------------------------------------------------------------

Base.getindex(t::IndexedTable, i::Integer) = rows(t)[i]
Base.getindex(t::IndexedTable, ::Colon) = copy(t)
Base.getindex(t::IndexedTable, which::AbstractVector{<:Integer}) = pick(chosen, t, which)
Base.view(t::IndexedTable, which::AbstractVector{<:Integer}) = pick(view, t, which)

# The rows with these numbers, or those marked in a mask. In another order than before they have no key.
function pick(take, t, which)
    if eltype(which) == Bool
        which = marked(t, which)
    else
        checkbounds(first(columns(t)), which)         # all columns have the same length
    end
    key = isempty(t.pkey) || !issorted(which) ? Int[] : copy(t.pkey)
    return IndexedTable(map(c -> take(c, which), columns(t)), key)
end

# the numbers of the rows that are marked in a mask
function marked(t, mask)
    length(mask) == length(t) ||
        throw(DimensionMismatch("a mask of $(length(mask)) values for a table with $(length(t)) rows"))
    return findall(identity, mask)                    # faster than findall(mask) for a Vector{Bool}
end

# The values at these places, which must exist, as a new vector; a long one is filled on all threads.
chosen(values::AbstractVector, which) = values[which]
function chosen(values::Vector, which::Vector{Int})
    new = similar(values, length(which))
    _on_threads(rows -> choose!(new, values, which, rows), _row_parts(length(which)))
    return new
end
choose!(new, values, which, rows) = @inbounds for i in rows; new[i] = values[which[i]]; end

# what the functions below look at: all rows, or a selection
items(t, select) = select === nothing ? rows(t) : rows(t, select)

"""
    filter(row -> row.rho > 1 && row.level == 8, t)
    filter(:rho => >(1), t)                       # looks at one column only
    filter((:rho => >(1), :level => ==(8)), t)    # one condition after the other

The rows for which the function gives `true`.
"""
Base.filter(condition, t::IndexedTable; select=nothing) = filter((condition,), t; select)
function Base.filter(conditions::Tuple, t::IndexedTable; select=nothing)
    left = nothing                                    # the numbers of the rows that passed so far; nothing: all
    for condition in conditions
        sel, f = condition isa Pair ? condition : (select, condition)
        left = passing(f, items(t, sel), left)
    end
    return left === nothing ? copy(t) : t[left]
end
passing(f, items, ::Nothing) = findall(identity, Bool[f(x)::Bool for x in items])
passing(f, items, left) = filter!(i -> f(items[i]), left)

"""
    map(row -> row.rho * 2, t; select=nothing)

A function of each row, or of what `select` says. If it gives named tuples, the result is a table.
"""
function Base.map(f, t::IndexedTable; select=nothing)
    new = [f(x) for x in items(t, select)]
    return eltype(new) <: Vectors && eltype(new) !== Union{} ? table(new) : new
end

"""
    reduce(max, t; select=:rho)
    reduce((min=min, max=max), t; select=:rho)    # several at once, a named tuple of the results

A function of two values, applied from row to row until one value is left.
"""
Base.reduce(f, t::IndexedTable; select=nothing, kwargs...) = reduce(f, items(t, select); kwargs...)
Base.reduce(fs::NamedTuple, t::IndexedTable; select=nothing, kwargs...) = map(f -> reduce(f, t; select, kwargs...), fs)

"""
    sort(t, :rho; rev=false)
    sort(t, (:level, :rho))

The rows sorted by a column, or by several, the first one counting most. The result has no key.
"""
function Base.sort(t::IndexedTable, by...; select=nothing, kwargs...)
    values = rows(t, by...)
    sorted = IndexedTable(columns(t), Int[])[sortperm(isempty(kwargs) ? values : collect(values); kwargs...)]
    return select === nothing ? sorted : IndexedTables.select(sorted, select)
end

# ---- behave like a collection of rows, and like a table of other packages ---------------------------------------

Base.length(t::IndexedTable) = length(first(columns(t)))
Base.firstindex(t::IndexedTable) = 1
Base.lastindex(t::IndexedTable) = length(t)
Base.iterate(t::IndexedTable, state...) = iterate(rows(t), state...)
Base.eltype(::Type{<:IndexedTable{<:StructArray{T}}}) where {T} = T
Base.copy(t::IndexedTable) = table(t; presorted=true)
Base.:(==)(a::IndexedTable, b::IndexedTable) = columns(a) == columns(b)
Base.isequal(a::IndexedTable, b::IndexedTable) = isequal(columns(a), columns(b))
Base.hash(t::IndexedTable, h::UInt) = hash(columns(t), h)

Tables.istable(::Type{<:IndexedTable}) = true
Tables.columnaccess(::Type{<:IndexedTable}) = true
Tables.rowaccess(::Type{<:IndexedTable}) = true
Tables.columns(t::IndexedTable) = columns(t)
Tables.rows(t::IndexedTable) = rows(t)
Tables.schema(t::IndexedTable) = Tables.Schema(eltype(t))
Tables.materializer(::Type{<:IndexedTable}) = table

# ---- show -----------------------------------------------------------------------------------------------------

function Base.show(io::IO, t::IndexedTable)
    println(io, "Table with $(length(t)) rows, $(ncols(t)) columns:")
    height, width = displaysize(io)
    space, n = height - 6, length(t)                                     # lines for rows, and the rows there are
    below = div(space, 2) - 1                                            # so many rows after the dots
    above = space - below - 1
    shown = n > space ? [1:above; n-below+1:n] : 1:n
    names = [string(name) for name in colnames(t)]
    cells = [text(c[i]) for i in shown, c in columns(t)]
    if sum(widths(names, cells)) + 2length(names) <= width
        return grid(io, names, cells; bold=t.pkey, dots=n > space ? above : 0)
    end
    println(io, "Columns:")                                              # too wide: only what is in it
    types = [text(eltype(c)) for c in columns(t)]
    return grid(io, ["#", "colname", "type"], [text.(eachindex(names)) names types]; bold=1:3)
end

text(x) = sprint(show, x; context=(:compact => true, :limit => true))
widths(names, cells) = [maximum(textwidth, view(cells, :, j); init=textwidth(names[j])) for j in eachindex(names)]

# Cells in columns with their names above, some of them bold, and dots after row `dots`.
function grid(io, names, cells; bold, dots=0)
    width = widths(names, cells)
    padded(s, j) = j == length(names) ? s : rpad(s, width[j] + 2)
    for j in eachindex(names)
        j in bold ? printstyled(io, padded(names[j], j); color=:bold) : print(io, padded(names[j], j))
    end
    println(io)
    print(io, "─"^(sum(width) + 2length(names) - 2))
    for i in axes(cells, 1)
        println(io)
        foreach(j -> print(io, padded(cells[i, j], j)), eachindex(names))
        i == dots && print(io, "\n⋮")
    end
end

# Hints for scripts and files from before version 1.14. Julia prints them below its error message.
function __init__()
    Base.Experimental.register_error_hint(MethodError) do io, err, argtypes, kwargs
        ours(T) = T <: AbstractIndexedTable || T <: Type{<:AbstractIndexedTable}
        ofpackage(x) = x isa Union{Function,DataType} && parentmodule(x) !== IndexedTables &&
                       nameof(parentmodule(x)) === :IndexedTables
        unknown(T) = T isa DataType && startswith(string(nameof(T)), "Reconstructed") &&
                     occursin("IndexedTables.IndexedTable", string(T))
        if any(ours, argtypes) && any(ofpackage, (err.f, argtypes...))
            print(io, "\nSince version 1.14 Mera has its own tables. Write `using Mera.IndexedTables` instead of `using ",
                      "IndexedTables`. `Mera.IndexedTables.table(t)` takes over a table of the package.")
        elseif any(unknown, argtypes)
            print(io, "\nThis is a table of Mera 1.13 or older, and JLD2 does not know it. Read the file with ",
                      "`JLD2.load(file; typemap=Mera._file_typemap)`.")
        end
    end
end

end
