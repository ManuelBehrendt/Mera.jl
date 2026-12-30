# =====================================================================================
#  getvar on all threads
# -------------------------------------------------------------------------------------
#  Each value of a quantity needs only the values of its own row. So a long table is computed in parts, which the
#  threads share. All quantities of a call are computed together, part by part, and the columns that are needed in
#  between are as short as the part. The values are those of whole columns, to the last bit.
#
#  Whole columns are computed for a short table, with a single thread, and for a field of the user that was added
#  without `rowwise=true`: it may look at all rows, and it may not be made for several threads.
# =====================================================================================

# The quantities that `getvar` returns, for all rows or for those of a mask
function _get_quantities(dataobject, vars, units, direction, center, mask, ref_time;
                         hydro_data=nothing, part_size=_threads() > 1 ? 2^17 : typemax(Int))
    compute(data, gas, mask) =
        get_data_userfields(data, vars, units, direction, center, mask, ref_time; hydro_data=gas)
    whole_columns() = compute(dataobject, hydro_data, mask)

    n = length(dataobject.data)
    n > part_size && _rowwise(vars) || return whole_columns()
    rows  = length(mask) > 1 ? IndexedTables.marked(dataobject.data, mask) : 1:n
    parts = _row_parts(length(rows), part_size)
    length(parts) > 1 || return whole_columns()

    messages = _OnceLogger(Base.CoreLogging.current_logger(), Set{Any}(), ReentrantLock())
    function of_rows(take, which)
        found = Base.CoreLogging.with_logger(messages) do
            compute(_take_rows(take, dataobject, which), _take_rows(take, hydro_data, which), [false])
        end
        return length(vars) == 1 ? Dict{Any,Any}(vars[1] => found) : found
    end

    # A sample from the whole table comes first. It shows the types of the results, and most errors. It is copied unless
    # the parts are views with row numbers, too: then Julia compiles for one kind of column, not for two.
    places  = round.(Int, range(1, length(rows); length=min(1000, length(rows))))
    sample  = of_rows(rows isa UnitRange ? getindex : view, rows[places])
    all(values -> _one_per_row(values, length(places)), values(sample)) || return whole_columns()
    results = empty(sample)
    for (name, values) in sample
        results[name] = similar(values, length(rows))
    end

    filled = fill(false, length(parts))                        # not a BitVector: several threads write it
    _on_threads(eachindex(parts)) do k
        part = of_rows(view, rows[parts[k]])
        filled[k] = all(name -> _put!(results[name], parts[k], part[name]), keys(results))
    end
    all(filled) || return whole_columns()
    all(isempty, values(USER_FIELDS)) || _check_rowwise(results, sample, places)
    return length(vars) == 1 ? results[vars[1]] : results
end

_take_rows(take, dataobject, rows) = construct_datatype(take(dataobject.data, rows), dataobject)
_take_rows(take, ::Nothing, rows) = nothing

_one_per_row(values, n) = values isa Vector && length(values) == n      # several threads cannot fill a BitVector

# Put the values of a part into their places. `false` if they do not fit: another number of them, or another type.
function _put!(column, places, values)
    _one_per_row(values, length(places)) && eltype(values) == eltype(column) || return false
    copyto!(column, first(places), values, 1, length(places))
    return true
end

# Passes on a message (`@info`, `@warn`) once, although many parts may send it.
struct _OnceLogger <: Base.CoreLogging.AbstractLogger
    logger::Base.CoreLogging.AbstractLogger
    sent::Set{Any}
    access::ReentrantLock
end
Base.CoreLogging.min_enabled_level(once::_OnceLogger) = Base.CoreLogging.min_enabled_level(once.logger)
Base.CoreLogging.catch_exceptions(once::_OnceLogger)  = Base.CoreLogging.catch_exceptions(once.logger)
function Base.CoreLogging.shouldlog(once::_OnceLogger, level, source, group, id)
    @lock once.access begin
        id in once.sent && return false
        push!(once.sent, id)
    end
    return Base.CoreLogging.shouldlog(once.logger, level, source, group, id)
end
Base.CoreLogging.handle_message(once::_OnceLogger, args...; kwargs...) =
    Base.CoreLogging.handle_message(once.logger, args...; kwargs...)

# Whether each value of these quantities needs its own row only. This holds for the quantities of Mera. A field of the
# user must say so, and so must all that it depends on. A field with a name that Mera's own rules use takes part in
# them, so all of these are asked.
_rowwise(vars::AbstractVector) =
    all(v -> _rowwise(v) && _rowwise(_canon_var(v)), vars) && all(_rowwise, _NAMES_IN_RULES)
_rowwise(name::Symbol) = all(values(USER_FIELDS)) do fields
    field = get(fields, name, nothing)
    return field === nothing || (field.rowwise && all(_rowwise, field.depends_on))
end
const _NAMES_IN_RULES = Set{Symbol}(Iterators.flatten(
    (name, needs...) for rules in values(first(_BUILTIN_RECORDS)) for (name, needs) in rules))

# The sample was computed among other rows than the parts. If `rowwise=true` is right, this makes no difference.
function _check_rowwise(results, sample, places)
    for (name, values) in sample
        isequal(view(results[name], places), values) || throw(ArgumentError(
            "getvar: a field added with `rowwise=true` must need the values of its own row only, but the values of " *
            ":$name change with the rows that are computed together. Add the field without `rowwise=true`: it then " *
            "gets all rows in one call, on one thread."))
    end
end

# -------------------------------------------------------------------------------------
# A part of the columns as plain vectors, for the functions `get_data` of Mera. Julia has compiled them for vectors
# already; for views it would compile them once more, which takes longer than the threads save in a first call.
# The vectors use the memory of the columns but do not keep it alive, so `_call_get_data` preserves the columns, and
# no function of the user gets such a vector.
# -------------------------------------------------------------------------------------
_plain_vector(part::SubArray{T,1,Vector{T},Tuple{UnitRange{Int}},true}) where {T} =
    isbitstype(T) ? unsafe_wrap(Vector{T}, pointer(part), length(part)) : part
_plain_vector(column) = column

function _with_plain_vectors(dataobject)
    columns = IndexedTables.columns(dataobject.data)
    vectors = map(_plain_vector, columns)
    vectors === columns && return dataobject
    return construct_datatype(IndexedTables.IndexedTable(vectors, dataobject.data.pkey), dataobject)
end
_with_plain_vectors(::Nothing) = nothing
