# ====================================================================================
# Built-in reader registrations (see read_data/reader_interface.jl for the contract).
#
# RAMSES registers the public entry points themselves: it is never called through the
# registry (the entry points run their native body for :ramses), but registering it keeps
# supports/capabilities and the docs capability matrix derived from one mechanism.
#
# The registry is the seam the other-code frontends plug into. The GADGET-HDF5 family
# (GADGET, AREPO, GIZMO) registers here, with a detection hook. PLUTO, Chombo, Athena++, FLASH,
# AMReX and Quokka register the same way on the `multicode` branch, which is installable
# directly:
#
#     ] add https://github.com/ManuelBehrendt/Mera.jl#multicode
#
# Nothing on this branch needs to change to accommodate them — a frontend supplies its own
# `getinfo_*` / `gethydro_*` / `getparticles_*` and calls `register_reader!`.
# ====================================================================================

function register_builtin_readers!()
    register_reader!(:ramses;
        simcodes = ["RAMSES"],
        name = "RAMSES (native AMR)",
        info = getinfo, hydro = gethydro, particles = getparticles,
        gravity = getgravity, rt = getrt, clumps = getclumps,
        # defined later in the load order (export/), so resolved at call time
        physics = info -> _ramses_physics(info),
        input_files = info -> _ramses_input_files(info),
        outputs = path -> checkoutputs(path; verbose=false).outputs,
        output_files = info -> _ramses_output_files(info))

    register_reader!(:gadget;
        # These are different codes. They share one HDF5 snapshot layout, which is why one reader
        # serves them: the routing is by the `simcode` string the file reports, not by the code
        # being the same thing. SWIFT and GIZMO stay here so a file that identifies as one still
        # loads; the docs list only the two that are exercised.
        simcodes = ["GADGET", "AREPO", "SWIFT", "GIZMO"],
        name = "GADGET HDF5 snapshot layout",
        note = "Gas in this layout is particle data: load it with getparticles(info).",
        # a RAMSES run stays RAMSES, even with a GADGET file (initial conditions, say) beside it
        detect = path -> !_is_ramses_run(path) && _is_gadget_run(path), priority = 30,
        info = getinfo_gadget,
        particles = getparticles_gadget,
        groups = getgroups_gadget,
        logs = getlogs_gadget,
        physics = info -> _gadget_physics(info),
        input_files = info -> _gadget_input_files(info),
        outputs = _gadget_output_numbers,
        output_files = info -> _gadget_files(info.output, info.path))

    return nothing
end

register_builtin_readers!()
