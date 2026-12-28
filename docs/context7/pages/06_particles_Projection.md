
# Particle Data Projections

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `06_particles_Projection.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/06_particles_Projection.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

This tutorial demonstrates advanced projection techniques for stellar and dark matter particle data using Mera.jl. Learn how to create 2D projections from N-body simulations, analyze stellar populations, and investigate galactic structure through particle-based analysis.

## Quick Reference

### Essential Functions
```julia
# Basic particle projection: data, variable, unit
projection(particles, :sd, :Msol_pc2)

# Multi-quantity projection
projection(particles, [:sd, :age], units=[:Msol_pc2, :Myr])

# Spatial selection
projection(particles, :sd, :Msol_pc2,
          xrange=[-10,10], center=[:boxcenter], range_unit=:kpc)

# Direction control
projection(particles, :sd, :Msol_pc2, direction=:x)  # x, y, z directions

# Resolution control
projection(particles, :sd, :Msol_pc2, lmax=9)       # AMR level
projection(particles, :sd, :Msol_pc2, pxsize=[100., :pc])  # physical pixel size

# Stellar population analysis
projection(particles, :age, :Myr, mask=getvar(particles, :age, :Myr) .< 100.)  # young stars
projection(particles, :birth, :Myr, ref_time=0.)
```

### Key Particle Quantities
- **`:sd`** - Surface density (Σ)
- **`:vx, :vy, :vz`** - Velocity components
- **`:v`** - Total velocity magnitude
- **`:σ, :σx, :σy, :σz`** - Velocity dispersions
- **`:ekin`** - Kinetic energy
- **`:age`** - Stellar age (relative to snapshot time)
- **`:birth`** - Birth time (absolute)
- **`:r_cylinder, :vr_cylinder, :vϕ_cylinder`** - Cylindrical coordinates
- **`:ϕ, :σr_cylinder, :σϕ_cylinder`** - Cylindrical kinematic quantities

## Overview

Mera.jl provides comprehensive projection capabilities for particle-based simulations:
- **Stellar surface density projections** in arbitrary directions
- **Kinematic analysis** of stellar and dark matter components
- **Stellar population studies** through age and birth time projections
- **Multi-component analysis** with customizable units
- **Coordinate system transformations** (Cartesian, cylindrical, spherical)
- **Advanced masking and filtering** for population selection

## Key Concepts

- **Particle Types**: Stellar particles, dark matter,...
- **Population Analysis**: Age-based selection and temporal evolution
- **Projection Direction**: Control viewing angle (x, y, z directions)
- **Grid Resolution**: Customize output resolution via `lmax`, `res`, or `pxsize`
- **Weighting Schemes**: `:mass`, `:sph`, `:volume` or `:voronoi`. The default, `:auto`, takes `:mass` for stars and dark matter

!!! warning "`:mass` on particles is a mean, not a sum"
    A hydro cell has a volume, so `:mass` is extensive there and its pixels add up to the total
    mass. A particle has no volume, so `projection(particles, :mass)` returns the **mass-weighted
    mean particle mass** in each pixel. That map is worth having, it shows the particle mass
    spectrum and tells you at a glance whether the particles are equal mass, but it is not
    extensive, so summing it is not the total mass and the number you get drifts with the pixel
    size. The conserving map is `:sd`:

    ```julia
    sum(m.maps[:sd]) * (m.pixsize * m.scale.pc)^2   # Msol, from :Msol_pc2
    ```

    Mera prints the same hint when you ask for `:mass`.

### Related pages

- For a viewing direction that is not a box axis, see
  [Off-axis Projection](06_offaxis_Projection.md). The line-of-sight kinematics `:vlos` and
  `:σlos` exist only on that path.

## Environment Setup and Data Loading

### Package Configuration and Particle Data

Load particle data from N-body simulations including stellar particles, dark matter, and other particle types.

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

using Mera

# Load simulation metadata
# Replace with your simulation path and output number
info = getinfo(300, "$MERA_EXAMPLES/RAMSES/mw_L10")

# Load particle data (stellar particles, dark matter, etc.)
# Includes position, velocity, mass, and stellar population properties
particles = getparticles(info);
```

```julia
# Inspect the loaded particle data structure
# Shows available fields
particles.data
```

## Projection of Predefined Quantities

See the possible variables:

```julia
# Show all available projection quantities and their descriptions
# Displays particle-specific variables and derived quantities
projection()
```

## Projection of a Single Quantity in Different Directions (z,y,x)

Here we project the surface density in the z-direction of the data within a particular vertical range on a grid corresponding to level=9. Without `range_unit`, a range is a fraction of the box, from 0 to 1. Pass any object of type `PartDataType` (here: "particles") to the `projection` function and select a variable by a Symbol (here: `:sd` = `:surfacedensity` = `:Σ` in M⊙/pc²).

```julia
# Basic surface density projection in z-direction
# Projects stellar particles onto xy-plane with specified resolution
# Z-direction: projects particles onto xy-plane (face-on view)
# X-direction: projects particles onto yz-plane (edge-on view)
proj_z = projection(particles, :sd, :Msol_pc2, lmax=9, zrange=[0.45,0.55], verbose=false)
proj_x = projection(particles, :sd, :Msol_pc2, lmax=9, direction=:x, zrange=[0.45,0.55], verbose=false);
```

### Select a Range Related to a Center

See also in the documentation for: load data by selection

```julia
# Calculate box center coordinates for spatial selection
cv = (particles.boxlen / 2.) * particles.scale.kpc # provide the box-center in kpc
proj_z = projection(particles, :sd, :Msol_pc2, lmax=9,
                    xrange=[-10.,10.], yrange=[-10.,10.], zrange=[-2.,2.],
                    center=[cv,cv,cv], range_unit=:kpc);
```

Use the short notation for the box center `:bc` or `:boxcenter` for all dimensions (x,y,z):

```julia
# Use convenient box center notation for spatial selection
proj_z = projection(particles, :sd, :Msol_pc2, lmax=9,
                    xrange=[-10.,10.], yrange=[-10.,10.], zrange=[-2.,2.],
                    center=[:boxcenter], range_unit=:kpc);
```

```julia
# Alternative short notation using :bc
proj_z = projection(particles, :sd, :Msol_pc2, lmax=9,
                    xrange=[-10.,10.], yrange=[-10.,10.], zrange=[-2.,2.],
                    center=[:bc], range_unit=:kpc);
```

Use the box center notation for individual dimensions, here x,z:

```julia
# Mix explicit coordinates with box center notation
proj_z = projection(particles, :sd, :Msol_pc2, lmax=9,
                    xrange=[-10.,10.], yrange=[-10.,10.], zrange=[-2.,2.],
                    center=[:bc, 24., :bc], range_unit=:kpc);
```

### Get Multiple Quantities

Get several quantities with one function call by passing an array containing the selected variables (at least one entry). The keyword name for the units is now in plural.

```julia
# Project multiple quantities simultaneously
proj1_x = projection(particles, [:sd], units=[:Msol_pc2], lmax=9,
                     direction=:x,
                     xrange=[-10.,10.],
                     yrange=[-10.,10.],
                     zrange=[-2.,2.],
                     center=[24.,24.,24.],
                     range_unit=:kpc);
```

Pass an array containing several quantities to process and their corresponding units:

```julia
# Project surface density and x-velocity component together
proj1_z = projection(particles, [:sd, :vx], units=[:Msol_pc2, :km_s], lmax=9,
                     direction=:x,
                     xrange=[-10.,10.],
                     yrange=[-10.,10.],
                     zrange=[-2.,2.],
                     center=[24.,24.,24.],
                     range_unit=:kpc);
```

The function can be called without any keywords by preserving the following order: dataobject, variables, units

```julia
# Simplified syntax without explicit keywords
proj1_z = projection(particles, [:sd, :vx], [:Msol_pc2, :km_s], lmax=9,
                     direction=:x,
                     xrange=[-10.,10.],
                     yrange=[-10.,10.],
                     zrange=[-2.,2.],
                     center=[24.,24.,24.],
                     range_unit=:kpc);
```

If all selected variables should be of the same unit use the following arguments: dataobject, array of quantities, unit (no array needed)

```julia
# Project multiple velocity components with unified units
projvel_z = projection(particles, [:vx, :vy, :vz], :km_s, lmax=9,
                       xrange=[-10.,10.],
                       yrange=[-10.,10.],
                       zrange=[-2.,2.],
                       center=[24.,24.,24.],
                       range_unit=:kpc);
```

## Function Output

List the fields of the assigned object:

```julia
# Examine the structure of projection objects
propertynames(projvel_z)
```

The projected 2D maps are stored in a dictionary:

Two things to know before you reduce one of these maps.

**Empty pixels.** `:sd` is a deposited total divided by the pixel area, so a pixel with no
particle holds `0.0`. On the **axis-aligned** particle path a weighted-mean map such as `:v` or `:age` is one
deposited grid divided by another, so an empty pixel is `0/0`, which is `NaN`. Filter with
`isfinite` before you `sum` or `mean` such a map.

The split is not hydro against particles, it is the axis-aligned particle path against
everything else: off-axis particle maps, and hydro maps on both paths, write `0.0` in an empty
pixel.

**`maps[:mass]` is a mean.** Particles have no volume, so `:mass` is not extensive here. The map
holds the mass-weighted mean particle mass per pixel, which is a mass spectrum and an equal-mass
check, not a per-pixel total. For the mass per pixel use `:sd` and multiply by the pixel area:
`sum(m.maps[:sd]) * (m.pixsize * m.scale.pc)^2`.

**`mode=:sum` turns it into a total.** `projection(part, :mass, :Msol; mode=:sum)` returns the
mass in each pixel instead of the mean particle mass, and the map then sums to the mass of
everything projected. It agrees with `:sd` times the pixel area exactly, so either route is
fine; the default stays `:standard` so nothing already measured moves.

```julia
# Access the maps dictionary containing projection data
projvel_z.maps  # NaN for empty regions
```

The maps can be accessed by giving the name of the dictionary:

```julia
# Access individual projection maps by variable name
proj1_z.maps[:sd]
```

The units of the maps are stored in:

```julia
# Check units for each projected quantity
projvel_z.maps_unit
```

The following fields are helpful for further calculations or plots.

```julia
# Get coordinate ranges normalized to domain [0:1]
projvel_z.ranges
```

```julia
# Get coordinate ranges in code units
projvel_z.extent
```

```julia
# Get coordinate ranges relative to center (code units)
projvel_z.cextent
```

```julia
# Get aspect ratio between coordinate ranges
projvel_z.ratio  # the ratio between the two ranges
```

#### One conservation check

The deposit hands each particle out in shares that add to exactly one, so the `:sd` map times the
pixel area has to give back the mass it came from. `:mass` cannot be used for this, see above.

```julia
# :sd is the conserving particle map: pixels x pixel area = mass.
pcheck = projection(particles, :sd, :Msol_pc2, verbose=false)
```

## Plot Maps with PyPlot

```julia
proj_z = projection(particles, :sd, :Msol_pc2, lmax=9,
                    zrange=[-2.,2.], center=[:boxcenter], range_unit=:kpc,
                    verbose=false)
proj_x = projection(particles, :sd, :Msol_pc2, lmax=9,
                    zrange=[-2.,2.], center=[:boxcenter], range_unit=:kpc,
                    verbose=false,
                    direction = :x);
```

Python functions can be directly called in Julia, which gives the opportunity, e.g. to use the Matplotlib library.

```julia
using PyPlot
rc("figure", dpi=300); rc("savefig", dpi=300)
using ColorSchemes
cmap = ColorMap(ColorSchemes.lajolla.colors) # See http://www.fabiocrameri.ch/colourmaps.php
cmap2 = ColorMap(reverse(ColorSchemes.roma.colors))
```

```julia
figure(figsize=(10, 3.5))
subplot(1,2,1)
im = imshow( log10.( permutedims(proj_z.maps[:sd])), cmap=cmap, aspect=proj_z.ratio, origin="lower", extent=getextent(proj_z, :kpc; center=true), vmin=-0.5, vmax=1.5)
xlabel("x [kpc]")
ylabel("y [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(\Sigma) \ [M_{\odot} pc^{-2}]}")

subplot(1,2,2)
im = imshow( log10.( permutedims(proj_x.maps[:sd])), cmap=cmap, origin="lower", extent=getextent(proj_x, :kpc; center=true), vmin=-0.5, vmax=3)
xlabel("y [kpc]")
ylabel("z [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(\Sigma) \ [M_{\odot} pc^{-2}]}",orientation="horizontal", pad=0.2);
tight_layout()
```

Project a specific spatial range and plot the axes of the map relative to the center of the box (keyword `data_center`):

```julia
proj_z = projection(particles, :sd, :Msol_pc2, lmax=9,
                    xrange=[-10.,0.], yrange=[-10.,0.], zrange=[-2.,2.], center=[:boxcenter], range_unit=:kpc,
                    verbose=false,
                    data_center=[24.,24.,24.], data_center_unit=:kpc)
proj_x = projection(particles, :sd, :Msol_pc2, lmax=9,
                    xrange=[-10.,0.], yrange=[-10.,0.], zrange=[-2.,2.], center=[:boxcenter], range_unit=:kpc,
                    verbose=false,
                    data_center=[24.,24.,24.], data_center_unit=:kpc,
                    direction = :x);
```

```julia
figure(figsize=(10, 3.5))
subplot(1,2,1)
im = imshow( log10.( permutedims(proj_z.maps[:sd])), cmap=cmap, aspect=proj_z.ratio, origin="lower", extent=getextent(proj_z, :kpc; center=true), vmin=-0.5, vmax=2.)
xlabel("x [kpc]")
ylabel("y [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(\Sigma) \ [M_{\odot} pc^{-2}]}")

subplot(1,2,2)
im = imshow( log10.( permutedims(proj_x.maps[:sd])), cmap=cmap, origin="lower", extent=getextent(proj_x, :kpc; center=true), vmin=-0.5, vmax=3)
xlabel("y [kpc]")
ylabel("z [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(\Sigma) \ [M_{\odot} pc^{-2}]}",orientation="horizontal", pad=0.2);
tight_layout()
```

Plot the axes of the map relative to the center of the map (keyword `data_center`):

```julia
proj_z = projection(particles, :sd, :Msol_pc2, lmax=9,
                    xrange=[-10.,0.], yrange=[-10.,0.], zrange=[-2.,2.], center=[:boxcenter], range_unit=:kpc,
                    verbose=false,
                    data_center=[19.,19.,24.], data_center_unit=:kpc)
proj_x = projection(particles, :sd, :Msol_pc2, lmax=9,
                    xrange=[-10.,0.], yrange=[-10.,0.], zrange=[-2.,2.], center=[:boxcenter], range_unit=:kpc,
                    verbose=false,
                    data_center=[19.,19.,24.], data_center_unit=:kpc,
                    direction = :x);
```

```julia
figure(figsize=(10, 3.5))
subplot(1,2,1)
im = imshow( log10.( permutedims(proj_z.maps[:sd])), cmap=cmap, aspect=proj_z.ratio, origin="lower", extent=getextent(proj_z, :kpc; center=true), vmin=-0.5, vmax=2.)
xlabel("x [kpc]")
ylabel("y [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(\Sigma) \ [M_{\odot} pc^{-2}]}")

subplot(1,2,2)
im = imshow( log10.( permutedims(proj_x.maps[:sd])), cmap=cmap, origin="lower", extent=getextent(proj_x, :kpc; center=true), vmin=-0.5, vmax=3)
xlabel("y [kpc]")
ylabel("z [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(\Sigma) \ [M_{\odot} pc^{-2}]}",orientation="horizontal", pad=0.2);
tight_layout()
```

## Projections of Derived Kinematic Data

#### Use quantities in cartesian coordinates:

Project the following derived data
(mass weighted by default): The absolute value of the velocity :v, the velocity dispersion :σ in different directions and the kinetic energy :ekin. The Julia language supports Unicode characters and can be inserted by e.g. "\sigma + tab-key" leading to: **σ**.

```julia
# σ: Total 3D velocity dispersion = √(σx² + σy² + σz²)
# σx, σy, σz: Velocity dispersions along coordinate axes
proj_z = projection(particles, [:v, :σ, :σx, :σy, :σz, :ekin],
                    units=[:km_s,:km_s,:km_s,:km_s,:km_s,:erg],
                    lmax=9,
                    xrange=[-10.,10.], yrange=[-10.,10.], zrange=[-2.,2.],
                    center=[24.,24.,24.], range_unit=:kpc);
```

For the velocity dispersion additional maps are created that lead to the mass-weighted quantity:
E. g.: σx = sqrt( <vx^2> - < vx >^2 )

```julia
proj_z.maps # NaN indicates that there are no particles for the available grid.
```

```julia
proj_z.maps_unit
```

```julia
usedmemory(proj_z);
```

```julia
figure(figsize=(10, 5.5))

subplot(2, 3, 1)
title("v [km/s]")
imshow( (permutedims(proj_z.maps[:v])  ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true), vmax=300.)
colorbar()

subplot(2, 3, 2)
title("σ [km/s]")
imshow( (permutedims(proj_z.maps[:σ])  ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(2, 3, 3)
title("Ekin [erg]")
imshow( log10.(permutedims(proj_z.maps[:ekin]) ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(2, 3, 4)
title("σx [km/s]")
imshow( (permutedims(proj_z.maps[:σx])   ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(2, 3, 5)
title("σy [km/s]")
imshow( (permutedims(proj_z.maps[:σy])  ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(2, 3, 6)
title("σz [km/s]")
imshow( (permutedims(proj_z.maps[:σz])  ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar();
```

#### Use quantities in cylindrical coordinates:
#### Face-on disc (z-direction)
For the cylindrical or spherical components of a quantity, the center of the coordinate system is needed. It is given by the keyword `data_center`, in the unit `data_center_unit`; without it, `center` is used. Quantities that are based on cartesian coordinates can be given in the same call.

```julia
# σr_cylinder: Radial velocity dispersion in cylindrical coordinates
# σϕ_cylinder: Azimuthal velocity dispersion (tangential motions)
proj_z = projection(particles, [:v, :σ, :σx, :σy, :ϕ, :r_cylinder, :vr_cylinder, :vϕ_cylinder, :σr_cylinder, :σϕ_cylinder],
                    units=[:km_s,:km_s,:km_s, :km_s, :standard, :kpc, :km_s, :km_s, :km_s, :km_s],
                    xrange=[-10.,10.], yrange=[-10.,10.], zrange=[-2.,2.],
                    center=[:boxcenter], range_unit=:kpc,
                    data_center=[24.,24.,24.], data_center_unit=:kpc);
```

```julia
proj_z.maps
```

```julia
proj_z.maps_unit
```

```julia
figure(figsize=(10, 8.5))

subplot(3, 3, 1)
title("Radius [kpc]")
imshow( permutedims(proj_z.maps[:r_cylinder]  ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 2)
title("vr [km/s]")
imshow( permutedims(proj_z.maps[:vr_cylinder] ), cmap="seismic", origin="lower", extent=getextent(proj_z, :kpc; center=true), vmin=-50.,vmax=50.)
colorbar()

subplot(3, 3, 3)
title("vϕ [km/s]")
imshow( permutedims(proj_z.maps[:vϕ_cylinder]  ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 4)
title("ϕ-angle")
imshow( (permutedims(proj_z.maps[:ϕ]) ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 5)
title("σr [km/s]")
imshow( permutedims(proj_z.maps[:σr_cylinder]  ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 6)
title("σϕ [km/s]")
imshow( permutedims(proj_z.maps[:σϕ_cylinder] ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 7)
title("σ [km/s]")
imshow( (permutedims(proj_z.maps[:σ]) ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 8)
title("σx [km/s]")
imshow( permutedims(proj_z.maps[:σx]  ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 9)
title("σy [km/s]")
imshow( permutedims(proj_z.maps[:σy] ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar();
```

## Project on a Coarser Grid

### lmax
By default the map is projected on a grid of 2^lmax pixels per dimension, with `lmax` the maximum
loaded level. Choose a smaller or larger level with the keyword `lmax` (independent of the maximum
level of the simulation) to project on a coarser or finer grid. A larger `lmax` adds pixels, not
information: nothing is interpolated.

```julia
# lmax=6: Uses AMR level 6 → 2^6 = 64x64 effective grid cells
proj_z = projection(particles,
                    [:v, :σ, :σx, :σy, :σz, :vr_cylinder, :vϕ_cylinder, :σr_cylinder, :σϕ_cylinder],
                    :km_s,
                    xrange=[-10.,10.], yrange=[-10.,10.], zrange=[-2.,2.],
                    center=[:boxcenter], range_unit=:kpc,
                    lmax=6);
```

`maps` holds the projection on the grid you asked for, and only that one. There is no second
copy at the maximum loaded level. The `maps_lmax` field on the returned object is a leftover: it
is created empty and never written to, so it always prints as an empty `SortedDict`.

```julia
proj_z.maps
```

```julia
proj_z.maps_unit
```

```julia
figure(figsize=(10, 8.5))

subplot(3, 3, 1)
title("|v| [km/s]")
imshow( permutedims(proj_z.maps[:v]  ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true), vmax=300.)
colorbar()

subplot(3, 3, 2)
title("vr [km/s]")
imshow( permutedims(proj_z.maps[:vr_cylinder] ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true), vmin=-200.,vmax=200.)
colorbar()

subplot(3, 3, 3)
title("vϕ [km/s]")
imshow( permutedims(proj_z.maps[:vϕ_cylinder]  ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 4)
title("σz [km/s]")
imshow( (permutedims(proj_z.maps[:σz]) ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 5)
title("σr [km/s]")
imshow( (permutedims(proj_z.maps[:σr_cylinder]  )), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 6)
title("σϕ [km/s]")
imshow( (permutedims(proj_z.maps[:σϕ_cylinder] )), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 7)
title("σ [km/s]")
imshow( (permutedims(proj_z.maps[:σ]) ), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 8)
title("σx [km/s]")
imshow( (permutedims(proj_z.maps[:σx]  )), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar()

subplot(3, 3, 9)
title("σy [km/s]")
imshow( (permutedims(proj_z.maps[:σy] )), cmap=cmap2, origin="lower", extent=getextent(proj_z, :kpc; center=true))
colorbar();
```

### pxsize
Fix the physical size of a map pixel. `pxsize` overrides `lmax` and `res`. The related keyword
`res` takes a plain pixel count for the whole box (`res = 2^lmax`, which is what `lmax` sets
above); the examples here use `pxsize`, because the physical size is usually what you want to hold
fixed.

```julia
# pxsize=[0.5, :kpc]: 0.5 kpc pixels (~96x96 over the 48 kpc box)
proj_z = projection(particles,
                    [:v, :σ, :σx, :σy, :σz, :vr_cylinder, :vϕ_cylinder, :σr_cylinder, :σϕ_cylinder],
                    :km_s,
                    xrange=[-10.,10.], yrange=[-10.,10.], zrange=[-2.,2.],
                    center=[:boxcenter], range_unit=:kpc,
                    pxsize=[0.5, :kpc]);
```

### pxsize in another length unit
The same request written in pc. The data is projected to a grid with a pixel size that is closest
to the given number, but not larger. Read the size actually used from `proj.pixsize`.

```julia
# pxsize=[100.,:pc]: Each pixel represents ~100 pc physical size
proj_z = projection(particles,
                    [:v, :σ, :σx, :σy, :σz, :vr_cylinder, :vϕ_cylinder, :σr_cylinder, :σϕ_cylinder],
                    :km_s,
                    xrange=[-10.,10.], yrange=[-10.,10.], zrange=[-2.,2.],
                    center=[:boxcenter], range_unit=:kpc,
                    pxsize=[100., :pc]);
```

## Projection of the Birth/Age-Time

Project the average birth-time of the particles to the grid:

```julia
# :birth - Absolute formation time in simulation units (when star formed)
proj_z = projection(particles, :birth, :Myr,
                    lmax=8,  zrange=[0.45,0.55], center=[0.,0.,0.], verbose=false);
proj_x = projection(particles, :birth, :Myr,
                    lmax=8,  zrange=[0.45,0.55], center=[0.,0.,0.], direction=:x, verbose=false);
```

```julia
figure(figsize=(10, 3.5))
subplot(1,2,1)
im = imshow( log10.( permutedims(proj_z.maps[:birth])), cmap=cmap2, aspect=proj_z.ratio, origin="lower", extent=getextent(proj_z, :kpc; center=true))
xlabel("x [kpc]")
ylabel("y [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(Birth) \ [Myr]}")

subplot(1,2,2)
im = imshow( log10.( permutedims(proj_x.maps[:birth])), cmap=cmap2, origin="lower", extent=getextent(proj_x, :kpc; center=true))
xlabel("y [kpc]")
ylabel("z [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(Birth) \ [Myr]}",orientation="horizontal", pad=0.2);
tight_layout()
```

Project the average age of the particles to the grid. The age is taken relative to the loaded snapshot time by default.

```julia
# :age - Relative age = snapshot_time - birth_time (how old star is now)
proj_z = projection(particles, :age, :Myr,
                    lmax=8,  zrange=[0.45,0.55], center=[0.,0.,0.], verbose=false);
proj_x = projection(particles, :age, :Myr,
                    lmax=8,  zrange=[0.45,0.55], direction=:x,  center=[0.,0.,0.], verbose=false);
```

The reference time (code units) for the age calculation:

```julia
proj_z.ref_time
```

```julia
figure(figsize=(10, 3.5))
subplot(1,2,1)
im = imshow( log10.( permutedims(proj_z.maps[:age])), cmap=cmap2, aspect=proj_z.ratio, origin="lower", extent=getextent(proj_z, :kpc; center=true))
xlabel("x [kpc]")
ylabel("y [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(Age) \ [Myr]}")

subplot(1,2,2)
im = imshow( log10.( permutedims(proj_x.maps[:age])), cmap=cmap2, origin="lower", extent=getextent(proj_x, :kpc; center=true))
xlabel("y [kpc]")
ylabel("z [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(Age) \ [Myr]}",orientation="horizontal", pad=0.2);
tight_layout()
```

Project the average age of the particles relative to a given reference time. With `ref_time=0.` the ages are negative, because all these stars formed after the time 0:

```julia
proj_z = projection(particles, :age, :Myr, ref_time=0.,
                    lmax=8,  zrange=[0.45,0.55], center=[0.,0.,0.], verbose=false);
proj_x = projection(particles, :age, :Myr, ref_time = 0.,
                    lmax=8,  zrange=[0.45,0.55], center=[0.,0.,0.], direction=:x, verbose=false);
```

The reference time (code units) for the age calculation:

```julia
proj_z.ref_time
```

```julia
figure(figsize=(10, 3.5))
subplot(1,2,1)
im = imshow( ( permutedims(proj_z.maps[:age])), cmap=cmap2, aspect=proj_z.ratio, origin="lower", extent=getextent(proj_z, :kpc; center=true))
xlabel("x [kpc]")
ylabel("y [kpc]")
cb = colorbar(im, label=L"\mathrm{Age \ [Myr]}")

subplot(1,2,2)
im = imshow( ( permutedims(proj_x.maps[:age])), cmap=cmap2, origin="lower", extent=getextent(proj_x, :kpc; center=true))
xlabel("y [kpc]")
ylabel("z [kpc]")
cb = colorbar(im, label=L"\mathrm{Age \ [Myr]}",orientation="horizontal", pad=0.2);
tight_layout()
```

## Projection of Masked Data

Keep only the particles older than 400 Myr. The mask is an array with one `true` or `false` per particle, and only the particles with `true` are projected:

```julia
mask = getvar(particles, :age, :Myr) .> 400. ;
```

```julia
proj_z = projection(particles, :age, :Myr, mask=mask,
                    lmax=8,  zrange=[0.45,0.55], center=[0.,0.,0.]);
proj_x = projection(particles, :age, :Myr, mask=mask,
                    lmax=8,  zrange=[0.45,0.55], center=[0.,0.,0.], direction=:x);
```

```julia
figure(figsize=(10, 3.5))
subplot(1,2,1)
im = imshow( log10.( permutedims(proj_z.maps[:age])), cmap=cmap2, aspect=proj_z.ratio, origin="lower", extent=getextent(proj_z, :kpc; center=true))
xlabel("x [kpc]")
ylabel("y [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(Age) \ [Myr]}")

subplot(1,2,2)
im = imshow( log10.( permutedims(proj_x.maps[:age])), cmap=cmap2, origin="lower", extent=getextent(proj_x, :kpc; center=true))
xlabel("y [kpc]")
ylabel("z [kpc]")
cb = colorbar(im, label=L"\mathrm{log10(Age) \ [Myr]}",orientation="horizontal", pad=0.2);
tight_layout()
```

## Summary

### Key Accomplishments
In this tutorial, you have learned to:
- Create basic particle projections with mass weighting
- Configure custom resolution and spatial extent
- Generate projections along different axes
- Perform age-based stellar population analysis
- Access and analyze projection data arrays

### Particle Projection Capabilities
- **Stellar Properties**: age, metallicity and birth-time maps, plus `:sd` for the mass
  surface density. `:mass` itself is a mean, not a sum, see the warning at the top of the page
- **Kinematic Analysis**: Velocity component projections
- **Population Studies**: Age gradients and stellar distribution analysis
- **Multi-component**: Separate star and dark matter projections
- **Weighting**: `weighting=:mass` puts each particle into the pixel at its position, the default
  for stars and dark matter. `:sph` spreads each particle over the distance to its neighbours,
  which gives a smooth map of few particles. `:volume` and `:voronoi` need a volume for each
  particle, which RAMSES particles do not have. There is no `:number` weighting, and none is needed. When the particles
  have equal mass, a mass-weighted map *is* a number-weighted map


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/06_particles_Projection
