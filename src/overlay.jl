# Everything except the 3D axes (their titles, colorbars, legends, labels, 2D axes) is drawn by CairoMakie on a
# transparent page of the size of the figure, which is then placed on top of the 3D view.

all_scenes(scene::Scene, found = Scene[]) =
    (push!(found, scene); foreach(s -> all_scenes(s, found), scene.children); found)

function with_values(f, pairs)
    old = [obs => obs[] for (obs, _) in pairs]
    try
        foreach(((obs, value),) -> obs[] = value, pairs)
        return f()
    finally
        foreach(((obs, value),) -> obs[] = value, old)
    end
end

# Cairo writes shaded triangles to SVG with filters that browsers do not support, so these plots
# (like the 3D icons of legends) are embedded as bitmaps with this resolution per unit.
const OVERLAY_RASTER = 4

function with_attribute(f, plots, name, value)
    old = [getproperty(p, name)[] for p in plots]
    try
        foreach(p -> setproperty!(p, name, value), plots)
        return f()
    finally
        foreach((p, x) -> setproperty!(p, name, x), plots, old)
    end
end

atomic_plots(plot::Plot, found = Plot[]) =
    (isempty(plot.plots) ? push!(found, plot) : foreach(p -> atomic_plots(p, found), plot.plots); found)

# Plots in recipes may inherit an attribute, which then has to be changed where it comes from
owner(plot, name) = haskey(plot.attributes.inputs, name) || !(plot.parent isa Plot) ? plot : owner(plot.parent, name)

function with_rasterized_meshes(f, scenes)
    plots = [
        owner(p, :rasterize) for s in scenes for plot in s.plots for p in atomic_plots(plot)
            if p isa Union{Makie.Mesh, MeshScatter, Surface} && p.rasterize[] == false
    ]
    return with_attribute(f, unique(plots), :rasterize, OVERLAY_RASTER)
end

# Of an Axis3, only the title is kept, which does not rotate.
hidden_scenes(block::LScene) = all_scenes(block.blockscene)
hidden_scenes(block::Axis3) = filter(!=(block.blockscene), all_scenes(block.blockscene))
hidden_plots(::LScene) = Plot[]
function hidden_plots(block::Axis3)
    plots = block.blockscene.plots
    title = findlast(p -> p isa Makie.Text, plots)
    return plots[setdiff(eachindex(plots), title)]
end

# Plots of the user at a fixed place of the screen, like `text!(ax, 0.1, 0.9; space = :relative)`. They are drawn
# on top of the 3D view.
is_screen_plot(plot) = isvisible(plot) && !Makie.isaxis(plot) && haskey(plot.attributes, :space) && plot.space[] !== :data

# Leaves out all other plots for a moment. Makie would gray out the legends of plots that are not `visible`.
function with_screen_plots(f, scenes)
    old = [copy(scene.plots) for scene in scenes]
    try
        foreach(scene -> filter!(is_screen_plot, scene.plots), scenes)
        return f()
    finally
        foreach((scene, plots) -> append!(empty!(scene.plots), plots), scenes, old)
    end
end

function render_overlay(root::Scene, figlike, scenes::Vector{Scene}, mime::MIME)
    draw() = cairo_file(figlike, mime)
    mime isa MIME"image/svg+xml" || return render_overlay(root, figlike, scenes, draw)
    scenes_3d = [s for b in blocks_3d(figlike) for s in hidden_scenes(b)]
    flat = unique(filter(s -> !(s in scenes_3d), all_scenes(root)))
    return with_rasterized_meshes(() -> render_overlay(root, figlike, scenes, draw), flat)
end

function cairo_file(figlike, mime)
    io = IOBuffer()
    show(io, mime, figlike; backend = CairoMakie, update = false)
    return take!(io)
end

# `draw` is called while everything in 3D is hidden
function render_overlay(root::Scene, figlike, scenes::Vector{Scene}, draw)
    scenes_3d = [s for b in blocks_3d(figlike) for s in hidden_scenes(b)]
    drawn = filter(scene -> any(is_screen_plot, scene.plots), scenes)
    filter!(!in(drawn), scenes_3d)
    changes = Pair{Any, Any}[[s.visible => false for s in scenes_3d]; [s.clear => false for s in scenes_3d]; root.backgroundcolor => RGBAf(1, 1, 1, 0)]
    plots_3d = Plot[p for b in blocks_3d(figlike) for p in hidden_plots(b)]
    for scene in drawn
        push!(changes, scene.clear => false)
    end
    return with_screen_plots(drawn) do
        with_attribute(() -> with_values(draw, changes), plots_3d, :visible, false)
    end
end

# ---------------------------------------------------------------- clickable legends

struct LegendArea
    # in pixels of the figure
    area::Rect2d
    # each plot with the number by which the viewer recognizes it, see `with_marks`
    plots::Vector{Pair{Any, Int}}
end

# Entries of legends with plots in the given 3D scenes
function legend_entries(blocks, scenes)
    layers, found = IdDict{Any, Int}(), LegendArea[]
    for legend in blocks
        legend isa Legend || continue
        # Makie covers the entries of hidden plots with two boxes each, which are always there but not always visible.
        shades = filter(s -> !isempty(s.plots) && Makie.translation(s.plots[1])[][3] > 9000, legend.scene.children)
        entries = [entry for (_, group) in legend.entrygroups[] for entry in group if !isnothing(entry.label[])]
        length(shades) == 2 * length(entries) || continue
        for (entry, shade) in zip(entries, shades[1:2:end])
            plots = Any[]
            Makie.foreach_plot(entry) do plot
                isvisible(plot) && Makie.parent_scene(plot) in scenes && !is_screen_plot(plot) && push!(plots, plot)
            end
            isempty(plots) && continue
            box = Rect2d(Rect2(Makie.boundingbox(shade.plots[1], :data)))
            box = Rect2d(minimum(box) .+ minimum(legend.scene.viewport[]), widths(box))
            push!(found, LegendArea(box, [p => get!(() -> length(layers) + 1, layers, p) for p in plots]))
        end
    end
    return found
end

const RESET_BUTTON = """
<button id="reset" type="button" title="Reset view" aria-label="Reset view">
<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 11.5 12 4l9 7.5M6 9.5V20h12V9.5"/></svg>
</button>
"""

const CONTROLS_STYLE = """
#reset {right: 8px; top: 8px; width: 28px; height: 28px; padding: 5px; border-radius: 6px; cursor: pointer;
  color: #333; background: rgba(255,255,255,0.85); box-shadow: 0 0 2px rgba(0,0,0,0.5); opacity: 0; transition: opacity 0.2s;}
#reset svg {display: block; width: 18px; height: 18px;}
#figure:hover #reset, #reset:focus-visible {opacity: 1;}
@media (hover: none) {#reset {opacity: 0.6;}}
.entry {padding: 0; background: none; cursor: pointer;}
.entry[aria-pressed="false"] {background: rgba(230,230,230,0.65);}
"""

const CONTROLS_SCRIPT = """
<script>
(function() {
  const views=() => [...document.querySelectorAll(".scene")].map(f => f.contentWindow).filter(w => w.asyRedraw);
  document.getElementById("reset").addEventListener("click",() => views().forEach(w => w.asyReset()));
  const entries=[...document.querySelectorAll(".entry")],hidden=new Set();
  const layers=entry => entry.dataset.layers.split(",").map(Number);
  function update() {
    for(const entry of entries) entry.setAttribute("aria-pressed",!layers(entry).every(l => hidden.has(l)));
    for(const w of views()) {
      w.asyLayers.clear();
      hidden.forEach(l => w.asyLayers.add(l));
      w.asyRedraw();
    }
  }
  for(const entry of entries) entry.addEventListener("click",() => {
    const own=layers(entry),show=own.some(l => hidden.has(l));
    own.forEach(l => show ? hidden.delete(l) : hidden.add(l));
    update();
  });
})();
</script>
"""

escape_attribute(html) = replace(html, "&" => "&amp;", "\"" => "&quot;")

css(x) = string(round(x; digits = 4), '%')

# The place of a 3D view on the page
function scene_style(info::SceneInfo, page)
    w, h = widths(page)
    (x, y), (sw, sh) = minimum(info.view.viewport) .- minimum(page), widths(info.view.viewport)
    return "left: $(css(100x / w)); top: $(css(100(h - y - sh) / h)); " *
        "width: calc($(css(100sw / w)) * var(--ratio)); height: calc($(css(100sh / h)) * var(--ratio));"
end

# The figure keeps its aspect ratio and fills the window. The overlay lets the mouse through,
# so the 3D view can also be rotated by dragging across a legend.
# Asymptote's viewer ignores the pixel ratio of high resolution screens. To get sharp images, its
# frame is enlarged by that ratio and then scaled back.
function compose_html(pages::Vector{String}, svg::Union{Nothing, Vector{UInt8}}, infos::Vector{SceneInfo}; whole_figure = true, entries = LegendArea[], controls = true, root = Makie.root(infos[1].scene), player = "")
    page = whole_figure ? root.viewport[] : infos[1].scene.viewport[]
    w, h = widths(page)
    frames = map(pages, infos) do html, info
        "<iframe class=\"scene\" style=\"$(scene_style(info, page))\" srcdoc=\"$(escape_attribute(html))\"></iframe>"
    end
    overlay = isnothing(svg) ? "" :
        "<img id=\"overlay\" alt=\"\" src=\"data:image/svg+xml;base64,$(base64encode(svg))\"/>"
    areas = map(entries) do entry
        (x, y), (ew, eh) = minimum(entry.area) .- minimum(page), widths(entry.area)
        style = "left: $(css(100x / w)); top: $(css(100(h - y - eh) / h)); width: $(css(100ew / w)); height: $(css(100eh / h));"
        "<button class=\"entry\" type=\"button\" aria-label=\"Show or hide\" aria-pressed=\"true\" " *
            "data-layers=\"$(join(last.(entry.plots), ','))\" style=\"$style\"></button>"
    end
    return """
    <!DOCTYPE html>
    <html>
    <head>
    <meta charset="utf-8"/>
    <title>figure</title>
    <style>
    body {margin: 0; overflow: hidden; background: #$(hex(figure_background(root)));}
    #figure {position: relative; overflow: hidden; width: min(100vw, calc(100vh * $(w / h))); aspect-ratio: $w / $h;}
    #figure > * {position: absolute; border: none;}
    .scene {transform: scale(calc(1 / var(--ratio))); transform-origin: 0 0;}
    #overlay {left: 0; top: 0; width: 100%; height: 100%; pointer-events: none;}
    $(controls ? CONTROLS_STYLE : "")
    $(controls && !isempty(player) ? PLAYER_STYLE : "")
    </style>
    <script>
    function setRatio() {
      document.documentElement.style.setProperty("--ratio", Math.max(1, window.devicePixelRatio));
    }
    setRatio();
    window.addEventListener("resize", setRatio);
    </script>
    </head>
    <body>
    <div id="figure">
    $(join(frames, '\n'))
    $overlay
    $(join(areas, '\n'))
    $(controls && !isempty(infos) ? RESET_BUTTON : "")
    $(controls && !isempty(player) ? PLAYER_CONTROLS : "")
    </div>
    $(controls && !isempty(infos) ? CONTROLS_SCRIPT : "")
    $player
    </body>
    </html>
    """
end

# A page with a figure without 3D content, drawn by CairoMakie.
function flat_html(root::Scene, figlike)
    svg = sprint((io, x) -> show(io, MIME"image/svg+xml"(), x; backend = CairoMakie, update = false), figlike)
    return """
    <!DOCTYPE html>
    <html>
    <body style="margin: 0; background: #$(hex(figure_background(root)));">
    <img alt="" style="display: block; width: 100vw; height: 100vh; object-fit: contain; object-position: left top;"
      src="data:image/svg+xml;base64,$(base64encode(svg))"/>
    </body>
    </html>
    """
end

# Asymptote code that places the finished 3D pictures and the overlay on one page.
function page_start_code(info::SceneInfo, unit)
    w, h = widths(Makie.root(info.scene).viewport[]) .* unit
    return "frame page;\nfill(page,box((0,0),($(asy(w)),$(asy(h)))),$(asy(figure_background(info.scene))));\n"
end

function place_view_code(ctx::Context)
    viewport = ctx.info.scene.viewport[]
    center = (minimum(viewport) .+ widths(viewport) ./ 2) .* ctx.unit
    return """
    {
    frame view=currentpicture.fit(currentprojection);
    add(page,shift(($(asy(center[1])),$(asy(center[2])))-0.5*(min(view)+max(view)))*view);
    }
    currentpicture=new picture; // otherwise an additional empty 3D view is embedded
    """
end

function page_end_code(info::SceneInfo, unit; overlay)
    w, h = widths(Makie.root(info.scene).viewport[]) .* unit
    label = "label(page,graphic(\"overlay.pdf\",\"width=$(asy(w))bp\"),($(asy(w / 2)),$(asy(h / 2))));\n"
    return (overlay ? label : "") * "add(page);\n"
end
