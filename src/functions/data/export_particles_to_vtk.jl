# The method for particles; the docstring stands with the method for cells.
function export_vtk(
    dataobject::PartDataType, outprefix::String;
    scalars::Vector{Symbol} = [:mass],
    scalars_unit::Vector{Symbol} = [:Msol],
    scalars_log10::Bool=false,
    vector::Array{<:Any,1}=[missing, missing, missing],
    vector_unit::Symbol = :km_s,
    vector_name::String = "velocity",
    vector_log10::Bool=false,
    positions_unit::Symbol = :standard,
    chunk_size::Int = 50000,
    compress::Bool = false,
    max_particles::Int = 100_000_000,
    sidecar::Bool = true,
    anonymize::Bool = false,
    note::AbstractString = "",
    include_script::Bool = false,
    verbose::Bool = true,
    myargs::ArgumentsType=ArgumentsType()
)
    if !(myargs.verbose === missing) && isequal(verbose, true) verbose = myargs.verbose end
    verbose = Mera.checkverbose(verbose)
    printtime("", verbose)
    scalars_unit = _one_unit_each(scalars, scalars_unit, "export_vtk")
    export_vector = !any(ismissing, vector)
    positions_unit = _unit_name(:length, positions_unit)
    export_vector && (vector_unit = _unit_name(first(vector), vector_unit))
    total = length(dataobject.data)
    n     = min(total, max_particles)
    n > 0 || error("[Mera]: there are no particles to export.")
    verbose && println("Particles: ", n, n < total ? " of $total (max_particles)" : "")
    folder = dirname(outprefix)
    isempty(folder) || mkpath(folder)

    function values(v, unit, log10::Bool)
        q = getvar(dataobject, v, unit)[1:n]
        return log10 ? _safe_log10_vtk(q, string(v); verbose=verbose) : convert(Vector{Float64}, q)
    end
    components(names, unit, log10::Bool) = stack([values(v, unit, log10) for v in names]; dims=1)       # 3 x n

    # everything is computed before the file is opened: a wrong name leaves no broken file behind
    points   = components((:x, :y, :z), positions_unit, false)
    vertices = [MeshCell(VTKCellTypes.VTK_VERTEX, (i,)) for i in 1:n]
    data     = Pair{String,Array{Float64}}[string(s) => values(s, unit, scalars_log10) for (s, unit) in zip(scalars, scalars_unit)]
    export_vector && push!(data, vector_name => components(vector, vector_unit, vector_log10))
    file = _write_vtu(outprefix, points, vertices, data, VTKPointData(); compress=compress)

    if verbose
        println("  wrote ", basename(file), " (Size: ", Base.format_bytes(filesize(file)), ")")
        println("Available scalars: ", join(scalars, ", "))
        export_vector && println("Available vector, named: ", vector_name)
    end

    if checksidecar(sidecar)
        arrays = OrderedDict{String,Any}(string(s) => _vtk_array((n,), u, scalars_log10) for (s, u) in zip(scalars, scalars_unit))
        attrs  = OrderedDict{String,Any}("type" => string(nameof(typeof(dataobject))), "positions_unit" => positions_unit,
            "rows_of_the_data" => total, "max_particles" => max_particles, "ranges" => dataobject.ranges, "compressed" => compress)
        if export_vector
            arrays[vector_name] = _vtk_array((3, n), vector_unit, vector_log10)
            attrs["vector"] = string.(vector)
        end
        shared = OrderedDict{String,Any}("kind" => "particles", "layout" => "VTK: one vertex per particle.", "attributes" => attrs)
        _vtk_sidecars([(file, OrderedDict{String,Any}("arrays" => arrays))], dataobject, shared;
                      anonymize=anonymize, note=note, include_script=include_script, verbose=verbose)
    end
    return nothing
end
