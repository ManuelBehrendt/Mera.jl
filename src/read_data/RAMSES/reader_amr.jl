# The reader behind gethydro, getgravity and getrt.
#
# For every domain, the amr file holds the grids: where they lie, and which of their cells are
# refined. The hydro, gravity and rt files hold the variables of the same cells in the same order.
# So one reader serves all three; only the name of the file, the length of its header and the
# number of variables differ.

"""
    read_cells(info, kind, column, lmax, ranges; read_cpu, read_level, max_threads, verbose,
               show_progress, print_filenames) -> Vector{CellColumns}

Internal. The cells of the files of one `kind` (`:hydro`, `:gravity` or `:rt`) that lie inside
`ranges` (fractions of the box): the leaf cells of the levels up to `lmax`, and at `lmax` the refined
cells too. Variable `i` of the file goes to column `column[i]`, or is not read if that is 0. With
`read_level` and `read_cpu` the level and the number of the file are kept for every cell.

The files are divided among the threads. Each thread returns its cells as one `CellColumns`, and
`cells_table` makes the table of them.
"""
function read_cells(info::InfoType, kind::Symbol, column::Vector{Int}, lmax::Real, ranges::Vector{Float64};
                    read_cpu::Bool, read_level::Bool, max_threads::Int, verbose::Bool,
                    show_progress::Bool, print_filenames::Bool)
    files    = _files_in_region(info, ranges; lmax)
    nthreads = clamp(max_threads, 1, Threads.nthreads())
    verbose && print_reading_setup(info, length(files), nthreads)

    paths = createpath(info.output, info.path)
    path, nheader, nvar = kind === :hydro   ? (paths.hydro, 6, info.nvarh) :
                          kind === :gravity ? (paths.gravity, 4, length(info.gravity_variable_list)) :
                                              (paths.rt, 6, info.nvarrt)
    _require_files(paths.amr, files)
    _require_files(path, files)

    nread  = count(>(0), column)
    bounds = [level_bounds(ranges, ilevel) for ilevel in 1:lmax]
    parts  = collect(Iterators.partition(files, cld(length(files), nthreads)))      # one for each thread
    cells  = Vector{CellColumns}(undef, length(parts))
    done   = Threads.Atomic{Int}(0)
    bar    = show_progress ? _progress(length(files); desc="Processing files: ", dt=0.1, showspeed=true,
                                       barlen=50, color=:green) : nothing

    @threads for n in eachindex(parts)
        mine = CellColumns(nread, read_level)
        for icpu in parts[n]
            file = getproc2string(path, icpu)
            print_filenames && println("Thread $(Threads.threadid()) processing: $file")
            try
                read_domain!(mine, icpu, getproc2string(paths.amr, icpu), file, info, nheader, nvar,
                             column, bounds, read_cpu)
            catch err
                println("Error processing file $icpu: $(sprint(showerror, err))")
                rethrow()
            end
            _progress_update!(bar, Threads.atomic_add!(done, 1) + 1)
            yield()                                 # other tasks of the session run in between
        end
        cells[n] = mine
    end

    _progress_finish!(bar)
    show_progress && println("\n✓ File processing complete! Combining results...")
    if verbose
        println("✓ Data combination complete!")
        println("Final data size: $(ncells(cells)) cells, $nread variables")
    end
    return cells
end

function print_reading_setup(info, nfiles, nthreads)
    println("📊 Processing Configuration:")
    println("   Total CPU files available: ", info.ncpu)
    println("   Files to be processed: ", nfiles)
    println("   Compute threads: ", nthreads)
    println("   GC threads: ", Threads.ngcthreads())
    nfiles < info.ncpu && println("   📍 Spatial filtering active: ", info.ncpu - nfiles, " files skipped")
    println()
end

# Add the cells of domain `icpu` to `cells`: the grids from `amrfile`, their variables from `varfile`.
function read_domain!(cells::CellColumns, icpu, amrfile, varfile, info, nheader, nvar, column, bounds, read_cpu)
    FortranFile(amrfile) do amr
        FortranFile(varfile) do var
            ngridfile = read_grid_counts(amr, info)
            skiplines(var, nheader)
            amr_start, var_start, ncells_before = position(amr.io), position(var.io), ncells(cells)
            for fast in (READ_OWN_BLOCKS[], false)
                read_levels!(cells, icpu, amr, var, ngridfile, info, nvar, column, bounds, read_cpu, fast) && break
                # the file is not laid out as the block sizes assume: read it again, record by record
                @warn "$(basename(amrfile)) is not laid out as expected; reading it record by record" maxlog=1
                Threads.atomic_add!(FILES_READ_RECORD_BY_RECORD, 1)
                drop_cells!(cells, ncells_before)
                seek(amr.io, amr_start)
                seek(var.io, var_start)
            end
        end
    end
    return cells
end

# How many grids the amr file `f` holds of every domain and boundary region (rows) at every level
# (columns). It leaves `f` where the blocks of level 1 begin.
function read_grid_counts(f, info)
    (; nlevelmax, nboundary, bound_key) = info.grid_info
    skiplines(f, 21)
    counts = zeros(Int32, info.ncpu, nlevelmax)
    read(f, counts)
    skiplines(f, 1)                                 # the counts of the whole run
    if nboundary > 0
        skiplines(f, 2)
        boundary = zeros(Int32, nboundary, nlevelmax)
        read(f, boundary)
        counts = [counts; boundary]
    end
    # free memory, ordering, domain walls (one record, or five for the bisection tree), coarse maps
    skiplines(f, any(isnan, bound_key) ? 10 : 6)
    return counts
end

# Add the cells of domain `icpu` at all levels to `cells`. `amr` and `var` stand where level 1 begins.
# With `fast`, return false if a file does not look as expected (see reader_blocks.jl).
function read_levels!(cells, icpu, amr, var, ngridfile, info, nvar, column, bounds, read_cpu, fast)
    ndim, twotondim = info.ndim, 2^info.ndim
    corner = (info.grid_info.nx, info.grid_info.ny, info.grid_info.nz) .÷ 2     # of the box, among boundary regions
    lmax   = length(bounds)
    for ilevel in 1:lmax
        ngrid  = ngridfile[icpu, ilevel]
        xg     = zeros(ngrid, ndim)                 # the centres of the grids
        son    = zeros(Int32, ngrid, twotondim)     # the finer grid in each cell, 0 for a leaf
        values = zeros(ngrid, twotondim, length(cells.vars))
        read_amr_level!(amr, ngridfile, icpu, ilevel, ndim, twotondim, xg, son, fast) &&
            read_var_level!(var, ngridfile, icpu, ilevel, twotondim, nvar, column, values, fast) ||
            return false
        collect_cells!(cells, ilevel, lmax, xg, son, corner, bounds[ilevel], values, icpu, read_cpu)
    end
    return true
end
