# The exported functions of Mera with the defaults of their keywords, read from the source code.
#
# Two things use this file. docs/make.jl writes docs/src/llms-functions.txt with it, the list in
# which an AI assistant looks a function up before it writes a call. test/104_documented_defaults_tests.jl
# compares the defaults that the docstrings name with those of the code. So neither can go stale.
#
# To write the list by hand, from the repository root:
#
#     julia --project=. docs/function_index.jl [file]

module FunctionIndex

using Mera

const ROOT = normpath(pkgdir(Mera))
relative(path) = relpath(normpath(path), ROOT)
is_private(path) = startswith(path, joinpath("src", "dev"))      # git ignores src/dev, it never ships

# --- the source code ------------------------------------------------------------------------------

const REQUIRED = :__required__      # stands for the default of a keyword that has none

"One definition of a function: its arguments as written in the source."
struct Definition
    positional::Vector{Any}
    keywords::Vector{Pair{Symbol,Any}}      # name => default
    file::String
    line::Int
end

"Every function definition in src/ and ext/, by the name of the function."
function definitions()
    found = Dict{Symbol,Vector{Definition}}()
    for top in ("src", "ext"), (dir, _, files) in walkdir(joinpath(ROOT, top)), f in sort(files)
        path = joinpath(dir, f)
        (endswith(f, ".jl") && !is_private(relative(path))) || continue
        collect_definitions!(found, Meta.parseall(read(path, String); filename=path), relative(path), 1)
    end
    return found
end

# Where a definition can stand; function bodies are not searched.
const CONTAINERS = (:toplevel, :module, :block, :macrocall, :if, :elseif, :let, :const, :global)

# Returns the line reached: the parser notes lines beside the expressions, not in them.
function collect_definitions!(found, e, file, line)
    e isa Expr || return line
    if e.head in (:function, :(=))
        call = without_return_type(e.args[1])
        if call isa Expr && call.head === :call && (name = function_name(call.args[1])) !== nothing
            push!(get!(found, name, Definition[]), Definition(split_arguments(call)..., file, line))
        end
    elseif e.head in CONTAINERS
        for a in e.args
            line = a isa LineNumberNode ? a.line : collect_definitions!(found, a, file, line)
        end
    end
    return line
end

without_return_type(e) = e isa Expr && e.head in (:where, :(::)) ? without_return_type(e.args[1]) : e

function_name(f) = f isa Symbol ? f :
                   f isa Expr && f.head === :. && f.args[1] === :Mera ? f.args[2].value : nothing

"The positional arguments of a call, and its keywords as `name => default`."
function split_arguments(call)
    args = call.args[2:end]
    has_keywords = !isempty(args) && args[1] isa Expr && args[1].head === :parameters
    keywords = has_keywords ? popfirst!(args).args : []
    return args, Pair{Symbol,Any}[argument_name(k) => default_of(k) for k in keywords]
end

default_of(a) = a isa Expr && a.head === :kw ? a.args[2] : REQUIRED

argument_name(a::Symbol) = a
function argument_name(a::Expr)
    a.head === :(::) && length(a.args) == 1 && return :_                          # `::Type`
    a.head === :macrocall && return argument_name(a.args[end])                    # `@nospecialize(x)`
    a.head === :... && return Symbol(argument_name(a.args[1]), "...")
    return argument_name(a.args[1])                                               # `x::Type`, `x=1`
end

argument_type(a) = a isa Expr && a.head === :kw   ? argument_type(a.args[1]) :
                   a isa Expr && a.head === :(::) ? string(a.args[end]) : "Any"

is_splat(name) = endswith(string(name), "...")

# --- the docstrings -------------------------------------------------------------------------------

struct Docstring
    text::String
    file::String
    line::Int       # the definition it documents follows this line
end

"The docstrings of one name, in the order in which Mera defines them."
function docstrings(name::Symbol)
    multi = get(Base.Docs.meta(Mera), Base.Docs.Binding(Mera, name), nothing)
    multi === nothing && return Docstring[]
    docs = [Docstring(join(string.(d.text)), relative(d.data[:path]), d.data[:linenumber])
            for d in (multi.docs[signature] for signature in multi.order)]
    return filter(d -> !is_private(d.file), docs)
end

"The indented calling forms at the top of a docstring, and the description below them."
function split_docstring(text)
    lines = split(strip(text, '\n'), '\n')
    n = something(findfirst(l -> !isempty(strip(l)) && !startswith(l, "    "), lines), length(lines) + 1)
    return join(lines[1:n-1], '\n'), strip(join(lines[n:end], '\n'))
end

"The calling forms `name(...)` in the top part of a docstring, each with what it returns, if it says so."
function calling_forms(top, name)
    forms = Tuple{String,String}[]
    for m in eachmatch(Regex("(?<![\\w.!])\\Q$name\\E\\("), top)
        rest = SubString(top, m.offset)
        stop = closing_parenthesis(rest)
        stop === nothing && continue
        returns = match(r"^\s*->\s*([^\n#]+)", SubString(rest, nextind(rest, stop)))
        push!(forms, (rest[1:stop], returns === nothing ? "" : String(strip(returns.captures[1]))))
    end
    return forms
end

function closing_parenthesis(text)
    depth = 0
    for (i, c) in pairs(text)
        depth += (c == '(') - (c == ')')
        c == ')' && depth == 0 && return i
    end
    return nothing
end

"A calling form such as `f(x [, y]; k=1, <view keywords>, …)` as an expression, or `nothing` if it is none."
function parse_form(form)
    code = replace(form, r"\[\s*,\s*([^\]]+)\]" => s", \1", r"<[^>]*>|…|(?<!\w)\.\.\." => "")
    code = replace(code, r",(\s*,)+" => ",", r";\s*," => ";", r"[,;]\s*\)" => ")")      # what the placeholders leave
    e = Meta.parse(code; raise=false)
    return e isa Expr && e.head === :call ? e : nothing
end

"""
The keywords a docstring names, as `name => default`: those in its calling forms, and the list items
written `name::Type = default` or `name = default`. An item without spaces, such as `mode=:crop`,
shows a use and not the default.
"""
function documented_keywords(name, text)
    top, description = split_docstring(text)
    calls = filter(!isnothing, [parse_form(form) for (form, _) in calling_forms(top, name)])
    for item in eachmatch(r"^\s*[-*] +(`[^`\n]+`(?:, *`[^`\n]+`)*)"m, description),
        code in eachmatch(r"`([^`]+)`", item.captures[1])
        occursin(r"::.*=| = ", code.captures[1]) || continue
        e = Meta.parse("f(; $(code.captures[1]))"; raise=false)
        e isa Expr && e.head === :call && push!(calls, e)
    end
    return [k => d for call in calls for (k, d) in last(split_arguments(call)) if !is_splat(k)]
end

"""
Give every definition of a function to the docstring that describes it best. A definition for several kinds of data,
such as `f(data::_Projected)`, goes to the docstring of each kind.
"""
function share_out(defs, docs)
    documented = map(docs) do d
        following = filter(x -> x.file == d.file && x.line >= d.line, defs)
        isempty(following) ? String[] : argument_type.(argmin(x -> x.line, following).positional)
    end
    shares = [Definition[] for _ in docs]
    for x in defs
        types = argument_type.(x.positional)
        # the same arguments, then the same types at the same place, then the docstring above it
        fit(i) = (types == documented[i], count(splat(==), zip(types, documented[i])),
                  docs[i].file == x.file && docs[i].line <= x.line, docs[i].line)
        for choice in docstrings_by_kind(types, documented)
            push!(shares[argmax(fit, choice)], x)
        end
    end
    return shares
end

# The docstrings to choose from: all of them, or for a definition for several kinds of data those of each kind.
# A union with a docstring of its own counts as one kind.
function docstrings_by_kind(types, documented)
    every = eachindex(documented)
    kinds = isempty(types) ? Any : written_type(first(types))
    kind_of(i) = isempty(documented[i]) ? "" : first(documented[i])
    (kinds isa Union && first(types) ∉ kind_of.(every)) || return [every]
    parts = filter(i -> !isempty(documented[i]) && written_type(kind_of(i)) <: kinds, every)
    isempty(parts) && return [every]
    return [filter(i -> kind_of(i) == kind, parts) for kind in unique(kind_of.(parts))]
end

"The type that is written as `text` in the source, or `Any` if it is a parameter of the method."
written_type(text) = try Core.eval(Mera, Meta.parse(text)) catch; Any end

# --- the check: do the docstrings name the defaults of the code? ----------------------------------

"The value of a default, or `missing` where it depends on an argument, as in `lmax=info.levelmax`."
function value_of(default)
    value = try Core.eval(Mera, default) catch; missing end
    value isa Union{Function,IO} && return missing          # `data_center=center`, `io=stdout`
    # `[:mass, missing]` is a weight without a unit, the docstrings write `[:mass]`
    return value isa Vector && !all(ismissing, value) ? collect(skipmissing(value)) : value
end

"What a user of Mera can call: the exported functions, and types built by hand such as `Above(:T, 1e4)`."
function documented_calls()
    is_call(n) = getfield(Mera, n) isa Function ? !isempty(docstrings(n)) :
                 any(d -> !isempty(calling_forms(first(split_docstring(d.text)), n)), docstrings(n))
    return sort!([n for n in names(Mera) if n !== :Mera && is_call(n)]; by = n -> lowercase(string(n)))
end

"""
Compare every default that a docstring names with the code. Returns the number of defaults compared and
the wrong ones as text.
"""
function check_documented_defaults()
    code, compared, wrong = definitions(), 0, String[]
    for name in documented_calls()
        docs = docstrings(name)
        for (doc, defs) in zip(docs, share_out(get(code, name, Definition[]), docs)),
            (keyword, default) in documented_keywords(name, doc.text)

            in_code = [d for x in defs for (k, d) in x.keywords if k === keyword && d !== REQUIRED]
            written, actual = value_of(default), value_of.(in_code)
            (ismissing(written) || isempty(actual) || any(ismissing, actual)) && continue
            compared += 1
            default in in_code || any(isequal(written), actual) ||
                push!(wrong, "$name: `$keyword` is $(join(unique(repr.(actual)), " or ")), the docstring says $(repr(written))")
        end
    end
    return compared, unique(wrong)
end

# --- the list -------------------------------------------------------------------------------------

const HEADER = """
# Mera.jl $(pkgversion(Mera)): every exported function, and the defaults of its keywords

Written by docs/function_index.jl from the source code. Look a function up here before you call it.
An entry gives the calling forms with the keywords that must be given, what the function does, the
defaults of the other keywords, and under "optional" those that have no effect unless they are given.
The full docstring is `?name` in Julia; the rules and the traps are in llms.txt.

- `unit`, `xunit`, `vunit`, ... `=:standard` means code units. `range_unit`, `center_unit`, `fov_unit`,
  `depth_unit` `=:standard` means fractions of the box, 0 to 1.
- `center=[0.0, 0.0, 0.0]` is the box corner, `center=[:bc]` the box centre.
- `split=true (PartDataType: false)` means: another default if the first argument has that type.
- Many functions take these, so they are left out below: `verbose=true` and `show_progress=true` print,
  `max_threads=Threads.nthreads()` limits the threads, `mask` takes one Bool per row, `myargs` takes an
  `ArgumentsType` that bundles common keywords.

After the functions come those for tables, the quantities of `getvar`, those of `projection`, and the units.
"""

# The keywords the header explains. `verbose` is listed where a function is silent by default.
is_explained(keyword, default) =
    keyword in ("mask", "myargs") || (keyword == "verbose" && default != "false") ||
    "$keyword=$default" in ("show_progress=true", "max_threads=Threads.nthreads()")

# Defaults that stand for "not given"; `:__same__` is that of a unit which follows another one.
const NOT_GIVEN = ("", "nothing", "missing", "[missing, missing]", "[missing, missing, missing]", ":__same__")

"A default as text; a constant of Mera is shown by its value."
function default_text(default)
    default === REQUIRED && return ""
    default isa Union{String,QuoteNode} && return repr(default isa QuoteNode ? default.value : default)
    if default isa Symbol && isdefined(Mera, default)
        value = getfield(Mera, default)
        value isa Union{Number,String,Vector} && return repr(value)
        value isa Type && return string(nameof(value))
    end
    return string(default)
end

"""
The keywords of one entry: `name=default` for those with a default, the names of the optional ones, and
whether there may be more, because the function hands `kwargs...` on and its docstring says so too.
"""
function keyword_lists(name, doc, defs)
    uses = [(keyword=string(k), default=default_text(d), type=first_type(x), required=d === REQUIRED)
            for x in defs for (k, d) in x.keywords]
    if any(u -> is_splat(u.keyword), uses)     # the code does not name those keywords here, the docstring does
        known = Set(u.keyword for u in uses)
        append!(uses, [(keyword=string(k), default=default_text(d), type="", required=false)
                       for (k, d) in documented_keywords(name, doc.text) if string(k) ∉ known])
    end
    set, optional = String[], String[]
    for keyword in unique(u.keyword for u in uses)
        (is_splat(keyword) || startswith(keyword, "_")) && continue
        mine = filter(u -> u.keyword == keyword, uses)
        all(u -> u.required, mine) && continue                               # shown in the calling form
        different = unique(u -> u.default, filter(u -> u.default ∉ NOT_GIVEN, mine))
        if isempty(different)
            is_explained(keyword, "") || push!(optional, keyword)
        elseif !is_explained(keyword, first(different).default)
            push!(set, string(keyword, "=", first(different).default, exceptions(different[2:end])))
        end
    end
    complete_in_code = any(x -> !isempty(x.keywords) && !any(is_splat ∘ first, x.keywords), defs)
    complete_in_docs = !any(((form, _),) -> occursin(r"\.\.\.|…|<", form),
                            calling_forms(first(split_docstring(doc.text)), name))
    return set, optional, !(complete_in_code || complete_in_docs)
end

first_type(x::Definition) = isempty(x.positional) ? "" : argument_type(first(x.positional))

# ` (PartDataType: false)`, the defaults for other types of the first argument
exceptions(uses) = isempty(uses) ? "" :
    string(" (", join((isempty(u.type) ? u.default : "$(u.type): $(u.default)" for u in uses), ", "), ")")

"The calling forms of one entry, with the keywords that must be given."
function form_texts(name, doc, defs)
    startswith(string(name), "@") && return [String(strip(first(split(doc.text, '\n'; keepempty=false))))]
    required = Set(k for x in defs for (k, d) in x.keywords if d === REQUIRED && !is_splat(k))
    forms = calling_forms(first(split_docstring(doc.text)), name)
    if isempty(forms)       # the docstring shows none: take them from the code
        return unique(call_text(string(name, "(", join(argument_text.(x.positional), ", ")),
                                [k for (k, d) in x.keywords if d === REQUIRED && !is_splat(k)], "") for x in defs)
    end
    return unique(map(forms) do (form, returns)
        call = parse_form(form)
        needed = call === nothing ? Symbol[] : [k for (k, d) in last(split_arguments(call)) if d === REQUIRED && k in required]
        call_text(positional_part(form), needed, returns)
    end)
end

call_text(start, needed, returns) =
    string(start, isempty(needed) ? "" : "; " * join(needed, ", "), ")", isempty(returns) ? "" : " -> " * returns)

argument_text(a) = a isa Expr && a.head === :kw ? string(argument_name(a), "=", default_text(a.args[2])) :
                   string(argument_name(a))

# `f(x, y` of `f(x, y; k=1)`
function positional_part(form)
    depth, stop = 0, lastindex(form)
    for (i, c) in pairs(form)
        depth += (c in "([{") - (c in ")]}")
        c == ';' && depth == 1 && (stop = i; break)
    end
    return replace(rstrip(form[1:prevind(form, stop)], [' ', ',', '\n']), r"\s+" => " ")
end

"The first sentence of a description, without Markdown."
function first_sentence(description)
    startswith(description, "#") && (description = lstrip(first(split(description, '\n')), ['#', ' ']))
    paragraph = first(split(first(split(description, "```")), "\n\n"))
    paragraph = replace(paragraph, r"\[([^\]]+)\]\([^)]*\)" => s"\1", "**" => "", r"\s+" => " ")
    m = match(r"^.+?(?<!e\.g|i\.e|.vs|.cf|etc)\.(?= [A-Z`(]|$)", paragraph)
    return strip(m === nothing ? paragraph : m.match)
end

"Write the list to `file`; returns the number of names in it."
function write_index(file)
    code, calls = definitions(), documented_calls()
    open(file, "w") do io
        println(io, HEADER)
        for name in calls
            docs = docstrings(name)
            for (doc, defs) in zip(docs, share_out(get(code, name, Definition[]), docs))
                write_entry(io, name, doc, defs)
            end
        end
        println(io, "\n## The functions for tables such as gas.data, after `using Mera.IndexedTables`\n")
        foreach(text -> write_table_function(io, text), table_docstrings())
        println(io, "\n## The quantities of getvar, printed by getvar()\n\n", printed(getvar))
        println(io, "\n## The quantities of projection, printed by projection()\n\n", printed(projection))
        println(io, "\n## The units, printed by viewfields(info.scale)\n\n", join(propertynames(Mera.ScalesType003()), ", "),
                "\n\n:SI and :cgs stand for the unit of each quantity in that system: getvar(gas, :rho, :SI) is in kg/m³.")
    end
    return length(calls)
end

"The docstrings of the functions for tables, by name: the exported ones, and those of Base such as `filter`."
function table_docstrings()
    tables = Mera.IndexedTables
    docs = [(name=string(binding.var), text=join(string.(multi.docs[signature].text)))
            for (binding, multi) in Base.Docs.meta(tables) for signature in multi.order
            if Base.isexported(tables, binding.var) || Base.isexported(Base, binding.var)]
    return [d.text for d in sort!(docs; by = d -> d.name)]
end

# Their calling forms are examples with a comment, so they are shown as they are.
function write_table_function(io, text)
    forms, description = split_docstring(text)
    foreach(line -> println(io, strip(line)), Iterators.filter(!isempty, split(forms, '\n')))
    println(io, "  ", first_sentence(description))
end

"What `f()` prints."
function printed(f)
    path, io = mktemp()
    redirect_stdout(f, io)
    close(io)
    return strip(read(path, String))
end

function write_entry(io, name, doc, defs)
    set, optional, more = keyword_lists(name, doc, defs)
    sentence = first_sentence(last(split_docstring(doc.text)))
    println(io, join(form_texts(name, doc, defs), " | "))
    isempty(sentence) || println(io, "  ", sentence)
    isempty(set)      || println(io, "  defaults: ", join(set, ", "))
    isempty(optional) || println(io, "  optional: ", join(optional, ", "))
    more              && println(io, "  more keywords: ?", name)
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    let file = isempty(ARGS) ? joinpath(@__DIR__, "src", "llms-functions.txt") : ARGS[1]
        println("wrote ", file, ": ", FunctionIndex.write_index(file), " names")
    end
end
