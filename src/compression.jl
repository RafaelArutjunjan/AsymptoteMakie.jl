# Compact storage of what Asymptote writes to HTML files. Most of it are the coordinates of many objects of the same kind,
# like `patch([[-3.422408,-120.3396,-55284.62],...],0,6);`. They are stored as tables of integers, as differences from
# a guess based on earlier numbers, which are mostly close to zero. The page turns them back into the same objects when it is
# loaded (`UNPACK_SCRIPT`), so that this does not change how fast they are drawn.

using CairoMakie.Cairo.Cairo_jll.Zlib_jll: libz

function deflate(data::AbstractVector{UInt8})
    out = Vector{UInt8}(undef, @ccall libz.compressBound(length(data)::Culong)::Culong)
    n = Ref{Culong}(length(out))
    status = @ccall libz.compress2(out::Ptr{UInt8}, n::Ref{Culong}, data::Ptr{UInt8}, length(data)::Culong, 6::Cint)::Cint
    status == 0 || error("Compressing an HTML file failed with the error code $status of zlib.")
    return resize!(out, n[])
end
deflate(text::String) = deflate(Vector{UInt8}(text))

js(x::Real) = string(round(Float64(x); sigdigits = 10))
js(xs) = "[$(join(js.(xs), ','))]"

# The part of the page with the scene
scene_script(html) = (findlast("<script>", html)[end] + 1):(findlast("</script>", html)[1] - 1)

# A number `digits / 10^decimals`
struct Decimal
    digits::Int
    decimals::Int
end

Base.Float64(x::Decimal) = x.decimals >= 0 ? x.digits / exp10(x.decimals) : x.digits * exp10(-x.decimals)

isdigit_(c::UInt8) = UInt8('0') <= c <= UInt8('9')
isname(c::UInt8) = isdigit_(c) || UInt8('a') <= c <= UInt8('z') || UInt8('A') <= c <= UInt8('Z') || c in (UInt8('_'), UInt8('.'), UInt8('$'))

# Takes the numbers out of some code. What remains is the same for similar objects, with `SLOT` for each number.
const SLOT = 0x01
function take_numbers!(numbers::Vector{Decimal}, template::Vector{UInt8}, code::AbstractString)
    empty!(template)
    bytes = codeunits(code)
    k, n = 1, length(bytes)
    while k <= n
        c = bytes[k]
        negative = c == UInt8('-')
        start = negative ? k + 1 : k
        if !(start <= n && isdigit_(bytes[start])) || (k > 1 && isname(bytes[k - 1]))
            c == UInt8('\n') || push!(template, c)
            k += 1
            continue
        end
        digits, decimals, point = 0, 0, false
        k = start
        while k <= n && (isdigit_(bytes[k]) || bytes[k] == UInt8('.'))
            if bytes[k] == UInt8('.')
                point = true
            else
                digits = 10digits + (bytes[k] - UInt8('0'))
                decimals += point
            end
            k += 1
        end
        if k <= n && bytes[k] == UInt8('e')
            stop = k + 1
            while stop < n && (isdigit_(bytes[stop + 1]) || stop == k + 1 && !isdigit_(bytes[stop]))
                stop += 1
            end
            decimals -= parse(Int, SubString(code, k + 1, stop))
            k = stop + 1
        end
        while decimals > 0 && digits % 10 == 0
            digits ÷= 10
            decimals -= 1
        end
        push!(numbers, Decimal(negative ? -digits : digits, digits == 0 ? 0 : decimals))
        push!(template, SLOT)
    end
    return
end

# For each number, its position in the innermost brackets, how many numbers are there, and where they start
function slot_places(template)
    places, open_ = NTuple{3, Int}[], Vector{Int}[]
    finish(slots) = for (k, s) in enumerate(slots)
        places[s] = (k, length(slots), first(slots))
    end
    for c in template
        if c in (UInt8('['), UInt8('('))
            push!(open_, Int[])
        elseif c in (UInt8(']'), UInt8(')'))
            slots = pop!(open_)
            c == UInt8(']') && finish(slots)
        elseif c == SLOT
            push!(places, (1, 1, length(places) + 1))
            isempty(open_) || push!(open_[end], length(places))
        end
    end
    return places
end

# How many decimals are needed, for at most 8 significant digits. Asymptote writes most coordinates with 7, in pixels. Thus 4
# decimals are as good for everything that is not in the center of the picture. Colors need 3 for steps that are smaller than
# those of a screen. `len` is the number of coordinates of the point (3) or color (4).
function needed_decimals(largest, decimals, len)
    largest > 0 || return 0
    magnitude = floor(Int, log10(largest))
    len == 3 && (decimals = min(decimals, max(4, 3 - magnitude)))
    len == 4 && (decimals = min(decimals, 3))
    return clamp(decimals, 0, max(7 - magnitude, 0))
end

function to_steps(x::Decimal, decimals)
    d = decimals - x.decimals
    d >= 0 && return x.digits * 10^d
    d < -18 && return 0
    return round(Int, x.digits // 10^-d)
end

bits(d) = 64 - leading_zeros(unsigned(abs(d)))

# Guesses for the 16 points of a Bezier patch, see `bezier` in `UNPACK_SCRIPT`. The ones on the boundary continue straight lines or
# are like on the opposite side. They are unpacked first, and the inner ones follow from them as in Asymptote.
function bezier_guess(q, r, c)
    point, x = divrem(c - 1, 3)
    i, j = divrem(point, 4)
    at(i, j) = @inbounds q[r, 12i + 3j + x + 1]
    if i in (1, 2) && j in (1, 2)
        a, b = i == 1 ? 0 : 3, j == 1 ? 0 : 3
        A, B = 3 - a, 3 - b
        return fld(-4at(a, b) + 6(at(a, j) + at(i, b)) - 2(at(a, B) + at(A, b)) + 3(at(A, j) + at(i, B)) - at(A, B) + 4, 9)
    end
    i in (1, 2) && j == 3 && return at(i, 0) + at(i - 1, 3) - at(i - 1, 0)
    j >= 2 && return 2at(i, j - 1) - at(i, j - 2)
    i == 0 && return j == 0 ? (r > 1 ? q[r - 1, c] : 0) : at(0, 0)
    j == 0 && return i == 1 ? at(0, 0) : 2at(i - 1, 0) - at(i - 2, 0)
    return at(3, 0) + at(0, 1) - at(0, 0)
end

# The guess of kind 0 is the same number of the previous object, the one of kind k > 0 is the number k places before.
column_guess(q, r, c, kind) = kind == 0 ? (r > 1 ? q[r - 1, c] : 0) : q[r, c - kind]

# Writes the numbers of `n` similar objects to `data`. Returns code for a function that creates them, or `nothing` if this is
# not possible.
function table_code(data::Vector{UInt8}, numbers::Vector{Decimal}, n, template::Vector{UInt8})
    places = slot_places(template)
    m = length(places)
    m > 0 || return nothing
    value(r, c) = @inbounds numbers[(r - 1) * m + c]
    bezier = m >= 48 && all(k -> places[k][2] == 3, 1:48) && startswith(String(copy(template)), "patch([[")

    # the same decimals for all x, y and z coordinates
    largest, decimals = Dict{NTuple{2, Int}, Float64}(), Dict{NTuple{2, Int}, Int}()
    key(c) = places[c][2] == 1 ? (0, c) : places[c][1:2]
    # materials contain marks in tiny digits, see `with_marks`
    exact = startswith(String(copy(template)), "material(")
    for c in 1:m
        a, d = get(largest, key(c), 0.0), get(decimals, key(c), 0)
        for r in 1:n
            x = value(r, c)
            a, d = max(a, abs(Float64(x))), max(d, x.decimals)
        end
        largest[key(c)], decimals[key(c)] = a, d
    end
    ds = [needed_decimals(largest[key(c)], decimals[key(c)], exact ? 1 : places[c][2]) for c in 1:m]
    all(c -> largest[key(c)] * exp10(ds[c]) < 2.0^28, 1:m) || return nothing

    constant = [!(bezier && c <= 48) && all(r -> value(r, c) == value(1, c), 2:n) for c in 1:m]
    columns = findall(!, constant)
    q = Matrix{Int}(undef, n, length(columns))
    for (k, c) in enumerate(columns), r in 1:n
        q[r, k] = to_steps(value(r, c), ds[c])
    end
    kinds = zeros(Int, length(columns))
    rest = copy(q)
    start = bezier ? 49 : 1
    bezier && for c in 1:48, r in 1:n
        rest[r, c] = q[r, c] - bezier_guess(q, r, c)
    end
    for k in start:length(columns)
        c = columns[k]
        position, len, first_slot = places[c]
        # the same coordinate of the point before, if there is one
        before = first_slot - len + position - 1
        options = [0]
        if len > 1 && before > 0 && places[before][1:2] == (position, len) && !constant[before]
            push!(options, k - searchsortedfirst(columns, before))
        end
        kinds[k] = argmin(kind -> sum(r -> bits(q[r, k] - column_guess(q, r, k, kind)), 1:n), options)
        for r in 1:n
            rest[r, k] = q[r, k] - column_guess(q, r, k, kinds[k])
        end
    end

    # positive numbers for all integers, with all lowest bytes first
    z = [UInt32(x >= 0 ? 2x : -2x - 1) for x in rest]
    bytes = isempty(z) ? 0 : max(1, 4 - leading_zeros(maximum(z)) ÷ 8)
    for b in 0:(bytes - 1)
        append!(data, ((x >> 8b) % UInt8 for x in z))
    end

    slot = 0
    object = sprint() do io
        for c in template
            c == SLOT || (write(io, c); continue)
            slot += 1
            constant[slot] ? print(io, js(Float64(value(1, slot)))) : print(io, "v[i+", searchsortedfirst(columns, slot) - 1, "]")
        end
    end
    return string(
        "asyTable(", n, ',', bytes, ",[", join(ds[columns], ','), "],[", join(kinds, ','), "],", bezier ? 1 : 0, ",(v,i) => ",
        endswith(object, ';') ? "{$object}" : object, ')'
    )
end

const SHORTEST_TABLE = 4

# All objects with the same code apart from their numbers
struct ObjectKind
    numbers::Vector{Decimal}
    blocks::Vector{SubString{String}}
end

# Writes code that does the same as all `blocks` together to `io`, and the numbers it needs to `data`
function pack_blocks!(io::IO, data::Vector{UInt8}, blocks; mark = false)
    ids, kinds, templates = Dict{Vector{UInt8}, Int}(), ObjectKind[], Vector{UInt8}[]
    # the order of the objects, as numbers of kinds (from 0) and how many of them follow
    order = Int[]
    numbers, template = Decimal[], UInt8[]
    function finish()
        isempty(order) && return
        tables = map(kinds, templates) do kind, template
            n = length(kind.blocks)
            code = n < SHORTEST_TABLE ? nothing : table_code(data, kind.numbers, n, template)
            something(code, "asyCode([$(join(("() => {$b}" for b in kind.blocks), ','))])")
        end
        println(io, "asyDraw([", join(tables, ','), "],", list_code(data, join(order, ',')), ',', mark, ");")
        empty!(ids), empty!(kinds), empty!(templates), empty!(order)
        return
    end
    for block in blocks
        if startswith(block, r"[\w.]+=\[") # lists of points, normals and so on
            finish()
            pack_lists!(io, data, block)
            mark && println(io, "asyMark();")
            continue
        end
        empty!(numbers)
        take_numbers!(numbers, template, block)
        id = get(ids, template, 0)
        if id == 0
            push!(kinds, ObjectKind([], []))
            push!(templates, copy(template))
            id = ids[templates[end]] = length(kinds)
        end
        append!(kinds[id].numbers, numbers)
        push!(kinds[id].blocks, block)
        length(order) > 0 && order[end - 1] == id - 1 ? (order[end] += 1) : push!(order, id - 1, 1)
    end
    finish()
    return
end

# Splits `a,b,c` at the commas that are not in brackets
function list_items(list::AbstractString)
    items, depth, start = SubString{String}[], 0, 1
    for (k, c) in enumerate(codeunits(list))
        if c == UInt8('[')
            depth += 1
        elseif c == UInt8(']')
            depth -= 1
        elseif c == UInt8(',') && depth == 0
            push!(items, SubString(list, start, k - 1))
            start = k + 1
        end
    end
    push!(items, SubString(list, start))
    return items
end

# Code like `Positions=[[1,2,3],[4,5,6]];Indices=[[[0,1,2]]];triangles(0,6);`
function pack_lists!(io::IO, data::Vector{UInt8}, block)
    for statement in eachsplit(block, ';'; keepempty = false)
        m = match(r"^\s*([\w.]+=)\[", statement)
        if isnothing(m)
            all(isspace, statement) || println(io, statement, ';')
            continue
        end
        list = SubString(statement, m.offset + ncodeunits(m.match), prevind(statement, findlast(']', statement)))
        println(io, m[1], list_code(data, String(list)), ';')
    end
    return
end

function list_code(data::Vector{UInt8}, list::String)
    items = list_items(list)
    numbers, template, current = Decimal[], UInt8[], UInt8[]
    for (k, item) in enumerate(items)
        take_numbers!(numbers, template, item)
        k == 1 && (current = copy(template))
        template == current || return "[$list]"
    end
    code = length(items) < SHORTEST_TABLE ? nothing : table_code(data, numbers, length(items), current)
    return isnothing(code) ? "[$list]" : "asyList($code,$(length(items)))"
end

# What `asyUnpack` needs: the length of the code, the code and the numbers
packed(code::String, data::Vector{UInt8}) =
    base64encode(deflate([reinterpret(UInt8, [htol(UInt32(ncodeunits(code)))]); codeunits(code); data]))

# In the page of a 3D view
const UNPACK_SCRIPT = """
<script>
(function() {
  let bytes,at,size;
  // runs the code and returns about how long it would be with all numbers
  window.asyUnpack=packed => {
    const length=new DataView(packed.buffer).getUint32(0,true),code=new TextDecoder().decode(packed.subarray(4,4+length));
    bytes=packed;
    at=4+length;
    size=length;
    const script=document.createElement("script");
    script.textContent=code;
    document.head.append(script);
    script.remove();
    bytes=null;
    return size;
  };
  // the number `c` of each object from the ones before, see `bezier_guess`
  function bezier(q,n,c) {
    const x=c%3,point=(c-x)/3,j=point%4,i=(point-j)/4,to=n*c;
    const column=(i,j) => n*(12*i+3*j+x);
    if(i%3 != 0 && j%3 != 0) {
      const a=i == 1 ? 0 : 3,b=j == 1 ? 0 : 3,A=3-a,B=3-b;
      const p=[column(a,b),column(a,j),column(i,b),column(a,B),column(A,b),column(A,j),column(i,B),column(A,B)];
      for(let r=0;r < n;++r)
        q[to+r]+=Math.floor((-4*q[p[0]+r]+6*(q[p[1]+r]+q[p[2]+r])-2*(q[p[3]+r]+q[p[4]+r])+3*(q[p[5]+r]+q[p[6]+r])-q[p[7]+r]+4)/9);
      return;
    }
    if(c < 3) {
      for(let r=1;r < n;++r) q[to+r]+=q[to+r-1];
      return;
    }
    const line=(a,b) => {for(let r=0;r < n;++r) q[to+r]+=2*q[a+r]-q[b+r];};
    const parallel=(a,b,d) => {for(let r=0;r < n;++r) q[to+r]+=q[a+r]+q[b+r]-q[d+r];};
    if(i%3 != 0 && j == 3) return parallel(column(i,0),column(i-1,3),column(i-1,0));
    if(j >= 2) return line(column(i,j-1),column(i,j-2));
    if(i == 0) return line(column(0,0),column(0,0));
    if(j == 0) return i == 1 ? line(column(0,0),column(0,0)) : line(column(i-1,0),column(i-2,0));
    parallel(column(3,0),column(0,1),column(0,0));
  }
  // a function that creates one of the `n` objects in a table, see `table_code`
  window.asyTable=(n,width,decimals,kinds,patches,create) => {
    const m=kinds.length,count=n*m,q=new Float64Array(count);
    // browsers draw faster when the numbers of points are true integers
    const v=decimals.every(d => d == 0) ? new Int32Array(count) : new Float64Array(count);
    for(let k=0;k < count;++k) {
      let z=0;
      for(let b=width-1;b >= 0;--b) z=256*z+bytes[at+b*count+k];
      q[k]=z%2 == 0 ? z/2 : -(z+1)/2;
    }
    at+=width*count;
    size+=10*count;
    const inner=[15,16,17,18,19,20,27,28,29,30,31,32];
    const order=patches ? [...Array(48).keys()].filter(c => !inner.includes(c)).concat(inner) : [];
    for(const c of order) bezier(q,n,c);
    for(let c=0;c < m;++c) {
      const to=n*c,kind=kinds[c],step=10**decimals[c];
      if(c < order.length) ;
      else if(kind == 0) for(let r=1;r < n;++r) q[to+r]+=q[to+r-1];
      else for(let r=0;r < n;++r) q[to+r]+=q[to-kind*n+r];
      for(let r=0;r < n;++r) v[r*m+c]=q[to+r]/step;
    }
    return r => create(v,r*m);
  };
  window.asyCode=parts => r => parts[r]();
  window.asyList=(item,n) => {
    const list=[];
    for(let r=0;r < n;++r) list.push(item(r));
    return list;
  };
  // `order` lists numbers of tables and how many objects to take from them
  window.asyDraw=(tables,order,mark) => {
    const next=tables.map(() => 0);
    for(let k=0;k < order.length;k+=2) {
      const t=order[k];
      for(let j=0;j < order[k+1];++j) {
        tables[t](next[t]++);
        if(mark) asyMark();
      }
    }
  };
  window.asyInflate=async text => {
    const binary=atob(text),data=new Uint8Array(binary.length);
    for(let k=0;k < data.length;++k) data[k]=binary.charCodeAt(k);
    const stream=new Blob([data]).stream().pipeThrough(new DecompressionStream("deflate"));
    return new Uint8Array(await new Response(stream).arrayBuffer());
  };
})();
</script>
"""

# Compresses all objects of a page with a 3D view
function compress_page(html::String)
    range = scene_script(html)
    data = SubString(html, range)
    start = findfirst(r"^(light|material|patch)\("m, data)
    onload = "onload=\"webGLStart();\""
    (isnothing(start) || count(onload, html) != 1) && return html
    io, numbers = IOBuffer(), UInt8[]
    blocks = filter!(!isempty, strip.(split(SubString(data, first(start)), "\n\n")))
    pack_blocks!(io, numbers, blocks)
    content = packed(String(take!(io)), numbers)
    return string(
        SubString(html, 1, prevind(html, first(range))), SubString(data, 1, prevind(data, first(start))), "\n</script>\n", UNPACK_SCRIPT,
        "<script type=\"application/octet-stream\" id=\"objects\">", content, "</script>\n<script>\n",
        "const asyLoaded=asyInflate(document.getElementById(\"objects\").textContent).then(asyUnpack);\n",
        replace(SubString(html, last(range) + 1), onload => "onload=\"asyLoaded.then(webGLStart);\""; count = 1)
    )
end
