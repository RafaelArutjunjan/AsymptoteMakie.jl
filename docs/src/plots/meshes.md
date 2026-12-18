# Meshes and solids

```@setup meshes
using AsymptoteMakie, Main.Figures
```

## mesh

```@example meshes
using FileIO
brain = load(Makie.assetpath("brain.stl"))
fig = mesh(
    brain;
    color = [tri[1][2] for tri in brain for i in 1:3], colormap = Reverse(:Spectral),
    axis = (type = Axis3, aspect = :data)
)
interactive(fig, "brain") # hide
```

Triangles stay triangles, since nothing is known about the shape that they approximate. If the mesh has normals for its vertices, the
light changes smoothly across the triangles. The `.stl` file here has none, so each triangle is flat.

### Solids

`Sphere`, `Cylinder` and `Cone` are drawn with their true shape if they have a single color, and stay round at any zoom:

```@example meshes
using Makie.GeometryBasics: Cone, Cylinder
fig = Figure()
ax = LScene(fig[1, 1]; show_axis = false)
mesh!(ax, Sphere(Point3f(0), 1.0f0); color = :orange)
mesh!(ax, Cylinder(Point3f(2.5, 0, -1), Point3f(2.5, 0, 1), 0.8f0); color = :steelblue)
mesh!(ax, Cone(Point3f(5, 0, -1), Point3f(5, 0, 1), 1.0f0); color = :seagreen)
mesh!(ax, Rect3f(Point3f(6.7, -0.8, -1), Vec3f(1.6, 1.6, 2)); color = :crimson)
interactive(fig, "solids") # hide
```

### Images on a mesh

```@example meshes
using Makie.GeometryBasics: Tessellation, uv_normal_mesh
earth = load(Makie.assetpath("earth.png"))
fig = Figure()
ax = LScene(fig[1, 1]; show_axis = false)
mesh!(ax, uv_normal_mesh(Tessellation(Sphere(Point3f(0), 1.0f0), 60)); color = earth)
interactive(fig, "earth") # hide
```

Asymptote has no images, so every pixel becomes a small polygon. Larger images are reduced to `max_pixels = 100_000`, with a warning.

## meshscatter

Spheres are the default marker. Any mesh can be used instead, with a size, rotation and color for each of them.

```@example meshes
ts = 1:0.5:20
fig = meshscatter(
    cos.(ts), sin.(ts), range(0, 3, length(ts));
    markersize = 0.12, color = ts, axis = (type = Axis3, aspect = :data)
)
interactive(fig, "meshscatter") # hide
```

```@example meshes
xs = range(-2, 2, 9)
points = [Point3f(x, y, 0) for x in xs for y in xs]
heights = [0.2 + exp(-x^2 - y^2) for x in xs for y in xs]
fig = meshscatter(
    points;
    marker = Rect3f(Point3f(-0.5, -0.5, 0), Vec3f(1)), markersize = [Vec3f(0.4, 0.4, h) for h in heights],
    color = heights, colormap = :plasma, axis = (type = Axis3,)
)
interactive(fig, "bars") # hide
```

## band

```@example meshes
lower = fill(Point3f(0), 100)
upper = [Point3f(sin(x), cos(x), 1) for x in range(0, 2pi, 100)]
fig = band(lower, upper; color = repeat([1:50; 50:-1:1], outer = 2), axis = (type = Axis3,))
interactive(fig, "band") # hide
```

## poly

```@example meshes
fig = Figure()
ax = Axis3(fig[1, 1]; aspect = :data)
poly!(ax, Circle(Point2f(0), 1.0f0); color = (:orange, 0.6), strokewidth = 2)
poly!(ax, Rect3f(Point3f(1.5, -0.5, 0), Vec3f(1)); color = :steelblue, strokewidth = 2, strokecolor = :black)
interactive(fig, "poly") # hide
```
