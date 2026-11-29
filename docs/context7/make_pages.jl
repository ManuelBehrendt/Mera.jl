# Writes the documentation pages without their printed output into docs/context7/pages/,
# for Context7.
#
# A quarter of docs/src is output that the notebooks printed: banners, tables, logs. It teaches
# an assistant nothing and pushed Mera over Context7's size limit for refreshing. This keeps the
# text and every code block, and drops output blocks, raw HTML, Documenter's @docs placeholders
# (api_reference.md holds the docstrings), images, lines marked `# hide` and the print statements
# with which the notebooks report their results.
#
# Run it whenever docs/src changes, from the repository root, and commit the result:
#
#     julia docs/context7/make_pages.jl
#
# An optional argument writes elsewhere; the docs workflow uses it to check that the committed
# pages are current. Needs no packages.

const ROOT   = normpath(joinpath(@__DIR__, "..", ".."))
const SRC    = joinpath(ROOT, "docs", "src")
const OUTDIR = isempty(ARGS) ? joinpath(@__DIR__, "pages") : ARGS[1]
const SITE   = "https://manuelbehrendt.github.io/Mera.jl/stable/"

# pages that are not about Mera, or only for its maintainers
const SKIP_DIRS  = ["assets", "quickreference", "benchmarks"]
const SKIP_FILES = ["testing_guide.md", "07_2_multi_RAMSES_Restart.md"]
# Loading, first inspection and subregions work the same for every data type, and the hydro pages
# show it. Leaving the other types out keeps Mera under Context7's size limit for refreshing.
const SKIP_PATTERN = r"^0[123]_(gravity|particles|clumps|sinks|rt)_"

# code blocks that are kept, and the language they are written out as
const KEEP = Dict("julia" => "julia", "@example" => "julia", "@repl" => "julia", "@setup" => "julia",
                  "bash" => "bash", "sh" => "bash", "shell" => "bash", "toml" => "toml",
                  "python" => "python", "json" => "json", "math" => "math")

function block_language(info)
    word = first(split(strip(info) * " ", ' '))
    word = first(split(word, ';'))
    return get(KEEP, word, nothing)
end

# How far a line opens parentheses, not counting those inside strings.
function paren_depth(line)
    depth, instring, escaped = 0, false, false
    for c in line
        if escaped
            escaped = false
        elseif c == '\\'
            escaped = instring
        elseif c == '"'
            instring = !instring
        elseif !instring
            depth += (c == '(') - (c == ')')
        end
    end
    return depth
end

# Drops print statements that stand on their own, also those that run over several lines; inside
# a loop or a function they are often the point and stay. They show what a notebook
# printed, which the docs site shows anyway.
function drop_prints(body)
    kept = String[]
    i = 1
    while i <= length(body)
        if occursin(r"^(println|print|@printf)\(", body[i])
            depth = paren_depth(body[i])
            while depth > 0 && i < length(body)
                i += 1
                depth += paren_depth(body[i])
            end
        else
            push!(kept, body[i])
        end
        i += 1
    end
    return kept
end

function strip_page(text)
    io = IOBuffer()
    lines = split(text, '\n')
    i = 1
    while i <= length(lines)
        line = lines[i]
        if startswith(line, "```")
            lang = block_language(line[4:end])
            j = i + 1
            while j <= length(lines) && !startswith(lines[j], "```")
                j += 1
            end
            if lang !== nothing
                body = filter(l -> !endswith(rstrip(l), "# hide"), lines[i+1:j-1])
                lang == "julia" && (body = drop_prints(body))
                isempty(body) || println(io, "```", lang, "\n", join(body, '\n'), "\n```")
            end
            i = j + 1
        elseif startswith(lstrip(line), "![")
            i += 1                              # images point to files Context7 does not show
        else
            println(io, line)
            i += 1
        end
    end
    # the dropped blocks leave runs of empty lines behind
    return replace(String(take!(io)), r"\n{3,}" => "\n\n")
end

# Only tracked files: a working copy can hold pages of another branch or private notes.
function pages()
    tracked = readlines(`git -C $ROOT ls-files -- docs/src`)
    found = String[]
    for path in tracked
        page = relpath(joinpath(ROOT, path), SRC)
        f = basename(page)
        (endswith(f, ".md") || f == "llms.txt") || continue
        (f in SKIP_FILES || occursin(SKIP_PATTERN, f)) && continue
        any(d -> startswith(page, d * "/"), SKIP_DIRS) && continue
        push!(found, page)
    end
    return sort!(found)
end

function main()
    rm(OUTDIR; force=true, recursive=true)
    written = 0
    for page in pages()
        text = read(joinpath(SRC, page), String)
        out = joinpath(OUTDIR, page)
        mkpath(dirname(out))
        if endswith(page, ".md")
            url = SITE * replace(page, r"(index)?\.md$" => "")
            text = strip_page(text) * "\nOnline with figures and output: " * url * "\n"
        end
        write(out, text)
        written += 1
    end
    println("wrote ", written, " pages to ", OUTDIR)
end

main()
