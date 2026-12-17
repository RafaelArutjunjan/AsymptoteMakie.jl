# Text is drawn from the glyph outlines of the fonts and the layout computed by Makie, not by TeX.
# It therefore looks the same as in the other backends for strings, rich text and LaTeX.

const FreeType = Makie.FreeTypeAbstraction.FreeType

# An outline in units of the font size: contours made of cubic Bezier curves (a, b, c, d).
# Straight edges are stored as `nothing` control points.
const Segment = Tuple{Point2d, Union{Nothing, Tuple{Point2d, Point2d}}, Point2d}
const Outline = Vector{Vector{Segment}}

line_segment(p, q) = (p, nothing, q)
quadratic_segment(p, c, q) = (p, (p + 2 / 3 * (c - p), q + 2 / 3 * (c - q)), q)

# `kinds` are FreeType tags: 1 for points on the curve, 0 and 2 for quadratic and cubic control points.
function contour_segments(points::Vector{Point2d}, kinds::Vector{Int})
    n = length(points)
    segments = Segment[]
    n < 2 && return segments
    first_on = findfirst(==(1), kinds)
    if isnothing(first_on) # only quadratic control points, start halfway between two of them
        start = (points[end] + points[1]) / 2
        order = 1:n
    else
        start = points[first_on]
        order = [mod1(first_on + i, n) for i in 1:(n - 1)]
    end
    current, controls = start, Point2d[]
    function finish(q)
        if isempty(controls)
            current ≈ q || push!(segments, line_segment(current, q))
        elseif length(controls) == 1
            push!(segments, quadratic_segment(current, controls[1], q))
        else
            push!(segments, (current, (controls[1], controls[2]), q))
        end
        current = q
        return empty!(controls)
    end
    for i in order
        p = points[i]
        if kinds[i] == 1
            finish(p)
        else
            # two quadratic control points in a row have an implied point halfway between them
            kinds[i] == 0 && length(controls) == 1 && finish((controls[1] + p) / 2)
            push!(controls, p)
        end
    end
    finish(start)
    return segments
end

function glyph_outline(font::Makie.NativeFont, glyph::Integer)
    return lock(font.lock) do
        # Cairo leaves the rotation of the last text it has drawn in the font, which has to be ignored
        flags = FreeType.FT_LOAD_NO_SCALE | FreeType.FT_LOAD_IGNORE_TRANSFORM
        err = FreeType.FT_Load_Glyph(font, glyph, flags)
        err == 0 || return Outline()
        outline = unsafe_load(font.glyph).outline
        unit = Float64(font.units_per_EM)
        n, contours = Int(outline.n_points), Int(outline.n_contours)
        # glyphs without outline are spaces, or bitmaps as in some emoji fonts
        (n > 0 && contours > 0 && unit > 0) || return Outline()
        raw, tags = unsafe_wrap(Array, outline.points, n), unsafe_wrap(Array, outline.tags, n)
        points = [Point2d(p.x, p.y) / unit for p in raw]
        kinds = [Int(reinterpret(UInt8, t) & 0x03) for t in tags]
        ends = Int.(unsafe_wrap(Array, outline.contours, contours)) .+ 1
        starts = [1; ends[1:(end - 1)] .+ 1]
        result = [contour_segments(points[a:b], kinds[a:b]) for (a, b) in zip(starts, ends)]
        return filter(c -> length(c) > 1, result)
    end
end

asy2(p) = string('(', round(p[1]; digits = 4), ',', round(p[2]; digits = 4), ')')

function contour_code(f, segments::Vector{Segment})
    io = IOBuffer()
    print(io, asy2(f(segments[1][1])))
    for (i, (_, c, q)) in enumerate(segments)
        isnothing(c) ? print(io, "--") : print(io, "..controls", asy2(f(c[1])), "and", asy2(f(c[2])), "..")
        print(io, i == length(segments) ? "cycle" : asy2(f(q)))
    end
    return String(take!(io))
end

# One laid out string. Positions are in pixels relative to its anchor, in the plane of the text.
struct TextBlock
    # color => contours, as Asymptote paths, for each glyph
    glyphs::Vector{Pair{RGBAf, Vector{String}}}
    # the same for their outlines
    strokes::Vector{Pair{RGBAf, Vector{String}}}
    bbox::Rect2d
    # rotates the plane of the text, only used for text that is fixed in space
    rotation::Makie.Quaternionf
end

# All strings of a `text` plot
function text_blocks(ctx::Context, plot::Makie.Text)
    attr = plot.attributes
    get(name) = attr[name][]
    glyphs, fonts, offsets = get(:glyphindices), get(:font_per_char), get(:marker_offset)
    colors, rotations, scales = get(:text_color), get(:text_rotation), get(:text_scales)
    strokewidths, strokecolors = get(:text_strokewidth), get(:text_strokecolor)
    space = plot.markerspace[]
    pixels = space === :data ? Vec3d(view_frame(ctx.info)[4]) : pixels_per_unit(ctx, space)
    planes = map(get(:text_blocks)) do range
        space === :data && !isempty(range) ? Makie.to_rotation(at(rotations, first(range))) : Makie.Quaternionf(0, 0, 0, 1)
    end
    blocks = map(get(:text_blocks), planes) do range, plane
        into_plane(q) = Point2d((pixels .* (inv(plane) * q))[Vec(1, 2)])
        drawn, strokes = Pair{RGBAf, Vector{String}}[], Pair{RGBAf, Vector{String}}[]
        corners = Point2d[]
        for i in range
            glyphs[i] == 0 && continue # line breaks, which the fonts do not contain
            outline = get!(() -> glyph_outline(fonts[i], glyphs[i]), ctx.outlines, (objectid(fonts[i]), UInt64(glyphs[i])))
            isempty(outline) && continue
            offset, rotation, scale = offsets[i], at(rotations, i), at(scales, i)
            function place(p)
                return into_plane(to_ndim(Vec3d, offset, 0) + rotation * Vec3d(p[1] * scale[1], p[2] * scale[2], 0))
            end
            for contour in outline, (p, c, _) in contour
                push!(corners, place(p))
                isnothing(c) || append!(corners, place.(c))
            end
            push!(drawn, RGBAf(at(colors, i)) => [contour_code(p -> ctx.pixel * place(p), c) for c in outline])
            strokewidth, strokecolor = at(strokewidths, i), RGBAf(at(strokecolors, i))
            strokewidth > 0 && alpha(strokecolor) > 0 || continue
            placed = transform_outline(p -> ctx.pixel * place(p), outline)
            push!(strokes, strokecolor => [contour_code(identity, c) for c in stroke_outline(placed, strokewidth * ctx.pixel)])
        end
        TextBlock(drawn, strokes, isempty(corners) ? Rect2d(0, 0, 0, 0) : Rect2d(corners), plane)
    end
    # lines in LaTeX, like fraction bars
    segments, widths_, linecolors = get(:linesegments), get(:linewidths), get(:linecolors)
    for (k, i) in enumerate(1:2:length(segments))
        block = blocks[get(:lineindices)[i][1]]
        p, q = (Point2d((pixels .* (inv(block.rotation) * to_ndim(Vec3d, s, 0)))[Vec(1, 2)]) for s in segments[i:(i + 1)])
        p ≈ q && continue
        width = at(widths_, length(widths_) == length(segments) ? i : k) * pixels[2]
        color = at(linecolors, length(linecolors) == length(segments) ? i : k)
        d = normalize(q - p) * width / 2
        n = Vec2d(-d[2], d[1])
        bar = join((asy2(ctx.pixel * c) for c in (p - n, q - n, q + n, p + n)), "--") * "--cycle"
        push!(block.glyphs, RGBAf(color) => [bar])
    end
    return blocks
end

# One command per run of equal color. `name` is the Asymptote function and `arguments` are its first ones.
# `color_code` turns colors into the last one, and `lift` is the distance towards the viewer.
function draw_glyphs(ctx::Context, block::TextBlock, name, arguments, color_code = color -> paint(ctx, color); lift = 0.0)
    draw_glyphs(ctx, block.glyphs, name, arguments, color_code; lift)
    # parts of a stroke overlap, so each of them is filled on its own
    strokes = [color => [part] for (color, parts) in block.strokes for part in parts]
    return draw_glyphs(ctx, strokes, name, arguments, color_code; lift = lift + 0.3 * ctx.pixel)
end

function draw_glyphs(ctx::Context, glyphs::Vector{<:Pair}, name, arguments, color_code; lift)
    i = 1
    while i <= length(glyphs)
        color = glyphs[i][1]
        j = i
        while j < length(glyphs) && glyphs[j + 1][1] == color
            j += 1
        end
        if alpha(color) > 0
            print(ctx.io, name, "(", lift == 0 ? "" : "lift=$(asy(lift)),", arguments, ",new path[][]{")
            join(ctx.io, ("{" * join(g[2], ',') * "}" for g in glyphs[i:j]), ",\n")
            print(ctx.io, "},", color_code(color), ");\n")
        end
        i = j + 1
    end
    return
end

# Text that always faces the viewer
draw_text(ctx::Context, block::TextBlock, position, growth = depth_growth(ctx, position)) =
    draw_glyphs(ctx, block, "glyphs", growth_code(growth) * asy(position))
growth_code(growth) = growth == 1 ? "" : "growth=$(asy(growth)),"

# The viewer in HTML files gives some objects a special orientation, see `viewer_patches`: the labels of
# axes 1 to 3, flat arrow tips, and objects in front of everything else. It recognizes them by the value of `fresnel0`, which has no effect on
# objects without shading.
const TAG_UNIT = 0.001
const TIP_TAG = 4
const TOP_TAG = 5
# this and all higher values stand for the entries of `Context.arrows`
const ARROW_TAG = 10
tagged_material(ctx::Context, color, tag, width = "") = "material(black+opacity($(asy(alpha(color))))$width,emissivepen=$(asy(RGBf(color)))," *
    "specularpen=$(specular_pen(ctx, "black")),shininess=1,fresnel0=$(asy(TAG_UNIT * tag))$(depth_argument(ctx)))"

# Text that stays parallel to axis `i` and at the same distance from its middle, initially at `offset`
function draw_aligned_text(ctx::Context, block::TextBlock, middle, offset, out, i, growth = 1.0)
    ctx.labels[i] = (out, offset * ctx.pixel * growth)
    return draw_glyphs(ctx, block, "glyphs", "$(growth_code(growth))$(asy(middle)),$(asy2(offset * ctx.pixel))", color -> tagged_material(ctx, color, i))
end

# Text that is fixed in space. `x` and `y` are the directions of reading and of the top of the letters,
# with the length that a pixel should have.
function draw_embedded_text(ctx::Context, block::TextBlock, position, x, y)
    x, y = x / ctx.pixel, y / ctx.pixel
    z = cross(x, y) / norm(x)
    matrix = Mat4d(x..., 0, y..., 0, z..., 0, position..., 1)
    return draw_glyphs(ctx, block, "fixedglyphs", asy(matrix))
end

function draw_atomic(ctx::Context, plot::Makie.Text)
    planes, scale = clip_planes(ctx, plot), view_frame(ctx.info)[4]
    model = plot.transform_marker[] ? Mat3d(world_matrix(plot)[Vec(1, 2, 3), Vec(1, 2, 3)]) : Mat3d(I)
    for (p, block) in zip(world_points(plot), text_blocks(ctx, plot))
        isfinite_point(p) && is_inside(planes, p) || continue
        if plot.markerspace[] === :data
            x, y = (model * Vec3d(block.rotation * v) / scale for v in (Vec3d(1, 0, 0), Vec3d(0, 1, 0)))
            draw_embedded_text(ctx, block, p, x, y)
        else
            draw_text(ctx, block, p)
        end
    end
    return
end

# Text that is not a plot of the user, like axis labels, centered on its anchor.
function layout_text(ctx::Context, text, style; rotation = 0.0, align = (:center, :center))
    scene = Scene(camera = campixel!)
    plot = text!(
        scene, Point2f(0); text, fontsize = style.size, font = style.font, fonts = ctx.info.fonts,
        color = style.color, rotation = Float32(rotation), align
    )
    return only(text_blocks(ctx, plot))
end

# Like Asymptote's `label`, but for outlines instead of TeX strings.
const TEXT_CODE = """
// Objects without shading have this shininess if their material contains something else than their color
light light_of(material p) {return p.shininess == 1 ? currentlight : nolight;}
// Text has the same size at every distance from the (initial) camera.
real textscale(triple v, projection P) {
  return P.infinity ? 1 : dot(P.camera-v,unit(P.camera-P.target))/abs(P.camera-P.target);
}
void glyphs(triple v, pair offset=0, path[][] g, material p, real lift=0, real growth=1) {
  light light=light_of(p);
  picture pic=currentpicture;
  surface s;
  g=sequence(new path[](int i) {return shift(offset)*g[i];},g.length);
  for(path[] c : g) s.append(surface(c));
  if(lift != 0) s=shift(lift*Z)*s;
  pic.add(new void(frame f, transform3 t, picture pic2, projection P) {
    triple V=t*v;
    real k=growth*textscale(V,P);
    transform3 T=transform3(P)*scale3(k);
    render R=render(interaction(Billboard,V));
    if(is3D()) {
      begingroup3(f,"text");
      if(prc()) {
        frame f1,f2;
        begingroup3(f1,"text");
        begingroup3(f2,R);
        for(patch S : s.s) draw3D(f2,S,p,light,R);
        endgroup3(f2);
        add(f1,T*f2);
        endgroup3(f1);
        add(f,shift(V)*f1);
      } else
        for(patch S : (shift(V)*T*s).s) draw3D(f,S,p,light,R);
      endgroup3(f);
    }
    if(pic2 != null)
      for(path[] c : g) fill(project(V,P.t),pic2,scale(k)*c,(pen) p);
  },true);
  transform3 T=transform3(currentprojection)*scale3(growth*textscale(v,currentprojection));
  path3[] G;
  for(path[] c : g) G.append(T*path3(c));
  pic.addBox(v,v,min(G),max(G));
}
// A flat shape that faces the viewer, transformed by A. Either of fixed size, or `fixedsize=false` for a size in
// data units. `lift` is the distance towards the viewer.
transform3 flat3(transform A, real lift=0) {
  return new real[][] {{A.xx,A.xy,0,A.x},{A.yx,A.yy,0,A.y},{0,0,1,lift},{0,0,0,1}};
}
surface flatsurface(path[][] g) {
  surface s;
  for(path[] c : g) s.append(surface(c));
  return s;
}
void marker(triple v, surface s, path[][] g, transform A=identity, material p, real lift=0, bool fixedsize=true) {
  picture pic=currentpicture;
  light light=light_of(p);
  surface S=flat3(A,lift)*s;
  pic.add(new void(frame f, transform3 t, picture pic2, projection P) {
    triple V=t*v;
    real k=fixedsize ? textscale(V,P) : 1;
    transform3 T=transform3(P)*scale3(k);
    render R=render(interaction(Billboard,V));
    if(is3D()) {
      begingroup3(f,"marker");
      if(prc()) {
        frame f1,f2;
        begingroup3(f1,"marker");
        begingroup3(f2,R);
        for(patch q : S.s) draw3D(f2,q,p,light,R);
        endgroup3(f2);
        add(f1,T*f2);
        endgroup3(f1);
        add(f,shift(V)*f1);
      } else
        for(patch q : (shift(V)*T*S).s) draw3D(f,q,p,light,R);
      endgroup3(f);
    }
    if(pic2 != null)
      for(path[] c : g) fill(project(V,P.t),pic2,scale(k)*A*c,(pen) p);
  },true);
  transform3 T=transform3(currentprojection)*scale3(fixedsize ? textscale(v,currentprojection) : 1)*flat3(A);
  path3[] G;
  for(path[] c : g) G.append(T*path3(c));
  pic.addBox(v,v,min(G),max(G));
}
void flattip(triple v, triple tip, triple a, triple b, material p) {
  picture pic=currentpicture;
  pic.add(new void(frame f, transform3 t, picture, projection) {
    if(is3D())
      draw3D(f,patch(t*(tip--a--b--cycle)),p,currentlight,render(interaction(Billboard,t*v)));
  },true);
  pic.addPoint(v);
}
// A flat shape at v, in the plane of the directions d and n. Either with a special orientation in HTML files, or fixed.
void flatshape(triple v, triple d, triple n, path[][] g, material p, bool turns) {
  triple z=unit(cross(d,n));
  transform3 T=new real[][] {{d.x,n.x,z.x,v.x},{d.y,n.y,z.y,v.y},{d.z,n.z,z.z,v.z},{0,0,0,1}};
  surface shape=T*flatsurface(g);
  if(turns) {
    light light=light_of(p);
    picture pic=currentpicture;
    pic.add(new void(frame f, transform3 t, picture, projection) {
      if(is3D())
        for(patch q : (t*shape).s) draw3D(f,q,p,light,render(interaction(Billboard,t*v)));
    },true);
    pic.addPoint(v);
  } else draw(shape,p,light=light_of(p));
}
void fixedglyphs(transform3 T, path[][] g, material p, real lift=0) {
  surface s;
  for(path[] c : g) s.append(surface(c));
  draw(T*shift(lift*Z)*s,p,light=light_of(p));
  if(lift != 0) draw(T*shift(-lift*Z)*s,p,light=light_of(p));
}
"""
