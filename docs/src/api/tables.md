# Tables API Reference

`gas.data` is a table: one row for each cell, one vector for each quantity. The same holds for gravity, particles,
clumps, sinks and radiative transfer, and for what [`timeseries`](@ref) returns.

Most work does not need the table itself. [`getvar`](@ref) knows units and derived quantities, and
[`filterdata`](@ref) and [`subregion`](@ref) select cells and give back a data object. Use the functions on this page
to look at single columns or to add your own. They come with Mera:

```julia
using Mera, Mera.IndexedTables

select(gas.data, :rho)                                   # one column, in code units
select(gas.data, (:level, :rho))                         # a new table with two columns
filter(:level => ==(10), gas.data)                       # the rows of one level
gas.data = transform(gas.data, :dust => dust)            # a column of your own, one value for each row
getvar(gas, :dust)                                       # from then on it works like any other
```

## Tables of other packages

`DataFrame(gas.data)` makes a data frame, for example to join tables or to group rows, and `table(df)` makes a table
from it. All packages that read tables through Tables.jl take `gas.data` directly, such as CSV.jl.

DataFrames.jl has functions with the same names. If a script loads both, write `Mera.IndexedTables.select`.

## Where these tables come from

They are a part of Mera, the module `Mera.IndexedTables`. Up to version 1.13 they came from the package
[IndexedTables.jl](https://github.com/JuliaData/IndexedTables.jl). Its last version is from October 2023, and it works
only with an old version of StructArrays.jl. Many other packages need a newer one, so Julia could install them beside
Mera only in an old version, or not at all. That is why Mera now has tables of its own.

The module is not the package, it only has the same name. There are two reasons to keep the name:

- **Files.** A Mera file contains the name of the table type. With the same name, Mera 1.12 and 1.13 can open the files
  of this version, too.
- **Scripts.** The functions keep their names as well, so most scripts stay as they are, or change in one line.

This is what it means for you (the times were measured on a laptop):

| | up to version 1.13 | since version 1.14 |
|---|---|---|
| Flux.jl beside Mera | cannot be installed | works |
| Zygote.jl, DifferentialEquations.jl or GeoStats.jl beside Mera | only old versions | current versions |
| Filter five million rows with more than ten columns, if CairoMakie is installed, too | 6 s | 0.02 s |
| First `loaddata` of a session | 6 s | 2 s |
| Group, join or reshape tables | functions of the package | with DataFrames.jl |
| Tables larger than the memory | no | not yet |
| Results, and the speed of Mera's other functions | | the same |

The code is Mera's own. Its functions and stored fields are named after those of the package, which is under the MIT
license, like Mera. [NOTICE.md](https://github.com/ManuelBehrendt/Mera.jl/blob/master/NOTICE.md) holds the text of this
license. If something is wrong with a table, please [tell us](https://github.com/ManuelBehrendt/Mera.jl/issues), not the
authors of the package.

## Scripts and files from before version 1.14

- A script with `using IndexedTables` needs `using Mera.IndexedTables` instead. If you have added the package only for
  Mera, remove it with `] rm IndexedTables`: it keeps StructArrays.jl, and with it many other packages, at old versions.
- Functions that group, join or reshape tables are gone, such as `groupby`, `groupreduce`, `summarize`, `join` and
  `stack`. A data frame does such work, for example `combine(groupby(DataFrame(gas.data), :level), :rho => maximum)`.
- Old names that the package itself called outdated are gone, too. Write `transform` for `pushcol` and `setcol`,
  `select(t, Not(:rho))` for `popcol(t, :rho)`, `rename` for `renamecol`, and `insertcols` for `insertcol`.
- Mera files stay readable in both directions. Mera 1.12 and 1.13 open the files of this version, and it opens theirs.
- A file that you wrote yourself with JLD2 before version 1.14, with `@save` or `jldsave`, needs one more argument:
  `JLD2.load("my_file.jld2"; typemap=Mera._file_typemap)`.
- An object that you stored with Julia's `serialize` before version 1.14 cannot be read. Read it with Mera 1.13 and store it
  with `savedata`.

## Make a table

```@docs
Mera.IndexedTables
Mera.IndexedTables.table
```

## Choose columns

```@docs
Mera.IndexedTables.select
Mera.IndexedTables.column
Mera.IndexedTables.columns
Mera.IndexedTables.rows
Mera.IndexedTables.colnames
Mera.IndexedTables.ncols
Mera.IndexedTables.pkeynames
Mera.IndexedTables.pkeys
```

## Change columns

```@docs
Mera.IndexedTables.transform(::Mera.IndexedTables.AbstractIndexedTable, ::Pair...)
Mera.IndexedTables.insertcols
Mera.IndexedTables.rename
Mera.IndexedTables.reindex
```

## Choose and sort rows

`t[mask]`, `t[1:100]` and `view(t, mask)` give the rows as a table, too.

```@docs
Base.filter(::Any, ::Mera.IndexedTables.IndexedTable)
Base.map(::Any, ::Mera.IndexedTables.IndexedTable)
Base.reduce(::Any, ::Mera.IndexedTables.IndexedTable)
Base.sort(::Mera.IndexedTables.IndexedTable, ::Any...)
```
