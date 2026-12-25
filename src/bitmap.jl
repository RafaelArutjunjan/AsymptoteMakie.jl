# Bitmaps: Asymptote draws the 3D scenes, CairoMakie everything else.

# An Asymptote process that draws one image after another. Asymptote needs a window to draw with OpenGL. It stays
# minimized, and with a single process, there is only one of them for a whole animation.
mutable struct Renderer
    config::ScreenConfig
    dir::String
    process::Union{Nothing, Base.Process}
    output::Pipe
    count::Int
    # its shaders, as name => content
    shaders::Vector{Pair{String, String}}
    timer::Union{Nothing, Timer}
    lock::ReentrantLock
end

function Renderer(config::ScreenConfig)
    renderer = Renderer(config, mktempdir(), nothing, Pipe(), 0, Pair{String, String}[], nothing, ReentrantLock())
    # finalizers must not wait for anything
    return finalizer(r -> (@async close(r); nothing), renderer)
end

# the smallest distance from the camera that is drawn, relative to the distance of its target
const NEAREST = 0.01

# Asymptote usually fits the image to everything that is drawn. Here, it only contains the viewport of the scene, seen by
# the same camera as in Makie. `unit` is the length of one unit in bp, and `offset` the position of the camera's
# target relative to the middle of the image, divided by its size.
image_code(config::ScreenConfig) = """
void image(string name, real width, real height, real unit, pair offset) {
  transform3 t=scale3(unit);
  projection P=t*currentprojection;
  frame f=currentpicture.fit3(t,null,P);
  transform3 modelview=P.T.modelview;
  f=modelview*f;
  triple target=modelview*P.target;
  real distance=abs(P.camera-P.target);
  triple m=min3(f), M=max3(f);
  real front=M.z+0.01*distance, back=m.z-0.01*distance;
  if(!P.infinity) {
    // whatever is too close to the camera or behind it is cut off
    front=min(front,-$NEAREST*distance);
    back=min(back,2*front);
  }
  real middle=0.5*(front+back);
  if(P.infinity) f=shift(offset.x*width-target.x,offset.y*height-target.y,0)*f;
  m=(-0.5*width,-0.5*height,back);
  M=-(m.x,m.y,-front);
  transform3 s=inverse(modelview)*shift(0,0,middle);
  light L=modelview*currentlight;
  if(P.infinity && L.position.length % 3 == 1) // the positions of lights, see `light_rows`
    for(int i=1; i < L.position.length; i += 3)
      if(L.diffuse[i+2][0] >= 2) L.position[i] += (offset.x*width-target.x,offset.y*height-target.y,0);
  shipout3(name,f,"eps",width,height,P.infinity ? 0 : 2*aTan(0.5*height/distance),1,m,M,
           P.infinity ? (0,0) : offset,(0,0),inverse(t)*s,s,
           L.background(),L.position,L.diffuse,$(has_new_renderer(config) ? "" : "L.specular,")false);
}
"""

# Moves a point towards the camera, in front of everything else. It stays at the same place in the image.
function in_front(info::SceneInfo, p, order)
    distance = norm(info.eye - info.lookat)
    info.orthographic && return p + (1 + 0.01order) * 5 * normalize(info.eye - info.lookat) * distance
    return info.eye + (2 - 0.5order) * NEAREST / text_scale(info, p) * (p - info.eye)
end

const READY = "AsymptoteMakie: ready"
# seconds without a new image until the process ends
const IDLE_TIME = 20
# Asymptote keeps everything it has loaded
const IMAGES_PER_PROCESS = 200

function start!(renderer::Renderer)
    write_files(renderer.dir, renderer.shaders)
    write(
        joinpath(renderer.dir, "server.asy"), """
        $(program_header(renderer.config, :png))
        $(image_code(renderer.config))
        file commands=input("");
        while(true) {
          string name=commands;
          if(eof(commands) || name == "") break;
          currentpicture=new picture;
          currentlight=Viewport;
          eval("include \\""+name+"\\";",true);
          write("$READY",endl);
          flush(stdout);
        }
        """
    )
    cmd = Cmd(`$(renderer.config.asy) -noView -f png $(image_flags(renderer.config)) server.asy`; dir = renderer.dir, ignorestatus = true)
    renderer.output = output = Pipe()
    renderer.process = try
        open(pipeline(cmd; stdout = output, stderr = output), "w")
    catch e
        e isa Base.IOError || rethrow()
        error(missing_asymptote(renderer.config))
    end
    close(output.in)
    renderer.count = 0
    return renderer
end

function Base.close(renderer::Renderer)
    lock(renderer.lock) do
        isnothing(renderer.timer) || close(renderer.timer)
        renderer.timer = nothing
        isnothing(renderer.process) || close(renderer.process)
        renderer.process = nothing
    end
    return
end

# The image that is drawn by `code`, with `resolution` pixels per bp. `view` are the other arguments of `image`.
function draw_image(renderer::Renderer, code::String, view, resolution, shaders = renderer.shaders)
    return lock(renderer.lock) do
        isnothing(renderer.timer) || close(renderer.timer)
        renderer.count >= IMAGES_PER_PROCESS && close(renderer)
        # they are only read once
        renderer.shaders == shaders || (close(renderer); renderer.shaders = shaders)
        (isnothing(renderer.process) || !process_running(renderer.process)) && start!(renderer)
        renderer.count += 1
        name = "image$(renderer.count)"
        path, image = joinpath.(renderer.dir, (name * ".asy", name * ".eps"))
        write(
            path, "settings.render=$(asy(resolution));\nsettings.antialias=$SMOOTHING;\n", code,
            "image(\"$name\",$(join(asy.(view), ',')));\n"
        )
        messages = String[]
        try
            println(renderer.process, name * ".asy")
            flush(renderer.process)
        catch e
            e isa Base.IOError || rethrow() # the messages tell why it has ended
        end
        while true
            line = readline(renderer.output; keep = true)
            chomp(line) == READY && break
            if isempty(line)
                close(renderer)
                asymptote_error(join(messages))
            end
            push!(messages, line)
        end
        isfile(image) || asymptote_error(join(messages))
        pixels = read_image(read(image))
        rm(path), rm(image)
        renderer.timer = Timer(_ -> close(renderer), IDLE_TIME)
        return pixels
    end
end

# The bitmap in an EPS file of Asymptote. It writes its other formats by converting this one with Ghostscript, which
# takes several times as long as everything else.
function read_image(eps::Vector{UInt8})
    start, stop = findfirst(b"\nimage\n", eps), findlast(b"~>", eps)
    header = isnothing(start) ? "" : String(eps[1:last(start)])
    sizes = [match(Regex("/$name (\\d+)"), header) for name in ("Width", "Height")]
    if isnothing(stop) || any(isnothing, sizes) || !occursin("/DeviceRGB", header) || !occursin("/ASCII85Decode", header)
        error("This version of Asymptote writes images that AsymptoteMakie cannot read.")
    end
    m, n = (parse(Int, s[1]) for s in sizes)
    data = decode_ascii85(view(eps, (last(start) + 1):(first(stop) - 1)))
    occursin("/FlateDecode", header) && (data = inflate(data, 3 * m * n))
    length(data) >= 3 * m * n || error("Asymptote wrote an incomplete image.")
    pixels = Matrix{RGB{N0f8}}(undef, n, m)
    for column in 1:m, row in 1:n
        i = 3 * ((n - row) * m + column - 1) # rows are stored from bottom to top
        pixels[row, column] = RGB(reinterpret(N0f8, data[i + 1]), reinterpret(N0f8, data[i + 2]), reinterpret(N0f8, data[i + 3]))
    end
    return pixels
end

function write_bytes!(bytes, count, value::UInt32, n)
    for k in 1:n
        bytes[count + k] = (value >> (32 - 8k)) % UInt8
    end
    return count + n
end

function decode_ascii85(text)
    bytes = Vector{UInt8}(undef, 4 * length(text) + 4) # a single `z` stands for four bytes
    count, value, digits = 0, UInt32(0), 0
    for c in text
        if c == UInt8('z') && digits == 0
            count = write_bytes!(bytes, count, value, 4)
        elseif UInt8('!') <= c <= UInt8('u')
            value, digits = UInt32(85) * value + UInt32(c - UInt8('!')), digits + 1
            if digits == 5
                count = write_bytes!(bytes, count, value, 4)
                value, digits = UInt32(0), 0
            end
        end
    end
    if digits > 1 # the last group can be shorter
        for _ in (digits + 1):5
            value = UInt32(85) * value + UInt32(84)
        end
        count = write_bytes!(bytes, count, value, digits - 1)
    end
    return resize!(bytes, count)
end

# the zlib that Cairo uses

function inflate(data::Vector{UInt8}, size)
    out, written = Vector{UInt8}(undef, size), Ref{Culong}(size)
    status = ccall((:uncompress, libz), Cint, (Ptr{UInt8}, Ref{Culong}, Ptr{UInt8}, Culong), out, written, data, length(data))
    status == 0 || error("Could not read the image written by Asymptote (zlib error $status).")
    return resize!(out, written[])
end

# Copies `image` to `to` with its center at `center` (from the top left), where `condition(row, column, color)` is true.
paste!(to::AbstractMatrix, image::AbstractMatrix, center) = paste!(Returns(true), to, image, center)
function paste!(condition, to::AbstractMatrix, image::AbstractMatrix, center)
    offset = round.(Int, center .- size(image) ./ 2)
    rows, columns = (max(1, 1 + o):min(n, m + o) for (o, n, m) in zip(offset, size(to), size(image)))
    for column in columns, row in rows
        color = image[row - offset[1], column - offset[2]]
        condition(row, column, color) && (to[row, column] = color)
    end
    return to
end

# Averages of k×k pixels, for smooth edges
function shrink(image::AbstractMatrix{C}, k) where {C}
    k == 1 && return image
    n, m = size(image) .÷ k
    return [
        C(sum(i -> RGB{Float32}(image[i]), CartesianIndices((k * (a - 1) .+ (1:k), k * (b - 1) .+ (1:k)))) / k^2)
            for a in 1:n, b in 1:m
    ]
end

# images are drawn with this factor and then reduced, for smooth edges
const SMOOTHING = 2

# An image of `region` of the figure with a single scene, without 2D content. `pixels` is the number of pixels per unit.
function scene_image(renderer::Renderer, info::SceneInfo, config::ScreenConfig, pixels, region = info.scene.viewport[]; kw...)
    code, ctx = scene_code(info, config, :png; kw...)
    w, h = size_2d = Vec2d(widths(region))
    target = minimum(info.scene.viewport[]) .+ to_pixel(info, info.lookat)
    offset = (target .- minimum(region)) ./ size_2d .- 0.5
    view = (w * ctx.unit, h * ctx.unit, view_frame(info)[4] * ctx.unit, Point2d(offset))
    large = draw_image(renderer, code, view, pixels / ctx.unit, image_shader_files(ctx))
    # the size is rounded up
    n, m = SMOOTHING .* round.(Int, pixels .* (h, w))
    size(large) == (n, m) && return shrink(large, SMOOTHING)
    return shrink(paste!(fill(RGB{N0f8}(background(info)), n, m), large, (n, m) ./ 2), SMOOTHING)
end

# The 2D content of a figure as an image with premultiplied alpha
function flat_image(root::Scene, figlike, pixels)
    screens = copy(root.current_screens)
    image = Makie.colorbuffer(figlike; backend = CairoMakie, update = false, px_per_unit = pixels)
    append!(empty!(root.current_screens), screens) # otherwise there is a new one for every frame
    return image
end

# for colors with premultiplied alpha
function over(top, below::C) where {C}
    a = 1 - Float32(alpha(top))
    return C(map(x -> clamp(x, 0, 1), (red(top) + a * red(below), green(top) + a * green(below), blue(top) + a * blue(below)))...)
end

# for labels outside of the scene of an axis, in units of Makie
const LABEL_MARGIN = 100

# All 3D scenes of a figure, without its 2D content
function render_scenes(root::Scene, figlike, infos::Vector{SceneInfo}, config::ScreenConfig, renderer::Renderer)
    pixels = config.px_per_unit
    size_2d = round.(Int, pixels .* reverse(widths(root.viewport[])))
    image = fill(RGB{N0f8}(figure_background(root)), size_2d...)
    for info in infos
        viewport = Rect2d(info.scene.viewport[])
        # the labels of an axis can reach beyond its scene
        margin = isnothing(info.axis) ? 0 : LABEL_MARGIN
        low = max.(minimum(viewport) .- margin, min.(minimum(viewport), 0))
        high = min.(maximum(viewport) .+ margin, max.(maximum(viewport), widths(root.viewport[])))
        region = Rect2d(low, high - low)
        part = scene_image(renderer, info, config, pixels, region; title = false, screen_space = isnothing(get_figure(figlike)))
        to_rows_columns(p) = pixels .* (widths(root.viewport[])[2] - p[2], p[1])
        (bottom, left), (top, right) = to_rows_columns.((minimum(viewport), maximum(viewport)))
        center = to_rows_columns((low .+ high) ./ 2)
        behind = RGB{N0f8}(background(info))
        paste!(image, part, center) do row, column, color
            # only the scene itself covers what is behind it
            return (top < row <= bottom && left < column <= right) || color != behind
        end
    end
    return image
end

render_bitmap(root::Scene, figlike, config::ScreenConfig, renderer::Renderer) =
    with_smooth_2d(() -> render_figure_bitmap(root, figlike, config, renderer), config)

function render_figure_bitmap(root::Scene, figlike, config::ScreenConfig, renderer::Renderer)
    pixels = config.px_per_unit
    infos = isempty(scene_candidates(root, figlike)) ? SceneInfo[] : select_scenes(root, figlike, nothing)
    image = render_scenes(root, figlike, infos, config, renderer)
    top = isempty(infos) ? flat_image(root, figlike, pixels) :
        render_overlay(root, figlike, [i.scene for i in infos], () -> flat_image(root, figlike, pixels))
    return blend!(image, top)
end

function blend!(image, top)
    for i in CartesianIndices(image)
        checkbounds(Bool, top, i) && (image[i] = over(top[i], image[i]))
    end
    return image
end

# `record` only passes the scene of a figure, not the figure itself with its axes and legends.
function find_figure(root::Scene)
    figure = Makie.current_figure()
    isnothing(figure) || figure.scene !== root || return figure
    # The layout follows the size of the scene, so it is one of the listeners, and knows its figure
    seen, queue = Base.IdSet{Any}(), Any[root.viewport]
    while !isempty(queue) && length(seen) < 100_000
        x = popfirst!(queue)
        x isa Figure && x.scene === root && return x
        (x isa Union{Nothing, Module, Type, Symbol, String, Scene, Figure, Task} || isbits(x) || x in seen) && continue
        push!(seen, x)
        if x isa Array
            isbitstype(eltype(x)) || append!(queue, (x[i] for i in eachindex(x) if isassigned(x, i)))
        else
            append!(queue, (getfield(x, i) for i in 1:nfields(x) if isdefined(x, i) && !Base.isfieldatomic(typeof(x), i)))
        end
    end
    return nothing
end
