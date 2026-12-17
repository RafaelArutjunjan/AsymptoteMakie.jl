# Isosurfaces of volumes, as smooth patches: `contour` in 3D and `volume` with `algorithm = :iso`

# Interpolates values on a regular grid by cubic (Catmull-Rom) functions. Positions are indices.
struct ScalarField
    # has an extra value at both ends of each axis
    values::Array{Float64, 3}
    size::NTuple{3, Int}
end

function ScalarField(data::AbstractArray{<:Real, 3})
    n = size(data)
    values = fill(NaN, n .+ 2)
    values[2:(end - 1), 2:(end - 1), 2:(end - 1)] .= ifelse.(isfinite.(data), data, NaN)
    # Continue the data into gaps, such that the surface is smooth up to their border. Corners need three steps.
    for _ in 1:3
        old = copy(values)
        for I in CartesianIndices(values)
            isnan(old[I]) || continue
            guesses = Float64[]
            for d in 1:3, s in (-1, 1)
                at_distance(k) = (J = I + CartesianIndex(ntuple(i -> i == d ? s * k : 0, 3)); checkbounds(Bool, old, J) ? old[J] : NaN)
                a, b, c = at_distance.((1, 2, 3))
                isnan(a) || push!(guesses, isnan(b) ? a : isnan(c) ? 2a - b : 3a - 3b + c)
            end
            isempty(guesses) || (values[I] = sum(guesses) / length(guesses))
        end
    end
    return ScalarField(values, n)
end

cubic_weights(t) = ((-t + 2t^2 - t^3) / 2, (2 - 5t^2 + 3t^3) / 2, (t + 4t^2 - 3t^3) / 2, (-t^2 + t^3) / 2)
cubic_slopes(t) = ((-1 + 4t - 3t^2) / 2, (-10t + 9t^2) / 2, (1 + 8t - 9t^2) / 2, (-2t + 3t^2) / 2)

function value_and_gradient(f::ScalarField, p)
    # linear far outside, where cubic functions would become large
    q = clamp.(Vec3d(p...), 0, f.size .+ 1)
    value, gradient = inner_value_and_gradient(f, q)
    return value + dot(gradient, Vec3d(p...) - q), gradient
end

function inner_value_and_gradient(f::ScalarField, p)
    cell = ntuple(i -> clamp(floor(Int, p[i]), 1, f.size[i] - 1), 3)
    t = ntuple(i -> p[i] - cell[i], 3)
    (wx, wy, wz), (sx, sy, sz) = map(cubic_weights, t), map(cubic_slopes, t)
    value = gx = gy = gz = 0.0
    @inbounds for k in 1:4, j in 1:4, i in 1:4
        v = f.values[cell[1] + i - 1, cell[2] + j - 1, cell[3] + k - 1]
        value += wx[i] * wy[j] * wz[k] * v
        gx += sx[i] * wy[j] * wz[k] * v
        gy += wx[i] * sy[j] * wz[k] * v
        gz += wx[i] * wy[j] * sz[k] * v
    end
    return value, Vec3d(gx, gy, gz)
end

# Moves a point onto the isosurface, but not further than `reach`
function project_to_level(f::ScalarField, level, start, reach)
    p = start
    for _ in 1:12
        value, gradient = value_and_gradient(f, p)
        g2 = dot(gradient, gradient)
        g2 > 0 || return start # also for NaN
        step = (value - level) / g2 * gradient
        p -= step
        norm(p - start) <= reach || return start
        norm(step) < 1.0e-9 && break
    end
    return p
end

# One point for each cell of a grid that the surface passes through ("surface nets"). The grid has the positions
# `xs`, `ys`, `zs`, and the result maps the indices of cells to points.
function net_points(values, grid, level)
    points = Dict{NTuple{3, Int}, Vec3d}()
    position(I) = Vec3d(grid[1][I[1]], grid[2][I[2]], grid[3][I[3]])
    for I in CartesianIndices(size(values) .- 1)
        corners = CartesianIndices((0:1, 0:1, 0:1))
        above_level = 0
        for c in corners
            v = values[I + c]
            isnan(v) && (above_level = -100)
            above_level += v >= level
        end
        0 < above_level < 8 || continue
        total, count = Vec3d(0), 0
        for c in corners, d in 1:3
            c[d] == 0 || continue
            A = I + c
            B = A + CartesianIndex(ntuple(i -> Int(i == d), 3))
            a, b = values[A], values[B]
            (a >= level) == (b >= level) && continue
            total += mix(position(A), position(B), (level - a) / (b - a))
            count += 1
        end
        points[Tuple(I)] = total / count
    end
    return points
end

# Patches with their corners on a net with cells of about `spacing`. They pass through the surface in 4×4 points.
function level_patches(f::ScalarField, level, spacing)
    cells = map(n -> max(1, ceil(Int, (n - 1) / spacing - 1.0e-9)), f.size)
    h = (f.size .- 1) ./ cells
    # one more cell at each end, which is cut off later. It is small because the data is unknown there.
    grid = ntuple(d -> [0.0; [1 + i * h[d] for i in 0:cells[d]]; f.size[d] + 1.0], 3)
    values = [value_and_gradient(f, (x, y, z))[1] for x in grid[1], y in grid[2], z in grid[3]]
    net = net_points(values, grid, level)
    reach = maximum(h)
    points = Dict(cell => project_to_level(f, level, p, reach) for (cell, p) in net)
    patches = Matrix{Vec3d}[]
    # each edge of the grid with a sign change is surrounded by four cells
    for I in CartesianIndices(values), d in 1:3
        all(i -> i == d ? I[i] < size(values, i) : 1 < I[i] < size(values, i), 1:3) || continue
        J = I + CartesianIndex(ntuple(i -> Int(i == d), 3))
        (values[I] >= level) == (values[J] >= level) && continue
        a, b = mod1(d + 1, 3), mod1(d + 2, 3)
        cell(i, j) = Tuple(I) .- ntuple(k -> k == a ? i : k == b ? j : 0, 3)
        corners = map(c -> get(points, cell(c...), nothing), ((1, 1), (0, 1), (0, 0), (1, 0)))
        any(isnothing, corners) && continue
        p, q, r, s = corners
        push!(patches, [project_to_level(f, level, mix(mix(p, q, u), mix(s, r, u), v), reach) for u in (0, 1 / 3, 2 / 3, 1), v in (0, 1 / 3, 2 / 3, 1)])
    end
    return patches, h
end

# Whether a patch is close to the surface, has the right direction, and is not squeezed. `h` is the size of its cell.
function is_accurate(f::ScalarField, level, C::Patch, tolerance, h)
    for (u, v) in ((0.5, 0.5), (1 / 6, 0.5), (5 / 6, 0.5), (0.5, 1 / 6), (0.5, 5 / 6))
        e = 1.0e-3
        p = patch_point(C, u, v)
        all(1 .<= p .<= f.size) || continue
        value, gradient = value_and_gradient(f, p)
        normal = cross(patch_point(C, u + e, v) - patch_point(C, u - e, v), patch_point(C, u, v + e) - patch_point(C, u, v - e))
        scale = norm(gradient)
        norm(normal) >= 0.02 * (2e)^2 * h * min(h, 1) || return false
        abs(value - level) <= tolerance * scale || return false
        abs(dot(normal, gradient)) >= cosd(2) * norm(normal) * scale || return false
    end
    return true
end

# Smooth data needs fewer patches than cells. `tolerance` is in units of cells.
function isosurface(f::ScalarField, level, tolerance)
    fine = net_points(view(f.values, (2:(n + 1) for n in f.size)...), map(n -> 1:n, f.size), level)
    isempty(fine) && return Patch[]
    spacing = 2.0^clamp(floor(Int, log2((minimum(f.size) - 1) / 3)), 0, 4)
    while true
        nodes, h = level_patches(f, level, spacing)
        patches = [fit_patch((x, y) -> C[round(Int, 3x) + 1, round(Int, 3y) + 1]) for C in nodes if all(isfinite_point, C)]
        # half the size is enough even for rough data
        (spacing < 1 || (spacing == 1 && length(patches) > 20_000)) && return patches
        wrong = count(C -> !is_accurate(f, level, C, tolerance, minimum(h)), patches)
        if !isempty(patches) && wrong <= 0.002 * length(patches) && (spacing == 1 || is_complete(fine, patches, h))
            return patches
        end
        spacing /= 2
    end
    return
end

# A coarse net can miss parts of the surface: all points of the finest net have to be close to a patch
function is_complete(fine, patches, h)
    # the samples on a patch are up to h / 4 apart, and the points of the finest net are not exactly on the surface
    reach = maximum(h) / 4 + 0.75
    cell(p) = Tuple(floor.(Int, p ./ reach))
    samples = Dict{NTuple{3, Int}, Vector{Point3d}}()
    for C in patches, u in 0:0.25:1, v in 0:0.25:1
        p = patch_point(C, u, v)
        push!(get!(Vector{Point3d}, samples, cell(p)), p)
    end
    near = CartesianIndices((-1:1, -1:1, -1:1))
    return all(values(fine)) do p
        any(c -> any(q -> norm(p - q) <= reach, get(samples, cell(p) .+ Tuple(c), ())), near)
    end
end

function draw_isosurface(ctx::Context, plot::Makie.Volume, field::ScalarField, level, color)
    alpha(color) > 0 || return
    ends = map(v -> (Float64(first(v)), Float64(last(v))), (plot.x[], plot.y[], plot.z[]))
    model, tf = world_matrix(plot), Makie.transform_func(plot)
    data_point(p) = Point3d(ntuple(i -> mix(ends[i]..., (p[i] - 1) / (field.size[i] - 1)), 3)...)
    world(p) = apply(model, to_ndim(Point3d, Makie.apply_transform(tf, data_point(p)), 0))
    # pixels per cell
    cell = maximum(i -> norm(world(Vec3d(ntuple(k -> k == i ? 2 : 1, 3)...)) - world(Vec3d(1))), 1:3)
    isfinite(cell) && cell > 0 || (cell = 1.0)
    pixels = cell * view_frame(ctx.info)[4]
    box = [ClipPlane(s * Vec3d(ntuple(k -> Int(k == i), 3)...), s > 0 ? 1.0 : -Float64(field.size[i])) for i in 1:3 for s in (1, -1)]
    planes, tolerance = clip_planes(ctx, plot), cut_tolerance(ctx)
    io, n = ctx.io, 0
    print(io, "{\nsurface s;\n")
    for C in isosurface(field, level, 0.1 / pixels), (part, _) in clip_patch(C, nothing, box, 0.02 / pixels)
        D = fit_patch((x, y) -> world(patch_point(part, x, y)))
        all(isfinite_point, D) || continue
        for (piece, _) in clip_patch(D, nothing, planes, tolerance)
            print(io, "s.push(patch(", patch_code(piece), "));\n")
            n += 1
        end
    end
    n > 0 && print(io, "draw(s,", material(ctx, plot, color), ",light=", lighting(ctx, plot), ");\n")
    print(io, "}\n")
    return
end

function volume_field(ctx::Context, plot)
    data = plot.volume[]
    minimum(size(data)) >= 2 && return ScalarField(data)
    return warn_once(ctx, :thinvolume, "AsymptoteMakie needs volumes with at least 2 values in each direction, skipping.")
end

function draw_plot(ctx::Context, plot::Makie.Contour)
    isvisible(plot) || return
    volume = first(plot.plots)
    volume isa Makie.Volume || return invoke(draw_plot, Tuple{Context, Plot}, ctx, plot)
    field = volume_field(ctx, volume)
    isnothing(field) && return
    for level in plot.clamped_levels[]
        c = Makie.interpolated_getindex(plot.input_colormap[], Float64(level), Makie.Vec2d(plot.tight_colorrange[]...))
        draw_isosurface(ctx, volume, field, Float64(level), RGBAf(red(c), green(c), blue(c), plot.alpha[]))
    end
    return
end

function draw_atomic(ctx::Context, plot::Makie.Volume)
    plot.algorithm[] in (:iso, 0) || return warn_once(ctx, :volume,
        "AsymptoteMakie only supports `volume` with `algorithm = :iso`, skipping. Other options are `contour` and " *
            "`volumeslices`, or GLMakie for bitmaps.")
    field = volume_field(ctx, plot)
    isnothing(field) && return
    level = Float64(plot.isovalue[])
    color = Makie.interpolated_getindex(Makie.to_colormap(plot.alpha_colormap[]), level, Makie.Vec2d(plot.scaled_colorrange[]...))
    return draw_isosurface(ctx, plot, field, level, RGBAf(color))
end
