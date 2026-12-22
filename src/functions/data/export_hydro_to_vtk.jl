# Safe element-wise log10 for VTK export, shared by the hydro and particle exporters: log10(v) for
# v>0, -30.0 for v==0 (instead of -Inf), and log10(|v|) for v<0 (with a count warning). This never
# emits NaN/Inf — the previous `log10.()` broadcast on possibly-≤0 data produced NaN/-Inf that were
# then silently overwritten with 0.0 (a valid log value), corrupting the export indistinguishably.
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
            out[i] = log10(abs(val)); nneg += 1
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
- `scalars_log10::Bool = false`: write log10 of the scalars. Zero becomes -30, and negative
  values are written as log10 of their absolute value, with a count of them.
- `vector = [missing, missing, missing]`: three components of a vector, e.g. `[:vx, :vy, :vz]`.
- `vector_unit::Symbol = :km_s`, `vector_name = "velocity"`, `vector_log10::Bool = false`: its
  unit, its name in the file, and log10.
- `positions_unit::Symbol = :standard`: the unit of the positions; `:standard` means code length.

Levels (cells only):
- `lmin = gas.lmin`, `lmax = gas.lmax`: the levels to write.
- `interpolate_higher_levels::Bool = true`: average cells finer than `lmax` onto level `lmax`;
  with `false` they are left out.
- `max_cells::Int = 100_000_000`: the most points per level; above it, the points with the
  most finer cells under them are kept.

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

    # in the unit of the positions: cell sizes and the coarser grid below are fractions of it
    boxlen = dataobject.boxlen * getunit(dataobject.info, positions_unit)
    verbose &&  println("Available Threads: ", Threads.nthreads())
    if vector[1] === missing || vector[2] === missing || vector[3] === missing
        export_vector = false 
    else
        export_vector = true 
    end

    # Ensure output directory exists for file writing
    outdir = dirname(outprefix)
    if !isempty(outdir) && !isdir(outdir)
        mkpath(outdir)
        verbose && println("Created directory: $outdir")
    end

    # Extract and filter AMR levels to process based on user-specified range
    raw_levels = unique(getvar(dataobject, :level))
    all_levels = sort(Int.(raw_levels))
    actual_max = maximum(all_levels)
    levels = filter(l -> lmin ≤ l ≤ lmax, all_levels)
    isempty(levels) && error("No levels in [$lmin,$lmax]")

    verbose && println("Processing levels: $levels")
    if interpolate_higher_levels && actual_max > lmax
        verbose && println("Will interpolate levels $(filter(l->l>lmax, all_levels)) down to $lmax")
    end

    # Initialize lists to store paths of generated VTU files
    scalar_files = String[]
    vector_files = String[]
    written = Tuple{String,OrderedDict{String,Any}}[]       # what each file holds, for the sidecars

    # Helper function to interpolate fine cells to a coarser grid at level L
    function interpolate_to_level_coarse(xa, ya, za, sdata, vdata, L::Int)
        cs = boxlen / 2^L
        
        # Verify data consistency before proceeding
        ncoords = length(xa)
        if length(ya) != ncoords || length(za) != ncoords
            error("Coordinate arrays have mismatched lengths: x=$(length(xa)), y=$(length(ya)), z=$(length(za))")
        end
        
        # Check that scalar data arrays have consistent sizes
        scalar_sizes = [length(sdata[s]) for s in scalars if haskey(sdata, s)]
        if !isempty(scalar_sizes)
            min_size = minimum(scalar_sizes)
            max_size = maximum(scalar_sizes)
            if min_size != max_size
                verbose && println("  Warning: Scalar data arrays have different sizes: min=$min_size, max=$max_size")
            end
            data_size = min_size  # Use minimum size for safety
            if data_size != ncoords
                verbose && println("  Warning: Data size ($data_size) differs from coordinate size ($ncoords), using min($data_size, $ncoords)")
                safe_size = min(data_size, ncoords)
            else
                safe_size = ncoords
            end
        else
            safe_size = ncoords
        end
        
        # Map fine cell coordinates to coarse grid indices (only for valid indices)
        coarse_idx = [(fld(xa[i], cs), fld(ya[i], cs), fld(za[i], cs)) for i in 1:safe_size]
        # Group fine cells by their corresponding coarse cell index
        idx_map = Dict{NTuple{3,Int}, Vector{Int}}()
        for (i, cidx) in enumerate(coarse_idx)
            push!(get!(idx_map, cidx, Int[]), i)
        end
        N = length(idx_map)
        verbose && println("  Unique coarse cells at level $L: $N (out of max $(Int(2^L)^3)) [safe_size: $safe_size]")
        #verbose && println("  Expected file size (uncompressed): ~$(round(N * 300 / 1024^3, digits=2)) GB")

        # Limit output cells if exceeding max_cells, prioritizing denser regions
        if N > max_cells
            verbose && println("  Capping output cells to $max_cells (from $N)")
            N = max_cells
            # Sort by number of fine cells per coarse cell to keep the densest regions
            sorted_keys = sort(collect(keys(idx_map)), by=k->length(idx_map[k]), rev=true)[1:N]
            idx_map = Dict(k => idx_map[k] for k in sorted_keys)
        end

        # Prepare arrays for coarse cell centers and data
        pts = collect(keys(idx_map))
        x2 = Vector{Float64}(undef, N)
        y2 = Vector{Float64}(undef, N)
        z2 = Vector{Float64}(undef, N)
        s2 = Dict{Symbol, Vector{Float64}}()
        for s in scalars; s2[s] = Vector{Float64}(undef, N); end
        v2 = Dict{Symbol, Vector{Float64}}()
        if export_vector; for v in vector; v2[v] = Vector{Float64}(undef, N); end; end

        # Compute averaged values for each coarse cell using multi-threading
        Threads.@threads for i in 1:N
            gx, gy, gz = pts[i]
            # Set coarse cell center coordinates
            x2[i], y2[i], z2[i] = (gx + 0.5) * cs, (gy + 0.5) * cs, (gz + 0.5) * cs
            idxs = idx_map[pts[i]]
            
            # Filter indices to ensure they're within bounds of data arrays
            valid_idxs = filter(j -> j <= safe_size, idxs)
            if length(valid_idxs) != length(idxs)
                verbose && println("  Warning: Filtered $(length(idxs) - length(valid_idxs)) out-of-bounds indices for coarse cell ($gx,$gy,$gz)")
            end
            
            inv = 1.0 / length(valid_idxs)
            # Average scalar data over fine cells in this coarse cell
            for s in scalars
                if haskey(sdata, s) && length(sdata[s]) >= safe_size
                    sumv = 0.0
                    for j in valid_idxs
                        sumv += sdata[s][j]
                    end
                    s2[s][i] = sumv * inv
                else
                    s2[s][i] = 0.0  # Default value for missing data
                end
            end
            # Average vector data if requested
            if export_vector
                for v in vector
                    if haskey(vdata, v) && length(vdata[v]) >= safe_size
                        sumv = 0.0
                        for j in valid_idxs
                            sumv += vdata[v][j]
                        end
                        v2[v][i] = sumv * inv
                    else
                        v2[v][i] = 0.0  # Default value for missing data
                    end
                end
            end
        end

        return x2, y2, z2, s2, v2
    end

     # Process each AMR level to generate VTU files
    for L in levels
        verbose && println("Level $L")
        mask = getvar(dataobject, :level) .== L
        # Include higher levels for interpolation if at lmax and requested
        if interpolate_higher_levels && L == lmax && actual_max > lmax
            mask .= getvar(dataobject, :level) .>= L
            verbose && println("  Including higher levels for interpolation")
        end

        n = count(mask)
        n == 0 && (verbose && println("  skip empty"); continue)

        # Extract position data for cells at this level
        x = getvar(dataobject, :x, positions_unit, mask=mask)
        y = getvar(dataobject, :y, positions_unit, mask=mask)
        z = getvar(dataobject, :z, positions_unit, mask=mask)

        # Prepare scalar data dictionaries
        sdata = Dict{Symbol, Vector{Float64}}()
        for (s, sunit) in zip(scalars, scalars_unit)
            if scalars_log10
                raw_arr = getvar(dataobject, s, sunit, mask=mask)
                arr = raw_arr === nothing ? nothing : _safe_log10_vtk(raw_arr, string(s); verbose=verbose)
            else
                arr = getvar(dataobject, s, sunit, mask=mask)
            end
            sdata[s] = arr === nothing ? zeros(n) : Vector{Float64}(arr)
        end

        # Prepare vector data dictionaries if requested
        vdata = Dict{Symbol, Vector{Float64}}()
        if export_vector
            for v in vector
                if vector_log10
                    raw_arr = getvar(dataobject, v, vector_unit, mask=mask)
                    if raw_arr !== nothing
                        arr = _safe_log10_vtk(raw_arr, string(v); verbose=verbose)
                    else
                        arr = nothing
                    end
                else
                    arr = getvar(dataobject, v, vector_unit, mask=mask)
                end
                vdata[v] = arr === nothing ? zeros(n) : Vector{Float64}(arr)
            end
        end

        # Perform interpolation if higher levels are included at lmax
        if interpolate_higher_levels && L == lmax && any(getvar(dataobject, :level, mask=mask) .> lmax)
            verbose && println("  Interpolating down to level $L")
            x, y, z, sdata, vdata = interpolate_to_level_coarse(x, y, z, sdata, vdata, L)
            n = length(x)
            verbose && println("  → $n coarse cells after interpolation")
        end

        # Construct VTK mesh geometry with hexahedral cells
        pts = Matrix{Float64}(undef, 3, 8 * n)
        cells = Vector{MeshCell}(undef, n)
        h = boxlen / (2^L) / 2
        Threads.@threads for i in 1:n
            cx, cy, cz = x[i], y[i], z[i]
            base = (i - 1) * 8 + 1
            # Define 8 corners of the hexahedral cell
            corners = [
                cx - h cy - h cz - h; cx + h cy - h cz - h; cx + h cy + h cz - h; cx - h cy + h cz - h;
                cx - h cy - h cz + h; cx + h cy - h cz + h; cx + h cy + h cz + h; cx - h cy + h cz + h
            ]'
            pts[:, base:base + 7] = corners
            cells[i] = MeshCell(VTKCellTypes.VTK_HEXAHEDRON, base:base + 7)
        end

        # Write VTU file for scalar data
        fname = "$(outprefix)_L$(L)"
        vtk_grid(fname, pts, cells; compress=compress, ascii=false) do vtk
            for (s, arr) in sdata
                vtk[string(s), VTKCellData()] = arr  # Attach scalar data to cells
            end
            vtk["AMR_Level", VTKCellData()] = fill(Float64(L), n) # Add level info
        end
        vtu_path = fname * ".vtu"
        isfile(vtu_path) || @error("Missing VTU: $vtu_path")
        push!(scalar_files, vtu_path)
        arrays = OrderedDict{String,Any}(string(s) => _vtk_array((n,), u, scalars_log10)
                                         for (s, u) in zip(scalars, scalars_unit))
        arrays["AMR_Level"] = _vtk_array((n,), nothing)
        push!(written, (vtu_path, OrderedDict{String,Any}("level" => L, "arrays" => arrays)))
        # Report actual file size
        file_size_mb = filesize(vtu_path) / 1024 / 1024
        verbose && println("  wrote ", basename(vtu_path), " (Size: $(round(file_size_mb/1024, digits=2)) GB)")

        # Write VTU file for vector data if requested
        if export_vector
            vname = "$(outprefix)_vec_L$(L)"
            vtk_grid(vname, pts, cells; compress=compress, ascii=false) do vtk
                # one vector per CELL (3×n), matching the scalar VTKCellData path. (Previously this was
                # an 8×-replicated 3×(8n) point-data array — semantically odd and 8× larger on disk.)
                mat = Matrix{Float64}(undef, 3, n)
                @inbounds for i in 1:n
                    mat[1, i] = vdata[vector[1]][i]
                    mat[2, i] = vdata[vector[2]][i]
                    mat[3, i] = vdata[vector[3]][i]
                end
                vtk[vector_name, VTKCellData()] = mat
            end
            vec_path = vname * ".vtu"
            isfile(vec_path) || @error("Missing vector VTU: $vec_path")
            push!(vector_files, vec_path)
            push!(written, (vec_path, OrderedDict{String,Any}("level" => L, "arrays" => OrderedDict{String,Any}(
                vector_name => _vtk_array((3, n), vector_unit, vector_log10)))))
            file_size_mb = filesize(vec_path) / 1024 / 1024
            verbose && println("  wrote ", basename(vec_path), " (Size: $(round(file_size_mb/1024, digits=2)) GB)")
        end

        # Free memory to handle large datasets
        x = y = z = nothing; sdata = vdata = nothing; pts = cells = nothing
        GC.gc()
        verbose && println("  ✓ Level $L completed, memory cleaned")
    end

    # Assemble multiblock for vector VTU files if export_vector is true
    scalar_vtm_path = outprefix * "_scalar.vtm"
    vtm_scalar = vtk_multiblock(outprefix * "_scalar")
    for (i, f) in enumerate(scalar_files)
        block_name = "Level_$(levels[i])"
        multiblock_add_block(vtm_scalar, block_name)
        verbose && println("  Added block '$block_name' to scalar VTM for $(basename(f))")
    end
    vtk_save(vtm_scalar)
    isfile(scalar_vtm_path) || @error("Missing scalar VTM: $scalar_vtm_path")
    verbose && println("Created scalar multiblock: ", basename(scalar_vtm_path))

    # Manually update the scalar VTM file to reference the scalar VTU files
    verbose && println("  Updating scalar VTM file to reference scalar VTU files...")
    scalar_vtm_content = """
<?xml version="1.0" encoding="utf-8"?>
<VTKFile type="vtkMultiBlockDataSet" version="1.0" byte_order="LittleEndian">
  <vtkMultiBlockDataSet>
"""
    for (i, f) in enumerate(scalar_files)
        block_name = "Level_$(levels[i])"
        vtu_basename = basename(f)
        scalar_vtm_content *= """
    <Block index="$(i-1)" name="$block_name">
      <DataSet index="0" file="$vtu_basename"/>
    </Block>
"""
        verbose && println("    - Added reference to $vtu_basename in block '$block_name' of scalar VTM")
    end
    scalar_vtm_content *= """
  </vtkMultiBlockDataSet>
</VTKFile>
"""
    # Write the updated content to the scalar VTM file
    open(scalar_vtm_path, "w") do io
        write(io, scalar_vtm_content)
    end
    verbose && println("  Updated scalar VTM file with references to scalar VTU files at: ", basename(scalar_vtm_path))

    # Assemble multiblock for vector VTU files if export_vector is true
    vector_vtm_path = ""
    if export_vector && !isempty(vector_files)
        vector_vtm_path = outprefix * "_vector.vtm"
        vtm_vector = vtk_multiblock(outprefix * "_vector")
        for (i, f) in enumerate(vector_files)
            block_name = "vec_Level_$(levels[i])"
            multiblock_add_block(vtm_vector, block_name)
            verbose && println("  Added block '$block_name' to vector VTM for $(basename(f))")
        end
        vtk_save(vtm_vector)
        isfile(vector_vtm_path) || @error("Missing vector VTM: $vector_vtm_path")
        verbose && println("Created vector multiblock: ", basename(vector_vtm_path))

        # Manually update the vector VTM file to reference the vector VTU files
        verbose && println("  Updating vector VTM file to reference vector VTU files...")
        vector_vtm_content = """
<?xml version="1.0" encoding="utf-8"?>
<VTKFile type="vtkMultiBlockDataSet" version="1.0" byte_order="LittleEndian">
  <vtkMultiBlockDataSet>
"""
        for (i, f) in enumerate(vector_files)
            block_name = "vec_Level_$(levels[i])"
            vtu_basename = basename(f)
            vector_vtm_content *= """
    <Block index="$(i-1)" name="$block_name">
      <DataSet index="0" file="$vtu_basename"/>
    </Block>
"""
            verbose && println("    - Added reference to $vtu_basename in block '$block_name' of vector VTM")
        end
        vector_vtm_content *= """
  </vtkMultiBlockDataSet>
</VTKFile>
"""
        # Write the updated content to the vector VTM file
        open(vector_vtm_path, "w") do io
            write(io, vector_vtm_content)
        end
        verbose && println("  Updated vector VTM file with references to vector VTU files at: ", basename(vector_vtm_path))
    end

    # Final summary of export process
    verbose && println("\n=== Export Summary ===")
    verbose && println("VTU files (scalars): $(length(scalar_files))")
    verbose && println("Scalar VTM: ", basename(scalar_vtm_path))
    if export_vector && !isempty(vector_files)
        verbose && println("VTU files (vector): $(length(vector_files))")
        verbose && println("Vector VTM: ", basename(vector_vtm_path))
    end
    scalars_str = join(string.(scalars), ", ")
    verbose && println("Available scalars: $scalars_str, AMR_Level")
    if export_vector
        verbose && println("Available vector, named: ", vector_name)
    end

    if checksidecar(sidecar)
        push!(written, (scalar_vtm_path, OrderedDict{String,Any}("files" => basename.(scalar_files))))
        isempty(vector_vtm_path) ||
            push!(written, (vector_vtm_path, OrderedDict{String,Any}("files" => basename.(vector_files))))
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

    return (scalar_files, vector_files, scalar_vtm_path, export_vector ? vector_vtm_path : "")
end

# Helper function to monitor performance during export
function export_with_interpolation_monitoring(dataobject, outprefix; kwargs...)
    println("Starting AMR export with interpolation...")
    initial_memory = Base.gc_live_bytes() / 1024 / 1024
    println("Initial memory: $(round(initial_memory, digits=2)) MB")
    
    start_time = time()
    result = export_amr_to_vtk_interpolating_coarse(dataobject, outprefix; kwargs...)
    end_time = time()
    
    final_memory = Base.gc_live_bytes() / 1024 / 1024
    println("Execution time: $(round(end_time - start_time, digits=2)) seconds")
    println("Final memory: $(round(final_memory, digits=2)) MB")
    println("Memory change: $(round(final_memory - initial_memory, digits=2)) MB")
    
    return #result
end
