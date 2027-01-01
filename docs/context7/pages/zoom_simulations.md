# Zoom Simulations

A zoom refines one region at high resolution and surrounds it with progressively heavier
boundary particles. That buys enormous dynamic range, and it introduces failure modes whose
common feature is that **they produce plausible numbers rather than errors**. This page collects
the checks worth running before quoting anything, in the order they matter.

## 1. Check contamination first

If heavy boundary particles have reached your object, every mass, profile and dynamical
quantity computed from it is wrong. Nothing else will tell you.

```julia
part = getparticles(info, families=[1,2,3])        # collisionless only
c = contamination(part, halo_pos, r200; range_unit=:kpc)

c.clean            # false ⇒ do not quote anything from this region
c.conclusive       # false ⇒ "clean" only means nothing was FOUND, see below
c.d_over_radius    # nearest boundary particle, in units of the radius
c.n_lowres         # how many are actually inside
c.families         # which PartTypes were classified high-res vs boundary
```

!!! danger "Read `conclusive` with `clean`"
    If the loaded data contains no low-resolution particle **at all**, `clean` is `true` because
    nothing was found, which is not the same as nothing being there. A selection that is too
    small, or a `search_radius` that does not reach the boundary, produces exactly this. When
    `conclusive` is `false`, widen the selection before believing the answer.

[`contamination`](@ref) **derives** which families are boundary rather than assuming
`PartType2` and `PartType3`. Among the collisionless candidates (`1,2,3` by default, gas,
stars and black holes are excluded as *baryonic*, not by mass, since a black-hole seed
outweighs a high-resolution DM particle), the lightest **median** mass is the high-resolution
family, and any family whose **lightest** member exceeds `ratio ×` that median is boundary.

Testing the minimum rather than a single table mass matters: multi-level zoom ICs give
successive boundary shells *different and varying* masses, so such a family has no `MassTable`
entry at all. A rule of "must have one mass" drops it silently, on a production run that
misclassified 933 435 boundary particles as baryonic and under-counted the contamination.

Two numbers make the check:

- `d_over_radius`, how far the nearest boundary particle is, in units of your radius. On a
  typical clean halo this is 2–3.
- `distinct_masses`, the number of distinct high-resolution masses inside the radius. It must
  be 1. Anything else means a second family has entered.

An object at a face of the box is checked across that face: the box of a cosmological run is
periodic, so the particles at the opposite face are neighbours. With `getparticles(info, ...)` load the
whole box for this, or call `contamination(info, halo_pos, r200; range_unit=:kpc)`, which reads what it needs.

!!! tip "The haloes can be clean while the volume between them is not"
    On a two-protocluster zoom the nearest boundary particle sat at 2.85 and 2.35 R200c of the
    two haloes, both clean, while the inter-halo medium was contaminated. Statistics computed
    over the box *between* the objects were biased until this was checked separately. Run the
    check on **every region you quote**, not once per snapshot.

### Gas has its own answer

AREPO zooms write `HighResGasMass`, read by Mera as `:highresgasmass`. Where present:

```julia
frac = getvar(gas, :highresgasmass) ./ getvar(gas, :mass)   # 1 = fully high-res
```

## 2. Work in the object's rest frame

`center=` fixes the **origin**. It does not fix the **frame**, a Galilean transformation has
three translation parameters and three boost parameters, and knowing where a halo sits tells you
nothing about how fast it is moving. Velocity-derived quantities are computed from box-frame
velocities unless you say otherwise.

```julia
v0 = collect(bulk_velocity(halo, unit=:km_s))
J  = getvar(halo, [:lx,:ly,:lz]; center=cen, vcenter=v0, vunit=:km_s)

# or let Mera compute the frame from the same selection
J  = getvar(halo, [:lx,:ly,:lz]; center=cen, vcenter=:auto)
```

Why it matters, concretely. Angular momentum is

```math
\mathbf{J}=\sum m\,(\mathbf{r}-\mathbf{r}_0)\times(\mathbf{v}-\mathbf{v}_0)
```

Without a frame you get `J + [Σ m(r−r₀)] × v₀`. The spurious term vanishes only if `v₀ = 0`, or
if `r₀` is *exactly* the centre of mass of your selection, and `r₀` is normally the potential
minimum or most-bound particle, so it is not. On a halo streaming through the box at 197 km/s
this made `|J|` wrong by **33.8 %** and its direction by **4.89°**; on a second halo at
248 km/s, a published gas–DM misalignment moved from **45.0° to 21.1°** once corrected.

This applies to every velocity-derived field: `:vr_sphere`, `:vϕ_cylinder`, `:v`, `:v2`,
`:ekin`, `:lx`/`:ly`/`:lz`, the specific angular momenta, and the coordinate-dependent Mach
numbers. Mera mentions it once per session when you compute one without a frame.

!!! note "`:auto` is the frame of *your selection*"
    `vcenter=:auto` computes the mass-weighted mean velocity of exactly the particles you
    selected. For a closed, roughly symmetric halo that is what you want. For a deliberately
    lopsided selection its rest frame legitimately includes that selection's net streaming, 
    which is correct, but not the same as removing only the halo's bulk motion. Pass an
    explicit vector when you mean a specific frame.

The maps are worse than the numbers. A uniform ~200 km/s pedestal on a colour scale symmetric
about zero renders a rotation dipole as one flat colour, the structure is not faint, it is
outside the range.

## 3. Resolution is a field, not a number

On a moving mesh the cell size varies by orders of magnitude within one snapshot, so
"the resolution" is a distribution.

```julia
getvar(gas, :cellsize, :pc)                              # = volume^(1/3), unit-aware
phase(gas, :rho, :T, :cellsize; cstat=:median, cunit=:pc)  # the convergence figure
```

Take the median **of `:cellsize`**, not the cube root of a median volume. The cube root is
monotonic, so it commutes with order statistics, but an even-sized median *averages* the two
middle values, and averaging does not commute with a nonlinear map. For `V = k³, k = 1…8`:
`median(V)^(1/3) = 4.5549` against `median(V^(1/3)) = 4.5`.

!!! warning "`:cellsize` is the cube-equivalent side, papers often quote the sphere radius"
    A Voronoi cell is an irregular polyhedron with **no single size**. The only well-defined
    quantity is its volume `V = m/ρ`; every "size" is a length derived from it, and the
    conventions differ by up to 2.5×:

    | quantity | formula | × `V^(1/3)` |
    |---|---|---|
    | SPH smoothing `h` (`weighting=:sph`) | `2.5·(3V/4π)^(1/3)` | 1.551 |
    | **`:cellsize`** | `V^(1/3)`, side of the equal-volume **cube** | 1.000 |
    | `:voronoi` reach cap | `(√3/2)·V^(1/3)`, cube centre-to-corner | 0.866 |
    | sphere-equivalent **radius** | `(3V/4π)^(1/3)` | 0.620 |

    `:cellsize` is the cube side deliberately: it is what compares to a Cartesian grid spacing
    `Δx`, which is what makes `cellsize < l_cool` a meaningful test. AREPO papers frequently
    quote the **sphere-equivalent radius** instead, which is `0.62 ×` this, a 383 pc
    `:cellsize` is a 238 pc "cell radius". Check which one a published number means.

    Two AREPO-specific caveats: it is an *equivalent* size, saying nothing about shape (cells
    elongate in shear and squash in compression); and because AREPO refines to constant target
    **mass**, `cellsize ∝ ρ^(-1/3)`, so the distribution stays narrow, 400–560 pc across every
    phase in the table below, even where density spans six decades. Cell size is therefore a
    poor proxy for anything density-dependent.

See [Cosmological Units](cosmological_units.md) for why the comoving→physical conversion on this quantity is a
factor of 26 in density, and why it is worth letting Mera do it.

### Resolution against the *local* cooling length

Comparing `:cellsize` to a literature "100 pc" is weaker than comparing it to the cooling
length of the very same cell. Where the run wrote `GFM_CoolingRate` (Mera's `:coolrate`):

```julia
getvar(gas, :t_cool, :Myr)      # (ρu) / (|Λ| n_H²)
getvar(gas, :l_cool, :pc)       # c_s · t_cool, where thermal instability fragments gas
resolved = getvar(gas, :cellsize, :pc) .< getvar(gas, :l_cool, :pc)
```

`l_cool` is the scale on which thermal instability fragments gas, so `cellsize < l_cool` is the
condition for resolving it, a measurement rather than an appeal to a published number.

!!! danger "A global `mean(cellsize < l_cool)` is not the convergence criterion"
    It is dominated by hot diffuse gas, where `l_cool` is hundreds of kpc and any cell
    satisfies it trivially. Measured over one IPM box (121.8 M cells):

    | phase | cells | median `l_cool` | median cell | resolved |
    |---|---|---|---|---|
    | all | 121.8 M | 31.1 kpc | 427 pc | **88.8 %** |
    | cold, `T < 3×10⁴ K` | 42.3 M | 3.7 kpc | 556 pc | 73.2 % |
    | `T ~ 10⁴ K` | 28.4 M | 1.3 kpc | 416 pc | **65.1 %** |
    | `T ~ 10⁵ K` | 16.6 M | 10.1 kpc | 432 pc | 92.5 % |
    | WHIM, `10⁵–10⁷ K` | 63.9 M | 112.2 kpc | 415 pc | 99.5 % |
    | hot, `T > 10⁶ K` | 19.4 M | 321.7 kpc | 400 pc | 100 % |

    The 1st percentile of `l_cool` over that box is **0.17 pc**, resolved by 0.000 % of cells.

    The shattering scale is the **minimum** of `l_cool`, not its local value, and that minimum
    sits in the cold phase near `10⁴ K`. So the same run "passes" a published *resolve `l_cool`
    at `T ~ 10⁵ K`* criterion at 92.5 % and fails a *resolve the shattering scale* criterion
    outright, different claims, which a single 88.8 % conflates. **Restrict by phase, and
    report the low percentiles of `l_cool` alongside.**

!!! danger "Filter on `:coolrate .< 0`, the `Inf` sentinel does not do it for you"
    Cells with `Λ ≥ 0` are being net **heated**: they have no cooling time, and `:t_cool`
    returns `Inf` rather than a magnitude (a magnitude there is a heating time wearing a
    cooling time's label). But `Inf` makes `cellsize < l_cool` **trivially true**, so a
    convergence statistic that does not exclude them counts every heated cell as resolved.
    The sentinel is honest about the value and actively unhelpful as a filter.

    This is not a rare population. In the diffuse inter-halo medium, the medium the whole
    question is about. It is **20.4 % of cells and 46.4 % of the mass** (measured over
    121.8 M IPM cells; heated gas sits at `T ≈ 1.6×10⁴ K`, `n_H ≈ 7.6×10⁻⁵ cm⁻³`, held up by
    the UV background). Including it roughly **doubles** the apparent resolved fraction where
    it matters:

    | phase | all cells | cooling cells only |
    |---|---|---|
    | IPM overall | 88.8 % | 86.4 % |
    | cold, `T < 3×10⁴ K` | 73.2 % | **41.3 %** |
    | `T ~ 10⁴ K` | 65.1 % | **31.4 %** |

    So the honest figure for the phase where fragmentation happens is ~31 %, not 65 %:

    ```julia
    using Statistics                 # for `mean`
    cooling  = getmask(gas, :coolrate, <(0))
    resolved = getvar(gas, :cellsize, :pc) .< getvar(gas, :l_cool, :pc)
    mean(resolved[cooling])          # …and restrict by phase as well
    ```

    Negative `:coolrate` is net cooling, measured, not assumed, with **no cells exactly
    zero** on a real AREPO run.

!!! note "Quoting `l_cool` at a temperature carries a μ assumption"
    `l_cool` itself needs no mean molecular weight: `u` already encodes it, so
    `c_s = √(γ(γ−1)u)` and everything downstream is μ-free, `:t_cool` and `:l_cool` are
    bit-identical whether or not `:ne` is loaded. But *labelling* a cell by temperature is not:
    `T = (γ−1)uμm_H/k_B`, so the same `u` reads as different `T` under ionized `μ ≈ 0.6` versus
    neutral-primordial `μ ≈ 1.22`. A statement of the form "`l_cool` = 800 pc at `T = 10⁴ K`"
    is therefore μ-dependent through the label, by about 30 %. Load `:ne` when binning by
    temperature.

### Clumping, and the number papers actually quote

`C = ⟨n²⟩/⟨n⟩²` measures how much of the mass sits in how little of the volume, the standard
IGM convergence statistic, and one where two people can compute different numbers from the same
snapshot without either being wrong:

```julia
clumping(gas)                                # cell-by-cell, volume-weighted
clumping(gas; grid=13.7, grid_unit=:kpc)     # fixed grid, the published form
clumping(gas; mask=getvar(gas,:cellsize,:pc) .< 500)   # resolution-restricted
```

!!! danger "Cell-by-cell and fixed-grid C are different quantities"
    A Voronoi mesh spanning six decades in density gives enormous weight to its smallest cells;
    a fixed grid does not. Measured on one IPM box: **12 800** cell-by-cell against **2 276**
    over well-resolved cells only, a factor 5.6 from the resolution cut alone. Published
    values are almost always fixed-grid, so **quote the grid size with the number**.

Weighting matters too, and not in the obvious direction. `:mass` weighting does *not* simply
give a bigger `C`: for a two-phase medium whose mass sits overwhelmingly in the dense phase the
weighted distribution is *narrow*, so `C → 1`. Equal volumes at `n = 1` and `99` give `C = 1.96`
volume-weighted but `1.01` mass-weighted. Neither approximates the other.

## 4. Do not project the boundary particles

Two separate traps.

**Dark matter and stars are not smoothed by default.** They have no volume, so a map deposits each
particle in its pixel, which is shot noise where particles are sparse. This also holds for
`parttypes=[:stars]` or `[:dm]` if the gas stands in the same table; only a map of gas and stars
together is smoothed as a whole. `weighting=:sph` smooths them.
The smoothing length is SUBFIND's, `:subfind_hsml`, where the run wrote `SubfindHsml`, and half the
distance to the 32nd nearest neighbour for all other particles (`sph_neighbours`):

```julia
dm = getparticles(info, families=[1], vars=[:subfind_hsml])
projection(dm, :sd; weighting=:sph)      # smoothed, and mass-conserving
```

`weighting=:voronoi` does not work for them. It gives each point to the nearest cell within
`(√3/2)·V^(1/3)`, and a particle that owns no cell has no `V`.

**Low-resolution particles start on a lattice.** In the initial conditions they sit on a
regular grid, and in low-density regions they have barely moved by `z ~ 3`. Deposited pixel by pixel
they give a **moiré** pattern, an interference between the particle lattice and the pixel grid that
looks like structure. Larger pixels only change the pattern. `weighting=:sph` removes it, but then
the map shows the smoothed initial lattice, which is no structure either: a map of the low-resolution
boundary particles means nothing at any pixel size.

The DM map being empty outside the refined region is likewise expected, not a bug.

## 5. Know what `:subfind_veldisp` is

It is the local **dark matter** velocity dispersion, not the gas dispersion. Measured on one
run it tracks `GFM_WindDMVelDisp` to 0.7 % in the median over 45.9 million gas cells, and sits
around 297 km/s over a ~1.2 pkpc kernel, impossible for gas, which would shock away. Dropping
it into a σ-vs-ρ diagram silently changes the physics being plotted.

## 6. `vars=` silently omits stored columns

Passing `vars=[...]` to `getparticles` loads the columns you name, next to positions, velocities,
masses, ids and `:family`, which always come. Stored quantities you did not name, including `:mach`
and the whole `:subfind_*` family, are simply absent, with no warning.
Use [`list_fields`](@ref) on the loaded object to see what is actually available:

```julia
list_fields(gas)     # which derived fields will run, and which variant
```

## Quick checklist

1. `contamination(...)` on **every region you quote**, check `.clean`.
2. `vcenter=` on anything velocity-derived.
3. `:cellsize` for resolution; take medians of the field itself.
4. Don't trust maps of boundary particles at any pixel size.
5. `:subfind_veldisp` is dark matter.
6. Check `list_fields(obj)` before assuming a column is loaded.

## See also

- [Cosmological Units](cosmological_units.md), code vs comoving vs physical
- [AREPO](arepo_reader.md), the reader and its field mapping
- [Derived Fields](derived_fields.md), `getvar` fields and `add_field`


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/zoom_simulations
