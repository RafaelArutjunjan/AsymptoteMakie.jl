"""
AsymptoteMakie: a Makie backend that writes 3D scenes as Asymptote code.

The two main results are PDF files with an embedded 3D model and interactive HTML files.
`surface` plots become smooth bicubic Bézier patches and spheres stay true spheres, so
they remain smooth at any zoom.
"""
module AsymptoteMakie

using Makie
using Makie: Scene, Plot, to_ndim
using GeometryBasics, LinearAlgebra, Colors
using Colors: N0f8
using Base64: base64encode
using Base.CoreLogging: NullLogger, with_logger
import CairoMakie

include("config.jl")
include("writer.jl")
include("sceneinfo.jl")
include("context.jl")
include("shading.jl")
include("clip.jl")
include("textures.jl")
include("primitives.jl")
include("cells.jl")
include("text.jl")
include("isosurface.jl")
include("markers.jl")
include("labels.jl")
include("axis.jl")
include("arrows.jl")
include("overlay.jl")
include("lines2d.jl")
include("compression.jl")
include("export.jl")
include("viewer.jl")
include("bitmap.jl")
include("animation.jl")
include("screen.jl")
include("html_animation.jl")

for name in names(Makie; all = true)
    if Base.isexported(Makie, name)
        @eval using Makie: $(name)
        @eval export $(name)
    end
end

export export_asymptote, record_pdf, record_html

function __init__()
    register_theme!()
    activate!()
    return
end

end
