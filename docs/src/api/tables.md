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

## Scripts and files from before version 1.14

Up to version 1.13 the tables came from the package IndexedTables. The functions on this page do the same and have the
same names. If you use Mera together with CairoMakie, they are much faster on tables with more than ten columns.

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
