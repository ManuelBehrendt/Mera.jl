# ====================================================================================
# AMReX / Quokka frontend tests
#
# Tier: SYNTHETIC (see test/README or docs — the fixture is written by
# test/fixtures_amrex.jl, byte-for-byte in AMReX's own plotfile format). Nothing here
# needs a downloaded dataset, so it runs in CI.
#
# What is pinned, and why:
#   • the container parse — Header, Cell_H, the FAB preamble, the per-FAB min/max tables;
#   • the GEOMETRY mapping, which is the part with no second chance: a non-cubic domain
#     that does not start at the origin, padded to Mera's enclosing cube, with cx/cy/cz on
#     the level lattice. Every cell's value is an analytic function of its centre, so a
#     one-cell offset anywhere shows up as a value mismatch, not as a subtle bias;
#   • LEAF EXTRACTION across two levels — the covered coarse cells must be dropped exactly
#     once, which the tests check as a volume identity (Σ cell volumes == domain volume)
#     rather than a cell count, because that is the property analysis actually depends on;
#   • `vars=` column selection returning the same numbers as a full read;
#   • the load-time window agreeing cell-for-cell with the same cut applied afterwards;
#   • the AMReX particle record layout, including the base id/cpu components, which newer
#     checkpoint containers (and Castro's plotfiles) pack into 64 bits.
# ====================================================================================

using Mera, Test
# The fixture writer is shared with the other AMReX test files; `runtests.jl` runs them
# all in one session, and a second `include` would redefine its structs.
isdefined(@__MODULE__, :write_amrex_plotfile) || include("fixtures_amrex.jl")

# Analytic fields. `dens` is linear in x so a shifted cx shows up immediately; the
# momenta encode the other two axes for the same reason.
_dens(x, y, z) = 1.0 + x
_val(name, x, y, z) =
    name == "density"  ? _dens(x, y, z) :
    name == "xmom"     ? _dens(x, y, z) * (10.0 + x) :
    name == "ymom"     ? _dens(x, y, z) * (20.0 + y) :
    name == "zmom"     ? _dens(x, y, z) * (30.0 + z) :
    name == "rho_e"    ? 3.0 + x + y + z :
    error("unexpected component $name")

# Quokka spelling of the same data, so the two layers can be checked against each other.
_qval(name, x, y, z) =
    name == "gasDensity"        ? _dens(x, y, z) :
    name == "x-GasMomentum"     ? _dens(x, y, z) * (10.0 + x) :
    name == "y-GasMomentum"     ? _dens(x, y, z) * (20.0 + y) :
    name == "z-GasMomentum"     ? _dens(x, y, z) * (30.0 + z) :
    name == "gasInternalEnergy" ? 3.0 + x + y + z :
    error("unexpected component $name")

const _AMREX_FIELDS = ["density", "xmom", "ymom", "zmom", "rho_e"]

# A two-level fixture on a deliberately awkward domain:
#   16×8×32 base cells  → non-cubic, so Mera pads to a 32³ cube (levelmin = 5)
#   domain_lo ≠ 0       → Mera coordinates are offset from physical ones
#   level 1 refines the index box (8,2,8)…(15,5,23) by 2
function _make_fixture(dir; quokka::Bool=false, kw...)
    l0 = AMReXTestLevel([((0,0,0), (7,7,31)), ((8,0,0), (15,7,31))], (0,0,0), (15,7,31))
    l1 = AMReXTestLevel([((16,4,16), (31,11,47))], (0,0,0), (31,15,63))
    fields = quokka ? ["gasDensity", "x-GasMomentum", "y-GasMomentum", "z-GasMomentum",
                       "gasInternalEnergy"] : _AMREX_FIELDS
    meta = quokka ? _QUOKKA_FIXTURE_METADATA : nothing
    write_amrex_plotfile(dir, fields, [l0, l1];
                         domain_lo=(-1.0, 2.0, 0.0), domain_hi=(3.0, 4.0, 8.0),
                         time=1.25, ref_ratio=[2],
                         value=(quokka ? _qval : _val), metadata=meta, kw...)
    return dir
end

# what a call prints
_amrex_printed(f) = mktemp() do path, io
    redirect_stdout(f, io); close(io); read(path, String)
end

# Physical cell centre of a Mera row, undoing the domain offset.
_centre(info, cx, cy, cz, lvl) = begin
    dlo, _ = amrex_domain(info)
    s = info.boxlen / 2.0^lvl
    ((cx - 0.5) * s + dlo[1], (cy - 0.5) * s + dlo[2], (cz - 0.5) * s + dlo[3])
end

@testset "AMReX / Quokka frontend" begin
    tmp = mktempdir()

    @testset "plotfile discovery and detection" begin
        run1 = joinpath(tmp, "run"); mkpath(run1)
        _make_fixture(joinpath(run1, "plt00042"))
        _make_fixture(joinpath(run1, "plt00100"))
        @test Mera.detect_simcode(run1) === :amrex
        @test amrex_output_numbers(run1) == [42, 100]
        @test basename(amrex_plotfile(42, run1)) == "plt00042"
        # the plotfile directory itself is accepted, whatever its number
        @test amrex_plotfile(0, joinpath(run1, "plt00042")) == abspath(joinpath(run1, "plt00042"))
        @test amrex_output_numbers(joinpath(run1, "plt00042")) == [42]
        @test amrex_output_numbers(joinpath(run1, "plt00042", "")) == [42]      # with a separator at the end
        # a missing one is an error that names those that are there
        @test_throws "no output 7 in $run1; it holds output(s) 42, 100" amrex_plotfile(7, run1)
        # neither a plotfile that AMReX has renamed nor an unfinished one counts
        mkpath(joinpath(run1, "plt00042.old.0012345")); mkpath(joinpath(run1, "plt00200", "Level_0"))
        write(joinpath(run1, "plt00200", "Header"), "")
        @test amrex_output_numbers(run1) == [42, 100]
        @test_throws "plt00200 is not a complete plotfile" amrex_plotfile(200, run1)
        @test_throws "is not a directory" amrex_plotfile(1, joinpath(run1, "nothing_here"))
        @test isempty(amrex_output_numbers(joinpath(run1, "nothing_here")))

        # metadata.yaml is what distinguishes a Quokka run — and it must win the race
        # against the generic reader, or the units would be silently dropped.
        qrun = joinpath(tmp, "qrun"); mkpath(qrun)
        _make_fixture(joinpath(qrun, "plt00042"); quokka=true)
        @test Mera.detect_simcode(qrun) === :quokka
    end

    plotdir = _make_fixture(joinpath(tmp, "plt00007"))

    @testset "header, geometry and the padded cube" begin
        pf = read_amrex_header(plotdir)
        @test pf.ndim == 3 && pf.finest_level == 1 && pf.ref_ratio == [2]
        @test pf.fields == _AMREX_FIELDS
        @test pf.time == 1.25
        @test length(pf.levels[1].boxes) == 2 && length(pf.levels[2].boxes) == 1

        info = getinfo_amrex(7, plotdir; verbose=false)
        @test info.simcode == "AMReX"
        @test info.levelmin == 5 && info.levelmax == 6          # 2^5 ≥ max(16,8,32)
        @test info.boxlen ≈ 32 * 0.25                            # dx0 = 4.0/16 = 0.25
        @test amrex_domain(info) == ([-1.0, 2.0, 0.0], [3.0, 4.0, 8.0])
        @test amrex_extent(info) ≈ [0.0, 0.5, 0.0, 0.25, 0.0, 1.0]
        @test info.variable_list == [:rho, :vx, :vy, :vz, :eint, :p, :temperature]
        # the fixture's cells are cubic; a non-cubic cell must be refused, not fudged
        @test_throws ErrorException Mera._amrex_check_geometry(
            Mera.AMReXPlotfile(pf.dir, pf.version, pf.fields, 3, 0.0, 0, pf.domain_lo,
                               pf.domain_hi, pf.ref_ratio, pf.prob_domain, pf.level_steps,
                               [(1.0, 2.0, 1.0)], 0, pf.levels, 5, 8.0))
    end

    @testset "per-FAB extrema come from Cell_H, not from the data" begin
        info = getinfo_amrex(7, plotdir; verbose=false)
        ex = amrex_extrema(info)
        # density = 1 + x over x ∈ [-1, 3]. The extremes come from different LEVELS: the
        # low-x edge is covered only by level 0 (dx = 0.25), the high-x edge by the level-1
        # patch (dx = 0.125), and a cell centre sits half a cell in.
        @test ex["density"][1] ≈ 1.0 + (-1.0 + 0.25/2)   atol=1e-12
        @test ex["density"][2] ≈ 1.0 + (3.0 - 0.125/2)   atol=1e-12
    end

    @testset "leaf extraction: cells tile the domain exactly once" begin
        info = getinfo_amrex(7, plotdir; verbose=false)
        gas = gethydro(info; verbose=false, show_progress=false)
        lvl = Mera.select(gas.data, :level)
        # Σ cell volumes == domain volume: no cell is dropped and none is counted twice,
        # which a bare leaf COUNT would not prove.
        vol = sum((info.boxlen ./ 2.0 .^ lvl) .^ 3)
        @test vol ≈ 4.0 * 2.0 * 8.0 rtol=1e-12
        @test Set(lvl) == Set(Int32[5, 6])
        # ρ ≡ 1 + x, so the mass is an analytic integral over the (offset) domain
        @test msum(gas) ≈ 2.0 * 8.0 * (4.0 + 0.5 * (3.0^2 - 1.0^2)) rtol=1e-10

        # every stored/derived column matches the analytic field at the cell centre
        cx = Mera.select(gas.data, :cx); cy = Mera.select(gas.data, :cy); cz = Mera.select(gas.data, :cz)
        rho = getvar(gas, :rho); vx = getvar(gas, :vx); vy = getvar(gas, :vy); vz = getvar(gas, :vz)
        p = getvar(gas, :p)
        maxerr = 0.0
        for m in 1:97:length(rho)
            x, y, z = _centre(info, cx[m], cy[m], cz[m], lvl[m])
            maxerr = max(maxerr, abs(rho[m] - (1.0 + x)) / (1.0 + x))
            maxerr = max(maxerr, abs(vx[m] - (10.0 + x)) / abs(10.0 + x))
            maxerr = max(maxerr, abs(vy[m] - (20.0 + y)) / abs(20.0 + y))
            maxerr = max(maxerr, abs(vz[m] - (30.0 + z)) / abs(30.0 + z))
            e = 3.0 + x + y + z
            maxerr = max(maxerr, abs(p[m] - (info.gamma - 1) * e) / abs((info.gamma - 1) * e))
        end
        @test maxerr < 1e-12
    end

    # The same run with ghost cells around every box, and in single precision: neither may change the
    # cells, whether they are read as a table or box by box.
    @testset "ghost cells and single precision" begin
        gas = gethydro(getinfo_amrex(7, plotdir; verbose=false); verbose=false, show_progress=false)
        for (n, precision, ghost, rtol) in ((40, Float64, 2, 0.0), (41, Float32, 0, 1e-6), (42, Float32, 1, 1e-6))
            info = getinfo_amrex(n, _make_fixture(joinpath(tmp, "plt000$n"); precision, ghost); verbose=false)
            same = gethydro(info; verbose=false, show_progress=false)
            @test all(s -> isapprox(getvar(same, s), getvar(gas, s); rtol), [:level, :cx, :cy, :cz, info.variable_list...])
            mass = 0.0
            amrex_foreach_box(info; vars=[:rho], verbose=false) do c
                mass += sum(c.cols.rho[vec(c.mask)]) * c.cellsize^3
            end
            @test mass ≈ msum(gas) rtol=1e-6
        end
    end

    @testset "vars= selects columns without changing them" begin
        info = getinfo_amrex(7, plotdir; verbose=false)
        full = gethydro(info; verbose=false, show_progress=false)
        sel  = gethydro(info; vars=[:rho, :temperature], verbose=false, show_progress=false)
        @test propertynames(sel.data.columns) == (:level, :cx, :cy, :cz, :rho, :temperature)
        @test getvar(sel, :rho) == getvar(full, :rho)
        @test getvar(sel, :temperature) == getvar(full, :temperature)
        # a column that needs ρ (velocity from momentum) still gets it, without exposing it
        v = gethydro(info; vars=[:vx], verbose=false, show_progress=false)
        @test propertynames(v.data.columns) == (:level, :cx, :cy, :cz, :vx)
        @test getvar(v, :vx) == getvar(full, :vx)
        @test_throws ErrorException gethydro(info; vars=[:nosuchfield], verbose=false)
    end

    @testset "load-time window == post-load cut" begin
        info = getinfo_amrex(7, plotdir; verbose=false)
        full = gethydro(info; verbose=false, show_progress=false)
        xr, yr, zr = [0.2, 0.45], [0.05, 0.2], [0.3, 0.7]
        win = gethydro(info; xrange=xr, yrange=yr, zrange=zr, verbose=false, show_progress=false)
        s = 1.0 ./ 2.0 .^ Mera.select(full.data, :level)
        keep = (xr[1] .<= (Mera.select(full.data, :cx) .- 0.5) .* s .<= xr[2]) .&
               (yr[1] .<= (Mera.select(full.data, :cy) .- 0.5) .* s .<= yr[2]) .&
               (zr[1] .<= (Mera.select(full.data, :cz) .- 0.5) .* s .<= zr[2])
        @test length(win.data) == count(keep)
        @test sort(getvar(win, :rho)) ≈ sort(getvar(full, :rho)[keep])
        @test win.ranges ≈ [xr[1], xr[2], yr[1], yr[2], zr[1], zr[2]]
    end

    @testset "temperature cascade and its provenance" begin
        # (2) internal energy present → T = (γ-1)·e/ρ · μ m_u/k_B, μ stated
        info = getinfo_amrex(7, plotdir; mu=1.0, verbose=false)
        @test occursin("stored: rho_e", amrex_provenance(info)[:temperature])
        @test occursin("μ=1.0", amrex_provenance(info)[:temperature])
        gas = gethydro(info; vars=[:temperature, :rho, :eint], verbose=false, show_progress=false)
        c = info.constants
        @test getvar(gas, :temperature) ≈
              (info.gamma - 1) .* getvar(gas, :eint) ./ getvar(gas, :rho) .* (1.0 * c.amu / c.kB)

        # μ scales the reconstructed temperature exactly
        info2 = getinfo_amrex(7, plotdir; mu=2.5, verbose=false)
        gas2 = gethydro(info2; vars=[:temperature], verbose=false, show_progress=false)
        @test getvar(gas2, :temperature) ≈ 2.5 .* getvar(gas, :temperature)

        # (1) a stored temperature is ground truth and μ must not touch it
        tdir = joinpath(tmp, "plt00008")
        l0 = AMReXTestLevel([((0,0,0), (7,7,7))], (0,0,0), (7,7,7))
        write_amrex_plotfile(tdir, ["density", "temperature"], [l0];
                             domain_lo=(0.0,0.0,0.0), domain_hi=(1.0,1.0,1.0),
                             value=(n, x, y, z) -> n == "density" ? 1.0 + x : 1e4 * (1 + z))
        it = getinfo_amrex(8, tdir; mu=7.0, verbose=false)
        @test occursin("ground truth", amrex_provenance(it)[:temperature])
        gt = gethydro(it; vars=[:temperature], verbose=false, show_progress=false)
        @test maximum(getvar(gt, :temperature)) ≈ 1e4 * (1 + 1 - 1/16) rtol=1e-12
        # the column is in K: :K, :SI and :cgs change nothing, a unit of another kind is an error
        itv = getinfo_amrex(8, tdir; unit_velocity=1e5, verbose=false)
        gtv = gethydro(itv; verbose=false, show_progress=false)
        @test itv.scale.K > 10 && all(u -> getvar(gtv, :temperature, u) == getvar(gt, :temperature), (:K, :SI, :cgs))
        mean_T(unit...) = projection(gtv, :temperature, unit...; direction=:x, res=8, verbose=false, show_progress=false).maps[:temperature]
        @test mean_T(:K) == mean_T() && 1e4 < minimum(mean_T(:K)) < maximum(mean_T(:K)) < 2e4
        @test_throws "is in K already" getvar(gtv, :temperature, :km_s)
        @test length(gethydro(itv; xrange=[0, 0.5 * getunit(itv, :length, :SI)], range_unit=:SI, verbose=false, show_progress=false).data) == 256

        # the pressure comes from the stored internal energy, also when the temperature is stored, too:
        # it was (γ-1) times the temperature then
        pdir = write_amrex_plotfile(joinpath(tmp, "plt00016"), ["density", "rho_e", "Temp"], [l0];
                                    value=(n, x, y, z) -> n == "density" ? 2.0 : n == "rho_e" ? 30.0 * (1 + x) : 1e4)
        ip = getinfo_amrex(16, pdir; gamma=1.4, verbose=false)
        gp = gethydro(ip; verbose=false, show_progress=false)
        @test getvar(gp, :p) ≈ 0.4 .* getvar(gp, :eint) && all(getvar(gp, :temperature) .== 1e4)
        quokka = amrex_field_spec(["gasDensity", "gasInternalEnergy", "temperature"];
                                  varmap=quokka_varmap(["gasDensity", "gasInternalEnergy", "temperature"]), unit_temperature=10.0)
        stored = Dict(0 => [2.0], 1 => [30.0], 2 => [5.0])
        @test quokka.compute[:p](stored) ≈ [20.0] && quokka.compute[:temperature](stored) ≈ [50.0]

        # (4) neither stored → total energy minus the kinetic term
        edir = joinpath(tmp, "plt00009")
        write_amrex_plotfile(edir, ["density", "xmom", "rho_E"], [l0];
                             domain_lo=(0.0,0.0,0.0), domain_hi=(1.0,1.0,1.0),
                             value=(n, x, y, z) -> n == "density" ? 2.0 :
                                                   n == "xmom"    ? 2.0 * 3.0 : 100.0)
        ie = getinfo_amrex(9, edir; mu=1.0, verbose=false)
        @test occursin("½ρv²", amrex_provenance(ie)[:temperature])
        ge = gethydro(ie; vars=[:temperature], verbose=false, show_progress=false)
        eint = 100.0 - 0.5 * 2.0 * 3.0^2
        @test all(getvar(ge, :temperature) .≈
                  (ie.gamma - 1) * eint / 2.0 * (ie.constants.amu / ie.constants.kB))

        # the same with velocities in place of momenta; without either there is no kinetic term to
        # take off, so there is no pressure rather than one that is too high
        for (n, names, derived) in ((12, ["density", "x_velocity", "rho_E"], true), (13, ["density", "rho_E"], false))
            dir = write_amrex_plotfile(joinpath(tmp, "plt000$n"), names, [l0];
                                       value=(n, x, y, z) -> n == "density" ? 2.0 : n == "x_velocity" ? 3.0 : 100.0)
            info = getinfo_amrex(n, dir; verbose=false)
            @test (:p in info.variable_list) == (:temperature in info.variable_list) == derived
            @test any(contains("no velocity"), amrex_meta(info)[:notes]) != derived
            derived && @test all(getvar(gethydro(info; vars=[:p], verbose=false, show_progress=false), :p) .≈ (info.gamma - 1) * eint)
        end

        # (3) Orion stores the pressure and calls its velocities xvel, yvel, zvel: no γ is needed
        odir = write_amrex_plotfile(joinpath(tmp, "plt00015"), ["density", "eden", "pressure", "xvel", "yvel", "zvel"], [l0];
                                    value=(n, x, y, z) -> n == "density" ? 2.0 : n == "eden" ? 100.0 : n == "pressure" ? 10.0 * x :
                                                          n == "xvel" ? 3.0 : n == "yvel" ? 4.0 : 0.0)
        io = getinfo_amrex(15, odir; mu=1.5, gamma=1.1, verbose=false)
        @test io.variable_list == [:rho, :Etot, :p, :vx, :vy, :vz, :temperature]
        @test occursin("p = stored: pressure", amrex_provenance(io)[:temperature])
        go = gethydro(io; verbose=false, show_progress=false)
        @test all(getvar(go, :v) .≈ 5.0)
        @test getvar(go, :temperature) ≈ getvar(go, :p) ./ 2.0 .* (1.5 * c.amu / c.kB)
        # MAESTROeX' names, and a momentum beside the velocity it gives: one column each
        @test amrex_field_spec(["velx", "vely", "velz", "rho"]).outputs == [:vx, :vy, :vz, :rho]
        @test amrex_field_spec(["density", "xmom", "xvel"]).outputs == [:rho, :vx]

        # (4) with a magnetic field, B²/2 comes off too: otherwise a magnetically
        # dominated cell reports the field energy as heat
        mdir = joinpath(tmp, "plt00010")
        write_amrex_plotfile(mdir, ["density", "xmom", "rho_E", "x_B", "y_B", "z_B"], [l0];
                             domain_lo=(0.0,0.0,0.0), domain_hi=(1.0,1.0,1.0),
                             value=(n, x, y, z) -> n == "density" ? 2.0 :
                                                   n == "xmom"    ? 2.0 * 3.0 :
                                                   n == "rho_E"   ? 100.0 :
                                                   n == "x_B"     ? 4.0 : 0.0)
        im = getinfo_amrex(10, mdir; mu=1.0, verbose=false)
        @test occursin("B²/2", amrex_provenance(im)[:temperature])
        gm = gethydro(im; vars=[:temperature, :p], verbose=false, show_progress=false)
        eint_b = 100.0 - 0.5 * 2.0 * 3.0^2 - 16.0 / 2
        @test all(getvar(gm, :p) .≈ (im.gamma - 1) * eint_b)
        @test all(getvar(gm, :temperature) .≈
                  (im.gamma - 1) * eint_b / 2.0 * (im.constants.amu / im.constants.kB))
        # the same energy as Mera's own magnetic pressure, in every unit system
        gb = gethydro(im; vars=[:rho, :p, :bx, :by, :bz], verbose=false, show_progress=false)
        @test all(getvar(gb, :pmag) .≈ 16.0 / 2)
        @test all(getvar(gb, :p) .+ (im.gamma - 1) .* getvar(gb, :pmag) .≈ (im.gamma - 1) * (100.0 - 9.0))
        # Castro names its cell-centred field B_x, B_y, B_z
        cdir = joinpath(tmp, "plt00014")
        write_amrex_plotfile(cdir, ["density", "xmom", "rho_E", "B_x", "B_y", "B_z"], [l0];
                             domain_lo=(0.0,0.0,0.0), domain_hi=(1.0,1.0,1.0),
                             value=(n, x, y, z) -> n == "density" ? 2.0 : n == "xmom" ? 6.0 :
                                                   n == "rho_E" ? 100.0 : n == "B_y" ? 4.0 : 0.0)
        ic = getinfo_amrex(14, cdir; verbose=false)
        @test all(s -> s in ic.variable_list, (:bx, :by, :bz))
        @test all(getvar(gethydro(ic; vars=[:p], verbose=false, show_progress=false), :p) .≈ (ic.gamma - 1) * eint_b)
    end

    # Nyx keeps comoving lengths and densities in Mpc and solar masses, velocities in km/s
    @testset "a cosmological run of Nyx" begin
        dir = write_amrex_plotfile(joinpath(tmp, "plt00030"), ["density", "xmom", "rho_e", "Temp"],
                                   [AMReXTestLevel([((0,0,0), (7,7,7))], (0,0,0), (7,7,7))];
                                   domain_hi=(8.0, 8.0, 8.0), time=0.001,
                                   value=(n, x, y, z) -> n == "density" ? 6e9 : n == "xmom" ? 6e9 * 20 : n == "rho_e" ? 9e10 : 1e4)
        job(h) = write(joinpath(dir, "job_info"), " Nyx Job Information\nOmega_m (comoving):      0.3\n" *
                                                  "Omega_lambda (comoving): 0.7\nh (comoving):            $h\n")
        write(joinpath(dir, "comoving_a"), "0.25\n"); job(0.7)
        write_amrex_particles(dir, "DM", fill(4.0, 3, 2), [1e8 2e8; -5.0 5.0; 0 0; 0 0];
                              extra_names=["mass", "xvel", "yvel", "zvel"], is_checkpoint=false)

        info = getinfo(30, dir; verbose=false); c = info.constants
        @test (info.aexp, info.H0, info.omega_m, info.omega_l) == (0.25, 70.0, 0.3, 0.7)
        @test redshift(info) ≈ 3 && gettime(info, :Gyr) ≈ cosmology(info).age_Gyr
        @test info.time * info.unit_t ≈ 0.001 * c.Mpc / 1e5                     # Mpc/(km/s), without a
        gas = gethydro(info; verbose=false, show_progress=false)
        @test getvar(gas, :cellsize, :Mpc) ≈ fill(1.0 * 0.25, 512)
        @test getvar(gas, :rho, :g_cm3) ≈ fill(6e9 * c.Msol / (0.25 * c.Mpc)^3, 512)
        @test getvar(gas, :vx, :km_s) ≈ fill(20.0, 512)
        @test msum(gas, :Msol) ≈ 6e9 * 8.0^3
        # p = 2/3 ρe: 1e4 K for μ = 1e4 k_B / (m_u · 2/3 · 15 km²/s²)
        mu = 1e4 * c.kB / (c.amu * 2/3 * 15e10)
        @test getvar(setcomposition!(gas; mu), :T, :K) ≈ getvar(gas, :temperature) rtol=1e-3
        dm = getparticles(info; verbose=false)
        @test propertynames(dm.data.columns) == (:x, :y, :z, :mass, :vx, :vy, :vz)
        @test getvar(dm, :mass, :Msol) ≈ [1e8, 2e8] && getvar(dm, :vx, :km_s) ≈ [-5.0, 5.0]
        text = _amrex_printed(() -> getinfo(30, dir))
        @test occursin("a run of Nyx at the scale factor 0.25", text) && occursin("redshift: 3.0", text)
        @test simulationrecord(info)["physics"]["written_by"] == "Nyx"
        @test occursin("Zhang2019", string(citation(info))) && occursin("Almgren2013", string(citation(info)))

        # units given by hand win; a run of Nyx without expansion (h = 0) has no fixed units
        @test getinfo(30, dir; unit_length=1.0, unit_density=2.0, verbose=false).unit_d == 2.0
        job(0.0)
        plain = getinfo(30, dir; verbose=false)
        @test plain.unit_l == plain.unit_d == 1.0 && !iscosmological(plain)

        # the processes of a run, from the names Castro gives their fields; its "radvel" is a velocity
        for (n, names, on) in ((31, ["density", "phiGrav", "rad0", "B_x"], true), (32, ["density", "radvel"], nothing))
            pdir = write_amrex_plotfile(joinpath(tmp, "plt000$n"), names, [AMReXTestLevel([((0,0,0), (3,3,3))], (0,0,0), (3,3,3))];
                                        value=(n, x, y, z) -> 1.0)
            s = simulationrecord(getinfo(n, pdir; verbose=false))["physics"]["summary"]
            @test s["hydro"] === true && s["gravity"] === s["radiative_transfer"] === s["mhd"] === on
        end
    end

    @testset "Quokka layer: units, names, radiation, scalars" begin
        qdir = _make_fixture(joinpath(tmp, "plt00011"); quokka=true)
        info = getinfo_quokka(11, qdir; verbose=false)
        @test info.simcode == "Quokka"
        # fixture units are deliberately ≠ 1 (see _QUOKKA_FIXTURE_METADATA)
        @test info.unit_l ≈ 3.08567758128e21
        @test info.unit_m ≈ 1.9891e33
        @test info.unit_t ≈ 3.15576e13
        @test amrex_meta(info)[:unit_temperature] ≈ 1.0e8
        @test info.constants.kB ≈ 1.3806488e-16          # from metadata, not Mera default
        @test info.constants.k_B ≈ info.constants.kB
        @test info.constants.G ≈ 6.6743e-8
        @test info.unit_d ≈ info.unit_m / info.unit_l^3
        @test info.scale.kpc ≈ info.unit_l / info.constants.kpc
        @test info.variable_list == [:rho, :vx, :vy, :vz, :eint, :p, :temperature]
        # the same bytes through the Quokka names give the same code-unit numbers as the
        # generic path (rho / velocity do not depend on the unit factors)
        gq = gethydro(info; verbose=false, show_progress=false)
        gg = gethydro(getinfo_amrex(7, plotdir; verbose=false); verbose=false, show_progress=false)
        @test getvar(gq, :rho) == getvar(gg, :rho)
        @test getvar(gq, :vx)  == getvar(gg, :vx)
        # derived temperature must use the file k_B and unit_v² (wrong factor → fail)
        Tq = getvar(gq, :temperature)
        Tex = (info.gamma - 1) .* getvar(gq, :eint) ./ getvar(gq, :rho) .*
              (1.0 * info.constants.amu / info.constants.kB) .* info.unit_v^2
        @test Tq ≈ Tex
        @test info.constants.kB != Mera.createconstants().kB   # fixture k_B ≠ default

        # `.nan` units (UnitSystem::CONSTANTS) → code units = 1, physics in constants:
        nan_meta = """
            quokka_version: 25.03
            units:
              unit_length: .nan
              unit_mass: .nan
              unit_time: .nan
              unit_temperature: .nan
            constants:
              k_B: 1.0
              G: 2.0
              c: 3.0
              a_rad: 7.5657e-15
              c_hat: 2.99792458e10
            """
        ndir = joinpath(tmp, "plt00012")
        _make_fixture(ndir; quokka=true)
        write(joinpath(ndir, "metadata.yaml"), nan_meta)
        inan = getinfo_quokka(12, ndir; verbose=false)
        @test inan.unit_l == 1.0 && isfinite(inan.unit_d) && inan.unit_d == 1.0
        @test amrex_meta(inan)[:unit_temperature] == 1.0
        @test inan.constants.kB == 1.0 && inan.constants.k_B == 1.0
        @test inan.constants.G == 2.0 && inan.constants.c == 3.0
        # radiation-only keys have no PhysicalUnitsType slot — kept in the stash
        @test amrex_meta(inan)[:file_constants]["a_rad"] ≈ 7.5657e-15

        # stored temperature × unit_temperature → kelvin (CUSTOM)
        tdir = joinpath(tmp, "plt00013")
        l0t = AMReXTestLevel([((0,0,0), (3,3,3))], (0,0,0), (3,3,3))
        write_amrex_plotfile(tdir, ["gasDensity", "temperature"], [l0t];
                             domain_lo=(0.0,0.0,0.0), domain_hi=(1.0,1.0,1.0),
                             value=(n, x, y, z) -> n == "gasDensity" ? 1.0 : 2.5,
                             metadata=_QUOKKA_FIXTURE_METADATA)
        it = getinfo_quokka(13, tdir; verbose=false)
        @test occursin("unit_temperature", amrex_provenance(it)[:temperature])
        gt = gethydro(it; vars=[:temperature], verbose=false, show_progress=false)
        @test all(getvar(gt, :temperature) .≈ 2.5 * 1.0e8)
        # keyword override of unit_temperature
        it2 = getinfo_quokka(13, tdir; unit_temperature=10.0, verbose=false)
        gt2 = gethydro(it2; vars=[:temperature], verbose=false, show_progress=false)
        @test all(getvar(gt2, :temperature) .≈ 25.0)

        # explicit units override the side-car and propagate to the scale system
        icgs = getinfo_quokka(11, qdir; unit_length=3.0857e21, unit_mass=1.989e33,
                              unit_time=3.156e13, verbose=false)
        @test icgs.unit_d ≈ 1.989e33 / 3.0857e21^3
        @test icgs.scale.kpc ≈ 3.0857e21 / icgs.constants.kpc

        # radiation groups and passive scalars are discovered, not hard-coded
        m = quokka_varmap(["gasDensity", "radEnergy-Group0", "radEnergy-Group1",
                           "x-RadFlux-Group1", "scalar_0", "scalar_3"])
        @test m["radEnergy-Group1"] == (:Erad_1, :direct)
        @test m["x-RadFlux-Group1"] == (:Fradx_1, :direct)
        @test m["scalar_3"] == (:scalar_3, :direct)
        @test Mera.quokka_radiation_groups(["radEnergy-Group0", "radEnergy-Group1"]) == 2
        @test Mera.quokka_scalars(["scalar_0", "scalar_1", "gasDensity"]) == 2
    end

    @testset "metadata.yaml parser" begin
        y = """
            quokka_version: 25.03
            git_hash_quokka: a855e9be
            units:
              unit_length: 3.0e21
              unit_mass: .nan
            constants:
              k_B: 1.3806488e-16
            SFH:
              -
                - 63
                - 3183630491623.9365
              -
                - 81
                - 6489203924295.496
            """
        d = joinpath(tmp, "yamltest"); mkpath(d)
        write(joinpath(d, "metadata.yaml"), y)
        m = read_quokka_metadata(d)
        @test m["quokka_version"] == 25.03
        @test m["git_hash_quokka"] == "a855e9be"
        @test m["units"]["unit_length"] == 3.0e21
        @test isnan(m["units"]["unit_mass"])
        @test m["constants"]["k_B"] ≈ 1.3806488e-16
        @test m["SFH"][1] == Any[63, 3183630491623.9365]
        @test length(m["SFH"]) == 2
        @test read_quokka_metadata(joinpath(tmp, "does_not_exist")) == Dict{String,Any}()

        write(joinpath(d, "metadata.yaml"), "---\nproblem: \"Shock tube\"\nlevels: [1, 2]\nmhd: true  # on\n")
        @test read_quokka_metadata(d) == Dict("problem" => "Shock tube", "levels" => [1, 2], "mhd" => true)
        # a file that is no text is left out with a warning
        mkpath(joinpath(d, "Stars")); no_text = UInt8[0x61, 0x3a, 0xff, 0xfe, 0x20, 0x23]
        write(joinpath(d, "metadata.yaml"), no_text); write(joinpath(d, "Stars", "Fields.yaml"), no_text)
        @test isempty(@test_logs (:warn, r"could not parse .*metadata.yaml") read_quokka_metadata(d))
        @test isempty(@test_logs (:warn, r"could not parse .*Fields.yaml") quokka_particle_units(d, "Stars"))
        # dimensions without a readable container: there is nothing to give them to
        write(joinpath(d, "Stars", "Fields.yaml"), "mass: [1, 0, 0, 0]\n")
        @test isempty(quokka_particle_units(d, "Stars"))
    end

    @testset "particles" begin
        pdir = _make_fixture(joinpath(tmp, "plt00020"); quokka=true)
        np = 5
        pos = Float64[(-1.0 + 3.9 * (i-1)/(np-1)) for i in 1:np]'          # x across the box
        pos = vcat(pos, fill(2.5, 1, np), collect(range(0.5, 7.5, length=np))')
        extra = vcat(collect(range(1.0, 5.0, length=np))',                 # mass
                     fill(-3.0, 1, np),                                    # vx
                     collect(range(0.0, 4.0, length=np))')                 # luminosity_0
        write_amrex_particles(pdir, "Star_particles", pos, extra;
                              extra_names=["mass", "vx", "luminosity_0"],
                              int_extra=reshape(Int32.(1:np), 1, np), int_names=["stage"],
                              fields_yaml="mass: [1, 0, 0, 0]\nvx: [0, 1, -1, 0]\nluminosity: [-1, 2, -3, 0]\n")
        info = getinfo_quokka(20, pdir; verbose=false)
        @test info.particles
        @test amrex_meta(info)[:particle_types] == ["Star_particles"]

        pd = getparticles(info; verbose=false)
        @test pd.selected_partvars == [:x, :y, :z, :mass, :vx, :luminosity_0, :id, :cpu, :stage]
        @test length(pd.data) == np
        # positions are Mera coordinates: physical minus domain_left_edge
        @test Mera.select(pd.data, :x) ≈ pos[1, :] .- (-1.0)
        @test Mera.select(pd.data, :z) ≈ pos[3, :]
        @test Mera.select(pd.data, :mass) ≈ extra[1, :]
        @test Mera.select(pd.data, :id) ≈ Float64.(1:np)
        @test Mera.select(pd.data, :stage) ≈ Float64.(1:np)

        # component dimensions are matched BY NAME, and a group index is stripped
        u = quokka_particle_units(pdir, "Star_particles")
        @test u[:mass] == (1, 0, 0, 0)
        @test u[:vx] == (0, 1, -1, 0)
        @test u[:luminosity_0] == (-1, 2, -3, 0)
        @test Mera.quokka_unit_string(u[:vx]) == "L T^-1"
        @test Mera.quokka_unit_string((0, 0, 0, 0)) == "dimensionless"

        # a spatial window applies to particles too
        pw = getparticles(info; xrange=[0.0, 0.3], verbose=false)
        @test length(pw.data) == count(0.0 .<= (pos[1, :] .+ 1.0) ./ info.boxlen .<= 0.3)

        # two containers → the caller must say which
        write_amrex_particles(pdir, "Sink_particles", pos, extra[1:1, :]; extra_names=["mass"])
        info2 = getinfo_quokka(20, pdir; verbose=false)
        @test sort(amrex_meta(info2)[:particle_types]) == ["Sink_particles", "Star_particles"]
        @test_throws ErrorException getparticles(info2; verbose=false)
        @test length(getparticles(info2; ptype="Sink_particles", verbose=false).data) == np
        @test_throws ErrorException getparticles(info2; ptype="Nope_particles", verbose=false)

        # the grid table says how many particles there are, not the total in the header
        h = readlines(joinpath(pdir, "Sink_particles", "Header"))
        k = findfirst(==(string(np)), h)
        write(joinpath(pdir, "Sink_particles", "Header"), join([h[1:k-1]; string(np + 3); h[k+1:end]], "\n") * "\n")
        sinks = @test_logs (:warn, r"counts 8 particles, its grids hold 5") match_mode=:any getparticles(
            getinfo_quokka(20, pdir; verbose=false); ptype="Sink_particles", verbose=false)
        @test length(sinks.data) == np && Mera.select(sinks.data, :mass) ≈ extra[1, :]

        # Castro writes its tracers like a checkpoint: id and cpu packed into 64 bits, so that ids
        # beyond 2^31 fit. The half with the sign bit made every id negative.
        ids = [1, 2, 3_000_000_000, 4, 2^39 - 1]; cpus = [0, 7, 100_000, 3, 1]
        write_amrex_particles(pdir, "Tracer", pos, extra[1:1, :]; extra_names=["real_comp0"], ids, cpus, packed=true,
                              int_extra=reshape(Int32.(11:15), 1, np), int_names=["int_comp0"], precision=Float32)
        tr = getparticles(getinfo_quokka(20, pdir; verbose=false); ptype="Tracer", verbose=false)
        @test Mera.select(tr.data, :id) == ids && Mera.select(tr.data, :cpu) == cpus
        @test Mera.select(tr.data, :int_comp0) == 11:15
        @test Mera.select(tr.data, :x) ≈ pos[1, :] .+ 1 rtol=1e-6
        @test Mera._amrex_unpack_id(_pack_amrex_id(-12, 3)...) == (-12, 3)       # an invalid particle

        # a container of the old BoxLib layout is left out with a warning, the others stay readable
        mkpath(joinpath(pdir, "Old_particles"))
        write(joinpath(pdir, "Old_particles", "Header"), "Version_One_Dot_Zero\n")
        old = @test_logs (:warn, r"skipping particle container \"Old_particles\"") match_mode=:any getinfo_quokka(20, pdir; verbose=false)
        @test old.particles && !haskey(amrex_meta(old)[:particle_info], "Old_particles")
        @test_throws "pre-AMReX BoxLib layout" getparticles(old; ptype="Old_particles", verbose=false)

        # what getinfo prints about a domain that is no cube, its corner and the particles
        text = _amrex_printed(() -> @test_logs (:warn,) match_mode=:any getinfo_quokka(20, pdir))
        @test occursin("the domain is no cube, the data spans x=(0.0, 0.5) y=(0.0, 0.25) z=(0.0, 1.0)", text)
        @test occursin("count from the domain's lower corner (-1.0, 2.0, 0.0)", text)
        @test occursin("particles \"Star_particles\": 5  (x, y, z, mass, vx, luminosity_0, id, cpu, stage)", text)

        # a container written without the checkpoint flag carries NO integer components
        write_amrex_particles(pdir, "Plain_particles", pos, extra[1:1, :];
                              extra_names=["mass"], int_names=["stage"], is_checkpoint=false)
        ph = Mera.read_amrex_particle_header(pdir, "Plain_particles")
        @test ph.num_int == 0 && isempty(ph.int_names)
        @test Mera.amrex_particle_columns(ph) == [:x, :y, :z, :mass]
    end

    @testset "registry, capabilities and routing" begin
        info = getinfo_amrex(7, plotdir; verbose=false)
        @test supports(info, :hydro)
        @test !supports(info, :gravity)
        @test capabilities(info) == [:info, :hydro, :particles, :physics, :input_files, :outputs, :output_files]
        @test_throws ErrorException getgravity(info, verbose=false)
        @test occursin("AMReX / BoxLib plotfile", Mera.capability_matrix())
        @test occursin("Quokka (AMReX plotfile)", Mera.capability_matrix())
        # both AMReX readers declare column selection; the codes that cannot still refuse
        @test Mera._reader(:amrex).select_vars
        @test Mera._reader(:quokka).select_vars
        @test !Mera._reader(:pluto).select_vars
    end

    @testset "amrex_project" begin
        info = getinfo_amrex(7, plotdir; verbose=false)
        img = amrex_project(c -> c.rho, info; vars=[:rho], verbose=false, show_progress=false)
        @test size(img.image) == (16, 8)          # level-0 transverse for :z
        @test img.ncells > 0
        # the column mass is the mass of the cells, whatever the number of threads
        gas = gethydro(info; vars=[:rho], verbose=false, show_progress=false)
        dx = info.boxlen / 2^info.levelmin
        for n in (1, Threads.nthreads())
            m = amrex_project(c -> c.rho, info; vars=[:rho], max_threads=n, verbose=false, show_progress=false)
            @test sum(m.image) * dx^2 ≈ msum(gas)
        end
        # a kernel has to answer for every cell; a mask is as good as numbers
        depth = amrex_project(c -> trues(length(c.rho)), info; vars=[:rho], verbose=false, show_progress=false)
        @test all(depth.image .≈ 8.0)             # the domain is 8 long in z
        @test_throws ArgumentError amrex_project(c -> c.rho[1:3], info; vars=[:rho], max_threads=1, verbose=false)
        @test_throws ArgumentError amrex_project(c -> 1.0, info; vars=[:rho], max_threads=1, verbose=false)

        # Pixels finer than a cell: the cell fills all of them, so four pixels have the mean of the
        # one they divide. With a weight the image is the weighted mean, and its sums add up.
        project(n; kw...) = amrex_project(c -> c.rho, info; vars=[:rho], nx=n, verbose=false, show_progress=false, kw...)
        quarters(image) = [sum(@view image[2i-1:2i, 2j-1:2j]) / 4 for i in 1:size(image, 1)÷2, j in 1:size(image, 2)÷2]
        @test size(project(32).image) == (32, 16)
        @test quarters(project(32).image) ≈ img.image
        @test project(32).image == amrex_project(c -> c.rho, info; vars=[:rho], res=(32, 16), verbose=false, show_progress=false).image
        fine, coarse = project(32; weight=c -> c.rho), project(16; weight=c -> c.rho)
        @test quarters(fine.weight_sum) ≈ coarse.weight_sum ≈ img.image
        @test quarters(fine.image .* fine.weight_sum) ≈ coarse.image .* coarse.weight_sum
        @test_throws "do not divide" project(6)                    # 16 cells into 6 pixels
        @test_throws "whole multiple" project(40)
    end

    # Many boxes behind each other, so that every box adds to the same pixels: with one variable
    # shared between the threads, about half of the boxes went into the image of another thread
    # and the sums came out too low, by a different amount each time.
    @testset "amrex_project adds up the same with several threads" begin
        tdir = joinpath(tmp, "plt00030")
        boxes = [((0, 0, k), (15, 15, k + 7)) for k in 0:8:255]
        write_amrex_plotfile(tdir, ["density"], [AMReXTestLevel(boxes, (0, 0, 0), (15, 15, 255))];
                             domain_lo=(0.0, 0.0, 0.0), domain_hi=(1.0, 1.0, 16.0), value=_val)
        info = getinfo_amrex(30, tdir; verbose=false)
        kernel(c) = [r * abs2(cispi(r)) for r in c.rho]     # density again, with some work in it
        project(n; kw...) = amrex_project(kernel, info; vars=[:rho], max_threads=n, verbose=false, show_progress=false, kw...)
        one = project(1); mean = project(1; weight=c -> c.rho)
        for _ in 1:10
            @test project(Threads.nthreads()).image ≈ one.image rtol=1e-12
            @test project(Threads.nthreads(); weight=c -> c.rho).image ≈ mean.image rtol=1e-12
        end
        # streaming with an atomic total, as the docstring of amrex_foreach_box shows it
        total = Threads.Atomic{Float64}(0.0)
        amrex_foreach_box(info; vars=[:rho], max_threads=Threads.nthreads(), verbose=false) do c
            s = 0.0
            for (rho, leaf) in zip(c.cols.rho, c.mask); leaf && (s += rho); end
            Threads.atomic_add!(total, s * c.cellsize^3)
        end
        @test total[] ≈ sum(one.image) / 16^2
        # gethydro reads the same table with one thread and with several
        a, b = (gethydro(info; max_threads=n, verbose=false, show_progress=false) for n in (1, Threads.nthreads()))
        @test a.data == b.data
    end

    @testset "unsupported geometry is refused, not approximated" begin
        # 2-D: there is no third axis to place on Mera's cubic level lattice
        d2 = joinpath(tmp, "plt2d"); mkpath(d2)
        _make_fixture(joinpath(tmp, "plt00007b"))
        src = readlines(joinpath(tmp, "plt00007b", "Header"))
        src[7] = "2"                                    # ndim (line 7 for 5 components)
        # a hand-broken header must fail loudly rather than half-read
        @test_throws ErrorException Mera._amrex_check_geometry(
            let pf = read_amrex_header(plotdir)
                Mera.AMReXPlotfile(pf.dir, pf.version, pf.fields, 2, pf.time, pf.finest_level,
                                   pf.domain_lo, pf.domain_hi, pf.ref_ratio, pf.prob_domain,
                                   pf.level_steps, pf.dx, 0, pf.levels, pf.levelmin, pf.boxlen)
            end)
        # non-Cartesian coord_sys likewise
        @test_throws ErrorException Mera._amrex_check_geometry(
            let pf = read_amrex_header(plotdir)
                Mera.AMReXPlotfile(pf.dir, pf.version, pf.fields, 3, pf.time, pf.finest_level,
                                   pf.domain_lo, pf.domain_hi, pf.ref_ratio, pf.prob_domain,
                                   pf.level_steps, pf.dx, 1, pf.levels, pf.levelmin, pf.boxlen)
            end)
    end

    rm(tmp; recursive=true, force=true)
    # a plotfile does not record γ: the keyword, then metadata.yaml, then 5/3 (with a note)
    @testset "adiabatic index: keyword, metadata, default" begin
        @test Mera._amrex_gamma(1.3, Dict("gamma" => 1.4), false) == 1.3
        @test Mera._amrex_gamma(nothing, Dict("gamma" => 1.4), false) == 1.4
        @test Mera._amrex_gamma(nothing, nothing, false) ≈ 5 / 3
    end
end
