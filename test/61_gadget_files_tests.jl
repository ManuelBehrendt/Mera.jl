# 61_gadget_files_tests.jl  --  what the GADGET reader makes of the files and headers it meets
# ==============================================================================
# The codes that share GADGET's layout differ in how they name files, where they keep units and
# cosmology, and what they leave out, and a wrong guess gives wrong numbers rather than an error.
# The files here are written by the test. The last testset reads the headers of real snapshots
# where they are present.
# ==============================================================================

import Mera.HDF5: h5open, create_group, attributes

# A GADGET-format file. `types` holds the datasets of every particle type, `groups` further groups of
# attributes; keywords are Header attributes, `nothing` leaves one of the usual ones out.
function _write_snapshot(fn, types; groups=(), header...)
    count_of(t) = haskey(types, t) ? last(size(first(values(types[t])))) : 0
    n = count_of.(0:5)
    attrs = merge((BoxSize=100.0, Time=1.0, MassTable=zeros(6), NumPart_ThisFile=Int32.(n),
                   NumPart_Total=UInt32.(n)), values(header))
    mkpath(dirname(fn))
    h5open(fn, "w") do f
        h = attributes(create_group(f, "Header"))
        for (k, v) in pairs(attrs); v === nothing || (h[string(k)] = v); end
        for (name, values_) in groups
            g = attributes(create_group(f, name))
            for (k, v) in values_; g[k] = v; end
        end
        for (t, sets) in types
            g = create_group(f, "PartType$t")
            for (k, v) in sets; g[k] = v; end
        end
    end
    return fn
end

# the datasets of particles at the positions x (3 × N), with the fields in `more`
function _particles(x; mass=1.0, more...)
    n = size(x, 2)
    sets = Dict{String,Any}("Coordinates" => x, "Velocities" => ones(Float32, 3, n),
                            "ParticleIDs" => UInt32.(1:n), "Masses" => fill(mass, n))
    return merge(sets, Dict{String,Any}(string(k) => v for (k, v) in more))
end
_gas(x; more...) = (n = size(x, 2); _particles(x; Density=fill(0.5, n), InternalEnergy=fill(100.0, n), more...))
_message(f) = try; f(); ""; catch e; sprint(showerror, e); end
_rows(info; kw...) = length(getparticles(info; verbose=false, show_progress=false, kw...).data)

@testset verbose=true "GADGET-format files: which one, whose units, which box" begin
    x3 = Float64[10 50 90; 10 50 90; 10 50 90]
    kpc, msol10, kms = 3.085678e21, 1.989e43, 1.0e5

    @testset "the output that was asked for, or an error that names those that are there" begin
        d = mktempdir()
        for (n, k) in ((3, 1), (4, 2)); _write_snapshot(joinpath(d, "snap_00$n.hdf5"), Dict(0 => _gas(x3[:, 1:k]))); end
        @test _rows(getinfo(4, d; verbose=false)) == 2
        @test occursin("no output 7 in $d; it holds output(s) 3, 4.", _message(() -> getinfo(7, d; verbose=false)))
        # any number of digits, as a number: output 5 is neither 15 nor 50
        d4 = mktempdir()
        for n in (5, 15, 50, 1005); _write_snapshot(joinpath(d4, "snap_$(lpad(n, 4, '0')).hdf5"), Dict(0 => _gas(rand(3, n)))); end
        @test [_rows(getinfo(n, d4; verbose=false)) for n in (5, 15, 50, 1005)] == [5, 15, 50, 1005]
        @test Mera._gadget_output_numbers(d4) == [5, 15, 50, 1005]
        # EAGLE writes the redshift behind the number, GIZMO runs may have numbers in the run's name
        @test Mera._gadget_number("snap_028_z000p000.3.hdf5") == 28
        @test Mera._gadget_number("snapshot_C01_400_063.0.hdf5") == 63
        @test Mera._gadget_number("snapshot_012") == 12 && Mera._gadget_number("snapshot_012.7") == 12
        @test Mera._gadget_number("ics.hdf5") === nothing
        # a single file without a number is that output, and a file path is read whatever its number
        d1 = mktempdir(); f1 = _write_snapshot(joinpath(d1, "galaxy.hdf5"), Dict(0 => _gas(x3)))
        @test _rows(getinfo(9, d1; verbose=false)) == 3 && _rows(getinfo(9, f1; verbose=false)) == 3
        @test Mera._gadget_output_numbers(joinpath(d, "snap_003.hdf5")) == [3]
        @test Mera._gadget_output_numbers(f1) == Int[] == Mera._gadget_output_numbers(joinpath(d, "nothing_here"))
        # chunk folders of any width; the run folder needs no files of its own
        dc = mktempdir()
        for n in (7, 12); _write_snapshot(joinpath(dc, "snapdir_$(lpad(n, 4, '0'))", "snapshot_$(lpad(n, 4, '0')).0.hdf5"), Dict(0 => _gas(rand(3, n)))); end
        @test Mera.detect_simcode(dc) == :gadget && Mera._gadget_output_numbers(dc) == [7, 12]
        @test _rows(getinfo(12, dc; verbose=false)) == 12
        @test occursin("it holds output(s) 7, 12.", _message(() -> getinfo(8, dc; verbose=false)))
    end

    @testset "other files beside the snapshot" begin
        d = mktempdir()
        _write_snapshot(joinpath(d, "snap_002.hdf5"), Dict(0 => _gas(x3)))
        # a table with the same number, a catalogue, initial conditions, a snapshot under another name
        h5open(f -> (f["table"] = [1.0]), joinpath(d, "cooling_002.hdf5"), "w")
        h5open(f -> attributes(create_group(f, "Header"))["Ngroups_Total"] = 0, joinpath(d, "fof_tab_002.hdf5"), "w")
        _write_snapshot(joinpath(d, "ics_000.hdf5"), Dict(0 => _gas(x3[:, 1:1])))
        @test Mera.detect_simcode(d) == :gadget
        @test Mera._gadget_files(2, d) == [joinpath(d, "snap_002.hdf5")]
        @test Mera._gadget_output_numbers(d) == [2]                       # the initial conditions are none
        _write_snapshot(joinpath(d, "restart_002.hdf5"), Dict(0 => _gas(x3[:, 1:1])))
        said = capture_stdout(() -> getinfo(2, d))
        @test occursin("output 2 has 2 files: snap_002.hdf5, restart_002.hdf5. Reading snap_002.hdf5", said)
        # chunks and a whole file of one name: the chunks are read
        for k in 0:1; _write_snapshot(joinpath(d, "snap_002.$k.hdf5"), Dict(0 => _gas(x3[:, 1:2])); NumPart_Total=UInt32[4, 0, 0, 0, 0, 0], NumFilesPerSnapshot=2); end
        @test Mera._gadget_files(2, d) == joinpath.(d, ["snap_002.0.hdf5", "snap_002.1.hdf5"])
        @test _rows(getinfo(2, d; verbose=false)) == 4
        # a file with the number that cannot be read is named
        bad = mktempdir(); write(joinpath(bad, "snap_001.hdf5"), "no HDF5"); _write_snapshot(joinpath(bad, "snap_002.hdf5"), Dict(0 => _gas(x3)))
        @test occursin("snap_001.hdf5 has this number, but is no snapshot", _message(() -> getinfo(1, bad; code=:gadget, verbose=false)))
        @test occursin("is no snapshot that Mera can open", _message(() -> Mera.getinfo_gadget(1, joinpath(bad, "snap_001.hdf5"))))
        @test occursin("neither a snapshot file nor a directory", _message(() -> Mera.getinfo_gadget(1, joinpath(bad, "nowhere"))))
        # a folder of other HDF5 files is no GADGET run, however many there are
        other = mktempdir()
        for k in 1:5; h5open(f -> (f["x"] = [k]), joinpath(other, "plot_$k.hdf5"), "w"); end
        @test !Mera._is_gadget_run(other) && !Mera._is_gadget_run(joinpath(other, "nowhere"))
    end

    @testset "GIZMO: its own header names, h divided out, the field in Gauss" begin
        # the header GIZMO writes since November 2020 (io.c of the public code)
        header = (Time=0.5, Redshift=1.0, ComovingIntegrationOn=Int32(1), Omega_Matter=0.3, Omega_Lambda=0.6,
                  Omega_Baryon=0.05, Omega_Radiation=0.0, HubbleParam=0.7, GIZMO_version=Int32(2022),
                  UnitLength_In_CGS=kpc / 0.7, UnitMass_In_CGS=msol10 / 0.7, UnitVelocity_In_CGS=kms,
                  Compile_Config_Options="HYDRO_MESHLESS_FINITE_MASS # the solver\nMAGNETIC\nEOS_GAMMA=(7.0/5.0)\nPMGRID=512\nCOOLING")
        gas = _gas(x3; MagneticField=fill(2e-6, 3, 3), KernelMaxRadius=[3.0, 4.0, 5.0], MachNumber=[1.0, 2.0, 3.0],
                   Metallicity=[0.02 0.01 0.03; 0.5 0.5 0.5])
        d = mktempdir(); _write_snapshot(joinpath(d, "snapshot_005.hdf5"), Dict(0 => gas); header...)
        info = getinfo(5, d; verbose=false)
        @test info.simcode == "GIZMO" && iscosmological(info) && info.aexp == 0.5
        @test info.unit_l ≈ kpc * 0.5 / 0.7 && info.unit_m ≈ msol10 / 0.7
        @test (info.omega_m, info.omega_l, info.omega_b) == (0.3, 0.6, 0.05) && info.omega_k ≈ 0.1
        @test info.gamma ≈ 7/5
        p = getparticles(info; verbose=false)
        @test getvar(p, :bx, :muG) ≈ fill(2.0, 3)                        # physical, not comoving
        @test getvar(p, :hsml) == [3, 4, 5] && getvar(p, :mach) == [1, 2, 3]
        @test getvar(p, :metallicity) == [0.02, 0.01, 0.03]
        @test configflags(info) == ["COOLING", "EOS_GAMMA", "HYDRO_MESHLESS_FINITE_MASS", "MAGNETIC", "PMGRID"]
        s = simulationrecord(info)["physics"]["summary"]
        @test s["hydro"]["method"] == "meshless finite mass" && s["mhd"] === true && s["cooling"] === true
        @test s["gravity"]["pm_grid"] == 512 && s["star_formation"] === false
        # the unit of the field in the file: in the header of the newest versions, else in the parameter file
        d2 = mktempdir(); _write_snapshot(joinpath(d2, "snapshot_005.hdf5"), Dict(0 => gas); header..., UnitMagneticField_In_Gauss=1e-6)
        @test getvar(getparticles(getinfo(5, d2; verbose=false); verbose=false), :bx, :muG) ≈ fill(2e-6, 3)
        write(joinpath(d, "run.param"), "UnitLength_in_cm 1.0\nUnitMagneticField_in_gauss 1e-3 % mG\n")
        @test getvar(getparticles(getinfo(5, d; verbose=false); verbose=false), :bx, :muG) ≈ fill(2e-3, 3)
        # older files have GADGET's header, and are known by datasets that only GIZMO writes
        d3 = mktempdir()
        _write_snapshot(joinpath(d3, "snapshot_001.hdf5"), Dict(0 => _gas(x3; ParticleIDGenerationNumber=UInt32[0, 0, 0], MagneticField=fill(1e-6, 3, 3))))
        @test (i = getinfo(1, d3; verbose=false); i.simcode == "GIZMO" && getvar(getparticles(i; verbose=false), :by, :muG) ≈ ones(3))
        # its catalogue does not give the order of the particles
        @test occursin("GIZMO does not store its particles group by group", _message(() -> getparticles(info; halo=0, verbose=false)))
    end

    @testset "EAGLE and OWLS: names in the singular, numbered options, the scale factor" begin
        # like the public EAGLE snapshots: Velocity and Mass, a Config of numbered lines, units in `Units`
        a, h, mpc = 0.5, 0.6777, 3.085678e24
        cosmology = (Omega0=0.307, OmegaLambda=0.693, HubbleParam=h, Redshift=1 / a - 1, BoxSize=100.0)
        units = Dict("UnitLength_in_cm" => mpc, "UnitMass_in_g" => msol10, "UnitVelocity_in_cm_per_s" => kms)
        singular(sets) = Dict{String,Any}(get(Dict("Velocities" => "Velocity", "Masses" => "Mass"), k, k) => v for (k, v) in sets)
        gas = singular(_gas(x3; Temperature=fill(2.0e4, 3), mass=2.0))
        stars = singular(_particles(x3; mass=1.0, StellarFormationTime=fill(0.4, 3), InitialMass=fill(1.5, 3)))
        config = Dict("Config_option_000" => "PERIODIC ", "Config_option_001" => "PMGRID 512", "SVN_Version" => "1")
        run = mktempdir()
        _write_snapshot(joinpath(run, "snapshot_012_z001p000", "snap_012_z001p000.hdf5"), Dict(0 => gas, 4 => stars);
                        groups=("Config" => config, "Units" => units), Time=a, ExpansionFactor=a, cosmology...)
        info = getinfo(12, run; verbose=false)
        @test info.simcode == "GADGET"                             # a Config group alone is no sign of AREPO
        @test iscosmological(info) && info.aexp == a && info.unit_l ≈ mpc * a / h && info.gamma ≈ 5/3
        @test Mera._gadget_options(h5open(first(Mera._gadget_files(12, run)))) == Dict("PERIODIC" => "", "PMGRID" => "512")
        p = getparticles(info; verbose=false, show_progress=false)
        @test getvar(p, :mass) == [2, 2, 2, 1, 1, 1] && all(getvar(p, :vx) .≈ sqrt(a))      # peculiar velocities
        @test getvar(p, :temp)[1:3] == fill(2.0e4, 3) && getvar(p, :minit)[4:6] == fill(1.5, 3)
        @test getvar(p, :u)[1:3] == fill(100.0, 3)
        # :temp is in K as the file has it: :K, :SI and :cgs change nothing, a unit of another kind is an error
        @test all(u -> isequal(getvar(p, :temp, u), getvar(p, :temp)), (:K, :SI, :cgs))
        @test_throws "is in K already" getvar(p, :temp, :km_s)
        si, cgs = (getvar(p, [:rho, :u, :minit], system) for system in (:SI, :cgs))
        @test si[:u][1] ≈ 100 * info.scale.m_s^2 && cgs[:u][1] ≈ 100 * info.scale.cm_s^2
        @test si[:minit][4] ≈ 1.5 * info.unit_m / 1e3 && cgs[:minit][4] ≈ 1.5 * info.unit_m
        @test isequal(si[:rho], getvar(p, :rho, :kg_m3)) && isequal(cgs[:rho], getvar(p, :rho, :g_cm3))
        side = info.boxlen * getunit(info, :length, :SI)
        half = getparticles(info; xrange=[0, side / 2], range_unit=:SI, verbose=false, show_progress=false)
        @test isequal(getvar(half, :x), filter(<=(info.boxlen / 2), getvar(p, :x)))
        # OWLS: no Time in the Header, and an InternalEnergy with a power of the scale factor in it
        owls = mktempdir()
        fn = _write_snapshot(joinpath(owls, "snap_012.hdf5"), Dict(0 => gas); groups=("Units" => units,), Time=nothing,
                             Time_GYR=5.9, ExpansionFactor=a, cosmology...)
        h5open(f -> (attributes(f["PartType0/InternalEnergy"])["aexp-scale-exponent"] = -2.0f0), fn, "r+")
        info = getinfo(12, owls; verbose=false)
        @test iscosmological(info) && info.aexp == a && info.unit_l ≈ mpc * a / h
        @test getvar(getparticles(info; verbose=false), :u) ≈ fill(100.0 / a^2, 3)
    end

    @testset "SWIFT writes another layout, and says so" begin
        d = mktempdir()
        _write_snapshot(joinpath(d, "snap_0001.hdf5"), Dict(0 => _gas(x3)); BoxSize=[100.0, 100.0, 100.0], Code="SWIFT")
        @test occursin("snap_0001.hdf5 is a SWIFT snapshot", _message(() -> getinfo(1, d; verbose=false)))
        _write_snapshot(joinpath(d, "snap_0002.hdf5"), Dict(0 => _gas(x3)); groups=("Units" => ("Unit length in cgs (U_L)" => 1.0,),))
        @test occursin("is a SWIFT snapshot", _message(() -> getinfo(2, d; verbose=false)))
    end

    @testset "cosmological or not" begin
        d = mktempdir(); n = 0
        read_as(; groups=(), header...) = (n += 1; _write_snapshot(joinpath(d, "snap_$(lpad(n, 3, '0')).hdf5"), Dict(0 => _gas(x3)); groups=groups, header...);
                                           getinfo(n, d; verbose=false))
        cosmo = (Omega0=0.3, OmegaLambda=0.7, HubbleParam=0.7)
        @test iscosmological(read_as(; cosmo..., Time=0.25, Redshift=3.0))
        @test iscosmological(read_as(; cosmo..., Time=0.25))                      # no redshift to compare with
        # an isolated run whose parameter file keeps the density parameters: Time is a time
        iso = read_as(; cosmo..., Time=2.5, Redshift=0.0, UnitLength_in_cm=kpc)
        @test !iscosmological(iso) && iso.aexp == 1 && iso.unit_l ≈ kpc / 0.7 && iso.omega_l == 0
        @test occursin("is no scale factor", capture_stdout(() -> getinfo(3, d)))
        # where the run says it itself, that decides
        @test !iscosmological(read_as(; cosmo..., Time=1.0, Redshift=0.0, groups=("Parameters" => ("ComovingIntegrationOn" => 0,),)))
        @test iscosmological(read_as(; cosmo..., Time=1.0, Redshift=0.0, groups=("Parameters" => ("ComovingIntegrationOn" => 1,),)))
        open_universe = read_as(; Omega0=0.3, OmegaLambda=0.0, HubbleParam=0.7, Time=0.5, Redshift=1.0)
        @test open_universe.omega_k ≈ 0.7
    end

    @testset "runs without a box: a cube around their origin" begin
        d = mktempdir()
        x = Float64[-50 0 30; -20 0 40; 10 0 -45]                                 # reach 50
        _write_snapshot(joinpath(d, "snap_000.hdf5"), Dict(0 => _gas(x)); BoxSize=0.0, UnitLength_in_cm=kpc)
        _write_snapshot(joinpath(d, "snap_001.hdf5"), Dict(0 => _gas(x)); BoxSize=40.0)
        info = getinfo(0, d; verbose=false)
        @test info.boxlen == 128                                                  # 2 × 50 fits, a power of two
        p = getparticles(info; verbose=false)
        @test getvar(p, :x) == x[1, :] .+ 64 && getvar(p, :x; center=[:bc]) == x[1, :]
        r = sqrt.(vec(sum(abs2, x; dims=1)))
        @test getvar(p, :r_sphere; center=[:bc]) ≈ r
        @test msum(subregion(p, :sphere; radius=1.0, center=[:bc], range_unit=:kpc, verbose=false)) ≈ 1
        # a window around the origin while reading, and a map of everything
        near = getparticles(info; xrange=[-40, 40], yrange=[-30, 45], zrange=[-50, 20], center=[:bc], range_unit=:kpc, verbose=false)
        @test getvar(near, :id) == [2, 3]
        @test sum(projection(p, :mass; mode=:sum, weighting=:mass, res=16, verbose=false, show_progress=false).maps[:mass]) ≈ 3
        said = capture_stdout(() -> getinfo(0, d))
        @test occursin("no box of its own: Mera's box is a cube around the origin", said) && occursin("count from -64.0", said)
        # a BoxSize the run does not use
        @test getinfo(1, d; verbose=false).boxlen == 160 && occursin("its particles around 0", capture_stdout(() -> getinfo(1, d)))
        # particles beyond the box on one side only: a larger box from 0 on
        far = _write_snapshot(joinpath(d, "snap_002.hdf5"), Dict(1 => _particles(Float64[10 90 250; 10 20 30; 10 20 30])))
        @test getinfo(2, d; verbose=false).boxlen == 400
        @test getvar(getparticles(getinfo(2, d; verbose=false); verbose=false), :x) == [10, 90, 250]
        @test occursin("reaches beyond its BoxSize of 100.0", capture_stdout(() -> getinfo(2, d)))
        # AREPO's LONG_X stretches the domain along one axis; the box is the cube around it
        _write_snapshot(joinpath(d, "snap_003.hdf5"), Dict(0 => _gas(Float64[10 390; 10 90; 10 90])); groups=("Config" => ("LONG_X" => 4.0,),))
        @test getinfo(3, d; verbose=false).boxlen == 400
        # one stray particle among many does not move the box: it is reported
        stray = hcat(rand(3, 199) .* 100, [-1.0, 50.0, 50.0])
        _write_snapshot(joinpath(d, "snap_004.hdf5"), Dict(1 => _particles(stray)))
        info4 = getinfo(4, d; verbose=false)
        @test info4.boxlen == 100
        @test occursin("1 of 200 particles lie outside the box", capture_stdout(() -> getparticles(info4)))
    end

    @testset "the adiabatic index" begin
        d = mktempdir(); config(options...) = ("Config" => options,)
        _write_snapshot(joinpath(d, "snap_000.hdf5"), Dict(0 => _gas(x3)))
        _write_snapshot(joinpath(d, "snap_001.hdf5"), Dict(0 => _gas(x3)); groups=config("GAMMA" => 1.4))
        _write_snapshot(joinpath(d, "snap_002.hdf5"), Dict(0 => _gas(x3)); groups=config("VORONOI" => ""))
        _write_snapshot(joinpath(d, "snap_003.hdf5"), Dict(0 => _gas(x3)); groups=("Config" => ("ISOTHERM_EQS" => "",), "Parameters" => ("IsoSoundSpeed" => 0.2,)))
        @test [getinfo(n, d; verbose=false).gamma for n in 0:3] ≈ [5/3, 1.4, 5/3, 1]
        @test getinfo(0, d; gamma=1.1, verbose=false).gamma == 1.1
        # only a file that does not tell is worth a line
        said(n; kw...) = occursin("does not record the adiabatic index", capture_stdout(() -> getinfo(n, d; kw...)))
        @test said(0) && !said(0; gamma=1.1) && !said(1) && !said(2)
        # isothermal AREPO runs leave the energy in the file alone
        @test getvar(getparticles(getinfo(3, d; verbose=false); verbose=false), :u) ≈ fill(0.04, 3)
    end

    @testset "what the particle types are" begin
        # PartType3 of IllustrisTNG holds tracers: no positions, no mass, no matter
        d = mktempdir()
        types = Dict(0 => _gas(x3), 1 => _particles(x3), 3 => Dict{String,Any}("ParentID" => UInt32[1, 2], "TracerID" => UInt32[1, 2]),
                     5 => _particles(x3[:, 1:1]; BH_Mass=[1.0]))
        _write_snapshot(joinpath(d, "snap_000.hdf5"), types; Omega0=0.3, OmegaLambda=0.7, groups=("Config" => ("TRACER_MC" => "",),))
        said = capture_stdout(() -> getinfo(0, d))
        info = getinfo(0, d; verbose=false); census = info.part_info
        @test (census.Npart, census.Ndm, census.Nsinks, census.gas_tracer) == (7, 3, 1, 2)
        @test occursin("3 gas cells (Voronoi), 3 halo/DM, 2 tracers without positions (3), 1 bndry/BH", said)
        @test _rows(info) == 7
        @test occursin("PartType3 holds tracers without positions", capture_stdout(() -> getparticles(info; families=[3])))
        @test_throws ArgumentError getparticles(info; families=[6], verbose=false)
        # a zoom whose first chunk holds only gas: the fields of the others still count
        dz = mktempdir(); total = (NumPart_Total=UInt32[3, 3, 0, 0, 2, 0], NumFilesPerSnapshot=2, Omega0=0.3, OmegaLambda=0.7, Time=0.5)
        _write_snapshot(joinpath(dz, "snap_001.0.hdf5"), Dict(0 => _gas(x3)); total...)
        _write_snapshot(joinpath(dz, "snap_001.1.hdf5"), Dict(1 => _particles(x3; Potential=[1.0, 2.0, 3.0]),
            4 => _particles(x3[:, 1:2]; GFM_Metallicity=[0.1, 0.2], GFM_StellarFormationTime=[0.3, 0.4])); total...)
        zoom = getinfo(1, dz; verbose=false)
        @test issubset((:aform, :age, :zform, :metallicity, :gpot), zoom.particles_variable_list)
        p = getparticles(zoom; families=[1, 4], verbose=false)
        @test getvar(p, :gpot)[1:3] ≈ [2, 4, 6] && all(in(propertynames(p.data.columns)), (:metallicity, :aform))
        @test Mera.select(p.data, :metallicity)[4:5] == [0.1, 0.2]
    end

    @testset "files that leave something out" begin
        d = mktempdir(); sets = delete!(delete!(delete!(_particles(x3), "Velocities"), "ParticleIDs"), "Masses")
        _write_snapshot(joinpath(d, "snap_000.hdf5"), Dict(4 => sets))
        info = getinfo(0, d; verbose=false); local p
        said = capture_stdout(() -> (p = getparticles(info)))
        @test occursin("PartType4 of this snapshot has no Velocities, Masses, ParticleIDs", said)
        @test all(isnan, Mera.select(p.data, :vx)) && all(isnan, Mera.select(p.data, :mass)) && all(iszero, getvar(p, :id))
        # a column asked for that the types do not store
        @test_logs (:warn, r":rho, :volume requested") match_mode=:any getparticles(info; vars=[:rho, :volume], verbose=false)
        # ids above 2^63 only stand for themselves
        big = _particles(x3); big["ParticleIDs"] = UInt64[1, 2^40, typemax(UInt64)]
        _write_snapshot(joinpath(d, "snap_001.hdf5"), Dict(1 => big))
        @test getvar(getparticles(getinfo(1, d; verbose=false); verbose=false), :id) == [1, 2^40, -1]
        # a cutout of the Illustris/TNG web service: no totals, the run in SimulationName
        _write_snapshot(joinpath(d, "snap_002.hdf5"), Dict(4 => _particles(x3)); NumPart_Total=nothing, SimulationName="L35n2160TNG")
        cut = getinfo(2, d; verbose=false)
        @test cut.simcode == "AREPO" && cut.part_info.Npart == 3 && _rows(cut) == 3
    end

    @testset "halo= needs every chunk and the right catalogue" begin
        d = mktempdir(); n = 3
        for k in 0:2
            _write_snapshot(joinpath(d, "snapdir_004", "snap_004.$k.hdf5"), Dict(1 => _particles(x3 .+ k)); NumFilesPerSnapshot=3, NumPart_Total=UInt32[0, 9, 0, 0, 0, 0])
        end
        lengths(v) = permutedims(hcat(zeros(Int32, length(v)), Int32.(v), zeros(Int32, length(v), 4)))
        catalogue(v) = (mkpath(joinpath(d, "groups_004"));
            h5open(joinpath(d, "groups_004", "fof_subhalo_tab_004.0.hdf5"), "w") do f
                h = attributes(create_group(f, "Header")); h["Ngroups_Total"] = Int32(length(v)); h["Ngroups_ThisFile"] = Int32(length(v))
                h["BoxSize"] = 100.0; h["Time"] = 1.0
                create_group(f, "Group")["GroupLenType"] = lengths(v)
            end)
        catalogue([4, 3]); info = getinfo(4, d; verbose=false)
        load(halo) = getvar(getparticles(info; halo=halo, verbose=false, show_progress=false), :x)
        @test load(0) == [10, 50, 90, 11] && load(1) == [51, 91, 12]              # across the chunks
        @test _rows(info; halo=0, xrange=[0, 0.5], yrange=[0, 0.5], zrange=[0, 0.5]) == 3
        catalogue([4, 9]);  @test occursin("holds only 5 particles of FoF group 1", _message(() -> load(1)))
        catalogue([4, 3]); mv(joinpath(d, "snapdir_004", "snap_004.1.hdf5"), joinpath(d, "snap_004.1.elsewhere"))
        @test occursin("at least one of them is missing", @test_logs (:warn, r"expects 3") match_mode=:any _message(() -> (getinfo(4, d; verbose=false); load(0))))
    end

    @testset "a catalogue without a snapshot, or without units of its own" begin
        d = mktempdir()
        cat_file(fn; groups=(), header...) = h5open(fn, "w") do f
            h = attributes(create_group(f, "Header"))
            for (k, v) in pairs((BoxSize=100.0, Time=0.5, Redshift=1.0, Omega0=0.3, OmegaLambda=0.7, HubbleParam=0.7, Ngroups_Total=Int32(0), header...)); h[string(k)] = v; end
            for (name, attrs) in groups; g = attributes(create_group(f, name)); for (k, v) in attrs; g[k] = v; end; end
        end
        cat_file(joinpath(d, "fof_subhalo_tab_003.hdf5"); groups=("Parameters" => ("UnitLength_in_cm" => 1e3kpc, "UnitMass_in_g" => msol10, "UnitVelocity_in_cm_per_s" => kms),))
        cat_file(joinpath(d, "fof_subhalo_tab_004.hdf5"))
        @test groupinfo(d, 3; verbose=false).unit_l ≈ 1e3kpc * 0.5 / 0.7
        @test groupinfo(d, 4; verbose=false).unit_l ≈ kpc * 0.5 / 0.7             # GADGET's default, and said
        @test occursin("records units; using GADGET's defaults", capture_stdout(() -> groupinfo(d, 4)))
        # the snapshot of the same output knows them
        _write_snapshot(joinpath(d, "snap_004.hdf5"), Dict(1 => _particles(x3)); UnitLength_in_cm=1e3kpc, UnitMass_in_g=msol10, UnitVelocity_in_cm_per_s=kms)
        @test groupinfo(d, 4; verbose=false).unit_l ≈ 1e3kpc * 0.5 / 0.7
        @test groupinfo(d, 4; verbose=false).simcode == "AREPO"
        # a number that is not there: those that are, instead of any catalogue
        @test occursin("where it finds those of output(s) 3, 4.", _message(() -> groupinfo(d, 9; verbose=false)))
    end

    @testset "what getinfo prints" begin
        d = mktempdir()
        for k in 0:1; _write_snapshot(joinpath(d, "snapdir_001", "snap_001.$k.hdf5"), Dict(0 => _gas(x3), 4 => _particles(x3)); NumFilesPerSnapshot=2,
            NumPart_Total=UInt32[6, 0, 0, 0, 6, 0], Redshift=1.0, Time=0.5, Omega0=0.3, OmegaLambda=0.7, groups=("Config" => ("VORONOI" => "",),)); end
        write(joinpath(d, "sfr.txt"), "0.5 0 0 0 0\n")
        mkpath(joinpath(d, "groups_001")); h5open(f -> attributes(create_group(f, "Header"))["Ngroups_Total"] = Int32(5), joinpath(d, "groups_001", "fof_subhalo_tab_001.0.hdf5"), "w")
        said = capture_stdout(() -> getinfo(1, d))
        for line in ("Code: AREPO", "output: 1  time: 0.5  redshift: 1.0", "boxlen = 100.0", "snapshot chunks: 2",
                     "cells/particles: 6 gas cells (Voronoi), 6 stars  (total 12)", "gas is PartType0",
                     "group catalogue: 1 file(s), 5 FoF groups", "run-time logs: 1 file(s) (sfr)")
            @test occursin(line, said)
        end
        @test isempty(capture_stdout(() -> getinfo(1, d; verbose=false)))
    end

    @testset "real headers (data-backed)" begin
        arepo = joinpath(SIMULATION_PATH, "AREPO")
        tng, camels = joinpath(arepo, "TNG50-4", "snapdir_033"), joinpath(arepo, "camels_GZ28_499", "snapdir_024")
        cutout = joinpath(arepo, "illustris3_cutout", "cutout_halo100_stars.hdf5")
        if isdir(tng)
            c = getinfo(33, tng; verbose=false).part_info                         # as many tracers as dark matter
            @test c.gas_tracer == c.Ndm == 270^3
        else
            @test_skip "TNG50-4 fixture not present"
        end
        if isdir(camels)                                                          # chunk 0 holds no stars
            @test issubset((:aform, :minit, :age), getinfo(24, camels; verbose=false).particles_variable_list)
        else
            @test_skip "CAMELS fixture not present"
        end
        if isfile(cutout)
            info = getinfo(135, cutout; verbose=false)
            @test info.simcode == "AREPO" && info.part_info.Nstars == 11 && _rows(info) == 11
        else
            @test_skip "Illustris cutout not present"
        end
    end
end
