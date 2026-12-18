# Animations in PDF files. `record` from Makie writes videos, for which it only needs `colorbuffer`.

mutable struct PDFStream
    root::Scene
    figlike::Any
    config::ScreenConfig
    renderer::Renderer
    dir::String
    # the names of the 3D image and of the vector graphics of each frame
    frames::Vector{Tuple{Union{Nothing, String}, String}}
    # many animations have 2D parts that never change, which are only stored once
    files::Dict{Vector{UInt8}, String}
    tick_controller::Any
end

"""
    recordframe!(io::PDFStream)

Add the current state of the figure to the animation, see [`record_pdf`](@ref).
"""
Makie.recordframe!(io::PDFStream) = with_smooth_2d(() -> record_pdf_frame!(io), io.config)

function record_pdf_frame!(io::PDFStream)
    (; root, figlike, config, dir) = io
    infos = isempty(scene_candidates(root, figlike)) ? SceneInfo[] : select_scenes(root, figlike, nothing)
    image = nothing
    if isempty(infos)
        overlay = cairo_file(figlike, MIME"application/pdf"())
    else
        pixels = render_scenes(root, figlike, infos, config, io.renderer)
        image = "image$(length(io.frames) + 1).png"
        Makie.FileIO.save(joinpath(dir, image), pixels)
        overlay = render_overlay(root, figlike, [i.scene for i in infos], MIME"application/pdf"())
    end
    key = codeunits(replace(String(copy(overlay)), r"/CreationDate[^\n>]*" => ""))
    name = get!(io.files, Vector{UInt8}(key)) do
        name = "overlay$(length(io.files) + 1).pdf"
        write(joinpath(dir, name), overlay)
        return name
    end
    push!(io.frames, (image, name))
    Makie.next_tick!(io.tick_controller)
    return
end

"""
    record_pdf(func, fig, path[, iter]; framerate = 24, loop = true, mode = :player, screen_config...)

Write an animation to a PDF file. This works like `record`: either `func(i)` changes the figure for every `i` in
`iter`, or, without `iter`, `func(io)` calls `recordframe!(io)` for every frame.

Colorbars, legends, 2D axes and everything else in 2D are vector graphics. The 3D axes of each frame, with their tick
labels, are images with the resolution `px_per_unit`.

* `mode = :player` writes a single page with a player and buttons. It needs a viewer with JavaScript, such as
  Adobe Reader. Other viewers only show the first frame.
* `mode = :pages` writes one page per frame, for any viewer. In LaTeX Beamer, for example,
  `\\animategraphics{24}{path}{}{}` from the package `animate` plays such a file.

Both need `pdflatex`, and `:player` also the LaTeX package `animate`.

```julia
record_pdf(fig, "rotation.pdf", range(0, 2pi, 60); framerate = 20) do angle
    ax.azimuth = angle
end
```
"""
function record_pdf(
        func, figlike, path::AbstractString; framerate = 24, loop = true, mode = :player, update = true, filter_ticks = true, screen_config...
    )
    mode in (:player, :pages) || throw(ArgumentError("mode must be :player or :pages, got $(repr(mode))"))
    framerate > 0 || throw(ArgumentError("framerate must be positive, got $framerate"))
    lowercase(splitext(path)[2]) == ".pdf" || throw(ArgumentError("record_pdf writes .pdf files, got $(repr(path)). Use `record` for videos."))
    isnothing(Sys.which("pdflatex")) && error("PDF animations need `pdflatex`, which is part of every LaTeX distribution. It is not on your PATH.")
    config = Makie.merge_screen_config(ScreenConfig, Dict{Symbol, Any}(screen_config))
    update && Makie.update_state_before_display!(figlike)
    mktempdir() do dir
        ticks = Makie.TickController(figlike, 1.0 / framerate, filter_ticks)
        renderer = Renderer(config)
        io = PDFStream(Makie.get_scene(figlike), figlike, config, renderer, dir, [], Dict(), ticks)
        try
            func(io)
        finally
            close(renderer)
            Makie.stop!(ticks)
        end
        isempty(io.frames) && throw(ArgumentError("The animation has no frames. Call `recordframe!(io)` for each of them."))
        w, h = 0.75 .* widths(io.root.viewport[]) # in bp
        run_latex(dir, "frames", frames_code(io.frames, w, h))
        if mode === :player
            # positions are only known in the second run
            run_latex(dir, "player", player_code(w, framerate, loop); runs = 2)
        end
        cp(joinpath(dir, mode === :player ? "player.pdf" : "frames.pdf"), path; force = true)
    end
    return path
end
function record_pdf(func, figlike, path::AbstractString, iter; kw...)
    return record_pdf(figlike, path; kw...) do io
        for i in iter
            func(i)
            Makie.recordframe!(io)
        end
    end
end

# no margins at all
const LATEX_LAYOUT = raw"""
\pagestyle{empty}
\hoffset=-1in \voffset=-1in \oddsidemargin=0pt \topmargin=0pt \headheight=0pt \headsep=0pt
\topskip=0pt \parindent=0pt \parskip=0pt \textwidth=16000pt \textheight=16000pt \maxdepth=0pt
"""

function frames_code(frames, w, h)
    io = IOBuffer()
    print(
        io, "\\documentclass{article}\n\\usepackage{graphicx}\n", LATEX_LAYOUT,
        "\\pdfminorversion=7\n\\begin{document}\n\\pdfpagewidth=$(w)bp \\pdfpageheight=$(h)bp\n"
    )
    size = "width=$(w)bp,height=$(h)bp"
    for (image, overlay) in frames
        print(io, "\\hbox{")
        isnothing(image) || print(io, "\\rlap{\\includegraphics[", size, "]{", image, "}}")
        print(io, "\\includegraphics[", size, "]{", overlay, "}}\\clearpage\n")
    end
    print(io, "\\end{document}\n")
    return String(take!(io))
end

player_code(w, framerate, loop) = """
\\documentclass{article}
\\usepackage{graphicx}
\\usepackage{animate}
$LATEX_LAYOUT
\\pdfminorversion=7
\\newsavebox\\animation
\\begin{document}
\\sbox\\animation{\\animategraphics[autoplay,$(loop ? "loop," : "")controls,width=$(w)bp]{$framerate}{frames}{}{}}
\\pdfpagewidth=\\wd\\animation
\\pdfpageheight=\\dimexpr\\ht\\animation+\\dp\\animation\\relax
\\usebox\\animation
\\end{document}
"""

function run_latex(dir, name, code; runs = 1)
    write(joinpath(dir, name * ".tex"), code)
    cmd = Cmd(`pdflatex -interaction=nonstopmode -halt-on-error $name.tex`; dir, ignorestatus = true)
    for _ in 1:runs
        log = IOBuffer()
        success(pipeline(cmd; stdin = devnull, stdout = log, stderr = log)) && continue
        message = String(take!(log))
        occursin("animate.sty' not found", message) &&
            error("The LaTeX package `animate` is missing. Install it, or use `mode = :pages` to get one page per frame.")
        lines = split(message, '\n')
        error("LaTeX failed:\n" * join(lines[something(findfirst(startswith('!'), lines), max(1, end - 20)):end], '\n'))
    end
    return
end
