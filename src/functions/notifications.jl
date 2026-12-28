# ====================================================================================
# Notifications Module for MERA
# 
# This module contains all notification-related functionality including:
# - Email notifications (bell, notifyme)
# - Zulip messaging with image support
# - Cross-platform system information helpers
# - Output capturing capabilities
# ====================================================================================

"""
    bell(sound = nothing)

Play a short notification sound, e.g. when a long calculation finishes.

Pick the sound in any of these ways (first match wins):
1. **by name**: `bell(:chime)` (a `Symbol` or `String`);
2. **by number**: `bell(2)` (the position shown by `bell(:list)`, also a numeric
   string like `bell("2")`);
3. **a configured default**: `[bell] sound = "gong"` in `~/.mera.toml`, the
   `MERA_BELL_SOUND` environment variable, or the legacy `~/bell.txt`
   (see [`mera_config`](@ref));
4. **the built-in fallback**: `:strum` (the original Mera sound).

**19 sounds ship with Mera.** List them with their numbers using `bell(:list)`:
`arpeggio`, `bell`, `bird`, `bloop`, `bongo`, `chime`, `coin`, `coindrop`,
`cosmic`, `ding`, `done`, `door`, `frog`, `gong`, `knock`, `oscillations`,
`owl`, `strum`, `whistle`.

You can also drop your own `*.wav` into the package's `src/sounds/` folder and
select it by its file name or number.

```julia
bell()            # the configured default, else :strum
bell(:gong)       # a deep blooming gong
bell("chime")     # a glassy three-note chime
bell(4)           # the 4th sound in bell(:list)
bell(:list)       # print the numbered catalogue of available sounds
```

Returns `nothing`.
"""
function bell(sound = nothing)
    sounddir  = joinpath(@__DIR__, "../sounds/")
    available = sort([splitext(f)[1] for f in readdir(sounddir) if endswith(lowercase(f), ".wav")])

    if sound === :list || sound == "list"
        println("Available bell sounds:")
        for (i, s) in enumerate(available)
            println("  ", lpad(i, 2), ". ", s)
        end
        println("Select by name or number, e.g. bell(:gong) or bell(",
                findfirst(==("gong"), available), ").")
        println("Or set a default in ~/.mera.toml:  [bell]  sound = \"gong\"  (name or number).")
        return
    end

    fallback = _bell_default_sound(available)
    name = sound === nothing ? fallback : _bell_resolve(sound, available)
    if name === nothing
        @warn "bell: unknown sound \"$sound\". Run bell(:list) to see choices. Using \"$fallback\"."
        name = fallback
    end

    y, fs = wavread(joinpath(sounddir, name * ".wav"))
    try
        wavplay(y, fs)
    catch e
        @warn "bell: could not play audio (no sound device?)." exception = e
    end
    return
end

# Map a user selection (name, Symbol, integer, or numeric string) to a bundled sound
# name; return `nothing` when it matches nothing. Numbers are 1-based indices into the
# sorted `available` list (the order shown by `bell(:list)`).
function _bell_resolve(spec, available)
    if spec isa Integer
        return 1 <= spec <= length(available) ? available[spec] : nothing
    end
    s = strip(String(spec))
    n = tryparse(Int, s)
    if n !== nothing
        return 1 <= n <= length(available) ? available[n] : nothing
    end
    return s in available ? s : nothing
end

# Resolve the default sound: `[bell] sound` from ~/.mera.toml, MERA_BELL_SOUND, or the
# legacy ~/bell.txt (see mera_config), a sound name or its number, falling back to
# "strum". `raw` is a keyword so the resolution can be unit-tested without touching $HOME.
function _bell_default_sound(available; raw = config_get("bell", "sound", nothing))
    if raw !== nothing
        s = strip(String(raw))
        if !isempty(s)
            name = _bell_resolve(s, available)
            name === nothing || return name
            @warn "bell: configured sound \"$s\" is unknown; using fallback. Run bell(:list)."
        end
    end
    return "strum" in available ? "strum" : (isempty(available) ? "ding" : first(available))
end



# Re-encoding can make a file LARGER: downscaled noise compresses worse than the original
# PNG. Returning the bigger file defeats the purpose, so keep whichever is smaller.
function _keep_smaller(original::String, candidate::String)
    return filesize(candidate) < filesize(original) ? (candidate, true) : (original, false)
end

# Image optimization function for Zulip uploads using existing Mera dependencies
"""
    optimize_image_for_zulip(image_path; max_dimension=1024, max_file_size=1_000_000)

Shrink an image so it uploads comfortably to Zulip, returning a path to use.

Downscales past `max_dimension` and re-encodes to approach `max_file_size`. Re-encoding can
make an already-small PNG *larger*, so the result is whichever file is genuinely smaller:
the original is returned unchanged when optimisation would not help.
"""
function optimize_image_for_zulip(image_path::String; max_dimension=1024, max_file_size=1_000_000)
    try
        # Check file size first
        current_size = stat(image_path).size
        
        # If file is already small enough, no need to optimize
        if current_size <= max_file_size
            # Still check image dimensions if we have ImageTransformations
            try
                img = load(image_path)
                img_size = size(img)
                max_current_dim = max(img_size...)
                
                if max_current_dim <= max_dimension
                    return image_path, false  # No optimization needed
                end
                
                # Resize only
                scale_factor = max_dimension / max_current_dim
                new_height = round(Int, img_size[1] * scale_factor)
                new_width = round(Int, img_size[2] * scale_factor)
                resized_img = imresize(img, (new_height, new_width))
                
                # Create temporary file
                temp_dir = mktempdir()
                file_ext = lowercase(splitext(image_path)[2])
                optimized_path = joinpath(temp_dir, "resized" * file_ext)
                save(optimized_path, resized_img)

                return _keep_smaller(image_path, optimized_path)
                
            catch e
                # If image processing fails, use original
                return image_path, false
            end
        end
        
        # File is too large: try to optimize
        img = load(image_path)
        img_size = size(img)
        max_current_dim = max(img_size...)
        
        # Calculate resize factor considering both dimension and file size
        dimension_factor = max_current_dim > max_dimension ? max_dimension / max_current_dim : 1.0
        
        # Estimate size reduction needed (rough heuristic)
        size_factor = current_size > max_file_size ? sqrt(max_file_size / current_size) : 1.0
        
        # Use the more aggressive factor
        scale_factor = min(dimension_factor, size_factor)
        
        if scale_factor < 1.0
            new_height = round(Int, img_size[1] * scale_factor)
            new_width = round(Int, img_size[2] * scale_factor)
            resized_img = imresize(img, (new_height, new_width))
            
            # Create temporary file
            temp_dir = mktempdir()
            file_ext = lowercase(splitext(image_path)[2])
            optimized_path = joinpath(temp_dir, "optimized" * file_ext)
            save(optimized_path, resized_img)

            return _keep_smaller(image_path, optimized_path)
        else
            return image_path, false
        end
        
    catch e
        # If any optimization fails, return original
        println("Note: Image optimization skipped (error: $e)")
        return image_path, false
    end
end

# Simple base64 encoding function for Zulip authentication
"""
    simple_base64encode(s)

Base64-encode a string.

A dependency-free helper used to build the HTTP Basic auth header for Zulip; it exists so
notifications need no extra package. Not intended as a general-purpose codec.
"""
function simple_base64encode(s::String)
    # Base64 encoding table
    table = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    
    # Convert string to bytes
    bytes = Vector{UInt8}(s)
    result = ""
    
    # Process in groups of 3 bytes
    for i in 1:3:length(bytes)
        # Get up to 3 bytes
        b1 = bytes[i]
        b2 = i+1 <= length(bytes) ? bytes[i+1] : 0
        b3 = i+2 <= length(bytes) ? bytes[i+2] : 0
        
        # Convert to 4 base64 characters
        n = (Int(b1) << 16) | (Int(b2) << 8) | Int(b3)
        result *= table[(n >> 18) & 63 + 1]
        result *= table[(n >> 12) & 63 + 1]
        result *= i+1 <= length(bytes) ? table[(n >> 6) & 63 + 1] : "="
        result *= i+2 <= length(bytes) ? table[n & 63 + 1] : "="
    end
    
    return result
end

# The requests to Zulip are made by the extension MeraHTTPExt, which `using HTTP` loads; so
# Mera itself does not load HTTP. Both return the server's answer as a String.
function _zulip_post_form end
function _zulip_post_bytes end

# The mail command that sends a notification. A Ref, so tests can see what would be sent.
const _MAIL_SENDER = Ref{Any}((address, text) ->
    open(io -> write(io, text), `mail -s "MERA" $address`, "w"))

# What a folder contributes to a message: the files whose names `pattern` matches, newest first
const _IMAGE_FILES = r"\.(png|jpg|jpeg|gif|svg|webp|bmp|tiff|tif)$"i
_files_in_folder(folder, pattern::Regex) =
    sort!(filter(f -> isfile(f) && occursin(pattern, basename(f)), readdir(folder, join=true)); by=mtime, rev=true)

# A message leaves this computer: write the home folder as `~`, so it does not name the user's
# folders. File names in warnings are given without their folder.
_redact_home(text::AbstractString) =
    isempty(homedir()) ? String(text) : replace(String(text), homedir() => "~")

# Memory and GC of this Julia session, for `timing_details`: bytes allocated, time spent in GC,
# and the number of GC pauses, all since the session started.
function _session_metrics()
    gc = Base.gc_num()
    bytes = Base.gc_bytes()
    return "\n   • Allocated since the session started: $(round(bytes / 1024^2, digits=1)) MiB" *
           "\n   • GC time since the session started: $(round(gc.total_time / 1e9, digits=2)) s" *
           "\n   • GC pauses: $(gc.pause)"
end
_zulip_available() = !isempty(methods(_zulip_post_form))

# The channel of a message that names none: `channel` in ~/.mera.toml, else the one of the function
function _zulip_channel(own::String)
    channel = strip(string(something(config_get("zulip", "channel", nothing), "")))
    return isempty(channel) ? own : String(channel)
end

# Name and address of a file that Zulip has stored. Servers before Zulip 10 do not send its name,
# and those before Zulip 9 call the address `uri`.
function _uploaded_file(answer::AbstractString, name::AbstractString)
    file = JSON3.read(answer)
    return String(get(file, :filename, name)), String(something(get(file, :url, nothing), get(file, :uri, nothing)))
end

# Why a request failed, in one line: the words of Zulip ("Channel 'alerts' does not exist"), or the
# error of the connection. An organisation has no channel "alerts" until someone makes one, so say what to do.
function _zulip_reason(e)
    if hasproperty(e, :response) && hasproperty(e, :status)       # the server answered with an error
        answer = try JSON3.read(String(copy(e.response.body))) catch; nothing end
        answer isa JSON3.Object && haskey(answer, :msg) || return "HTTP status $(e.status)"
        reason = "$(answer[:msg]) (HTTP status $(e.status))"
        get(answer, :code, "") == "STREAM_DOES_NOT_EXIST" || return reason
        return reason * ". Create this channel in Zulip, or name one that exists: `channel = \"...\"` under [zulip] in " *
               "~/.mera.toml, or `zulip_channel` in the call"
    end
    return String(first(eachsplit(sprint(showerror, e), '\n')))
end

function notifyme(msg::String; kwargs...)
    # If no keyword arguments provided, use the simple version
    if isempty(kwargs)
        return notifyme(msg=msg)
    else
        return notifyme(msg=msg; kwargs...)
    end
end

"""
### Get an email and/or Zulip notification, e.g., when your calculations are finished.

Both channels are configured in **`~/.mera.toml`**. Print a template with
[`mera_config_example`](@ref), fill in the parts you want, then `chmod 600 ~/.mera.toml`:
it holds an API key. Configure either channel, or both; each is used only if present.

```toml
[email]
to = "you@example.com"

[zulip]
bot_email = "mybot@zulip.example.com"
api_key   = "..."                        # or set MERA_ZULIP_API_KEY instead
server    = "https://zulip.example.com"
channel   = "alerts"                     # optional, for every message that names no channel
```

**Email** additionally needs the command-line `mail` client installed; Mera pipes the
message to it. Nothing is sent if `[email] to` is unset.

**Zulip** needs all three keys, and the HTTP package: run `using HTTP` once per session (Mera
does not load it itself). It is the richer channel: it carries image and file attachments, and
posts to a channel/topic (`zulip_channel=`, `zulip_topic=`), which email does not. The channel must
exist. Without `channel` in the file, a message that names none goes to "alerts".

Every value can also come from an environment variable (`MERA_EMAIL_TO`,
`MERA_ZULIP_BOT_EMAIL`, `MERA_ZULIP_API_KEY`, `MERA_ZULIP_SERVER`, `MERA_ZULIP_CHANNEL`),
which take precedence over the file and keep secrets off disk. The legacy `email.txt`,
`zulip.txt` and `bell.txt` in `\$HOME` still work; `~/.mera.toml` wins where both exist.
See [`mera_config`](@ref).

Output Capture (optional):
- `capture_output`: a command, a function or a text whose output is captured
- The captured output will be appended to your message

File Attachments (optional):
- `image_path`: Single image file to attach
- `attachments`: Vector of file paths to attach (multiple files)
- `attachment_folder`: Path to a folder, all its image files (.png, .jpg, .jpeg, .gif, .svg) will be attached
- `file_pattern`: Regular expression for the files of `attachment_folder`, if you want others than the images
- `max_attachments`: Maximum number of files to attach when using `attachment_folder` (default: 10)
- `max_file_size`: Maximum file size in bytes for non-image attachments (default: `25_000_000` ≈ 25 MB). Files larger than this are skipped with an explanatory warning (Zulip itself may enforce stricter limits, typical defaults are 25–50 MB). For images a stricter 1 MB optimization target is applied automatically to keep uploads fast and reliable; large images are resized down to <=1024px on the longest side.

Time Tracking (optional):
- `start_time`: Start time for execution tracking (use `time()` or `now()`)
- `include_timing`: Boolean to include automatic timing information (default: false)
- `timing_details`: Include the memory allocated, the GC time and the GC pauses of this session

Exception Handling (optional):
- `exception_context`: Exception object to include stack trace and error details
- `include_stacktrace`: Boolean to include the full stack trace (default: true, when `exception_context` is given)

```julia
julia> notifyme()
```

```julia
julia> notifyme("Calculation 1 finished!")
```

```julia
julia> notifyme(msg="Calculation finished!", zulip_channel="alerts", zulip_topic="Run Status")
```

```julia
julia> notifyme(msg="Plot ready!", zulip_channel="plots", zulip_topic="Results", image_path="result.png")
```

```julia
julia> notifyme(msg="Multiple results!", attachments=["plot1.png", "plot2.png", "data.csv"])
```

```julia
julia> notifyme(msg="All plots from analysis!", attachment_folder="./plots/")
```

```julia
julia> notifyme(msg="Limited plots!", attachment_folder="./plots/", max_attachments=5)
```

```julia
julia> notifyme(msg="Large dataset results!", attachments=["data.csv"], max_file_size=50_000_000)  # 50MB limit
```

```julia
# Example: enforce a tighter 5 MB limit to avoid heavy uploads when on slow networks
julia> notifyme(msg="Quick summary only", attachments=["summary.log"], max_file_size=5_000_000)
```

```julia
# Time tracking examples
julia> start = time(); heavy_computation(); notifyme("Computation done!", start_time=start)
```

```julia
julia> notifyme("Analysis finished!", include_timing=true, timing_details=true)
```

```julia
# Exception handling examples  
julia> try
           risky_computation()
       catch e
           notifyme("Computation failed!", exception_context=e)
       end
```

```julia
julia> notifyme(msg="Directory listing:", capture_output=`ls`)
```

```julia
julia> notifyme(msg="Function output:", capture_output=() -> sum(rand(100)))
```

"""
function notifyme(;msg="done!", zulip_channel=_zulip_channel("alerts"), zulip_topic="MERA Notification",
                  image_path=nothing, attachments=nothing, attachment_folder=nothing, 
                  file_pattern::Regex=_IMAGE_FILES, max_attachments=10, max_file_size=25_000_000, capture_output=nothing, start_time=nothing,
                  include_timing=false, timing_details=false, exception_context=nothing,
                  include_stacktrace=true)
    
    # Handle time tracking and performance metrics
    timing_info = ""
    if start_time !== nothing || include_timing
        current_time = time()
        
        if start_time !== nothing
            elapsed_time = current_time - start_time
            timing_info = "\n\n⏱️ **Execution Time:** $(round(elapsed_time, digits=2)) seconds"
            
            # Add human-readable time formatting for longer durations
            if elapsed_time >= 60
                hours = floor(elapsed_time / 3600)
                minutes = floor((elapsed_time % 3600) / 60)
                seconds = elapsed_time % 60
                
                if hours > 0
                    timing_info *= " ($(Int(hours))h $(Int(minutes))m $(round(seconds, digits=1))s)"
                else
                    timing_info *= " ($(Int(minutes))m $(round(seconds, digits=1))s)"
                end
            end
        end
        
        if timing_details
            # Collect performance metrics
            try
                timing_info *= "\n📊 **Performance Metrics:**"
                timing_info *= _session_metrics()
                timing_info *= "\n   • Julia version: $(VERSION)"
                timing_info *= "\n   • Timestamp: $(now())"
            catch e
                timing_info *= "\n⚠️ Could not collect detailed metrics: $e"
            end
        end
        
        # Append timing info to message
        msg = msg * timing_info
    end
    
    # Handle exception context and stack traces
    if exception_context !== nothing
        exception_info = "\n\n❌ **Exception Details:**"
        exception_info *= "\n**Error Type:** $(typeof(exception_context))"
        exception_info *= "\n**Error Message:** $(sprint(showerror, exception_context))"   # `string` would print the arguments of the call, also a whole table
        
        if include_stacktrace
            try
                # Get stack trace information
                st = stacktrace(catch_backtrace())
                exception_info *= "\n\n**Stack Trace:**"
                
                # Limit stack trace to most relevant frames (first 10)
                max_frames = min(10, length(st))
                for (i, frame) in enumerate(st[1:max_frames])
                    exception_info *= "\n$(i). $(frame.func) in $(basename(string(frame.file))):$(frame.line)"
                end
                
                if length(st) > max_frames
                    exception_info *= "\n... ($(length(st) - max_frames) more frames)"
                end
                
            catch st_error
                exception_info *= "\n⚠️ Could not generate stack trace: $st_error"
            end
        end
        
        # Add exception timestamp
        exception_info *= "\n\n🕐 **Exception Time:** $(now())"
        
        # Append exception info to message
        msg = msg * exception_info
    end

    # Handle output capturing if requested
    if capture_output !== nothing
        captured_text = ""
        try
            if isa(capture_output, Cmd)
                # Execute command and capture output
                captured_text = read(capture_output, String)
            elseif isa(capture_output, Function)
                # Capture output from function execution with timeout protection
                timeout_seconds = try
                    parse(Float64, get(ENV, "MERA_CAPTURE_TIMEOUT", "3"))
                catch
                    3.0
                end
                
                # Use safer capture method with explicit timeout handling
                captured_text = ""
                result_ref = Ref{Any}(nothing)
                err_ref = Ref{Any}(nothing)
                # stdout can be redirected to a file but not to an IOBuffer (a MethodError on
                # Julia 1.12), so the output goes to a temporary file
                capture_path, capture_io = mktemp()

                # Create task with proper error handling
                task = @async begin
                    try
                        old_stdout = stdout
                        redirect_stdout(capture_io)
                        try
                            result_ref[] = capture_output()
                        finally
                            flush(capture_io)
                            redirect_stdout(old_stdout)
                        end
                    catch e
                        err_ref[] = e
                    end
                end

                # Wait for completion with timeout
                start_time = time()
                timeout_reached = false
                
                while !istaskdone(task) && (time() - start_time) < timeout_seconds
                    sleep(0.01)  # Smaller sleep for better responsiveness
                end
                
                if !istaskdone(task)
                    timeout_reached = true
                    # Force task termination
                    try
                        Base.throwto(task, InterruptException())
                        sleep(0.1)  # Give task time to clean up
                    catch
                    end
                end
                
                # Extract captured output
                try
                    flush(capture_io); close(capture_io)
                    captured_text = read(capture_path, String)
                catch
                    captured_text = ""
                finally
                    rm(capture_path; force=true)
                end
                
                # Add timeout message if needed
                if timeout_reached
                    captured_text *= "\n⚠️ Function capture timed out after $(timeout_seconds)s"
                elseif err_ref[] !== nothing
                    captured_text *= "\n⚠️ Function raised error: $(err_ref[])"
                elseif result_ref[] !== nothing && !isa(result_ref[], Nothing)
                    captured_text *= "\nFunction result: $(result_ref[])"
                end
            elseif isa(capture_output, String)
                # Treat as a shell command string: use shell to handle pipes and operators
                if Sys.iswindows()
                    captured_text = read(`cmd /c $capture_output`, String)
                else
                    captured_text = read(`sh -c $capture_output`, String)
                end
            else
                captured_text = "Unsupported capture_output type: $(typeof(capture_output))"
            end
            
            # Append captured output to message
            if !isempty(strip(captured_text))
                msg = msg * "\n\n--- Captured Output ---\n" * captured_text
            end
            
        catch e
            # If capture fails, add error info to message
            msg = msg * "\n\n--- Capture Error ---\nFailed to capture output: $e"
        end
    end

    # Process file attachments: consolidate all attachment sources into a single list
    files_to_attach = String[]
    
    # Add single image if specified (backward compatibility)
    if image_path !== nothing && isfile(image_path)
        push!(files_to_attach, image_path)
    elseif image_path !== nothing
        # Handle error case for single image
        msg = msg * "\n\n⚠️ Warning: Image file not found: $(basename(image_path))"
    end
    
    # Add multiple attachments if specified
    if attachments !== nothing
        for file_path in attachments
            if isfile(file_path)
                push!(files_to_attach, file_path)
            else
                msg = msg * "\n\n⚠️ Warning: Attachment file not found: $(basename(file_path))"
            end
        end
    end
    
    # Add files from folder if specified
    if attachment_folder !== nothing
        if isdir(attachment_folder)
            found = try
                _files_in_folder(attachment_folder, file_pattern)
            catch e
                msg = msg * "\n\n⚠️ Warning: Could not read attachment folder: $(_folder_name(attachment_folder)) (Error: $e)"
                String[]
            end
            kind = file_pattern == _IMAGE_FILES ? "image files" : "files"
            if length(found) > max_attachments
                msg = msg * "\n\n📁 Note: Found $(length(found)) $kind in folder, attaching newest $max_attachments"
                found = found[1:max_attachments]
            elseif !isempty(found)
                msg = msg * "\n\n📁 Found $(length(found)) $kind in folder: $(attachment_folder)"
            end
            append!(files_to_attach, found)
        else
            msg = msg * "\n\n⚠️ Warning: Attachment folder not found: $attachment_folder"
        end
    end
    
    # Remove duplicates while preserving order
    unique_files = String[]
    for file in files_to_attach
        if !(file in unique_files)
            push!(unique_files, file)
        end
    end
    files_to_attach = unique_files

    # Everything below leaves this computer.
    msg = _redact_home(msg)

    # Email notification, now that the message is complete (captured output and warnings
    # included). Address comes from ~/.mera.toml [email] to, MERA_EMAIL_TO, or the legacy
    # ~/email.txt, see mera_config().
    email = config_get("email", "to", nothing)
    if email !== nothing && !isempty(email)
        try
            _MAIL_SENDER[](filter(!isspace, String(email)), msg)
        catch e
            println("Warning: the email could not be sent: ", e)
        end
    end

    # Zulip notification. Credentials come from ~/.mera.toml [zulip], the MERA_ZULIP_*
    # environment variables, or the legacy ~/zulip.txt, see mera_config().
    zulip_email   = config_get("zulip", "bot_email", nothing)
    zulip_api_key = config_get("zulip", "api_key",   nothing)
    zulip_server  = config_get("zulip", "server",    nothing)
    if all(!isnothing, (zulip_email, zulip_api_key, zulip_server))
        try
            # Configuration / behavior controls
            zulip_timeout = try
                parse(Float64, get(ENV, "MERA_ZULIP_TIMEOUT", "10"))
            catch
                10.0
            end
            zulip_dry_run = get(ENV, "MERA_ZULIP_DRY_RUN", "false") == "true"

            if zulip_dry_run
                println("[Zulip dry-run] Would send message to channel='$(zulip_channel)' topic='$(zulip_topic)' (attachments=$(length(files_to_attach)))")
                return
            end
            if !_zulip_available()
                println("Warning: Zulip is configured, but sending needs the HTTP package: run `using HTTP` once, then notifyme works.")
                return
            end

            # Send initial message (with timeouts)
            zulip_server = rstrip(zulip_server, '/')
            url = zulip_server * "/api/v1/messages"
            headers = [
                "Authorization" => "Basic " * simple_base64encode(zulip_email * ":" * zulip_api_key)
            ]
            form_data = [
                "type" => "stream",
                "to" => zulip_channel,
                "topic" => zulip_topic,
                "content" => msg
            ]
            try
                _zulip_post_form(url, headers, form_data; timeout=zulip_timeout)
            catch e
                println("Warning: the message did not reach Zulip: ", _zulip_reason(e))
            end

            # Handle file attachments
            if !isempty(files_to_attach)
                upload_url = zulip_server * "/api/v1/user_uploads"
                attachment_links = String[]
                for (i, file_path) in enumerate(files_to_attach)
                    try
                        optimized_path = file_path
                        was_optimized = false
                        if occursin(_IMAGE_FILES, file_path)
                            optimized_path, was_optimized = optimize_image_for_zulip(file_path, max_dimension=1024, max_file_size=1_000_000)
                        else
                            file_size = stat(optimized_path).size
                            if file_size > max_file_size
                                size_mb = round(file_size / 1_000_000, digits=2)
                                limit_mb = round(max_file_size / 1_000_000, digits=2)
                                error_msg = "⚠️ File too large: $(basename(file_path)) ($(size_mb) MB > $(limit_mb) MB limit)"
                                push!(attachment_links, error_msg)
                                println("Warning: Skipping large file: $(file_path) ($(size_mb) MB)")
                                continue
                            end
                        end
                        boundary = "----WebKitFormBoundary" * string(rand(UInt64), base=16)
                        content_type = "multipart/form-data; boundary=" * boundary
                        file_content = read(optimized_path)
                        filename = basename(file_path)
                        body = "--" * boundary * "\r\n"
                        body *= "Content-Disposition: form-data; name=\"file\"; filename=\"" * filename * "\"\r\n"
                        body *= "Content-Type: application/octet-stream\r\n\r\n"
                        body_bytes = Vector{UInt8}(body)
                        append!(body_bytes, file_content)
                        append!(body_bytes, Vector{UInt8}("\r\n--" * boundary * "--\r\n"))
                        img_headers = [
                            "Authorization" => "Basic " * simple_base64encode(zulip_email * ":" * zulip_api_key),
                            "Content-Type" => content_type
                        ]
                        try
                            answer = _zulip_post_bytes(upload_url, img_headers, body_bytes; timeout=zulip_timeout)
                            if was_optimized && optimized_path != file_path
                                try
                                    rm(dirname(optimized_path), recursive=true)
                                catch
                                end
                            end
                            returned_filename, file_url = _uploaded_file(answer, filename)
                            clean_filename = replace(returned_filename, "[" => "", "]" => "")
                            push!(attachment_links, "[$(clean_filename)]($(file_url))")
                        catch e
                            push!(attachment_links, "⚠️ Failed to upload $(basename(file_path)): $(_zulip_reason(e))")
                            println("Warning: File upload failed for $(file_path): ", _zulip_reason(e))
                        end
                    catch e
                        push!(attachment_links, "⚠️ Attachment processing error for $(basename(file_path)): $e")
                        println("Warning: Attachment processing error for $(file_path): $e")
                    end
                end
                if !isempty(attachment_links)
                    attachments_msg = if length(files_to_attach) == 1
                        "📎 **Attachment:**\n" * join(attachment_links, "\n")
                    else
                        "📎 **Attachments ($(length(attachment_links))):**\n" * join(attachment_links, "\n")
                    end
                    attachment_form_data = [
                        "type" => "stream",
                        "to" => zulip_channel,
                        "topic" => zulip_topic,
                        "content" => _redact_home(attachments_msg)
                    ]
                    try
                        _zulip_post_form(url, headers, attachment_form_data; timeout=zulip_timeout)
                    catch e
                        println("Warning: the message with the attachments did not reach Zulip: ", _zulip_reason(e))
                    end
                end
            end
        catch e
            println("Warning: Zulip notification failed: ", e)
            if !isempty(files_to_attach)
                println("Note: $(length(files_to_attach)) file(s) were not uploaded due to Zulip error")
            end
        end
    end
    return
end

"""
### Send multiple plots or results with a single notification

Convenience function for common research workflows where you want to share
multiple files (plots, data, results) at once.

**Parameters:**
- `msg`: Message to send
- `source`: Folder with the files to attach, or a list of files
- `file_pattern`: Regular expression for the files of the folder (default: images only)
- `max_files`: Maximum number of files of the folder to attach, the newest ones (default: 10)
- `zulip_channel`: Zulip channel/stream name (default: `channel` of `~/.mera.toml`, else "results")
- `zulip_topic`: Zulip topic name (default: "Analysis Results")

**Examples:**
```julia
# Send all plots from analysis folder
send_results("Temperature analysis complete!", "./plots/")

# Send specific files
send_results("Key results ready!", ["figure1.png", "data.csv", "summary.txt"])

# Send with custom channel and topic
send_results("Paper plots ready!", "./figures/", 
             zulip_channel="publications", zulip_topic="Paper 1 - Figures")
```

`max_file_size` (25 MB) is the largest attachment sent; larger files are skipped with a
warning. Images are resized and compressed toward 1 MB instead.

Returns `nothing`.
"""
function send_results(msg::String, source; 
                     file_pattern::Regex=_IMAGE_FILES,
                     max_files=10,
                     max_file_size=25_000_000,
                     zulip_channel=_zulip_channel("results"),
                     zulip_topic="Analysis Results")
    if source isa AbstractString
        isdir(source) || error("send_results: \"$source\" is not a folder; give single files as a list, [\"plot.png\"]")
        # Source is a folder: attach matching files
        notifyme(msg=msg, 
                attachment_folder=source, 
                file_pattern=file_pattern,
                max_attachments=max_files,
                max_file_size=max_file_size,
                zulip_channel=zulip_channel, 
                zulip_topic=zulip_topic)
    elseif isa(source, Vector)
        # Source is a list of files
        notifyme(msg=msg, 
                attachments=source,
                max_file_size=max_file_size,
                zulip_channel=zulip_channel, 
                zulip_topic=zulip_topic)
    else
        error("Source must be either a folder path (String) or list of file paths (Vector)")
    end
end

"""
### Get cross-platform system information command string

Returns the appropriate command string for getting system information 
(memory, disk, CPU) based on the current operating system.

**Usage Examples (use carefully - exposes system info):**
```julia
julia> cmd = get_system_info_command()  # Get command string
julia> notifyme(msg="System status:", capture_output=cmd)  # Consider privacy implications
```

```julia
julia> cmd = get_memory_info_command()  
julia> notifyme(msg="Memory status:", capture_output=cmd)
```

**Cross-platform compatibility:**
- **macOS**: `vm_stat`, `memory_pressure`, `df`, `sysctl`
- **Linux**: `free`, `df`, `/proc/meminfo`, `/proc/cpuinfo`
- **Windows**: `wmic`, `systeminfo`
"""
function get_system_info_command()
    if Sys.iswindows()
        # Windows: Use wmic and systeminfo for comprehensive system information
        return "systeminfo | findstr /B /C:\"OS Name\" /C:\"OS Version\" /C:\"System Type\" /C:\"Total Physical Memory\" /C:\"Available Physical Memory\" && echo. && echo --- Disk Information --- && wmic logicaldisk get size,freespace,caption,description /format:table && echo. && echo --- CPU Information --- && wmic cpu get name,maxclockspeed,numberofcores /format:table"
    elseif Sys.islinux()
        # Linux: Use standard Linux tools for system information
        return "echo '=== System Information ===' && uname -a && echo && echo '=== Memory Information ===' && free -h && echo && echo '=== Disk Information ===' && df -h && echo && echo '=== CPU Information ===' && cat /proc/cpuinfo | grep 'model name' | head -1 && cat /proc/cpuinfo | grep 'cpu cores' | head -1"
    else  # macOS
        # macOS: Use Darwin-specific tools for system information
        return "echo '=== System Information ===' && uname -a && echo && echo '=== Memory Information ===' && vm_stat && echo && echo '=== Memory Pressure ===' && memory_pressure && echo && echo '=== Disk Information ===' && df -h && echo && echo '=== CPU Information ===' && sysctl -n machdep.cpu.brand_string && sysctl -n hw.ncpu | sed 's/^/CPU Cores: /'"
    end
end

"""
### Get cross-platform memory information command string

Returns the appropriate command string for getting detailed memory information 
based on the current operating system.

**Usage Example (use carefully - exposes system info):**
```julia
julia> cmd = get_memory_info_command()  # Get command string only
julia> notifyme(msg="Memory status:", capture_output=cmd)  # Use judiciously
```

**Platform-specific commands:**
- **macOS**: `vm_stat` and `memory_pressure`
- **Linux**: `free` and `/proc/meminfo`
- **Windows**: `wmic` (Windows Management Interface)
"""
function get_memory_info_command()
    if Sys.iswindows()
        # Windows: Use wmic for detailed memory information
        return "echo === Memory Summary === && wmic OS get TotalVisibleMemorySize,FreePhysicalMemory /value && echo. && echo === Total Physical Memory === && wmic computersystem get TotalPhysicalMemory /value && echo. && echo === Memory Usage === && tasklist /fo csv | head -10"
    elseif Sys.islinux()
        # Linux: Use free and /proc/meminfo for comprehensive memory info
        return "echo '=== Memory Summary ===' && free -h && echo && echo '=== Detailed Memory Information ===' && cat /proc/meminfo | head -15 && echo && echo '=== Memory Usage by Process (Top 5) ===' && ps aux --sort=-%mem | head -6"
    else  # macOS
        # macOS: Use vm_stat and memory_pressure for Darwin memory info
        return "echo '=== Virtual Memory Statistics ===' && vm_stat && echo && echo '=== Memory Pressure ===' && memory_pressure && echo && echo '=== Memory Usage by Process (Top 5) ===' && top -l 1 -n 5 -o mem | head -15"
    end
end

"""
### Get cross-platform disk information command string

Returns the appropriate command string for getting disk usage information
based on the current operating system.

**Usage Example (use carefully - exposes disk info):**
```julia
julia> cmd = get_disk_info_command()  # Get command string
julia> notifyme(msg="Disk status:", capture_output=cmd)  # Use only when necessary
```
"""
function get_disk_info_command()
    if Sys.iswindows()
        # Windows: Use wmic for disk information
        return "echo === Disk Usage === && wmic logicaldisk get size,freespace,caption,description,volumename /format:table"
    elseif Sys.islinux()
        # Linux: Use df and additional disk info
        return "echo '=== Disk Usage ===' && df -h && echo && echo '=== Disk I/O Statistics ===' && iostat -d 1 1 2>/dev/null || echo 'iostat not available'"
    else  # macOS
        # macOS: Use df and diskutil for comprehensive disk info
        return "echo '=== Disk Usage ===' && df -h && echo && echo '=== Disk Information ===' && diskutil list | head -20"
    end
end

"""
### Get cross-platform network information command string

Returns the appropriate command string for getting network configuration
based on the current operating system.

**Usage Example (use carefully - exposes network info):**
```julia
julia> cmd = get_network_info_command()  # Get command string
julia> notifyme(msg="Network status:", capture_output=cmd)  # Consider privacy implications
```
"""
function get_network_info_command()
    if Sys.iswindows()
        # Windows: Use ipconfig and netstat
        return "echo === Network Configuration === && ipconfig /all && echo. && echo === Network Connections === && netstat -an | findstr ESTABLISHED | head -5"
    elseif Sys.islinux()
        # Linux: Use ip and ss commands
        return "echo '=== Network Interfaces ===' && ip addr show && echo && echo '=== Network Connections ===' && ss -tuln | head -10"
    else  # macOS
        # macOS: Use ifconfig and netstat
        return "echo '=== Network Interfaces ===' && ifconfig && echo && echo '=== Network Connections ===' && netstat -an | grep ESTABLISHED | head -5"
    end
end

"""
### Get cross-platform process information command string

Returns the appropriate command string for getting running process information
based on the current operating system.

**Usage Example (use carefully - exposes process info):**
```julia
julia> cmd = get_process_info_command()  # Get command string
julia> notifyme(msg="Process status:", capture_output=cmd)  # Use only when necessary
```
"""
function get_process_info_command()
    if Sys.iswindows()
        # Windows: Use tasklist and wmic
        return "echo === Top Processes by CPU === && wmic process get name,processid,percentprocessortime /format:table | head -10 && echo. && echo === Top Processes by Memory === && tasklist /fo table | head -10"
    elseif Sys.islinux()
        # Linux: Use ps and top
        return "echo '=== Top Processes by CPU ===' && ps aux --sort=-%cpu | head -6 && echo && echo '=== Top Processes by Memory ===' && ps aux --sort=-%mem | head -6"
    else  # macOS
        # macOS: Use top and ps
        return "echo '=== Top Processes by CPU ===' && top -l 1 -n 5 -o cpu | head -15 && echo && echo '=== Top Processes by Memory ===' && top -l 1 -n 5 -o mem | head -15"
    end
end

# ====================================================================================
# Time Tracking and Progress Notification Functions
# ====================================================================================

"""
### Track execution time and send notification with timing information

Convenience function that automatically tracks execution time of a code block
and sends a notification with timing details.

**Parameters:**
- `task_name`: Description of the task being timed
- `code_block`: Function or code to execute and time
- `zulip_channel`: Zulip channel for notification (default: `channel` of `~/.mera.toml`, else "timing")
- `zulip_topic`: Zulip topic for notification (default: "Execution Times")
- `include_details`: Include detailed performance metrics (default: false)

**Examples:**
```julia
# Time a function execution
timed_notify("Data processing", () -> process_large_dataset())

# or as a block
timed_notify("Data processing") do
    process_large_dataset()
end

# Time with detailed metrics
timed_notify("Complex analysis", () -> analyze_galaxy_formation(), 
             include_details=true, zulip_channel="research")

# Time with custom messaging
timed_notify("Simulation run #47", () -> run_simulation(params), 
             zulip_channel="simulations", zulip_topic="Run Times")
```

`max_file_size` (25 MB) is the largest attachment sent; larger files are skipped with a
warning. Images are resized and compressed toward 1 MB instead.

Returns the value of the code. On an error it sends the notification and then raises the error again.
"""
function timed_notify(task_name::String, code_block::Function; 
                     zulip_channel=_zulip_channel("timing"), zulip_topic="Execution Times",
                     include_details=false, max_file_size=25_000_000)
    start_time = time()
    
    try
        println("⏱️ Starting: $task_name")
        result = code_block()
        
        notifyme("✅ **$task_name** completed successfully!", 
                start_time=start_time,
                timing_details=include_details,
                max_file_size=max_file_size,
                zulip_channel=zulip_channel,
                zulip_topic=zulip_topic)
        
        return result
        
    catch e
        notifyme("❌ **$task_name** failed!", 
                start_time=start_time,
                exception_context=e,
                timing_details=include_details,
                max_file_size=max_file_size,
                zulip_channel=zulip_channel,
                zulip_topic=zulip_topic)
        
        rethrow(e)
    end
end

timed_notify(code_block::Function, task_name::String; kwargs...) = timed_notify(task_name, code_block; kwargs...)   # do ... end

"""
### Progress tracking with automatic time-based notifications

Creates a progress tracker that automatically sends notifications at specified
time intervals or progress milestones.

**Parameters:**
- `total_items`: Total number of items to process
- `time_interval`: Send notification every N seconds (default: 300 = 5 minutes)
- `progress_interval`: Send notification every N% progress (default: 10%)
- `task_name`: Name of the task for notifications
- `zulip_channel`: Zulip channel (default: `channel` of `~/.mera.toml`, else "progress")
- `zulip_topic`: Zulip topic (default: "Task Progress")

**Returns:** a `Dict` with the state of the work, for `update_progress!` and `complete_progress!`

**Examples:**
```julia
# Create progress tracker for 1000 items, notify every 5 minutes or 10% progress
tracker = create_progress_tracker(1000, task_name="Galaxy analysis")

for i in 1:1000
    # Do some work
    process_galaxy(i)
    
    # Update progress (automatically sends notifications at intervals)
    update_progress!(tracker, i)
end

# Final completion notification
complete_progress!(tracker)
```
"""
function create_progress_tracker(total_items::Int; 
                               time_interval=300,  # 5 minutes
                               progress_interval=10,  # 10%
                               task_name="Processing",
                               zulip_channel=_zulip_channel("progress"),
                               zulip_topic="Task Progress")
    
    return Dict(
        :total => total_items,
        :current => 0,
        :start_time => time(),
        :last_notification_time => time(),
        :last_notification_progress => 0,
        :time_interval => time_interval,
        :progress_interval => progress_interval,
        :task_name => task_name,
        :zulip_channel => zulip_channel,
        :zulip_topic => zulip_topic
    )
end

"""
### Update progress tracker and send notifications if thresholds are met

**Parameters:**
- `tracker`: Progress tracker made by `create_progress_tracker()`
- `current_item`: Current item number being processed
- `custom_message`: Optional custom message for this update

**Examples:**
```julia
tracker = create_progress_tracker(1000, task_name="Data analysis")

for i in 1:1000
    analyze_data_point(i)
    update_progress!(tracker, i)
    
    # Optional: Add custom message for specific milestones
    if i == 500
        update_progress!(tracker, i, "Reached halfway point - results looking good!")
    end
end
```

It is called for its effect: it updates `tracker` and sends a notification when a threshold is
passed. Its return value has no meaning.
"""
function update_progress!(tracker::Dict, current_item::Int, custom_message::String="")
    tracker[:current] = current_item
    current_time = time()
    
    # Calculate progress percentage
    progress_percent = (current_item / tracker[:total]) * 100
    
    # Check if we should send a notification
    time_since_last = current_time - tracker[:last_notification_time]
    progress_since_last = progress_percent - tracker[:last_notification_progress]
    
    should_notify = false
    notification_reason = ""
    
    if time_since_last >= tracker[:time_interval]
        should_notify = true
        notification_reason = "time interval"
    elseif progress_since_last >= tracker[:progress_interval]
        should_notify = true
        notification_reason = "progress milestone"
    end
    
    if should_notify
        # Calculate estimated time remaining
        elapsed_time = current_time - tracker[:start_time]
        if current_item > 0
            estimated_total_time = elapsed_time * (tracker[:total] / current_item)
            remaining_time = estimated_total_time - elapsed_time
        else
            remaining_time = 0
        end
        
        # Format progress message
        progress_msg = "📊 **$(tracker[:task_name])** Progress Update"
        progress_msg *= "\n• **Progress:** $current_item/$(tracker[:total]) ($(round(progress_percent, digits=1))%)"
        progress_msg *= "\n• **Elapsed:** $(round(elapsed_time/60, digits=1)) minutes"
        
        if remaining_time > 0
            progress_msg *= "\n• **ETA:** $(round(remaining_time/60, digits=1)) minutes remaining"
        end
        
        progress_msg *= "\n• **Rate:** $(round(current_item/elapsed_time, digits=1)) items/second"
        progress_msg *= "\n• **Notification trigger:** $notification_reason"
        
        if !isempty(custom_message)
            progress_msg *= "\n\n💬 **Custom Update:** $custom_message"
        end
        
        notifyme(progress_msg,
                zulip_channel=tracker[:zulip_channel],
                zulip_topic=tracker[:zulip_topic])
        
        # Update tracking variables
        tracker[:last_notification_time] = current_time
        tracker[:last_notification_progress] = progress_percent
    end
end

"""
### Send final completion notification for progress tracker

**Parameters:**
- `tracker`: Progress tracker to complete
- `final_message`: Optional final message
- `include_summary`: Include full execution summary (default: true)

**Examples:**
```julia
tracker = create_progress_tracker(1000, task_name="Simulation")
# ... do work with update_progress! calls ...
complete_progress!(tracker, "All galaxies processed successfully!")
```

Returns `nothing`.
"""
function complete_progress!(tracker::Dict, final_message::String=""; include_summary=true)
    total_time = time() - tracker[:start_time]
    
    completion_msg = "🎉 **$(tracker[:task_name])** COMPLETED!"
    
    if !isempty(final_message)
        completion_msg *= "\n\n$final_message"
    end
    
    if include_summary
        completion_msg *= "\n\n📈 **Execution Summary:**"
        completion_msg *= "\n• **Total items:** $(tracker[:total])"
        completion_msg *= "\n• **Total time:** $(round(total_time/60, digits=1)) minutes"
        completion_msg *= "\n• **Average rate:** $(round(tracker[:total]/total_time, digits=1)) items/second"
        completion_msg *= "\n• **Completed at:** $(now())"
    end
    
    notifyme(completion_msg,
            start_time=tracker[:start_time],
            zulip_channel=tracker[:zulip_channel],
            zulip_topic=tracker[:zulip_topic])
end

"""
### Enhanced exception handler with automatic notification

Wraps risky code with automatic exception notification including full context.

**Parameters:**
- `code_block`: Function to execute with exception handling
- `task_description`: Description of what the code is doing
- `zulip_channel`: Channel for error notifications (default: `channel` of `~/.mera.toml`, else "errors")
- `zulip_topic`: Topic for error notifications (default: "Exception Reports")
- `include_context`: Include system context in error report (default: true)

**Examples:**
```julia
# Basic exception handling with notification
result = safe_execute("Galaxy temperature calculation") do
    calculate_galaxy_temperatures(data)
end

# Custom error channel and additional context
result = safe_execute("Critical simulation step", 
                     zulip_channel="critical-errors",
                     include_context=true) do
    run_critical_simulation_step()
end
```

`max_file_size` (25 MB) is the largest attachment sent; larger files are skipped with a
warning. Images are resized and compressed toward 1 MB instead.

Returns the value of the function. On an error it sends the notification and then raises the
error again.
"""
function safe_execute(task_description::String, code_block::Function;
                     zulip_channel=_zulip_channel("errors"), zulip_topic="Exception Reports",
                     include_context=true, max_file_size=25_000_000)
    start_time = time()
    
    try
        println("🔄 Executing: $task_description")
        result = code_block()
        
        # Success notification (optional, could be made configurable)
        println("✅ Completed: $task_description")
        return result
        
    catch e
        error_msg = "💥 **Exception in:** $task_description"
        
        if include_context
            error_msg *= "\n\n🖥️ **System Context:**"
            error_msg *= "\n• Julia version: $(VERSION)"
            error_msg *= "\n• Hostname: $(gethostname())"
            error_msg *= "\n• Working directory: $(pwd())"
            error_msg *= "\n• Available memory: $(round(Int, 1024 * get_available_memory_gb())) MB"
        end
        
        notifyme(error_msg,
                start_time=start_time,
                exception_context=e,
                max_file_size=max_file_size,
                zulip_channel=zulip_channel,
                zulip_topic=zulip_topic)
        
        rethrow(e)
    end
end

safe_execute(code_block::Function, task_description::String; kwargs...) = safe_execute(task_description, code_block; kwargs...)   # do ... end
