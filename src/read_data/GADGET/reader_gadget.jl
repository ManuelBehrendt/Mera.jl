# ====================================================================================
# GADGET reader (HDF5 snapshots) — particles
#
# A frontend for the GADGET HDF5 snapshot format (also written by GIZMO, AREPO, SWIFT, EAGLE,
# IllustrisTNG, …): a `Header` group of attributes plus one group per particle type — `PartType0`
# (gas), `PartType1` (halo/DM), `PartType2` (disk), `PartType3` (bulge), `PartType4` (stars),
# `PartType5` (boundary/BH) — each with `Coordinates`/`Velocities` (3×N), `ParticleIDs`, and
# `Masses` (or a per-type value in `Header/MassTable`).
#
# GADGET is particle-based (no Eulerian grid), so this reads into Mera's `PartDataType` via
# `getparticles` — columns `(:x,:y,:z, :vx,:vy,:vz, :mass, :id, :family)` — and the particle
# analysis (getvar / projection / msum / …) runs unchanged. `:family` is the PartType (0–5).
#
# Gas (PartType0): the Voronoi/SPH cell fields present in the file are read as columns —
# Density→:rho, InternalEnergy→:u, ElectronAbundance→:ne, GFM_Metallicity→:metallicity,
# StarFormationRate→:sfr, NeutralHydrogenAbundance→:nh, Machnumber→:mach, Potential→:gpot — and
# :volume = mass/ρ is derived; getvar adds :T, :p, :cs. The MagneticField vector (AREPO/TNG MHD)
# becomes :bx,:by,:bz. Base CGS units come from the Header; comoving→physical a/h is applied.
# ====================================================================================

const _GADGET_FAMILY = Dict(0=>"gas", 1=>"halo/DM", 2=>"disk", 3=>"bulge", 4=>"stars", 5=>"bndry/BH")

# 1-D gas-cell fields (AREPO/TNG PartType0) exposed as columns: HDF5 dataset => Mera symbol.
# Only those actually present in a given snapshot are read (illustris_python-style field selection).
# :gpot carries an a⁻¹ comoving→physical factor (applied after read); :nh/:mach are dimensionless.
# Star (PartType4) fields. GFM_StellarFormationTime is the SCALE FACTOR at which the star formed
# (not a time), so it is exposed under its own name :aform rather than reusing the RAMSES :birth,
# which is super-conformal time — see getvar(:age)/:zform and `age_from_aform`. TNG marks WIND
# particles with a_form < 0; the value is stored raw so that marker stays visible.
const _GADGET_STAR_FIELDS = (("GFM_StellarFormationTime", :aform),
                             # The mass a star particle was BORN with, before post-formation
                             # mass loss. `sfr`/`sfr_snapshot` already prefer a stored
                             # initial-mass column over the current `:mass` (see
                             # _INITMASS_CANDIDATES, which lists :minit first) — the column
                             # simply was not exposed, so AREPO always fell back to :mass and
                             # every star-formation-history bin older than ~100 Myr came out
                             # biased low. Mapping it makes that existing preference work.
                             ("GFM_InitialMass", :minit),
                             # the same two under the names GADGET-3 and GIZMO use (AGORA's
                             # AREPO too). StellarFormationTime is the scale factor only in a
                             # cosmological run; in an isolated one it is a time and is not read
                             # as :aform. When a file has both names, the first one listed wins.
                             ("StellarFormationTime", :aform),
                             ("InitialStellarMass", :minit),
                             )

const _GADGET_GAS_FIELDS = (("Density", :rho), ("InternalEnergy", :u), ("ElectronAbundance", :ne),
                            ("StarFormationRate", :sfr),
                            # the SPH smoothing length GADGET used for this particle (the radius at
                            # which its kernel reaches zero). Moving-mesh AREPO does not write it;
                            # `weighting=:sph` prefers it over the volume estimate when present.
                            ("SmoothingLength", :hsml),
                            ("NeutralHydrogenAbundance", :nh), ("Machnumber", :mach),
                            # zoom runs track how much of a cell's mass came from the
                            # high-resolution region — the gas counterpart of the
                            # collisionless check in `contamination`. Ratio it against
                            # :mass to get the clean fraction of a cell.
                            ("HighResGasMass", :highresgasmass),
                            # net cooling rate Λ_net/n_H² [erg cm³ s⁻¹] — stored AS WRITTEN,
                            # no sign or unit reinterpretation. It is the input to the
                            # derived :t_cool and :l_cool (see getvar_particles.jl).
                            ("GFM_CoolingRate", :coolrate))

# Fields AREPO/GADGET write for EVERY particle type, not only gas. `Potential` used to sit in
# _GADGET_GAS_FIELDS, which had two consequences: it was discovered only when gas was requested,
# so `getparticles(info; families=[4])` had no :gpot column at all; and it was filled only for
# pt == 0, so a mixed load gave stars and dark matter an all-NaN :gpot. AREPO/TNG write
# `Potential` in every PartTypeN, so the data was there and silently discarded.
const _GADGET_ANY_FIELDS = (("Potential", :gpot),
                            # GFM_Metallicity is written for GAS *and* STARS. Keeping it in
                            # the gas-only table filled it for PartType0 alone, so stellar
                            # metallicity was missing even though the group catalogue
                            # exposes GroupStarMetallicity. Listing it in both tables is not
                            # an option — it produces a duplicate NamedTuple field — so it
                            # belongs here, exactly like Potential, which had the same bug.
                            ("GFM_Metallicity", :metallicity),
                            # GADGET-3, GIZMO and AGORA's AREPO: the metal mass fraction. GIZMO
                            # runs with species tracking store a (11, N) array whose first row is
                            # the total; that row is read.
                            ("Metallicity", :metallicity),
                            # SUBFIND writes per-PARTICLE quantities back into the snapshot
                            # (distinct from the group catalogue, which is per halo): the local
                            # velocity dispersion, the local total/DM density and the smoothing
                            # length used to estimate them. Present only when SUBFIND ran and
                            # wrote them back, so like every other field here they are optional.
                            #
                            # NO per-column comoving factor, and that is now VERIFIED rather than
                            # provisional. Read off a real TNG-style snapshot (FilB-Zoom4 032),
                            # the datasets' own attributes are:
                            #
                            #   dataset            a_scaling  h_scaling  to_cgs
                            #   SubfindVelDisp        0.0        0.0     1.0e5      (= Velocities')
                            #   SubfindDensity       -3.0        2.0     6.7699e-22 (= Density's)
                            #   SubfindDMDensity     -3.0        2.0     6.7699e-22 (= Density's)
                            #   SubfindHsml           1.0       -1.0     3.085678e21(= Coordinates')
                            #
                            # Mera folds a/h into the UNIT SYSTEM (unit_l = ul0·a/h,
                            # unit_d = ud0·h²/a³) rather than into the columns, so a raw column
                            # whose attributes match Density or Coordinates converts correctly
                            # with no extra work — checked numerically: identical raw values give
                            # identical g/cm³ as :rho and identical kpc as :x.
                            #
                            # The one that matters is SubfindVelDisp. Velocities carry
                            # a_scaling = 0.5 and Mera applies the √a explicitly a few hundred
                            # lines below; SubfindVelDisp carries a_scaling = 0, i.e. it is
                            # ALREADY a physical velocity. It must therefore stay out of that
                            # block — applying √a at a = 0.2276 would divide by 2.096 and turn a
                            # 387.9 km/s dispersion into 185.1. A test pins this by asserting the
                            # ratio to :vx is exactly √a.
                            ("SubfindVelDisp",   :subfind_veldisp),
                            ("SubfindDensity",   :subfind_density),
                            ("SubfindDMDensity", :subfind_dmdensity),
                            ("SubfindHsml",      :subfind_hsml))

# does this HDF5 file look like GADGET? (a Header group carrying NumPart_Total)
function _is_gadget_h5(fn::String)
    try
        return h5open(fn, "r") do f
            haskey(f, "Header") && haskey(attributes(f["Header"]), "NumPart_Total")
        end
    catch; return false; end
end

# a GADGET snapshot in either format: HDF5 (SnapFormat 3) or binary (SnapFormat 1 and 2)
_is_gadget_snapshot(fn::AbstractString) = _is_gadget_h5(String(fn)) || _is_gadget_binary(fn)

# A GADGET-format run: a snapshot file itself, or a folder holding one. In a folder the first
# .hdf5 that is not a group catalogue decides (a catalogue sorts before `snap_NNN.hdf5`), so a
# Chombo or FLASH run with many .hdf5 files costs one open. GADGET-4 and AREPO keep the chunks
# one level down in `snapdir_NNN/`, AGORA's GADGET-3 in `snapshot_NNN/`; without looking there,
# `getinfo(32, path)` on an AREPO zoom looked for `output_00032/info_00032.txt`. GADGET-2 binary
# snapshots have no extension (`snapshot_005`, `snapshot_005.0`): only files named like that are
# opened, and only their first eight bytes are read.
function _is_gadget_run(path::String)
    isfile(path) && return _is_gadget_snapshot(path)
    isdir(path) || return false
    fs = readdir(path)
    h5 = filter(f -> endswith(lowercase(f), ".hdf5") && !_is_groupcat_name(f), fs)
    isempty(h5) || return _is_gadget_h5(joinpath(path, first(h5)))
    for d in filter(f -> occursin(r"^snap(dir|shot)_\d+$", f) && isdir(joinpath(path, f)), fs)
        for c in filter(f -> endswith(lowercase(f), ".hdf5"), readdir(joinpath(path, d)))
            _is_gadget_h5(joinpath(path, d, c)) && return true
        end
        for c in filter(f -> occursin(r"_\d+(\.\d+)?$", f), readdir(joinpath(path, d)))
            _is_gadget_binary(joinpath(path, d, c)) && return true
        end
    end
    return any(f -> occursin(r"_\d+(\.\d+)?$", f) && isfile(joinpath(path, f)) &&
                    _is_gadget_binary(joinpath(path, f)), fs)
end

# The GADGET HDF5 layout is shared by several codes; name the actual producer from header/group
# markers so getinfo reports the real code (AREPO ≠ plain GADGET). AREPO (incl. IllustrisTNG) writes
# a compile-time-flags group; SWIFT sets a `Header/Code` attribute. Falls back to GADGET.
#
# BOTH SPELLINGS OCCUR IN THE WILD and must be accepted: the yt AREPO samples (TNGHalo cutout,
# ArepoBullet) carry `Config`, while the IllustrisTNG snapshot specification names the group
# `Configuration` ("Every HDF5 snapshot contains several groups: 'Header', 'Parameters',
# 'Configuration', and five 'PartTypeX' groups"). Matching only `Config` silently mislabels every
# full TNG snapshot as plain GADGET — it still loads, because the particle router dispatches on the
# whole family, but `info.simcode` and everything keyed off it would be wrong.
const _AREPO_CONFIG_GROUPS = ("Config", "Configuration")

# Codes that may name themselves in `Header/Code` AND are registered simcodes for this frontend.
# Anything else is labelled plain GADGET: the subcode is only a LABEL, and returning it verbatim
# produced an UNREGISTERED simcode, which fell through to the RAMSES reader and died with a
# BoundsError on a file that is plainly GADGET-HDF5.
const _GADGET_KNOWN_SUBCODES = ("GADGET", "AREPO", "SWIFT", "GIZMO")

# GADGET-format codes number their particles by PartType: 0 gas, 1 dark matter, 4 stars, 5 black
# holes. Types 2 and 3 depend on the run: the low-resolution dark matter of a cosmological zoom, or
# the disk and bulge stars of an isolated galaxy (GADGET-2's convention). quicklook and the census
# read this.
_gadget_family_codes(info) = !iscosmological(info) ? (stars=[2, 3, 4], dm=[1]) :
    (stars=[4], dm=_gadget_type5_is_dm(info) ? [1, 2, 3, 5] : [1, 2, 3])
_gadget_type_name(p, info) = iscosmological(info) && (p in (2, 3) || (p == 5 && _gadget_type5_is_dm(info))) ?
    "low-res DM ($p)" : _GADGET_FAMILY[p]

# In a cosmological run PartType5 is not always black holes: AGORA's GADGET-3 run keeps its
# outermost low-resolution dark matter there. Black holes carry their own fields (BH_Mass, …),
# so a PartType5 with none of them is dark matter. Decided once per snapshot, from the first
# chunk that holds the type. A binary snapshot in SnapFormat 2 names its blocks, and black holes
# have their own (BHMA, BHMD, …); SnapFormat 1 names nothing, and there type 5 is GADGET-2's
# boundary type.
const _GADGET_TYPE5_DM = Dict{Tuple{String,Int},Bool}()
function _gadget_type5_is_dm(info)
    # an info built in memory (no snapshot behind it) has no path to look at
    (iscosmological(info) && isdefined(info, :path) && isdefined(info, :output)) || return false
    output = round(Int, info.output)
    get!(_GADGET_TYPE5_DM, (info.path, output)) do
        try
            for fn in _gadget_files(output, info.path)
                r = _gadget_open(fn) do f
                    haskey(f, "PartType5") || return nothing
                    f isa _GBinFile && return !any(l -> startswith(l, "BH"), f.labels)
                    return !any(k -> startswith(k, "BH_"), keys(f["PartType5"]))
                end
                r === nothing || return r
            end
            return false
        catch
            return false
        end
    end
end
for code in _GADGET_KNOWN_SUBCODES                     # GADGET, AREPO, SWIFT, GIZMO
    _FAMILY_CODES[code] = _gadget_family_codes
end


function _gadget_subcode(f)
    h = attributes(f["Header"])
    if haskey(h, "Code")
        code = uppercase(strip(string(read(h["Code"]))))
        code in _GADGET_KNOWN_SUBCODES && return code
        return "GADGET"                       # unknown producer: still GADGET-HDF5, still readable
    end
    cfg = findfirst(g -> haskey(f, g), _AREPO_CONFIG_GROUPS)
    cfg === nothing && return "GADGET"
    # GADGET-4 writes a Config group too. It always sets NSOFTCLASSES, which AREPO does not
    # know, and it keeps the cosmology in Parameters rather than in the Header.
    haskey(attributes(f[_AREPO_CONFIG_GROUPS[cfg]]), "NSOFTCLASSES") && return "GADGET"
    !haskey(h, "Omega0") && haskey(f, "Parameters") && haskey(attributes(f["Parameters"]), "Omega0") &&
        return "GADGET"
    return "AREPO"                                                          # AREPO / IllustrisTNG
end

# chunk index of a multi-file snapshot piece (`snap_099.K.hdf5` → K), -1 for single files
function _gadget_chunknum(f::AbstractString)
    m = match(r"\.(\d+)\.hdf5$", lowercase(f))
    return m === nothing ? -1 : parse(Int, m.captures[1])
end

# ALL files of snapshot `output`, in chunk order. Large runs (IllustrisTNG, …) split one
# snapshot into `snap_NNN.0.hdf5 … snap_NNN.K.hdf5`, often inside a `snapdir_NNN/` directory;
# reading only chunk 0 silently drops most of the box. Supports: a direct file (a chunk path
# gathers its siblings), a `snapdir_NNN/` or `snapshot_NNN/` under `path`, chunked sets and
# single files in `path`. A group catalogue beside the snapshot is never taken for it.
function _gadget_files(output::Int, path::String)
    if isfile(path) && endswith(lowercase(path), ".hdf5")
        m = match(r"^(.*\.)\d+\.hdf5$"i, basename(path))
        m === nothing && return [path]                     # single-file snapshot
        pre = m.captures[1]                                 # chunk given: gather all siblings
        sibs = filter(f -> startswith(f, pre) && _gadget_chunknum(f) >= 0, readdir(dirname(path)))
        return [joinpath(dirname(path), f) for f in sort(sibs, by=_gadget_chunknum)]
    end
    if isfile(path) && _is_gadget_binary(path)            # a binary snapshot file, or one chunk of it
        m = match(r"^(.*_\d+)\.\d+$", basename(path))
        m === nothing && return [path]
        pre = m.captures[1] * "."
        sibs = filter(f -> startswith(f, pre) && _gadget_bin_chunknum(f) >= 0, readdir(dirname(path)))
        return [joinpath(dirname(path), f) for f in sort(sibs, by=_gadget_bin_chunknum)]
    end
    isdir(path) || error("GADGET: $path is neither a snapshot file nor a directory.")
    tag = lpad(output, 3, '0')
    for d in ("snapdir_$tag", "snapshot_$tag")                 # chunk directory (TNG, AGORA)
        isdir(joinpath(path, d)) && return _gadget_files(output, joinpath(path, d))
    end
    hdf5 = filter(f -> endswith(lowercase(f), ".hdf5") && !_is_groupcat_name(f), readdir(path))
    cands = filter(f -> occursin("_$tag.", f) || occursin("_$tag", f), hdf5)
    # GADGET-2 binary snapshots carry no extension: `snapshot_005`, or `snapshot_005.0 … .K`
    if isempty(cands)
        bins = _gadget_bin_files(output, path)
        isempty(bins) || return bins
    end
    isempty(cands) && (cands = hdf5)
    isempty(cands) && error("GADGET: no snapshot for output $output in $path " *
                            "(looked for HDF5 `*_$tag.hdf5` and binary `*_$tag` / `*_$tag.K`)")
    chunks = filter(f -> _gadget_chunknum(f) >= 0, cands)
    files = isempty(chunks) ? [sort(cands)[1]] : sort(chunks, by=_gadget_chunknum)
    return [joinpath(path, f) for f in files]
end

_gadget_file(output::Int, path::String) = first(_gadget_files(output, path))

# Where a snapshot keeps its unit attributes: the Header (GADGET-4, GIZMO, AREPO), else a `Units`
# group (GADGET-3 as run by AGORA), else `Parameters` (AREPO writes them there too), else the
# run's parameter file. A binary snapshot records no units at all, so for those the parameter
# file is the only source. Returns the attributes and the parameter file they came from, if any.
function _gadget_unit_source(f, h, path::String)
    haskey(h, "UnitLength_in_cm") && return h, nothing
    for g in ("Units", "Parameters")
        haskey(f, g) && haskey(attributes(f[g]), "UnitLength_in_cm") && return attributes(f[g]), nothing
    end
    p, pd = _gadget_unit_paramfile(path)
    p === nothing && return h, nothing
    d = Dict{String,Any}()
    for k in ("UnitLength_in_cm", "UnitMass_in_g", "UnitVelocity_in_cm_per_s")
        # a value may carry a comment after it: `3.085678e24   ;  Mpc / h`
        v = haskey(pd, k) ? tryparse(Float64, first(split(pd[k]))) : nothing
        v === nothing || (d[k] = v)
    end
    return _GBinAttrs(d), p
end

# The parameter file that sets the units: `parameters-usedvalues`, which GADGET and AREPO write
# into the output folder, else the one `param.txt` or `*.param` beside the snapshot that sets
# UnitLength_in_cm (GADGET-2 runs name their parameter file freely). With several, none is
# taken: guessing between two runs' files would be worse than the warning about defaults.
function _gadget_unit_paramfile(path::String)
    p, pd = _read_gadget_paramfile(path)
    pd !== nothing && haskey(pd, "UnitLength_in_cm") && return p, pd
    dir = isfile(path) ? dirname(path) : path
    isdir(dir) || return nothing, nothing
    found = Tuple{String,Dict{Any,Any}}[]
    for fn in filter(f -> f == "param.txt" || endswith(f, ".param"), readdir(dir))
        d = _parse_gadget_paramfile(joinpath(dir, fn))
        d !== nothing && haskey(d, "UnitLength_in_cm") && push!(found, (joinpath(dir, fn), d))
    end
    return length(found) == 1 ? only(found) : (nothing, nothing)
end

# a SUBFIND/FoF group catalogue (`fof_subhalo_tab_NNN.hdf5`, `groups_NNN.K.hdf5`), not a snapshot
_is_groupcat_name(f) = occursin("fof_subhalo_tab", f) || occursin("groups_", f)

# Output numbers of the snapshots in a folder: HDF5 `snap*_NNN.hdf5` (or its chunks
# `snap*_NNN.K.hdf5`), the chunk directories `snapdir_NNN/` and `snapshot_NNN/`, and GADGET-2
# binary `snap*_NNN` / `snap*_NNN.K`.
function _gadget_output_numbers(path::String)
    nums = Set{Int}()
    isdir(path) || return Int[]
    for f in readdir(path)
        fn = joinpath(path, f)
        m = isdir(fn) ? match(r"^snap(?:dir|shot)_(\d+)$", f) : nothing
        m === nothing && (m = match(r"^snap\w*_(\d+)(\.\d+)?\.hdf5$"i, f))
        # GADGET-2 binary: a name without extension; only its first bytes are read to confirm it
        bin = m === nothing ? match(r"^snap\w*_(\d+)(\.\d+)?$", f) : nothing
        (bin !== nothing && isfile(fn) && _is_gadget_binary(fn)) && (m = bin)
        m === nothing || push!(nums, parse(Int, m.captures[1]))
    end
    return sort!(collect(nums))
end

# binary snapshot files of `output` in `path`: one file `<base>_NNN`, or chunks `<base>_NNN.K`.
# The number may be padded to more than three digits, so match the parsed value, not the text.
function _gadget_bin_files(output::Int, path::String)
    single = String[]; chunks = String[]
    for f in readdir(path)
        m = match(r"_(\d+)(\.(\d+))?$", f)
        (m === nothing || parse(Int, m.captures[1]) != output) && continue
        fn = joinpath(path, f)
        (isfile(fn) && _is_gadget_binary(fn)) || continue
        m.captures[3] === nothing ? push!(single, fn) : push!(chunks, fn)
    end
    isempty(chunks) || return sort(chunks, by=_gadget_bin_chunknum)
    return isempty(single) ? String[] : [first(sort(single))]
end

_gadget_attr(h, k, default) = haskey(h, k) ? read(h[k]) : default

# 64-bit total particle counts: GADGET stores them as two 32-bit halves
# (NumPart_Total + NumPart_Total_HighWord·2³²); >2³² particles overflow the low word.
function _gadget_npart_total(h)
    lo = _gadget_pertype(h, "NumPart_Total", Int64)
    hi = _gadget_pertype(h, "NumPart_Total_HighWord", Int64)
    return lo .+ hi .* Int64(2)^32
end

# A per-type Header array, always six long. GADGET-2/3 and AREPO write six entries; GADGET-4
# writes NTYPES of them (two in a dark-matter-only run), and may leave out the high words.
function _gadget_pertype(h, key, ::Type{T}) where {T}
    v = T.(vec(_gadget_attr(h, key, T[])))
    return length(v) >= 6 ? v[1:6] : vcat(v, zeros(T, 6 - length(v)))
end

# Cosmology and unit scales from a GADGET/AREPO HDF5 `Header`. Factored out of the snapshot
# reader because the GROUP CATALOGUE files carry the same Header fields — which is exactly what
# lets `getgroups(path, snap)` work on a snapshot-free output. Returns the scale factor `a`.
# GADGET-4 keeps the cosmology (HubbleParam, Omega0, OmegaLambda, ComovingIntegrationOn) in the
# `Parameters` group instead; `params` are those attributes, read where the Header has none.
function _gadget_header_cosmology!(info::InfoType, h; units=h, params=nothing, unit_length::Real=1.0,
                                   unit_density::Real=1.0, unit_velocity::Real=1.0,
                                   verbose::Bool=true)
    cosmoval(k, d) = haskey(h, k) ? Float64(read(h[k])) :
                     (params !== nothing && haskey(params, k)) ? Float64(read(params[k])) : d
    boxlen = Float64(_gadget_attr(h, "BoxSize", 1.0))
    time   = Float64(_gadget_attr(h, "Time", 0.0))
    hub    = cosmoval("HubbleParam", 1.0)
    info.ndim = 3
    info.levelmin = 1; info.levelmax = 1               # particle code: no grid levels
    info.boxlen = boxlen == 0 ? 1.0 : boxlen
    info.time = time
    # GADGET/AREPO HDF5 headers carry no adiabatic index, so supply the monatomic ideal-gas
    # value these codes assume — the same default the PLUTO, Chombo and Athena++ readers use.
    info.gamma = 5/3
    # cosmological? — real cosmological runs carry ΩΛ > 0 and use Time as the scale factor a;
    # idealised/non-cosmological AREPO runs set Ω = 0 and use Time as a physical time (a = 1).
    # ΩΛ = 0 cosmology (Einstein–de-Sitter) is caught by Time ≡ 1/(1+z) self-consistency.
    om = cosmoval("Omega0", 0.0); ol = cosmoval("OmegaLambda", 0.0)
    cosmo = ol > 0.0
    if !cosmo && om > 0.0 && haskey(h, "Redshift") && time > 0.0
        zred = Float64(read(h["Redshift"]))
        cosmo = zred > 0.0 && isapprox(time, 1.0 / (1.0 + zred); rtol=1e-3)
    end
    # where the run says so itself (GADGET-4's Parameters), that decides
    params !== nothing && haskey(params, "ComovingIntegrationOn") &&
        (cosmo = read(params["ComovingIntegrationOn"]) != 0)
    a = cosmo ? (time == 0.0 ? 1.0 : time) : 1.0
    info.aexp = a
    info.H0 = hub * 100; info.omega_m = om; info.omega_l = ol
    info.omega_k = 0.0; info.omega_b = cosmoval("OmegaBaryon", 0.0)
    # base CGS units from the Header (UnitLength/Mass/Velocity_in_*; a kwarg ≠ 1.0 overrides),
    # then apply the comoving→physical factors so getvar returns *physical* quantities:
    #   length ∝ a/h,  density ∝ h²/a³,  mass = ρ·l³ ∝ 1/h.
    # The velocity √a factor is applied to the velocity columns at read instead — InternalEnergy
    # is also a velocity² but is stored a-free, so it must not inherit an a from unit_v here.
    hul = Float64(_gadget_attr(units, "UnitLength_in_cm", 0.0))
    huv = Float64(_gadget_attr(units, "UnitVelocity_in_cm_per_s", 0.0))
    hum = Float64(_gadget_attr(units, "UnitMass_in_g", 0.0))
    hfac = hub > 0 ? hub : 1.0
    # Many snapshots omit the unit attributes entirely. Falling back to the kwarg default of 1.0
    # made one code unit one centimetre, so a disk galaxy weighed 1e-27 solar masses and nothing
    # said why. GADGET's own documented defaults are used instead: 1 kpc/h, 1e10 Msol/h, 1 km/s,
    # which is what the code assumes when the parameter file does not override them.
    GADGET_UL, GADGET_UM, GADGET_UV = 3.085678e21, 1.989e43, 1.0e5
    defaulted = false
    ul0 = if unit_length != 1.0;      Float64(unit_length)
          elseif hul > 0;             hul
          else; defaulted = true;     GADGET_UL end
    uv0 = if unit_velocity != 1.0;    Float64(unit_velocity)
          elseif huv > 0;             huv
          else;                       GADGET_UV end
    ud0 = if unit_density != 1.0;     Float64(unit_density)
          elseif hum > 0 && hul > 0;  hum / hul^3
          else;                       GADGET_UM / GADGET_UL^3 end
    if defaulted && verbose
        println("[Mera]: neither this snapshot nor a parameter file beside it records " *
                "units; using GADGET's defaults (1 kpc/h, 1e10 Msol/h, 1 km/s). Override with " *
                "unit_length=, unit_density= or unit_velocity= if your run used others.")
    end
    info.unit_l = ul0 * a / hfac
    info.unit_v = uv0
    info.unit_d = ud0 * hfac^2 / a^3
    info.unit_m = info.unit_d * info.unit_l^3
    info.unit_t = info.unit_l / info.unit_v
    return a
end

"""
    getinfo_gadget(output::Int, path::String; unit_length=1.0, unit_density=1.0,
                   unit_velocity=1.0, verbose=true) -> InfoType

Read GADGET/AREPO HDF5 snapshot metadata (the `Header` group) for snapshot `output` in `path`
into a Mera `InfoType`. `path` may be a directory holding the `snap…_NNN.hdf5` file — or its
`snap…_NNN.K.hdf5` chunks, or a `snapdir_NNN/` chunk directory — or a snapshot file itself.
`simcode` is set from the file (`"GADGET"` or `"AREPO"`). Feed the result to
[`getparticles`](@ref) or [`getparticles_gadget`](@ref).

Everything is particle data: `particles = true`, and hydro/gravity/RT/clumps are all `false`
even for AREPO, whose gas cells arrive as `PartType0` rather than as an AMR grid. The advertised
`particles_variable_list` is built from the fields actually present in the file, so a snapshot
without magnetic fields simply does not offer `:bx`/`:by`/`:bz`. `:volume` and `:T` appear as
derived fields when `Density` and `InternalEnergy` are stored.

**Units.** Read from the header (`UnitLength_in_cm`, `UnitMass_in_g`,
`UnitVelocity_in_cm_per_s`), or from a `Units` or `Parameters` group when the header has none
(GADGET-3 as run by AGORA writes them to `Units`), or from the run's parameter file next to the
snapshot (`parameters-usedvalues`, else a single `param.txt` or `*.param` that sets the units; the
only source for a binary snapshot), and corrected for `h` and the scale factor `a`, so a standard
cosmological snapshot is dimensionally correct without any keyword. The `unit_length`,
`unit_density` and `unit_velocity` keywords (in **CGS**) override the header, for the runs that
do not record it:

```julia
info = getinfo_gadget(99, path)              # header units, h- and a-corrected
gas  = getparticles(info)
getvar(gas, :mass, :Msol)
```

A multi-chunk snapshot is read as a whole; if the header's `NumFilesPerSnapshot` disagrees with
the number of files found, Mera warns and reads what is present rather than failing.
"""
function getinfo_gadget(output::Int, path::String; unit_length::Real=1.0, unit_density::Real=1.0,
                        unit_velocity::Real=1.0, verbose::Bool=true)
    fns = _gadget_files(output, path)
    fn = first(fns)
    info = InfoType(); info.descriptor = _external_descriptor()
    _gadget_open(fn) do f
        h = attributes(f["Header"])
        npart  = _gadget_npart_total(h)
        nfsp   = Int(_gadget_attr(h, "NumFilesPerSnapshot", 1))
        nfsp > 1 && length(fns) != nfsp && @warn "GADGET: the header expects $nfsp snapshot " *
            "chunks but $(length(fns)) file(s) were found — reading what is present."
        info.output = output; info.path = abspath(path); info.simcode = _gadget_subcode(f)
        info.Narraysize = 0
        units, ufile = _gadget_unit_source(f, h, path)
        ufile !== nothing && verbose && println("[Mera]: units from the parameter file ", basename(ufile))
        a = _gadget_header_cosmology!(info, h; units=units, params=_gadget_params(f), verbose=verbose,
                                      unit_length=unit_length,
                                      unit_density=unit_density, unit_velocity=unit_velocity)
        time = info.time
        # particle census from the header, by PartType (what types 2 and 3 are depends on the run,
        # see _gadget_family_codes); 5 are black holes, or boundary dark matter
        fc = _gadget_family_codes(info)
        pinfo = _blankval(PartInfoType)
        pinfo.Npart = sum(npart); pinfo.Nsinks = 5 in fc.dm ? 0 : npart[6]
        pinfo.Ndm = sum(npart[t + 1] for t in fc.dm); pinfo.Nstars = sum(npart[t + 1] for t in fc.stars)
        info.part_info = pinfo
        info.hydro = false; info.gravity = false; info.particles = true
        info.rt = false; info.clumps = false; info.sinks = false
        info.variable_list = Symbol[]; info.nvarh = 0
        info.gravity_variable_list = Symbol[]
        info.particles_variable_list = [:vx, :vy, :vz, :mass, :id, :family]
        # advertise the gas-cell fields actually present in PartType0 (+ derived :volume, :T)
        if haskey(f, "PartType0")
            g0 = f["PartType0"]
            for (ds, sym) in _GADGET_GAS_FIELDS
                haskey(g0, ds) && push!(info.particles_variable_list, sym)
            end
            haskey(g0, "MagneticField")  && append!(info.particles_variable_list, [:bx, :by, :bz])
            haskey(g0, "Density")        && push!(info.particles_variable_list, :volume)
            haskey(g0, "InternalEnergy") && push!(info.particles_variable_list, :T)
        end
        if haskey(f, "PartType4")                       # stars: formation scale factor + derived
            g4 = f["PartType4"]
            for (ds, sym) in _GADGET_STAR_FIELDS
                _gadget_star_field(ds, info) || continue
                haskey(g4, ds) && push!(info.particles_variable_list, sym)
            end
            :aform in info.particles_variable_list && append!(info.particles_variable_list, [:age, :zform])
        end
        # fields written for every family: advertise if ANY PartTypeN carries them
        for (ds, sym) in _GADGET_ANY_FIELDS
            any(pt -> haskey(f, "PartType$pt") && haskey(f["PartType$pt"], ds), 0:5) &&
                push!(info.particles_variable_list, sym)
        end
        unique!(info.particles_variable_list)           # two names of one field list it once
        info.rt_variable_list = Symbol[]; info.clumps_variable_list = Symbol[]; info.sinks_variable_list = Symbol[]
        info.ncpu = 1
        info.mtime = Dates.unix2datetime(round(Int, mtime(fn))); info.ctime = info.mtime
        if verbose
            printtime("", verbose)
            println("Code: ", info.simcode, f isa _GBinFile ? "  (binary snapshot, SnapFormat 1/2)" : "")
            println("output: ", output, "  time: ", round(time, sigdigits=5),
                    haskey(h, "Redshift") ? "  redshift: " * string(round(Float64(read(h["Redshift"])), sigdigits=4)) : "")
            println("boxlen = ", info.boxlen)
            length(fns) > 1 && println("snapshot chunks: ", length(fns))
            present = [(p, npart[p+1]) for p in 0:5 if npart[p+1] > 0]
            # On AREPO (and IllustrisTNG) PartType0 is not a particle at all — it is a Voronoi
            # mesh-generating point carrying a cell volume. Calling it "gas particles" invites
            # people to look for `gethydro`; naming it "gas cells" says what the data model is.
            isarepo = info.simcode == "AREPO"
            label(p) = (p == 0 && isarepo) ? "gas cells (Voronoi)" : _gadget_type_name(p, info)
            println(isarepo ? "cells/particles: " : "particles: ",
                    join(["$(n) $(label(p))" for (p, n) in present], ", "),
                    "  (total ", sum(npart), ")")
            isarepo && println("gas is PartType0 → load with getparticles(info, families=[0]); " *
                               "there is no separate hydro block")
            # A group catalogue beside the snapshot is easy to miss, and it is what halo work
            # starts from — say whether it is there rather than leaving getgroups to error.
            try
                gfns = _groupcat_files(output, path)
                ng = h5open(first(gfns), "r") do gf
                    hh = attributes(gf["Header"])
                    haskey(hh, "Ngroups_Total") ? Int(read(hh["Ngroups_Total"])) : -1
                end
                println("group catalogue: ", length(gfns), " file(s)",
                        ng >= 0 ? ", $(ng) FoF groups" : "", "  → getgroups(info)")
            catch
                println("group catalogue: none found  (halo membership via halo= unavailable)")
            end
            # The ASCII logs record what happened BETWEEN snapshots (one row per timestep),
            # so they are easy to miss entirely — say they are there.
            try
                present = [String(nm) for (nm, fn, _) in _log_entries()
                           if _find_log(path, fn) !== nothing]
                _find_log(path, _GADGET_INFO_LOG[2]) === nothing || push!(present, "info")
                if !isempty(present)
                    shown = length(present) > 4 ? join(present[1:4], ", ") * ", …" : join(present, ", ")
                    println("run-time logs: ", length(present), " file(s) (", shown,
                            ")  → getlogs(info), loglist(info)")
                end
            catch
            end
            println("-------------------------------------------------------")
        end
    end
    _fill_undefined!(info); createconstants!(info); createscales!(info)
    # GADGET and AREPO gas is primordial hydrogen and helium (X = 0.76). Where a snapshot has no
    # ElectronAbundance, :T falls back to the composition the object carries, so set it to neutral
    # primordial gas, mu = 4/(1+3X) ≈ 1.22, instead of the RAMSES default mu = 1/X. The user can
    # still change it with setcomposition!.
    setcomposition!(info; X_frac=0.76, mu=4 / (1 + 3 * 0.76))
    # The run's parameter values, exposed through the same `namelist(info)` viewer RAMSES
    # uses. Two sources, in order of trust: the snapshot's own /Parameters group (travels
    # inside the file), then the parameters-usedvalues text file beside it. Both optional —
    # older builds write neither, and absence must not break getinfo. Runs AFTER
    # _fill_undefined!, which is what constructs info.fnames.
    let pars = _read_gadget_hdf5_parameters(fn)
        if pars !== nothing
            info.namelist_content = pars
            info.namelist = true
            info.fnames.namelist = fn
        else
            ppath, pd = _read_gadget_paramfile(path)
            if pd !== nothing
                info.namelist_content = pd
                info.namelist = true
                info.fnames.namelist = ppath
            end
        end
    end
    return info
end

# A stored field as one value per particle: a (k, N) array (GIZMO's metal species) gives its
# first row, the total.
function _gadget_column(d)
    v = read(d)
    return v isa AbstractMatrix ? v[1, :] : v
end

# the Parameters group's attributes, or nothing (a binary snapshot, or a file without it)
_gadget_params(f) = (!(f isa _GBinFile) && haskey(f, "Parameters")) ? attributes(f["Parameters"]) : nothing

# StellarFormationTime is a scale factor only in a cosmological run (see _GADGET_STAR_FIELDS)
_gadget_star_field(ds, info) = ds != "StellarFormationTime" || iscosmological(info)

# read selected columns of a (3,N) row (function barrier: HDF5 read is boxed `Any`)
_gadget_row(a::AbstractArray{<:Real,2}, r::Int, keep) = Float64.(@view a[r, keep])

# read selected entries of a 1-D dataset (function barrier, as above)
_gadget_col(a::AbstractVector{<:Real}, keep) = Float64.(@view a[keep])

# ── in-place chunk writers ───────────────────────────────────────────────────────────────────
# The loop below writes each chunk straight into its slice of the destination column. The earlier
# form built one temporary Float64 column per field per chunk and `append!`ed it, which allocated
# 2.75x the finished table. These take the typed source array as an argument, so the element loop
# is a function barrier over concrete types (HDF5 `read` returns Any) — the same discipline the
# Athena++ reader needed for its 15x speed-up.
@inline function _fill_row!(dest::Vector{Float64}, off::Int, src::AbstractArray{<:Real,2}, r::Int, keep)
    @inbounds for (i, k) in enumerate(keep); dest[off + i] = Float64(src[r, k]); end
end
@inline function _fill_col!(dest::Vector{Float64}, off::Int, src::AbstractVector{<:Real}, keep)
    @inbounds for (i, k) in enumerate(keep); dest[off + i] = Float64(src[k]); end
end
@inline function _fill_const!(dest::Vector{T}, off::Int, v, n::Int) where {T}
    val = convert(T, v)
    @inbounds for i in 1:n; dest[off + i] = val; end
end
@inline function _fill_ids!(dest::Vector{Int64}, off::Int, src::AbstractVector{<:Integer}, keep)
    @inbounds for (i, k) in enumerate(keep); dest[off + i] = Int64(src[k]); end
end

# indices of particles whose position lies in the (box-normalised) `ranges`
function _gadget_keep(coords::AbstractArray{<:Real,2}, bl::Float64, ranges)
    idx = Int[]
    @inbounds for j in 1:size(coords, 2)
        ((ranges[1] <= coords[1,j]/bl <= ranges[2]) && (ranges[3] <= coords[2,j]/bl <= ranges[4]) &&
         (ranges[5] <= coords[3,j]/bl <= ranges[6])) && push!(idx, j)
    end
    return idx
end

"""
    getparticles_gadget(info::InfoType; families=:all, vars=:all, xrange, yrange, zrange,
                        center, range_unit, verbose=true, show_progress=true) -> PartDataType

Read the particles of a GADGET HDF5 snapshot described by `info` (from [`getinfo_gadget`](@ref))
into a `PartDataType` with columns `(:x,:y,:z, :vx,:vy,:vz, :mass, :id, :family)`. `:family` is the
GADGET particle type (0 gas, 1 halo/DM, 2 disk, 3 bulge, 4 stars, 5 boundary/BH). Restrict to a
subset with `families` (e.g. `families=[4]` for stars, `[1,4]` for DM+stars).

`xrange`/`yrange`/`zrange` (+ `center`, `range_unit`) select a spatial window at load time —
particles outside it are dropped **per type as they are read**, so a sub-region of a large snapshot
never accumulates in memory (the RAMSES/grid [`getparticles`](@ref) convention).

`vars` limits which **stored gas columns** are read — the usual dominant memory cost on a large
snapshot. The nine base columns above always load; `vars` selects among `:rho, :u, :ne,
:metallicity, :sfr, :nh, :mach, :gpot, :bx, :by, :bz` and `:volume` (derived from `:rho`, which it
pulls in automatically). On a 16-chunk CAMELS snapshot: 21 columns 120 MB, `vars=[:rho]` 61 MB,
`vars=Symbol[]` 51 MB. Derived quantities need their inputs — `getvar(:T)`, `:p` and `:cs` come
from `:u` — and say so clearly if it was not loaded. An unknown symbol is rejected immediately.

Multi-file snapshots (`snap_NNN.0.hdf5 … snap_NNN.K.hdf5`, optionally inside `snapdir_NNN/` —
the IllustrisTNG layout) are read chunk by chunk with the window applied per chunk. A particle
type may be **absent from chunk 0**, so field discovery scans forward for a chunk that carries it;
counts above 2³² are combined from `NumPart_Total` and `NumPart_Total_HighWord`. Without a spatial
window the columns are sized from the header once, rather than grown per chunk.
"""
function getparticles_gadget(info::InfoType; families=:all, vars=:all, halo=nothing,
                             xrange=[missing, missing], yrange=[missing, missing], zrange=[missing, missing],
                             center=[0., 0., 0.], range_unit::Symbol=:standard, verbose::Bool=true,
                             show_progress::Bool=true)
    fns = _gadget_files(round(Int, info.output), info.path)
    # `halo=i` selects one FoF group by MEMBERSHIP rather than geometry — the idiom the TNG
    # workflow uses (illustris_python has no spatial selection at all). Membership comes from the
    # group catalogue's GroupLenType plus the running-sum offsets; see groupcat_gadget.jl.
    halo_range = nothing
    if halo !== nothing
        gc = getgroups_gadget(info; fields=["GroupLenType"], verbose=false)
        gid = Int(halo) + 1                                    # 0-based in the catalogue
        (1 <= gid <= gc.n) || throw(ArgumentError(
            "getparticles: halo=$(halo) is out of range — the catalogue has $(gc.n) FoF groups (0…$(gc.n-1))."))
        L = gc.GroupLenType
        halo_range = (_group_offsets(L)[gid, :], L[gid, :])     # (offset, length) per type
        verbose && println("[Mera]: FoF group $(halo): lenType = ", Int.(L[gid, :]))
    end
    want = families === :all ? collect(0:5) : collect(families)
    # `vars` restricts which STORED gas-cell columns are read. The base columns
    # (:x,:y,:z,:vx,:vy,:vz,:mass,:id,:family) always load — they define the object. Reading every
    # gas field of a large snapshot is the dominant memory cost: 17.8 M CAMELS cells × 21 columns
    # is 2.8 GB, versus 0.5 GB for positions and mass alone. Derived quantities need their inputs:
    # :volume needs :rho, and getvar(:T)/(:p)/(:cs) need :u (plus :ne for the μ correction).
    keepvar = if vars === :all
        nothing
    else
        req = Set{Symbol}(vars)
        known = Set{Symbol}((sym for (_, sym) in _GADGET_GAS_FIELDS))
        union!(known, (sym for (_, sym) in _GADGET_STAR_FIELDS))
        union!(known, (sym for (_, sym) in _GADGET_ANY_FIELDS))
        union!(known, (:bx, :by, :bz, :volume))
        bad = setdiff(req, known)
        isempty(bad) || throw(ArgumentError(
            "getparticles_gadget: unknown vars $(sort(collect(bad))). Selectable gas columns are " *
            "$(sort(collect(known))); the base columns (:x,:y,:z,:vx,:vy,:vz,:mass,:id,:family) " *
            "always load. Derived quantities need their inputs — :T/:p/:cs need :u (and :ne for μ)."))
        :volume in req && push!(req, :rho)   # :volume is derived as mass/ρ, so :rho must be read
        req
    end
    _wanted(sym) = keepvar === nothing || sym in keepvar
    ranges, fullbox = _external_ranges(info, xrange, yrange, zrange, center, range_unit)
    bl = info.boxlen
    x = Float64[]; y = Float64[]; z = Float64[]; vx = Float64[]; vy = Float64[]; vz = Float64[]
    mass = Float64[]; id = Int64[]; fam = Int32[]
    gas = Dict{Symbol,Vector{Float64}}()    # gas-cell columns; NaN for non-gas families, kept aligned
    # which gas-cell fields to expose: gas is requested AND the dataset exists in the snapshot.
    # A chunk with no gas simply lacks PartType0, so scan chunks until one carries it.
    gascols = Tuple{String,Symbol}[]
    has_bfield = false
    if 0 in want
        for fn in fns
            found = _gadget_open(fn) do f
                haskey(f, "PartType0") || return false
                for (ds, sym) in _GADGET_GAS_FIELDS
                    haskey(f["PartType0"], ds) && _wanted(sym) &&
                        (push!(gascols, (ds, sym)); gas[sym] = Float64[])
                end
                # MagneticField (AREPO/TNG MHD) is a (3,N) vector → :bx,:by,:bz columns
                if haskey(f["PartType0"], "MagneticField") && any(_wanted, (:bx, :by, :bz))
                    has_bfield = true
                    gas[:bx] = Float64[]; gas[:by] = Float64[]; gas[:bz] = Float64[]
                end
                return true
            end
            found && break
        end
    end
    # Growing the columns with `append!` reallocates repeatedly: a full 17.8 M-cell load allocated
    # 7.8 GB to build a 1.7 GB table (4.6x). Without a spatial window the final length is known
    # exactly — the header's NumPart_Total summed over the requested families — so hint it once and
    # the doubling disappears. With a window that count is only an UPPER bound, and hinting it would
    # eagerly reserve the whole snapshot for what may be a tiny selection, so we deliberately don't.
    if fullbox
        ntot = _gadget_open(first(fns)) do f
            np = _gadget_npart_total(attributes(f["Header"]))
            sum(Int64[np[pt + 1] for pt in want if 0 <= pt <= 5]; init = Int64(0))
        end
        if ntot > 0
            for v in (x, y, z, vx, vy, vz, mass, id, fam); sizehint!(v, ntot); end
            for v in values(gas); sizehint!(v, ntot); end
        end
    end
    # star-cell fields (PartType4). Same forward-scan as the gas block: a chunk may not carry stars.
    starcols = Tuple{String,Symbol}[]
    if 4 in want
        for fn in fns
            found = _gadget_open(fn) do f
                haskey(f, "PartType4") || return false
                for (ds, sym) in _GADGET_STAR_FIELDS
                    (_gadget_star_field(ds, info) && !haskey(gas, sym)) || continue
                    haskey(f["PartType4"], ds) && _wanted(sym) &&
                        (push!(starcols, (ds, sym)); gas[sym] = Float64[])
                end
                return true
            end
            found && break
        end
    end
    # all-family fields (e.g. Potential). Not gated on which families were asked for: the column
    # is created if ANY requested family carries the dataset, and filled per-family below.
    anycols = Tuple{String,Symbol}[]
    for fn in fns
        found = _gadget_open(fn) do f
            hit = false
            for (ds, sym) in _GADGET_ANY_FIELDS
                haskey(gas, sym) && continue                      # a second name of one field
                any(pt -> pt in want && haskey(f, "PartType$pt") && haskey(f["PartType$pt"], ds), 0:5) || continue
                _wanted(sym) || continue
                push!(anycols, (ds, sym)); gas[sym] = Float64[]; hit = true
            end
            return hit
        end
        found && break
    end
    # A requested column the snapshot does not store used to be left out in silence, and the
    # error that came later, from getvar, told the caller to request what they had requested.
    if keepvar !== nothing
        derived = has_bfield ? (:volume, :bx, :by, :bz) : (:volume,)
        absent = sort!([v for v in vars if !(v in derived) && !haskey(gas, v)])
        isempty(absent) || @warn "getparticles: " * join(":" .* string.(absent), ", ") *
            " requested, but snapshot $(info.output) does not store it for families $(want). " *
            "Not loaded."
    end
    # chunk-by-chunk streaming: each file is read and windowed independently, so a spatial
    # sub-selection of a large multi-file snapshot never holds more than one chunk in memory
    seen = zeros(Int64, 6)                 # particles of each type passed so far (global ordering)
    # One chunk is the natural unit of progress here: a TNG/GADGET-4 snapshot is split into
    # snapdir_NNN/snap_NNN.K.hdf5 pieces, and a large one takes long enough per chunk that a
    # silent minute of reading is indistinguishable from a hang. Same bar style as the RAMSES
    # reader. Suppressed when there is only one chunk — a bar that jumps 0→100 % says nothing.
    pbar = (show_progress && length(fns) > 1) ?
           Progress(length(fns); desc="Reading chunks: ", dt=0.2, showspeed=true, barlen=50) :
           nothing
    for fn in fns
    _gadget_open(fn) do f
        masstable = _gadget_pertype(attributes(f["Header"]), "MassTable", Float64)
        nthis = _gadget_pertype(attributes(f["Header"]), "NumPart_ThisFile", Int64)
        for pt in want
            grp = "PartType$pt"
            (haskey(f, grp) && haskey(f[grp], "Coordinates")) || continue
            coords = read(f[grp]["Coordinates"]); vels = read(f[grp]["Velocities"])   # (3, N)
            keep = fullbox ? (1:size(coords, 2)) : _gadget_keep(coords, bl, ranges)    # spatial window
            if halo_range !== nothing
                # this chunk holds global indices seen[pt+1] .. seen[pt+1]+nlocal-1 of this type
                o = halo_range[1][pt+1]; l = halo_range[2][pt+1]
                lo_g = o; hi_g = o + l - 1                       # global, 0-based, inclusive
                base = seen[pt+1]; nlocal = size(coords, 2)
                i0 = max(lo_g - base, 0) + 1                     # local, 1-based
                i1 = min(hi_g - base, nlocal - 1) + 1
                keep = i0 <= i1 ? intersect(keep, i0:i1) : Int[]
            end
            isempty(keep) && continue
            nkeep = length(keep)
            # (the global counter is advanced after the loop over types, from NumPart_ThisFile,
            #  so chunks that contribute nothing still move the window along)
            # grow every column once, then write this chunk straight into [off+1 : off+nkeep].
            # With `fullbox` the capacity is already exact (sizehint! above), so no reallocation.
            off = length(x); newlen = off + nkeep
            for c in (x, y, z, vx, vy, vz, mass); resize!(c, newlen); end
            resize!(id, newlen); resize!(fam, newlen)
            for c in values(gas); resize!(c, newlen); end

            _fill_row!(x, off, coords, 1, keep); _fill_row!(y, off, coords, 2, keep); _fill_row!(z, off, coords, 3, keep)
            _fill_row!(vx, off, vels, 1, keep);  _fill_row!(vy, off, vels, 2, keep);  _fill_row!(vz, off, vels, 3, keep)
            if haskey(f[grp], "Masses")
                _fill_col!(mass, off, read(f[grp]["Masses"]), keep)
            else
                _fill_const!(mass, off, masstable[pt+1], nkeep)          # per-type mass from the header
            end
            _fill_ids!(id, off, read(f[grp]["ParticleIDs"]), keep)
            _fill_const!(fam, off, Int32(pt), nkeep)
            # star fields: real values on PartType4 rows, NaN elsewhere (columns stay aligned)
            for (ds, sym) in starcols
                if pt == 4 && haskey(f[grp], ds)
                    _fill_col!(gas[sym], off, _gadget_column(f[grp][ds]), keep)
                else
                    _fill_const!(gas[sym], off, NaN, nkeep)
                end
            end
            # gas-cell fields: real values for gas, NaN for every other family (columns stay aligned)
            for (ds, sym) in gascols
                if pt == 0 && haskey(f[grp], ds)
                    _fill_col!(gas[sym], off, read(f[grp][ds]), keep)
                else
                    _fill_const!(gas[sym], off, NaN, nkeep)
                end
            end
            # all-family fields: real values wherever THIS family carries the dataset. No pt test —
            # that is the whole point, and its absence is what made :gpot all-NaN off the gas.
            for (ds, sym) in anycols
                if haskey(f[grp], ds)
                    _fill_col!(gas[sym], off, _gadget_column(f[grp][ds]), keep)
                else
                    _fill_const!(gas[sym], off, NaN, nkeep)
                end
            end
            if has_bfield
                if pt == 0 && haskey(f[grp], "MagneticField")
                    B = read(f[grp]["MagneticField"])   # (3, N)
                    _fill_row!(gas[:bx], off, B, 1, keep); _fill_row!(gas[:by], off, B, 2, keep); _fill_row!(gas[:bz], off, B, 3, keep)
                else
                    for s in (:bx, :by, :bz); _fill_const!(gas[s], off, NaN, nkeep); end
                end
            end
        end
        seen .+= nthis                      # every chunk advances the global per-type position
    end
    pbar === nothing || ProgressMeter.next!(pbar)
    end
    pbar === nothing || ProgressMeter.finish!(pbar)
    # GADGET cosmological velocity convention: the stored value is v_peculiar/√a, so multiply by
    # √a to recover the physical peculiar velocity (no-op for non-cosmological runs, a = 1).
    if info.aexp != 1.0
        sqa = sqrt(info.aexp); vx .*= sqa; vy .*= sqa; vz .*= sqa
    end
    # comoving→physical scalings not folded into the base units:
    #   MagneticField  B_phys = B_code·√(UnitPressure)·h·a⁻²; we store B_code/√(4π·a) so that
    #     getvar(:bx,:Gauss) = column·scale.Gauss (= √(4π·UnitPressure)·h·a⁻¹·⁵) returns B_phys.
    #   Potential (:gpot)  peculiar potential carries an a⁻¹ comoving→physical factor.
    let a = info.aexp
        if haskey(gas, :bx)
            f4 = 1.0 / sqrt(4π * a)
            gas[:bx] .*= f4; gas[:by] .*= f4; gas[:bz] .*= f4
        end
        haskey(gas, :gpot) && a != 1.0 && (gas[:gpot] .*= 1.0 / a)
    end
    # per-cell volume V = m/ρ (NaN where ρ is absent or zero: non-gas rows, empty cells)
    if haskey(gas, :rho)
        rho = gas[:rho]; vol = similar(rho)
        @inbounds @simd for k in eachindex(rho)
            vol[k] = rho[k] > 0 ? mass[k] / rho[k] : NaN
        end
        gas[:volume] = vol
    end
    # deterministic column order: base columns, then gas fields in catalogue order, then :volume
    gasnames = Symbol[]
    for (_, sym) in _GADGET_GAS_FIELDS; haskey(gas, sym) && push!(gasnames, sym); end
    for (_, sym) in _GADGET_STAR_FIELDS; haskey(gas, sym) && !(sym in gasnames) && push!(gasnames, sym); end
    for (_, sym) in _GADGET_ANY_FIELDS; haskey(gas, sym) && !(sym in gasnames) && push!(gasnames, sym); end
    for s in (:bx, :by, :bz); haskey(gas, s) && push!(gasnames, s); end
    haskey(gas, :volume) && push!(gasnames, :volume)
    cols  = Any[x, y, z, vx, vy, vz, mass, id, fam]; append!(cols, (gas[s] for s in gasnames))
    names = (:x, :y, :z, :vx, :vy, :vz, :mass, :id, :family, gasnames...)
    data = table(cols...; names=names, presorted=false, copy=false)
    p = PartDataType()
    p.data = data; p.info = info; p.lmin = info.levelmin; p.lmax = info.levelmax; p.boxlen = info.boxlen
    p.ranges = ranges
    p.selected_partvars = collect(names)
    p.used_descriptors = Dict{Any,Any}(); p.scale = info.scale
    # Name the rows for what they are. PartType0 in the AREPO family is a VORONOI CELL — it has a
    # finite volume and the tessellation tiles space (ΣV == boxlen³) — so calling it a "particle"
    # misdescribes the very property everything here relies on (:volume, :sph, :voronoi, cell
    # splitting). The container is a PartDataType because a Voronoi mesh cannot be mapped onto the
    # power-of-two octree HydroDataType, not because the gas is point-like.
    if verbose
        fams = sort(unique(fam))
        kind = if :volume in names && fams == Int32[0]
            "gas cells"                                   # gas only, and they carry a volume
        elseif :volume in names && 0 in fams
            "rows (gas cells + particles)"                # mixed load
        else
            "particles"                                   # DM / stars / BHs: genuinely point-like
        end
        println("[Mera]: ", info.simcode, " ", kind, " = ", length(x), ", families ",
                join(fams, ","), "  (", join(names, ","), ")")
    end
    return p
end
