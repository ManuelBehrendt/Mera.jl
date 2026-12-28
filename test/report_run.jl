# ============================================================================
# report_run.jl: the result of a test run as a message to your own Zulip
# ============================================================================
# With MERA_TEST_NOTIFICATIONS=true a run of the suite ends with one message: how many tests passed or
# failed, how long it took, which Mera was tested, and where the failures are. `notifyme` sends it to the
# Zulip organisation and the mail address of your ~/.mera.toml. With `all` instead of `true`, test 14 also
# sends one message of each kind. Without the variable nothing is sent.

using Mera
using Test

const REPORT_RUN = get(ENV, "MERA_TEST_NOTIFICATIONS", "false") in ("true", "all")
REPORT_RUN && @eval using HTTP          # loads MeraHTTPExt, which sends the message

"The passed, failed and skipped tests of a test set, with all sets inside, and the places of the failures."
function run_counts(ts, places=String[])
    passed, failed, skipped = ts.n_passed, 0, 0
    for r in ts.results
        if r isa Test.DefaultTestSet
            inner = run_counts(r, places)
            passed, failed, skipped = passed + inner.passed, failed + inner.failed, skipped + inner.skipped
        elseif r isa Union{Test.Fail,Test.Error}
            failed += 1
            push!(places, "`$(basename(string(r.source.file))):$(r.source.line)` $(ts.description)")
        elseif r isa Test.Broken
            skipped += 1
        end
    end
    return (; passed, failed, skipped, places)
end

"The text for a run that took `seconds`. `finished=false`: it was interrupted."
function run_message(counts, seconds; finished=true, tested=mera_build(), most=20)
    total = counts.passed + counts.failed
    head = !finished          ? "❌ **The tests of Mera were stopped, $(counts.failed) of $total failed until then**" :
           counts.failed == 0 ? "✅ **All $total tests of Mera passed**" :
                                "❌ **$(counts.failed) of $total tests of Mera failed**"
    lines = ["$head ($(max(1, round(Int, seconds / 60))) min)", "Mera $tested, Julia $VERSION"]
    counts.skipped > 0 && push!(lines, "$(counts.skipped) skipped")
    append!(lines, "- " .* first(counts.places, most))
    length(counts.places) > most && push!(lines, "- and $(length(counts.places) - most) more")
    return join(lines, "\n")
end

"Send the result of the test set `ts` when Julia ends. A run with failures ends with an error, so it is sent from there."
function report_at_end(ts)
    REPORT_RUN || return
    began = time()
    atexit() do
        finished = something(ts.time_end, 0.0) > 0      # an open set has nothing there, 0.0 since Julia 1.13
        notifyme(msg=run_message(run_counts(ts), time() - began; finished), zulip_topic="Mera test runs")
    end
    return
end
