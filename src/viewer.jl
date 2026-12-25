# Changes to the code of Asymptote's WebGL viewer, which is a part of every HTML file.
#
# The names in its code are shortened to one or two letters, which differ between versions of Asymptote. They are looked
# up in the code itself, next to text that stays the same. Changes refer to them as `@name`, both in the old and the new text.

const VIEWER_NAMES = (
    # the WebGL context, `document.asy`, and the modules for matrices
    gl = r"([\w$]+)\.enable\(\1\.BLEND\)",
    asy = r"([\w$]+)\.canvas=document\.getElementById\(\"Asymptote\"\)",
    mat4 = r"([\w$]+)\.identity\([\w$]+\),0!=window",
    mat3 = r"([\w$]+)\.fromMat4\(",
    # lists of everything that is drawn
    objects = r"window\.patch=function\([^)]*\)\{([\w$]+)\.push",
    materials = r"window\.material=function\([^)]*\)\{([\w$]+)\.push",
    lights = r"window\.light=function\([^)]*\)\{([\w$]+)\.push",
    # functions: draw everything, back to the initial view, limit the zoom, and compute the projection
    draw = r"function ([\w$]+)\(\)\{[\w$]+\.embedded&&\([\w$]+\.width=[\w$]+\.canvasWidth",
    reset = r"case\"h\":([\w$]+)\(\)",
    limitzoom = r"function ([\w$]+)\(\)\{let t=Math\.sqrt\(Number\.MAX_VALUE\)",
    project = r"\.x=[\w$]+\.y=0,([\w$]+)\(\),[\w$]+=!0,[\w$]+\(\)\}",
    # whether all objects have to be split into triangles again
    remesh = r"0==[\w$]+&&\(([\w$]+)=!1\)\}function",
    # the camera
    view = r"viewMatUniform,!1,([\w$]+)\)",
    normal = r"normMatUniform,!1,([\w$]+)\)",
    rotation = r"\.identity\(([\w$]+)\),0!=window",
    pivot = r"([\w$]+)\.z=\.5\*\(",
    zoom = r",[\w$]+=([\w$]+)=[\w$]+\.zoom0",
    lastzoom = r",([\w$]+)=[\w$]+=[\w$]+\.zoom0",
    # the number of the current material, and how many the shaders have space for
    index = r"this\.materialIndices\.push\(([\w$]+)\)",
    count = r"\"Nmaterials\",([\w$]+)\]",
    limit = r"([\w$]+)=Math\.floor\(\(\w-14\)",
    # data for the graphics card, several names
    buffers = r"\b(?!this\b)([\w$]+)\.clear\(\)\}",
)

# The names in this version, without those that are not found
function viewer_names(code)
    names = Dict{String, String}()
    for (key, pattern) in pairs(VIEWER_NAMES)
        found = unique(String(m[1]) for m in eachmatch(pattern, code))
        (length(found) == 1 || key === :buffers && !isempty(found)) && (names[string(key)] = join(found, ','))
    end
    return names
end

const VIEWER_NAME = r"@([a-z]\w*)"
has_names(code, names) = all(m -> haskey(names, m[1]), eachmatch(VIEWER_NAME, code))
fill_names(code::AbstractString, names) = replace(code, VIEWER_NAME => name -> names[SubString(name, 2)])
fill_names(code::Regex, names) = Regex(replace(code.pattern, VIEWER_NAME => name -> "\\Q$(names[SubString(name, 2)])\\E"))
fill_names(code::SubstitutionString, names) = SubstitutionString(fill_names(code.string, names))
pattern_text(code::Regex) = code.pattern
pattern_text(code) = code

# The code after a change `old => new`, or `nothing` if the old text is not there exactly once
function change_viewer(code, (old, new), names)
    has_names(pattern_text(old), names) && has_names(new isa SubstitutionString ? new.string : new, names) || return nothing
    old = fill_names(old, names)
    return count(old, code) == 1 ? replace(code, old => fill_names(new, names)) : nothing
end

# Pairs of old => new text:
# * It splits patches until they are flat to within 0.75 pixels. This number is fixed in its code, and
#   patches are only split again once the zoom has changed by a factor of 1.5.
# * Objects are shaded like in Makie, see `shading.jl`. The glossy look (`specular > 0`) keeps Asymptote's shading.
# * Vertex colors are always lit. Objects without shading can be recognized by a roughness of 0.
# * Objects can only face the viewer or be fixed in space. Labels of axes and flat arrow tips are also
#   turned until they are parallel to their axis or arrow, see `tagged_material`. Labels keep their distance
#   from the middle of the axis on the screen. A `textlabel` is moved in front of everything else.
# * It keeps its state in the top window, which is not accessible in VS Code, see `WINDOW_SCRIPT`.
function viewer_patches(config::ScreenConfig)
    return (
        # for the buttons in `compose_html`
        controls = "function @draw(){" => "function @draw(){window.asyReset=@reset;window.asyRedraw=() => {@remesh=!0;@draw()};",
        legend = r"for\((?:const|let) t of @objects\)t\.render\(\)" =>
            "for(const t of @objects)window.asyHidden(@materials[t.MaterialIndex])||t.render()",
        tolerance = ".75*Math.hypot(" => "$(asy(config.tolerance))*Math.hypot(",
        viewer_shader_patches(config)...,
        # every redraw would start another endless loop
        loop = r"([\w$]+\(\),[\w$]+\(\)),requestAnimationFrame\([\w$]+\)" => s"\1",
        orientation = "T(t){let e=this." =>
            "T(t){t=window.alignObject(t,this.c,this.controlpoints,@materials[this.MaterialIndex].fresnel0,@view,@normal);let e=this.",
        # Newer versions keep the normals and colors of one mesh for the next one. Some of them, like 3.09, also do not know
        # where a mesh is, and then draw nothing at all.
        triangles = r"(window\.triangles=function\([^)]*\)\{[^}]*)\}" => SubstitutionString(raw"""
            \1;
            const mesh=@objects[@objects.length-1];
            if(!mesh.Min) [mesh.Min,mesh.Max]=[Math.min,Math.max].map(f => mesh.controlpoints.reduce((a,b) => a.map((x,k) => f(x,b[k]))));
            window.Positions=[];window.Normals=[];window.Colors=[];window.Indices=[];}"""),
    )
end

# The page around the 3D view (see `compose_html`) is always accessible.
const WINDOW_SCRIPT = """
<script>
window.asyTop=(function() {
  try {
    return window.top.document ? window.top : window.parent;
  } catch(e) {
    return window.parent;
  }
})();
</script>
"""

# The script with the viewer, as a range of the page
function viewer_script(html)
    start = findfirst("webGLStart=function", html)
    isnothing(start) && return firstindex(html):lastindex(html)
    before, after = findprev("<script>", html, first(start)), findnext("</script>", html, last(start))
    return (isnothing(before) ? firstindex(html) : last(before) + 1):(isnothing(after) ? lastindex(html) : prevind(html, first(after)))
end

function patch_viewer(html::String, ctx::Context)
    animated = !isnothing(ctx.motion)
    range = viewer_script(html)
    code = html[range]
    names, missing_ = viewer_names(code), Symbol[]
    for (name, change) in pairs(animated ? merge(viewer_patches(ctx.config), ANIMATION_PATCHES) : viewer_patches(ctx.config))
        changed = change_viewer(code, change, names)
        isnothing(changed) ? push!(missing_, name) : (code = changed)
    end
    if !isempty(missing_)
        list = join(missing_, ", ")
        animated && error("HTML animations do not work with this version of Asymptote, because its WebGL viewer is different ($list). $(supported_versions(ctx.config))")
        @warn "Some features of HTML files do not work with this version of Asymptote, because its WebGL viewer is different ($list). $(supported_versions(ctx.config))" maxlog = 1
    end
    html = string(SubString(html, 1, prevind(html, first(range))), code, SubString(html, nextind(html, last(range))))
    animated || (html = rescale_lights(html, ctx))
    html = replace(html, "window.top." => "window.asyTop.")
    return Vector{UInt8}(replace(html, "<script>" => WINDOW_SCRIPT * orientation_script(ctx) * "<script>"; count = 1))
end
