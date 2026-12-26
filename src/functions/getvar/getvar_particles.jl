function get_data(dataobject::PartDataType,
                vars::Array{Symbol,1},
                units::Array{Symbol,1},
                direction::Symbol,
                center::CenterType,
                mask::MaskType,
                ref_time::Real)

    vars_dict = Dict()
    #vars = unique(vars)
    boxlen = dataobject.boxlen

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
        apos = :x
        bpos = :y
        cpos = :z

        avel = :vx
        bvel = :vy
        cvel = :vz

    elseif direction == :y
        apos = :z
        bpos = :x
        cpos = :y

        avel = :vz
        bvel = :vx
        cvel = :vy
    elseif direction == :x
        apos = :z
        bpos = :y
        cpos = :x

        avel = :vz
        bvel = :vy
        cvel = :vx
    end

    column_names = propertynames(masked_data.columns)

    for i in vars

        # :metals (RAMSES particles) and :metallicity (gas cells, GADGET and AREPO particles) are
        # the same quantity under two names; either name reads whichever column the data has
        if !in(i, column_names) && i in (:metals, :metallicity)
            alt = i === :metals ? :metallicity : :metals
            if in(alt, column_names)
                vars_dict[i] = collect(Float64, select(masked_data, alt))
                continue
            end
        end

        # quantities that are in the datatable
        # A stored :sfr is already in M⊙/yr (the GADGET-family readers store it so), so that unit
        # is the column itself; scale has no :Msol_yr to look up. (A stored column, not a getvar
        # quantity, so it is not in the getvar() overview.)
        k = findfirst(==(i), vars)
        if isequal(i, :sfr) && in(i, column_names) && k !== nothing && length(units) >= k &&
           units[k] === :Msol_yr
            vars_dict[i] = collect(Float64, select(masked_data, i))
        elseif in(i, column_names)
            selected_unit = getunit(dataobject, i, vars, units)

            if i == :x
                #selected_unit = (dataobject, :x, vars, units)
                vars_dict[:x] =  (select(masked_data, apos) .-  boxlen * center[1] )  .* selected_unit
            elseif i == :y
                #selected_unit = (dataobject, :y, vars, units)
                vars_dict[:y] =  (select(masked_data, bpos) .- boxlen * center[2] )  .* selected_unit
            elseif i == :z
                #selected_unit = (dataobject, :z, vars, units)
                vars_dict[:z] =  (select(masked_data, cpos)  .- boxlen * center[3] )  .* selected_unit
            elseif i in (:id, :family, :tag) && selected_unit == 1
                # labels, not measurements: keep the integer type, so an id above 2^53 stays exact
                vars_dict[i] = collect(select(masked_data, i))
            else
                vars_dict[i] =  select(masked_data, i) .* selected_unit
                # of a gas cell that a region cuts (subregion(obj, region; split=true)), the part inside
                i in (:mass, :volume, :sfr) && in(:fraction, column_names) &&
                    (vars_dict[i] .*= select(masked_data, :fraction))
            end

        # quantities that are derived from the variables in the data table
        # One per particle. Its purpose is `projection(part, :npart)`, where the deposit counts how
        # many particles fed each pixel: a pixel holding a single star has no spread at all, so its
        # sigma is exactly zero and its mean is that one star.
        elseif i == :npart
            vars_dict[:npart] = fill(1.0, length(masked_data))
        elseif i == :vx2
            selected_unit = getunit(dataobject, :vx2, vars, units)
            vars_dict[:vx2] =  select(masked_data, :vx).^2 .* selected_unit.^2

        elseif i == :vy2
            selected_unit = getunit(dataobject, :vy2, vars, units)
            vars_dict[:vy2] =  select(masked_data, :vy).^2 .* selected_unit.^2

        elseif i == :v
            selected_unit = getunit(dataobject, :v, vars, units)
            vars_dict[:v] =  sqrt.(select(masked_data, :vx).^2 .+
                                   select(masked_data, :vy).^2 .+
                                   select(masked_data, :vz).^2 ) .* selected_unit
        elseif i == :v2
           selected_unit = getunit(dataobject, :v2, vars, units)
           vars_dict[:v2] = (select(masked_data, :vx).^2 .+
                                  select(masked_data, :vy).^2 .+
                                  select(masked_data, :vz).^2 ) .* selected_unit .^2

        # --- stellar formation (AREPO/GADGET PartType4), from the formation SCALE FACTOR :aform ---
        # TNG stores GFM_StellarFormationTime = a_form, not a time, so it is exposed as :aform and
        # NOT as the RAMSES :birth (super-conformal time). Feeding one into the other's converter
        # silently produces a wrong age, so :birth is refused here with a pointer rather than
        # quietly reinterpreted.
        #
        # WIND PARTICLES: TNG marks them with a_form < 0, and they get NaN here. The NaN→0 sweep
        # at the end leaves these three names alone: age = 0 would read as "formed just now" and
        # bias a star formation history. Select stars with getvar(:aform) .> 0.
        elseif (i in (:age, :zform, :formation_redshift)) && (:aform in column_names)
            af = select(masked_data, :aform)
            if i === :zform || i === :formation_redshift
                vars_dict[i] = [(!isfinite(a) || a <= 0) ? NaN : 1/a - 1 for a in af]
            else
                _, unit_symbol = getunit(dataobject, :age, vars, units, uname=true)
                vars_dict[i] = age_from_aform(dataobject.info, af; unit=unit_symbol)
            end

        elseif i === :birth && (:aform in column_names) && !(:birth in column_names)
            throw(ArgumentError(
                "getvar: this data stores the stellar formation SCALE FACTOR as :aform " *
                "(GFM_StellarFormationTime), not the RAMSES super-conformal :birth — they are " *
                "different quantities and must not be interchanged. Use getvar(:aform), or the " *
                "derived getvar(:age, :Gyr) / getvar(:zform)."))

        # --- gas-cell thermodynamics (AREPO/GADGET PartType0), from specific internal energy :u ---
        # These are DERIVED from stored columns, so say plainly which column is missing rather than
        # letting the table throw `FieldError: type NamedTuple has no field u`. A load that narrowed
        # the columns (`getparticles(...; vars=[...])`) is the usual reason it is absent.
        elseif (i in (:T, :Temp, :Temperature, :p, :pressure, :cs, :sound_speed)) &&
               !(:u in column_names)
            throw(ArgumentError(
                "getvar: :$i is derived from the specific internal energy :u, which this object " *
                "does not carry. Reload including it — e.g. getparticles(info; vars=[:rho, :u, :ne]) " *
                "— or omit `vars` to load every gas column. (:T also uses :ne for the μ correction; " *
                "without it a neutral-primordial μ ≈ 1.22 is assumed.)"))

        elseif i == :T || i == :Temp || i == :Temperature
            # T = (γ-1)·u·μ·m_H/k_B. scale.T_mu maps code (p/ρ)=(γ-1)u → T/μ in KELVIN; μ from the
            # electron abundance :ne when present, else a neutral-primordial fallback (μ ≈ 1.22).
            #
            # Return CODE units and let `selected_unit` scale them, exactly as :p, :cs and RAMSES
            # hydro :T do. This branch used to return Kelvin outright and ignore its unit argument,
            # which made `getvar(:T)` == `getvar(:T,:K)` and — because `projection`'s intensive
            # branch assumes code units and multiplies by the unit itself — produced projected
            # temperature maps a factor `scale.K` (158.2 on IllustrisTNG) too hot, silently.
            selected_unit = getunit(dataobject, i, vars, units)
            γ = 5/3; XH = 0.76
            T_over_mu = (γ - 1) .* select(masked_data, :u) .*
                        (dataobject.info.scale.T_mu / dataobject.info.scale.K)
            if in(:ne, column_names)
                ne = select(masked_data, :ne)
                vars_dict[i] = @. T_over_mu * 4 / (1 + 3XH + 4XH * ne) * selected_unit
            else
                # No electron abundance in the file, so the ionisation state is unknown. Use the
                # composition the object carries, which is the RAMSES default unless the reader
                # determined one or the user called setcomposition!. Previously this substituted a
                # hardcoded neutral-primordial mu = 1.22 and cancelled the configured one, so
                # setcomposition! silently had no effect on particle temperatures while it worked
                # on grid data.
                mu_cfg = dataobject.info.scale.K / dataobject.info.scale.T_mu
                vars_dict[i] = T_over_mu .* mu_cfg .* selected_unit
            end

        elseif i == :cellsize
            # For a moving mesh the RESOLUTION is the cell size, and it varies by orders of
            # magnitude within one snapshot — so this is the natural x-axis of any convergence
            # argument. It is V^(1/3) of the Voronoi cell, unit-aware like any other length, so
            # the comoving→physical conversion happens once here instead of in every notebook.
            #
            # V^(1/3) is the side of the EQUAL-VOLUME CUBE, chosen because that is the quantity
            # comparable to a Cartesian grid spacing Δx. A Voronoi cell has no single size, and
            # this file derives three different lengths from the same V:
            #   V^(1/3)              = 1.000·V^(1/3)   this field
            #   2.5·(3V/4π)^(1/3)    = 1.551·V^(1/3)   the :sph smoothing length
            #   (√3/2)·V^(1/3)       = 0.866·V^(1/3)   the :voronoi reach cap (cube half-diagonal)
            # AREPO papers often quote the SPHERE-equivalent radius (3V/4π)^(1/3) = 0.620·V^(1/3)
            # instead, so a published "cell radius" is 0.62× this number, not equal to it.
            #
            # Take the median OF THIS FIELD — `phase(gas, :rho, :T, :cellsize; cstat=:median)` —
            # rather than cube-rooting a median volume. The two are not identical: the cube root
            # is monotonic, so it commutes with order statistics (odd-sized bins), but the median
            # of an even-sized bin AVERAGES the two middle values, and averaging does not commute
            # with a nonlinear map. For V = k³, k = 1…8: median(V)^(1/3) = 4.5549 vs
            # median(V^(1/3)) = 4.5. Small, but not zero, and it is only ever zero by luck.
            selected_unit = getunit(dataobject, i, vars, units)
            in(:volume, column_names) || _unknown_var_error(dataobject, :volume)
            vars_dict[i] = select(masked_data, :volume) .^ (1/3) .* selected_unit   # of the whole cell, also where a region cuts it

        elseif i == :p || i == :pressure
            # ideal-gas pressure p = (γ-1)·ρ·u
            selected_unit = getunit(dataobject, i, vars, units)
            vars_dict[i] = (5/3 - 1) .* select(masked_data, :rho) .* select(masked_data, :u) .* selected_unit

        elseif i == :cs || i == :sound_speed
            # adiabatic sound speed c_s = √(γ(γ-1)·u)
            selected_unit = getunit(dataobject, i, vars, units)
            vars_dict[i] = sqrt.((5/3) * (5/3 - 1) .* select(masked_data, :u)) .* selected_unit

        # --- radiative cooling: t_cool and the cooling length l_cool = c_s·t_cool -------------
        # AREPO/TNG write GFM_CoolingRate = Λ_net / n_H²  [erg cm³ s⁻¹] (Mera's :coolrate,
        # stored exactly as written). The cooling time is the thermal energy density divided by
        # the volumetric cooling rate:
        #
        #     t_cool = (ρ u) / (|Λ| n_H²)          [s]
        #     l_cool = c_s · t_cool                [cm]
        #
        # l_cool is the scale on which thermal instability fragments gas — of order 100 pc in
        # IGM conditions — so comparing it against :cellsize is what turns "we ran at higher
        # resolution" into a measurement.
        #
        # THE SIGN CONVENTION IS NEGATIVE = NET COOLING, measured rather than assumed: on a real
        # AREPO zoom, 98.47 % of cells are negative, 1.53 % positive and EXACTLY ZERO are zero
        # (99.98 % negative inside a halo).
        #
        # So a net-HEATED cell has no cooling time, and gets Inf. An earlier version used |Λ|,
        # which handed those cells a finite, entirely plausible number — measured median
        # 19.35 Myr at T = 1.27e4 K — i.e. a heating time wearing a cooling time's label.
        #
        # THE POPULATION IS NOT SMALL WHERE IT MATTERS. Measured over 121.8 M cells of a real
        # inter-halo medium: 20.4 % of cells and 46.4 % of the MASS are net heated (diffuse gas
        # held up by the UV background). With |Λ| they passed `cellsize < l_cool` 98.4 % of the
        # time, which roughly DOUBLED the apparent resolved fraction in the cold phase — 65 %
        # against a true 31 %. A flattering bias in the one statistic the convergence argument
        # rests on.
        #
        # Inf is the honest value, but note it does NOT filter them out: Inf > anything, so a
        # convergence statistic must select :coolrate .< 0 explicitly rather than lean on the
        # sentinel. See the Zoom Simulations page.
        elseif (i in (:t_cool, :l_cool)) && !(:coolrate in column_names)
            # reloading only helps when the snapshot has the column: some outputs of a run lack it
            pvl = isdefined(dataobject.info, :particles_variable_list) ?
                  dataobject.info.particles_variable_list : Symbol[]
            stored = isempty(pvl) || :coolrate in pvl    # unknown: assume it is there
            throw(ArgumentError(
                "getvar: :$i is derived from the net cooling rate :coolrate " *
                "(GFM_CoolingRate), which this object does not carry. " *
                (stored ? "Reload including it — e.g. getparticles(info; vars=[:rho, :u, :coolrate]) " *
                          "— or omit `vars` to load every gas column." :
                          "This snapshot does not store it, so reloading " *
                          "does not help; runs without a cooling module do not write it at all.")))

        elseif i == :t_cool || i == :l_cool
            selected_unit = getunit(dataobject, i, vars, units)
            sc   = dataobject.info.scale
            rho  = select(masked_data, :rho)
            u    = select(masked_data, :u)
            lam  = select(masked_data, :coolrate)                 # erg cm³ s⁻¹, signed
            nH   = rho .* sc.nH                                   # cm⁻³
            # specific internal energy is a velocity², so it converts with cm_s², not erg/g
            e_th = (rho .* sc.g_cm3) .* (u .* sc.cm_s^2)          # erg cm⁻³
            # seconds, then into code time so `selected_unit` scales it like any other duration.
            # Λ >= 0 is net heating ⇒ no cooling time ⇒ Inf, never a magnitude.
            t_s  = [ (isfinite(l) && l < 0) ? e / (-l * n^2) : Inf
                     for (e, l, n) in zip(e_th, lam, nH) ]
            if i === :t_cool
                vars_dict[i] = (t_s ./ sc.s) .* selected_unit
            else
                cs_cgs = sqrt.((5/3) * (5/3 - 1) .* u) .* sc.cm_s
                vars_dict[i] = ((cs_cgs .* t_s) ./ sc.cm) .* selected_unit
            end

        # Derived magnetic quantities from the gas field :bx/:by/:bz (AREPO/TNG MHD). The columns are
        # stored so B_phys = B_code·scale.Gauss — the same code convention as RAMSES-MHD — so the code
        # forms carry over verbatim: P_mag = B²/2, v_A = |B|/√ρ, E_mag = (B²/2)·V. Each reuses an
        # existing unit (:bmag→:Gauss/:muG, :pmag→:Ba, :v_alfven→:km_s, :e_magnetic→:erg; :beta is
        # dimensionless). :p is derived for particles, so β fetches it via getvar (not a raw column).
        elseif i == :bmag || i == :pmag || i == :beta || i == :v_alfven || i == :e_magnetic
            if !(:bx in column_names && :by in column_names && :bz in column_names)
                error("getvar :$i needs the magnetic field :bx/:by/:bz — load an MHD gas snapshot " *
                      "(e.g. an AREPO/IllustrisTNG run carrying a MagneticField dataset).")
            end
            selected_unit = getunit(dataobject, i, vars, units)
            bmag = sqrt.(select(masked_data, :bx).^2 .+ select(masked_data, :by).^2 .+ select(masked_data, :bz).^2)
            if i === :bmag
                vars_dict[:bmag] = bmag .* selected_unit
            elseif i === :pmag                                              # magnetic pressure = B²/2 (code)
                vars_dict[:pmag] = 0.5 .* bmag.^2 .* selected_unit
            elseif i === :beta                                             # plasma β = P_thermal / P_mag
                p = getvar(filtered_dataobject, :p, mask=use_mask_in_recursion)
                vars_dict[:beta] = (p ./ (0.5 .* bmag.^2)) .* selected_unit
            elseif i === :v_alfven                                         # v_A = |B|/√ρ (code velocity)
                vars_dict[:v_alfven] = (bmag ./ sqrt.(select(masked_data, :rho))) .* selected_unit
            else                                                           # :e_magnetic = (B²/2)·V per cell
                vol = getvar(filtered_dataobject, :volume, mask=use_mask_in_recursion)
                vars_dict[:e_magnetic] = 0.5 .* bmag.^2 .* vol .* selected_unit
            end

        # Magnetosonic Mach numbers — physical Alfvén speed v_A = |B|/√(4πρ), then v/v_A (Alfvén),
        # v/√(cs²+v_A²) (fast), v/(cs·v_A/√(cs²+v_A²)) (slow); identical construction to the hydro path.
        elseif i == :mach_alfven || i == :mach_fast || i == :mach_slow
            if !(:bx in column_names && :by in column_names && :bz in column_names)
                error("getvar :$i needs the magnetic field :bx/:by/:bz — load an MHD gas snapshot.")
            end
            bmag = sqrt.(select(masked_data, :bx).^2 .+ select(masked_data, :by).^2 .+ select(masked_data, :bz).^2)
            rho = select(masked_data, :rho)
            unit_rho = dataobject.info.unit_d; unit_v = dataobject.info.unit_v
            B_physical = bmag .* sqrt(4π * unit_rho * unit_v^2)             # B_code → physical (Gaussian)
            v_alfven   = (B_physical ./ sqrt.(4π .* rho .* unit_rho)) ./ unit_v   # → code velocity
            v = getvar(filtered_dataobject, :v, mask=use_mask_in_recursion)
            if i === :mach_alfven
                vars_dict[i] = v ./ v_alfven
            else
                cs = getvar(filtered_dataobject, :cs, mask=use_mask_in_recursion)
                vars_dict[i] = i === :mach_fast ? v ./ sqrt.(cs.^2 .+ v_alfven.^2) :
                                                  v ./ ((cs .* v_alfven) ./ sqrt.(cs.^2 .+ v_alfven.^2))
            end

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


       elseif i == :vr_cylinder
           x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
           y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
           vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
           vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)

           selected_unit = getunit(dataobject, :vr_cylinder, vars, units)
           vr = @. (x * vx + y * vy)  * (x^2 + y^2)^(-0.5) * selected_unit
           vr[isnan.(vr)] .= 0 # overwrite NaN due to radius = 0
           vars_dict[:vr_cylinder] =  vr


       elseif i == :vz2
           vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)

           selected_unit = getunit(dataobject, :vz2, vars, units)
           vars_dict[:vz2] =  (vz .* selected_unit ).^2


       # Squared spherical components. Particles carry :vr_sphere/:vθ_sphere/:vϕ_sphere but were
       # missing their squares, so the spherical dispersions had nothing to build a mean-square
       # from and returned an all-NaN map with only a warning.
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


       elseif i == :r_cylinder
           selected_unit = getunit(dataobject, :r_cylinder, vars, units)
           a, b = select(masked_data, apos), select(masked_data, bpos)
           vars_dict[:r_cylinder] = @. selected_unit * sqrt( (a - center[1] * boxlen)^2 +
                                                             (b - center[2] * boxlen)^2 )

       elseif i == :r_sphere
           selected_unit = getunit(dataobject, :r_sphere, vars, units)
           a, b, c = select(masked_data, apos), select(masked_data, bpos), select(masked_data, cpos)
           vars_dict[:r_sphere] = @. selected_unit * sqrt( (a - center[1] * boxlen)^2 +
                                                           (b - center[2] * boxlen)^2 +
                                                           (c - center[3] * boxlen)^2 )

       # Periodic (minimum-image) radii. :r_sphere / :r_cylinder measure the DIRECT separation
       # from `center`; RAMSES boxes are periodic, so for a centre within half a box of a face
       # the true nearest separation wraps around and the direct one is the long way round.
       # These variants wrap each component into [-boxlen/2, +boxlen/2] first.
       elseif i == :r_sphere_periodic
           selected_unit = getunit(dataobject, :r_sphere_periodic, vars, units)
           a, b, c = select(masked_data, apos), select(masked_data, bpos), select(masked_data, cpos)
           vars_dict[:r_sphere_periodic] = @. selected_unit * sqrt(
                                     _minimum_image(a - center[1] * boxlen, boxlen)^2 +
                                     _minimum_image(b - center[2] * boxlen, boxlen)^2 +
                                     _minimum_image(c - center[3] * boxlen, boxlen)^2 )

       elseif i == :r_cylinder_periodic
           selected_unit = getunit(dataobject, :r_cylinder_periodic, vars, units)
           a, b = select(masked_data, apos), select(masked_data, bpos)
           vars_dict[:r_cylinder_periodic] = @. selected_unit * sqrt(
                                     _minimum_image(a - center[1] * boxlen, boxlen)^2 +
                                     _minimum_image(b - center[2] * boxlen, boxlen)^2 )

       # Spherical velocity components
       elseif i == :vr_sphere
           x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
           y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
           z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
           vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
           vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
           vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)

           selected_unit = getunit(dataobject, :vr_sphere, vars, units)
           r_sphere = @. sqrt(x^2 + y^2 + z^2)
           vr = @. (x * vx + y * vy + z * vz) / r_sphere * selected_unit
           vr[isnan.(vr)] .= 0. # handle r = 0
           vars_dict[:vr_sphere] = vr

       elseif i == :vθ_sphere
           x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
           y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
           z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
           vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
           vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
           vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)

           selected_unit = getunit(dataobject, :vθ_sphere, vars, units)
           r_sphere = @. sqrt(x^2 + y^2 + z^2)
           r_cylinder2 = @. x^2 + y^2
           numerator = @. z * (x * vx + y * vy) - r_cylinder2 * vz
           vtheta = @. numerator / (r_sphere * sqrt(r_cylinder2)) * selected_unit
           vtheta[isnan.(vtheta)] .= 0. # handle singularities
           vars_dict[:vθ_sphere] = vtheta

       elseif i == :vϕ_sphere
           x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
           y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
           vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
           vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)

           selected_unit = getunit(dataobject, :vϕ_sphere, vars, units)
           r_cylinder = @. sqrt(x^2 + y^2)
           vphi = @. (x * vy - y * vx) / r_cylinder * selected_unit
           vphi[isnan.(vphi)] .= 0. # handle r = 0
           vars_dict[:vϕ_sphere] = vphi

       # Azimuthal angle
       elseif i == :ϕ
           x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
           y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)

           selected_unit = getunit(dataobject, :ϕ, vars, units)
           phi = @. atan(y, x) * selected_unit  # atan2 function
           vars_dict[:ϕ] = phi







        elseif i == :ekin
            selected_unit = getunit(dataobject, :ekin, vars, units)
            vars_dict[:ekin] =   0.5 .* getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)  .*
                                (select(masked_data, :vx).^2 .+
                                select(masked_data, :vy).^2 .+
                                select(masked_data, :vz).^2 ) .* selected_unit


        elseif i == :age
            selected_unit, unit_symbol = getunit(dataobject, :age, vars, units, uname=true)
            birth_vals = getvar(filtered_dataobject, :birth, mask=use_mask_in_recursion)
            if iscosmological(dataobject.info)
                # Cosmological run: :birth is super-conformal time. Convert to a
                # physical age via the Friedmann table (ref_time is ignored — the
                # snapshot conformal time info.time is used). :standard ⇒ seconds.
                vars_dict[:age] = stellar_age(dataobject.info, birth_vals, unit=unit_symbol)
            else
                vars_dict[:age] = ( ref_time .- birth_vals ) .* selected_unit
            end

        elseif i == :zform || i == :formation_redshift
            # Redshift at which each star formed (cosmological runs only).
            # Non-stars (birth = 0) → NaN; filter with birth .< 0.
            if !iscosmological(dataobject.info)
                error("getvar :$i is only defined for cosmological runs.")
            end
            birth_vals = getvar(filtered_dataobject, :birth, mask=use_mask_in_recursion)
            vars_dict[i] = formation_redshift(dataobject.info, birth_vals)

        elseif i == :formation_time
            # Cosmic time (age of the universe) at which each star formed
            # (cosmological runs only). Non-stars → NaN. :standard ⇒ seconds.
            if !iscosmological(dataobject.info)
                error("getvar :formation_time is only defined for cosmological runs.")
            end
            _, unit_symbol = getunit(dataobject, :formation_time, vars, units, uname=true)
            birth_vals = getvar(filtered_dataobject, :birth, mask=use_mask_in_recursion)
            vars_dict[:formation_time] = formation_time(dataobject.info, birth_vals, unit=unit_symbol)

        # Specific angular momentum calculations (h = r × v)
        elseif i == :hx # specific angular momentum x-component
            selected_unit = getunit(dataobject, :hx, vars, units)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
            vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)
            vars_dict[:hx] = (y .* vz .- z .* vy) .* selected_unit

        elseif i == :hy # specific angular momentum y-component
            selected_unit = getunit(dataobject, :hy, vars, units)
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            z = getvar(filtered_dataobject, :z, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vz = getvar(filtered_dataobject, :vz, mask=use_mask_in_recursion)
            vars_dict[:hy] = (z .* vx .- x .* vz) .* selected_unit

        elseif i == :hz # specific angular momentum z-component
            selected_unit = getunit(dataobject, :hz, vars, units)
            x = getvar(filtered_dataobject, :x, center=center, mask=use_mask_in_recursion)
            y = getvar(filtered_dataobject, :y, center=center, mask=use_mask_in_recursion)
            vx = getvar(filtered_dataobject, :vx, mask=use_mask_in_recursion)
            vy = getvar(filtered_dataobject, :vy, mask=use_mask_in_recursion)
            vars_dict[:hz] = (x .* vy .- y .* vx) .* selected_unit

        elseif i == :h # specific angular momentum magnitude
            selected_unit = getunit(dataobject, :h, vars, units)
            hx = getvar(filtered_dataobject, :hx, center=center, mask=use_mask_in_recursion)
            hy = getvar(filtered_dataobject, :hy, center=center, mask=use_mask_in_recursion)
            hz = getvar(filtered_dataobject, :hz, center=center, mask=use_mask_in_recursion)
            vars_dict[:h] = sqrt.(hx .^2 .+ hy .^2 .+ hz .^2) .* selected_unit

        # Angular momentum calculations (L = mass × specific angular momentum)
        elseif i == :lx # angular momentum x-component
            selected_unit = getunit(dataobject, :lx, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            hx = getvar(filtered_dataobject, :hx, center=center, mask=use_mask_in_recursion)
            vars_dict[:lx] = mass .* hx .* selected_unit

        elseif i == :ly # angular momentum y-component
            selected_unit = getunit(dataobject, :ly, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            hy = getvar(filtered_dataobject, :hy, center=center, mask=use_mask_in_recursion)
            vars_dict[:ly] = mass .* hy .* selected_unit

        elseif i == :lz # angular momentum z-component
            selected_unit = getunit(dataobject, :lz, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            hz = getvar(filtered_dataobject, :hz, center=center, mask=use_mask_in_recursion)
            vars_dict[:lz] = mass .* hz .* selected_unit

        elseif i == :l # angular momentum magnitude
            selected_unit = getunit(dataobject, :l, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            h_magnitude = getvar(filtered_dataobject, :h, center=center, mask=use_mask_in_recursion)
            vars_dict[:l] = mass .* h_magnitude .* selected_unit

        # Cylindrical angular momentum components
        elseif i == :lr_cylinder # radial angular momentum (cylindrical)
            selected_unit = getunit(dataobject, :lr_cylinder, vars, units)
            mass = getvar(filtered_dataobject, :mass, mask=use_mask_in_recursion)
            lx = getvar(filtered_dataobject, :lx, center=center, mask=use_mask_in_recursion)
            vars_dict[:lr_cylinder] = lx .* selected_unit

        elseif i == :lϕ_cylinder # azimuthal angular momentum (cylindrical)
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
        end


    end




    # NaN -> 0 is for the r = 0 singularities of the derived quantities. A stored column keeps its
    # values: in a load of gas and stars together the gas columns are NaN on the star rows, and 0
    # would read as a real value. Ages and redshifts taken from :aform keep NaN where no formation
    # time exists (wind particles), as 0 would read as "formed just now" or "formed at z = 0".
    for i in keys(vars_dict)
        (in(i, column_names) || (i in (:age, :zform, :formation_redshift) && :aform in column_names)) && continue
        eltype(vars_dict[i]) <: AbstractFloat || continue
        vars_dict[i][isnan.(vars_dict[i])] .= 0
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


# RAMSES particle family codes (new format, pversion > 0); see pm_commons.f90 / yt / pynbody.
const _RAMSES_PARTICLE_FAMILY = Dict{Symbol,Int}(
    :dm => 1, :dark_matter => 1, :darkmatter => 1,
    :star => 2, :stars => 2,
    :cloud => 3, :clouds => 3, :sink => 3, :sinks => 3,
    :debris => 4, :other => 5)

"""
    getparticlemask(dataobject::PartDataType, select; verbose=true) -> Vector{Bool}

Boolean mask selecting a subset of particles, for use as the `mask=` argument of [`profile`](@ref),
[`phase`](@ref) (and `projection`, `getvar`, …). `select` may be

* a **named type** — `:all`, `:dm` (`:dark_matter`), `:stars` (`:star`), `:clouds` (`:sink`),
  `:debris`, `:other`, `:tracer` (family ≤ 0), `:gas` (gas tracer, family 0);
* a **family code** `Int`, or a vector of codes (matched against the RAMSES `:family` column);
* a **`NamedTuple`** combining `family` and/or `tag`, e.g. `(family=2,)`, `(tag=3,)`, `(family=2, tag=1)`.

On the **new** RAMSES particle format the `:family`/`:tag` columns are used (DM=1, star=2, cloud=3,
debris=4, other=5, tracers ≤ 0). `:stars` and `:dm` follow the family numbers of the code that
wrote the data, so they also work for a reader that numbers its families differently; the other
names are RAMSES families and raise an error there. On the **legacy** format (no `:family` column) only `:stars`
(`birth ≠ 0`) and `:dm` (`birth == 0`) are available via the `:birth` field; other selections raise
an error. The required column must be among the loaded particle variables.

```julia
parts = getparticles(getinfo(1, "spiral_ugrid"))
profile(parts, :r_cylinder; weight=:mass, mask=getparticlemask(parts, :stars),
        center=[:bc], range_unit=:kpc, xunit=:kpc)
phase(parts, :r_cylinder, :vz; mask=getparticlemask(parts, :dm), center=[:bc], range_unit=:kpc)
```
"""
function getparticlemask(dataobject::PartDataType, select; verbose::Bool=true)
    cols = colnames(dataobject.data)
    n    = length(dataobject.data)
    havefam = in(:family, cols)
    if select === :all
        result = trues(n)
    elseif select isa Integer
        havefam || throw(ArgumentError("selecting by family code needs the :family column"))
        result = getvar(dataobject, :family) .== Int(select)
    elseif select isa AbstractVector{<:Integer}
        havefam || throw(ArgumentError("selecting by family code needs the :family column"))
        s = Set(Int.(select)); result = [f in s for f in getvar(dataobject, :family)]
    elseif select isa NamedTuple
        result = trues(n)
        if haskey(select, :family)
            havefam || throw(ArgumentError("(family=…) needs the :family column"))
            result = result .& (getvar(dataobject, :family) .== select.family)
        end
        if haskey(select, :tag)
            in(:tag, cols) || throw(ArgumentError("(tag=…) needs the :tag column"))
            result = result .& (getvar(dataobject, :tag) .== select.tag)
        end
    elseif select isa Symbol
        if havefam
            fam = getvar(dataobject, :family)
            if select in (:tracer, :tracers)
                result = fam .<= 0
            elseif select === :gas
                result = fam .== 0
            elseif select in (:stars, :star)
                result = in.(fam, Ref(_family_codes(dataobject.info).stars))
            elseif select in (:dm, :dark_matter, :darkmatter)
                result = in.(fam, Ref(_family_codes(dataobject.info).dm))
            elseif haskey(_RAMSES_PARTICLE_FAMILY, select)
                # clouds, debris and other are RAMSES's own families; another code numbers its
                # families differently, so the RAMSES number would pick the wrong particles
                code = string(dataobject.info.simcode)
                (code == "RAMSES" || !haskey(_FAMILY_CODES, code)) || throw(ArgumentError(
                    ":$select is a RAMSES particle family. On $code data select by number, " *
                    "e.g. getparticlemask(part, (family=4,))."))
                result = fam .== _RAMSES_PARTICLE_FAMILY[select]
            else
                throw(ArgumentError("unknown particle type :$select (try :dm, :stars, :clouds, :debris, :other, :tracer, :gas, :all)"))
            end
        else
            in(:birth, cols) || throw(ArgumentError("legacy particle data needs the :birth column to select by type"))
            b = getvar(dataobject, :birth)
            if select in (:stars, :star)
                result = b .!= 0
            elseif select in (:dm, :dark_matter, :darkmatter)
                result = b .== 0
            else
                throw(ArgumentError(":$select is unavailable on the legacy particle format (only :stars / :dm via :birth)"))
            end
        end
    else
        throw(ArgumentError("select must be a Symbol, Integer, Vector{Int} or NamedTuple (got $(typeof(select)))"))
    end
    verbose && println("getparticlemask: selected ", count(result), " / ", n, " particles  (", select, ")")
    return Vector{Bool}(result)
end
