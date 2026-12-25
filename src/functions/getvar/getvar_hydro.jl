# RT-aware mean molecular weight μ from the tracked ionization (and, with H2 chemistry,
# molecular) state, including metallicity when a per-cell metal mass fraction is available:
#   μ = 1 / [ X_H·h_p + (X_He/4)(1+xHeII+2xHeIII) + Z/A_Z ]
# where h_p is the number of hydrogen particles per H nucleus:
#   h_p = 1 + xHII                  without H2 chemistry, or
#   h_p = xHI + 2·xHII + xH2        with H2 chemistry, xH2 = (1−xHI−xHII)/2
# (h_p → 1 / 0.5 / 2 for neutral-atomic / fully-ionized / fully-molecular pure H, so
#  μ → 1 / 0.5 / 2 respectively). X_H = X(1-Z)/(X+Y), X_He = Y(1-Z)/(X+Y) ⇒ X_H+X_He+Z=1.
#  • X, Y are the primordial H/He mass fractions from the RT descriptor (info_rt).
#  • Z is the local metal mass fraction (the :metallicity hydro scalar); 0 if absent.
#  • A_Z ≈ 16 is a representative mean atomic mass of metals (O-dominated).
#  • He is neutral when its ionization is not tracked; metal free electrons are neglected
#    (RAMSES-RT does not track metal ionization; a sub-percent correction to μ).
const _RT_A_METAL = 16.0

# RAMSES-RT stores the ionization fractions as passive hydro scalars in a fixed order
# (set in rt/rt_init.f90): [xHI (only with H2 chemistry), xHII, xHeII, xHeIII (only with
# He)]. RAMSES writes no isH2 flag, so the species COUNT fixes the layout:
#   nIons = 1 + isH2 + 2·isHe   ⇒   isH2 = iseven(nIons) (∈ {2,4}),  isHe = nIons ≥ 3.
# `iIons` points at the FIRST stored fraction (xHI with H2, else xHII). Returns the
# 1-based variable_list index of each species (0 if that species is not stored).
#
# `iIons` is RAMSES's INTERNAL index, and the output file orders the variables differently
# for MHD. Internally: ρ, momentum (3), energy, B (3 faces), then the passive scalars. In the
# output: ρ, v (3), B left (3), B right (3), p, then the scalars. So with MHD every scalar sits
# 3 columns later in the output (the right faces), and reading column iIons gave a B component.
# For hydro the two orders agree.
function _rt_species(rtd, vlist)
    i0 = rtd[:iIons] + (:bx_right in vlist ? 3 : 0)
    nI = get(rtd, :nIons, 1)
    isH2 = iseven(nI)
    isHe = nI >= 3
    iHII = i0 + (isH2 ? 1 : 0)
    return (isH2=isH2, isHe=isHe,
            iHI    = isH2 ? i0 : 0,
            iHII   = iHII,
            iHeII  = isHe ? iHII + 1 : 0,
            iHeIII = isHe ? iHII + 2 : 0)
end

# The variable_list names of the ionization fractions an RT run stores; empty for other runs.
# Readers that load only some variables add these so the temperature can use μ per cell.
function _rt_ion_columns(info)
    # data built in memory, and older Mera files, may carry no RT descriptor at all
    (isdefined(info, :descriptor) && isdefined(info.descriptor, :rt)) || return Symbol[]
    rtd = info.descriptor.rt
    haskey(rtd, :iIons) || return Symbol[]
    vl = info.variable_list
    sp = _rt_species(rtd, vl)
    return [vl[i] for i in (sp.iHI, sp.iHII, sp.iHeII, sp.iHeIII) if 0 < i <= length(vl)]
end

function _rt_mu(dataobject, data, rtd)
    vlist = dataobject.info.variable_list
    sp = _rt_species(rtd, vlist)
    X = get(rtd, :X_fraction, 0.76)
    Y = get(rtd, :Y_fraction, 1.0 - X)
    xHII = select(data, vlist[sp.iHII])
    # local metal mass fraction (passive scalar) if the run tracks it
    Z = in(:metallicity, propertynames(data.columns)) ? select(data, :metallicity) : zero(xHII)
    XH  = @. X * (1.0 - Z) / (X + Y)
    XHe = @. Y * (1.0 - Z) / (X + Y)
    # hydrogen particles per H nucleus (atoms + protons + electrons, + H2 molecules)
    if sp.isH2
        xHI = select(data, vlist[sp.iHI])
        xH2 = @. max((1.0 - xHI - xHII) / 2.0, 0.0)
        hp  = @. xHI + 2.0*xHII + xH2
    else
        hp  = @. 1.0 + xHII
    end
    if sp.isHe
        xHeII  = select(data, vlist[sp.iHeII])
        xHeIII = select(data, vlist[sp.iHeIII])
        return @. 1.0 / (XH*hp + (XHe/4)*(1.0 + xHeII + 2.0*xHeIII) + Z/_RT_A_METAL)
    else
        return @. 1.0 / (XH*hp + (XHe/4) + Z/_RT_A_METAL)
    end
end

# Hydrogen number density [cm^-3] for RT-derived quantities, with the run's hydrogen mass
# fraction X from the RT descriptor (X = 1 for the pure-hydrogen Strömgren test). getinfo builds
# scale.nH with the same X, but this does not rely on it: a setcomposition! or a Mera file saved
# with an older scale table leaves the RT densities right.
function _rt_nH(dataobject, data, rtd)
    X = get(rtd, :X_fraction, 0.76)
    return select(data, :rho) .* (dataobject.info.unit_d * X / dataobject.info.constants.mH)
end

function get_data(  dataobject::HydroDataType,
                    vars::Array{Symbol,1},
                    units::Array{Symbol,1},
                    direction::Symbol,
                    center::CenterType,
                    mask::MaskType,
                    ref_time::Real)

    boxlen = dataobject.boxlen
    lmax = dataobject.lmax
    isamr = checkuniformgrid(dataobject, lmax)
    vars_dict = Dict()
    #vars = unique(vars)

    # Early mask application for performance optimization
    if length(mask) > 1
        # Filter the IndexedTables data first to process only masked rows
        # This gives true O(masked_cells) performance instead of O(total_cells)
        masked_data = _subset_table_keyed(dataobject.data, mask)
        # Columnar selection + shared metadata, not `t[indices]` + `deepcopy`. The deepcopy
        # duplicated the WHOLE table and was discarded on the next line, and row indexing
        # materialises a NamedTuple per row (the >10-column inlining cliff). Together they cost
        # ~460 allocations per particle and made the documented `bulk_velocity(halo, mask=...)`
        # idiom 200-350x slower than the unmasked path on 25M rows.
        filtered_dataobject = construct_datatype(masked_data, dataobject)
        use_mask_in_recursion = [false]  # Don't apply mask in recursive calls since data is pre-filtered
    else
        filtered_dataobject = dataobject
        masked_data = dataobject.data
        use_mask_in_recursion = mask  # Use original mask for recursive calls
    end

    if direction == :z
        apos = :cx
        bpos = :cy
        cpos = :cz

        avel = :vx
        bvel = :vy
        cvel = :vz

    elseif direction == :y
        apos = :cz
        bpos = :cx
        cpos = :cy

        avel = :vz
        bvel = :vx
        cvel = :vy
    elseif direction == :x
        apos = :cz
        bpos = :cy
        cpos = :cx

        avel = :vz
        bvel = :vy
        cvel = :vx
    end


    column_names = propertynames(masked_data.columns)

    for i in vars

        # quantities that are in the datatable
        if in(i, column_names)

            selected_unit = getunit(dataobject, i, vars, units)
            if i == :cx
                if isamr
                    # For AMR, we need level information - but now using pre-filtered data
                    vars_dict[i] = select(masked_data, apos) .- 2 .^select(masked_data, :level) .* center[1]
                else # if uniform grid
                    vars_dict[i] = select(masked_data, apos) .- 2^lmax .* center[1]
                end
            elseif i == :cy
                if isamr
                    vars_dict[i] = select(masked_data, bpos) .- 2 .^select(masked_data, :level) .* center[2]
                else # if uniform grid
                    vars_dict[i] = select(masked_data, bpos) .- 2^lmax .* center[2]
                end
            elseif i == :cz
                if isamr
                    vars_dict[i] = select(masked_data, cpos) .- 2 .^select(masked_data, :level) .* center[3]
                else # if uniform grid
                    vars_dict[i] = select(masked_data, cpos) .- 2^lmax .* center[3]
                end
            else
                # For all other variables, just apply units to pre-filtered data
                vars_dict[i] = select(masked_data, i) .* selected_unit
            end

        # quantities that are derived from the variables in the data table
        # :level is a STORED column on AMR output only. On a uniform grid every cell sits at
        # levelmin, so RAMSES writes no level information and the column is absent — getvar then
        # failed with "no rule computes it", which breaks code written against AMR data when it is
        # handed uniform output. Supply the constant instead. Guarded on !isamr so that a genuinely
        # missing level on AMR data still raises rather than being silently invented.
        elseif i == :level && !isamr
            vars_dict[:level] = fill(lmax, length(masked_data))
        # One per cell. On its own it is just ones; its purpose is `projection(obj, :ncell)`, where
        # the deposit counts how many cells fed each pixel. That count is what separates a pixel
        # you can quote from one built out of a single cell.
        elseif i == :ncell
            vars_dict[:ncell] = fill(1.0, length(masked_data))
        elseif i == :cellsize
            selected_unit = getunit(dataobject, :cellsize, vars, units)
            if isamr
                # Use pre-filtered data for level information
                vars_dict[:cellsize] = _cellsize_col(dataobject.boxlen, select(masked_data, :level), selected_unit)
            else # if uniform grid
                vars_dict[:cellsize] = fill(dataobject.boxlen / 2^lmax * selected_unit, length(masked_data))
            end
        elseif i == :volume
            selected_unit = getunit(dataobject, :volume, vars, units)
            # For volume calculation, we can use the cellsize from vars_dict if it's already calculated
            if haskey(vars_dict, :cellsize)
                vars_dict[:volume] = convert(Array{Float64,1}, vars_dict[:cellsize] .^3 .* selected_unit)
            else
                # Calculate cellsize on the fly using filtered data
                cellsize_vals = getvar(filtered_dataobject, :cellsize, mask=use_mask_in_recursion)
                vars_dict[:volume] = convert(Array{Float64,1}, cellsize_vals .^3 .* selected_unit)
            end
            # exact region splitting (subregion(obj, ::AbstractRegion; split=true)): scale the
            # occupied volume by the per-cell inside-fraction so totals are the in-region amounts.
            in(:fraction, column_names) && (vars_dict[:volume] .*= select(masked_data, :fraction))

        elseif i == :jeanslength
            selected_unit = getunit(dataobject, :jeanslength, vars, units)
            vars_dict[:jeanslength] = getvar(filtered_dataobject, :cs, unit=:cm_s, mask=use_mask_in_recursion)  .*
                                        sqrt(3. * pi / (32. * dataobject.info.constants.G))  ./
                                        sqrt.( getvar(filtered_dataobject, :rho, unit=:g_cm3, mask=use_mask_in_recursion) ) ./ dataobject.info.scale.cm  .*  selected_unit
        elseif i == :jeansnumber
            selected_unit = getunit(dataobject, :jeansnumber, vars, units)
            vars_dict[:jeansnumber] = getvar(filtered_dataobject, :jeanslength, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cellsize, mask=use_mask_in_recursion) ./ selected_unit

        # Further Jeans-length conventions (see docs "Jeans & collapse"). All use the classical
        # λ_J = sqrt(π c² / (G ρ)) and differ only in the sound speed c:
        #   _iso : c² = P/ρ   (isothermal; Truelove+1997, RAMSES `jeans_refine`, Federrath+2011)
        #   _ad  : c² = γP/ρ  (adiabatic)
        # Mera's :cs is adiabatic, so c_iso = c_s/√γ. Computed in CGS, returned in code length
        # units (as :jeanslength) before `selected_unit` converts.
        elseif i == :jeanslength_iso || i == :jeanslength_ad
            selected_unit = getunit(dataobject, i, vars, units)
            gamma_fac = i == :jeanslength_iso ? 1.0 / dataobject.info.gamma : 1.0
            vars_dict[i] = sqrt.( pi .* gamma_fac .* getvar(filtered_dataobject, :cs, unit=:cm_s, mask=use_mask_in_recursion).^2 ./
                                  (dataobject.info.constants.G .* getvar(filtered_dataobject, :rho, unit=:g_cm3, mask=use_mask_in_recursion)) ) ./
                           dataobject.info.scale.cm .* selected_unit

        # Cells per Jeans length, N_J = λ_J/Δx (the quantity RAMSES `jeans_refine` sets).
        elseif i == :jeansnumber_iso || i == :jeansnumber_ad
            selected_unit = getunit(dataobject, i, vars, units)
            lvar = i == :jeansnumber_iso ? :jeanslength_iso : :jeanslength_ad
            vars_dict[i] = getvar(filtered_dataobject, lvar, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cellsize, mask=use_mask_in_recursion) ./ selected_unit

        # Truelove et al. (1997) Jeans number J = Δx/λ_J (isothermal λ_J); their criterion is J ≤ 1/4.
        # Note this is the INVERSE of :jeansnumber / :jeansnumber_iso.
        elseif i == :jeansnumber_truelove
            selected_unit = getunit(dataobject, :jeansnumber_truelove, vars, units)
            vars_dict[:jeansnumber_truelove] = getvar(filtered_dataobject, :cellsize, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :jeanslength_iso, mask=use_mask_in_recursion) ./ selected_unit

        elseif i == :jeansmass
            selected_unit = getunit(dataobject, :jeansmass, vars, units)
            # Jeans mass: M_J = (4π/3)(λ_J/2)³ρ
            lambda_j = getvar(filtered_dataobject, :jeanslength, mask=use_mask_in_recursion)
            rho = getvar(filtered_dataobject, :rho, mask=use_mask_in_recursion)
            vars_dict[:jeansmass] = @. (4π/3) * (lambda_j/2)^3 * rho * selected_unit


        elseif i == :freefall_time
            selected_unit = getunit(dataobject, :freefall_time, vars, units)
            # √(3π/32Gρ) with G[cgs], ρ[g/cm³] is in physical SECONDS; divide by scale.s (seconds per
            # code-time) so the field is in CODE time units — then `selected_unit` (code→requested) makes
            # every time unit correct (:Myr, :yr, :s, …) and :standard returns code units, as for all
            # other fields. (Previously the raw seconds were multiplied by code→unit, double-converting.)
            vars_dict[:freefall_time] = sqrt.( 3. * pi / (32. * dataobject.info.constants.G) ./ getvar(filtered_dataobject, :rho, unit=:g_cm3, mask=use_mask_in_recursion)  ) ./ dataobject.info.scale.s .* selected_unit

        elseif i == :virial_parameter_local
            selected_unit = getunit(dataobject, :virial_parameter_local, vars, units)
            # Virial parameter: α_vir = 5σ²R/(GM) where σ = cs (sound speed), R = cellsize.
            #
            # α_vir is DIMENSIONLESS, so every input must be in the same system as `G`, which
            # `constants.G` gives in CGS. Ask for CGS explicitly — exactly as :jeanslength and
            # :freefall_time above do. Taking :cs/:mass/:cellsize in CODE units and dividing by a
            # CGS G (as this line did until now) inflates the result by unit_d·unit_t² — 1.5e7 on
            # the spiral_clumps fixture — with no error and a plausible-looking number.
            cs = getvar(filtered_dataobject, :cs, unit=:cm_s, mask=use_mask_in_recursion)
            mass = getvar(filtered_dataobject, :mass, unit=:g, mask=use_mask_in_recursion)
            cellsize = getvar(filtered_dataobject, :cellsize, unit=:cm, mask=use_mask_in_recursion)
            G = dataobject.info.constants.G
            vars_dict[:virial_parameter_local] = @. (5 * cs^2 * cellsize) / (G * mass) * selected_unit

        elseif i == :mass
            selected_unit = getunit(dataobject, :mass, vars, units)
            # Use masked_data instead of calling getmass which uses original dataobject.data
            if isamr
                # one cell volume per level, looked up instead of computed for every cell
                level = select(masked_data, :level)
                volume = [(boxlen / 2^l)^3 for l in 0:maximum(level; init=0)]
                vars_dict[:mass] = select(masked_data, :rho) .* getindex.(Ref(volume), level .+ 1) .* selected_unit
            else # if uniform grid
                vars_dict[:mass] = select( masked_data, :rho=>p->p * (boxlen / 2^lmax)^3 ) .* selected_unit
            end
            # exact region splitting: weight by the per-cell inside-fraction (see :volume above)
            in(:fraction, column_names) && (vars_dict[:mass] .*= select(masked_data, :fraction))

        # 1D THERMAL velocity dispersion of the mean gas particle.
        #
        #   sigma_th = sqrt(k_B T / (mu m_H)) = sqrt(P/rho) = cs / sqrt(gamma)
        #
        # The middle form is what we compute, and it is exact without knowing mu: P/rho IS
        # k_B T/(mu m_H) by the ideal gas law, whatever the ionization state. That matters for RT
        # runs, where mu varies per cell and the constant mu behind plain :T is wrong by a large
        # factor. Verified against sqrt(k_B*T_rt/(mu*m_H)) built from the LOCAL mu.
        #
        # It is ISOTROPIC: a Maxwellian has the same 1D width along every axis, so there is no
        # x/y/z or r/theta/phi variant. Combine it with a directional bulk dispersion as
        #   sigma_total^2 = sigma_bulk^2 + sigma_thermal^2
        # because the line profile is a convolution, so the VARIANCES add.
        #
        # This is the width for a particle of the mean mass mu*m_H. A specific emitting species of
        # mass m_X is narrower by sqrt(mu*m_H/m_X): CO is 28x heavier than H, so 5.3x narrower.
        elseif i == :σ_thermal || i == :sigma_thermal
            selected_unit = getunit(dataobject, i, vars, units)
            vars_dict[i] = sqrt.( select(masked_data, :p) ./ select(masked_data, :rho) ) .* selected_unit

        elseif i == :cs
            selected_unit = getunit(dataobject, :cs, vars, units)
            vars_dict[:cs] =   sqrt.( dataobject.info.gamma .*
                                        select( masked_data, :p) ./
                                        select( masked_data, :rho) ) .* selected_unit

        elseif i == :T || i == :Temp || i == :Temperature
            # p/ρ times the unit, which carries a constant μ. An RT run tracks the ionization, so
            # there μ is taken per cell instead (the same as :T_rt), in whatever unit was asked for.
            selected_unit = getunit(dataobject, i, vars, units)
            T_const = select(masked_data, :p) ./ select(masked_data, :rho) .* selected_unit
            ions = _rt_ion_columns(dataobject.info)
            if !isempty(ions) && all(in(propertynames(masked_data.columns)), ions)
                mu_const = dataobject.info.scale.K / dataobject.info.scale.T_mu
                vars_dict[i] = T_const .* (_rt_mu(dataobject, masked_data, dataobject.info.descriptor.rt) ./ mu_const)
            else
                isempty(ions) || @warn "getvar :$i: this RT run's ionization fractions ($(join(ions, ", "))) " *
                    "were not loaded, so the temperature uses the constant μ. Load them with gethydro " *
                    "to get μ per cell." maxlog=1
                vars_dict[i] = T_const
            end

        elseif i == :overdensity || i == :delta
            # Gas overdensity δ = ρ/ρ̄_b − 1 relative to the mean (proper) baryon
            # density at the snapshot redshift (cosmological runs only).
            # Dimensionless; δ ≥ −1, ≈ 0 in the mean field, ≫ 1 in collapsed gas.
            if !iscosmological(dataobject.info)
                error("getvar :$i (gas overdensity) is only defined for cosmological runs.")
            end
            selected_unit = getunit(dataobject, i, vars, units)
            rho_mean = mean_baryon_density(dataobject.info)
            vars_dict[i] = (select(masked_data, :rho) .* dataobject.info.scale.g_cm3 ./ rho_mean .- 1.0) .* selected_unit

        # RT ionization fractions (semantic names) — passive hydro scalars whose
        # position is given by the RT descriptor (iIons), in RAMSES order
        # HII, HeII, HeIII. So :xHII = variable iIons, :xHeII = iIons+1, etc.
        elseif i == :xHII || i == :xHeII || i == :xHeIII
            rtd = dataobject.info.descriptor.rt
            haskey(rtd, :iIons) || error("getvar :$i needs the RT ionization fractions (descriptor :iIons); load an RT run.")
            sp = _rt_species(rtd, dataobject.info.variable_list)   # H2-aware species layout
            ion_idx = i == :xHII ? sp.iHII : (i == :xHeII ? sp.iHeII : sp.iHeIII)
            ion_idx == 0 && error("getvar :$i: this run does not track that species (nIons=$(get(rtd,:nIons,0))).")
            selected_unit = getunit(dataobject, i, vars, units)
            vars_dict[i] = select(masked_data, dataobject.info.variable_list[ion_idx]) .* selected_unit

        # Hydrogen recombination emissivity proxy: ∝ n_e·n_HII ≈ n_HII²  [cm^-6].
        # n_HII = n_H · xHII, with the ionization fraction taken from the hydro
        # variable identified by the RT descriptor (iIons). Project with mode=:sum
        # for a mock recombination-line (e.g. Hα) emission map of an HII region.
        elseif i == :em_recomb
            rtd = dataobject.info.descriptor.rt
            if !haskey(rtd, :iIons)
                error("getvar :em_recomb needs the RT ionization fraction (descriptor :iIons); load an RT run.")
            end
            selected_unit = getunit(dataobject, :em_recomb, vars, units)
            nH = _rt_nH(dataobject, masked_data, rtd)                     # n_H [cm^-3]
            vlist = dataobject.info.variable_list
            xhii = select(masked_data, vlist[_rt_species(rtd, vlist).iHII])
            vars_dict[:em_recomb] = @. (nH * xhii)^2 * selected_unit

        # RT-derived number densities [cm^-3]. n_H = rho * scale.nH (= X/m_H * unit_d);
        # the ionization fractions are located via the RT descriptor (iIons), RAMSES
        # order HII, HeII, HeIII. n_HII = n_H·xHII, n_HI = n_H·(1-xHII). The free-electron
        # density n_e sums H and (if tracked) He contributions:
        # n_e = n_HII + n_HeII + 2·n_HeIII, with n_He = n_H · Y/(4X) from the descriptor.
        elseif i == :n_HII || i == :n_HI || i == :n_e
            rtd = dataobject.info.descriptor.rt
            if !haskey(rtd, :iIons)
                error("getvar :$i needs the RT ionization fractions (descriptor :iIons); load an RT run.")
            end
            sp = _rt_species(rtd, dataobject.info.variable_list)
            selected_unit = getunit(dataobject, i, vars, units)
            vlist = dataobject.info.variable_list
            nH    = _rt_nH(dataobject, masked_data, rtd)                    # n_H [cm^-3], X from descriptor
            xHII  = select(masked_data, vlist[sp.iHII])
            if i == :n_HII
                vars_dict[i] = @. nH * xHII * selected_unit
            elseif i == :n_HI
                # atomic neutral H: the stored xHI with H2 chemistry, else the closure 1 − xHII
                xHI = sp.isH2 ? select(masked_data, vlist[sp.iHI]) : (1.0 .- xHII)
                vars_dict[i] = @. nH * xHI * selected_unit
            else  # :n_e — free electrons from H (H2 is neutral), plus He if it is tracked
                ne = nH .* xHII
                # Same X/Y fallback convention as _rt_mu (default X=0.76, Y=1-X) so the
                # two paths agree when the descriptor omits the fractions.
                Xf = get(rtd, :X_fraction, 0.76)
                Yf = get(rtd, :Y_fraction, 1.0 - Xf)
                if sp.isHe && Xf > 0
                    nHe    = nH .* (Yf / (4.0 * Xf))
                    xHeII  = select(masked_data, vlist[sp.iHeII])
                    xHeIII = select(masked_data, vlist[sp.iHeIII])
                    ne = @. ne + nHe * (xHeII + 2.0 * xHeIII)
                end
                vars_dict[i] = ne .* selected_unit
            end

        # RT neutral atomic-hydrogen fraction xHI. With H2 chemistry RAMSES tracks xHI and
        # xHII as SEPARATE stored scalars, so xHI is read directly; without H2 it is the
        # closure 1 − xHII (located via the descriptor).
        elseif i == :xHI
            rtd = dataobject.info.descriptor.rt
            haskey(rtd, :iIons) || error("getvar :xHI needs the RT ionization fraction (descriptor :iIons); load an RT run.")
            sp = _rt_species(rtd, dataobject.info.variable_list)
            selected_unit = getunit(dataobject, :xHI, vars, units)
            vlist = dataobject.info.variable_list
            xHI = sp.isH2 ? select(masked_data, vlist[sp.iHI]) :
                            (1.0 .- select(masked_data, vlist[sp.iHII]))
            vars_dict[:xHI] = xHI .* selected_unit

        # Molecular-hydrogen fraction (H2 chemistry only): xH2 = (1 − xHI − xHII)/2, the
        # RAMSES-RT closure — H *molecules* per H nucleus (½ ⇒ fully molecular).
        elseif i == :xH2
            rtd = dataobject.info.descriptor.rt
            haskey(rtd, :iIons) || error("getvar :xH2 needs an RT run with H2 chemistry (descriptor :iIons).")
            sp = _rt_species(rtd, dataobject.info.variable_list)
            sp.isH2 || error("getvar :xH2: this run has no H2 chemistry (nIons=$(get(rtd,:nIons,0)) is odd ⇒ xHI is not stored).")
            selected_unit = getunit(dataobject, :xH2, vars, units)
            vlist = dataobject.info.variable_list
            xHI  = select(masked_data, vlist[sp.iHI])
            xHII = select(masked_data, vlist[sp.iHII])
            vars_dict[:xH2] = @. max((1.0 - xHI - xHII) / 2.0, 0.0) * selected_unit

        # Molecular-hydrogen number density [cm^-3]: n_H2 = n_H · xH2 (molecules per H nucleus).
        elseif i == :n_H2
            rtd = dataobject.info.descriptor.rt
            haskey(rtd, :iIons) || error("getvar :n_H2 needs an RT run with H2 chemistry (descriptor :iIons).")
            sp = _rt_species(rtd, dataobject.info.variable_list)
            sp.isH2 || error("getvar :n_H2: this run has no H2 chemistry (nIons=$(get(rtd,:nIons,0)) is odd).")
            selected_unit = getunit(dataobject, :n_H2, vars, units)
            vlist = dataobject.info.variable_list
            nH   = _rt_nH(dataobject, masked_data, rtd)
            xHI  = select(masked_data, vlist[sp.iHI])
            xHII = select(masked_data, vlist[sp.iHII])
            vars_dict[:n_H2] = @. nH * max((1.0 - xHI - xHII) / 2.0, 0.0) * selected_unit

        # Mean molecular weight μ.
        #  • RT run (descriptor :iIons present): ionization- and metallicity-dependent
        #    μ from the tracked fractions — varies ≈1/X (≈1.32, neutral) → ≈0.5
        #    (ionized pure-H) → ≈0.6 (ionized H+He).
        #  • Non-RT run: the ionization state is not tracked, so μ is the CONSTANT
        #    value Mera's temperature scaling assumes (μ = scale.K / scale.T_mu,
        #    = 1/X_frac for neutral primordial gas) — returned per cell for consistency
        #    with getvar(:T, :K).
        elseif i == :mu
            selected_unit = getunit(dataobject, :mu, vars, units)
            rtd = dataobject.info.descriptor.rt
            if haskey(rtd, :iIons)
                vars_dict[:mu] = _rt_mu(dataobject, masked_data, rtd) .* selected_unit
            else
                mu_const = dataobject.info.scale.K / dataobject.info.scale.T_mu
                vars_dict[:mu] = fill(mu_const, length(masked_data)) .* selected_unit
            end

        # Gas temperature [K] using the proper μ:
        #   T = (P/ρ)·(mH/kB)(unit_l/unit_t)²·μ = (T/μ)·μ
        #  • RT run: uses the LOCAL μ from the ionization state (correct in ionized gas).
        #  • Non-RT run: uses the constant assumed μ, so it equals getvar(:T, :K).
        # Returns Kelvin directly (via the μ-independent scale.T_mu × μ).
        elseif i == :T_rt
            rtd = dataobject.info.descriptor.rt
            T_over_mu = select(masked_data, :p) ./ select(masked_data, :rho) .* dataobject.info.scale.T_mu
            if haskey(rtd, :iIons)
                vars_dict[:T_rt] = T_over_mu .* _rt_mu(dataobject, masked_data, rtd)   # [K]
            else
                mu_const = dataobject.info.scale.K / dataobject.info.scale.T_mu
                vars_dict[:T_rt] = T_over_mu .* mu_const                                # [K]
            end

        # Case-B HII recombination rate per volume [cm^-3 s^-1] = α_B(T)·n_e·n_HII,
        # with α_B(T) = 2.59e-13·(T/10⁴ K)^-0.7 cm³/s (case B). Uses the RT-aware
        # temperature T_rt. Pairs with the RT photoionization rate to test the
        # ionization balance (getvar(rt, :ionization_balance, hydro_data=gas)).
        elseif i == :recomb_rate
            rtd = dataobject.info.descriptor.rt
            haskey(rtd, :iIons) || error("getvar :recomb_rate needs the RT ionization fractions (descriptor :iIons); load an RT run.")
            selected_unit = getunit(dataobject, :recomb_rate, vars, units)
            T    = getvar(filtered_dataobject, :T_rt,  mask=use_mask_in_recursion)
            ne   = getvar(filtered_dataobject, :n_e,   mask=use_mask_in_recursion)
            nHII = getvar(filtered_dataobject, :n_HII, mask=use_mask_in_recursion)
            alphaB = @. 2.59e-13 * (max(T, 1.0) / 1.0e4)^(-0.7)
            vars_dict[:recomb_rate] = @. alphaB * ne * nHII * selected_unit

        elseif i == :entropy_specific
            selected_unit = getunit(dataobject, :entropy_specific, vars, units)
            # Entropy S = k_B * ln(P / rho^gamma) / (m_u * (gamma - 1))
            # Full physical entropy calculation
            gamma = dataobject.info.gamma
            k_B = dataobject.info.constants.k_B  # Boltzmann constant
            m_u = dataobject.info.constants.m_u  # Atomic mass unit
            
            pressure = select(masked_data, :p)
            density = select(masked_data, :rho)
            
            # Calculate entropy per unit mass: S = (k_B / m_u) * ln(P / rho^gamma) / (gamma - 1)
            entropy_term = @. log(pressure / (density ^ gamma))
            vars_dict[:entropy_specific] = (k_B / m_u) * entropy_term / (gamma - 1) .* selected_unit

        elseif i == :entropy_index
            # Dimensionless entropy index: K = P/ρ^γ (adiabatic constant)
            # This is the exponential argument in the entropy formula
            gamma = dataobject.info.gamma
            pressure = select(masked_data, :p)
            density = select(masked_data, :rho)
            vars_dict[:entropy_index] = pressure ./ (density .^ gamma)

        elseif i == :entropy_density
            # Entropy per unit volume: s = ρ × (specific entropy)
            # Units: [erg/(cm³·K)] or [J/(m³·K)]
            selected_unit = getunit(dataobject, :entropy_density, vars, units)
            # Calculate specific entropy directly if not already calculated
            if haskey(vars_dict, :entropy_specific)
                specific_entropy = vars_dict[:entropy_specific]
            else
                # Calculate specific entropy with mask
                gamma = dataobject.info.gamma
                k_B = dataobject.info.constants.k_B
                m_u = dataobject.info.constants.m_u
                pressure = select(masked_data, :p)
                density = select(masked_data, :rho)
                entropy_term = @. log(pressure / (density ^ gamma))
                specific_entropy = (k_B / m_u) * entropy_term / (gamma - 1)
            end
            density = select(masked_data, :rho)
            vars_dict[:entropy_density] = density .* specific_entropy .* selected_unit

        elseif i == :entropy_per_particle
            # Entropy per particle: s_particle = s_specific × m_u
            selected_unit = getunit(dataobject, :entropy_per_particle, vars, units)
            if haskey(vars_dict, :entropy_specific)
                specific_entropy = vars_dict[:entropy_specific]
            else
                # Calculate specific entropy with mask
                gamma = dataobject.info.gamma
                k_B = dataobject.info.constants.k_B
                m_u = dataobject.info.constants.m_u
                pressure = select(masked_data, :p)
                density = select(masked_data, :rho)
                entropy_term = @. log(pressure / (density ^ gamma))
                specific_entropy = (k_B / m_u) * entropy_term / (gamma - 1)
            end
            m_u = dataobject.info.constants.m_u
            vars_dict[:entropy_per_particle] = specific_entropy .* m_u .* selected_unit

        elseif i == :entropy_total
            # Total entropy: S_total = (specific entropy) × mass
            selected_unit = getunit(dataobject, :entropy_total, vars, units)
            if haskey(vars_dict, :entropy_specific)
                specific_entropy = vars_dict[:entropy_specific]
            else
                # Calculate specific entropy with mask
                gamma = dataobject.info.gamma
                k_B = dataobject.info.constants.k_B
                m_u = dataobject.info.constants.m_u
                pressure = select(masked_data, :p)
                density = select(masked_data, :rho)
                entropy_term = @. log(pressure / (density ^ gamma))
                specific_entropy = (k_B / m_u) * entropy_term / (gamma - 1)
            end
            # We still need to call getvar for mass since it's a complex calculation
            # Use filtered dataobject to maintain consistency
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            vars_dict[:entropy_total] = specific_entropy .* mass .* selected_unit

        elseif i == :vx2
            selected_unit = getunit(dataobject, :vx2, vars, units)
            vars_dict[:vx2] =  select(masked_data, :vx).^2  .* selected_unit.^2
        elseif i == :vy2
            selected_unit = getunit(dataobject, :vy2, vars, units)
            vars_dict[:vy2] =  select(masked_data, :vy).^2  .* selected_unit.^2
        elseif i == :vz2
            selected_unit = getunit(dataobject, :vz2, vars, units)
            vars_dict[:vz2] =  select(masked_data, :vz).^2  .* selected_unit.^2


        elseif i == :v
            selected_unit = getunit(dataobject, :v, vars, units)
            vars_dict[:v] =  sqrt.(select(masked_data, :vx).^2 .+
                                   select(masked_data, :vy).^2 .+
                                   select(masked_data, :vz).^2 ) .* selected_unit
        elseif i == :v2
           selected_unit = getunit(dataobject, :v2, vars, units)
           vars_dict[:v2] =      (select(masked_data, :vx).^2 .+
                                  select(masked_data, :vy).^2 .+
                                  select(masked_data, :vz).^2 ) .* selected_unit .^2

        elseif i == :vϕ_cylinder

            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)

            # vϕ = omega x radius
            # vϕ = |(x*vy - y*vx) / (x^2 + y^2)| * sqrt(x^2 + y^2)
            # vϕ = |x*vy - y*vx| / sqrt(x^2 + y^2)
            selected_unit = getunit(dataobject, :vϕ_cylinder, vars, units)
            aval = @. x * vy - y * vx # without abs to get direction
            bval = @. (x^2 + y^2)^(-0.5)

            vϕ_cylinder = @. aval .* bval .* selected_unit
            vϕ_cylinder[isnan.(vϕ_cylinder)] .= 0. # overwrite NaN due to radius = 0
            vars_dict[:vϕ_cylinder] = vϕ_cylinder


        elseif i == :vϕ_cylinder2

            selected_unit = getunit(dataobject, :vϕ_cylinder2, vars, units)
            vars_dict[:vϕ_cylinder2] = (getvar(filtered_dataobject, :vϕ_cylinder, center=center, mask=use_mask_in_recursion) .* selected_unit).^2


        elseif i == :vz2

            vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)
            selected_unit = getunit(dataobject, :vz2, vars, units)
            vars_dict[:vz2] =  (vz .* selected_unit ).^2

        elseif i == :vr_cylinder

            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)

            selected_unit = getunit(dataobject, :vr_cylinder, vars, units)
            vr = @. (x * vx + y * vy)  * (x^2 + y^2)^(-0.5) * selected_unit
            vr[isnan.(vr)] .= 0 # overwrite NaN due to radius = 0
            vars_dict[:vr_cylinder] =  vr

        # Squared spherical components, the mean-square half of a dispersion. Same shape as the
        # *_cylinder2 pair below; the projection sigma machinery needs <v> and <v^2> per direction.
        elseif i == :vr_sphere2
            selected_unit = getunit(dataobject, :vr_sphere2, vars, units)
            vars_dict[:vr_sphere2] = (getvar(filtered_dataobject, :vr_sphere, center=center, mask=use_mask_in_recursion) .* selected_unit).^2

        elseif i == :vθ_sphere2
            selected_unit = getunit(dataobject, :vθ_sphere2, vars, units)
            vars_dict[:vθ_sphere2] = (getvar(filtered_dataobject, :vθ_sphere, center=center, mask=use_mask_in_recursion) .* selected_unit).^2

        elseif i == :vϕ_sphere2
            selected_unit = getunit(dataobject, :vϕ_sphere2, vars, units)
            vars_dict[:vϕ_sphere2] = (getvar(filtered_dataobject, :vϕ_sphere, center=center, mask=use_mask_in_recursion) .* selected_unit).^2

        elseif i == :vr_cylinder2

            selected_unit = getunit(dataobject, :vr_cylinder2, vars, units)
            vars_dict[:vr_cylinder2] = (getvar(filtered_dataobject, :vr_cylinder, center=center, mask=use_mask_in_recursion) .* selected_unit).^2

        elseif i == :vr_sphere

            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
            vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)

            # vr_sphere = (x*vx + y*vy + z*vz) / sqrt(x^2 + y^2 + z^2)
            selected_unit = getunit(dataobject, :vr_sphere, vars, units)
            r_sphere = @. sqrt(x^2 + y^2 + z^2)
            vr = @. (x * vx + y * vy + z * vz) / r_sphere * selected_unit
            vr[isnan.(vr)] .= 0 # overwrite NaN due to radius = 0
            vars_dict[:vr_sphere] = vr

        # polar angle (from z-axis)
        elseif i == :vθ_sphere

            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
            vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)

            # vtheta_sphere = (z*(x*vx + y*vy) - (x^2 + y^2)*vz) / (sqrt(x^2 + y^2 + z^2) * sqrt(x^2 + y^2))
            selected_unit = getunit(dataobject, :vθ_sphere, vars, units)
            r_sphere = @. sqrt(x^2 + y^2 + z^2)
            r_cylinder2 = @. x^2 + y^2
            numerator = @. z * (x * vx + y * vy) - r_cylinder2 * vz
            vtheta = @. numerator / (r_sphere * sqrt(r_cylinder2)) * selected_unit
            vtheta[isnan.(vtheta)] .= 0 # overwrite NaN due to radius = 0
            vars_dict[:vθ_sphere] = vtheta

        #  azimuthal angle (in xy-plane)
        elseif i == :vϕ_sphere

            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)

            # vphi_sphere = (x*vy - y*vx) / sqrt(x^2 + y^2)
            # This is the same as the cylindrical azimuthal component
            selected_unit = getunit(dataobject, :vϕ_sphere, vars, units)
            r_cylinder = @. sqrt(x^2 + y^2)
            vphi = @. (x * vy - y * vx) / r_cylinder * selected_unit
            vphi[isnan.(vphi)] .= 0 # overwrite NaN due to radius = 0
            vars_dict[:vϕ_sphere] = vphi

        elseif i == :x
            selected_unit = getunit(dataobject, :x, vars, units)
            if isamr
                vars_dict[:x] =  ((getvar(filtered_dataobject, apos, mask=use_mask_in_recursion) .- 0.5) .* boxlen ./ 2 .^getvar(filtered_dataobject, :level, mask=use_mask_in_recursion) .-  boxlen * center[1] )  .* selected_unit
            else # if uniform grid
                vars_dict[:x] =  ((getvar(filtered_dataobject, apos, mask=use_mask_in_recursion) .- 0.5) .* boxlen ./ 2^lmax .-  boxlen * center[1] )  .* selected_unit
            end
        elseif i == :y
            selected_unit = getunit(dataobject, :y, vars, units)
            if isamr
                vars_dict[:y] =  ((getvar(filtered_dataobject, bpos, mask=use_mask_in_recursion) .- 0.5) .* boxlen ./ 2 .^getvar(filtered_dataobject, :level, mask=use_mask_in_recursion) .- boxlen * center[2] )  .* selected_unit
            else # if uniform grid
                vars_dict[:y] =  ((getvar(filtered_dataobject, bpos, mask=use_mask_in_recursion) .- 0.5) .* boxlen ./ 2^lmax .- boxlen * center[2] )  .* selected_unit
            end
        elseif i == :z
            selected_unit = getunit(dataobject, :z, vars, units)
            if isamr
                vars_dict[:z] =  ((getvar(filtered_dataobject, cpos, mask=use_mask_in_recursion) .- 0.5) .* boxlen ./ 2 .^getvar(filtered_dataobject, :level, mask=use_mask_in_recursion) .- boxlen * center[3] )  .* selected_unit
            else # if uniform grid
                vars_dict[:z] =  ((getvar(filtered_dataobject, cpos, mask=use_mask_in_recursion) .- 0.5) .* boxlen ./ 2^lmax .- boxlen * center[3] )  .* selected_unit
            end

        elseif i == :hx # specific angular momentum
            # y * vz - z * vy
             selected_unit = getunit(dataobject, :hx, vars, units)
             ypos = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
             zpos = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
             vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
             vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)

             vars_dict[:hx] = (ypos .* vz .- zpos .* vy) .* selected_unit

        elseif i == :hy # specific angular momentum
            # z * vx - x * vz
            selected_unit = getunit(dataobject, :hy, vars, units)
            xpos = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            zpos = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)

            vars_dict[:hy] = (zpos .* vx .- xpos .* vz) .* selected_unit

        elseif i == :hz # specific angular momentum
            # x * vy - y * vx
            selected_unit = getunit(dataobject, :hz, vars, units)
            xpos = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            ypos = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)

            vars_dict[:hz] = (xpos .* vy .- ypos .* vx) .* selected_unit

        elseif i == :h # specific angular momentum
            selected_unit = getunit(dataobject, :h, vars, units)
            hx = getvar(filtered_dataobject, :hx, center=center, mask=use_mask_in_recursion)
            hy = getvar(filtered_dataobject, :hy, center=center, mask=use_mask_in_recursion)
            hz = getvar(filtered_dataobject, :hz, center=center, mask=use_mask_in_recursion)

            vars_dict[:h] = sqrt.(hx .^2 .+ hy .^2 .+ hz .^2) .* selected_unit

        # Angular momentum calculations (L = mass × specific angular momentum)
        elseif i == :lx # angular momentum x-component
            # L_x = mass * h_x
            selected_unit = getunit(dataobject, :lx, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            hx = getvar(filtered_dataobject, :hx, center=center, mask=use_mask_in_recursion)
            vars_dict[:lx] = mass .* hx .* selected_unit

        elseif i == :ly # angular momentum y-component
            # L_y = mass * h_y
            selected_unit = getunit(dataobject, :ly, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            hy = getvar(filtered_dataobject, :hy, center=center, mask=use_mask_in_recursion)
            vars_dict[:ly] = mass .* hy .* selected_unit

        elseif i == :lz # angular momentum z-component
            # L_z = mass * h_z
            selected_unit = getunit(dataobject, :lz, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            hz = getvar(filtered_dataobject, :hz, center=center, mask=use_mask_in_recursion)
            vars_dict[:lz] = mass .* hz .* selected_unit

        elseif i == :l # angular momentum magnitude
            # |L| = mass * |h|
            selected_unit = getunit(dataobject, :l, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            h_magnitude = getvar(filtered_dataobject, :h, center=center, mask=use_mask_in_recursion)
            vars_dict[:l] = mass .* h_magnitude .* selected_unit

        # Cylindrical angular momentum components
        elseif i == :lr_cylinder # radial angular momentum (cylindrical)
            # L_r = mass * (r × v)_r = mass * (y*vz - z*vy) for cylindrical coordinates
            # This is equivalent to L_x in most coordinate systems
            selected_unit = getunit(dataobject, :lr_cylinder, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            lx = getvar(filtered_dataobject, :lx, center=center, mask=use_mask_in_recursion)
            vars_dict[:lr_cylinder] = lx .* selected_unit

        elseif i == :lϕ_cylinder # azimuthal angular momentum (cylindrical)
            # L_φ = mass * r * v_φ = mass * sqrt(x^2 + y^2) * v_φ
            selected_unit = getunit(dataobject, :lϕ_cylinder, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
            
            r_cylinder = @. sqrt(x^2 + y^2)
            vphi = @. (x * vy - y * vx) / r_cylinder
            vphi[isnan.(vphi)] .= 0. # handle r = 0
            
            l_phi = @. mass * r_cylinder * vphi * selected_unit
            l_phi[isnan.(l_phi)] .= 0. # handle r = 0
            vars_dict[:lϕ_cylinder] = l_phi

        # Spherical angular momentum components  
        elseif i == :lr_sphere # radial angular momentum (spherical)
            # For spherical coordinates, radial component is typically zero for orbital motion
            # L_r = m * r * v_r = 0 for purely orbital motion
            selected_unit = getunit(dataobject, :lr_sphere, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
            vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)
            
            r_sphere = @. sqrt(x^2 + y^2 + z^2)
            vr = @. (x * vx + y * vy + z * vz) / r_sphere
            vr[isnan.(vr)] .= 0. # handle r = 0
            
            vars_dict[:lr_sphere] = mass .* r_sphere .* vr .* selected_unit

        elseif i == :lθ_sphere # polar angular momentum (spherical)
            # L_θ = m * r * v_θ
            selected_unit = getunit(dataobject, :lθ_sphere, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
            vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)
            
            r_sphere = @. sqrt(x^2 + y^2 + z^2)
            r_cylinder2 = @. x^2 + y^2
            numerator = @. z * (x * vx + y * vy) - r_cylinder2 * vz
            vtheta = @. numerator / (r_sphere * sqrt(r_cylinder2))
            vtheta[isnan.(vtheta)] .= 0. # handle singularities
            
            vars_dict[:lθ_sphere] = mass .* r_sphere .* vtheta .* selected_unit

        elseif i == :lϕ_sphere # azimuthal angular momentum (spherical)
            # L_φ = m * r * sin(θ) * v_φ = m * sqrt(x^2 + y^2) * v_φ
            # This is the same as cylindrical azimuthal component
            selected_unit = getunit(dataobject, :lϕ_sphere, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
            
            r_cylinder = @. sqrt(x^2 + y^2)
            vphi = @. (x * vy - y * vx) / r_cylinder
            vphi[isnan.(vphi)] .= 0. # handle r = 0
            
            vars_dict[:lϕ_sphere] = mass .* r_cylinder .* vphi .* selected_unit


        elseif i == :mach #thermal; no unit needed
            vars_dict[:mach] = getvar(filtered_dataobject, :v, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)

        elseif i == :machx #thermal; no unit needed
            vars_dict[:machx] = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)

        elseif i == :machy #thermal; no unit needed
            vars_dict[:machy] = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)

        elseif i == :machz #thermal; no unit needed
            vars_dict[:machz] = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)

        # Additional Mach numbers for astrophysical applications
        elseif i == :mach_r_cylinder # radial Mach number (cylindrical)
            vars_dict[:mach_r_cylinder] = getvar(filtered_dataobject, :vr_cylinder, center=center, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)

        elseif i == :mach_phi_cylinder # azimuthal Mach number (cylindrical)
            vars_dict[:mach_phi_cylinder] = getvar(filtered_dataobject, :vϕ_cylinder, center=center, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)

        elseif i == :mach_r_sphere # radial Mach number (spherical)
            vars_dict[:mach_r_sphere] = getvar(filtered_dataobject, :vr_sphere, center=center, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)

        elseif i == :mach_theta_sphere # polar Mach number (spherical)
            vars_dict[:mach_theta_sphere] = getvar(filtered_dataobject, :vθ_sphere, center=center, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)

        elseif i == :mach_phi_sphere # azimuthal Mach number (spherical)
            vars_dict[:mach_phi_sphere] = getvar(filtered_dataobject, :vϕ_sphere, center=center, mask=use_mask_in_recursion) ./ getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)

        # Cell-centred magnetic field from the constrained-transport faces: B = ½(B_left + B_right).
        # RAMSES-MHD stores the 6 face values (:b*_left/:b*_right); on a non-MHD run these columns
        # are absent and :bx/:by/:bz error with a clear message.
        elseif i == :bx || i == :by || i == :bz
            faces = i === :bx ? (:bx_left, :bx_right) :
                    i === :by ? (:by_left, :by_right) : (:bz_left, :bz_right)
            selected_unit = getunit(dataobject, i, vars, units)
            if faces[1] in column_names && faces[2] in column_names
                vars_dict[i] = 0.5 .* (select(masked_data, faces[1]) .+ select(masked_data, faces[2])) .* selected_unit
            elseif i in column_names                       # already cell-centred (manual)
                vars_dict[i] = select(masked_data, i) .* selected_unit
            else
                error("getvar :$i needs the magnetic field — load an MHD run (face fields " *
                      ":$(faces[1])/:$(faces[2])); the default gethydro(info) (:all) reads them.")
            end

        # Magnetic Mach numbers (Alfvén / fast / slow) — use the cell-centred B above.
        elseif i == :mach_alfven || i == :mach_fast || i == :mach_slow
            has_faces = (:bx_left in column_names && :by_left in column_names && :bz_left in column_names)
            has_cc    = (:bx in column_names && :by in column_names && :bz in column_names)
            if !(has_faces || has_cc)
                error("Magnetic field (:bx/:by/:bz, or the MHD face fields :b*_left/:b*_right) " *
                      "not available for the :$i calculation; load an MHD run.")
            end
            bx = getvar(filtered_dataobject, :bx, mask=use_mask_in_recursion)
            by = getvar(filtered_dataobject, :by, mask=use_mask_in_recursion)
            bz = getvar(filtered_dataobject, :bz, mask=use_mask_in_recursion)
            B_total = sqrt.(bx.^2 .+ by.^2 .+ bz.^2)               # |B|, code units
            rho = select(masked_data, :rho)
            # B code→physical (Gaussian CGS): B_phys = B_code·√(4π ρ₀ v₀²); v_A = B_phys/√(4π ρ_phys)
            unit_rho = dataobject.info.unit_d   # g/cm³
            unit_v   = dataobject.info.unit_v   # cm/s
            B_physical = B_total .* sqrt(4π * unit_rho * unit_v^2)
            v_alfven   = (B_physical ./ sqrt.(4π .* rho .* unit_rho)) ./ unit_v   # → code units
            v = getvar(filtered_dataobject, :v, mask=use_mask_in_recursion)
            if i === :mach_alfven
                vars_dict[i] = v ./ v_alfven
            else
                cs = getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)
                if i === :mach_fast
                    vars_dict[i] = v ./ sqrt.(cs.^2 .+ v_alfven.^2)              # v_f = √(cs²+v_A²)
                else  # :mach_slow — isotropic approximation v_s = cs·v_A/√(cs²+v_A²)
                    vars_dict[i] = v ./ ((cs .* v_alfven) ./ sqrt.(cs.^2 .+ v_alfven.^2))
                end
            end

        # Derived magnetic quantities from the cell-centred field. RAMSES-MHD code units put the
        # magnetic pressure at B²/2 (the Gaussian 4π is absorbed: B_phys[G] = B_code·scale.Gauss =
        # B_code·√(4π ρ₀v₀²), so B²/2 in code → ×scale.Ba = B²/8π in erg/cm³). Hence, in code units,
        # P_mag = B²/2, u_mag = P_mag, v_A = |B|/√ρ, E_mag = P_mag·V. Each reuses an existing unit:
        # :bmag → :Gauss/:muG/:Tesla, :pmag → :Ba, :v_alfven → :km_s, :e_magnetic → :erg; :beta is
        # dimensionless. (|B| is the cell-centred field from the constrained-transport faces.)
        # Magnetic field in cylindrical and spherical components. B is a vector like v and a, so
        # the decomposition is the same algebra as the velocity one above, applied to (bx,by,bz).
        # These are measured about `center`, so they are registered in _CENTER_RELATIVE_VARS.
        # The r=0 cell has no defined direction; the velocity path zeroes those NaNs and so do we.
        elseif i in (:br_cylinder, :bϕ_cylinder, :b_magnitude_cylinder,
                     :br_sphere, :bθ_sphere, :bϕ_sphere)
            has_faces = (:bx_left in column_names && :by_left in column_names && :bz_left in column_names)
            has_cc    = (:bx in column_names && :by in column_names && :bz in column_names)
            if !(has_faces || has_cc)
                error("getvar :$i needs the magnetic field (:bx/:by/:bz, or the MHD face fields " *
                      ":b*_left/:b*_right); load an MHD run.")
            end
            selected_unit = getunit(dataobject, i, vars, units)
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
            bx = getvar(filtered_dataobject, :bx, mask=use_mask_in_recursion)
            by = getvar(filtered_dataobject, :by, mask=use_mask_in_recursion)
            bz = getvar(filtered_dataobject, :bz, mask=use_mask_in_recursion)
            r_cyl = @. sqrt(x^2 + y^2)
            r_sph = @. sqrt(x^2 + y^2 + z^2)
            out = if i === :br_cylinder
                @. (x * bx + y * by) / r_cyl
            elseif i === :bϕ_cylinder
                @. (x * by - y * bx) / r_cyl
            elseif i === :b_magnitude_cylinder                 # in-plane magnitude, sqrt(br^2 + bphi^2)
                @. sqrt(((x * bx + y * by) / r_cyl)^2 + ((x * by - y * bx) / r_cyl)^2)
            elseif i === :br_sphere
                @. (x * bx + y * by + z * bz) / r_sph
            elseif i === :bθ_sphere                            # polar component, same form as vθ_sphere
                @. (z * (x * bx + y * by) - (x^2 + y^2) * bz) / (r_sph * r_cyl)
            else                                               # :bϕ_sphere, identical to the cylindrical one
                @. (x * by - y * bx) / r_cyl
            end
            out = out .* selected_unit
            out[isnan.(out)] .= 0.0                            # r = 0: no defined direction
            vars_dict[i] = out

        elseif i == :bmag || i == :pmag || i == :beta || i == :v_alfven || i == :e_magnetic
            has_faces = (:bx_left in column_names && :by_left in column_names && :bz_left in column_names)
            has_cc    = (:bx in column_names && :by in column_names && :bz in column_names)
            if !(has_faces || has_cc)
                error("getvar :$i needs the magnetic field (:bx/:by/:bz, or the MHD face fields " *
                      ":b*_left/:b*_right); load an MHD run.")
            end
            selected_unit = getunit(dataobject, i, vars, units)
            bx = getvar(filtered_dataobject, :bx, mask=use_mask_in_recursion)
            by = getvar(filtered_dataobject, :by, mask=use_mask_in_recursion)
            bz = getvar(filtered_dataobject, :bz, mask=use_mask_in_recursion)
            bmag = sqrt.(bx.^2 .+ by.^2 .+ bz.^2)                          # |B|, code units
            if i === :bmag
                vars_dict[:bmag] = bmag .* selected_unit
            elseif i === :pmag                                            # magnetic pressure = B²/2 (code)
                vars_dict[:pmag] = 0.5 .* bmag.^2 .* selected_unit
            elseif i === :beta                                            # plasma β = P_thermal / P_mag
                p = select(masked_data, :p)
                vars_dict[:beta] = (p ./ (0.5 .* bmag.^2)) .* selected_unit
            elseif i === :v_alfven                                        # v_A = |B|/√ρ (code velocity)
                rho = select(masked_data, :rho)
                vars_dict[:v_alfven] = (bmag ./ sqrt.(rho)) .* selected_unit
            else                                                          # :e_magnetic = (B²/2)·V per cell
                vol = getvar(filtered_dataobject, :volume, mask=use_mask_in_recursion)
                vars_dict[:e_magnetic] = 0.5 .* bmag.^2 .* vol .* selected_unit
            end

        elseif i == :ekin
            selected_unit = getunit(dataobject, :ekin, vars, units)
            # Use filtered_dataobject for consistent array sizes with mask
            mass_vals = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            v_vals = getvar(filtered_dataobject, :v, mask=use_mask_in_recursion)
            vars_dict[:ekin] = 0.5 .* mass_vals .* v_vals.^2 .* selected_unit

        elseif i == :etherm
            selected_unit = getunit(dataobject, :etherm, vars, units)
            # Thermal energy per cell = pressure × volume (since pressure = thermal energy density)
            pressure = select(masked_data, :p)
            volume = getvar(filtered_dataobject, :volume, mask=use_mask_in_recursion)
            vars_dict[:etherm] = pressure .* volume .* selected_unit

        elseif i == :r_cylinder
            # build from the fast type-stable getvar(:x/:y/:z) (code units) + @.sqrt — ~10× faster than
            # the dynamic `p[apos]` NamedTuple closure, and reuses the same path as the velocity components.
            selected_unit = getunit(dataobject, :r_cylinder, vars, units)
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vars_dict[:r_cylinder] = @. sqrt(x^2 + y^2) * selected_unit
        elseif i == :r_sphere
            selected_unit = getunit(dataobject, :r_sphere, vars, units)
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
            vars_dict[:r_sphere] = @. sqrt(x^2 + y^2 + z^2) * selected_unit

        # Periodic (minimum-image) radii. :r_sphere / :r_cylinder measure the DIRECT separation
        # from `center`; RAMSES boxes are periodic, so for a centre within half a box of a face
        # the true nearest separation wraps around and the direct one is the long way round.
        # These variants wrap each component into [-boxlen/2, +boxlen/2] first. Use them when the
        # centre sits near a boundary — e.g. an explosion at the origin, which is where several of
        # RAMSES's own test problems put it.
        elseif i == :r_sphere_periodic
            selected_unit = getunit(dataobject, :r_sphere_periodic, vars, units)
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
            vars_dict[:r_sphere_periodic] = @. sqrt(_minimum_image(x, boxlen)^2 +
                                                    _minimum_image(y, boxlen)^2 +
                                                    _minimum_image(z, boxlen)^2) * selected_unit

        elseif i == :r_cylinder_periodic
            selected_unit = getunit(dataobject, :r_cylinder_periodic, vars, units)
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vars_dict[:r_cylinder_periodic] = @. sqrt(_minimum_image(x, boxlen)^2 +
                                                      _minimum_image(y, boxlen)^2) * selected_unit

        # Azimuthal angle ϕ = atan(y, x) about the chosen center (registered in FIELD_DEPS[:hydro];
        # mirrors the particle/gravity implementations so getvar(hydro, :ϕ) no longer errors).
        elseif i == :ϕ
            selected_unit = getunit(dataobject, :ϕ, vars, units)
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vars_dict[:ϕ] = @. atan(y, x) * selected_unit

        # Radiation that a code stores as energy density per group, in the gas object (Quokka:
        # :Erad_0, :Fradx_0, …). The names are those of the RAMSES-RT fields of an RtDataType,
        # so one call reads the radiation of either code; see _rad_from_energy_columns.
        elseif i == :rad_energy_density || i == :rad_temperature ||
               occursin(r"^(photon_energy_density|reducedflux)\d+$", string(i))
            vars_dict[i] = _rad_from_energy_columns(dataobject, masked_data, i)

        end

    end

    # Mask is already applied early in the process, so no need to apply it again
    # if length(mask) > 1
    #     for i in keys(vars_dict)
    #         vars_dict[i]=vars_dict[i][mask]
    #     end
    # end

    # A name nothing matched used to surface as a bare `KeyError` from this line, naming the
    # symbol and nothing else. Say what is valid instead.
    for v in vars
        haskey(vars_dict, v) || _unknown_var_error(dataobject, v)
    end
    if length(vars)==1
            return vars_dict[vars[1]]
    else
            return vars_dict
    end

end


# Radiation fields of a gas object that carries its radiation as an energy density per group,
# :Erad_0, :Erad_1, … with the energy fluxes :Fradx_0, :Frady_0, :Fradz_0, …, in code units (as
# Quokka writes them). The group numbers in the field names start at 1, as for RAMSES-RT:
# :photon_energy_density1 is :Erad_0. Results are in fixed cgs units, like the RAMSES-RT fields:
#   :rad_energy_density, :photon_energy_density<g>   u in erg cm⁻³
#   :reducedflux<g>                                  |F| / (c u), dimensionless, 0 to 1
#   :rad_temperature                                 (u / a)^¼ in K, with a = 4σ/c
function _rad_from_energy_columns(dataobject, data, i::Symbol)
    cols = propertynames(data.columns)
    groups = sort!([parse(Int, m.captures[1]) for m in match.(r"^Erad_(\d+)$", string.(cols))
                    if m !== nothing])
    isempty(groups) && _unknown_var_error(dataobject, i)
    info = dataobject.info
    u_cgs = info.unit_d * info.unit_v^2                     # code energy density → erg cm⁻³
    E(g) = Float64.(select(data, Symbol("Erad_", g)))
    if i == :rad_energy_density || i == :rad_temperature
        u = sum(E(g) for g in groups) .* u_cgs
        i == :rad_energy_density && return u
        a_rad = 4 * info.constants.sigma_SB / info.constants.c
        return (max.(u, 0.0) ./ a_rad) .^ 0.25
    end
    m = match(r"^(photon_energy_density|reducedflux)(\d+)$", string(i))
    g = parse(Int, m.captures[2]) - 1
    g in groups || error("getvar :$i: this object has radiation groups 1 to $(length(groups)) " *
                         "(:Erad_$(first(groups)) to :Erad_$(last(groups))).")
    m.captures[1] == "photon_energy_density" && return E(g) .* u_cgs
    # the flux is an energy flux, so its bound is c u with c the speed of light, in code units
    fluxes = [Symbol("Frad", ax, "_", g) for ax in ("x", "y", "z")]
    all(in(cols), fluxes) || error("getvar :$i needs the flux columns $(join(fluxes, ", ")).")
    F = sqrt.(sum(Float64.(select(data, f)) .^ 2 for f in fluxes))
    e = E(g); c_code = info.constants.c / info.unit_v
    return @. ifelse(e > 0, F / (c_code * e), 0.0)
end
