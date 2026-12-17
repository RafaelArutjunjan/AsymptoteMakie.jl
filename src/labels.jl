# `textlabel`: a flat background and text that face the viewer. Makie computes their shapes in pixels.

function draw_plot(ctx::Context, plot::Makie.TextLabel)
    isvisible(plot) || return
    # other kinds of arguments are converted by an additional layer
    plot.plots[1] isa Makie.TextLabel && return foreach(p -> draw_plots(ctx, p), plot.plots)
    text, scene_transform = plot.plots[1], Makie.transform_func(plot)
    plot.space[] === :data ||
        return warn_once(ctx, :space, "AsymptoteMakie only supports this textlabel in data space, skipping.")
    on_top = plot.draw_on_top[]
    on_top && !(ctx.format in (:html, :png)) && warn_once(
        ctx, :labelontop, "Other objects can hide a textlabel in PDF, V3D and ASY files, `draw_on_top` only works in HTML files and bitmaps."
    )
    color_code(color) = paint(ctx, color, on_top && ctx.format === :html ? TOP_TAG : 0)
    style(name, i) = at(getproperty(plot, name)[], i)
    model, planes = world_matrix(plot), clip_planes(ctx, plot)
    shape, pixel_positions = plot.shape[], plot.pixel_positions[]
    dashes = line_pattern(plot.linestyle[])
    for (i, block) in enumerate(text_blocks(ctx, text))
        p = apply(model, to_ndim(Point3d, Makie.apply_transform(scene_transform, plot.positions[][i]), 0))
        isfinite_point(p) && is_inside(planes, p) || continue
        on_top && ctx.format === :png && (p = in_front(ctx.info, p, i / length(pixel_positions)))
        center = Point2d(pixel_positions[i][Vec(1, 2)])
        points = [Point2d(q[Vec(1, 2)]) - center for q in plot.transformed_shape[][i]]
        rounded = shape isa Rect && plot.cornerradius[] > 0
        outline = rounded ? rounded_rectangle(Rect2d(points), plot.cornerradius[]) : polygon_outline(points)
        growth = depth_growth(ctx, p)
        function draw(contours, color, lift)
            (isempty(contours) || alpha(color) == 0) && return
            code = path_code([[c] for c in transform_outline(q -> q * ctx.pixel * growth, contours)])
            print(ctx.io, "{path[][] g=", code, ";\nmarker(", asy(p), ",flatsurface(g),g,", color_code(color), ",", asy(lift * ctx.pixel), ");}\n")
            return
        end
        background = style(:background_color, i)
        if background isa Makie.AbstractPattern
            warn_once(ctx, :labelpattern, "AsymptoteMakie does not draw patterns on the background of a textlabel.")
            background = average_color(Makie.to_image(background))
        end
        draw(outline, faded(background, plot.alpha[]), 0)
        width = style(:strokewidth, i)
        width > 0 && draw(dashed_stroke(outline, dashes, width), faded(style(:strokecolor, i), plot.stroke_alpha[]), 0.5)
        draw_glyphs(ctx, block, "glyphs", growth_code(growth) * asy(p), color_code; lift = Float64(ctx.pixel))
    end
    return
end

line_pattern(style) = (p = Makie.to_linestyle(style); p isa Makie.Linestyle ? p.value : p)

faded(color, factor) = (c = RGBAf(to_color(color)); RGBAf(red(c), green(c), blue(c), alpha(c) * factor))

function polygon_outline(points)
    points = [p for (k, p) in enumerate(points) if !(p ≈ points[mod1(k + 1, length(points))])]
    length(points) > 2 || return Outline()
    return [Segment[line_segment(points[k], points[mod1(k + 1, length(points))]) for k in eachindex(points)]]
end

function rounded_rectangle(rect::Rect2d, radius)
    r = min(radius, minimum(widths(rect)) / 2)
    (x0, y0), (x1, y1) = minimum(rect), maximum(rect)
    corners = ((x1 - r, y0 + r, -pi / 2), (x1 - r, y1 - r, 0), (x0 + r, y1 - r, pi / 2), (x0 + r, y0 + r, pi))
    arcs = [Makie.EllipticalArc(Point2d(x, y), r, r, 0, a, a + pi / 2) for (x, y, a) in corners]
    return marker_outline(BezierPath([arcs; Makie.ClosePath()]))
end

# The area of a line along the outline, with an optional dash pattern as in `Makie.to_linestyle`
function dashed_stroke(outline::Outline, dashes, width)
    isnothing(dashes) && return stroke_outline(outline, width)
    pattern, parts = Float64.(dashes) .* width, Outline()
    for contour in outline
        # short straight pieces
        points = Point2d[contour[1][1]]
        for (p, c, q) in contour
            isnothing(c) ? push!(points, q) :
                append!(points, ((1 - t)^3 * p + 3t * (1 - t)^2 * c[1] + 3t^2 * (1 - t) * c[2] + t^3 * q for t in (1:8) ./ 8))
        end
        position, dash = pattern[1], Segment[]
        function finish()
            isempty(dash) || append!(parts, stroke_outline([dash], width; closed = false))
            return dash = Segment[]
        end
        for k in 1:(length(points) - 1)
            p, q = points[k], points[k + 1]
            done, total = 0.0, norm(q - p)
            while total - done > 1.0e-6
                phase = pattern[1] + mod(position - pattern[1], pattern[end] - pattern[1])
                # the next change of the pattern
                j = something(findfirst(>(phase + 1.0e-9), pattern), length(pattern))
                step = min(max(pattern[j] - phase, 1.0e-6), total - done)
                iseven(j) && push!(dash, line_segment(mix(p, q, done / total), mix(p, q, (done + step) / total)))
                iseven(j) || finish()
                done, position = done + step, position + step
            end
        end
        finish()
    end
    return parts
end
