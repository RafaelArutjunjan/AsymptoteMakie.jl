# The interface Makie expects from a backend.

struct Screen <: Makie.MakieScreen
    scene::Scene
    config::ScreenConfig
    # to draw several bitmaps
    renderer::Base.RefValue{Union{Nothing, Renderer}}
    figure::Base.RefValue{Any}
end

Screen(scene::Scene, config::ScreenConfig, args...) =
    Screen(scene, config, Ref{Union{Nothing, Renderer}}(nothing), Ref{Any}(nothing))
Screen(scene::Scene; screen_config...) =
    Screen(scene, Makie.merge_screen_config(ScreenConfig, Dict{Symbol, Any}(screen_config)))

Makie.apply_screen_config!(::Screen, config::ScreenConfig, scene::Scene, args...) = Screen(scene, config)

# Files are written from the current state of the scene, so there is nothing to keep in sync.
Base.size(screen::Screen) = size(screen.scene)
Base.isopen(::Screen) = true
Base.empty!(::Screen) = nothing
Base.close(::Screen) = nothing
Base.insert!(::Screen, ::Scene, ::Plot) = nothing
Base.delete!(::Screen, ::Scene, ::Plot) = nothing
Base.delete!(::Screen, ::Scene) = nothing

Makie.backend_showable(::Type{Screen}, ::MIME"text/html") = true
Makie.backend_showable(::Type{Screen}, ::MIME"application/pdf") = true

# The plot pane of VS Code. Makie only looks for the first one, newer versions of the Julia extension
# prefer the second one.
const PLOT_PANE_MIMES = (MIME"juliavscode/html", MIME"application/vnd.julia-vscode.plotpane+html")
for M in PLOT_PANE_MIMES # no `Union`, it would be ambiguous with a method of Makie
    @eval Makie.backend_showable(::Type{Screen}, ::$M) = true
    @eval Makie.backend_show(screen::Screen, io::IO, ::$M, scene::Scene, figure = nothing) =
        show_in_plot_pane(screen, io, scene, figure)
end

Makie.px_per_unit(screen::Screen) = screen.config.px_per_unit

# Used for bitmaps and by `record`, which does not pass a `figure`. Bitmaps are not `backend_showable`, such that
# notebooks show the interactive version.
function Makie.colorbuffer(screen::Screen; figure = nothing, kw...)
    root = Makie.root(screen.scene)
    # also if only a part of the figure is needed, Makie cuts it out of the whole image
    complete = !isnothing(figure) && Makie.get_scene(figure) === root
    if isnothing(screen.figure[])
        screen.figure[] = complete ? figure : something(find_figure(root), root)
    end
    isnothing(screen.renderer[]) && (screen.renderer[] = Renderer(screen.config))
    try
        return render_bitmap(root, screen.figure[], screen.config, screen.renderer[])
    finally
        # `record` needs more images from this screen, everything else uses a new one each time
        isnothing(figure) || close(screen.renderer[])
    end
end

Makie.backend_show(screen::Screen, io::IO, ::MIME"image/svg+xml", scene::Scene, figure = nothing) =
    show_flat(screen, io, MIME"image/svg+xml"(), scene, figure)
Makie.backend_show(screen::Screen, io::IO, ::MIME"application/postscript", scene::Scene, figure = nothing) =
    show_flat(screen, io, MIME"application/postscript"(), scene, figure)

function show_flat(screen, io, mime, scene, figure)
    figlike = something(figure, scene)
    isempty(scene_candidates(scene, figlike)) ||
        throw(ArgumentError("AsymptoteMakie cannot write 3D axes to $(mime) files. Use .html, .pdf or .png instead."))
    write(io, with_smooth_2d(() -> cairo_file(figlike, mime), screen.config))
    return screen
end

function Makie.backend_show(screen::Screen, io::IO, ::MIME"text/html", scene::Scene, figure = nothing)
    html = String(render(scene, figure, screen.config, :html))
    if Makie.raw_io(io) isa IOStream
        print(io, html)
    else
        # Notebooks: Asymptote's page uses global state, so every figure gets its own frame.
        w, h = size(scene)
        print(io, notebook_frame(html, w, h))
    end
    return screen
end

notebook_frame(html, w, h) = "<iframe srcdoc=\"$(escape_attribute(html))\" width=\"$w\" height=\"$h\" frameborder=\"0\"></iframe>"
plot_pane_frame(html) = "<iframe srcdoc=\"$(escape_attribute(html))\" " *
    "style=\"position: fixed; left: 0; top: 0; width: 100vw; height: 100vh; border: none;\"></iframe>"

# `display(fig; options...)` creates a screen with these options, but then shows the figure without them
Makie.apply_screen_config!(screen::Screen, ::ScreenConfig, ::Scene, ::IO, ::Union{PLOT_PANE_MIMES...}) = screen

function show_in_plot_pane(screen::Screen, io::IO, scene::Scene, figure)
    figlike = something(figure, scene)
    html = String(render(scene, figlike, screen.config, :html))
    print(io, plot_pane_frame(html))
    return screen
end

function Makie.backend_show(screen::Screen, io::IO, ::MIME"application/pdf", scene::Scene, figure = nothing)
    write(io, render(scene, figure, screen.config, :pdf))
    return screen
end

function Base.display(screen::Screen, scene::Scene; figure = nothing, kw...)
    path = joinpath(mktempdir(; cleanup = false), "figure.html")
    write(path, render(scene, figure, screen.config, :html))
    open_in_browser(path) || @info "Open $path in a browser to see the figure."
    return screen
end

function open_in_browser(path)
    cmd = Sys.isapple() ? `open $path` : Sys.iswindows() ? `cmd /c start "" $path` : `xdg-open $path`
    try
        run(pipeline(cmd; stdout = devnull, stderr = devnull); wait = false)
        return true
    catch
        return false
    end
end
