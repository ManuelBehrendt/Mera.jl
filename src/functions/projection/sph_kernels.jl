# --- SPH kernels for projection(...; weighting=:sph) ------------------------------------------
#
# A kernel is a type, its shape one method. Mera integrates every shape along the line of sight
# itself, so a map shows the column through each particle (Monaghan 1992; Price 2007, SPLASH),
# not the 3-D shape laid flat. A kernel someone defines outside Mera gets the same treatment:
#
#     struct MyKernel <: Mera.SPHKernel end
#     Mera.kernel_shape(::MyKernel, q) = max(1 - q / 2, 0)^3        # zero from q = 2 on
#     projection(gas, :sd; weighting=:sph, sph_kernel=MyKernel())

"""
    SPHKernel

The abstract type of the smoothing kernels that `projection(part; weighting=:sph)` spreads
particles with. Mera ships [`CubicKernel`](@ref), [`QuinticKernel`](@ref),
[`WendlandC2Kernel`](@ref), [`WendlandC4Kernel`](@ref) and [`WendlandC6Kernel`](@ref).

A new kernel is a subtype with one method of [`kernel_shape`](@ref). Mera computes its column
through the line of sight and normalises it, so the map keeps the mass with any kernel.

# Examples
```julia
julia> struct MyKernel <: Mera.SPHKernel end

julia> Mera.kernel_shape(::MyKernel, q) = max(1 - q / 2, 0)^3      # zero from q = 2 on

julia> projection(part, :sd; weighting=:sph, sph_kernel=MyKernel());
```
"""
abstract type SPHKernel end

"""
    CubicKernel()

The M4 cubic spline of Monaghan & Lattanzio (1985), the kernel of GADGET-2 and GADGET-3 and
Mera's default for `weighting=:sph`. Name: `sph_kernel=:cubic`. See [`SPHKernel`](@ref).
"""
struct CubicKernel <: SPHKernel end

"""
    QuinticKernel()

The M6 quintic spline (Morris 1996), smoother than the cubic spline. Name: `sph_kernel=:quintic`.
See [`SPHKernel`](@ref).
"""
struct QuinticKernel <: SPHKernel end

"""
    WendlandC2Kernel()

The Wendland (1995) C2 kernel in 3-D, used by GADGET-4 and many modern SPH codes (Dehnen & Aly
2012). Name: `sph_kernel=:wendland2`. See [`SPHKernel`](@ref).
"""
struct WendlandC2Kernel <: SPHKernel end

"""
    WendlandC4Kernel()

The Wendland (1995) C4 kernel in 3-D (Dehnen & Aly 2012). Name: `sph_kernel=:wendland4`.
See [`SPHKernel`](@ref).
"""
struct WendlandC4Kernel <: SPHKernel end

"""
    WendlandC6Kernel()

The Wendland (1995) C6 kernel in 3-D (Dehnen & Aly 2012). Name: `sph_kernel=:wendland6`.
See [`SPHKernel`](@ref).
"""
struct WendlandC6Kernel <: SPHKernel end

"""
    kernel_shape(kernel::SPHKernel, q::Real) -> Real

The 3-D shape of an SPH kernel at q = r/h, without normalisation. Mera's h is half the support:
every shape must be positive at q = 0 and zero from q = 2 on. Define a method for a new
[`SPHKernel`](@ref) subtype to use it in `projection(...; sph_kernel=…)`.

# Arguments
- `kernel`: the kernel, e.g. `CubicKernel()`.
- `q`: the distance from the particle in units of h.

# Returns
The unnormalised kernel value; Mera normalises the column it builds from it.

# Examples
```julia
julia> kernel_shape(CubicKernel(), 0.0)
1.0

julia> kernel_shape(WendlandC2Kernel(), 2.0)
0.0
```
"""
function kernel_shape end

# u = q/2 is the radius in units of the support
kernel_shape(::CubicKernel, q::Real) = 0.25 * max(2.0 - q, 0.0)^3 - max(1.0 - q, 0.0)^3
function kernel_shape(::QuinticKernel, q::Real)
    u = 0.5 * q
    return max(1.0 - u, 0.0)^5 - 6.0 * max(2/3 - u, 0.0)^5 + 15.0 * max(1/3 - u, 0.0)^5
end
kernel_shape(::WendlandC2Kernel, q::Real) = (u = 0.5 * q; max(1.0 - u, 0.0)^4 * (1.0 + 4.0 * u))
kernel_shape(::WendlandC4Kernel, q::Real) =
    (u = 0.5 * q; max(1.0 - u, 0.0)^6 * (1.0 + 6.0 * u + 35/3 * u^2))
kernel_shape(::WendlandC6Kernel, q::Real) =
    (u = 0.5 * q; max(1.0 - u, 0.0)^8 * (1.0 + 8.0 * u + 25.0 * u^2 + 32.0 * u^3))

# the names `sph_kernel=` takes, and the kernel each stands for
const _SPH_KERNEL_NAMES = (cubic = CubicKernel(), quintic = QuinticKernel(),
                           wendland2 = WendlandC2Kernel(), wendland4 = WendlandC4Kernel(),
                           wendland6 = WendlandC6Kernel())
const _SPH_KERNELS = keys(_SPH_KERNEL_NAMES)

_sph_kernel(k::SPHKernel) = k
function _sph_kernel(k::Symbol)
    haskey(_SPH_KERNEL_NAMES, k) && return _SPH_KERNEL_NAMES[k]
    throw(ArgumentError("projection (particles): unknown sph_kernel=:$k; use :auto, :" *
                        join(_SPH_KERNELS, ", :") * ", or an SPHKernel such as WendlandC2Kernel()."))
end

# --- the column through a kernel ------------------------------------------------------------
#
# F(b) = ∫ W(√(b² + z²)) dz over the line of sight, at the impact parameter b (in units of h).
# Tabulated once per kernel on an even grid in s = b², s ∈ [0, 4], and read with linear
# interpolation, so a pixel costs one lookup and no square root. Normalised to ∫ F d²b = 1; the
# deposit renormalises each particle on the pixel grid anyway, so the map keeps the mass exactly.

const _COLUMN_N = 2049                       # table points; s steps of 4/2048
const _COLUMN_TABLES = Dict{SPHKernel,Vector{Float64}}()
const _COLUMN_LOCK = ReentrantLock()

# the table of a kernel, built on first use and kept for the session
_column_table(k::SPHKernel) = lock(_COLUMN_LOCK) do
    get!(() -> _build_column_table(k), _COLUMN_TABLES, k)
end

# Gauss-Legendre nodes and weights on [-1, 1] (Golub & Welsch 1969): the eigenvalues of the
# Jacobi matrix and the first components of its eigenvectors
function _gauss_legendre(n::Int)
    β = [k / sqrt(4k^2 - 1) for k in 1:n-1]
    e = eigen(SymTridiagonal(zeros(n), β))
    return e.values, 2 .* e.vectors[1, :] .^ 2
end

function _build_column_table(k::SPHKernel)
    w0 = Float64(kernel_shape(k, 0.0))
    (isfinite(w0) && w0 > 0) || throw(ArgumentError(
        "sph_kernel $(typeof(k)): kernel_shape(k, 0) must be positive, got $w0."))
    abs(Float64(kernel_shape(k, 2.0))) <= 1e-12 * w0 || throw(ArgumentError(
        "sph_kernel $(typeof(k)): kernel_shape(k, q) must be zero from q = 2 on (Mera's h is " *
        "half the support)."))
    x, w = _gauss_legendre(8)
    panels = 64                              # 512 nodes per column: kinks of a spline stay small
    tab = Vector{Float64}(undef, _COLUMN_N)
    for i in 1:_COLUMN_N
        s = 4.0 * (i - 1) / (_COLUMN_N - 1)
        zmax = sqrt(max(4.0 - s, 0.0))
        dz = zmax / panels
        acc = 0.0
        for p in 1:panels, j in eachindex(x)
            z = (p - 0.5 + 0.5 * x[j]) * dz
            acc += w[j] * Float64(kernel_shape(k, sqrt(s + z * z)))
        end
        tab[i] = acc * dz                    # 2 ∫₀^zmax dz, and the GL weights sum to 2 over a panel
    end
    tab[end] = 0.0
    # ∫ F d²b = π ∫ F ds (trapezoid on the s grid), so the table integrates to one
    total = π * (4.0 / (_COLUMN_N - 1)) * (sum(tab) - 0.5 * (tab[1] + tab[end]))
    return tab ./ total
end

# the column at s = b², 0 from s = 4 on
@inline _column(tab::Vector{Float64}, s::Float64) = _column_at(tab, s * _COLUMN_STEPS)

# the same at x = s·_COLUMN_STEPS, the position in table steps: the deposit loop scales once per
# particle instead of once per pixel. Written without branches so the loop vectorises.
const _COLUMN_STEPS = (_COLUMN_N - 1) / 4.0
@inline function _column_at(tab::Vector{Float64}, x::Float64)
    x = min(x, Float64(_COLUMN_N - 1))
    i = min(unsafe_trunc(Int, x), _COLUMN_N - 2)
    f = x - i
    @inbounds return muladd(tab[i + 2] - tab[i + 1], f, tab[i + 1])
end
