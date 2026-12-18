"""
Helpers for the figures of the documentation. They are called in lines of `@example` blocks that are hidden.
"""
module Figures

using AsymptoteMakie
import CairoMakie, GLMakie

export interactive, animation, compare, pdf_figure, svg_figure

const BUILD = joinpath(@__DIR__, "build")
const FOLDER = joinpath(BUILD, "figures")
const PRETTY_URLS = Ref(false)

const BACKENDS = (CairoMakie = CairoMakie, GLMakie = GLMakie, AsymptoteMakie = AsymptoteMakie)

struct HTMLCode
    code::String
end
Base.show(io::IO, ::MIME"text/html", x::HTMLCode) = print(io, x.code)

function file(name)
    mkpath(FOLDER)
    path = joinpath(FOLDER, name)
    ispath(path) && error("There are two figures with the name $name.")
    return path
end

# Blocks run in the folder of their page. With pretty URLs, every page except for `index.md` gets its own folder.
link(name; index = false) = replace(
    joinpath(relpath(BUILD, pwd()), PRETTY_URLS[] && !index ? ".." : ".", "figures", name), '\\' => '/'
)

function preview(name, (w, h), description, hint; index = false, maxwidth = true)
    style = "aspect-ratio: $w / $h;" * (maxwidth ? " max-width: $(w)px;" : "")
    return "<a class=\"asy-figure\" style=\"$style\" href=\"$(link("$name.html"; index))\">" *
        "<img src=\"$(link("$name.png"; index))\" alt=\"$description\" loading=\"lazy\"><span class=\"asy-hint\">$hint</span></a>"
end

figure(x) = x isa Makie.FigureAxisPlot ? x.figure : x

# An image that turns into the interactive figure when it is clicked
function interactive(fig, name; index = false, options...)
    fig = figure(fig)
    save(file("$name.html"), fig; backend = AsymptoteMakie, options...)
    save(file("$name.png"), fig; backend = AsymptoteMakie, px_per_unit = 2, options...)
    return HTMLCode(preview(name, size(fig.scene), "Example: $name", "Click to rotate and zoom"; index))
end

# A 2D figure as an SVG file, which stays sharp when the page is zoomed
function svg_figure(fig, name; options...)
    fig = figure(fig)
    save(file("$name.svg"), fig; backend = AsymptoteMakie, options...)
    w, h = size(fig.scene)
    return HTMLCode(
        "<div class=\"asy-figure\" style=\"aspect-ratio: $w / $h; max-width: $(w)px;\">" *
        "<img src=\"$(link("$name.svg"))\" alt=\"Example: $name\" loading=\"lazy\"></div>"
    )
end

# A preview of a PDF file with 3D content, which is linked for download
function pdf_figure(fig, name; options...)
    fig = figure(fig)
    save(file("$name.pdf"), fig; backend = AsymptoteMakie, options...)
    save(file("$name.png"), fig; backend = AsymptoteMakie, px_per_unit = 2, options...)
    kb = round(Int, filesize(joinpath(FOLDER, "$name.pdf")) / 1000)
    w, h = size(fig.scene)
    return HTMLCode(
        "<a class=\"asy-figure\" style=\"aspect-ratio: $w / $h; max-width: $(w)px;\" href=\"$(link("$name.pdf"))\">" *
        "<img src=\"$(link("$name.png"))\" alt=\"PDF: $name\" loading=\"lazy\"><span class=\"asy-hint\">Download $name.pdf ($kb kB) and open it in Adobe Reader</span></a>"
    )
end

# The same for an animation that was written by `record_html`
function animation(fig, path, name)
    mv(path, file("$name.html"))
    save(file("$name.png"), fig; backend = AsymptoteMakie, px_per_unit = 2)
    return HTMLCode(preview(name, size(fig.scene), "Animation: $name", "Click to play"))
end

"""
    compare(make_figure, name; zoom = nothing, backends = (:CairoMakie, :GLMakie, :AsymptoteMakie), options...)

Draw the same figure with several backends. `zoom = (x, y, width)` adds a row with a square part of the image, relative to
its width and height, which all backends draw again with a higher resolution.
"""
function compare(make_figure, name; zoom = nothing, backends = keys(BACKENDS), options...)
    io = IOBuffer()
    print(io, "<div class=\"asy-comparison$(length(backends) == 2 ? " two" : "")\">")
    for key in backends
        backend, id = BACKENDS[key], "$name-$(lowercase(string(key)))"
        fig = figure(make_figure())
        extra = key === :AsymptoteMakie ? options : (;)
        save(file("$id.png"), fig; backend, px_per_unit = 2, extra...)
        print(io, "<div><b>$key</b>")
        if key === :AsymptoteMakie
            save(file("$id.html"), fig; backend, extra...)
            print(io, preview(id, size(fig.scene), "$name with $key", "Click to rotate"; maxwidth = false))
        else
            print(io, "<img src=\"$(link("$id.png"))\" alt=\"$name with $key\" loading=\"lazy\">")
        end
        print(io, "</div>")
    end
    if !isnothing(zoom)
        x, y, width = zoom
        for key in backends
            id = "$name-$(lowercase(string(key)))-zoom"
            fig = figure(make_figure())
            scale = 500 / (width * size(fig.scene)[1])
            extra = key === :AsymptoteMakie ? options : (;)
            image = Makie.colorbuffer(fig; backend = BACKENDS[key], px_per_unit = scale, extra...)
            h, w = size(image)
            rows = round(Int, y * h) .+ (1:500)
            columns = round(Int, x * w) .+ (1:500)
            Makie.FileIO.save(file("$id.png"), image[rows, columns])
            print(io, "<div><img src=\"$(link("$id.png"))\" alt=\"Part of $name with $key\" loading=\"lazy\"></div>")
        end
    end
    print(io, "</div>")
    return HTMLCode(String(take!(io)))
end

end
