```@raw html
<!-- GENERATED FILE. Do not edit this markdown.
     Source notebook: paraview_intro.ipynb
     Regenerate with: MERA_DIR=<repo checkout> ./render_docs.sh
     Any edit here is lost the next time the docs are rendered. -->
```

# Introduction

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `paraview_intro.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/paraview/paraview_intro.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.


This section guides the export of simulation data in the VTK (Visualization Toolkit) format, a widely recognized standard for 3D visualization in scientific computing. The exported files are compatible with visualization tools like ParaView (an open-source software), allowing for detailed analysis and rendering of complex datasets. Both the exported hydro cells and particle data can be opened together in ParaView. The export of gas cells uses all threads of Julia for a part of its work, the corners of the cells. Start Julia or your Jupyter Notebook with several threads for this. The files are the same with any number of threads. ParaView can also run on a server with MPI.

You can download the necessary files here: https://www.paraview.org.

```julia
using Mera
```

```
*__   __ _______ ______   _______
|  |_|  |       |    _ | |   _   |
|       |    ___|   | || |  |_|  |
|       |   |___|   |_||_|       |
|       |    ___|    __  |       |
| ||_|| |   |___|   |  | |   _   |
|_|   |_|_______|___|  |_|__| |__|
Mera v1.13.0 | Julia 1.13.5 | 4 threads
```

```julia
?export_vtk
```

```
search: export_vtk exportdata export exponent
```

```
  export_vtk(gas::HydroDataType, outprefix::String; scalars=[:rho], scalars_unit=[:nH], kwargs...)
  export_vtk(part::PartDataType, outprefix::String; scalars=[:mass], scalars_unit=[:Msol], kwargs...)

  Write cells or particles to VTK files, for 3-D viewers such as ParaView.

  Cells are written as cubes of their size, one file per level
  (<outprefix>_L<level>.vtu, and <outprefix>_vec_L<level>.vtu for a vector),
  with multiblock files that collect them (<outprefix>_scalar.vtm,
  <outprefix>_vector.vtm). Particles are written as points to one file,
  <outprefix>.vtu.

  Arguments
  ≡≡≡≡≡≡≡≡≡

    •  gas, part: the data to export, or a selection.
    •  outprefix::String: the start of the file names, with its folder,
       e.g. "vtk/galaxy".

  Keywords
  ≡≡≡≡≡≡≡≡

  Data:

    •  scalars, scalars_unit: the quantities to write and one unit each;
       anything getvar computes. Defaults: [:rho] in [:nH] for cells,
       [:mass] in [:Msol] for particles.
    •  scalars_log10::Bool = false: write log10 of the scalars (of the
       mean, for averaged cells). Zero becomes -30, and negative values
       are written as log10 of their absolute value, with a count of them.
    •  vector = [missing, missing, missing]: three components of a
       vector, e.g. [:vx, :vy, :vz].
    •  vector_unit::Symbol = :km_s, vector_name = "velocity",
       vector_log10::Bool = false: its unit, its name in the file, and
       log10.
    •  positions_unit::Symbol = :standard: the unit of the positions;
       :standard means code length.

  Levels (cells only):

    •  lmin = gas.lmin, lmax = gas.lmax: the levels to write.
    •  interpolate_higher_levels::Bool = true: average cells finer than
       lmax onto level lmax, weighted with their volume, as covering_grid
       does; with false they are left out.
    •  max_cells::Int = 100_000_000: the most averaged cells of level
       lmax; above it, those with the most finer cells in them are kept.

  Limits and output:

    •  max_particles::Int = 100_000_000: particles only; the first
       max_particles rows are written.
    •  compress::Bool: compress the files; on by default for cells, off
       for particles.
    •  sidecar::Bool = true: write <file>.meta.json next to every file:
       units, provenance, SHA-256. sidecar(false) stops all sidecars.
    •  anonymize::Bool = false, note = "", include_script::Bool = false:
       for the sidecars, as in exportdata.
    •  chunk_size::Int = 50000: not used at present.
    •  verbose::Bool = true: print progress.
    •  myargs::ArgumentsType: set verbose in one object.

  Examples
  ≡≡≡≡≡≡≡≡

  julia> export_vtk(gas, "vtk/galaxy"; scalars=[:rho, :T], scalars_unit=[:nH, :K],
                    scalars_log10=true, vector=[:vx, :vy, :vz], positions_unit=:kpc)

  julia> export_vtk(stars, "vtk/stars"; scalars=[:mass, :age], scalars_unit=[:Msol, :Myr])

  See also exportdata, savedata, readsidecar.

  Returns, for cells, the written paths (scalar_files, vector_files,
  scalar_vtm, vector_vtm), with vector_vtm empty without a vector; for
  particles, nothing.
```
