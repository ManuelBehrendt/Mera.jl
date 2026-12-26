getrt(dataobject::InfoType, var::Symbol; kwargs...) = getrt(dataobject; vars=[var], kwargs...)
getrt(dataobject::InfoType, vars::Array{Symbol,1}; kwargs...) = getrt(dataobject; vars=vars, kwargs...)

"""
Read RAMSES radiative-transfer (RT) leaf-cells into an `RtDataType`.

RT data have the same AMR cell structure as hydro. Each photon group `g`
contributes a photon number density `Np`g` and flux components `Fx`g`/`Fy`g`/`Fz`g`
(so `nvarrt = 4 * nGroups`). Variable names come from `info.rt_variable_list`.

```julia
getrt(dataobject::InfoType;
      lmax::Real=dataobject.levelmax,
      vars::Array{Symbol,1}=[:all],
      xrange=[missing,missing], yrange=[missing,missing], zrange=[missing,missing],
      center=[0.,0.,0.], range_unit::Symbol=:standard,
      print_filenames::Bool=false, verbose::Bool=true, show_progress::Bool=true,
      myargs::ArgumentsType=ArgumentsType(), max_threads::Int=Threads.nthreads())
```

Returns an `RtDataType` with `data` (IndexedTable: position columns `:cx,:cy,:cz`,
optionally `:level`/`:cpu`, then the selected RT variables), and `info, lmin, lmax,
boxlen, ranges, selected_rtvars, used_descriptors, scale`.

```julia
info = getinfo(2, "…/rt_stromgren")
rt   = getrt(info)                       # all RT variables
rt   = getrt(info, vars=[:Np1, :Fx1])    # selected
```
"""
function getrt(dataobject::InfoType;
               lmax::Real=dataobject.levelmax,
               vars::Array{Symbol,1}=[:all],
               xrange::Array{<:Any,1}=[missing, missing],
               yrange::Array{<:Any,1}=[missing, missing],
               zrange::Array{<:Any,1}=[missing, missing],
               center::CenterType=[0., 0., 0.],
               range_unit::Symbol=:standard,
               print_filenames::Bool=false,
               verbose::Bool=true,
               show_progress::Bool=true,
               myargs::ArgumentsType=ArgumentsType(),
               max_threads::Int=Threads.nthreads())

    # Multi-code: fail fast when the data comes from a reader without an RT frontend.
    _require_capability(dataobject, :rt, "getrt")

    # myargs overrides
    if !(myargs.lmax === missing) && isequal(lmax, dataobject.levelmax) lmax = myargs.lmax end
    if !(myargs.xrange === missing) && isequal(xrange, [missing, missing]) xrange = myargs.xrange end
    if !(myargs.yrange === missing) && isequal(yrange, [missing, missing]) yrange = myargs.yrange end
    if !(myargs.zrange === missing) && isequal(zrange, [missing, missing]) zrange = myargs.zrange end
    if !(myargs.center === missing) && isequal(center, [0., 0., 0.]) center = myargs.center end
    if !(myargs.range_unit === missing) && isequal(range_unit, :standard) range_unit = myargs.range_unit end
    if !(myargs.verbose === missing) && isequal(verbose, true) verbose = myargs.verbose end
    if !(myargs.show_progress === missing) && isequal(show_progress, true) show_progress = myargs.show_progress end

    verbose = checkverbose(verbose)
    show_progress = checkprogress(show_progress)
    printtime("Get RT data: ", verbose)
    checkfortype(dataobject, :rt)
    checklevelmax(dataobject, lmax)
    isamr = checkuniformgrid(dataobject, lmax)

    names = dataobject.rt_variable_list
    nvar_list, nvar_corr, read_cpu = prepvariablelist(names, :rt, vars, isamr, verbose)
    ranges = prepranges(dataobject, range_unit, verbose, xrange, yrange, zrange, center)

    ensure_optimal_io!(dataobject, verbose=false)

    cells = getrtdata(dataobject, length(nvar_list), nvar_corr, lmax, ranges, print_filenames, show_progress, verbose, read_cpu, isamr, max_threads)

    data = cells_table(cells, nvar_corr, nvar_list, read_cpu, isamr;
                       names=column_names(names, nvar_list, read_cpu, isamr), max_threads=max_threads)

    printtablememory(data, verbose)

    rtdata = RtDataType()
    rtdata.data   = data
    rtdata.info   = dataobject
    rtdata.lmin   = dataobject.levelmin
    rtdata.lmax   = lmax
    rtdata.boxlen = dataobject.boxlen
    rtdata.ranges = ranges
    rtdata.selected_rtvars = read_cpu ? [-1, nvar_list...] : nvar_list
    rtdata.used_descriptors = Dict()
    rtdata.scale  = dataobject.scale
    return rtdata
end
