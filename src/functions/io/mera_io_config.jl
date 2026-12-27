# The recommendation of adaptive_io.jl under names for users, and by hand. See the note there.

"""
    optimize_mera_io(simulation_path::String, output_num::Int; benchmark=false, quiet=false) -> Bool

Deprecated, without effect on how fast Mera loads data. Recommend a buffer size for the files of an
output and store it in environment variables: 32 KB below 50 files, 64 KB below 200, 128 KB below 500,
256 KB below 1000, 512 KB above.

$(_IO_SETTINGS_NOTE)

# Arguments
- `simulation_path`: the folder with the RAMSES outputs
- `output_num`: the number of the output, e.g. 300
- `benchmark=false`: also time one load for each buffer size, see [`benchmark_mera_io`](@ref)
- `quiet=false`: print nothing

# Returns
- `true` when the settings were stored, `false` when the output could not be analysed

# Examples
```julia
optimize_mera_io("/path/to/simulation", 300)

optimize_mera_io("/path/to/simulation", 300, quiet=true)
```
"""
function optimize_mera_io(simulation_path::String, output_num::Int; benchmark=false, quiet=false)
    _io_settings_deprecated(:optimize_mera_io)
    return smart_io_setup(simulation_path, output_num, benchmark=benchmark, verbose=!quiet)
end

"""
    configure_mera_io(; buffer_size="auto", cache=true, large_buffers=true, show_config=true)

Deprecated, without effect on how fast Mera loads data. Store I/O settings by hand in the environment
variables `MERA_BUFFER_SIZE`, `MERA_CACHE_ENABLED` and `MERA_LARGE_BUFFERS`.

$(_IO_SETTINGS_NOTE)

# Arguments
- `buffer_size`: one of "16KB", "32KB", "64KB", "128KB", "256KB", "512KB", "1MB", "2MB", or "auto" for 64KB
- `cache=true`, `large_buffers=true`: the two switches
- `show_config=true`: print the settings

# Examples
```julia
configure_mera_io(buffer_size="128KB")

configure_mera_io(buffer_size="64KB", cache=false)
```

Returns `true`.
"""
function configure_mera_io(; buffer_size="auto", cache=true, large_buffers=true, show_config=true)
    _io_settings_deprecated(:configure_mera_io)
    # Parse buffer size
    if buffer_size == "auto"
        buffer_bytes = 65536  # 64KB default
    else
        # Parse user-friendly buffer size strings
        size_map = Dict(
            "16KB" => 16384,   "32KB" => 32768,   "64KB" => 65536,
            "128KB" => 131072, "256KB" => 262144, "512KB" => 524288,
            "1MB" => 1048576,  "2MB" => 2097152
        )
        
        if haskey(size_map, buffer_size)
            buffer_bytes = size_map[buffer_size]
        else
            @warn "Unknown buffer size '$buffer_size', using 64KB default"
            buffer_bytes = 65536
        end
    end
    
    # Apply settings
    ENV["MERA_BUFFER_SIZE"] = string(buffer_bytes)
    ENV["MERA_CACHE_ENABLED"] = string(cache)
    ENV["MERA_LARGE_BUFFERS"] = string(large_buffers)
    
    if show_config
        show_mera_config()
    end
    
    return true
end

"""
    show_mera_config()

Deprecated, without effect on how fast Mera loads data. Print the I/O settings that
[`configure_mera_io`](@ref) and [`optimize_mera_io`](@ref) store.

$(_IO_SETTINGS_NOTE)

# Example
```julia
julia> show_mera_config()
🔧 MERA I/O CONFIGURATION
========================
Buffer size:     128KB (131072 bytes)
File caching:    Enabled ✅
Large buffers:   Enabled ✅
Cache entries:   3 files cached
Status:          Optimized for large simulations
```

Returns `nothing`.
"""
function show_mera_config()
    _io_settings_deprecated(:show_mera_config)
    println("🔧 MERA I/O CONFIGURATION")
    println("="^30)
    
    # Get current settings
    buffer_size = parse(Int, get(ENV, "MERA_BUFFER_SIZE", "65536"))
    cache_enabled = get(ENV, "MERA_CACHE_ENABLED", "true") == "true"
    large_buffers = get(ENV, "MERA_LARGE_BUFFERS", "true") == "true"
    
    # Display in user-friendly format
    buffer_kb = buffer_size ÷ 1024
    println("Buffer size:     $(buffer_kb)KB ($(buffer_size) bytes)")
    println("File caching:    $(cache_enabled ? "Enabled ✅" : "Disabled ❌")")
    println("Large buffers:   $(large_buffers ? "Enabled ✅" : "Disabled ❌")")
    
    # Show cache statistics if available
    if @isdefined(MERA_INFO_CACHE) && cache_enabled
        cache_count = length(MERA_INFO_CACHE)
        println("Cache entries:   $cache_count files cached")
    end
    
    # Performance assessment
    if buffer_size >= 131072 && cache_enabled && large_buffers
        println("Status:          🚀 Optimized for large simulations")
    elseif buffer_size >= 65536 && cache_enabled
        println("Status:          ✅ Well optimized")
    elseif buffer_size <= 32768
        println("Status:          ⚠️  Basic settings (consider optimization)")
    else
        println("Status:          📊 Custom configuration")
    end
    
    println()
    println("💡 To make these settings permanent:")
    println("   Add to your ~/.bashrc or ~/.zshrc:")
    println("   export MERA_BUFFER_SIZE=$buffer_size")
    println("   export MERA_CACHE_ENABLED=$cache_enabled")
    println("   export MERA_LARGE_BUFFERS=$large_buffers")
end

"""
    reset_mera_io()

Deprecated, without effect on how fast Mera loads data. Set the I/O settings of
[`configure_mera_io`](@ref) back to their defaults and empty the cache.

$(_IO_SETTINGS_NOTE)

# Example
```julia
julia> reset_mera_io()
🔄 MERA I/O RESET
=================
✅ Buffer size reset to 64KB (default)
✅ File caching enabled (default)
✅ Cache cleared (0 entries removed)
✅ Settings reset to defaults
```

Returns `nothing`.
"""
function reset_mera_io()
    _io_settings_deprecated(:reset_mera_io)
    println("🔄 MERA I/O RESET")
    println("="^20)
    
    # Reset to defaults
    ENV["MERA_BUFFER_SIZE"] = "65536"      # 64KB default
    ENV["MERA_CACHE_ENABLED"] = "true"     # Enable caching by default
    ENV["MERA_LARGE_BUFFERS"] = "true"     # Enable large buffers by default
    
    # Clear cache if it exists
    cache_cleared = 0
    if @isdefined(MERA_INFO_CACHE)
        cache_cleared = length(MERA_INFO_CACHE)
        empty!(MERA_INFO_CACHE)
    end
    
    println("✅ Buffer size reset to 64KB (default)")
    println("✅ File caching enabled (default)")
    println("✅ Cache cleared ($cache_cleared entries removed)")
    println("✅ Settings reset to defaults")
    println()
    println("💡 Your Mera session now uses default I/O settings")
end

"""
    benchmark_mera_io(simulation_path::String, output_num::Int; 
                     test_sizes=["32KB", "64KB", "128KB", "256KB"])

Deprecated, without effect on how fast Mera loads data. Load the levels up to 6 of an output once for
each buffer size, print the times and store the size of the fastest load, see
[`benchmark_buffer_sizes`](@ref).

$(_IO_SETTINGS_NOTE)

To measure how fast your storage and your threads read an output, use [`run_reading_benchmark`](@ref).

# Arguments
- `simulation_path`: Path to your RAMSES simulation directory
- `output_num`: Output number to test with
- `test_sizes`: Array of buffer sizes to test (as strings)

# Returns
- Dictionary with benchmark results and recommended optimal settings

# Example
```julia
# Standard benchmark
results = benchmark_mera_io("/path/to/simulation", 300)

# Custom buffer sizes to test
results = benchmark_mera_io("/path/to/simulation", 300, 
                           test_sizes=["64KB", "128KB", "256KB", "512KB"])

results["optimal_buffer_size"]
```
"""
function benchmark_mera_io(simulation_path::String, output_num::Int; 
                          test_sizes=["32KB", "64KB", "128KB", "256KB"])
    _io_settings_deprecated(:benchmark_mera_io)
    
    println("🧪 MERA I/O BENCHMARK")
    println("="^25)
    println("Simulation: $simulation_path")
    println("Output: $output_num")
    println("Testing: $(join(test_sizes, ", "))")
    println()
    
    # Convert string sizes to bytes
    size_map = Dict(
        "16KB" => 16384,   "32KB" => 32768,   "64KB" => 65536,
        "128KB" => 131072, "256KB" => 262144, "512KB" => 524288,
        "1MB" => 1048576,  "2MB" => 2097152
    )
    
    test_sizes_bytes = [size_map[size] for size in test_sizes if haskey(size_map, size)]
    
    # Run benchmark
    benchmark_result = benchmark_buffer_sizes(simulation_path, output_num, 
                                            test_sizes=test_sizes_bytes, verbose=true)
    
    if benchmark_result !== nothing
        optimal_buffer = benchmark_result["optimal_buffer"]
        optimal_kb = optimal_buffer ÷ 1024
        
        # Create user-friendly results
        results = Dict(
            "optimal_buffer_size" => "$(optimal_kb)KB",
            "optimal_buffer_bytes" => optimal_buffer,
            "optimal_time" => benchmark_result["optimal_time"],
            "all_results" => benchmark_result["all_results"],
            "performance_improvement" => "See benchmark output above"
        )
        
        println()
        println("✅ Benchmark complete!")
        println("🏆 Optimal setting: $(optimal_kb)KB buffer")
        println("⚙️  Settings have been automatically applied")
        
        return results
    else
        @warn "Benchmark failed - no valid results"
        return nothing
    end
end

"""
    mera_io_status()

Deprecated, without effect on how fast Mera loads data. Return the settings of
[`show_mera_config`](@ref) as one line of text.

$(_IO_SETTINGS_NOTE)

# Example
```julia
julia> mera_io_status()
"I/O: 128KB buffer, cache enabled (5 files), optimized ✅"
```
"""
function mera_io_status()
    _io_settings_deprecated(:mera_io_status)
    buffer_kb = parse(Int, get(ENV, "MERA_BUFFER_SIZE", "65536")) ÷ 1024
    cache_enabled = get(ENV, "MERA_CACHE_ENABLED", "true") == "true"
    cache_count = 0
    
    if @isdefined(MERA_INFO_CACHE) && cache_enabled
        cache_count = length(MERA_INFO_CACHE)
    end
    
    cache_info = cache_enabled ? "cache enabled ($cache_count files)" : "cache disabled"
    status = buffer_kb >= 128 && cache_enabled ? "optimized ✅" : "basic settings"
    
    return "I/O: $(buffer_kb)KB buffer, $cache_info, $status"
end

# Export the main user-facing functions
export optimize_mera_io, configure_mera_io, show_mera_config, reset_mera_io, 
       benchmark_mera_io, mera_io_status
