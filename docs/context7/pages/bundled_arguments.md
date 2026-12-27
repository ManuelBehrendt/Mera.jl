# Bundling Arguments (`myargs`)

Many Mera functions share the same arguments: a spatial region, a center, a resolution, the
verbose/progress switches. Repeating them on every `gethydro`, `getparticles`, `projection`,
`subregion`, … call is verbose and error-prone. [`ArgumentsType`](@ref) lets you fill them in
**once** and pass the whole bundle as the single keyword `myargs=…`.

## The idea

```julia
using Mera
info = getinfo(300, "/data/Mera-Tests/mw_L10", verbose=false)

# 1. make an (empty) argument bundle
myargs = ArgumentsType()

# 2. fill only the fields you need
myargs.pxsize     = [100., :pc]
myargs.xrange     = [-10., 10.]
myargs.yrange     = [-10., 10.]
myargs.zrange     = [-2., 2.]
myargs.center     = [:boxcenter]
myargs.range_unit = :kpc

# 3. reuse it everywhere
gas  = gethydro(info,  myargs=myargs)
part = getparticles(info, myargs=myargs)
p    = projection(gas, :sd, :Msun_pc2, myargs=myargs)
```

`ArgumentsType` also takes the same fields as keywords, which is shorter when you know them
up front:

```julia
myargs = ArgumentsType(pxsize=[100., :pc], xrange=[-10., 10.], yrange=[-10., 10.],
                       zrange=[-2., 2.], center=[:boxcenter], range_unit=:kpc)
```

Every field left `missing` is ignored, so a bundle only overrides what you set. A value you
pass **explicitly** still wins over the bundle, so you can share a base bundle and tweak one
call:

```julia
projection(gas, :sd, :Msun_pc2, myargs=myargs, pxsize=[50., :pc])   # 50 pc, not the bundle's 100
```

Override with the *same* keyword the bundle sets. Passing a different one that
means the same thing does not work: the bundle above sets `pxsize`, and
`pxsize` takes precedence over `res`, so adding `res=512` to that call would be
ignored rather than overriding anything.

!!! note "One edge case"
    Mera decides that you passed a value explicitly by seeing that it differs
    from the function's own default. So passing a value that *equals* the
    default, `verbose=true` where `true` is already the default, does not
    override a bundle that sets it to `false`. Leave such a field out of the
    bundle if you want to vary it per call.

See the current contents of a bundle with [`viewfields`](@ref):

```julia
viewfields(myargs)
```

## Deriving a variant: `withargs`

A bundle is mutable, so changing a field changes it for every later call. When you want a
variant, [`withargs`](@ref) returns a **copy** with some fields replaced and leaves the
original alone:

```julia
base   = ArgumentsType(lmax=10, xrange=[-10., 10.], center=[:boxcenter], range_unit=:kpc)

coarse = withargs(base; lmax=7)                            # same region, fewer levels
zoom   = withargs(base; xrange=[-2., 2.], yrange=[-2., 2.])  # same levels, smaller region

gas    = gethydro(info, myargs=base)
gas_c  = gethydro(info, myargs=coarse)
```

`base` is untouched in both cases. The copy is deep, so editing `zoom.xrange` in place cannot
reach back into `base`.

Without it you would write `deepcopy` and then an assignment, and a plain assignment
(`variant = base`) is the trap: it gives you the *same* bundle under a second name, and the
next field you set changes both.

```julia
variant = base            # NOT a copy: variant and base are one object
variant = withargs(base)  # a copy, safe to change
```

## What you can bundle

`ArgumentsType` collects the arguments shared across the loading, region, and projection
functions:

| group | fields |
|-------|--------|
| region | `xrange`, `yrange`, `zrange`, `center`, `range_unit`, `radius` (one number, or `[inner, outer]` for a shell), `height` |
| resolution / level | `pxsize`, `res`, `lmax` |
| projection view | `direction`, `los`, `up`, `theta`, `phi`, `inclination`, `azimuth`, `position_angle`, `axis`, `angle_unit` |
| origin of the map axes and of radii | `data_center`, `data_center_unit` |
| slab through particles | `thickness`, in `range_unit` |
| binning | `binning`, `nmax` |
| output | `verbose`, `show_progress`, `verbose_threads` |

!!! note
    Any function that accepts these arguments accepts the `myargs` bundle: `getinfo`,
    `gethydro`/`getparticles`/`getgravity`/`getclumps`/`getrt`/`getsinks`,
    `subregion`/`shellregion`, `projection`, [`loadall`](@ref), and the data converters. The fields
    `plane`, `plane_ranges` and `position` are kept for old scripts; no function reads them.

## A silent, reusable bundle

Because the bundle includes `verbose` and `show_progress`: you can make a "quiet" preset and
apply it to a batch of calls:

```julia
quiet = ArgumentsType()
quiet.verbose       = false
quiet.show_progress = false

gas  = gethydro(info, myargs=quiet)
part = getparticles(info, myargs=quiet)
```

For silencing **all** Mera calls at once (without threading a bundle through each): use the
global switch instead: see [Verbose & progress switches](verbose_progress_switches.md).

## Other ways to bundle: and when `myargs` is the right one

Julia itself has a first-class way to bundle keyword arguments: a `NamedTuple` **splatted**
with `;`. It works directly with Mera functions, no special type needed:

```julia
opts = (; xrange=[-10.,10.], yrange=[-10.,10.], center=[:boxcenter], range_unit=:kpc)

gas = gethydro(info; opts...)                 # splat the bundle as keywords
p   = projection(gas, :sd; opts...)

gethydro(info; opts..., lmax=6)               # an explicit keyword overrides the bundle
gethydro(info; merge(opts, (; lmax=6))...)    # or merge first, then splat
```

This is the idiomatic choice for a bundle of options shared by **one** function, or by
functions that all accept the **same** keywords.

There is one important difference. A splatted `NamedTuple` passes *every* key as a keyword,
so a key the target function does **not** accept is an error:

```julia
opts2 = (; xrange=[-10.,10.], los=[0.,0.,1.])   # los is a projection-only argument
gethydro(info; opts2...)                         # ERROR: gethydro has no `los` keyword
```

[`ArgumentsType`](@ref) (`myargs`) is built exactly for this case: it is a **tolerant,
heterogeneous** bundle. Each function reads only the fields it knows and ignores the rest, so
**one** bundle can carry arguments for several functions with *different* signatures:

```julia
ma = ArgumentsType()
ma.xrange = [-10.,10.]; ma.center = [:boxcenter]; ma.range_unit = :kpc
ma.los = [0.,0.,1.]                  # only projection uses this

gethydro(info, myargs=ma)            # ignores `los`, uses the region
projection(gas, :sd, myargs=ma)      # uses `los` and the region
```

Rule of thumb:

| you want | use |
|----------|-----|
| share options across calls of the **same** function (or same keywords) | a `NamedTuple` + `; opts...` (native Julia) |
| override a shared bundle for one call | `; opts..., key=val` or `merge(opts, (; key=val))...` |
| **one** bundle spanning functions with **different** signatures | `myargs=ArgumentsType()` (tolerant) |
| a preconfigured shorthand function | a closure, `myhydro(info; kw...) = gethydro(info; opts..., kw...)` |

You can also combine them: pass a `myargs` bundle *and* splat a `NamedTuple` of extra
keywords in the same call.

## See also

- [Verbose & progress switches](verbose_progress_switches.md): global master switch for messages and progress bars.
- [`gethydro`](@ref), [`projection`](@ref), [`subregion`](@ref): the functions that accept `myargs`.
- [`withargs`](@ref): derive a variant of a bundle without touching the original.
- [Pipelines](pipelines.md): bundles combined with `loadall` and the projection macros.
- [Gallery](gallery.md): complete workflows that use a bundle across a whole analysis.


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/bundled_arguments
