#include <metal_stdlib>
using namespace metal;

// Swift passes five aligned vectors. Clock units are analysis samples, not movie frames.
struct Scene {
    float4 clock;   // time, last sample, ticks per second, intensity
    float4 lens;    // propagation speed, logo scale, attenuation, sound energy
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

// The light source is the logo below the liquid. At the meniscus each
// wavelength sees a slightly different part of that source.
inline float lensRadius(float2 p) {
    float2 a = abs(p);
    float2 sixth = a*a*a*a*a*a;
    return pow(sixth.x + sixth.y, 1.0f/6.0f);
}

inline float vibration(device const float4 *samples, constant Scene &s, float path) {
    float4 band = signalAt(samples, s, path/s.lens.x);
    return dot(band, float4(.82f,.46f,.26f,.35f)) * s.clock.w * exp(-s.lens.z*path);
}

kernel void prism(texture2d<float,access::sample> field [[texture(0)]],
                  texture2d<float,access::write> frame [[texture(1)]],
                  device const float4 *samples [[buffer(0)]], constant Scene &s [[buffer(1)]],
                  uint2 pos [[thread_position_in_grid]]) {
    float pixel = 2.0f/(frame.get_width()*.635f*s.lens.y);
    float2 p = (float2(pos)+.5f-.5f*frame.get_width())*pixel;
    float r = lensRadius(p);
    if (r > 1.55f) {
        frame.write(float4(0,0,0,1),pos);
        return;
    }
    float2 axis = float2(p.x+p.y, p.x-p.y)*.7071f;
    float energy = saturate(s.lens.w);
    // Two off-centre wavefronts disturb the light path through the plate.
    float beat = vibration(samples,s,0);
    float wave = vibration(samples,s,.43f*length(p+float2(.28f,-.12f)));
    float cross = vibration(samples,s,.34f*length(p-float2(.39f,-.22f)));
    float rim = vibration(samples,s,.32f*abs(r-.61f) + .105f*sq(axis.x-.24f));
    float2 q = p + .032f*float2(wave,cross) + .021f*beat*sin(4*p.yx+2*p);
    float b = r + .038f*rim + .016f*beat*(p.y-p.x);
    float across = axis.x + .074f*wave - .053f*cross;
    float bend = smoothstep(.47f,.948f,b);
    float width = .14f+.035f*energy+.26f*sq(bend);
    float corner = gauss((across-.106f*axis.y+.157f*bend*bend*axis.y)/width);
    float fold = smoothstep(.428f-.084f*energy,.94f,b)*(1-smoothstep(.91f,1.035f,b));
    float pull = (.035f+.454f*energy+.024f*rim+.017f*beat)*corner*fold;
    float2 ray = .965f*q-p*pull + (.121f*axis.y*pull);
    float split = .001f-.073f*pull+.004f*abs(wave-cross);
    float2 shift = .5f*p*split;
    float2 uv = .5f+.5f*ray;
    float3 d = float3(distanceAt(field,uv-shift),distanceAt(field,uv),distanceAt(field,uv+shift));
    float blur = max(.0052f,pixel*.83f) + .065f*max(pull,0.f);
    float3 source = 1-smoothstep(-blur,blur,d);
    float3 tint = s.tint.rgb;
    float3 ice = mix(float3(.93f,.94f,1),s.light.rgb,.29f);
    float3 milk = float3(.87f,.885f,.899f)-.035f*sq(p.y)+.027f*wave+.021f*energy;
    float3 color = ice*.038f*gauss(r/.87f) + (.021f*tint+.022f*ice)*gauss(d.g/.32f);
    float3 halo = (.045f*ice+.047f*tint)*gauss(d.g/(.028f+.067f*pull));
    color += (source*milk+halo)*(1-smoothstep(.794f,.946f,b));

    // A strip of white light separates into spectral bands at grazing angles.
    float t = across+.117f*axis.y+.077f*rim;
    float hot = gauss(t/(.323f+.12f*energy))*smoothstep(.48f,.94f,abs(axis.y));
    float z = b-.904f-.033f*t*axis.y-.011f*cross;
    float w = .008f+.033f*hot+.012f*energy;
    float amp = hot*(.28f+1.47f*energy+.19f*rim);
    float3 u = (z+float3(-.021f,.006f,.026f))/w;
    float3 flare = amp*exp(-u*u)*float3(1.16f,1.01f,1.14f);
    color += flare+hot*tint*(.31f*gauss((z+.056f)/.033f)+.17f*gauss(z/.114f));

    // The curved lip catches the rectangular studio lights in interrupted arcs.
    float a = atan2(p.y,p.x);
    float key = pow(abs(cos(2*a-.58f+.47f*rim)),8.0f);
    float side = pow(abs(sin(3*a+.44f-.51f*cross)),10.0f);
    float glint = .077f+.94f*key+.34f*side;
    float line = max(.0033f,pixel*.64f);
    float edge = gauss((b-.993f)/line) + .42f*gauss((b-1.014f)/(.74f*line))
               + .54f*gauss((b-.942f-.017f*key)/line);
    color += ice*glint*(edge+.23f*gauss((b-.995f)/.027f)+.085f*gauss((b-.95f)/.075f));
    color += ice*side*(.28f*gauss((b-1.053f)/.012f)+.08f*gauss((b-1.05f)/.08f));
    float arc = gauss((axis.y+.11f+.21f*rim)/.5f)*(.43f+.41f*p.x);
    color += arc*(1.36f*tint*gauss((b-.887f)/.028f)+1.37f*ice*gauss((b-.921f)/.01f));
    color += ice*(.11f+.27f*side)*gauss((b-.85f+.028f*key)/line);
    color += (ice+.42f*tint)*(.088f*corner+.023f)*gauss((b-.925f)/.22f);

    // Ripples spread from the lip. Each one reflects the light as its slope changes.
    float bath = vibration(samples,s,.84f*abs(r-.9f)+.05f*sq(axis.x-.3f));
    float echo = r+.053f*bath+.009f*rim-.042f*sq(p.y);
    float rail = gauss((echo-1.138f)/.01f)+.4f*gauss((echo-1.166f)/.006f);
    color += ice*gauss((p.y+.067f)/.57f)*(.47f*rail+.05f*gauss((echo-1.13f)/.058f));
    color += (ice*.74f+tint*.52f)*sq(bath)*gauss((r-1.12f)/.24f)*(.09f+.58f*side+.28f*key);
    // Fixed sensor grain prevents banding without adding motion during silence.
    float noise = fract(52.982f*fract(dot(float2(pos),float2(.06711056f,.00583715f))))-.5f;
    color += noise*.022f*smoothstep(0.f,.09f,color.g);
    frame.write(float4(saturate(color)*(1-smoothstep(1.26f,1.55f,r)),1),pos);
}
