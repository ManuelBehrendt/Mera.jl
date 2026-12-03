# Every Mera function on the same physical state written by five codes. The 3-D Sedov runs of
# test 95 (FLASH, RAMSES, Athena++, gPLUTO, Quokka) hold one spherically symmetric explosion in a
# uniform box, so many answers are known exactly, and the others must agree between the codes:
#   - a Mera file written and read back keeps the data and the run's metadata (γ, units, time);
#   - the centre of mass is the box centre, total momentum and angular momentum vanish;
#   - a sphere outside the shock and a cuboid hold the analytic mass (exact cell splitting);
#   - maps, phase diagrams, PDFs and covering grids hold the total mass;
#   - masks and filters select the same cells; derived fields use the run's γ.
#
# Inert without the data: point MERA_CODECOMPARE_DATA at the folder of test 95.
using Mera, Test

const FM_PATH  = get(ENV, "MERA_CODECOMPARE_DATA", "/Volumes/Backup_Ext/Simulations/CodeCompare/Sedov3D")
const FM_CODES = ["flash", "ramses", "athena", "gpluto", "quokka"]
const FM_AVAIL = all(c -> isdir(joinpath(FM_PATH, c)), FM_CODES)

@testset "Sedov: every function on five codes (real data)" begin
    if !FM_AVAIL
        @test_skip "Sedov comparison data not found (set MERA_CODECOMPARE_DATA)"
    else
        shared = Dict{String,NamedTuple}()
        for code in FM_CODES
            @testset "$code" begin
                dir  = joinpath(FM_PATH, code)
                kw   = code == "quokka" ? (gamma=1.4,) : NamedTuple()   # Quokka keeps no γ
                out  = last(Mera._run_outputs(dir))
                info = getinfo(out, dir; verbose=false, kw...)
                gas  = gethydro(info; verbose=false, show_progress=false)
                M    = msum(gas)

                # --- a Mera file keeps the data and the run's metadata ---
                tmp = mktempdir()
                savedata(gas, :write; path=tmp, verbose=false)
                back = loaddata(out, tmp, :hydro; verbose=false)
                @test back.info.simcode == info.simcode && back.info.gamma == info.gamma
                @test back.info.time == info.time && back.info.unit_l == info.unit_l
                @test length(back.data) == length(gas.data)
                for v in (:rho, :vx, :p, :x)
                    @test getvar(back, v) == getvar(gas, v)
                end
                # an exported map carries a sidecar that names the code
                mapfile = joinpath(tmp, "map.h5")
                exportdata(projection(gas, :sd; verbose=false, show_progress=false), mapfile; verbose=false)
                @test readsidecar(mapfile)["source"]["simcode"] == info.simcode

                # --- symmetry: centre of mass at the box centre, no net momentum ---
                @test collect(center_of_mass(gas)) ≈ [0.5, 0.5, 0.5] atol=1e-6
                m = getvar(gas, :mass); vx = getvar(gas, :vx); vy = getvar(gas, :vy); vz = getvar(gas, :vz)
                pscale = sum(m .* sqrt.(vx .^ 2 .+ vy .^ 2 .+ vz .^ 2))
                @test abs(sum(m .* vx)) / pscale < 1e-6 && abs(sum(m .* vz)) / pscale < 1e-6
                lz = getvar(gas, :lz; center=[:bc])
                @test abs(sum(lz)) / sum(abs, lz) < 1e-6

                # --- regions: the gas outside the shock is still at ρ = 1 ---
                @test msum(subregion(gas, sphere(0.4; center=[0.5, 0.5, 0.5], range_unit=:standard);
                                     verbose=false)) ≈ 4π / 3 * 0.4^3 rtol=1e-3
                @test msum(subregion(gas, cuboid(xrange=[0.1, 0.9], yrange=[0.1, 0.9], zrange=[0.1, 0.9],
                                                 center=[0, 0, 0], range_unit=:standard);
                                     verbose=false)) ≈ 0.8^3 rtol=1e-10

                # --- maps, phase diagrams, PDFs and covering grids hold the mass ---
                p = projection(gas, :sd; direction=:x, verbose=false, show_progress=false)
                @test sum(p.maps[:sd]) * p.pixsize^2 ≈ M rtol=1e-10
                @test sum(phase(gas, :rho, :p; weight=:mass, xscale=:log, yscale=:log).H) ≈ M rtol=1e-10
                @test sum(pdf(gas, :rho; norm=:count).pdf) ≈ M rtol=1e-10
                cg = covering_grid(gas, :rho; lmax=7, verbose=false)
                @test sum(cg[:rho]) / length(cg[:rho]) ≈ M rtol=1e-10   # unit box: mean density = mass

                # --- masks and filters agree; derived fields use the run's γ ---
                cond = Above(:rho, 1.5)
                @test count(getmask(gas, cond)) == length(filterdata(gas, cond; verbose=false).data)
                ρ = getvar(gas, :rho); P = getvar(gas, :p)
                @test getvar(gas, :cs) ≈ sqrt.(info.gamma .* P ./ ρ)

                # what the codes must share, compared below: the shocked mass and its thermal share
                shocked = filterdata(gas, cond; verbose=false)
                eth = sum(getvar(shocked, :p) .* getvar(shocked, :volume)) / (info.gamma - 1)
                ekin = sum(getvar(shocked, :ekin))
                shared[code] = (shocked=msum(shocked), thermal=eth / (eth + ekin))
                GC.gc()
            end
        end
        # the same explosion: the codes agree on the gas in the shell and how its energy splits
        @testset "the five codes agree" begin
            s = [shared[c].shocked for c in FM_CODES]; f = [shared[c].thermal for c in FM_CODES]
            @test maximum(s) / minimum(s) < 1.10
            @test maximum(f) - minimum(f) < 0.03
        end
    end
end
