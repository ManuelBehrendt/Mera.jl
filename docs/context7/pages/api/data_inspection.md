# Data Inspection API Reference

Docstrings for finding out what a simulation contains before you load it, and what a loaded
object contains afterwards. The narrative guide is
[Data Inspection](../01_hydro_First_Inspection.md).

## Before loading

[`checksimulations`](@ref) answers "what runs are on this disk?" and
[`checkoutputs`](@ref) answers "which outputs does this run have?", both worth reaching for
before a path error rather than after one.

## Inspecting an object

`viewfields` works on any Mera object and is the quickest way to see what you actually have,
including [`InfoType`](@ref) sub-structures such as `info.scale` and `info.fnames`.

## Overviews

`amroverview(info)` reads only the amr file headers, so it works before you load anything.
`amrplot` and `overviewplot` need a Makie backend loaded (`Pkg.add("CairoMakie")`); the
others print.

## Utilities

## Data types

[`InfoType`](@ref) · [`HydroDataType`](@ref) · [`PartDataType`](@ref) ·
[`GravDataType`](@ref) · [`ClumpDataType`](@ref) · [`RtDataType`](@ref)

## Related

Provenance, which Mera version, output and simulation code produced a result, is
[`provenance`](@ref), documented on the [Provenance](../provenance.md) page.

---
*Every docstring in the package is also on the [Complete API Reference](../api.md).*

## Function Reference

## Simulation Build Information

RAMSES records how the binary that produced an output was built. These print
that record back, which is what you need when a result has to be traced to a
specific code version.


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/api/data_inspection
