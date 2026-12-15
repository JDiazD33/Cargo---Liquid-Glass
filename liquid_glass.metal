#include <metal_stdlib>
using namespace metal;

enum Parameter {
    WaveNumber, Amplitude, Viscosity, Harmonic, TimePhase, Mode, RedIndex, BlueIndex,
    Rainbow, PaletteStart, WaveGrid = PaletteStart + 15, Thickness, Aperture, ColorBath, HasRelief,
    LightU, LightV,
};

inline float sq(float value) { return value * value; }

inline float sampleWave(device const float *data, uint2 pixel, uint side, uint grid) {
    float2 at = clamp((float2(pixel) + 0.5f) * (float(grid) / side) - 0.5f, 0.0f, float(grid - 1));
    uint2 cell = uint2(at);
    uint2 next = min(cell + 1u, grid - 1u);
    float2 part = at - float2(cell);
    float top = mix(data[cell.y * grid + cell.x], data[cell.y * grid + next.x], part.x);
    float bottom = mix(data[next.y * grid + cell.x], data[next.y * grid + next.x], part.x);
    return mix(top, bottom, part.y);
}

kernel void glass_height(device const float *distance [[buffer(0)]],
                         device float *surface [[buffer(1)]],
                         constant uint &side [[buffer(2)]],
                         constant float *p [[buffer(3)]],
                         device const float *simulation [[buffer(4)]],
                         device const float *relief [[buffer(5)]],
                         uint2 pixel [[thread_position_in_grid]]) {
    uint i = pixel.y * side + pixel.x;
    float2 xy = (float2(pixel) + 0.5f) * (2.0f / side) - 1.0f;
    float radius = length(xy);
    float angle = atan2(xy.y, xy.x);
    float depth = max(-distance[i], 0.0f);
    float oil = max(distance[i], 0.0f);
    float glass = smoothstep(0.0f, 0.027f, depth);
    float waves;
    if (p[WaveGrid] >= 2.0f) {
        waves = sampleWave(simulation, pixel, side, uint(p[WaveGrid])) * smoothstep(0.0f, 0.024f, oil);
    } else {
        float phase = p[WaveNumber] * sqrt(radius * radius + 0.012f * 0.012f) - p[TimePhase];
        float damp = exp(-(0.48f + 2.2f * p[Viscosity]) * radius);
        float radial = cos(phase + 0.52f) + (0.11f + 0.28f * p[Harmonic]) * cos(1.63f * phase - 0.42f);
        float faraday = cos(p[Mode] * angle + 0.41f) * sin(0.86f * phase - 0.22f);
        faraday *= sq(radius / (radius + 0.22f));
        waves = p[Amplitude] * 0.009f * damp * (radial + (0.63f + 0.55f * p[Harmonic]) * faraday);
        waves *= 1.0f - 0.89f * glass;
        float shift = 0.79f * cos(3.0f * angle) * sq(radius / (radius + 0.025f));
        float diffraction = cos(1.15f * p[WaveNumber] * oil + shift - 0.68f * p[TimePhase]);
        waves += 0.0036f * p[Amplitude] * diffraction * exp(-(11.0f + 19.0f * p[Viscosity]) * oil) * (1.0f - glass);
    }
    float meniscus = 0.010f * exp(1.0f - sqrt(1.0f + sq(oil / 0.018f)));
    float bevel = 0.043f * smoothstep(0.0f, 0.046f, depth);
    float dome = 0.010f * sq(depth / (depth + 0.057f));
    if (p[HasRelief] > 0.0f) {
        dome += 0.046f * relief[i] * glass;
    }
    surface[i] = waves + meniscus + bevel + dome;
}

inline float derivative(device const float *surface, uint index, uint position,
                        uint side, uint stride, float invStep) {
    uint left = position == 0 ? index : index - stride;
    uint right = position == side - 1 ? index : index + stride;
    float width = position == 0 || position == side - 1 ? invStep : 0.5f * invStep;
    return (surface[right] - surface[left]) * width;
}

inline float secondDerivative(device const float *surface, uint index, uint position,
                              uint side, uint stride, float invStep) {
    uint left = position == 0 ? 0 : 1;
    uint right = position == side - 1 ? 0 : 1;
    float before = derivative(surface, index - stride * left, position - left, side, stride, invStep);
    float after = derivative(surface, index + stride * right, position + right, side, stride, invStep);
    return (after - before) * invStep / float(left + right);
}

inline float environment(float2 uv, constant float *p, uint channel) {
    constant float *lights = p + PaletteStart;
    float x = 0.936f * uv.x + 0.352f * uv.y;
    float y = 0.936f * uv.y - 0.352f * uv.x;
    float fill = (0.013f + 0.047f * exp(-0.92f * dot(uv, uv))) * lights[channel];
    float key = exp(-sq((y + 0.72f) / 0.117f) - sq(sq((x + 0.16f) / 0.88f)));
    float left = exp(-sq((x + 0.67f + 0.17f * y) / 0.19f) - sq((y + 0.03f) / 0.77f));
    float right = exp(-sq((x - 0.62f - 0.12f * y) / 0.157f) - sq((y - 0.12f) / 0.79f));
    float lower = exp(-sq((y - 0.64f) / 0.11f) - sq((x - 0.10f) / 0.66f));
    float light = fill + (2.05f * key + 0.49f * lower) * lights[3 + channel];
    light += 1.30f * left * lights[6 + channel] + 1.18f * right * lights[9 + channel];
    if (p[Rainbow] > 0.0f) {
        float3 blue = float3(0.13f, 0.30f, 1.0f);
        float3 violet = float3(0.77f, 0.11f, 0.85f);
        float3 gold = float3(1.0f, 0.68f, 0.10f);
        float falloff = 0.31f * exp(-sq((y + 0.21f) / 0.69f));
        light += falloff * (blue[channel] * exp(-sq((x + 0.32f) / 0.14f))
                         + violet[channel] * exp(-sq((x - 0.02f) / 0.14f))
                         + gold[channel] * exp(-sq((x - 0.32f) / 0.14f)));
    }
    return light;
}

inline float sensorNoise(uint hash) {
    hash ^= hash >> 16;
    hash *= 0x7feb352du;
    hash ^= hash >> 15;
    hash *= 0x846ca68bu;
    hash ^= hash >> 16;
    return (float(hash & 65535u) + float(hash >> 16)) / 65535.0f - 1.0f;
}

inline uchar4 displayPixel(float3 color, uint i) {
    color = clamp(color * (2.51f * color + 0.03f) / (color * (2.43f * color + 0.59f) + 0.14f), 0.0f, 1.0f);
    color = pow(color, float3(1.0f / 2.2f));
    color = clamp(color + 0.00735f * sensorNoise(i + 77), 0.0f, 1.0f);
    return uchar4(uchar3(rint(255.0f * color)), 255);
}

inline float3 glassProjection(float3 ray, float2 normal, float lens, float thickness,
                              float surfaceIndex, float oilIndex, float absorption) {
    float3 back = normalize(float3(-0.24f * lens * normal, 1.0f));
    float incidence = saturate(-dot(ray, back));
    float ratio = surfaceIndex / oilIndex;
    float discriminant = 1.0f - sq(ratio) * (1.0f - sq(incidence));
    float3 exitRay = ratio * ray + (ratio * incidence - sqrt(max(0.0f, discriminant))) * back;
    float glassPath = thickness * lens / max(0.001f, -ray.z);
    float oilPath = (0.83f - thickness * lens) / max(0.001f, -exitRay.z);
    float2 shift = glassPath * ray.xy + oilPath * exitRay.xy;
    float face = sq((surfaceIndex - oilIndex) / (surfaceIndex + oilIndex));
    float grazing = 1.0f - incidence;
    face += (1.0f - face) * sq(sq(grazing)) * grazing;
    float transmission = discriminant >= 0.0f ? (1.0f - face * lens) * exp(-absorption * glassPath) : 0.0f;
    return float3(shift, transmission);
}

kernel void glass_shade(device const float *distance [[buffer(0)]],
                        device const float *height [[buffer(1)]],
                        device uchar4 *output [[buffer(2)]],
                        constant uint &side [[buffer(3)]],
                        constant float *p [[buffer(4)]],
                        device half4 *radiance [[buffer(5)]],
                        uint2 pixel [[thread_position_in_grid]]) {
    uint i = pixel.y * side + pixel.x;
    float invStep = 0.5f * side;
    float2 xy = (float2(pixel) + 0.5f) * (2.0f / side) - 1.0f;
    float slopeX = derivative(height, i, pixel.x, side, 1, invStep);
    float slopeY = derivative(height, i, pixel.y, side, side, invStep);
    float focus = -secondDerivative(height, i, pixel.x, side, 1, invStep)
                  -secondDerivative(height, i, pixel.y, side, side, invStep);
    float d = distance[i];
    float glass = smoothstep(0.0f, 0.027f, max(-d, 0.0f));
    float caustic = (1.0f - exp(-max(focus - 1.15f, 0.0f) / 19.0f))
                    * (0.40f + 0.60f * exp(-abs(d) / 0.43f));
    float cosIncidence = rsqrt(1.0f + sq(slopeX) + sq(slopeY));
    float2 normal = -float2(slopeX, slopeY) * cosIncidence;
    float sin2 = max(1.0f - sq(cosIncidence), 0.0f);
    float grazing = 1.0f - cosIncidence;
    float fresnel = 0.042f + 0.958f * sq(sq(grazing)) * grazing;
    float2 lightShift = float2(p[LightU], p[LightV]);
    float2 reflectedUV = 0.56f * xy + 1.03f * (2.0f * cosIncidence * normal) + lightShift;
    float2 transmittedUV = xy + 0.52f * lightShift;
    float radius = length(xy);
    float vignette = 1.0f - 0.68f * smoothstep(0.37f, 1.30f, radius);
    float rim = exp(-sq((d + 0.008f) / 0.023f)) * (0.18f + 0.82f * sqrt(sin2));
    rim *= 0.31f + 0.69f * abs(dot(float2(0.64f,-0.77f), normal));
    float transmission = (1.0f - fresnel) * (0.34f + 0.25f * glass);
    float reflectionWeight = fresnel;
    float bathFill = 0.0f;
    if (p[ColorBath] > 0.0f) {
        transmission = (1.0f - fresnel) * (0.082f + 0.51f * glass);
        reflectionWeight *= 0.30f + 0.70f * glass;
        bathFill = 0.022f + 0.019f * exp(-2.0f * radius * radius) + 0.016f * glass;
    }
    float causticWeight = caustic * (0.048f + 0.034f * glass);
    float3 ior = float3(p[RedIndex], 1.472f, p[BlueIndex]);
    float3 oil = float3(1.448f, 1.456f, 1.464f);
    float3 absorption = float3(0.33f, 0.14f, 0.065f);
    bool layered = p[Thickness] > 0.0f;
    float lens = smoothstep(0.0f, 0.015f, max(-d, 0.0f));
    float3 color;
    for (uint channel = 0; channel < 3; ++channel) {
        float surfaceIndex = layered ? mix(oil[channel], ior[channel], lens) : ior[channel];
        float eta = 1.0f / surfaceIndex;
        float weight = eta * cosIncidence - sqrt(1.0f - eta * eta * sin2);
        float rayZ = -eta + weight * cosIncidence;
        float through;
        if (layered) {
            float3 projected = glassProjection(float3(weight * normal, rayZ), normal, lens, p[Thickness],
                                                surfaceIndex, oil[channel], absorption[channel]);
            through = environment(transmittedUV + projected.xy, p, channel) * projected.z;
        } else {
            through = environment(transmittedUV - (0.83f * weight / rayZ) * normal, p, channel);
        }
        float reflected = environment(reflectedUV, p, channel);
        float rimColor = p[PaletteStart + 12 + channel];
        float light = transmission * through + reflectionWeight * reflected;
        light += causticWeight * (0.39f * rimColor + 1.16f * through);
        light += rim * (0.21f * rimColor + 1.25f * reflected + 0.39f * through);
        color[channel] = vignette * (light + bathFill * rimColor);
    }
    if (p[Aperture] > 0.0f) {
        radiance[i] = half4(half3(color), 1.0h);
    } else {
        output[i] = displayPixel(color, i);
    }
}

constant float2 focusDisk[] = {
    {1.0f, 0.0f}, {-1.0f, 0.0f}, {0.0f, 1.0f}, {0.0f, -1.0f},
    {0.7071f, 0.7071f}, {-0.7071f, 0.7071f}, {0.7071f, -0.7071f}, {-0.7071f, -0.7071f},
    {0.43f, 0.0f}, {-0.43f, 0.0f}, {0.0f, 0.43f}, {0.0f, -0.43f},
};

kernel void glass_dof(device const float *distance [[buffer(0)]],
                      device const half4 *radiance [[buffer(1)]],
                      device uchar4 *output [[buffer(2)]],
                      constant uint &side [[buffer(3)]],
                      constant float *p [[buffer(4)]],
                      uint2 pixel [[thread_position_in_grid]]) {
    uint i = pixel.y * side + pixel.x;
    float2 xy = (float2(pixel) + 0.5f) * (2.0f / side) - 1.0f;
    float unfocused = smoothstep(0.045f, 0.465f, distance[i]);
    float radial = 0.42f + 0.58f * smoothstep(0.35f, 1.13f, length(xy));
    float radius = (side * 0.024f * p[Aperture]) * unfocused * radial;
    float3 color = float3(radiance[i].rgb);
    if (radius >= 0.5f) {
        for (uint tap = 0; tap < 12; ++tap) {
            int2 sampleAt = clamp(int2(pixel) + int2(rint(radius * focusDisk[tap])), 0, int(side - 1));
            color += float3(radiance[uint(sampleAt.y) * side + uint(sampleAt.x)].rgb);
        }
        color *= 1.0f / 13.0f;
    }
    output[i] = displayPixel(color, i);
}
