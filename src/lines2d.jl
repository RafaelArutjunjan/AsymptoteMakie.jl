# Smooth `lines` in everything that CairoMakie draws (2D axes, legends, ...), with the option `autosmooth`.
# CairoMakie connects the points with straight segments. While AsymptoteMakie writes a figure, this method draws
# Bézier curves instead, with the same tangents as the lines in 3D axes, but computed on the screen.

# The angle in degrees while AsymptoteMakie writes a figure, 0 otherwise. CairoMakie on its own is never changed.
const SMOOTH_2D = Ref(0.0)

function with_smooth_2d(f, config::ScreenConfig)
    old = SMOOTH_2D[]
    SMOOTH_2D[] = smoothing_angle(config)
    try
        return f()
    finally
        SMOOTH_2D[] = old
    end
end

function CairoMakie.draw_atomic(scene::Scene, screen::CairoMakie.Screen, plot::Lines)
    SMOOTH_2D[] > 0 ||
        return invoke(CairoMakie.draw_atomic, Tuple{Scene, CairoMakie.Screen, Union{Lines, LineSegments}}, scene, screen, plot)
    # as in CairoMakie
    attr = plot.attributes
    CairoMakie.add_constant!(attr, :is_lines_plot, true)
    Makie.compute_colors!(attr)
    CairoMakie.add_projected_line_points!(attr)
    CairoMakie.extract_attributes!(
        attr, [
            :clipped_points, :clipped_linewidths, :clipped_colors,
            :linestyle, :linecap, :joinstyle, :miter_limit, :is_lines_plot,
        ], :cairo_attributes
    )
    a = attr.cairo_attributes[]
    ctx = screen.context
    positions, colors, widths_ = a.clipped_points, a.clipped_colors, a.clipped_linewidths
    isempty(positions) && return
    pattern = CairoMakie.to_cairo_linestyle(a.linestyle, widths_)
    isnothing(pattern) || CairoMakie.Cairo.set_dash(ctx, pattern)
    CairoMakie.Cairo.set_line_cap(ctx, CairoMakie.to_cairo_linecap(a.linecap))
    CairoMakie.set_miter_limit(ctx, CairoMakie.to_cairo_miter_limit(a.miter_limit))
    CairoMakie.Cairo.set_line_join(ctx, CairoMakie.to_cairo_joinstyle(a.joinstyle))
    dash = isnothing(a.linestyle) ? nothing : diff(Float64.(a.linestyle.value))
    for run in finite_runs(positions)
        draw_smooth_line(ctx, positions[run], at_run(colors, run), at_run(widths_, run), dash)
    end
    CairoMakie.Cairo.new_path(ctx)
    return
end

at_run(x::AbstractVector, run) = x[run]
at_run(x, run) = x

function draw_smooth_line(ctx, points, colors, widths_, dash)
    Cairo = CairoMakie.Cairo
    length(points) > 1 || return
    ps = [Point3d(p[1], p[2], 0) for p in points]
    ts = line_tangents(ps, SMOOTH_2D[])
    function segment!(i)
        c = line_controls(ps[i], ps[i + 1], ts[i], ts[i + 1])
        q = ps[i + 1]
        isnothing(c) ? Cairo.line_to(ctx, q[1], q[2]) : Cairo.curve_to(ctx, c[1][1], c[1][2], c[2][1], c[2][2], q[1], q[2])
        return
    end
    rgba(c) = (red(c), green(c), blue(c), alpha(c))
    if colors isa Colorant && widths_ isa Real
        # one path, so that dashes and joins are as in CairoMakie
        Cairo.move_to(ctx, ps[1][1], ps[1][2])
        foreach(segment!, 1:(length(ps) - 1))
        ps[end] ≈ ps[1] && Cairo.close_path(ctx)
        Cairo.set_line_width(ctx, widths_)
        Cairo.set_source_rgba(ctx, rgba(colors)...)
        Cairo.stroke(ctx)
    else
        # every segment with its own color gradient, as in CairoMakie
        for i in 1:(length(ps) - 1)
            a, b = Makie.sv_getindex(colors, i), Makie.sv_getindex(colors, i + 1)
            w = Makie.sv_getindex(widths_, i)
            Cairo.move_to(ctx, ps[i][1], ps[i][2])
            segment!(i)
            Cairo.set_line_width(ctx, w)
            isnothing(dash) || Cairo.set_dash(ctx, dash .* w)
            if a == b
                Cairo.set_source_rgba(ctx, rgba(a)...)
                Cairo.stroke(ctx)
            else
                pat = Cairo.pattern_create_linear(ps[i][1], ps[i][2], ps[i + 1][1], ps[i + 1][2])
                Cairo.pattern_add_color_stop_rgba(pat, 0, rgba(a)...)
                Cairo.pattern_add_color_stop_rgba(pat, 1, rgba(b)...)
                Cairo.set_source(ctx, pat)
                Cairo.stroke(ctx)
                Cairo.destroy(pat)
            end
        end
    end
    return
end
