# A recommendation from the header of an output. Up to Mera 1.12 every getter stored one.

# Global flag to track if a recommendation was stored in this session
const MERA_AUTO_OPTIMIZATION_APPLIED = Ref(false)
const MERA_LAST_OPTIMIZATION_INFO = Ref{Union{Nothing, NamedTuple}}(nothing)

"""
    ensure_optimal_io!(info::InfoType; force_reoptimize=false, verbose=false) -> Bool

Deprecated, without effect on how fast Mera loads data. Store a recommended buffer size for a simulation
in environment variables. Up to Mera 1.12 the getters called this.

$(_IO_SETTINGS_NOTE)

# Arguments
- `info`: the output, from [`getinfo`](@ref)
- `force_reoptimize=false`: store it again for the same simulation
- `verbose=false`: print what is stored

# Returns
- `true` when a recommendation is stored, `false` when it failed
"""
function ensure_optimal_io!(info::InfoType; force_reoptimize=false, verbose=false)
    _io_settings_deprecated(:ensure_optimal_io!)
    verbose = checkverbose(verbose)
    # Check if we need to optimize
    current_sim_signature = (
        path = info.path,
        ncpu = info.ncpu,
        hydro = info.hydro,
        particles = info.particles,
        gravity = info.gravity
    )
    
    # Skip if already optimized for this exact simulation (unless forced)
    if !force_reoptimize && MERA_AUTO_OPTIMIZATION_APPLIED[] && 
       MERA_LAST_OPTIMIZATION_INFO[] == current_sim_signature
        return true
    end
    
    if verbose
        println("🔧 Auto-optimizing I/O settings for simulation...")
    end
    
    try
        # Calculate data types present
        data_types = String[]
        info.hydro && push!(data_types, "hydro")
        info.particles && push!(data_types, "particles") 
        info.gravity && push!(data_types, "gravity")
        
        total_files = info.ncpu * length(data_types)
        
        # Determine optimal buffer sizes based on simulation size
        buffer_config = Dict{String, Any}()
        
        if info.ncpu <= 256
            # Small simulations: Conservative settings
            buffer_config["read_buffer_kb"] = 64
            buffer_config["write_buffer_kb"] = 32
            buffer_config["parallel_files"] = min(4, Threads.nthreads())
            optimization_tier = "Small Scale"
            
        elseif info.ncpu <= 1024
            # Medium simulations: Balanced approach
            buffer_config["read_buffer_kb"] = 128
            buffer_config["write_buffer_kb"] = 64
            buffer_config["parallel_files"] = min(8, Threads.nthreads())
            optimization_tier = "Medium Scale"
            
        else
            # Large simulations: Aggressive optimization
            buffer_config["read_buffer_kb"] = 256
            buffer_config["write_buffer_kb"] = 128
            buffer_config["parallel_files"] = min(16, Threads.nthreads())
            optimization_tier = "Large Scale"
        end
        
        # Apply the configuration using environment variables (safer approach)
        ENV["MERA_BUFFER_SIZE"] = string(buffer_config["read_buffer_kb"] * 1024)
        ENV["MERA_CACHE_ENABLED"] = "true"
        ENV["MERA_LARGE_BUFFERS"] = "true"
        
        # Update tracking variables
        MERA_AUTO_OPTIMIZATION_APPLIED[] = true
        MERA_LAST_OPTIMIZATION_INFO[] = current_sim_signature
        
        if verbose
            println("✅ I/O optimization applied automatically")
            println("   Buffer size: $(buffer_config["read_buffer_kb"]) KB")
            println("   Optimization tier: $optimization_tier")
            println("   Total files: $total_files")
        end
        
        return true
        
    catch e
        if verbose
            println("⚠️ Auto-optimization failed: $e")
            println("   Continuing with default settings...")
        end
        return false
    end
end

"""
    reset_auto_optimization!()

Deprecated, without effect on how fast Mera loads data. Forget for which simulation
[`ensure_optimal_io!`](@ref) stored a recommendation, so that the next load stores one again.

$(_IO_SETTINGS_NOTE)

Returns `nothing`.
"""
function reset_auto_optimization!()
    _io_settings_deprecated(:reset_auto_optimization!)
    MERA_AUTO_OPTIMIZATION_APPLIED[] = false
    MERA_LAST_OPTIMIZATION_INFO[] = nothing
end

"""
    show_auto_optimization_status()

Deprecated, without effect on how fast Mera loads data. Print for which simulation
[`ensure_optimal_io!`](@ref) stored a recommendation.

$(_IO_SETTINGS_NOTE)

Returns `nothing`.
"""
function show_auto_optimization_status()
    _io_settings_deprecated(:show_auto_optimization_status)
    println("🔧 AUTOMATIC I/O OPTIMIZATION STATUS")
    println("="^40)
    
    if MERA_AUTO_OPTIMIZATION_APPLIED[]
        last_info = MERA_LAST_OPTIMIZATION_INFO[]
        if last_info !== nothing
            println("Status: ✅ ACTIVE")
            println("Last optimized simulation:")
            println("  Path: $(basename(last_info.path))")
            println("  CPUs: $(last_info.ncpu)")
            
            data_types = String[]
            last_info.hydro && push!(data_types, "hydro")
            last_info.particles && push!(data_types, "particles")
            last_info.gravity && push!(data_types, "gravity")
            
            println("  Data types: $(join(data_types, ", "))")
            println("  Total files: $(last_info.ncpu * length(data_types))")
        else
            println("Status: ✅ ACTIVE (details unavailable)")
        end
    else
        println("Status: 🔄 nothing stored")
    end
    
    println()
    println("💡 ensure_optimal_io!(info) stores a buffer size that follows the number of files.")
    println("   Mera's readers do not use it, so it does not change how fast data loads.")
end
