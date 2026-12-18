# Lines, points and text

```@setup lines
using AsymptoteMakie, Main.Figures
```

## lines

Lines are smooth curves through their points. Turns of more than 20 degrees stay sharp corners, see [Smooth lines are a guess](@ref).

```@example lines
ts = range(0, 2pi, 60)
knot(t, shift = 0) = Point3f((2 + cos(3t)) * cos(2t), (2 + cos(3t)) * sin(2t), sin(3t) + shift)
fig = Figure()
ax = Axis3(fig[1, 1]; aspect = :data)
lines!(ax, knot.(ts); color = ts, colormap = :hsv, linewidth = 8)
lines!(ax, knot.(ts, 3); color = :black, linewidth = 2, linestyle = :dash)
interactive(fig, "knot") # hide
```

The width of lines is given in pixels, as in Makie. It grows when you zoom in.

### Lines in 2D axes

Lines in 2D axes, legends and colorbars are drawn by CairoMakie, but with the same smooth curves as in 3D. Whether a point is smoothed is
decided by its angle on the screen: densely sampled data becomes a smooth curve, while coarse data and real corners, such as those of
`stairs`, keep their straight segments. Here, the Lissajous curve with 80 points is smooth, and the same curve with 12 points is not, as it
turns by more than 20 degrees at every point:

```@example lines
fig = Figure(size = (700, 350))
for (i, n) in enumerate((80, 12))
    ts = range(0, 2pi, n)
    ax = Axis(fig[1, i]; aspect = DataAspect(), title = "$n points")
    lines!(ax, sin.(3ts), sin.(2ts); linewidth = 3, color = ts)
    stairs!(ax, range(-1, 1, 9), 0.3sin.(1:9) .- 1.4; linewidth = 2)
end
svg_figure(fig, "lissajous") # hide
```

`smoothing_angle` sets the largest turn that is smoothed, and `autosmooth = false` gives straight segments everywhere, as in CairoMakie:

```julia
save("lissajous.svg", fig; smoothing_angle = 30)
save("lissajous.svg", fig; autosmooth = false)
```

The curves are vector graphics in PDF and SVG files. Plots with straight segments only, such as `linesegments`, are not changed.

## linesegments and stem

```@example lines
xs = range(0, 4pi, 40)
fig = Figure(size = (800, 400))
linesegments!(Axis3(fig[1, 1]), [Point3f(cos(x), sin(x), x) for x in range(0, 10pi, 100)]; color = 1:100, linewidth = 3)
stem!(Axis3(fig[1, 2]), 0.5xs, 2sin.(xs), 2cos.(xs); color = xs, colormap = :plasma, trunkcolor = :gray)
interactive(fig, "stem") # hide
```

## scatter

Markers are flat and always face the viewer. All shapes, letters, `BezierPath`s and small images are supported.

```@example lines
markers = [:circle, :rect, :diamond, :utriangle, :star5, :cross, :xcross, :hexagon, '☀', 'A']
fig = Figure()
ax = Axis3(fig[1, 1])
for (i, marker) in enumerate(markers)
    ts = range(0, 2pi, 12) .+ i / 3
    scatter!(ax, i .* cos.(ts), i .* sin.(ts), fill(i, 12); marker, markersize = 16, strokewidth = 1, color = Cycled(i))
end
interactive(fig, "markers") # hide
```

For many points, `meshscatter` or smaller numbers of points rotate more smoothly, as each marker is a separate object.

## text

Text faces the viewer by default. With `markerspace = :data`, it is fixed in space.

```@example lines
fig = Figure()
ax = LScene(fig[1, 1])
text!(
    ax, [Point3f(0, 0, i / 2) for i in 1:7];
    text = fill("Makie", 7), rotation = [i / 7 * 1.5pi for i in 1:7],
    color = [cgrad(:viridis)[x] for x in range(0, 1, 7)],
    align = (:left, :baseline), fontsize = 1, markerspace = :data
)
interactive(fig, "text-data") # hide
```

LaTeX strings, rich text and all fonts of Makie work without a LaTeX installation. `textlabel` adds a background and stays in front of other
objects.

```@example lines
xs = range(-2, 2, 30)
fig = Figure()
ax = Axis3(fig[1, 1]; xlabel = L"x_1", ylabel = L"x_2", zlabel = L"\sqrt{x_1^2 + x_2^2}")
surface!(ax, xs, xs, hypot; alpha = 0.7, colormap = :grays, transparency = true)
text!(ax, 0, -2, 2.6; text = L"\int_0^\infty e^{-x^2}\,dx", fontsize = 24, color = :crimson, align = (:center, :center))
text!(ax, 2, 0, 2.5; text = rich("H", subscript("2"), "O", color = :teal), fontsize = 24)
textlabel!(ax, Point3f(0, 0, 0); text = "minimum", fontsize = 14, offset = (0, 20), background_color = :gold)
interactive(fig, "text-latex") # hide
```
