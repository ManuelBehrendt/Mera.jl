
# ============================================================================================
# Type-organization convention:
#   This file holds the shared CORE data-model types (units/scales, InfoType, the *DataType
#   containers, map types, …) used across the whole package. Feature-local *value* types that are
#   tightly coupled to one subsystem may live with that subsystem instead of here — e.g. the
#   clumpfind finder/neighbour-index/catalog/tree types in functions/clumpfind.jl, the report card
#   types in functions/report/report.jl, and
#   QuickLookResult in functions/quicklook.jl. (Co-locating a struct with its constructor and
#   methods is intentional; api.md harvests all of them via a module-wide @autodocs regardless.)
# ============================================================================================

"""
Mutable Struct: Contains the created scale factors from code to physical units
"""
mutable struct ScalesType002
# exported

   # length
   Mpc::Float64
   kpc::Float64
   pc::Float64
   mpc::Float64
   ly::Float64
   Au::Float64
   km::Float64
   m::Float64
   cm::Float64
   mm::Float64
   μm::Float64

   # volume
   Mpc3::Float64
   kpc3::Float64
   pc3::Float64
   mpc3::Float64
   ly3::Float64
   Au3::Float64
   km3::Float64
   m3::Float64
   cm3::Float64
   mm3::Float64
   μm3::Float64

   # density
   Msol_pc3::Float64
   Msun_pc3::Float64
   g_cm3::Float64

   # surface
   Msol_pc2::Float64
   Msun_pc2::Float64
   g_cm2::Float64

   # time
   Gyr::Float64
   Myr::Float64
   yr::Float64
   s::Float64
   ms::Float64

   # mass
   Msol::Float64
   Msun::Float64
   Mearth::Float64
   Mjupiter::Float64
   g::Float64

   # speed
   km_s::Float64
   m_s::Float64
   cm_s::Float64


   nH::Float64
   erg::Float64
   g_cms2::Float64

   T_mu::Float64
   K_mu::Float64
   T::Float64
   K::Float64
   Ba::Float64
   g_cm_s2::Float64
   p_kB::Float64
   K_cm3::Float64

   # Entropy units
   erg_g_K::Float64
   keV_cm2::Float64
   erg_K::Float64
   J_K::Float64
   erg_cm3_K::Float64
   J_m3_K::Float64
   kB_per_particle::Float64

   # Angular momentum units
   J_s::Float64
   g_cm2_s::Float64
   kg_m2_s::Float64

   # Magnetic field units
   Gauss::Float64
   muG::Float64
   microG::Float64
   Tesla::Float64

   # Energy scales
   eV::Float64
   keV::Float64
   MeV::Float64

   # Luminosity
   erg_s::Float64
   Lsol::Float64
   Lsun::Float64

   # Number densities
   cm_3::Float64
   pc_3::Float64
   n_e::Float64

   # Cooling and heating rates
   erg_g_s::Float64
   erg_cm3_s::Float64

   # Flux and surface brightness
   erg_cm2_s::Float64
   Jy::Float64
   mJy::Float64
   microJy::Float64

   # Column density
   atoms_cm2::Float64
   NH_cm2::Float64

   # Gravitational and acceleration units
   cm_s2::Float64
   m_s2::Float64
   km_s2::Float64
   pc_Myr2::Float64

   # Gravitational potential and energy units
   erg_g::Float64
   J_kg::Float64
   km2_s2::Float64

   # Gravitational energy analysis units
   u_grav::Float64         # Gravitational energy density [erg/cm³]
   erg_cell::Float64       # Total energy per cell [erg]
   dyne::Float64           # Force [dyne]
   s_2::Float64            # Acceleration per length [s⁻²]
   lambda_J::Float64       # Jeans length scale [cm]
   M_J::Float64            # Jeans mass scale [g]
   t_ff::Float64           # Free-fall time scale [s]
   alpha_vir::Float64      # Dimensionless virial parameter
   delta_rho::Float64      # Dimensionless density contrast
   
   # Missing gravity field unit scales
   a_mag::Float64          # Acceleration magnitude [cm/s²]
   v_esc::Float64          # Escape velocity [cm/s]
   ax::Float64             # x-acceleration component [cm/s²]
   ay::Float64             # y-acceleration component [cm/s²]
   az::Float64             # z-acceleration component [cm/s²]
   epot::Float64           # Gravitational potential [erg/g]

   # ===== DERIVED VARIABLE MAPPINGS =====
   # These map derived variable names to their appropriate physical unit types
   # Following the hydro pattern: getunit(obj, :variable_name, vars, units)
   
   # Basic gravity components
   a_magnitude::Float64                   # Acceleration magnitude [cm/s²]
   escape_speed::Float64                  # Escape velocity [cm/s]  
   gravitational_redshift::Float64        # Dimensionless redshift
   
   # Gravitational energy analysis  
   gravitational_energy_density::Float64  # Energy density [erg/cm³]
   gravitational_binding_energy::Float64  # Binding energy density [erg/cm³]
   total_binding_energy::Float64          # Total energy per cell [erg]
   specific_gravitational_energy::Float64 # Specific energy [erg/g]
   gravitational_work::Float64            # Work/energy [erg]
   jeans_length_gravity::Float64          # Jeans length [cm]
   jeans_mass_gravity::Float64            # Jeans mass [g]
   jeansmass::Float64                     # Jeans mass (hydro) [g]
   freefall_time_gravity::Float64         # Free-fall time [s]
   ekin::Float64                          # Kinetic energy [erg]
   etherm::Float64                        # Thermal energy per cell [erg]
   virial_parameter_local::Float64        # Dimensionless virial param
   Fg::Float64                            # Force [dyne]
   poisson_source::Float64                # Poisson source term [s⁻²]
   
   # Coordinate system components
   ar_cylinder::Float64                   # Cylindrical radial acceleration [cm/s²]
   aϕ_cylinder::Float64                   # Cylindrical azimuthal acceleration [cm/s²]
   ar_sphere::Float64                     # Spherical radial acceleration [cm/s²]
   aθ_sphere::Float64                     # Spherical polar acceleration [cm/s²]
   aϕ_sphere::Float64                     # Spherical azimuthal acceleration [cm/s²]
   r_cylinder::Float64                    # Cylindrical radius [cm]
   r_sphere::Float64                      # Spherical radius [cm]
   ϕ::Float64                             # Azimuthal angle [rad]

   # Dimensionless and angular units
   dimensionless::Float64
   rad::Float64
   deg::Float64

   ScalesType002() = new()
end

"""
Mutable Struct: Contains the unit scales of the loaded simulation

The current scale type, reachable as `info.scale` and as the `scale` field of every data
object. Each field converts a code-unit value into that physical unit, e.g. `scale.kpc`.

Identical to `ScalesType002` plus the `:nG` (nanogauss) magnetic unit. Versioned rather than
extended in place so pre-existing mera/JLD2 files — which store the 133-field
`ScalesType002` layout — still reconstruct; the JLD2 typemap upgrades them on load.
"""
mutable struct ScalesType003
# exported

   # length
   Mpc::Float64
   kpc::Float64
   pc::Float64
   mpc::Float64
   ly::Float64
   Au::Float64
   km::Float64
   m::Float64
   cm::Float64
   mm::Float64
   μm::Float64

   # volume
   Mpc3::Float64
   kpc3::Float64
   pc3::Float64
   mpc3::Float64
   ly3::Float64
   Au3::Float64
   km3::Float64
   m3::Float64
   cm3::Float64
   mm3::Float64
   μm3::Float64

   # density
   Msol_pc3::Float64
   Msun_pc3::Float64
   g_cm3::Float64

   # surface
   Msol_pc2::Float64
   Msun_pc2::Float64
   g_cm2::Float64

   # time
   Gyr::Float64
   Myr::Float64
   yr::Float64
   s::Float64
   ms::Float64

   # mass
   Msol::Float64
   Msun::Float64
   Mearth::Float64
   Mjupiter::Float64
   g::Float64

   # speed
   km_s::Float64
   m_s::Float64
   cm_s::Float64


   nH::Float64
   erg::Float64
   g_cms2::Float64

   T_mu::Float64
   K_mu::Float64
   T::Float64
   K::Float64
   Ba::Float64
   g_cm_s2::Float64
   p_kB::Float64
   K_cm3::Float64

   # Entropy units
   erg_g_K::Float64
   keV_cm2::Float64
   erg_K::Float64
   J_K::Float64
   erg_cm3_K::Float64
   J_m3_K::Float64
   kB_per_particle::Float64

   # Angular momentum units
   J_s::Float64
   g_cm2_s::Float64
   kg_m2_s::Float64

   # Magnetic field units
   Gauss::Float64
   muG::Float64
   microG::Float64
   nG::Float64
   Tesla::Float64

   # Energy scales
   eV::Float64
   keV::Float64
   MeV::Float64

   # Luminosity
   erg_s::Float64
   Lsol::Float64
   Lsun::Float64

   # Number densities
   cm_3::Float64
   pc_3::Float64
   n_e::Float64

   # Cooling and heating rates
   erg_g_s::Float64
   erg_cm3_s::Float64

   # Flux and surface brightness
   erg_cm2_s::Float64
   Jy::Float64
   mJy::Float64
   microJy::Float64

   # Column density
   atoms_cm2::Float64
   NH_cm2::Float64

   # Gravitational and acceleration units
   cm_s2::Float64
   m_s2::Float64
   km_s2::Float64
   pc_Myr2::Float64

   # Gravitational potential and energy units
   erg_g::Float64
   J_kg::Float64
   km2_s2::Float64

   # Gravitational energy analysis units
   u_grav::Float64         # Gravitational energy density [erg/cm³]
   erg_cell::Float64       # Total energy per cell [erg]
   dyne::Float64           # Force [dyne]
   s_2::Float64            # Acceleration per length [s⁻²]
   lambda_J::Float64       # Jeans length scale [cm]
   M_J::Float64            # Jeans mass scale [g]
   t_ff::Float64           # Free-fall time scale [s]
   alpha_vir::Float64      # Dimensionless virial parameter
   delta_rho::Float64      # Dimensionless density contrast

   # Missing gravity field unit scales
   a_mag::Float64          # Acceleration magnitude [cm/s²]
   v_esc::Float64          # Escape velocity [cm/s]
   ax::Float64             # x-acceleration component [cm/s²]
   ay::Float64             # y-acceleration component [cm/s²]
   az::Float64             # z-acceleration component [cm/s²]
   epot::Float64           # Gravitational potential [erg/g]

   # ===== DERIVED VARIABLE MAPPINGS =====
   # These map derived variable names to their appropriate physical unit types
   # Following the hydro pattern: getunit(obj, :variable_name, vars, units)

   # Basic gravity components
   a_magnitude::Float64                   # Acceleration magnitude [cm/s²]
   escape_speed::Float64                  # Escape velocity [cm/s]
   gravitational_redshift::Float64        # Dimensionless redshift

   # Gravitational energy analysis
   gravitational_energy_density::Float64  # Energy density [erg/cm³]
   gravitational_binding_energy::Float64  # Binding energy density [erg/cm³]
   total_binding_energy::Float64          # Total energy per cell [erg]
   specific_gravitational_energy::Float64 # Specific energy [erg/g]
   gravitational_work::Float64            # Work/energy [erg]
   jeans_length_gravity::Float64          # Jeans length [cm]
   jeans_mass_gravity::Float64            # Jeans mass [g]
   jeansmass::Float64                     # Jeans mass (hydro) [g]
   freefall_time_gravity::Float64         # Free-fall time [s]
   ekin::Float64                          # Kinetic energy [erg]
   etherm::Float64                        # Thermal energy per cell [erg]
   virial_parameter_local::Float64        # Dimensionless virial param
   Fg::Float64                            # Force [dyne]
   poisson_source::Float64                # Poisson source term [s⁻²]

   # Coordinate system components
   ar_cylinder::Float64                   # Cylindrical radial acceleration [cm/s²]
   aϕ_cylinder::Float64                   # Cylindrical azimuthal acceleration [cm/s²]
   ar_sphere::Float64                     # Spherical radial acceleration [cm/s²]
   aθ_sphere::Float64                     # Spherical polar acceleration [cm/s²]
   aϕ_sphere::Float64                     # Spherical azimuthal acceleration [cm/s²]
   r_cylinder::Float64                    # Cylindrical radius [cm]
   r_sphere::Float64                      # Spherical radius [cm]
   ϕ::Float64                             # Azimuthal angle [rad]

   # Dimensionless and angular units
   dimensionless::Float64
   rad::Float64
   deg::Float64

   ScalesType003() = new()
end

"""
Mutable Struct: Legacy unit-scale layout, retained so older mera/JLD2 files still load

Superseded by [`ScalesType003`](@ref), which is what new data carries. This type exists only
so files written by earlier Mera versions can be reconstructed and upgraded on load; it is
not what you get from a current [`getinfo`](@ref).
"""
mutable struct ScalesType001
# exported

   # length
   Mpc::Float64
   kpc::Float64
   pc::Float64
   mpc::Float64
   ly::Float64
   Au::Float64
   km::Float64
   m::Float64
   cm::Float64
   mm::Float64
   μm::Float64

   # volume
   Mpc3::Float64
   kpc3::Float64
   pc3::Float64
   mpc3::Float64
   ly3::Float64
   Au3::Float64
   km3::Float64
   m3::Float64
   cm3::Float64
   mm3::Float64
   μm3::Float64

   # density
   Msol_pc3::Float64
   Msun_pc3::Float64
   g_cm3::Float64

   # surface
   Msol_pc2::Float64
   Msun_pc2::Float64
   g_cm2::Float64

   # time
   Gyr::Float64
   Myr::Float64
   yr::Float64
   s::Float64
   ms::Float64

   # mass
   Msol::Float64
   Msun::Float64
   Mearth::Float64
   Mjupiter::Float64
   g::Float64

   # speed
   km_s::Float64
   m_s::Float64
   cm_s::Float64


   nH::Float64
   erg::Float64
   g_cms2::Float64

   T_mu::Float64
   K_mu::Float64
   T::Float64
   K::Float64
   Ba::Float64
   g_cm_s2::Float64
   p_kB::Float64
   K_cm3::Float64
   ScalesType001() = new()
end

"""
Mutable Struct: Contains the physical constants in cgs units
"""
 mutable struct PhysicalUnitsType002
# exported
    # in cgs units
     Au::Float64#cm: Astronomical unit
     Mpc::Float64 #cm: Parsec
     kpc::Float64 #cm: Parsec
     pc::Float64 #cm: Parsec
     mpc::Float64 #cm: MilliParsec
     ly::Float64 #cm: Light year
     Msol::Float64 #g: Solar mass
     Msun::Float64 #g: Sun mass
     Mearth::Float64 #g: Earth mass
     Mjupiter::Float64 #g: Jupiter mass
     Rsol::Float64 #cm: Solar radius
     Rsun::Float64
    # Lsol = #erg s-2: Solar luminosity
    # Mearth = #g: Earh mass

     me::Float64 #g: electron mass
     mp::Float64 #g: proton mass
     mn::Float64 #g: neutron mass
     mH::Float64 #g: hydrogen mass
     amu::Float64 #g: atomic mass unit
     NA::Float64 # Avagadro's number
     c::Float64 #cm s-1: speed of light in a vacuum
    # h = #erg s: Planck constant
    # hbar = #erg s
     G::Float64 # cm3 g-1 g-2 Gravitational constant
     kB::Float64 #erg k-1 Boltzmann constant
     k_B::Float64 #erg k-1 Boltzmann constant (alternative notation)
     
     # Additional astrophysical constants
     h::Float64 #erg·s Planck constant  
     hbar::Float64 #erg·s Reduced Planck constant
     sigma_SB::Float64 #erg/(cm²·s·K⁴) Stefan-Boltzmann constant
     sigma_T::Float64 #cm² Thomson scattering cross-section
     alpha_fs::Float64 #Fine structure constant (dimensionless)
     R_gas::Float64 #erg/(mol·K) Universal gas constant
     
     # Energy units
     eV::Float64 #erg Electron volt
     keV::Float64 #erg Kilo electron volt
     MeV::Float64 #erg Mega electron volt
     GeV::Float64 #erg Giga electron volt
     
     # Luminosity
     Lsol::Float64 #erg/s Solar luminosity
     Lsun::Float64 #erg/s Solar luminosity (alternative notation)
     
     # Additional mass units
     m_u::Float64 #g atomic mass unit (alternative notation)
     
     # Additional time units
     day::Float64 #s Day
     hr::Float64 #s Hour
     min::Float64 #s Minute
     
     Gyr::Float64 #sec: defined as 365.25 days
     Myr::Float64 #sec: defined as 365.25 days
     yr::Float64 #sec: defined as 365.25 days
     PhysicalUnitsType002() = new()
end

"""
Mutable Struct: Legacy physical-constants layout, retained so older mera/JLD2 files still load

Superseded by `PhysicalUnitsType002`, which is what `info.constants` carries today. This type
exists only so files written by earlier Mera versions can be reconstructed and upgraded on
load. Values are in cgs units.
"""
mutable struct PhysicalUnitsType001
# exported
    # in cgs units
     Au::Float64#cm: Astronomical unit
     Mpc::Float64 #cm: Parsec
     kpc::Float64 #cm: Parsec
     pc::Float64 #cm: Parsec
     mpc::Float64 #cm: MilliParsec
     ly::Float64 #cm: Light year
     Msol::Float64 #g: Solar mass
     Msun::Float64 #g: Sun mass
     Mearth::Float64 #g: Earth mass
     Mjupiter::Float64 #g: Jupiter mass
     Rsol::Float64 #cm: Solar radius
     Rsun::Float64
    # Lsol = #erg s-2: Solar luminosity
    # Mearth = #g: Earh mass

     me::Float64 #g: electron mass
     mp::Float64 #g: proton mass
     mn::Float64 #g: neutron mass
     mH::Float64 #g: hydrogen mass
     amu::Float64 #g: atomic mass unit
     NA::Float64 # Avagadro's number
     c::Float64 #cm s-1: speed of light in a vacuum
    # h = #erg s: Planck constant
    # hbar = #erg s
     G::Float64 # cm3 g-1 g-2 Gravitational constant
     kB::Float64 #erg k-1 Boltzmann constant
     Gyr::Float64 #sec: defined as 365.25 days
     Myr::Float64 #sec: defined as 365.25 days
     yr::Float64 #sec: defined as 365.25 days
     PhysicalUnitsType001() = new()
end

"""
Mutable Struct: Contains the full paths of the files belonging to one simulation output

Reachable as `info.fnames`. Each field is the resolved path Mera reads for that component,
e.g. `info.fnames.hydro`, which is useful when checking what a reader actually opened.
"""
mutable struct FileNamesType
    output::String
    info::String
    amr::String
    hydro::String
    hydro_descriptor::String
    gravity::String
    particles::String
    part_descriptor::String
    rt::String
    rt_descriptor::String
    rt_descriptor_v0::String
    clumps::String
    sinks::String
    timer::String
    header::String
    namelist::String
    compilation::String
    makefile::String
    patchfile::String
    FileNamesType() = new()
end

"""
Mutable Struct: Contains the collected information about grid
"""
mutable struct GridInfoType
# exported
    ngridmax::Int
    nstep_coarse::Int
    nx::Int
    ny::Int
    nz::Int
    nlevelmax::Int
    nboundary::Int
    ngrid_current::Int
    bound_key::Array{Float64,1}
    cpu_read::Array{Bool,1}
    # Every record of the amr_XXXXX.out00001 header under its RAMSES name (:t and :aexp at full
    # precision, :dtold/:dtnew per level, :nstep, :einit, :mass_tot_0, …). Needed to write a
    # restartable RAMSES output from Mera data. Empty for mera files saved before this field existed.
    amr_header::Dict{Symbol,Any}
    GridInfoType() = (g = new(); g.amr_header = Dict{Symbol,Any}(); g)
end

"""
Mutable Struct: Contains the collected information about particles
"""
mutable struct PartInfoType
# exported
    eta_sn::Float64
    age_sn::Float64
    f_w::Float64
    Npart::Int
    Ndm::Int
    Nstars::Int
    Nsinks::Int
    Ncloud::Int
    Ndebris::Int
    Nother::Int
    Nundefined::Int
    other_tracer1::Int
    debris_tracer::Int
    cloud_tracer::Int
    star_tracer::Int
    other_tracer2::Int
    gas_tracer::Int
    PartInfoType() = new()
end

"""
Mutable Struct: Contains the collected information about the compilation of RAMSES
"""
mutable struct CompilationInfoType
# exported
    compile_date::String
    patch_dir::String
    remote_repo::String
    local_branch::String
    last_commit::String
    CompilationInfoType() = new()
end

"""
Mutable Struct: Contains the collected information about the descriptors
"""
mutable struct DescriptorType
# exported
    hversion::Int
    hydro::Array{Symbol,1}
    htypes::Array{String,1}
    usehydro::Bool
    hydrofile::Bool

    pversion::Int
    particles::Array{Symbol,1}
    ptypes::Array{String,1}
    useparticles::Bool
    particlesfile::Bool

    gravity::Array{Symbol,1}
    usegravity::Bool
    gravityfile::Bool

    rtversion::Int
    rt::Dict{Any,Any}
    rtPhotonGroups::Dict{Any,Any}
    usert::Bool
    rtfile::Bool

    clumps::Array{Symbol,1}
    useclumps::Bool
    clumpsfile::Bool

    sinks::Array{Symbol,1}
    usesinks::Bool
    sinksfile::Bool

    DescriptorType() = new()
end


mutable struct FilesContentType
    makefile::Array{String,1}
    timerfile::Array{String,1}
    patchfile::Array{String,1}
    FilesContentType() = new()
end

"""
Mutable Struct: Collected information about the selected simulation output
"""
mutable struct InfoType
    # exported
    output::Real
    path::String
    fnames::FileNamesType
    simcode::String
    mtime::DateTime
    ctime::DateTime
    ncpu::Int
    ndim::Int
    levelmin::Int
    levelmax::Int
    boxlen::Float64
    time::Float64
    aexp::Float64
    H0::Float64
    omega_m::Float64
    omega_l::Float64
    omega_k::Float64
    omega_b::Float64
    unit_l::Float64
    unit_d::Float64
    unit_m::Float64
    unit_v::Float64
    unit_t::Float64
    gamma::Float64

    hydro::Bool
    nvarh::Int   # number of hydro variables
    nvarp::Int   # number of particle variables
    nvarrt::Int  # number of rt variables

    variable_list::Array{Symbol,1}  # hydro variable list
    gravity_variable_list::Array{Symbol,1}
    particles_variable_list::Array{Symbol,1}
    rt_variable_list::Array{Symbol,1}
    clumps_variable_list::Array{Symbol,1}
    sinks_variable_list::Array{Symbol,1}
    descriptor::DescriptorType

    amr::Bool
    gravity::Bool
    particles::Bool
    rt::Bool
    clumps::Bool
    sinks::Bool

    namelist::Bool
    namelist_content::Dict{Any,Any}
    # Boundary conditions are NOT recorded in info_*.txt. When the namelist is
    # present they can be inferred: RAMSES is periodic unless &BOUNDARY_PARAMS
    # says otherwise. This is reported, never acted on automatically, because
    # wrapping a non-periodic run would silently produce wrong physics.
    # :periodic | :nonperiodic | :unknown
    boundaries::Symbol
    headerfile::Bool
    makefile::Bool
    files_content::FilesContentType
    timerfile::Bool
    compilationfile::Bool
    patchfile::Bool
    Narraysize::Int
    scale::ScalesType003
    grid_info::GridInfoType
    part_info::PartInfoType
    compilation::CompilationInfoType
    constants::PhysicalUnitsType002
    #overview::simulation_overview
    #cpu_overview::cpu_overview_type
    #boxcenter::Array{Float64,1}
    InfoType() = _zero_plain_fields!(new())
end

# `new()` leaves the plain fields (Bool, Int, Float64) holding whatever was in memory, and they
# count as defined, so nothing fills them later. A reader that never sets one, as the readers of
# other codes do for `namelist` or `rt`, then hands on a random value. Start them at false and zero.
function _zero_plain_fields!(x)
    for (f, T) in zip(fieldnames(typeof(x)), fieldtypes(typeof(x)))
        T <: Union{Bool,Integer,AbstractFloat} && isbitstype(T) && setfield!(x, f, zero(T))
    end
    return x
end




mutable struct LevelType
  imin::Int
  imax::Int
  jmin::Int
  jmax::Int
  kmin::Int
  kmax::Int
end


"""
Abstract Supertype of all the different dataset types
> HydroPartType <: ContainMassDataSetType <: DataSetType
"""
abstract type DataSetType end # exported

"""
Abstract Supertype of all datasets that contain mass variables
> HydroPartType <: ContainMassDataSetType <: DataSetType
"""
abstract type ContainMassDataSetType <: DataSetType end # exported

"""
Abstract Supertype of data-sets that contain hydro and particle data
> HydroPartType <: ContainMassDataSetType <: DataSetType
"""
abstract type HydroPartType <: ContainMassDataSetType end # exported


"""
Mutable Struct: Contains hydro data and information about the selected simulation
> HydroDataType <: HydroPartType
"""
mutable struct HydroDataType <: HydroPartType
    # exported
    data::IndexedTables.AbstractIndexedTable
    info::InfoType
    lmin::Int
    lmax::Int
    boxlen::Float64
    ranges::Array{Float64,1}
    selected_hydrovars::Array{Int,1}
    used_descriptors::Dict{Any,Any}
    smallr::Float64
    smallc::Float64
    scale::ScalesType003  # Updated to current type
    HydroDataType() = new()
end



"""
Mutable Struct: Contains gravity data and information about the selected simulation

Returned by [`getgravity`](@ref). Holds the selected leaf cells in `data`, the originating
[`InfoType`](@ref) in `info`, and the unit scales in `scale`.
> GravDataType <: DataSetType
"""
mutable struct GravDataType <: DataSetType # exported
    data::IndexedTables.AbstractIndexedTable
    info::InfoType
    lmin::Int
    lmax::Int
    boxlen::Float64
    ranges::Array{Float64,1}
    selected_gravvars::Array{Int,1}
    used_descriptors::Dict{Any,Any}
    scale::ScalesType003  # Updated to current type
    GravDataType() = new()
end

"""
Mutable Struct: Contains radiative-transfer (RT) data and information about the selected simulation

Returned by [`getrt`](@ref). Same AMR leaf-cell structure as hydro, carrying the `nvarrt`
RT variables: per photon group `g`, the photon number density `Np` plus the flux components
`Fx`/`Fy`/`Fz`. Mirrors [`GravDataType`](@ref).
> RtDataType <: DataSetType
"""
mutable struct RtDataType <: DataSetType # exported
    data::IndexedTables.AbstractIndexedTable
    info::InfoType
    lmin::Int
    lmax::Int
    boxlen::Float64
    ranges::Array{Float64,1}
    selected_rtvars::Array{Int,1}
    used_descriptors::Dict{Any,Any}
    scale::ScalesType003
    RtDataType() = new()
end

"""
Mutable Struct: Contains particle data and information about the selected simulation
> PartDataType <: HydroPartType
"""
mutable struct PartDataType <: HydroPartType
#exported
    data::IndexedTables.AbstractIndexedTable
    info::InfoType
    lmin::Int
    lmax::Int
    boxlen::Float64
    ranges::Array{Float64,1}
    selected_partvars::Array{Symbol,1}
    used_descriptors::Dict{Any,Any}
    scale::ScalesType003  # Updated to current type
    PartDataType() = new()
end


"""
Mutable Struct: Contains the RAMSES sink-particle catalogue and the simulation metadata

```julia
mutable struct SinkDataType <: ContainMassDataSetType
    data
    info::InfoType
    boxlen::Float64
    ranges::Array{Float64,1}
    selected_sinkvars::Array{Symbol,1}
    used_descriptors::Dict{Any,Any}
    scale::ScalesType003
end
```

Sinks are written by RAMSES as a single CSV per output (`sink_NNNNN.csv`), not as one file per
CPU like the AMR data — the catalogue is small and global. The file carries TWO header lines: the
column names, and the dimensional formula of each column in terms of `m`, `l` and `t`
(e.g. `l t**-1` for a velocity). Mera keeps those formulas in `used_descriptors[:units]` so the
physical meaning of every column survives the read.

Load with [`getsinks`](@ref).
"""
mutable struct SinkDataType <: ContainMassDataSetType
# exported
    data
    info::InfoType
    boxlen::Float64
    ranges::Array{Float64,1}
    selected_sinkvars::Array{Symbol,1}
    used_descriptors::Dict{Any,Any}
    scale::ScalesType003
    SinkDataType() = new()
end


"""
Mutable Struct: Contains clump data and information about the selected simulation
> ClumpDataType <: ContainMassDataSetType
"""
mutable struct ClumpDataType <: ContainMassDataSetType
# exported
    data
    info::InfoType
    boxlen::Float64
    ranges::Array{Float64,1}
    selected_clumpvars::Array{Symbol,1}
    used_descriptors::Dict{Any,Any}
    scale::ScalesType003  # Updated to current type
    ClumpDataType() = new()
end

"""
Union Type: Mask-array that is of type Bool or BitArray
MaskType = Union{Array{Bool,1},BitArray{1}}
"""
MaskType = Union{Array{Bool,1},BitArray{1}} # exported

"""
Union Type: what may be given as a `center` (or `data_center`).

    CenterType = Union{Symbol, Array{<:Any,1}}

A vector as before, `[:bc]`, `[x, y, z]`, or a mix such as `[value, :bc, :bc]`, and now also the
bare symbol `:bc` / `:boxcenter`, which means the same as `[:bc]`. The bare form is normalised to
a vector at the first thing that reads it, so everything downstream still sees a vector.
"""
CenterType = Union{Symbol, Array{<:Any,1}} # exported

# A bare `center=:bc` means the same as `[:bc]`. Normalise once, here, so every converter and
# every downstream index sees a vector and nothing else has to know about the short form.
_as_center(c::Symbol) = Any[c]
_as_center(c::AbstractVector) = c
_as_center(c) = collect(c)                  # a tuple
_is_middle(c) = c === :bc || c === :boxcenter
_is_position(center) = length(center) == 3 && all(c -> c isa Real || _is_middle(c), center)

"""
Union Type: A vector of masks, one per data object
MaskArrayType = Union{ Array{Array{Bool,1},1}, Array{BitArray{1},1} }

Used where several data objects are processed together and each needs its own mask, as
opposed to [`MaskType`](@ref), which is a single mask.
"""
MaskArrayType = Union{ Array{Array{Bool,1},1}, Array{BitArray{1},1} } # exported

"""
Union Type: [`MaskArrayType`](@ref) widened to accept any `AbstractArray{Bool,1}` element
MaskArrayAbstractType = Union{ MaskArrayType, Array{AbstractArray{Bool,1},1} }

The looser form accepted by functions that take masks for several objects at once, such as
the combined `center_of_mass` method.
"""
MaskArrayAbstractType = Union{ MaskArrayType, Array{AbstractArray{Bool,1},1} } # exported
#HydroPartType = Union{HydroDataType, PartDataType}

"""
Mutable Struct: Contains the output statistics returned by wstat
"""
mutable struct WStatType
    mean::Float64
    median::Float64
    std::Float64
    skewness::Float64
    kurtosis::Float64
    min::Float64
    max::Float64
end



"""
Abstract Supertype of all the different dataset type maps
AMRMapsType <: DataMapsType
PartMapsType <: DataMapsType
"""
abstract type DataMapsType end # exported


"""
Mutable Struct: Contains the maps/units returned by an AMR cell-based projection
(hydro, gravity-with-hydro, and radiative-transfer all return this type; the
provenance is preserved in the `.info` field). `smallr`/`smallc` are hydro-only and
set to 0 for RT.

# Fields
- `maps::SortedDict{Symbol,Array{Float64,2}}` — one 2D map per requested quantity, keyed by
  variable symbol (e.g. `:sd`, `:rho`, `:vx`, `:T`). For an intensive variable the map is the
  weighted average per pixel; for an extensive variable (`:sd`, and `:mass`/`:ekin`/`:etherm`/
  `:volume` under `mode=:sum`) it is the per-pixel column/sum. Access as `proj.maps[:sd]`.
- `maps_unit::SortedDict{Symbol,Symbol}` — the physical unit of each map (e.g. `:Msol_pc2`,
  `:g_cm3`, `:km_s`, `:standard` for code units), keyed by the same symbols as `maps`.
- `maps_lmax::SortedDict` — **always empty.** A leftover field: both projection engines
  create it and neither ever writes to it. Do not read a level from it.
- `maps_weight::SortedDict{Symbol,Symbol}` — the weighting used per map: `:mass`, `:volume`, or
  `:nothing` for the extensive `:sum`/`:sd` accumulations that carry no weighting.
- `maps_mode::SortedDict{Symbol,Symbol}` — how each map was reduced: `:mass_weighted`,
  `:volume_weighted`, `:standard`, or `:sum`.
- `lmax_projected::Real` — the maximum AMR level actually used in the projection.
- `lmin::Int`, `lmax::Int` — the simulation's level range carried over for provenance.
- `ranges::Array{Float64,1}` — the 6-element projected sub-box `[xmin,xmax,ymin,ymax,zmin,zmax]`
  in box-fraction units `[0,1]`. (`proj.xrange`/`yrange`/`zrange` are accessor slices of this.)
- `extent::Array{Float64,1}` — `[xmin,xmax,ymin,ymax]` of the map in **code length** units
  (multiply by `proj.scale.kpc` etc. for physical axes); the data-plane extent for plotting.
- `cextent::Array{Float64,1}` — the same extent but **centred** on the chosen projection centre
  (so the centre sits at 0); use for axes labelled relative to the centre.
- `ratio::Float64` — pixel aspect ratio of the map (xspan/yspan).
- `effres::Int` — the effective square resolution (pixels per side); `proj.res` aliases this.
- `pixsize::Float64` — physical size of one pixel in **code length** units (× `scale` for kpc/pc).
- `boxlen::Float64` — the simulation box length in code units.
- `smallr::Float64`, `smallc::Float64` — hydro density/sound-speed floors (0 for RT projections).
- `scale::ScalesType003` — unit-conversion factors (code↔physical) inherited from the dataset.
- `info::InfoType` — the full simulation descriptor (provenance: output, paths, cosmology, …).
- `los`, `up`, `cam_right`, `center::Vector{Float64}` — off-axis camera basis and centre; empty
  `Float64[]` for axis-aligned projections. `proj.direction` returns `:offaxis` when populated.
"""
mutable struct AMRMapsType <: DataMapsType
    maps::DataStructures.SortedDict{Any,Any,Base.Order.ForwardOrdering}
    maps_unit::DataStructures.SortedDict{Any,Any,Base.Order.ForwardOrdering}
    maps_lmax::DataStructures.SortedDict{Any,Any,Base.Order.ForwardOrdering}
    maps_weight::DataStructures.SortedDict{Any,Any,Base.Order.ForwardOrdering}
    maps_mode::DataStructures.SortedDict{Any,Any,Base.Order.ForwardOrdering}
    lmax_projected::Real
    lmin::Int
    lmax::Int
    ranges::Array{Float64,1}
    extent::Array{Float64,1}
    cextent::Array{Float64,1}
    ratio::Float64
    effres::Int
    pixsize::Float64
    boxlen::Float64
    smallr::Float64
    smallc::Float64
    scale::ScalesType003  # Updated to current type
    info::InfoType
    # off-axis camera metadata (empty for axis-aligned projections; see getproperty :direction)
    los::Vector{Float64}
    up::Vector{Float64}
    cam_right::Vector{Float64}
    center::Vector{Float64}
end

# Backward-compatible constructor: the historical 19-argument form (no off-axis
# metadata). Axis-aligned projections and older code/tests keep working unchanged;
# the off-axis path uses the full 23-argument constructor with the camera basis.
AMRMapsType(maps, maps_unit, maps_lmax, maps_weight, maps_mode, lmax_projected, lmin,
            lmax, ranges, extent, cextent, ratio, effres, pixsize, boxlen, smallr,
            smallc, scale, info) =
    AMRMapsType(maps, maps_unit, maps_lmax, maps_weight, maps_mode, lmax_projected, lmin,
                lmax, ranges, extent, cextent, ratio, effres, pixsize, boxlen, smallr,
                smallc, scale, info, Float64[], Float64[], Float64[], Float64[])

"""
    const HydroMapsType = AMRMapsType

**Deprecated alias** for [`AMRMapsType`](@ref) (renamed because gravity and RT
projections return the same AMR-map type, not only hydro). Kept for backward
compatibility: existing code using `HydroMapsType` (construction, `isa`, dispatch)
keeps working unchanged. Prefer `AMRMapsType` in new code.
"""
const HydroMapsType = AMRMapsType

"""
Mutable Struct: Contains the maps/units returned by a **particle** projection
(`projection(::PartDataType, …)`). Particle maps are histogram deposits of the selected
quantity onto the sky grid; provenance is preserved in the `.info` field.

# Fields
- `maps::SortedDict{Symbol,Array{Float64,2}}` — one 2D map per requested quantity, keyed by
  variable symbol (e.g. `:sd` surface density, `:vx`, `:age`). `:sd` is the column mass per
  pixel area; intensive variables are mass- or volume-weighted averages per pixel.
- `maps_unit::SortedDict{Symbol,Symbol}` — the physical unit of each map (e.g. `:Msol_pc2`,
  `:km_s`, `:standard` for code units), keyed by the same symbols as `maps`.
- `maps_lmax::SortedDict` — **always empty.** A leftover field that is created and never
  written, on this path as on the grid one.
- `maps_mode::SortedDict{Symbol,Symbol}` — how each map was reduced: `:mass_weighted`,
  `:volume_weighted`, `:sph`, `:voronoi`, or `:sum` when `mode=:sum` was given. `weighting`
  picks the weight, `mode` picks a weighted mean against a per-pixel total.
- `lmax_projected::Real` — the maximum grid level used.
- `lmin::Int`, `lmax::Int` — the simulation's level range carried over for provenance.
- `ref_time::Real` — the reference time (code units) used to convert birth times to ages for
  age-dependent quantities (e.g. `:age`); taken from `info.time` unless overridden.
- `ranges::Array{Float64,1}` — the 6-element projected sub-box `[xmin,…,zmax]` in box-fraction
  units `[0,1]`. (`proj.xrange`/`yrange`/`zrange` are accessor slices.)
- `extent::Array{Float64,1}` — `[xmin,xmax,ymin,ymax]` of the map in **code length** units
  (× `proj.scale.kpc` etc. for physical axes).
- `cextent::Array{Float64,1}` — the same extent **centred** on the projection centre.
- `ratio::Float64` — pixel aspect ratio of the map (xspan/yspan).
- `effres::Int` — effective square resolution (pixels per side); `proj.res` aliases this.
- `pixsize::Float64` — physical size of one pixel in **code length** units (× `scale` for kpc/pc).
- `boxlen::Float64` — the simulation box length in code units.
- `scale::ScalesType003` — unit-conversion factors (code↔physical) inherited from the dataset.
- `info::InfoType` — the full simulation descriptor (provenance).
- `los`, `up`, `cam_right`, `center::Vector{Float64}` — off-axis camera basis and centre; empty
  `Float64[]` for axis-aligned projections. `proj.direction` returns `:offaxis` when populated.
"""
mutable struct PartMapsType <: DataMapsType
    maps::DataStructures.SortedDict{Any,Any,Base.Order.ForwardOrdering}
    maps_unit::DataStructures.SortedDict{Any,Any,Base.Order.ForwardOrdering}
    maps_lmax::DataStructures.SortedDict{Any,Any,Base.Order.ForwardOrdering}
    maps_mode::DataStructures.SortedDict{Any,Any,Base.Order.ForwardOrdering}
    lmax_projected::Real
    lmin::Int
    lmax::Int
    ref_time::Real
    ranges::Array{Float64,1}
    extent::Array{Float64,1}
    cextent::Array{Float64,1}
    ratio::Float64
    effres::Int
    pixsize::Float64
    boxlen::Float64
    scale::ScalesType003  # Updated to current type
    info::InfoType
    # off-axis camera metadata (empty for axis-aligned projections)
    los::Vector{Float64}
    up::Vector{Float64}
    cam_right::Vector{Float64}
    center::Vector{Float64}
end

# Backward-compatible constructor: the historical 17-argument form (no off-axis metadata).
PartMapsType(maps, maps_unit, maps_lmax, maps_mode, lmax_projected, lmin, lmax, ref_time,
             ranges, extent, cextent, ratio, effres, pixsize, boxlen, scale, info) =
    PartMapsType(maps, maps_unit, maps_lmax, maps_mode, lmax_projected, lmin, lmax, ref_time,
                 ranges, extent, cextent, ratio, effres, pixsize, boxlen, scale, info,
                 Float64[], Float64[], Float64[], Float64[])

# ----------------------------------------------------------------------------
# Convenience property accessors (non-breaking) for legacy test expectations
# ----------------------------------------------------------------------------
# Older tests (and external analysis scripts) referenced fields like
#   proj.xrange, proj.yrange, proj.res, proj.pxsize, proj.unit, proj.direction
# These were never explicit struct fields in the current refactored type
# definitions (which store a single 6-element `ranges` array and `effres`).
# To preserve backward compatibility without altering the memory layout of the
# core map structs we provide lightweight `getproperty` fallbacks.

function Base.getproperty(h::AMRMapsType, s::Symbol)
    if s === :xrange
        return h.ranges[1:2]
    elseif s === :yrange
        return h.ranges[3:4]
    elseif s === :zrange
        return h.ranges[5:6]
    elseif s === :res
        return h.effres
    elseif s === :pxsize
        return h.pixsize
    elseif s === :unit
        # If exactly one unit is present return it, else indicate mixed set
        if length(h.maps_unit) == 1
            return first(values(h.maps_unit))
        else
            return :mixed
        end
    elseif s === :direction
        # Off-axis projections store a line-of-sight vector; axis-aligned ones leave
        # it empty (historical behaviour → :unspecified sentinel for equality tests).
        return isempty(getfield(h, :los)) ? :unspecified : :offaxis
    else
        return getfield(h, s)
    end
end

function Base.getproperty(p::PartMapsType, s::Symbol)
    if s === :xrange
        return p.ranges[1:2]
    elseif s === :yrange
        return p.ranges[3:4]
    elseif s === :zrange
        return p.ranges[5:6]
    elseif s === :res
        return p.effres
    elseif s === :pxsize
        return p.pixsize
    elseif s === :unit
        if length(p.maps_unit) == 1
            return first(values(p.maps_unit))
        else
            return :mixed
        end
    elseif s === :direction
        return isempty(getfield(p, :los)) ? :unspecified : :offaxis
    else
        return getfield(p, s)
    end
end




"""
Mutable Struct: Contains the 2D histogram returned by the function: histogram2 and information about the selected simulation
"""
mutable struct Histogram2DMapType
    map::Array{Float64,2}
    closed::Symbol
    weight::Tuple{Symbol,Symbol}
    nbins::Array{Int,1}
    xrange::StepRangeLen{Float64,Base.TwicePrecision{Float64},Base.TwicePrecision{Float64}}
    yrange::StepRangeLen{Float64,Base.TwicePrecision{Float64},Base.TwicePrecision{Float64}}
    extent::Array{Float64,1}
    ratio::Float64
    scale::ScalesType003  # Updated to current type
    info::InfoType
end



"""
Mutable Struct: Contains the existing simulation snapshots in a folder and a list of the empty output-folders
"""
mutable struct CheckOutputNumberType
    outputs::Array{Int,1}
    miss::Array{Int,1}
    path::String
end


"""
Mutable Struct: Contains fields to use as arguments in functions
"""
Base.@kwdef mutable struct ArgumentsType

    pxsize::Union{Array{<:Any,1}, Missing}   = missing
    res::Union{Real, Missing}               = missing
    lmax::Union{Real, Missing}              = missing


    xrange::Union{Array{<:Any,1}, Missing}  = missing
    yrange::Union{Array{<:Any,1}, Missing}  = missing
    zrange::Union{Array{<:Any,1}, Missing}  = missing

    radius::Union{Array{<:Real,1}, Missing} = missing
    height::Union{Real, Missing}            = missing
    direction::Union{Symbol, Missing}       = missing

    plane::Union{Symbol, Missing}           = missing
    plane_ranges::Union{Array{<:Any,1}, Missing}  = missing
    thickness::Union{Real, Missing}         = missing
    position::Union{Real, Missing}          = missing

    # off-axis projection (line of sight / camera orientation)
    los::Union{Array{<:Real,1}, Missing}    = missing
    up::Union{Array{<:Real,1}, Missing}     = missing
    theta::Union{Real, Missing}             = missing
    phi::Union{Real, Missing}               = missing
    angle_unit::Union{Symbol, Missing}      = missing
    binning::Union{Symbol, Missing}         = missing
    nmax::Union{Int, Missing}               = missing
    inclination::Union{Real, Missing}    = missing
    azimuth::Union{Real, Missing}        = missing
    position_angle::Union{Real, Missing} = missing
    axis::Union{Symbol, Array{<:Real,1}, Missing} = missing

    center::Union{CenterType, Missing}      = missing

    range_unit::Union{Symbol, Missing}      = missing
    data_center::Union{CenterType, Missing} = missing
    data_center_unit::Union{Symbol, Missing} = missing

    verbose::Union{Bool, Missing}           = missing
    show_progress::Union{Bool, Missing}     = missing
    verbose_threads::Union{Bool, Missing}   = missing

end

# Conversion functions for backward compatibility with old JLD2 files
function Base.convert(::Type{ScalesType002}, old::ScalesType001)
    new_scales = ScalesType002()
    # Copy all fields that exist in both types
    for field in fieldnames(ScalesType001)
        if field != Symbol("") && hasfield(ScalesType002, field)
            setfield!(new_scales, field, getfield(old, field))
        end
    end
    return new_scales
end

function Base.convert(::Type{ScalesType003}, old::Union{ScalesType001,ScalesType002})
    new_scales = ScalesType003()
    for field in fieldnames(ScalesType003)
        if hasfield(typeof(old), field) && isdefined(old, field)
            setfield!(new_scales, field, getfield(old, field))
        end
    end
    # nG is new in 003: derive it from Gauss (older types don't store it)
    # nG is new in 003: derive from Gauss when the source actually carried it (ScalesType002), else 0
    # (ScalesType001 predates the magnetic units; isdefined() can't tell — Float64 fields are isbits and
    # always "defined", so check the SOURCE type's field set). The scale is refreshed on load anyway.
    new_scales.nG = hasfield(typeof(old), :Gauss) ? new_scales.Gauss * 1e9 : 0.0
    return new_scales
end

function Base.convert(::Type{PhysicalUnitsType002}, old::PhysicalUnitsType001)
    # Create new PhysicalUnitsType002 and copy only existing fields from PhysicalUnitsType001
    new_units = PhysicalUnitsType002()
    
    # Copy all fields that exist in both types
    for field in intersect(fieldnames(PhysicalUnitsType001), fieldnames(PhysicalUnitsType002))
        if hasfield(PhysicalUnitsType001, field) && hasfield(PhysicalUnitsType002, field)
            setfield!(new_units, field, getfield(old, field))
        end
    end
    
    # Set default values for fields that are new in PhysicalUnitsType002
    # These are reasonable physical constants in CGS units
    if hasfield(PhysicalUnitsType002, :km)
        new_units.km = 1.0e5  # cm
    end
    if hasfield(PhysicalUnitsType002, :m)
        new_units.m = 1.0e2   # cm
    end
    if hasfield(PhysicalUnitsType002, :mm)
        new_units.mm = 0.1    # cm
    end
    if hasfield(PhysicalUnitsType002, :μm)
        new_units.μm = 1.0e-4 # cm
    end
    
    # Volume units
    if hasfield(PhysicalUnitsType002, :Mpc3)
        new_units.Mpc3 = new_units.Mpc^3
    end
    if hasfield(PhysicalUnitsType002, :kpc3)
        new_units.kpc3 = new_units.kpc^3
    end
    if hasfield(PhysicalUnitsType002, :pc3)
        new_units.pc3 = new_units.pc^3
    end
    if hasfield(PhysicalUnitsType002, :mpc3)
        new_units.mpc3 = new_units.mpc^3
    end
    if hasfield(PhysicalUnitsType002, :ly3)
        new_units.ly3 = new_units.ly^3
    end
    if hasfield(PhysicalUnitsType002, :Au3)
        new_units.Au3 = new_units.Au^3
    end
    if hasfield(PhysicalUnitsType002, :km3)
        new_units.km3 = (1.0e5)^3  # cm^3
    end
    if hasfield(PhysicalUnitsType002, :m3)
        new_units.m3 = (1.0e2)^3   # cm^3
    end
    if hasfield(PhysicalUnitsType002, :cm3)
        new_units.cm3 = 1.0        # cm^3
    end
    if hasfield(PhysicalUnitsType002, :mm3)
        new_units.mm3 = (0.1)^3    # cm^3
    end
    if hasfield(PhysicalUnitsType002, :μm3)
        new_units.μm3 = (1.0e-4)^3 # cm^3
    end
    
    # Add other missing fields with defaults
    if hasfield(PhysicalUnitsType002, :s)
        new_units.s = 1.0          # seconds
    end
    if hasfield(PhysicalUnitsType002, :ms)
        new_units.ms = 1.0e-3      # seconds
    end
    if hasfield(PhysicalUnitsType002, :min)
        new_units.min = 60.0       # seconds
    end
    if hasfield(PhysicalUnitsType002, :day)
        new_units.day = 86400.0    # seconds
    end
    if hasfield(PhysicalUnitsType002, :hr)
        new_units.hr = 3600.0      # seconds
    end
    
    return new_units
end

# JLD2.jl rconvert methods for robust loading with field mapping
# Handle ScalesType001 -> ScalesType002 upgrade using NamedTuple from JLD2
function JLD2.rconvert(::Type{ScalesType002}, nt::NamedTuple)
    scale = ScalesType002()
    
    # Copy all common fields from NamedTuple to new type
    common_fields = intersect(keys(nt), fieldnames(ScalesType002))
    for field in common_fields
        if hasfield(typeof(nt), field) && hasfield(ScalesType002, field)
            setfield!(scale, field, getfield(nt, field))
        end
    end
    
    # Set default values for new fields that don't exist in old type
    new_fields = setdiff(fieldnames(ScalesType002), keys(nt))
    for field in new_fields
        # Set reasonable default values for new fields
        if field == :erg_g_K
            setfield!(scale, field, 1.0)
        elseif field == :keV_cm2
            setfield!(scale, field, 1.0)
        elseif field == :Gauss
            setfield!(scale, field, 1.0)
        elseif field == :dimensionless
            setfield!(scale, field, 1.0)
        elseif field == :rad
            setfield!(scale, field, 1.0)
        elseif field == :deg
            setfield!(scale, field, 180.0 / π)
        else
            # For other new fields, set to 1.0 as reasonable default
            setfield!(scale, field, 1.0)
        end
    end

    return scale
end

# Handle ScalesType{,001,002} -> ScalesType003 upgrade using NamedTuple from JLD2 (loads old mera files)
function JLD2.rconvert(::Type{ScalesType003}, nt::NamedTuple)
    scale = ScalesType003()

    # Copy all common fields from NamedTuple to new type
    common_fields = intersect(keys(nt), fieldnames(ScalesType003))
    for field in common_fields
        if hasfield(typeof(nt), field) && hasfield(ScalesType003, field)
            setfield!(scale, field, getfield(nt, field))
        end
    end

    # Set default values for new fields that don't exist in old type
    new_fields = setdiff(fieldnames(ScalesType003), keys(nt))
    for field in new_fields
        field == :nG && continue   # derived from Gauss after the loop (Gauss is guaranteed set by then)
        if field == :erg_g_K
            setfield!(scale, field, 1.0)
        elseif field == :keV_cm2
            setfield!(scale, field, 1.0)
        elseif field == :Gauss
            setfield!(scale, field, 1.0)
        elseif field == :dimensionless
            setfield!(scale, field, 1.0)
        elseif field == :rad
            setfield!(scale, field, 1.0)
        elseif field == :deg
            setfield!(scale, field, 180.0 / π)
        else
            # For other new fields, set to 1.0 as reasonable default
            setfield!(scale, field, 1.0)
        end
    end

    # :nG (nanogauss) is new in ScalesType003 — derive it from Gauss (now set) rather than default to 1.0
    if :nG in new_fields
        setfield!(scale, :nG, scale.Gauss * 1e9)
    end

    return scale
end

# Handle PhysicalUnitsType upgrades if needed
function JLD2.rconvert(::Type{PhysicalUnitsType001}, nt::NamedTuple)
    units = PhysicalUnitsType001()
    
    # Copy all available fields from NamedTuple
    for field in intersect(keys(nt), fieldnames(PhysicalUnitsType001))
        if hasfield(typeof(nt), field) && hasfield(PhysicalUnitsType001, field)
            setfield!(units, field, getfield(nt, field))
        end
    end
    
    return units
end

# Handle PhysicalUnitsType002 conversions from NamedTuple
function JLD2.rconvert(::Type{PhysicalUnitsType002}, nt::NamedTuple)
    units = PhysicalUnitsType002()
    
    # Copy all available fields from NamedTuple
    for field in intersect(keys(nt), fieldnames(PhysicalUnitsType002))
        if hasfield(typeof(nt), field) && hasfield(PhysicalUnitsType002, field)
            setfield!(units, field, getfield(nt, field))
        end
    end
    
    # Set default values for missing fields
    missing_fields = setdiff(fieldnames(PhysicalUnitsType002), keys(nt))
    for field in missing_fields
        # Set reasonable defaults for missing physical constants
        if field == :h
            setfield!(units, field, 6.62607015e-27)  # Planck constant in erg⋅s
        elseif field == :hbar
            setfield!(units, field, 1.054571817e-27)  # Reduced Planck constant
        elseif field == :sigma_SB
            setfield!(units, field, 5.670374419e-5)   # Stefan-Boltzmann constant
        else
            setfield!(units, field, 1.0)  # Default fallback
        end
    end

    return units
end


# ─────────────────────────────────────────────────────────────────────────────────────────────────
# Forward-compatible loading of the container / metadata structs.
# A mera (JLD2) file stores these by their struct layout, so if a future Mera release ADDS a field to
# any of them an already-saved file would otherwise fail to reconstruct (the same break that adding
# :nG to ScalesType caused). Routing each through `JLD2.Upgrade` in the loaddata / info typemaps hands
# the on-disk object to this generic rconvert as a NamedTuple: present fields are copied verbatim; a
# field that is NEW in the current layout is zero-filled when it is a `Number` (a sane default) and
# otherwise left unset (a missing Array/Dict/String is better left undefined than silently fabricated).
# Nested Mera fields (scale, constants, descriptor, grid_info, …) are upgraded via their own typemap
# entries before they reach here. Adding a field to any of these structs therefore needs no extra code.
function _mera_rconvert(::Type{T}, nt::NamedTuple) where {T}
    obj = T()
    for (i, f) in enumerate(fieldnames(T))
        if haskey(nt, f)
            setfield!(obj, f, getfield(nt, f))
        else
            FT = fieldtype(T, i)
            # zero-fill a NEW field only when it is a CONCRETE Number (zero(Real) etc. would throw on an
            # abstract type); abstract-Number and ref fields are left unset rather than fabricated.
            if FT <: Number && isconcretetype(FT)
                setfield!(obj, f, zero(FT))
            elseif FT === String
                # An empty String, not "leave it undefined". Leaving it unset let the object LOAD but
                # made it impossible to SAVE again: JLD2 refuses an undefined field, so an old
                # mera-file round-tripped into a file Mera could no longer read (seen with
                # FileNamesType.sinks, a field newer than the AVALON files). "" is not a fabricated
                # filename, it is an honest "not recorded", and isfile("") is false, which is the
                # answer callers want anyway.
                setfield!(obj, f, "")
            elseif FT === Symbol
                # Same reasoning as String above: a file written before this field
                # existed must still round-trip. :unknown is not a guess, it is the
                # honest answer for "this file predates the field".
                setfield!(obj, f, :unknown)
            end
        end
    end
    return obj
end

# What the Mera types stored in a file are today; the container types are added in the loop below.
const _CURRENT_TYPES = Dict{String,Any}(
    "Mera.PhysicalUnitsType"    => JLD2.Upgrade(PhysicalUnitsType002),
    "Mera.PhysicalUnitsType001" => JLD2.Upgrade(PhysicalUnitsType002),
    "Mera.PhysicalUnitsType002" => PhysicalUnitsType002,
    "Mera.ScalesType"           => JLD2.Upgrade(ScalesType003),
    "Mera.ScalesType001"        => JLD2.Upgrade(ScalesType003),
    "Mera.ScalesType002"        => JLD2.Upgrade(ScalesType003),
    "Mera.ScalesType003"        => ScalesType003,
    "Mera.InfoType001"          => JLD2.Upgrade(InfoType),
)

for T in (FileNamesType, GridInfoType, PartInfoType, CompilationInfoType, DescriptorType, InfoType,
          HydroDataType, GravDataType, RtDataType, PartDataType, ClumpDataType, SinkDataType)
    @eval JLD2.rconvert(::Type{$T}, nt::NamedTuple) = _mera_rconvert($T, nt)
    _CURRENT_TYPES["Mera.$(nameof(T))"] = JLD2.Upgrade(T)
end

# The `typemap` for JLD2 in every function that reads Mera files (loaddata, infodata, viewdata,
# batch_convert_mera). JLD2 calls it with the name of each type it finds in the file.
#
# Files up to Mera 1.7 hold their LZ4 compressor as an object of CodecLz4. It only tells how the file
# was written, and its types differ between versions of CodecLz4: JLD2 fails when it fills those of
# 0.4.7 with the fields of an older one. So they are read as they are stored.
function _file_typemap(file, name::String, params)
    haskey(_CURRENT_TYPES, name) && return _CURRENT_TYPES[name]
    startswith(name, "CodecLz4.") && return JLD2.UnknownType{Symbol(name), Tuple{params...}}
    return JLD2.default_typemap(file, name, params)
end
