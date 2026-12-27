# The logarithm for both exporters: -30 for zero instead of -Inf, and log10(|v|) for v < 0 with a count
# of them, so that a viewer can scale its colours. A missing value (NaN) stays one.
function _safe_log10_vtk(raw, label::AbstractString; verbose::Bool=false)
    out = Vector{Float64}(undef, length(raw))
    nneg = 0
    @inbounds for i in eachindex(raw)
        val = raw[i]
        if val > 0
            out[i] = log10(val)
        elseif val == 0
            out[i] = -30.0
        else
            out[i] = log10(abs(val)); nneg += val < 0
        end
    end
    (verbose && nneg > 0) && println("  Warning: $nneg negative value(s) for $label exported as log10(abs(val))")
    return out
end

# The sidecars of an export: one per written file, each with the SHA-256 of its file. `files` are
# (path, what it holds) pairs, `shared` describes what they have in common.
function _vtk_sidecars(files, dataobject, shared; anonymize, note, include_script, verbose)
    for (k, (file, own)) in enumerate(files)
        isfile(file) || continue
        format = String(lstrip(last(splitext(file)), '.'))
        desc = merge(OrderedDict{String,Any}("format" => format), shared, own)
        _write_sidecar(file, desc, dataobject; anonymize=anonymize, note=note,
                       include_script=include_script, explain=(k == 1))
    end
    verbose && println("Sidecars: ", length(files), " files <file>.meta.json")
    return nothing
end

# name => shape and unit, as every sidecar lists the arrays of its file
_vtk_array(shape, unit, log::Bool=false) = OrderedDict{String,Any}(
    "shape" => collect(shape), "eltype" => "Float64",
    "unit" => unit === nothing ? nothing : log ? "log10($unit)" : string(unit))

"""
    export_vtk(gas::HydroDataType, outprefix::String; scalars=[:rho], scalars_unit=[:nH], kwargs...)
    export_vtk(part::PartDataType, outprefix::String; scalars=[:mass], scalars_unit=[:Msol], kwargs...)

Write cells or particles to VTK files, for 3-D viewers such as ParaView.

Cells are written as cubes of their size, one file per level (`<outprefix>_L<level>.vtu`,
and `<outprefix>_vec_L<level>.vtu` for a vector), with multiblock files that collect them
(`<outprefix>_scalar.vtm`, `<outprefix>_vector.vtm`). Particles are written as points to one file, `<outprefix>.vtu`.

# Arguments
- `gas`, `part`: the data to export, or a selection.
- `outprefix::String`: the start of the file names, with its folder, e.g. `"vtk/galaxy"`.

# Keywords
Data:
- `scalars`, `scalars_unit`: the quantities to write and one unit each; anything
  [`getvar`](@ref) computes. Defaults: `[:rho]` in `[:nH]` for cells, `[:mass]` in `[:Msol]`
  for particles.
- `scalars_log10::Bool = false`: write log10 of the scalars (of the mean, for averaged cells).
  Zero becomes -30, and negative values are written as log10 of their absolute value, with a
  count of them.
- `vector = [missing, missing, missing]`: three components of a vector, e.g. `[:vx, :vy, :vz]`.
- `vector_unit::Symbol = :km_s`, `vector_name = "velocity"`, `vector_log10::Bool = false`: its
  unit, its name in the file, and log10.
- `positions_unit::Symbol = :standard`: the unit of the positions; `:standard` means code length.

Levels (cells only):
- `lmin = gas.lmin`, `lmax = gas.lmax`: the levels to write.
- `interpolate_higher_levels::Bool = true`: average cells finer than `lmax` onto level `lmax`,
  weighted with their volume, as [`covering_grid`](@ref) does; with `false` they are left out.
- `max_cells::Int = 100_000_000`: the most averaged cells of level `lmax`; above it, those with
  the most finer cells in them are kept.

Limits and output:
- `max_particles::Int = 100_000_000`: particles only; the first `max_particles` rows are written.
- `compress::Bool`: compress the files; on by default for cells, off for particles.
- `sidecar::Bool = true`: write `<file>.meta.json` next to every file: units, provenance, SHA-256.
  [`sidecar`](@ref)`(false)` stops all sidecars.
- `anonymize::Bool = false`, `note = ""`, `include_script::Bool = false`: for the sidecars, as in
  [`exportdata`](@ref).
- `chunk_size::Int = 50000`: not used at present.
- `verbose::Bool = true`: print progress.
- `myargs::ArgumentsType`: set `verbose` in one object.

# Examples
```julia
julia> export_vtk(gas, "vtk/galaxy"; scalars=[:rho, :T], scalars_unit=[:nH, :K],
                  scalars_log10=true, vector=[:vx, :vy, :vz], positions_unit=:kpc)

julia> export_vtk(stars, "vtk/stars"; scalars=[:mass, :age], scalars_unit=[:Msol, :Myr])
```

See also [`exportdata`](@ref), [`savedata`](@ref), [`readsidecar`](@ref).

Returns, for cells, the written paths `(scalar_files, vector_files, scalar_vtm, vector_vtm)`,
with `vector_vtm` empty without a vector; for particles, `nothing`.
"""
function export_vtk(
    dataobject::HydroDataType, outprefix::String;
    scalars::Vector{Symbol} = [:rho],
    scalars_unit::Vector{Symbol} = [:nH],
    scalars_log10::Bool=false,
    vector::Array{<:Any,1}=[missing, missing, missing],
    vector_unit::Symbol = :km_s,
    vector_name::String = "velocity",
    vector_log10::Bool=false,
    positions_unit::Symbol = :standard,
    lmin::Int = dataobject.lmin,
    lmax::Int = dataobject.lmax,
    chunk_size::Int = 50000,
    compress::Bool = true,
    interpolate_higher_levels::Bool = true,
    max_cells::Int = 100_000_000,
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
    folder = dirname(outprefix)
    isempty(folder) || mkpath(folder)

    # one file per level; cells finer than lmax go onto lmax as means
    cell_level = getvar(dataobject, :level)
    all_levels = sort!(unique(Int.(cell_level)))
    finest     = last(all_levels)
    average    = interpolate_higher_levels && lmin <= lmax < finest
    levels     = filter(l -> lmin <= l <= lmax, average ? sort(union(all_levels, lmax)) : all_levels)
    isempty(levels) && error("No levels in [$lmin,$lmax]")
    verbose && println("Processing levels: $levels")
    average && verbose && println("Will interpolate levels $(filter(>(lmax), all_levels)) down to $lmax")

    boxlen = dataobject.boxlen * getunit(dataobject.info, :length, positions_unit)       # in the unit of the positions
    scalar_files, vector_files = String[], String[]
    written = Tuple{String,OrderedDict{String,Any}}[]                           # what each file holds, for the sidecars
    for L in levels
        verbose && println("Level $L")
        onto = average && L == lmax                                             # finer cells go onto this level
        mask = onto ? cell_level .>= L : cell_level .== L
        x, y, z = (getvar(dataobject, c, positions_unit, mask=mask) for c in (:x, :y, :z))
        cell = volume = nothing
        if onto
            x, y, z, cell = _coarse_cells(x, y, z, boxlen / 2^L, max_cells)
            volume = getvar(dataobject, :volume, mask=mask)
            verbose && println("  ", length(cell), " cells of levels $L to $finest give ", length(x), " cells of level $L")
        end
        function values(v, unit, log10::Bool)
            q = getvar(dataobject, v, unit, mask=mask)
            onto && (q = _volume_means(q, volume, cell, length(x)))
            return log10 ? _safe_log10_vtk(q, string(v); verbose=verbose) : convert(Vector{Float64}, q)
        end

        points, cubes = _vtk_cubes(x, y, z, boxlen / 2^(L + 1))
        function write_level(name, arrays, description)
            file = _write_vtu(name, points, cubes, arrays, VTKCellData(); compress=compress)
            push!(written, (file, OrderedDict{String,Any}("level" => L, "arrays" => OrderedDict{String,Any}(description))))
            verbose && println("  wrote ", basename(file), " (Size: ", Base.format_bytes(filesize(file)), ")")
            return file
        end

        n = length(x)
        push!(scalar_files, write_level("$(outprefix)_L$L",
            [[string(s) => values(s, u, scalars_log10) for (s, u) in zip(scalars, scalars_unit)]; "AMR_Level" => fill(Float64(L), n)],
            [[string(s) => _vtk_array((n,), u, scalars_log10) for (s, u) in zip(scalars, scalars_unit)]; "AMR_Level" => _vtk_array((n,), nothing)]))
        if export_vector
            push!(vector_files, write_level("$(outprefix)_vec_L$L",
                [vector_name => stack([values(v, vector_unit, vector_log10) for v in vector]; dims=1)],     # 3 x n
                [vector_name => _vtk_array((3, n), vector_unit, vector_log10)]))
        end
        GC.gc()                                                                 # the arrays of a level can fill the memory
        verbose && println("  ✓ Level $L completed, memory cleaned")
    end

    # a multiblock file collects the files of all levels
    scalar_vtm = _write_vtm(outprefix * "_scalar.vtm", scalar_files, ["Level_$L" for L in levels]; verbose=verbose)
    vector_vtm = export_vector ?
        _write_vtm(outprefix * "_vector.vtm", vector_files, ["vec_Level_$L" for L in levels]; verbose=verbose) : ""

    if verbose
        println("\n=== Export Summary ===")
        println("VTU files (scalars): ", length(scalar_files))
        println("Scalar VTM: ", basename(scalar_vtm))
        if export_vector
            println("VTU files (vector): ", length(vector_files))
            println("Vector VTM: ", basename(vector_vtm))
        end
        println("Available scalars: ", join(scalars, ", "), ", AMR_Level")
        export_vector && println("Available vector, named: ", vector_name)
    end

    if checksidecar(sidecar)
        push!(written, (scalar_vtm, OrderedDict{String,Any}("files" => basename.(scalar_files))))
        export_vector && push!(written, (vector_vtm, OrderedDict{String,Any}("files" => basename.(vector_files))))
        shared = OrderedDict{String,Any}("kind" => "cells",
            "layout" => "VTK: cells as hexahedra, one .vtu per level; a .vtm collects the levels.",
            "attributes" => OrderedDict{String,Any}(
                "type" => string(nameof(typeof(dataobject))), "positions_unit" => positions_unit,
                "lmin" => lmin, "lmax" => lmax, "interpolate_higher_levels" => interpolate_higher_levels,
                "max_cells" => max_cells, "ranges" => dataobject.ranges, "compressed" => compress))
        export_vector && (shared["attributes"]["vector"] = string.(vector))
        _vtk_sidecars(written, dataobject, shared; anonymize=anonymize, note=note,
                      include_script=include_script, verbose=verbose)
    end

    return (scalar_files, vector_files, scalar_vtm, vector_vtm)
end

# Coarse cells of width `h` that hold the cells at `x`, `y`, `z`: their centres, and for every fine cell
# the number of its coarse cell. With more than `max_cells` the ones with the most fine cells stay, and
# a fine cell of the others gets the number 0.
function _coarse_cells(x, y, z, h::Real, max_cells::Int)
    number  = Dict{NTuple{3,Int},Int32}()
    corners = NTuple{3,Int}[]                               # of every coarse cell, in units of h
    members = Int32[]                                       # how many fine cells it holds
    cell    = Vector{Int32}(undef, length(x))
    current, k = (-1, -1, -1), Int32(0)
    for i in eachindex(x)
        corner = (floor(Int, x[i] / h), floor(Int, y[i] / h), floor(Int, z[i] / h))
        if corner != current                                # neighbours in the table are mostly neighbours in space
            current, k = corner, get(number, corner, Int32(0))
            if k == 0
                push!(corners, corner); push!(members, 0)
                number[corner] = k = Int32(length(corners))
            end
        end
        cell[i] = k
        members[k] += 1
    end
    if length(corners) > max_cells
        kept = partialsortperm(members, 1:max_cells; rev=true)
        renumber = zeros(Int32, length(corners))
        renumber[kept] = 1:max_cells
        corners = corners[kept]
        map!(k -> renumber[k], cell, cell)
    end
    return ([(c[1] + 0.5) * h for c in corners], [(c[2] + 0.5) * h for c in corners],
            [(c[3] + 0.5) * h for c in corners], cell)
end

# The mean of `q` in each of the `n` coarse cells, over the volume of its fine cells, as in `covering_grid`
function _volume_means(q, volume, cell::Vector{Int32}, n::Int)
    sums, volumes = zeros(n), zeros(n)
    for i in eachindex(q, volume, cell)
        k = cell[i]
        k == 0 && continue
        sums[k]    += q[i] * volume[i]
        volumes[k] += volume[i]
    end
    return sums ./ volumes
end

# The cells at `x`, `y`, `z` as cubes with half the width `h`: eight points each, in the order of a VTK
# hexahedron, and the cells that join them
function _vtk_cubes(x, y, z, h::Real)
    corners = ((-h, -h, -h), (h, -h, -h), (h, h, -h), (-h, h, -h), (-h, -h, h), (h, -h, h), (h, h, h), (-h, h, h))
    points = Matrix{Float64}(undef, 3, 8 * length(x))
    Threads.@threads for i in eachindex(x)
        for (k, (dx, dy, dz)) in enumerate(corners)
            p = 8 * (i - 1) + k
            points[1, p] = x[i] + dx
            points[2, p] = y[i] + dy
            points[3, p] = z[i] + dz
        end
    end
    return points, [MeshCell(VTKCellTypes.VTK_HEXAHEDRON, (8i - 7):8i) for i in eachindex(x)]
end

# Write `name`.vtu with the `arrays` (name => values) on the cells or points. WriteVTK does not notice a
# full disk: the file must at least hold the values WriteVTK has collected for it.
function _write_vtu(name::AbstractString, points, cells, arrays, on; compress::Bool)
    vtk = vtk_grid(name, points, cells; compress=compress, ascii=false)
    for (array, values) in arrays
        vtk[array, on] = values
    end
    bytes = hasproperty(vtk, :buf) ? position(vtk.buf) : 0
    complete = try
        vtk_save(vtk)
        filesize(vtk.path) >= bytes
    catch e
        _write_failed(e) || rethrow()
        false
    end
    complete && return vtk.path
    rm(vtk.path; force=true)
    _not_written(vtk.path)
end

# A multiblock file that names each of `files` as one block
function _write_vtm(path::AbstractString, files, blocks; verbose::Bool)
    _write_file(path) do io
        println(io, """
            <?xml version="1.0" encoding="utf-8"?>
            <VTKFile type="vtkMultiBlockDataSet" version="1.0" byte_order="LittleEndian">
              <vtkMultiBlockDataSet>""")
        for (i, (file, block)) in enumerate(zip(files, blocks))
            println(io, """
                <Block index="$(i-1)" name="$block">
                  <DataSet index="0" file="$(basename(file))"/>
                </Block>""")
        end
        println(io, """
              </vtkMultiBlockDataSet>
            </VTKFile>""")
    end
    verbose && println("Created multiblock file: ", basename(path))
    return path
end
