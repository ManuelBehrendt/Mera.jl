
# FLASH: First Inspection

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `43_flash_First_Inspection.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/43_flash_First_Inspection.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

FLASH writes HDF5 plot files on a PARAMESH block-structured grid. This page opens one, looks at
what it holds, and uses it to settle a question the earlier pages had to leave open.

The run is **GasSloshing**, a galaxy cluster with sloshing intracluster gas: 2.4 Mpc across,
4 refinement levels, about 7.8 million cells.

!!! note "You can download this snapshot"
    It is the `GasSloshing` sample from the yt project:

    ```bash
    curl -O https://yt-project.org/data/GasSloshing.tar.gz
    tar xzf GasSloshing.tar.gz
    ```

## 1. One call to see everything

FLASH writes in CGS, so unlike PLUTO or Athena++ there are no unit constants to supply: the
physical numbers below are real.

```julia
using Mera, CairoMakie

path = joinpath(get(ENV, "MERA_EXAMPLES", "/path/to/simulations"), "FLASH/flash_gassloshing/GasSloshing")
ql = quicklook(150; path=path);
```

```julia
quicklookplot(ql)
```

## 2. The details: `getinfo`

```julia
info = getinfo(150, path);
```

```julia
info.simcode, info.levelmin, info.levelmax, info.variable_list
```

A long variable list: density, pressure, velocities, a magnetic field, the gravitational
potential, and **`temp`**, the temperature the simulation itself computed. That last one matters
below.

The scale is a galaxy cluster:

```julia
info.boxlen * info.scale.Mpc        # box size in Mpc
```

```julia
info.time * info.scale.Gyr          # snapshot time in Gyr
```

## 3. What else could be loaded?

```julia
capabilities(info)
```

## 4. Load the gas, and look at the refinement

```julia
gas = gethydro(info);
```

```julia
amroverview(gas)
```

```julia
gas.data
```

```julia
msum(gas, :Msol)                    # total gas mass
```

## 5. Temperature and density

Most formats do not store a temperature, so Mera derives it from pressure and density. That
needs the mean molecular weight, and **FLASH records it**: `eos_singlespeciesa` in the runtime
parameters, the same value yt reads. The reader applies it, so the derived temperature matches
the simulation with nothing for you to do. `gethydro` prints the value it used.

```julia
extrema(getvar(gas, :T, :K))        # Kelvin
```

If you want to check, the value FLASH itself wrote is in the table as `:temp`:

```julia
extrema(getvar(gas, :temp))
```

```julia
extrema(getvar(gas, :rho, :nH))     # cm^-3, with X = 0.76 assumed
```

On this run it is 0.5924, the value for a fully ionised plasma, which is what a galaxy cluster
is. The two agree to about three parts in 10⁴; the small residual is real, because FLASH's
equation of state is not a pure γ-law.

**Number density is a different matter.** `:nH` needs the hydrogen *mass fraction*, and no
FLASH plot file records one. Mera uses 0.76, the RAMSES convention, and says so rather than
pretending to know. It cannot be recovered from `eos_singlespeciesa` either: that plus the
recorded mean charge do not describe a pure hydrogen-helium mix, so any value would be an
invention. The error is about 1%, and if your run assumes something else, state it:

```julia
mu = info.scale.T / info.scale.T_mu          # the mean molecular weight that the file recorded
setcomposition!(info; X_frac=0.75, mu=mu)    # without `mu` it would become 1/X_frac
```

## 6. A projection

```julia
proj = projection(gas, :sd, :Msol_pc2, direction=:z, pxsize=[10., :kpc]);
size(proj.maps[:sd])
```

```julia
fig = Figure(size=(430, 400))
ax  = Axis(fig[1,1]; title="FLASH GasSloshing, column density", aspect=DataAspect())
hidedecorations!(ax)
hm = heatmap!(ax, log10.(proj.maps[:sd]); colormap=:inferno)
Colorbar(fig[1,2], hm, label="log₁₀ Σ [M⊙/pc²]")
fig
```

## Where to go next

The same calls as on every other code, on block-structured AMR, in physical units, with a stored
temperature that let us check Mera's derivation against the simulation's own.

From here every tutorial on this site applies unchanged.


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/43_flash_First_Inspection
