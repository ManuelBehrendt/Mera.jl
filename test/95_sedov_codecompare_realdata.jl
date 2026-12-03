# Real-data comparison of five public codes on one problem: the 3-D Sedov explosion of the FLASH
# Sedov3D sample (yt sample data), run with the same energy, density and initial sphere in RAMSES,
# Athena++, gPLUTO and Quokka. Mera reads each with the same calls; every code must hold its mass
# and energy, and its shock front must sit where the others put it and near the Sedov-Taylor
# radius. The docs page 47_multi_Sedov_CodeComparison shows the same with figures.
#
# Inert without the data: point MERA_CODECOMPARE_DATA at the folder holding flash/, ramses/,
# athena/, gpluto/ and quokka/ (about 2 GB). Each run is a 128³ grid, read whole; the test needs
# about 2 GB of memory and a few minutes.
using Mera, Test

const SEDOV_PATH  = get(ENV, "MERA_CODECOMPARE_DATA", "/Volumes/Backup_Ext/Simulations/CodeCompare/Sedov3D")
const SEDOV_CODES = ["flash", "ramses", "athena", "gpluto", "quokka"]
const SEDOV_AVAIL = all(c -> isdir(joinpath(SEDOV_PATH, c)), SEDOV_CODES)

# code folder → (detected reader, simcode Mera reports)
const SEDOV_RUNS = Dict("flash" => (:flash, "FLASH"), "ramses" => (:ramses, "RAMSES"),
                        "athena" => (:athena, "Athena++"), "gpluto" => (:pluto, "PLUTO"),
                        "quokka" => (:quokka, "Quokka"))
const SEDOV_ALPHA = 0.851072                   # E = α ρ R⁵ / t² for γ = 1.4 (Kamm & Timmes 2007)

# the shock front: outside the density peak, where the shell-averaged density falls to halfway
# between the peak and the ambient 1
function _sedov_front(gas)
    pr = profile(gas, :r_sphere, :rho; center=[:bc], nbins=200, xrange=(0.0, 0.45), weight=:volume)
    k = findall(isfinite, pr.mean); x = pr.x[k]; y = pr.mean[k]
    ipk = argmax(y); half = (y[ipk] + 1) / 2
    j = findfirst(i -> i > ipk && y[i] < half, eachindex(y))
    return x[j-1] + (x[j] - x[j-1]) * (y[j-1] - half) / (y[j-1] - y[j])
end

@testset "Sedov explosion in five codes (real data)" begin
    if !SEDOV_AVAIL
        @test_skip "Sedov comparison data not found (set MERA_CODECOMPARE_DATA)"
    else
        fronts = Dict{String,Float64}()
        for code in SEDOV_CODES
            @testset "$code" begin
                dir = joinpath(SEDOV_PATH, code)
                reader, simcode = SEDOV_RUNS[code]
                @test Mera.detect_simcode(dir) === reader
                outs = Mera._run_outputs(dir)
                energy = Float64[]
                # a Quokka plotfile does not record γ; the user passes the run's value
                kw = code == "quokka" ? (gamma=1.4,) : NamedTuple()
                for out in outs
                    info = getinfo(out, dir; verbose=false, kw...)
                    @test info.simcode == simcode
                    @test info.gamma == 1.4                       # from the run (or, for Quokka, given)
                    gas = gethydro(info; verbose=false, show_progress=false)
                    @test msum(gas) ≈ 1.0 rtol=1e-12               # ρ = 1 in a unit box
                    push!(energy, sum(getvar(gas, :ekin)) +
                                  sum(getvar(gas, :p) .* getvar(gas, :volume)) / (info.gamma - 1))
                    if out == last(outs)
                        t = gettime(info)
                        @test t ≈ 0.03 rtol=2e-3
                        fronts[code] = _sedov_front(gas)
                        Rst = (energy[1] * t^2 / SEDOV_ALPHA)^(1 / 5)
                        @test 1.0 < fronts[code] / Rst < 1.05     # numerical fronts run a little ahead
                    end
                end
                # FLASH deposited 0.875737, the others the same plus the ambient energy
                @test energy[1] ≈ 0.8757 rtol=1e-4
                @test maximum(abs, energy ./ energy[1] .- 1) < 1e-12
            end
        end
        # the five fronts agree within 1.5 %
        f = collect(values(fronts))
        @test maximum(f) / minimum(f) < 1.015
    end
end
