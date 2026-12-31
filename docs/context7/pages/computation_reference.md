# How Quantities Are Computed

This page documents the **exact formulas** behind Mera's derived quantities and aggregate
statistics, for transparency and reproducibility. Every formula here is transcribed directly from
the implementation; the code lives in `src/functions/getvar/getvar_hydro.jl`,
`getvar_gravity.jl` and `src/functions/basic_calc.jl`. For the *machine-readable* dependency graph
(which raw variables each derived field needs) and the `add_field` extension API, see
[Derived Fields & `add_field`](derived_fields.md).

To follow a formula into the source code, or to ask how the code treats a case this page does not
cover, [DeepWiki](https://deepwiki.com/ManuelBehrendt/Mera.jl) explains Mera's code and answers questions about it. An AI writes it
from the code and nobody reviews it, so where the two differ, this page and the code are right.

!!! note "Code units in, physical units out"
    Each derived quantity is computed in **code units** and then multiplied by a single
    `selected_unit` scale factor (`info.scale.<unit>`) when you request a unit, e.g.
    `getvar(gas, :T, :K)`. The formulas below are written in the natural variables (ρ, p, …);
    the unit conversion is the final multiply. `:SI` and `:cgs` stand for the unit of each quantity
    in that system: `getvar(gas, :p, :SI)` is the same as `getvar(gas, :p, :Pa)`.

## Which data to load

Each section is marked with the data object(s) the quantity is defined on: load that type from the
same `info` (`getinfo`) and call `getvar` on it:

| Loader | Object | Provides |
|---|---|---|
| `gethydro(info)` | gas cells | density/pressure/velocity (+ magnetic, passive scalars) → thermodynamics, Mach, Jeans, RT ionization |
| `getgravity(info)` | gravity cells | potential ``\phi`` and acceleration ``\mathbf a`` → gravity quantities |
| `getparticles(info)` | particles (stars/DM) | particle mass/velocity/age → velocities, angular momentum, SFR |
| `getclumps(info)` | clump catalogue | clump positions/mass/velocity |
| `getrt(info)` | RT photon fields | photon density & flux per group (`:Np`, `:Fx…`, `:Gamma_HI`, …) |

**Multi-type names.** Geometry (`:x/:y/:z`, `:r_cylinder`, `:r_sphere`, `:ϕ`), velocities
(`:v`, `:vr_cylinder`, …), angular momentum (`:hx`, `:lz`, …) and `:ekin` share one name across
**hydro, particles and clumps** (Julia dispatches on the object). `:cellsize` is AMR-only
(hydro/gravity/RT). `:volume` is defined for those too, and additionally on **GADGET/AREPO gas
particles**, where the reader stores ``V = m/\rho`` per particle, so volume weighting works on
that family as well. The **RT ionization** quantities
(`:xHII`, `:mu`, `:T_rt`, `:n_*`, …) are passive **hydro** scalars: request them on `gethydro` of an
RT run, whereas the photon-group fields live on the `getrt` object.

## Thermodynamics

*Data: **hydro** (`gethydro`), needs `:rho`, `:p`. (`:ekin`/`:mass` are also defined on particles
and clumps. GADGET/AREPO gas particles carry their own thermodynamics from `:u`, see
[below](#Gas-particle-thermodynamics-(GADGET/AREPO-family)).)*

| Quantity | Symbol | Formula |
|---|---|---|
| Temperature | `:T` | ``T = (p/\rho)\cdot\texttt{scale.T\_mu}\cdot\mu`` (constant ``\mu = 1/X \approx 1.32``; on an RT run ``\mu`` per cell) |
| Sound speed | `:cs` | ``c_s = \sqrt{\gamma\, p/\rho}`` |
| Kinetic energy | `:ekin` | ``E_\mathrm{kin} = \tfrac12\, m\, v^2`` |
| Thermal energy | `:etherm` | ``E_\mathrm{therm} = p\, V/(\gamma-1)`` |

- **Temperature** `:T` ``= (p/\rho)\cdot s_K``. The `:K` unit scale already folds in a **constant
  mean molecular weight**: ``s_K = \tfrac{m_H}{k_B}\big(\tfrac{\mathrm{unit}_l}{\mathrm{unit}_t}\big)^2\,\mu``
  with ``\mu = 1/X = 1/0.76 \approx 1.32``, the neutral-primordial value from RAMSES
  `cooling_module.f90` (hydrogen mass fraction ``X=0.76``). So `:T` *is* a physical temperature, but
  it assumes **neutral** gas everywhere. The raw "temperature per μ" (RAMSES ``T/\mu``) is the
  separate scale `scale.T_mu` ``= \tfrac{m_H}{k_B}(\mathrm{unit}_l/\mathrm{unit}_t)^2``, i.e. the
  assumed ``\mu`` is exactly `scale.K/scale.T_mu`. In ionized gas the true ``\mu`` falls to
  ``\approx 0.6``, so on a run that does not track the ionization `:T` overestimates ``T`` by up to
  ``\sim\!2\times`` there.
- **On an RT run** Mera uses what the run tracks. `:T` takes ``\mu`` per cell from the stored
  ionization fractions (see **Mean molecular weight & RT temperature** below), and `getinfo` takes the
  hydrogen and helium mass fractions ``X, Y`` from the run's RT header (`info_rt_NNNNN.txt`), so
  `:nH` and the constant ``\mu = 1/X`` match the run. A pure-hydrogen run (``X = 1``) gets
  ``n_H = \rho/m_H``, not ``0.76\,\rho/m_H``. [`setcomposition!`](@ref) still overrides ``X`` and the
  constant ``\mu``.
- **Sound speed** `:cs` is adiabatic, with ``\gamma`` taken from `info.gamma` (typically 5/3).
- **Kinetic energy** `:ekin` is *bulk* motion only, with ``v^2 = v_x^2+v_y^2+v_z^2``; it does
  **not** include thermal/random energy (that is `:etherm`).
- **Thermal energy** `:etherm` is the internal energy of an ideal gas in the cell, with the
  ``\gamma`` of the run. For ``\gamma = 5/3`` this is ``\tfrac32\,p\,V``. An isothermal run
  (``\gamma = 1``) has no thermal energy of its own, so `:etherm` is an error there.
  **Up to Mera 1.12 `:etherm` was ``p\,V``**, which is 1.5 times too small for ``\gamma = 5/3`` and
  2.5 times for ``\gamma = 1.4``. [`clumpfind`](@ref) counts the thermal motion as
  ``\tfrac32\,p\,V`` for every ``\gamma``, the thermal term of the virial theorem.

!!! note "The adiabatic index γ is a single global value"
    ``\gamma`` is read **once** from the RAMSES output header (the `gamma` of the `&hydro_params`
    namelist, usually ``5/3``) and stored as the scalar `info.gamma`. Every quantity that uses it,
    `:cs` and the whole entropy family, applies that **same** ``\gamma`` to **every cell**. It is
    *not* varied per cell or per gas phase, and RT does not change it: this mirrors RAMSES's own data
    model, where one global adiabatic index is carried and the thermal/ionization state lives in the
    pressure and the cooling, not in a spatially varying ``\gamma``. (A polytropic star-formation
    pressure floor, if the run uses one, is already baked into the stored pressure ``p``: it does not
    make ``\gamma`` a per-cell field.) So `:cs` and entropy are exact for a constant-``\gamma`` run and
    assume that single value otherwise.

### Entropy family

With ``k_B`` Boltzmann's constant, ``m_u`` the atomic mass unit and ``\gamma`` the adiabatic index:

| Quantity | Formula |
|---|---|
| Specific entropy `:entropy_specific` | ``s = \dfrac{k_B}{m_u\,(\gamma-1)}\,\ln\!\big(p/\rho^{\gamma}\big)`` |
| Entropy index `:entropy_index` | ``K = p/\rho^{\gamma}`` (dimensionless) |
| Entropy density `:entropy_density` | ``s_V = \rho\, s`` |
| Entropy per particle `:entropy_per_particle` | ``s_p = s\, m_u`` |
| Total entropy `:entropy_total` | ``S = s\, m`` |

### Gas particle thermodynamics (GADGET/AREPO family)

*Data: **particles** (`getparticles`) on a GADGET or AREPO gas snapshot, needs the
specific internal energy `:u`. Requesting these without `:u` raises an `ArgumentError`.*

!!! note "The physics ships, the reader does not"
    These quantities are part of every release, because Mera's analysis layer is code-blind. What
    is not in a 1.x release is the **reader** for those snapshots: that is on the `multicode`
    branch. See [Other Simulation Codes](other_codes.md).

These codes store gas as particles rather than AMR cells, so the thermodynamics is computed
from ``u`` instead of ``p/\rho``, with ``\gamma`` taken from `info.gamma` (typically 5/3). The
formulas differ from the hydro table above, in particular ``\mu`` is **not** the constant 1.32 used
for RAMSES:

| Quantity | Symbol | Formula |
|---|---|---|
| Temperature | `:T` | ``T = (\gamma-1)\,u\,\mu\,m_H/k_B``, with ``\mu = \dfrac{4}{1+3X_H+4X_H\,n_e}`` |
| Pressure | `:p` | ``p = (\gamma-1)\,\rho\,u`` |
| Sound speed | `:cs` | ``c_s = \sqrt{\gamma(\gamma-1)\,u}`` |
| Volume | `:volume` | ``V = m/\rho`` (stored per particle by the reader) |
| Thermal energy | `:etherm` | ``E_\mathrm{therm} = m\,u`` |

An isothermal run (``\gamma = 1``) keeps the square of its sound speed in ``u``. There
``p = \rho\,u``, ``c_s = \sqrt{u}`` and ``T = u\,\mu\,m_H/k_B``, and `:etherm` is an error.

``X_H = 0.76``. The electron abundance ``n_e`` comes from the `:ne` column when the snapshot
carries one; without it Mera falls back to neutral primordial gas, ``\mu = 4/(1+3X_H) \approx
1.22``. **If you are writing a methods section for an AREPO analysis, cite
this ``\mu``, not the RAMSES constant above.**

The magnetic quantities in [Magnetic quantities](#Magnetic-quantities) apply unchanged to
these gas particles when the snapshot carries `:bx`/`:by`/`:bz` (AREPO/TNG MHD): the columns
follow the same code convention as RAMSES-MHD, so the formulas carry over verbatim.

## The two `center` arguments

Everything with a radius, an azimuth or an axis in it is measured **about an origin**, and Mera
has two separate `center` keywords that are easy to confuse.

| | what it does | where it appears |
|---|---|---|
| **Region `center`** | *places a shape*: where the sphere sits, where the cylinder's axis runs | `sphere(10; center=…)`, `subregion(gas, :sphere; center=…)`, `shellregion` |
| **`getvar` `center`** | *sets the coordinate origin* the derived quantity is measured about | `getvar(gas, :vϕ_cylinder; center=…)`, and `projection`, which passes its own `center` through to `getvar` |

They are independent arguments, a region placed at one point can perfectly well be asked for
quantities measured about another, and **they default differently**, for historical reasons:

| Default `center` | Functions |
|---|---|
| **box corner**, `[0., 0., 0.]` | `getvar`, `projection`, the loaders (`gethydro`, …), the classic symbol `subregion`/`shellregion`, `covering_grid`, `timeseries` |
| **box centre**, `[:bc]` | the region values (`sphere`, `cuboid`, `cylinder`, the shells), `profile`, `profile3d`, `phase`, `velocitydispersion`, `localdispersion`, `angmom`, `rotation_sequence`, `getmovie`, `gridoverlay`, `volumeorbit` |
| **centre of mass**, `:com` | `face_on`, `edge_on` |

The rule of thumb: **pass `center` explicitly whenever a quantity's name contains a geometry**,
and pass the same origin you gave the region.

**Why the corner default is kept.** For absolute positions, `:x`, `:y`, `:z`, the corner is the
*right* origin: it returns the simulation's own coordinates. Changing that default would silently
shift every existing script's positions by half a box. The same argument applies to `:cuboid`,
whose ranges are absolute box coordinates.

**What happens if you forget.** Nothing is refused, because every origin is a well-defined one,
you get a plausible number rather than an error. Mera therefore *says so*, once per session:

- asking for a frame-relative quantity (`:r_sphere`, `:r_cylinder`, `:ϕ`, and the
  `v*`/`a*`/`l*`/`mach_*` sphere- and cylinder-frame families) about the corner prints a
  `[Mera] Hint:` once per quantity;
- placing a distance-based region (`:sphere`, `:cylinder`, either shell) at the corner prints one
  once per shape: that region is valid, but only the part inside the box is kept, so a
  corner-placed sphere keeps an octant.

Absolute positions and `:cuboid` never trigger it. `verbose(false)` silences the reminders along with
every other Mera message.

## Velocities & geometry

*Data: **hydro** or **particles** (velocities); the geometry names `:r_cylinder`, `:r_sphere`, `:ϕ`, `:x/:y/:z` also work on gravity, RT and clumps.*

Positions ``x,y,z`` are **relative to `center`** (pass `center=[:bc]` for the box centre; see
[The two `center` arguments](#The-two-center-arguments) above for why the default is the corner).
Components that divide by a radius are set to **0** where that radius is zero (on axis / at the
centre), rather than returning `NaN`.

Cylindrical and spherical quantities are measured about the **z axis** through `center`. With
`direction=:x` or `:y`, `getvar` takes another axis of the box: for `:x` the formulas below read
``y, z, x`` in place of ``x, y, z``, for `:y` they read ``z, x, y``, so a rotation keeps its sense. In a
`projection`, `direction` only sets the view, and `:vϕ_cylinder` stays a rotation about z.

| Quantity | Formula |
|---|---|
| Speed `:v` | ``v = \sqrt{v_x^2+v_y^2+v_z^2}`` |
| Cyl. radius `:r_cylinder` | ``r_\mathrm{cyl} = \sqrt{x^2+y^2}`` |
| Sph. radius `:r_sphere` | ``r_\mathrm{sph} = \sqrt{x^2+y^2+z^2}`` |
| Azimuth `:ϕ` | ``\phi = \operatorname{atan}(y,x)`` |
| Cyl. radial velocity `:vr_cylinder` | ``v_{r,\mathrm{cyl}} = \dfrac{x\,v_x + y\,v_y}{\sqrt{x^2+y^2}}`` |
| Cyl. azimuthal velocity `:vϕ_cylinder` | ``v_{\phi,\mathrm{cyl}} = \dfrac{x\,v_y - y\,v_x}{\sqrt{x^2+y^2}}`` |
| Sph. radial velocity `:vr_sphere` | ``v_{r,\mathrm{sph}} = \dfrac{x\,v_x + y\,v_y + z\,v_z}{\sqrt{x^2+y^2+z^2}}`` |
| Sph. polar velocity `:vθ_sphere` | ``v_{\theta,\mathrm{sph}} = \dfrac{z\,(x\,v_x + y\,v_y) - (x^2+y^2)\,v_z}{\sqrt{x^2+y^2+z^2}\,\sqrt{x^2+y^2}}`` |
| Sph. azimuthal velocity `:vϕ_sphere` | ``v_{\phi,\mathrm{sph}} = \dfrac{x\,v_y - y\,v_x}{\sqrt{x^2+y^2}}`` |

(The acceleration components `:ar_cylinder`, `:aϕ_cylinder`, `:ar_sphere`, `:aθ_sphere`,
`:aϕ_sphere` and the magnitude `:a_magnitude` use the identical projections with ``\mathbf a``
in place of ``\mathbf v``; see the **Gravity** section below.)

## Angular momentum

*Data: **hydro** or **particles**, needs mass + velocity + position.*

Specific angular momentum ``\mathbf h = \mathbf r \times \mathbf v`` (per unit mass), and the
total ``\mathbf L = m\,\mathbf h``:

| Quantity | Formula |
|---|---|
| `:hx` | ``h_x = y\,v_z - z\,v_y`` |
| `:hy` | ``h_y = z\,v_x - x\,v_z`` |
| `:hz` | ``h_z = x\,v_y - y\,v_x`` |
| `:h` | ``h = \sqrt{h_x^2+h_y^2+h_z^2}`` |
| `:lx`, `:ly`, `:lz` | ``L_i = m\,h_i`` |
| `:l` | ``L = m\,h`` |

The cylindrical/spherical angular-momentum components follow the same pattern (mass × the
corresponding specific component).

## Mach numbers

*Data: **hydro**. The magnetosonic Mach numbers (`:mach_alfven`, `:mach_fast`, `:mach_slow`) need an
**MHD run**. RAMSES stores the field as 6 constrained-transport faces (`:b{x,y,z}_left/right`); Mera
detects MHD from the `hydro_file_descriptor` (any descriptor version), names the variables canonically
(`:rho/:vx/:vy/:vz/:p` at their true indices), and derives the cell-centred components
`:bx,:by,:bz = ½(B_left + B_right)`. The Alfvén speed is `vₐ = |B|/√(4πρ)` (Gaussian-CGS).*

| Quantity | Formula |
|---|---|
| Thermal Mach `:mach` | ``\mathcal{M} = v/c_s`` (components `:machx,:machy,:machz` use ``v_i/c_s``) |
| Alfvén Mach `:mach_alfven` | ``\mathcal{M}_A = v/v_A``, with ``v_A = \dfrac{\lvert\mathbf B\rvert}{\sqrt{4\pi\rho}}`` |
| Fast magnetosonic `:mach_fast` | ``\mathcal{M}_f = v/v_f``, with ``v_f = \sqrt{c_s^2 + v_A^2}`` |
| Slow magnetosonic `:mach_slow` | ``\mathcal{M}_s = v/v_s``, with ``v_s = \dfrac{c_s\,v_A}{\sqrt{c_s^2 + v_A^2}}`` (isotropic approximation) |

The magnetosonic numbers require an MHD run with `:bx,:by,:bz`; the magnetic field is taken in
RAMSES code units and converted to Gaussian-CGS internally (hence the ``4\pi``). They error if the
field components are absent.

## Magnetic quantities

*Data: **hydro** (MHD). Built from the cell-centred field ``\mathbf B = (B_x,B_y,B_z)``. **Code-unit
convention:** RAMSES-MHD absorbs the Gaussian ``4\pi`` into the field, so in code units the magnetic
pressure is ``P_\mathrm{mag} = B^2/2`` and the Alfvén speed is ``v_A = \lvert\mathbf B\rvert/\sqrt{\rho}``; the
factor reappears only in the physical-unit conversion ``B_\mathrm{phys}[\mathrm{G}] = B_\mathrm{code}\cdot\texttt{scale.Gauss}``,
``\texttt{scale.Gauss} = \sqrt{4\pi\,\rho_0 v_0^2}``. No new unit type is required.*

| Quantity | Formula | Units |
|---|---|---|
| Field magnitude `:bmag` | ``\lvert\mathbf B\rvert = \sqrt{B_x^2+B_y^2+B_z^2}`` | `:Gauss`, `:muG`, `:microG`, `:nG`, `:Tesla` |
| Magnetic pressure `:pmag` | ``P_\mathrm{mag} = \dfrac{B^2}{8\pi}`` (``=B^2/2`` in code units) | `:Ba`, `:g_cm_s2` |
| Plasma beta `:beta` | ``\beta = \dfrac{P_\mathrm{thermal}}{P_\mathrm{mag}}`` | dimensionless |
| Alfvén speed `:v_alfven` | ``v_A = \dfrac{\lvert\mathbf B\rvert}{\sqrt{4\pi\rho}}`` (``=\lvert\mathbf B\rvert/\sqrt{\rho}`` in code units) | `:km_s`, `:cm_s` |
| Magnetic energy `:e_magnetic` | ``E_\mathrm{mag} = P_\mathrm{mag}\cdot V_\mathrm{cell}`` | `:erg` |

All five reuse existing unit scales, magnetic-field strengths (`:Gauss`/`:muG`/`:microG`/`:nG`/`:Tesla`),
pressure (`:Ba`/`:g_cm_s2`), velocity (`:km_s`/`:cm_s`) and energy (`:erg`), so introducing MHD
analysis needed essentially **no new units**. The quantities require an MHD run and error if the field
components are absent. (`:nG`, nanogauss = `scale.Gauss·10⁹`, is the one unit added, via a versioned
`ScalesType003` so pre-existing mera files still load.)

## Jeans & collapse

*Data: **hydro**, needs `:cs` (`:p`) and `:rho`.*

With ``G`` the gravitational constant (`info.constants.G`), ``\Delta x`` the cell size and ``m``
the cell mass:

| Quantity | Formula |
|---|---|
| Jeans length `:jeanslength` | ``\lambda_J = c_s\,\sqrt{\dfrac{3\pi}{32\,G\,\rho}}`` |
| Jeans mass `:jeansmass` | ``M_J = \dfrac{4\pi}{3}\,\Big(\dfrac{\lambda_J}{2}\Big)^3\,\rho`` |
| Jeans number `:jeansnumber` | ``N_J = \lambda_J/\Delta x`` |
| Isothermal Jeans length `:jeanslength_iso` | ``\lambda_{J,\mathrm{iso}} = \sqrt{\dfrac{\pi\,c_\mathrm{iso}^2}{G\,\rho}}``, ``c_\mathrm{iso}^2 = P/\rho`` |
| Adiabatic Jeans length `:jeanslength_ad` | ``\lambda_{J,\mathrm{ad}} = \sqrt{\dfrac{\pi\,\gamma P/\rho}{G\,\rho}} = \sqrt{\gamma}\,\lambda_{J,\mathrm{iso}}`` |
| Cells per Jeans length `:jeansnumber_iso`, `:jeansnumber_ad` | ``N_J = \lambda_{J,\mathrm{iso}}/\Delta x``, ``\lambda_{J,\mathrm{ad}}/\Delta x`` |
| Truelove Jeans number `:jeansnumber_truelove` | ``J = \Delta x/\lambda_{J,\mathrm{iso}}`` (Truelove et al. 1997: ``J \le 1/4``) |
| Free-fall time `:freefall_time` | ``t_\mathrm{ff} = \sqrt{\dfrac{3\pi}{32\,G\,\rho}}`` (any time unit: `getvar(gas,:freefall_time,:Myr)`) |
| Local virial parameter `:virial_parameter_local` | ``\alpha_\mathrm{vir} = \dfrac{5\,c_s^2\,\Delta x}{G\,m}`` |

!!! note "Jeans convention"
    ``\lambda_J`` is one of several Jeans-length conventions in the literature; factors of order
    unity differ between them. `:jeansmass` and `:jeansnumber` are derived from this ``\lambda_J``.
    It equals the sound-crossing distance in one free-fall time and is ``\sqrt{3\gamma/32}``
    (≈ 0.40 for ``\gamma = 5/3``) times ``\lambda_{J,\mathrm{iso}}``.
    For refinement studies use `:jeanslength_iso` / `:jeansnumber_iso`, which match the
    RAMSES `jeans_refine` criterion (refine where ``N_J\,\Delta x \ge \lambda_{J,\mathrm{iso}}``),
    and `:jeansnumber_truelove`, which is the *inverse* quantity ``J = 1/N_J``.
    In a cosmological run RAMSES evaluates the same ``\lambda_{J,\mathrm{iso}}`` in its code units, with
    ``G`` fixed by its cosmological unit system; Mera uses the physical ``G``. The two differ by a
    constant factor close to one (1.0014 on the `yt_cosmo` test run), the same for every cell.
    The local virial parameter uses ``R\approx\Delta x`` (a cell-scale stability estimate).

!!! tip "Star-formation efficiency"
    [`depletion_time`](@ref) combines the gas mass with a star-formation rate to give the depletion
    time ``t_\mathrm{depl}=M_\mathrm{gas}/\mathrm{SFR}``, the mass-weighted ``\langle t_\mathrm{ff}\rangle``,
    and the efficiency per free-fall time ``\varepsilon_\mathrm{ff}=\mathrm{SFR}\cdot\langle t_\mathrm{ff}\rangle/M_\mathrm{gas}``.
    The SFR itself comes from [`sfr`](@ref)/[`sfr_snapshot`](@ref) (with an optional `eta_sn` SN
    mass-loss correction). See [Star-Formation Rate](sfr.md).

## Gravity

*Data: **gravity** (`getgravity`), which stores the potential ``\phi`` (`:epot`) and the
acceleration ``\mathbf a`` (`:ax, :ay, :az`).*

### What the field contains

RAMSES solves Poisson once, for all the mass on the grid. So ``\phi`` is the **total**
potential: gas, stars, dark matter, sinks, and any analytic density the run adds. It is not the
potential of the gas alone.

The acceleration can contain more. An analytic external **force**, or sinks with a direct force
(`mass_sink_direct_force` ≥ 0), are added to ``\mathbf a`` only, never to ``\phi``. The namelist
says which case a run is:

```julia
info.namelist_content["&POISSON_PARAMS"]
```

| setting | ``\phi`` contains |
|---|---|
| default (`self_gravity=.true.`, or `gravity_type=0`) | all mass on the grid |
| `gravity_rho_ana_type > 0` (or `gravity_type < 0`) | all mass on the grid plus an analytic density, e.g. an external halo |
| `gravity_force_ana_type > 0` | the mass on the grid; the analytic force is in ``\mathbf a`` only |
| `gravity_type > 0` (older namelists) | nothing, `:epot` is zero; the analytic force is in ``\mathbf a`` only |

The tutorial galaxies use `gravity_type = -3`, so their ``\phi`` includes an external halo.

### Units

RAMSES writes ``\phi`` too small by a factor `boxlen`, because its solver works on a box of
size 1. The acceleration is written correctly. Mera multiplies ``\phi`` by `boxlen` whenever it
reads it: in `getvar`, the energies, projections and `dataoverview`. The raw column in
`gravity.data` keeps RAMSES's value, so if you read it directly, multiply by `gravity.boxlen`
yourself.

| | code units | physical unit |
|---|---|---|
| potential `:epot` | ``\phi_\mathrm{file}\cdot\mathrm{boxlen}`` | × ``(\mathrm{unit\_l}/\mathrm{unit\_t})^2`` for `:erg_g`, also `:km2_s2`, `:J_kg` |
| acceleration `:ax`, `:ay`, `:az` | as stored | × ``\mathrm{unit\_l}/\mathrm{unit\_t}^2`` for `:cm_s2`, also `:km_s2`, `:m_s2` |

**Cosmological runs** need nothing extra. The snapshot's units already contain the scale
factor, so both fields come out in the proper frame at that redshift. Note that ``\phi`` is then
the **peculiar** potential (its source is ``\rho - \bar\rho``), and ``\mathbf a`` does not include
the slowing of peculiar velocities by the expansion (``-H\mathbf v``).

These values are checked against Poisson's equation in physical units, for `boxlen` 1 and 250
and for a cosmological run.

### Three things to keep in mind

1. **The zero point of ``\phi`` is arbitrary.** A periodic box fixes ``\phi`` only up to a
   constant, and an isolated box sets it from the mass inside the box only. Compare differences
   of ``\phi`` between places, not single values.
2. **The field in an output is one step old.** RAMSES writes an output before that step's
   Poisson solve, so ``\phi`` and ``\mathbf a`` lag the gas and particles by one step. This is
   small where things change slowly (about 1 % in a cosmological run at ``a = 0.1``), but large
   around fast changes, such as a quickly accreting sink. The first output of a run has
   ``\phi = 0`` and ``\mathbf a = 0``.
3. **A snapshot cannot split the field by source.** ``m\,\phi`` is the energy of a gas cell in the
   *total* field. So the sum of ``m\,\phi`` over a clump is its binding to everything, not its
   self-binding, and it is not the self-energy ``W = \tfrac12\int\rho\,\phi\,dV`` either. Particles
   have no potential column, and Mera does not interpolate the field onto them.

### From gravity alone

These need only the gravity object. Components about an axis or a centre depend on `center`, as
for velocities.

| Quantity | Formula |
|---|---|
| Accel. magnitude `:a_magnitude` | ``\lvert\mathbf a\rvert = \sqrt{a_x^2+a_y^2+a_z^2}`` |
| In-plane accel. magnitude `:a_magnitude_cylinder` | ``\sqrt{a_{r,\mathrm{cyl}}^2 + a_{\varphi,\mathrm{cyl}}^2}`` |
| Cyl. radial accel. `:ar_cylinder` | ``a_{r,\mathrm{cyl}} = \dfrac{x\,a_x + y\,a_y}{\sqrt{x^2+y^2}}`` |
| Cyl. azimuthal accel. `:aphi_cylinder` | ``a_{\varphi,\mathrm{cyl}} = \dfrac{x\,a_y - y\,a_x}{\sqrt{x^2+y^2}}`` |
| Sph. radial accel. `:ar_sphere` | ``a_{r,\mathrm{sph}} = \dfrac{x\,a_x + y\,a_y + z\,a_z}{\sqrt{x^2+y^2+z^2}}`` |
| Sph. polar accel. `:atheta_sphere` | polar component about the chosen centre |
| Sph. azimuthal accel. `:aphi_sphere` | azimuthal component about the chosen centre |
| Specific energy `:specific_gravitational_energy` | ``\phi`` itself, energy per unit mass |

For `profile`, `pdf` and `phase` on a gravity object, weight by `:volume`: gravity has no mass,
and these weight by mass unless told otherwise.

```julia
profile(gravity, :r_cylinder, :epot; center=[:bc], weight=:volume)
pdf(gravity, :epot; weight=:volume, logbins=false)   # phi is negative, so no log bins
```

### Energy and force, which need the cell mass

The mass lives on the hydro object, so pass both, in either order:

```julia
getvar(gravity, hydro, :Fg, :dyne)          # per cell
projection(gravity, hydro, :Fg, :dyne)      # as a map
```

Load both over the same cells (same `lmax` and ranges); Mera checks the cell indices and refuses
a mismatch. For a subregion, cut both with the same region, because the boundary-cell fraction
comes from the hydro object:

```julia
R = sphere(10.)
getvar(subregion(gravity, R), subregion(hydro, R), :total_binding_energy, :erg)
```

| Quantity | Formula | Unit |
|---|---|---|
| Potential energy `:gravitational_energy` | ``E = m\,\phi`` (negative where bound) | `:erg` |
| Binding energy `:total_binding_energy` | ``E_\mathrm{b} = -m\,\phi`` (positive where bound) | `:erg` |
| Force magnitude `:Fg` | ``F = m\,\lvert\mathbf a\rvert`` | `:dyne` |
| Force components `:Fx, :Fy, :Fz` | ``F_i = m\,a_i`` | `:dyne` |
| Cyl. radial force `:Fr_cylinder` | ``m\,a_{r,\mathrm{cyl}}`` | `:dyne` |
| Cyl. azimuthal force `:Fϕ_cylinder` (or `:Fphi_cylinder`) | ``m\,a_{\varphi,\mathrm{cyl}}`` | `:dyne` |
| In-plane force magnitude `:F_magnitude_cylinder` | ``m\,\sqrt{a_{r,\mathrm{cyl}}^2+a_{\varphi,\mathrm{cyl}}^2}`` | `:dyne` |
| Sph. radial force `:Fr_sphere` | ``m\,a_{r,\mathrm{sph}}`` | `:dyne` |
| Sph. polar force `:Fθ_sphere` | ``m\,a_{\theta,\mathrm{sph}}`` | `:dyne` |
| Sph. azimuthal force `:Fϕ_sphere` | ``m\,a_{\varphi,\mathrm{sph}}`` | `:dyne` |

"Total" in `:total_binding_energy` means energy rather than energy per mass. It is not the total
of the system.

### Projecting a gravity field

Gravity has no mass to weight a line-of-sight average, so the hydro object supplies it:

```julia
projection(hydro, gravity, :epot)                       # mass-weighted mean along each ray
projection(hydro, gravity, :epot; weighting=[:volume])  # volume-weighted mean
```

The result is a weighted **mean**, not a column integral, which is right for a field like
``\phi``. Mass and volume weighting give different numbers, so say which one you used.

!!! note "Removed in 1.8: `:escape_speed` and `:gravitational_redshift`"
    Both need ``\phi \to 0`` far away, and RAMSES does not fix the zero point (point 1 above).
    They gave numbers that meant nothing without a reference level.

## Velocity dispersion and frames

*Data: **hydro** or **particles**. The dispersions are map quantities: they are computed per pixel
from the spread of velocities along the ray, so they exist in `projection`, not per cell.*

| Quantity | Meaning |
|---|---|
| `:σx, :σy, :σz, :σ` | bulk spread along a box axis, and of the speed |
| `:σr_cylinder, :σϕ_cylinder` | cylindrical components |
| `:σr_sphere, :σθ_sphere, :σϕ_sphere` | spherical components |
| `:σlos` | along an arbitrary line of sight, off-axis only |

Each is ``\sqrt{\langle v^2\rangle - \langle v\rangle^2}`` over the mass in a pixel.

### Thermal broadening

`:σ_thermal` is a per-cell quantity, the 1D thermal width of the mean gas particle:

```math
\sigma_\mathrm{thermal} = \sqrt{\frac{k_B T}{\mu m_H}} = \sqrt{P/\rho} = \frac{c_s}{\sqrt{\gamma}}
```

The middle form is what Mera computes, and it needs no μ: ``P/\rho`` **is** ``k_B T/(\mu m_H)`` by
the ideal gas law, whatever the ionization state. That matters on an RT run, where μ varies per cell
and a constant μ would be wrong by a large factor. `:T` and `:mu` use the per-cell μ there.

It is **isotropic**, so there is no directional version. Combine it with a directional bulk
dispersion by adding the **variances**, because a line profile is a convolution:

```math
\sigma_\mathrm{total}^2 = \sigma_\mathrm{bulk}^2 + \sigma_\mathrm{thermal}^2
```

This is the width for a particle of the mean mass ``\mu m_H``. A line is broadened by the mass of
the *emitting* species, so for a species of mass ``m_X`` scale it by ``\sqrt{\mu m_H/m_X}``.

Watch which baseline you are scaling from, because two are in circulation and they differ by more
than a factor of two. Plain `:T` bakes in ``\mu \approx 1.32``, so with that value CO, at 28 times
the mass of hydrogen, comes out **4.6 times narrower**. Scaling instead from a single hydrogen atom
(``\mu = 1``) gives ``\sqrt{28} = 5.3``, and from ionized gas (``\mu = 0.6``) gives 6.8. Only the
first is consistent with the width Mera actually returns. State the ``\mu`` you used whenever you
quote such a factor.

### Subtracting an ordered flow

A dispersion already subtracts the mean **inside each pixel**, so a constant boost cannot change it.
What it cannot see is an ordered gradient **along the ray**: an edge-on sightline crosses many radii
rotating at different speeds, so `:σlos` measures the rotation curve rather than turbulence.

`restframe` returns an object with a velocity frame subtracted, which is how a frame reaches
`projection` (that function has no `vcenter` keyword; `getvar` does).

```julia
f       = rotation_frame(gas; center=:bc)        # curve measured from the data itself
gas_rot = restframe(gas; vcenter=f, center=:bc)
projection(gas_rot, :σlos, :km_s; direction=:edgeon, center=:bc)
```

`vcenter` accepts a 3-vector, `:auto` for the mass-weighted bulk velocity, or a function
`f(x, y, z)` returning an ordered velocity field. `rotation_frame` builds that function by binning
cells in cylindrical radius and taking the mass-weighted mean ``v_\varphi`` per bin.

!!! note "Comparing frames"
    `direction=:faceon` and `:edgeon` derive their orientation from the angular momentum, and
    changing velocities changes ``\mathbf L``, so the camera moves between two frames. For a
    controlled before-and-after comparison use `direction=:x/:y/:z`.

## Magnetic field

*Data: **hydro** of an MHD run. RAMSES stores the field on cell faces as `:bx_left`/`:bx_right`
and so on; Mera averages the two faces to the cell centre for `:bx, :by, :bz`.*

| Quantity | Formula |
|---|---|
| Field magnitude `:bmag` | ``\lvert\mathbf B\rvert = \sqrt{B_x^2+B_y^2+B_z^2}`` |
| Magnetic pressure `:pmag` | ``B^2/2`` |
| Plasma beta `:beta` | ``P_\mathrm{thermal} / (B^2/2)`` |
| Alfvén speed `:v_alfven` | ``\lvert\mathbf B\rvert/\sqrt{\rho}`` |
| Magnetic energy `:e_magnetic` | ``(B^2/2)\,V`` per cell |

`B` is a vector, so it decomposes into cylindrical and spherical components the same way velocity
and acceleration do. These are measured about `center`, and warn if none is given.

| Quantity | Formula |
|---|---|
| Cyl. radial `:br_cylinder` | ``(x B_x + y B_y)/\sqrt{x^2+y^2}`` |
| Cyl. azimuthal `:bϕ_cylinder` | ``(x B_y - y B_x)/\sqrt{x^2+y^2}`` |
| In-plane magnitude `:b_magnitude_cylinder` | ``\sqrt{B_{r,\mathrm{cyl}}^2 + B_{\varphi,\mathrm{cyl}}^2}`` |
| Sph. radial `:br_sphere` | ``(x B_x + y B_y + z B_z)/\sqrt{x^2+y^2+z^2}`` |
| Sph. polar `:bθ_sphere` | ``\big(z(xB_x+yB_y) - (x^2+y^2)B_z\big) / (r_\mathrm{sph}\,r_\mathrm{cyl})`` |
| Sph. azimuthal `:bϕ_sphere` | same as the cylindrical azimuthal component |

ASCII spellings (`:bphi_cylinder`, `:btheta_sphere`, `:bphi_sphere`) resolve to the same
quantities. A cell at ``r=0`` has no defined direction, so those entries come back as `0`.

## Radiative-transfer (RT) quantities

*Data: **hydro** of an RT run (`gethydro`): the ionization fractions are passive hydro scalars. The photon-group fields (`:Np`, fluxes, `:Gamma_HI`, …) live on the `getrt` object.*

These need an **RT run**: the ionization fractions are passive hydro scalars located via the RT
descriptor (`info.descriptor.rt`, key `:iIons`), and each quantity errors with a clear message on a
non-RT run. RAMSES-RT stores them in a fixed order, ``[x_\mathrm{HI}`` *(only with H₂ chemistry)*
``, x_\mathrm{HII}, x_\mathrm{HeII}, x_\mathrm{HeIII}`` *(only with He)* ``]``, but writes no
`isH2` flag, so Mera infers the layout from the species **count**:
``n_\mathrm{Ions} = 1 + \mathtt{isH2} + 2\,\mathtt{isHe}`` ⇒ ``\mathtt{isH2} = \mathrm{iseven}(n_\mathrm{Ions})``
(``\in\{2,4\}``) and ``\mathtt{isHe} = n_\mathrm{Ions}\ge 3``, and remaps every species accordingly.
The hydrogen number density used throughout is

```math
n_H = \rho\,\mathrm{unit}_d\,\frac{X}{m_H},
```

with the run's **actual** hydrogen mass fraction ``X`` from the RT descriptor, so a pure-hydrogen
``X=1`` Strömgren test is correct. `getinfo` builds the unit scales with the same ``X``, so this equals
`getvar(gas, :rho, :nH)`.

### Mean molecular weight & RT temperature

| Quantity | Formula |
|---|---|
| Mean molecular weight `:mu` | ``\mu = \Big[\,X_H\,h_p + \tfrac{X_\mathrm{He}}{4}(1+x_\mathrm{HeII}+2x_\mathrm{HeIII}) + \tfrac{Z}{A_Z}\,\Big]^{-1}`` |
| Temperature `:T` (also `:T_rt`) | ``T = (p/\rho)\cdot\texttt{scale.T\_mu}\cdot\mu`` |

where the hydrogen particle count per H nucleus is ``h_p = 1 + x_\mathrm{HII}`` without H₂ chemistry,
or ``h_p = x_\mathrm{HI} + 2x_\mathrm{HII} + x_{\mathrm{H_2}}`` with it (``h_p \to 1,\,0.5,\,2`` for
neutral-atomic, fully-ionized, fully-molecular pure H). ``X_H = X(1-Z)/(X+Y)`` and ``X_\mathrm{He} =
Y(1-Z)/(X+Y)`` (so ``X_H+X_\mathrm{He}+Z = 1`` per cell), with ``X,Y`` the primordial fractions, ``Z``
the local metal mass fraction (`:metallicity`; ``0`` if absent), and ``A_Z \approx 16``. He is taken
neutral when not tracked; metal free electrons are neglected (sub-percent). So ``\mu`` runs from
``\approx 2`` (fully molecular) through ``\approx 1.32`` (neutral atomic) to ``\approx 0.5\text{–}0.6``
(ionized). On an RT run `:T` and `:T_rt` are the same quantity; `:T_rt` is kept as a name for it.
On a **non-RT** run, `:mu` returns the constant `scale.K/scale.T_mu` and `:T` uses that.

### Ionization & molecular fractions, number densities

| Quantity | Formula |
|---|---|
| Ionized fractions `:xHII`, `:xHeII`, `:xHeIII` | stored passive scalars (positions from the H₂-aware layout above) |
| Neutral atomic-H fraction `:xHI` | a stored scalar with H₂ chemistry, else the closure ``1 - x_\mathrm{HII}`` |
| Molecular-H fraction `:xH2` *(H₂ runs)* | ``x_{\mathrm{H_2}} = (1 - x_\mathrm{HI} - x_\mathrm{HII})/2`` |
| Ionized-H density `:n_HII` | ``n_\mathrm{HII} = n_H\,x_\mathrm{HII}`` |
| Neutral-H density `:n_HI` | ``n_\mathrm{HI} = n_H\,x_\mathrm{HI}`` |
| Molecular-H density `:n_H2` *(H₂ runs)* | ``n_{\mathrm{H_2}} = n_H\,x_{\mathrm{H_2}}`` |
| Free-electron density `:n_e` | ``n_e = n_H\,x_\mathrm{HII} + n_\mathrm{He}\,(x_\mathrm{HeII} + 2x_\mathrm{HeIII})`` |

with ``n_\mathrm{He} = n_H\,Y/(4X)`` (the He term in ``n_e`` enters only when He is tracked; H₂ is
neutral and contributes no electrons). `:xH2`/`:n_H2` require an H₂-chemistry run (even
``n_\mathrm{Ions}``) and error otherwise.

The number densities are in cm⁻³ and `:T_rt` is in K, whatever the units of the run. They need no
unit, and `getvar` and `projection` accept only the name of the unit they are in: `:cm_3` or `:nH`
for a density, `:K` for `:T_rt`.

### Recombination

| Quantity | Formula |
|---|---|
| Emissivity proxy `:em_recomb` | ``\propto n_e\,n_\mathrm{HII} \approx (n_H\,x_\mathrm{HII})^2``  ``[\mathrm{cm}^{-6}]`` |
| Case-B rate `:recomb_rate` | ``\alpha_B(T)\,n_e\,n_\mathrm{HII}``, with ``\alpha_B(T) = 2.59\times10^{-13}\,(T/10^4\,\mathrm{K})^{-0.7}\ \mathrm{cm^3\,s^{-1}}`` |

`projection(gas, :em_recomb; mode=:sum, weighting=[:volume, :cm3])` is a mock recombination-line
(e.g. Hα) emission map of an HII region, ``\sum n_\mathrm{HII}^2\,V`` per pixel; divided by the pixel
area it is the emission measure. Name the volume weight: the default weight is the mass, which counts
the density once more. `:recomb_rate` uses the RT-aware temperature `:T_rt` (clamped to ``\ge 1\,\mathrm{K}`` in
the ``\alpha_B`` power law) and pairs with the RT photoionization rate for ionization-balance checks.

### Photon fields and radiation rates

*Data: **rt** (`getrt`), per photon group `g`; the combined terms also need the matching hydro object.*

RAMSES-RT stores, per group, the photon density `:Np<g>` and the flux components `:Fx<g>`,
`:Fy<g>`, `:Fz<g>`, in code units. The stored photon density is ``\tilde c\,N``, with ``\tilde c``
the reduced light speed of the cell's level, so the physical density divides by it.

| Quantity | Mera | Definition and unit |
|---|---|---|
| flux magnitude | `:Fmag<g>` | ``\lvert F_g\rvert = \sqrt{F_x^2+F_y^2+F_z^2}``, code units |
| total photon density | `:Np_total` | sum of `:Np<g>` over the groups, code units |
| reduced flux | `:reducedflux<g>` | ``\lvert F_g\rvert / (\tilde c\,N_g)``, from 0 (isotropic) to 1 (free-streaming beam) |
| physical photon density | `:Np<g>_cgs` | ``N_g = N_{p,g}\cdot\mathrm{unit}_{pf}/\tilde c``, photons cm⁻³ |
| physical flux | `:Fmag<g>_cgs` | ``\lvert F_g\rvert\cdot\mathrm{unit}_{pf}``, photons cm⁻² s⁻¹ |
| energy density of a group | `:photon_energy_density<g>` | ``N_g\,\epsilon_g``, erg cm⁻³ |
| total radiation energy density | `:rad_energy_density` | sum over the groups, erg cm⁻³ |
| HI photoionization rate | `:Gamma_HI<g>`, `:Gamma_HI` | per group and total, s⁻¹ |
| HI photoheating rate | `:photoheating_HI<g>`, `:photoheating_HI` | per HI atom, erg s⁻¹ |
| photoionizations | `:photoionizations` | ``\Gamma_\mathrm{HI}\,n_\mathrm{HI}``, cm⁻³ s⁻¹ (needs hydro) |
| ionization balance | `:ionization_balance` | photoionizations minus recombinations, cm⁻³ s⁻¹; near 0 in equilibrium (needs hydro) |

The mean photon energy ``\epsilon_g``, the energy bounds and the cross-sections of each group come
from `info_rt` and are in `info.descriptor.rtPhotonGroups` (`[g][:egy_eV]`, `[:csn_cm2]`,
`[:cse_cm2]`, `[:L0_eV]`, `[:L1_eV]`, `[:spec2group]`). The rates use ``\tilde c\,N\,\sigma``, which
needs no ``\tilde c`` since the stored value already contains it.

The combined terms are requested on the RT object together with a hydro object that covers the
same cells (same `lmax` and ranges); Mera checks that the cells match:

```julia
rt  = getrt(info);  gas = gethydro(info)
Γ   = getvar(rt, :Gamma_HI)                              # photoionization rate [1/s]
bal = getvar(rt, :ionization_balance, hydro_data=gas)    # Γ n_HI − α_B n_e n_HII [cm^-3 s^-1]
```

Other hydro variables can be fetched on the RT cells the same way, with `hydro_data=gas`.

## Cell size & volume

*Data: any **AMR cell** type, hydro, gravity or RT. `:cellsize` is AMR-only; `:volume` is
also available on GADGET/AREPO gas particles, by a different route (below).*

Every position Mera reports is a cell **centre**, not a corner. For integer cell indices
``(c_x, c_y, c_z)`` at refinement `level`:

```math
x = (c_x - \tfrac12)\,\Delta x , \qquad \Delta x = \frac{L_\mathrm{box}}{2^{\text{level}}} .
```

The half-cell offset matters whenever you compare a Mera position against something computed
from raw indices, or against another tool's convention, a whole-cell error at the finest
level is small, but it is systematic.

For an AMR cell at refinement `level` (uniform-grid runs use `lmax`), with box length
``L_\mathrm{box}``:

```math
\Delta x = \frac{L_\mathrm{box}}{2^{\text{level}}}, \qquad V = (\Delta x)^3 .
```

For **GADGET/AREPO gas particles** there is no refinement level, so the reader stores a
per-particle volume from the density instead:

```math
V = m/\rho .
```

It is `NaN` where ``\rho`` is absent or zero, non-gas particle types, and empty cells. In a
projection with `weighting=:volume` these particles do not count.

## Aggregate statistics

*Data: any loaded type (hydro / particles / gravity / clumps), depending on the field requested.*

These operate over a whole data object (with optional `mask`), and live in `basic_calc.jl`.

### Total mass: `msum`
```math
M_\mathrm{total} = \sum_i m_i .
```

!!! note "On a split sub-region, `mᵢ` is the mass inside the region"
    `msum` sums whatever `getvar(obj, :mass)` returns, and that is boundary-aware. A sub-region
    built from a **value-type region** (`subregion(gas, sphere(10))`, `split=true` by default)
    carries a per-cell `:fraction ∈ (0,1]`, the volume fraction of that cell lying inside the
    region, and `getvar` applies it:

    ```math
    m_i = f_i\,\rho_i V_i, \qquad V_i^{(\mathrm{eff})} = f_i V_i .
    ```

    So `msum` over a split region is the mass **inside the boundary**, not the mass of every cell
    the boundary touches, and adjacent regions add up exactly. Interior cells have ``f_i = 1``, so
    nothing changes away from the edge.

    This propagates to everything built on those two quantities: `center_of_mass`/`com`,
    `bulk_velocity`, `wstat`, and `projection` (which weights by mass). It does **not** apply to
    cuts made any other way, the loaders' `xrange/yrange/zrange`, the classic symbol
    `subregion`/`shellregion`, or `covering_grid` attach no `:fraction`, so there `mᵢ` is the whole
    cell. Particles and clumps are points and have no fraction by construction; the gas cells of a
    moving mesh, which are read as particles with a `:volume`, get one with `split=true`.

    The one assumption: ``f_i \rho_i V_i`` treats the density as uniform within the cell, which is
    exactly the piecewise-constant data model of the AMR grid.

!!! note "How accurate is each boundary treatment?"
    The numbers below are measured against **analytic** volumes (a cuboid and a sphere), so they
    are absolute accuracies rather than comparisons between methods.

    | Treatment | How the boundary is handled | Measured error |
    |---|---|---|
    | **split, `cuboid`**, and a cylinder or ring along a box axis | exact overlap, no sampling | ``\sim\!10^{-14}`` % (floating point) |
    | **split, sphere or tilted cylinder** (and their shells) | columns of exact length, at least `2nsub` per axis (16 by default) | ``-3\cdot10^{-6}`` % on a 10 kpc sphere |
    | **split, two boundaries in one cell** (`∩ ∪ \ !`) | `nsub^3` points spread over the cell, 512 by default, scaled to the known part of the smaller region | about 0.001 % for regions of many cells, typically 0.1 to 0.3 % for shapes 4 cells wide and up to 1 % for 2 cells; [the parts add up](api/subregions.md#Joined-regions) to rounding |
    | **centre test** (`split=false`, or classic `cell=false`) | keep a cell if its centre is inside | ``+0.18`` % on the same sphere, **no guaranteed sign** |
    | **whole cells** (classic API default) | keep every cell the region touches | ``+12`` % on the same sphere, a strict **upper** bound |

    So the split path is not "a bit better": it is accurate to the number of columns, and for an
    axis-aligned box to machine precision. That is what makes adjacent regions add up and a mass
    budget balance.

    **What the whole-cell error depends on.** Not the size of the region, but the size of the cells
    *at its boundary*, roughly as ``\Delta_\mathrm{edge}/R``. The same sphere measured on a
    deliberately coarse ``32^3`` grid costs ``+36`` % instead of ``+12`` %. On AMR the edge cells can
    be far coarser than the average cell, that 10 kpc sphere has millions of small cells inside the
    refined disc, but its rim sits out in the coarse envelope, which is why it still costs 12 %.
    Raising `nsub` sharpens the split path; nothing sharpens the whole-cell path except a finer grid
    where the boundary happens to fall.

### Centre of mass: `center_of_mass` / `com`
Mass-weighted mean position (returned as a 3-tuple):
```math
\mathbf r_\mathrm{cm} = \frac{\sum_i m_i\,\mathbf r_i}{\sum_i m_i} .
```

### Bulk velocity: `bulk_velocity`
Mass-weighted by default; volume-weighted (hydro only) or unweighted on request:
```math
\mathbf v_\mathrm{bulk}^{\text{(mass)}} = \frac{\sum_i m_i\,\mathbf v_i}{\sum_i m_i},
\qquad
\mathbf v_\mathrm{bulk}^{\text{(vol)}} = \frac{\sum_i V_i\,\mathbf v_i}{\sum_i V_i},
\qquad
\mathbf v_\mathrm{bulk}^{\text{(none)}} = \operatorname{mean}(\mathbf v) .
```

### Weighted statistics: `wstat`
`wstat` returns a `WStatType` with the weighted mean, median, standard deviation, skewness,
kurtosis, and extrema:
```math
\bar{x} = \frac{\sum_i w_i x_i}{\sum_i w_i},
\qquad
\sigma = \sqrt{\frac{\sum_i w_i (x_i-\bar{x})^2}{\sum_i w_i}} .
```

- The standard deviation is the **population** form (`corrected=false`: no Bessel
  ``n/(n-1)`` correction).
- The **weighted median** is `StatsBase.median(x, Weights(w))`. It interpolates between neighbouring
  values, so that equal weights give the ordinary median.
- **Skewness** and **kurtosis** are computed about the weighted mean, but without the weights.
- Without weights it reduces to the ordinary `mean`/`median`/population-`std`.

A [`profile`](@ref) with one bin gives the same mean, standard deviation and extremes, but defines two things
differently. Its median is the first value at which half of the weight is reached, so it occurs in the data:
for the density of `cosmo3d` by volume it is 0.10838729, where `wstat` gives 0.10838714. And its skewness and
kurtosis have the weights: the skewness of the same density is 107.7 there and 14.2 with `wstat`.

## Binned reductions: `profile`, `phase`, `profile3d`

*Data: any 3-D data: hydro, particles, gravity or clumps.*

`profile` (1-D), `phase` (2-D) and `profile3d` (3-D) bin cells/particles by one/two/three axis
fields and reduce a target field ``y`` in each bin (weighted: mass by default, or `:volume`, a
field, or unweighted). Per bin, with members ``i``, weights ``w_i``, values ``y_i`` and
``S_w=\sum_i w_i``:

| Statistic | Formula |
|---|---|
| Weighted mean | ``\bar y = \tfrac{1}{S_w}\sum_i w_i y_i`` |
| Weighted std / var | ``\sigma = \sqrt{m_2/S_w}``, ``\sigma^2``, with ``m_2 = \sum_i w_i (y_i-\bar y)^2`` |
| Effective N (Kish) | ``n_\mathrm{eff} = S_w^2 / \sum_i w_i^2`` |
| Std. error of the mean, for independent values | ``\mathrm{sem} = \sigma/\sqrt{n_\mathrm{eff}}`` |
| Error of the mean from parts of the region, `parts=2` | ``\mathrm{mean\_err} = \sqrt{\sum_j (S_j - \bar y\, W_j)^2 \,/\, (S_w^2 - \sum_j W_j^2)}``, with ``W_j=\sum w_i`` and ``S_j=\sum w_i y_i`` over the rows in part ``j`` |
| Skewness | ``(m_3/S_w)/\sigma^3``, ``m_3 = \sum_i w_i (y_i-\bar y)^3`` |
| Excess kurtosis | ``(m_4/S_w)/\sigma^4 - 3``, ``m_4 = \sum_i w_i (y_i-\bar y)^4`` |
| Weighted median / quantiles | value where the cumulative weight first reaches ``q\,S_w`` (lower convention) |
| min / max / count / ``S_w`` | extrema, member count, summed weight (the mass/volume profile itself) |

`sem` assumes independent rows, and a weight that has nothing to do with the value. Cells often fulfil neither.
[How well is a mean known?](profiles_phase.md#How-well-is-a-mean-known?) shows how much that matters and how to
choose the parts for `mean_err`.

If the parts have equal weights, `mean_err` is the jackknife that leaves out one part after the other. It is then the
scatter of the means of the parts, divided by ``\sqrt{\text{number of parts}}``. In general it is the ratio formula
that [Gatz & Smith (1995)](https://doi.org/10.1016/1352-2310%2894%2900210-C) recommend for the error of a weighted
mean, after Cochran (1977), with Kish's effective number of parts in place of their number. It also holds where the
weight belongs to the value. In a density weighted by mass, a part is heavy because it holds a dense clump, and this
clump decides the mean. The jackknife for unequal parts of
[Busing et al. (1999)](https://doi.org/10.1023/A:1008800423698) takes a heavy part for one with many
measurements, and its error is too small there.

Also available: `var`, `neff`, optional bootstrap `mean_ci`/`median_ci` + `median_se` (`bootstrap=N`);
bins `:linear` / `:log` (base 10, so a `binsize` is a dex step) / `:equal` (quantile-spaced,
equal-population); `geometry=:spherical`/`:cylindrical`
adds `density = S_w/\text{shell volume}`; `cumulative` adds `cumsum` (e.g. enclosed mass ``M(<r)``);
`normalize=:pdf` returns a normalised PDF. The dispersion wrappers build on this:

| Quantity | Formula |
|---|---|
| Kinematic dispersion `velocitydispersion` | the per-bin `std` of ``v_R, v_\phi, v_z`` → ``\sigma_R,\sigma_\phi,\sigma_z`` and total ``\sigma = \sqrt{\sigma_R^2+\sigma_\phi^2+\sigma_z^2}`` |
| Total (turbulent ⊕ thermal) dispersion `velocitydispersion(…; thermal=true, mu=…)` | ``\sigma_\mathrm{turb,1D}=\sqrt{(\sigma_R^2+\sigma_\phi^2+\sigma_z^2)/3}``, thermal ``\sigma_\mathrm{th}=\sqrt{k_B\langle T\rangle/(\mu m_H)}``, total ``\sigma_\mathrm{tot}=\sqrt{\sigma_\mathrm{turb,1D}^2+\sigma_\mathrm{th}^2}``, Mach ``\mathcal{M}=\sigma_\mathrm{turb,1D}/\langle c_s\rangle`` |
| Local de-streamed dispersion `localdispersion` | as above but the turbulent ``\sigma`` is the residual about the **per-patch** mean velocity (square `patchsize` tiles in ``x,y``), removes rotation/shear/streaming above the patch scale (TIGRESS/SILCC-style); also returns the anisotropy ``\sigma_z/\sigma_\mathrm{in\text{-}plane}`` and patch-to-patch percentile spread |

Conceptual guide and worked examples: [Profiles & Phase Diagrams](profiles_phase.md).

## Projection maps: `projection`

*Data: **hydro** (and **particles**); gravity via the combined hydro+gravity interface.*

`projection` deposits cells onto a 2-D pixel grid (mass-conservatively; see
[Off-axis Projection](06_offaxis_Projection.md)). Per pixel, with deposited weight ``W=\sum w``
(mass by default) and field ``q``:

| Map | Formula (per pixel) |
|---|---|
| Surface density `:sd` | ``\Sigma = (\textstyle\sum m)/A_\mathrm{pix}`` (column mass / pixel area) |
| Column mass `:mass` (**grid data**) | ``\textstyle\sum m`` |
| Density `:rho` of **particles** that store none | ``(\textstyle\sum m)/(A_\mathrm{pix}\,L)``, where ``L`` is the depth of the region along the line of sight: the box, or what `zrange`, `thickness` or `fov` leave of it. In a tilted view ``L`` is the path through the middle of the region |
| Column mass `:mass` (**particles**) | a mass-weighted **mean** particle mass by default; ``\textstyle\sum m`` only with `mode=:sum` |
| Weighted-mean map, `mode=:standard` (default) | ``\langle q\rangle = \big(\textstyle\sum q\,w\big)\big/\big(\textstyle\sum w\big)`` |
| Column sum, `mode=:sum` | grid data: ``\textstyle\sum q\,w`` (a plain ``\textstyle\sum q`` only for `:ekin`, `:etherm`, `:volume`); particles: ``\textstyle\sum q`` |
| Velocity dispersion, **box frame** ``\;`` `:σx :σy :σz :σ :σr_cylinder :σϕ_cylinder :σr_sphere :σθ_sphere :σϕ_sphere` | ``\sigma = \sqrt{\max\!\big(\langle v^2\rangle - \langle v\rangle^2,\;0\big)}`` |
| Radius and angle `:r_cylinder`, `:r_sphere`, `:ϕ` (along a box axis) | distance and angle of the **pixel centre** from `data_center`, or from `center` without one; no data are needed |
| Velocity dispersion, **camera frame** ``\;`` `:σlos` `:σcamx` `:σcamy` (off-axis only) | the same formula, on ``v\cdot\hat{w}``, ``v\cdot\hat{r}``, ``v\cdot\hat{u}`` |

The dispersion maps are built from two deposited maps, ``\langle v\rangle`` and ``\langle v^2\rangle``,
so ``\sigma`` is the spread **about that pixel's own weighted-mean velocity**, the local
line-of-sight (or component) dispersion, with the per-pixel mean (the bulk + rotation seen down that
column) removed by construction; the ``\max(\cdot,0)`` guards round-off.

Both frames work on an off-axis view. The **box-frame** set resolves the velocity along the
simulation axes, so `:σz` is the spread along the box z whatever the camera is doing. The
**camera-frame** set resolves it along the viewing direction and the two image axes, and exists
only off-axis, because there is no camera basis on the axis-aligned path. The two describe one
tensor in two frames, so their traces agree:
``\sigma_{camx}^2 + \sigma_{camy}^2 + \sigma_{los}^2 = \sigma_x^2 + \sigma_y^2 + \sigma_z^2``
per pixel.

Note that `:σ` is the spread of the **speed**, ``\sqrt{\langle|v|^2\rangle - \langle|v|\rangle^2}``,
which is not the tensor trace ``\langle|v|^2\rangle - |\langle v\rangle|^2`` and is smaller.

## Velocity dispersion: which σ am I getting?

Mera never subtracts a single *global* bulk velocity from a dispersion: every ``\sigma`` is a
weighted variance **about the local mean** of the set it is computed over, so net
bulk/rotation/streaming *at that scale* cancels automatically. Only the **set** differs:

| Context | Call | ``\sigma`` is the spread about… | Use |
|---|---|---|---|
| **Global** | `wstat(getvar(obj,:vz); weight=…)` | the single mean of the whole selection | one number for a region |
| **3-D, per bin** | `profile(obj, :r_cylinder, :vz).std` | each radial bin's mean (rest-frame) | intrinsic ``\sigma(R)`` in annuli/shells; rotation removed per bin |
| **3-D, per patch** | `localdispersion(obj; patchsize=…)` | each ``x,y`` patch's mean (de-streamed) | turbulence below `patchsize`; rotation/shear/streaming removed locally (TIGRESS/SILCC) |
| **2-D, per pixel** | `projection(obj, :σz)` / `:σlos` | each pixel's mean down the sightline | local LOS dispersion map (mock-obs ``\sigma``) |

`velocitydispersion(…; thermal=true)` and `localdispersion(…)` additionally fold in the **thermal**
line width ``\sigma_\mathrm{th}=\sqrt{k_B\langle T\rangle/(\mu m_H)}`` to give the total
``\sigma_\mathrm{tot}=\sqrt{\sigma_\mathrm{turb}^2+\sigma_\mathrm{th}^2}`` an observer measures.

So `profile(gas, :r_cylinder, :vϕ_cylinder)` returns both the **mean** ``\langle v_\phi\rangle(R)``
(the kinematic rotation curve, it keeps its sign) and the **`std`** ``\sigma_\phi(R)`` (the spread
about it). A *projected* σ (profile a per-pixel `:σlos` map vs. radius) and a *3-D* per-bin σ answer
different questions: see the σ note in [Profiles & Phase Diagrams](profiles_phase.md).

## Worked example: Mach number end-to-end

The derived quantities compose, so you can reproduce any of them by hand. For the Mach number of a
cell with ``\rho``, ``p`` and velocity ``(v_x,v_y,v_z)``:

```julia
# from first principles
γ  = gas.info.gamma                      # adiabatic index (e.g. 5/3)
cs = sqrt.(γ .* getvar(gas, :p) ./ getvar(gas, :rho))   # = getvar(gas, :cs)
v  = getvar(gas, :v)                                      # √(vx²+vy²+vz²)
M  = v ./ cs                                              # = getvar(gas, :mach)

# the one-liner Mera gives you
M2 = getvar(gas, :mach)
M ≈ M2     # true (same computation)
```

Every entry above is computed exactly this way internally, `getvar` simply wires the raw stored
variables through these formulas (and the dependency registry in
[Derived Fields & `add_field`](derived_fields.md) records which raw variables each one needs).


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/computation_reference
