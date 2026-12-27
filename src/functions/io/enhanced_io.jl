# The I/O settings: buffer sizes in environment variables and a cache for files. The readers of Mera never
# used them. The 15 exported functions of this folder are deprecated since Mera 1.13 and go with Mera 2.

const _IO_SETTINGS_NOTE = """
!!! warning "Deprecated since Mera 1.13, will be removed in Mera 2"
    This does not change how fast Mera loads data. The settings are kept in environment variables such as
    `MERA_BUFFER_SIZE`, and the readers of Mera do not use them. What makes loading faster: a smaller
    region or level range, only the variables you need, more threads (`max_threads`), and Mera files
    ([`savedata`](@ref))."""

# Said once per session, by the first of these functions that is called.
const _IO_SETTINGS_WARNED = Ref(false)
function _io_settings_deprecated(name::Symbol)
    _IO_SETTINGS_WARNED[] && return nothing
    _IO_SETTINGS_WARNED[] = true
    @warn "[Mera]: `$name` and the other I/O settings are deprecated and will be removed in Mera 2. They never changed " *
          "how fast Mera loads data. Faster loading: a smaller region, fewer variables, more threads, Mera files (savedata)."
    return nothing
end

# Initialize cache variables if not already defined
if !@isdefined(MERA_INFO_CACHE)
    const MERA_INFO_CACHE = Dict{String, Any}()
end
if !@isdefined(MERA_CACHE_ENABLED)
    const MERA_CACHE_ENABLED = get(ENV, "MERA_CACHE_ENABLED", "true") == "true"
end
if !@isdefined(MERA_USE_LARGE_BUFFERS)
    const MERA_USE_LARGE_BUFFERS = get(ENV, "MERA_LARGE_BUFFERS", "true") == "true"
end

# Runtime cache switch: consulted per call so configure_mera_io(cache=false) /
# ENV["MERA_CACHE_ENABLED"] take effect immediately (the load-time consts above
# froze the ENV value at package load, which made the config toggles inert;
# they are kept only for backward compatibility).
_mera_cache_enabled() = get(ENV, "MERA_CACHE_ENABLED", "true") == "true"

"""
    enhanced_fortran_read(file_path, read_function; use_cache=true)

Return `read_function(file_path)` and keep the result until the file changes. The readers of Mera do not
use it; `configure_mera_io(cache=false)` or `ENV["MERA_CACHE_ENABLED"]="false"` turn the cache off.
"""
function enhanced_fortran_read(file_path::String, read_function::Function; use_cache=true)
    # Check cache first for repeated reads
    if use_cache && _mera_cache_enabled() && haskey(MERA_INFO_CACHE, file_path)
        cache_entry = MERA_INFO_CACHE[file_path]
        # Check if file hasn't been modified since caching
        if isfile(file_path) && stat(file_path).mtime <= cache_entry[:mtime]
            return cache_entry[:data]
        else
            # File modified, remove stale cache entry
            delete!(MERA_INFO_CACHE, file_path)
        end
    end
    
    # Enhanced file reading with optimized buffer
    result = nothing
    try
        result = read_function(file_path)
        
        # Cache result if enabled and successful
        if use_cache && _mera_cache_enabled() && result !== nothing
            MERA_INFO_CACHE[file_path] = Dict(
                :data => result,
                :mtime => stat(file_path).mtime,
                :cached_at => now()
            )
        end
        
        return result
        
    catch e
        # Enhanced error handling with context
        if isa(e, EOFError)
            @warn "RAMSES file read failed with EOFError, trying fallback method" file_path
            rethrow(e)
        else
            @error "Enhanced file reading failed" file_path error=e
            rethrow(e)
        end
    end
end

"""
    clear_mera_cache!()

Deprecated, without effect on how fast Mera loads data. Empty the cache for files and print how many
entries were dropped.

$(_IO_SETTINGS_NOTE)

The getters do not use this cache: [`getinfo`](@ref) and the readers read the files of the simulation at
every call, so a change on disc is seen at once. See [`show_mera_cache_stats`](@ref).

Returns `nothing`.
"""
function clear_mera_cache!()
    _io_settings_deprecated(:clear_mera_cache!)
    if @isdefined(MERA_INFO_CACHE)
        cache_size = length(MERA_INFO_CACHE)
        empty!(MERA_INFO_CACHE)
        println("MERA file cache cleared ($cache_size entries removed)")
    else
        println("MERA cache not initialized yet")
    end
end

"""
    show_mera_cache_stats()

Deprecated, without effect on how fast Mera loads data. Print the files in the cache that
[`clear_mera_cache!`](@ref) empties. The getters do not use this cache, so it is empty unless your own
code fills it.

$(_IO_SETTINGS_NOTE)

Returns `nothing`.
"""
function show_mera_cache_stats()
    _io_settings_deprecated(:show_mera_cache_stats)
    if !@isdefined(MERA_INFO_CACHE) || isempty(MERA_INFO_CACHE)
        println("MERA cache: empty")
    else
        println("MERA cache: $(length(MERA_INFO_CACHE)) entries")
        for (path, entry) in MERA_INFO_CACHE
            println("  • $(basename(path)) (cached: $(entry[:cached_at]))")
        end
    end
end

# Environment variable configuration helpers removed
# (Now handled by mera_io_config.jl)

