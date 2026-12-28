# Differences between Codes

Mera uses the same functions for every code: `getinfo`, `gethydro`, `getparticles`, `getvar`,
`projection`, `profile` and the rest work the same way. The codes themselves still differ in what
they store. This page lists those differences in one place.

You rarely need it. Where Mera can decide from the data, it decides for you. Where it has to
assume something, `getinfo` says so. Read this page when you compare codes, or when Mera has told
you it assumed a value.

## What Mera does for you, and what you pass

| Topic | Mera does it | Mera tells you | You pass it |
|---|---|---|---|
| Which code wrote the data | detected from the files | `info.simcode` | `code=` only to override |
| Maps of SPH or moving-mesh gas | smoothed automatically (`weighting=:auto` picks `:sph`) | once per session | `weighting=` to choose another |
| The SPH kernel | the kernel a GADGET-4 run records | | `sph_kernel=` for other runs |
| Cosmological units (`a`, `h`) | applied automatically | | |
| PartType5: black holes or boundary dark matter | decided from its fields | | |
| Runs without a box (GADGET, GIZMO, AREPO) | put into a cube around their origin | where that cube lies | |
| The adiabatic index γ | read from the run where it is stored | when it assumes 5/3 | `gamma=` (Athena++, PLUTO, Chombo, AMReX, the GADGET family) |
| Physical units | read from the run where they are stored | when the data stay in code units | `unit_length=`, `unit_density=`, `unit_velocity=` (CGS) |

## How the gas is stored

| Code | Gas | Load it with | Maps |
|---|---|---|---|
| RAMSES | cells of an octree (AMR) | `gethydro` | cell projection |
| FLASH | cells of PARAMESH blocks (AMR) | `gethydro` | cell projection |
| Athena++ | cells of mesh blocks (AMR) | `gethydro` | cell projection |
| PLUTO | cells of a uniform grid | `gethydro` | cell projection |
| Chombo (PLUTO-AMR, ORION2) | cells of AMR boxes | `gethydro` | cell projection |
| Quokka, AMReX | cells of AMR boxes | `gethydro` | cell projection |
| GADGET, GIZMO | SPH particles with `:hsml` | `getparticles(info; families=[0])` | `:sph` by default |
| AREPO | Voronoi cells with `:volume` | `getparticles(info; families=[0])` | `:sph` by default, `:voronoi` for sharp cells |

The particle codes keep their gas as particles, so `gethydro` refuses them and names
`getparticles`. Only RAMSES writes gravity, radiative transfer, clumps and sinks to separate files,
so only RAMSES has `getgravity`, `getrt`, `getclumps` and `getsinks`. [`capabilities`](@ref) lists what
a reader provides.

A window given while loading (`xrange`, `yrange`, `zrange`) takes every cell it touches from a RAMSES
output. From the other grid codes it takes the cells whose centre lies in it. So compare cells of
different codes after `subregion`, which treats all of them alike.

## Where the units come from

| Code | Source | Without it |
|---|---|---|
| RAMSES | the `info_*.txt` file of each output | always present |
| GADGET, GIZMO, AREPO | the `Header`, then the `Units` and `Parameters` groups, then a parameter file beside the snapshot | GADGET's defaults (1 kpc/h, 10¹⁰ M⊙/h, 1 km/s), Mera says so |
| Quokka | `metadata.yaml` beside the plotfile | code units |
| FLASH | the run is taken to be in CGS, FLASH's default; the magnetic field follows its `UnitSystem` | pass `unit_*=` for a scaled run |
| Chombo | taken to be CGS | |
| Athena++ | not stored in the output | code units, Mera says so |
| PLUTO | not stored in the output (they live in `definitions.h`) | code units, Mera says so |
| Nyx (an AMReX plotfile) | always comoving Mpc, M⊙ and km/s; the scale factor and cosmology lie in the plotfile | code units for runs without expansion |
| other AMReX plotfiles | not stored | code units, Mera says so |

For cosmological GADGET, GIZMO and AREPO runs, Mera converts comoving quantities with `h` to
physical ones on reading: positions scale with `a/h`, densities with `h²/a³`, masses with `1/h`.
See [Cosmological Units](cosmological_units.md).

## Where the adiabatic index γ comes from

| Code | Source | Without it |
|---|---|---|
| RAMSES | the header of the hydro files | always present |
| FLASH | the runtime parameter `gamma` | 5/3 |
| Athena++ | `gamma` in the `<hydro>` block of the `athinput` file beside the output | 5/3, Mera says so |
| PLUTO, Chombo | `pluto.ini` or `orion2.ini`, then a plain number in `init.c`/`init.cpp` | 5/3, Mera says so |
| Quokka | not stored in the plotfile; `metadata.yaml` if it holds one | 5/3, Mera says so |
| AREPO, GADGET-4, GIZMO since 2020 | the compile options in the snapshot (`GAMMA`, `EOS_GAMMA`, `ISOTHERM_EQS`) | 5/3, the default of these codes |
| GADGET-2, GADGET-3, older GIZMO | not in the file | 5/3, Mera says so for runs without cosmology |

γ enters the temperature, the sound speed, the Mach number and the thermal energy. A wrong γ
changes them by large factors while the total energy can still look right: in a run with γ = 1.4
read as 5/3, the pressure came out 67 % too high. Isothermal runs are the extreme case: their γ is
often a value just above 1, such as 1.0001, and with 5/3 the gas seems several thousand times too
hot. The [Chombo page](41_chombo_First_Inspection.md) shows one.

## Time and cosmology

- RAMSES and the grid codes store a time in code units; `gettime(info, :Myr)` converts it.
- A cosmological GADGET, GIZMO or AREPO snapshot stores the scale factor `a` as its time. Mera
  reads `a`, the redshift, `h` and the Ω values from the header. A run counts as cosmological when
  the file says so, or when its time and redshift fit together, `a = 1/(1+z)`: the header of an
  isolated run may hold Ω values, too.
- Cosmological runs of FLASH and Nyx store comoving quantities and their scale factor; Mera converts
  them to proper ones.

## Particle families

| Code | How families are told apart |
|---|---|
| RAMSES | the `family` column (stars, dark matter, sinks, tracers), or the birth time in older runs |
| GADGET, GIZMO, AREPO | the HDF5 group: PartType0 gas, 1 dark matter, 2 and 3 low-resolution dark matter or disk and bulge, 4 stars, 5 black holes or boundary dark matter. In IllustrisTNG type 3 holds tracers without positions, which are only counted |
| PLUTO | one family of Lagrangian particles |
| Quokka, AMReX | one family per particle container |

`getparticles(info; families=[4])` selects a PartType on the GADGET family; on RAMSES and the
GADGET family, `projection(...; parttypes=[:stars])` and `[:dm]` select by family too.

## Field names

Each reader maps the names of its code to the same Mera names, so `getvar(gas, :rho)` reads the
density whatever wrote it.

| Mera | RAMSES | FLASH | Athena++ | PLUTO | Quokka, AMReX | GADGET, AREPO |
|---|---|---|---|---|---|---|
| `:rho` | density | `dens` | `rho`, `dens` | `rho` | `density` | `Density` |
| `:vx` | velocity | `velx` | `vel1` (or from `mom1`) | `vx1` | `x_velocity`, `xvel` (or from `xmom`) | `Velocities` |
| `:p` | pressure | `pres` | `press` | `prs` | `pressure` | from `InternalEnergy` |
| `:bx` | magnetic field | `magx` | `Bcc1` | `Bx1`, `bx1` | `x-BField`, `x_B`, `B_x` | `MagneticField` |
| `:hsml` | | | | | | `SmoothingLength`, `KernelMaxRadius` |
| `:volume` | cell size³ | cell size³ | cell size³ | cell size³ | cell size³ | mass / density (AREPO) |

A name a reader does not know passes through unchanged. [`list_fields`](@ref) shows what an
object holds. The magnetic field has one meaning for all codes: B²/2 is its energy density in code
units, and `getvar(gas, :bmag, :muG)` gives the field strength.

## Radiation

| Code | What the run stores | Read with |
|---|---|---|
| RAMSES-RT | photon number density and photon flux per group, in their own files | `getrt` |
| Quokka | radiation energy density and energy flux per group, in the gas (`:Erad_<n>`, `:Fradx_<n>`, ...) | `gethydro` |
| other codes | no radiation fields | |

On both, `getvar` gives the same names: `:rad_energy_density` and `:photon_energy_density<g>` in
erg cm⁻³, `:reducedflux<g>` between 0 (isotropic) and 1 (a free beam), and `:rad_temperature`,
(u/a)^¼ in K. Both codes run with a reduced speed of light. RAMSES-RT scales the stored density
and flux by it; Quokka stores the true flux, so Mera divides by c there. Photon counts, ionisation
rates and `:Fmag<g>` need photon numbers and exist for RAMSES-RT only.

## Limits

- The cells must be cubes, the same size on every axis. The domain may have any shape: a brick such as
  SILCC's sits in the smallest cube of Mera's lattice that holds it, from its lower corner on; the
  rest of that cube holds no cells. `getinfo` says which part of the box is filled. This holds for
  FLASH, AMReX, Quokka, PLUTO, Chombo and Athena++.
- GADGET, GIZMO, AREPO: a run without a box gets a cube around its origin. `[:bc]` is that origin,
  and positions count from the lower corner of the cube.
- PLUTO: one uniform grid; its AMR runs are read as Chombo files.
- Mera reads three-dimensional data only, for every code.

See also: [Multi-code overview](multicode.md), [How the Readers Are Tested](validation.md).


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/differences_between_codes
