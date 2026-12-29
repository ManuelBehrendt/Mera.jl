# ============================================================================
# 30_doc_codeblocks.jl: the ```julia blocks in docs/src
# ============================================================================
# Most examples need simulation data, so nothing runs them on CI. What can be checked without data,
# on every Julia version:
#   * each block is valid Julia
#   * each Mera function that it calls exists and takes the keywords that it gets
#   * each function comes from Julia, from Mera or from a package that the page loads
#   * no page shows HTML code in its text
#
# REPL transcripts (`julia>`), lists of methods, and lines for the package manager, the help or the
# shell (`] add Mera`, `?projection`) are not Julia code and are left out. So is a block that needs its
# `...` filled in before it is valid.

# the errors in what `Meta.parseall` returns; it reports them as part of the result and throws nothing
_syntax_errors(ex) = [a for a in ex.args if a isa Expr && a.head in (:error, :incomplete)]

# lines for the package manager, the help and the shell
const _OTHER_PROMPTS = r"^ *(\] *(add|activate|generate|instantiate|precompile|resolve|status|st|test|up|update|dev|rm)\b|\?\w|pkg>|shell>).*$"m

# the ```julia blocks of a page: (first line, expression)
function _julia_blocks(path)
    blocks = Tuple{String,Expr}[]
    for m in eachmatch(r"^( *)```julia[^\n]*\n(.*?)^\1```"ms, replace(read(path, String), "\r\n" => "\n"))
        code = replace(String(m.captures[2]), _OTHER_PROMPTS => "")
        (occursin("julia>", code) || occursin(r"^# \d+ methods? for generic function", code)) && continue
        ex = Meta.parseall(code)
        occursin("...", code) && !isempty(_syntax_errors(ex)) && continue
        push!(blocks, (first(split(strip(code), '\n')), ex))
    end
    return blocks
end

const _DOC_ROOT = normpath(joinpath(@__DIR__, "..", "docs", "src"))
const _DOC_PAGES = !isdir(_DOC_ROOT) ? String[] :
    [joinpath(d, f) for (d, _, fs) in walkdir(_DOC_ROOT) for f in fs if endswith(f, ".md") && !occursin("_files", d)]
const _DOC_BLOCKS = [(relpath(p, _DOC_ROOT), line, ex) for p in _DOC_PAGES for (line, ex) in _julia_blocks(p)]

@testset "Documentation julia code blocks parse" begin
    if isempty(_DOC_BLOCKS)
        @test_skip "docs/src not found (run from a full checkout)"
    else
        # the check itself: this test once could not fail
        @test isempty(_syntax_errors(Meta.parseall("a = [1, 2]")))
        @test length(_syntax_errors(Meta.parseall("a = [1, 2"))) == 1
        @test length(_syntax_errors(Meta.parseall("f(a b)"))) == 1

        failures = [(page, line) for (page, line, ex) in _DOC_BLOCKS if !isempty(_syntax_errors(ex))]
        @info "Documentation: $(length(_DOC_BLOCKS)) julia blocks in docs/src"
        isempty(failures) || @warn "Blocks that are no valid Julia" failures
        @test isempty(failures)
    end
end

# ============================================================================
# The Mera functions in the blocks exist and take the keywords given to them
# ============================================================================
# A renamed function or a slip in a keyword stays in the documentation unnoticed otherwise.

# a function or a type with constructors, not a `Union`
_callable(x) = x isa Function || (x isa Type && Base.unwrap_unionall(x) isa DataType)

# the keywords of all methods of `f`, and whether a method passes others on (`kwargs...`)
function _accepted_keywords(f)
    all_names = string.(unique(reduce(vcat, Base.kwarg_decl.(methods(f)); init=Symbol[])))
    return Set(Symbol.(filter(!endswith("..."), all_names))), any(endswith("..."), all_names)
end

# every keyword of any function in `mod` and the modules inside of it
function _all_keywords(mod::Module, found=Set{Symbol}())
    for n in names(mod; all=true)
        isdefined(mod, n) || continue
        x = getfield(mod, n)
        if x isa Module
            x !== mod && parentmodule(x) === mod && _all_keywords(x, found)
        elseif _callable(x) && parentmodule(x) === mod
            union!(found, first(_accepted_keywords(x)))
        end
    end
    return found
end

const _KNOWN_KEYWORDS = union(_all_keywords(Mera), fieldnames(ArgumentsType),
                              (:ncols,))       # of `render(rep, :plot)`, which is defined with Makie only

# the names that the code itself defines: a function or variable of the reader's own
function _own_names!(own, ex)
    ex isa Expr || return own
    if ex.head in (:(=), :function) && !isempty(ex.args)
        target = ex.args[1]
        target isa Expr && target.head === :call && (target = target.args[1])
        target isa Symbol && push!(own, target)
    end
    foreach(a -> _own_names!(own, a), ex.args)
    return own
end

# the keywords of a call, written before or after the semicolon
function _given_keywords(call)
    given = Symbol[]
    for a in call.args[2:end]
        parts = a isa Expr && a.head === :parameters ? a.args : (a,)
        for p in parts
            p isa Expr && p.head === :kw && p.args[1] isa Symbol && push!(given, p.args[1])
        end
    end
    return given
end

# what is wrong with the calls of Mera functions in `ex`
function _wrong_calls!(wrong, ex, own)
    ex isa Expr || return wrong
    if ex.head === :call
        callee = ex.args[1]
        qualified = callee isa Expr && callee.head === :. && callee.args[1] === :Mera && callee.args[2] isa QuoteNode
        name = qualified ? callee.args[2].value : callee
        if name isa Symbol && (qualified || !(name in own))
            f = isdefined(Mera, name) ? getfield(Mera, name) : nothing
            if f === nothing
                qualified && push!(wrong, "Mera.$name does not exist")
            elseif _callable(f) && parentmodule(f) === Mera
                qualified || name in names(Mera) || push!(wrong, "$name is not exported")
                accepted, passes_on = _accepted_keywords(f)
                f === ArgumentsType && union!(accepted, fieldnames(f))
                for k in _given_keywords(ex)
                    k in accepted || (passes_on && k in _KNOWN_KEYWORDS) || push!(wrong, "$name has no keyword $k")
                end
            end
        end
    end
    foreach(a -> _wrong_calls!(wrong, a, own), ex.args)
    return wrong
end

@testset "Mera functions in the documentation exist and take their keywords" begin
    probe = Meta.parseall("gethydro(info; lmaxx=3); projection(gas, :sd; pxsise=[1, :pc]); Mera.nonsense(1); prepranges(a); sphere(1, centre=[:bc])")
    @test length(_wrong_calls!(String[], probe, Set{Symbol}())) == 5

    # names defined in one block of a page are used in the next ones
    own = Dict{String,Set{Symbol}}()
    foreach(((page, _, ex),) -> _own_names!(get!(Set{Symbol}, own, page), ex), _DOC_BLOCKS)
    wrong = unique("$page: $w" for (page, _, ex) in _DOC_BLOCKS for w in _wrong_calls!(String[], ex, own[page]))
    isempty(wrong) || @warn "Calls in the documentation that cannot work" wrong
    @test isempty(wrong)
end

# ============================================================================
# Each function comes from somewhere
# ============================================================================
# `using Mera` does not bring `select` or `mean` to the reader, though Mera uses their packages itself, and
# a script does not have `versioninfo`, which the REPL loads. A page may load a package that is not
# known here, such as CairoMakie. A name that nobody here defines may then come from that package.

import InteractiveUtils

const _KNOWN_PACKAGES = Dict(nameof(m) => m for m in
    (Base.Threads, InteractiveUtils, Mera, Mera.CodecZlib, Mera.Dates, Mera.IndexedTables, Mera.LinearAlgebra,
     Mera.Pkg, Mera.Printf, Mera.Random, Mera.Statistics))

# the functions called without the name of a module, also as `f.(x)`
function _called_names!(called, ex)
    ex isa Expr || return called
    is_broadcast = ex.head === :. && length(ex.args) == 2 && Meta.isexpr(ex.args[2], :tuple)
    (ex.head === :call || is_broadcast) && ex.args[1] isa Symbol && push!(called, ex.args[1])
    foreach(a -> _called_names!(called, a), ex.args)
    return called
end

# the modules loaded with `using` or `import`; of `Mera.Dates` the last part. The functions for tables come from
# `Mera.IndexedTables` only: the package IndexedTables does not know Mera's tables.
function _loaded_modules!(loaded, ex)
    ex isa Expr || return loaded
    if ex.head in (:using, :import)
        for a in ex.args
            path = Meta.isexpr(a, :(:)) ? a.args[1] : a
            Meta.isexpr(path, :.) && path.args != [:IndexedTables] && push!(loaded, last(path.args))
        end
    end
    foreach(a -> _loaded_modules!(loaded, a), ex.args)
    return loaded
end

# the arguments of the functions in the code, also of `x -> ...` and `do x`
function _arguments!(found, ex)
    ex isa Expr || return found
    if ex.head in (:function, :->) || (ex.head === :(=) && Meta.isexpr(ex.args[1], :call))
        _plain_names!(found, ex.args[1])
    end
    foreach(a -> _arguments!(found, a), ex.args)
    return found
end
_plain_names!(found, x) = x isa Symbol ? push!(found, x) : found
function _plain_names!(found, ex::Expr)
    parts = ex.head in (:kw, :(::), :...) ? ex.args[1:1] : ex.head in (:call, :tuple, :parameters, :where) ? ex.args : []
    foreach(a -> _plain_names!(found, a), parts)
    return found
end

# the calls in the blocks of one page that a reader cannot repeat
function _calls_from_nowhere(blocks)
    called, loaded, own = Set{Symbol}(), Set([:Mera]), Set{Symbol}()
    for ex in blocks
        _called_names!(called, ex); _loaded_modules!(loaded, ex); _own_names!(own, ex); _arguments!(own, ex)
    end
    :DataFrames in loaded && push!(loaded, :IndexedTables)       # it has a `select` and a `groupby` as well
    wrong = String[]
    for name in sort!(collect(setdiff(called, own)))
        (Base.isoperator(name) || Base.isexported(Base, name) || Base.isexported(Core, name)) && continue
        homes = sort!([package for (package, m) in _KNOWN_PACKAGES if Base.isexported(m, name)])
        if isempty(homes)
            loaded ⊆ keys(_KNOWN_PACKAGES) && push!(wrong, "nobody defines $name")
        elseif isdisjoint(homes, loaded)
            home = first(homes)
            push!(wrong, "$name needs `using $(home === :IndexedTables ? "Mera.IndexedTables" : home)`")
        end
    end
    return wrong
end

@testset "each function in the documentation comes from somewhere" begin
    probe = """
        using Mera, Mera.Statistics
        select(gas.data, :rho); mean(x); norm.(v); Mera.select(t, :a); sum(x) .+ 1
        apply(func, x; scale=1) = scale(func(x)); apply(value -> value(1), gas)
        """
    @test _calls_from_nowhere([Meta.parseall(probe)]) == ["norm needs `using LinearAlgebra`", "select needs `using Mera.IndexedTables`"]
    @test _calls_from_nowhere([Meta.parseall("using IndexedTables; select(t, :rho)")]) == ["select needs `using Mera.IndexedTables`"]
    @test _calls_from_nowhere([Meta.parseall("heatmap(m)")]) == ["nobody defines heatmap"]
    @test isempty(_calls_from_nowhere([Meta.parseall("using CairoMakie; heatmap(m)")]))

    wrong = ["$page: $w" for page in unique(first.(_DOC_BLOCKS))
             for w in _calls_from_nowhere([ex for (p, _, ex) in _DOC_BLOCKS if p == page])]
    isempty(wrong) || @warn "Calls in the documentation that a reader cannot repeat" wrong
    @test isempty(wrong)
end

# ============================================================================
# HTML in the text of a page
# ============================================================================
# Documenter prints it as it is written, so the reader sees `<div class="alert">`. A box is written as
# `!!! note`, real HTML goes into a `@raw html` block.

const _HTML_TAG = r"</?(a|b|br|center|details|div|font|h[1-6]|i|img|p|span|sub|summary|sup|table|td|tr)\b[^>\n]*>"
_html_tags(page) = [m.match for m in eachmatch(_HTML_TAG, replace(page, r"^( *)(`{3,}).*?^\1\2"ms => "", r"`[^`\n]*`" => ""))]

@testset "no HTML code in the text of the pages" begin
    @test _html_tags("a <b>word</b>, `<b>`\n```@raw html\n<div>\n```\n") == ["<b>", "</b>"]
    found = [(relpath(p, _DOC_ROOT), tag) for p in _DOC_PAGES for tag in unique(_html_tags(read(p, String)))]
    isempty(found) || @warn "HTML code that a page shows as text" found
    @test isempty(found)
end
