# :SI and :cgs stand for the unit of each quantity in that system (src/functions/miscellaneous.jl). A call with
# one of them must give exactly what it gives with the names of these units, for every keyword that takes a unit.
# That the units themselves are right is tested in 70_scales_complete_tests.jl.
#
# In the output that comes with Mera all code units are 1, so a wrong factor shows nothing. The tests work on a
# copy with the units of a galaxy.

# Units in SI and in cgs
const _LENGTH, _TIME, _VELOCITY = (:m, :cm), (:s, :s), (:m_s, :cm_s)
const _MASS, _DENSITY, _COLUMN  = (:kg, :g), (:kg_m3, :g_cm3), (:kg_m2, :g_cm2)
const _KELVIN = (:K, :K)

# A folder with the output that comes with Mera, in other code units. Returns its path.
function output_in_units(; unit_l, unit_d, unit_t)
    dir = mktempdir()
    cp(joinpath(pkgdir(Mera), "assets", "mini_ramses", "output_00002"), joinpath(dir, "output_00002"))
    file = joinpath(dir, "output_00002", "info_00002.txt")
    text = read(file, String)
    for (name, value) in (:unit_l => unit_l, :unit_d => unit_d, :unit_t => unit_t)
        text = replace(text, Regex("(?m)^$name .*\$") => "$name      =  $value")
    end
    rm(file; force=true)                                  # the original can be read-only
    write(file, text)
    return dir
end

# Whether two results hold the same numbers, names and units
same(a, b) = a === b || _same(a, b)
_same(a::AbstractArray, b::AbstractArray) = axes(a) == axes(b) && all(i -> same(a[i], b[i]), eachindex(a, b))
_same(a::AbstractDict, b::AbstractDict)   = issetequal(keys(a), keys(b)) && all(k -> same(a[k], b[k]), keys(a))
function _same(a, b)
    isequal(a, b) && return true
    typeof(a) === typeof(b) && fieldcount(typeof(a)) > 0 || return false
    return all(fieldnames(typeof(a))) do f
        isdefined(a, f) == isdefined(b, f) && (!isdefined(a, f) || same(getfield(a, f), getfield(b, f)))
    end
end

# The keywords for a unit of all exported functions. The readers of other codes and `contamination` have their
# own tests (58, 61, 72, 74, 83).
function unit_keywords()
    pairs = Set{Tuple{Symbol,Symbol}}()
    for name in names(Mera)
        f = getfield(Mera, name)
        f isa Function || continue
        for m in methods(f)
            m.module === Mera || continue
            occursin("read_data", string(m.file)) && !occursin("RAMSES", string(m.file)) && continue
            occursin("contamination", string(m.file)) && continue
            union!(pairs, ((name, k) for k in Base.kwarg_decl(m) if occursin("unit", string(k))))
        end
    end
    return pairs
end

@testset verbose=true "units: SI and cgs" begin
    path = output_in_units(unit_l=3.1e22, unit_d=6.8e-23, unit_t=4.7e14)
    info = getinfo(2, path; verbose=false)
    load(f; kw...) = f(info; verbose=false, show_progress=false, kw...)
    gas, part = load(gethydro), load(getparticles)
    box(unit) = info.boxlen * getunit(info, :length, unit)
    quiet = (verbose=false, show_progress=false)
    tested = Set{Tuple{Symbol,Symbol}}()

    # `call(u)`, where `u` holds a unit for each of the keywords of `f`: the given names of SI and cgs units
    # must do the same as :SI and :cgs. Returns the result in SI.
    function check(call, f::Symbol; units...)
        union!(tested, ((f, keyword) for keyword in keys(units)))
        results = map((1, 2), (:SI, :cgs)) do i, system
            named = map(names -> names[i], values(units))
            asked = map(name -> name isa Symbol ? system : fill(system, length(name)), named)
            result = call(asked)
            @test same(result, call(named))
            result
        end
        return first(results)
    end

    @testset "the unit of a quantity" begin
        @test getunit(info, :rho, :SI; uname=true) == (info.unit_d * 1e3, :kg_m3)
        @test getunit(info, :rho, :cgs; uname=true) == (info.unit_d, :g_cm3)
        @test getunit(info, :length, :SI) ≈ info.unit_l / 100 && getunit(info, :length, :cgs) ≈ info.unit_l
        @test getunit(info, :velocity, :SI) ≈ info.unit_l / info.unit_t / 100
        @test getunit(info, :time, :SI) ≈ info.unit_t
        @test getunit(info, :rho, :standard) == 1
        # as `getvar` does it: a squared velocity, and quantities that are in a physical unit already
        @test getunit(info, :vx2, :km_s) ≈ info.scale.km_s^2 && getunit(info, :vx2, :km2_s2) ≈ info.scale.km_s^2
        @test getunit(info, :vx2, :SI) ≈ info.scale.m_s^2
        @test getunit(info, :n_HI, :cm_3) == 1 && getunit(info, :n_HI, :SI; uname=true) == (1e6, :m_3)
        # another spelling of the same quantity
        @test getunit(info, :vtheta_sphere, :SI) == getunit(info, :vθ_sphere, :SI)
    end

    @testset "every quantity has one unit in SI and one in cgs" begin
        dims = Mera._unit_dims()
        quantities = union((list_fields(kind; builtin=true) for kind in (:hydro, :gravity, :particles, :rt, :clumps, :sinks))...)
        filter!(!=(:entropy_index), quantities)
        union!(quantities, propertynames(gas.data.columns), setdiff(propertynames(part.data.columns), (:birth,)))
        for v in quantities
            si, cgs = Mera._unit_name(v, :SI), Mera._unit_name(v, :cgs)
            @test get(dims, si, si) == get(dims, cgs, cgs)                        # the same kind of unit
            @test Mera._check_unit_dimension(v, si) === Mera._check_unit_dimension(v, cgs) === nothing
            @test isfinite(getunit(info, v, si)) && getunit(info, v, si) > 0
        end
    end

    @testset "the table on the page Units & Constants" begin
        page = joinpath(pkgdir(Mera), "docs", "src", "units_and_constants.md")
        if !isfile(page)
            @test_skip "docs/src/units_and_constants.md not found (run from a full checkout)"
        else
            lines = readlines(page)                                                  # git on Windows writes \r\n
            first_row = findfirst(==("| Quantities | `:SI` | `:cgs` |"), lines) + 2
            rows = [split(line, '|')[2:4] for line in Iterators.takewhile(startswith("|"), lines[first_row:end])]
            symbols(cell) = Symbol.(only.(m.captures for m in eachmatch(r"`:([^`]+)`", cell)))
            named = Set{Symbol}()                                                    # the units that the table names
            for (quantities, si, cgs) in rows
                units = occursin("no unit", si) ? (:standard, :standard) : (only(symbols(si)), only(symbols(cgs)))
                @test !isempty(symbols(quantities))
                for v in symbols(quantities)
                    @test (Mera._unit_name(v, :SI), Mera._unit_name(v, :cgs)) == units
                end
                union!(named, units)
            end
            # and none is missing
            known = [Mera._cgs_unit(v) for v in union(keys(Mera._QTY_REF_UNIT), keys(Mera._QTY_PHYSICAL), Mera._SQUARED_VELOCITIES)]
            @test issubset(known, named)
        end
    end

    @testset "numbers of the data" begin
        @test check(u -> getvar(gas, :rho, u.unit), :getvar; unit=_DENSITY) ≈ getvar(gas, :rho) .* (info.unit_d * 1e3)
        check(u -> getvar(gas, :rho; u...), :getvar; unit=_DENSITY)
        check(u -> getvar(gas, [:rho, :vx, :T, :mach], u.units), :getvar; units=([:kg_m3, :m_s, :K, :standard], [:g_cm3, :cm_s, :K, :standard]))
        @test check(u -> getvar(gas, :r_sphere; center=fill(0.4box(u.center_unit), 3), u...), :getvar; center_unit=_LENGTH) ≈
              getvar(gas, :r_sphere; center=[0.4, 0.4, 0.4])
        check(u -> getvar(gas, :vr_sphere; center=[:bc], vcenter=[1e3, 0, 0], u...), :getvar; vunit=_VELOCITY)
        check(u -> getpositions(gas; center=fill(0.4box(u.center_unit), 3), u...), :getpositions; unit=_LENGTH, center_unit=_LENGTH)
        check(u -> getvelocities(gas; u...), :getvelocities; unit=_VELOCITY, center_unit=_LENGTH)
        check(u -> getextent(gas; center=fill(0.4box(u.center_unit), 3), u...), :getextent; unit=_LENGTH, center_unit=_LENGTH)
        @test check(u -> gettime(info; u...), :gettime; unit=_TIME) ≈ info.time * info.unit_t
        check(u -> gettime(gas, u.unit), :gettime; unit=_TIME)
        @test check(u -> msum(gas; u...), :msum; unit=_MASS) ≈ msum(gas) * info.unit_m / 1e3
        check(u -> center_of_mass(gas; u...), :center_of_mass; unit=_LENGTH)
        check(u -> center_of_mass([gas, part]; u...), :center_of_mass; unit=_LENGTH)
        check(u -> center_of(gas; u...), :center_of; unit=_LENGTH)
        check(u -> bulk_velocity(gas; u...), :bulk_velocity; unit=_VELOCITY)
        check(u -> angmom(gas; center=fill(0.5box(u.range_unit), 3), radius=0.3box(u.radius_unit), u...), :angmom;
              unit=(:kg_m2_s, :g_cm2_s), range_unit=_LENGTH, radius_unit=_LENGTH)
        check(u -> angmom(gas; radius=[0.3box(u.range_unit), u.range_unit]), :angmom; range_unit=_LENGTH)
        check(u -> sfr_snapshot(part; windows=[1e14, 1e15], mask=trues(length(part.data)), u...), :sfr_snapshot; time_unit=_TIME)
        check(u -> clumping(gas; grid=0.25box(u.grid_unit), verbose=false, u...), :clumping; grid_unit=_LENGTH)
    end

    @testset "selections" begin
        middle = median(getvar(gas, :rho))
        half(unit) = middle * getunit(info, :rho, unit)
        for f in (getmask, filterdata)
            name = nameof(f); out = f === filterdata ? (verbose=false,) : (;)
            check(u -> f(gas, :rho, >(half(u.unit)); u..., out...), name; unit=_DENSITY)
            check(u -> f(gas, :r_sphere, <(0.3box(u.unit)); center=fill(0.4box(u.center_unit), 3), u..., out...), name;
                  unit=_LENGTH, center_unit=_LENGTH)
            check(u -> f(gas, Above(:rho, half(u.unit); u...) & InRange(:x, 0, 0.5info.boxlen); out...), name; unit=_DENSITY)
        end
        for shape in (:cuboid, :sphere, :cylinder)
            call(u) = subregion(gas, shape; xrange=[-0.3, 0.3] .* box(u.range_unit), radius=0.3box(u.range_unit),
                                height=0.2box(u.range_unit), center=fill(0.5box(u.range_unit), 3), verbose=false, u...)
            @test same(call((range_unit=:SI,)), call((range_unit=:m,))) && same(call((range_unit=:cgs,)), call((range_unit=:cm,)))
        end
        check(u -> shellregion(gas, :sphere; radius=[0.1, 0.3] .* box(u.range_unit), center=[:bc], verbose=false, u...),
              :shellregion; range_unit=_LENGTH)
        regions = (R -> sphere(0.3R[1]; range_unit=R[2]), R -> cylinder(0.3R[1], 0.2R[1]; range_unit=R[2]),
                   R -> cuboid(; xrange=[-0.3, 0.3] .* R[1], yrange=[-0.3, 0.3] .* R[1], zrange=[-0.3, 0.3] .* R[1], range_unit=R[2]),
                   R -> sphericalshell(0.1R[1], 0.3R[1]; range_unit=R[2]), R -> cylindricalshell(0.1R[1], 0.3R[1], 0.2R[1]; range_unit=R[2]))
        for region in regions
            rows(unit) = subregion(gas, region((box(unit), unit)); verbose=false)
            @test 0 < length(rows(:SI).data) < length(gas.data)
            @test same(rows(:SI), rows(:m)) && same(rows(:cgs), rows(:cm))
        end
        # the cells on the boundary become as small as asked for in every unit; :pc made none smaller
        ball = sphere(0.3; range_unit=:standard)
        cells(size) = length(subregion(gas, ball; refine_to=size, verbose=false).data)
        @test cells([0.04box(:pc), :pc]) == cells([0.04box(:kpc), :kpc]) == cells([0.04box(:SI), :SI]) == cells(0.04info.boxlen)
        @test cells(0.04info.boxlen) > cells(info.boxlen)
        check(u -> restframe(gas; vcenter=[1e3, 0, 0], u...), :restframe; vunit=_VELOCITY)
        check(u -> restframe(gas; vcenter=(x, y, z) -> (x, y, z) .* 1e-17, center=fill(0.4box(u.center_unit), 3), u...), :restframe; vunit=_VELOCITY, center_unit=_LENGTH)
    end

    @testset "profiles and histograms" begin
        check(u -> pdf(gas, :rho; u...), :pdf; unit=_DENSITY)
        for (y, unit) in ((:rho, _DENSITY), (:T, _KELVIN))
            check(u -> profile(gas, :r_sphere, y; nbins=5, u...), :profile; xunit=_LENGTH, unit=unit, weight_unit=_MASS, range_unit=_LENGTH)
        end
        p = check(u -> profile(gas, :r_sphere; nbins=5, binsize=(0.1box(u.xunit), u.xunit), u...), :profile; xunit=_LENGTH, unit=_MASS)
        @test (p.xunit, p.unit, p.weight_unit) == (:m, :kg, :kg) && sum(p.sum) ≈ msum(gas, :SI)
        check(u -> profile(gas, :r_sphere, :rho; nbins=5, center=fill(0.4box(u.center_unit), 3), u...), :profile; center_unit=_LENGTH)
        # several fields have a unit each
        several = profile(gas, :r_sphere, [:rho, :T, :vx]; unit=:SI, nbins=5)
        @test several.unit == [:kg_m3, :K, :m_s]
        for (y, unit) in zip(several.yvar, several.unit)
            @test isequal(several.fields[y].mean, profile(gas, :r_sphere, y; unit, nbins=5).mean)
        end
        @test profile(gas, :r_sphere, [:vx, :vy]; unit=:SI, nbins=5).unit === :m_s
        h = check(u -> phase(gas, :rho, :T, :vx; nbins=5, u...), :phase; xunit=_DENSITY, yunit=_KELVIN, cunit=_VELOCITY, weight_unit=_MASS, range_unit=_LENGTH)
        @test (h.xunit, h.yunit, h.cunit, h.weight_unit) == (:kg_m3, :K, :m_s, :kg)
        check(u -> phase(gas, :r_sphere, :T; nbins=5, center=fill(0.4box(u.center_unit), 3), u...), :phase; center_unit=_LENGTH)
        check(u -> profile3d(gas, :x, :rho, :T, :vx; nbins=3, u...), :profile3d; xunit=_LENGTH, yunit=_DENSITY, zunit=_KELVIN, cunit=_VELOCITY,
              weight_unit=_MASS, range_unit=_LENGTH, center_unit=_LENGTH)
        check(u -> velocitydispersion(gas; nbins=3, thermal=true, u...), :velocitydispersion; vunit=_VELOCITY, xunit=_LENGTH, range_unit=_LENGTH, center_unit=_LENGTH)
        check(u -> localdispersion(gas; patchsize=[0.5box(u.patch), u.patch], min_cells_per_patch=2, Base.structdiff(u, (patch=0,))...),
              :localdispersion; vunit=_VELOCITY, range_unit=_LENGTH, center_unit=_LENGTH, patch=_LENGTH)
        loadgas(output) = load(gethydro)
        check(u -> profiletimeseries(loadgas, [2], :r_sphere, :rho; edges=0:0.1:0.5, u...), :profiletimeseries; time_unit=_TIME)
    end

    @testset "maps" begin
        small = (res=16, quiet...)
        m = check(u -> projection(gas, :sd, u.unit; small...), :projection; unit=_COLUMN)
        @test m.maps_unit[:sd] === :kg_m2
        @test sum(m.maps[:sd]) * (m.pixsize * getunit(info, :m))^2 ≈ msum(gas, :SI)
        check(u -> projection(gas, [:sd, :T, :vx]; small..., u...), :projection; units=([:kg_m2, :K, :m_s], [:g_cm2, :K, :cm_s]))
        @test projection(gas, [:sd, :T, :vx], :SI; small...).maps_unit == Dict(:sd => :kg_m2, :T => :K, :vx => :m_s)
        check(u -> projection(gas, :rho; xrange=[-0.3, 0.3] .* box(u.range_unit), center=[:bc], pxsize=[0.05box(u.range_unit), u.range_unit],
                              data_center=fill(0.4box(u.data_center_unit), 3), weighting=[:mass, :SI], quiet..., u...), :projection;
              range_unit=_LENGTH, data_center_unit=_LENGTH)
        tilted = (inclination=40, azimuth=20, center=[:bc])
        check(u -> projection(gas, [:sd, :vlos], :SI; depth=0.2box(u.depth_unit), tilted..., small..., u...), :projection; depth_unit=_LENGTH)
        check(u -> projection(gas, :sd; fov=0.3box(u.fov_unit), split=true, refine_to=[0.04box(u.fov_unit), u.fov_unit], tilted..., small..., u...),
              :projection; fov_unit=_LENGTH)
        spinning = restframe(gas; vcenter=(x, y, z) -> (y, -x, 0.0), center=[:bc])
        check(u -> projection(spinning, :sd; angmom_radius=[0.3box(u.range_unit), u.range_unit], direction=:faceon, center=[:bc], small..., u...),
              :projection; range_unit=_LENGTH)
        check(u -> projection(part, [:sd, :vx], :SI; thickness=0.4box(u.thickness_unit), offset=0.1box(u.offset_unit), center=[:bc], small..., u...),
              :projection; thickness_unit=_LENGTH, offset_unit=_LENGTH)
        check(u -> projection(part, :sd; fov=0.3box(u.fov_unit), tilted..., small..., u...), :projection; fov_unit=_LENGTH)
        @test same(project(gas, :sd, :SI; small...), project(gas, :sd, :kg_m2; small...))
        @test check(u -> getextent(m, u.unit), :getextent; unit=_LENGTH)[2] ≈ box(:m)
        check(u -> profile(m, :sd; binsize=(0.1box(u.xunit), u.xunit), center=fill(0.1box(u.range_unit), 2), u...), :profile; xunit=_LENGTH, range_unit=_LENGTH)
        check(u -> profile(m, :sd; center=fill(0.1box(u.center_unit), 2), u...), :profile; center_unit=_LENGTH)
        check(u -> periodic_recenter(m; center=fill(0.25box(u.range_unit), 3), verbose=false, u...), :periodic_recenter; range_unit=_LENGTH)
        check(u -> rotation_sequence(gas, :sd, :SI; angles=[0, 40], axis=[0, 0, 1], fov=0.3box(u.fov_unit), res=8, show_progress=false, u...), :rotation_sequence; fov_unit=_LENGTH)
        check(u -> gridoverlay(gas; xrange=[-0.3, 0.3] .* box(u.range_unit), u...), :gridoverlay; unit=_LENGTH, range_unit=_LENGTH)
        @test same(slice(gas, :rho, :SI; slice_pos=0.3box(:SI), slice_unit=:SI, verbose=false), slice(gas, :rho, :kg_m3; slice_pos=0.3box(:m), slice_unit=:m, verbose=false))
        check(u -> offaxis_slice(gas, :rho, :SI; offset=0.1box(u.offset_unit), res=16, inclination=40, verbose=false, u...), :offaxis_slice;
              offset_unit=_LENGTH, range_unit=_LENGTH)
        check(u -> covering_grid(gas, :rho, :SI; xrange=[-0.3, 0.3] .* box(u.range_unit), center=[:bc], lmax=3, verbose=false, u...), :covering_grid;
              pos_unit=_LENGTH, range_unit=_LENGTH)
        check(u -> covering_grid_memory(gas, [:rho]; xrange=[-0.3, 0.3] .* box(u.range_unit), center=[:bc], verbose=false, u...), :covering_grid_memory; range_unit=_LENGTH)
        # a thickness of the gas at full opacity, and the keywords of the view
        tau(u) = (tau_unit_length=[0.1box(u.tau_unit_length), u.tau_unit_length],)
        rest(u) = Base.structdiff(u, (tau_unit_length=0,))
        look = check(u -> volumelook(gas, :rho; rest(u)..., tau(u)...), :volumelook; unit=_DENSITY, tau_unit_length=_LENGTH)
        @test look.unit === :kg_m3
        check(u -> volumerender(gas, :rho; res=8, verbose=false, rest(u)..., tau(u)...), :volumerender; unit=_DENSITY, tau_unit_length=_LENGTH)
        check(u -> volumerender(gas, :vlos; res=8, scale=:linear, verbose=false, u...), :volumerender; unit=_VELOCITY)
        view = (unit=_DENSITY, tau_unit_length=_LENGTH, fov_unit=_LENGTH)
        check(u -> volumeorbit(gas, :rho; angles=[0, 40], axis=[0, 0, 1], res=8, fov=0.3box(u.fov_unit), rest(u)..., tau(u)...), :volumeorbit; view...)
        stops(R) = [(fov=0.4R, center=[:bc]), (fov=0.2R, center=fill(0.4R, 3))]
        check(u -> volumepath(gas, :rho; axis=[0, 0, 1], keyframes=stops(box(u.fov_unit)), frames=3, res=8, rest(u)..., tau(u)...), :volumepath; view...)
    end

    @testset "clumps" begin
        middle = median(getvar(gas, :rho))
        call(u) = clumpfind(gas, :rho; threshold=middle * getunit(info, :rho, u.threshold_unit), linking_length=0.1box(u.pos_unit), u...)
        cat = check(call, :clumpfind; threshold_unit=_DENSITY, pos_unit=_LENGTH, mass_unit=_MASS)
        @test (cat.meta.threshold_unit, cat.meta.pos_unit, cat.meta.mass_unit) == (:kg_m3, :m, :kg)
        both(u) = [(obj=gas, field=:rho, threshold=middle * getunit(info, :rho, u.threshold_unit), threshold_unit=u.threshold_unit, name=:gas),
                   (obj=part, field=:mass, threshold=0.0, name=:stars)]
        check(u -> clumpfind(both(u); linking_length=0.1box(u.pos_unit), pos_unit=u.pos_unit, mass_unit=u.mass_unit), :clumpfind;
              threshold_unit=_DENSITY, pos_unit=_LENGTH, mass_unit=_MASS)
        # it prints times, so only that the threshold is understood
        lines = mktemp() do file, io
            redirect_stdout(() -> clumpfind_benchmarks(gas; threshold=middle * info.unit_d * 1e3, threshold_unit=:SI, linking_length=0.1box(:kpc), reps=1), io)
            close(io)
            readlines(file)
        end
        push!(tested, (:clumpfind_benchmarks, :threshold_unit))
        @test any(contains("selected cells"), lines)
    end

    @testset "files" begin
        dir = mktempdir()
        savedata(gas, dir, :write; verbose=false)
        check(u -> loaddata(2, dir, :hydro; xrange=[-0.3, 0.3] .* box(u.range_unit), center=[:bc], verbose=false, u...), :loaddata; range_unit=_LENGTH)
        for (f, name) in ((gethydro, :gethydro), (getparticles, :getparticles))
            check(u -> load(f; xrange=[-0.3, 0.3] .* box(u.range_unit), center=fill(0.5box(u.range_unit), 3), u...), name; range_unit=_LENGTH)
        end
        function converted(u)
            to = mktempdir()
            convertdata(2, [:hydro]; path, fpath=to, xrange=[-0.3, 0.3] .* box(u.range_unit), center=[:bc], quiet..., u...)
            return loaddata(2, to, :hydro; verbose=false)
        end
        check(converted, :convertdata; range_unit=_LENGTH)
        rows(u) = timeseries(path, d -> (n = length(d.data), mass = msum(d)); xrange=[-0.3, 0.3] .* box(u.range_unit), center=[:bc], verbose=false, u...)
        check(rows, :timeseries; range_unit=_LENGTH, time_unit=_TIME)
        movie(u) = getmovie(path, :sd; res=8, verbose=false, u...)
        film = check(movie, :getmovie; unit=_COLUMN, time_unit=_TIME, range_unit=_LENGTH)
        @test (film.unit, film.time_unit) == (:kg_m2, :s)
        check(u -> movie((fov=0.3box(u.fov_unit), u...)), :getmovie; fov_unit=_LENGTH)

        # VTK: the arrays and the units in the sidecar
        written(folder) = [name => read(joinpath(folder, name)) for name in readdir(folder) if !endswith(name, ".meta.json")]
        function vtk(object, u)
            folder = mktempdir()
            export_vtk(object, joinpath(folder, "a"); scalars=[:mass], vector=[:vx, :vy, :vz], verbose=false, u...)
            sidecar = first(filter(endswith(".meta.json"), readdir(folder; join=true)))
            return written(folder), filter(contains("unit"), readlines(sidecar))
        end
        for object in (gas, part)
            check(u -> vtk(object, u), :export_vtk; scalars_unit=([:kg], [:g]), vector_unit=_VELOCITY, positions_unit=_LENGTH)
        end
        # tables, maps and profiles as text
        function text(; kw...)
            file = joinpath(mktempdir(), "a.csv")
            exportdata(gas, file; vars=[:x, :rho], verbose=false, kw...)
            return read(file, String), filter(contains(r"\"(kg_m3|m|g_cm3|cm|SI|cgs)\""), readlines(file * ".meta.json"))
        end
        check(u -> text(; u...), :exportdata; units=([:m, :kg_m3], [:cm, :g_cm3]))
        @test text(units=:SI) == text(units=(x=:SI, rho=:kg_m3)) == text(units=[:m, :kg_m3])
        @test length(last(text(units=:SI))) == 2
        exported(result; kw...) = Mera._exportset(result; kw...)
        m = projection(gas, :sd, :SI; res=8, quiet...)
        check(u -> exported(m; u...), :exportdata; length_unit=_LENGTH)
        several = exported(profile(gas, :r_sphere, [:rho, :T]; unit=:SI, nbins=5))
        @test several.units["fields.rho.mean"] == "kg_m3" && several.units["fields.T.median"] == "K"
    end

    @testset "cosmology" begin
        run = deepcopy(info)
        run.H0, run.aexp, run.omega_m, run.omega_l, run.omega_k, run.omega_b = 70.0, 0.5, 0.3, 0.7, 0.0, 0.045
        check(u -> age_of_universe(run; u...), :age_of_universe; unit=_TIME)
        check(u -> cosmic_time(run, 0.3; u...), :cosmic_time; unit=_TIME)
        check(u -> lookback_time(run, 0.3; u...), :lookback_time; unit=_TIME)
        check(u -> age_from_aform(run, [0.2, 0.4]; u...), :age_from_aform; unit=_TIME)
        check(u -> stellar_age(run, [-1.0, -0.5]; u...), :stellar_age; unit=_TIME)
        check(u -> formation_time(run, [-1.0, -0.5]; u...), :formation_time; unit=_TIME)
        for (name, f) in ((:critical_density, critical_density), (:mean_matter_density, mean_matter_density), (:mean_baryon_density, mean_baryon_density))
            @test check(u -> f(run; u...), name; unit=_DENSITY) ≈ f(run) * 1e3
        end
        @test check(u -> gettime(run; u...), :gettime; unit=_TIME) ≈ cosmic_time(run, 0.5; unit=:s) rtol=1e-3
    end

    @testset "reports" begin
        cards = [ProjectionCard(:hydro, :sd; unit=:SI, res=8), PhaseCard(:hydro, :rho, :T; xunit=:SI, yunit=:SI, nbins=(4, 4)),
                 ProfileCard(:hydro, :r_cylinder, :rho; unit=:SI, xunit=:SI, nbins=4), ScalarCard(:hydro, :mass; unit=:SI)]
        meta = [Mera.card_compute(card, gas).meta for card in cards]
        @test meta[1].unit === :kg_m2 && (meta[2].xunit, meta[2].yunit) == (:kg_m3, :K)
        @test (meta[3].unit, meta[3].xunit) == (:kg_m3, :m) && meta[4].unit === :kg
        @test [Mera._unit_label(u) for u in (:kg_m3, :cm_3, :s_1, :m_2_s_1, :cm_6, :J_kg_K, :Tesla, :m2_s, :Msol_pc2)] ==
              ["kg/m³", "cm⁻³", "s⁻¹", "m⁻² s⁻¹", "cm⁻⁶", "J/kg/K", "T", "m²/s", "M⊙/pc²"]
    end

    @testset "errors, and units of the user" begin
        @test_throws "needs the name of one: getunit(info, :rho, :SI)" getunit(info, :SI)
        @test_throws "Did you mean: :SI" getunit(info, :si)
        @test_throws "does not know what :birth measures" getvar(part, :birth, :SI)
        @test_throws "Its unit depends on γ" getvar(gas, :entropy_index, :cgs)
        @test_throws ":Np1_cgs is the photon density" getunit(info, :Np1, :SI)
        @test_throws "wrong dimension for :length" gethydro(info; xrange=[0, 1], range_unit=:Msol, quiet...)
        @test_throws "wrong dimension for :velocity" bulk_velocity(gas, :kpc)
        @test_throws "does not know what :_si_field measures" add_field(:_si_field, (d, deps) -> deps[:rho]; unit=:SI)
        @test !(:_si_field in list_fields(:hydro))
        # a name of the user comes first, for a field of the user too
        add_unit(:SI, 3.0); add_field(:_si_field, (d, deps) -> deps[:rho]; depends_on=[:rho])
        try
            @test getvar(gas, :rho, :SI) ≈ 3getvar(gas, :rho) && getvar(gas, :_si_field, :SI) ≈ 3getvar(gas, :rho)
            @test msum(gas, :SI) ≈ 3msum(gas)
            delete_unit(:SI)
            @test_throws "does not know what :_si_field measures" getvar(gas, :_si_field, :SI)
            @test getvar(gas, :_si_field, :kg_m3) ≈ getvar(gas, :rho, :SI)
        finally
            delete_unit(:SI); delete_field(:_si_field)
        end
        push!(tested, (:add_field, :unit))
    end

    @testset "data of other kinds" begin
        # the readers of gravity, radiation, clumps and sinks, on outputs that hold them
        for (f, name, output) in ((getgravity, :getgravity, PUBLIC_FIXTURES[:sedov3d_grav_part]), (getrt, :getrt, PUBLIC_FIXTURES[:stromgren3d]),
                                  (getclumps, :getclumps, PUBLIC_FIXTURES[:clumps3d]), (getsinks, :getsinks, PUBLIC_FIXTURES[:sinks3d]))
            if !isdir(output.path)
                @test_skip "$(output.path) is not available"
                push!(tested, (name, :range_unit))
                continue
            end
            run = getinfo(last(output.outputs), output.path; verbose=false)
            side(u) = run.boxlen * getunit(run, :length, u.range_unit)
            check(u -> f(run; xrange=[-0.3, 0.3] .* side(u), center=[:bc], verbose=false, u...), name; range_unit=_LENGTH)
        end
    end

    @testset "no keyword for a unit is missing here" begin
        angles = (:angle_unit,)                           # :deg or :rad
        @test isempty(sort!([p for p in setdiff(unit_keywords(), tested) if !(p[2] in angles)]))
    end
end
