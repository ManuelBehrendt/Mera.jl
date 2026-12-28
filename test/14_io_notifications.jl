# 14_io_notifications.jl: I/O Helpers & Notification Stack
# =============================================================
#
# Scope
# -----
# Two clearly separated groups of tests:
#
#   PART A (data-dependent, inside `if DATA_AVAILABLE`)
#     * bell()                            audio helper with documented audio-failure fallback
#     * Mera.simple_base64encode()             basic + empty-string sanity
#     * checkoutputs / checksimulations    output-numbering helpers
#     * printtime()                       verbose/silent mode via capture_stdout
#
#   PART B (data-free, always runs)
#     * System info command helpers (5 OS-aware command-string functions)
#     * Mera.simple_base64encode extended (RFC 4648 test vectors)
#     * Progress trackers (create / update without Zulip)
#     * optimize_image_for_zulip (non-existent / small file)
#     * Messages: notifyme, send_results, timed_notify, safe_execute and the progress
#       tracker send to a small server inside this process, which answers like Zulip
#       and keeps what it gets. Mails go to a list. NOTHING LEAVES THE COMPUTER.
#     * The configuration: ~/.mera.toml, the older files, environment variables
#     * The message that a test run sends about itself (report_run.jl), also to the small server
#
#   PART C (only with MERA_TEST_NOTIFICATIONS=all)
#     * One real message of each kind to the Zulip organisation and the mail address of
#       your ~/.mera.toml, to check your setup and the server.
#
# What is INTENTIONALLY NOT here
# ------------------------------
# Helper-function tests that 13 owns (after the 13 consolidation):
#   * getunit() with kpc/Msol/Myr/km_s -> 13 section 9
#   * namelist / makefile / timerfile / patchfile -> 13 section 12
#   * usedmemory thresholds -> 13 section 12
#   * checkverbose -> 13 section 10
#
# Required simulation datasets
# ----------------------------
#   :spiral_clumps  (spiral_clumps/output_00100)
#       Used by PART A only (printtime, bell, checkoutputs context).
#
# If DATA_AVAILABLE is false, PART A is skipped; PART B always runs.

using Dates
using Sockets
using HTTP      # loads MeraHTTPExt, which sends the Zulip messages

@testset "I/O and Notifications" begin

# ============================================================================
# PART A: data-dependent tests
# ============================================================================
if DATA_AVAILABLE

    info  = getinfo(100, "$SIMULATION_PATH/spiral_clumps", verbose=false)
    hydro = gethydro(info, verbose=false, show_progress=false)

    # bell() depends on the host audio stack.  On headless systems
    # (CoreAudio missing in Docker, ALSA absent, etc.) it may legitimately
    # throw.  Accept either a clean return or a recognised audio
    # exception type; do NOT silently swallow arbitrary exceptions.
    @testset "bell()" begin
        outcome = try
            bell()
            :ok
        catch e
            msg = sprint(showerror, e)
            if occursin(r"audio|AudioQueue|ALSA|CoreAudio|device"i, msg)
                :audio_unavailable
            else
                rethrow()
            end
        end
        @test outcome in (:ok, :audio_unavailable)
    end

    @testset "Mera.simple_base64encode() basic" begin
        @test Mera.simple_base64encode("test string") isa String
        @test Mera.simple_base64encode("test string") != ""
        @test Mera.simple_base64encode("")  == ""
        # Base64 always expands its input by ~33%.
        @test length(Mera.simple_base64encode("Hello")) > length("Hello")
    end

    @testset "checkoutputs / checksimulations" begin
        outputs = checkoutputs("$SIMULATION_PATH/spiral_clumps", verbose=false)
        @test outputs isa Mera.CheckOutputNumberType
        @test hasfield(typeof(outputs), :outputs)
        @test hasfield(typeof(outputs), :miss)

        sims = checksimulations(dirname("$SIMULATION_PATH/spiral_clumps"),
                                verbose=false)
        @test sims isa Dict
    end

    @testset "printtime() verbose vs silent" begin
        # verbose=true must include the message in stdout.
        out_v = capture_stdout(() -> printtime("Test message", true))
        @test contains(out_v, "Test message")
        # verbose=false must produce NO output.
        out_s = capture_stdout(() -> printtime("Silent", false))
        @test isempty(out_s)
    end

else
    @testset "PART A skipped (no simulation data)" begin
        @test_skip "Simulation data not available"
    end
end

# ============================================================================
# PART B: data-free tests (always run)
# ============================================================================

# ----------------------------------------------------------------------------
# B.0  bell() sound selection: bundled sounds, ~/bell.txt default, list (data-free)
# ----------------------------------------------------------------------------
@testset "bell() sound selection" begin
    sounddir = joinpath(pkgdir(Mera), "src", "sounds")
    avail = sort([splitext(f)[1] for f in readdir(sounddir) if endswith(lowercase(f), ".wav")])
    # the bundled sounds are present and are real (non-empty) WAV files
    for s in ("ding", "chime", "arpeggio", "coin", "cosmic", "bloop", "done",
              "knock", "door", "bell", "gong", "strum",
              "bongo", "coindrop", "bird", "owl", "frog", "whistle", "oscillations")
        @test s in avail
        @test filesize(joinpath(sounddir, s * ".wav")) > 1000
    end
    # selection by name, Symbol and number all map to the same bundled file
    @test Mera._bell_resolve(:chime, avail) == "chime"
    @test Mera._bell_resolve("gong", avail) == "gong"
    @test Mera._bell_resolve(3, avail)      == avail[3]            # by index
    @test Mera._bell_resolve("3", avail)    == avail[3]            # numeric string
    @test Mera._bell_resolve(0, avail)      === nothing           # out of range
    @test Mera._bell_resolve(99, avail)     === nothing
    @test Mera._bell_resolve("nope", avail) === nothing           # unknown name
    # default resolution from the configured `[bell] sound`, a name OR a number
    @test Mera._bell_default_sound(avail; raw="chime")    == "chime"
    @test Mera._bell_default_sound(avail; raw="  gong ")  == "gong"      # whitespace-tolerant
    @test Mera._bell_default_sound(avail; raw="2")        == avail[2]    # by number
    @test Mera._bell_default_sound(avail; raw="nonsense") == "strum"     # unknown -> fallback
    @test Mera._bell_default_sound(avail; raw=nothing)    == "strum"     # unset  -> strum default
    @test Mera._bell_default_sound(avail; raw="")         == "strum"     # empty  -> strum default
    # bell(:list) prints the numbered catalogue and the config hint (no audio played)
    out = capture_stdout(() -> bell(:list))
    @test occursin("gong", out) && occursin("knock", out) && occursin(".mera.toml", out)
    @test count(r"^\s+\d+\. "m, out) == 19        # all 19 shipped sounds are listed
end

# ----------------------------------------------------------------------------
# B.1  System info command helpers
# ----------------------------------------------------------------------------
# Return platform-appropriate shell-command strings.  The platform
# adaptation must be correct; we spot-check the command on macOS/Linux.
@testset "System info command helpers" begin

    @testset "Mera.get_system_info_command()" begin
        cmd = Mera.get_system_info_command()
        @test cmd isa String && length(cmd) > 10
        if Sys.isapple()
            @test contains(cmd, "vm_stat") || contains(cmd, "uname")
        elseif Sys.islinux()
            @test contains(cmd, "free")    || contains(cmd, "uname")
        end
    end

    @testset "Mera.get_memory_info_command()" begin
        cmd = Mera.get_memory_info_command()
        @test cmd isa String && length(cmd) > 10
        if Sys.isapple()
            @test contains(cmd, "vm_stat")
        elseif Sys.islinux()
            @test contains(cmd, "free") || contains(cmd, "/proc/meminfo")
        end
    end

    @testset "Mera.get_disk_info_command()" begin
        cmd = Mera.get_disk_info_command()
        @test cmd isa String
        @test contains(cmd, "df") || contains(cmd, "wmic")
    end

    @testset "Mera.get_network_info_command()" begin
        @test Mera.get_network_info_command() isa String
        @test length(Mera.get_network_info_command()) > 10
    end

    @testset "Mera.get_process_info_command()" begin
        @test Mera.get_process_info_command() isa String
        @test length(Mera.get_process_info_command()) > 10
    end
end

# ----------------------------------------------------------------------------
# B.2  Mera.simple_base64encode RFC 4648 test vectors
# ----------------------------------------------------------------------------
# Standard test vectors from RFC 4648 § 10.  These uniquely identify
# the encoding; any deviation (wrong padding, wrong alphabet) breaks
# them.
@testset "Mera.simple_base64encode RFC 4648 vectors" begin
    @test Mera.simple_base64encode("f")      == "Zg=="
    @test Mera.simple_base64encode("fo")     == "Zm8="
    @test Mera.simple_base64encode("foo")    == "Zm9v"
    @test Mera.simple_base64encode("foob")   == "Zm9vYg=="
    @test Mera.simple_base64encode("fooba")  == "Zm9vYmE="
    @test Mera.simple_base64encode("foobar") == "Zm9vYmFy"

    # Encoded characters must all be in the Base64 alphabet.
    encoded = Mera.simple_base64encode("user@example.com:apikey123")
    @test all(c -> c in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=",
              encoded)
end

# ----------------------------------------------------------------------------
# B.3  Progress trackers (no Zulip)
# ----------------------------------------------------------------------------
# create_progress_tracker / update_progress! / complete_progress! when
# called WITHOUT a Zulip channel must operate purely on the local Dict
# state.  We pass huge interval values so nothing actually triggers.
@testset "Progress tracker (no network)" begin
    @testset "create_progress_tracker" begin
        t = create_progress_tracker(100; task_name="Test task",
                                    time_interval=9999,
                                    progress_interval=9999)
        @test t isa Dict
        @test t[:total]             == 100
        @test t[:current]           == 0
        @test t[:task_name]         == "Test task"
        @test t[:start_time]         > 0
        @test t[:time_interval]     == 9999
        @test t[:progress_interval] == 9999
    end

    @testset "update_progress! mutates :current" begin
        t = create_progress_tracker(100; task_name="Update test",
                                    time_interval=9999,
                                    progress_interval=9999)
        update_progress!(t, 10)
        @test t[:current] == 10
        update_progress!(t, 50, "Halfway there")
        @test t[:current] == 50
        update_progress!(t, 100)
        @test t[:current] == 100
    end
end

# ----------------------------------------------------------------------------
# B.4  optimize_image_for_zulip
# ----------------------------------------------------------------------------
# Returns (path, optimized::Bool).  Non-existent path → pass-through;
# small file (< target size) → also pass-through.
@testset "optimize_image_for_zulip" begin
    @testset "Non-existent file: pass-through" begin
        path, opt = optimize_image_for_zulip("/nonexistent/image.png")
        @test path == "/nonexistent/image.png"
        @test opt == false
    end

    @testset "Small file: no optimization" begin
        mktempdir() do dir
            small = joinpath(dir, "small.txt")
            write(small, "tiny content")
            path, opt = optimize_image_for_zulip(small)
            @test path == small
            @test opt == false
        end
    end

    # Re-encoding is not always a win: downscaled noise compresses worse than the
    # original PNG, and the optimiser used to return that LARGER file (measured
    # 0.88 MB -> 0.92 MB). Whichever is smaller must win.
    @testset "_keep_smaller never returns the larger file" begin
        mktempdir() do dir
            a = joinpath(dir, "a.bin"); write(a, rand(UInt8, 4000))
            b = joinpath(dir, "b.bin"); write(b, rand(UInt8, 1000))
            @test Mera._keep_smaller(a, b) == (b, true)     # candidate smaller -> take it
            @test Mera._keep_smaller(b, a) == (b, false)    # candidate larger  -> keep original
            c = joinpath(dir, "c.bin"); write(c, rand(UInt8, 1000))
            @test Mera._keep_smaller(b, c) == (b, false)    # equal size -> no change
        end
    end
end

# ----------------------------------------------------------------------------
# B.5  Messages: what arrives at the server
# ----------------------------------------------------------------------------
# A small server on this computer takes the messages in place of Zulip, answers as Zulip does and
# keeps every request: its path, the login in its header and its body. So the tests see what would
# arrive, and run everywhere.

# The value of one field of the form that a request carries
function form_field(request, name)
    m = match(Regex("name=\"$name\"[^\\r]*\\r\\n(?:[^\\r\\n]+\\r\\n)*\\r\\n(.*?)\\r\\n--", "s"), request.body)
    return m === nothing ? nothing : String(m[1])
end

function read_request(socket)
    path = split(readline(socket))[2]
    headers = Dict{String,String}()
    while (line = readline(socket)) != ""
        name, value = split(line, ':'; limit=2)
        headers[lowercase(name)] = strip(value)
    end
    body = UInt8[]
    if haskey(headers, "content-length")
        append!(body, read(socket, parse(Int, headers["content-length"])))
    else                                                       # in pieces, each after its length
        while (n = parse(Int, readline(socket), base=16)) > 0
            append!(body, read(socket, n))
            readline(socket)
        end
        readline(socket)
    end
    return (path=path, login=get(headers, "authorization", ""), body=String(body))
end

# The answer of Zulip to a request: the HTTP status and the JSON
function zulip_answer(request)
    endswith(request.path, "user_uploads") || return 200, """{"id": 42, "msg": "", "result": "success"}"""
    name = match(r"filename=\"([^\"]*)\"", request.body)[1]
    return 200, """{"filename": "$name", "msg": "", "result": "success", "uri": "/user_uploads/1/ab/$name", "url": "/user_uploads/1/ab/$name"}"""
end

# Run `f` with a configuration that points to such a server and nowhere else. Returns the requests,
# the mails and what was printed. `channel` is the one of the configuration.
function sent_by(f; answer=zulip_answer, channel="")
    requests, mails = [], String[]
    server = listen(ip"127.0.0.1", 0)
    @async while isopen(server)
        socket = try accept(server) catch; break end
        try
            request = read_request(socket)
            push!(requests, request)
            status, json = answer(request)
            write(socket, "HTTP/1.1 $status X\r\nContent-Type: application/json\r\n" *
                          "Content-Length: $(sizeof(json))\r\nConnection: close\r\n\r\n$json")
        finally
            close(socket)
        end
    end
    sender = Mera._MAIL_SENDER[]
    Mera._MAIL_SENDER[] = (address, text) -> push!(mails, text)
    printed = try
        withenv("MERA_CONFIG" => nothing, "MERA_EMAIL_TO" => "someone@example.org",
                "MERA_ZULIP_BOT_EMAIL" => "bot@example.org", "MERA_ZULIP_API_KEY" => "key",
                "MERA_ZULIP_SERVER" => "http://127.0.0.1:$(getsockname(server)[2])/",
                "MERA_ZULIP_CHANNEL" => channel, "MERA_ZULIP_DRY_RUN" => nothing) do
            mera_config(reload=true, home=mktempdir())         # a home folder without any files
            capture_stdout(f)
        end
    finally
        close(server)
        Mera._MAIL_SENDER[] = sender
        Mera._CONFIG_CACHE[] = nothing                         # the next call reads the one of the user again
    end
    return requests, mails, printed
end

save_image(file) = Mera.FileIO.save(file, rand(Mera.Colors.RGB{Mera.Colors.N0f8}, 4, 4))

@test Mera._zulip_available()

@testset "notifyme: the message that arrives" begin
    requests, mails, printed = sent_by() do
        @test notifyme(msg="run finished", zulip_channel="Coding", zulip_topic="Runs") === nothing
        @test notifyme("positional") === nothing
    end
    @test length(requests) == 2 && isempty(printed)
    message = requests[1]
    @test message.path == "/api/v1/messages"                   # the slash at the end of the server is dropped
    @test message.login == "Basic " * Mera.simple_base64encode("bot@example.org:key")
    @test form_field.(Ref(message), ["type", "to", "topic", "content"]) == ["stream", "Coding", "Runs", "run finished"]
    @test form_field.(Ref(requests[2]), ["to", "topic", "content"]) == ["alerts", "MERA Notification", "positional"]
    @test mails == ["run finished", "positional"]              # every message also goes out as a mail

    # what the options add to the text
    text(; kwargs...) = form_field(sent_by(() -> notifyme(msg="done"; kwargs...))[1][1], "content")
    @test text() == "done"
    @test occursin(r"Execution Time:\*\* 7\d\d\d\.\d+ seconds \(2h \d+m", text(start_time=time() - 7300))
    @test occursin("Julia version: $VERSION", text(start_time=time(), timing_details=true))
    hello = Sys.iswindows() ? `cmd /c echo Hello from Mera` : `echo Hello from Mera`
    @test occursin("Hello from Mera", text(capture_output=hello))
    @test occursin("a String command", text(capture_output="echo 'a String command'"))
    @test occursin("Function result: 42", text(capture_output=() -> (println("printed line"); 42)))
    @test occursin("printed line", text(capture_output=() -> println("printed line")))
    @test occursin("Unsupported capture_output", text(capture_output=1))
    @test occursin("Failed to capture output", text(capture_output=`no_such_command_here`))
    failure = try error("a made-up error") catch e; e end
    report = text(exception_context=failure)
    @test occursin("a made-up error", report) && occursin("ErrorException", report) && occursin("Stack Trace", report)
    @test !occursin("Stack Trace", text(exception_context=failure, include_stacktrace=false))
end

@testset "notifyme: attachments" begin
    dir = mktempdir()
    write(joinpath(dir, "summary.txt"), "first file"); write(joinpath(dir, "log.csv"), "a,b\n1,2")
    files = joinpath.(dir, ["summary.txt", "log.csv"])
    requests, = sent_by(() -> notifyme(msg="two files", attachments=files, zulip_channel="Coding"))
    @test [r.path for r in requests] == ["/api/v1/messages"; fill("/api/v1/user_uploads", 2); "/api/v1/messages"]
    @test occursin("first file", requests[2].body) && occursin("a,b\n1,2", requests[3].body)
    @test form_field(requests[4], "to") == "Coding"
    @test occursin("[summary.txt](/user_uploads/1/ab/summary.txt)", form_field(requests[4], "content"))
    @test occursin("[log.csv](/user_uploads/1/ab/log.csv)", form_field(requests[4], "content"))

    # servers before Zulip 9 name the address `uri` only, and before Zulip 10 there is no file name
    old_server(request) = endswith(request.path, "user_uploads") ?
        (200, """{"msg": "", "result": "success", "uri": "/user_uploads/1/cd/x"}""") : zulip_answer(request)
    requests, _, printed = sent_by(() -> notifyme(msg="old server", attachments=files[1:1]); answer=old_server)
    @test occursin("[summary.txt](/user_uploads/1/cd/x)", form_field(requests[end], "content")) && isempty(printed)

    # a folder gives its images, at most `max_attachments` of them, the newest first
    images = mktempdir()
    for i in 1:4; save_image(joinpath(images, "map_$i.png")); end
    write(joinpath(images, "notes.txt"), "no image")
    requests, = sent_by(() -> notifyme(msg="maps", attachment_folder=images, max_attachments=3))
    @test count(r -> endswith(r.path, "user_uploads"), requests) == 3
    @test !any(r -> occursin("notes.txt", r.body), requests)
    requests, = sent_by(() -> notifyme(msg="one map", image_path=joinpath(images, "map_1.png")))
    @test occursin(read(joinpath(images, "map_1.png"), String), requests[2].body)

    # a file above `max_file_size` stays here, and the message says so
    requests, _, printed = sent_by(() -> notifyme(msg="too large", attachments=files[1:1], max_file_size=5))
    @test length(requests) == 2 && occursin("File too large: summary.txt", form_field(requests[2], "content"))
    @test occursin("Skipping large file", printed)

    # files that are not there are named in the message, without their folder
    requests, = sent_by(() -> notifyme(msg="nothing to attach", image_path="/no/such/image.png",
                                       attachments=["/no/such/table.csv"], attachment_folder="/no/such/folder"))
    @test length(requests) == 1
    @test occursin("image.png", form_field(requests[1], "content")) && occursin("table.csv", form_field(requests[1], "content"))
end

@testset "a message that Zulip refuses" begin
    # one line with the words of Zulip; neither the key nor a page of details of the connection
    refuse(request) = 400, """{"code": "STREAM_DOES_NOT_EXIST", "msg": "Channel 'alerts' does not exist", "result": "error"}"""
    requests, mails, printed = sent_by(() -> @test(notifyme("hello") === nothing); answer=refuse)
    @test startswith(printed, "Warning: the message did not reach Zulip: Channel 'alerts' does not exist (HTTP status 400). Create this channel")
    @test occursin("`channel = \"...\"` under [zulip] in ~/.mera.toml", printed) && length(split(strip(printed), '\n')) == 1
    @test mails == ["hello"]
    file = joinpath(mktempdir(), "a.txt"); write(file, "x")
    requests, _, printed = sent_by(() -> notifyme("hello", attachments=[file]); answer=refuse)
    @test count("does not exist (HTTP status 400)", printed) == 3
    # an answer that is no JSON, and no answer at all
    printed = sent_by(() -> notifyme("hello"); answer=request -> (502, "<html>"))[3]
    @test strip(printed) == "Warning: the message did not reach Zulip: HTTP status 502"
    printed = sent_by() do
        withenv("MERA_ZULIP_SERVER" => "http://127.0.0.1:1") do
            mera_config(reload=true, home=mktempdir()); notifyme("hello")
        end
    end[3]
    @test startswith(printed, "Warning: the message did not reach Zulip: ") && length(split(strip(printed), '\n')) == 1
end

@testset "helpers: send_results, timed_notify, safe_execute, progress" begin
    dir = mktempdir(); save_image(joinpath(dir, "plot.png"))
    function use_helpers(; kwargs...)
        send_results("folder", dir; kwargs...)
        send_results("list", [joinpath(dir, "plot.png")]; kwargs...)
        @test timed_notify(() -> 6 * 7, "task"; kwargs...) == 42
        @test_throws "made-up" timed_notify(() -> error("made-up"), "failing task"; kwargs...)
        @test safe_execute(() -> 4, "computation"; kwargs...) == 4
        @test_throws "made-up" safe_execute(() -> error("made-up"), "failing computation"; kwargs...)
        tracker = create_progress_tracker(10; task_name="loop", time_interval=0, kwargs...)
        update_progress!(tracker, 5, "half done")
        complete_progress!(tracker, "all done")
        @test tracker[:total] == 10 && tracker[:current] == 5
        notifyme("plain"; kwargs...)
    end
    messages(requests) = filter(r -> endswith(r.path, "messages"), requests)
    channels(requests) = unique(form_field.(messages(requests), "to"))

    requests, = sent_by(use_helpers)
    @test channels(requests) == ["results", "timing", "errors", "progress", "alerts"]     # each function has its own
    contents = form_field.(messages(requests), "content")
    @test any(occursin("**task** completed", c) for c in contents)
    @test any(occursin("**failing task** failed", c) && occursin("made-up", c) for c in contents)
    @test count(occursin("**Exception in:** failing computation", c) for c in contents) == 1
    @test count(==("errors"), form_field.(messages(requests), "to")) == 1                 # a success sends nothing
    @test any(occursin("half done", c) && occursin("5/10 (50.0%)", c) for c in contents)
    @test any(occursin("all done", c) && occursin("COMPLETED", c) for c in contents)

    # `channel` of the configuration takes them all, and a channel in the call wins
    @test channels(sent_by(use_helpers; channel="Runs")[1]) == ["Runs"]
    @test channels(sent_by(() -> use_helpers(zulip_channel="Coding"); channel="Runs")[1]) == ["Coding"]
    @test_throws ErrorException send_results("wrong source", 42)
end

@testset "dry run" begin
    requests, mails, printed = sent_by() do
        withenv(() -> notifyme(msg="not sent", zulip_channel="Coding", zulip_topic="Runs"), "MERA_ZULIP_DRY_RUN" => "true")
    end
    @test isempty(requests) && occursin("[Zulip dry-run]", printed) && occursin("channel='Coding' topic='Runs'", printed)
    @test mails == ["not sent"]                                # the dry run is for Zulip only
end

# ----------------------------------------------------------------------------
# B.6  The configuration: ~/.mera.toml, the older files, environment variables
# ----------------------------------------------------------------------------
@testset "mera_config: the sources and their order" begin
    home = mktempdir(); toml = joinpath(home, ".mera.toml"); old = joinpath(home, "zulip.txt")
    unset = [name => nothing for (name, _, _) in Mera._ENV_KEYS]
    config() = withenv(() -> mera_config(reload=true, home=home), "MERA_CONFIG" => nothing, unset...)
    write_private(file, text) = (write(file, text); chmod(file, 0o600))
    try
        @test isempty(config())
        write_private(old, "old-bot@example.org\nold-secret\nhttps://old.example.org/\n")
        write_private(joinpath(home, "email.txt"), "someone@example.org\n")
        @test config()["zulip"] == Dict("bot_email" => "old-bot@example.org", "api_key" => "old-secret", "server" => "https://old.example.org/")
        @test config()["email"]["to"] == "someone@example.org"

        # the TOML wins, and an old file with other values is reported by the names of its keys
        write_private(toml, """
            [zulip]
            bot_email = "new-bot@example.org"
            api_key   = "new-secret"
            server    = "https://old.example.org"
            """)
        told = @test_logs (:warn, r"zulip\.txt holds other values for api_key, bot_email, which have no effect") match_mode=:any config()
        @test told["zulip"]["bot_email"] == "new-bot@example.org" && told["email"]["to"] == "someone@example.org"
        logs, _ = Test.collect_test_logs(config)
        @test length(logs) == 1 && !any(occursin("secret", string(l.message)) for l in logs)
        write_private(old, "new-bot@example.org\nnew-secret\nhttps://old.example.org/\n")    # the same values
        @test_logs config()

        # an environment variable wins over both
        @test withenv(() -> mera_config(reload=true, home=home), "MERA_CONFIG" => nothing, unset..., "MERA_ZULIP_API_KEY" => "from-env")["zulip"]["api_key"] == "from-env"

        # a file with a key that others can read
        if !Sys.iswindows()
            chmod(old, 0o644)
            @test_logs (:warn, r"readable by other users.*chmod 600 .*zulip\.txt"s) config()
            chmod(old, 0o600); chmod(toml, 0o644)
            @test_logs (:warn, r"readable by other users.*chmod 600 .*\.mera\.toml"s) config()
        end
    finally
        Mera._CONFIG_CACHE[] = nothing
    end
    template = sprint(mera_config_example)
    @test Mera.TOML.parse(template)["zulip"]["server"] == "https://zulip.example.com"
    @test !haskey(Mera.TOML.parse(template)["zulip"], "channel")                            # left out: one channel per function
end

@testset "MeraHTTPExt: the read timeout under HTTP 1 and 2 (data-free)" begin
    ext = Base.get_extension(Mera, :MeraHTTPExt)
    @test ext !== nothing
    @test ext._timeout_kwargs(7, v"1.10.0") == (connect_timeout=7, readtimeout=7)
    @test ext._timeout_kwargs(7, v"2.4.0") == (connect_timeout=7, read_idle_timeout=7)
    @test ext._timeout_kwargs(7.0) isa NamedTuple          # the installed HTTP
end

@testset "notifyme: what leaves the computer (data-free)" begin
    # the session metrics name bytes, GC time and pauses, not malloc counts
    m = Mera._session_metrics()
    @test occursin("MiB", m) && occursin("GC time", m) && occursin("GC pauses", m)
    @test !occursin("malloc", m)
    # the home folder is written as ~
    @test Mera._redact_home(joinpath(homedir(), "runs", "a.png")) == joinpath("~", "runs", "a.png")
    @test Mera._redact_home("no path here") == "no path here"

    # the mail goes out after capture_output has run, with the whole message and no home folder
    dry_run(f) = sent_by(() -> withenv(f, "MERA_ZULIP_DRY_RUN" => "true"))[2]
    mail, = dry_run() do
        notifyme(msg="run finished", capture_output=() -> println("captured line"),
                 image_path=joinpath(homedir(), "no_such_dir", "missing.png"),
                 include_timing=true, timing_details=true)
    end
    @test occursin("run finished", mail) && occursin("captured line", mail)
    @test occursin("missing.png", mail) && !occursin("no_such_dir", mail)
    @test isempty(homedir()) || !occursin(homedir(), mail)

    # timed_notify and safe_execute take the code as a block or as the second argument. A report about
    # an error names the types of the arguments and does not print the data behind them.
    table = collect(1:1000)
    mails = dry_run() do
        @test timed_notify(() -> 6 * 7, "Block") == timed_notify("Argument", () -> 6 * 7) == 42
        @test safe_execute(() -> 6 * 7, "Block") == safe_execute("Argument", () -> 6 * 7) == 42
        @test_throws MethodError safe_execute("Wrong call") do
            msum(table)
        end
    end
    @test length(mails) == 3 && occursin("Block", mails[1]) && occursin("Argument", mails[2])
    @test occursin("no method matching msum(::Vector{Int64})", mails[3]) && !occursin("999", mails[3])

    # a folder gives its images, or the files that `file_pattern` names; a folder that is not there is an error
    dir = mktempdir()
    foreach(f -> write(joinpath(dir, f), "x"), ["a.png", "b.JPG", "table.csv", "notes.txt"])
    @test sort(basename.(Mera._files_in_folder(dir, Mera._IMAGE_FILES))) == ["a.png", "b.JPG"]
    mails = dry_run() do
        send_results("Images", dir)
        send_results("Tables", dir; file_pattern=r"\.csv$")
        send_results("Many", dir; file_pattern=r".", max_files=3)
        @test_throws "is not a folder" send_results("Nowhere", joinpath(dir, "plots"))
    end
    @test occursin("Found 2 image files", mails[1]) && occursin("Found 1 files", mails[2])
    @test occursin("Found 4 files in folder, attaching newest 3", mails[3])
end

# ============================================================================
# B.7  The message of a test run about itself
# ============================================================================
isdefined(@__MODULE__, :run_message) || include("report_run.jl")

@testset "a test run reports its result" begin
    counts(passed, failed, skipped, places=String[]) = (; passed, failed, skipped, places)
    @test run_message(counts(12, 0, 0), 600; tested="1.14.0") == "✅ **All 12 tests of Mera passed** (10 min)\nMera 1.14.0, Julia $VERSION"
    @test startswith(run_message(counts(3, 1, 0), 5; finished=false), "❌ **The tests of Mera were stopped, 1 of 4 failed")
    many = run_message(counts(0, 25, 2, ["`a.jl:$i` set" for i in 1:25]), 5)
    @test occursin("\n2 skipped\n- `a.jl:1` set\n", many) && endswith(many, "- `a.jl:20` set\n- and 5 more")

    # a run in its own Julia, with a failure: the message comes when that Julia ends
    script = """
        include($(repr(joinpath(@__DIR__, "report_run.jl"))))
        @testset "Mera.jl" begin
            report_at_end(Test.get_testset())
            @test true
            @testset "a set inside" begin
                @test 1 == 2
                @test_skip false
            end
        end"""
    run = `$(Base.julia_cmd()) --startup-file=no --project=$(Base.active_project()) -e $script`
    requests, = sent_by() do
        env = ("MERA_TEST_NOTIFICATIONS" => "true", "MERA_EMAIL_TO" => "")          # no mail
        @test !success(pipeline(addenv(run, env...); stdout=devnull, stderr=devnull))
    end
    @test length(requests) == 1
    @test form_field(requests[1], "topic") == "Mera test runs"
    report = form_field(requests[1], "content")
    @test startswith(report, "❌ **1 of 2 tests of Mera failed** (1 min)\nMera ") && occursin("\n1 skipped\n", report)
    @test occursin(r"\n- `.*:6` a set inside$", report)
end

# ============================================================================
# PART C: one real message of each kind, on request only
# ============================================================================
# Zulip refused a message if the call prints a warning. A mail that the computer accepts may still not
# arrive, see `mailq`; MERA_EMAIL_TO="" sends none.
if get(ENV, "MERA_TEST_NOTIFICATIONS", "false") == "all"
    @testset "one real message of each kind" begin
        dir = mktempdir()
        picture, table = joinpath(dir, "picture.png"), joinpath(dir, "table.csv")
        Mera.FileIO.save(picture, [Mera.Colors.RGB(i / 200, j / 300, 0.5) for i in 1:200, j in 1:300])
        write(table, "level,cells\n6,262144\n7,81920\n")
        failure = try error("a made-up error") catch e; e end
        for (text, options) in (("a text", (;)), ("a picture", (; image_path=picture)),
                                ("two files", (; attachments=[table, picture])),
                                ("the time it took", (; start_time=time() - 75, timing_details=true)),
                                ("what a function prints", (; capture_output=() -> println("42 cells"))),
                                ("an error", (; exception_context=failure)))
            printed = capture_stdout(() -> notifyme(; msg="Test: $text", zulip_topic="Mera: each kind of message", options...))
            print(printed)
            @test !occursin("Warning", printed)
        end
    end
end

end  # @testset "I/O and Notifications"
