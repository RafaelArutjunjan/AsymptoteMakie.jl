# Finding the 3D scene in a figure, and describing its camera and axis.

struct TextStyle
    font::Any
    size::Float64
    color::RGBAf

    TextStyle(font, size, color) = new(font, size, RGBAf(Makie.to_color(color)))
end

# How the axis looks along one dimension. All sizes are in pixels.
@kwdef struct DimensionInfo
    ticks::Tuple{Vector{Float64}, Vector{Any}}
    label::Any
    showlabel::Bool = true
    labelstyle::TextStyle
    # from the axis line to the near side of the label
    labeloffset::Float64
    # `automatic`: parallel to the axis
    labelrotation::Union{Makie.Automatic, Real} = Makie.automatic
    showticklabels::Bool = true
    ticklabelstyle::TextStyle
    ticklabelpad::Float64 = 5.0
    showticks::Bool = true
    tickcolor::RGBAf
    tickwidth::Float64 = 1.0
    ticksize::Float64 = 6.0
    showgrid::Bool = true
    gridcolor::RGBAf
    gridwidth::Float64 = 1.0
    showspines::Bool = true
    # at the ticks, towards the center, opposite of the ticks, in front (`nothing`: not shown)
    spinecolors::NTuple{4, Union{Nothing, RGBAf}}
    spinewidth::Float64 = 1.0
end

struct AxisInfo
    limits::Rect3d
    dimensions::NTuple{3, DimensionInfo}
    # colors of the yz, xz and xy panels, i.e. of those perpendicular to x, y and z
    panels::NTuple{3, RGBAf}
    title::Any
    titlestyle::TextStyle
end

# The projection of a scene. It is stored, as animations need the one of their first frame.
struct SceneView
    projection::Mat4d
    projectionview::Mat4d
    viewport::Rect2d
end
SceneView(scene::Scene) = SceneView(Mat4d(scene.camera.projection[]), Mat4d(scene.camera.projectionview[]), Rect2d(scene.viewport[]))

struct SceneInfo
    scene::Scene
    # Axis limits -> world. Plots already carry this transformation in their own `model`.
    axis_to_world::Mat4d
    eye::Vec3d
    lookat::Vec3d
    up::Vec3d
    orthographic::Bool
    # the fonts behind names like :regular and :bold
    fonts::Any
    axis::Union{Nothing, AxisInfo}
    view::SceneView
end
SceneInfo(scene::Scene, args::Vararg{Any, 7}) = SceneInfo(scene, args..., SceneView(scene))

# The same scene, but seen like in `other`
seen_like(info::SceneInfo, other::SceneInfo) = SceneInfo(
    info.scene, info.axis_to_world, other.eye, other.lookat, other.up, other.orthographic, info.fonts, info.axis, other.view
)

# The same scene seen from further away, by the factor `k`, with the same size at the point that the camera looks at
function seen_from_afar(info::SceneInfo, k)
    (; projection, projectionview, viewport) = info.view
    away = info.eye - info.lookat
    to_camera = inv(projection) * projectionview
    back = (k - 1) * norm(away)
    P = Mat4d(Diagonal(Vec4d(k, k, 1, 1))) * projection
    # an off-center view stays where it is
    P = P + Mat4d((i < 3 && j == 3 ? (1 - k) * projection[i, 3] : 0.0 for i in 1:4, j in 1:4)...)
    shift = Mat4d(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, -back, 1)
    return SceneInfo(
        info.scene, info.axis_to_world, info.lookat + k * away, info.lookat, info.up, info.orthographic, info.fonts,
        info.axis, SceneView(projection, P * shift * to_camera, viewport)
    )
end

# Position in pixels of a point in world space, relative to the scene
function to_pixel(info::SceneInfo, p)
    q = info.view.projectionview * Vec4d(p[1], p[2], p[3], 1)
    return (Point2d(q[1], q[2]) / q[4] .+ 1) ./ 2 .* widths(info.view.viewport)
end

# The directions on the screen, and the number of pixels per unit at the point the camera looks at
function view_frame(info::SceneInfo)
    z = normalize(info.eye - info.lookat)
    x = normalize(cross(info.up, z))
    y = cross(z, x)
    delta = 1.0e-3 * norm(info.eye - info.lookat)
    scale = norm(to_pixel(info, info.lookat + delta * y) - to_pixel(info, info.lookat)) / delta
    return x, y, z, scale
end

is_3d(scene::Scene) = Makie.cameracontrols(scene) isa Union{Makie.Camera3D, Makie.Axis3Camera}

function scenes_3d(scene::Scene, found = Scene[])
    scene.visible[] || return found
    is_3d(scene) && push!(found, scene)
    foreach(child -> scenes_3d(child, found), scene.children)
    return found
end

get_figure(fig::Figure) = fig
get_figure(x::Union{Makie.FigureAxisPlot, Makie.FigureAxis}) = x.figure
get_figure(_) = nothing

blocks(figlike) = (f = get_figure(figlike); isnothing(f) ? Any[] : collect(Any, f.content))
blocks_3d(figlike) = filter(b -> b isa Union{LScene, Axis3}, blocks(figlike))
flat_blocks(figlike) = filter(b -> !(b isa Union{LScene, Axis3}), blocks(figlike))

function scene_candidates(root::Scene, figlike)
    found = blocks_3d(figlike)
    # Only search the scene tree without a figure: legends contain small 3D scenes of their own.
    return isempty(found) && isempty(flat_blocks(figlike)) ? scenes_3d(root) : Scene[b.scene for b in found]
end

# All 3D scenes of a figure, or the one of `axis`
function select_scenes(root::Scene, figlike, axis)
    found = blocks_3d(figlike)
    candidates = scene_candidates(root, figlike)
    isnothing(axis) || (candidates = [axis isa Scene ? axis : axis.scene])
    isempty(candidates) && throw(
        ArgumentError("Asymptote only draws 3D scenes, but this figure has no LScene or Axis3. Save it as .html, .pdf, .svg or .png instead.")
    )
    return map(candidates) do scene
        idx = findfirst(b -> b.scene === scene, found)
        SceneInfo(scene, isnothing(idx) ? nothing : found[idx])
    end
end

opaque(color, default) = (c = Makie.to_color(color); alpha(c) > 0 ? RGBf(c) : default)
figure_background(scene::Scene) = opaque(Makie.root(scene).backgroundcolor[], RGBf(1, 1, 1))

# The color that is visible behind the 3D scene
function background(info::SceneInfo)
    below = figure_background(info.scene)
    return info.scene.clear[] ? opaque(info.scene.backgroundcolor[], below) : below
end

SceneInfo(scene::Scene, ::Any) = camera3d_info(scene)

function camera3d_info(scene::Scene)
    cam = Makie.cameracontrols(scene)
    cam isa Makie.Camera3D || throw(ArgumentError("Cannot export a scene with camera $(typeof(cam))"))
    ortho = cam.settings.projectiontype[] == Makie.Orthographic
    return SceneInfo(
        scene, Mat4d(I), Vec3d(cam.eyeposition[]), Vec3d(cam.lookat[]), Vec3d(cam.upvector[]),
        ortho, scene.theme.fonts, axis_info(scene)
    )
end

# The axis of an LScene. Its text sizes are relative to the data, so they are replaced by fixed ones.
function axis_info(scene::Scene)
    k = findfirst(Makie.isaxis, scene.plots)
    (isnothing(k) || !scene.plots[k].visible[]) && return nothing
    plot = scene.plots[k]
    limits = Rect3d(Makie.boundingbox(scene, p -> Makie.isaxis(p) || Makie.not_in_data_space(p)))
    all(isfinite, widths(limits)) || return nothing
    lo, hi = extrema(limits)
    names, tickattr, frame = plot.names[], plot.ticks[], plot.frame[]
    dimensions = ntuple(3) do i
        ticks = hi[i] > lo[i] ? Makie.get_ticks(Makie.automatic, identity, Makie.automatic, lo[i], hi[i]) : (Float64[], Any[])
        each(attr) = attr[][i]
        # Makie's default is black in every theme, which is invisible on dark backgrounds
        visible_color(attr, themed) = (c = RGBAf(Makie.to_color(each(attr))); c == RGBAf(0, 0, 0, 1) ? RGBAf(Makie.to_color(themed[])) : c)
        axiscolor = visible_color(frame.axiscolor, scene.theme.linecolor)
        namecolor = visible_color(names.textcolor, scene.theme.textcolor)
        tickcolor = RGBAf(Makie.to_color(each(tickattr.textcolor)))
        showaxis = each(plot.showaxis)
        return DimensionInfo(;
            ticks = tick_pair(ticks, lo[i], hi[i]),
            label = each(names.axisnames), labelstyle = TextStyle(each(names.font), 16, namecolor), labeloffset = 30,
            showticklabels = each(plot.showticks), ticklabelstyle = TextStyle(each(tickattr.font), 12, tickcolor),
            showticks = each(plot.showticks), tickcolor = axiscolor,
            showgrid = each(plot.showgrid), gridcolor = RGBAf(Makie.to_color(each(frame.linecolor))), gridwidth = each(frame.linewidth),
            showspines = showaxis, spinecolors = (axiscolor, axiscolor, axiscolor, nothing), spinewidth = each(frame.axislinewidth)
        )
    end
    clear = RGBAf(0, 0, 0, 0)
    return AxisInfo(limits, dimensions, (clear, clear, clear), "", TextStyle(:bold, 16, :black))
end

function tick_pair((values, labels), lo, hi)
    keep = findall(v -> lo <= v <= hi, values)
    return (Float64.(values[keep]), Any[labels[i] for i in keep])
end

function SceneInfo(scene::Scene, ax::Axis3)
    limits = Rect3d(ax.finallimits[])
    # Axis3 stores its aspect scaling and centering in the scene transformation
    axis_to_world = Mat4d(scene.transformation.model[])
    eye = Vec3d(scene.camera.eyeposition[])

    lo, hi = extrema(limits)
    dimensions = ntuple(3) do i
        attr(name) = getproperty(ax, Symbol("xyz"[i], name))[]
        color(name) = RGBAf(Makie.to_color(attr(name)))
        conversion = scene.conversions[i]
        ticks = Makie.get_ticks(conversion, attr(:ticks), identity, attr(:tickformat), lo[i], hi[i])
        return DimensionInfo(;
            ticks = tick_pair(ticks, lo[i], hi[i]),
            label = attr(:label), showlabel = attr(:labelvisible), labeloffset = attr(:labeloffset), labelrotation = attr(:labelrotation),
            labelstyle = TextStyle(attr(:labelfont), attr(:labelsize), attr(:labelcolor)),
            showticklabels = attr(:ticklabelsvisible), ticklabelpad = attr(:ticklabelpad),
            ticklabelstyle = TextStyle(attr(:ticklabelfont), attr(:ticklabelsize), attr(:ticklabelcolor)),
            showticks = attr(:ticksvisible), tickcolor = color(:tickcolor), tickwidth = attr(:tickwidth), ticksize = attr(:ticksize),
            showgrid = attr(:gridvisible), gridcolor = color(:gridcolor), gridwidth = attr(:gridwidth),
            showspines = attr(:spinesvisible), spinewidth = attr(:spinewidth),
            spinecolors = (
                color(:spinecolor_1), color(:spinecolor_2), color(:spinecolor_3),
                ax.front_spines[] ? color(:spinecolor_4) : nothing,
            )
        )
    end
    panel(color, visible) = visible[] ? RGBAf(Makie.to_color(color[])) : RGBAf(0, 0, 0, 0)
    panels = (
        panel(ax.yzpanelcolor, ax.yzpanelvisible), panel(ax.xzpanelcolor, ax.xzpanelvisible),
        panel(ax.xypanelcolor, ax.xypanelvisible),
    )
    info = AxisInfo(
        limits, dimensions, panels, ax.titlevisible[] ? ax.title[] : "",
        TextStyle(ax.titlefont[], ax.titlesize[], ax.titlecolor[])
    )
    return SceneInfo(
        scene, axis_to_world, eye, Vec3d(0), Vec3d(0, 0, 1), ax.perspectiveness[] == 0,
        ax.blockscene.theme.fonts, info
    )
end
