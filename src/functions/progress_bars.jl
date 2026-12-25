# Progress bars, called without a compile-time link to ProgressMeter.
#
# A Jupyter kernel loads IJulia before Mera. IJulia's packages make Julia reject the compiled code
# of ProgressMeter when it is loaded after them, and every Mera function that called ProgressMeter
# directly was rejected with it: the first map in a notebook compiled projection and gethydro again
# (about 1 s instead of 0.06 s). A call through `invokelatest` leaves no such link, so only
# ProgressMeter's own small functions are compiled again.

# A bar for `n` steps; the keywords go to `ProgressMeter.Progress`.
_progress(n::Integer; kw...) = Base.invokelatest(ProgressMeter.Progress, Int(n); kw...)

# Set the bar to `n` finished steps. `bar` may be `nothing` (no bar).
function _progress_update!(bar, n::Integer)
    bar === nothing || Base.invokelatest(ProgressMeter.update!, bar, Int(n))
    return nothing
end

function _progress_finish!(bar)
    bar === nothing || Base.invokelatest(ProgressMeter.finish!, bar)
    return nothing
end

# `for x in _progress_loop(itr, show)` replaces `@showprogress for x in itr`: with `show`, a bar
# advances after each finished step, also when the body ends a step with `continue`.
struct _ProgressLoop{I}
    itr::I
    bar::Any
end
_progress_loop(itr, show::Bool) = _ProgressLoop(itr, show ? _progress(length(itr); dt=1.0) : nothing)

Base.length(p::_ProgressLoop) = length(p.itr)
Base.eltype(::Type{_ProgressLoop{I}}) where {I} = eltype(I)
Base.iterate(p::_ProgressLoop) = iterate(p.itr)
function Base.iterate(p::_ProgressLoop, state)
    p.bar === nothing || Base.invokelatest(ProgressMeter.next!, p.bar)   # the previous step is done
    return iterate(p.itr, state)
end
