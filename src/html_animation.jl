# Animations in HTML files. Every frame is a page written by Asymptote, see `run_asymptote`. All of them are drawn by a
# single viewer, which gets the objects of each frame. Parts that do not change are only stored once.
#
# The plots of all frames are written as seen from the camera of the first frame. When the camera moves, the
# viewer moves all objects instead (`Motion`), such that plots that do not change are still only stored once.

# What Asymptote wrote for one frame of a 3D scene
struct PageParts
    lights::Vector{String}
    materials::Vector{String}
    centers::Vector{String}
    # JavaScript for each object, as the code before and after its numbers of the center and the material, where
    # the first one is 0 without a center
    objects::Vector{Tuple{String, Int, Int, String}}
    bounds::NTuple{2, Vec3d}
    background::String
end

struct SceneFrame
    view::SceneInfo
    parts::Task
    orientation::String
    # see `Motion`
    reach::Float64
end

mutable struct HTMLStream
    root::Scene
    figlike::Any
    config::ScreenConfig
    whole_figure::Bool
    # the 3D scenes in the first frame
    infos::Vector{SceneInfo}
    # how all frames are written, see `reference_view`
    references::Vector{SceneInfo}
    entries::Vector{LegendArea}
    # shared by all frames, for each scene
    warned::Vector{Set{Any}}
    matcaps::Vector{Dict{UInt64, Tuple{Int, Matrix{RGBf}}}}
    last_contexts::Vector{Any}
    frames::Vector{Vector{SceneFrame}}
    # frames with the same program are only drawn once
    tasks::Dict{String, Task}
    running::Base.Semaphore
    # unique 2D content, and its number for each frame
    overlays::Dict{Vector{UInt8}, Int}
    overlay::Vector{Int}
    tick_controller::Any
end

"""
    recordframe!(io::HTMLStream)

Add the current state of the figure to the animation, see [`record_html`](@ref).
"""
Makie.recordframe!(io::HTMLStream) = with_smooth_2d(() -> record_html_frame!(io), io.config)

function record_html_frame!(io::HTMLStream)
    (; root, figlike, config) = io
    infos = isempty(scene_candidates(root, figlike)) ? SceneInfo[] : select_scenes(root, figlike, nothing)
    flat = flat_blocks(figlike)
    if isempty(io.overlay)
        io.infos = infos
        io.references = reference_view.(infos)
        io.whole_figure = length(infos) != 1 || length(blocks_3d(figlike)) == 1
        append!(io.warned, [Set{Any}() for _ in infos])
        append!(io.matcaps, [valtype(io.matcaps)() for _ in infos])
        resize!(io.last_contexts, length(infos))
        append!(io.frames, [SceneFrame[] for _ in infos])
    end
    [i.scene for i in infos] == [i.scene for i in io.infos] ||
        throw(ArgumentError("The 3D axes of a figure cannot be added or removed during an animation."))
    entries = io.whole_figure && config.controls ? legend_entries(flat, [i.scene for i in infos]) : LegendArea[]
    isempty(io.overlay) && (io.entries = entries)
    layers = IdDict{Any, Int}(plot => layer for entry in entries for (plot, layer) in entry.plots)
    for (k, info) in enumerate(infos)
        motion = Motion(info, io.warned[k], io.matcaps[k])
        code, ctx = asymptote_code(
            seen_like(info, io.references[k]), config, :html; layers, motion, title = !io.whole_figure, screen_space = !io.whole_figure
        )
        io.last_contexts[k] = ctx
        parts = get!(io.tasks, code) do
            # Only this many frames are in memory at the same time
            Base.acquire(io.running)
            first_page = isempty(io.overlay)
            return @async try
                html = String(run_asymptote((code, ctx), config, :html; patch = false))
                page_parts(html), first_page ? html : ""
            finally
                Base.release(io.running)
            end
        end
        yield()
        istaskfailed(parts) && fetch_frame(parts, length(io.overlay) + 1)
        _, sides, arrows = orientation_arrays(ctx)
        push!(io.frames[k], SceneFrame(info, parts, "$sides,$arrows", motion.reach[]))
    end
    svg = if isempty(infos)
        cairo_file(figlike, MIME"image/svg+xml"())
    elseif io.whole_figure
        render_overlay(root, figlike, [i.scene for i in infos], MIME"image/svg+xml"())
    else
        UInt8[]
    end
    push!(io.overlay, get!(() -> length(io.overlays), io.overlays, svg))
    isnothing(io.tick_controller) || Makie.next_tick!(io.tick_controller)
    return
end

function fetch_frame(task::Task, number)
    try
        return fetch(task)
    catch e
        error_ = e isa TaskFailedException ? e.task.result : e
        error_ isa ErrorException && occursin("camera too close", error_.msg) || throw(error_)
        throw(ErrorException("Frame $number cannot be drawn: a plot or a label is too close to the camera or behind it."))
    end
end

# ---------------------------------------------------------------- reading Asymptote's pages

const TRIANGLES_END = r"^(triangles\()(\d+),(\d+)"m
# where each function of the viewer has the numbers of its center and material
const OBJECT_PATTERNS = (
    r"^patch\(" => r"^(\],)(\d+),(\d+)"m,
    r"^curve\(" => r"^(\],)(\d+),(\d+)"m,
    r"^tube\(" => r"^(\],[^,\]]+,)(\d+),(\d+)"m,
    r"^(sphere|disk)\(" => r"^(\w+\(\[[^\]]*\],[^,]+,)(\d+),(\d+)",
    r"^cylinder\(" => r"^(\w+\(\[[^\]]*\],[^,]+,[^,]+,)(\d+),(\d+)",
    r"^pixel\(" => r"^(pixel\(\[[^\]]*\],[^,]+,)()(\d+)",
    r"^Positions=" => TRIANGLES_END,
)

unknown_page() = error("This version of Asymptote writes HTML files that AsymptoteMakie cannot turn into an animation.")

function page_parts(html::String)
    data = SubString(html, scene_script(html))
    property(name) = (m = match(Regex("document\\.asy\\.$name=\\[([^\\]]*)\\]"), data); isnothing(m) ? unknown_page() : m[1])
    numbers(name) = parse.(Float64, strip.(split(property(name), ',')))
    lights, materials, centers, objects = String[], String[], String[], Tuple{String, Int, Int, String}[]
    for block in eachsplit(data, "\n\n")
        block = strip(block)
        if startswith(block, "light(")
            append!(lights, m.match for m in eachmatch(r"light\([^()]*\);", block))
        elseif startswith(block, "material(")
            push!(materials, replace(block, '\n' => ""))
        elseif startswith(block, "document.asy.Centers")
            append!(centers, m.match for m in eachmatch(r"^\[[^\[\]]*\]"m, block))
        elseif !isempty(block) && !startswith(block, "document.asy.")
            push!(objects, object_parts(block))
        end
    end
    return PageParts(
        lights, materials, centers, objects, (Vec3d(numbers("minBound")), Vec3d(numbers("maxBound"))),
        "[$(property("background"))]"
    )
end

function object_parts(block)
    k = findfirst(p -> occursin(first(p), block), OBJECT_PATTERNS)
    isnothing(k) && unknown_page()
    m = match(last(OBJECT_PATTERNS[k]), block)
    isnothing(m) && unknown_page()
    compact(s) = replace(s, '\n' => "")
    start, stop = m.offset + ncodeunits(m[1]), m.offset + ncodeunits(m.match)
    center = isempty(m[2]) ? 0 : parse(Int, m[2])
    return compact(SubString(block, 1, prevind(block, start))), center, parse(Int, m[3]), compact(SubString(block, stop))
end

# ---------------------------------------------------------------- the camera

# The view as a rotation and shift of the scene, and how much larger it is than without perspective at distance 1
function rigid_view(info::SceneInfo)
    x, y, z, scale = view_frame(info)
    R = Mat3d(x..., y..., z...)'
    t = -R * info.eye
    size = scale / widths(info.view.viewport)[2]
    M = Mat4d(R[:, 1]..., 0, R[:, 2]..., 0, R[:, 3]..., 0, t..., 1)
    return M, info.orthographic ? size : size * norm(info.eye - info.lookat)
end

# All frames are written as seen from the camera of the first one, and the viewer moves them. Asymptote cannot draw anything
# that is close to the camera or behind it. With perspective, the frames are thus written as seen from further away.
reference_view(info::SceneInfo) = info.orthographic ? info : seen_from_afar(info, 10)

# How far Asymptote moved everything on the page, which depends on what is drawn in orthographic views. The first object
# is in a corner of the viewport, see `viewport_code`.
function page_shift(page::PageParts, first_view::SceneInfo)
    first_view.orthographic || return nothing
    m = match(r"^patch\(\[\[([^\]]*)\]", first(first(page.objects)))
    isnothing(m) && unknown_page()
    V, _ = rigid_view(first_view)
    expected = view_frame(first_view)[4] * apply(V, viewport_corner(first_view, -1, -1))
    shift = expected - Vec3d(parse.(Float64, split(m[1], ','))...)
    return norm(shift) < 0.05 ? nothing : shift
end

# How the viewer has to move what was written as seen from `reference` to show the scene like in the current one, with the zoom. The camera is at
# the origin of the page.
function camera_motion(view::SceneInfo, first_view::SceneInfo, reference::SceneInfo)
    same(a, b) = isapprox(a, b; rtol = 1.0e-6, atol = 1.0e-9)
    (V, size), (_, size0), (V0, _) = rigid_view(view), rigid_view(first_view), rigid_view(reference)
    zoom = same(size, size0) ? 1.0 : size / size0
    same(V, V0) && return nothing, zoom
    pixels = view_frame(first_view)[4]
    to_page = Mat4d(pixels, 0, 0, 0, 0, pixels, 0, 0, 0, 0, pixels, 0, 0, 0, 0, 1)
    return to_page * V * inv(V0) * inv(to_page), zoom
end

# ---------------------------------------------------------------- writing the page

# Numbers everything in the order of its first use, with the frame where that was
struct Registry
    ids::Dict{String, Int}
    frames::Vector{Int}
    new::Vector{String}
end
Registry() = Registry(Dict(), [], [])
# the number (from 0) of `text` in frame `k`
number!(r::Registry, text, k) = get!(r.ids, text) do
    push!(r.frames, k)
    push!(r.new, text)
    return length(r.ids)
end
take_new!(r::Registry) = (new = copy(r.new); empty!(r.new); new)

# The code for all frames of a scene. `needs` are the frames whose code has to be loaded before a frame is shown.
function scene_payloads(frames::Vector{SceneFrame}, pages::Vector{PageParts}, reference::SceneInfo)
    materials, centers, objects = Registry(), Registry(), Registry()
    payloads, needs = String[], Vector{Int}[]
    light_count = maximum(p -> length(p.lights), pages)
    # dark lights, so that the shaders are the same for all frames
    lights = [join([p.lights; fill("light([0,0,1],[0,0,0]);", light_count - length(p.lights))]) for p in pages]
    cameras = [camera_motion(f.view, first(frames).view, reference) for f in frames]
    shifts = [page_shift(page, first(frames).view) for page in pages]
    # The viewer only draws inside of the viewport, so labels that reach further would be cut off
    fit = 1 / clamp(maximum(f -> f.reach, frames), 1.0, 1.5)
    moving = any(c -> !isnothing(c[1]) || c[2] != 1, cameras)
    for (k, (frame, page)) in enumerate(zip(frames, pages))
        starts = length(materials.ids), length(centers.ids), length(objects.ids)
        material = [number!(materials, m, k) for m in page.materials]
        center = [number!(centers, c, k) for c in page.centers]
        runs = Int[]
        for (before, c, m, after) in page.objects
            numbers = startswith(before, "pixel(") ? "$(material[m + 1])" : "$(c == 0 ? 0 : center[c] + 1),$(material[m + 1])"
            id = number!(objects, before * numbers * after, k)
            !isempty(runs) && runs[end] == id ? (runs[end] += 1) : push!(runs, id, id + 1)
        end
        used = unique!([materials.frames[material .+ 1]; centers.frames[center .+ 1]; [objects.frames[i + 1] for n in 1:2:length(runs) for i in runs[n]:(runs[n + 1] - 1)]])
        push!(needs, sort!(unique!([k - 1; used .- 1; (needs[u] for u in used if u < k)...])))
        camera, zoom = cameras[k]
        io, numbers = IOBuffer(), UInt8[]
        print(io, "asyAddMaterials(", starts[1], ",() => {", take_new!(materials)..., "});")
        println(io, "asyAddCenters(", starts[2], ",", list_code(numbers, join(take_new!(centers), ',')), ");")
        pack_blocks!(io, numbers, take_new!(objects); mark = true)
        print(
            io, "asyFrames[", k - 1, "]={runs:[", join(runs, ','), "],camera:",
            !moving ? "null" : js(something(camera, Mat4d(I))), ",zoom:", js(zoom * fit), ",pivot:", js(-norm(frame.view.eye - frame.view.lookat) * view_frame(reference)[4]), ",shift:", isnothing(shifts[k]) ? "null" : js(shifts[k]),
            ",orientation:[", frame.orientation, "],background:", page.background,
            allequal(lights) ? "" : ",lights:() => {$(lights[k])}", "};"
        )
        push!(payloads, packed(String(take!(io)), numbers))
    end
    starts = cumsum([0; [count(==(k), objects.frames) for k in eachindex(frames)]])[1:(end - 1)]
    material_count = maximum(p -> length(p.materials), pages)
    return (; payloads, needs, starts, material_count, lights = first(lights), view = first(frames).view, bounds = common_bounds(frames, pages, first.(cameras), shifts))
end

# The range of depths of all frames, from the page coordinates of their corners
function common_bounds(frames, pages, cameras, shifts)
    info = first(frames).view
    _, _, _, scale = view_frame(info)
    lo, hi = Inf, -Inf
    for (page, camera, shift) in zip(pages, cameras, shifts), corner in Iterators.product(zip(page.bounds...)...)
        p = Vec3d(corner) + something(shift, Vec3d(0))
        z = isnothing(camera) ? p[3] : apply(camera, p)[3]
        lo, hi = min(lo, z), max(hi, z)
    end
    # nothing can be behind the camera
    info.orthographic || (hi = min(hi, -0.02 * scale * norm(info.eye - info.lookat)))
    return lo, hi
end

# The page of the first frame without its objects
function animated_page(html::String, ctx::Context, scene)
    info, range = scene.view, scene_script(html)
    w, h = widths(info.view.viewport)
    offset = (w, h) ./ 2 .- to_pixel(info, info.lookat)
    data = SubString(html, range)
    # `size` is the same in all frames, but Asymptote's values depend on labels that reach beyond it
    angle = info.orthographic ? 0.0 : 2atan(h / 2 / (view_frame(info)[4] * norm(info.eye - info.lookat)))
    lo, hi = scene.bounds
    values = (
        "canvasWidth" => round(Int, w), "canvasHeight" => round(Int, h), "angleOfView" => js(angle), "initialZoom" => 1,
        "minBound" => js((offset[1] - w / 2, offset[2] - h / 2, lo)), "maxBound" => js((offset[1] + w / 2, offset[2] + h / 2, hi)),
    )
    for (name, value) in values
        data = replace(data, Regex("document\\.asy\\.$name=[^;]*;") => "document.asy.$name=$value;")
    end
    first_object = findfirst(r"^(light|material|patch)\("m, data)
    isnothing(first_object) && unknown_page()
    header = data[1:prevind(data, first(first_object))]
    page = string(
        SubString(html, 1, prevind(html, first(range))), header, scene.lights, "\ndocument.asy.Centers=[];\n",
        SubString(html, last(range) + 1)
    )
    page = String(patch_viewer(page, ctx))
    return replace(page, "<head>" => "<head>$UNPACK_SCRIPT<script>window.asyMaterialCount=$(scene.material_count);</script>"; count = 1)
end

# ---------------------------------------------------------------- the viewer and the player

# Further changes to Asymptote's viewer (see `viewer_patches`):
# * Objects are split into triangles only once for each frame, unless the zoom changes (`asyEpoch`). The numbers of
#   their materials in the tables for the graphics card can differ between frames (`asyTableIndex`).
# * An additional transformation of the scene, `asyCamera`.
const ANIMATION_PATCHES = (
    # for `asyShow`, which replaces the objects
    controls = "function @draw(){" => "function @draw(){window.asyReset=@reset;window.asyRedraw=() => {@remesh=!0;@draw()};@remesh&&++asyEpoch;",
    cache = "if(!@remesh&&this.Onscreen)return void this.append();" =>
        "if(!@remesh&&this.Onscreen&&this.asyEpoch===asyEpoch)return asyReindex(this,asyIndex),void this.append();",
    epoch = "this.Onscreen=!0,this.process(" => "this.Onscreen=!0,this.asyEpoch=asyEpoch,this.asyIndex=asyIndex,this.process(",
    index = "this.setMaterialIndex()," => "this.setMaterialIndex(),asyIndex=@index,",
    camera = r"(@mat3\.fromMat4\([\w$]+,@view\))" => s"asyCamera&&@mat4.multiply(@view,@view,asyCamera),\1",
    drag = r"(function [\w$]+\(t,e,\w,\w=1\)\{)" => s"\1asyFollow=!1;",
    keys = "@mat4.rotate(@rotation,@rotation," => "asyFollow=!1,@mat4.rotate(@rotation,@rotation,",
    home = "@lastzoom=@zoom=@asy.zoom0," => "@lastzoom=@zoom=@asy.zoom0*asyZoom,",
    pivot = "@pivot.z=.5*(@asy.minBound[2]+@asy.maxBound[2])" => "@pivot.z=asyPivot",
    # the size of a pixel where the object is seen
    depth_size = "this.Min[2]/@asy.maxBound[2]" => "asyDepth(this)/@asy.maxBound[2]",
    reset = "function @reset(){" => "function @reset(){asyFollow=!0;asyCurrent&&(asyZoom=asyCurrent.zoom,asyPivot=asyCurrent.pivot,asyMotion=asyCurrent.camera,asyMove());",
    material_count = r"@count=[\w$.]+\([\w$.]+\(@count,@materials\.length\),@limit\)" => "@count=Math.min(Math.max(@count,asyMaterialCount),@limit)",
    shared_count = r"[\w$.]+\(@materials\.length,@limit\)>@count" => "Math.min(asyMaterialCount,@limit)>@count",
    # Variables of this code need long names, as those of the viewer (`@name`) could be any short ones.
    frames = r"((?:globalThis\.)?window\.webGLStart=function\(\)\{)" => SubstitutionString(replace(
        raw"""
        let asyEpoch=0,asyIndex=0,asyPool=[],asyNext=0,asyCurrent=null;
        // the camera of the animation, until the user turns the scene
        let asyFollow=!0,asyZoom=1,asyPivot=0,asyMotion=null,asyCamera=null;
        function asyMove() {
          const shift=asyCurrent.shift;
          asyCamera=asyMotion;
          if(shift) asyCamera=@mat4.translate(@mat4.create(),asyMotion || @mat4.create(),shift);
        }
        function asyDepth(object) {
          const camera=asyCamera,low=object.Min,high=object.Max;
          if(!camera) return low[2];
          const depth=camera[14]+(camera[2]*(low[0]+high[0])+camera[6]*(low[1]+high[1])+camera[10]*(low[2]+high[2]))/2;
          return Math.min(depth,@asy.maxBound[2]);
        }
        function asyReindex(object,index) {
          const step=index-object.asyIndex;
          if(step == 0) return;
          const m=object.data.materialIndices;
          for(let k=0;k < m.length;++k) m[k]+=m[k] < 0 ? -step : step;
          object.asyIndex=index;
        }
        window.asyFrames=[];
        window.asyAddMaterials=(first,add) => {
          const count=@materials.length;
          add();
          @materials.splice(count).forEach((material,number) => {@materials[first+number]=material;});
        };
        window.asyAddCenters=(first,centers) => centers.forEach((center,number) => {@asy.Centers[first+number]=center;});
        window.asyMark=() => {asyPool[asyNext++]=@objects; @objects=[];};
        // adds the objects of a frame, whose numbers start with `first`
        window.asyLoad=(packed,first) => {
          const shown=@objects;
          @objects=[];
          asyNext=first;
          const size=asyUnpack(packed);
          @objects=shown;
          return size;
        };
        window.asyUnload=(frame,first,last) => {
          for(let k=first;k < last;++k) delete asyPool[k];
          delete asyFrames[frame];
        };
        window.asyShow=frame => {
          const next=asyFrames[frame];
          @objects=[];
          for(let run=0;run < next.runs.length;run+=2)
            for(let number=next.runs[run];number < next.runs[run+1];++number) for(const object of asyPool[number]) @objects.push(object);
          asyCurrent=next;
          if(next.lights) {@lights.length=0; next.lights();}
          @asy.background=next.background;
          asyOrientation(...next.orientation);
          for(const buffer of [@buffers]) buffer.rendered=!1;
          if(asyFollow) {
            @zoom*=next.zoom/asyZoom;
            asyZoom=next.zoom;
            asyMotion=next.camera;
            @pivot.z=asyPivot=next.pivot;
            @limitzoom();
          }
          asyMove();
          @project();
          @draw();
        };
        """, r"\n\s*//[^\n]*" => ""
    ) * "\\1"),
)

const PLAYER_STYLE = """
#player {left: 8px; right: 8px; bottom: 8px; height: 28px; display: flex; align-items: center; gap: 8px; padding: 0 8px 0 4px;
  box-sizing: border-box; max-width: 480px; margin: 0 auto; border-radius: 6px; color: #333; background: rgba(255,255,255,0.85);
  box-shadow: 0 0 2px rgba(0,0,0,0.5); opacity: 0; transition: opacity 0.2s;}
#figure:hover #player, #player:focus-within {opacity: 1;}
@media (hover: none) {#player {opacity: 0.6;}}
#play {width: 24px; height: 24px; padding: 3px; border: none; background: none; color: inherit; cursor: pointer;}
#play svg {display: block; width: 18px; height: 18px;}
#player[data-playing="true"] .paused, #player[data-playing="false"] .playing {display: none;}
#time {flex: 1; min-width: 0; margin: 0; accent-color: #555; cursor: pointer;}
"""

const PLAYER_CONTROLS = """
<div id="player" data-playing="false">
<button id="play" type="button" title="Play or pause" aria-label="Play or pause">
<svg viewBox="0 0 24 24" fill="currentColor"><path class="paused" d="M6 4l14 8-14 8z"/><path class="playing" d="M6 4h4v16H6zM14 4h4v16h-4z"/></svg>
</button>
<input id="time" type="range" min="0" value="0" aria-label="Frame"/>
</div>
"""

# The first line of the data describes the animation. The following ones are the compressed code for each frame
# of each scene, and then the 2D content.
const PLAYER_SCRIPT = raw"""
<script>
(function() {
  const lines=document.getElementById("animation").textContent.trim().split("\n");
  const info=JSON.parse(lines[0]),n=info.frames,count=info.scenes.length;
  const player=document.getElementById("player"),slider=document.getElementById("time");
  const views=() => [...document.querySelectorAll(".scene")].map(f => f.contentWindow);
  const nextPaint=() => new Promise(requestAnimationFrame);
  async function unpack(line) {
    const binary=atob(lines[line]),bytes=new Uint8Array(binary.length);
    for(let k=0;k < bytes.length;++k) bytes[k]=binary.charCodeAt(k);
    return new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("deflate"))).arrayBuffer();
  }
  // the size of the code that was loaded, in the order of its last use
  const loaded=new Map(),images=new Map(),LIMIT=6e7;
  let size=0;
  async function load(frame) {
    const needed=new Set();
    for(const [s,scene] of info.scenes.entries()) {
      for(const part of scene.needs[frame]) {
        const line=1+s*n+part;
        needed.add(line);
        if(loaded.has(line)) {
          const length=loaded.get(line);
          loaded.delete(line);
          loaded.set(line,length);
          continue;
        }
        const length=views()[s].asyLoad(new Uint8Array(await unpack(line)),scene.starts[part]);
        loaded.set(line,length);
        size+=length;
      }
    }
    // very large animations do not fit into the memory
    for(const [line,length] of loaded) {
      if(size <= LIMIT) break;
      if(needed.has(line)) continue;
      const part=(line-1)%n,s=(line-1-part)/n,starts=info.scenes[s].starts;
      views()[s].asyUnload(part,starts[part],starts[part+1]);
      loaded.delete(line);
      size-=length;
    }
    const overlay=info.overlay[frame];
    if(info.overlays && !images.has(overlay)) {
      const image=new Image();
      image.id="overlay";
      image.alt="";
      image.src=URL.createObjectURL(new Blob([await unpack(1+count*n+overlay)],{type: "image/svg+xml"}));
      await image.decode();
      images.set(overlay,image);
    }
  }
  let shown=-1,wanted=0,playing=false,busy=null;
  function show(frame) {
    document.querySelectorAll(".scene").forEach((element,s) => {
      const styles=info.scenes[s].styles;
      if(styles.length > 1) element.style.cssText=styles[frame];
      element.contentWindow.asyShow(frame);
    });
    const image=images.get(info.overlay[frame]),old=document.getElementById("overlay");
    if(image && image !== old) old.replaceWith(image);
    shown=frame;
    if(slider && document.activeElement !== slider || playing) slider && (slider.value=frame);
  }
  // shows the frame that was requested last
  function go(frame) {
    wanted=frame;
    if(!busy && shown == wanted) return Promise.resolve();
    busy=busy || (async () => {
      try {
        while(shown != wanted) {
          const next=wanted;
          await load(next);
          show(next);
        }
      } finally {
        busy=null;
      }
    })();
    return busy;
  }
  let run=0;
  function setPlaying(on) {
    playing=on;
    ++run;
    if(player) player.dataset.playing=on;
    if(on) play(run);
  }
  async function play(id) {
    if(shown == n-1) await go(0);
    let due=performance.now();
    while(run == id) {
      if(shown == n-1 && !info.loop) return setPlaying(false);
      const next=(shown+1)%n;
      await load(next);
      due=Math.max(due+1000/info.framerate,performance.now()-1000/info.framerate);
      do await nextPaint(); while(run == id && performance.now() < due-4);
      if(run == id) await go(next);
    }
  }
  if(player) {
    slider.max=n-1;
    document.getElementById("play").addEventListener("click",() => setPlaying(!playing));
    slider.addEventListener("input",() => {setPlaying(false); go(Number(slider.value));});
  }
  window.asyPlayer={go,setPlaying,get shown() {return shown;},get playing() {return playing;}};
  (async () => {
    while(!views().every(w => w.asyRedraw && w.asyShow)) await nextPaint();
    await go(0);
    if(info.autoplay && n > 1) setPlaying(true);
  })();
})();
</script>
"""

# Moves the 3D views when the layout of the figure changes, but not for tiny changes, which would reset the zoom
function scene_styles(frames::Vector{SceneFrame}, page)
    current = first(frames).view
    return map(frames) do frame
        a, b = current.view.viewport, frame.view.view.viewport
        maximum(abs, [minimum(a) - minimum(b); maximum(a) - maximum(b)]) > 0.01 * maximum(widths(page)) && (current = frame.view)
        return scene_style(current, page)
    end
end

function animation_html(io::HTMLStream; framerate, loop, autoplay)
    n, page = length(io.overlay), io.root.viewport[]
    all_lines, scenes, pages = String[], String[], String[]
    for (k, frames) in enumerate(io.frames)
        results = [fetch_frame(f.parts, i) for (i, f) in enumerate(frames)]
        scene = scene_payloads(frames, first.(results), io.references[k])
        append!(all_lines, scene.payloads)
        page_area = io.whole_figure ? page : io.infos[k].view.viewport
        styles = io.whole_figure ? scene_styles(frames, page_area) : String[]
        allequal(styles) && empty!(styles)
        quoted = join(("\"$style\"" for style in styles), ',')
        needs = join(("[$(join(x, ','))]" for x in scene.needs), ',')
        push!(scenes, "{\"needs\":[$needs],\"starts\":[$(join(scene.starts, ','))],\"styles\":[$quoted]}")
        # the context of the last frame knows the matcaps of all frames
        ctx = io.last_contexts[k]
        push!(pages, animated_page(last(first(results)), ctx, scene))
    end
    svgs = first.(sort!(collect(io.overlays); by = last))
    has_overlays = any(!isempty, svgs)
    has_overlays && append!(all_lines, base64encode.(deflate.(svgs)))
    info = "{\"frames\":$n,\"framerate\":$(Float64(framerate)),\"loop\":$loop,\"autoplay\":$autoplay," *
        "\"overlays\":$has_overlays,\"overlay\":[$(join(io.overlay, ','))],\"scenes\":[$(join(scenes, ','))]}"
    data = "<script type=\"application/octet-stream\" id=\"animation\">\n$info\n$(join(all_lines, '\n'))\n</script>\n"
    return compose_html(
        pages, has_overlays ? first(svgs) : nothing, io.infos;
        io.whole_figure, io.entries, io.config.controls, io.root, player = data * PLAYER_SCRIPT
    )
end

"""
An animation from [`record_html`](@ref). VS Code and notebooks show it, and `save("name.html", animation)` writes it to a file.
"""
struct HTMLAnimation
    html::String
    frames::Int
    size::Vec2{Int}
end

Base.show(io::IO, ::MIME"text/plain", a::HTMLAnimation) = print(
    io, "HTML animation with $(a.frames) frames ($(Base.format_bytes(ncodeunits(a.html)))). `save(\"name.html\", animation)` writes it to a file."
)
Base.show(io::IO, a::HTMLAnimation) = print(io, "HTMLAnimation($(a.frames) frames)")
Base.show(io::IO, ::MIME"text/html", a::HTMLAnimation) =
    Makie.raw_io(io) isa IOStream ? print(io, a.html) : print(io, notebook_frame(a.html, a.size...))
for M in PLOT_PANE_MIMES
    @eval Base.show(io::IO, ::$M, a::HTMLAnimation) = print(io, plot_pane_frame(a.html))
end

function Makie.FileIO.save(path::AbstractString, a::HTMLAnimation)
    lowercase(splitext(path)[2]) in (".html", ".htm") || throw(ArgumentError("HTML animations are saved as .html files, got $(repr(path))."))
    write(path, a.html)
    return path
end

"""
    record_html(func, fig[, path][, iter]; framerate = 24, loop = true, autoplay = true, screen_config...)

Write an animation to an HTML file. This works like `record`: either `func(i)` changes the figure for every `i` in
`iter`, or, without `iter`, `func(io)` calls `recordframe!(io)` for every frame.

Everything can change between the frames: plots, colors, axis limits, the camera, legends, colorbars and 2D axes. The 3D
axes can be rotated and zoomed while the animation is running. The camera of the animation is followed until the view is
rotated, and again after the button at the top right was pressed.

Without a `path`, the animation is returned. VS Code shows it in the plot pane and notebooks below the cell.

* `loop` starts again after the last frame.
* `autoplay` starts without pressing the button at the bottom.
* `controls = false` leaves out all buttons.

Parts that do not change are only stored once. The size of the file grows with everything that does change, so surfaces
should not have more points than needed. As they are smooth in HTML files, 30 × 30 points are often enough.

```julia
phase = Observable(0.0)
fig, ax, plt = surface(-3:0.2:3, -3:0.2:3, @lift((x, y) -> sin(x + \$phase) * cos(y)); axis = (; type = Axis3))
record_html(fig, "wave.html", range(0, 2pi, 60); framerate = 20) do t
    phase[] = t
end
```
"""
function record_html(
        func, figlike, path::Union{Nothing, AbstractString} = nothing; framerate = 24, loop = true, autoplay = true, update = true,
        filter_ticks = true, screen_config...
    )
    framerate > 0 || throw(ArgumentError("framerate must be positive, got $framerate"))
    isnothing(path) || lowercase(splitext(path)[2]) in (".html", ".htm") || throw(
        ArgumentError("record_html writes .html files, got $(repr(path)). Use `record_pdf` for PDF files and `record` for videos.")
    )
    config = Makie.merge_screen_config(ScreenConfig, Dict{Symbol, Any}(screen_config))
    update && Makie.update_state_before_display!(figlike)
    root = Makie.get_scene(figlike)
    ticks = Makie.TickController(figlike, 1.0 / framerate, filter_ticks)
    io = HTMLStream(
        root, figlike, config, true, [], [], [], [], [], [], [], Dict(), Base.Semaphore(Sys.CPU_THREADS), Dict(), [], ticks
    )
    try
        func(io)
    finally
        Makie.stop!(ticks)
    end
    isempty(io.overlay) && throw(ArgumentError("The animation has no frames. Call `recordframe!(io)` for each of them."))
    html = animation_html(io; framerate, loop, autoplay)
    page = io.whole_figure ? root.viewport[] : only(io.infos).view.viewport
    animation = HTMLAnimation(html, length(io.overlay), round.(Int, widths(page)))
    return isnothing(path) ? animation : Makie.FileIO.save(path, animation)
end
# Without a path, the third argument is the iterator. Strings are always paths.
record_html(func, figlike, iter; kw...) = record_html(func, figlike, nothing, iter; kw...)
function record_html(func, figlike, path::Union{Nothing, AbstractString}, iter; kw...)
    return record_html(figlike, path; kw...) do io
        for i in iter
            func(i)
            Makie.recordframe!(io)
        end
    end
end
