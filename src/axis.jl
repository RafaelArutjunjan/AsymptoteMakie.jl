# Axis decorations as real 3D objects, so that they follow the data when the scene is rotated.
# Colors, fonts, widths and distances are those of the Makie axis.

setdim(v::Vec3d, i, x) = Vec3d(ntuple(k -> k == i ? x : v[k], 3))

# Transparent parts are mixed with what is behind them. This avoids visible overlaps of tubes.
blend(top::RGBAf, below::RGBf) = RGBf(
    alpha(top) * red(top) + (1 - alpha(top)) * red(below),
    alpha(top) * green(top) + (1 - alpha(top)) * green(below),
    alpha(top) * blue(top) + (1 - alpha(top)) * blue(below),
)

# How far a text reaches from its center in direction `n`
half_extent(block::TextBlock, n) = (abs(n[1]) * widths(block.bbox)[1] + abs(n[2]) * widths(block.bbox)[2]) / 2

# Angle of a text parallel to a direction on the screen, such that it is not upside down. Like in
# Makie, text that is nearly vertical is read from bottom to top.
function readable_angle(direction)
    angle = rem(atan(direction[2], direction[1]), pi, RoundNearest)
    return angle < -deg2rad(88) ? angle + pi : angle
end

function draw_panel(ctx::Context, corners, color::RGBf)
    path = join((asy(p) for p in corners), "--")
    print(ctx.io, "draw(surface(", path, "--cycle),", asy(color), ",light=nolight);\n")
    return
end

function draw_axis(ctx::Context, axis::AxisInfo; title = true)
    info = isnothing(ctx.motion) ? ctx.info : ctx.motion.view
    world = info.axis_to_world
    a, b = apply(world, minimum(axis.limits)), apply(world, maximum(axis.limits))
    lo, hi = Vec3d(min.(a, b)), Vec3d(max.(a, b))
    center = (lo + hi) / 2
    view = normalize(info.eye - info.lookat)
    side(i, near) = ((view[i] >= 0) == near) ? hi[i] : lo[i]
    near, far = Vec3d(side.(1:3, true)), Vec3d(side.(1:3, false))

    tickpos(i, value) = apply(world, setdim(Vec3d(minimum(axis.limits)), i, value))[i]
    line(p, q, color, width) = draw_path(ctx, straight_path((p, q)), RGBAf(color), width)
    behind = background(info)

    # Panels and grid lines on the three planes facing away from the viewer
    for plane in 1:3
        color = blend(axis.panels[plane], behind)
        i, j = filter(!=(plane), 1:3)
        corner(x, y) = setdim(setdim(far, i, x), j, y)
        if alpha(axis.panels[plane]) > 0
            draw_panel(ctx, (corner(lo[i], lo[j]), corner(hi[i], lo[j]), corner(hi[i], hi[j]), corner(lo[i], hi[j])), color)
        end
        for (i, other) in ((i, j), (j, i))
            dim = axis.dimensions[i]
            dim.showgrid || continue
            p, q = setdim(far, other, lo[other]), setdim(far, other, hi[other])
            for v in dim.ticks[1]
                any(x -> x ≈ v, extrema(axis.limits) .|> e -> e[i]) && continue
                line(setdim(p, i, tickpos(i, v)), setdim(q, i, tickpos(i, v)), blend(dim.gridcolor, color), dim.gridwidth)
            end
        end
    end

    # As there is only one view, all labels can have exactly the same place as in Makie
    static = ctx.format === :png
    unit_vector(k, s) = setdim(Vec3d(0), k, s)
    outward(k) = unit_vector(k, sign(near[k] - far[k]))
    # the z ticks point along x or y, depending on which one is seen more from the side
    zout = abs(view[1]) <= abs(view[2]) ? outward(1) : -outward(2)
    # For each dimension, the edges in the order of the spine colors, and the direction of the ticks
    edges = (
        (((near, 2), (far, 3)), outward(2)),
        (((near, 1), (far, 3)), outward(1)),
        (((near, 1), (far, 2)), zout),
    )
    for i in 1:3
        dim = axis.dimensions[i]
        ((_, d1), (_, d2)), out = edges[i]
        edge(x, y, v) = setdim(setdim(setdim(far, d1, x[d1]), d2, y[d2]), i, v)
        if dim.showspines
            for ((x, y), color) in zip(((near, far), (far, far), (far, near), (near, near)), dim.spinecolors)
                isnothing(color) || line(edge(x, y, lo[i]), edge(x, y, hi[i]), blend(color, behind), dim.spinewidth)
            end
        end

        # Directions and lengths on the screen of one unit along the ticks and along the axis
        middle = edge(near, far, center[i])
        screen(v) = (to_pixel(info, middle + 1.0e-3v) - to_pixel(info, middle)) / 1.0e-3
        tickvec, axisvec = Vec2d(screen(out)), Vec2d(screen(unit_vector(i, 1)))
        _, _, _, scale = view_frame(info)
        # when looking along the ticks, a distance on the screen would become infinite
        ticklength = max(norm(tickvec), 0.2scale)
        direction = norm(tickvec) > 0 ? normalize(tickvec) : Vec2d(1, 0)

        for (v, text) in zip(dim.ticks...)
            p = edge(near, far, tickpos(i, v))
            if static # like in Makie, not quite parallel
                span = abs(dot(out, near - far))
                along_tick = to_pixel(info, p + span * out) - to_pixel(info, p)
                norm(along_tick) > 0 && (direction = normalize(Vec2d(along_tick)))
            end
            tick_end = static ? move_on_screen(info, p, dim.ticksize * direction) : p + dim.ticksize / ticklength * out
            dim.showticks && line(p, tick_end, blend(dim.tickcolor, behind), dim.tickwidth)
            dim.showticklabels || continue
            align = (direction[1] < 0 ? :right : :left, i == 3 ? :center : direction[2] < 0 ? :top : :bottom)
            if static
                block = layout_text(ctx, text, dim.ticklabelstyle; align)
                draw_text(ctx, block, move_on_screen(info, p, (dim.ticksize + dim.ticklabelpad) * direction))
                continue
            end
            block = layout_text(ctx, text, dim.ticklabelstyle)
            # The same place as in Makie. It is reached by moving along the ticks, and along the axis by not more than
            # the size of the text.
            aligned_box = layout_text(ctx, text, dim.ticklabelstyle; align).bbox
            target = (dim.ticksize + dim.ticklabelpad) * direction + minimum(aligned_box) + widths(aligned_box) / 2 -
                minimum(block.bbox) - widths(block.bbox) / 2
            M = Mat2d(tickvec..., axisvec...)
            label_position = p + (dim.ticksize + dim.ticklabelpad + half_extent(block, direction)) / ticklength * out
            if abs(det(M)) > 0.05scale^2
                c = M \ target
                abs(c[2]) * scale <= norm(widths(block.bbox)) && (label_position = p + c[1] * out + c[2] * unit_vector(i, 1))
            end
            note_label(ctx, block, to_pixel(info, label_position))
            draw_text(ctx, block, label_position, text_growth(ctx, label_position))
        end

        if dim.showlabel && !isempty(string(dim.label))
            # perpendicular to the axis on the screen, on the side of the ticks
            along = norm(axisvec) > 0.05scale ? normalize(axisvec) : Vec2d(-direction[2], direction[1])
            n = Vec2d(-along[2], along[1])
            dot(n, direction) < 0 && (n = -n)
            automatic = dim.labelrotation isa Makie.Automatic
            if static
                angle = automatic ? readable_angle(along) : dim.labelrotation
                above = n[2] > 0 || dot(n, Vec2d(-sin(angle), cos(angle))) > 0
                block = layout_text(ctx, dim.label, dim.labelstyle; rotation = angle, align = (:center, above ? :bottom : :top))
                # the middle on the screen differs from the middle in space
                shift = (to_pixel(info, edge(near, far, lo[i])) + to_pixel(info, edge(near, far, hi[i]))) / 2 - to_pixel(info, middle)
                draw_text(ctx, block, move_on_screen(info, middle, shift + dim.labeloffset * n))
                continue
            end
            # An axis that points up stays so in most views, so its label can face the viewer everywhere
            aligned = ctx.format === :html && (ctx.config.axis_labels === :aligned || i == 3)
            facing = !automatic || aligned || abs(along[2]) > 0.99
            angle = automatic ? readable_angle(along) : dim.labelrotation
            block = layout_text(ctx, dim.label, dim.labelstyle; rotation = automatic && (aligned || !facing) ? 0.0 : angle)
            height = automatic ? half_extent(block, aligned || !facing ? (0, 1) : n) : half_extent(block, n)
            target = (dim.labeloffset + height) * n
            note_label(ctx, block, to_pixel(info, middle) + target, automatic && (aligned || !facing) ? angle : 0.0)
            function draw_label(position)
                facing && return draw_text(ctx, block, position, text_growth(ctx, position))
                # Stretched to undo the perspective, so that it looks undistorted from the initial view
                x = unit_vector(i, dot(along, Vec2d(cos(angle), sin(angle)))) / max(norm(axisvec), 0.3scale)
                return draw_embedded_text(ctx, block, position, x, normalize(cross(view, x)) / scale)
            end
            automatic && aligned && (draw_aligned_text(ctx, block, middle, target, out, i, text_growth(ctx, middle)); continue)
            # reached by moving along the ticks and along the axis
            M = Mat2d(tickvec..., axisvec...)
            if abs(det(M)) > 0.05scale^2
                c = M \ target
                draw_label(middle + c[1] * out + c[2] * unit_vector(i, 1))
            else
                draw_label(middle + norm(target) / ticklength * out)
            end
        end
    end
    title && draw_title(ctx, axis, hi, center)
    return
end

# Keeps track of how far the labels reach in an animation. `center` is in pixels and `angle` is an additional rotation.
function note_label(ctx::Context, block::TextBlock, center, angle = 0.0)
    (isnothing(ctx.motion) || any(iszero, widths(block.bbox))) && return
    half = widths(ctx.motion.view.view.viewport) / 2
    c, s = cos(angle), sin(angle)
    for (x, y) in GeometryBasics.coordinates(block.bbox)
        corner = Vec2d(c * x - s * y, s * x + c * y) + Vec2d(center[1], center[2])
        reach = maximum(abs.(corner - half) ./ half)
        isfinite(reach) && (ctx.motion.reach[] = max(ctx.motion.reach[], reach))
    end
    return
end

# The factor that text needs in the current frame of an animation, in addition to `pixel_growth`
function text_growth(ctx::Context, p)
    isnothing(ctx.motion) && return 1.0
    size(info) = text_scale(info, p) / view_frame(info)[4]
    factor = size(ctx.motion.view) / size(ctx.info) * ctx.unit / ctx.pixel
    return isfinite(factor) && factor > 0 ? round(factor; sigdigits = 5) : 1.0
end

# The same for plots, in steps like `pixel_growth`
depth_growth(ctx::Context, p) = isnothing(ctx.motion) ? 1.0 : in_steps(text_growth(ctx, p))

# The point at the same distance from the camera as `p` that is `offset` pixels away on the screen
function move_on_screen(info::SceneInfo, p, offset)
    x, y, _, scale = view_frame(info)
    return p + text_scale(info, p) / scale * (offset[1] * x + offset[2] * y)
end

# Above the axis, for formats without 2D content
function draw_title(ctx::Context, axis::AxisInfo, hi, center)
    isempty(string(axis.title)) && return
    block = layout_text(ctx, axis.title, axis.titlestyle)
    _, y, _, scale = view_frame(ctx.info)
    top = maximum(to_pixel(ctx.info, Vec3d(x, z, hi[3]))[2] for x in (hi[1], 2center[1] - hi[1]), z in (hi[2], 2center[2] - hi[2]))
    p = setdim(center, 3, hi[3])
    distance = top - to_pixel(ctx.info, p)[2] + half_extent(block, (0, 1)) + 10
    draw_text(ctx, block, setdim(p, 3, hi[3] + distance / (scale * max(y[3], 0.2))))
    return
end
