function get_data(dataobject::ClumpDataType,
                vars::Array{Symbol,1},
                units::Array{Symbol,1},
                center::CenterType,
                mask::MaskType,
                ref_time::Real)

    vars_dict = Dict()
    #vars = unique(vars)
    boxlen = dataobject.boxlen
    descriptor =[:x, :y, :z, :mass]

    column_names = propertynames(dataobject.data.columns)

    for i in vars


        # quantities that are in the datatable
        if in(i, column_names) || in(i, descriptor)#|| occursin("var", string(i))
            selected_unit = getunit(dataobject, i, vars, units)

            if i == :peak_x || i == :x
                vars_dict[i] = ( select(dataobject.data, :peak_x) .-  boxlen * center[1]) .* selected_unit
            elseif i == :peak_y || i == :y
                vars_dict[i] = ( select(dataobject.data, :peak_y) .-  boxlen * center[2]) .* selected_unit
            elseif i == :peak_z || i == :z
                vars_dict[i] = ( select(dataobject.data, :peak_z) .-  boxlen * center[3]) .* selected_unit

            elseif i == :mass
                vars_dict[i] =  select(dataobject.data, :mass_cl) .* selected_unit
            else
                vars_dict[i] =  select(dataobject.data, i) .* selected_unit
            end



        # quantities that are derived from the variables in the data table
        # (the clump files of some RAMSES versions have velocities)
        elseif i in (:v, :ekin) && all(in(column_names), (:vx, :vy, :vz))
            selected_unit = getunit(dataobject, i, vars, units)
            v2 = select(dataobject.data, :vx).^2 .+ select(dataobject.data, :vy).^2 .+ select(dataobject.data, :vz).^2
            vars_dict[i] = i == :v ? sqrt.(v2) .* selected_unit :
                           0.5 .* select(dataobject.data, :mass_cl) .* v2 .* selected_unit
        end
    end

    if length(mask) > 1
        for i in keys(vars_dict)
            vars_dict[i]=vars_dict[i][mask]
        end
    end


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
