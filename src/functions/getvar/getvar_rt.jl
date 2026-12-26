# Validate a per-group photon index against the number of photon groups (nvarrt÷4),
# so getvar(rt, :Fmag9) on a 2-group run gives a clear domain error instead of a
# low-level IndexedTables KeyError on a non-existent Np9/Fx9 column.
function check_rt_group(dataobject, g::Int, var)
    ng = dataobject.info.nvarrt ÷ 4
    (1 <= g <= ng) || error("getvar :$var: photon group $g out of range; simulation has $ng photon group(s).")
    return nothing
end

# The physical photon number density [photons cm^-3] per unit of the stored Np, a number
# or one value per cell. RAMSES-RT writes the photon density "in flux units", c̃·N in
# code units (rt_output_hydro.f90), so N = Np · unit_pf / c̃, with unit_pf = unit_np·unit_v
# and c̃ the reduced light speed of the cell's level (it can differ per level). A rate
# c̃·N·σ needs no c̃: it is Np · unit_pf · σ.
function _rt_np_cgs(dataobject, masked_data, var)
    rtd = _rt_descriptor(dataobject.info)
    haskey(rtd, :unit_pf) || error("getvar :$var needs descriptor :unit_pf (RT info_rt).")
    c = dataobject.info.constants.c
    fr = get(rtd, :rt_c_frac_levels, [get(rtd, :rt_c_frac, 1.0)])
    all(==(fr[1]), fr) && return rtd[:unit_pf] / (fr[1] * c)
    lmin = dataobject.info.levelmin
    lv = :level in propertynames(masked_data.columns) ? select(masked_data, :level) :
         fill(dataobject.lmax, length(masked_data))
    return [rtd[:unit_pf] / (fr[clamp(l - lmin + 1, 1, length(fr))] * c) for l in lv]
end

# Fetch a hydro variable aligned to the RT cells (same load); index by the RT mask if one
# is applied. Errors if the hydro object does not cover the same cell set.
function _aligned_hydro(hydro_data, var, mask)
    h = getvar(hydro_data, var)
    if length(mask) > 1
        length(h) == length(mask) || error(
            "getvar (RT+hydro): hydro_data has $(length(h)) cells but the RT mask has $(length(mask)); load hydro_data over the identical cell set (same lmax/ranges).")
        return h[mask]
    end
    return h
end

function get_data(dataobject::RtDataType,
                vars::Array{Symbol,1},
                units::Array{Symbol,1},
                direction::Symbol,
                center::CenterType,
                mask::MaskType,
                ref_time::Real;
                hydro_data::Union{HydroDataType, Nothing}=nothing)

    boxlen = dataobject.boxlen
    lmax = dataobject.lmax
    isamr = checkuniformgrid(dataobject, lmax)
    vars_dict = Dict()

    # Check if hydro data is available for combined calculations
    has_hydro = !isnothing(hydro_data)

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
                    vars_dict[i] =  select(masked_data, apos) .- 2 .^select(masked_data, :level) .* center[1]
                else # if uniform grid
                    vars_dict[i] =  select(masked_data, apos) .- 2^lmax .* center[1]
                end
            elseif i == :cy
                if isamr
                    vars_dict[i] =  select(masked_data, bpos) .- 2 .^select(masked_data, :level) .* center[2]
                else # if uniform grid
                    vars_dict[i] =  select(masked_data, bpos) .- 2^lmax .* center[2]
                end
            elseif i == :cz
                if isamr
                    vars_dict[i] =  select(masked_data, cpos) .- 2 .^select(masked_data, :level) .* center[3]
                else # if uniform grid
                    vars_dict[i] =  select(masked_data, cpos) .- 2^lmax .* center[3]
                end
            else
                #if selected_unit != 1.
                    #println(i)
                    vars_dict[i] = select(masked_data, i) .* selected_unit
                #else
                    #vars_dict[i] = select(masked_data, i)
                #end
            end

        # quantities that are derived from the variables in the data table
        # :level is a STORED column on AMR output only. On a uniform grid every cell sits at
        # levelmin, so RAMSES writes no level information and the column is absent — getvar then
        # failed with "no rule computes it", which breaks code written against AMR data when it is
        # handed uniform output. Supply the constant instead. Guarded on !isamr so that a genuinely
        # missing level on AMR data still raises rather than being silently invented.
        elseif i == :level && !isamr
            vars_dict[:level] = fill(lmax, length(masked_data))
        elseif i == :cellsize
            selected_unit = getunit(dataobject, :cellsize, vars, units)
            if isamr
                vars_dict[:cellsize] =  _cellsize_col(dataobject.boxlen, select(masked_data, :level), selected_unit)
            else # if uniform grid
                vars_dict[:cellsize] =  fill(dataobject.boxlen / 2^lmax * selected_unit, length(masked_data))
            end
        elseif i == :volume
            selected_unit = getunit(dataobject, :volume, vars, units)
            vars_dict[:volume] =  convert(Array{Float64,1}, getvar(filtered_dataobject, :cellsize, mask=use_mask_in_recursion) .^3 .* selected_unit)
            # exact region splitting: weight occupied volume by the per-cell inside-fraction
            in(:fraction, column_names) && (vars_dict[:volume] .*= select(masked_data, :fraction))


        elseif i == :x
            selected_unit = getunit(dataobject, :x, vars, units)
            if isamr
                vars_dict[:x] =  ((select(masked_data, apos) .- 0.5) .* boxlen ./ 2 .^select(masked_data, :level) .-  boxlen * center[1] )  .* selected_unit
            else # if uniform grid
                vars_dict[:x] =  ((select(masked_data, apos) .- 0.5) .* boxlen ./ 2^lmax .-  boxlen * center[1] )  .* selected_unit
            end
        elseif i == :y
            selected_unit = getunit(dataobject, :y, vars, units)
            if isamr
                vars_dict[:y] =  ((select(masked_data, bpos) .- 0.5) .* boxlen ./ 2 .^select(masked_data, :level) .- boxlen * center[2] )  .* selected_unit
            else # if uniform grid
                vars_dict[:y] =  ((select(masked_data, bpos) .- 0.5) .* boxlen ./ 2^lmax .- boxlen * center[2] )  .* selected_unit
            end
        elseif i == :z
            selected_unit = getunit(dataobject, :z, vars, units)
            if isamr
                vars_dict[:z] =  ((select(masked_data, cpos) .- 0.5) .* boxlen ./ 2 .^select(masked_data, :level) .- boxlen * center[3] )  .* selected_unit
            else # if uniform grid
                vars_dict[:z] =  ((getvar(filtered_dataobject, cpos, mask=use_mask_in_recursion) .- 0.5) .* boxlen ./ 2^lmax .- boxlen * center[3] )  .* selected_unit
            end

        # RT photon flux magnitude per group: |F|_g = sqrt(Fx_g^2 + Fy_g^2 + Fz_g^2)
        elseif (m = match(r"^Fmag(\d+)$", string(i))) !== nothing
            g = m.captures[1]
            check_rt_group(dataobject, parse(Int, g), i)
            selected_unit = getunit(dataobject, i, vars, units)
            fx = select(masked_data, Symbol("Fx" * g))
            fy = select(masked_data, Symbol("Fy" * g))
            fz = select(masked_data, Symbol("Fz" * g))
            vars_dict[i] = @. sqrt(fx^2 + fy^2 + fz^2) * selected_unit

        # Total photon number density summed over all photon groups
        elseif i == :Np_total
            selected_unit = getunit(dataobject, :Np_total, vars, units)
            ngroups = dataobject.info.nvarrt ÷ 4
            total = select(masked_data, :Np1) .* 0.0
            for g in 1:ngroups
                total = total .+ select(masked_data, Symbol("Np" * string(g)))
            end
            vars_dict[:Np_total] = total .* selected_unit

        # Reduced photon flux per group: f_g = |F_g| / (c̃·N_g). RAMSES-RT stores the photon
        # density in flux units (c̃·N), so the dimensionless reduced flux is simply
        # |F_g|/Np_g, bounded to [0,1] (1 = free-streaming beam, 0 = isotropic field).
        # Cells with Np_g == 0 return 0.
        elseif (m = match(r"^reducedflux(\d+)$", string(i))) !== nothing
            g = m.captures[1]
            check_rt_group(dataobject, parse(Int, g), i)
            np = select(masked_data, Symbol("Np" * g))
            fx = select(masked_data, Symbol("Fx" * g))
            fy = select(masked_data, Symbol("Fy" * g))
            fz = select(masked_data, Symbol("Fz" * g))
            vars_dict[i] = @. ifelse(np > 0, sqrt(fx^2 + fy^2 + fz^2) / np, 0.0)   # dimensionless [0,1]

        # Physical photon number density per group [photons cm^-3] = Np_g · unit_pf / c̃
        # (the stored Np is c̃·N; see _rt_np_cgs).
        elseif (m = match(r"^Np(\d+)_cgs$", string(i))) !== nothing
            g = m.captures[1]
            check_rt_group(dataobject, parse(Int, g), i)
            vars_dict[i] = select(masked_data, Symbol("Np" * g)) .* _rt_np_cgs(dataobject, masked_data, i)   # [photons cm^-3], fixed cgs

        # Physical photon flux magnitude per group [photons cm^-2 s^-1] = |F_g| · unit_pf
        # (unit_pf from the RT descriptor, info_rt).
        elseif (m = match(r"^Fmag(\d+)_cgs$", string(i))) !== nothing
            g = m.captures[1]
            check_rt_group(dataobject, parse(Int, g), i)
            rtd = _rt_descriptor(dataobject.info)
            haskey(rtd, :unit_pf) || error("getvar :$i needs descriptor :unit_pf (RT info_rt).")
            fx = select(masked_data, Symbol("Fx" * g))
            fy = select(masked_data, Symbol("Fy" * g))
            fz = select(masked_data, Symbol("Fz" * g))
            vars_dict[i] = @. sqrt(fx^2 + fy^2 + fz^2) * rtd[:unit_pf]   # [photons cm^-2 s^-1], fixed cgs

        # Radiation (photon) energy density per group [erg cm^-3]
        #   u_g = N_g · (egy_g · eV) ,
        # with egy_g the mean photon energy of group g [eV] from the RT
        # descriptor (:group_egy) and N_g the physical photon density (:Np<g>_cgs).
        elseif (m = match(r"^photon_energy_density(\d+)$", string(i))) !== nothing
            g = parse(Int, m.captures[1])
            rtd = _rt_descriptor(dataobject.info)
            haskey(rtd, :group_egy) ||
                error("getvar :$i needs descriptor :group_egy (RT info_rt).")
            g <= length(rtd[:group_egy]) ||
                error("getvar :$i: simulation has only $(length(rtd[:group_egy])) photon group(s).")
            egy_erg = rtd[:group_egy][g] * dataobject.info.constants.eV   # [erg] per photon
            vars_dict[i] = select(masked_data, Symbol("Np$g")) .* _rt_np_cgs(dataobject, masked_data, i) .* egy_erg   # [erg cm^-3], fixed cgs

        # Total radiation energy density summed over all photon groups [erg cm^-3]
        elseif i == :rad_energy_density
            rtd = _rt_descriptor(dataobject.info)
            haskey(rtd, :group_egy) ||
                error("getvar :rad_energy_density needs descriptor :group_egy (RT info_rt).")
            eV = dataobject.info.constants.eV
            total = select(masked_data, :Np1) .* 0.0
            for g in 1:length(rtd[:group_egy])
                total = total .+ select(masked_data, Symbol("Np$g")) .* (rtd[:group_egy][g] * eV)
            end
            vars_dict[:rad_energy_density] = total .* _rt_np_cgs(dataobject, masked_data, i)   # [erg cm^-3], fixed cgs

        # Radiation temperature [K]: the temperature of black-body radiation with the same energy
        # density, (u / a)^¼ with a = 4σ/c. The same field exists for gas that stores radiation
        # as an energy density (Quokka), so it compares across codes.
        elseif i == :rad_temperature
            u = getvar(filtered_dataobject, :rad_energy_density, mask=use_mask_in_recursion)
            c = dataobject.info.constants
            vars_dict[:rad_temperature] = (max.(u, 0.0) ./ (4 * c.sigma_SB / c.c)) .^ 0.25

        # ── Radiation–matter rates ───────────────────────────────────────────────
        # Photoionization rate of HI for group g [s^-1] = c̃ · N_g · σ_csn,g(HI) = Np_g · unit_pf · σ
        # (the stored Np is c̃·N, see _rt_np_cgs; σ_csn from rtPhotonGroups[g][:csn_cm2][1] = HI).
        elseif (m = match(r"^Gamma_HI(\d+)$", string(i))) !== nothing
            g = parse(Int, m.captures[1]); check_rt_group(dataobject, g, i)
            rtd = _rt_descriptor(dataobject.info)
            haskey(rtd, :unit_pf) || error("getvar :$i needs descriptor :unit_pf (RT info_rt).")
            csn = dataobject.info.descriptor.rtPhotonGroups[g][:csn_cm2][1]
            vars_dict[i] = select(masked_data, Symbol("Np$g")) .* (rtd[:unit_pf] * csn)

        # Total HI photoionization rate summed over groups [s^-1]
        elseif i == :Gamma_HI
            rtd = _rt_descriptor(dataobject.info)
            haskey(rtd, :unit_pf) || error("getvar :Gamma_HI needs descriptor :unit_pf (RT info_rt).")
            pg = dataobject.info.descriptor.rtPhotonGroups
            total = select(masked_data, :Np1) .* 0.0
            for g in 1:(dataobject.info.nvarrt ÷ 4)
                total = total .+ select(masked_data, Symbol("Np$g")) .* (rtd[:unit_pf] * pg[g][:csn_cm2][1])
            end
            vars_dict[:Gamma_HI] = total

        # Photoheating rate of HI for group g [erg s^-1] per HI atom
        #   = c̃ · N_g · σ_cse,g(HI) · (egy_g − 13.6 eV) = Np_g · unit_pf · σ_cse · (egy_g − 13.6 eV)
        elseif (m = match(r"^photoheating_HI(\d+)$", string(i))) !== nothing
            g = parse(Int, m.captures[1]); check_rt_group(dataobject, g, i)
            rtd = _rt_descriptor(dataobject.info)
            (haskey(rtd, :unit_pf) && haskey(rtd, :group_egy)) ||
                error("getvar :$i needs descriptor :unit_pf and :group_egy (RT info_rt).")
            cse = dataobject.info.descriptor.rtPhotonGroups[g][:cse_cm2][1]
            exc = max(rtd[:group_egy][g] - 13.6, 0.0) * dataobject.info.constants.eV   # excess [erg]
            vars_dict[i] = select(masked_data, Symbol("Np$g")) .* (rtd[:unit_pf] * cse * exc)

        # Total HI photoheating rate per HI atom [erg s^-1]
        elseif i == :photoheating_HI
            rtd = _rt_descriptor(dataobject.info)
            (haskey(rtd, :unit_pf) && haskey(rtd, :group_egy)) ||
                error("getvar :photoheating_HI needs descriptor :unit_pf and :group_egy (RT info_rt).")
            pg = dataobject.info.descriptor.rtPhotonGroups
            eV = dataobject.info.constants.eV
            total = select(masked_data, :Np1) .* 0.0
            for g in 1:(dataobject.info.nvarrt ÷ 4)
                exc = max(rtd[:group_egy][g] - 13.6, 0.0) * eV
                total = total .+ select(masked_data, Symbol("Np$g")) .* (rtd[:unit_pf] * pg[g][:cse_cm2][1] * exc)
            end
            vars_dict[:photoheating_HI] = total

        # ── Combined radiation+gas (require hydro_data) ──────────────────────────
        # Photoionizations per volume [cm^-3 s^-1] = Γ_HI · n_HI, and the ionization
        # balance residual = photoionizations − recombinations (≈0 in equilibrium).
        elseif i == :photoionizations || i == :ionization_balance
            has_hydro || error("getvar :$i needs hydro_data=gethydro(info): RT photoionizations couple to the gas state (n_HI, recombinations).")
            Γ   = getvar(filtered_dataobject, :Gamma_HI, mask=use_mask_in_recursion)
            nHI = _aligned_hydro(hydro_data, :n_HI, mask)
            length(Γ) == length(nHI) || error("getvar :$i: rt ($(length(Γ)) cells) and hydro_data ($(length(nHI))) cover different cell sets; load both with the same lmax/ranges.")
            photoion = Γ .* nHI
            if i == :photoionizations
                vars_dict[:photoionizations] = photoion
            else
                vars_dict[:ionization_balance] = photoion .- _aligned_hydro(hydro_data, :recomb_rate, mask)
            end

        # Radial distances (for gravity analysis) - code units by default
        elseif i == :r_cylinder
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

        # Azimuthal angle - dimensionless/radians by default
        elseif i == :ϕ
            selected_unit = getunit(dataobject, :ϕ, vars, units)
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vars_dict[:ϕ] = @. atan(y, x) * selected_unit

        # Fallback: if variable not found in gravity and hydro data is available, try hydro getvar
        else
            if has_hydro
                try
                    # Find the corresponding unit for this variable
                    var_index = findfirst(==(i), vars)
                    var_unit = var_index !== nothing ? units[var_index] : :standard
                    
                    # Try to get the variable from hydro data with proper parameters
                    if length(mask) > 1
                        # If mask is applied, we need to get the full data first, then apply mask.
                        # The hydro object must be loaded over the SAME cell set as the RT object.
                        hydro_result = getvar(hydro_data, i, unit=var_unit,
                                            center=center, direction=direction, ref_time=ref_time)
                        length(hydro_result) == length(mask) || error(
                            "RT getvar hydro-fallback for :$i: hydro_data has $(length(hydro_result)) cells but the RT mask has $(length(mask)); load hydro_data over the identical cell set (same lmax/ranges).")
                        vars_dict[i] = hydro_result[mask]
                    else
                        # No mask, get data directly
                        vars_dict[i] = getvar(hydro_data, i, unit=var_unit,
                                            center=center, direction=direction, ref_time=ref_time)
                    end
                catch e
                    error("Variable :$i not found in RT data and could not be retrieved from hydro data. Error: $e")
                end
            else
                error("Variable :$i not found in RT data. Consider providing the hydro_data keyword argument to access hydro variables.")
            end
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
