# Subregions API Reference

Functions for defining and working with spatial subregions using different geometric shapes.

## Which data types

Both functions dispatch on `DataSetType`, so they work on **every** data type Mera loads. The tutorials
cover hydro, gravity, particles, clumps and sinks. RT has no tutorial on regions, but the same code
supports it.

| data type | `subregion` | `shellregion` | `cell=` | `:fraction` |
|---|---|---|---|---|
| hydro | yes | yes | yes | yes |
| gravity | yes | yes | yes | yes |
| RT | yes | yes | yes | yes |
| particles | yes | yes | ignored (points) | no |
| clumps | yes | yes | ignored (points) | no |
| sinks | yes | yes | ignored (points) | no |

`cell=` decides whether a cell on the border is included whole or by its centre, so it is
meaningful only for AMR cell data. Particles, clumps and sinks are points: they are in or out, and
the keyword is accepted and ignored.

`:fraction` is the better answer for cell data: the region value form,
`subregion(gas, sphere(10.))`, gives each border cell the part of it that lies inside. The shape
symbols shown here (`:sphere`, `:cylinder`, `:cuboid`) keep the whole-or-nothing rule. See
**What the fraction is applied to** below.

Both share their work among all threads of Julia, and the result is the same with any number of threads.
`max_threads=N` limits a single call. [Multi-Threading](../multi-threading/multi-threading_intro.md) says
how to start Julia with more, also in a notebook.

### What the fraction is applied to

Only quantities that measure **how much** there is in a cell are scaled by the fraction: mass,
volume, and the energies built from them. A quantity that describes what the gas is *like* keeps
its value, because that value is the same whichever part of the cell you keep. Density,
temperature, potential and field strength are all of this second kind.

Everything follows from `:volume`. Hydro also scales `:mass`, because it is the only cell type
that carries a density. Magnetic energy is `0.5·B²·V`, so it is scaled through the volume, while
`:bmag` itself is not. RT has nothing to scale: `:Np_total`, `:rad_energy_density` and
`:photoionizations` are all per unit volume already. For an RT total, multiply by the volume
yourself and the fraction comes with it:

```julia
s = subregion(rt, sphere(10.))
total_photons = sum(getvar(s, :Np_total) .* getvar(s, :volume))
```

!!! tip "Gravity energies: cut the hydro object the same way"
    `:gravitational_energy`, `:total_binding_energy` and `:Fg` are each a mass multiplied by a
    field quantity, the potential or the acceleration. Gravity carries no density, so the mass comes
    from the hydro object you pass in, and the fraction that matters is therefore the **hydro**
    object's. Cut both with the same region:

    ```julia
    R  = sphere(10.)
    gs = subregion(grav, R)
    hs = subregion(gas,  R)        # same region, so the same boundary cells
    sum(getvar(gs, hs, :total_binding_energy))
    ```

    Mera refuses a hydro object that was cut a different way, or not cut at all. It compares the
    cell indices of both objects, not only how many there are, so a different cut is refused even
    when it holds the same number of cells. The error names what to fix.

!!! note "Periodic boxes: only the classic calls wrap"
    `subregion(obj, :sphere; …, periodic=true)` and the other classic shapes, and `shellregion`,
    wrap around the box faces on every data type. `periodic=(x=true, y=true, z=false)` wraps only
    some axes, and a cylinder wraps only in its two radial directions. Region values
    (`sphere(10.)` and the others) are always clipped at the faces. Mera never wraps on its own;
    `info.boundaries` reports what the namelist says. See [Periodic Boxes](../periodic_boxes.md).

Every shape, keyword and trap on one page: [Subregions cheatsheet](../subregions_cheatsheet.md).

## Exported Functions

### Main Subregion Functions
- [`subregion`](@ref): Unified interface for all geometric subregions
- [`shellregion`](@ref): Unified interface for all shell (hollow) regions

## Supported Geometric Shapes

### Cuboid/Box Regions
- **Usage**: `subregion(data, :cuboid, ...)`
- **Shape**: Box/rectangular regions defined by x, y, z ranges
- **Parameters**: `xrange`, `yrange`, `zrange`, `center`

### Cylindrical Regions  
- **Solid**: `subregion(data, :cylinder, ...)`
- **Shell**: `shellregion(data, :cylinder, ...)`
- **Shape**: Cylinder defined by radius and height
- **Parameters**: `radius`, `height` (half-height), `center`; along z only. For a tilted cylinder use `cylinder(r, h; axis=[x, y, z])`

### Spherical Regions
- **Solid**: `subregion(data, :sphere, ...)`
- **Shell**: `shellregion(data, :sphere, ...)`
- **Shape**: ball defined by radius
- **Parameters**: `radius`, `center`
- **Shell Parameters**: `radius=[inner, outer]` for hollow shells

## Usage Examples

### Solid Regions
```julia
# Cuboid selection
subregion(data, :cuboid, xrange=[0.3, 0.7], yrange=[0.3, 0.7])

# Cylindrical selection  
subregion(data, :cylinder, radius=10., height=5., center=[24,24,24], range_unit=:kpc)

# Spherical selection
subregion(data, :sphere, radius=15., center=[24,24,24], range_unit=:kpc)
```

### Shell Regions
```julia
# Cylindrical shell (annular cylinder)
shellregion(data, :cylinder, radius=[5., 10.], height=2., center=[:bc], range_unit=:kpc)

# Spherical shell (hollow sphere)
shellregion(data, :sphere, radius=[8., 12.], center=[:bc], range_unit=:kpc)
```

## Coordinate Systems & Parameters

### Common Parameters
- **`center`**: Spatial center coordinates `[x, y, z]`, or `[:bc]` for the box center. Left out, it is the corner of the box
- **`range_unit`**: Units for spatial parameters (`:kpc`, `:pc`, `:Mpc`). Left out, they are fractions of the box (0 to 1)
- **`inverse`**: Select region outside the specified geometry
- **`periodic`**: wrap the region around the box faces (`true`, or per axis `(x=true, y=true, z=false)`)
- **`verbose`**: Control output verbosity

### Cuboid Parameters
- **`xrange`**, **`yrange`**, **`zrange`**: `[min, max]` ranges for each axis

### Cylindrical Parameters  
- **`radius`**: Cylinder radius (solid) or `[inner, outer]` (shell)
- **`height`**: half-height (the cylinder spans ±height, so its total height is 2×height)
- **`direction`**: only `:z` is supported; another value is an error

### Spherical Parameters
- **`radius`**: ball radius (solid) or `[inner, outer]` (shell)

## Composable regions with cell splitting

*Reference for the value-type API. For the same material derived step by step on real data,
one sphere measured three ways, the mass ledger, and how exact "exact" is, see
[Get Subregions](../03_hydro_Get_Subregions.md).*

Alongside the symbol API (`subregion(data, :sphere; …)`), `subregion` accepts a **region value
type** ([`sphere`](@ref), [`cuboid`](@ref), [`cylinder`](@ref), [`sphericalshell`](@ref), [`cylindricalshell`](@ref)). With
`split=true` (the default for this form), cells straddling the region boundary are **split**:
each kept cell carries a `:fraction ∈ (0,1]` equal to the volume fraction inside the region, and
[`getvar`](@ref)`(:mass)` / `(:volume)` / [`msum`](@ref) report the in-region totals. How close
this is depends on the shape (see [Accuracy of the splitting](#Accuracy-of-the-splitting)): a
box, and a cylinder or ring along a grid axis, are exact to rounding; a sphere of radius `R`
returns `(4/3)πR³` to about one part in 10⁴ or better once `R` spans two cells.

```julia
gas_in = subregion(gas, sphere(20.0; center=[:bc], range_unit=:kpc))   # split=true
msum(gas_in, :Msol)        # enclosed mass (boundary cells weighted by their inside-fraction)

subregion(gas, cuboid(xrange=[-10,10], yrange=[-10,10], zrange=[-2,2], range_unit=:kpc))
subregion(gas, sphericalshell(10.0, 20.0; range_unit=:kpc))
subregion(gas, cylindricalshell(3.0, 8.0, 4.0; range_unit=:kpc))   # value-type analogue of shellregion(:cylinder)
subregion(gas, cylinder(15.0, 3.0; range_unit=:kpc); split=false)      # classic whole-cell selection
```

`split=false` reproduces the classic centre-inside, whole-cell selection (no `:fraction`).
`inverse=true` selects the complement. The region types ([`AbstractRegion`](@ref),
[`sphere`](@ref), [`cuboid`](@ref), [`cylinder`](@ref), [`sphericalshell`](@ref),
[`cylindricalshell`](@ref)) are listed in the [API reference](../api.md#Types).

The value-type form works on **all data types**: hydro, gravity and RT (AMR cells, with exact
volume splitting and a `:fraction` column), and particles, where it is a point-membership test
(particles are points, so `split`/`nsub` do not apply and no `:fraction` is attached; only the gas
cells of a moving mesh, particles with a `:volume`, can be cut, with `split=true`).

```julia
subregion(particles, sphere(20.0; range_unit=:kpc))                    # stars/DM inside a ball
subregion(particles, sphere(20.0; range_unit=:kpc) \ cylinder(5.0, 30.0; range_unit=:kpc))
subregion(gravity,   sphere(20.0; range_unit=:kpc))                    # split gravity cells
```

### Boolean combinations

Regions compose with the operators `∩` (intersection), `∪` (union), `\` (difference) and `!`
(complement), each result is itself a region, so they nest. The children may even have
different centres.

Type `∩` as `\cap` then TAB and `∪` as `\cup` then TAB, in the REPL, Jupyter or VS Code. Unicode
is never required: `A & B`, `A | B`, `intersect(A, B)`, `union(A, B)` and `setdiff(A, B)` are the
same operations spelled in ASCII.

```julia
subregion(gas, sphere(20.0; range_unit=:kpc) \ cylinder(5.0, 30.0; range_unit=:kpc))  # ball, cylinder drilled out
subregion(gas, sphere(20.0; range_unit=:kpc) ∩ cuboid(xrange=[-10,10], yrange=[-10,10], zrange=[-3,3], range_unit=:kpc))
subregion(gas, !sphere(20.0; range_unit=:kpc))                                        # everything outside the ball
```

### Tilted cylinders, disks and shells (arbitrary axis)

`cylinder` **and `cylindricalshell`** take an `axis`, their symmetry direction, so you can select
an inclined disk, cylinder or annulus. The default `[0,0,1]` is the classic z-aligned case, and the
volume does not depend on the orientation.

`axis` is **any non-zero 3-vector giving a direction in the simulation's own x, y, z frame**. Three
things do not matter, so you rarely have to tidy a vector before passing it:

- **Its length.** It is normalised internally, so `[0,0,1]` and `[0,0,7.3]` select the same cells.
- **Its sign.** It marks an axis, not a way up, so `[0,0,1]` and `[0,0,-1]` are the same region.
- **Its element type.** `[1,0,2]` and `[1.0,0.0,2.0]` behave identically.

It carries no units, because it is a direction: `range_unit` applies to the radius and height, never
to `axis`. Anything that yields a 3-vector will do, a hand-written direction, an eigenvector, a
field direction, or a measured angular momentum. A thin cylinder is a disk:

```julia
subregion(gas, cylinder(15.0, 1.0; axis=[1,0,2], range_unit=:kpc))   # a thin disk, tilted in the x-z plane

# A disk aligned with the galaxy's own spin. `face_on` measures the angular momentum
# for you, and `.angmom` is the vector to hand to `axis`.
spin = face_on(gas).angmom
subregion(gas, cylinder(15.0, 1.0; axis=spin, center=[:bc], range_unit=:kpc))
```

![Tilted disks](../assets/regions/tilted_disk.png)

*The same thin disk projected along z for three `axis` directions, face-on (a circle) and two
tilts (foreshortened ellipses).*

A shell tilts the same way, which is what you want for an annulus in the plane of an inclined disk:

```julia
subregion(gas, cylindricalshell(5.0, 10.0, 4.0; axis=spin, center=[:bc], range_unit=:kpc))
```

Two shapes need no `axis`. `sphere` and `sphericalshell` are the same in every orientation, so
tilting them would change nothing. `cuboid` is **axis-aligned only**: its faces are always parallel
to the box axes. That is deliberate rather than an oversight, because an axis-aligned box is the one
shape whose inside-fraction is a simple product of three overlaps, exact to rounding. For a tilted
slab use a thin `cylinder`, which has an axis.

### Accuracy of the splitting

How the inside-fraction of a boundary cell is found depends on the shape:

| region | method | accuracy |
|---|---|---|
| `cuboid` | product of the overlaps along x, y and z | exact to rounding |
| `cylinder`, `cylindricalshell` along x, y or z | overlap along the axis times the area of the disc inside the cell, in closed form | exact to rounding |
| `sphere`, `sphericalshell` | columns through the cell, each with its exact length inside the sphere | about 10⁻⁵ for a radius of 10 cells, 10⁻⁶ at 40 cells; ~1 % for a sphere of a quarter cell |
| tilted `cylinder`, `cylindricalshell` | columns along the grid axis closest to the cylinder axis, each cut exactly by the mantle and the caps | a few 10⁻⁴ or better |
| `!A` | one minus the fraction of `A` | as `A` |
| `A ∩ B`, `A ∪ B`, `A \ B` | inclusion and exclusion; in cells that both boundaries cut, `nsub^3` points tell which share of the smaller part lies in the other one | about 10⁻⁵ for regions of many cells, a few 10⁻³ for those of a few cells or thinner than one, see [Joined regions](#Joined-regions) |

A cell is taken as fully inside or outside from its nearest and farthest point, not from its
corners, so a region smaller or thinner than one cell is still found. Splitting is much more
accurate than whole-cell selection. For a sphere the whole-cell volume error stays at the
0.5 to 1.5 % level and jumps around (it depends on which cell centres fall inside), while the split
error is orders of magnitude smaller and falls smoothly as the cells shrink:

![Region splitting accuracy](../assets/regions/split_accuracy.webp)

`nsub` sets the number of points for the joint part of combined regions (`nsub^3`) and the least number
of columns per axis for spheres and tilted cylinders (twice `nsub`). Only boundary cells cost more than an O(1)
test. The figure is made by `docs/make_region_figures.jl`; `test/55_region_algebra_tests.jl` checks
the volumes against the analytic values.

### Joined regions

The parts add up. For any two regions, and on cells of any size, these rules hold to rounding, about
10⁻¹⁵ of the volume:

```math
|A \cup B| + |A \cap B| = |A| + |B| \qquad\qquad |A \setminus B| + |A \cap B| = |A|
```

A region and its complement `!A` give the whole box. The reason is that `∪`, `∩` and `\` take the same number
for the part of a cell that lies in both regions. So the rules say nothing about how good this number is.
That was measured with exact formulas, for two balls, two boxes, a ball cut by a plane and half a cylinder
at 300 random places each. The volume of `A ∩ B` is off by:

| width of the shapes | typical error | largest error |
|---|---|---|
| 1 cell | 1 to 4 % | 23 % |
| 2 cells | 0.4 to 0.9 % | 5 % |
| 4 cells | 0.1 to 0.3 % | 1 % |
| 8 cells | 0.02 to 0.06 % | 0.8 % |
| 16 cells | 0.004 to 0.014 % | 0.06 % |

The largest errors belong to pairs that hardly overlap. `nsub=16` instead of 8 mostly makes the errors 2 to 4
times smaller, at 8 times the work in the cells that both edges cut.

In three cases the rules hold less exactly, up to about 0.03 of a cell in each cell that both edges cut. For a
region much smaller than a cell this can be all of it:

- `A ∩ !B` is the same region as `A \ B`, but it is counted with other points. Write `A \ B` where the
  parts have to add up.
- With `refine` or `refine_to` the pieces of a cell are counted again.
- The gas cells of a moving mesh are taken as balls, and a ball counts as full when the cube around it
  does. So now and then `A ∪ B` is too large by up to 0.01 of a cell.

### Projections of split regions

The `:fraction` carries through to [`projection`](@ref) automatically: projection takes its mass
weight from `getvar(:mass)`, which honours `:fraction`, so a projection of a split subregion is
**region-clipped**: boundary cells are dimmed by their inside-fraction (a smooth, anti-aliased edge
instead of a blocky one), and a `:sd` map integrates to the enclosed mass of the subregion.

```julia
ball = subregion(gas, sphere(20.0; range_unit=:kpc))                                  # split=true
projection(ball, :sd, :Msol_pc2; pxsize=[100., :pc])                                  # clipped Σ-map
projection(subregion(gas, sphere(20.0; range_unit=:kpc) \ cylinder(5.0, 40.0; range_unit=:kpc)), :sd, :Msol_pc2)
```

![Projection of split regions](../assets/regions/region_projection.webp)

*Left → right: a sphere selected with whole cells (blocky edge), the same sphere with split
cells (smooth edge), and a composite `sphere \ cylinder` (a ball with a cylindrical hole).*

## Additional Analysis Functions

- [`getextent`](@ref): Get spatial extent information  
- [`center_of_mass`](@ref) / [`com`](@ref): Calculate center of mass
- [`getpositions`](@ref): Extract position data
- [`getvelocities`](@ref): Extract velocity data

---
*For complete function documentation: see the [Complete API Reference](../api.md).*

## Function Reference

```@docs
subregion
shellregion
@region
sphere
cylinder
cuboid
sphericalshell
cylindricalshell
```
