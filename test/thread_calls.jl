# thread_calls.jl: calls that share their work among all threads, each with a fingerprint of all that it returns
# ======================================================================================================================
#     julia -t 5 --project=. test/thread_calls.jl
# prints one line for each call. 90_thread_reproducibility_tests.jl runs this file with several numbers of threads: every
# line must be the same. A function that newly uses threads gets a line in `CALLS`. No simulation files are needed.
# The calls with `limit...` are made again with `max_threads=1` and `2`. If that changes a result, its line says so.

using Mera, Random
using Mera: IndexedTables

# ---- fingerprints ----------------------------------------------------------------------------------------------------

# One number for all that a result holds. It is the same for the same types, sizes and values, where every NaN is equal
# and 0.0 differs from -0.0.
fingerprint(x, h::UInt=zero(UInt)) = hash(x isa Number ? x : repr(x), h)
fingerprint(x::Union{AbstractArray,Tuple}, h::UInt=zero(UInt)) =
    foldl((h, value) -> fingerprint(value, h), x; init=hash(string(typeof(x), x isa Tuple ? "" : size(x)), h))
fingerprint(x::NamedTuple, h::UInt=zero(UInt)) = fingerprint(Tuple(x), fingerprint(keys(x), h))
fingerprint(x::AbstractDict, h::UInt=zero(UInt)) = fingerprint(Tuple(sort!(collect(pairs(x)); by=repr ∘ first)), h)
fingerprint(x::Pair, h::UInt=zero(UInt)) = fingerprint((x.first, x.second), h)
fingerprint(t::IndexedTables.AbstractIndexedTable, h::UInt=zero(UInt)) =
    fingerprint((IndexedTables.pkeynames(t), IndexedTables.columns(t)), h)
fingerprint(x::Union{Mera.DataSetType,Mera.DataMapsType}, h::UInt=zero(UInt)) =
    fingerprint(Tuple(name => getfield(x, name) for name in fieldnames(typeof(x)) if isdefined(x, name)), h)
fingerprint(::Mera.InfoType, h::UInt=zero(UInt)) = h                  # describes the input, not the result

# ---- the data --------------------------------------------------------------------------------------------------------

# Gas on two levels, with the middle of the box refined, the gravity in its cells, the same number of particles, and the
# gas cells of a moving mesh. 700 000 rows are six parts for the threads.
const (GAS, GRAVITY, PARTICLES, MESH) = let rng = MersenneTwister(1), F = synthetic_clumps(; lmax=5)
    refined(cell) = all(in(13:52), cell)
    coarse = [(6, c...) for c in Iterators.product(1:64, 1:64, 1:64) if !refined(c)]
    cells = [coarse; [(7, c...) for c in vec(collect(Iterators.product(25:104, 25:104, 25:104)))]]
    level, cx, cy, cz = (getindex.(cells, i) for i in 1:4)
    n = length(cells)
    rho = exp.(randn(rng, n))
    F.info.levelmin, F.info.levelmax = 6, 7
    gas = F.gas; gas.lmin, gas.lmax = 6, 7
    gas.data = IndexedTables.table((; level, cx, cy, cz, rho, vx=8 .* randn(rng, n), vy=8 .* randn(rng, n),
                                    vz=8 .* randn(rng, n), p=0.09 .* rho .* exp.(randn(rng, n))); pkey=[:level, :cx, :cy, :cz])

    place() = clamp.(0.5 .+ 0.15 .* randn(rng, n), 0.001, 0.999) .* F.info.boxlen
    points = (id=collect(1:n), level=fill(7, n), x=place(), y=place(), z=place(), vx=randn(rng, n), vy=randn(rng, n),
              vz=randn(rng, n), mass=rand(rng, n))
    particles = F.particles; particles.data = IndexedTables.table(points; pkey=[:id])
    mesh = deepcopy(particles)                                    # one cell in fifty has no volume, it counts as a point
    volume = ifelse.(rand(rng, n) .< 0.02, NaN, F.info.boxlen^3 / n .* exp.(randn(rng, n)))
    mesh.data = IndexedTables.table(merge(points, (; volume, rho=points.mass ./ volume)); pkey=[:id])

    gravity = Mera.GravDataType()
    gravity.data = IndexedTables.table((; level, cx, cy, cz, epot=-rand(rng, n), ax=randn(rng, n), ay=randn(rng, n),
                                        az=randn(rng, n)); pkey=[:level, :cx, :cy, :cz])
    for name in (:info, :lmin, :lmax, :boxlen, :ranges, :scale)
        setfield!(gravity, name, getfield(gas, name))
    end
    (gas, gravity, particles, mesh)
end

# a field of the user, computed on all threads, and one that needs all rows
add_field(:speed_ratio, (o, d) -> sqrt.(d[:vx] .^ 2 .+ d[:vy] .^ 2) ./ d[:cs]; depends_on=[:vx, :vy, :cs], rowwise=true)
add_field(:share, (o, d) -> d[:mass] ./ sum(d[:mass]); depends_on=[:mass], datatypes=[:hydro, :particle])

# ---- the calls -------------------------------------------------------------------------------------------------------

const MIDDLE = (center=[:bc], range_unit=:standard)               # lengths as fractions of the box
const TILTED = (inclination=40, azimuth=20, axis=:z, center=[:bc])
const BALL, DISC = sphere(0.3; MIDDLE...), cylinder(0.35, 0.1; axis=[1.0, 0.4, 0.7], MIDDLE...)
const SHAPES = ("sphere" => BALL, "tilted disc" => DISC, "shell" => sphericalshell(0.1, 0.3; MIDDLE...),
                "cuboid" => cuboid(; xrange=[-0.3, 0.2], yrange=[-0.1, 0.4], zrange=[-0.2, 0.2], MIDDLE...),
                "joined regions" => (BALL ∪ DISC) \ sphere(0.05; MIDDLE...))
const NAMED_SHAPES = ((subregion, :cuboid, (xrange=[-0.3, 0.2], yrange=[-0.1, 0.4])), (subregion, :sphere, (radius=0.3,)),
                      (subregion, :cylinder, (radius=0.3, height=0.1)), (shellregion, :sphere, (radius=[0.1, 0.3],)),
                      (shellregion, :cylinder, (radius=[0.1, 0.3], height=0.1)))

# all files that `write(folder)` makes, but not the records beside them, which hold the date and the number of threads
function files(write)
    mktempdir() do dir
        write(dir)
        [(name, read(joinpath(path, name))) for (path, _, names) in walkdir(dir) for name in names if !endswith(name, ".json")]
    end
end

# the small RAMSES output that comes with Mera, read in chunks of a few values
const MINI = getinfo(2, joinpath(pkgdir(Mera), "assets", "mini_ramses"); verbose=false)
function read_in_chunks(reader)
    before, Mera.CHUNK_VALUES[] = Mera.CHUNK_VALUES[], 100
    try
        return reader(MINI; verbose=false, show_progress=false)
    finally
        Mera.CHUNK_VALUES[] = before
    end
end

# the cells of GAS as those of a RAMSES run
function ramses_gas()
    gas = gethydro(MINI; verbose=false, show_progress=false)
    gas.info, gas.data = deepcopy(MINI), GAS.data
    gas.lmin, gas.lmax = gas.info.levelmin, gas.info.levelmax = 6, 7
    gas.info.particles = false
    return gas
end

const CALLS = Pair{String,Function}[
    "getvar, gas" => (; limit...) -> getvar(GAS, [:rho, :T, :mach, :entropy_specific, :vϕ_cylinder, :lz, :jeanslength],
                                            [:nH, :K, :standard, :standard, :km_s, :standard, :pc]; center=[:bc], limit...),
    "getvar, one quantity" => (; limit...) -> (getvar(GAS, :level; limit...), getvar(PARTICLES, :id; limit...),
                                               getvar(GAS, :r_sphere, :kpc; center=[:bc], limit...)),
    "getvar, masked" => (; limit...) -> getvar(GAS, [:x, :vr_sphere, :T]; center=[:bc], mask=getmask(GAS, BALL), limit...),
    "getvar about another axis" => (; limit...) -> getvar(GAS, [:vϕ_cylinder, :x]; center=[:bc], direction=:x, limit...),
    "getvar in the frame of the gas" => (; limit...) -> getvar(GAS, :vr_sphere, :km_s; center=[:bc], vcenter=:auto, limit...),
    "getvar, gravity" => (; limit...) -> (getvar(GRAVITY, [:ar_sphere, :epot]; center=[:bc], limit...),
                                          getvar(GRAVITY, GAS, [:gravitational_energy, :Fg], [:erg, :standard]; limit...)),
    "getvar, particles" => (; limit...) -> getvar(PARTICLES, [:r_cylinder, :vϕ_cylinder, :ekin]; center=[:bc], limit...),
    "getvar, a moving mesh" => (; limit...) -> getvar(MESH, [:rho, :cellsize, :volume, :v]; limit...),
    "getvar, own fields" => (; limit...) -> (getvar(GAS, [:speed_ratio, :share, :p]; limit...),
                                             getvar(PARTICLES, :share; limit...)),
    "profile" => (; limit...) -> profile(GAS, :r_sphere, :T; nbins=40, xunit=:kpc, unit=:K, center=[:bc], limit...),
    "profile, logarithmic bins" => (; limit...) -> profile(GAS, :rho, :p; scale=:log, nbins=60, limit...),
    "profile, resampled errors" => (; limit...) -> profile(PARTICLES, :r_cylinder, :vz; nbins=20, center=[:bc],
                                                           bootstrap=5, limit...),
    "profile, errors from parts" => (; limit...) -> profile(GAS, :r_sphere, [:T, :vx]; nbins=20, center=[:bc],
                                                            mask=getmask(GAS, BALL), parts=(3, 2, 2), limit...),
    "profile, errors from parts, particles" => (; limit...) -> profile(PARTICLES, :r_cylinder, :vz; nbins=20, center=[:bc],
                                                                       parts=2, limit...),
    "profile, own statistic" => (; limit...) -> profile(GAS, :r_cylinder, :vz; nbins=20, center=[:bc],
                                                        statistic=(v, w) -> sum(v .* w), limit...),
    "phase" => (; limit...) -> phase(GAS, :rho, :T; xscale=:log, yscale=:log, nbins=(60, 60), xunit=:nH, yunit=:K, limit...),
    "phase, a third quantity" => (; limit...) -> phase(GAS, :rho, :T, :vx; xscale=:log, yscale=:log, nbins=(30, 30), limit...),
    "phase, median of a third quantity" => (; limit...) -> phase(PARTICLES, :x, :y, :vz; nbins=(30, 30), cstat=:median,
                                                                 limit...),
    "profile3d" => () -> profile3d(GAS, :x, :y, :z, :vx; nbins=(12, 12, 12)),
    "velocitydispersion" => () -> velocitydispersion(GAS; nbins=20),
    "localdispersion" => () -> localdispersion(GAS; patchsize=[100.0, :pc], thermal=false),
    "pdf" => () -> pdf(GAS, :rho; bins=60),

    ("$name of $kind" => (; limit...) -> subregion(data, shape; limit...) for (name, shape) in SHAPES,
        (kind, data) in ("gas" => GAS, "particles" => PARTICLES))...,
    "sphere, whole cells" => (; limit...) -> subregion(GAS, BALL; split=false, limit...),
    "outside of a disc" => (; limit...) -> subregion(GAS, DISC; inverse=true, limit...),
    "cut twice" => (; limit...) -> subregion(subregion(GAS, BALL), DISC; limit...),
    "sphere, edge refined" => (; limit...) -> subregion(GAS, BALL; refine=1, limit...),
    "tilted disc, edge refined to a size" => (; limit...) -> subregion(GAS, DISC; refine_to=0.004, inverse=true, limit...),
    "sphere of a moving mesh" => (; limit...) -> subregion(MESH, BALL; split=true, limit...),
    ("$how(:$shape) of $kind" => (; limit...) -> how(data, shape; MIDDLE..., size..., limit...)
        for (how, shape, size) in NAMED_SHAPES, (kind, data) in ("gas" => GAS, "particles" => PARTICLES))...,

    "getmask, region" => (; limit...) -> (getmask(GAS, BALL ∪ DISC; limit...), getmask(PARTICLES, !BALL; limit...)),
    "getmask, condition" => (; limit...) -> getmask(GAS, Above(:rho, 2.0) & !Below(:T, 1e3; unit=:K); limit...),
    "filterdata" => (; limit...) -> (filterdata(GAS, InRange(:rho, 0.5, 2.0); limit...),
                                     filterdata(PARTICLES, Below(:r_sphere, 0.3); center=[:bc], limit...)),
    "filterdata, own function" => (; limit...) -> filterdata(GAS, :rho, x -> x > 1.5; limit...),
    "rows of a table" => () -> (GAS.data[1:2:end], PARTICLES.data[sortperm(PARTICLES.data.columns.mass)]),

    "maps of several quantities" => () -> projection(GAS, [:sd, :T, :vx, :σ, :p]; res=100, show_progress=false),
    "maps, masked" => () -> projection(GAS, [:sd, :vy, :vz]; res=90, direction=:x, mask=getmask(GAS, BALL), show_progress=false),
    "frames of a movie" => () -> rotation_sequence(GAS, :sd; angles=0:40:160, inclination=40, axis=:z, fov=0.2, res=40,
                                                   parallel_frames=true),
    "map of a moving mesh" => () -> projection(filterdata(MESH, IsFinite(:volume) & Below(:r_sphere, 0.05); center=[:bc]),
        [:sd, :vx]; weighting=:voronoi, xrange=[-0.03, 0.03], yrange=[-0.03, 0.03], MIDDLE..., pxsize=[0.001, :kpc],
        show_progress=false),
    # maps that differ in their last digits between two threads and five; with one thread for all of the work they do not
    "tilted map, max_threads=1" => () -> projection(GAS, [:sd, :vx, :σ]; TILTED..., res=60, max_threads=1, show_progress=false),
    "tilted map of particles, max_threads=1" => () -> projection(PARTICLES, [:sd, :vz]; TILTED..., res=60, max_threads=1,
                                                                 show_progress=false),
    "volumeorbit, max_threads=1" => () -> [(frame.image, frame.alpha, frame.value) for frame in volumeorbit(GAS, :rho;
        angles=0:60:120, inclination=40, axis=:z, fov=0.2, res=40, colorrange=(0.1, 10.0), max_threads=1)],
    "clumpfind" => () -> clumpfind(GAS, :rho; threshold=12.0, linking_length=0.012).clumps,
    "export_vtk" => () -> files(dir -> export_vtk(subregion(GAS, sphere(0.05; MIDDLE...); split=false), joinpath(dir, "gas");
        scalars=[:rho], scalars_unit=[:nH], interpolate_higher_levels=false, verbose=false)),
    ("$reader" => () -> read_in_chunks(reader) for reader in (gethydro, getparticles))...,
    "amroverview" => () -> amroverview(MINI),
    "repartition" => () -> files(dir -> repartition(MINI, 3; outpath=dir, verbose=false)),
    "writeramses" => () -> files(dir -> writeramses(3; hydro=ramses_gas(), outpath=dir, verbose=false)),
]

takes_limit(call) = !isempty(Base.kwarg_decl(only(methods(call))))

if abspath(PROGRAM_FILE) == @__FILE__
    verbose(false)
    for (name, call) in CALLS
        result = fingerprint(call())
        limits = takes_limit(call) ? filter(<(Threads.nthreads()), 1:2) : Int[]
        others = [n for n in limits if fingerprint(call(; max_threads=n)) != result]
        println(rpad(name, 45), string(result; base=16, pad=16), isempty(others) ? "" : ", not so with max_threads=$others")
    end
end
