
function infodata(output::Int, datatype::Symbol;
                    path::String="./",
                    fname = "output_",
                    verbose::Bool=true)

        return infodata(output, path=path,
                            fname=fname,
                            datatype=datatype,
                            verbose=verbose)
end

function infodata(output::Int, path::String, datatype::Symbol;
                    fname = "output_",
                    verbose::Bool=true)

        return infodata(output, path=path,
                            fname=fname,
                            datatype=datatype,
                            verbose=verbose)
end

function infodata(output::Int, path::String;
                    fname = "output_",
                    datatype::Any=:nothing,
                    verbose::Bool=true)

        return infodata(output, path=path,
                            fname=fname,
                            datatype=datatype,
                            verbose=verbose)
end


"""
#### Get the simulation overview from RAMSES, saved in JLD2 == function getinfo

```julia
infodata(output::Int;
         path::String="./",
         fname = "output_",
         datatype::Any=:nothing,
         verbose::Bool=true)

return InfoType
```

#### Keyword Arguments
- **`output`:** timestep number
- **`path`:** the path to the output JLD2 file relative to the current folder or absolute path
- **`fname`:** the file is called `output_*****.jld2` by default; `fname="myname"` looks for `myname*****.jld2`
- **`verbose`:** the overview is printed by default; `verbose=false` prints nothing

#### Examples
```julia
# read simulation information from output `1` in current folder
julia> info = infodata(1) # filename="output_00001.jld2"

# read simulation information from output `420` in given folder (relative path to the current working folder)
julia> info = infodata(420, path="../MySimFolder/")

# or simply use
julia> info = infodata(420, "../MySimFolder/")



# get an overview of the returned field-names
julia> propertynames(info)

# a more detailed overview
julia> viewfields(info)
...
julia> viewallfields(info)
...
julia> namelist(info)
...
julia> makefile(info)
...
julia> timerfile(info)
...
julia> patchfile(info)
...
```

"""
function infodata(output::Int;
                    path::String="./",
                    fname = "output_",
                    datatype::Any=:nothing,
                    verbose::Bool=true)

    verbose = checkverbose(verbose)
    printtime("",verbose)

    filename = outputname(fname, output) * ".jld2"
    fpath    = checkpath(path, filename)


    # check if request exists
    entries = _merafile_entries(fpath)
    stored  = filter(in(entries), ["hydro", "particles", "clumps", "gravity", "rt", "sinks"])
    isempty(stored) && error("[Mera]: $fpath holds no data of a simulation")
    dtype = datatype == :nothing ? first(stored) : string(datatype)
    dtype in entries || error("[Mera]: $fpath holds no $dtype data, only: ", join(stored, ", "))
    if verbose println("Use datatype: ", dtype) end
    inflink = string(dtype) * "/info"
    
    # the structs of an older file are upgraded to the current ones
    dataobject = _read_merafile(f -> JLD2.load(f, inflink; typemap=_file_typemap), fpath)

    _renew_scales!(dataobject)

    printsimoverview(dataobject, verbose) # print overview on screen
    return dataobject
end

# Call `read(file)` for a Mera file. When the file is cut off or damaged, JLD2 stops with an error that
# does not name it, which does not help in a loop over many outputs.
function _read_merafile(read, file::AbstractString)
    isfile(file) || error("[Mera]: there is no file $file")
    try
        return read(file)
    catch err
        err isa Union{InterruptException,OutOfMemoryError} && rethrow()
        reason = first(eachsplit(sprint(showerror, err), '\n'))
        error("[Mera]: cannot read $file, it may be cut off or damaged ($reason)")
    end
end

# The names of what a Mera file holds: its data types, and "convertstat" when `convertdata` wrote it.
_merafile_entries(file::AbstractString) = _read_merafile(f -> jldopen(keys, f), file)
