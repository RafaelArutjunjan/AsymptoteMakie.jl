# Build the documentation with
#     julia --project=docs -e 'using Pkg; Pkg.instantiate(); include("docs/make.jl")'
# and open docs/build/index.html. This needs Asymptote and a screen, as GLMakie and Asymptote draw with OpenGL.
using Documenter
import CairoMakie, GLMakie
using AsymptoteMakie

include("figures.jl")

# GLMakie must not open windows, and every backend makes itself the active one when it is loaded
GLMakie.activate!(visible = false)
AsymptoteMakie.activate!()

Figures.PRETTY_URLS[] = get(ENV, "CI", "false") == "true"

DocMeta.setdocmeta!(AsymptoteMakie, :DocTestSetup, :(using AsymptoteMakie); recursive = true)

makedocs(;
    modules = [AsymptoteMakie],
    authors = "Rafael Arutjunjan",
    sitename = "AsymptoteMakie.jl",
    format = Documenter.HTML(;
        prettyurls = Figures.PRETTY_URLS[],
        canonical = "https://RafaelArutjunjan.github.io/AsymptoteMakie.jl",
        repolink = "https://github.com/RafaelArutjunjan/AsymptoteMakie.jl",
        edit_link = "main",
        assets = ["assets/figures.css", "assets/figures.js"],
    ),
    repo = Documenter.Remotes.GitHub("RafaelArutjunjan", "AsymptoteMakie.jl"),
    pages = [
        "Home" => "index.md",
        "Comparison with other backends" => "comparison.md",
        "Plot types" => [
            "Overview" => "plots/overview.md",
            "Surfaces" => "plots/surfaces.md",
            "Meshes and solids" => "plots/meshes.md",
            "Lines, points and text" => "plots/lines.md",
            "Arrows and streamlines" => "plots/fields.md",
            "Volumes, voxels and images" => "plots/volumes.md",
            "Axes, legends and lights" => "plots/axes.md",
        ],
        "3D in PDF documents" => "pdf.md",
        "Saving and animations" => "saving.md",
        "Differences to other backends" => "differences.md",
        "Options and functions" => "api.md",
    ],
    checkdocs = :exports,
)

deploydocs(;
    repo = "github.com/RafaelArutjunjan/AsymptoteMakie.jl",
    devbranch = "main",
)
