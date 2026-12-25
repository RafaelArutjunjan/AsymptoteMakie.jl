# Makie's lights and shading model. Asymptote only knows directional lights and has its own shading model, but its
# shaders can be changed: in HTML files they are part of the page, and for bitmaps Asymptote prefers shaders in its
# working directory over its own ones.
#
# Both get the same code, and all data through channels that Asymptote passes on unchanged:
# * The lights are an array of pairs of vectors (called direction and color). The first one contains the ambient
#   light, followed by three for each light, see `light_rows`.
# * `fresnel0` and `metallic` of materials have no effect in Makie's model. See `material` and `depth_code`.

const SHADING_CODE = """
float makieDiffuse(float x) {
  // a smooth version of max(x,0)
  return x < 0.2050838 ? 0.00390625*pow(x+1.4355869,8.0) : x;
}
// The color of matcap k, with the coordinates (row,column) between 0 and 1
MATCAP_FUNCTION
// L points to the light, V to the camera, and N is the normal. parameters: shininess and weight of the light on
// the back side.
vec3 makieLight(vec3 light,vec3 L,vec3 V,vec3 N,vec3 diff,vec3 spec,vec2 parameters) {
  float c=dot(L,N),h=dot(normalize(L+V),N);
  float d=makieDiffuse(c)+parameters.y*makieDiffuse(-c);
  float s=pow(max(h,0.0),parameters.x)+parameters.y*pow(max(-h,0.0),parameters.x);
  return light*(d*diff+s*spec);
}
vec3 makieShade(vec3 X,vec3 V,vec3 N,vec3 base,vec3 spec,float rough,vec3 diff,float style) {
  // style: see `material`
  // the number can be slightly too small after the interpolation between vertices
  style=-style-1.0;
  float k=floor(style/16.0+0.001);
  style -= 16.0*k;
  bool flat_=style > 7.9;
  vec2 parameters=vec2(1.0/rough-1.0,flat_ ? style-8.0 : style);
  if(k > 0.5) base=matcapColor(int(k)-1,vec2(0.5-0.5*N.y,0.5*N.x+0.5));
  if(flat_) return base;
  vec3 color=LIGHTS[0].direction*base;
  diff *= 4.0*base;
  // WebGL needs a constant limit
  for(int i=0; i < (Nlights-1)/3; ++i) {
    if(i >= (nlights-1)/3) break;
    vec3 p=LIGHTS[3*i+1].direction,light=LIGHTS[3*i+1].color;
    vec3 u=LIGHTS[3*i+2].direction,a=LIGHTS[3*i+2].color;
    vec3 v=LIGHTS[3*i+3].direction,type=LIGHTS[3*i+3].color;
    // 0: direction, fixed to the camera, 1: direction, 2: point, 3: cone, 4: rectangle
    if(type.x < 0.5) color += makieLight(light,p,V,N,diff,spec,parameters);
    else if(type.x < 1.5) color += makieLight(light,toEye(p,0.0),V,N,diff,spec,parameters);
    else {
      vec3 d=X-toEye(p,1.0);
      float r=length(d);
      if(type.x < 2.5) light /= 1.0+a.x*r+a.y*r*r;
      else if(type.x < 3.5) light *= smoothstep(a.y,a.x,dot(d/r,toEye(u,0.0)));
      else {
        vec3 u1=toEye(u,0.0),u2=toEye(v,0.0),n=toEye(a,0.0);
        d -= dot(d,n)*n;
        light *= smoothstep(0.45,0.55,1.0-abs(dot(d,u1)/dot(u1,u1)))*smoothstep(0.45,0.55,1.0-abs(dot(d,u2)/dot(u2,u2)));
        d=n;
        r=1.0;
      }
      color += makieLight(light,-d/r,V,N,diff,spec,parameters);
    }
  }
  return color;
}
"""

# Changes the depth of a vertex, see `depth_code`. The depth is a*z+b in terms of the z coordinate
# relative to the camera, divided by the distance in perspective views.
const DEPTH_CODE = """
vec4 makieDepth(vec4 p,float code) {
  if(code == 0.0) return p;
  if(code > 999.0) {
    p.z=-0.98*p.w+0.01*p.z;
    return p;
  }
  vec3 row=vec3(projViewMat[0][2],projViewMat[1][2],projViewMat[2][2]);
  PERSPECTIVE
  p.z=max(p.z+p.w*code*scale,-0.999*p.w);
  return p;
}
"""
# for shaders with a variable that tells if the view is orthographic
depth_code_with_uniform() = replace(
    DEPTH_CODE, "PERSPECTIVE" => "float scale=-length(row);\nif(!orthographic) {$(replace(PERSPECTIVE_DEPTH, ",scale=" => ";scale="))}"
)
const PERSPECTIVE_DEPTH = "float a=dot(row,vec3(viewMat[0][2],viewMat[1][2],viewMat[2][2])),scale=projViewMat[3][2]-a*viewMat[3][2];"
const OVERDRAW = 1000.0

# ---------------------------------------------------------------- lights

# Pairs of vectors that describe the lights of a scene, for `makieShade`. `unit` is the length of one unit in the
# coordinates of the shader.
function light_rows(ctx::Context, unit)
    info, graph = ctx.info, ctx.info.scene.compute
    x, y, z, _ = view_frame(info)
    in_view(v) = Vec3d(dot(v, x), dot(v, y), dot(v, z))
    direction(v) = in_view(normalize(Vec3d(v)))
    position(p) = unit * in_view(Vec3d(p) - info.eye)
    zero3 = Vec3d(0)
    rows = [(rgb(graph[:ambient_color][]), zero3)]
    add(p, color, u, a, v, type) = push!(rows, (p, rgb(color)), (u, a), (v, Vec3d(type, 0, 0)))
    for light in scene_lights(info)
        if light isa Makie.DirectionalLight
            fixed = light.camera_relative
            v = normalize(Vec3d(light.direction))
            add(fixed ? -v : -in_view(v), light.color, zero3, zero3, zero3, fixed ? 0 : 1)
        elseif light isa Makie.PointLight
            a = light.attenuation
            add(position(light.position), light.color, zero3, Vec3d(a[1] / unit, a[2] / unit^2, 0), zero3, 2)
        elseif light isa Makie.SpotLight
            angles = cos.(Float64.(light.angles))
            add(position(light.position), light.color, direction(light.direction), Vec3d(angles..., 0), zero3, 3)
        elseif light isa Makie.RectLight
            add(position(light.position), light.color, unit * in_view(light.u1), direction(light.direction), unit * in_view(light.u2), 4)
        else
            warn_once(ctx, typeof(light), "AsymptoteMakie does not support $(nameof(typeof(light))), skipping.")
        end
    end
    return rows
end

rgb(c) = Vec3d(red(c), green(c), blue(c))

# Like in Makie, only one light is used with `FastShading`
function scene_lights(info::SceneInfo)
    graph = info.scene.compute
    lights = filter(l -> !(l isa Makie.DirectionalLight && iszero(l.direction)), graph[:lights][])
    graph[:lighting_mode][] == Makie.FastShading || return lights
    k = findfirst(l -> l isa Makie.DirectionalLight, lights)
    return isnothing(k) ? empty(lights) : lights[k:k]
end

# Whether objects are shaded like in Makie, by the code above
makie_shading(ctx::Context) = ctx.config.specular == 0 &&
    (ctx.format === :html || ctx.format === :png && !isnothing(image_shaders(ctx.config)))

# Whether the depth of objects can be changed
changes_depth(ctx::Context) = ctx.format === :html || ctx.format === :png && !isnothing(image_shaders(ctx.config))

function light_code(ctx::Context)
    makie_shading(ctx) || return directional_light_code(ctx)
    rows = light_rows(ctx, view_frame(ctx.info)[4] * ctx.unit)
    colors = join(("{$(join(asy.(c), ',')),1}" for (_, c) in rows), ',')
    # these arrays are not normalized
    return """
    light(black,(0,0,1));
    currentlight.position=new triple[]{$(join((asy(p) for (p, _) in rows), ','))};
    currentlight.diffuse=new real[][]{$colors};
    currentlight.specular=currentlight.diffuse"""
end

# Asymptote's own lights are fixed relative to the viewer, like Makie's default light.
function directional_light_code(ctx::Context)
    info, config, graph = ctx.info, ctx.config, ctx.info.scene.compute
    glossy = config.specular > 0
    brighten(c) = RGBf(clamp.((red(c), green(c), blue(c)) ./ (glossy ? 1 : 1 - FRESNEL0), 0, 1)...)
    x, y, z, _ = view_frame(info)
    directional = filter(l -> l isa Makie.DirectionalLight, scene_lights(info))
    others = unique(string(nameof(typeof(l))) for l in scene_lights(info) if !(l isa Makie.DirectionalLight))
    isempty(others) || warn_once(
        ctx, :lights, "AsymptoteMakie only supports $(join(others, " and ")) in HTML files and bitmaps " *
            "with the default `specular = 0`, skipping."
    )
    positions = map(directional) do light
        v = -Vec3d(light.direction)
        light.camera_relative ? v : Vec3d(dot(v, x), dot(v, y), dot(v, z))
    end
    colors = asy.(brighten.(l.color for l in directional))
    # There is no ambient light in Asymptote, but weak lights from everywhere have nearly the same effect. Many of
    # them are needed to make their highlights invisible. A surface receives a quarter of them on average.
    # The glossy look has a single weak light at the viewer instead.
    n = glossy ? 1 : 60
    ambient = asy(brighten(graph[:ambient_color][]) * (glossy ? 1 : 4 / n))
    return "light(new pen[]{$(join([colors; fill(ambient, n)], ','))},\n" *
        "  new pen[]{$(join([colors; fill("black", n)], ','))},\n" *
        "  new triple[]{$(join(asy.([positions; glossy ? [Vec3d(0, 0, 1)] : sphere_points(n)]), ','))})"
end

# n evenly distributed directions (a Fibonacci lattice)
function sphere_points(n)
    return map(1:n) do i
        z = 1 - (2i - 1) / n
        phi = i * pi * (3 - sqrt(5))
        return Vec3d(sqrt(1 - z^2) * cos(phi), sqrt(1 - z^2) * sin(phi), z)
    end
end

# ---------------------------------------------------------------- materials

# Asymptote splits light into a reflected part, at least FRESNEL0, and a diffuse part (the rest).
# The lights are brightened to make up for the missing diffuse part, see `directional_light_code`.
const FRESNEL0 = 0.15

# Makie's highlights have the brightness `specular` and the width of a Blinn-Phong lobe with exponent
# `shininess`. This converts them to the GGX model of Asymptote, where the peak of a highlight is
# FRESNEL0 * specular / (4 * alpha^2 * cos), with an angle of typically 25 degrees.
function highlight(specular, shininess)
    alpha2 = 2 / (shininess + 2)
    strength = 4 * 0.9 * alpha2 * specular * (1 - FRESNEL0) / FRESNEL0
    return (specular = clamp(strength, 0, 1), shininess = 1 - alpha2^(1 / 4))
end

# The glossy look of `specular > 0` uses the defaults of Asymptote. Plots that are more or less shiny
# than Makie's default of 0.2 stay so.
glossy_highlight(strength, specular) = (specular = clamp(strength * specular / 0.2, 0, 1), shininess = 0.75)

attribute(plot, name, default) = haskey(plot.attributes, name) ? plot.attributes[name][] : default

# The `matcap` of a plot, a texture that replaces its color
function matcap(plot)
    image = attribute(plot, :matcap, nothing)
    return image isa AbstractMatrix ? image : nothing
end

# In PDF files, the material would be the same as without a matcap
function material(ctx::Context, plot, color; vertex_colors = false)
    color = RGBAf(color)
    opacity = alpha(color) < 1 ? "+opacity($(asy(alpha(color))))" : ""
    if !plot.use_shading[] && isnothing(matcap(plot)) && (has_marks(ctx) || makie_shading(ctx))
        # the shader adds the colors of vertices
        return paint(ctx, vertex_colors ? RGBAf(0, 0, 0, alpha(color)) : color)
    end
    base, image, backlight = RGBf(color), matcap(plot), Float64(attribute(plot, :backlight, 0))
    if !makie_shading(ctx)
        hint = "in HTML files and bitmaps with the default `specular = 0`, skipping."
        isnothing(image) || warn_once(ctx, :matcap, "AsymptoteMakie only supports `matcap` $hint")
        specular, glossy = Float64(maximum(plot.specular[])), ctx.config.specular > 0
        h = glossy ? glossy_highlight(ctx.config.specular, specular) : highlight(specular, Float64(plot.shininess[]))
        return "material($(asy(base))$opacity,specularpen=$(specular_pen(ctx, asy_gray(h.specular)))," *
            "shininess=$(asy(h.shininess)),fresnel0=$(asy(glossy ? 0.04 : FRESNEL0))$(depth_argument(ctx)))"
    end
    # Pens are limited to values from 0 to 1, but not the other numbers. `fresnel0` is negative here, such that it
    # cannot be one of the tags in `text.jl`.
    diffuse = RGBf(clamp.(Vec3d(plot.diffuse[]) ./ 4, 0, 1)...)
    specular = RGBf(clamp.(Vec3d(plot.specular[]), 0, 1)...)
    style = 1 + clamp(backlight, 0, 4) + (plot.use_shading[] ? 0 : 8) + (isnothing(image) ? 0 : 16 * matcap_index(ctx, image))
    shininess = 1 - 1 / (1 + max(Float64(plot.shininess[]), 0.01))
    vertex_colors && (base = diffuse) # see `DIFFUSE_WEIGHT_CODE`
    return "material($(asy(base))$opacity,$(asy(diffuse)),$(specular_pen(ctx, asy(specular)))," *
        "shininess=$(asy(shininess)),fresnel0=$(asy(-style))$(depth_argument(ctx)))"
end

asy_gray(x) = "gray($(asy(x)))"

# objects with a matcap but without shading are drawn by the same shader
lighting(ctx::Context, plot) =
    plot.use_shading[] || makie_shading(ctx) && !isnothing(matcap(plot)) ? "currentlight" : unlit(ctx)
# the light that objects without shading need to keep the other properties of their material
unlit(ctx::Context) = has_marks(ctx) ? "currentlight" : "nolight"

# ---------------------------------------------------------------- depth and layers

# Materials also contain the change of the depth (`metallic`) and the layer (the opacity of the highlight)
depth_argument(ctx::Context) = ctx.mark.depth == 0 ? "" : ",metallic=$(asy(ctx.mark.depth))"
specular_pen(ctx::Context, pen) = ctx.mark.layer == 0 ? pen : "$pen+opacity($(asy(LAYER_UNIT * ctx.mark.layer)))"
const LAYER_UNIT = 0.0001
has_marks(ctx::Context) = ctx.mark.depth != 0 || ctx.mark.layer != 0

# The color of an object without shading
paint(ctx::Context, color, tag = 0) = has_marks(ctx) || tag != 0 ? tagged_material(ctx, color, tag) : asy(color)

# For lines and dots, whose width is a part of their pen
function paint_line(ctx::Context, color, width, style = "")
    has_marks(ctx) || return pen(color, width) * style
    return tagged_material(ctx, color, 0, "+linewidth($(asy(width))bp)$style")
end

# The number that tells the shader how to change the depth: the shift in units of the coordinates of the shader, or
# `OVERDRAW`. Makie's `depth_shift` is a part of the visible range of depths, which is different in Asymptote.
function depth_code(ctx::Context, plot)
    attribute(plot, :overdraw, false) && return OVERDRAW
    shift = Float64(attribute(plot, :depth_shift, 0))
    shift == 0 && return 0.0
    projection, unit = ctx.info.view.projection, view_frame(ctx.info)[4] * ctx.unit
    ctx.info.orthographic || return shift / projection[3, 4] / unit
    projection[4, 3] == 0 && return shift * unit / projection[3, 3]
    # an `Axis3` without perspective only has a very small one in Makie
    return shift * unit * norm(ctx.info.eye - ctx.info.lookat)^2 / projection[3, 4]
end

# Calls `f` with the marks of an atomic plot
function with_marks(f, ctx::Context, plot)
    old, code = ctx.mark, depth_code(ctx, plot)
    if code != 0 && !changes_depth(ctx)
        name = code == OVERDRAW ? "overdraw" : "depth_shift"
        warn_once(ctx, Symbol(name), "AsymptoteMakie only supports `$name` in HTML files and bitmaps.")
        code = 0.0
    end
    ctx.mark = (depth = code, layer = get(ctx.layers, plot, old.layer))
    try
        return f()
    finally
        ctx.mark = old
    end
end

# ---------------------------------------------------------------- matcaps

# The number of a matcap, starting with 1
matcap_index(ctx::Context, image) = first(get!(() -> (length(ctx.matcaps) + 1, RGBf.(image)), ctx.matcaps, objectid(image)))

matcap_images(ctx::Context) = last.(sort!(collect(values(ctx.matcaps)); by = first))

# Averages over parts of the image, with at least one pixel each
function resize_image(image, n)
    part(i, size) = fld((i - 1) * size, n) + 1:max(fld(i * size, n), fld((i - 1) * size, n) + 1)
    return [(p = view(image, part(i, size(image, 1)), part(j, size(image, 2))); sum(p) / length(p)) for i in 1:n, j in 1:n]
end

# For bitmaps, they are a part of the shader
function matcap_shader_code(images)
    isempty(images) && return "vec3 matcapColor(int k,vec2 p) {return vec3(0.5);}"
    # Graphics cards allow about 4000 numbers. The compiler is extremely slow with constants instead of a uniform.
    n = floor(Int, sqrt(3600 / length(images)))
    hexcode(c) = "0x" * hex(RGB{N0f8}(c)) * "u"
    data = join((hexcode(c) for image in images for c in permutedims(resize_image(image, n))), ',')
    return """
    uniform uint matcapData[$(n^2 * length(images))]=uint[]($data);
    vec3 matcapPixel(int k,ivec2 p) {
      p=clamp(p,ivec2(0),ivec2($(n - 1)));
      uint c=matcapData[k*$(n^2)+p.x*$n+p.y];
      return vec3(float(c >> 16),float((c >> 8) & 255u),float(c & 255u))/255.0;
    }
    vec3 matcapColor(int k,vec2 p) {
      p=p*$n.0-0.5;
      ivec2 q=ivec2(floor(p));
      vec2 t=p-vec2(q);
      return mix(mix(matcapPixel(k,q),matcapPixel(k,q+ivec2(0,1)),t.y),
                 mix(matcapPixel(k,q+ivec2(1,0)),matcapPixel(k,q+ivec2(1,1)),t.y),t.x);
    }"""
end

# In HTML files, they are a texture with one image on top of the other, which have this size
const MATCAP_SIZE = 128

const MATCAP_TEXTURE_CODE = """
uniform sampler2D matcaps;
uniform float matcapCount;
vec3 matcapColor(int k,vec2 p) {
  p=clamp(p,0.5/$MATCAP_SIZE.0,1.0-0.5/$MATCAP_SIZE.0);
  return texture2D(matcaps,vec2(p.y,(float(k)+p.x)/max(matcapCount,1.0))).rgb;
}"""

function matcap_script(ctx::Context)
    images = matcap_images(ctx)
    isempty(images) && return "window.bindMatcaps=function() {};"
    bytes = UInt8[reinterpret(UInt8, N0f8(clamp(x, 0, 1))) for image in images for c in permutedims(resize_image(image, MATCAP_SIZE)) for x in (red(c), green(c), blue(c))]
    return """
    (function() {
      const data=Uint8Array.from(atob("$(base64encode(bytes))"),c => c.charCodeAt(0)),n=$(length(images));
      let texture=null;
      window.bindMatcaps=function(gl,shader) {
        gl.activeTexture(gl.TEXTURE7);
        if(!texture) {
          texture=gl.createTexture();
          gl.bindTexture(gl.TEXTURE_2D,texture);
          gl.pixelStorei(gl.UNPACK_ALIGNMENT,1);
          gl.texImage2D(gl.TEXTURE_2D,0,gl.RGB,$MATCAP_SIZE,$MATCAP_SIZE*n,0,gl.RGB,gl.UNSIGNED_BYTE,data);
          for(const p of [gl.TEXTURE_WRAP_S,gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D,p,gl.CLAMP_TO_EDGE);
          for(const p of [gl.TEXTURE_MIN_FILTER,gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_2D,p,gl.LINEAR);
        }
        gl.bindTexture(gl.TEXTURE_2D,texture);
        gl.uniform1i(gl.getUniformLocation(shader,"matcaps"),7);
        gl.uniform1f(gl.getUniformLocation(shader,"matcapCount"),n);
      };
    })();"""
end

# ---------------------------------------------------------------- shaders for bitmaps

# Asymptote's shaders, or `nothing` if this version has other ones
const IMAGE_SHADERS = Dict{Any, Union{Nothing, NTuple{2, String}}}()
const IMAGE_SHADERS_LOCK = ReentrantLock()

shader_folder(config::ScreenConfig) = has_new_renderer(config) ? "shaders/GL" : "shaders"

function image_shaders(config::ScreenConfig)
    return lock(IMAGE_SHADERS_LOCK) do
        get!(IMAGE_SHADERS, config.asy) do
            folder = shader_folder(config)
            code = "write(locatefile(\"$folder/fragment.glsl\"),endl); write(locatefile(\"$folder/vertex.glsl\"),endl);"
            paths = try
                readlines(pipeline(Cmd(`$(config.asy) -noView $(image_flags(config)) -c $code`; dir = tempdir()); stderr = devnull))
            catch e
                e isa Union{Base.IOError, ProcessFailedException} || rethrow()
                return nothing # drawing the image shows the error
            end
            files = length(paths) == 2 && all(isfile, paths) ? (read(paths[1], String), read(paths[2], String)) : ("", "")
            patches = image_shader_patches(config, last(files), Matrix{RGBf}[])
            if any(((file, changes),) -> any(p -> count(first(p), file) != 1, changes), zip(files, patches))
                @warn "Could not change the shaders of this version of Asymptote. Bitmaps have a slightly different shading, " *
                    "without point lights, `backlight`, `matcap`, `overdraw` and `depth_shift`. $(supported_versions(config))"
                return nothing
            end
            return files
        end
    end
end

# The factor of diffuse light is stored in the emissive color, but Asymptote removes this from triangles with vertex colors.
# Objects with vertex colors do not need the diffuse color of their material, so it is stored there.
const DIFFUSE_WEIGHT_CODE = """
#ifdef GENERAL
#define DIFFUSE_WEIGHT (materialIndex < 0 ? m.diffuse.rgb : emissive.rgb)
#elif defined(COLOR)
#define DIFFUSE_WEIGHT m.diffuse.rgb
#else
#define DIFFUSE_WEIGHT emissive.rgb
#endif
"""

# `original` is the vertex shader
function image_shader_patches(config::ScreenConfig, original, matcaps)
    is_new = has_new_renderer(config)
    shading = replace(SHADING_CODE, "LIGHTS" => "lights", "nlights" => "int(nlights)", "MATCAP_FUNCTION" => matcap_shader_code(matcaps))
    shade = config.specular > 0 ? "color += BRDF(viewDir,L)*radiance;" :
        "if(i == 0u) color=makieShade(EyePosition,viewDir,normal,Diffuse,Specular,Roughness,DIFFUSE_WEIGHT,Fresnel0);"
    fragment = (
        "in vec3 Normal;" => "in vec3 Normal;\nin vec3 EyePosition;\nvec3 toEye(vec3 v,float w) {return v;}\n$(is_new ? "#define DIFFUSE_WEIGHT emissive.rgb\n" : DIFFUSE_WEIGHT_CODE)$shading",
        "color += BRDF(viewDir,L)*radiance;" => "if(Roughness == 0.0) color=emissive.rgb+Diffuse; else $shade",
    )
    depth = occursin("uniform bool orthographic;", original) ? depth_code_with_uniform() : replace(
        DEPTH_CODE, "PERSPECTIVE" =>
            "\n#ifdef ORTHOGRAPHIC\nfloat scale=-length(row);\n#else\n$PERSPECTIVE_DEPTH\n#endif\n"
    )
    # newer versions read materials in the vertex shader
    is_new && return fragment, (
        "void main()" => "#ifdef NORMAL\nout vec3 EyePosition;\n$depth\n#endif\nvoid main()",
        "Fresnel0_in=parameters[2];" => """
        Fresnel0_in=parameters[2];
        EyePosition=position;
        gl_Position=makieDepth(gl_Position,parameters[1]);
        $(config.specular > 0 ? "" : """
        #ifdef GENERAL
        if(material < 0) {diffuse=color; emissive.rgb=m.diffuse.rgb;}
        #elif defined(COLOR)
        diffuse=color;
        emissive.rgb=m.diffuse.rgb;
        #endif""")""",
    )
    vertex = (
        "void main()" => """
        #if defined(NORMAL) && defined(MATERIAL)
        out vec3 EyePosition;
        struct Material {
          vec4 diffuse,emissive,specular;
          vec4 parameters;
        };
        uniform MaterialBuffer {
          Material Materials[Nmaterials];
        };
        $depth
        #endif
        void main()""",
        "materialIndex=material;" => """
        materialIndex=material;
        #ifdef NORMAL
        EyePosition=position;
        #ifdef GENERAL
        gl_Position=makieDepth(gl_Position,Materials[abs(material)-1].parameters[1]);
        #else
        gl_Position=makieDepth(gl_Position,Materials[material].parameters[1]);
        #endif
        #endif""",
    )
    return fragment, vertex
end

# The files for the working directory of Asymptote, as name => content
function image_shader_files(ctx::Context)
    shaders = image_shaders(ctx.config)
    isnothing(shaders) && return Pair{String, String}[]
    return [
        "$(shader_folder(ctx.config))/$name.glsl" => reduce(replace, changes; init = shader)
            for (name, shader, changes) in zip(("fragment", "vertex"), shaders, image_shader_patches(ctx.config, last(shaders), matcap_images(ctx)))
    ]
end

# ---------------------------------------------------------------- shaders in HTML files

# Changes to the viewer, see `viewer_patches`
function viewer_shader_patches(config::ScreenConfig)
    in_string(code) = replace(code, "\n" => "\\n")
    shading = replace(SHADING_CODE, "LIGHTS" => "Lights", "MATCAP_FUNCTION" => MATCAP_TEXTURE_CODE)
    shade = config.specular > 0 ? "color += BRDF(viewDir,L)*radiance;" :
        "if(i == 0) color=makieShade(EyePosition,viewDir,normal,diffuse.rgb,specular,roughness,emissive.rgb,fresnel0);"
    # see `DIFFUSE_WEIGHT_CODE`, the viewer reads materials in the vertex shader
    parameters = "  fresnel0=parameters[2];\n#else\n  emissive=Materials[int(materialIndex)].emissive;\n#endif // NORMAL\n#endif // WEBGL2"
    weight = """
    #if defined(TRANSPARENT) || defined(GENERAL)
      if(nlights > 0 && materialIndex < 0.0) {diffuse=color; emissive.rgb=m.diffuse.rgb;}
    #elif defined(COLOR)
      if(nlights > 0) {diffuse=color; emissive.rgb=m.diffuse.rgb;}
    #endif
    """
    return (
        weight = in_string(parameters) => in_string(replace(parameters, "#else" => (config.specular > 0 ? "" : weight) * "#else")),
        lighting = "color += BRDF(viewDir,L)*radiance;" => "if(roughness == 0.0) color=emissive.rgb+diffuse.rgb;else $shade",
        shading = "float Roughness2;" => in_string("""
        float Roughness2;
        uniform mat4 viewMat;
        vec3 toEye(vec3 v,float w) {return (viewMat*vec4(v,w)).xyz;}
        $shading"""),
        position = "IN vec3 ViewPosition;" => in_string("IN vec3 ViewPosition;\nIN vec3 EyePosition;"),
        vertexposition = "OUT vec3 ViewPosition;" => in_string("OUT vec3 ViewPosition;\nOUT vec3 EyePosition;\n$(depth_code_with_uniform())"),
        depth = "Normal=normalize(normal*normMat);" => in_string(
            """
            Normal=normalize(normal*normMat);
            EyePosition=(viewMat*v).xyz;
            #if defined(TRANSPARENT) || defined(GENERAL)
            gl_Position=makieDepth(gl_Position,Materials[int(abs(materialIndex))-1].parameters[1]);
            #else
            gl_Position=makieDepth(gl_Position,Materials[int(materialIndex)].parameters[1]);
            #endif"""
        ),
        matcap = r"@gl\.uniform1i\((\w+)\.orthographicUniform,(?:1,)?@asy\.orthographic\)" =>
            s"@gl.uniform1i(\1.orthographicUniform,@asy.orthographic?1:0),window.bindMatcaps(@gl,\1)",
    )
end

# Asymptote makes orthographic views smaller if a label reaches beyond them, so the length of one unit on the page
# is only known at the end. The positions of lights depend on it.
function rescale_lights(html::String, ctx::Context)
    ctx.info.orthographic && makie_shading(ctx) || return html
    rows = light_rows(ctx, 1.0)
    any(i -> rows[i + 2][2][1] >= 2, 2:3:length(rows)) || return html
    # from the page to the scene
    transform = parse.(Float64, split(match(r"document\.asy\.Transform=\[([^\]]*)\]", html)[1], ','))
    rows = light_rows(ctx, 1 / norm(transform[1:4:9]))
    i = 0
    return replace(html, r"^light\(\s*\[[^\]]*\],\s*\[[^\]]*\]\)"m => _ -> begin
        i += 1
        "light(\n[$(join(asy.(rows[i][1]), ','))],\n[$(join(asy.(rows[i][2]), ','))])"
    end)
end
