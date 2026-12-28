# Every link from one page of the built documentation to another must lead to a page and to a
# heading that exist, and every picture and movie must be there. Documenter checks this for `@ref`
# links only. A link written as `page.md#Some-heading` breaks without a word when somebody renames the
# heading, and a picture in a block of HTML needs the path from the page's own folder, `../assets/...`.
#
# docs/make.jl calls `check_links` after each build. By hand, from the repository root:
#
#     julia docs/check_links.jl [folder of the built documentation]

module LinkCheck

const ENTITIES = ("&lt;" => "<", "&gt;" => ">", "&quot;" => "\"", "&#39;" => "'", "&amp;" => "&")

"The text of an attribute as the browser reads it, without `&amp;` and `%20`."
function plain(text::AbstractString)
    text = replace(text, ENTITIES...)
    return replace(text, r"(?:%[0-9a-fA-F]{2})+" => bytes -> String(hex2bytes(replace(bytes, "%" => ""))))
end

"The values of one attribute in a page, each once."
values_of(html, attribute::Regex) = Set(plain(m[1]) for m in eachmatch(attribute, html))

is_external(link) = occursin(r"^([a-z][a-z0-9+.-]*:|//)"i, link)

"The page that a link on `page` leads to, relative to the root. A folder stands for its index.html."
function target(pages, page::AbstractString, path::AbstractString)
    isempty(path) && return page
    file = normpath(joinpath(dirname(page), path))
    index = normpath(joinpath(file, "index.html"))
    return haskey(pages, index) ? index : file
end

"The links of a page, and the files of its pictures and movies."
links(html) = union(values_of(html, r"<a\s[^>]*?\bhref=\"([^\"]+)\""),
                    values_of(html, r"<(?:img|video|source)\s[^>]*?\bsrc=\"([^\"]+)\""))

"All links and pictures inside the documentation in `root` that lead nowhere, as `page => link`."
function broken_links(root::AbstractString)
    pages = Dict(relpath(joinpath(dir, f), root) => read(joinpath(dir, f), String)
                 for (dir, _, files) in walkdir(root) for f in files if endswith(f, ".html"))
    anchors = Dict(page => values_of(html, r"\sid=\"([^\"]*)\"") for (page, html) in pages)
    broken = Pair{String,String}[]
    for (page, html) in pages, link in links(html)
        is_external(link) && continue
        path, heading = (split(link, '#'; limit=2)..., "")
        to = target(pages, page, path)
        found = haskey(pages, to) ? isempty(heading) || heading in anchors[to] : ispath(joinpath(root, to))
        found || push!(broken, page => link)
    end
    return sort!(broken)
end

"Stop with a list if a link or a picture in the documentation in `root` leads nowhere."
function check_links(root::AbstractString)
    broken = broken_links(root)
    isempty(broken) && return @info "all links between the pages lead to a page and a heading, all pictures are there"
    error("Links and pictures in the documentation that lead nowhere ($(length(broken))):\n" *
          join(("  $link   on $page" for (page, link) in broken), "\n"))
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    LinkCheck.check_links(isempty(ARGS) ? joinpath(@__DIR__, "build") : abspath(only(ARGS)))
end
