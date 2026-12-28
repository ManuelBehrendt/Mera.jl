# Enhanced I/O utilities for RAMSES file operations
# Added: 2025-07-30T21:05:53.034

# Global buffer size optimization (can be tuned based on system)
const MERA_OPTIMAL_BUFFER_SIZE = get(ENV, "MERA_OPTIMAL_BUFFER_SIZE", "65536") |> x -> parse(Int, x)
const MERA_USE_LARGE_BUFFERS = get(ENV, "MERA_LARGE_BUFFERS", "true") == "true"

# File metadata cache for repeated getinfo calls
const MERA_INFO_CACHE = Dict{String, Any}()
const MERA_CACHE_ENABLED = get(ENV, "MERA_CACHE_ENABLED", "true") == "true"


"""
    _subset_table(t, keep::AbstractVector{Bool})

Select the rows of `t` where `keep` is true, working on whole columns.

`filter(p -> …, t)` walks the table row by row, and StructArrays materialises a full `NamedTuple`
for every row it visits: on a 12-column AREPO gas table that is ~80 allocations *per particle*,
which dominated the axis-aligned particle projection (~90 alloc/particle, 4.2 GiB for 800k cells).
Selecting each column by index instead is the same result for a constant number of allocations.

The row order, column types and table type are identical to `filter`'s, so this is a drop-in
replacement wherever the predicate can be written as a columnwise boolean.
"""
@inline function _subset_table(t, keep::AbstractVector{Bool})
    idx = findall(keep)
    return IndexedTables.table(map(col -> col[idx], IndexedTables.columns(t)); copy=false)
end

"""
    _subset_table_keyed(t, keep::AbstractVector{Bool})

As [`_subset_table`](@ref), but carrying the **primary key** over, and **lazily**: the columns
are `view`s into `t`, not copies.

`t[findall(keep)]` preserves the pkey, so the `getvar` masking paths, which used it, must too,
or a masked call would hand back a differently-keyed table than an unmasked one. `findall`
returns ascending indices and the table was already sorted by its key, so the subset is still
sorted and this costs no re-sort.

Why views: a mask selects rows, but copying materialises EVERY column, while a `getvar` call
reads two or three of them. That copy is essentially the whole cost of a masked `getvar`,
measured at 83–120 % of it, and it grows with table width, which the caller cannot control.
Views make the subset O(kept rows) in the columns actually read. Element access through a
`SubArray` is slower than through a dense `Vector`, so the downstream arithmetic does pay a
little, but the saving dominates: 1.5–4.5x faster end to end on 2M rows, and 206 MB → 8 MB at
20 columns / 50 % kept.

!!! warning "The result ALIASES `t`: read-only, transient use only"
    Mutating a column of the result writes through to `t`, and holding the result keeps the whole
    parent table alive. Both are fine for the four `getvar` mask sites this serves: they read,
    never write, and drop the subset when the call returns. The unmasked branch right next
    to them already hands the REAL `dataobject.data` to the same code, so this makes the two
    branches behave alike rather than adding a new hazard.

    For a subset the caller keeps (`subregion`, `shellregion`, the readers) use the copying
    [`_subset_table`](@ref) instead, or a 1000-row region would pin a 25M-row table in memory.

!!! danger "`idx` MUST stay ascending: this is a safety invariant, not an optimisation"
    If the rows handed to `IndexedTables.table(...; pkey=pk)` are not already in key order it
    sorts them IN PLACE, and with view columns that sort writes straight through into `t`. Fed
    a deliberately rotated index vector, this corrupted 258 of 500 rows of the caller's data.

    Two things keep that from happening, and both must hold: `keep` is a `Bool` mask, so
    `findall` returns ascending indices; and `t` was already sorted by its key, so an ascending
    subset of it is still sorted. Do NOT change this to take an index vector directly, and do
    not reorder `idx`: with the copying [`_subset_table`](@ref) that would merely have been
    wrong, here it silently damages the source table.
"""
@inline function _subset_table_keyed(t, keep::AbstractVector{Bool})
    idx  = findall(keep)
    cols = map(col -> view(col, idx), IndexedTables.columns(t))
    pk   = collect(IndexedTables.pkeynames(t))
    return isempty(pk) ? IndexedTables.table(cols; copy=false) :
                         IndexedTables.table(cols; pkey=pk, copy=false)
end

"""
    _minimum_image(d, L)

Nearest separation `d` under periodic boundaries of period `L`, i.e. wrapped into
`[-L/2, +L/2]`.

RAMSES boxes are periodic, so the true distance between two points is the shortest of the
direct separation and the ones going around the box. For a point near a face the direct
separation is the LONG way round: with `L = 0.5`, a cell at `d = 0.45` is really `0.05` away.
Getting this wrong is silent, because every distance stays finite and plausible, and it changes
answers qualitatively: measuring a Sedov blast at the box origin with direct distances gives a
fitted expansion exponent of 1.41 instead of the correct 0.4.

Branchless, and exact for any `d` (not just `|d| < L`).
"""
@inline function _minimum_image(d::Real, L::Real)
    return d - L * round(d / L)
end

"""
    _mask_rows(t, pred) -> Vector{Bool}

Evaluate a row predicate over a table WITHOUT materialising a `NamedTuple` per row.

`pred(c, i)` receives the table's column NamedTuple `c` and a row index, so it reads
`c.cx[i]` where the row-wise form read `p.cx`. The arithmetic is written out identically
(this is a loop over columns, not a broadcast rewrite), so results are bit-for-bit what
`filter(p -> …, t)` produced, while skipping the per-row NamedTuple that made the row-wise
form cost ~80 allocations per row on a wide table (see [`_subset_table`](@ref)).

Pair with `_subset_table` to replace a `filter`:

    sub = _subset_table(t, _mask_rows(t, (c,i) -> c.level[i] > 5))
"""
@inline function _mask_rows(t, pred::F) where {F}
    c = IndexedTables.columns(t)
    n = length(first(c))
    keep = Vector{Bool}(undef, n)
    @inbounds for i in 1:n
        keep[i] = pred(c, i)
    end
    return keep
end



"""
    createconstants!(info::InfoType) -> InfoType

Fill `info.constants` with Mera's CGS constant table and return `info`. The in-place companion of
[`createconstants`](@ref); `getinfo` calls it for you, so you need this only when building an
`InfoType` by hand.
"""
function createconstants!(dataobject::InfoType)
    dataobject.constants = createconstants()
    return dataobject
end

"""
    createconstants() -> PhysicalUnitsType

Return Mera's table of physical constants in **CGS** units: `G`, `c`, `kB`, `mH`, `Msol`, `pc`,
`yr` and the rest. This is what `info.constants` holds, and what every derived quantity is built
from.

Use it to get the constants without an `InfoType` in hand; [`createconstants!`](@ref) fills the
field on an existing `info` instead.

```julia
c = createconstants()
c.G       # 6.6743e-8  cm³ g⁻¹ s⁻²
c.Msol    # 1.9891e33  g
```

Mixing these CGS constants with code-unit quantities is the classic source of silently wrong
answers: convert first, e.g. `getvar(gas, :rho, :g_cm3)`.

See also [`createconstants!`](@ref), [`createscales`](@ref), [`getunit`](@ref).
"""
function createconstants()

    #---------------------------------------------------
    # define constants in cgs units
    #---------------------------------------------------
    # Sources:
    # http://www.astro.wisc.edu/~dolan/constants.html
    # IAU
    # RAMSES
    constants = PhysicalUnitsType002() #zeros(Float64, 17)...)
    constants.Au = 149597870700e2      # [cm] Astronomical unit -> IAU 2012: 149_597_870_700 m
    constants.pc = 3.08567758128e18    # [cm] Parsec -> from IAU
    constants.kpc = constants.pc * 1e3
    constants.Mpc = constants.pc * 1e6
    constants.mpc = constants.pc * 1e-3

    constants.ly = 9.4607304725808e17  # [cm] Light year -> from IAU
    constants.Msol = 1.9891e33         # [g] Solar mass -> from IAU
    constants.Msun = constants.Msol
    constants.Rsol = 6.96e10           # [cm] Solar radius
    constants.Rsun = constants.Rsol
    constants.Lsol = 3.828e33          # [erg/s] Solar luminosity
    constants.Lsun = constants.Lsol    # Alternative notation
    constants.Mearth = 5.9722e27       # [g]  Earth mass -> from IAU
    constants.Mjupiter = 1.89813e30    # [g]  Jupiter -> from IAU

    constants.me = 9.1093837015e-28    # [g] electron mass, CODATA 2018
    constants.mp = 1.67262192369e-24   # [g] proton mass, CODATA 2018
    constants.mn = 1.67492749804e-24   # [g] neutron mass, CODATA 2018
    constants.mH = 1.66e-24            # [g]   H-Atom mass -> from RAMSES
    constants.amu = 1.66053906660e-24  # [g] atomic mass unit, CODATA 2018
    constants.m_u = constants.amu      # Alternative notation
    constants.NA = 6.02214076e23       # Avogadro's number, CODATA 2018
    constants.c = 2.99792458e10        # [cm/s] speed of light in vacuum, exact
    constants.h = 6.62607015e-27       # [erg·s] Planck constant, CODATA 2018 exact
    constants.hbar = constants.h / (2 * pi) # [erg·s] Reduced Planck constant
    constants.G  = 6.67430e-8          # [cm³/(g·s²)] Gravitational constant, CODATA 2018
    constants.kB = 1.380649e-16        # [erg/K] Boltzmann constant, CODATA 2018 exact
    constants.k_B = constants.kB       # Alternative notation
    
    # Additional astrophysical constants
    constants.sigma_SB = 5.670374419e-5   # [erg/(cm²·s·K⁴)] Stefan-Boltzmann constant, CODATA 2018
    constants.sigma_T = 6.6524587321e-25  # [cm²] Thomson scattering cross-section, CODATA 2018
    constants.alpha_fs = 7.2973525693e-3  # Fine structure constant (dimensionless), CODATA 2018
    constants.R_gas = 8.314462618e7       # [erg/(mol·K)] Universal gas constant, CODATA 2018
    constants.eV = 1.602176634e-12        # [erg] Electron volt, CODATA 2018 exact
    constants.keV = constants.eV * 1e3 # [erg] Kilo electron volt
    constants.MeV = constants.eV * 1e6 # [erg] Mega electron volt
    constants.GeV = constants.eV * 1e9 # [erg] Giga electron volt

    constants.yr  = 3.15576e7           # [s]  Year -> from IAU
    constants.Myr = constants.yr *1e6
    constants.Gyr = constants.yr *1e9
    
    # Additional time units
    constants.day = 86400.0            # [s] Day
    constants.hr = 3600.0              # [s] Hour
    constants.min = 60.0               # [s] Minute

    return constants
end




"""
    createscales!(info::InfoType) -> InfoType

Write the factors from code units to physical units into `info.scale`, computed from the units of
the run in `info`, and return `info`.

See also [`createscales`](@ref).
"""
function createscales!(dataobject::InfoType)
    dataobject.scale = createscales(dataobject)
    return dataobject
end

# create scales-field from existing InfoType
"""
    createscales(info::InfoType) -> ScalesType
    createscales(unit_l, unit_d, unit_t, unit_m, constants) -> ScalesType

Build the unit-conversion table, the object behind `info.scale`. Every entry is the factor that
takes a code-unit quantity into that unit, so `getvar(gas, :rho) .* info.scale.g_cm3` and
`getvar(gas, :rho, :g_cm3)` agree.

The four-number form builds scales without an `InfoType`, which is how the unit tests check the
conversions against CODATA without reading a snapshot.

Note a scale of exactly `1.0` cannot detect an inverted conversion (`x*1 == x/1`): a fixture whose
`scale.kpc` is 1 will not catch a reciprocal bug.

See also [`createscales!`](@ref), [`createconstants`](@ref), [`getunit`](@ref).

`X_frac` (0.76) is the hydrogen mass fraction behind `:nH`, and `mu` (1/`X_frac`) the mean molecular
weight behind temperatures in `:K`; see [`setcomposition!`](@ref) to change them on an `InfoType`.
"""
function createscales(dataobject::InfoType; X_frac::Real=0.76, mu::Real=1/X_frac)
    unit_l = dataobject.unit_l
    unit_d = dataobject.unit_d
    unit_t = dataobject.unit_t
    unit_m = dataobject.unit_m
    constants = dataobject.constants
    return createscales(unit_l, unit_d, unit_t, unit_m, constants; X_frac=X_frac, mu=mu)
end

"""
    setcomposition!(info; X_frac=0.76, mu=1/X_frac) -> InfoType

State the gas composition of a run, and rebuild the unit table from it.

Two quantities depend on composition, and most simulation outputs do not record it:

- `X_frac`, the hydrogen **mass fraction**, converts a mass density to `:nH` and a surface density to `:NH_cm2`
- `mu`, the mean molecular weight, converts pressure over density to a temperature in `:K`

The defaults are the RAMSES convention, X = 0.76 with `mu = 1/X`, and they are what every
reader starts from. Another code will assume something else. PLUTO without a chemistry module
treats the gas as fully ionised, X = 0.711 and mu = 0.614, which makes its temperatures about
a factor of two lower than the default would give.

Nothing changes unless you call this, so existing results are unaffected. The exception is a
RAMSES-RT run: its `info_rt` file states X, and `getinfo` uses that value (with `mu = 1/X`). On
such a run `:T` also takes μ per cell from the tracked ionisation, so the constant `mu` here only
matters where the ionisation fractions are not loaded.

```julia
info = getinfo(5, path)
setcomposition!(info; X_frac=0.711, mu=0.614)   # PLUTO defaults, fully ionised
getvar(gas, :T, :K)
```

`getvar(gas, :T, :K_mu)` needs no composition at all: it is Kelvin per unit mu, so you can
multiply by whatever value your run implies.
"""
function setcomposition!(dataobject::InfoType; X_frac::Real=0.76, mu::Real=1/X_frac)
    dataobject.scale = createscales(dataobject; X_frac=X_frac, mu=mu)
    return dataobject
end

# The hydrogen mass fraction that the scales of a run are made with.
_hydrogen_fraction(info::InfoType) = info.scale.nH * info.constants.mH / info.unit_d

# A loaded object carries its OWN copy of the scale table, taken when it was read. Setting the
# composition on the info afterwards therefore left the data untouched, and getvar kept returning
# the old numbers with nothing to indicate why. This method updates both, so it works whether you
# call it before or after loading.
function setcomposition!(dataobject::DataSetType; X_frac::Real=0.76, mu::Real=1/X_frac)
    setcomposition!(dataobject.info; X_frac=X_frac, mu=mu)
    dataobject.scale = dataobject.info.scale
    return dataobject
end

# A Mera file holds the constants and the scales of the version that wrote it. This replaces them with
# those of today and keeps the composition of the gas, which only the stored scales know. A file of
# Mera 1.1 or older has no `:T` (read as 1), and its composition was always the default.
function _renew_scales!(info::InfoType)
    old = info.scale
    X_frac, mu = _hydrogen_fraction(info), old.T / old.T_mu
    createconstants!(info)
    default = old.T == 1 || (X_frac ≈ 0.76 && mu ≈ 1 / 0.76)
    !default && 0 < X_frac <= 1 && 0 < mu < Inf && return setcomposition!(info; X_frac, mu)
    createscales!(info)
    return _rt_composition!(info)
end

# The constants of an old Mera file: those it does not hold are the ones of today.
function createscales(unit_l::Float64, unit_d::Float64, unit_t::Float64, unit_m::Float64, constants::PhysicalUnitsType001;
                      X_frac::Real=0.76, mu::Real=1/X_frac)
    return createscales(unit_l, unit_d, unit_t, unit_m, convert(PhysicalUnitsType002, constants); X_frac=X_frac, mu=mu)
end

# Overload for PhysicalUnitsType002 (same implementation, just different type signature)
function createscales(unit_l::Float64, unit_d::Float64, unit_t::Float64, unit_m::Float64, constants::PhysicalUnitsType002;
                      X_frac::Real=0.76, mu::Real=1/X_frac)
    #Initialize scale-object
    scale = ScalesType003() #zeros(Float64, 32)...)

    # Conversion factors from user units to astronomical units
    mH      =   constants.mH        # [g]   H-Atom mass -> from RAMSES
    kB      =   constants.kB        # [cm2 g s-2 K-1] = [erg K-1] Boltzmann constant -> cooling_module.f90 RAMSES
    #Mpc     =   constants.pc /1e6   # [cm] MegaParsec -> from IAU
    #kpc     =   constants.pc /1e3   # [cm] KiloParsec -> from IAU
    pc      =   constants.pc        # [cm] Parsec -> from IAU
    #mpc     =   constants.pc *1e3   # [cm] MilliParsec -> from IAU
    Au      =   constants.Au        # [cm] Astronomical unit -> from IAU
    ly      =   constants.ly        # [cm] Light year -> from IAU
    Msol    =   constants.Msol      # [g] Solar mass -> from IAU
    Mearth  =   constants.Mearth    # [g]  Earth mass -> from IAU
    Mjupiter=   constants.Mjupiter  # [g]  Jupiter -> from IAU
    #Gyr     =   constants.yr /1e9   # [s]  GigaYear -> from IAU
    #Myr     =   constants.yr /1e6   # [s]  MegaYear -> from IAU
    yr      =   constants.yr        # [s]  Year -> from IAU
    # Composition. The defaults are the RAMSES convention (cooling_module.f90): X = 0.76 by mass,
    # and mu = 1/X, which is really the mass per hydrogen nucleus rather than a mean molecular
    # weight. They are independent arguments because they answer different questions: X converts a
    # mass density to a hydrogen number density, mu converts p/rho to a temperature. Another code
    # will have its own values, and no format records them, so `setcomposition!` lets you say.
    μ       =   float(mu)

    scale.Mpc       = unit_l / pc / 1e6
    scale.kpc       = unit_l / pc / 1e3
    scale.pc        = unit_l / pc
    scale.mpc       = unit_l / pc * 1e3
    scale.ly        = unit_l / ly
    scale.Au        = unit_l / Au
    scale.km        = unit_l / 1.0e5
    scale.m         = unit_l / 1.0e2
    scale.cm        = unit_l
    scale.mm        = unit_l * 10.
    scale.μm        = unit_l * 1e4

    scale.Mpc3       = scale.Mpc^3
    scale.kpc3       = scale.kpc^3
    scale.pc3        = scale.pc^3
    scale.mpc3       = scale.mpc^3
    scale.ly3        = scale.ly^3
    scale.Au3        = scale.Au^3
    scale.km3        = scale.km^3
    scale.m3         = scale.m^3
    scale.cm3        = scale.cm^3
    scale.mm3        = scale.mm^3
    scale.μm3        = scale.μm^3

    scale.Msol_pc3  = unit_d * pc^3 / Msol
    scale.Msun_pc3  = scale.Msol_pc3
    scale.g_cm3     = unit_d

    scale.Msol_pc2  = unit_d * unit_l * pc^2 / Msol
    scale.Msun_pc2  = scale.Msol_pc2

    scale.Gyr       = unit_t / yr / 1e9
    scale.Myr       = unit_t / yr / 1e6
    scale.yr        = unit_t / yr
    scale.s         = unit_t
    scale.ms        = unit_t * 1e3

    scale.Msol      = unit_d * unit_l^3 / Msol
    scale.Msun      = scale.Msol
    scale.Mearth    = unit_d * unit_l^3 / Mearth
    scale.Mjupiter  = unit_d * unit_l^3 / Mjupiter
    scale.g         = unit_d * unit_l^3
    scale.km_s      = unit_l / unit_t / 1e5
    scale.m_s       = unit_l / unit_t / 1e2
    scale.cm_s      = unit_l / unit_t

    scale.nH        = X_frac / mH * unit_d  # Hydrogen number density in [H/cc]
    scale.erg       = unit_m * (unit_l / unit_t)^2 # [g (cm/s)^2]
    # NAME HAZARD: reads as g*cm/s^2 (a force) but is g/(cm*s^2), a PRESSURE, and is exactly
    # equal to Ba/g_cm_s2. It is kept because it is a public unit name, but for a force use
    # :dyne and for an acceleration use :cm_s2. clumpfind once used it for accelerations.
    scale.g_cms2    = unit_m / (unit_l * unit_t^2)

    scale.T_mu      = mH / kB * (unit_l / unit_t)^2 # T/mu [Kelvin]
    scale.K_mu      = scale.T_mu
    scale.T         = scale.T_mu * μ # T [Kelvin]
    scale.K         = scale.T
    scale.Ba        = unit_m / unit_l / unit_t^2 # Barye (pressure) [cm-1 g s-2]
    scale.g_cm_s2   = scale.Ba
    scale.p_kB      = scale.g_cm_s2 / kB # [K cm-3]
    scale.K_cm3     = scale.p_kB # p/kB

    # Entropy-specific units for astrophysical applications
    # ENTROPY. :entropy_specific computes (k_B/m_u)*ln(P/rho^gamma)/(gamma-1). k_B is erg/K and
    # m_u is g, so that value is ALREADY erg/(g*K); it is not in code units like the other
    # quantities. The factor that converts it to erg/(g*K) is therefore 1, and the rest of the
    # entropy family is built from that. The old expression was specific_energy/kB, whose
    # dimension is K/g, so asking for :erg_g_K multiplied an already-cgs number by ~3e29.
    scale.erg_g_K   = 1.0                                                        # [erg/(g·K)] specific entropy, already cgs
    # X-ray "entropy" K = kT/n^(2/3) is a DIFFERENT quantity with no getvar implementation, so
    # there is nothing here to convert. Left as the identity rather than inventing a factor.
    scale.keV_cm2   = 1.0                                                        # [keV·cm²] X-ray entropy (no quantity yet)
    
    # Additional entropy unit scales
    # total entropy = specific entropy (already erg/(g*K)) times the cell mass in grams
    scale.erg_K         = scale.g                                                # [erg/K] total entropy
    scale.J_K           = scale.erg_K * 1e-7                                     # [J/K] SI total entropy
    # entropy density = specific entropy times the density in g/cm^3
    scale.erg_cm3_K     = unit_d                                                 # [erg/(cm³·K)] entropy density
    # 1 erg/cm^3 = 1e-7 J / 1e-6 m^3 = 1e-1 J/m^3. The old 1e1 had the sign of the exponent wrong.
    scale.J_m3_K        = scale.erg_cm3_K * 1e-1                                 # [J/(m³·K)] SI entropy density
    # :entropy_per_particle is in erg/K already, so this divides by the Boltzmann constant
    scale.kB_per_particle = 1 / constants.k_B                                    # [k_B per particle]
    
    # Angular momentum units
    scale_g_cm2_s       = unit_m * (unit_l^2 / unit_t)   # cgs angular momentum, shared below
    # J*s = kg*m^2/s = 1e7 g*cm^2/s, so the SI value is the cgs one times 1e-7. This line was
    # byte-identical to g_cm2_s below: a cgs number wearing an SI label.
    scale.J_s           = scale_g_cm2_s * 1e-7                                   # [J·s] Angular momentum (SI)
    scale.g_cm2_s       = scale_g_cm2_s                                          # [g·cm²/s] Angular momentum (cgs)
    # g->kg is 1e-3 and cm^2->m^2 is 1e-4, so the product is 1e-7. The old 1e-3*1e4 = 1e1 had
    # the second exponent's sign flipped, an error of 1e8.
    scale.kg_m2_s       = scale_g_cm2_s * 1e-7                                   # [kg·m²/s] Angular momentum (SI)
    
    # Magnetic field units (corrected formulas)
    scale.Gauss     = sqrt(4π * unit_m / (unit_l * unit_t^2))                   # [G] Magnetic field strength  
    scale.muG       = scale.Gauss * 1e6                                          # [μG] Micro-Gauss
    scale.microG    = scale.muG                                                  # Alternative notation
    scale.nG        = scale.Gauss * 1e9                                          # [nG] Nano-Gauss (IGM/cosmological fields)
    scale.Tesla     = scale.Gauss * 1e-4                                         # [T] Tesla (SI)
    
    # Energy and luminosity scales (corrected)
    scale.eV        = (unit_m * (unit_l / unit_t)^2) / constants.eV             # [eV] Electron volt
    scale.keV       = scale.eV / 1e3                                             # [keV] Kilo electron volt  
    scale.MeV       = scale.eV / 1e6                                             # [MeV] Mega electron volt
    scale.erg_s     = unit_m * (unit_l / unit_t)^2 / unit_t                     # [erg/s] Luminosity
    scale.Lsol      = scale.erg_s / constants.Lsol                              # [L☉] Solar luminosity
    scale.Lsun      = scale.Lsol                                                 # Alternative notation
    
    # Particle number densities.
    #
    # `X_3` means X⁻³ here (an inverse volume), NOT "per X³": the underscore carries a negative
    # exponent, unlike `Msol_pc3` where it means "per". The invariant is `scale.X_3 == 1/scale.X3`,
    # which is now asserted in the scales tests for every such pair.
    #
    # pc_3 was `cm_3 / pc^3`, i.e. divided where it must multiply, leaving it wrong by pc⁶ ≈
    # 8.6e110. It was found because `getvar(gas, :volume, :pc_3)` returned 5.5e-119 pc³ for cells
    # whose real volume is 6.6e7 pc³: finite, positive, and it plotted without complaint.
    scale.cm_3      = 1. / (unit_l^3)                                            # [cm⁻³] Number density
    scale.pc_3      = scale.cm_3 * (pc^3)                                        # [pc⁻³] Number density
    scale.n_e       = scale.nH                                                   # [e⁻/cm³] Electron density (assuming full ionization)
    
    # Cooling and heating rates
    scale.erg_g_s   = (unit_m * (unit_l / unit_t)^2) / (unit_d * unit_l^3) / unit_t  # [erg/(g·s)] Specific cooling rate
    scale.erg_cm3_s = unit_m / (unit_l * unit_t^3)                              # [erg/(cm³·s)] Volumetric cooling rate
    
    # Flux and surface brightness (corrected)
    # A flux is energy/(area*time) = unit_m/unit_t^3. The old expression was byte-identical to
    # erg_cm3_s above, i.e. a per-VOLUME rate, and so was low by a factor unit_l.
    scale.erg_cm2_s = unit_m / unit_t^3                                          # [erg/(cm²·s)] Energy flux
    # A Jansky is a SPECTRAL flux density, 1e-23 erg/(s*cm^2*Hz). Since Hz^-1 = s, that reduces
    # to erg/cm^2, whose code scale is unit_m/unit_t^2, NOT the bolometric erg_cm2_s above.
    # Mera has no per-Hz quantity yet, so this converts a spectral flux density the caller
    # supplies; it is not applicable to a bolometric flux.
    scale.Jy        = (unit_m / unit_t^2) / 1e-23                                # [Jy] Jansky (spectral flux density)
    scale.mJy       = scale.Jy * 1e3                                             # [mJy] Milli-Jansky
    scale.microJy   = scale.Jy * 1e6                                             # [μJy] Micro-Jansky
    
    # Column density (corrected)
    scale.atoms_cm2 = unit_d * unit_l / mH                                      # [m_H/cm²] all the mass, counted in hydrogen masses
    scale.NH_cm2    = X_frac * scale.atoms_cm2                                   # [H/cm²] Hydrogen column density, as :nH
    scale.g_cm2     = unit_d * unit_l                                            # [g/cm²] Surface density

    # Gravitational and acceleration unit scales
    scale.cm_s2     = unit_l / unit_t^2                                          # [cm/s²] Acceleration
    scale.m_s2      = scale.cm_s2 / 100.0                                        # [m/s²] SI acceleration
    scale.km_s2     = scale.cm_s2 / 1e5                                          # [km/s²] Acceleration
    # cm/s^2 -> pc/Myr^2 multiplies by Myr_s^2/pc_cm, and scale.Myr/scale.pc are the RECIPROCALS
    # of those. The old form inverted both, cancelling every unit_* and leaving a constant that
    # did not depend on the simulation at all.
    scale.pc_Myr2   = scale.pc / scale.Myr^2                                     # [pc/Myr²] Astronomical acceleration
    
    # Gravitational potential and energy unit scales
    scale.erg_g     = (unit_l / unit_t)^2                                        # [erg/g] Specific energy/potential
    # 1 erg/g = 1e-7 J / 1e-3 kg = 1e-4 J/kg. The old /1e7 converted erg->J but not g->kg.
    scale.J_kg      = scale.erg_g * 1e-4                                         # [J/kg] SI specific energy
    scale.km2_s2    = scale.erg_g / 1e10                                         # [km²/s²] Velocity squared units
    
    # Gravitational energy analysis unit scales
    scale.u_grav        = unit_d * scale.erg_g                                  # [erg/cm³] Gravitational energy density
    scale.erg_cell      = unit_d * scale.erg_g * unit_l^3                       # [erg] Total energy per cell
    # A force is mass times acceleration, so the scale needs the cell mass, unit_d*unit_l^3,
    # not the density alone. The old `unit_d * cm_s2` was a force DENSITY (dyn/cm^3) labelled
    # as a force, and it agreed with the truth only when unit_l == 1 cm. The one fixture that
    # carries gravity happens to have exactly that, so nothing caught it.
    scale.dyne          = scale.g * scale.cm_s2                                 # [dyne] Force
    scale.s_2           = scale.cm_s2 / unit_l                                  # [s⁻²] Acceleration per length  
    scale.lambda_J      = unit_l                                                # [cm] Jeans length scale
    scale.M_J           = unit_d * unit_l^3                                     # [g] Jeans mass scale  
    scale.t_ff          = unit_t                                                 # [s] Free-fall time scale
    scale.alpha_vir     = 1.0                                                   # Dimensionless virial parameter
    
    # Dimensionless and angular units (no scaling)
    scale.dimensionless  = 1.0                                                   # Dimensionless quantities
    scale.rad           = 1.0                                                    # [rad] Radians (dimensionless)
    scale.deg           = 180.0 / π                                              # [deg] Degrees
    
    # Complete set of specialized astrophysical unit scales for comprehensive gravitational analysis
    scale.specific_gravitational_energy = scale.erg_g                           # [erg/g] Specific energy → same as erg_g
    scale.jeans_length_gravity          = scale.lambda_J                        # [cm] Jeans length → length unit
    scale.jeans_mass_gravity            = scale.M_J                             # [g] Jeans mass → mass unit
    scale.jeansmass                    = scale.g                                # [g] Jeans mass (hydro) → mass unit
    scale.freefall_time_gravity        = scale.s                                # [s] Free-fall time → time unit
    scale.ekin                         = scale.erg                              # [erg] Kinetic energy → energy unit
    scale.etherm                       = scale.erg                              # [erg] Thermal energy per cell → energy unit
    scale.virial_parameter_local       = scale.dimensionless                    # Dimensionless virial param → dimensionless
    
    # Coordinate system components (map to proper units)
    scale.ar_cylinder                  = scale.cm_s2                            # [cm/s²] Cylindrical radial acceleration → acceleration unit
    scale.aϕ_cylinder                  = scale.cm_s2                            # [cm/s²] Cylindrical azimuthal acceleration → acceleration unit
    scale.ar_sphere                    = scale.cm_s2                            # [cm/s²] Spherical radial acceleration → acceleration unit
    scale.aθ_sphere                    = scale.cm_s2                            # [cm/s²] Spherical polar acceleration → acceleration unit
    scale.aϕ_sphere                    = scale.cm_s2                            # [cm/s²] Spherical azimuthal acceleration → acceleration unit
    scale.r_cylinder                   = scale.cm                               # [cm] Cylindrical radius → length unit
    scale.r_sphere                     = scale.cm                               # [cm] Spherical radius → length unit
    scale.ϕ                            = scale.rad                              # [rad] Azimuthal angle → angle unit

    # Gravity quantity names. These were declared in ScalesType00x but never assigned, so
    # they held whatever memory was there: subnormals around 1e-314 that differed between
    # processes. Nothing inside Mera reads them, but `getunit` finds a unit by its name, so an
    # unknown one is an error while these returned garbage without a word. Each is assigned to
    # the unit its own declaration in types.jl specifies.
    scale.ax                           = scale.cm_s2                            # [cm/s²] x-acceleration → acceleration unit
    scale.ay                           = scale.cm_s2                            # [cm/s²] y-acceleration → acceleration unit
    scale.az                           = scale.cm_s2                            # [cm/s²] z-acceleration → acceleration unit
    scale.a_mag                        = scale.cm_s2                            # [cm/s²] Acceleration magnitude → acceleration unit
    scale.a_magnitude                  = scale.cm_s2                            # [cm/s²] Acceleration magnitude → acceleration unit
    scale.v_esc                        = scale.cm_s                             # [cm/s] Escape velocity → velocity unit  # KEPT: quantity removed 2026-08-30, field stays (mera-file compat)
    scale.escape_speed                 = scale.cm_s                             # [cm/s] Escape velocity → velocity unit  # KEPT: quantity removed 2026-08-30, field stays (mera-file compat)
    scale.epot                         = scale.erg_g                            # [erg/g] Gravitational potential → specific energy
    scale.Fg                           = scale.dyne                             # [dyne] Gravitational force → force unit
    scale.gravitational_energy_density = scale.u_grav                           # [erg/cm³] Energy density → gravitational energy density
    scale.gravitational_binding_energy = scale.u_grav                           # [erg/cm³] Binding energy density → gravitational energy density
    scale.total_binding_energy         = scale.erg_cell                         # [erg] Total energy per cell → per-cell energy
    scale.gravitational_work           = scale.erg                              # [erg] Work/energy → energy unit
    scale.delta_rho                    = scale.dimensionless                    # Dimensionless density contrast
    scale.gravitational_redshift       = scale.dimensionless                    # Dimensionless redshift  # KEPT: quantity removed 2026-08-30, field stays (mera-file compat)
    scale.poisson_source               = 1.0 / unit_t^2                         # [s⁻²] Poisson source term → inverse time squared

    return scale
end

"""
    viewmodule(modulename::Module) -> Vector{Symbol}

Print all types and functions that a module exports, for Mera `viewmodule(Mera)`, and return their
names.
"""
function viewmodule(modulename::Module)
    println()
    printstyled("[Mera]: Get a list of all exported Mera types and functions:\n", bold=true, color=:normal)
    printstyled("===============================================================\n", bold=true, color=:normal)
    module_list = names(modulename, all=false,imported= true)
    show(IOContext(stdout), "text/plain", module_list )
    return module_list
end



"""
    humanize(value::Float64, scale, ndigits::Int, quantity::String) -> (value, unit)
    humanize(value::Float64, ndigits::Int, "memory") -> (value, unit)

Convert a value to a unit in which it is easy to read, and round it to `ndigits` digits.

`value` is a length or a time in code units, `quantity` says which of them it is, `"length"` or
`"time"`, and `scale` is `info.scale`. The second form takes a number of bytes.

# Examples
```julia
julia> humanize(0.5, gas.scale, 2, "length")       # with a code unit of 1 kpc
(500.0, "pc")

julia> humanize(3.2e9, 1, "memory")
(3.0, "GB")
```
"""
function humanize(value::Float64, scale::ScalesType003, ndigits::Int, quantity::String)

    if quantity == ""
        round(value, digits=ndigits)

    elseif value == 0
        value_buffer = 0.
        value_unit = "x"
        return round(value_buffer, digits=ndigits), value_unit
    else

        if quantity == "length"
            sign_buffer = sign(value)
            value_buffer = value * scale.Mpc * sign_buffer
            value_unit = "Mpc"
            if value_buffer <= 1.
                value_buffer = value * scale.kpc * sign_buffer
                value_unit = "kpc"
                if value_buffer <= 1.
                    value_buffer = value * scale.pc * sign_buffer
                    value_unit = "pc"
                    if value_buffer <= 1.
                        value_buffer = value * scale.mpc * sign_buffer
                        value_unit = "mpc"
                        #if value_buffer < 1. #todo check
                        #    value_buffer = value * scale.au
                        #    value_unit = "au"
                            if value_buffer <= .1
                                value_buffer = value * scale.cm * sign_buffer
                                value_unit = "cm"
                            if value_buffer <= .1
                                value_buffer = value * scale.μm * sign_buffer
                                value_unit = "μm"
                                end
                            end
                        #end
                    end
                end
            end
            value_buffer = value_buffer * sign_buffer
        end



        if quantity == "time"
            sign_buffer = sign(value)
            value_buffer = value * scale.Gyr * sign_buffer
            value_unit = "Gyr"
            if value_buffer <= 1.
                value_buffer = value * scale.Myr * sign_buffer
                value_unit = "Myr"
                if value_buffer <= .1
                    value_buffer = value * scale.yr * sign_buffer
                    value_unit = "yr"
                    if value_buffer <= 1.
                        value_buffer = value * scale.s * sign_buffer
                        value_unit = "s"
                        if value_buffer <= 1.
                            value_buffer = value * scale.ms * sign_buffer
                            value_unit = "ms"
                        end
                    end
                end
            end

        value_buffer = value_buffer * sign_buffer

        end



        return round(value_buffer, digits=ndigits), value_unit
    end

end

function humanize(value::Float64, ndigits::Int, quantity::String)

    if quantity == ""
        round(value, digits=ndigits)

    else
        if quantity == "memory"
            value_buffer = value
            value_unit = "Bytes"
            if value_buffer > 1000.
                value_buffer = value_buffer / 1024.
                value_unit = "KB"
                if value_buffer > 1000.
                    value_buffer = value_buffer / 1024.
                    value_unit = "MB"
                    if value_buffer > 1000.
                        value_buffer = value_buffer / 1024.
                        value_unit = "GB"
                        if value_buffer > 1000.
                            value_buffer = value_buffer / 1024.
                            value_unit = "TB"
                        end
                    end
                end
            end
        end

        return round(value_buffer, digits=ndigits), value_unit
    end
end




# The name of a folder, the last part of its path, also where the path ends with a separator.
_folder_name(path) = last(splitpath(string(path)))

#todo: define file type?
function skiplines(file, nlines::Int)
    for i=1:nlines
        try
            read(file)
        catch err
            # only EOF is expected here (normal for some RAMSES files); the old
            # `catch EOFError` bound ANY exception to that name and silently
            # swallowed real read errors
            err isa EOFError || rethrow()
            break
        end
    end
    return
end



"""
    getunit(info::InfoType, unit::Symbol; uname=false) -> Real
    getunit(info::InfoType, quantity::Symbol, unit::Symbol; uname=false) -> Real
    getunit(dataobject, quantity::Symbol, vars, units; uname=false) -> Real

Return the numerical factor that converts `quantity` from Mera's internal **code units** into the
requested unit, or `1.0` when `:standard` (code units) is asked for.

This is the conversion every `getvar(gas, :rho, :g_cm3)`-style call performs internally. Reach for
it directly when you hold raw arrays and need the same factor Mera would apply: multiplying by it
is exactly what the unit argument does.

```julia
getunit(info, :Msol)                       # grams-per-code-mass -> Msol factor
rho_cgs = getvar(gas, :rho) .* getunit(info, :g_cm3)   # equivalent to getvar(gas, :rho, :g_cm3)
```

`:SI` and `:cgs` have a unit for every quantity, so they need its name. Any quantity of
[`getvar`](@ref) and [`projection`](@ref) will do, and `:length`, `:time` or `:velocity`:

```julia
getunit(info, :rho, :SI)                   # the factor of :kg_m3
getunit(info, :length, :cgs)               # the factor of :cm
```

With `uname=true` the unit's name is returned alongside the factor, for a label:
`getunit(info, :rho, :SI; uname=true)` ends with `:kg_m3`.

Mixing a code-unit array with a CGS constant is the classic source of silently wrong answers:
this function is how you avoid it.

See also [`createscales`](@ref), [`createconstants`](@ref), [`getvar`](@ref).
"""
function getunit(dataobject, quantity::Symbol, vars::Array{Symbol,1}, units::Array{Symbol,1}; uname::Bool=false)
    idx = findfirst(==(quantity), vars)
    unit = idx === nothing || idx > length(units) ? :standard : _unit_name(quantity, units[idx])
    return getunit(dataobject.info, unit; uname)
end

# One unit for each quantity, with the names of the units in place of :SI and :cgs. Without any, all are
# in code units. A list of another length is an error: it used to leave the rest in code units without a word.
function _one_unit_each(quantities, units, what::AbstractString)
    length(units) == length(quantities) && return Symbol[_unit_name(q, u) for (q, u) in zip(quantities, units)]
    isempty(units) || units == [:standard] || throw(ArgumentError(
        "$what: $(length(quantities)) quantities but $(length(units)) unit(s). Give one unit for each, " *
        "`:standard` for code units, or a single symbol for all of them."))
    return fill(:standard, length(quantities))
end

function getunit(info::InfoType, unit::Symbol; uname::Bool=false)
    factor = unit === :standard ? 1.0 : _resolve_unit(info.scale, unit)
    _check_unit_factor(factor, unit)
    return uname ? (factor, unit) : factor
end

# The factor for a quantity, the one that `getvar` applies. It differs from the factor of the unit alone for
# the squared velocities, which take the unit of a velocity, and for what Mera computes in a physical unit.
function getunit(info::InfoType, quantity::Symbol, unit::Symbol; uname::Bool=false)
    unit = _unit_name(quantity, unit)
    _check_unit_dimension(quantity, unit)
    factor = getunit(info, unit)
    physical = _physical_units(quantity)
    if physical !== nothing && !haskey(USER_UNITS, unit)
        factor = get(physical, unit, factor)
    elseif quantity in _SQUARED_VELOCITIES && get(_unit_dims(), unit, nothing) != _unit_dims()[:erg_g]
        factor = factor^2
    end
    return uname ? (factor, unit) : factor
end

# ------------------------------------------------------------------------------------
# Dimension checking for units
#
# `getvar` multiplies by whatever factor a unit names, so asking for a MASS in :pc3 (a volume)
# returned a finite, plausible, meaningless number. That is the general form of the :pc_3 bug:
# the factor was wrong there, but even with it correct, applying an inverse-volume unit to a
# volume is nonsense the code happily performed.
#
# The dimension of each unit is DERIVED, not declared. Build the scale table four times,
# once nominal, then with unit_l, unit_d and unit_t each doubled, and read off how every field
# responds. A field scaling as 2^n in unit_l carries length^n. Exponents are stored DOUBLED so
# the half-integer ones (Gauss ~ L^-1/2) stay exact integers. This cannot be mistagged, and a
# unit added to `createscales` later is classified with no further work. The mass unit is d·l³ in
# all four, as in every run: with a mass of its own, an energy (:erg) had the kind of a temperature.
#
# A quantity's dimension is given by naming a CANONICAL UNIT for it rather than writing
# exponents by hand: `:volume => :cm3` is checkable at a glance in a way that `(6,0,0)` is not.
#
# IT FAILS OPEN. A quantity that is not in the table, or a unit outside the scale struct, is
# allowed through exactly as before. Only a pair where BOTH sides are known and DISAGREE is
# rejected.
#
# IT IS APPLIED where a quantity meets its unit: in `getunit(info, quantity, unit)`, at the
# `getvar` boundary (see get_data_userfields, which profile, phase and the reductions go through)
# and at the start of `projection` (see _check_projection_units). `getunit(info, unit)` knows of no
# quantity, so it stays permissive.
#
# A projected map keeps the dimension of its quantity in every mode: the default is a weighted
# mean (a mean density is a density), and mode=:sum of :mass is a mass. An earlier note here said
# `projection(gas, :rho, unit=:Msol_pc2)` was a surface density. It is not: it returned the
# mass-weighted mean density times the Msol_pc2 factor (4787 against the true 2393 on sedov3d_amr,
# output 7). The surface density is :sd.
#
# KNOWN LIMITATION: temperature and specific energy share a signature, because kT/m is a
# velocity squared in code units, so :K and :J_kg are indistinguishable here. This catches the
# gross confusions (a volume unit on a mass), not that one.
# ------------------------------------------------------------------------------------
const _UNIT_DIMS_CACHE = Ref{Union{Nothing,Dict{Symbol,NTuple{3,Int}}}}(nothing)

function _unit_dims()
    cached = _UNIT_DIMS_CACHE[]
    cached === nothing || return cached
    c = createconstants()
    mk(l, d, t) = createscales(l, d, t, d * l^3, c)
    L, D, T = c.kpc, 1e-24, 1e15
    s0, sL, sD, sT = mk(L,D,T), mk(2L,D,T), mk(L,2D,T), mk(L,D,2T)
    out = Dict{Symbol,NTuple{3,Int}}()
    for f in propertynames(s0)
        a = getproperty(s0, f)
        (isfinite(a) && a != 0) || continue
        e(s) = round(Int, 2 * log(getproperty(s, f) / a) / log(2.0))
        out[f] = (e(sL), e(sD), e(sT))
    end
    _UNIT_DIMS_CACHE[] = out
    return out
end

"""
The unit of a quantity in cgs. Its dimension is that of the quantity, and `:cgs` and `:SI` stand for this
unit and its partner in `_SI_PARTNER`.

Deliberately partial. Anything absent is unchecked, and has no unit under `:cgs` and `:SI`.
"""
const _QTY_REF_UNIT = Dict{Symbol,Symbol}(quantity => unit for (unit, quantities) in (
    :cm    => (:x, :y, :z, :cellsize, :r_sphere, :r_cylinder, :r_sphere_periodic, :r_cylinder_periodic,
               :jeanslength, :jeanslength_iso, :jeanslength_ad, :l_cool, :peak_x, :peak_y, :peak_z),
    :cm3   => (:volume,),
    :g     => (:mass, :jeansmass, :mass_cl, :msink, :mbh, :dmfsink, :del_mass),
    :g_cm3 => (:rho, Symbol("rho-"), Symbol("rho+"), :rho_av, :rho_gas),
    :g_cm2 => (:sd, :surfacedensity),
    :K     => (:T, :Temp, :Temperature),
    :s     => (:age, :formation_time, :freefall_time, :t_cool),
    :cm_s  => (:vx, :vy, :vz, :v, :vr_sphere, :vθ_sphere, :vϕ_sphere, :vr_cylinder, :vϕ_cylinder,
               :cs, :sound_speed, :v_alfven, :σ_thermal, :sigma_thermal, :σ, :σx, :σy, :σz,
               :σr_sphere, :σθ_sphere, :σϕ_sphere, :σr_cylinder, :σϕ_cylinder,
               :vlos, :vcamx, :vcamy, :σlos, :σcamx, :σcamy, :vx_gas, :vy_gas, :vz_gas),
    :cm_s2 => (:ax, :ay, :az, :a_magnitude, :a_magnitude_cylinder, :ar_sphere, :aθ_sphere, :aϕ_sphere,
               :ar_cylinder, :aϕ_cylinder),
    :Ba    => (:p, :pressure, :pmag),
    :Gauss => (:bx, :by, :bz, :bmag, :bx_left, :bx_right, :by_left, :by_right, :bz_left, :bz_right,
               :br_sphere, :bθ_sphere, :bϕ_sphere, :br_cylinder, :bϕ_cylinder, :b_magnitude_cylinder),
    :erg   => (:ekin, :etherm, :e_magnetic, :gravitational_energy, :total_binding_energy),
    :erg_g => (:epot, :specific_gravitational_energy),
    :dyne  => (:Fg, :Fx, :Fy, :Fz, :Fr_sphere, :Fθ_sphere, :Fϕ_sphere, :Fr_cylinder, :Fϕ_cylinder,
               :F_magnitude_cylinder),
    :erg_g_K         => (:entropy_specific,),
    :erg_cm3_K       => (:entropy_density,),
    :erg_K           => (:entropy_total,),
    :cm2_s   => (:h, :hx, :hy, :hz),
    :g_cm2_s => (:l, :lx, :ly, :lz, :lr_cylinder, :lϕ_cylinder, :lr_sphere, :lθ_sphere, :lϕ_sphere),
) for quantity in quantities)

# Kinds of units, for a length, time or velocity that is no quantity of the data, such as the size of a region
const _KIND_REF_UNIT = Dict(:length => :cm, :time => :s, :velocity => :cm_s)

# Scripts give the angular momenta the unit of a velocity, `getvar(gas, :hz, :km_s)`, for code length times
# km/s, so every unit passes here.
_takes_any_unit(quantity::Symbol) = get(_QTY_REF_UNIT, quantity, nothing) in (:cm2_s, :g_cm2_s)

# Ratios, counts and angles, and `:reducedflux<g>`: a unit with a dimension (`:Msol`, `:kpc`) is a mistake here.
# Dimensionless units (`:deg`), and user units such as `:Zsun`, pass.
const _QTY_DIMENSIONLESS = Set([
    :metallicity, :metals, :mu, :xHI, :xHII, :xH2, :xHeII, :xHeIII, :overdensity, :delta, :beta, :entropy_index,
    :mach, :machx, :machy, :machz, :mach_r_sphere, :mach_theta_sphere, :mach_phi_sphere, :mach_r_cylinder,
    :mach_phi_cylinder, :mach_alfven, :mach_fast, :mach_slow,
    :jeansnumber, :jeansnumber_iso, :jeansnumber_ad, :jeansnumber_truelove, :virial_parameter_local,
    :zform, :formation_redshift, :ϕ, :level, :cx, :cy, :cz])

# Pure numbers too, but a unit passes: calls with one unit for several quantities have them in the list, such as
# `projection(gas, [:vlos, :ncell], :km_s)`.
const _QTY_COUNTS = Set([:ncell, :npart, :id, :family, :tag, :cpu, :fraction, :index, :halo, :lev, :parent, :relevance])

_is_dimensionless(quantity::Symbol) = quantity in _QTY_DIMENSIONLESS || startswith(String(quantity), "reducedflux")

# The squared velocities, the mean-square half of a dispersion
const _SQUARED_VELOCITIES = Set([:v2, :vx2, :vy2, :vz2, :vr_cylinder2, :vϕ_cylinder2, :vr_sphere2, :vθ_sphere2, :vϕ_sphere2])

# Quantities that Mera computes in a physical unit, whatever the units of the run: this unit first, then the
# others that a call may name, each with its factor. `<g>` stands for the number of a photon group.
const _QTY_PHYSICAL = Dict{Symbol,OrderedDict{Symbol,Float64}}(Symbol(quantity) => OrderedDict{Symbol,Float64}(units...) for
    (units, quantities) in (
        ((:K => 1, :T => 1),                          (:T_rt, :rad_temperature)),
        ((:cm_3 => 1, :nH => 1, :m_3 => 1e6),         (:n_HI, :n_HII, :n_H2, :n_e, "Np<g>_cgs")),
        ((:erg_cm3 => 1, :u_grav => 1, :Ba => 1, :J_m3 => 0.1, :Pa => 0.1),
                                                      (:rad_energy_density, "photon_energy_density<g>")),
        ((:erg_s => 1, :W => 1e-7),                   (:photoheating_HI, "photoheating_HI<g>")),
        ((:s_1 => 1,),                                (:Gamma_HI, "Gamma_HI<g>")),
        ((:cm_2_s_1 => 1, :m_2_s_1 => 1e4),           ("Fmag<g>_cgs",)),
        ((:cm_3_s_1 => 1, :m_3_s_1 => 1e6),           (:recomb_rate, :photoionizations, :ionization_balance)),
        ((:cm_6 => 1, :m_6 => 1e12),                  (:em_recomb,)),
        ((:erg_K => 1, :J_K => 1e-7, :kB_per_particle => 1 / createconstants().k_B), (:entropy_per_particle,)),
    ) for quantity in quantities)

_physical_units(quantity::Symbol) = get(_QTY_PHYSICAL, quantity) do
    get(_QTY_PHYSICAL, Symbol(replace(String(quantity), r"\d+" => "<g>")), nothing)
end

# The code units of the radiative transfer
_is_rt_code_quantity(quantity::Symbol) = occursin(r"^(Np|Fx|Fy|Fz|Fmag)(\d+|_total)$", String(quantity))

# ------------------------------------------------------------------------------------
# :SI and :cgs
#
# Both stand for one unit for each quantity: `getvar(gas, :rho, :SI)` is `getvar(gas, :rho, :kg_m3)`. They
# are replaced by the name of this unit where a call begins, so that maps, tables and labels hold the name.

# The unit of a quantity in cgs, `:standard` for a pure number and `nothing` where Mera does not know it
function _cgs_unit(quantity::Symbol)
    physical = _physical_units(quantity)
    physical === nothing || return first(keys(physical))
    (_is_dimensionless(quantity) || quantity in _QTY_COUNTS) && return :standard
    quantity in _SQUARED_VELOCITIES && return :cm2_s2
    return get(_QTY_REF_UNIT, quantity, get(_KIND_REF_UNIT, quantity, nothing))
end

# The SI unit for each of them. Those that are missing here, such as :K and :s, are the same in both systems.
const _SI_PARTNER = Dict(
    :cm => :m, :cm3 => :m3, :g => :kg, :g_cm3 => :kg_m3, :g_cm2 => :kg_m2, :cm_s => :m_s, :cm_s2 => :m_s2,
    :Ba => :Pa, :Gauss => :Tesla, :dyne => :N, :erg => :J, :erg_g => :J_kg, :erg_s => :W, :erg_cm3 => :J_m3,
    :erg_K => :J_K, :erg_g_K => :J_kg_K, :erg_cm3_K => :J_m3_K, :cm2_s => :m2_s, :g_cm2_s => :kg_m2_s,
    :cm2_s2 => :m2_s2, :cm_3 => :m_3, :cm_6 => :m_6, :cm_2_s_1 => :m_2_s_1, :cm_3_s_1 => :m_3_s_1)

_is_system(unit::Symbol) = (unit === :SI || unit === :cgs) && !haskey(USER_UNITS, unit)

# The name of the unit that a call means for this quantity: that of the system for :SI and :cgs, every other
# name as it is.
function _unit_name(quantity::Symbol, unit::Symbol)
    _is_system(unit) || return unit
    quantity = _canon_var(quantity)
    quantity === :entropy_index && throw(ArgumentError(
        "getunit: :entropy_index is p/ρ^γ in code units. Its unit depends on γ, so there is none for :$unit."))
    cgs = _cgs_unit(quantity)
    if cgs === nothing
        example = unit === :SI ? :kg_m3 : :g_cm3
        _is_rt_code_quantity(quantity) && _check_unit_dimension(quantity, example)       # says what to ask for
        throw(ArgumentError(
            "getunit: Mera does not know what :$quantity measures, so there is no unit for :$unit.\n" *
            "  Name the unit, for example :$example, or use :standard for code units."))
    end
    return unit === :cgs ? cgs : get(_SI_PARTNER, cgs, cgs)
end

function _check_unit_dimension(quantity::Union{Nothing,Symbol}, unit::Symbol)
    (quantity === nothing || haskey(USER_UNITS, unit)) && return nothing     # a unit of the user fits everywhere
    dims = _unit_dims()
    du = get(dims, unit, nothing)
    du === nothing && return nothing                      # :standard, or no unit at all: getunit decides

    physical = _physical_units(quantity)
    if physical !== nothing
        haskey(physical, unit) && return nothing
        own = collect(keys(physical))
        throw(ArgumentError(
            "getunit: :$quantity is in $(_unit_label(own[1])) already, so :$unit does not apply.\n" *
            "  Leave the unit out, or give :$(join(own, ", :", " or :"))."))
    elseif _is_dimensionless(quantity)
        du == (0, 0, 0) && return nothing
        throw(ArgumentError(
            "getunit: :$quantity is a ratio or a count and has no physical unit, so :$unit does not apply.\n" *
            "  Use :standard" * (quantity in (:metallicity, :metals) ? " (the mass fraction) or :Zsun (in solar units)." : ".") *
            (quantity in (:cx, :cy, :cz) ? " The position is :$(String(quantity)[2:end])." : "")))
    elseif _is_rt_code_quantity(quantity)
        throw(ArgumentError(
            "getunit: :$quantity is in the code units of the radiative transfer, for which there is no unit symbol.\n" *
            "  :Np1_cgs is the photon density of group 1 in cm⁻³, :Fmag1_cgs its flux in cm⁻² s⁻¹."))
    elseif quantity in _SQUARED_VELOCITIES
        du in (dims[:cm_s], dims[:erg_g]) && return nothing
        throw(ArgumentError(
            "getunit: :$unit has the wrong dimension for :$quantity, a squared velocity.\n" *
            "  Give the unit of a velocity (:km_s, the result is in km²/s²), a squared one (:km2_s2, the same) or :standard."))
    end

    ref = get(_QTY_REF_UNIT, quantity, get(_KIND_REF_UNIT, quantity, nothing))
    (ref === nothing || _takes_any_unit(quantity)) && return nothing
    dq = get(dims, ref,  nothing);  dq === nothing && return nothing
    du == dq && return nothing
    ok = sort!([string(k) for (k, v) in dims if v == dq])
    throw(ArgumentError(
        "getunit: :$unit has the wrong dimension for :$quantity.\n" *
        "  :$quantity is measured in the same units as :$ref; :$unit is not one of those.\n" *
        "  Valid here: " * _list_names(first(ok, 10)) *
        (length(ok) > 10 ? ", … (" * string(length(ok)) * " in total)" : "") * ", :standard, :SI, :cgs.\n" *
        "  Mind the naming: :pc3 is pc³ but :pc_3 is pc⁻³, and :Msol_pc3 is M⊙ per pc³."))
end

"""
    _resolve_unit(scale, unit) -> Float64

The factor of a unit. A name that is no unit is an error that suggests similar ones, as `getvar` does for
the names of quantities.
"""
function _resolve_unit(scale, unit::Symbol)
    haskey(USER_UNITS, unit) && return USER_UNITS[unit]
    known = propertynames(scale)
    unit in known && return getproperty(scale, unit)
    _is_system(unit) && throw(ArgumentError(
        "getunit: :$unit has a unit for every quantity, so it needs the name of one: getunit(info, :rho, :$unit)."))
    su = lowercase(String(unit))
    distance(k) = _editdist(su, lowercase(String(k)))
    near = sort!([k for k in (:SI, :cgs, known...) if distance(k) <= 3], by=distance)
    msg = "getunit: :$unit is not a known unit."
    isempty(near) || (msg *= "\n  Did you mean: " * _list_names(first(near, 6)) * "?")
    msg *= "\n  Mind the naming: :pc3 is pc³ but :pc_3 is pc⁻³, and :Msol_pc3 is M⊙ per pc³." *
           "\n  viewfields(info.scale) lists every unit, add_unit defines one of your own."
    throw(ArgumentError(msg))
end

"""
    _check_unit_factor(factor, unit)

Reject a conversion factor that cannot be real.

An unknown name is an error already (`_resolve_unit`), but a field that exists and was never assigned
returns whatever the memory held, typically a subnormal near 1e-314, without a word. That is the
dangerous case: the results are plausible numbers that differ between processes. Here it is an error.
"""
@inline function _check_unit_factor(factor, unit::Symbol)
    if !isfinite(factor) || (factor != 0 && abs(factor) < 1e-300)
        error("getunit: the conversion factor for `:$unit` is $factor, which cannot be a " *
              "real unit. The field exists on the scale struct but was never assigned a " *
              "value. This is a bug in Mera, please report it with the simulation code and " *
              "output number. Meanwhile, pass the quantity's physical unit instead " *
              "(e.g. :cm_s2 for accelerations, :erg_g for the potential).")
    end
    return nothing
end




"""
    construct_datatype(table, data) -> same type as data

A copy of the data object `data` that holds `table`, for example a filtered `data.data`. Everything else,
such as `info`, the ranges and the scales, is shared with `data`.

# Examples
```julia
julia> gas = gethydro(info)

julia> density = 3. / gas.scale.Msol_pc3                  # a threshold in code units

julia> table = @filter gas.data :rho >= density

julia> gas_dense = construct_datatype(table, gas)        # like `gas`, with the dense cells only
```

See also [`filterdata`](@ref), which selects in any unit and returns such an object at once.
"""
construct_datatype(data::IndexedTables.AbstractIndexedTable, dataobject::DataSetType) =
    _copy_with_data(dataobject, data)
