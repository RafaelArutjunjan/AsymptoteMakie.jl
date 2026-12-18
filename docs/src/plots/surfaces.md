# Surfaces

```@setup surfaces
using AsymptoteMakie, Main.Figures
```

## surface

```@example surfaces
xs = range(0, 10, 40)
ys = range(0, 15, 40)
zs = [cos(x) * sin(y) for x in xs, y in ys]
fig = surface(xs, ys, zs; axis = (type = Axis3,))
interactive(fig, "surface") # hide
```

Surfaces are smooth, so 40 × 40 points are enough here. A measured landscape works as well:

```@example surfaces
using DelimitedFiles
volcano = readdlm(Makie.assetpath("volcano.csv"), ',', Float64)
fig = surface(volcano; colormap = :darkterrain, colorrange = (80, 190), axis = (type = Axis3, azimuth = pi / 4))
interactive(fig, "volcano") # hide
```

### Parametric surfaces

The coordinates can be matrices, which allows closed and twisted shapes. `color` is a matrix with a number or color for each point.

```@example surfaces
us, vs = range(0, 2pi, 60), range(-0.4, 0.4, 8)
x = [(1 + v * cos(u / 2)) * cos(u) for u in us, v in vs]
y = [(1 + v * cos(u / 2)) * sin(u) for u in us, v in vs]
z = [v * sin(u / 2) for u in us, v in vs]
fig = surface(x, y, z; color = [u for u in us, v in vs], colormap = :twilight, axis = (type = Axis3, aspect = :data))
interactive(fig, "moebius") # hide
```

### Flat pieces

With `surface_mode = :linear`, the points are connected without smoothing:

```julia
save("figure.html", fig; surface_mode = :linear)
```

```@example surfaces
xs = range(-2, 2, 9)
fig = surface(xs, xs, (x, y) -> exp(-x^2 - y^2); axis = (type = Axis3,))
interactive(fig, "linear"; surface_mode = :linear) # hide
```

### Glossy surfaces

By default, objects are shaded as in GLMakie. With `specular`, Asymptote's own shading is used, with shiny highlights and more contrast:

```julia
save("figure.html", fig; specular = 0.25)
```

```@example surfaces
us, vs = range(0, 2pi, 40), range(0, 2pi, 20)
x = [(1 + 0.4cos(v)) * cos(u) for u in us, v in vs]
y = [(1 + 0.4cos(v)) * sin(u) for u in us, v in vs]
z = [0.4sin(v) for u in us, v in vs]
fig = Figure()
surface!(LScene(fig[1, 1]; show_axis = false), x, y, z; color = fill(RGBf(0.2, 0.5, 0.8), 40, 20))
interactive(fig, "glossy"; specular = 0.25) # hide
```

## wireframe

```@example surfaces
xs = -8:0.5:8
zs = [sinc(hypot(x, y) / pi) for x in xs, y in xs]
fig = wireframe(xs, xs, zs; color = :black, axis = (type = Axis3,))
interactive(fig, "wireframe") # hide
```

## contour3d

```@example surfaces
xs = range(-0.5, 0.5, 100)
zs = [hypot(x, y) for x in xs, y in xs]
fig = Figure()
ax = Axis3(fig[1, 1]; aspect = (0.5, 0.5, 1), perspectiveness = 0.75)
contour3d!(ax, xs, xs, -zs; levels = -(0.025:0.05:0.475), linewidth = 2, color = :blue2)
contour3d!(ax, xs, xs, zs; levels = 0.025:0.05:0.475, linewidth = 2, color = :red2)
interactive(fig, "contour3d") # hide
```

## contourf below a surface

2D plots are drawn in the plane ``z = 0``, and can be moved with `translate!`:

```@example surfaces
xs = range(-3, 3, 40)
zs = [3(1 - x)^2 * exp(-x^2 - (y + 1)^2) - exp(-(x + 1)^2 - y^2) / 3 for x in xs, y in xs]
fig = Figure()
ax = Axis3(fig[1, 1]; limits = (-3, 3, -3, 3, -5, 8))
surface!(ax, xs, xs, zs)
filled = contourf!(ax, xs, xs, zs; levels = 12)
translate!(filled, 0, 0, -4.9)
interactive(fig, "contourf") # hide
```
