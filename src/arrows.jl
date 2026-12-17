# Arrows and streamplots. Makie's recipes turn arrow heads into meshes or flat markers,
# here they become true cones.

# some recipes do not have this attribute
isvisible(plot) = !haskey(plot.attributes, :visible) || plot.visible[]

# The plots for tails, shafts and tips are drawn with the original shapes
function draw_plot(ctx::Context, plot::Makie.Arrows3D)
    isvisible(plot) || return
    for (part, shape) in zip(plot.plots, (plot.tail[], plot.shaft[], plot.tip[]))
        isvisible(part) || continue
        smooth = shape isa GeometryBasics.GeometryPrimitive && plot.quality[] >= 12
        draw_markers(ctx, part, smooth ? shape : part.marker[])
    end
    return
end

# A flat triangle along `direction`, from `back` pixels behind `position` to `front` pixels before it. The
# viewer in HTML files turns it towards the camera, see `viewer_patches`. The other formats cannot do
# that, so they get two triangles at a right angle, one of which faces the initial camera.
function draw_triangle_tip(ctx::Context, position, direction, back, front, width, color)
    alpha(color) == 0 && return
    _, _, view, scale = view_frame(ctx.info)
    base, tip = position - back / scale * direction, position + front / scale * direction
    n = cross(view, direction)
    norm(n) > 1.0e-3 || (n = cross(ctx.info.up, direction))
    n = width / 2 / scale * normalize(n)
    if ctx.format === :png
        outline = polygon_outline([Point2d(-back, -width / 2), Point2d(front, 0), Point2d(-back, width / 2)])
        return draw_arrow_part(ctx, position, direction, outline, color)
    elseif ctx.format === :html
        print(ctx.io, "flattip(", join(asy.((position, tip, base + n, base - n)), ","), ",", tagged_material(ctx, color, TIP_TAG), ");\n")
        return
    end
    # longer, such that the length is right in the initial view
    seen = sqrt(max(1 - dot(view, direction)^2, 0))
    base = tip - (back + front) / scale / max(seen, 0.4) * direction
    for m in (n, cross(direction, n))
        print(ctx.io, "draw(surface(", straight_path((tip, base + m, base - m)), "--cycle),", paint(ctx, color), ",light=", unlit(ctx), ");\n")
    end
    return
end

# Pixels per unit of space where the camera looks at
pixel_scale(ctx::Context) = view_frame(ctx.info)[4] * ctx.unit / ctx.pixel

# Flat arrows have a fixed size on the screen. Makie computes their shape for the current view, which
# does not work for a view that can be rotated.
function draw_plot(ctx::Context, plot::Makie.Arrows2D)
    isvisible(plot) || return
    value(name) = getproperty(plot, name)[]
    model = world_matrix(plot)
    scale, space = pixel_scale(ctx), plot.markerspace[]
    # arrows have one size for all directions, so relative sizes refer to the smaller side
    pixels = space === :data ? scale : minimum(pixels_per_unit(ctx, space)[Vec(1, 2)])
    planes = clip_planes(ctx, plot)
    starts, ends = value(:startpoints_transformed), value(:endpoints_transformed)
    has_tail, has_shaft, has_tip = value(:should_component_render)
    simple_shaft, simple_tip = value(:shaft) == Rect2f(0, -0.5, 1, 1), value(:tip) == Point2f[(0, -0.5), (1, 0), (0, 0.5)]
    shaftlimits = value(:shaftlength) isa Makie.Automatic ? (value(:minshaftlength), value(:maxshaftlength)) :
        (value(:shaftlength), value(:shaftlength))
    # colors are sorted by depth
    for (k, i) in enumerate(value(:sortperm_startpoints))
        p, q = (apply(model, to_ndim(Point3d, x[i], 0)) for x in (starts, ends))
        (isfinite_point(p) && isfinite_point(q) && p != q) || continue
        d = normalize(Vec3d(q - p))
        seen = norm(to_pixel(ctx.info, q) - to_pixel(ctx.info, p))
        # the length that determines the size of all parts
        len = ctx.format === :png ? seen : norm(q - p) * scale
        metrics = pixels .* Makie._arrow2d_metrics(
            len / pixels, value(:taillength), value(:tailwidth), value(:shaftlength), value(:minshaftlength),
            value(:maxshaftlength), value(:shaftwidth), value(:tiplength), value(:tipwidth)
        )
        taillength, tailwidth, shaftlength, shaftwidth, tiplength, tipwidth = metrics
        color(part) = getcolor(value(Symbol(:calculated_, part, :color)), k)
        shape(part, len, width) = arrow_outline(value(part), len, width, metrics)
        if ctx.format === :png # as in Makie, there is only one view
            seen > 1.0e-6 || continue
            function draw(part, start, stop, width)
                stop > start && draw_screen_arrow(ctx, p, q, start, shape(part, stop - start, width), color(part))
            end
            has_tail && is_inside(planes, p) && draw(:tail, 0.0, taillength, tailwidth)
            if has_shaft
                # planes only cut the default shaft
                part = simple_shaft ? clip_segment(p, q, planes) : is_inside(planes, mix(p, q, 0.5)) ? (0.0, 1.0) : nothing
                isnothing(part) || draw(:shaft, max(taillength, part[1] * seen), min(seen - tiplength, part[2] * seen), shaftwidth)
            end
            has_tip && is_inside(planes, q) && draw(:tip, seen - tiplength, seen, tipwidth)
            continue
        end
        a, b = p + taillength / scale * d, q - tiplength / scale * d
        sizes = [norm(q - p); pixels / scale .* [value(:taillength), value(:tiplength), shaftlimits...]]
        has_tail && is_inside(planes, p) && draw_arrow_part(ctx, p, d, shape(:tail, taillength, tailwidth), color(:tail); sizes)
        if has_shaft && ctx.format === :html
            part = simple_shaft ? clip_segment(a, b, planes) : is_inside(planes, mix(a, b, 0.5)) ? (0.0, 1.0) : nothing
            if !isnothing(part)
                outline = simple_shaft ?
                    polygon_outline([Point2d(x * shaftlength, y * shaftwidth / 2) for (x, y) in ((part[1], -1), (part[2], -1), (part[2], 1), (part[1], 1))]) :
                    shape(:shaft, shaftlength, shaftwidth)
                outline = transform_outline(c -> c + Vec2d(taillength, 0), outline)
                draw_arrow_part(ctx, p, d, outline, color(:shaft); is_shaft = true, sizes)
            end
        elseif has_shaft && simple_shaft
            part = clip_segment(a, b, planes)
            isnothing(part) || draw_path(ctx, straight_path(map(t -> mix(a, b, t), part)), color(:shaft), shaftwidth, LINECAPS.butt)
        elseif has_shaft && is_inside(planes, mix(a, b, 0.5))
            draw_arrow_part(ctx, a, d, shape(:shaft, shaftlength, shaftwidth), color(:shaft); is_shaft = true)
        end
        has_tip && is_inside(planes, q) || continue
        if simple_tip && ctx.format !== :html
            draw_triangle_tip(ctx, q, d, tiplength, 0, tipwidth, color(:tip))
        else
            outline = transform_outline(c -> c - Vec2d(tiplength, 0), shape(:tip, tiplength, tipwidth))
            draw_arrow_part(ctx, q, d, outline, color(:tip); sizes)
        end
    end
    return
end

# A part of an arrow from `p` to `q`, which begins `start` pixels behind `p`. It follows the arrow in space, such that it
# is hidden by the right objects.
function draw_screen_arrow(ctx::Context, p, q, start, outline, color)
    (isempty(outline) || alpha(color) == 0) && return
    info = ctx.info
    len, scale = norm(to_pixel(info, q) - to_pixel(info, p)), view_frame(info)[4]
    sp, sq = text_scale(info, p), text_scale(info, q)
    # Equal steps on the screen are not equal in space. Straight lines stay straight.
    outline = transform_outline(outline) do c
        s = (c[1] + start) / len
        t = s * sp / (s * sp + (1 - s) * sq)
        return Point2d(t * len, c[2] * mix(sp, sq, t))
    end
    n = normalize(cross(info.orthographic ? info.eye - info.lookat : info.eye - p, q - p))
    return draw_flat_shape(ctx, p, (q - p) / len, n / scale, outline, color)
end

# The size of one pixel at `p`, relative to the point that the camera looks at
text_scale(info, p) = info.orthographic ? 1.0 :
    dot(info.eye - p, info.eye - info.lookat) / norm(info.eye - info.lookat)^2

# `d` and `n` are the directions of the axes of the shape with the length of a pixel
function draw_flat_shape(ctx::Context, position, d, n, outline, color)
    code = path_code([[c] for c in transform_outline(p -> ctx.unit * p, outline)])
    print(ctx.io, "flatshape(", join(asy.((position, d / ctx.unit, n / ctx.unit)), ","), ",", code, ",", paint(ctx, color), ",false);\n")
    return
end

# The outline of a part of an arrow in pixels. Shapes have size 1, or are functions of the actual size.
function arrow_outline(shape::Function, len, width, metrics)
    names = (:taillength, :tailwidth, :shaftlength, :shaftwidth, :tiplength, :tipwidth)
    return flat_outline(shape(len, width, NamedTuple{names}(metrics)))
end
arrow_outline(shape, len, width, _) = transform_outline(p -> Point2d(len * p[1], width * p[2]), flat_outline(shape))

flat_outline(points::AbstractVector{<:VecTypes}) = polygon_outline([Point2d(p[1], p[2]) for p in points])
flat_outline(path::BezierPath) = marker_outline(path)
flat_outline(circle::Circle) =
    transform_outline(p -> Point2d(circle.center) + 2circle.r * p, marker_outline(UNIT_CIRCLE))
function flat_outline(shape) # everything that `poly` can draw, as triangles
    mesh = Makie.poly_convert(shape)
    points = [Point2d(p[1], p[2]) for p in GeometryBasics.coordinates(mesh)]
    outline = Outline()
    for face in GeometryBasics.decompose(GeometryBasics.GLTriangleFace, mesh)
        a, b, c = (points[GeometryBasics.value(i)] for i in face)
        abs((b - a)[1] * (c - a)[2] - (b - a)[2] * (c - a)[1]) > 1.0e-9 && append!(outline, polygon_outline([a, b, c]))
    end
    return outline
end

# A flat shape along `direction`, given in pixels relative to `position`. Like the tips of `draw_triangle_tip`, it turns
# towards the camera in HTML files, and consists of two shapes at a right angle in other files. `sizes`
# (see `ArrowPart`) make arrows shrink that look short, like in Makie. Otherwise, heads would spin around when
# the camera moves past the direction of an arrow.
function draw_arrow_part(ctx::Context, position, direction, outline, color; is_shaft = false, sizes = Float64[])
    (isempty(outline) || alpha(color) == 0) && return
    x, y, view, scale = view_frame(ctx.info)
    if ctx.format === :png
        # facing the camera, with the same size at any distance
        step = 1.0e-3 * norm(ctx.info.eye - ctx.info.lookat)
        seen = to_pixel(ctx.info, position + step * direction) - to_pixel(ctx.info, position)
        c, s = norm(seen) > 1.0e-9 ? normalize(Vec2d(seen[1], seen[2])) : Vec2d(1, 0)
        size = text_scale(ctx.info, position) / scale
        return draw_flat_shape(ctx, position, size * (c * x + s * y), size * (c * y - s * x), outline, color)
    end
    n = cross(view, direction)
    norm(n) > 1.0e-3 || (n = cross(ctx.info.up, direction))
    n = normalize(n)
    # paths are written in pixels
    unit, code = pixel_scale(ctx) * ctx.unit, path_code([[c] for c in transform_outline(p -> ctx.unit * p, outline)])
    function draw(d, n, material, turns)
        print(ctx.io, "flatshape(", join(asy.((position, d / unit, n / unit)), ","), ",", code, ",", material, ",", turns, ");\n")
        return
    end
    if ctx.format === :html
        push!(ctx.arrows, ArrowPart(direction, n, is_shaft, scale * ctx.unit .* sizes))
        return draw(direction, n, tagged_material(ctx, color, ARROW_TAG + length(ctx.arrows) - 1), true)
    end
    # longer, such that the length is right in the initial view
    d = is_shaft ? direction : direction / max(sqrt(max(1 - dot(view, direction)^2, 0)), 0.4)
    draw(d, n, paint(ctx, color), false)
    draw(d, cross(direction, n), paint(ctx, color), false)
    return
end

function draw_plot(ctx::Context, plot::Makie.StreamPlot)
    isvisible(plot) || return
    lines, heads = plot.plots
    draw_atomic(ctx, lines)
    shape = plot.arrow_head[]
    if heads isa MeshScatter
        shape isa Makie.Automatic && (shape = GeometryBasics.Cone(Point3d(0), Point3d(0, 0, 1), 0.5))
        return draw_markers(ctx, heads, shape)
    end
    model, colors, sizes = world_matrix(heads), plot_colors(heads), heads.markersize[]
    planes = clip_planes(ctx, heads)
    head = shape isa Makie.Automatic ? nothing : streamplot_head(ctx, heads)
    # the triangle of the marker :utriangle in units of its size
    box = Makie.bbox(Makie.to_spritemarker(:utriangle))
    for (i, (p, v)) in enumerate(zip(heads.positions_transformed[], plot.arrow_directions[]))
        center = apply(model, to_ndim(Point3d, p, 0))
        d = Vec3d(apply(model, to_ndim(Point3d, p + v, 0)) - center)
        (isfinite_point(center) && norm(d) > 0 && is_inside(planes, center)) || continue
        size = maximum(at(sizes, i))
        if !isnothing(head)
            # markers point upwards
            outline = transform_outline(q -> size * Point2d(q[2], -q[1]), head)
            draw_arrow_part(ctx, center, normalize(d), outline, getcolor(colors, i))
            continue
        end
        back, front, width = -minimum(box)[2], maximum(box)[2], widths(box)[1]
        draw_triangle_tip(ctx, center, normalize(d), back * size, front * size, width * size, getcolor(colors, i))
    end
    return
end

# The outline of other markers, or `nothing` for a triangle
function streamplot_head(ctx::Context, heads)
    marker = heads.marker[]
    marker = marker isa AbstractVector ? first(marker) : marker
    outline = marker isa Char ? marker_outline(marker, heads.font[], ctx) : marker_outline(marker)
    isnothing(outline) && warn_once(ctx, :streamhead, "AsymptoteMakie draws this kind of `arrow_head` of 2D streamplots as triangles.")
    return outline
end
