# ====================================================================================
# The input files of the other simulation codes, for sidecars and `simulationrecord`
#
# Each reader registers one of these functions as its `input_files` capability (see
# read_data/register_readers.jl). It names the files that define a run: the parameters, the
# build settings, the problem setup. Sidecars record the ones that exist by name with their
# SHA-256; the RAMSES list lives in sidecar.jl, shared with master.
#
# Where to look: the folder of the snapshot, then the folder above it. Codes often write their
# snapshots into a subfolder of the run (PLUTO's `output_dir`, AREPO's `OutputDir`, a TNG
# `snapdir_NNN/`), while the parameter file stays in the run folder. The first file of a name
# wins, so a file next to the snapshot is preferred to one above it. The helpers live in
# codes_shared.jl, the GADGET family in codes_gadget.jl.
# ====================================================================================

# PLUTO and PLUTO-AMR (Chombo output): the runtime parameters and the compile-time setup
_pluto_input_files(info::InfoType) =
    _files_named(_snapshot_dirs(info.path), ("pluto.ini", "definitions.h"))

# Chombo: PLUTO-AMR's files, or ORION2's input file
_chombo_input_files(info::InfoType) =
    _files_named(_snapshot_dirs(info.path), ("pluto.ini", "definitions.h", "orion2.ini"))

# Athena++: the input file, athinput.<problem>
_athena_input_files(info::InfoType) =
    _files_matching(_snapshot_dirs(info.path), r"^athinput\.")

# FLASH: the runtime parameters, and the setup line and module lists the setup script writes
_flash_input_files(info::InfoType) =
    _files_named(_snapshot_dirs(info.path), ("flash.par", "setup_call", "setup_units", "setup_params"))

# AMReX: every plotfile carries `job_info`, with the inputs, the build and the git hashes of
# the code; a Quokka plotfile also carries `metadata.yaml`, with the units
function _amrex_input_files(info::InfoType)
    plotdir = amrex_meta(info)[:plotfile]
    return [joinpath(plotdir, "job_info"), joinpath(plotdir, "metadata.yaml")]
end
