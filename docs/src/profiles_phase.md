# Profiles & Phase Diagrams

!!! tip "Step-by-step tutorial"
    For a runnable walk-through (radial/vertical profiles, per-bin statistics, mass vs volume
    weighting, stars/gravity, profiles from 2-D maps, phase diagrams): see the
    [Profiles & phase diagrams tutorial](15_multi_Profiles_Phase.md).

`profile` and `phase` are **general weighted reductions** over any `getvar` fields: they are not
tied to projection or to a line of sight. A *profile* bins the data by one field; a *phase
diagram* is a 2D weighted histogram of two fields. They work on

* **3D data**: hydro, gravity, particles and clumps, using each type's available fields. (Gravity
  carries no `:mass`, so weight by `:volume`/`:none`; clumps expose only their stored columns,
  `:mass`, `:peak_x/y/z`, `:rho_av`, …, not derived coordinates like `:r_cylinder`.)
* **projected 2D maps**: a [`projection`](@ref) result, via `profile(m::DataMapsType, …)` /
  `phase(m::DataMapsType, …)` (the returns carry `source=:map`); see the tutorial.

Both share their work among all [threads](multi-threading/multi-threading_intro.md) of Julia: start it
with `julia -t 8`. The result is the same with any number of threads.

Over the **full data range** (the default `xrange`) the binned weights sum to the grand total, e.g.
a radial mass profile sums to the total mass. Restricting `xrange`/`edges` instead sums only the
weight **inside that range**.

![Rotation curve, enclosed-mass profile and a mass-weighted density-temperature phase diagram](assets/analysis/profiles_phase.webp)

## What you can compute

A profile is configurable along a few **independent** axes: mix and match freely.

**Data source**: 3-D data (`profile(obj, …)`) or a projected 2-D map (`profile(m::DataMapsType, …)`).

**Per-bin reduction**: with a `yvar`, every bin returns *all* of these at once:

| reduction | field(s) | notes |
|---|---|---|
| count / summed weight | `count`, `sum`, `sumw2` | always returned; `sum` = Σweight (the mass/volume/… profile) |
| weighted mean | `mean` | |
| standard deviation | `std` | weight-weighted |
| standard error of the mean | `sem`, `neff` | `sem = std/√neff` (Kish effective sample size), for independent values, [not for cells](#How-well-is-a-mean-known?) |
| median & **percentiles** | `median`, `quantiles`, `qlevels` | weighted; set the levels via `quantiles=[…]` |
| **extrema** | `min`, `max` | |
| **shape moments** | `skewness`, `kurtosis` | weighted; `kurtosis` is **excess** (0 for a Gaussian) |
| custom | `custom` | `statistic = f(yview, wview)` (or `f(yview)`) |

**Weighting**: `weight = :mass` · `:volume` (grid only) · `:none` (equal cells) · any field. (Should
be non-negative.) `sum`, `cumsum` and `density` are in code units; `weight_unit=:Msol` gives the mass
per bin in solar masses, and without a `yvar` `unit=:Msol` does the same.
**Binning**: `nbins` + `xrange` + `scale=:linear`/`:log`/**`:equal`** (quantile-spaced *adaptive*
bins, ~equal count per bin, robust for sparse outer radii / noisy data), or explicit `edges=[…]`.
`:log` is **base 10**, not natural log: the edges are `10 .^ range(log10(lo), log10(hi), …)`, so a
`binsize` under `:log` is a dimensionless **dex** step (0.1 = ten bins per decade). The same holds
for `xscale`/`yscale`/`zscale` in `phase` and `profile3d`. Values ≤ 0 have no log bin and are
dropped with a warning.
**Reference point**: `center` in `center_unit` (e.g. `center=[24,24,24], center_unit=:kpc`); the
binning-axis unit is `xunit`, **not** `center_unit` (the axis can be any quantity). `range_unit` is
a back-compat alias of `center_unit`.

**One-line transforms** (opt-in):

| want | kwarg | adds |
|---|---|---|
| physical density ρ(r) / Σ(R) | `geometry=:spherical` / `:cylindrical` | `shell_volume`, `density` |
| **cumulative** / enclosed M(<r) | `cumulative=:forward` / `:reverse` | `cumsum`, `cumcount` |
| normalized histogram (fractions / **PDF**) | `normalize=:sum` / `:pdf` | `fraction`, `pdf` |
| **error of the mean, realistic for cells** | `parts=2` | `mean_err`, `nparts` |
| **bootstrap uncertainties**, for independent values | `bootstrap=N` (`ci=:percentile`/`:basic`/`:bca`) | `mean_ci`, `median_ci` (`nbins×2`), `median_se` |
| **several fields in one pass** | `yvar = [:a, :b]` | `fields[:a]`, `fields[:b]`, `yvars` |

**Normalizations: fractions, PDFs & density PDFs.** With no `yvar`, the binned `sum` is a histogram
of `weight`; `normalize=:sum` → `fraction = sum/Σsum` (bins add to 1); `normalize=:pdf` →
`pdf = fraction/Δedge` (a true probability density, ∫ = 1, bin-width independent). The classic case is
the **density PDF**, bin *by* `:rho` and normalize; `weight=:mass` vs `:volume` give the mass- vs
volume-weighted ρ-PDF. The same `normalize=:pdf` makes a 2-D PDF in `phase` and a 3-D PDF in
`profile3d`. *(Worked, plotted example: tutorial §3.)*

**Bin widths by count, physical size, or population.** Set bins by **count** (`nbins`+`xrange`),
**physical width** (`binsize`), or explicit `edges`:

| you want | pass | note |
|---|---|---|
| `n` bins over a range | `nbins=40, xrange=(0,20)` | default |
| a fixed width Δ (in `xunit`) | `binsize=0.5` | e.g. 0.5-kpc radial bins; overrides `nbins` |
| a width with its own unit | `binsize=(500,:pc)` | converted to `xunit`; final bin may be short (keeps the top edge) |
| a fixed **dex** step (log) | `scale=:log, binsize=0.25` | log10-spaced; `binsize` is a dimensionless dex step |
| ~equal points per bin | `scale=:equal` | quantile-spaced adaptive bins (no `binsize`) |
| exact edges | `edges=[…]` | in `xunit`; wins over everything |

(`phase`/`profile3d` take per-axis `xbinsize`/`ybinsize`/`zbinsize`.)

### How well is a mean known?

`bootstrap` takes every row as an independent measurement. That is fine for clumps. Neighbouring cells are not
independent: they hold almost the same gas, and a finer grid has more cells but does not measure more. `sem`
assumes in addition that the weight has nothing to do with the value. From Mera 1.16 on, `parts=2` gives an
error that needs neither assumption:

```julia
p = profile(gas, :r_sphere, :T; nbins=20, xunit=:kpc, unit=:K, parts=2)
p.mean_err      # the error of each mean
p.nparts        # how many parts have data in the bin
```

This divides the region into 2 x 2 x 2 parts. How much the mean of a bin differs between them gives its error.
Here is all the gas of the [test simulation](test_simulations.md) `cosmo3d` in one bin:

| quantity, weight | `mean` | `sem` | `mean_err` with `parts=2` |
|---|---|---|---|
| density, by volume | 0.1417 | 0.0012 | 0.0103 |
| density, by mass | 0.529 | 0.016 | 0.216 |
| temperature, by mass, code units | 8.41e-6 | 0.29e-6 | 5.26e-6 |

Here `sem` is 8 to 18 times too small. It can also be too large: hot gas is thin and has little mass, and for the
temperature by mass of the galaxy in the [tutorial](15_multi_Profiles_Phase.md) `sem` is four times `mean_err`.

* **Make the parts larger than the structures in the data.** Smaller parts are not independent either, and the
  error from them is too small. Compare `parts=2`, `3` and `4`: the errors should be similar.
* **The error is uncertain itself**, by about a quarter with 8 parts and by 40 % with 4 parts. With fewer than
  4 parts in a bin, `mean_err` is `NaN`. Bins along an axis of the box, as with `xvar=:z`, lie in only 4 of the 8 parts.
* **For a disc** take `parts=(4, 4, 1)`, one number for each axis, so that every part holds both of its sides.
  Gas that falls onto the disc comes from above and from below. This is an order in the flow and says nothing
  about how well the mean is known, but a cut along the middle plane would count it as an error.
* **Data with a symmetry**, such as the radiation of a single star in the middle of the box, have parts that are
  copies of each other. `mean_err` is then nearly zero and says nothing.
* **Divided is the extent of the data in the bins**, after `mask` and `xrange`. A whole box gives its octants. A
  cell belongs to the part that holds its middle.
* **A mean of all the data** is a profile with one bin: `profile(gas, :rho, :T; nbins=1, parts=2)`.
  [`wstat`](@ref) gets numbers without their places, so it cannot give this error.
* **For a map** `parts=4` divides the image into 4 x 4 parts. Neighbouring pixels are not independent either.
* **Over many snapshots**, `profiletimeseries` with `field=:mean_err` and `parts=2` collects the errors.
* There is no such error for the median.

The formula is in [How Quantities Are Computed](computation_reference.md#Binned-reductions:-profile,-phase,-profile3d).

### Result fields: quick reference

What a `profile` returns (a `NamedTuple`; only the relevant fields are present):

| field(s) | shape | when |
|---|---|---|
| `x`, `edges`, `count`, `sum`, `sumw2` | `nbins` (`edges`: `nbins+1`) | **always** (`sum` = Σweight) |
| `mean`, `std`, `var`, `sem`, `neff`, `min`, `max`, `median`, `skewness`, `kurtosis` | `nbins` | with a `yvar` |
| `quantiles`, `qlevels` | `nbins×nq`, `nq` | with a `yvar` |
| `shell_volume`, `density` | `nbins` | `geometry=:spherical`/`:cylindrical` |
| `cumsum`, `cumcount` | `nbins` | `cumulative=:forward`/`:reverse` |
| `fraction` (`+ pdf`) | `nbins` | `normalize=:sum` (`:pdf`) |
| `mean_err`, `nparts`, and the setting `parts` | `nbins` | `parts=2` |
| `mean_ci`, `median_ci`, `median_se`, `ci_level`, `ci_method`, `nboot` | `nbins×2` / `nbins` | `bootstrap=N` |
| `custom` | `nbins` | `statistic=f` |
| `fields[:name]`, `yvars` | per field | vector `yvar` (each field nests the per-bin stats above) |
| `weight`, `weight_unit`, `xvar`, `yvar`, `xunit`, `unit`, `source` | | provenance (`weight=:vector` for a raw-vector weight) |

### Choosing the tool

| tool | bins | output | per-bin value | typical use |
|---|---|---|---|---|
| `profile(obj, x[, y])` | 1 | `nbins` | Σweight, or stats of `y` | radial ρ(r), rotation curve, ⟨T⟩(r), PDFs |
| `phase(obj, x, y[, c])` | 2 | `nbins²` (`H`) | joint Σweight; `cstat` of `c` | ρ-T diagram, joint PDF |
| `profile3d(obj, x, y, z[, c])` | 3 | `nbins³` (`H`) | joint Σweight; `cstat` of `c` | ρ-T-Z cube; marginal ≡ `phase` |
| `velocitydispersion(obj)` | 1 (radius) | `nbins` | `σ_R`, `σ_ϕ`, `σ_z` and the total σ | kinematic dispersion profile |
| `profiletimeseries(loadfn, outs, …)` | 1 × snapshots | `nbins×nsnap` | a profile per snapshot | radius-vs-time evolution |

!!! note "Conditional vs joint, `profile` vs `phase`"
    `profile(gas, :rho, :T)` is the **conditional** ⟨T⟩(ρ), one curve, the mean of `T` *given* ρ.
    `phase(gas, :rho, :T)` is the **joint** distribution `H[ρ,T]`. They agree at the margin:
    `sum(phase.H, dims=2)` equals `profile(gas, :rho).sum` on the same x-edges.

### Velocity dispersion

The per-bin `std` of a velocity *component* is already its **rest-frame** kinematic dispersion
(weighted variance about the per-bin mean, net rotation/streaming does **not** inflate it), so
`profile(gas, :r_cylinder, :vz).std` is `σ_z(R)`, `profile(gas, :r_cylinder, :vϕ_cylinder).std` is
`σ_ϕ(R)`, and so on. [`velocitydispersion`](@ref) is a convenience wrapper that returns `σ_R`, `σ_ϕ`
and `σ_z` (cylindrical by default) and the total `σ = √(σ_R² + σ_ϕ² + σ_z²)` in one call.
*(Worked example: the tutorial's "More features" section.)*

#### Turbulent ⊕ thermal = total line width

The σ above is the **turbulent** (bulk) motion only. The width a spectrograph actually measures also
includes the gas **thermal** motion. Pass `thermal=true` (with `mu`, the tracer mean molecular weight
in H-atom masses: `2.33` molecular, `1.0` atomic, `0.6` ionized) to also get, per bin, the 1-D
turbulent `sigma_turb_1d = √(Σσ_i²/n)`, the thermal speed `sigma_thermal = √(k_B⟨T⟩/(μ m_H))`, the
**total** `sigma_total = √(sigma_turb_1d² + sigma_thermal²)`, and the turbulent Mach number
`mach = sigma_turb_1d/⟨c_s⟩`:

```julia
vt = velocitydispersion(gas; thermal=true, mu=2.33, nbins=20, xrange=(0,18), center=[:bc], center_unit=:kpc)
vt.sigma_total      # √(turbulent² + thermal²)  [km/s]
vt.mach             # σ_turb,1D / c_s
```

#### Local (patch-de-streamed) dispersion: [`localdispersion`](@ref)

`velocitydispersion` removes the mean per *radial bin*, so a velocity gradient across a wide annulus
(shear, spiral streaming) leaks into "turbulence". [`localdispersion`](@ref) instead tiles the (x, y)
plane into square `patchsize` patches and removes the **per-patch** mean velocity, the TIGRESS/SILCC
way to isolate turbulence below a chosen length scale. Restrict the input first (e.g. [`shellregion`](@ref)
to an annulus), it returns aggregate scalars over the supplied region, with the turbulent/thermal/total
σ, Mach, anisotropy, and the patch-to-patch percentile spread (usable as error bars):

```julia
solar = shellregion(gas, :cylinder, radius=[7,9], height=2, center=[:bc], range_unit=:kpc)
ld = localdispersion(solar; patchsize=[500,:pc], thermal=true, mu=2.33)
ld.sigma_total, ld.mach, ld.anisotropy, ld.sigma_total_q   # scalars + (16,50,84)% patch spread
```

!!! note "A rotation curve carries a sign"
    The binned mean azimuthal velocity, `profile(gas, :r_cylinder, :vϕ_cylinder)`, keeps the disk's
    **rotation sense**, so it can be **negative** (this galaxy's `⟨v_ϕ⟩` ≈ −230…−100 km/s). Plot
    `abs.(mean)` if you want a positive curve. For the curve set by the mass rather than by the gas
    motion, take it from the solved gravity field: `v = √(R·|a_R|)` with
    `getvar(grav, :ar_cylinder)`, which needs no assumption about how the mass is arranged.

## Profiles from 2-D maps

`profile(m::DataMapsType, var; xvar=:r, …)` bins the pixels of a [`projection`](@ref) result: a
surface-brightness Σ(R), a column-weighted `vlos(R)` (`weight=:sd`), a σlos(R), or any map vs any map.
It works for axis-aligned **and off-axis** maps: `xvar=:r` measures radius from the **`center` of the
map** (where its `cextent` is zero), so the profile is centred for asymmetric FOVs and off-axis views
too; pass `center=[cx,cy]` (camera-plane, in `center_unit`) to offset it.
*(Worked examples, including off-axis: the tutorial's "More features" section.)*

These are box-axis / camera-independent reductions; for line-of-sight distributions (per-pixel
spectra, velocity cubes) see the [Off-axis Projection](06_offaxis_Projection.md) guide.

## API

```@docs; canonical=false
profile
phase
profile3d
velocitydispersion
localdispersion
profiletimeseries
getparticlemask
```
