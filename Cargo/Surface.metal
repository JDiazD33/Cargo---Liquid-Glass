#include <metal_stdlib>
using namespace metal;

// Clock units are analysis samples, not movie frames. See Renderer.render.
struct Scene {
    float4 clock;   // time, last sample, ticks per second, intensity
    float4 lens;    // propagation speed, logo scale, attenuation, sound energy
    float4 style;   // finish variant, wave pattern, density, brightness
    float4 optics;  // cos and sin of logo angle, dispersion, integrated energy
    float4 bands;
    float4 deep;
    float4 tint;
    float4 light;
    float4 intro;   // entrance, transition progress, sequence, coloured icon boundary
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
        * smoothstep(-1.0f, 3.0f, t) * s.bands;
}

inline float2 logoSpace(float2 p, constant Scene &s) {
    return float2(dot(s.optics.xy,p), dot(s.optics.xy,float2(p.y,-p.x)));
}

// Travel distance and directional gain for the wavefronts. Only the delayed
// signal animates the field, so seeking and silence are independent of fps.
inline float2 waveField(float2 p, float contour, constant Scene &s) {
    float r = length(p);
    float a = atan2(p.y,p.x);
    float spread = smoothstep(.02f,.32f,r);
    switch (int(s.style.y)) {
        case 1: return float2(.87f*r,1);
        case 2: return float2(.70f*r+.11f*(1+spread*sin(3*a-9*r)),1);
        case 3: return float2(.45f*(1+p.y+.13f*sin(5*p.x)),1);
        case 4: return float2(.55f*abs(p.x+p.y),cos(8*(p.y-p.x)));
        case 5: return float2(r*(.72f+.19f*cos(6*a)*spread),.78f+.22f*cos(6*a)*spread);
        case 6: return float2(.79f*abs(r-.61f),cos(14*r));
        default: return float2(contour,1);
    }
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
    float2 q = logoSpace(p,s) / s.lens.y;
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
    float2 travel = waveField(p,path,s);
    // Density changes the spacing of the driven waves. The free bath
    // continues at the selected propagation speed.
    float4 edge = signalAt(samples, s, travel.x*s.style.z/speed)*travel.y;
    float4 body = signalAt(samples, s, (.88f*length(p+float2(.105f,-.08f))+.035f)/speed);
    float4 cross = signalAt(samples, s, (.68f*length(p-float2(.32f,-.24f))+.064f)/speed);
    float4 weights = float4(.019f,.010f,.006f,.0042f);
    float near = exp(-s.lens.z*oil) * (1-.38f*smoothstep(-.03f,.07f,-d));
    // Let the free bath modes take over before reaching the edge of the SDF texture.
    near *= (1-smoothstep(.77f,1.0f,abs(q.x))) * (1-smoothstep(.77f,1.0f,abs(q.y)));
    float wave = near * dot(weights,edge);
    if (s.style.y == 0) {
        wave += (.62f*dot(weights,body) + .41f*dot(weights.yxzw,cross)) * exp(-.95f*r*r);
    } else {
        wave = (near+.62f*exp(-.85f*r*r))*dot(weights,edge) + .16f*dot(weights,body);
    }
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
    float2 prism = .034f*s.optics.z*refracted.xy;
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
    switch (int(s.style.x)) {
        case 1: { // Frosted body with a finely etched surface.
            float grain = fract(52.982f*fract(dot(float2(pos),float2(.06711f,.005837f))));
            float3 frost = mix(s.tint.rgb,s.light.rgb,.58f+.25f*normal.y);
            color = color*.22f + glass*(frost*(.52f+.26f*grain)+.19f) + rim*.32f*s.light.rgb;
            break;
        }
        case 2: { // Softbox reflections over a polished metal core.
            float y = normal.y+.37f*p.y+.13f*normal.x;
            float sheen = .05f+1.24f*gauss((y+.12f)/.14f)+.68f*gauss((y-.39f)/.20f);
            float3 metalBody = sheen*mix(s.tint.rgb,float3(1),.69f)+.37f*reflected;
            color = mix(.48f*color,metalBody,glass)+.55f*rim*reflected;
            break;
        }
        case 3: { // Hot filament, coloured falloff and a second reflected contour.
            float aura = gauss(d/.125f);
            float trace = gauss((d-.055f-.9f*f.w)/.007f);
            color = .16f*color + s.tint.rgb*(.28f*aura+1.4f*rim+.49f*trace);
            color += line*(1.8f+.96f*s.lens.w)*s.light.rgb + .18f*reflected*aura;
            break;
        }
    }
    color *= .77f*(1-.89f*smoothstep(.54f,1.35f,length(p)));
    color += .0018f;
    color = saturate(color*(2.51f*color+.03f)/(color*(2.43f*color+.59f)+.14f));
    color = saturate(pow(color,float3(1.0f/2.2f))*s.style.w);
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
    int variant = int(s.style.x);
    float a = atan2(p.y,p.x);
    float r = lensRadius(p);
    if (variant == 1) r = length(p);
    if (variant == 2) r = max(max(abs(p.x),abs(p.y)),.7071f*(abs(p.x)+abs(p.y)));
    if (variant == 3) r = length(p)*(.93f+.061f*cos(5*a+.23f));
    if (r > 1.55f) {
        frame.write(float4(0,0,0,1),pos);
        return;
    }
    float2 axis = float2(p.x+p.y, p.x-p.y)*.7071f;
    float energy = saturate(s.lens.w);
    // Two off-centre wavefronts disturb the light path through the plate.
    float beat = vibration(samples,s,0);
    float wave = vibration(samples,s,.43f*length(p+float2(.28f,-.12f))*s.style.z);
    float cross = vibration(samples,s,.34f*length(p-float2(.39f,-.22f))*s.style.z);
    float rim = vibration(samples,s,.32f*abs(r-.61f) + .105f*sq(axis.x-.24f));
    if (s.style.y != 0) {
        float2 travel = waveField(p,0,s);
        travel.x *= s.style.z;
        float front = travel.y*vibration(samples,s,travel.x);
        wave = mix(wave,front, .84f);
        cross = mix(cross,travel.y*vibration(samples,s,travel.x+.06f),.82f);
        rim = mix(rim,front,.83f);
    }
    float2 q = p + .032f*float2(wave,cross) + .021f*beat*sin(4*p.yx+2*p);
    float b = r + .038f*rim + .016f*beat*(p.y-p.x);
    float across = axis.x + .074f*wave - .053f*cross;
    float bend = smoothstep(.47f,.948f,b);
    float width = .14f+.035f*energy+.26f*sq(bend);
    float corner = gauss((across-.106f*axis.y+.157f*bend*bend*axis.y)/width);
    float fold = smoothstep(.428f-.084f*energy,.94f,b)*(1-smoothstep(.91f,1.035f,b));
    float pull = (.035f+.454f*energy+.024f*rim+.017f*beat)*corner*fold;
    if (variant == 1) pull *= .4f;
    if (variant == 2) pull *= .75f+.25f*cos(8*a);
    if (variant == 3) pull *= .25f;
    float2 ray = .965f*q-p*pull + (.121f*axis.y*pull);
    float split = (.001f-.073f*pull+.004f*abs(wave-cross))*s.optics.z;
    float2 shift = .5f*logoSpace(p,s)*split;
    float2 uv = .5f+.5f*logoSpace(ray,s);
    float3 d = float3(distanceAt(field,uv-shift),distanceAt(field,uv),distanceAt(field,uv+shift));
    float blur = max(.0052f,pixel*.83f) + .065f*max(pull,0.f);
    float3 source = 1-smoothstep(-blur,blur,d);
    float3 tint = s.tint.rgb;
    float3 ice = mix(float3(.93f,.94f,1),s.light.rgb,.29f);
    float3 milk = float3(.87f,.885f,.899f)-.035f*sq(p.y)+.027f*wave+.021f*energy;
    if (variant == 1) milk = mix(milk,s.light.rgb,.26f+.24f*p.y);
    if (variant == 2) milk = mix(s.light.rgb,ice,.6f+.35f*cos(8*a)*smoothstep(0.f,.5f,r));
    if (variant == 3) milk = mix(tint,ice,.57f+.4f*sin(4*p.y+2*p.x+wave));
    float3 color = ice*.038f*gauss(r/.87f) + (.021f*tint+.022f*ice)*gauss(d.g/.32f);
    float3 halo = (.045f*ice+.047f*tint)*gauss(d.g/(.028f+.067f*pull));
    color += (source*milk+halo)*(1-smoothstep(.794f,.946f,b));

    // A strip of white light separates into spectral bands at grazing angles.
    float t = across+.117f*axis.y+.077f*rim;
    float hot = gauss(t/(.323f+.12f*energy))*smoothstep(.48f,.94f,abs(axis.y));
    float z = b-.904f-.033f*t*axis.y-.011f*cross;
    float w = .008f+.033f*hot+.012f*energy;
    float amp = hot*(.28f+1.47f*energy+.19f*rim);
    float3 u = (z+float3(-.021f,.006f,.026f)*s.optics.z)/w;
    float3 flare = amp*exp(-u*u)*float3(1.16f,1.01f,1.14f);
    color += flare+hot*tint*(.31f*gauss((z+.056f)/.033f)+.17f*gauss(z/.114f));

    // The curved lip catches the rectangular studio lights in interrupted arcs.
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
    if (variant == 1) {
        float orbit = length(p*float2(.92f,1.08f))+.031f*cross;
        color += s.light.rgb*(.28f+.55f*side)*gauss((orbit-1.056f)/line);
        color += tint*(.41f+.22f*wave)*gauss((b-.937f)/.078f);
    } else if (variant == 2) {
        float plane = .5f+.5f*cos(8*a);
        float facet = gauss((b-.925f)/.099f)*(.15f+.76f*plane*plane);
        color += mix(tint, s.light.rgb, plane)*facet;
        color += ice*gauss((b-.889f-.033f*plane)/line)*.43f;
    } else if (variant == 3) {
        float3 ribbon = mix(tint,s.light.rgb,.5f+.5f*cos(3*a+1.8f*rim));
        color += ribbon*(.56f*gauss((b-.9f)/.11f)+.44f*gauss((b-.83f-.09f*sin(6*a+wave))/.03f));
    }

    // Ripples spread from the lip. Each one reflects the light as its slope changes.
    float bath = vibration(samples,s,.84f*abs(r-.9f)+.05f*sq(axis.x-.3f));
    float echo = r+.053f*bath+.009f*rim-.042f*sq(p.y);
    float rail = gauss((echo-1.138f)/.01f)+.4f*gauss((echo-1.166f)/.006f);
    color += ice*gauss((p.y+.067f)/.57f)*(.47f*rail+.05f*gauss((echo-1.13f)/.058f));
    color += (ice*.74f+tint*.52f)*sq(bath)*gauss((r-1.12f)/.24f)*(.09f+.58f*side+.28f*key);
    // Fixed sensor grain prevents banding without adding motion during silence.
    float noise = fract(52.982f*fract(dot(float2(pos),float2(.06711056f,.00583715f))))-.5f;
    color += noise*.022f*smoothstep(0.f,.09f,color.g);
    frame.write(float4(saturate(color*s.style.w)*(1-smoothstep(1.26f,1.55f,r)),1),pos);
}

// Keep the entire horizontal timeline for YouTube, extending its flat background.
// The music ident and its final lettering fit in the central square of the film.
kernel void footage(texture2d<float,access::sample> video [[texture(0)]],
                    texture2d<float,access::write> frame [[texture(1)]],
                    constant Scene &s [[buffer(1)]], uint2 pos [[thread_position_in_grid]]) {
    constexpr sampler filterVideo(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 p = (float2(pos)+.5f)/frame.get_width()-.5f;
    float aspect = float(video.get_width())/video.get_height();
    if (s.style.x == 1) p.y *= aspect;
    else p.x /= aspect;
    frame.write(float4(video.sample(filterVideo,.5f+p).rgb,1),pos);
}

// Audio-driven flow shared by the ocean and the solar surface.
inline float hash21(float2 p) {
    float3 q = fract(p.xyx * float3(.1031f,.1030f,.0973f));
    q += dot(q, q.yzx + 33.33f);
    return fract((q.x+q.y)*q.z);
}
inline float noise2(float2 p) {
    float2 i = floor(p), u = fract(p);
    u = u*u*(3-2*u);
    return mix(mix(hash21(i),hash21(i+float2(1,0)),u.x),
               mix(hash21(i+float2(0,1)),hash21(i+1),u.x),u.y);
}
inline float turbulence(float2 p) {
    const float2x2 rot = float2x2(float2(1.66f,1.21f),float2(-1.21f,1.66f));
    float f = .53f*noise2(p);
    p = rot*p+7.73f; f += .265f*noise2(p);
    p = rot*p+9.13f; f += .134f*noise2(p);
    return f+.071f*noise2(rot*p);
}
inline float2 drive(float2 p, float d, device const float4 *samples, constant Scene &s) {
    float2 path = waveField(p,abs(d)+.035f*length(p),s);
    float lag = path.x*s.style.z;
    return path.y*float2(vibration(samples,s,lag),vibration(samples,s,lag+.063f));
}
inline float surfaceDistance(texture2d<float,access::sample> field, float2 p, constant Scene &s) {
    float2 q = logoSpace(p,s)/s.lens.y;
    float2 edge = clamp(q,-1.0f,1.0f);
    return (distanceAt(field,.5f+.5f*edge)+length(q-edge))*s.lens.y;
}
// Distance to the boundary of a gently moving Voronoi cell.
inline float cells(float2 p, float time) {
    float2 f = fract(p), id = floor(p);
    float first = 10, second = 10;
    for (int j=-1;j<=1;j++) for (int i=-1;i<=1;i++) {
        float2 off = float2(i,j);
        float seed = hash21(id+off)*31.42f;
        float2 delta = off+.5f+.39f*sin(float2(seed,2.7f*seed)+time)-f;
        float d = dot(delta,delta);
        second = min(second,max(d,first));
        first = min(d,first);
    }
    return sqrt(second)-sqrt(first);
}

inline float bubbles(float2 p, float scale, float time, float amount) {
    p = p*scale+float2(.15f*sin(p.y*4+time),time);
    float2 id = floor(p);
    float seed = hash21(id);
    float2 q = fract(p)-.23f-.54f*float2(hash21(id+3.1f),hash21(id+7.2f));
    float radius = .027f+.17f*sq(seed);
    float k = length(q)/radius;
    float shine = gauss(length(q/radius+float2(.32f,.58f))/.25f);
    float edge = gauss((k-.9f)/.13f);
    return smoothstep(1-amount,1.0f,seed)*
        (edge*(.36f+.24f*q.y/radius)+1.16f*shine+.17f*gauss(k));
}

kernel void water(texture2d<float,access::sample> field [[texture(0)]],
                  texture2d<float,access::write> frame [[texture(1)]],
                  device const float4 *samples [[buffer(0)]], constant Scene &s [[buffer(1)]],
                  uint2 pos [[thread_position_in_grid]]) {
    float2 p = (float2(pos)+.5f)*(2.0f/frame.get_width())-1;
    int mode = int(s.style.x);
    float flow = s.optics.w, power = saturate(s.lens.w), r = length(p);
    float2 wave = drive(p,surfaceDistance(field,p,s),samples,s);
    float2 uv = p;
    float spiral = 0;
    if (mode == 3) {
        spiral = 4.5f*r-.65f*flow+.14f*wave.x;
        float2 axis = float2(cos(spiral),sin(spiral));
        uv = float2(dot(axis,p), dot(axis,float2(p.y,-p.x)));
    }
    float2 current = .049f*sin(uv.yx*float2(8,6)+flow*float2(.69f,-.52f)+sin(4*uv))
                   + .032f*cos(uv*11+uv.yx*3+.74f*flow);
    float2 bath = uv + current + .044f*wave;
    float2 q = p + .32f*current + .023f*wave + .008f*wave.x*sin(12*p.yx);
    if (mode == 3) q += .023f*sin(spiral*2)*float2(-p.y,p.x);
    float d = surfaceDistance(field,q,s);
    float pixel = max(.0018f,2.0f/frame.get_width());
    float inside = 1-smoothstep(-pixel,pixel,d);
    float depth = .5f+.5f*p.y;
    float ray = (p.x+.28f)/(1.1f+1.85f*depth)+.021f*current.y;
    float shafts = sq(noise2(float2(ray*11,.23f*flow)))+
                   .36f*sq(noise2(float2(ray*27,.35f*flow+5.2f)));
    shafts *= exp(-depth*2.9f)*gauss(ray*1.45f);
    float cells1 = cells(bath*float2(3.48f,4.1f)+.19f*flow,flow*.67f);
    float cells2 = cells(bath*float2(5.7f,6.8f)-.22f*flow,flow*.79f);
    float net = gauss(cells1/.051f)+.47f*gauss(cells2/.049f);
    float soft = gauss(cells1/.17f)+.5f*gauss(cells2/.19f);
    float caustics = (net+.46f*soft)*(.2f+.8f*noise2(4*bath));
    float3 sea = mix(float3(.002f,.032f,.13f),s.deep.rgb,.36f);
    float3 shallow = mix(float3(.01f,.61f,.81f),s.tint.rgb,.57f);
    float3 foam = mix(float3(.87f,1,1),s.light.rgb,.36f);
    float haze = exp(-2.35f*depth)*(.38f+.62f*gauss((p.x+.26f)/.78f));
    float3 col = sea*(.32f+.77f*haze)+shallow*(.38f*haze+.063f*gauss(r));
    col += foam*shafts*(mode == 1 ? .6f : .29f);
    col += shallow*caustics*(mode == 0 ? .27f : .045f)*(.25f+haze);
    if (mode == 1) {
        col *= .24f;
        col += shallow*(.18f*shafts+.048f*gauss((p.y+.83f)/.27f));
    }
    if (mode == 3) {
        float curls = sin(7*atan2(bath.y,bath.x)+1.3f*sin(8*r)-.34f*flow);
        col += shallow*(.38f*gauss((curls-.97f)/.096f)+.08f*(1+curls))*gauss((r-.62f)/.42f);
    }
    float rim = gauss((d+.024f)/.03f), trace = gauss(d/(.004f+pixel));
    float glow = gauss(d/.112f);
    float ripple = gauss((d-.099f-.037f*wave.x+.02f*current.y)/.008f);
    float2 offset = float2(.006f,.011f);
    float facing = saturate(.5f+36*(surfaceDistance(field,q-offset,s)-d));
    float3 body = mix(shallow*.58f,foam,.22f+.38f*(1-depth)+.13f*wave.y);
    body *= .59f+.27f*facing+.29f*gauss((p.y+.35f+.54f*p.x)/.2f);
    body += foam*(.51f*caustics+shafts+.22f*soft);
    if (mode == 1) body = .31f*body+shallow*(.24f+.32f*net);
    if (mode == 2) body = mix(col,body,.37f)+foam*(.48f*rim+.12f*glow);
    col *= 1-.64f*gauss((d-.044f)/.043f);
    col = mix(col,body,inside);
    col += foam*(.74f*trace+.67f*rim*facing+.086f*glow+.17f*ripple*power);
    col += shallow*(.15f+.22f*power)*glow;
    col += s.optics.z*float3(.08f*gauss((d+.01f)/.007f),.042f*trace,.42f*gauss((d-.012f)/.009f));
    float dots = bubbles(p,8.5f,flow*1.66f,mode == 2 ? .8f : .22f)
               + .43f*bubbles(p,17,flow*2.4f,mode == 2 ? .75f : .29f);
    if (mode == 2) dots += bubbles(p,3.5f,.73f*flow,.86f);
    col += dots*foam*(mode == 2 ? .86f : .42f)*(1-.42f*inside);
    col *= (1-.72f*smoothstep(.55f,1.48f,r));
    col = 1-exp(-max(col,0.f)*1.63f);
    frame.write(float4(saturate(pow(col,float3(.64f))*s.style.w),1),pos);
}

inline float sparks(float2 p, float flow, float size) {
    float2 q = size*p + float2(.28f*sin(5*p.y+flow),flow*4);
    float2 id = floor(q);
    float seed = hash21(id);
    float2 v = fract(q)-.13f-.74f*float2(hash21(id+2.1f),hash21(id-2.4f));
    return smoothstep(.67f,1.f,seed) * gauss(length(v*float2(1,.48f))/.037f)
        * (.6f+.4f*sin(3*flow+45*seed));
}

kernel void solar(texture2d<float,access::sample> field [[texture(0)]],
                  texture2d<float,access::write> frame [[texture(1)]],
                  device const float4 *samples [[buffer(0)]], constant Scene &s [[buffer(1)]],
                  uint2 pos [[thread_position_in_grid]]) {
    float2 p = (float2(pos)+.5f)*(2.0f/frame.get_width())-1;
    float flow = s.optics.w, power = saturate(s.lens.w), r = length(p);
    int mode = int(s.style.x);
    float2 wave = drive(p,surfaceDistance(field,p,s),samples,s);
    float2 q = p+.012f*wave + .004f*sin(19*p.yx+flow)*power;
    float d = surfaceDistance(field,q,s);
    float pixel = max(.0015f,2.0f/frame.get_width());
    float inside = 1-smoothstep(-pixel,pixel,d);
    float2 radial = p/max(.001f,r);
    float2 uv = 4.2f*p+float2(0,1.37f*flow);
    if (mode == 0 || mode == 3) {
        // Scroll along the radius. Keep angular detail independent of track length.
        float2 direction = p / max(.18f,r);
        uv = direction*(2.6f+.68f*sin(5*r-1.17f*flow)) + float2(3.4f*r-.67f*flow, .27f*flow);
    }
    float drift = turbulence(uv+wave*.14f);
    float2 curl = float2(drift,turbulence(uv+7.31f))-.5f;
    float2 plume = uv+2.7f*curl;
    float detail = turbulence(plume*float2(2.8f,1.53f));
    float grains = noise2(plume*31.0f);
    float plasma = saturate(.56f*drift+.69f*detail+.11f*grains-.17f);
    float edge = gauss(d/(.005f+pixel)), rim = gauss(d/.027f);
    float3 red = mix(float3(.76f,.026f,.001f),s.deep.rgb,.29f);
    float3 gold = mix(float3(1,.24f,.009f),s.tint.rgb,.37f);
    float3 hot = mix(float3(1,.92f,.67f),s.light.rgb,.2f);
    float3 col = (.006f+.023f*gauss(r)) * red;
    float halo = exp(-abs(d)*6.4f);
    col += red*halo*(.21f+.3f*power);
    float3 body = gold*(.29f+.77f*detail)+hot*(.27f*grains+.21f*drift);
    float burn = 0;
    if (mode == 0) {
        // Eclipse. Small prominences follow the edge of the actual mark.
        float filaments = turbulence(radial*14+float2(1.41f*r-.54f*flow,0));
        burn = gauss(d/(.045f+.28f*sq(plasma)))*(.71f+1.24f*power);
        col += gold*halo*sq(filaments)*1.64f;
        body = red*(.008f+.057f*sq(plasma)) + gold*(.12f*rim);
    } else if (mode == 1) {
        // Lift the outline along a rising, turbulent column of hot gas.
        float height = (.095f+.36f*power)*(.45f+.8f*drift);
        float2 lift = float2(curl.x*.22f,height);
        float base = surfaceDistance(field,q+.44f*lift,s);
        float tip = surfaceDistance(field,q+lift,s);
        float flame = min(d,min(base+.089f,tip+.234f))-.37f*(plasma-.41f);
        burn = (1-smoothstep(-.03f,.139f,flame))*(.21f+plasma*1.56f);
        col += red*gauss(flame/.25f)*(.39f+.55f*power);
        body = body*.77f+hot*(.22f+sq(plasma)*.84f)+gold*rim;
    } else if (mode == 2) {
        // Cooling plates with a molten network in the gaps.
        float c = cells(p*4.6f+.69f*curl,flow*.31f);
        float lava = gauss(c/(.035f+.084f*power));
        body = red*(.04f+.35f*sq(detail)) + gold*(.67f*gauss(c/.22f)+lava)
             + hot*(lava*sq(plasma)*3.6f+.12f*rim);
        burn = halo*(.18f+.49f*plasma)*lava;
        col += red*halo*(.22f*gauss(c/.18f)+.081f*grains);
    } else {
        // Radial solar wind and a shock front displaced by the bass.
        float2 arc = radial*(17+5*r)+1.8f*curl;
        float beam = turbulence(arc + float2(4*r-1.76f*flow,.41f*flow));
        float flash = gauss((r-.66f-.1f*power-.029f*wave.y-.07f*curl.y)/.017f);
        burn = halo*(.55f+1.65f*plasma);
        col += (gold*sq(beam*beam)*3.61f+red*.24f*plasma)*gauss((r-.57f)/.37f)*(.56f+power);
        col += gold*flash*(.37f+.62f*power);
        body += hot*(.44f+.65f*plasma);
    }
    col += (red+gold*sq(plasma)*2.86f)*burn;
    col = mix(col,body,inside);
    col += hot*(1.48f*edge+.31f*rim)+gold*rim*(.66f+power);
    col += gold*s.optics.z*gauss((d-.028f-.013f*wave.x)/.022f)*.43f;
    float dust = sparks(p,flow,13)+.55f*sparks(p,flow*.68f,24);
    col += dust*hot*gauss(r/.91f)*(1-inside)*(mode == 1 ? 2.2f : .94f);
    col *= 1-.94f*smoothstep(.66f,1.32f,r);
    col = 1-exp(-max(col,0.f)*1.36f);
    frame.write(float4(saturate(pow(col,float3(.72f))*s.style.w),1),pos);
}

// The material is rendered at full resolution before the lens moves. Keep the
// title in its own coordinate system so it stays sharp when the lens settles.
inline float3 lettering(texture2d<float, access::sample> card, float2 p, float fringe,
                        constant Scene &s) {
    constexpr sampler filter(coord::normalized, address::clamp_to_zero, filter::linear);
    float2 uv = .5f + p * float2(1, float(card.get_width()) / card.get_height());
    float2 split = float2(fringe, 0);
    float3 ink = float3(card.sample(filter, uv - split).r, card.sample(filter, uv).r,
                        card.sample(filter, uv + split).r);
    float3 dye = p.x < s.intro.w ? mix(s.tint.rgb, s.light.rgb, .16f) : float3(.975f,.98f,1);
    return ink * dye;
}

kernel void presentation(texture2d<float,access::sample> material [[texture(0)]],
                         texture2d<float,access::write> frame [[texture(1)]],
                         texture2d<float,access::sample> card [[texture(2)]],
                         constant Scene &s [[buffer(1)]], uint2 pos [[thread_position_in_grid]]) {
    constexpr sampler filter(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 p = (float2(pos)+.5f)/frame.get_width() - .5f;
    float enter = s.intro.x, t = s.intro.y;
    if (t >= 1) {
        frame.write(float4(lettering(card,p,0,s),1),pos);
        return;
    }
    if (enter >= 1 && t <= 0) {
        frame.write(material.read(pos),pos);
        return;
    }
    float r = length(p);
    float energy = saturate(s.lens.w);
    float3 light = mix(s.light.rgb, float3(1), .38f);
    float3 tint = s.tint.rgb;
    float opening = 1-pow(1-enter,3.f);
    float contraction = smoothstep(0.f,.45f,t);
    float expansion = smoothstep(.28f,1.f,t);
    float crest = sin(M_PI_F*t);
    float gain = .66f+.34f*energy;
    float2 sceneUV = p, textUV = p;
    float mask = smoothstep(0.f,.26f,enter)*(1-smoothstep(.29f,.45f,t));
    float reveal = smoothstep(.32f,.56f,t);
    float fringe = .0022f*sq(crest)*s.optics.z;
    float3 glow = 0;
    switch (int(s.intro.z)) {
        case 1: { // A scanning beam draws the symbol, then opens into the name.
            float x = p.x+.53f-1.06f*enter;
            float wipe = .54f*smoothstep(.22f,.95f,t);
            float scan = abs(p.x)-wipe;
            float band = gauss(p.y/.16f);
            sceneUV.y /= max(.04f,1-.96f*contraction);
            mask *= (1-smoothstep(.0f,.09f,x))*(1-smoothstep(.41f,.52f,abs(sceneUV.y)));
            textUV.y *= 1+.28f*gauss(scan/.045f)*crest;
            reveal = (1-smoothstep(-.075f,.015f,scan))*smoothstep(.23f,.42f,t);
            glow += (tint*.32f*gauss(x/.052f)+light*.7f*gauss(x/.003f))*band*sin(enter*M_PI_F);
            float bar = (1-smoothstep(.31f,.4f,abs(p.x)))*smoothstep(-.04f,0.f,scan);
            glow += (light*gauss(p.y/.002f)+tint*.46f*gauss(p.y/.024f))*bar*gauss((t-.38f)/.16f);
            glow += (light*.86f*gauss(scan/.003f)+tint*.64f*gauss(scan/.044f))*band*sq(crest);
            break;
        }
        case 2: { // The hot edge ignites from the centre and scatters along short rays.
            float angle = atan2(p.y,p.x);
            float spoke = pow(.5f+.5f*cos(17*angle+2*sin(9*angle)),8.f);
            float flash = gauss((t-.37f)/.15f);
            float reach = .78f*opening;
            sceneUV /= .69f+.31f*opening+.37f*contraction;
            mask *= 1-smoothstep(reach-.05f,reach+.07f,r);
            glow += (tint+.23f*light)*gauss((r-reach)/.05f)*sin(enter*M_PI_F);
            glow += flash*(light*gauss(r/.12f)+tint*(.72f+.34f*spoke)*gauss(r/.36f));
            glow += (light*gauss(p.y/.004f)+tint*gauss(p.y/.049f))*flash*gauss(p.x/.32f);
            textUV /= 1+.37f*sq(1-expansion);
            reveal *= 1-smoothstep(-.12f,.06f,r-.71f*sqrt(expansion));
            break;
        }
        default: { // An inward ripple focuses the glass. A second wave refracts the title.
            float focus = .26f+.74f*opening+.052f*sin(M_PI_F*enter);
            float radius = .5f*(1-contraction);
            float front = r-.63f*expansion;
            float pulse = gauss((r-radius)/.07f)*contraction;
            float wave = gauss(front/.09f)*crest;
            float lens = focus*(1-.78f*contraction);
            sceneUV *= (1+.43f*pulse+.24f*(1-opening)*cos(19*r-5*enter))/lens;
            float aperture = .79f-.42f*smoothstep(0.f,.25f,1-lens);
            mask *= 1-smoothstep(aperture-.08f,aperture+.08f,length(sceneUV));
            textUV *= 1-.27f*wave + .17f*sq(1-expansion);
            reveal *= 1-smoothstep(-.08f,.025f,front);
            fringe += .004f*wave*s.optics.z;
            float z = enter < 1 ? r-.61f*opening : r-mix(radius,.63f*expansion,smoothstep(.33f,.44f,t));
            float power = enter < 1 ? sin(M_PI_F*enter) : sq(crest);
            float glint = .36f+.64f*sq(cos(atan2(p.y,p.x)*2+.5f));
            float edge = gauss(z/.0045f)+.38f*gauss((z+.024f)/.0025f);
            glow += power*glint*(light*.81f*edge+tint*.55f*gauss(z/.054f));
            glow += light*.53f*gauss(r/.065f)*gauss((t-.37f)/.091f);
        }
    }
    float3 base = material.sample(filter,.5f+sceneUV).rgb * mask;
    float3 title = lettering(card,textUV,fringe,s) * reveal;
    frame.write(float4(saturate(base+title+glow*gain),1),pos);
}
