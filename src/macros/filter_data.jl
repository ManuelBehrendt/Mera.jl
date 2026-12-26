# Conditions on the columns of a table: a column is written as a symbol, every other name belongs to the
# code around the macro.

# `expr` with every :column replaced by that column of `row`, and whether there is one
function _with_columns(expr, row::Symbol)
    expr isa QuoteNode && expr.value isa Symbol && return :($(GlobalRef(Core, :getfield))($row, $expr)), true
    expr isa Expr || return expr, false
    if expr.head === :. && last(expr.args) isa QuoteNode      # gas.lmax: a field, not the column :lmax
        object, found = _with_columns(expr.args[1], row)
        return Expr(:., object, last(expr.args)), found
    end
    parts = [_with_columns(part, row) for part in expr.args]
    return Expr(expr.head, first.(parts)...), any(last, parts)
end

# operator, left and right side of a condition
function _comparison(expr)
    expr isa Expr && expr.head === :call && length(expr.args) == 3 && return expr.args
    error("Expected one comparison, for example :rho >= density")
end

# the rows of `table` that fulfil one condition; a right side without a column is computed only once
function _filter_rows(table, condition)
    op, left, right = _comparison(condition)
    row, value = gensym("row"), gensym("value")
    left, _ = _with_columns(left, row)
    right, by_row = _with_columns(right, row)
    keep = GlobalRef(Base, :filter)
    by_row && return :($keep($row -> $op($left, $right), $table))
    return :(let $value = $right
                 $keep($row -> $op($left, $value), $table)
             end)
end

"""
    @filter(obj, :column op value)

Filter by a single comparison. If `obj` is a **Mera data object** (hydro/gravity/RT/particles/
clumps) it routes through [`filterdata`](@ref): the column may be any `getvar` quantity (derived
physics, code units) and the result is a **new object of the same type**. If `obj` is a raw
`IndexedTable`, the classic per-row column filter is used. For units, compound conditions
(`&`/`|`/`!`) and percentile/finite selectors, use `filterdata` with [`Above`](@ref) etc.

```julia
hot = @filter gas :rho >= 1e2     # Mera object → HydroDataType of the matching cells
sub = @filter gas.data :rho >= 1e2  # raw table → filtered table (classic behaviour)
```

Returns a new object of the same type for a Mera object, or the filtered table for a raw table.
"""
macro filter(table, expr)
    op, lhs, rhs = _comparison(expr)                          # operator, :column, value
    lhs isa QuoteNode || error("Left-hand side must be a quoted column name, e.g. :rho")
    last(_with_columns(rhs, :row)) && error("@filter compares a quantity with a value. To compare two columns " *
                                            "use @where on the table, for example @where gas.data :vx > :vy")
    q = lhs.value
    # If `table` is a Mera object, route to the value-space engine: this filters on ANY getvar
    # quantity (derived physics, code units) and returns a NEW object of the same type. For a
    # raw IndexedTable the classic per-row column filter is kept (unchanged behaviour).
    return quote
        let _o = $(esc(table)), _rhs = $(esc(rhs))
            if _o isa $(GlobalRef(@__MODULE__, :DataSetType))
                $(GlobalRef(@__MODULE__, :filterdata))(_o, $(QuoteNode(q)), x -> $(esc(op))(x, _rhs); verbose=false)
            else
                filter(row -> $(esc(op))(getfield(row, $(QuoteNode(q))), _rhs), _o)
            end
        end
    end
end

"""
    @where table :column op value
    @where table expression_of_columns op expression_of_columns

Keep the rows of a table whose columns satisfy one comparison.

Column names are written as symbols and can be combined in an expression on both sides, e.g.
`@where tbl abs((:cz - 0.5) * boxlen / 2^:level - cv) <= height`; other names are taken from the
surrounding code. It works on the raw table (`gas.data`), in code units, and is mostly used
inside [`@apply`](@ref) to chain several conditions. For a Mera object and derived quantities,
use [`@filter`](@ref) or [`filterdata`](@ref).

Returns the filtered table.

```julia
dense = @where gas.data :rho >= 100.0
fast  = @where gas.data abs(:vx) > abs(:vy) + abs(:vz)      # compares columns of the same row
```
"""
macro where(table, expr)
    return esc(_filter_rows(table, expr))
end

"""
    @apply table begin
        @where condition_1
        @where condition_2
        ...
    end

Apply several [`@where`](@ref) conditions to a raw table, one after the other.

Each line in the block must be an `@where` comparison; anything else raises an error. Like
`@where`, it works on the table (`gas.data`) in code units.

Returns the rows that satisfy every condition, as a table.

```julia
disc = @apply gas.data begin
    @where :rho >= density
    @where abs((:cz - 0.5) * boxlen / 2^:level - cv) <= height
end
```
"""
macro apply(table, block)
    (block isa Expr && block.head === :block) || error("@apply expects a begin...end block")
    result = table
    for line in block.args
        line isa LineNumberNode && continue
        (line isa Expr && line.head === :macrocall && line.args[1] === Symbol("@where") && length(line.args) == 3) ||
            error("Only lines like `@where :rho >= density` are supported in an @apply block")
        result = _filter_rows(result, line.args[3])
    end
    return esc(result)
end
