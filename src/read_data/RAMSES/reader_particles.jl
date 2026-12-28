# The particle files part_XXXXX.outYYYYY.
#
# A file has 8 header records (ncpu, ndim, npart, seeds, nstar, ...) and then one record per field,
# with the values of all its particles. Which fields there are, in which order and of which type
# depends on the namelist and the compile options of the run. RAMSES lists them in
# part_file_descriptor.txt, and the files are read as that list says.

"Mera column of each RAMSES particle field (descriptor name); other fields keep their descriptor name."
const _PARTCOL = Dict("position_x" => :x, "position_y" => :y, "position_z" => :z, "velocity_x" => :vx,
    "velocity_y" => :vy, "velocity_z" => :vz, "mass" => :mass, "identity" => :id, "levelp" => :level,
    "family" => :family, "tag" => :tag, "birth_time" => :birth, "metallicity" => :metals, "partp" => :partp)
_partcol(name::AbstractString) = get(_PARTCOL, name, Symbol(name))

# the number type of a column where no descriptor names it; all others are Float64
const _PARTTYPE = Dict(:id => Int32, :level => Int32, :family => Int8, :tag => Int8, :partp => Int32)

"""
    _particle_records(info) -> Vector{Pair{Symbol,DataType}}

Internal. The records of a particle file in file order: the table column each one fills and the
type of its numbers. Files without a descriptor have the fixed order of older RAMSES versions.
"""
function _particle_records(info)
    d = info.descriptor
    if d.pversion > 0 && !isempty(d.particles)
        cols = [_partcol(string(name)) for name in d.particles]
        types = length(d.ptypes) == length(cols) ? [RamsesWriter._fieldtype(only(t)) for t in d.ptypes] :
                                                   [get(_PARTTYPE, c, Float64) for c in cols]
        return cols .=> types
    end
    keys = d.pversion > 0 ? [:id, :level, :family, :tag] : [:id, :level]
    vars = setdiff(info.particles_variable_list, keys)              # :vx, :vy, :vz, :mass, :birth, ...
    cols = [:x; :y; :z; vars[1:4]; keys; vars[5:end]]
    return [c => get(_PARTTYPE, c, Float64) for c in cols]
end

# Every n-th file, about `fraction` of them. RAMSES gives all files about the same number of
# particles, so this skips whole files and still reads about that fraction of the particles.
_subsample_files(files, fraction::Real) =
    fraction >= 1 ? files : files[1:max(1, round(Int, 1 / max(fraction, 1e-6))):end]

"""
    getparticledata(info, columns, files, ranges; max_threads, show_progress, print_filenames)

Internal. The particles inside `ranges` (fractions of the box) in the given `files`: one vector for
each name in `columns`, in the order of the files.
"""
function getparticledata(info, columns, files, ranges; max_threads::Integer, show_progress::Bool,
                         print_filenames::Bool)
    path    = createpath(info.output, info.path).particles
    _require_files(path, files)
    records = _particle_records(info)
    box     = ranges .* info.boxlen
    parts   = Vector{Vector{AbstractVector}}(undef, length(files))
    bar     = show_progress ? _progress(length(files); dt=1.0) : nothing
    next, done = Threads.Atomic{Int}(1), Threads.Atomic{Int}(0)

    @sync for _ in 1:clamp(max_threads, 1, min(Threads.nthreads(), length(files)))
        Threads.@spawn while (n = Threads.atomic_add!(next, 1)) <= length(files)
            file = getproc2string(path, files[n])
            print_filenames && println(file)
            parts[n] = _read_particle_file(file, files[n], records, columns, box)
            _progress_update!(bar, Threads.atomic_add!(done, 1) + 1)
        end
    end
    _progress_finish!(bar)

    return map(eachindex(columns)) do c
        column = reduce(vcat, [part[c] for part in parts])
        foreach(part -> part[c] = Int8[], parts)                    # the pieces are no longer needed
        column
    end
end

"""
    _read_particle_file(file, icpu, records, columns, box) -> Vector{AbstractVector}

Internal. The particles of one file that lie inside `box` (code units, edges included): one vector
for each name in `columns`. `:cpu` is the number of the file; a column the file lacks is zero.
"""
function _read_particle_file(file, icpu, records, columns, box)
    values = Dict{Symbol,AbstractVector}(col => Float64[] for col in columns)
    foreach(((col, T),) -> values[col] = T[], records)
    rows = Int[]                                                    # the particles inside the box
    f = FortranFile(file)
    try
        skiplines(f, 2)
        npart = Int(read(f, Int32))
        skiplines(f, 1)
        nstar = read(f, Int32)
        skiplines(f, 3)
        if npart > 0
            xyz = ntuple(_ -> read_record!(f, Vector{Float64}(undef, npart)), 3)
            rows = _rows_inside(xyz..., box...)
            foreach((col, p) -> values[col] = p[rows], (:x, :y, :z), xyz)
        end
        # older versions, which know no family, have birth times only in runs with stars
        has_birth = nstar > 0 || :family in first.(records)
        for (col, T) in (isempty(rows) ? empty(records) : records[4:end])
            bytes = _next_record_bytes(f)
            (bytes === nothing || (col === :birth && !has_birth)) && break
            if col in columns
                col === :id && bytes == 8npart && (T = Int64)       # RAMSES built with LONGINT
                values[col] = read_record!(f, Vector{T}(undef, npart))[rows]
            else
                skiplines(f, 1)
            end
        end
    finally
        close(f)
    end
    n = length(rows)
    values[:cpu] = fill(Int(icpu), n)
    return AbstractVector[length(values[col]) == n ? values[col] : zeros(n) for col in columns]
end

_rows_inside(x, y, z, xmin, xmax, ymin, ymax, zmin, zmax) =
    findall(i -> xmin <= x[i] <= xmax && ymin <= y[i] <= ymax && zmin <= z[i] <= zmax, eachindex(x, y, z))

# the length of the record that comes next, or `nothing` at the end of the file
function _next_record_bytes(f::FortranFile)
    start = position(f.io)
    bytes = marker_at(f.io, start)
    seek(f.io, start)
    return bytes
end
