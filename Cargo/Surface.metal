#include <metal_stdlib>
using namespace metal;

// Swift passes five aligned vectors. Clock units are analysis samples, not movie frames.
struct Scene {
    float4 clock;   // time, last sample, ticks per second, intensity
    float4 lens;    // propagation speed, logo scale, attenuation, unused
    float4 deep;
    float4 tint;
    float4 light;
};

inline float sq(float x) { return x*x; }
inline float gauss(float x) { return exp(-x*x); }

// Cubic interpolation keeps the spatial derivative continuous as wavefronts travel.
inline float4 signalAt(device const float4 *samples, constant Scene &s, float travel) {
    float t = s.clock.x - travel * s.clock.z;
    if (t <= -1.0f) return 0;
    int last = int(s.clock.y);
    int i = int(floor(clamp(t, 0.0f, s.clock.y)));
    float u = saturate(t - float(i));
    float4 a = samples[max(0,i-1)], b = samples[i];
    float4 c = samples[min(i+1,last)], d = samples[min(i+2,last)];
    return (b + 0.5f*u*((c-a) + u*((2*a-5*b+4*c-d) + u*(3*(b-c)+d-a))))
        * smoothstep(-1.0f, 3.0f, t);
}

// Uniform cubic B-spline filtering with four hardware bilinear reads.
// A continuous slope avoids sparkling highlights at large export sizes.
inline float distanceAt(texture2d<float,access::sample> field, float2 uv) {
    constexpr sampler linearFilter(coord::normalized, address::clamp_to_edge, filter::linear);
    float n = field.get_width();
    float2 pixel = uv*n - .5f;
    float2 f = fract(pixel), g = 1-f;
    float2 a = g*g*g/6, b = (3*f*f*f-6*f*f+4)/6;
    float2 c = (3*g*g*g-6*g*g+4)/6, d = f*f*f/6;
    float2 lo = (floor(pixel) - .5f + b/(a+b))/n;
    float2 hi = (floor(pixel) + 1.5f + d/(c+d))/n;
    float2 t = c+d;
    float top = mix(field.sample(linearFilter,lo).r, field.sample(linearFilter,float2(hi.x,lo.y)).r, t.x);
    float bottom = mix(field.sample(linearFilter,float2(lo.x,hi.y)).r, field.sample(linearFilter,hi).r, t.x);
    return mix(top,bottom,t.y);
}

kernel void liquid(texture2d<float,access::sample> field [[texture(0)]],
                   texture2d<float,access::write> height [[texture(1)]],
                   device const float4 *samples [[buffer(0)]], constant Scene &s [[buffer(1)]],
                   uint2 pos [[thread_position_in_grid]]) {
    float2 p = (float2(pos)+0.5f) * (2.0f/height.get_width()) - 1;
    float r = length(p);
    float4 now = signalAt(samples,s,0) * s.clock.w;
    float2 q = p / s.lens.y;
    // A thin sheet moves over the glass. Keep the outline readable even on a strong attack.
    q += (.019f*now.x + .011f*now.y)*sin(6*q.yx + 2*q.xy + float2(.5f,2.2f));
    q += (0.006f*now.z + 0.004f*now.w)*cos(11*q.xy - 4*q.yx);
    float d = distanceAt(field, 0.5f+0.5f*q) * s.lens.y;
    float delta = sqrt(sq(d)+sq(.013f));
    float oil = .5f*(delta+d), depth = .5f*(delta-d);
    float glass = smoothstep(-.004f,.044f,-d);
    float speed = s.lens.x;
    // Retarded time from the vibrating edge plus a broader mode through the bath.
    float path = oil * (1 + .095f*sin(5*p.x + 3*p.y) + .07f*cos(6*p.y-2*p.x)) + 0.72f*depth;
    float4 edge = signalAt(samples, s, path/speed);
    float4 body = signalAt(samples, s, (.88f*length(p+float2(.105f,-.08f))+.035f)/speed);
    float4 cross = signalAt(samples, s, (.68f*length(p-float2(.32f,-.24f))+.064f)/speed);
    float4 weights = float4(.019f,.010f,.006f,.0042f);
    float near = exp(-s.lens.z*oil) * (1-.38f*smoothstep(-.03f,.07f,-d));
    // Let the free bath modes take over before reaching the edge of the SDF texture.
    near *= (1-smoothstep(.77f,1.0f,abs(q.x))) * (1-smoothstep(.77f,1.0f,abs(q.y)));
    float wave = near * dot(weights,edge);
    wave += (.62f*dot(weights,body) + .41f*dot(weights.yxzw,cross)) * exp(-.95f*r*r);
    wave *= s.clock.w;
    float meniscus = .013f*exp(1-sqrt(1+sq(oil/.025f)));
    float bevel = .051f*(1-exp(-sq(depth/.038f)));
    float dome = .034f*sq(depth/(depth+.044f));
    height.write(float4(wave+meniscus+bevel+dome,d,glass,wave),pos);
}

inline float3 studio(float2 uv, constant Scene &s) {
    float2 a = float2(.889f*uv.x+.458f*uv.y, -.458f*uv.x+.889f*uv.y);
    float x = a.x, y = a.y;
    float key = gauss((y+.64f+.11f*x*x)/.135f)*exp(-sq(sq((x+.09f)/.91f)));
    float strip = gauss((x+.75f-.21f*y)/.12f)*gauss((y-.09f)/.61f);
    float arc = gauss((x-.66f+.18f*y+.21f*y*y)/.18f)*gauss((y-.25f)/.69f);
    float base = gauss((y-.72f+.18f*x*x)/.075f)*gauss((x-.17f)/.63f);
    float soft = gauss((y+.22f-.41f*x)/.51f)*gauss((x+.34f)/.74f);
    float glint = gauss((y+.47f+.09f*x*x)/.029f)*gauss((x+.24f)/.47f);
    float rail = gauss((x-.49f+.12f*y+.19f*y*y)/.025f)*gauss((y-.3f)/.46f);
    float edge = gauss((y-.52f+.2f*x*x)/.043f)*gauss((x-.4f)/.52f);
    return s.light.rgb*(1.85f*rail+1.3f*edge) + s.deep.rgb * (.027f+.07f*soft) + s.tint.rgb*(.14f*soft + 2.9f*arc + .78f*base)
         + s.light.rgb*(1.42f*strip + 2.6f*key + .5f*base) + float3(2.7f*glint + .64f*key);
}

kernel void illuminate(texture2d<float,access::read> height [[texture(0)]],
                       texture2d<float,access::write> frame [[texture(1)]],
                       constant Scene &s [[buffer(1)]], uint2 pos [[thread_position_in_grid]]) {
    uint n = height.get_width();
    float2 p = (float2(pos)+.5f)*(2.0f/n)-1;
    float4 f = height.read(pos);
    float d = f.y, glass = f.z;
    uint2 hi = min(pos+1,n-1), lo = max(pos,1u)-1;
    float left = height.read(uint2(lo.x,pos.y)).x, right = height.read(uint2(hi.x,pos.y)).x;
    float top = height.read(uint2(pos.x,lo.y)).x, bottom = height.read(uint2(pos.x,hi.y)).x;
    float2 slopes = float2(right-left,bottom-top)*(.25f*n);
    float3 normal = normalize(float3(-slopes,1));
    float focus = (4*f.x-left-right-top-bottom) * (.25f*n*n);
    float caustic = smoothstep(1.0f,16.0f,focus);
    float2 spec = .54f*p + 1.94f*normal.z*normal.xy;
    float3 refracted = refract(float3(0,0,-1),normal,1.0f/1.47f);
    float2 uv = p + 1.28f*refracted.xy/max(.3f,-refracted.z);
    float3 through = studio(uv,s);
    float2 prism = .034f*refracted.xy;
    through.r = studio(uv-prism,s).r;
    through.b = studio(uv+prism,s).b;
    float3 reflected = studio(spec,s);
    float fresnel = .052f + .948f*pow(1-normal.z,5.0f);
    float facing = dot(normal.xy,float2(-.45f,-.89f));
    float line = gauss((d+.004f)/.009f);
    float rim = gauss((d+.02f)/.043f);
    float3 color = through*(.035f+.32f*glass) + reflected*(fresnel+.070f+.11f*glass);
    color += (.004f+.023f*glass+.014f*gauss(d/.22f))*s.tint.rgb;
    color += caustic*(.018f*s.light.rgb+.076f*through);
    color += rim*(.27f*reflected+.18f*through+.054f*s.light.rgb);
    color += line*(.08f+.42f*abs(facing))*s.light.rgb;
    color += glass*(.036f*s.deep.rgb+.036f*s.light.rgb*gauss((p.y+.32f+.4f*p.x)/.32f));
    color *= .77f*(1-.89f*smoothstep(.54f,1.35f,length(p)));
    color += .0018f;
    color = saturate(color*(2.51f*color+.03f)/(color*(2.43f*color+.59f)+.14f));
    color = pow(color,float3(1.0f/2.2f));
    frame.write(float4(color,1),pos);
}
