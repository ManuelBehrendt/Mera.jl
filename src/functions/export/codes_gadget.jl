# ====================================================================================
# The GADGET family (GADGET, AREPO, GIZMO, SWIFT) in the FAIR records: the papers to cite,
# the input files of a run and its physics
# ====================================================================================

const _GADGET_FAMILY_PAPERS = Dict(
    "AREPO" => """
    @article{Springel2010,
      author  = {Springel, Volker},
      title   = {E pur si muove: Galilean-invariant cosmological hydrodynamical simulations on a moving mesh},
      journal = {Monthly Notices of the Royal Astronomical Society},
      volume  = {401},
      pages   = {791--851},
      year    = {2010},
      doi     = {10.1111/j.1365-2966.2009.15715.x}
    }""",
    "GIZMO" => """
    @article{Hopkins2015,
      author  = {Hopkins, Philip F.},
      title   = {A new class of accurate, mesh-free hydrodynamic simulation methods},
      journal = {Monthly Notices of the Royal Astronomical Society},
      volume  = {450},
      pages   = {53--110},
      year    = {2015},
      doi     = {10.1093/mnras/stv195}
    }""",
    "SWIFT" => """
    @article{Schaller2024,
      author  = {Schaller, Matthieu and Borrow, Josh and Draper, Peter W. and Ivkovic, Mladen and McAlpine, Stuart and others},
      title   = {Swift: a modern highly parallel gravity and smoothed particle hydrodynamics solver for astrophysical and cosmological applications},
      journal = {Monthly Notices of the Royal Astronomical Society},
      volume  = {530},
      pages   = {2378--2419},
      year    = {2024},
      doi     = {10.1093/mnras/stae922}
    }""")

# GADGET files do not say which GADGET wrote them, so a GADGET run lists both papers; keep the
# one for your version.
const _GADGET_PAPERS = ["""
    @article{Springel2005,
      author  = {Springel, Volker},
      title   = {The cosmological simulation code GADGET-2},
      journal = {Monthly Notices of the Royal Astronomical Society},
      volume  = {364},
      pages   = {1105--1134},
      year    = {2005},
      doi     = {10.1111/j.1365-2966.2005.09655.x}
    }""", """
    @article{Springel2021,
      author  = {Springel, Volker and Pakmor, R{\\"u}diger and Zier, Oliver and Reinecke, Martin},
      title   = {Simulating cosmic structure formation with the GADGET-4 code},
      journal = {Monthly Notices of the Royal Astronomical Society},
      volume  = {506},
      pages   = {2871--2949},
      year    = {2021},
      doi     = {10.1093/mnras/stab1855}
    }"""]

for (code, bib) in _GADGET_FAMILY_PAPERS
    _CODE_PAPERS[code] = [(when = nothing, bibtex = bib)]
    _CODE_CITATIONS[code] = _bibtex_doi(bib)
end
_CODE_PAPERS["GADGET"] = [(when = nothing, bibtex = b) for b in _GADGET_PAPERS]
_CODE_CITATIONS["GADGET"] = _bibtex_doi(last(_GADGET_PAPERS))

# GADGET family: the parameters the run used and the build options. AREPO and GADGET-4 write
# parameters-usedvalues into the output folder; param.txt and Config.sh are the names their
# examples use for the parameter file and the build options.
_gadget_input_files(info::InfoType) =
    _files_named(_snapshot_dirs(info.path), (_GADGET_PARAMFILE, "param.txt", "Config.sh"))

# the attributes of an HDF5 group as a dictionary; `nothing` when the file has none of the groups
function _gadget_group_attrs(f, groups)
    g = findfirst(n -> haskey(f, n), groups)
    g === nothing && return nothing
    a = attributes(f[groups[g]])
    return OrderedDict{String,Any}(k => read(a[k]) for k in sort!(collect(keys(a))))
end

_truthy(v) = v isa Number ? v != 0 : nothing

# How the run solves the gas. GIZMO has several methods and names the one it was compiled with; an
# older GIZMO file does not say.
const _GIZMO_METHODS = ("HYDRO_MESHLESS_FINITE_MASS" => "meshless finite mass",
                        "HYDRO_MESHLESS_FINITE_VOLUME" => "meshless finite volume",
                        "HYDRO_REGULAR_GRID" => "regular grid",
                        "HYDRO_PRESSURE_SPH" => "SPH", "HYDRO_DENSITY_SPH" => "SPH")
function _gadget_hydro_method(code::AbstractString, options)
    code == "AREPO" && return "moving mesh"
    code == "GADGET" && return "SPH"
    i = options === nothing ? nothing : findfirst(m -> haskey(options, first(m)), _GIZMO_METHODS)
    return i === nothing ? nothing : last(_GIZMO_METHODS[i])
end

# The SPH kernel a GADGET-4 build was compiled with, from its Config options (GADGET-4 user guide,
# "Kernel"); `nothing` when the file does not say (GADGET-2 and GADGET-3 write no options, GIZMO has
# other names for its kernels). projection reads it for sph_kernel=:auto and falls back to the cubic
# spline.
const _GADGET_KERNEL_OPTIONS = ("CUBIC_SPLINE_KERNEL" => "cubic", "WENDLAND_C2_KERNEL" => "wendland2",
                                "WENDLAND_C4_KERNEL" => "wendland4", "WENDLAND_C6_KERNEL" => "wendland6")
function _gadget_kernel(cfg)
    cfg === nothing && return nothing
    for (opt, kernel) in _GADGET_KERNEL_OPTIONS
        haskey(cfg, opt) && return kernel
    end
    return nothing
end

function _gadget_physics(info::InfoType)
    files = _gadget_files(info.output, info.path)
    hdr, cfg, par = _gadget_open(first(files)) do f
        h = attributes(f["Header"])
        hdr = OrderedDict{String,Any}(k => read(h[k]) for k in sort!(collect(keys(h))))
        hdr["NumPart_Total"] = _gadget_npart_total(h)
        options = _gadget_options(f)
        cfg = options === nothing ? nothing : OrderedDict{String,Any}(k => options[k] for k in sort!(collect(keys(options))))
        (hdr, cfg, _gadget_group_attrs(f, ("Parameters",)))
    end
    gasb = :bx in info.particles_variable_list
    # a parameters-usedvalues file next to the snapshot stands in for a missing Parameters group
    par === nothing && (par = _ini_sections(_first_file(_snapshot_dirs(info.path), _GADGET_PARAMFILE)))
    n = hdr["NumPart_Total"]
    flag(k) = _truthy(get(hdr, k, nothing))
    param(k) = par === nothing ? nothing : _truthy(get(par, k, nothing))
    option(k...) = cfg === nothing ? nothing : any(o -> haskey(cfg, o), k)
    method = _gadget_hydro_method(info.simcode, cfg)
    selfgravity = info.simcode == "GIZMO" && cfg !== nothing ?           # GIZMO names what is off
        !option("SELFGRAVITY_OFF", "RT_SELFGRAVITY_OFF") : option("SELFGRAVITY")
    summary = _physics_summary(
        "hydro"              => n[1] > 0 ? _on("method" => method,
                                               "kernel" => method == "SPH" ? _gadget_kernel(cfg) : nothing) : false,
        "mhd"                => gasb || option("MHD", "MAGNETIC"),
        "gravity"            => _known(selfgravity === true ? _on("pm_grid" => _gadget_option(cfg, "PMGRID")) : selfgravity,
                                       info.simcode == "GADGET" ? true : nothing),   # GADGET-2 always has gravity
        "particles"          => any(>(0), n[2:end]),
        "radiative_transfer" => cfg === nothing ? nothing : any(k -> k == "MRT" || startswith(k, "RT_"), keys(cfg)),
        "cooling"            => _known(param("CoolingOn"), flag("Flag_Cooling"), option("COOLING")),
        "star_formation"     => _known(param("StarformationOn"), flag("Flag_Sfr"), option("USE_SFR", "GALSF")),
        "feedback"           => _known(flag("Flag_Feedback"), option("GFM_WINDS", "GFM_STELLAR_EVOLUTION")),
        # PartType5 holds black holes, or boundary dark matter in some zooms (see the reader)
        "sinks"              => _known(option("BLACK_HOLES", "SINK_PARTICLES"),
                                       n[6] > 0 && !(5 in _gadget_family_codes(info).dm) ? true : nothing))
    flags = OrderedDict{String,Any}(k => v for (k, v) in hdr if startswith(k, "Flag_"))
    return _physics_record(summary, "header_flags" => flags, "config" => cfg, "parameters" => par)
end
