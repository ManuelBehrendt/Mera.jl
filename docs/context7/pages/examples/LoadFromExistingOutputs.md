
# Load Data from Existing Outputs

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `LoadFromExistingOutputs.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/examples/LoadFromExistingOutputs.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

```julia
using Mera
```

## Load data from a sequence of snapshots

```julia
# Example-data root. Point this at your own simulation folder, or set the
# MERA_EXAMPLES environment variable; every path below is built from it.
MERA_EXAMPLES = get(ENV, "MERA_EXAMPLES", "/path/to/simulations");

# mw_L10 has one complete output (300); 301 is an incomplete output
for i in [300]
    info = getinfo(output=i, "$MERA_EXAMPLES/RAMSES/mw_L10", verbose=false)
    #...gethydro(info)...getparticles(info)... etc.
end
```

## Load data from existing simulations in a given folder
List the content of a given folder:

```julia
path = "$MERA_EXAMPLES/RAMSES/mw_L10"
readdir(path)
```

Get the relevant simulation output-numbers:

```julia
N = checkoutputs(path);
```

```julia
N.outputs
```

List of empty simulation folders:

```julia
N.miss
```

Load the data:

```julia
for i in N.outputs
    println("Output: $i")
    info = getinfo(output=i, path, verbose=false)
    #...gethydro(info)...getparticles(info)... etc.
end
```

Get the physical time of all existing outputs:

```julia
gettime.(N.outputs, path, :Myr)
```

## One call: `timeseries`

[`timeseries`](@ref) does all of the above in one call: it finds the outputs, loads each one, reads
its physical time and collects a quantity. You give it
a *reducer* (`data -> scalar | NamedTuple`); it loads one snapshot at a time (RAM-safe) and
returns one table with an `output` column and a physical **`time` column in Myr** (the same
`gettime(:Myr)` shown above), plus `redshift`/`aexp` columns for a cosmological run.

```julia
# the gas mass and the number of cells of every output, read up to level 8
timeseries(path, d -> (mass_Msol = msum(d, :Msol), cells = length(d.data)); lmax=8, verbose=false)
```

Use the manual loop when you want full control per snapshot; reach for `timeseries` when
you just want X(t) as a table. See **[Time Series](../timeseries.md)** for output selection,
memory control, mera-file and cosmological runs, projections-over-time, and plotting.


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/examples/LoadFromExistingOutputs
