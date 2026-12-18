# Axes, legends and lights

```@setup axes
using AsymptoteMakie, Main.Figures
```

## Several axes

A figure can have any number of `Axis3` and `LScene`. Each can be rotated on its own. Their decorations are 3D objects and rotate with the
data, while colorbars, legends, titles and 2D axes stay where they are.

```@example axes
xs = range(-2, 2, 25)
fig = Figure(size = (850, 420))
left = Axis3(fig[1, 1]; title = "Axis3", perspectiveness = 0.5)
plt = surface!(left, xs, xs, (x, y) -> x * exp(-x^2 - y^2))
Colorbar(fig[1, 2], plt; label = "Height")
right = LScene(fig[1, 3])
meshscatter!(right, rand(Point3f, 30); color = :orange, markersize = 0.05, label = "spheres")
lines!(right, [Point3f(t, sin(6t) / 2 + 0.5, t) for t in 0:0.02:1]; color = :teal, linewidth = 4, label = "line")
Legend(fig[2, 1:3], right; orientation = :horizontal)
interactive(fig, "axes") # hide
```

Click on an entry of the legend to hide its plot. `controls = false` turns this and the button for resetting the view off.

## Themes and fonts

Themes, fonts and all attributes of axes are taken from Makie:

```@example axes
fig = with_theme(theme_dark(); fonts = (; regular = "TeX Gyre Heros Makie Italic")) do
    xs = range(-3, 3, 40)
    surface(xs, xs, (x, y) -> sin(x) * cos(y); colormap = :inferno, axis = (type = Axis3, title = "theme_dark"))
end
interactive(fig, "dark") # hide
```

Text is drawn from the outlines of the fonts that Makie uses, so any font that works in Makie works here, without LaTeX. LaTeX strings use the
font of MathTeXEngine. For example, for Fira Sans and Fira Math from TeX Live:

```julia
fira = "/usr/local/texlive/2025/texmf-dist/fonts/opentype/public"
Makie.MathTeXEngine.set_texfont_family!(
    regular = "$fira/fira/FiraSans-Regular.otf", italic = "$fira/fira/FiraSans-Italic.otf",
    bold = "$fira/fira/FiraSans-Bold.otf", bolditalic = "$fira/fira/FiraSans-BoldItalic.otf",
    math = "$fira/firamath/FiraMath-Regular.otf",
)
set_theme!(fonts = (regular = "Fira Sans", bold = "Fira Sans Bold"))
```

## Clipping

As in Makie, an `Axis3` only shows what is inside its limits. `clip_planes` cuts objects anywhere else. Surfaces and solids are cut into pieces
that are still smooth, so their edges stay sharp:

```@example axes
fig = Figure()
ax = LScene(fig[1, 1]; show_axis = false)
planes = [Plane3f(Vec3f(-1, 0, 0), 0.0f0)]
for (radius, color) in ((1.0f0, :orange), (0.7f0, :crimson), (0.4f0, :steelblue))
    mesh!(ax, Sphere(Point3f(0), radius); color, clip_planes = planes)
end
interactive(fig, "clip") # hide
```

Markers, texts and voxels are shown or hidden as a whole.

## Lights

All lights of Makie except for `EnvironmentLight` work in HTML files and images. Lights that are fixed in space stay there while you rotate the view.

```@example axes
lights = [
    AmbientLight(RGBf(0.1, 0.1, 0.1)),
    SpotLight(RGBf(2, 1.6, 1), Point3f(0, -1, 4), Vec3f(0, 0.25, -1), Vec2f(0.2, 0.5)),
    DirectionalLight(RGBf(0.1, 0.2, 0.5), Vec3f(1, 0, -1)),
]
fig = Figure(backgroundcolor = :gray10)
ax = LScene(fig[1, 1]; show_axis = false, scenekw = (; lights))
mesh!(ax, Rect3f(Point3f(-3, -3, -0.1), Vec3f(6, 6, 0.1)); color = :white)
meshscatter!(ax, [Point3f(x, y, 0.4) for x in -2:2 for y in -2:2]; markersize = 0.4, color = :white)
interactive(fig, "lights") # hide
```

PDF and V3D files and the glossy look only support ambient and directional light.
