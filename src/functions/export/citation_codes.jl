# ====================================================================================
# The papers of the other simulation codes, for `citation` and `datacite`
#
# `citation.jl` and `simulation_record.jl` are shared with master and list RAMSES only. The codes
# read on this branch add their own paper here, so those two files stay the same on both branches.
# Every entry was checked against its Crossref record.
#
# The GADGET family (GADGET, AREPO, GIZMO, SWIFT) registers its papers in codes_gadget.jl.
#
# Keys: `_CODE_PAPERS` is looked up with the code name in upper case, `_CODE_CITATIONS` with the
# name exactly as the reader stores it in `info.simcode`. Chombo itself has no journal paper with
# a DOI; a Chombo file cites the code that wrote it (the `written_by` of its physics record):
# PLUTO-AMR, or ORION2 and its sink particles. An AMReX plotfile cites AMReX and the code that
# names itself in `job_info`: Castro, MAESTROeX or Nyx.
# ====================================================================================

const _MULTICODE_PAPERS = Dict(
    "PLUTO" => """
    @article{Mignone2007,
      author  = {Mignone, A. and Bodo, G. and Massaglia, S. and Matsakos, T. and Tesileanu, O. and Zanni, C. and Ferrari, A.},
      title   = {PLUTO: A Numerical Code for Computational Astrophysics},
      journal = {The Astrophysical Journal Supplement Series},
      volume  = {170},
      pages   = {228--242},
      year    = {2007},
      doi     = {10.1086/513316}
    }""",
    "Athena++" => """
    @article{Stone2020,
      author  = {Stone, James M. and Tomida, Kengo and White, Christopher J. and Felker, Kyle G.},
      title   = {The Athena++ Adaptive Mesh Refinement Framework: Design and Magnetohydrodynamic Solvers},
      journal = {The Astrophysical Journal Supplement Series},
      volume  = {249},
      pages   = {4},
      year    = {2020},
      doi     = {10.3847/1538-4365/ab929b}
    }""",
    "FLASH" => """
    @article{Fryxell2000,
      author  = {Fryxell, B. and Olson, K. and Ricker, P. and Timmes, F. X. and Zingale, M. and Lamb, D. Q. and MacNeice, P. and Rosner, R. and Truran, J. W. and Tufo, H.},
      title   = {FLASH: An Adaptive Mesh Hydrodynamics Code for Modeling Astrophysical Thermonuclear Flashes},
      journal = {The Astrophysical Journal Supplement Series},
      volume  = {131},
      pages   = {273--334},
      year    = {2000},
      doi     = {10.1086/317361}
    }""",
    "Quokka" => """
    @article{Wibking2022,
      author  = {Wibking, Benjamin D. and Krumholz, Mark R.},
      title   = {QUOKKA: a code for two-moment AMR radiation hydrodynamics on GPUs},
      journal = {Monthly Notices of the Royal Astronomical Society},
      volume  = {512},
      pages   = {1430--1449},
      year    = {2022},
      doi     = {10.1093/mnras/stac439}
    }""",
    "AMReX" => """
    @article{Zhang2019,
      author  = {Zhang, Weiqun and Almgren, Ann and Beckner, Vince and Bell, John and Blaschke, Johannes and others},
      title   = {AMReX: a framework for block-structured adaptive mesh refinement},
      journal = {Journal of Open Source Software},
      volume  = {4},
      pages   = {1370},
      year    = {2019},
      doi     = {10.21105/joss.01370}
    }""")

for (code, bib) in _MULTICODE_PAPERS
    _CODE_PAPERS[uppercase(code)] = [(when = nothing, bibtex = bib)]
    _CODE_CITATIONS[code] = _bibtex_doi(bib)
end

# Chombo files: the papers of the code that wrote them
const _CHOMBO_PAPERS = (
    pluto_amr = """
    @article{Mignone2012,
      author  = {Mignone, A. and Zanni, C. and Tzeferacos, P. and van Straalen, B. and Colella, P. and Bodo, G.},
      title   = {The PLUTO Code for Adaptive Mesh Computations in Astrophysical Fluid Dynamics},
      journal = {The Astrophysical Journal Supplement Series},
      volume  = {198},
      pages   = {7},
      year    = {2012},
      doi     = {10.1088/0067-0049/198/1/7}
    }""",
    orion2 = """
    @article{Li2012,
      author  = {Li, Pak Shing and Martin, Daniel F. and Klein, Richard I. and McKee, Christopher F.},
      title   = {A Stable, Accurate Methodology for High Mach Number, Strong Magnetic Field MHD Turbulence with Adaptive Mesh Refinement: Resolution and Refinement Studies},
      journal = {The Astrophysical Journal},
      volume  = {745},
      pages   = {139},
      year    = {2012},
      doi     = {10.1088/0004-637X/745/2/139}
    }""",
    orion2_sinks = """
    @article{Krumholz2004,
      author  = {Krumholz, Mark R. and McKee, Christopher F. and Klein, Richard I.},
      title   = {Embedding Lagrangian Sink Particles in Eulerian Grids},
      journal = {The Astrophysical Journal},
      volume  = {611},
      pages   = {399--412},
      year    = {2004},
      doi     = {10.1086/421935}
    }""")

_written_by(code) = p -> _sc_get(p, "written_by") == code
_CODE_PAPERS["CHOMBO"] = [
    (when = _written_by("PLUTO-AMR"), bibtex = _MULTICODE_PAPERS["PLUTO"]),
    (when = _written_by("PLUTO-AMR"), bibtex = _CHOMBO_PAPERS.pluto_amr),
    (when = _written_by("ORION2"), bibtex = _CHOMBO_PAPERS.orion2),
    (when = p -> _written_by("ORION2")(p) && _sc_get(p, "summary", "sinks") === true,
     bibtex = _CHOMBO_PAPERS.orion2_sinks)]

# AMReX plotfiles: the code that names itself in `job_info`
const _AMREX_PAPERS = (
    Castro = """
    @article{Almgren2010,
      author  = {Almgren, A. S. and Beckner, V. E. and Bell, J. B. and Day, M. S. and Howell, L. H. and Joggerst, C. C. and Lijewski, M. J. and Nonaka, A. and Singer, M. and Zingale, M.},
      title   = {CASTRO: A New Compressible Astrophysical Solver. I. Hydrodynamics and Self-gravity},
      journal = {The Astrophysical Journal},
      volume  = {715},
      pages   = {1221--1238},
      year    = {2010},
      doi     = {10.1088/0004-637X/715/2/1221}
    }""",
    MAESTROeX = """
    @article{Fan2019,
      author  = {Fan, Duoming and Nonaka, Andrew and Almgren, Ann S. and Harpole, Alice and Zingale, Michael},
      title   = {MAESTROeX: A Massively Parallel Low Mach Number Astrophysical Solver},
      journal = {The Astrophysical Journal},
      volume  = {887},
      pages   = {212},
      year    = {2019},
      doi     = {10.3847/1538-4357/ab4f75}
    }""",
    Nyx = """
    @article{Almgren2013,
      author  = {Almgren, Ann S. and Bell, John B. and Lijewski, Mike J. and Luki{\\'c}, Zarija and Van Andel, Ethan},
      title   = {Nyx: A Massively Parallel AMR Code for Computational Cosmology},
      journal = {The Astrophysical Journal},
      volume  = {765},
      pages   = {39},
      year    = {2013},
      doi     = {10.1088/0004-637X/765/1/39}
    }""")

for (code, bib) in pairs(_AMREX_PAPERS)
    push!(_CODE_PAPERS["AMREX"], (when = _written_by(String(code)), bibtex = bib))
end
