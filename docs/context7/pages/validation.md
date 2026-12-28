# How the Readers Are Tested

Mera reads every code with the same functions. This page shows how that claim is checked: on
files built to the format specifications, and on real output of each code, against answers that
are known.

## Two kinds of tests

**Format fixtures.** Small files written exactly to each format's specification, a few kilobytes
each. They pin down geometry, units, cell conventions and field names, need no data, and run in
every test run. They can only test what their author expected.

**Real output.** Snapshots written by the codes themselves. They found what the fixtures could
not: three readers assumed γ = 5/3 where the run had stored another value, GADGET-4 writes shorter
header arrays than GADGET-3, and a PartType5 can hold dark matter instead of black holes. These
tests need the data and skip themselves without it.

## Real-data tests

| Test | Data | Codes | What is checked |
|---|---|---|---|
| `94_agora_realdata_validation.jl` | AGORA CosmoRun public release (Roca-Fàbrega et al. 2024), about 70 GB | RAMSES, AREPO, GADGET-3, GIZMO | the code is detected; halo centre, radius and masses against the values AGORA publishes; for AREPO against its own SUBFIND catalogue |
| `95_sedov_codecompare_realdata.jl` | one 3-D Sedov explosion, about 2 GB | FLASH, RAMSES, Athena++, PLUTO (gPLUTO), Quokka | the code is detected; γ = 1.4; mass exactly 1; energy conserved to 10⁻¹²; the shock front within 5 % of Sedov–Taylor, the five fronts within 1.5 % of each other |
| `96_sedov_function_matrix_realdata.jl` | the same Sedov runs | all five | every function on every code: Mera files keep data and metadata; centre of mass, momentum and angular momentum vanish; regions hold the exact analytic mass; maps, phase diagrams, PDFs and covering grids hold the total mass; masks match filters; the five codes agree on the shocked shell |
| Chombo part of `52_pluto_reader_tests.jl` | the `IsothermalSphere` and `TurbBoxLowRes` samples of the yt sample data, both written by ORION2, 50 and 92 MB | Chombo | the leaf cells against an independent reader and against the box counts, levels, fields, gravity potential, the code that wrote it and its sinks; in the isothermal MHD turbulence, p/ρ is the same in every cell once the magnetic energy is taken off |
| `97_quokka_radiation_realdata.jl` | Quokka's `RadhydroShell` problem, 64³, one radiation group, 79 MB | Quokka | the radiation fields of `getvar`: energy density, reduced flux between 0 and 1 (Quokka runs with a reduced speed of light but stores the true flux), radiation temperature |
| GADGET-4 part of `60_gadget_reader_tests.jl` | a 64³ dark-matter run of GADGET-4, 7.6 MB | GADGET-4 | halo masses and positions against the run's own SUBFIND catalogue, to 0.01–0.09 % |

Some public samples of the yt collection were checked once by hand, when a reader learned to open them:
EAGLE, OWLS and an isothermal collapse ([GADGET page](gadget_reader.md)), a cosmological run of Nyx and a
star formation run of Orion ([AMReX page](amrex_reader.md)).

The Sedov problem has an exact solution (Taylor 1950, Sedov 1959; Kamm & Timmes 2007 for the
constant), so the answers are physics, not just agreement between codes. The AGORA test compares
with the values the AGORA collaboration publishes with its data.

## The data

| Data | Where it comes from | Who ran it |
|---|---|---|
| AGORA CosmoRun | the public release of the AGORA collaboration | the AGORA collaboration |
| Sedov, FLASH | the `Sedov3D` sample of the yt sample data | J. ZuHone, 2012, FLASH 4-alpha |
| Sedov, other four codes | the same problem set up from the FLASH run's parameters | the Mera maintainer, with public releases of each code |
| GADGET-4 run | the public GADGET-4 code, 64³ dark matter | the Mera maintainer |
| Quokka radiation run | the `RadhydroShell` test problem of Quokka 25.03, unchanged | the Mera maintainer |
| Chombo samples | the `IsothermalSphere` and `TurbBoxLowRes` samples of the yt sample data | ORION2 users; the sample collection does not name them |

Each Sedov folder and the Quokka radiation folder hold a `versions.txt` with the code version, build command, input files and
any change made to the code, and the input files themselves.

## Running them yourself

Point the tests at the data and run the suite:

```bash
MERA_AGORA_DATA=/path/to/AGORA/PaperIV \
MERA_CODECOMPARE_DATA=/path/to/CodeCompare/Sedov3D \
MERA_QUOKKA_RADSHELL_DATA=/path/to/CodeCompare/QuokkaRadShell \
julia --project -e 'using Pkg; Pkg.test("Mera")'
```

Without these variables the real-data tests skip themselves and the rest of the suite runs.

## The same analysis, with figures

- [AGORA CosmoRun, four codes](46_multi_AGORA_CosmoRun.md): the halo of the AGORA comparison,
  read from four codes, with figures after AGORA Paper III.
- [Sedov blast, five codes](47_multi_Sedov_CodeComparison.md): one explosion in five codes
  against the exact solution.

See also: [Differences between Codes](differences_between_codes.md),
[Multi-code overview](multicode.md).


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/validation
