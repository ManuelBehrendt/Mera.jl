# Work on several threads. A result must not depend on their number, not even in its last digit. Therefore:
# - The work is cut into parts that depend on the data only, never on the number of threads.
# - A part writes into places of its own, so it does not matter which task takes it, and when.
# - What the parts give is put together in the order of the parts, not in the order in which they are ready.
# test/90_thread_reproducibility_tests.jl compares the results of one thread and of five, bit by bit.

# Call f for every entry of the list with several tasks; each task takes the next entry that is left. What f calls works
# on the thread of its task: the other threads have their own entries.
function _each_in_tasks(f, list, n_tasks::Integer)
    next = Threads.Atomic{Int}(1)
    @sync for _ in 1:n_tasks
        Threads.@spawn begin
            task_local_storage(:mera_threads, 1)
            while (i = Threads.atomic_add!(next, 1)) <= length(list)
                f(list[i])
            end
        end
    end
    return nothing
end

# The threads that work may use here: all of them, or fewer inside `@with_threads`.
_threads() = get(task_local_storage(), :mera_threads, Threads.nthreads())::Int

# Compute the expression, mostly one call, with no more than n threads: `max_threads` of a projection also holds for the
# functions that the projection calls. A macro and not a function, which Julia would compile anew for each kind of call.
macro with_threads(n, ex)
    quote
        allowed = _threads()
        task_local_storage(:mera_threads, clamp($(esc(n)), 1, allowed))
        try
            $(esc(ex))
        finally
            task_local_storage(:mera_threads, allowed)
        end
    end
end

# Call f for every entry of the list, on all threads. An error in one of them is thrown as it is, as with one thread.
function _on_threads(f, list)
    n_tasks = min(length(list), _threads())
    n_tasks < 2 && return foreach(f, list)
    try
        _each_in_tasks(f, list, n_tasks)
    catch failure
        failure isa CompositeException || rethrow()
        throw(last(current_exceptions(first(failure).task)).exception)
    end
end

# The rows 1:n in parts, each large enough for a task. A small table is one part and needs no tasks, an empty one too.
_row_parts(n, size=2^17) = [i:min(i + size - 1, n) for i in 1:size:max(n, 1)]

# f(rows) for each of these parts; the results in the order of the parts
function _map_parts(f, n)
    parts = _row_parts(n)
    results = Vector{Any}(undef, length(parts))
    _on_threads(k -> results[k] = f(parts[k]), eachindex(parts))
    return map(identity, results)
end
