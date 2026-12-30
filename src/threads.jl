# Work on several threads. A result must not depend on their number, not even in its last digit. Therefore:
# - The work is cut into parts that depend on the data only, never on the number of threads.
# - A part writes into places of its own, so it does not matter which task takes it, and when.
# - What the parts give is put together in the order of the parts, not in the order in which they are ready.
# test/90_thread_reproducibility_tests.jl compares the results of one thread and of five, bit by bit.

# Call f for every entry of the list with several tasks; each task takes the next entry that is left.
function _each_in_tasks(f, list, n_tasks::Integer)
    next = Threads.Atomic{Int}(1)
    @sync for _ in 1:n_tasks
        Threads.@spawn while (i = Threads.atomic_add!(next, 1)) <= length(list)
            f(list[i])
        end
    end
    return nothing
end

# call f for every entry of the list, on all threads
function _on_threads(f, list)
    n_tasks = min(length(list), Threads.nthreads())
    return n_tasks < 2 ? foreach(f, list) : _each_in_tasks(f, list, n_tasks)
end

# The rows 1:n in parts, each large enough for a task. A small table is one part and needs no tasks, an empty one too.
_row_parts(n) = [i:min(i + 2^17 - 1, n) for i in 1:2^17:max(n, 1)]

# f(rows) for each of these parts; the results in the order of the parts
function _map_parts(f, n)
    parts = _row_parts(n)
    results = Vector{Any}(undef, length(parts))
    _on_threads(k -> results[k] = f(parts[k]), eachindex(parts))
    return map(identity, results)
end
