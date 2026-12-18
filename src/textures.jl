# Textures and patterns. Asymptote has no bitmaps, so faces are cut along the edges of the pixels, and
# along the lines of a hatching.

# Texture coordinates are homogeneous, i.e. (u * w, v * w, w), since patterns are projected onto objects.
# `normal` is `nothing` for faces without normals.
struct TextureVertex
    p::Point3d
    normal::Union{Nothing, Vec3d}
    uv::Vec3d
end

mix(a::TextureVertex, b::TextureVertex, t) = TextureVertex(mix(a.p, b.p, t), mix(a.normal, b.normal, t), mix(a.uv, b.uv, t))

# Parallel lines where dot(direction, uv) is one of `offset + k * period` for integers k
struct LineFamily
    direction::Vec2d
    offsets::Vector{Float64}
    period::Float64
end

abstract type Texture end

struct ImageTexture <: Texture
    colors::Matrix{RGBAf}
    interpolate::Bool
    repeat::Bool
end

struct HatchTexture <: Texture
    pattern::Makie.LinePattern
    # for each direction of lines: unit normal, offset of the middle of a line, distance between lines, and width
    lines::Vector{@NamedTuple{normal::Vec2d, offset::Float64, period::Float64, width::Float64}}
end

# The same geometry as in `Makie.to_image`
function HatchTexture(pattern::Makie.LinePattern)
    nx, ny = pattern.tilesize
    lines = map(pattern.dirs, pattern.widths, pattern.origins) do direction, width, origin
        normal = normalize(Vec2d(-direction[2], direction[1]))
        period = min(abs(normal[1] * nx), abs(normal[2] * ny))
        return (; normal, offset = dot(Vec2d(origin), normal), period = period < 1 ? Float64(min(nx, ny)) : period, width = Float64(width))
    end
    return HatchTexture(pattern, lines)
end

is_pattern(plot) = haskey(plot.attributes, :fetch_pixel) && plot.fetch_pixel[]

function make_texture(plot, colors)
    if is_pattern(plot)
        pattern = plot.color[]
        pattern isa Makie.LinePattern || return ImageTexture(RGBAf.(colors), false, true)
        shown = map(c -> Makie.add_alpha(c, plot.alpha[]), pattern.colors)
        return HatchTexture(Makie.LinePattern(pattern.dirs, pattern.widths, pattern.origins, pattern.tilesize, shown))
    end
    # samplers can be set to repeat the image
    repeat = hasproperty(colors, :repeat) && :repeat in colors.repeat
    return ImageTexture(RGBAf.(colors), plot.interpolate[], repeat)
end

is_texture(colors) = colors isa AbstractMatrix

# Texture coordinates are in pixels from here on
Base.size(texture::ImageTexture) = size(texture.colors)
Base.size(texture::HatchTexture) = texture.pattern.tilesize

# Between the centers of pixels, colors are interpolated
function line_families(texture::ImageTexture)
    offset = texture.interpolate ? 0.5 : 0.0
    return [LineFamily(Vec2d(1, 0), [offset], 1.0), LineFamily(Vec2d(0, 1), [offset], 1.0)]
end
line_families(texture::HatchTexture) =
    [LineFamily(l.normal, [l.offset - l.width / 2, l.offset + l.width / 2], l.period) for l in texture.lines if l.width < l.period]

function texture_color(texture::ImageTexture, uv)
    n, m = size(texture)
    wrap(i, n) = texture.repeat ? mod1(i, n) : clamp(i, 1, n)
    texture.interpolate || return texture.colors[wrap(floor(Int, uv[1]) + 1, n), wrap(floor(Int, uv[2]) + 1, m)]
    s, t = uv[1] - 0.5, uv[2] - 0.5
    i, j = floor(Int, s), floor(Int, t)
    color(a, b) = texture.colors[wrap(i + a + 1, n), wrap(j + b + 1, m)]
    return mix(mix(color(0, 0), color(1, 0), s - i), mix(color(0, 1), color(1, 1), s - i), t - j)
end

function texture_color(texture::HatchTexture, uv)
    on_line = any(texture.lines) do l
        distance = dot(Vec2d(uv[1], uv[2]), l.normal) - l.offset
        return abs(distance - l.period * round(distance / l.period)) <= l.width / 2
    end
    return RGBAf(texture.pattern.colors[on_line ? 1 : 2])
end

# The numbers of the lines that cross a face
function crossing_lines(family::LineFamily, offset, range_)
    low, high = (extrema(range_) .- offset) ./ family.period
    # lines that touch a face do not cut it
    return (ceil(Int, low + 1.0e-4)):(floor(Int, high - 1.0e-4))
end

project_uv(family::LineFamily, v::TextureVertex) = (family.direction[1] * v.uv[1] + family.direction[2] * v.uv[2]) / v.uv[3]

# Beyond the first and last pixel, the color does not change
function limit_lines(lines, texture::Texture, k)
    texture isa ImageTexture && !texture.repeat || return lines
    n = size(texture)[k]
    return texture.interpolate ? (max(first(lines), 0):min(last(lines), n - 1)) : (max(first(lines), 1):min(last(lines), n - 1))
end

# Cuts a polygon where `f(vertex)`, a linear function, changes its sign
function split_polygon(polygon::Vector{TextureVertex}, f)
    below, above_ = TextureVertex[], TextureVertex[]
    for (i, a) in enumerate(polygon)
        b = polygon[mod1(i + 1, length(polygon))]
        fa, fb = f(a), f(b)
        push!(fa >= 0 ? above_ : below, a)
        if (fa >= 0) != (fb >= 0)
            c = mix(a, b, fa / (fa - fb))
            push!(below, c)
            push!(above_, c)
        end
    end
    return below, above_
end

function cut_polygon(polygon::Vector{TextureVertex}, texture::Texture, families)
    pieces = [polygon]
    for (k, family) in enumerate(families)
        next = empty(pieces)
        for piece in pieces
            range_ = [project_uv(family, v) for v in piece]
            values_ = sort!([offset + i * family.period for offset in family.offsets
                for i in limit_lines(crossing_lines(family, offset, range_), texture, k)])
            rest = piece
            for value in values_
                low, rest = split_polygon(rest, v -> family.direction[1] * v.uv[1] + family.direction[2] * v.uv[2] - value * v.uv[3])
                length(low) > 2 && push!(next, low)
                length(rest) > 2 || break
            end
            length(rest) > 2 && push!(next, rest)
        end
        pieces = next
    end
    return pieces
end

# An estimate of the number of pieces
function count_pieces(polygons, texture::Texture)
    families = line_families(texture)
    return sum(polygons; init = 0) do polygon
        counts = map(enumerate(families)) do (k, family)
            range_ = [project_uv(family, v) for v in polygon]
            1 + sum(length(limit_lines(crossing_lines(family, offset, range_), texture, k)) for offset in family.offsets)
        end
        # slanted triangles only cross half of the pixels around them
        crossed = prod(counts; init = 1)
        return crossed <= 2 ? crossed : ceil(Int, crossed * (length(polygon) == 3 ? 0.5 : 1.0) + sum(counts) / 2)
    end
end

# Reduces an image by averaging blocks of pixels, together with the texture coordinates
function reduce_texture(texture::ImageTexture, polygons, step)
    n, m = size(texture)
    k, l = cld(n, step), cld(m, step)
    block(i, n) = ((i - 1) * step + 1):min(i * step, n)
    colors = [average_color(view(texture.colors, block(i, n), block(j, m))) for i in 1:k, j in 1:l]
    scaled = [[TextureVertex(v.p, v.normal, Vec3d(v.uv[1] / step, v.uv[2] / step, v.uv[3])) for v in polygon] for polygon in polygons]
    return ImageTexture(colors, texture.interpolate, texture.repeat), scaled
end

# Draws faces with a texture. The coordinates `uv` of the vertices are in pixels of the texture.
function draw_textured(ctx::Context, plot, polygons::Vector{Vector{TextureVertex}}, texture::Texture)
    planes = clip_planes(ctx, plot)
    polygons = filter(p -> length(p) > 2 && all(v -> isfinite_point(v.p) && isfinite_point(v.uv) && v.uv[3] > 0, p), polygons)
    if !isempty(planes)
        polygons = map(polygons) do polygon
            side(planes, (v.p for v in polygon)) === :inside && return polygon
            clipped = clip_polygon([(v.p, v.normal, v.uv) for v in polygon], planes)
            return TextureVertex[TextureVertex(v...) for v in clipped]
        end
        filter!(!isempty, polygons)
    end
    isempty(polygons) && return
    limit = max(ctx.config.max_pixels, 2 * length(polygons))
    if count_pieces(polygons, texture) > limit
        if texture isa HatchTexture
            @warn "AsymptoteMakie draws a hatching with very many lines, which leads to a large file. Use a larger `tilesize` for the pattern."
        else
            original, full, step = size(texture), (texture, polygons), 1
            while count_pieces(polygons, texture) > limit && maximum(size(texture)) > 1
                step += max(1, step ÷ 4)
                texture, polygons = reduce_texture(full..., step)
            end
            @warn "AsymptoteMakie has reduced a texture from $(join(original, '×')) to $(join(size(texture), '×')) pixels to limit the file size. " *
                "Use a larger `max_pixels` (now $(ctx.config.max_pixels)) for more details."
        end
    end
    families = line_families(texture)
    # Without shading, PDF and V3D files need one object for each color
    single_colors = !has_vertex_colors(ctx) && !plot_is_lit(plot)
    smooth = texture isa ImageTexture && texture.interpolate && !single_colors
    vertices, colors = TextureVertex[], RGBAf[]
    faces, face_colors = GLTriangleFace[], RGBAf[]
    numbers = Dict{Tuple{Point3f, Vec3f, RGBAf}, Int}()
    function number(v, color)
        return get!(numbers, (Point3f(v.p), isnothing(v.normal) ? Vec3f(0) : Vec3f(v.normal), color)) do
            push!(vertices, v)
            push!(colors, color)
            return length(vertices)
        end
    end
    for polygon in polygons, piece in cut_polygon(polygon, texture, families)
        # perspective makes no difference within a piece
        middle = sum(v -> v.uv / v.uv[3], piece) / length(piece)
        mean = texture_color(texture, middle)
        color(v) = smooth ? texture_color(texture, v.uv / v.uv[3]) : mean
        (smooth ? any(v -> alpha(color(v)) > 0, piece) : alpha(mean) > 0) || continue
        index = [number(v, color(v)) for v in piece]
        for k in 2:(length(index) - 1)
            allunique((index[1], index[k], index[k + 1])) || continue
            push!(faces, GLTriangleFace(index[1], index[k], index[k + 1]))
            push!(face_colors, mean)
        end
    end
    isempty(faces) && return
    points = [v.p for v in vertices]
    normals = isnothing(vertices[1].normal) ? nothing : [unit_normal(v.normal) for v in vertices]
    if !single_colors
        return write_triangles(ctx, plot, points, faces, normals, allequal(colors) ? colors[1] : colors)
    end
    palette, index, rounded = make_palette(face_colors, MAX_OBJECTS)
    rounded && @warn "AsymptoteMakie has rounded the colors of a texture to $(length(palette)) different colors. " *
        "PDF, V3D and ASY files need a separate object for each color. HTML files and bitmaps keep all colors."
    groups = [Int[] for _ in palette]
    foreach(((i, k),) -> push!(groups[k], i), enumerate(index))
    for (c, group) in zip(palette, groups)
        used = unique(GeometryBasics.value(i) for f in faces[group] for i in f)
        position = Dict(i => k for (k, i) in enumerate(used))
        local_faces = [GLTriangleFace((position[GeometryBasics.value(i)] for i in f)...) for f in faces[group]]
        write_triangles(ctx, plot, points[used], local_faces, isnothing(normals) ? nothing : normals[used], c)
    end
    return
end

unit_normal(n) = (l = norm(n); l > 0 ? n / l : Vec3d(0, 0, 1))

# Texture coordinates (from 0 to 1) to pixels. Like in Makie, u runs along the first index of an image.
function to_texture(texture::Texture, transform, uv)
    q = isnothing(transform) ? Vec2d(uv[1], uv[2]) : Vec2d(transform * Vec3d(uv[1], uv[2], 1))
    return Vec3d(q[1] * size(texture)[1], q[2] * size(texture)[2], 1)
end

# Patterns lie on the screen in Makie. Here, they are projected onto the object from the initial view, and then
# stay there.
function to_pattern(ctx::Context, texture::Texture, transform, p)
    q = ctx.info.view.projectionview * Vec4d(p[1], p[2], p[3], 1)
    half = widths(ctx.info.view.viewport) / 2
    pixel = Vec3d(half[1] * (q[1] + q[4]), half[2] * (q[2] + q[4]), q[4])
    r = transform * pixel
    return Vec3d(r[1] * size(texture)[1], r[2] * size(texture)[2], q[4])
end

# The faces of a mesh in world space. `uvs` are the texture coordinates, which patterns do not need.
function texture_polygons(ctx::Context, plot, texture::Texture, transform, points, faces, normals, uvs)
    projected = is_pattern(plot)
    return map(faces) do face
        map(collect(GeometryBasics.value.(face))) do i
            uv = projected ? to_pattern(ctx, texture, transform, points[i]) : to_texture(texture, transform, uvs[i])
            return TextureVertex(points[i], isnothing(normals) ? nothing : Vec3d(normals[i]), uv)
        end
    end
end
