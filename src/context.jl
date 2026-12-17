# The state while a scene is written

# The direction of an arrow and of its width. `sizes` are the lengths in the final units that decide how the arrow
# shrinks when it looks shorter, as in `Makie._arrow2d_metrics`: of the whole arrow, its tail and tip, the shortest
# and the longest shaft. They are empty for a constant size.
struct ArrowPart
    direction::Vec3d
    across::Vec3d
    is_shaft::Bool
    sizes::Vector{Float64}
end

# `view` is the scene as it is in the current frame, and the rest is shared by all frames
struct Motion
    view::SceneInfo
    warned::Set{Any}
    matcaps::Dict{UInt64, Tuple{Int, Matrix{RGBf}}}
    # how far the labels of the axis reach, where 1 is the border of the viewport
    reach::Base.RefValue{Float64}
end

Motion(view, warned, matcaps) = Motion(view, warned, matcaps, Ref(1.0))

mutable struct Context
    io::IOBuffer
    info::SceneInfo
    config::ScreenConfig
    format::Symbol
    # bp per Makie unit
    unit::Float64
    # the same for things with a constant size on the screen, which depends on the camera in animations
    pixel::Float64
    warned::Set{Any}
    # glyph outlines that were already loaded
    outlines::Dict{Tuple{UInt64, UInt64}, Any}
    # the colored parts of image markers
    images::Dict{UInt64, Any}
    # for labels that the viewer keeps next to axis i: the direction of the ticks and
    # the initial offset on the screen from the middle of the axis
    labels::Dict{Int, Tuple{Vec3d, Vec2d}}
    # flat parts of arrows that the viewer turns towards the camera
    arrows::Vector{ArrowPart}
    # number and image of each `matcap`
    matcaps::Dict{UInt64, Tuple{Int, Matrix{RGBf}}}
    # plots that can be hidden with a legend
    layers::IdDict{Any, Int}
    # the change of the depth and the layer of the current plot, see `with_marks`
    mark::@NamedTuple{depth::Float64, layer::Int}
    # in animations: how the scene is seen in the current frame, while `info` is always seen like in the first one
    motion::Union{Nothing, Motion}
end

# HTML canvases are measured in pixels, everything else in points
Context(info, config, format; layers = IdDict{Any, Int}(), motion = nothing) = Context(
    IOBuffer(), info, config, format, format === :html ? 1.0 : 0.75, (format === :html ? 1.0 : 0.75) * pixel_growth(info, motion), isnothing(motion) ? Set{Any}() : motion.warned,
    Dict{Tuple{UInt64, UInt64}, Any}(), Dict{UInt64, Any}(), Dict{Int, Tuple{Vec3d, Vec2d}}(), ArrowPart[],
    isnothing(motion) ? Dict{UInt64, Tuple{Int, Matrix{RGBf}}}() : motion.matcaps, layers, (depth = 0.0, layer = 0), motion
)

# Everything is written at the scale of the first frame. This is the factor for lengths in pixels in the current frame. It
# changes in steps of 5 %, so that objects only have to be stored again when the difference could be noticed.
pixel_growth(info, ::Nothing) = 1.0
function pixel_growth(info, motion::Motion)
    factor = view_frame(info)[4] / view_frame(motion.view)[4]
    return isfinite(factor) && factor > 0 ? in_steps(factor) : 1.0
end
in_steps(factor) = round(exp(0.05 * round(log(factor) / 0.05)); sigdigits = 5)

function warn_once(ctx::Context, key, message)
    key in ctx.warned && return
    push!(ctx.warned, key)
    @warn message
    return
end
