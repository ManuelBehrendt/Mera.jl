# Data Loading API Reference

Docstrings for reading simulation output into memory. The narrative guide is
[Load by Selection](../02_hydro_Load_Selections.md), for the spatial and level keywords.

All of these take the [`InfoType`](@ref) returned by [`getinfo`](@ref) and accept the same
selection keywords (`xrange`/`yrange`/`zrange`, `center`, `range_unit`, `lmax`), so you read
only the part of the box you need rather than filtering afterwards.

[`loadall`](@ref) calls `getinfo` and every getter at once, and [`withargs`](@ref) derives a
variant of an argument bundle. [Pipelines](../pipelines.md) shows both in use, with the macro
forms; [Bundling Arguments](../bundled_arguments.md) covers the bundle itself.

## Loaders

```@docs; canonical=false
loadall
@loadall
withargs
gethydro
getparticles
getgravity
getclumps
getsinks
getrt
getgroups
```

## Other simulation codes

The loaders above also read the GADGET HDF5 family (GADGET, GIZMO, AREPO), see
[Reading GADGET Data](../gadget_reader.md); [`getgroups`](@ref) reads its FoF/SUBFIND catalogues.
The code-specific entry points, which the loaders dispatch to by themselves:

```@docs; canonical=false
getgroups_gadget
```

Frontends for PLUTO, Chombo, Athena++, FLASH and AMReX/Quokka live on the `multicode` branch, see
[Other Simulation Codes](../other_codes.md):

```julia
] add https://github.com/ManuelBehrendt/Mera.jl#multicode
```

They register through the same reader registry the loaders above dispatch through, so nothing
in this API changes when they are present.

## Test simulations

Mera publishes fifteen small RAMSES simulations as a GitHub release. Each has a known answer, so
they can be used to check an installation without a large download.

```@docs
download_testdata
```

## Related

Spatial cuts after loading are in the [Subregions API](subregions.md); value-based selection
is in [Masking & Filtering](masking_filtering.md). To reload from Mera's own format instead,
see the [Mera-Files API](mera_files.md).

---
*Every docstring in the package is also on the [Complete API Reference](../api.md).*

## Covering Grid

```@docs
covering_grid
covering_grid_memory
```
