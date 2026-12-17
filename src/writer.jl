# Conversion of Julia values to Asymptote source code.

asy(x::Integer) = string(x)
function asy(x::Real)
    isfinite(x) || throw(ArgumentError("cannot write non-finite number $x to Asymptote"))
    return string(round(Float64(x); sigdigits = 7))
end
asy(p::VecTypes{2}) = string('(', asy(p[1]), ',', asy(p[2]), ')')
asy(p::Union{VecTypes{3}, NTuple{3, Real}}) = string('(', asy(p[1]), ',', asy(p[2]), ',', asy(p[3]), ')')
function asy(c::Colorant)
    rgb = "rgb($(asy(red(c))),$(asy(green(c))),$(asy(blue(c))))"
    return alpha(c) < 1 ? "$rgb+opacity($(asy(alpha(c))))" : rgb
end
asy(f::GLTriangleFace) = string('{', join((GeometryBasics.value(i) - 1 for i in f), ','), '}')
asy(m::Mat4) = string("new real[][]{", join(("{" * join((asy(m[i, j]) for j in 1:4), ',') * "}" for i in 1:4), ','), '}')

function print_array(io::IO, type::String, xs)
    print(io, "new ", type, "[]{")
    for (i, x) in enumerate(xs)
        i > 1 && print(io, i % 8 == 1 ? ",\n" : ",")
        print(io, asy(x))
    end
    print(io, "}")
    return
end

pen(c::Colorant, width) = "$(asy(c))+linewidth($(asy(width))bp)"
