# Writes the gallery recipes as plain Markdown into docs/context7/gallery/, for Context7.
#
# The recipes live as notebooks in the Notebooks repository, which Context7 does not read
# (and should not: its old talk notebooks use an outdated API). This copies the recipes
# listed on docs/src/gallery.md, as published there on GitHub: text cells as they are, code
# cells as Julia blocks, no outputs and no images.
#
# Run it when a recipe is added or changed, from the repository root, and commit the result:
#
#     julia --project=. docs/context7/make_gallery.jl

using Downloads
using JSON3

const ROOT    = normpath(joinpath(@__DIR__, "..", ".."))
const GALLERY = joinpath(ROOT, "docs", "src", "gallery.md")
const OUTDIR  = joinpath(@__DIR__, "gallery")
const TREE    = "https://github.com/ManuelBehrendt/Notebooks/tree/master/Mera-Docs/version_1.1/gallery/"
const RAW     = "https://raw.githubusercontent.com/ManuelBehrendt/Notebooks/master/Mera-Docs/version_1.1/gallery/"

# Recipe folders in the order of the gallery page, e.g. "002_word_in_a_galaxy".
recipes() = unique(m.captures[1] for m in eachmatch(r"gallery/(\d{3}_[A-Za-z0-9_]+)", read(GALLERY, String)))

cell_text(cell) = join(cell[:source])

function recipe_markdown(folder)
    notebook = replace(folder, r"^\d{3}_" => "") * ".ipynb"
    nb = JSON3.read(String(take!(Downloads.download(RAW * folder * "/" * notebook, IOBuffer()))))
    io = IOBuffer()
    for (i, cell) in enumerate(nb[:cells])
        text = strip(cell_text(cell))
        isempty(text) && continue
        if cell[:cell_type] == "markdown"
            # images point into the recipe's media folder and mean nothing here
            text = join(filter(l -> !startswith(lstrip(l), "!["), split(text, '\n')), '\n')
            println(io, strip(text), "\n")
            # after the title: where the recipe lives and how to run it
            i == 1 && println(io, "A recipe from the Mera.jl gallery. The notebook, its `Project.toml` ",
                              "and its media are at ", TREE, folder, "\n")
        elseif cell[:cell_type] == "code"
            println(io, "```julia\n", text, "\n```\n")
        end
    end
    return String(take!(io))
end

function main()
    mkpath(OUTDIR)
    folders = recipes()
    for folder in folders
        write(joinpath(OUTDIR, folder * ".md"), recipe_markdown(folder))
    end
    # recipes no longer on the gallery page
    for f in readdir(OUTDIR)
        endswith(f, ".md") && f[1:end-3] ∉ folders && rm(joinpath(OUTDIR, f))
    end
    println("wrote ", length(folders), " recipes to ", OUTDIR)
end

main()
