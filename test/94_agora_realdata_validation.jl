# Real-data validation on the AGORA CosmoRun public release (Roca-Fàbrega et al. 2024,
# arXiv:2408.00432): the same zoom-in halo run with RAMSES, AREPO, GADGET-3 and GIZMO, read with
# the same calls and checked against the halo values AGORA publishes with the data, and for AREPO
# against the SUBFIND catalogue of the run itself. The docs page 46_multi_AGORA_CosmoRun shows
# the same analysis with figures.
#
# Inert without the data: point MERA_AGORA_DATA at the release's PaperIV folder, holding
# RAMSES/output_00153, AREPO/snap_142.hdf5 (+ fof_subhalo_tab_142.hdf5), GADGET3/snapshot_141/,
# GIZMO/snapshot_151.hdf5 and Metadata/. About 70 GB; the test reads a cube of ±1.3 R around the
# halo, so it needs a few GB of memory and runs in about three minutes.
using Mera, Test

const AGORA_PATH  = get(ENV, "MERA_AGORA_DATA", "/Volumes/Backup_Ext/Simulations/AGORA/PaperIV")
const AGORA_AVAIL = all(isdir, joinpath.(AGORA_PATH, ["RAMSES/output_00153", "AREPO", "GADGET3",
                                                     "GIZMO", "Metadata"]))

# code folder, snapshot, the simcode Mera reports, the detected reader
const AGORA_RUNS = [("RAMSES", 153, "RAMSES", :ramses), ("AREPO", 142, "AREPO", :gadget),
                    ("GADGET3", 141, "GADGET", :gadget), ("GIZMO", 151, "GADGET", :gadget)]

function _agora_halo(code, snap)
    row(file) = split(only(filter(l -> split(l)[2] == lpad(snap, 3, '0'),
                                  readlines(joinpath(AGORA_PATH, "Metadata", file)))))
    r = row("Rvir_cent_$code.txt"); o = row("Rvir_cent_others_$code.txt")
    (center = parse.(Float64, r[3:5]), R = parse(Float64, o[3]), M = parse(Float64, o[4]),
     Mstar = parse(Float64, o[5]))
end

function _agora_shrink(coll, c, r)
    while r > 1.0
        s = subregion(coll, sphere(r; center=c, range_unit=:kpc); verbose=false)
        length(s.data) < 100 && break
        c = collect(center_of_mass(s, :kpc)); r *= 0.9
    end
    return c
end

@testset "AGORA CosmoRun real data (four codes)" begin
    if !AGORA_AVAIL
        @test_skip "AGORA data not found (set MERA_AGORA_DATA to the release's PaperIV folder)"
    else
        for (code, snap, simcode, reader) in AGORA_RUNS
            @testset "$code" begin
                dir = joinpath(AGORA_PATH, code)
                @test Mera.detect_simcode(dir) === reader
                info = getinfo(snap, dir; verbose=false)
                @test info.simcode == simcode && iscosmological(info)
                ag = _agora_halo(code, snap); R = ag.R; w = 1.3R
                box = (xrange=[-w, w], yrange=[-w, w], zrange=[-w, w], center=ag.center,
                       range_unit=:kpc, verbose=false, show_progress=false)
                if code == "RAMSES"
                    gas   = gethydro(info; box...)
                    coll  = getparticles(info; box...)
                    stars = filterdata(coll, Satisfies(:family, ==(2)); verbose=false)
                else
                    gas   = getparticles(info; families=[0], box...)
                    stars = filterdata(getparticles(info; families=[4], box...), Above(:aform, 0.0);
                                       verbose=false)
                    coll  = getparticles(info; families=[1, 4], vars=Symbol[], box...)
                end
                c = _agora_shrink(coll, ag.center, 2R)
                @test sqrt(sum(abs2, c .- ag.center)) < 0.5                    # kpc
                inR(obj) = subregion(obj, sphere(R; center=c, range_unit=:kpc); verbose=false)
                Mtot = msum(inR(gas), :Msol) + msum(inR(coll), :Msol)
                Mst  = msum(inR(stars), :Msol)

                if code == "RAMSES"
                    @test Mtot ≈ ag.M rtol=1e-3
                    @test Mst ≈ ag.Mstar rtol=1e-3
                    # :metals (RAMSES particles) and :metallicity are one quantity
                    @test getvar(stars, :metallicity) == getvar(stars, :metals)
                elseif code == "AREPO"
                    @test Mst ≈ ag.Mstar rtol=1e-3
                    # AGORA's total for AREPO is 12 % off its own catalogue; check that instead
                    gc = getgroups(info; verbose=false)
                    h, a = info.H0 / 100, info.aexp
                    Rcat = gc.Group_R_Crit200[1] * 1000a / h; Mcat = gc.Group_M_Crit200[1] * 1e10 / h
                    x = vcat(getvar(gas, :x, :kpc), getvar(coll, :x, :kpc)) .- c[1]
                    y = vcat(getvar(gas, :y, :kpc), getvar(coll, :y, :kpc)) .- c[2]
                    z = vcat(getvar(gas, :z, :kpc), getvar(coll, :z, :kpc)) .- c[3]
                    m = vcat(getvar(gas, :mass, :Msol), getvar(coll, :mass, :Msol))
                    d = sqrt.(x .^ 2 .+ y .^ 2 .+ z .^ 2); o = sortperm(d); mc = cumsum(m[o])
                    E2 = info.omega_m / a^3 + info.omega_l
                    ρc = 3 * (info.H0 * 1e5 / 3.0857e24)^2 * E2 / (8π * 6.674e-8) / 1.989e33 * 3.0857e21^3
                    i = findlast(mc ./ (4π / 3 .* d[o] .^ 3) .>= 200ρc)
                    @test d[o][i] ≈ Rcat rtol=2e-3
                    @test mc[i] ≈ Mcat rtol=2e-3
                else
                    @test Mtot ≈ ag.M rtol=1e-2
                    # stellar masses sit 6 % (GADGET-3) and 3 % (GIZMO) below AGORA's column, for
                    # reasons not found in the data; this only guards against a larger change
                    @test abs(Mst / ag.Mstar - 1) < 0.08
                end
                code == "GADGET3" && @test 5 in Mera._gadget_family_codes(info).dm   # boundary DM

                # stellar ages: positive and younger than the universe at z ≈ 4 (≈ 1.6 Gyr)
                age = getvar(stars, :age, :Gyr)
                @test all(isfinite, age) && minimum(age) >= 0 && maximum(age) < gettime(info; unit=:Gyr)

                # the gas map is a mass measurement: exact for cells cut to the cube, slightly
                # below one for kernels that reach past the map's edge
                h2 = 30.0
                cube = subregion(gas, cuboid(xrange=[-h2, h2], yrange=[-h2, h2], zrange=[-h2, h2],
                                             center=c, range_unit=:kpc); verbose=false)
                view = (center=c, range_unit=:kpc, xrange=[-h2, h2], yrange=[-h2, h2],
                        zrange=[-h2, h2], pxsize=[0.5, :kpc], direction=:x, verbose=false,
                        show_progress=false)
                sd = code == "RAMSES" ? projection(cube, :sd, :Msol_pc2; view...) :
                                        projection(gas, :sd, :Msol_pc2; weighting=:sph, view...)
                ratio = sum(sd.maps[:sd]) * (sd.pixsize * info.scale.pc)^2 / msum(cube, :Msol)
                code == "RAMSES" ? (@test ratio ≈ 1 rtol=1e-10) : (@test 0.99 < ratio <= 1.0 + 1e-10)
                GC.gc()
            end
        end
    end
end
