```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: 42_athena_First_Inspection.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# Athena++: First Inspection

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `42_athena_First_Inspection.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/42_athena_First_Inspection.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


Athena++ writes `.athdf` HDF5 files, with the domain split into MeshBlocks that can be refined
independently. This page opens one, looks at the refinement, and makes a map.

The run is **AM06**: the hot, magnetised gas of a galaxy cluster, sloshing back and forth in the
cluster's gravity. With five refinement levels and about 22 million cells it is also a fair test of
whether the machinery holds up on something real.

!!! note "You can download this snapshot"
    It is the `AM06` sample from the yt project:

    ```bash
    curl -O https://yt-project.org/data/AM06.tar.gz
    tar xzf AM06.tar.gz
    ```

## 1. One call to see everything

```julia
using Mera, CairoMakie

path = joinpath(get(ENV, "MERA_EXAMPLES", "/path/to/simulations"), "ATHENA/athena_AM06/AM06")

# Athena++ stores neither its units nor the gas composition in the output.
# This run counts in kpc, solar masses and Myr; the hot gas is fully ionised.
kpc, Msun, Myr = 3.0857e21, 1.9884e33, 3.1558e13                # cm, g, s
units = (unit_length = kpc, unit_density = Msun / kpc^3, unit_velocity = kpc / Myr)

ql = quicklook(500; path, units..., X_frac=0.76, mu=0.59);
```

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.13.0+multicode | Julia 1.13.5 | 4 threads
[Mera]: quicklook output 500, reading gas: 2026-12-27T20:52:18.684
   5300 CPU file(s), levels 7-11 of 11  (full resolution)
   projecting 3 gas map(s) [z, x, y] and the phase diagram from 21708800 cells
┌─ Mera quicklook ── output 500 (Athena++) ───────────────
│ box        : 4 Mpc      levels 7–11  (finest 1.953 kpc)
│ grid       : ndim 3 · ncpu 5300 · nvarh 8
│ time       : 5 Gyr
│ read       : 21708800 cells  (full resolution)
│ gas mass   : 9.392e13 M⊙
│ n_H range  : 1.511e-6 … 0.03555 cm⁻³
│ T range    : 4.218e6 … 9.967e7 K
└─ 12.4 s ──────────────────────────────────
[Mera]: quicklook output 500 finished: 2026-12-27T20:52:28.926
```

```julia
quicklookplot(ql)
```

![](42_athena_First_Inspection_files/42_athena_First_Inspection_4_1.webp)

Unlike the two previous pages, the density-temperature diagram here has real structure. This run
has a genuine spread of temperatures, so the plane fills instead of collapsing to a line.

!!! note "Where the units come from"
    Athena++ keeps its unit constants in the problem setup, not in the output, so Mera cannot read
    them. Without the three keywords it treats one code unit as one CGS unit, and says so. The units
    of this sample are the ones [yt](https://yt-project.org) uses in its own tests of it. The result
    confirms them: a box of 4 Mpc filled with gas of some 10⁷ to 10⁸ K is a galaxy cluster.

## 2. The details: `getinfo`

```julia
info = getinfo(500, path; units...);
setcomposition!(info; X_frac=0.76, mu=0.59);
```

```
[Mera]: no athinput file with <hydro> gamma beside the output; assuming gamma = 5/3. Pass gamma= to getinfo if the run used another value.
[Mera]: 2026-12-27T20:52:43.171
Code: Athena++
output: 500  time: 5000.0 [code units]
root grid: 128×128×128 (level 7), MaxLevel 4 ⇒ levels 7:11, boxlen = 4000.0
positions are measured from the lower corner of the domain, which is at (-2000.0, -2000.0, -2000.0) in the run's own coordinates
MeshBlocks: 5300   variables: (rho, p, vx, vy, vz, bx, by, bz)
-------------------------------------------------------
[Mera]: composition not recorded by this format; using X = 0.76, mu = 1.32 (RAMSES convention) for :nH and :T. Change with setcomposition!(info; X_frac=…, mu=…).
```

```julia
info.simcode, info.levelmin, info.levelmax, info.variable_list
```

```
("Athena++", 7, 11, [:rho, :p, :vx, :vy, :vz, :bx, :by, :bz])
```

Eight variables, including a magnetic field, and **five** refinement levels.

## 3. What else could be loaded?

```julia
capabilities(info)
```

```
6-element Vector{Symbol}:
 :info
 :hydro
 :physics
 :input_files
 :outputs
 :output_files
```

## 4. Load the gas

About 22 million cells. On a laptop this takes some tens of seconds and a few GB; Mera reads the
MeshBlocks and keeps only leaf cells.

```julia
gas = gethydro(info);
```

```
[Mera]: Athena++ hydro 21708800 cells, vars rho, p, vx, vy, vz, bx, by, bz
```

## 5. The refinement

`amroverview` is the quickest way to see how the grid is built.

```julia
amroverview(gas)
```

```
Counting...
```

```
Table with 5 rows, 3 columns:
level  cells     cellsize
─────────────────────────
7      1835008   31.25
8      1654784   15.625
9      2732032   7.8125
10     5165056   3.90625
11     10321920  1.95312
```

Each level halves the cell size, and the cell count grows with it: most of the data sits at the
finest level. Coarse cells that were refined away are not in the table at all, because Mera keeps
**leaf cells only**, every point covered exactly once.

```julia
gas.data
```

```
Table with 21708800 rows, 12 columns:
Columns:
#   colname  type
────────────────────
1   level    Int32
2   cx       Int32
3   cy       Int32
4   cz       Int32
5   rho      Float64
6   p        Float64
7   vx       Float64
8   vy       Float64
9   vz       Float64
10  bx       Float64
11  by       Float64
12  bz       Float64
```

## 6. Magnetic quantities

The file stores the field components. Everything built on them is derived when you ask.

```julia
extrema(getvar(gas, :bmag, :muG))   # field strength in microgauss
```

```
(0.0002104800775791721, 25.683856083116467)
```

```julia
extrema(getvar(gas, :beta))         # plasma beta, thermal over magnetic pressure
```

```
(2.8932108195477637, 1.381807941683557e8)
```

β runs from about 3 to more than 10⁸. The gas pressure is larger than the magnetic pressure
everywhere, as is usual in a galaxy cluster. In some places the field comes close to it, in others it
does not matter at all. That range is the reason to look at β rather than at |B| alone.

## 7. A projection

Column density along z, with pixels of 16 kpc.

```julia
proj = projection(gas, :sd, :Msol_pc2, direction=:z, pxsize=[16, :kpc]);
size(proj.maps[:sd])
```

```
[Mera]: 2026-12-27T20:52:48.634
domain:
xmin::xmax: 0.0 :: 1.0  	==> 0.0 [Mpc] :: 4.0 [Mpc]
ymin::ymax: 0.0 :: 1.0  	==> 0.0 [Mpc] :: 4.0 [Mpc]
zmin::zmax: 0.0 :: 1.0  	==> 0.0 [Mpc] :: 4.0 [Mpc]
Selected var(s)=(:sd,)
Weighting      = :mass
Effective resolution: 251^2
Map size: 251 x 251
Pixel size: 15.936 [kpc]
Simulation min.: 1.953 [kpc]
Available threads: 4
Requested max_threads: 4
Variables: 1 (sd)
Processing mode: Sequential (single thread)
```

```
(251, 251)
```

```julia
fig = Figure(size=(430, 400))
ax  = Axis(fig[1,1]; title="Athena++ AM06, column density", aspect=DataAspect())
hidedecorations!(ax)
hm = heatmap!(ax, log10.(proj.maps[:sd]); colormap=:turbo)
Colorbar(fig[1,2], hm, label="log₁₀ Σ [M⊙/pc²]")
fig
```

![](42_athena_First_Inspection_files/42_athena_First_Inspection_24_1.webp)

## Where to go next

The same calls as on every other code, on five refinement levels and 22 million cells, with
magnetic quantities derived rather than stored.

From here every tutorial on this site applies unchanged.
