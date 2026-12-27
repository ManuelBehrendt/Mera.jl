# Which variables of the files gethydro, getgravity and getrt read, and the columns they become.

"""
    prepvariablelist(names, datatype, vars, isamr, verbose)

Internal. The variables that a getter was asked for in `vars`, as numbers: their places in `names`,
the list of all variables in the order of the file. A variable is given by its name (`:p`) or by its
place (`:var5`). `:all` stands for every variable and `:cpu` for the number of the file each cell
comes from. `:level`, `:cx`, `:cy` and `:cz` are always read, so naming them changes nothing.

Returns the numbers in the order of the file, the column that each variable of the file goes to (0:
not read), and whether `:cpu` is wanted.
"""
function prepvariablelist(names::Vector{Symbol}, datatype::Symbol, vars::Vector{Symbol}, isamr::Bool, verbose::Bool)
    read_cpu = :cpu in vars || :varn1 in vars
    if :all in vars
        numbers = collect(eachindex(names))
    else
        wanted  = setdiff(vars, (:cpu, :varn1, :level, :cx, :cy, :cz))
        unknown = filter(v -> variable_number(v, names) === nothing, wanted)
        if isempty(wanted) || !isempty(unknown)
            problem = isempty(wanted) ? "name at least one $datatype variable" :
                      "this output has no $datatype variable $(join(repr.(unknown), ", "))"
            error("[Mera]: $problem. Available: $(join(repr.(names), ", ")).")
        end
        numbers = sort(unique(Int[variable_number(v, names) for v in wanted]))
    end
    column = zeros(Int, length(names))
    column[numbers] = eachindex(numbers)

    if verbose
        println("Key vars=", isamr ? "(:level, :cx, :cy, :cz)" : "(:cx, :cy, :cz)")
        shown = read_cpu ? ((-1, numbers...), (:cpu, names[numbers]...)) : ((numbers...,), (names[numbers]...,))
        println("Using var(s)=$(shown[1]) = $(shown[2]) ")
        println()
    end
    return numbers, column, read_cpu
end

# the place of a variable in `names`, or nothing
function variable_number(var::Symbol, names)
    number = findfirst(==(var), names)
    number === nothing || return number
    digits = match(r"^var(\d+)$", string(var))
    digits === nothing && return nothing
    number = tryparse(Int, digits[1])
    return number in eachindex(names) ? number : nothing
end

# the columns of the table that cells_table builds, in their order
column_names(names, numbers, read_cpu::Bool, isamr::Bool) =
    Symbol[(isamr ? (:level,) : ())..., (read_cpu ? (:cpu,) : ())..., :cx, :cy, :cz, names[numbers]...]
