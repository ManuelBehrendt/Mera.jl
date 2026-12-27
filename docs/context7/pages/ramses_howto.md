# How to Analyze RAMSES Output

Short answers to common tasks with RAMSES simulations, each with code that runs. All examples use
a small public test run, so you can try them without data of your own:

```julia
using Mera                                   # install once with: ] add Mera

path = download_testdata("sedov3d_amr")      # 2 MB, a Sedov blast on an AMR grid
info = getinfo(7, path)                      # reads output_00007
gas  = gethydro(info)
```

For your own run, replace `path` with the folder that holds `output_00001`, `output_00002`, …
The test box is 0.5 cm wide and the blast starts in its corner at (0, 0, 0), so the examples use
`:cm` and measure from that corner. For a galaxy use `:kpc` and `:Msol`.

## How to read a RAMSES output in Julia

`getinfo` reads the header of one snapshot and `gethydro` loads the gas, one row per AMR cell.
[`getparticles`](@ref), [`getgravity`](@ref), [`getclumps`](@ref), [`getsinks`](@ref) and
[`getrt`](@ref) load the other data.

```julia
checkoutputs(path).outputs      # the snapshots that exist: 1 to 7
gas.data                        # the table: level, cell position, density, velocity, pressure
```

## How to load only part of a RAMSES simulation

Give the range while loading, so the rest never fills the memory:

```julia
center_box = gethydro(info; xrange=[-0.1, 0.1], yrange=[-0.1, 0.1], zrange=[-0.1, 0.1],
                      center=[:bc], range_unit=:cm)
```

`center=[:bc]` is the box center. Without it, ranges count from the box corner.

## How to get density and temperature in physical units

Name the unit in [`getvar`](@ref). Without one, the values are in code units.

```julia
rho = getvar(gas, :rho, :g_cm3)
T   = getvar(gas, :T, :K)
```

`:SI` and `:cgs` stand for the unit of each quantity in that system, so
`getvar(gas, [:rho, :T], :SI)` is in kg/m³ and K. All units are on the page
[Units & Constants](units_and_constants.md).

## How to make a projection from any viewing angle

```julia
faceon = projection(gas, :sd, :g_cm2; center=[:bc])
tilted = projection(gas, :sd, :g_cm2; center=[:bc], inclination=60.0, azimuth=30.0)

tilted.maps[:sd]                # the map as a matrix
```

See [Off-axis Projection](06_offaxis_Projection.md) for the conventions of the angles.

## How to measure the mass inside a sphere

Cells on the surface count with the part that lies inside:

```julia
ball = sphere(0.2; center=[0.0, 0.0, 0.0], range_unit=:cm)   # the part of the ball inside the box
msum(subregion(gas, ball), :g)          # mass inside
msum(subregion(gas, !ball), :g)         # mass outside; both add up to msum(gas, :g)
```

## How to select hot gas

The test run uses tiny units, so its temperatures are tiny too; the selection works the same way
on any run.

```julia
hot = filterdata(gas, Above(:T, 5e-7, unit=:K))
msum(hot, :g)
```

## How to compute a radial profile

```julia
p = profile(gas, :r_sphere, :rho; center=[0.0, 0.0, 0.0], weight=:volume,
            nbins=20, xrange=(0.0, 0.5))
p.x, p.mean                     # radius and mean density of each bin
```

## How to use the result in Python

Save it as HDF5 and read it with h5py, or call Mera from Python directly
([Calling Mera from Python](switching_to_mera.md#Calling-Mera-from-Python)).

```julia
exportdata(faceon, "map.h5")
```

```python
import h5py
sd = h5py.File("map.h5")["sd"][:].T     # Julia stores arrays column by column, hence .T
```


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/ramses_howto
