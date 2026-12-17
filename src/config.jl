"""
* `asy = "asy"`: Asymptote executable, as a path or a `Cmd` (e.g. with `addenv`).
* `tolerance = 0.25`: how far, in screen pixels, curves and surfaces may deviate from their exact shape in
  HTML files. Smaller values look smoother when zooming but need more triangles, roughly in
  inverse proportion. Asymptote itself uses 0.75.
* `smooth_lines = 20`: `lines` are drawn as smooth curves through their points, except at corners
  where they turn by more than this angle in degrees. Use 0 for straight segments only.
* `surface_mode = :bezier`: `:bezier` fits smooth bicubic patches through `surface` grids,
  `:linear` keeps flat-sided bilinear patches that never overshoot the data.
* `specular = 0`: strength of glossy highlights. With 0, objects are shaded like in Makie. Larger values
  like 0.25 switch to Asymptote's own shading, with more contrast and shiny surfaces.
* `axis_labels = :aligned`: `:aligned` keeps the labels of the axes parallel to their axis and readable
  while the view is rotated, `:embedded` fixes the x and y labels in space, as if they were painted next
  to the axis. Labels cannot follow the view in PDF and V3D files, where they are always embedded.
* `max_pixels = 100_000`: images and heatmaps with more pixels are reduced to this size. Every pixel is drawn
  as a rectangle, so large values lead to large files.
* `pdf_mode = :prc`: 3D format embedded in PDF files, `:prc` (Adobe Reader) or `:v3d`.
* `interactive = true`: whether the 3D view in PDF files with `pdf_mode = :v3d` can be rotated. With `false`, it
  stays as it is but is still drawn sharply at every zoom level. This needs a viewer that respects the
  `ReadOnly` flag of PDF annotations. All other files can always be rotated.
* `render = 4`: resolution (pixels per bp) of the preview image in PDF files.
* `px_per_unit = 2`: resolution of bitmaps, videos and the 3D content of `record_pdf`, as in CairoMakie. A figure with `size = (600, 450)` has 1200×900 pixels.
* `controls = true`: whether HTML files have a button that resets the view, and plots can be hidden by clicking on
  their entry in a legend.
* `compress = true`: whether the content of HTML files is compressed, which makes them about 5 to 70 times smaller than
  with `false` for large plots. It is unpacked once when the file is opened. HTML animations are always compressed.
* `preamble = ""`: extra Asymptote code, inserted after the imports.
"""
struct ScreenConfig
    asy::Union{String, Cmd}
    tolerance::Float64
    smooth_lines::Float64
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

    function ScreenConfig(asy, tolerance, smooth_lines, surface_mode, specular, axis_labels, max_pixels, pdf_mode, interactive, render, px_per_unit, controls, compress, preamble)
        px_per_unit > 0 || throw(ArgumentError("px_per_unit must be positive, got $px_per_unit"))
        tolerance > 0 || throw(ArgumentError("tolerance must be positive, got $tolerance"))
        surface_mode in (:bezier, :linear) ||
            throw(ArgumentError("surface_mode must be :bezier or :linear, got $(repr(surface_mode))"))
        specular >= 0 || throw(ArgumentError("specular must not be negative, got $specular"))
        axis_labels in (:aligned, :embedded) ||
            throw(ArgumentError("axis_labels must be :aligned or :embedded, got $(repr(axis_labels))"))
        max_pixels > 0 || throw(ArgumentError("max_pixels must be positive, got $max_pixels"))
        pdf_mode in (:prc, :v3d) ||
            throw(ArgumentError("pdf_mode must be :prc or :v3d, got $(repr(pdf_mode))"))
        return new(asy, tolerance, smooth_lines, surface_mode, specular, axis_labels, max_pixels, pdf_mode, interactive, render, px_per_unit, controls, compress, preamble)
    end
end

default_config() = Attributes(
    asy = "asy", tolerance = 0.25, smooth_lines = 20.0, surface_mode = :bezier, specular = 0.0,
    axis_labels = :aligned, max_pixels = 100_000, pdf_mode = :prc, interactive = true, render = 4.0, px_per_unit = 2.0, controls = true, compress = true, preamble = "",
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
