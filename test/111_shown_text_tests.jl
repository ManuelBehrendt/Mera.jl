# 111_shown_text_tests.jl: names, formulas and tables are shown as they are written.
#
# Markdown reads what stands between two underscores as italics. Without code marks the name
# min_cells_per_patch loses two of its underscores, and a single underscore in the text joins with the
# next one, even with one inside of code marks. In a table a `|` ends the cell, also in a formula, and
# the rest of the row is lost. A line that begins with "1993)" starts a numbered list. "[M⊙/yr] (per bin)"
# is a link for Julia up to 1.11, which also builds the documentation, and it leads nowhere. All of this
# looks right in the source: in December 2026 about fifty places in the pages and help texts were shown wrong.
#
# Write a name in code marks, the norm of a vector in a table with \lvert and \rvert, a unit before a
# bracket without square brackets, and break the line elsewhere if it begins with a year.

using Markdown

# calls `f` with each run of text of parsed Markdown: a vector of strings, code, links and so on
_each_run(f, x) = nothing
_each_run(f, x::Union{Markdown.MD,Markdown.Admonition,Markdown.BlockQuote}) = foreach(c -> _each_run(f, c), x.content)
_each_run(f, x::Markdown.List) = foreach(item -> foreach(c -> _each_run(f, c), item), x.items)
_each_run(f, x::Markdown.Table) = foreach(row -> foreach(f, row), x.rows)
_each_run(f, x::Markdown.Paragraph) = f(x.content)
_each_run(f, x::Markdown.Header) = f(x.text)

_in_word(c) = isletter(c) || isdigit(c) || c == '_'

# places where italics start or end inside of a word, and code marks that are shown as text
function _cut_names(text)
    found = String[]
    _each_run(Markdown.parse(text)) do run
        run isa AbstractVector || return
        neighbour(i) = checkbounds(Bool, run, i) && run[i] isa AbstractString ? run[i] : ""
        for (i, piece) in enumerate(run)
            if piece isa Union{Markdown.Italic,Markdown.Bold}
                before, after = neighbour(i - 1), neighbour(i + 1)
                if (!isempty(before) && _in_word(last(before))) || (!isempty(after) && _in_word(first(after)))
                    push!(found, "italics inside of a word, after \"$(last(before, 40))\"")
                end
            elseif piece isa AbstractString && occursin('`', piece)
                push!(found, "a code mark in \"$(first(piece, 60))\"")
            end
        end
    end
    return found
end

# words in brackets that follow "[...]" after a space: a link up to Julia 1.11, plain text since 1.12.
# A real target is one word, maybe with a title, or begins with "@ref".
function _links_by_accident(text)
    found = String[]
    _each_run(Markdown.parse(text)) do run
        for piece in (run isa AbstractVector ? run : [run])
            if piece isa Markdown.Link && !occursin(r"^(@ref\b.*|\S*(\s+\"[^\"]*\")?)$"s, strip(piece.url))
                push!(found, "a link to \"$(first(piece.url, 40))\"")
            elseif piece isa AbstractString && occursin(r"\]\s+\(", piece)
                push!(found, "a link for Julia up to 1.11 in \"$(match(r".{0,30}\]\s+\(.{0,30}"s, piece).match)\"")
            end
        end
    end
    return found
end

# the rows of tables with more or fewer cells than their header, code blocks left out
function _uneven_rows(text)
    cells(line) = count('|', chopsuffix(chopprefix(strip(replace(line, "\\|" => "")), "|"), "|")) + 1
    is_rule(line) = occursin('|', line) && occursin(r"^[\s|:-]+$", line) && occursin('-', line)
    uneven = String[]
    lines = split(text, '\n')
    fence, width = nothing, 0                       # the open code block, the cells of the open table
    for (i, line) in enumerate(lines)
        mark = match(r"^\s*(`{3,})", line)
        if mark !== nothing
            fence = fence === nothing ? mark[1] : startswith(mark[1], fence) ? nothing : fence
        elseif fence === nothing
            if !occursin('|', line)
                width = 0
            elseif width == 0 && i < length(lines) && is_rule(lines[i+1])
                width = cells(line)
            elseif width > 0 && cells(line) != width
                push!(uneven, "a row with $(cells(line)) cells instead of $width: $(first(strip(line), 60))")
            end
        end
    end
    return uneven
end

# numbered lists that begin at a year or another high number, which stood in a sentence
_stray_lists(x) = String[]
_stray_lists(x::Union{Markdown.MD,Markdown.Admonition,Markdown.BlockQuote}) =
    reduce(vcat, _stray_lists.(x.content); init=String[])
function _stray_lists(x::Markdown.List)
    inside = String[w for item in x.items for part in item for w in _stray_lists(part)]
    return x.ordered > 20 ? push!(inside, "a list that begins at $(x.ordered)") : inside
end

_wrongly_shown(text) = vcat(_cut_names(text), _links_by_accident(text), _uneven_rows(text),
                            _stray_lists(Markdown.parse(text)))

@testset "names, formulas and tables are shown as they are written" begin
    @testset "the check itself" begin
        @test length(_cut_names("Only patches with min_cells_per_patch cells count.")) == 1
        @test length(_cut_names("the package OpenSSL_jll, or `JULIA_NUM_THREADS`")) >= 1
        @test isempty(_cut_names("Only patches with `min_cells_per_patch` cells count, _as before_."))
        for text in ("the rate [M⊙/yr] (mass per bin)", "a vector of [`ReportCard`] (or `:default`)", "the flux [0, 1]\n(a ratio)")
            @test length(_links_by_accident(text)) == 1
        end
        @test isempty(_links_by_accident("see [`profile`](@ref) (or [the page](@ref \"The Bins\")), [a](b.md \"title\"), `x[1] (a)`, in Msun (sum)"))
        table(row) = "| name | formula |\n|:--|--:|\n$row\n"
        @test isempty(_uneven_rows(table("| speed | ``\\lvert v\\rvert`` |")))
        @test length(_uneven_rows(table("| speed | ``|v|`` |"))) == 1
        @test isempty(_uneven_rows("```\n" * table("| speed | |v| |") * "```\n"))
        @test length(_stray_lists(Markdown.parse("It is a spline (de Boor\n1993) and so on."))) == 1
        @test isempty(_stray_lists(Markdown.parse("Two steps:\n1. read\n2. plot\n")))
    end

    @testset "help texts" begin
        wrong = String[]
        for mod in Base.Docs.modules
            Base.moduleroot(mod) === Mera || continue
            for (binding, texts) in Base.Docs.meta(mod), text in values(texts.docs)
                occursin("/src/dev/", replace(string(get(text.data, :path, "")), '\\' => '/')) && continue
                for w in _wrongly_shown(join(string.(text.text)))
                    push!(wrong, "$(binding.var): $w")
                end
            end
        end
        isempty(wrong) || @info "Help texts that are shown wrong:\n  " * join(wrong, "\n  ")
        @test isempty(wrong)
    end

    @testset "pages" begin
        root = normpath(joinpath(@__DIR__, "..", "docs", "src"))
        pages = !isdir(root) ? String[] :
            [joinpath(d, f) for (d, _, fs) in walkdir(root) for f in fs if endswith(f, ".md") && !occursin("_files", d)]
        if isempty(pages)
            @test_skip "docs/src not found (run from a full checkout)"
        else
            wrong = ["$(relpath(p, root)): $w" for p in pages
                     for w in _wrongly_shown(replace(read(p, String), "\r\n" => "\n"))]
            isempty(wrong) || @info "Places on the pages that are shown wrong:\n  " * join(wrong, "\n  ")
            @test isempty(wrong)
        end
    end
end
