# 60_gadget_reader_tests.jl: GADGET (HDF5 particles) reader, contract test (data-free)
# ==============================================================================
# getinfo_gadget / getparticles_gadget read a GADGET HDF5 snapshot (Header + PartTypeN groups)
# into Mera's PartDataType, so the particle analysis runs unchanged. PART A synthesises a tiny
# GADGET file (no simulation needed) and checks the per-type → particle mapping and that the mass
# comes from `Header/MassTable` when a type has no `Masses` dataset. PART B loads the real yt
# GadgetDiskGalaxy sample if present.
# ==============================================================================

import Mera.HDF5: h5open, create_group, attributes
using Statistics: quantile

# write a minimal GADGET HDF5: 2 DM (PartType1, mass via MassTable) + 3 stars (PartType4, per-mass)
function _write_gadget(fn)
    h5open(fn, "w") do f
        hg = create_group(f, "Header")
        attributes(hg)["BoxSize"] = 100.0
        attributes(hg)["NumPart_Total"] = UInt32[0, 2, 0, 0, 3, 0]
        attributes(hg)["MassTable"] = [0.0, 1.5, 0.0, 0.0, 0.0, 0.0]   # PartType1 mass = 1.5
        attributes(hg)["Time"] = 1.0; attributes(hg)["HubbleParam"] = 0.7
        g1 = create_group(f, "PartType1")                              # DM (no Masses dataset)
        g1["Coordinates"] = Float32[10 40; 20 50; 30 60]              # (3, 2): cols = particles
        g1["Velocities"]  = Float32[1 4; 2 5; 3 6]
        g1["ParticleIDs"] = UInt32[1, 2]
        g4 = create_group(f, "PartType4")                              # stars (per-particle Masses)
        g4["Coordinates"] = Float32[5 15 25; 5 15 25; 5 15 25]        # (3, 3)
        g4["Velocities"]  = Float32[0 0 0; 0 0 0; 0 0 0]
        g4["Masses"]      = Float32[0.1, 0.2, 0.3]
        g4["ParticleIDs"] = UInt32[3, 4, 5]
    end
end

# write a GADGET HDF5 with gas (PartType0: Density/InternalEnergy/ElectronAbundance) + DM, and
# base CGS units in the Header, exercises the AREPO/TNG gas-cell path (Phase 1a).
# `stars`: masses of star particles to add.
function _write_gadget_gas(fn; stars=Float32[])
    h5open(fn, "w") do f
        hg = create_group(f, "Header")
        attributes(hg)["BoxSize"] = 100.0
        attributes(hg)["NumPart_Total"] = UInt32[3, 2, 0, 0, length(stars), 0]      # 3 gas + 2 DM
        attributes(hg)["MassTable"] = [0.0, 2.0, 0.0, 0.0, 0.0, 0.0]    # DM mass 2.0
        attributes(hg)["Time"] = 1.0                                    # h defaults to 1 (no a/h folding here)
        attributes(hg)["UnitLength_in_cm"] = 3.085678e21               # kpc: reader auto-reads these
        attributes(hg)["UnitMass_in_g"] = 1.989e43                     # 1e10 M⊙
        attributes(hg)["UnitVelocity_in_cm_per_s"] = 1.0e5             # km/s
        g0 = create_group(f, "PartType0")                              # gas (Float64 coords, like TNG)
        g0["Coordinates"]       = Float64[10 50 90; 10 50 90; 10 50 90]   # (3,3)
        g0["Velocities"]        = Float32[0 0 0; 0 0 0; 0 0 0]
        g0["Masses"]            = Float32[1.0, 2.0, 4.0]
        g0["Density"]           = Float32[0.5, 1.0, 2.0]               # ⇒ volume = m/ρ = 2,2,2
        g0["InternalEnergy"]    = Float32[100.0, 200.0, 400.0]
        g0["ElectronAbundance"] = Float32[1.0, 1.0, 1.0]
        g0["ParticleIDs"]       = UInt32[1, 2, 3]
        g1 = create_group(f, "PartType1")                              # DM (no gas datasets)
        g1["Coordinates"] = Float32[20 80; 20 80; 20 80]
        g1["Velocities"]  = Float32[0 0; 0 0; 0 0]
        g1["ParticleIDs"] = UInt32[4, 5]
        isempty(stars) && return
        g4 = create_group(f, "PartType4"); n = length(stars)
        g4["Coordinates"] = fill(30f0, 3, n)
        g4["Velocities"]  = zeros(Float32, 3, n)
        g4["Masses"]      = stars
        g4["ParticleIDs"] = UInt32.(5 .+ (1:n))
    end
end

@testset verbose=true "GADGET reader (HDF5 particles, data-free contract)" begin
    dir = mktempdir()

    @testset "a map shows the particle types that were asked for" begin
        snap = mktempdir(); _write_gadget_gas(joinpath(snap, "snap_000.hdf5"); stars=Float32[8, 16])      # gas 1 + 2 + 4, dark matter 2 + 2
        part = getparticles(getinfo(0, snap; verbose=false); verbose=false, show_progress=false)
        map(types; kw...) = projection(part, :mass; parttypes=types, mode=:sum, res=8, verbose=false, show_progress=false, kw...).maps[:mass]
        mass(types) = sum(map(types; weighting=:mass))
        @test mass([:all]) ≈ 35
        @test mass([:stars]) ≈ 24
        @test mass([:dm]) ≈ 4
        @test mass([:stars, :dm]) ≈ 28                          # no gas
        @test mass([:gas]) ≈ 7
        @test_throws ArgumentError mass([:stars, :nothing_of_this_name])
        @test_throws ArgumentError getparticlemask(part, :tracer; verbose=false)      # family 0 is the gas here
        # without `weighting`: stars and dark matter alone stay points, a map with gas on it is smoothed as a whole
        for types in ([:stars], [:dm], [:stars, :dm])
            @test map(types) == map(types; weighting=:mass)
        end
        for types in ([:all], [:gas], [:stars, :gas])
            @test map(types) == map(types; weighting=:sph) != map(types; weighting=:mass)
        end
    end

    @testset "PartType groups → PartDataType (+ MassTable fallback)" begin
        fn = joinpath(dir, "snap_000.hdf5")
        _write_gadget(fn)
        info = getinfo_gadget(0, dir, verbose=false)
        @test info.simcode == "GADGET"
        @test info.particles && !info.hydro
        @test info.boxlen == 100.0

        part = getparticles_gadget(info, verbose=false)
        @test part isa Mera.PartDataType
        @test length(part.data) == 5                                  # 2 DM + 3 stars
        cn = Mera.IndexedTables.colnames(part.data)
        @test all(c -> c in cn, (:x, :y, :z, :vx, :vy, :vz, :mass, :id, :family))
        fam = Mera.select(part.data, :family)
        @test sort(unique(fam)) == [1, 4]                             # PartType1 (DM) + PartType4 (stars)
        @test count(==(1), fam) == 2 && count(==(4), fam) == 3
        # DM positions (read first), then stars; coordinates map column-for-column
        @test getvar(part, :x) == [10.0, 40.0, 5.0, 15.0, 25.0]
        @test getvar(part, :z) == [30.0, 60.0, 5.0, 15.0, 25.0]
        # mass: DM from MassTable (1.5), stars from the Masses dataset
        @test getvar(part, :mass) ≈ [1.5, 1.5, 0.1, 0.2, 0.3]        # Float32 → Float64 (stars from Masses)
        @test msum(part) ≈ 3.6                                        # 2·1.5 + 0.1+0.2+0.3

        # selecting a subset of families keeps RAM bounded on big snapshots
        stars = getparticles_gadget(info; families=[4], verbose=false)
        @test length(stars.data) == 3 && all(Mera.select(stars.data, :family) .== 4)

        # the generic getinfo/getparticles auto-detect GADGET from the HDF5 Header
        info2 = getinfo(0, dir, verbose=false)
        @test info2.simcode == "GADGET"
        @test length(getparticles(info2, verbose=false).data) == 5

        # code-specific keywords pass through the GENERIC entry points to the frontend
        @test length(getparticles(info2; families=[4], verbose=false).data) == 3   # stars only
        infoU = getinfo(0, dir; unit_length=2.0, verbose=false)                     # reaches getinfo_gadget
        @test infoU.unit_l ≈ 2.0 / 0.7                                              # ul0 · a/h (a=1, h=0.7)
    end

    @testset "load-time spatial selection (xrange/yrange/zrange)" begin
        info = getinfo_gadget(0, dir, verbose=false)
        x = getvar(getparticles_gadget(info, verbose=false), :x)        # [10,40,5,15,25], boxlen 100
        sub = getparticles_gadget(info; xrange=[0.0, 0.2], center=[0., 0., 0.], range_unit=:standard, verbose=false)
        @test length(sub.data) == count(x .<= 20.0)                     # x/boxlen ≤ 0.2 ⇒ x ≤ 20  (3 particles)
        @test maximum(getvar(sub, :x)) <= 20.0 && sub.ranges[1:2] == [0.0, 0.2]
        # the generic router forwards the same window
        @test length(getparticles(info; xrange=[0.0, 0.2], center=[0., 0., 0.], range_unit=:standard, verbose=false).data) == length(sub.data)
    end

    @testset "code discrimination (AREPO Config group) + family routing" begin
        # a GADGET-HDF5 file with a `Config` group is AREPO (yt's rule); without it, plain GADGET.
        fn = joinpath(dir, "snap_009.hdf5")
        h5open(fn, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 10.0; hg["NumPart_Total"] = UInt32[1, 0, 0, 0, 0, 0]; hg["MassTable"] = zeros(6); hg["Time"] = 1.0
            create_group(f, "Config")                                          # ⇐ the AREPO marker
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = reshape(Float64[5, 5, 5], 3, 1); g0["Velocities"] = reshape(Float32[0, 0, 0], 3, 1)
            g0["Masses"] = Float32[1.0]; g0["ParticleIDs"] = UInt32[1]
        end
        arepo = getinfo_gadget(9, dir, verbose=false)
        @test arepo.simcode == "AREPO"                                         # Config ⇒ AREPO, not GADGET
        @test length(getparticles(arepo, verbose=false).data) == 1            # AREPO still routes to the gadget frontend
        @test getinfo_gadget(0, dir, verbose=false).simcode == "GADGET"        # the no-Config file stays plain GADGET

        # The IllustrisTNG snapshot spec names that group `Configuration`, not `Config`; the yt
        # sample cutouts we test against use `Config`, so matching only the short spelling would
        # mislabel every full TNG snapshot as plain GADGET. Both must be accepted.
        fn2 = joinpath(dir, "snap_010.hdf5")
        h5open(fn2, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 10.0; hg["NumPart_Total"] = UInt32[1, 0, 0, 0, 0, 0]; hg["MassTable"] = zeros(6); hg["Time"] = 1.0
            create_group(f, "Configuration")                                   # ⇐ the TNG-spec spelling
            create_group(f, "Parameters")                                      # present in full TNG snapshots too
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = reshape(Float64[5, 5, 5], 3, 1); g0["Velocities"] = reshape(Float32[0, 0, 0], 3, 1)
            g0["Masses"] = Float32[1.0]; g0["ParticleIDs"] = UInt32[1]
        end
        tng = getinfo_gadget(10, dir, verbose=false)
        @test tng.simcode == "AREPO"                                           # `Configuration` ⇒ AREPO as well
        @test length(getparticles(tng, verbose=false).data) == 1               # and it still routes to the gadget frontend

        # SWIFT and GIZMO are registered simcodes, but the ONLY way either name can arise is a
        # `Header/Code` attribute: there is no code-specific marker. That path had no test at
        # all, so the two entries in the registry rested on nothing. This pins the contract:
        # whatever `Header/Code` says becomes the simcode, and the file still routes to the
        # GADGET-HDF5 frontend because the layout is shared.
        for (out, code) in ((11, "SWIFT"), (12, "GIZMO"))
            fn3 = joinpath(dir, "snap_$(lpad(out,3,'0')).hdf5")
            h5open(fn3, "w") do f
                hg = attributes(create_group(f, "Header"))
                hg["BoxSize"] = 10.0; hg["NumPart_Total"] = UInt32[1, 0, 0, 0, 0, 0]
                hg["MassTable"] = zeros(6); hg["Time"] = 1.0
                hg["Code"] = code                                              # ⇐ the only SWIFT/GIZMO marker
                g0 = create_group(f, "PartType0")
                g0["Coordinates"] = reshape(Float64[5, 5, 5], 3, 1)
                g0["Velocities"] = reshape(Float32[0, 0, 0], 3, 1)
                g0["Masses"] = Float32[1.0]; g0["ParticleIDs"] = UInt32[1]
            end
            i3 = getinfo_gadget(out, dir, verbose=false)
            @test i3.simcode == uppercase(code)                                # verbatim, upcased
            @test length(getparticles(i3, verbose=false).data) == 1            # routes to the gadget frontend
        end

        # `Header/Code` wins over the AREPO group marker: a SWIFT file that happens to carry a
        # Config group is still reported as SWIFT.
        fn4 = joinpath(dir, "snap_014.hdf5")
        h5open(fn4, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 10.0; hg["NumPart_Total"] = UInt32[1, 0, 0, 0, 0, 0]
            hg["MassTable"] = zeros(6); hg["Time"] = 1.0; hg["Code"] = "SWIFT"
            create_group(f, "Config")
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = reshape(Float64[5, 5, 5], 3, 1)
            g0["Velocities"] = reshape(Float32[0, 0, 0], 3, 1)
            g0["Masses"] = Float32[1.0]; g0["ParticleIDs"] = UInt32[1]
        end
        @test getinfo_gadget(14, dir, verbose=false).simcode == "SWIFT"

        # An UNRECOGNISED producer must still be readable. Returning `Header/Code` verbatim gave
        # an unregistered simcode, which fell through to the RAMSES reader and raised a
        # BoundsError on a file that is plainly GADGET-HDF5. It is labelled GADGET instead.
        fn5 = joinpath(dir, "snap_015.hdf5")
        h5open(fn5, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 10.0; hg["NumPart_Total"] = UInt32[1, 0, 0, 0, 0, 0]
            hg["MassTable"] = zeros(6); hg["Time"] = 1.0; hg["Code"] = "some-future-code"
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = reshape(Float64[5, 5, 5], 3, 1)
            g0["Velocities"] = reshape(Float32[0, 0, 0], 3, 1)
            g0["Masses"] = Float32[1.0]; g0["ParticleIDs"] = UInt32[1]
        end
        unknown = getinfo_gadget(15, dir, verbose=false)
        @test unknown.simcode == "GADGET"
        @test length(getparticles(unknown, verbose=false).data) == 1
    end

    # REGRESSION (found via AREPO/TNG, but the bug is NOT AREPO-specific): the spherical and
    # cylindrical SHELL range preps inverted the physical→fraction conversion: multiplying by
    # selected_unit/boxlen instead of dividing by boxlen·selected_unit, wrong by selected_unit².
    # `prepranges` (used by `subregion`) had the same bug and was fixed; the two shell variants
    # were missed. It is invisible whenever one code length equals one `range_unit` (selected_unit
    # == 1), which is true of every RAMSES fixture here, so nothing caught it. This file writes a
    # box where one code length is TWO kpc, so multiply ≢ divide.
    @testset "shellregion honours range_unit when 1 code length ≠ 1 unit" begin
        fn = joinpath(dir, "snap_012.hdf5")
        h5open(fn, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 100.0                                              # code units
            hg["NumPart_Total"] = UInt32[4, 0, 0, 0, 0, 0]
            hg["MassTable"] = zeros(6); hg["Time"] = 1.0
            hg["UnitLength_in_cm"] = 2 * 3.085678e21                           # ⇐ 1 code length = 2 kpc
            hg["UnitMass_in_g"] = 1.989e43
            hg["UnitVelocity_in_cm_per_s"] = 1.0e5
            g0 = create_group(f, "PartType0")
            # offsets along x from the box centre (50): 0, 5, 10, 20 code = 0, 10, 20, 40 kpc
            g0["Coordinates"] = Float64[50 55 60 70; 50 50 50 50; 50 50 50 50]
            g0["Velocities"]  = Float32[0 0 0 0; 0 0 0 0; 0 0 0 0]
            g0["Masses"]      = Float32[1, 1, 1, 1]
            g0["ParticleIDs"] = UInt32[1, 2, 3, 4]
        end
        info = getinfo_gadget(12, dir, verbose=false)
        # precondition this test depends on (rtol is loose: the 3.085678e21 literal is a rounded kpc)
        @test isapprox(info.scale.kpc, 2.0, rtol=1e-5)
        p = getparticles(info, verbose=false)

        # a 15–30 kpc shell contains exactly the particle at 20 kpc; the inverted form gave 0
        sh = shellregion(p, :sphere, radius=[15., 30.], center=[:bc], range_unit=:kpc, verbose=false)
        @test length(sh.data) == 1
        @test getvar(sh, :id) == [3]
        # 5–45 kpc keeps the 10, 20 and 40 kpc particles but drops the one at the centre
        @test length(shellregion(p, :sphere, radius=[5., 45.], center=[:bc],
                                 range_unit=:kpc, verbose=false).data) == 3
        # cylindrical shells share the prep and were equally broken
        shc = shellregion(p, :cylinder, radius=[15., 30.], height=10., center=[:bc],
                          range_unit=:kpc, verbose=false)
        @test length(shc.data) == 1 && getvar(shc, :id) == [3]
        # the :standard (box-fraction) path was always correct: it must stay unchanged
        @test length(shellregion(p, :sphere, radius=[0.075, 0.15], center=[:bc],
                                 verbose=false).data) == 1

        # `_norm_frame` (region_algebra.jl) carried the SAME inverted conversion: it was copied
        # from prepranges before prepranges was fixed, comment included. That silently zeroed the
        # whole value-type region API (Sphere/Cuboid/Cylinder, the shells, the combinators,
        # @region) for any object whose length unit is not 1 code length. On point particles the
        # value-type and symbol APIs agree exactly, so they are compared directly here. (On CELL
        # data they differ by the half-cell centre convention, which is a separate open question.)
        for R in (15.0, 30.0, 45.0)
            @test length(subregion(p, sphere(R; center=[:bc], range_unit=:kpc), verbose=false).data) ==
                  length(subregion(p, :sphere, radius=R, center=[:bc], range_unit=:kpc, verbose=false).data)
        end
        @test length(subregion(p, sphere(25.0; center=[:bc], range_unit=:kpc), verbose=false).data) == 3
        @test length(subregion(p, cuboid(xrange=[-25,25], yrange=[-25,25], zrange=[-25,25],
                                         center=[:bc], range_unit=:kpc), verbose=false).data) == 3
    end

    @testset "gas-cell fields → :rho/:u/:ne/:volume/:T (+ Header units)" begin
        fn = joinpath(dir, "snap_010.hdf5"); _write_gadget_gas(fn)
        info = getinfo_gadget(10, dir, verbose=false)
        # base CGS units are read from the Header (no longer the identity default)
        @test info.unit_l ≈ 3.085678e21 && info.unit_v ≈ 1.0e5
        @test info.unit_d ≈ 1.989e43 / 3.085678e21^3 && info.scale.g_cm3 != 1.0
        # getinfo advertises the gas fields present (+ derived :volume, :T), and only those
        @test all(s -> s in info.particles_variable_list, (:rho, :u, :ne, :volume, :T))
        @test !(:metallicity in info.particles_variable_list) && !(:sfr in info.particles_variable_list)

        gas = getparticles_gadget(info; families=[0], verbose=false)
        cn = Mera.IndexedTables.colnames(gas.data)
        @test all(c -> c in cn, (:rho, :u, :ne, :volume))
        @test getvar(gas, :rho) == [0.5, 1.0, 2.0]
        @test getvar(gas, :volume) == [2.0, 2.0, 2.0]                  # m/ρ
        # T = (γ-1)·u·T_mu·μ, μ = 4/(1+3·X_H+4·X_H·ne), compare to the closed form
        γ = 5/3; XH = 0.76; ne = 1.0; μ = 4 / (1 + 3XH + 4XH*ne)
        # :T follows the standard convention: bare getvar is CODE units, the unit argument scales.
        @test getvar(gas, :T, :K) ≈ (γ-1) .* [100.0, 200.0, 400.0] .* info.scale.T_mu .* μ
        @test getvar(gas, :T) ≈ getvar(gas, :T, :K) ./ info.scale.K
        @test all(getvar(gas, :T) .> 0)

        # loading only DM ⇒ no gas columns at all
        dm = getparticles_gadget(info; families=[1], verbose=false)
        @test !(:rho in Mera.IndexedTables.colnames(dm.data))
        # mixed gas+DM load ⇒ gas columns are NaN on the DM rows, real on the gas rows
        both = getparticles_gadget(info; families=[0, 1], verbose=false)
        rho = Mera.select(both.data, :rho); fam = Mera.select(both.data, :family)   # raw column (getvar maps NaN→0)
        @test all(.!isnan.(rho[fam .== 0])) && all(isnan.(rho[fam .== 1]))
    end

    # In a Mera file `vars` chooses among all columns, also the base columns that the reader always loads.
    @testset "a Mera file of the gas, read in part" begin
        fn = joinpath(dir, "snap_010.hdf5"); _write_gadget_gas(fn)
        gas = getparticles_gadget(getinfo_gadget(10, dir, verbose=false); families=[0], verbose=false)
        out = mktempdir(); savedata(gas, out, :write; verbose=false)
        part = loaddata(10, out, :particles; vars=[:mass, :volume], verbose=false)
        @test part.selected_partvars == [:x, :y, :z, :mass, :id, :family, :volume]
        @test all(name -> Mera.select(part.data, name) == Mera.select(gas.data, name), part.selected_partvars)
    end

    # `vars=` narrows which STORED gas columns are read. Reading every field of a large snapshot is
    # the dominant memory cost (17.8 M CAMELS cells x 21 columns = 2.8 GB vs 1.2 GB for the 9 base
    # columns), and it is what illustris_python's `fields=` argument exists for.
    @testset "vars= selects which gas columns are read" begin
        fn = joinpath(dir, "snap_010.hdf5"); _write_gadget_gas(fn)
        info = getinfo_gadget(10, dir, verbose=false)
        base = (:x, :y, :z, :vx, :vy, :vz, :mass, :id, :family)

        allv = getparticles_gadget(info; families=[0], verbose=false)
        @test all(c -> c in allv.selected_partvars, (:rho, :u, :ne, :volume))

        # base columns always load; no gas column does
        none = getparticles_gadget(info; families=[0], vars=Symbol[], verbose=false)
        @test Tuple(none.selected_partvars) == base
        @test length(none.data) == length(allv.data)              # same rows, fewer columns

        one = getparticles_gadget(info; families=[0], vars=[:rho], verbose=false)
        @test Tuple(one.selected_partvars) == (base..., :rho, :volume)   # :volume derives from :rho
        @test getvar(one, :rho) == getvar(allv, :rho)                    # identical values

        # :volume is derived, so asking for it must pull :rho in
        vol = getparticles_gadget(info; families=[0], vars=[:volume], verbose=false)
        @test :rho in vol.selected_partvars && getvar(vol, :volume) == getvar(allv, :volume)

        # the GENERIC router must forward vars too: `vars` is a named parameter of the RAMSES
        # getparticles, so it never reaches kwargs... and was silently dropped when delegating:
        # getparticles(info; vars=[...]) handed back every column while the frontend honoured it.
        gen = getparticles(info; families=[0], vars=[:rho], verbose=false)
        @test Tuple(gen.selected_partvars) == Tuple(one.selected_partvars)
        @test Tuple(getparticles(info; families=[0], verbose=false).selected_partvars) ==
              Tuple(allv.selected_partvars)

        # a typo names the valid options instead of failing obscurely later
        @test_throws ArgumentError getparticles_gadget(info; families=[0], vars=[:nope], verbose=false)

        # a known column this snapshot does not store is named, not dropped in silence
        @test_logs (:warn, r":coolrate requested, but snapshot") match_mode=:any getparticles_gadget(
            info; families=[0], vars=[:rho, :coolrate], verbose=false)

        # the generic router hands on what the frontend declares and refuses what it cannot do
        @test length(getparticles(info; families=[0], show_progress=false, verbose=false).data) ==
              length(allv.data)
        @test_throws ArgumentError getparticles(info; families=[0], stars=false, verbose=false)

        # derived thermodynamics say WHICH column is missing rather than throwing a table FieldError
        for q in (:T, :p, :cs)
            @test_throws ArgumentError getvar(one, q)
        end
        withu = getparticles_gadget(info; families=[0], vars=[:rho, :u, :ne], verbose=false)
        @test getvar(withu, :T, :K) == getvar(allv, :T, :K)
    end

    @testset "comoving→physical a/h conversion (cosmological run)" begin
        # cosmological gas snapshot: ΩΛ>0, Time = scale factor a, h<1
        fn = joinpath(dir, "snap_005.hdf5")
        h5open(fn, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 1000.0; hg["NumPart_Total"] = UInt32[2, 0, 0, 0, 0, 0]; hg["MassTable"] = zeros(6)
            hg["Time"] = 0.5; hg["HubbleParam"] = 0.7; hg["Omega0"] = 0.3; hg["OmegaLambda"] = 0.7
            hg["UnitLength_in_cm"] = 3.0e21; hg["UnitMass_in_g"] = 2.0e43; hg["UnitVelocity_in_cm_per_s"] = 1.0e5
            g0 = create_group(f, "PartType0")
            g0["Coordinates"]    = Float64[100 200; 100 200; 100 200]
            g0["Velocities"]     = Float32[10 20; 0 0; 0 0]
            g0["Masses"]         = Float32[1.0, 1.0]
            g0["Density"]        = Float32[1.0, 1.0]
            g0["InternalEnergy"] = Float32[100.0, 100.0]
            g0["ParticleIDs"]    = UInt32[1, 2]
        end
        info = getinfo_gadget(5, dir, verbose=false)
        a = 0.5; h = 0.7
        @test info.aexp == a && Mera.iscosmological(info)            # cosmo flag from ΩΛ, a from Time
        @test info.unit_l ≈ 3.0e21 * a / h                           # length  ∝ a/h
        @test info.unit_d ≈ (2.0e43 / 3.0e21^3) * h^2 / a^3          # density ∝ h²/a³
        @test info.unit_m ≈ info.unit_d * info.unit_l^3              # mass = ρ·l³  (∝ 1/h)
        gas = getparticles_gadget(info; families=[0], verbose=false)
        @test getvar(gas, :vx) ≈ [10.0, 20.0] .* sqrt(a)            # velocity √a applied at read
        @test getvar(gas, :T)[1] ≈ getvar(gas, :T)[2] > 0           # T is a/h-free (same u ⇒ same T)

        # a non-cosmological twin (ΩΛ=0) gets a=1 and no √a / a-factor
        fn2 = joinpath(dir, "snap_006.hdf5")
        h5open(fn2, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 1000.0; hg["NumPart_Total"] = UInt32[2, 0, 0, 0, 0, 0]; hg["MassTable"] = zeros(6)
            hg["Time"] = 0.5; hg["HubbleParam"] = 0.7; hg["Omega0"] = 0.0; hg["OmegaLambda"] = 0.0
            hg["UnitLength_in_cm"] = 3.0e21; hg["UnitMass_in_g"] = 2.0e43; hg["UnitVelocity_in_cm_per_s"] = 1.0e5
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = Float64[100 200; 100 200; 100 200]; g0["Velocities"] = Float32[10 20; 0 0; 0 0]
            g0["Masses"] = Float32[1.0, 1.0]; g0["Density"] = Float32[1.0, 1.0]
            g0["InternalEnergy"] = Float32[100.0, 100.0]; g0["ParticleIDs"] = UInt32[1, 2]
        end
        info2 = getinfo_gadget(6, dir, verbose=false)
        @test info2.aexp == 1.0 && !Mera.iscosmological(info2)       # ΩΛ=0 ⇒ non-cosmological, a=1
        @test getvar(getparticles_gadget(info2; families=[0], verbose=false), :vx) == [10.0, 20.0]  # no √a
    end

    # The real AREPO fixtures are all at z = 0, where a = 1 and every a-power is invisible. This
    # writes a z = 3 MHD snapshot and checks B and Potential against the IllustrisTNG data
    # specification, computed here from the raw header numbers, not from Mera's scale factors:
    #   B [G]      = B_code · h/a² · √(UnitMass/UnitLength) / (UnitLength/UnitVelocity)
    #   φ [(km/s)²] = Potential / a      (on every particle type)
    @testset "cosmological MHD and Potential at a ≠ 1 (z = 3)" begin
        mktempdir() do d
            a, h = 0.25, 0.7
            UL, UM, UV = 3.085678e21, 1.989e43, 1.0e5
            Bc  = Float32[2.0 0.5; 0.0 -1.0; 1.0 3.0]                  # (3, 2): gas cells
            rho = Float32[4.0, 0.25]
            h5open(joinpath(d, "snap_007.hdf5"), "w") do f
                hg = attributes(create_group(f, "Header"))
                hg["BoxSize"] = 1000.0; hg["NumPart_Total"] = UInt32[2, 0, 0, 0, 2, 0]; hg["MassTable"] = zeros(6)
                hg["Time"] = a; hg["Redshift"] = 1 / a - 1; hg["HubbleParam"] = h
                hg["Omega0"] = 0.3; hg["OmegaLambda"] = 0.7
                hg["UnitLength_in_cm"] = UL; hg["UnitMass_in_g"] = UM; hg["UnitVelocity_in_cm_per_s"] = UV
                create_group(f, "Config")                                 # mark it AREPO
                g0 = create_group(f, "PartType0")
                g0["Coordinates"] = Float64[100 200; 100 200; 100 200]; g0["Velocities"] = zeros(Float32, 3, 2)
                g0["Masses"] = Float32[1.0, 1.0]; g0["Density"] = rho; g0["InternalEnergy"] = Float32[100.0, 100.0]
                g0["ParticleIDs"] = UInt32[1, 2]; g0["MagneticField"] = Bc; g0["Potential"] = Float32[-8.0, -4.0]
                g4 = create_group(f, "PartType4")
                g4["Coordinates"] = Float64[300 400; 300 400; 300 400]; g4["Velocities"] = zeros(Float32, 3, 2)
                g4["Masses"] = Float32[1.0, 1.0]; g4["ParticleIDs"] = UInt32[3, 4]; g4["Potential"] = Float32[-6.0, -2.0]
            end
            info = getinfo(7, d, verbose=false)
            @test info.aexp == a && Mera.iscosmological(info)

            gas = getparticles(info; families=[0], verbose=false)
            Bunit = h / a^2 * sqrt(UM / UL) / (UL / UV)                    # TNG spec, Gauss per code unit
            for (k, c) in enumerate((:bx, :by, :bz))
                @test getvar(gas, c, :Gauss) ≈ Float64.(Bc[k, :]) .* Bunit rtol=1e-6
            end
            Bphys = vec(sqrt.(sum(Float64.(Bc).^2; dims=1))) .* Bunit
            @test getvar(gas, :bmag, :Gauss) ≈ Bphys rtol=1e-6
            @test getvar(gas, :pmag, :Ba) ≈ Bphys.^2 ./ 8π rtol=1e-6          # B²/8π, Gaussian units
            rhophys = Float64.(rho) .* UM / UL^3 * h^2 / a^3
            @test getvar(gas, :rho, :g_cm3) ≈ rhophys rtol=1e-6
            @test getvar(gas, :v_alfven, :km_s) ≈ Bphys ./ sqrt.(4π .* rhophys) ./ 1e5 rtol=1e-6

            # the potential is divided by a on gas AND on stars (an all-family field)
            @test getvar(gas, :gpot) ≈ [-8.0, -4.0] ./ a
            st = getparticles(info; families=[4], verbose=false)
            @test getvar(st, :gpot) ≈ [-6.0, -2.0] ./ a
        end
    end

    @testset "volume-weighted particle projection Σ(qV)/ΣV (gas)" begin
        # two gas cells at the same position ⇒ one filled pixel = the weighted mean of their T
        fn = joinpath(dir, "snap_007.hdf5")
        h5open(fn, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 100.0; hg["NumPart_Total"] = UInt32[2, 0, 0, 0, 0, 0]; hg["MassTable"] = zeros(6); hg["Time"] = 1.0
            hg["UnitLength_in_cm"] = 3.0e21; hg["UnitMass_in_g"] = 2.0e43; hg["UnitVelocity_in_cm_per_s"] = 1.0e5
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = Float64[50 50; 50 50; 50 50]; g0["Velocities"] = Float32[0 0; 0 0; 0 0]
            g0["Masses"] = Float32[1.0, 1.0]; g0["Density"] = Float32[1.0, 0.5]      # ⇒ V = 1, 2
            g0["InternalEnergy"] = Float32[100.0, 400.0]; g0["ParticleIDs"] = UInt32[1, 2]
        end
        info = getinfo_gadget(7, dir, verbose=false)
        gas = getparticles_gadget(info; families=[0], verbose=false)
        T = getvar(gas, :T); V = getvar(gas, :volume); m = getvar(gas, :mass)
        pv = projection(gas, :T, weighting=:volume, res=8, verbose=false, show_progress=false)
        pm = projection(gas, :T, weighting=:mass,   res=8, verbose=false, show_progress=false)
        @test maximum(filter(isfinite, pv.maps[:T])) ≈ sum(T .* V) / sum(V)     # Σ(T·V)/ΣV (the fix)
        @test maximum(filter(isfinite, pm.maps[:T])) ≈ sum(T .* m) / sum(m)     # Σ(T·m)/Σm
        @test !(sum(T .* V) / sum(V) ≈ sum(T .* m) / sum(m))                    # the two genuinely differ
    end

    @testset "Voronoi (nearest-generator) projection: sharp + conserving" begin
        # (a) conservation: a regular grid of cells ⇒ Voronoi cells == grid cells, so V_stored is the
        #     true Voronoi volume and the nearest-cell column integral recovers the total mass.
        N = 6; box = 10.0; vg = (box / N)^3; xs = Float64[(i + 0.5) * box / N for i in 0:N-1]
        coords = Matrix{Float64}(undef, 3, N^3); c = 0
        for i in xs, j in xs, k in xs; c += 1; coords[:, c] = [i, j, k]; end
        fn = joinpath(dir, "snap_011.hdf5")
        h5open(fn, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = box; hg["NumPart_Total"] = UInt32[N^3, 0, 0, 0, 0, 0]; hg["MassTable"] = zeros(6); hg["Time"] = 1.0
            hg["UnitLength_in_cm"] = 3.0e21; hg["UnitMass_in_g"] = 2.0e43; hg["UnitVelocity_in_cm_per_s"] = 1.0e5
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = coords; g0["Velocities"] = zeros(Float32, 3, N^3)
            g0["Masses"] = fill(Float32(vg), N^3); g0["Density"] = fill(1.0f0, N^3); g0["InternalEnergy"] = fill(100.0f0, N^3)
            g0["ParticleIDs"] = UInt32.(1:N^3)
        end
        gas = getparticles_gadget(getinfo_gadget(11, dir, verbose=false); families=[0], verbose=false)
        sd = projection(gas, :sd, res=24, weighting=:voronoi, verbose=false, show_progress=false)
        frac = sum(sd.maps[:sd]) * (gas.boxlen / 24)^2 / msum(gas)
        # This grid FILLS the box, so every pixel has a rightful owner: holes are a bug, not noise.
        # They appeared when the reach was capped at the equal-volume sphere radius 0.620·V^(1/3),
        # which discards each cell's corners (a cube reaches 0.866·V^(1/3)). The band below used to
        # be 0.6–1.1, wide enough to pass with 3.3 % of the map missing.
        @test count(iszero, sd.maps[:sd]) == 0
        @test 0.95 < frac < 1.05

        # (b) sharpness: two cells filling half the box each ⇒ piecewise-constant T (exactly the two
        #     cell values, no smoothing). V = half-box so r_eff covers the cell.
        fn2 = joinpath(dir, "snap_012.hdf5")
        h5open(fn2, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 10.0; hg["NumPart_Total"] = UInt32[2, 0, 0, 0, 0, 0]; hg["MassTable"] = zeros(6); hg["Time"] = 1.0
            hg["UnitLength_in_cm"] = 3.0e21; hg["UnitMass_in_g"] = 2.0e43; hg["UnitVelocity_in_cm_per_s"] = 1.0e5
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = Float64[2.5 7.5; 5 5; 5 5]; g0["Velocities"] = zeros(Float32, 3, 2)
            g0["Masses"] = Float32[500, 500]; g0["Density"] = Float32[1, 1]; g0["InternalEnergy"] = Float32[100, 400]
            g0["ParticleIDs"] = UInt32[1, 2]
        end
        g2 = getparticles_gadget(getinfo_gadget(12, dir, verbose=false); families=[0], verbose=false)
        Tmap = projection(g2, :T, res=16, weighting=:voronoi, verbose=false, show_progress=false).maps[:T]
        Tcell = getvar(g2, :T)
        @test Set(round.(filter(isfinite, Tmap), digits=1)) == Set(round.(Tcell, digits=1))   # only the cell values
        @test Tmap[4, 8] ≈ Tcell[1] && Tmap[12, 8] ≈ Tcell[2]                                  # sharp split at x=5

        # axis-aligned works, and :mass/:volume remain allowed off-axis
        @test size(projection(g2, :sd; weighting=:sph, direction=:z, res=8,
                              verbose=false, show_progress=false).maps[:sd]) == (8, 8)
        for w in (:mass, :volume)
            # off-axis auto-fits the frame to the ROTATED bounding box, so the map is not res×res
            m = projection(g2, :sd; weighting=w, inclination=60, axis=:z, res=8,
                           verbose=false, show_progress=false)
            @test all(size(m.maps[:sd]) .>= 1) && any(>(0), m.maps[:sd])
        end

        # OFF-AXIS footprint kernels. Both are rotation-invariant (the M4 kernel is spherically
        # symmetric and a nearest-neighbour query is unchanged by rotation), so the same samplers
        # run on camera-frame coordinates. They used to be refused here.
        for w in (:sph, :voronoi)
            m = projection(g2, :sd; weighting=w, inclination=60, axis=:z, res=16,
                           verbose=false, show_progress=false)
            @test all(size(m.maps[:sd]) .>= 1)
            @test any(>(0), m.maps[:sd])                      # actually deposited something
            # and it must NOT be the plain mass deposit it silently fell back to before
            mm = projection(g2, :sd; weighting=:mass, inclination=60, axis=:z, res=16,
                            verbose=false, show_progress=false)
            @test size(m.maps[:sd]) == size(mm.maps[:sd])
        end

        # guards: needs a :rho column; axis-aligned only
        st = getparticles_gadget(getinfo_gadget(0, dir, verbose=false); families=[4], verbose=false)
        withenv("MERA_PROJECTION_STRICT" => "true") do
            @test_throws ArgumentError projection(st, :vx, res=8, weighting=:voronoi, verbose=false, show_progress=false)
        end
    end

    @testset "PartType 2 and 3: stars in an isolated galaxy, dark matter in a cosmological run" begin
        mk(fn, cosmo) = h5open(joinpath(dir, fn), "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 100.0; hg["NumPart_Total"] = UInt32[0, 2, 3, 1, 4, 0]; hg["MassTable"] = zeros(6)
            hg["Time"] = cosmo ? 0.5 : 1.0
            hg["HubbleParam"] = 0.7; hg["Omega0"] = cosmo ? 0.3 : 0.0; hg["OmegaLambda"] = cosmo ? 0.7 : 0.0
            for (t, n) in ((1, 2), (2, 3), (3, 1), (4, 4))
                g = create_group(f, "PartType$t")
                g["Coordinates"] = fill(50.0, 3, n); g["Velocities"] = zeros(Float32, 3, n)
                g["Masses"] = fill(Float32(t), n); g["ParticleIDs"] = UInt32.(1:n)
            end
        end
        mk("snap_041.hdf5", false); mk("snap_042.hdf5", true)
        iso = getinfo_gadget(41, dir, verbose=false); cos = getinfo_gadget(42, dir, verbose=false)
        @test Mera._family_codes(iso) == (stars=[2, 3, 4], dm=[1])           # disk, bulge, new stars
        @test (iso.part_info.Nstars, iso.part_info.Ndm) == (3 + 1 + 4, 2)
        @test Mera._family_codes(cos).stars == [4]
        @test issubset(1:3, Mera._family_codes(cos).dm)                      # low-resolution dark matter
        @test (cos.part_info.Nstars, cos.part_info.Ndm, cos.part_info.Nsinks) == (4, 2 + 3 + 1, 0)
        @test iso.part_info.eta_sn == 0.0                                    # no leftover memory
    end

    @testset "input files: parameters beside the snapshot, build options in the run folder" begin
        run = mktempdir(); out = joinpath(run, "output"); mkpath(out)
        _write_gadget_gas(joinpath(out, "snap_000.hdf5"))
        write(joinpath(out, "parameters-usedvalues"), "BoxSize 100\n")
        write(joinpath(run, "param.txt"), "BoxSize 100\n"); write(joinpath(run, "Config.sh"), "PERIODIC\n")
        files = Mera._sidecar_input_files(getinfo(0, out, verbose=false))
        @test collect(keys(files)) == ["parameters-usedvalues", "param.txt", "Config.sh"]
        @test files["Config.sh"]["sha256"] == bytes2hex(open(Mera.SHA.sha256, joinpath(run, "Config.sh")))
    end

    @testset "physics: the Header flags, AREPO's Config and Parameters" begin
        d = mktempdir(); fn = joinpath(d, "snap_000.hdf5"); _write_gadget_gas(fn)
        s = simulationrecord(getinfo(0, d, verbose=false))["physics"]["summary"]
        @test s["hydro"]["method"] == "SPH" && s["gravity"] === true && s["particles"] === true
        @test s["mhd"] === nothing && s["cooling"] === nothing                  # nothing says
        h5open(fn, "r+") do f
            c = create_group(f, "Config")
            attributes(c)["MHD"] = 1; attributes(c)["SELFGRAVITY"] = 1; attributes(c)["PMGRID"] = 256
            p = create_group(f, "Parameters")
            attributes(p)["CoolingOn"] = 1; attributes(p)["StarformationOn"] = 0
            attributes(f["Header"])["Flag_Sfr"] = 1
        end
        info = getinfo(0, d, verbose=false)
        @test info.simcode == "AREPO"
        p = simulationrecord(info)["physics"]; s = p["summary"]
        @test s["hydro"]["method"] == "moving mesh" && s["mhd"] === true && s["gravity"]["pm_grid"] == 256
        @test s["cooling"] === true && s["star_formation"] === false          # Parameters win over Flag_Sfr
        @test s["sinks"] === false && s["radiative_transfer"] === false
        @test p["config"]["PMGRID"] == 256 && p["header_flags"]["Flag_Sfr"] == 1
        # without a Parameters group, parameters-usedvalues next to the snapshot stands in
        d2 = mktempdir(); _write_gadget_gas(joinpath(d2, "snap_000.hdf5"))
        write(joinpath(d2, "parameters-usedvalues"), "CoolingOn        1\n% a comment\nStarformationOn  0\n")
        s2 = simulationrecord(getinfo(0, d2, verbose=false))["physics"]["summary"]
        @test s2["cooling"] === true && s2["star_formation"] === false
    end

    @testset "GADGET-4: the SPH kernel from Config reaches projection(sph_kernel=:auto)" begin
        d = mktempdir(); fn = joinpath(d, "snap_000.hdf5"); _write_gadget_gas(fn)
        @test Mera._run_sph_kernel(getinfo(0, d, verbose=false)) === :cubic     # nothing recorded
        h5open(fn, "r+") do f
            c = create_group(f, "Config")
            attributes(c)["NSOFTCLASSES"] = 1                 # a GADGET-4 build, not AREPO
            attributes(c)["WENDLAND_C4_KERNEL"] = 1
        end
        info = getinfo(0, d, verbose=false)
        @test info.simcode == "GADGET"
        @test simulationrecord(info)["physics"]["summary"]["hydro"]["kernel"] == "wendland4"
        @test Mera._run_sph_kernel(info) === :wendland4
        gas = getparticles(info; verbose=false, show_progress=false)
        sd(; kw...) = projection(gas, :sd; weighting=:sph, res=32, verbose=false,
                                 show_progress=false, kw...).maps[:sd]
        @test sd() == sd(sph_kernel=:wendland4)
    end

    # The gas of a GADGET file is PartType0, not a hydro file. quicklook used to skip it and
    # report half the box as the finest cell.
    @testset "quicklook: the gas among the particles, no grid" begin
        d = mktempdir(); _write_gadget_gas(joinpath(d, "snap_000.hdf5"))
        local q
        out = capture_stdout() do
            q = quicklook(0; path=d, res=16, directions=[:z])
        end
        s = q.summary
        @test s.ngas_particles == 3 && s.npart == 5 && s.ndm == 2
        @test s.gas_mass_Msol ≈ 7.0 * getinfo(0, d, verbose=false).scale.Msol rtol=1e-5
        @test haskey(q.maps, :z) && sum(q.maps.z.maps[:sd]) > 0
        @test s.finest_cell_pc === nothing && !s.has_grid
        @test occursin("gas 3 · stars 0 · DM 2", out)
        @test !occursin("levels", out) && !occursin("ncpu", out)
        # a hydro-less read without gas wanted stays without gas
        @test quicklook(0; path=d, datatypes=[:dm], verbose=false).summary.gas_mass_Msol === nothing
    end

    @testset "outputs of a run: HDF5 snapshots, snapdir_NNN/ and their sizes" begin
        run = mktempdir()
        _write_gadget_gas(joinpath(run, "snap_000.hdf5")); _write_gadget_gas(joinpath(run, "snap_002.hdf5"))
        mkpath(joinpath(run, "snapdir_005")); _write_gadget_gas(joinpath(run, "snapdir_005", "snap_005.0.hdf5"))
        mkpath(joinpath(run, "groups_002")); touch(joinpath(run, "groups_002", "fof_subhalo_tab_002.0.hdf5"))
        @test Mera._gadget_output_numbers(run) == [0, 2, 5]
        @test Mera._run_outputs(run) == [0, 2, 5]
        r = simulationrecord(run; outputs=[0, 2], verbose=false)["run"]
        @test [o["bytes"] for o in r["output_list"]] == filesize.(joinpath.(run, ["snap_000.hdf5", "snap_002.hdf5"]))
    end

    @testset "SPH-kernel projection (weighting=:sph): conserving + smoothing" begin
        # three gas cells near the box centre (far from edges ⇒ no boundary leakage ⇒ exact conservation)
        fn = joinpath(dir, "snap_008.hdf5")
        h5open(fn, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 100.0; hg["NumPart_Total"] = UInt32[3, 0, 0, 0, 0, 0]; hg["MassTable"] = zeros(6); hg["Time"] = 1.0
            hg["UnitLength_in_cm"] = 3.0e21; hg["UnitMass_in_g"] = 2.0e43; hg["UnitVelocity_in_cm_per_s"] = 1.0e5
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = Float64[48 50 52; 50 50 50; 50 50 50]; g0["Velocities"] = Float32[0 0 0; 0 0 0; 0 0 0]
            g0["Masses"] = Float32[1.0, 2.0, 3.0]; g0["Density"] = Float32[1.0, 1.0, 1.0]
            g0["InternalEnergy"] = Float32[100.0, 200.0, 300.0]; g0["ParticleIDs"] = UInt32[1, 2, 3]
        end
        info = getinfo_gadget(8, dir, verbose=false); gas = getparticles_gadget(info; families=[0], verbose=false)
        pixarea = (info.boxlen / 64)^2
        sph = projection(gas, :sd, res=64, weighting=:sph,  verbose=false, show_progress=false)
        pt  = projection(gas, :sd, res=64, weighting=:mass, verbose=false, show_progress=false)
        @test sum(sph.maps[:sd]) * pixarea ≈ msum(gas)                          # mass-conserving (machine precision)
        @test count(>(0), sph.maps[:sd]) > count(>(0), pt.maps[:sd])           # SPH spreads over the cell footprint
        Tm = projection(gas, :T, res=64, weighting=:sph, verbose=false, show_progress=false)
        tf = filter(isfinite, Tm.maps[:T])
        @test !isempty(tf) && minimum(tf) > 0                                  # intensive SPH map is finite & positive

        # particles without a :volume (stars) take their smoothing length from the nearest neighbours
        st = getparticles_gadget(getinfo_gadget(0, dir, verbose=false); families=[4], verbose=false)  # stars, no :volume
        sm = projection(st, :sd, res=8, weighting=:sph, verbose=false, show_progress=false)
        @test all(isfinite, sm.maps[:sd])
        Ms = sum(sm.maps[:sd]) * (st.info.boxlen / 8)^2             # kernels near the box edge lose a part
        @test 0 < Ms <= msum(st) * (1 + 1e-9)
    end

    @testset "multi-file snapshots (chunked, TNG layout)" begin
        # one snapshot split over 3 chunks; chunk 0 is deliberately gas-free so the
        # gas-field discovery has to scan past it. Totals: 3 gas + 2 DM + 1 star.
        function _write_chunk(fn; nfsp=3, total=UInt32[3, 2, 0, 0, 1, 0],
                              gas=nothing, dm=nothing, star=nothing)
            h5open(fn, "w") do f
                hg = attributes(create_group(f, "Header"))
                hg["BoxSize"] = 100.0; hg["Time"] = 1.0
                hg["NumPart_Total"] = total; hg["NumFilesPerSnapshot"] = Int32(nfsp)
                hg["MassTable"] = [0.0, 2.0, 0.0, 0.0, 0.0, 0.0]      # DM mass from table
                if gas !== nothing
                    g0 = create_group(f, "PartType0")
                    g0["Coordinates"] = gas; n = size(gas, 2)
                    g0["Velocities"] = zeros(Float32, 3, n)
                    g0["Masses"] = Float32.(fill(1.0, n)); g0["Density"] = Float32.(fill(0.5, n))
                    g0["InternalEnergy"] = Float32.(fill(100.0, n)); g0["ParticleIDs"] = UInt32.(1:n)
                end
                if dm !== nothing
                    g1 = create_group(f, "PartType1")
                    g1["Coordinates"] = dm; n = size(dm, 2)
                    g1["Velocities"] = zeros(Float32, 3, n); g1["ParticleIDs"] = UInt32.(100 .+ (1:n))
                end
                if star !== nothing
                    g4 = create_group(f, "PartType4")
                    g4["Coordinates"] = star; n = size(star, 2)
                    g4["Velocities"] = zeros(Float32, 3, n)
                    g4["Masses"] = Float32.(fill(0.5, n)); g4["ParticleIDs"] = UInt32.(200 .+ (1:n))
                end
            end
        end
        dir2 = mktempdir()
        _write_chunk(joinpath(dir2, "snap_005.0.hdf5"); dm=Float64[10 90; 50 50; 50 50])
        _write_chunk(joinpath(dir2, "snap_005.1.hdf5"); gas=Float64[20 30; 50 50; 50 50])
        _write_chunk(joinpath(dir2, "snap_005.2.hdf5"); gas=Float64[80; 50; 50][:, :],
                     star=Float64[85; 50; 50][:, :])

        @test length(Mera._gadget_files(5, dir2)) == 3
        info = getinfo_gadget(5, dir2, verbose=false)
        part = getparticles_gadget(info, verbose=false)
        @test length(part.data) == 6                                   # all chunks read
        fam = Mera.select(part.data, :family)
        @test count(==(0), fam) == 3 && count(==(1), fam) == 2 && count(==(4), fam) == 1
        @test msum(part) ≈ 3 * 1.0 + 2 * 2.0 + 0.5                       # gas + DM(table) + star
        # gas columns discovered from chunk 1 (chunk 0 has no PartType0), NaN-aligned elsewhere
        # (raw column contract; getvar additionally maps the non-gas NaN rows to 0.0)
        rho = Mera.select(part.data, :rho)
        @test count(isfinite, rho) == 3 && all(isnan.(rho[fam .!= 0]))
        @test all(rho[fam .== 0] .== 0.5)
        # spatial window applies across chunks: x/boxlen ≤ 0.35 keeps DM@10, gas@20, gas@30
        sub = getparticles_gadget(info; xrange=[0.0, 0.35], center=[0., 0., 0.],
                                  range_unit=:standard, verbose=false)
        @test sort(getvar(sub, :x)) == [10.0, 20.0, 30.0]
        # a direct chunk path gathers its siblings
        info1 = getinfo_gadget(5, joinpath(dir2, "snap_005.1.hdf5"), verbose=false)
        @test length(getparticles_gadget(info1, verbose=false).data) == 6
        # header/found chunk-count mismatch warns (header claims 4, only 3 on disk)
        dir3 = mktempdir()
        for k in 0:2
            _write_chunk(joinpath(dir3, "snap_005.$k.hdf5"); nfsp=4,
                         dm=Float64[10; 50; 50][:, :])
        end
        @test_logs (:warn, r"expects 4 snapshot chunks but 3") match_mode=:any getinfo_gadget(5, dir3, verbose=false)
    end

    @testset "snapdir_NNN/ chunk directory (TNG layout)" begin
        dir2 = mktempdir()
        sd = joinpath(dir2, "snapdir_007"); mkpath(sd)
        for (k, xpos) in ((0, 10.0), (1, 90.0))
            h5open(joinpath(sd, "snap_007.$k.hdf5"), "w") do f
                hg = attributes(create_group(f, "Header"))
                hg["BoxSize"] = 100.0; hg["Time"] = 1.0
                hg["NumPart_Total"] = UInt32[0, 2, 0, 0, 0, 0]; hg["NumFilesPerSnapshot"] = Int32(2)
                hg["MassTable"] = [0.0, 1.0, 0.0, 0.0, 0.0, 0.0]
                g1 = create_group(f, "PartType1")
                g1["Coordinates"] = Float64[xpos; 50.0; 50.0][:, :]
                g1["Velocities"] = zeros(Float32, 3, 1); g1["ParticleIDs"] = UInt32[k + 1]
            end
        end
        info = getinfo_gadget(7, dir2, verbose=false)                  # resolves snapdir_007/
        @test sort(getvar(getparticles_gadget(info, verbose=false), :x)) == [10.0, 90.0]
        # the .hdf5 sit one level down, so a scan of `dir2` itself sees only a directory;
        # detection has to look inside snapdir_NNN/ or it falls through to :ramses and the
        # bare `getinfo` hunts for a non-existent output_00007/info_00007.txt
        @test Mera.detect_simcode(dir2) == :gadget
        @test getinfo(7, dir2, verbose=false).simcode == "GADGET"      # no code=:gadget needed
    end

    # The AGORA CosmoRun layouts (arXiv:2408.00432): AREPO with its SUBFIND catalogue beside the
    # snapshot, GADGET-3 with its chunks in `snapshot_NNN/` and its units in a `Units` group.
    @testset "AGORA layouts: catalogue beside the snapshot, snapshot_NNN/, Units group" begin
        # a catalogue sorts before snap_NNN.hdf5 and must not be taken for the snapshot
        d1 = mktempdir()
        snap = joinpath(d1, "snap_005.hdf5"); _write_gadget(snap)
        h5open(joinpath(d1, "fof_subhalo_tab_005.hdf5"), "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 100.0; hg["Time"] = 1.0; hg["Ngroups_Total"] = Int32(0)
        end
        @test Mera._gadget_files(5, d1) == [snap]
        @test Mera.detect_simcode(d1) == :gadget                      # not :chombo
        @test getinfo_gadget(5, d1, verbose=false).part_info.Npart == 5
        @test Mera._groupcat_files(5, d1) == [joinpath(d1, "fof_subhalo_tab_005.hdf5")]
        # joinpath(..., "") ends with the separator of the system, a backslash on Windows
        beside = joinpath(d1, "snapdir_005"); mkpath(beside)
        for path in (joinpath(d1, ""), d1 * "/")
            @test Mera._groupcat_files(5, path) == [joinpath(d1, "fof_subhalo_tab_005.hdf5")]
        end
        around = joinpath(d1, "groups_005"); mkpath(around)
        cp(joinpath(d1, "fof_subhalo_tab_005.hdf5"), joinpath(around, "fof_subhalo_tab_005.0.hdf5"))
        for path in (beside, joinpath(beside, ""), beside * "/")
            @test Mera._groupcat_files(5, path) == [joinpath(around, "fof_subhalo_tab_005.0.hdf5")]
        end
        rm(around; recursive=true); rm(beside)

        # chunks in snapshot_NNN/, units only in a `Units` group (Mpc/h, not GADGET's kpc/h)
        d2 = mktempdir(); sd = joinpath(d2, "snapshot_009"); mkpath(sd)
        for (k, xpos) in ((0, 10.0), (1, 50.0))
            h5open(joinpath(sd, "snapshot_009.$k.hdf5"), "w") do f
                hg = attributes(create_group(f, "Header"))
                hg["BoxSize"] = 60.0; hg["Time"] = 1.0; hg["HubbleParam"] = 0.7
                hg["NumPart_Total"] = UInt32[0, 2, 0, 0, 0, 0]; hg["NumFilesPerSnapshot"] = Int32(2)
                hg["MassTable"] = [0.0, 1.0, 0.0, 0.0, 0.0, 0.0]
                u = attributes(create_group(f, "Units"))
                u["UnitLength_in_cm"] = 3.085678e24; u["UnitMass_in_g"] = 1.989e43
                u["UnitVelocity_in_cm_per_s"] = 1.0e5
                g1 = create_group(f, "PartType1")
                g1["Coordinates"] = Float64[xpos; 30.0; 30.0][:, :]
                g1["Velocities"] = zeros(Float32, 3, 1); g1["ParticleIDs"] = UInt32[k + 1]
            end
        end
        @test length(Mera._gadget_files(9, d2)) == 2
        @test Mera._gadget_output_numbers(d2) == [9]
        @test Mera.detect_simcode(d2) == :gadget
        info = getinfo_gadget(9, d2, verbose=false)
        @test info.unit_l ≈ 3.085678e24 / 0.7                         # Mpc/h, from `Units`
        @test sort(getvar(getparticles_gadget(info, verbose=false), :x, :Mpc)) ≈ [10.0, 50.0] ./ 0.7 rtol=1e-5

        # no units in the snapshot (a binary one never has them): the run's parameters-usedvalues
        # beside it gives them, comments and all; units in the file still win
        d3 = mktempdir()
        _write_gadget(joinpath(d3, "snap_004.hdf5"))
        write(joinpath(d3, "parameters-usedvalues"), """
            UnitLength_in_cm         3.085678e24        ;  Mpc / h
            UnitMass_in_g            1.989e43           ;  1.0e10 Msun / h
            UnitVelocity_in_cm_per_s 1e5                ;  1 km/sec
            """)
        @test getinfo_gadget(4, d3, verbose=false).unit_l ≈ 3.085678e24 / 0.7
        @test getinfo_gadget(9, d2, verbose=false).unit_l ≈ 3.085678e24 / 0.7      # `Units` group
        cp(joinpath(d3, "parameters-usedvalues"), joinpath(sd, "parameters-usedvalues"))
        h5open(joinpath(sd, "snapshot_009.0.hdf5"), "r+") do f
            attributes(f["Header"])["UnitLength_in_cm"] = 3.085678e21           # kpc/h in the file
        end
        @test getinfo_gadget(9, d2, verbose=false).unit_l ≈ 3.085678e21 / 0.7      # the file wins

        # PartType5 without black hole fields is boundary dark matter in a cosmological run
        for (bh, d) in ((false, mktempdir()), (true, mktempdir()))
            h5open(joinpath(d, "snap_003.hdf5"), "w") do f
                hg = attributes(create_group(f, "Header"))
                hg["BoxSize"] = 100.0; hg["Time"] = 0.5; hg["Redshift"] = 1.0; hg["HubbleParam"] = 0.7
                hg["Omega0"] = 0.3; hg["OmegaLambda"] = 0.7
                hg["NumPart_Total"] = UInt32[0, 2, 0, 0, 0, 1]
                hg["MassTable"] = [0.0, 1.0, 0.0, 0.0, 0.0, 8.0]
                for (t, n) in ((1, 2), (5, 1))
                    g = create_group(f, "PartType$t")
                    g["Coordinates"] = 50.0 .* ones(3, n); g["Velocities"] = zeros(Float32, 3, n)
                    g["ParticleIDs"] = UInt32.(t .+ (1:n))
                    (t == 5 && bh) && (g["BH_Mass"] = Float32[0.1])
                end
            end
            i5 = getinfo_gadget(3, d, verbose=false)
            @test (5 in Mera._gadget_family_codes(i5).dm) == !bh
            @test i5.part_info.Nsinks == (bh ? 1 : 0)
            @test (5 in Mera._collisionless_families(i5)) == !bh       # contamination follows
        end
    end

    @testset "contamination(info, ...) reads across a face of a periodic box" begin
        d = mktempdir()
        h5open(joinpath(d, "snap_004.hdf5"), "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 100.0; hg["Time"] = 0.5; hg["Redshift"] = 1.0; hg["HubbleParam"] = 0.7
            hg["Omega0"] = 0.3; hg["OmegaLambda"] = 0.7
            hg["NumPart_Total"] = UInt32[0, 3, 2, 0, 0, 0]
            hg["MassTable"] = [0.0, 1.0, 43.0, 0.0, 0.0, 0.0]
            # a halo at x = 99.9, one heavy particle 0.5 away through the face, one far off in y
            for (t, x, y) in ((1, [99.9, 99.5, 0.1], [50.0, 50.0, 50.0]), (2, [0.4, 0.4], [50.0, 80.0]))
                g = create_group(f, "PartType$t")
                g["Coordinates"] = permutedims(hcat(x, y, fill(50.0, length(x))))
                g["Velocities"] = zeros(Float32, 3, length(x)); g["ParticleIDs"] = UInt32.(10t .+ eachindex(x))
            end
        end
        info = getinfo(4, d, verbose=false)
        @test iscosmological(info)
        c = contamination(info, [0.999, 0.5, 0.5], 0.01; verbose=false)
        @test !c.clean && c.conclusive && c.n_lowres == 1
        @test c.d_nearest ≈ 0.005
        @test c.n_lowres_seen == 1                          # only the axis that wraps is read in full
        cut = contamination(info, [0.999, 0.5, 0.5], 0.01; periodic=false, verbose=false)
        @test cut.clean && !cut.conclusive                  # the box ends at its face
        kpc = getunit(info, :length, :kpc) * info.boxlen    # the same with a unit
        @test contamination(info, [0.999, 0.5, 0.5] .* kpc, 0.01kpc; range_unit=:kpc, verbose=false).n_lowres == 1
    end

    # GADGET-3, GIZMO and AGORA's AREPO name the star and metal fields without the GFM_ prefix;
    # StellarFormationTime is a scale factor only in a cosmological run
    @testset "StellarFormationTime, Metallicity and InitialStellarMass (GADGET-3, GIZMO)" begin
        function write_stars(fn; cosmo)
            h5open(fn, "w") do f
                hg = attributes(create_group(f, "Header"))
                hg["BoxSize"] = 100.0; hg["HubbleParam"] = 0.7
                hg["Time"] = cosmo ? 0.25 : 1.0; hg["Redshift"] = cosmo ? 3.0 : 0.0
                hg["Omega0"] = cosmo ? 0.3 : 0.0; hg["OmegaLambda"] = cosmo ? 0.7 : 0.0
                hg["NumPart_Total"] = UInt32[2, 0, 0, 0, 2, 0]; hg["MassTable"] = zeros(6)
                g0 = create_group(f, "PartType0")
                g0["Coordinates"] = 50.0 .* ones(3, 2); g0["Velocities"] = zeros(Float32, 3, 2)
                g0["ParticleIDs"] = UInt32[1, 2]; g0["Masses"] = Float32[1, 1]
                g0["Metallicity"] = Float32[0.02 0.01; 0.5 0.5; 0.5 0.5]   # (3, N): row 1 is the total
                g4 = create_group(f, "PartType4")
                g4["Coordinates"] = 50.0 .* ones(3, 2); g4["Velocities"] = zeros(Float32, 3, 2)
                g4["ParticleIDs"] = UInt32[3, 4]; g4["Masses"] = Float32[1, 1]
                g4["Metallicity"] = Float32[0.004, 0.008]
                g4["StellarFormationTime"] = Float32[0.125, 0.2]
                g4["InitialStellarMass"] = Float32[1.5, 1.5]
            end
        end
        dc = mktempdir(); write_stars(joinpath(dc, "snap_007.hdf5"); cosmo=true)
        ic = getinfo_gadget(7, dc, verbose=false)
        @test all(in(ic.particles_variable_list), (:aform, :age, :zform, :metallicity, :minit))
        @test count(==(:metallicity), ic.particles_variable_list) == 1
        pc = getparticles_gadget(ic, verbose=false)
        @test getvar(pc, :metallicity) ≈ [0.02, 0.01, 0.004, 0.008] rtol=1e-6      # stored as Float32
        st = getparticles_gadget(ic; families=[4], verbose=false)
        @test getvar(st, :zform) ≈ [7.0, 4.0]                          # 1/a - 1
        @test all(getvar(st, :age, :Gyr) .> 0) && getvar(st, :minit) ≈ [1.5, 1.5]
        di = mktempdir(); write_stars(joinpath(di, "snap_007.hdf5"); cosmo=false)
        ii = getinfo_gadget(7, di, verbose=false)
        @test !(:aform in ii.particles_variable_list) && !(:age in ii.particles_variable_list)
        @test :minit in ii.particles_variable_list
        @test !(:aform in propertynames(getparticles_gadget(ii; families=[4], verbose=false).data.columns))
    end

    # GADGET-4: per-type Header arrays are NTYPES long, the cosmology lives in Parameters, and
    # the Config group that AREPO also writes carries NSOFTCLASSES
    @testset "GADGET-4 layout (short Header arrays, cosmology in Parameters)" begin
        d4 = mktempdir(); sd4 = mkpath(joinpath(d4, "snapdir_002"))
        for k in 0:1
            h5open(joinpath(sd4, "snapshot_002.$k.hdf5"), "w") do f
                hg = attributes(create_group(f, "Header"))
                hg["BoxSize"] = 50.0; hg["Time"] = 0.5; hg["Redshift"] = 1.0
                hg["NumPart_Total"] = UInt64[0, 2]; hg["NumPart_ThisFile"] = UInt64[0, 1]
                hg["MassTable"] = [0.0, 4.0]; hg["NumFilesPerSnapshot"] = 2
                pa = attributes(create_group(f, "Parameters"))
                pa["HubbleParam"] = 0.678; pa["Omega0"] = 0.308; pa["OmegaLambda"] = 0.692
                pa["OmegaBaryon"] = 0.0482; pa["ComovingIntegrationOn"] = 1
                pa["UnitLength_in_cm"] = 3.085678e24; pa["UnitMass_in_g"] = 1.989e43
                pa["UnitVelocity_in_cm_per_s"] = 1.0e5
                cf = attributes(create_group(f, "Config"))
                cf["NTYPES"] = 2; cf["NSOFTCLASSES"] = 1; cf["PMGRID"] = 64
                g1 = create_group(f, "PartType1")
                g1["Coordinates"] = Float64[10.0 + 20k; 20.0; 30.0][:, :]
                g1["Velocities"] = zeros(Float32, 3, 1); g1["ParticleIDs"] = UInt32[k + 1]
            end
        end
        i4 = getinfo(2, d4, verbose=false)
        @test i4.simcode == "GADGET"                                   # not AREPO
        @test iscosmological(i4) && i4.aexp ≈ 0.5 && i4.H0 ≈ 67.8 && i4.omega_b ≈ 0.0482
        @test i4.unit_l ≈ 3.085678e24 * 0.5 / 0.678                    # a/h from Parameters
        @test i4.part_info.Npart == 2 && i4.part_info.Ndm == 2
        p4 = getparticles(i4, verbose=false)
        @test sort(getvar(p4, :x)) == [10.0, 30.0] && all(getvar(p4, :mass) .== 4.0)
    end

    # a real GADGET-4 run (64^3 dark matter, FoF + SUBFIND, z = 0, two files per snapshot):
    # Mera's R200c and M200c from the particles against GADGET-4's own catalogue
    @testset "real GADGET-4 run against its SUBFIND catalogue (data-backed)" begin
        g4 = joinpath(SIMULATION_PATH, "GADGET", "gadget4_dm64")
        if !isdir(g4)
            @test_skip "GADGET-4 fixture not present (MERA_TEST_DATA/GADGET/gadget4_dm64/)"
        else
            info = getinfo(2, g4, verbose=false)
            @test Mera.detect_simcode(g4) == :gadget && info.simcode == "GADGET"
            @test iscosmological(info) && info.H0 ≈ 67.8
            gc = getgroups(info; verbose=false)
            @test gc.n == 529
            part = getparticles(info; verbose=false, show_progress=false)
            x = getvar(part, :x, :kpc); y = getvar(part, :y, :kpc); z = getvar(part, :z, :kpc)
            m = getvar(part, :mass, :Msol)
            ρc = 3 * (info.H0 * 1e5 / 3.0857e24)^2 / (8π * 6.674e-8) / 1.989e33 * 3.0857e21^3
            L = info.boxlen * info.scale.kpc
            for g in 1:3
                c = gc.GroupPos[g, :] .* info.scale.kpc
                d = @. sqrt((mod(x - c[1] + L/2, L) - L/2)^2 + (mod(y - c[2] + L/2, L) - L/2)^2 +
                            (mod(z - c[3] + L/2, L) - L/2)^2)
                o = sortperm(d); mc = cumsum(m[o])
                i = findlast(mc ./ (4π/3 .* d[o].^3) .>= 200ρc)
                @test d[o][i] ≈ gc.Group_R_Crit200[g] * info.scale.kpc rtol=2e-3
                @test mc[i] ≈ gc.Group_M_Crit200[g] * info.unit_m / 1.989e33 rtol=2e-3
            end
        end
    end

    # the GADGET family's papers live in export/codes_gadget.jl, beside the reader
    @testset "citation: the GADGET family's papers" begin
        keyof(code) = [m.captures[1] for m in eachmatch(r"@article\{(\w+),", join(Mera._code_papers(code, nothing)))]
        @test keyof("AREPO") == ["Springel2010"]
        @test keyof("GIZMO") == ["Hopkins2015"]
        @test keyof("SWIFT") == ["Schaller2024"]
        @test keyof("GADGET") == ["Springel2005", "Springel2021"]    # the files do not say which
        @test Mera._CODE_CITATIONS["GADGET"] == "10.1093/mnras/stab1855"
        @test Mera._CODE_CITATIONS["AREPO"] == "10.1111/j.1365-2966.2009.15715.x"
    end

    @testset "64-bit particle counts (NumPart_Total_HighWord)" begin
        fn = joinpath(dir, "snap_011.hdf5")
        h5open(fn, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 1.0; hg["Time"] = 1.0
            hg["NumPart_Total"] = UInt32[1, 5, 0, 0, 0, 0]
            hg["NumPart_Total_HighWord"] = UInt32[0, 2, 0, 0, 0, 0]    # +2·2³² DM
        end
        h5open(fn, "r") do f
            n = Mera._gadget_npart_total(attributes(f["Header"]))
            @test n[2] == 5 + 2 * Int64(2)^32 && n[1] == 1             # no Int32 overflow
        end
    end

    @testset "ΩΛ=0 cosmology (Einstein–de-Sitter) is still comoving" begin
        function _write_eds(fn; redshift)
            h5open(fn, "w") do f
                hg = attributes(create_group(f, "Header"))
                hg["BoxSize"] = 100.0; hg["Time"] = 0.5; hg["HubbleParam"] = 0.7
                hg["Omega0"] = 1.0; hg["OmegaLambda"] = 0.0            # EdS: ΩΛ = 0
                redshift === nothing || (hg["Redshift"] = redshift)
                hg["UnitLength_in_cm"] = 3.085678e24                   # Mpc
                hg["NumPart_Total"] = UInt32[0, 1, 0, 0, 0, 0]; hg["MassTable"] = [0., 1., 0., 0., 0., 0.]
                g1 = create_group(f, "PartType1")
                g1["Coordinates"] = Float64[50.0; 50.0; 50.0][:, :]
                g1["Velocities"] = Float32[8.0; 0.0; 0.0][:, :]; g1["ParticleIDs"] = UInt32[1]
            end
        end
        d2 = mktempdir()
        _write_eds(joinpath(d2, "snap_012.hdf5"); redshift=1.0)        # Time = 1/(1+z) = 0.5 ⇒ a
        info = getinfo_gadget(12, d2, verbose=false)
        @test info.aexp == 0.5 && Mera.iscosmological(info)
        @test info.unit_l ≈ 3.085678e24 * 0.5 / 0.7                    # a/h folded into length
        vx = Mera.select(getparticles_gadget(info, verbose=false).data, :vx)
        @test vx[1] ≈ 8.0 * sqrt(0.5)                                  # √a velocity factor applied
        # without a consistent Redshift attribute, Time is a physical time ⇒ non-cosmological
        d3 = mktempdir()
        _write_eds(joinpath(d3, "snap_013.hdf5"); redshift=nothing)
        info2 = getinfo_gadget(13, d3, verbose=false)
        @test info2.aexp == 1.0 && !Mera.iscosmological(info2)
    end

    # PART B (data-backed): the real yt GadgetDiskGalaxy sample.
    @testset "real GADGET snapshot: yt GadgetDiskGalaxy (data-backed)" begin
        gd = joinpath(SIMULATION_PATH, "GADGET/gadget_diskgalaxy", "GadgetDiskGalaxy")
        if isdir(gd) && any(f -> endswith(lowercase(f), ".hdf5"), readdir(gd))
            info = getinfo(200, gd, verbose=false)                    # auto-detect
            @test info.simcode == "GADGET" && info.particles
            stars = getparticles_gadget(info; families=[4], verbose=false)   # 451k star particles
            @test length(stars.data) == 450921
            @test all(Mera.select(stars.data, :family) .== 4)
            @test all(0 .<= getvar(stars, :x) .<= info.boxlen) && msum(stars) > 0
            @test length(center_of_mass(stars)) == 3
            # load-time spatial window: a central box drops out-of-region stars, matching a getvar(:x) filter
            x = getvar(stars, :x); y = getvar(stars, :y); z = getvar(stars, :z); bl = info.boxlen
            sub = getparticles_gadget(info; families=[4], xrange=[-0.1, 0.1], yrange=[-0.1, 0.1],
                                      zrange=[-0.1, 0.1], center=[:bc], range_unit=:standard, verbose=false)
            lo = 0.4bl; hi = 0.6bl
            @test length(sub.data) == count((lo .<= x .<= hi) .& (lo .<= y .<= hi) .& (lo .<= z .<= hi))
            @test 0 < length(sub.data) < length(stars.data) && sub.ranges != [0., 1., 0., 1., 0., 1.]
        else
            @test_skip "GadgetDiskGalaxy fixture not present (MERA_TEST_DATA/GADGET/gadget_diskgalaxy/)"
        end
    end

    # PART C (data-backed): real AREPO/TNG snapshots: gas-cell physics (Phase 1a).
    @testset "real AREPO/TNG snapshots: gas fields (data-backed)" begin
        tng = joinpath(SIMULATION_PATH, "AREPO", "TNGHalo", "TNGHalo", "halo_59.hdf5")
        if isfile(tng)
            info = getinfo_gadget(59, tng, verbose=false)
            @test info.simcode == "AREPO" && info.particles                     # detected from the Config group
            @test info.scale.g_cm3 != 1.0                                       # units read from Header
            @test all(s -> s in info.particles_variable_list, (:rho, :u, :ne, :metallicity, :sfr, :volume, :T))
            gas = getparticles_gadget(info; families=[0], verbose=false)        # 4.0M gas cells
            cn = Mera.IndexedTables.colnames(gas.data)
            @test all(c -> c in cn, (:rho, :u, :ne, :metallicity, :sfr, :volume))
            rho = getvar(gas, :rho); vol = getvar(gas, :volume); T = getvar(gas, :T, :K)
            @test all(rho .> 0) && all(vol .> 0) && all(isfinite, T)
            @test minimum(T) > 1.0 && maximum(T) < 1e10                         # physical gas temperatures
            @test 1e3 < sort(T)[length(T) ÷ 2] < 1e9                            # median in the warm/hot range
            # a projected mass-weighted mean must lie INSIDE the cell-value range, in any unit,
            # the invariant that catches double-scaling (this map was 158x too hot)
            for u in (:K, :standard)
                Tc = getvar(gas, :T, u)
                pT = projection(gas, :T, u; weighting=:mass, center=[:bc], res=16,
                                verbose=false, show_progress=false)
                A = filter(isfinite, pT.maps[:T])
                @test minimum(Tc) <= minimum(A) && maximum(A) <= maximum(Tc)
            end
            @test msum(gas) > 0
            # Phase 2: MagneticField (MHD) → :bx/:by/:bz, Potential → :gpot, bonus :nh/:mach
            @test all(s -> s in info.particles_variable_list, (:bx, :by, :bz, :gpot, :nh, :mach))
            @test all(c -> c in cn, (:bx, :by, :bz, :gpot, :nh, :mach))
            bx = getvar(gas, :bx, :muG); by = getvar(gas, :by, :muG); bz = getvar(gas, :bz, :muG)
            bmag = sqrt.(bx.^2 .+ by.^2 .+ bz.^2)                               # |B| in micro-Gauss
            @test all(isfinite, bmag) && all(bmag .>= 0)
            thr = sort(rho)[end - length(rho) ÷ 100]                            # ~99th-percentile density
            bdense = sort(bmag[rho .> thr])
            @test 1.0 < bdense[length(bdense) ÷ 2] < 20.0                       # dense-gas |B| ~ few μG (TNG MHD)
            @test 50.0 < maximum(bmag) < 2000.0                                 # peak |B| ~ hundreds of μG
            # unit consistency: μG = 10⁶ × Gauss
            bmagG = sqrt.(getvar(gas,:bx,:Gauss).^2 .+ getvar(gas,:by,:Gauss).^2 .+ getvar(gas,:bz,:Gauss).^2)
            @test maximum(bmag) ≈ 1e6 * maximum(bmagG)  rtol=1e-9
            # derived magnetic fields (wired for particles): :bmag/:pmag/:beta/:v_alfven/:mach_*
            @test getvar(gas, :bmag, :muG) ≈ bmag  rtol=1e-9                    # |B| == component magnitude
            @test getvar(gas, :pmag, :Ba) ≈ getvar(gas, :bmag, :Gauss).^2 ./ (8π)  rtol=1e-6  # P_mag = B²/8π
            @test all(getvar(gas, :beta) .> 0) && all(getvar(gas, :v_alfven, :km_s) .> 0)
            @test all(getvar(gas, :mach_alfven) .> 0) && all(isfinite, getvar(gas, :mach_fast))
            gpot = getvar(gas, :gpot)
            @test sort(gpot)[length(gpot) ÷ 2] < 0                              # bound system: potential negative
            nh = getvar(gas, :nh); mach = getvar(gas, :mach)
            @test 0.0 <= minimum(nh) && maximum(nh) <= 1.0                      # neutral H fraction ∈ [0,1]
            @test minimum(mach) >= 0 && maximum(mach) > 1                       # Mach number; shocks present
        else
            @test_skip "TNGHalo fixture not present (MERA_TEST_DATA/AREPO/TNGHalo/)"
        end

        bullet = joinpath(SIMULATION_PATH, "AREPO", "ArepoBullet", "ArepoBullet", "snapshot_150.hdf5")
        if isfile(bullet)
            info = getinfo_gadget(150, bullet, verbose=false)
            @test info.scale.g_cm3 != 1.0
            # minimal gas (no GFM / no ElectronAbundance): only :rho/:u/:volume/:T advertised
            @test all(s -> s in info.particles_variable_list, (:rho, :u, :volume, :T))
            @test !(:ne in info.particles_variable_list) && !(:metallicity in info.particles_variable_list)
            # a central window keeps the load light; the T fallback (no :ne) still yields finite K
            gas = getparticles_gadget(info; families=[0], xrange=[-0.25, 0.25], yrange=[-0.25, 0.25],
                                      zrange=[-0.25, 0.25], center=[:bc], range_unit=:standard, verbose=false)
            @test !(:ne in Mera.IndexedTables.colnames(gas.data))
            @test length(gas.data) > 0
            @test all(isfinite, getvar(gas, :T)) && all(getvar(gas, :volume) .> 0)
            # Potential is present on all AREPO types → :gpot; this non-MHD run has no MagneticField
            @test :gpot in Mera.IndexedTables.colnames(gas.data)
            @test sort(getvar(gas, :gpot))[length(gas.data) ÷ 2] < 0           # bound: potential negative
            @test !(:bx in Mera.IndexedTables.colnames(gas.data))             # no MagneticField in this run
            @test_throws ErrorException getvar(gas, :bmag)                     # derived B errors without a field
        else
            @test_skip "ArepoBullet fixture not present (MERA_TEST_DATA/AREPO/ArepoBullet/)"
        end
    end
    # Stellar formation time. TNG stores GFM_StellarFormationTime = the SCALE FACTOR a_form, not a
    # time, so it is exposed as :aform rather than reusing the RAMSES :birth (super-conformal time)
    # These are different quantities that must not be interchanged. :age and :zform derive from it.
    @testset "stellar :aform → :age / :zform (AREPO convention)" begin
        tng = joinpath(SIMULATION_PATH, "AREPO", "TNGHalo", "TNGHalo", "halo_59.hdf5")
        if isfile(tng)
            info = getinfo_gadget(59, tng, verbose=false)
            @test :aform in info.particles_variable_list
            @test all(q -> q in info.particles_variable_list, (:age, :zform))
            st = getparticles_gadget(info; families=[4], verbose=false)
            @test :aform in st.selected_partvars

            af = getvar(st, :aform)
            real = af .> 0
            @test count(real) > 0 && count(!, real) > 0      # both stars and wind present

            zf = getvar(st, :zform)
            @test all(zf[real] .≈ (1 ./ af[real] .- 1))       # z = 1/a − 1, exactly

            ag = getvar(st, :age, :Gyr)
            @test all(isfinite, ag[real]) && all(ag[real] .>= 0)
            @test maximum(ag[real]) < 14.0                    # younger than the universe
            # older stars formed earlier: age must decrease monotonically with a_form
            o = sortperm(af[real])
            @test issorted(ag[real][o], rev=true)
            # the public helper agrees with the getvar path
            @test age_from_aform(info, af[real][1:5]; unit=:Gyr) ≈ ag[real][1:5]
            # …and it preserves NaN for wind, which getvar's global NaN→0 sweep turns into 0
            @test all(isnan, age_from_aform(info, af[.!real][1:3]))

            # :birth must be REFUSED, not silently reinterpreted as conformal time
            @test_throws ArgumentError getvar(st, :birth)

            # vars= reaches the star column too
            sel = getparticles_gadget(info; families=[4], vars=[:aform], verbose=false)
            @test :aform in sel.selected_partvars && getvar(sel, :aform) == af
        else
            @test_skip "TNGHalo fixture not present"
        end
    end

    # Cell splitting for Voronoi/particle gas. An AMR cell is a cube whose overlap with a region
    # integrates analytically; a Voronoi cell is a polyhedron the snapshot never gives us, so the
    # cell is approximated by the sphere of equal volume and sampled against the region's own
    # predicate. The point is not exactness but WELL-POSEDNESS: a binary in/out test on the
    # generator jumps by a whole cell as the boundary moves, which is first-order wrong when cells
    # are comparable to the region.
    @testset "subregion(particles; split=true), equal-volume-sphere fractions" begin
        # a uniform lattice of gas cells: total mass and geometry are known exactly
        N = 12; box = 100.0; vg = (box/N)^3
        xs = Float64[(i + 0.5) * box / N for i in 0:N-1]
        coords = Matrix{Float64}(undef, 3, N^3); c = 0
        for i in xs, j in xs, k in xs; c += 1; coords[:, c] = [i, j, k]; end
        fn = joinpath(dir, "snap_013.hdf5")
        h5open(fn, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = box; hg["NumPart_Total"] = UInt32[N^3, 0, 0, 0, 0, 0]
            hg["MassTable"] = zeros(6); hg["Time"] = 1.0
            hg["UnitLength_in_cm"] = 3.0e21; hg["UnitMass_in_g"] = 2.0e43; hg["UnitVelocity_in_cm_per_s"] = 1.0e5
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = coords; g0["Velocities"] = zeros(Float32, 3, N^3)
            g0["Masses"] = fill(Float32(vg), N^3); g0["Density"] = fill(1.0f0, N^3)
            g0["InternalEnergy"] = fill(100.0f0, N^3); g0["ParticleIDs"] = UInt32.(1:N^3)
        end
        gas = getparticles_gadget(getinfo_gadget(13, dir, verbose=false); families=[0], verbose=false)

        R = 30.0                                   # kpc == code units here (scale.kpc == 1 by construction)
        sph = sphere(R; center=[:bc], range_unit=:standard)
        b = subregion(gas, sphere(R/box; center=[:bc], range_unit=:standard), verbose=false)
        sp = subregion(gas, sphere(R/box; center=[:bc], range_unit=:standard), split=true, verbose=false)

        fr = Mera.select(sp.data, :fraction)
        @test all(0 .< fr .<= 1)                                   # a fraction is a fraction
        @test any(fr .> 1 - 1e-9)                                  # interior cells are whole
        @test any(fr .< 1 - 1e-9)                                  # boundary cells are partial
        @test length(sp.data) >= length(b.data)                    # split also keeps clipped cells

        # density is uniform, so the enclosed mass has a closed form: ρ·(4/3)πR³
        ρ = 1.0; exact = ρ * (4/3) * π * R^3
        mb = sum(getvar(b, :mass))
        ms = sum(getvar(sp, :mass))
        @test abs(ms - exact) < abs(mb - exact)                    # split is closer to the truth
        @test isapprox(ms, exact; rtol=0.05)

        # point particles have no extent, so split is meaningless and must say so
        st = getparticles_gadget(getinfo_gadget(0, dir, verbose=false); families=[4], verbose=false)
        @test_throws ArgumentError subregion(st, sphere(0.2; center=[:bc], range_unit=:standard),
                                             split=true, verbose=false)
    end

    # SUBFIND group catalogue + halo-scoped loading, checked against TNG's OWN published masses.
    # This is the only validation class in this file that compares against numbers Mera had no
    # hand in producing, everything else is internal consistency or a published convention.
    @testset "SUBFIND catalogue + halo= membership (data-backed)" begin
        S = joinpath(SIMULATION_PATH, "AREPO", "TNG50-4", "snapdir_033")
        G = joinpath(SIMULATION_PATH, "AREPO", "TNG50-4", "groups_033")
        if isdir(S) && isdir(G) && length(filter(f -> endswith(f, ".hdf5"), readdir(G))) >= 2
            info = getinfo_gadget(33, S, verbose=false)
            gc = getgroups_gadget(info, verbose=false)          # catalogue found BESIDE snapdir
            @test gc.n > 0
            @test haskey(gc, :GroupLenType) && haskey(gc, :GroupMassType)
            @test size(gc.GroupLenType, 2) == 6                  # (ngroups, 6), C-order undone

            h = info.H0 / 100
            k = (info.constants.Msol / (1.989e43 / 1e10)) * h / 1e10   # Msol → 1e10 Msol_TNG/h
            for gid in (0, 1)
                dm = getparticles_gadget(info; families=[1], vars=Symbol[], halo=gid, verbose=false)
                g  = getparticles_gadget(info; families=[0], vars=Symbol[], halo=gid, verbose=false)
                st = getparticles_gadget(info; families=[4], vars=[:aform],  halo=gid, verbose=false)
                # membership is by COUNT first: exactly GroupLenType particles of each type
                @test length(dm.data) == Int(gc.GroupLenType[gid+1, 2])
                @test length(g.data)  == Int(gc.GroupLenType[gid+1, 1])
                @test length(st.data) == Int(gc.GroupLenType[gid+1, 5])

                # …and by MASS against the published catalogue. Wind particles sit in PartType4 but
                # count as GAS (a_form < 0), attributing them so reconciles BOTH types at once;
                # counting them as stars leaves gas short and stars over by the same amount.
                af = getvar(st, :aform); w = af .< 0
                mdm  = msum(dm, :Msol) * k
                mgas = (msum(g, :Msol) + sum(getvar(st, :mass, :Msol)[w])) * k
                mst  = sum(getvar(st, :mass, :Msol)[.!w]) * k
                @test isapprox(mdm,  gc.GroupMassType[gid+1, 2]; rtol=1e-6)
                @test isapprox(mgas, gc.GroupMassType[gid+1, 1]; rtol=1e-6)
                @test isapprox(mst,  gc.GroupMassType[gid+1, 5]; rtol=1e-6)
            end
            @test_throws ArgumentError getparticles_gadget(info; families=[0], halo=gc.n, verbose=false)

            # the GENERIC entry points must reach all of this: a TNG user should never have to
            # know that one frontend serves the whole GADGET-HDF5 family, and `getinfo` already
            # reports the real producer.
            gi = getinfo(33, S, verbose=false)
            @test gi.simcode == "AREPO"
            @test getgroups(gi, verbose=false).n == gc.n
            @test length(getparticles(gi; families=[0], vars=Symbol[], halo=0, verbose=false).data) ==
                  Int(gc.GroupLenType[1, 1])
        else
            @test_skip "TNG50-4 snapshot+groupcat fixture not present"
        end
    end

    # PART D (data-backed): the AREPO/Voronoi DATA MODEL and general Mera functions on it, checked
    # on a real 16-chunk CAMELS zoom. Gas here is a Voronoi tessellation carried as a PartDataType
    # with a stored :volume, not an AMR octree, so the invariants differ from test/59's grid
    # contract. Every assertion compares against something computed independently of the function
    # under test. Skipped when the fixture is absent.
    @testset "AREPO data model on real multi-file data (CAMELS)" begin
        D = joinpath(SIMULATION_PATH, "AREPO", "camels_GZ28_499", "snapdir_024")
        if isdir(D) && length(filter(f -> endswith(f, ".hdf5"), readdir(D))) >= 2
            info = getinfo_gadget(24, D, verbose=false)
            @test info.simcode == "AREPO" && iscosmological(info)
            @test 0.19 < info.aexp < 0.21                     # z ~ 4, so the a-factors are live
            @test 0.49 < info.H0/100 < 0.51                   # h ~ 0.5, far from 1

            # (1) every chunk is found, and the counts come from the header
            fns = Mera._gadget_files(24, D)
            @test length(fns) == 16
            tot = h5open(first(fns), "r") do f
                Mera._gadget_npart_total(attributes(f["Header"]))
            end

            # (2) THE trap single-file fixtures cannot pose: PartType1/4/5 do not exist in chunk 0.
            # A reader that enumerates families from chunk 0 silently returns nothing for them.
            absent0 = h5open(first(fns), "r") do f
                [pt for pt in (1, 4, 5) if !haskey(f, "PartType$pt")]
            end
            @test !isempty(absent0)                            # precondition: the trap is present
            for pt in (5, 4, 1)
                @test length(getparticles_gadget(info; families=[pt], verbose=false).data) == tot[pt+1]
            end

            # (3) reductions equal direct mass-weighted sums (cheap family)
            dm = getparticles_gadget(info; families=[1], verbose=false)
            md = getvar(dm, :mass)
            @test msum(dm) ≈ sum(md)
            @test collect(center_of_mass(dm, :kpc))[1] ≈ sum(md .* getvar(dm, :x, :kpc)) / sum(md)
            @test collect(bulk_velocity(dm, :km_s))[1] ≈ sum(md .* getvar(dm, :vx, :km_s)) / sum(md)

            # (4) spatial + value-space selection agree with direct cuts on a windowed gas load
            g = getparticles_gadget(info; families=[0], vars=[:rho, :u, :ne],
                                    xrange=[0.48, 0.52], yrange=[0.48, 0.52], zrange=[0.48, 0.52],
                                    center=[0., 0., 0.], range_unit=:standard, verbose=false)
            @test length(g.data) > 0
            c = collect(center_of_mass(g, :kpc))
            gx, gy, gz = getvar(g, :x, :kpc), getvar(g, :y, :kpc), getvar(g, :z, :kpc)
            rad = @. sqrt((gx - c[1])^2 + (gy - c[2])^2 + (gz - c[3])^2)
            R = 0.5 * maximum(rad)
            @test length(subregion(g, :sphere, radius=R, center=c, range_unit=:kpc, verbose=false).data) ==
                  count(<=(R), rad)
            @test length(shellregion(g, :sphere, radius=[R/2, R], center=c, range_unit=:kpc,
                                     verbose=false).data) == count(v -> R/2 <= v <= R, rad)

            # (5) :T is CODE units by default; the unit must be given to filter in Kelvin. This is
            # the hydro convention, and the trap for anyone who assumed getvar(:T) meant Kelvin.
            TK = getvar(g, :T, :K)
            @test getvar(g, :T) ≈ TK ./ info.scale.K
            thr = sort(TK)[max(1, length(TK) ÷ 2)]
            @test length(filterdata(g, Above(:T, thr; unit=:K), verbose=false).data) == count(>(thr), TK)

            # (6) volume-weighting is a real alternative on Voronoi gas, not a synonym for mass
            V, mm = getvar(g, :volume), getvar(g, :mass)
            @test all(V .> 0)
            @test sum(mm ./ V .* V) ≈ sum(mm)                  # rho*V closure on the window
            @test !isapprox(sum(V .* TK)/sum(V), sum(mm .* TK)/sum(mm); rtol=1e-3)

            # AMR-only concepts must be absent rather than fabricated. :level is one: a Voronoi
            # mesh has no refinement hierarchy, so there is nothing to report. It used to
            # surface as a bare KeyError naming the symbol and nothing else; it now says what
            # IS available, which is the point of refusing in the first place.
            lvl_err = try; getvar(g, :level); "no error"; catch e; sprint(showerror, e); end
            @test occursin("is not a column of this object", lvl_err)
            @test occursin("Stored columns:", lvl_err)     # says what you CAN have
            @test occursin("list_fields", lvl_err)

            # :cellsize is NOT AMR-only, and used to be grouped with :level here. On a moving
            # mesh the resolution IS the cell size: V^(1/3) is well defined per cell and is the
            # natural x-axis of a convergence argument, so it is served rather than refused.
            cs = getvar(g, :cellsize)
            @test cs ≈ V .^ (1/3)                     rtol=1e-12
            @test all(cs .> 0)
            @test getvar(g, :cellsize, :pc) ≈ cs .* g.info.scale.pc  rtol=1e-12

            # (6b) density-threshold clumpfind must WORK on AREPO gas. The guard used to refuse
            # field=:rho for any PartDataType, on the assumption that particles are collisionless;
            # gas cells are a PartDataType that does carry a real :rho, and a density threshold is
            # the primary use of clumpfind. Collisionless data with no :rho is still refused.
            let thr = quantile(getvar(g, :rho), 0.995)
                cat = clumpfind(g, :rho; threshold=thr, linking_length=2.0, pos_unit=:kpc)
                @test cat isa Mera.ClumpCatalog && length(cat) > 0
            end
            @test_throws ArgumentError clumpfind(getparticles_gadget(info; families=[1], verbose=false),
                                                :rho; threshold=1.0, linking_length=1.0)

            # (7) THE Voronoi tiling invariant: sum of cell volumes == box volume, the moving-mesh
            # analogue of test/59's octree check. Needs the FULL box (17.8 M cells, ~2.7 GB peak),
            # so it is opt-in; the suite already runs close to this machine's memory ceiling.
            if get(ENV, "MERA_HEAVY_TESTS", "false") == "true"
                gall = getparticles_gadget(info; families=[0], vars=[:rho], verbose=false)
                @test sum(getvar(gall, :volume)) / info.boxlen^3 ≈ 1.0 rtol=1e-3
            else
                @test_skip "Voronoi tiling invariant (set MERA_HEAVY_TESTS=true; needs ~2.7 GB)"
            end
        else
            @test_skip "CAMELS GZ28_499 fixture not present (MERA_TEST_DATA/AREPO/camels_GZ28_499/)"
        end
    end

    # ------------------------------------------------------------------------------------
    # Potential is written for EVERY particle type, not just gas
    # ------------------------------------------------------------------------------------
    # It used to live in _GADGET_GAS_FIELDS, so it was discovered only when gas was requested
    # and filled only for pt == 0. `getparticles(info; families=[4])` therefore had no :gpot
    # column at all, and in a mixed load stars and dark matter came back all-NaN, while
    # arepo_reader.md advertised ":gpot present on all particle types". The data was in the
    # file the whole time.
    @testset "Potential reads on every family, not only gas" begin
        mktempdir() do dir
            fn = joinpath(dir, "snap_010.hdf5")
            h5open(fn, "w") do f
                hg = create_group(f, "Header")
                attributes(hg)["BoxSize"] = 100.0
                attributes(hg)["NumPart_Total"] = UInt32[2, 2, 0, 0, 2, 0]   # gas + DM + stars
                attributes(hg)["MassTable"] = [0.0, 2.0, 0.0, 0.0, 0.0, 0.0]
                attributes(hg)["Time"] = 1.0
                create_group(f, "Config")                                     # mark it AREPO
                for (pt, ids, phi) in ((0, UInt32[1,2], Float32[-10, -20]),
                                       (1, UInt32[3,4], Float32[-30, -40]),
                                       (4, UInt32[5,6], Float32[-50, -60]))
                    g = create_group(f, "PartType$pt")
                    g["Coordinates"] = Float64[10 90; 10 90; 10 90]
                    g["Velocities"]  = Float32[0 0; 0 0; 0 0]
                    g["ParticleIDs"] = ids
                    g["Potential"]   = phi                                    # on EVERY type
                    pt == 0 && (g["Density"] = Float32[1.0, 1.0];
                                g["InternalEnergy"] = Float32[100.0, 100.0];
                                g["Masses"] = Float32[1.0, 1.0])
                    pt == 4 && (g["Masses"] = Float32[1.0, 1.0])
                end
            end
            info = getinfo(10, dir, verbose=false)
            @test :gpot in info.particles_variable_list          # advertised even though not gas-only

            # stars alone: the column must exist and be finite (previously absent entirely)
            st = getparticles(info; families=[4], verbose=false)
            @test :gpot in propertynames(getfield(st, :data).columns)
            @test getvar(st, :gpot) == [-50.0, -60.0]

            # dark matter alone: previously all-NaN
            dm = getparticles(info; families=[1], verbose=false)
            @test getvar(dm, :gpot) == [-30.0, -40.0]

            # mixed load: every row finite, values follow their own family
            mx = getparticles(info; families=[0, 1, 4], verbose=false)
            g = getvar(mx, :gpot)
            @test length(g) == 6
            @test !any(isnan, g)
            @test sort(g) == [-60.0, -50.0, -40.0, -30.0, -20.0, -10.0]

            # and it is selectable by name
            sel = getparticles(info; families=[4], vars=[:gpot], verbose=false)
            @test getvar(sel, :gpot) == [-50.0, -60.0]
        end
    end

    # -------------------------------------------------------------------------------------
    # Particle projection used to walk the table ROW-WISE (`filter(p -> …, data)`), which makes
    # StructArrays materialise a NamedTuple per particle: ~90 allocations each on a 12-column
    # gas table, measured on a real AREPO zoom as 1.89 G allocations / 86 s for one 20.5 M-star
    # map. Two routes triggered it, `direction=` and `fov=` (the latter through the sphere
    # subregion), while off-axis-without-fov was already columnar and cheap.
    # These assert the per-particle cost, not a wall-clock time, so they are machine-independent.
    # -------------------------------------------------------------------------------------
    @testset "projection allocates O(1) per particle, not O(columns)" begin
        n = 40_000
        dir = mktempdir(); sd = joinpath(dir, "snapdir_009"); mkpath(sd)
        s = UInt64(97531)
        nxt() = (s = (0x5DEECE66D * s + 11) & 0x0000FFFFFFFFFFFF; Float64(s >> 16) / Float64(1 << 32))
        pos = Array{Float64}(undef, 3, n)
        for j in 1:n, i in 1:3
            pos[i, j] = 20.0 + 60.0 * nxt()
        end
        h5open(joinpath(sd, "snap_009.0.hdf5"), "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 100.0; hg["Time"] = 1.0
            hg["NumPart_Total"] = UInt32[n, 0, 0, 0, 0, 0]
            hg["NumFilesPerSnapshot"] = Int32(1); hg["MassTable"] = zeros(6)
            g = create_group(f, "PartType0")
            g["Coordinates"]     = pos
            g["Velocities"]      = zeros(Float32, 3, n)
            g["ParticleIDs"]     = UInt32.(1:n)
            g["Masses"]          = fill(1.0f-6, n)
            g["Density"]         = fill(1.0f0, n)
            g["InternalEnergy"]  = fill(100.0f0, n)
        end
        info = getinfo(9, dir, verbose=false)
        gas  = getparticles(info, families=[0], verbose=false)
        N    = length(gas.data)
        los  = [0.3, 0.4, sqrt(1 - 0.09 - 0.16)]
        px   = [2.0, :standard]
        ctr  = [:bc]

        routes = Dict(
            "direction=:z"      => () -> projection(gas, :sd; direction=:z, pxsize=px, center=ctr,
                                                    verbose=false, show_progress=false),
            "los (no fov)"      => () -> projection(gas, :sd; los=los, pxsize=px, center=ctr,
                                                    verbose=false, show_progress=false),
            "los+fov :square"   => () -> projection(gas, :sd; los=los, fov=0.3, fov_unit=:standard,
                                                    aperture=:square, pxsize=px, center=ctr,
                                                    verbose=false, show_progress=false),
            "los+fov :circle"   => () -> projection(gas, :sd; los=los, fov=0.3, fov_unit=:standard,
                                                    aperture=:circle, pxsize=px, center=ctr,
                                                    verbose=false, show_progress=false),
        )
        for (name, f) in routes
            f()                                              # compile before counting
            GC.gc()
            r = @timed f()
            per_particle = Base.gc_alloc_count(r.gcstats) / N
            @test per_particle < 5.0                          # was ~90 on the row-wise path
        end

        # the subregions the fov route goes through are the other half of the fix
        for sub in (subregion(gas, :sphere,   radius=0.3, center=ctr, range_unit=:standard, verbose=false),
                    subregion(gas, :cuboid,   xrange=[-0.2,0.2], yrange=[-0.2,0.2], zrange=[-0.2,0.2],
                              center=ctr, range_unit=:standard, verbose=false),
                    subregion(gas, :cylinder, radius=0.25, height=0.2, center=ctr,
                              range_unit=:standard, verbose=false))
            @test length(sub.data) > 0
        end
        GC.gc()
        rs = @timed subregion(gas, :sphere, radius=0.3, center=ctr, range_unit=:standard, verbose=false)
        @test Base.gc_alloc_count(rs.gcstats) / N < 5.0

        # and the maps are still mass-conserving: Σ pixel·area == total mass in the frame
        M = msum(gas)
        for w in (:mass, :volume, :sph)
            m = projection(gas, :sd; direction=:z, pxsize=px, center=ctr, weighting=w,
                           verbose=false, show_progress=false)
            @test isapprox(sum(first(values(m.maps))) * m.pixsize^2 / M, 1.0; atol=1e-3)
        end
    end

    # -------------------------------------------------------------------------------------
    # Particle projection is threaded INSIDE one map (unlike the cell backend, which threads
    # over variables): :voronoi splits the pixels, the deposition schemes split the particles
    # into chunks with per-thread accumulators. Threading must not move the numbers, and must
    # give the same answer every run for a given thread count.
    # `max_threads` above Threads.nthreads() is clamped, so these also cover the
    # degrade-to-serial path when Julia was started with one thread.
    # -------------------------------------------------------------------------------------
    @testset "threaded particle projection == serial" begin
        n = 60_000
        dir = mktempdir(); sd = joinpath(dir, "snapdir_010"); mkpath(sd)
        s = UInt64(24680)
        nxt() = (s = (0x5DEECE66D * s + 11) & 0x0000FFFFFFFFFFFF; Float64(s >> 16) / Float64(1 << 32))
        pos = Array{Float64}(undef, 3, n)
        for j in 1:n, i in 1:3
            pos[i, j] = 20.0 + 60.0 * nxt()
        end
        rho = Float32[Float32(10^(2*nxt())) for _ in 1:n]     # contrast, so sampling matters
        h5open(joinpath(sd, "snap_010.0.hdf5"), "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 100.0; hg["Time"] = 1.0
            hg["NumPart_Total"] = UInt32[n, 0, 0, 0, 0, 0]
            hg["NumFilesPerSnapshot"] = Int32(1); hg["MassTable"] = zeros(6)
            g = create_group(f, "PartType0")
            g["Coordinates"]    = pos
            g["Velocities"]     = zeros(Float32, 3, n)
            g["ParticleIDs"]    = UInt32.(1:n)
            g["Masses"]         = fill(1.0f-6, n)
            g["Density"]        = rho
            g["InternalEnergy"] = fill(100.0f0, n)
        end
        gas = getparticles(getinfo(10, dir, verbose=false), families=[0], verbose=false)
        ctr = [:bc]; px = [2.0, :standard]
        los = [0.3, 0.4, sqrt(1 - 0.09 - 0.16)]

        for (route, kw) in (("axis", (direction=:z,)), ("off-axis", (los=los,)))
            for w in (:mass, :volume, :sph, :voronoi)
                serial = projection(gas, :sd; pxsize=px, center=ctr, weighting=w, max_threads=1,
                                    verbose=false, show_progress=false, kw...)
                A = first(values(serial.maps))
                for nt in (2, 4, 8)
                    m = projection(gas, :sd; pxsize=px, center=ctr, weighting=w, max_threads=nt,
                                   verbose=false, show_progress=false, kw...)
                    B = first(values(m.maps))
                    @test size(B) == size(A)
                    if w === :voronoi
                        # pixels are partitioned, so each one still accumulates in the same
                        # order as the serial run: this is exact, not approximate
                        @test B == A
                    else
                        # per-thread buffers reduced in a fixed order: only FP association differs
                        @test maximum(abs.(B .- A) ./ max.(abs.(A), 1e-300)) < 1e-10
                    end
                end
                # and the same thread count reproduces itself run to run
                r1 = projection(gas, :sd; pxsize=px, center=ctr, weighting=w, max_threads=4,
                                verbose=false, show_progress=false, kw...)
                r2 = projection(gas, :sd; pxsize=px, center=ctr, weighting=w, max_threads=4,
                                verbose=false, show_progress=false, kw...)
                @test first(values(r1.maps)) == first(values(r2.maps))
            end
        end
    end

    # A timing assertion is only meaningful with real cores and a workload big enough that
    # thread start-up is not the story, so this skips rather than flakes on a small or loaded
    # machine. :voronoi is the compute-bound path, so it is the one worth asserting on.
    @testset "threading actually speeds :voronoi up" begin
        if Threads.nthreads() < 4
            @test_skip "needs >= 4 threads (have $(Threads.nthreads()))"
        else
            n = 120_000
            dir = mktempdir(); sd = joinpath(dir, "snapdir_013"); mkpath(sd)
            s = UInt64(13579)
            nxt() = (s = (0x5DEECE66D * s + 11) & 0x0000FFFFFFFFFFFF; Float64(s >> 16) / Float64(1 << 32))
            pos = Array{Float64}(undef, 3, n)
            for j in 1:n, i in 1:3
                pos[i, j] = 20.0 + 60.0 * nxt()
            end
            h5open(joinpath(sd, "snap_013.0.hdf5"), "w") do f
                hg = attributes(create_group(f, "Header"))
                hg["BoxSize"] = 100.0; hg["Time"] = 1.0
                hg["NumPart_Total"] = UInt32[n, 0, 0, 0, 0, 0]
                hg["NumFilesPerSnapshot"] = Int32(1); hg["MassTable"] = zeros(6)
                g = create_group(f, "PartType0")
                g["Coordinates"]    = pos
                g["Velocities"]     = zeros(Float32, 3, n)
                g["ParticleIDs"]    = UInt32.(1:n)
                g["Masses"]         = fill(1.0f-6, n)
                g["Density"]        = fill(1.0f0, n)
                g["InternalEnergy"] = fill(100.0f0, n)
            end
            gas = getparticles(getinfo(13, dir, verbose=false), families=[0], verbose=false)
            run(nt) = projection(gas, :sd; direction=:z, pxsize=[1.5, :standard], center=[:bc],
                                 weighting=:voronoi, max_threads=nt, verbose=false, show_progress=false)
            run(1); run(4)                                   # compile both paths
            t1 = @elapsed run(1)
            tn = @elapsed run(4)
            if t1 < 0.5
                @test_skip "workload too small to time reliably ($(round(t1, digits=2)) s)"
            else
                @test t1 / tn > 1.3                          # deliberately loose: CI machines are shared
            end
        end
    end


    # GADGET-2 writes binary snapshots unless the parameter file says SnapFormat 3. Both binary
    # layouts are read through the same reader: SnapFormat 1 (blocks found by order and size) and
    # SnapFormat 2 (each block labelled). The writer below follows the GADGET-2 user guide, so the
    # files are what the code itself writes; the values are checked against what was written.
    @testset "GADGET-2 binary snapshots (SnapFormat 1 and 2)" begin
        bdir = mktempdir()
        # npart: 3 gas, 2 DM (mass in the header), 2 stars (per-particle masses)
        npart = [3, 2, 0, 0, 2, 0]; mt = [0.0, 1.5, 0.0, 0.0, 0.0, 0.0]
        pos = Float32[10 20 30 40 50 60 70; 11 21 31 41 51 61 71; 12 22 32 42 52 62 72]
        vel = Float32[1 2 3 4 5 6 7; -1 -2 -3 -4 -5 -6 -7; 0 0 0 0 0 0 0]
        ids = UInt32[101, 102, 103, 201, 202, 401, 402]
        mas = Float32[0.1, 0.2, 0.3, 0.7, 0.8]                       # gas, then stars
        u   = Float32[100, 200, 400]; rho = Float32[0.5, 1.0, 2.0]; hsml = Float32[3, 4, 5]
        ne  = Float32[1.1, 0.5, 0.0]; nh = Float32[0.0, 0.5, 1.0]

        # `cooling`, `stars` and `metals` are the header flags that announce optional blocks
        function write_gadget2(fn, npart_file, blocks; format=1, swap=false, cooling=0, stars=0,
                               metals=0, nfiles=1, npart_total=npart_file, masstable=mt,
                               time=1.0, z=0.0, om=0.0, ol=0.0)
            cv(x) = swap ? bswap(x) : x
            open(fn, "w") do io
                wint(v) = write(io, cv(Int32(v)))
                function record(label, bytes)
                    if format == 2
                        wint(8); write(io, rpad(label, 4)); wint(length(bytes) + 8); wint(8)
                    end
                    wint(length(bytes)); write(io, bytes); wint(length(bytes))
                end
                h = IOBuffer(); w(x) = write(h, cv(x))
                foreach(n -> w(Int32(n)), npart_file); foreach(m -> w(Float64(m)), masstable)
                w(time); w(z); w(Int32(stars)); w(Int32(0))               # time, z, sfr, feedback
                foreach(n -> w(UInt32(n)), npart_total)
                w(Int32(cooling)); w(Int32(nfiles)); w(100.0); w(om); w(ol); w(1.0)
                w(Int32(stars)); w(Int32(metals)); foreach(_ -> w(UInt32(0)), 1:6); w(Int32(0))
                write(h, zeros(UInt8, 256 - position(h)))
                record("HEAD", take!(h))
                for (label, a) in blocks
                    record(label, collect(reinterpret(UInt8, vec(cv.(a)))))
                end
            end
        end
        # Pair{String,Any}: each block keeps its own element type. A plain [..] literal lets
        # Julia 1.10 promote all blocks to one type and silently write the IDs as Float32.
        blocks = Pair{String,Any}["POS" => pos, "VEL" => vel, "ID" => ids, "MASS" => mas,
                  "U" => u, "RHO" => rho, "HSML" => hsml]
        function check(path, output)
            @test Mera.detect_simcode(path) == :gadget
            info = getinfo(output, path; verbose=false)
            @test info.simcode == "GADGET" && info.boxlen == 100.0
            @test :hsml in info.particles_variable_list && :T in info.particles_variable_list
            p = getparticles(info; verbose=false)
            @test getvar(p, :x) ≈ pos[1, :] && getvar(p, :vy) ≈ vel[2, :]
            @test getvar(p, :id) == ids && getvar(p, :family) == [0, 0, 0, 1, 1, 4, 4]
            @test getvar(p, :mass) ≈ [0.1, 0.2, 0.3, 1.5, 1.5, 0.7, 0.8]   # DM from the MassTable
            g = getparticles(info; families=[0], verbose=false)
            @test getvar(g, :rho) ≈ rho && getvar(g, :u) ≈ u && getvar(g, :hsml) ≈ hsml
            @test getvar(g, :volume) ≈ [0.1, 0.2, 0.3] ./ rho  rtol=1e-6      # stored as Float32
            return info, g
        end

        # SnapFormat 1, little endian, single precision, 32-bit IDs; a directory and a file path
        d1 = mkpath(joinpath(bdir, "f1")); write_gadget2(joinpath(d1, "snapshot_003"), npart, blocks)
        info1, g1 = check(d1, 3)
        check(joinpath(d1, "snapshot_003"), 3)

        # SnapFormat 2, big endian, double-precision positions, 64-bit IDs
        d2 = mkpath(joinpath(bdir, "f2"))
        blocks2 = Pair{String,Any}["POS" => Float64.(pos), "VEL" => vel, "ID" => UInt64.(ids), "MASS" => mas,
                   "U" => u, "RHO" => rho, "HSML" => hsml]
        write_gadget2(joinpath(d2, "snap_003"), npart, blocks2; format=2, swap=true)
        info2, g2 = check(d2, 3)
        @test getvar(g2, :T, :K) ≈ getvar(g1, :T, :K)                  # same physics either way

        # SnapFormat 2 labels make the order free and unknown blocks harmless
        d3 = mkpath(joinpath(bdir, "f3"))
        write_gadget2(joinpath(d3, "snapshot_003"), npart,
                      Pair{String,Any}["POS" => pos, "VEL" => vel, "ID" => ids, "MASS" => mas, "ACCE" => Float32.(pos),
                       "HSML" => hsml, "RHO" => rho, "U" => u]; format=2)
        check(d3, 3)

        # cooling runs add NE and NH between RHO and HSML (SnapFormat 1, found by the header flag)
        d4 = mkpath(joinpath(bdir, "f4"))
        write_gadget2(joinpath(d4, "snapshot_003"), npart,
                      Pair{String,Any}["POS" => pos, "VEL" => vel, "ID" => ids, "MASS" => mas,
                       "U" => u, "RHO" => rho, "NE" => ne, "NH" => nh, "HSML" => hsml]; cooling=1)
        info4, g4 = check(d4, 3)
        @test getvar(g4, :ne) ≈ ne && getvar(g4, :nh) ≈ nh
        γ = 5/3; XH = 0.76; μ = 4 ./ (1 .+ 3XH .+ 4XH .* ne)            # :T uses the electron abundance
        @test getvar(g4, :T, :K) ≈ (γ - 1) .* u .* info4.scale.T_mu .* μ

        # star formation adds SFR for the gas, AGE for the stars, Z for both and the potential
        sfr = Float32[0, 2, 3]; born = Float32[0.2, 0.4]; z = Float32[0.01, 0.02, 0.03, 0.04, 0.05]
        pot = Float32.(-1:-1:-7)
        for format in (1, 2)
            d = mktempdir()
            write_gadget2(joinpath(d, "snapshot_003"), npart,
                          Pair{String,Any}["POS" => pos, "VEL" => vel, "ID" => ids, "MASS" => mas,
                           "U" => u, "RHO" => rho, "NE" => ne, "NH" => nh, "HSML" => hsml, "SFR" => sfr,
                           "AGE" => born, "Z" => z, "POT" => pot];
                          format, cooling=1, stars=1, metals=1, time=0.5, z=1.0, om=0.3, ol=0.7)
            info = getinfo(3, d; verbose=false)
            gas, star = (getparticles(info; families=[t], verbose=false) for t in (0, 4))
            @test getvar(gas, :sfr) ≈ sfr && getvar(star, :aform) ≈ born
            @test getvar(gas, :metallicity) ≈ z[1:3] && getvar(star, :metallicity) ≈ z[4:5]
            # the file holds the potential in comoving coordinates, φ = φ_file / a
            @test getvar(gas, :gpot) ≈ 2 .* pot[1:3] && getvar(star, :gpot) ≈ 2 .* pot[6:7]
        end

        # a snapshot split over two files: snapshot_003.0 holds gas + DM, snapshot_003.1 the stars
        d5 = mkpath(joinpath(bdir, "f5"))
        write_gadget2(joinpath(d5, "snapshot_003.0"), [3, 2, 0, 0, 0, 0],
                      Pair{String,Any}["POS" => pos[:, 1:5], "VEL" => vel[:, 1:5], "ID" => ids[1:5], "MASS" => mas[1:3],
                       "U" => u, "RHO" => rho, "HSML" => hsml]; nfiles=2, npart_total=npart)
        write_gadget2(joinpath(d5, "snapshot_003.1"), [0, 0, 0, 0, 2, 0],
                      Pair{String,Any}["POS" => pos[:, 6:7], "VEL" => vel[:, 6:7], "ID" => ids[6:7], "MASS" => mas[4:5]];
                      nfiles=2, npart_total=npart)
        @test length(Mera._gadget_files(3, d5)) == 2
        check(d5, 3)

        # every mass in the header: no MASS block at all, and that is not an error
        d6 = mkpath(joinpath(bdir, "f6"))
        write_gadget2(joinpath(d6, "snapshot_000"), [0, 2, 0, 0, 0, 0],
                      Pair{String,Any}["POS" => pos[:, 4:5], "VEL" => vel[:, 4:5], "ID" => ids[4:5]])
        dm = getparticles(getinfo(0, d6; verbose=false); verbose=false)
        @test getvar(dm, :mass) == [1.5, 1.5] && getvar(dm, :id) == [201, 202]

        # an isolated run with more particles than one look at the positions reads: the box around
        # its origin is found from pieces of the file
        n7 = 5000; x7 = Float32.([1, 2, 3] .* 40 .* sin.(1:n7)')
        write_gadget2(joinpath(mkpath(joinpath(bdir, "f7")), "snapshot_000"), [0, n7, 0, 0, 0, 0],
                      Pair{String,Any}["POS" => x7, "VEL" => x7, "ID" => UInt32.(1:n7)]; swap=true)
        far = getparticles(getinfo(0, joinpath(bdir, "f7"); verbose=false); verbose=false)
        @test far.boxlen == 400 && getvar(far, :z; center=[:bc]) ≈ x7[3, :]

        # PartType5 in a cosmological binary run: SnapFormat 2 names a black hole block (BHMA),
        # SnapFormat 1 names nothing and type 5 is GADGET-2's boundary type
        n5 = [0, 2, 0, 0, 0, 1]; m5 = [0.0, 1.5, 0.0, 0.0, 0.0, 9.0]
        b5 = Pair{String,Any}["POS" => pos[:, 1:3], "VEL" => vel[:, 1:3], "ID" => ids[1:3]]
        cosmo = (masstable=m5, time=0.5, z=1.0, om=0.3, ol=0.7)
        for (fmt, extra, isdm) in ((2, Pair{String,Any}[], true),
                                   (2, Pair{String,Any}["BHMA" => Float32[0.1]], false),
                                   (1, Pair{String,Any}[], true))
            d5b = mktempdir()
            write_gadget2(joinpath(d5b, "snapshot_002"), n5, vcat(b5, extra); format=fmt, cosmo...)
            i5 = getinfo(2, d5b; verbose=false)
            @test (5 in Mera._gadget_family_codes(i5).dm) == isdm
            @test i5.part_info.Nsinks == (isdm ? 0 : 1)
        end

        # a binary snapshot has no units; a freely named parameter file beside it gives them,
        # but only when it is the only one: two candidates are not guessed between
        dp = mkpath(joinpath(bdir, "fp")); write_gadget2(joinpath(dp, "snapshot_003"), npart, blocks)
        write(joinpath(dp, "run.param"), "UnitLength_in_cm  3.085678e24  % Mpc/h\nUnitMass_in_g 1.989e43\n")
        @test getinfo(3, dp; verbose=false).unit_l ≈ 3.085678e24
        write(joinpath(dp, "other.param"), "UnitLength_in_cm  3.085678e21\n")
        @test getinfo(3, dp; verbose=false).unit_l ≈ 3.085678e21           # GADGET's default

        # a broken record marker is reported, not read as garbage
        bad = joinpath(mkpath(joinpath(bdir, "bad")), "snapshot_000")
        write_gadget2(bad, npart, blocks)
        bytes = read(bad); bytes[end] ⊻= 0xff; write(bad, bytes)
        @test_throws ErrorException Mera._gbin_scan(bad)

        # weighting=:sph uses the stored SPH smoothing length (half of it: GADGET's kernel ends
        # at h, Mera's at 2h). Mass is conserved for particles well inside the field.
        hs = Mera._sph_smoothing_lengths([:hsml, :volume], s -> s === :hsml ? Float64.(hsml) : [9.0, 9, 9], 0.1)
        @test hs ≈ 0.5 .* hsml
        sph = projection(g1, :sd, res=64, weighting=:sph, verbose=false, show_progress=false)
        @test sum(sph.maps[:sd]) * (info1.boxlen / 64)^2 ≈ msum(g1)
    end


    # Off-axis camera-frame velocities with weighting=:sph used to fail ("not a column of this
    # object"): the :sph branch only knew getvar quantities, while :vlos/:σlos are built from the
    # camera. With every particle moving the same way, the map must be that one velocity's
    # line-of-sight part everywhere, as the :mass branch gives, and the dispersion zero.
    @testset "off-axis :vlos / :σlos with weighting=:sph and :voronoi" begin
        fn = joinpath(dir, "snap_041.hdf5"); n = 60
        h5open(fn, "w") do f
            hg = attributes(create_group(f, "Header"))
            hg["BoxSize"] = 100.0; hg["NumPart_Total"] = UInt32[n, 0, 0, 0, 0, 0]; hg["MassTable"] = zeros(6)
            hg["Time"] = 1.0
            g0 = create_group(f, "PartType0")
            g0["Coordinates"] = 50 .+ 4 .* (rand(3, n) .- 0.5)
            g0["Velocities"]  = repeat([3.0, -2.0, 7.0], 1, n)
            g0["Masses"] = fill(1.0, n); g0["Density"] = fill(0.5, n); g0["InternalEnergy"] = fill(100.0, n)
            g0["ParticleIDs"] = collect(UInt32, 1:n)
        end
        gas = getparticles_gadget(getinfo_gadget(41, dir, verbose=false); families=[0], verbose=false)
        v = (inclination=30, azimuth=20, center=[0.5, 0.5, 0.5], range_unit=:standard,
             fov=0.05, fov_unit=:standard, res=200, verbose=false, show_progress=false)
        for w in (:mass, :sph, :voronoi)
            m  = projection(gas, :vlos; weighting=w, v...)
            sd = projection(gas, :sd;   weighting=w, v...).maps[:sd]
            expected = -sum([3.0, -2.0, 7.0] .* m.los)               # receding counts positive
            vals = m.maps[:vlos][sd .> 0]
            @test !isempty(vals) && all(isapprox.(vals, expected; atol=1e-8))
        end
        σ = filter(isfinite, projection(gas, :σlos; weighting=:sph, v...).maps[:σlos])
        @test !isempty(σ) && maximum(σ) < 1e-6
        @test_throws ArgumentError projection(gas, :σlos; weighting=:voronoi, v...)
    end

end
