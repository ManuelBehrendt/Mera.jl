function gethydrodata(dataobject::InfoType,
                     Nnvarh::Int,
                     nvarh_corr::Array{Int,1},
                     lmax::Real,
                     ranges::Array{Float64,1},
                     print_filenames::Bool,
                     show_progress::Bool,
                     verbose::Bool,
                     read_cpu::Bool,
                     read_level::Bool,
                     max_threads::Int=Threads.nthreads())

    # ═══════════════════════════════════════════════════════════════════════════════
    # SECTION 1: INITIALIZATION AND SETUP
    # ═══════════════════════════════════════════════════════════════════════════════
    
    kind = Float64 # Data type for all floating point arrays
    xmin, xmax, ymin, ymax, zmin, zmax = ranges # Extract spatial bounds from input

    # Extract simulation metadata
    path = dataobject.path
    overview = dataobject.grid_info
    nvarh = dataobject.nvarh  # Number of hydro variables
    cpu_overview = dataobject.grid_info

    # Calculate dimensions for AMR cell indexing
    twotondim = 2^dataobject.ndim        # Number of cells per grid (2^3=8 for 3D)
    twotondim_float = 2.0^dataobject.ndim # Floating point version for calculations

    # Grid center coordinates for coordinate transformations
    xbound = [round(dataobject.grid_info.nx/2, RoundDown),
              round(dataobject.grid_info.ny/2, RoundDown),
              round(dataobject.grid_info.nz/2, RoundDown)]

    # Arrays to store grid information for each CPU and refinement level
    ngridfile = zeros(Int32, dataobject.ncpu+dataobject.grid_info.nboundary, dataobject.grid_info.nlevelmax)
    ngridlevel = zeros(Int32, dataobject.ncpu, dataobject.grid_info.nlevelmax)
    if dataobject.grid_info.nboundary > 0
        ngridbound = zeros(Int32, dataobject.grid_info.nboundary, dataobject.grid_info.nlevelmax)
    end

    # ═══════════════════════════════════════════════════════════════════════════════
    # SECTION 2: FILE SELECTION
    # ═══════════════════════════════════════════════════════════════════════════════

    # Only the files that can hold cells of the region are read
    cpu_list = _files_in_region(dataobject, ranges; lmax)
    ncpu_read = length(cpu_list)

    # ═══════════════════════════════════════════════════════════════════════════════
    # SECTION 3: DISPLAY PROCESSING CONFIGURATION
    # ═══════════════════════════════════════════════════════════════════════════════
    
    if verbose 
        println("📊 Processing Configuration:")
        println("   Total CPU files available: $(dataobject.ncpu)")
        println("   Files to be processed: $ncpu_read")  # Shows effect of spatial filtering
        println("   Compute threads: $(min(max_threads, Threads.nthreads()))")
        
        # Check for parallel garbage collection threads (Julia 1.10+)
        try
            if isdefined(Base.Threads, :ngcthreads)
                println("   GC threads: $(Base.Threads.ngcthreads())")
            elseif isdefined(Base.GC, :gc_num_threads)
                println("   GC threads: $(Base.GC.gc_num_threads())")
            else
                println("   GC threads: Not available (Julia < 1.10)")
            end
        catch
            println("   GC threads: Not available in this version")
        end
        
        # Show how many files were skipped due to spatial filtering
        if ncpu_read < dataobject.ncpu
            println("   📍 Spatial filtering active: $(dataobject.ncpu - ncpu_read) files skipped")
        end
        println()
    end

    # ═══════════════════════════════════════════════════════════════════════════════
    # SECTION 4: GRID HIERARCHY SETUP FOR AMR DATA STRUCTURE
    # ═══════════════════════════════════════════════════════════════════════════════
    
    # Create grid hierarchy for adaptive mesh refinement (AMR) levels
    grid = fill(LevelType(0,0,0,0,0,0), lmax)
    for ilevel=1:lmax
        # Calculate grid dimensions at this refinement level
        nx_full = Int32(2^ilevel)
        ny_full = nx_full
        nz_full = nx_full

        # Convert spatial bounds to grid indices at this level
        imin = floor(Int32, xmin * nx_full) + 1
        imax = floor(Int32, xmax * nx_full) + 1
        jmin = floor(Int32, ymin * ny_full) + 1
        jmax = floor(Int32, ymax * ny_full) + 1
        kmin = floor(Int32, zmin * nz_full) + 1
        kmax = floor(Int32, zmax * nz_full) + 1

        # Store grid bounds for this level
        grid[ilevel] = LevelType(imin, imax, jmin, jmax, kmin, kmax)
    end

    # Create file path structure for AMR and hydro data files
    fnames = createpath(dataobject.output, path)
    _require_files(fnames.amr, cpu_list)
    _require_files(fnames.hydro, cpu_list)

    # ═══════════════════════════════════════════════════════════════════════════════
    # SECTION 5: MULTITHREADING SETUP AND PROGRESS TRACKING
    # ═══════════════════════════════════════════════════════════════════════════════
    
    # Configure multithreading: divide CPU files into chunks for parallel processing
    effective_threads = min(max_threads, Threads.nthreads())
    chunk_size = max(1, ceil(Int, ncpu_read / effective_threads))
    chunks = [cpu_list[i:min(i+chunk_size-1, ncpu_read)] for i in 1:chunk_size:ncpu_read]

    # Pre-allocate array to store results from each thread
    chunk_results = Vector{CellColumns}(undef, length(chunks))

    # Setup thread-safe progress tracking
    progress_bar = nothing
    progress_counter = Threads.Atomic{Int}(0)  # Atomic counter for thread safety
    
    if show_progress
        progress_bar = _progress(ncpu_read, 
                               desc="Processing files: ",
                               dt=0.1,           # Update frequency
                               showspeed=true,   # Show files/second
                               barlen=50,        # Progress bar width
                               color=:green)     # Visual styling
    end

    # ═══════════════════════════════════════════════════════════════════════════════
    # SECTION 6: MAIN MULTITHREADED FILE PROCESSING LOOP
    # ═══════════════════════════════════════════════════════════════════════════════
    
    @threads for chunk_idx in 1:length(chunks)
        tid = Threads.threadid()  # Get current thread ID for debugging
        chunk = chunks[chunk_idx]  # Get list of CPU files for this thread
        
        # Create thread-local data containers to avoid race conditions
        local mine = CellColumns(Nnvarh, read_level)   # this thread's cells, in chunked columns

        # Process each CPU file in this thread's chunk
        for (local_k, icpu) in enumerate(chunk)
            
            # Thread-local geometry array (each thread needs its own copy)
            xc = zeros(kind, 8, 3)
            
            try
                # ═══════════════════════════════════════════════════════════════
                # SUBSECTION 6A: READ AMR STRUCTURE DATA
                # ═══════════════════════════════════════════════════════════════
                
                # Open AMR file containing grid structure information
                amrpath = getproc2string(fnames.amr, icpu)
                f_amr = FortranFile(amrpath)

                skiplines(f_amr, 21)  # Skip AMR file header

                # Read grid count information for each level (thread-safe local copy)
                local_ngridlevel = zeros(Int32, dataobject.ncpu, dataobject.grid_info.nlevelmax)
                read(f_amr, local_ngridlevel)
                
                # Create thread-local copy of grid file structure
                local_ngridfile = zeros(Int32, dataobject.ncpu+dataobject.grid_info.nboundary, dataobject.grid_info.nlevelmax)
                local_ngridfile[1:dataobject.ncpu, 1:dataobject.grid_info.nlevelmax] = local_ngridlevel

                skiplines(f_amr, 1)

                # Handle boundary conditions if present
                if dataobject.grid_info.nboundary > 0
                    skiplines(f_amr, 2)
                    local_ngridbound = zeros(Int32, dataobject.grid_info.nboundary, dataobject.grid_info.nlevelmax)
                    read(f_amr, local_ngridbound)
                    local_ngridfile[(dataobject.ncpu+1):(dataobject.ncpu+overview.nboundary),1:dataobject.grid_info.nlevelmax] = local_ngridbound
                end

                # free memory, ordering, domain walls (one record, or five for the bisection tree), coarse maps
                skiplines(f_amr, any(isnan, dataobject.grid_info.bound_key) ? 10 : 6)

                # ═══════════════════════════════════════════════════════════════
                # SUBSECTION 6B: OPEN HYDRO DATA FILE
                # ═══════════════════════════════════════════════════════════════
                
                # Open corresponding hydro file containing physical variables
                hydropath = getproc2string(fnames.hydro, icpu)
                if print_filenames println("Thread $tid processing: $hydropath") end
                f_hydro = FortranFile(hydropath)

                skiplines(f_hydro, 6)  # Skip hydro file header

                # where the levels begin, to read the file again record by record if needed
                amr_start = position(f_amr.io)
                var_start = position(f_hydro.io)
                ncells_before = ncells(mine)

                # ═══════════════════════════════════════════════════════════════
                # SUBSECTION 6C: LOOP OVER AMR REFINEMENT LEVELS
                # ═══════════════════════════════════════════════════════════════

                for fast in (READ_OWN_BLOCKS[], false)
                    complete = true
                    for ilevel=1:lmax
                        nx_full = Int32(2^ilevel)
                        ny_full = nx_full
                        nz_full = nx_full
                        xc = geometry(twotondim_float, ilevel, xc)  # Cell center offsets

                        # this domain's grids at this level: centres, son indices, variables
                        ngrida = local_ngridfile[icpu, ilevel]
                        xg = zeros(kind, ngrida, dataobject.ndim)
                        son = zeros(Int32, ngrida, twotondim)
                        vara = zeros(kind, ngrida, twotondim, Nnvarh)

                        complete = read_amr_level!(f_amr, local_ngridfile, icpu, ilevel,
                                                   dataobject.ndim, twotondim, xg, son, fast) &&
                                   read_var_level!(f_hydro, local_ngridfile, icpu, ilevel,
                                                   twotondim, nvarh, nvarh_corr, vara, fast)
                        complete || break

                        # Convert AMR grid data to cell-based data with spatial filtering
                        if ngrida > 0
                            collect_cells!(mine, ilevel, lmax, xg, xc, son, xbound,
                                           nx_full, grid[ilevel], vara, icpu, read_cpu)
                        end
                    end # End loop over AMR levels
                    complete && break

                    # the file is not laid out as the block sizes assume: read it record by record
                    @warn "$(basename(amrpath)) is not laid out as expected; reading it record by record" maxlog=1
                    Threads.atomic_add!(FILES_READ_RECORD_BY_RECORD, 1)
                    drop_cells!(mine, ncells_before)
                    seek(f_amr.io, amr_start)
                    seek(f_hydro.io, var_start)
                end

                # Close files for this CPU
                close(f_amr)
                close(f_hydro)

                # Update progress bar in thread-safe manner
                if show_progress && progress_bar !== nothing
                    current = Threads.atomic_add!(progress_counter, 1)
                    _progress_update!(progress_bar, current)
                end

            catch e
                # Handle errors while maintaining progress tracking
                if show_progress && progress_bar !== nothing
                    current = Threads.atomic_add!(progress_counter, 1)
                    _progress_update!(progress_bar, current)
                end
                println("Error processing file $icpu: $(sprint(showerror, e))")
                rethrow(e)
            end
            
            # Yield CPU control periodically for better thread scheduling
            if local_k % 5 == 0
                yield()
            end
        end # End loop over files in chunk
        
        # Store this thread's results
        chunk_results[chunk_idx] = mine

    end # End multithreaded loop over chunks

    # ═══════════════════════════════════════════════════════════════════════════════
    # SECTION 7: COMBINE RESULTS FROM ALL THREADS
    # ═══════════════════════════════════════════════════════════════════════════════
    
    if show_progress && progress_bar !== nothing
        _progress_finish!(progress_bar)
        println("\n✓ File processing complete! Combining results...")
    end
    
    if verbose
        println("✓ Data combination complete!")
        println("Final data size: $(ncells(chunk_results)) cells, $(Nnvarh) variables")
    end
    return chunk_results     # the threads' cells; cells_table makes the table
end

# ═══════════════════════════════════════════════════════════════════════════════════
# HELPER FUNCTION: CALCULATE CELL GEOMETRY FOR AMR GRIDS
# ═══════════════════════════════════════════════════════════════════════════════════

function geometry(twotondim_float::Float64, ilevel::Int, xc::Array{Float64,2})
    """
    Calculate relative positions of cells within each AMR grid.
    For 3D: 8 cells per grid arranged in a 2×2×2 pattern.
    Returns cell center offsets relative to grid center.
    """
    dx = 0.5^ilevel  # Cell size at this refinement level
    for (ind, iind) in enumerate(1.:twotondim_float)
        # Convert linear cell index to 3D coordinates (i,j,k)
        iiz = round((iind-1)/4, RoundDown)        # z-coordinate (0 or 1)
        iiy = round((iind-1-4*iiz)/2, RoundDown)  # y-coordinate (0 or 1)  
        iix = round((iind-1-2*iiy-4*iiz), RoundDown)  # x-coordinate (0 or 1)

        # Calculate cell center offset from grid center
        xc[ind,1] = (iix-0.5)*dx  # x-offset
        xc[ind,2] = (iiy-0.5)*dx  # y-offset
        xc[ind,3] = (iiz-0.5)*dx  # z-offset
    end
    return xc
end
