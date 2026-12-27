# FITS export for `exportdata`, loaded when FITSIO is: `using Mera, FITSIO`.
#
# One image HDU per array, named after it. A map HDU carries a linear WCS in the export's length
# unit, so DS9 and astropy show pixel coordinates in kpc; code units have no name a FITS reader
# knows, so CUNIT is left out for them. The provenance summary goes into COMMENT cards, since a
# FITS string value holds at most 68 characters.
module MeraFITSIOExt

using Mera
using FITSIO

const _FITS_ELTYPES = (UInt8, Int16, Int32, Int64, Float32, Float64)

_fits_array(A) = (B = collect(A); eltype(B) in _FITS_ELTYPES ? B :
                  eltype(B) === Bool ? UInt8.(B) : Float64.(B))

# FITS holds ASCII only. Greek letters are spelled out as in Mera's own ASCII names (vϕ is vphi).
const _LETTERS = Dict(
    'α' => "alpha", 'β' => "beta", 'γ' => "gamma", 'δ' => "delta", 'ϵ' => "epsilon", 'ε' => "epsilon",
    'ζ' => "zeta", 'η' => "eta", 'θ' => "theta", 'ϑ' => "theta", 'κ' => "kappa", 'λ' => "lambda",
    'ν' => "nu", 'ξ' => "xi", 'π' => "pi", 'ρ' => "rho", 'σ' => "sigma", 'τ' => "tau", 'ϕ' => "phi",
    'φ' => "phi", 'χ' => "chi", 'ψ' => "psi", 'ω' => "omega", 'Γ' => "Gamma", 'Δ' => "Delta",
    'Λ' => "Lambda", 'Σ' => "Sigma", 'Φ' => "Phi", 'Ψ' => "Psi", 'Ω' => "Omega",
    'μ' => "u", 'µ' => "u")                                # μm is um
_ascii(s) = join(isascii(c) ? string(c) : get(_LETTERS, c, "_") for c in string(s))

function _fits_chunks(s::AbstractString, n::Int=68)
    c = collect(s)
    return [String(c[i:min(i + n - 1, end)]) for i in 1:n:length(c)]
end

function Mera._export_fits(s::Mera._ExportSet, file::AbstractString)
    summary = _ascii(try Mera.provenance_string(s.info) catch; "" end)
    FITS(file, "w") do f
        for (name, A) in s.arrays
            B = _fits_array(A)
            keys = String["ORIGIN"]
            vals = Any["Mera.jl $(pkgversion(Mera))"]
            coms = String["written by"]
            if haskey(s.units, name)
                push!(keys, "BUNIT"); push!(vals, _ascii(s.units[name])); push!(coms, "unit of the values")
            end
            grid = s.grid
            if grid !== nothing && ndims(B) == 2 && size(B) == (length(grid[1]), length(grid[2]))
                for (ax, c) in enumerate(grid)
                    d = length(c) > 1 ? c[2] - c[1] : Float64(s.attrs["pixsize"])
                    unit = s.grid_unit == "standard" ? nothing : _ascii(s.grid_unit)
                    append!(keys, ["CTYPE$ax", "CRPIX$ax", "CRVAL$ax", "CDELT$ax"])
                    append!(vals, Any[ax == 1 ? "X" : "Y", 1.0, c[1], d])
                    append!(coms, ["linear axis", "reference pixel", "centre of the first pixel",
                                   unit === nothing ? "pixel size in code length" : "pixel size"])
                    unit === nothing || (push!(keys, "CUNIT$ax"); push!(vals, unit); push!(coms, "length unit"))
                end
            end
            for line in _fits_chunks(summary)
                push!(keys, "COMMENT"); push!(vals, nothing); push!(coms, line)
            end
            write(f, B; header=FITSHeader(keys, vals, coms), name=_ascii(name))
        end
    end
    return file
end

end
