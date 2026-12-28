# Chombo (PLUTO-AMR HDF5)

**Chombo** is not a simulation code. It is a library for adaptive mesh refinement from Lawrence
Berkeley National Laboratory (the Applied Numerical Algorithms Group), and several simulation codes are
built on it. It gives them the grid of refined rectangular *boxes*, the parallel data structures and
the HDF5 output, so **PLUTO** in AMR mode, **Orion**, **Charm**, **BISICLES** and others all write the
same layout. Mera reads that layout: its `Code: CHOMBO` names the file format, not the code that wrote
the file. The names of the variables differ between the codes, and Mera knows those of PLUTO and Orion.

PLUTO's **AMR** output uses this Chombo format. The frontend reads it, `getinfo` auto-detects a
`.hdf5` snapshot and loads the level hierarchy as a Mera **AMR** `HydroDataType`:

```julia
info = getinfo(0, "/data/chombo_run")     # detects the Chombo .hdf5 → "Code: CHOMBO"
gas  = gethydro(info)                       # → AMR HydroDataType (a :level column)
projection(gas, :rho)                       # the analysis runs unchanged on AMR data
```

The reader flattens the levels to a **leaf-cell** list (a coarse cell is kept only where it is *not*
refined by a finer level) and maps each cell to Mera's `(level, cx, cy, cz)` convention. Chombo
level 0 of `N₀` cells per axis becomes Mera level `log₂N₀`; a finer level adds `log₂` of its
refinement ratio (1 for a ratio of 2, 2 for a ratio of 4), which may differ from level to level.
Variable names map per code: PLUTO (`rho`, `vx1…`, `Bx1…`, `prs`) directly; Orion
(`density`, `X/Y/Z-momentum`, `X/Y/Z-magnfield`, `energy-density`) with velocity =
momentum/density and pressure = (γ-1)(E - ½ρv² - ½B²). A component Mera does not know keeps its own
name, for example a tracer `:tr1`. ORION2 stores B so that its energy density
is B²/2, as RAMSES does, so `getvar(gas, :bx, :Gauss)` gives Gauss. ORION2 files do not record γ,
and many ORION2 runs are isothermal: pass the run's value, for example `getinfo(5, path;
gamma=1.0001)`, or the pressure and temperature are wrong by large factors. The suite covers leaf extraction on a synthetic multi-level file, so a cell
covered by a finer level is checked to be dropped exactly once.

A windowed load **prunes box I/O** here too: with `xrange`/`yrange`/`zrange` set, only the Chombo
boxes whose extent intersects the window are read from the HDF5 file, so a sub-region costs a
fraction of the snapshot. The `:level` column survives the read, so the AMR structure is available
to the analysis like any other quantity: `amroverview` lists the cells and cell size per level, and
`getvar(gas, :level)` gives it per cell.

## Which file, which domain

In a folder, `getinfo(5, path)` takes the plot file with the number 5 in its name
(`data.0005.3d.hdf5`), and stops when there is none. Checkpoint files (`chk.0005.3d.hdf5`) count on
their own, so they are used only in a folder without plot files; give the path of the file itself to
read one.

A domain that is not a cube of 64, 128, … cells per side sits in the smallest such cube that holds
it, from its lower corner on, as for [FLASH](flash_reader.md) and [AMReX](amrex_reader.md). The
rest of the box holds no cells; `getinfo` prints which part is filled. Positions are measured from
the lower corner of the domain. The cells must be cubes: PLUTO-AMR runs in polar or spherical
coordinates, with a logarithmic or with a stretched grid are refused with the reason, and so are 2-D
files.


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/chombo_reader
