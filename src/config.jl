"""
* `asy = "asy"`: Asymptote executable, as a path or a `Cmd` (e.g. with `addenv`).
* `tolerance = 0.4`: how far, in screen pixels, curves and surfaces may deviate from their exact shape in
  HTML files. Smaller values look smoother when zooming but need more triangles, roughly in
  inverse proportion. Asymptote itself uses 0.75.
* `autosmooth = true`: `lines` are drawn as smooth curves through their points, both in 3D axes and in everything
  that CairoMakie draws, such as 2D axes and legends. Points where the line turns by more than `smoothing_angle`
  stay corners, so coarse data keeps its straight segments. Use `false` for straight segments only.
* `smoothing_angle = 20`: the largest turn in degrees at a point that is smoothed. In 2D, it is measured on the screen.
* `surface_mode = :bezier`: `:bezier` fits smooth bicubic patches through `surface` grids,
  `:linear` keeps flat-sided bilinear patches that never overshoot the data.
* `specular = 0`: strength of glossy highlights. With 0, objects are shaded like in Makie. Larger values
  like 0.25 switch to Asymptote's own shading, with more contrast and shiny surfaces.
* `axis_labels = :aligned`: `:aligned` keeps the labels of the axes parallel to their axis and readable
  while the view is rotated, `:embedded` fixes the x and y labels in space, as if they were painted next
  to the axis. Labels cannot follow the view in PDF and V3D files, where they are always embedded.
* `max_pixels = 100_000`: images and heatmaps with more pixels are reduced to this size. Every pixel is drawn
  as a rectangle, so large values lead to large files.
* `pdf_mode = :prc`: 3D format embedded in PDF files, `:prc` (Adobe Reader, and an image in other viewers) or
  `:v3d` (Okular with a plugin, and nothing in other viewers unless Asymptote is 3.14 or newer).
* `interactive = true`: whether the 3D view in PDF files with `pdf_mode = :v3d` can be rotated. With `false`, it
  stays as it is but is still drawn sharply at every zoom level. This needs a viewer that respects the
  `ReadOnly` flag of PDF annotations. All other files can always be rotated.
* `render = 4`: resolution (pixels per bp) of the preview image in PDF files, see `pdf_mode`.
* `px_per_unit = 4`: resolution of bitmaps, videos and the 3D content of `record_pdf`. A figure with `size = (600, 450)` has 2400×1800 pixels.
  CairoMakie uses 2. Lower values make videos and PDF animations faster to write and smaller.
* `controls = true`: whether HTML files have a button that resets the view, and plots can be hidden by clicking on
  their entry in a legend.
* `compress = true`: whether the content of HTML files is compressed, which makes them about 3 to 30 times smaller than
  with `false`. It is unpacked once when the file is opened. HTML animations are always compressed.
* `preamble = ""`: extra Asymptote code, inserted after the imports.
"""
struct ScreenConfig
    asy::Union{String, Cmd}
    tolerance::Float64
    autosmooth::Bool
    smoothing_angle::Float64
    surface_mode::Symbol
    specular::Float64
    axis_labels::Symbol
    max_pixels::Int
    pdf_mode::Symbol
    interactive::Bool
    render::Float64
    px_per_unit::Float64
    controls::Bool
    compress::Bool
    preamble::String

    function ScreenConfig(asy, tolerance, autosmooth, smoothing_angle, surface_mode, specular, axis_labels, max_pixels, pdf_mode, interactive, render, px_per_unit, controls, compress, preamble)
        px_per_unit > 0 || throw(ArgumentError("px_per_unit must be positive, got $px_per_unit"))
        tolerance > 0 || throw(ArgumentError("tolerance must be positive, got $tolerance"))
        surface_mode in (:bezier, :linear) ||
            throw(ArgumentError("surface_mode must be :bezier or :linear, got $(repr(surface_mode))"))
        specular >= 0 || throw(ArgumentError("specular must not be negative, got $specular"))
        axis_labels in (:aligned, :embedded) ||
            throw(ArgumentError("axis_labels must be :aligned or :embedded, got $(repr(axis_labels))"))
        max_pixels > 0 || throw(ArgumentError("max_pixels must be positive, got $max_pixels"))
        0 <= smoothing_angle <= 180 || throw(ArgumentError("smoothing_angle must be between 0 and 180 degrees, got $smoothing_angle"))
        pdf_mode in (:prc, :v3d) ||
            throw(ArgumentError("pdf_mode must be :prc or :v3d, got $(repr(pdf_mode))"))
        return new(asy, tolerance, autosmooth, smoothing_angle, surface_mode, specular, axis_labels, max_pixels, pdf_mode, interactive, render, px_per_unit, controls, compress, preamble)
    end
end

default_config() = Attributes(
    asy = "asy", tolerance = 0.4, autosmooth = true, smoothing_angle = 20.0, surface_mode = :bezier, specular = 0.0,
    axis_labels = :aligned, max_pixels = 100_000, pdf_mode = :prc, interactive = true, render = 4.0, px_per_unit = 4.0, controls = true, compress = true, preamble = "",
)

# Makie only ships defaults for its own backends, so ours are added at load time.
function register_theme!()
    for theme in (Makie.MAKIE_DEFAULT_THEME, Makie.CURRENT_DEFAULT_THEME)
        haskey(theme, :AsymptoteMakie) || (theme[:AsymptoteMakie] = default_config())
    end
    return
end

"""
    AsymptoteMakie.activate!(; screen_config...)

Make AsymptoteMakie the active Makie backend and optionally change its defaults:

$(Base.doc(ScreenConfig))
"""
function activate!(; screen_config...)
    register_theme!()
    Makie.set_screen_config!(AsymptoteMakie, screen_config)
    Makie.set_active_backend!(AsymptoteMakie)
    return
end

# The largest turn in degrees at a point of a line that is smoothed
smoothing_angle(config::ScreenConfig) = config.autosmooth ? config.smoothing_angle : 0.0
