#include <metal_stdlib>
using namespace metal;

struct Frame {
    float4x4 viewProj;       // camera-relative
    float4 camDir, camRight, camUp; // right and up are scaled to the edge of the view
    float4 sun;              // direction, w = time
    float4 up, east, north;  // at the camera; up.w = altitude
    float4 anchorEast, anchorNorth; // fixed axes that clouds and waves are pinned to; w = camera offset along them
    float4x4 shadow;
    float4 size;             // render width, height, near, frame
    float4 cloud;            // base, top, amount, on
    float4 grade;            // tint, saturation
    float4 sunColor;         // rgb at the ground, w = sun height
    float4x4 city;           // building shadows
    float4 cityInfo;         // metres per texel, on, 1 / depth range, 1 / texels
    float4 mood;             // night, haze, rocky cliffs, steps through clouds
    float4 beam, beamDir;    // the landing light: position, on; direction
    float4x4 hills;          // shadows of the land itself
    float4 hillInfo;         // metres per texel, on, bias, 1 / texels
    float4 fx;               // where the sun is on screen, strength of its rays, contact shading: 0 = off, else samples
    float4 fx2;              // glow, mirrors, how far the lamps of the city are on, light left after sunset
    float4 rain;             // how hard it falls at the camera, how much of it is snow, seconds, the height of the ground that fog lies on
    float4 land;             // how wet the ground is, how much of it is under snow, the height that snow begins at, how dull the light is
    float4 bolt;             // lightning: where, how bright right now
    float4 glassX, glassY, glassZ; // the aircraft's axes for the drops on its glass: right with how many, up with how far they have run, ahead
    float4x4 was;            // from here to where it was on the last picture's screen
    float4x4 wasPlane;       // the same for what moves along with the player's aircraft
    float4x4 body;           // into the aircraft's own axes: left, up, ahead
    float4 bodyLow, bodyHigh; // the box it fits in; bodyLow.w = there is one
    float4 motion;           // share of the last picture's movement that is blurred, longest blur, nearest distance that blurs
    float4 extra;            // height of the camera above the ground, whether the last picture can be mirrored, strength of light in the air, glass that mirrors
    float4 glowA, glowB, glowUp; // light of towns in the air: eight directions clockwise from north, then overhead
};
constant float SELF = 1.008; // alpha of what reflects the last picture, so that it never reflects itself again and again
constant float PI = 3.14159265, R = 6371000.0;
constexpr sampler smoothS(filter::linear, address::clamp_to_edge);
constexpr sampler wrapS(filter::linear, mip_filter::linear, address::repeat);
constexpr sampler tileS(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));
constexpr sampler shadowS(filter::linear, address::clamp_to_edge, compare_func::less_equal);

static float3 hash3(float3 p) { p = fract(p * float3(0.1031, 0.1030, 0.0973)); p += dot(p, p.yxz + 33.33); return fract((p.xxy + p.yxx) * p.zyx); }
static float valueNoise(float3 p, float n) {
    float3 i = floor(p), f = fract(p); f = f * f * f * (f * (f * 6 - 15) + 10); float v = 0;
    for (int k = 0; k < 8; k++) { float3 o = float3(k & 1, (k >> 1) & 1, k >> 2), q = i + o; q = q - n * floor(q / n);
        float3 g = hash3(q + 7.3) * 2 - 1; float3 w = mix(1 - f, f, o); v += w.x * w.y * w.z * dot(g, p - i - o); }
    return v * 1.1 + 0.5;
}

/// Without broken numbers or light beyond reason. The bits are looked at, as the compiler assumes that sums never go wrong and drops isnan.
static float3 sound(float3 c, float most) { uint3 b = as_type<uint3>(c); c = select(c, float3(1e4), b == 0x7f800000u); c = clamp(select(c, float3(0), (b & 0x7f800000u) == 0x7f800000u && b != 0x7f800000u), 0.0, 1e4); float m = max(c.r, max(c.g, c.b)); return m > most ? c * (most / m) : c; }
static float3 dulled(float3 c, float g) { float l = dot(c, float3(0.3, 0.6, 0.1)); return mix(c, l * float3(0.92, 0.98, 1.06), 0.88 * min(g * 2.4, 1.0)) * (1 - 0.62 * g); } // under rain clouds
/// Light from a flash of lightning on something near or far.
static float3 flashOn(float3 rel, constant Frame &f) { if (f.bolt.w <= 0) return 0; float3 l = f.bolt.xyz - rel; return float3(0.78, 0.86, 1.0) * f.bolt.w * 5 / (1 + dot(l, l) / 1.6e7); }

// ---- sky ---------------------------------------------------------------------
struct Full { float4 pos [[position]]; float2 uv; };
vertex Full fullVS(uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    return { float4(p * float2(2, -2) + float2(-1, 1), 0, 1), p };
}
static float2 skyUV(float3 d, constant Frame &f) {
    float el = asin(clamp(dot(d, f.up.xyz), -1.0, 1.0)), az = atan2(dot(d, f.east.xyz), dot(d, f.north.xyz));
    return float2(az / (2 * PI) + 0.5, 0.5 + 0.5 * sign(el) * sqrt(abs(el) / (PI / 2)));
}
constexpr sampler skyS(filter::linear, s_address::repeat, t_address::clamp_to_edge);
static float3 sky(float3 d, constant Frame &f, texture2d<float> lut) { return lut.sample(skyS, skyUV(d, f), level(0)).rgb; }

static float sphereExit(float h, float mu, float top) { // distance from height h along mu to a shell
    float r = R + h, b = r * mu, c = (r - top) * (r + top), d = b * b - c;
    return d < 0 ? -1 : -b + sqrt(d);
}
/// Towns light the haze above them. local: east, north, up.
static float3 townGlow(float3 local, constant Frame &f) {
    float a = fract(atan2(local.x, local.y) / (2 * PI) + 1) * 8, k = a - floor(a); int i = int(a) & 7, j = (i + 1) & 7; k = k * k * (3 - 2 * k);
    float far = mix(i < 4 ? f.glowA[i] : f.glowB[i - 4], j < 4 ? f.glowA[j] : f.glowB[j - 4], k), low = 1 - saturate(local.z < 0 ? 0.0 : local.z);
    return float3(1.0, 0.60, 0.31) * far * (0.120 * pow(low, 30.0) + 0.026 * pow(low, 6.0)) + float3(1.0, 0.68, 0.42) * f.glowUp.x * 0.0045 * (0.4 + 0.6 * low);
}
fragment float4 skyFS(Full in [[stage_in]], constant Frame &f [[buffer(0)]]) {
    float az = (in.uv.x - 0.5) * 2 * PI, t = (in.uv.y - 0.5) * 2, el = sign(t) * t * t * PI / 2;
    float3 local = float3(sin(az) * cos(el), cos(az) * cos(el), sin(el));
    float3 sun = float3(dot(f.sun.xyz, f.east.xyz), dot(f.sun.xyz, f.north.xyz), dot(f.sun.xyz, f.up.xyz));
    float h0 = max(f.up.w, 1.0), mu = local.z, end = sphereExit(h0, mu, R + 90000);
    float r = R + h0, b = r * mu, dg = b * b - (r - R) * (r + R);
    if (mu < 0 && dg > 0) end = -b - sqrt(dg);
    const float3 bR = float3(5.8, 13.5, 33.1) * 1e-6, bO = float3(0.65, 1.88, 0.085) * 1e-6; const float bM = 5e-6;
    float cosT = dot(local, sun), g = 0.8;
    float pR = 3 / (16 * PI) * (1 + cosT * cosT), pM = 3 / (8 * PI) * (1 - g * g) * (1 + cosT * cosT) / ((2 + g * g) * pow(1 + g * g - 2 * g * cosT, 1.5));
    float3 sum = 0, od = 0; const int N = 28;
    for (int i = 0; i < N; i++) {
        float a = float(i) / N, c = float(i + 1) / N, s0 = a * a * end, s1 = c * c * end, s = (s0 + s1) * 0.5, ds = s1 - s0;
        float rr = sqrt(r * r + s * s + 2 * r * mu * s), h = max(rr - R, 0.0);
        float2 den = float2(exp(-h / 8000), exp(-h / 1200)) * ds;
        float oz = max(0.0, 1 - abs(h - 25000) / 15000) * ds;
        float3 mid = od + bR * den.x * 0.5 + bM * 1.1 * den.y * 0.5 + bO * oz * 0.5;
        od += bR * den.x + bM * 1.1 * den.y + bO * oz;
        float3 up = normalize(float3(local.xy * s, r + mu * s)); float ms = dot(up, sun);
        float2 sd = 0; float so = 0; float e = sphereExit(h, ms, R + 90000);
        for (int k = 0; k < 5; k++) { float q = (k + 0.5) / 5; q *= q; float w = e * (2 * k + 1) / 25; float hh = sqrt((R + h) * (R + h) + q * e * q * e + 2 * (R + h) * ms * q * e) - R;
            if (hh < 0) { sd += 1e7; break; } sd += float2(exp(-hh / 8000), exp(-hh / 1200)) * w; so += max(0.0, 1 - abs(hh - 25000) / 15000) * w; }
        float3 T = exp(-(mid + bR * sd.x + bM * 1.1 * sd.y + bO * so));
        float3 multi = exp(-mid) * bR * den.x * 0.035 * smoothstep(-0.12, 0.35, ms);
        sum += T * (bR * den.x * pR + bM * den.y * pM) + multi;
    }
    float3 after = 0;
    if (f.fx2.w > 0) { // the sun is just below the horizon: the whole sky still shines a little, most of all where it went down
        float3 s = f.sun.xyz * (f.mood.x > 0.5 ? -1.0 : 1.0); float2 way = normalize(float2(dot(s, f.east.xyz), dot(s, f.north.xyz)) + 1e-5), mine = normalize(local.xy + 1e-5);
        float low = 1 - saturate(abs(local.z)), towards = saturate(dot(way, mine) * 0.5 + 0.5);
        after = (float3(0.022, 0.036, 0.074) * (0.7 + 0.5 * low) + float3(0.16, 0.070, 0.030) * pow(low, 9.0) * pow(towards, 4.0)) * f.fx2.w * (1 - 0.5 * f.land.w);
    }
    if (f.mood.x > 0.5) { // moonlight, plus the faint glow the sky always has
        float low = 1 - saturate(abs(local.z)); return float4(sum * 31 * 0.016 * float3(0.50, 0.80, 1.35) + float3(0.0010, 0.0017, 0.0038) + float3(0.0016, 0.0019, 0.0026) * pow(low, 6.0), 1) * float4(float3(1 - 0.5 * f.land.w), 1) + float4(after, 0) + float4(townGlow(local, f), 0);
    }
    return float4(dulled(sum * 31, f.land.w) + after, 1); // a little above physical, standing in for light scattered many times
}
/// Photographed skies, laid over the worked-out one and matched to its brightness and colour.
struct PhotoU { float4 a, b, meanA, meanB; }; // a: height of the sun in the picture (0: leave as it is), its brightest, how much the pictures count, share of the second. b: the same, then the height of our sun
struct Dome { float4 pos [[position]]; float2 uv; float3 mean [[flat]]; }; // mean: of the worked-out sky
vertex Dome domeVS(uint i [[vertex_id]], constant Frame &f [[buffer(0)]], texture2d<float> lut [[texture(0)]]) {
    float2 p = float2((i << 1) & 2, i & 2); Dome o; o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1); o.uv = p; float3 sum = 0; float all = 0;
    for (int y = 0; y < 5; y++) for (int x = 0; x < 12; x++) { float el = (y + 0.5) / 5 * PI / 2, w = cos(el); sum += lut.sample(skyS, float2((x + 0.5) / 12, 0.5 + 0.5 * sqrt(el / (PI / 2))), level(0)).rgb * w; all += w; }
    o.mean = sum / all; return o;
}
constexpr sampler domeS(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
static float3 onePhoto(texture2d<float> t, float az, float el, float4 k, float ours, float4 mean, float3 like, float soft) { // mean: of the picture, and how far its colour is brought to ours
    if (k.x > 0.001) { float e0 = k.x, e = clamp(ours, max(e0 * 0.45, 0.01), min(e0 * 2.2, 1.35)); el = el < e ? el * e0 / e : e0 + (el - e) * (PI / 2 - e0) / (PI / 2 - e); } // its sun moves up or down to ours
    float3 c = (exp2(t.sample(domeS, float2(az / (2 * PI) + 0.5, 1 - el / (PI / 2)), level(soft)).rgb * 9) - 1) / 256 * k.y; const float3 y = float3(0.3, 0.6, 0.1);
    return c * mix(float3(dot(like, y) / max(dot(mean.rgb, y), 1e-4)), like / max(mean.rgb, 1e-4), mean.w);
}
/// d: a direction, plain: the worked-out sky there. soft: 0 for the finest picture.
static float3 photoSky(float3 d, float3 plain, float3 mean, constant Frame &f, constant PhotoU &p, texture2d<float> a, texture2d<float> b, float soft) {
    float el = asin(clamp(dot(d, f.up.xyz), -1.0, 1.0)); float w = p.a.z * smoothstep(0.0, 0.30, el); if (w <= 0) return plain;
    float az = atan2(dot(d, f.east.xyz), dot(d, f.north.xyz)) - atan2(dot(f.sun.xyz, f.east.xyz), dot(f.sun.xyz, f.north.xyz)); el = max(el, 0.0);
    float3 c = p.a.w < 0.999 ? onePhoto(a, az, el, p.a, p.b.z, p.meanA, mean, soft) : float3(0); if (p.a.w > 0.001) c = mix(c, onePhoto(b, az, el, float4(p.b.xy, 0, 0), p.b.z, p.meanB, mean, soft), p.a.w);
    return mix(plain, c, w);
}
/// The sky everything is lit by and mirrors.
fragment float4 domeFS(Dome in [[stage_in]], constant Frame &f [[buffer(0)]], constant PhotoU &p [[buffer(1)]], texture2d<float> plain [[texture(0)]], texture2d<float> a [[texture(1)]], texture2d<float> b [[texture(2)]]) {
    float az = (in.uv.x - 0.5) * 2 * PI, t = (in.uv.y - 0.5) * 2, el = sign(t) * t * t * PI / 2; float3 d = (f.east.xyz * sin(az) + f.north.xyz * cos(az)) * cos(el) + f.up.xyz * sin(el);
    float3 c = plain.sample(skyS, in.uv, level(0)).rgb; return float4(p.a.z > 0 ? photoSky(d, c, in.mean, f, p, a, b, mix(1.5, 8.0, smoothstep(0.9, 1.35, el))) : c, 1); // straight up stands for the light from all around, so no single cloud may colour it
}
constant float HAZY = 10, FOG = 220; // how thick haze gets that reaches high up; what is more than that is fog, this many metres deep
/// How thick the haze and fog are at a height above the sea.
static float murk(float z, constant Frame &f) { return min(f.mood.y, HAZY) + max(f.mood.y - HAZY, 0.0) * exp(-max(z - f.rain.w, 0.0) / FOG); }
/// How much light gets through `dist` metres of air from the eye in direction d.
static float3 through(float3 d, float dist, constant Frame &f) {
    float h = max(f.up.w, 0.0), dz = dot(d, f.up.xyz) * dist + dist * dist / (2 * R);
    float x = dz / 8000, y = dz / 1500;
    float air = exp(-h / 8000) * (abs(x) > 1e-3 ? (1 - exp(-x)) / x : 1.0), dust = exp(-h / 1500) * (abs(y) > 1e-3 ? (1 - exp(-y)) / y : 1.0);
    float fog = max(f.mood.y - HAZY, 0.0);
    if (fog > 0) { // thick fog hugs the ground, so one climbs out of it and looks down through little of it
        float H = max(h - f.rain.w, 0.0), a = exp(-H / FOG), b = exp(min(-(H + dz) / FOG, 6.0)); fog *= saturate(abs(dz) > 1 ? (a - b) * FOG / dz : a);
    }
    return exp(-dist * (float3(5.8, 13.5, 33.1) * 1e-6 * min(air, 1.0) + 11e-6 * (min(f.mood.y, HAZY) * min(dust, 1.0) + fog)));
}
/// Haze between the eye and something `dist` away in direction d.
static float3 haze(float3 c, float3 d, float dist, constant Frame &f, texture2d<float> lut) {
    float3 T = through(d, dist, f); float h = max(f.up.w, 0.0), high = smoothstep(4000.0, 12000.0, h);
    float3 flat = normalize(d - f.up.xyz * dot(d, f.up.xyz) + f.up.xyz * 0.03);
    float3 glow = sky(flat, f, lut) * (1 - T) * 0.8;
    if (high > 0) { // from high up the sky around is dark but the air below still shines, so use the light the sky picture has for looking down
        // Mountains can stand above the horizon, where the sky picture jumps, so they take the light from just under it.
        float mu = dot(d, f.up.xyz), rim = -sqrt(h * (2 * R + h)) / (R + h) - 0.012; float3 e = d;
        if (mu > rim) { mu = rim; e = normalize(d - f.up.xyz * dot(d, f.up.xyz)) * sqrt(1 - rim * rim) + f.up.xyz * rim; }
        float b = (R + h) * mu, end = -b - sqrt(max(b * b - h * (2 * R + h), 0.0));
        glow = mix(glow, sky(e, f, lut) * saturate((1 - T) / max(1 - through(e, end, f), 1e-4)), high);
    }
    if (f.bolt.w > 0) { float b = length(f.bolt.xyz); glow += (1 - T) * float3(0.78, 0.86, 1.0) * f.bolt.w * (0.30 + 1.6 * pow(max(dot(d, f.bolt.xyz / b), 0.0), 8.0)) / (1 + b * b / 6.4e7); }
    return c * T + glow;
}

/// What a shiny thing turned downwards shows: the ground there, taken from the last picture. `other` where that did not see it.
static float3 groundSeen(float3 rel, float3 r, float gloss, constant Frame &f, texture2d<float> last, float3 other) {
    float down = -dot(r, f.up.xyz); if (f.extra.y < 0.5 || down < 0.03) return other;
    float t = max(f.extra.x + dot(rel, f.up.xyz), 0.3) / down; if (t > 40000) return other;
    float4 c = f.was * float4(rel + r * t, 1); if (c.w < 0.3) return other;
    float2 uv = c.xy / c.w * float2(0.5, -0.5) + 0.5, edge = smoothstep(0.0, 0.12, min(uv, 1 - uv));
    float4 seen = last.sample(tileS, uv, level(mix(5.0, 1.0, gloss))); if (seen.a < 0.02) return other;
    return mix(other, min(seen.rgb / seen.a, 20.0), saturate(seen.a * 2) * edge.x * edge.y * smoothstep(0.03, 0.10, down));
}

// ---- noise and clouds --------------------------------------------------------
static float worley(float3 p, float n) {
    float3 i = floor(p), f = fract(p); float m = 1;
    for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float3 o = float3(x, y, z), q = i + o; q = q - n * floor(q / n); m = min(m, length_squared(o + hash3(q) - f)); }
    return 1 - sqrt(m);
}
kernel void noiseCS(texture3d<float, access::write> out [[texture(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 p = (float3(id) + 0.5) / 96;
    float perlin = valueNoise(p * 4, 4) * 0.55 + valueNoise(p * 8, 8) * 0.28 + valueNoise(p * 16, 16) * 0.17;
    float w = worley(p * 4, 4) * 0.6 + worley(p * 8, 8) * 0.28 + worley(p * 16, 16) * 0.12;
    float fine = worley(p * 6, 6) * 0.55 + worley(p * 12, 12) * 0.3 + worley(p * 24, 24) * 0.15;
    float weather = valueNoise(p * 3, 3) * 0.6 + valueNoise(p * 7, 7) * 0.4;
    out.write(float4(saturate(w * 0.62 + perlin * 0.42), fine, weather, valueNoise(p * 24, 24)), id);
}
static float weather(float2 xy, constant Frame &f, texture3d<float> noise) {
    float w = noise.sample(wrapS, float3(xy / 34000, 0.37), level(0)).b;
    return max(smoothstep(0.62 - f.cloud.z * 0.34, 0.80 - f.cloud.z * 0.26, w), saturate((f.cloud.z - 1.6) / 0.10)); // no gaps in clouds that it rains from
}
static float cloudDensity(float3 p, constant Frame &f, texture3d<float> noise, bool fine) {
    float t = (p.z - f.cloud.x) / (f.cloud.y - f.cloud.x);
    if (t <= 0 || t >= 1) return 0;
    float cover = weather(p.xy, f, noise);
    if (cover < 0.01) return 0;
    float shape = noise.sample(wrapS, p / 5200, level(0)).r;
    float d = shape - (1 - cover * smoothstep(0.0, 0.10, t) * smoothstep(1.0, 0.25, t) * (f.cloud.z > 1 ? mix(0.86, 1.12, saturate((f.cloud.z - 1.6) / 0.10)) : 0.62));
    if (d <= 0 || !fine) return max(d, 0.0) * 3;
    float puff = noise.sample(wrapS, p / 1100, level(0)).g, wisp = noise.sample(wrapS, p / 310, level(0)).g; // cauliflower tops, thinner and more ragged below
    d += 0.05 - ((1 - puff) * 0.26 + (1 - wisp) * 0.13) * (1 - d) * mix(1.25, 0.85, t);
    return max(d, 0.0) * 5.2;
}
static float3 cloudSpace(float3 rel, constant Frame &f) { // camera-relative to pinned metres plus altitude
    float z = dot(rel, f.up.xyz), flat = length_squared(rel) - z * z;
    return float3(dot(rel, f.anchorEast.xyz) + f.anchorEast.w, dot(rel, f.anchorNorth.xyz) + f.anchorNorth.w, f.up.w + z + flat / (2 * R));
}
static float cloudShade(float3 rel, constant Frame &f, texture3d<float> noise) { // shadow on the ground
    if (f.cloud.w < 0.5) return 1;
    float3 p = cloudSpace(rel, f); float mid = mix(f.cloud.x, f.cloud.y, 0.3);
    if (p.z > mid) return 1;
    p = cloudSpace(rel + f.sun.xyz * (mid - p.z) / max(f.sunColor.w, 0.15), f); p.z = mid;
    return mix(1.0, f.cloud.z > 1 ? 0.22 : 0.36, saturate(cloudDensity(p, f, noise, false) * 2.5));
}
/// The sky as a shiny thing shows it, with its clouds. gloss: 1 for a mirror.
static float3 heaven(float3 rel, float3 r, float gloss, constant Frame &f, texture2d<float> lut, texture3d<float> noise) {
    float3 c = sky(r, f, lut); float rise = dot(r, f.up.xyz), mid = mix(f.cloud.x, f.cloud.y, 0.3), from = f.up.w + dot(rel, f.up.xyz);
    if (f.cloud.w < 0.5 || rise < 0.02 || from > mid || gloss < 0.05) return c;
    float t = (mid - from) / max(rise, 0.04); if (t > 60000) return c;
    float3 q = cloudSpace(rel + r * t, f); q.z = mid; float a = saturate(cloudDensity(q, f, noise, false) * 1.5) * smoothstep(0.02, 0.10, rise) * smoothstep(60000.0, 25000.0, t) * gloss;
    return mix(c, (f.sunColor.rgb * 0.26 + sky(f.up.xyz, f, lut) * 0.75) * (1 - 0.38 * f.land.w), a);
}
struct CloudOut { float4 color [[color(0)]]; float depth [[color(1)]]; };
fragment CloudOut cloudFS(Full in [[stage_in]], constant Frame &f [[buffer(0)]], depth2d<float> depth [[texture(0)]], texture3d<float> noise [[texture(1)]], texture2d<float> lut [[texture(2)]]) {
    float2 n = in.uv * float2(2, -2) + float2(-1, 1);
    float3 ray = f.camDir.xyz + f.camRight.xyz * n.x + f.camUp.xyz * n.y; float len = length(ray); float3 d = ray / len;
    float z = depth.read(uint2(in.uv * f.size.xy)), limit = z > 0 ? f.size.z / z * len : 1e9;
    CloudOut o; o.color = float4(0, 0, 0, 1); o.depth = z;
    if (f.cloud.w < 0.5) return o;
    float h = f.up.w, mu = dot(d, f.up.xyz), t0, t1, lo = R + f.cloud.x, hi = R + f.cloud.y, r = R + h, b = r * mu;
    float dHi = b * b - (r - hi) * (r + hi), dLo = b * b - (r - lo) * (r + lo);
    if (h < f.cloud.x) { t0 = -b + sqrt(max(dLo, 0.0)); t1 = -b + sqrt(max(dHi, 0.0)); if (mu < -0.02) return o; }
    else if (h > f.cloud.y) { if (dHi < 0 || mu > 0) return o; t0 = -b - sqrt(dHi); t1 = dLo > 0 ? -b - sqrt(dLo) : -b + sqrt(dHi); }
    else { t0 = 0; t1 = (mu < 0 && dLo > 0) ? -b - sqrt(dLo) : -b + sqrt(max(dHi, 0.0)); }
    t1 = min(min(t1, limit), t0 + 26000.0);
    if (t0 > 70000 || t1 <= t0) return o;
    float2 px = in.pos.xy; float jitter = fract(52.9829189 * fract(dot(px, float2(0.06711056, 0.00583715))));
    const int N = int(f.mood.w); float T = 1, seen = 0, w = 0; float3 sum = 0;
    float cosT = dot(d, f.sun.xyz);
    float phase = mix((1 - 0.36) / pow(1.36 - 1.2 * cosT, 1.5), (1 - 0.04) / pow(1.04 + 0.4 * cosT, 1.5), 0.45) * 0.32 + 0.35;
    float3 skyLight = sky(f.up.xyz, f, lut) * 1.5 + 0.12 * f.sunColor.rgb;
    float span = t1 - t0, step = max(span / N, 2520.0 / N);
    for (int i = 0; i < N; i++) {
        float from = t0 + step * i, part = min(step, t1 - from); if (part <= 0) break; // the last part ends at whatever is in the way
        float t = from + part * jitter;
        float3 p = cloudSpace(d * t, f); float den = cloudDensity(p, f, noise, t < 22000);
        if (den <= 0.002) continue;
        float ld = 0, ls = 85; float3 sl = float3(dot(f.sun.xyz, f.anchorEast.xyz), dot(f.sun.xyz, f.anchorNorth.xyz), f.sunColor.w), q = p;
        for (int k = 0; k < 3; k++) { q += sl * ls; ld += cloudDensity(q, f, noise, false) * ls; ls *= 2.5; } // three long looks toward the sun are as good as four, and cheaper
        float up = saturate((p.z - f.cloud.x) / (f.cloud.y - f.cloud.x));
        float3 lit = f.sunColor.rgb * phase * (exp(-ld * 0.010) * 1.0 + exp(-ld * 0.0022) * 0.34) * 1.95 * (1 - 0.40 * exp(-den * 5)) + skyLight * (0.34 + 0.56 * up) + flashOn(d * t, f) * 0.8;
        lit *= 1 - 0.38 * f.land.w * (1 - up); float a = 1 - exp(-den * part * 0.016);
        sum += T * a * lit; seen += T * a * t; w += T * a; T *= 1 - a;
        if (T < 0.03) { T = 0; break; } // nothing behind this much cloud is seen
        if (T < 0.02) { T = 0; break; }
    }
    if (w > 0.001) { float far = seen / w; float3 c = haze(sum / w, d, far, f, lut); float fade = smoothstep(68000.0, 40000.0, far); o.color = float4(c * w * fade, 1 - (1 - T) * fade); }
    return o;
}

/// A square of sea that repeats: 64 waves, mostly running with the wind, each at the speed that water gives a wave of its length. Stores the slope of the surface.
constexpr sampler seaS(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(4));
kernel void seaCS(texture2d<float, access::write> out [[texture(0)]], constant float &time [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
    float2 p = float2(id) / out.get_width(), sum = 0;
    for (int i = 0; i < 64; i++) {
        float3 h = hash3(float3(i * 1.7 + 3, i * 0.9 + 11, i * 2.3 + 29)); float n = 2.5 * pow(30.0, (i + h.x) / 64), a = 0.6 + (h.y + h.z - 1) * 2.4; // from long to short, spread about the wind
        float2 k = round(n * float2(cos(a), sin(a))); float m = max(length(k), 1.0), turn = sqrt(9.81 * 6.2832 * m / 173) * time; // k: how many waves fit across the square
        float s = dot(k, p) * 6.2832 - turn + h.y * 37; sum += k / m * cos(s) * exp(sin(s) * 0.7 - 0.7) * 0.034; // crests are sharper than troughs
    }
    out.write(float4(sum, 0, 0), id);
}

// ---- rain and snow on the ground ----------------------------------------------
/// How much of something at height z lies under snow, before its own shape is counted.
static float whiteAt(float z, constant Frame &f) { return f.land.y < 0.01 ? 0 : f.land.y * smoothstep(f.land.z, f.land.z + 260, z); }
static float3 snowOver(float3 under, float detail) { return float3(0.84, 0.87, 0.91) * (0.76 + 0.34 * detail) + under * 0.12; }
/// Water standing on flat hard ground at a point of the map.
static float puddles(float2 at, texture3d<float> noise) { return smoothstep(0.50, 0.60, noise.sample(wrapS, float3(at / 41, 0.15)).b * 0.55 + noise.sample(wrapS, float3(at / 11, 0.65)).a * 0.45); }

// ---- terrain -----------------------------------------------------------------
struct TerrainV { packed_float3 p; float water; packed_float3 n; uint uv; };
struct TileU { float4 offset; float4 parentUV; float4 maskUV; float4 size; }; // offset.w = fade-in 0..1, size.x = metres across, size.y = metres behind the smallest thing the photo shows, or 0
struct TerrainIO { float4 pos [[position]]; float3 rel, n; float2 uv; float water; uint k [[flat]]; };
struct TileA { TileU u; const device TerrainV *mesh; texture2d<float> tex, parent, mask, street; }; // everything one square needs, so that all can be drawn at once
vertex TerrainIO terrainVS(uint i [[vertex_id]], const device TerrainV *v [[buffer(0)]], constant TileU &t [[buffer(1)]], constant Frame &f [[buffer(2)]]) {
    TerrainIO o; float3 rel = float3(v[i].p) + t.offset.xyz;
    o.pos = f.viewProj * float4(rel, 1); o.rel = rel; o.n = float3(v[i].n); o.water = v[i].water;
    o.uv = float2(v[i].uv & 0xffff, v[i].uv >> 16) / 65535.0; o.k = 0;
    return o;
}
vertex TerrainIO terrainAllVS(uint i [[vertex_id]], uint k [[instance_id]], const device TileA *all [[buffer(0)]], constant Frame &f [[buffer(2)]]) {
    const device TileA &t = all[k]; const device TerrainV &v = t.mesh[i]; TerrainIO o; float3 rel = float3(v.p) + t.u.offset.xyz;
    o.pos = f.viewProj * float4(rel, 1); o.rel = rel; o.n = float3(v.n); o.water = v.water; o.uv = float2(v.uv & 0xffff, v.uv >> 16) / 65535.0; o.k = k; return o;
}
static float planeShadow(float3 rel, constant Frame &f, depth2d<float> map) {
    float4 s = f.shadow * float4(rel, 1); float2 uv = s.xy * float2(0.5, -0.5) + 0.5;
    if (any(uv < 0.01) || any(uv > 0.99)) return 1; // beyond the far end is still in shadow, like the ground below
    float a = 0; for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) a += map.sample_compare(shadowS, uv + float2(x, y) / 1024, min(s.z, 1.0) - 0.002);
    return mix(a / 9, 1.0, saturate(f.land.w * 1.5)); // hardly any shadow under rain clouds
}
vertex float4 hillShadowVS(uint i [[vertex_id]], const device TerrainV *v [[buffer(0)]], constant float4 &o [[buffer(1)]], constant float4x4 &m [[buffer(2)]]) { return m * float4(float3(v[i].p) + o.xyz, 1); }
static float cityShadow(float3 rel, float3 n, constant Frame &f, depth2d<float> map) {
    if (f.cityInfo.y < 0.5) return 1;
    float4 s = f.city * float4(rel + n * f.cityInfo.x * 1.3, 1); float2 a = abs(s.xy); float edge = max(a.x, a.y);
    if (edge > 0.995) return 1;
    float2 uv = s.xy * float2(0.5, -0.5) + 0.5; float z = s.z - f.cityInfo.x * 1.2 * f.cityInfo.z, v = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) v += map.sample_compare(shadowS, uv + float2(x, y) * f.cityInfo.w, z);
    return mix(v / 9, 1.0, smoothstep(0.85, 0.99, edge));
}
/// Mountains and hills standing between here and the sun.
static float hillShadow(float3 rel, float3 n, constant Frame &f, depth2d<float> map) {
    if (f.hillInfo.y < 0.5) return 1;
    float4 s = f.hills * float4(rel + n * f.hillInfo.x * 1.2, 1); float2 a = abs(s.xy); float edge = max(a.x, a.y);
    if (edge > 0.99) return 1;
    float2 uv = s.xy * float2(0.5, -0.5) + 0.5; float z = s.z - f.hillInfo.z, w = f.hillInfo.w * 1.1, v = map.sample_compare(shadowS, uv, z) * 2;
    v += map.sample_compare(shadowS, uv + float2(w, w * 0.4), z) + map.sample_compare(shadowS, uv + float2(-w * 0.4, w), z) + map.sample_compare(shadowS, uv - float2(w, w * 0.4), z) + map.sample_compare(shadowS, uv + float2(w * 0.4, -w), z);
    return mix(v / 6, 1.0, smoothstep(0.80, 0.98, edge));
}
/// The aircraft's landing light on something facing n.
static float3 beam(float3 rel, float3 n, constant Frame &f) {
    if (f.beam.w < 0.5) return 0;
    float3 l = rel - f.beam.xyz; float r = length(l); l /= r; float spot = smoothstep(0.955, 0.995, dot(l, f.beamDir.xyz));
    return float3(1.0, 0.96, 0.88) * spot * (0.25 + 0.75 * saturate(-dot(n, l) * 4)) * 9000 / (r * r + 900);
}
static float2 hash2D(float2 p) { float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973)); q += dot(q, q.yzx + 33.33); return fract((q.xx + q.yz) * q.zy); }
/// Street lamps: pools of light close up that merge into an even glow far away, brightest where the map has streets.
static float3 streetLight(float amount, float2 p, float3 albedo, float dist, float2 dx, float2 dy) {
    if (amount < 0.01) return 0;
    float2 g = p / 34, i = floor(g), o = 0; float near = smoothstep(5000.0, 1500.0, dist), h = fract(sin(dot(i, float2(12.99, 78.23))) * 43758.5);
    o = (g - i - 0.5 - (float2(h, fract(h * 17.7)) - 0.5) * 0.4) * 34; float r2 = dot(o, o), pool = exp(-r2 / 70) * 3.6 + exp(-r2 / 1.2) * 6 * smoothstep(0.35, 0.5, amount);
    float2 b = floor(p / 900); float hue = fract(sin(dot(b, float2(39.3, 11.1))) * 24634.6); float3 tint = mix(float3(1.0, 0.50, 0.16), float3(1.0, 0.80, 0.55), smoothstep(0.35, 0.75, hue));
    float even = mix(amount * amount, amount * 0.34, 1 - near), sparks = 0; // the map of far places has no small streets, so built-up land shines for them
    if (near < 1) { // far lamps are single points of light: fewer and brighter ones stand in for many, so that they never flicker
        float area = abs(dx.x * dy.y - dx.y * dy.x), size = log2(max(sqrt(max(area, 1e-3)) * 5 / 34, 1.0)), l0 = floor(size); float2x2 back = float2x2(float2(dy.y, -dx.y), float2(-dy.x, dx.x)) / max(area, 1e-3) * sign(dx.x * dy.y - dx.y * dy.x);
        for (int k = 0; k < 2; k++) {
            float s = 34 * exp2(l0 + k); float2 q = p / s, c = floor(q), h2 = hash2D(c + l0 + k); float2 px = back * ((q - c - 0.25 - 0.5 * h2) * s);
            float bright = fract(h2.x * 91.7 + h2.y * 13.3); sparks += exp(-dot(px, px) * 0.9) * (0.15 + 3.4 * pow(bright, 5.0)) * min(s * s / max(area, 1e-3), 220.0) * 0.30 * (k ? size - l0 : 1 - size + l0);
        }
    }
    return tint * even * (mix(0.55 + sparks * 1.8, pool, near * 0.85) * 1.25) * (0.22 + 1.1 * saturate(albedo * 3));
}
/// Bare rock as a height field. x: height in metres, for relief. y: 0 in the cracks to 1 on the faces, for colour.
/// layered: 0 for upright cracks as in granite, 1 for flat beds as in sandstone. fp: metres of rock that one pixel covers.
static float2 rockKind(float3 p, bool layered, float fp, texture3d<float> noise) {
    const float size[5] = { 900, 340, 130, 48, 15 }, share[5] = { 0.18, 0.23, 0.24, 0.19, 0.16 }; float3 stretch = layered ? float3(0.22, 0.22, 1.15) : float3(1.0, 1.0, 0.45); float2 sum = 0;
    for (int k = 0; k < 5; k++) {
        float cell = size[k] / 14, seen = 1 - smoothstep(0.14, 0.48, fp / cell), v = 0.5; // each size of rock fades to its average before it gets too small to see
        if (seen > 0.01) {
            float2 q = noise.sample(wrapS, (k & 1 ? p.yxz : p) * stretch / size[k] + k * 0.37, level(max(0.0, log2(fp / size[k] * 96)))).ag;
            v = mix(0.5, saturate(layered ? 0.5 + (q.x - 0.5) * 1.1 + (0.62 - q.y) * 1.25 : 0.5 + (q.x - 0.5) * 0.9 + (0.62 - q.y) * 0.45), seen); // broken faces that meet in sharp edges
        }
        sum += float2(v * cell * 0.75, v) * share[k];
    }
    if (!layered) { // long upright cracks, here and there
        float seen = 1 - smoothstep(0.4, 1.6, fp); 
        if (seen > 0.01) {
            float2 q = noise.sample(wrapS, p * float3(1, 1, 0.13) / 420, level(max(0.0, log2(fp / 420 * 96)))).ab; float crack = (1 - smoothstep(0.0, 0.05, abs(q.x - 0.5))) * smoothstep(0.50, 0.66, q.y) * seen; sum -= crack * float2(0.35, 0.09);
        }
    }
    return float2(sum.x * 2.4, saturate((sum.y - 0.5) * 2.2 + 0.62));
}
/// Gullies and ribs running downhill, as water cuts them. down: the way down, longer the steeper. x: height, 1 on the ribs and -1 in the gullies; yz: its slope.
static float3 gullies(float2 p, float2 down, float cell) {
    float2 q = p / cell, i = floor(q), side = float2(-down.y, down.x) / max(length(down), 1e-4) * 5.4; float3 sum = 0; float all = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 o = i + float2(x, y); float3 h3 = fract(float3(o.xyx) * float3(0.1031, 0.1030, 0.0973)); h3 += dot(h3, h3.yzx + 33.33); float2 h = fract((h3.xx + h3.yz) * h3.zy);
        float2 v = q - o - 0.25 - 0.5 * h; float w = max(1 - dot(v, v) / 1.56, 0.0); w *= w; float a = dot(v, side) + h.x * 6.28;
        sum += float3(cos(a), -sin(a) * side) * w; all += w;
    }
    return sum / max(all, 1e-3);
}
static float2 rockAt(float3 p, float layered, float fp, texture3d<float> noise) {
    if (layered < 0.01 || layered > 0.99) return rockKind(p, layered > 0.5, fp, noise);
    return mix(rockKind(p, false, fp, noise), rockKind(p, true, fp, noise), layered);
}
static float4 ground(TerrainIO in, thread const TileU &t, constant Frame &f, texture2d<float> tex, texture2d<float> parent,
                          texture2d<float> lut, texture3d<float> noise, depth2d<float> shadow, depth2d<float> city, texture2d<float> mask, texture2d<float> street, depth2d<float> hills, texture2d<float> sea) {
    float3 albedo = tex.sample(tileS, in.uv).rgb, spot = cloudSpace(in.rel, f); float lack = 0, made = 0;
    if (t.size.y > 0) { // a coarse photo seen from close by: ragged edges in place of smooth blots, and texture at the sizes it cannot hold
        float fp = sqrt(max(length(dfdx(spot)), 0.01) * max(length(dfdy(spot)), 0.01)), g = t.size.y; lack = smoothstep(0.85, 0.22, fp / g);
        if (lack > 0.01) {
            float2 near_ = min(in.uv, 1 - in.uv); float edge = saturate(min(near_.x, near_.y) * t.size.x / (g * 4)); // squares meet unmoved at their edges
            float4 a = noise.sample(wrapS, spot / (g * 14)), b = noise.sample(wrapS, spot / (g * 4.3));
            float2 off = ((a.ga - 0.5) * 2.6 + (b.ag - 0.5) * 1.5) * g / t.size.x * edge * lack; albedo = tex.sample(tileS, in.uv + off).rgb;
            made = ((a.a - 0.5) * 0.55 + (b.a - 0.5) * 0.85 + (noise.sample(wrapS, spot / (g * 1.4)).a - 0.5) * 0.80 + (noise.sample(wrapS, spot / (g * 0.45)).a - 0.5) * 0.60) * lack * mix(0.12, 1.0, smoothstep(0.66, 0.88, dot(normalize(in.n), f.up.xyz))); // slopes get gullies instead, further down
        }
    }
    if (t.size.z > 0) { // refine: put back the crispness that resampling and distance take from the photo
        float reach = length(in.rel), keen = t.size.z * mix(0.45, 1.25, lack) * smoothstep(9000.0, 1200.0, reach);
        if (keen > 0.01) { float3 soft = tex.sample(tileS, in.uv, bias(1.7)).rgb, here = tex.sample(tileS, in.uv).rgb; albedo = max(albedo + clamp((here - soft) * keen, -0.12, 0.12), 0.0); }
        float fine = t.size.z * smoothstep(700.0, 60.0, reach) * smoothstep(0.80, 0.93, dot(normalize(in.n), f.up.xyz)); // grain of the ground itself, told apart by colour
        if (fine > 0.01) {
            float leaf = saturate((albedo.g - max(albedo.r, albedo.b)) * 22), earth = saturate((albedo.r - albedo.b) * 7) * (1 - leaf);
            float tuft = noise.sample(wrapS, spot / 1.7).a - 0.5, blade = noise.sample(wrapS, spot / 0.45).a - 0.5, grit = noise.sample(wrapS, spot / 0.9).g - 0.5;
            float furrow = noise.sample(wrapS, spot / float3(2.2, 14, 14)).a - 0.5;
            albedo *= 1 + fine * (leaf * (tuft * 0.55 + blade * 0.45) + earth * (furrow * 0.35 + grit * 0.25) + (1 - leaf - earth) * grit * 0.22);
        }
        // Where the photo is coarse, give the ground things to be made of at the sizes it cannot hold, lit from where the sun is.
        float wider = t.size.y > 0 ? smoothstep(2.6, 0.5, sqrt(max(length(dfdx(spot)), 0.01) * max(length(dfdy(spot)), 0.01)) / t.size.y) : 0.0; // these are bigger than the grain, so they carry further
        float between = t.size.z * wider * smoothstep(5000.0, 1500.0, reach) * smoothstep(0.80, 0.93, dot(normalize(in.n), f.up.xyz));
        if (between > 0.01) {
            float hi = max(albedo.r, max(albedo.g, albedo.b)), lo = min(albedo.r, min(albedo.g, albedo.b)), lum = dot(albedo, float3(0.3, 0.6, 0.1));
            float green = saturate((albedo.g - albedo.b) * 30) * saturate((albedo.g - albedo.r * 0.92) * 40);
            float woods = green * smoothstep(0.13, 0.055, lum), fields = (1 - woods) * saturate((hi - lo) / max(hi, 0.004) * 3) * smoothstep(0.03, 0.07, lum);
            float town = t.maskUV.w > 0.5 ? smoothstep(0.04, 0.22, street.sample(tileS, t.maskUV.xy + in.uv * t.maskUV.z, level(1.5)).r) : 0.0; // built-up land is where the map has streets
            woods *= 1 - town; fields *= 1 - town;
            float2 sun = float2(dot(f.sun.xyz, f.anchorEast.xyz), dot(f.sun.xyz, f.anchorNorth.xyz)); sun /= max(length(sun), 0.001);
            if (woods > 0.01) { // crowns of trees: rounded tops, their lit sides toward the sun and shade behind them
                float crown = noise.sample(wrapS, spot / 38).g, upsun = noise.sample(wrapS, (spot + float3(sun * 2.2, 0)) / 38).g, clump = noise.sample(wrapS, spot / 170).r;
                albedo *= 1 + between * woods * clamp((crown - 0.42) * 1.8 + (crown - upsun) * 4.0 + (clump - 0.5) * 1.0, -0.65, 0.85);
            }
            if (fields > 0.01) { // patches of longer and drier growth, and here and there a bush with its shadow
                float patch = noise.sample(wrapS, spot / 140).a - 0.5, tone = noise.sample(wrapS, spot / 55 + 0.31).b - 0.5;
                float bush = smoothstep(0.54, 0.70, noise.sample(wrapS, spot / 47).g) * smoothstep(0.52, 0.64, noise.sample(wrapS, spot / 310).a);
                float cast = smoothstep(0.54, 0.70, noise.sample(wrapS, (spot + float3(sun * 3.5, 0)) / 47).g) * smoothstep(0.52, 0.64, noise.sample(wrapS, spot / 310).a);
                albedo *= 1 + between * fields * clamp(patch * 0.8 + float3(tone * 0.3, 0.0, -tone * 0.2), -0.35, 0.4);
                float stripe = noise.sample(wrapS, float3(dot(spot.xy, float2(0.8, 0.6)) / 60, dot(spot.xy, float2(-0.6, 0.8)) / 900, 0.4)).a - 0.5; albedo *= 1 + between * fields * stripe * 0.35; // worked land runs in strips
                albedo = mix(albedo, albedo * float3(0.38, 0.52, 0.34), between * fields * bush); albedo *= 1 - 0.35 * between * fields * cast * (1 - bush);
            }
            if (town > 0.01) { // the photo's pale smears become separate roofs, yards and gardens
                float2 cell = float2(dot(spot.xy, float2(0.92, 0.39)) / 15, dot(spot.xy, float2(-0.39, 0.92)) / 12); cell.x += hash2D(float2(floor(cell.y), 7.0)).x; float2 which = hash2D(floor(cell)), in_ = fract(cell);
                float seen = town * between * smoothstep(0.8, 0.25, max(fwidth(cell.x), fwidth(cell.y)));
                float3 about = tex.sample(tileS, in.uv, bias(2.0)).rgb; about *= min(1.0, 0.22 / max(dot(about, float3(0.3, 0.6, 0.1)), 0.001));
                float roof = step(which.x, 0.62) * step(0.10, in_.x) * step(in_.x, 0.86) * step(0.12, in_.y) * step(in_.y, 0.80);
                float3 tile = which.y < 0.35 ? float3(1.75, 0.95, 0.72) : which.y < 0.62 ? float3(1.15, 1.17, 1.22) : which.y < 0.80 ? float3(2.1, 2.05, 1.95) : float3(0.62, 0.65, 0.72);
                float3 yard = about * (which.x > 0.80 ? float3(0.50, 0.72, 0.42) : float3(0.92, 0.92, 0.90)) * (0.85 + 0.3 * which.y);
                albedo = mix(albedo, mix(yard, about * tile, roof), seen * 0.9);
            }
        }
    }
    if (t.offset.w < 1) albedo = mix(parent.sample(tileS, t.parentUV.xy + in.uv * t.parentUV.zw).rgb, albedo, t.offset.w);
    float dist = length(in.rel); float3 d = in.rel / dist, n = normalize(in.n), up = f.up.xyz;
    float3 p = spot;
    { float hi = max(albedo.r, max(albedo.g, albedo.b)), lo = min(albedo.r, min(albedo.g, albedo.b)); albedo *= 1 + made * mix(0.35, 1.0, saturate((hi - lo) / max(hi, 0.004) * 2.5)); } // less on sand, snow and salt
    albedo = pow(albedo, 1.08); albedo = max(mix(float3(dot(albedo, float3(0.3, 0.6, 0.1))), albedo, 1.14), 0.0); // the photos are a little washed out
    float neon = max(albedo.g - max(albedo.r, albedo.b) * 1.45, 0.0); albedo += float3(0.30, -0.55, 0.06) * neon; // but some of them have grass greener than grass gets
    // Detail the photo cannot hold. Sampled at every size so it blends away with distance instead of shimmering.
    float d1 = noise.sample(wrapS, p / 90).a, d2 = noise.sample(wrapS, p / 21).a, d3 = noise.sample(wrapS, p / 5).a, steep = smoothstep(0.80, 0.58, dot(n, up));
    float3 wide = tex.sample(tileS, in.uv, level(clamp(tex.calculate_unclamped_lod(tileS, in.uv) + 3, 4.0, 6.0))).rgb, px = dfdx(p) * 0.45, py = dfdy(p) * 0.45; // px, py: how much ground one pixel covers
    float close = smoothstep(900.0, 80.0, dist), bumpy = 1;
    if (dist < 2600 && t.maskUV.w > 0.5) { // roads and squares are smooth: their dark patches are repairs, shade and tyre marks, not dips
        float m = mask.sample(tileS, t.maskUV.xy + in.uv * t.maskUV.z).b, hi = max(albedo.r, max(albedo.g, albedo.b)), lo = min(albedo.r, min(albedo.g, albedo.b));
        bumpy = 1 - 0.88 * smoothstep(0.55, 0.95, m) * smoothstep(0.55, 0.30, 1 - lo / max(hi, 0.004));
        bumpy *= 1 - 0.75 * smoothstep(0.40, 0.62, lo) * smoothstep(0.96, 0.99, dot(n, up)); // salt and level snow
    }
    albedo *= 1 + ((d1 - 0.5) * 0.35 + (d2 - 0.5) * 0.45 + (d3 - 0.5) * 0.5) * close * mix(0.35, 1.0, bumpy);
    float level_ = dot(n, up), hollow = 1;
    if (steep > 0.01 && f.mood.z < 0.5) albedo = mix(albedo, wide * (0.6 + 0.8 * d1), steep * 0.8); // the quick way
    else if (steep > 0.01) { // a photo from above smears down cliffs, so use its colour with real rock relief instead
        float fp = max(length(dfdx(p)), length(dfdy(p))), texel = t.size.x / tex.get_width(); // the same blur in metres on every tile, so their edges do not show
        float2 in_ = min(in.uv, 1 - in.uv); float most = log2(max(min(in_.x, in_.y) * tex.get_width() * 1.6, 3.0)); // a blur wider than the way to the edge would not match the next tile
        float3 mid = tex.sample(tileS, in.uv, level(clamp(log2(mix(1.5, 6.0, steep) / texel), 0.0, most))).rgb, broad = tex.sample(tileS, in.uv, level(clamp(log2(20 / texel), 0.0, min(most, 6.0)))).rgb, tone = mix(mid, broad, 0.45);
        float lum = dot(tone, float3(0.3, 0.6, 0.1)), layered = smoothstep(1.55, 1.95, broad.r / max(broad.b, 0.004)), leafy_ = smoothstep(1.10, 1.36, tone.g / max(max(tone.r, tone.b), 0.004)) * smoothstep(0.26, 0.13, lum); // grey stone with a green tinge is not leafy
        tone = mix(float3(lum) * float3(1.02, 1.0, 0.98), tone, smoothstep(0.025, 0.11, lum)); // the darkest clefts of a photo hold only stray colours
        float3 nl = float3(dot(n, f.anchorEast.xyz), dot(n, f.anchorNorth.xyz), level_), t1 = normalize(float3(-nl.y, nl.x, 0) + 1e-5), t2 = cross(nl, t1);
        float2 h0 = rockAt(p, layered, fp, noise); float e = max(fp, 0.35), hx = rockAt(p + t1 * e, layered, fp, noise).x, hy = rockAt(p + t2 * e, layered, fp, noise).x;
        float cliff = steep * smoothstep(30000.0, 14000.0, dist); cliff = smoothstep(0.12, 0.62, cliff + (h0.y - 0.62) * 0.5 * (1 - steep)); // cracks break up the edge between ground and rock
        float rock = cliff * (1 - 0.7 * leafy_), bed = noise.sample(wrapS, float3(p.xy / 5000, p.z / 420)).a - 0.5; float3 body = tone * (0.60 + 0.62 * h0.y) * (1 + bed * layered * float3(1.0, 1.25, 1.4));
        float bush = noise.sample(wrapS, p / 95).g, twig = noise.sample(wrapS, p / 30).g; // green ledges get clumps of bushes
        albedo = mix(albedo, mix(body, tone * clamp(0.50 + 0.70 * bush + 0.6 * (twig - 0.45), 0.4, 1.5), leafy_), cliff);
        float2 slope = clamp((float2(hx, hy) - h0.x) / e, -1.6, 1.6) * rock; float3 nr = normalize(nl - (t1 * slope.x + t2 * slope.y) * 0.75);
        n = f.anchorEast.xyz * nr.x + f.anchorNorth.xyz * nr.y + up * nr.z; hollow = mix(1.0, 0.45 + 0.70 * h0.y, rock);
    }
    float carved = smoothstep(0.90, 0.68, level_) * smoothstep(26000.0, 12000.0, dist);
    if (carved > 0.01 && f.mood.z > 0.5) { // water-cut slopes, and on them snow that lies in the gullies and slides off the ribs
        float fp = max(length(px), length(py)) / 0.45; float3 n0 = normalize(in.n); float2 down = float2(dot(n0, f.anchorEast.xyz), dot(n0, f.anchorNorth.xyz)), way = 0; float tall = 0;
        const float cells[4] = { 380, 125, 42, 14 }, share[4] = { 0.46, 0.34, 0.27, 0.20 }; float2 bend = float2(noise.sample(wrapS, p / 420).a, noise.sample(wrapS, p.yxz / 420).a) - 0.5; // no rib runs quite straight
        for (int k = 0; k < 4; k++) { float seen = 1 - smoothstep(0.05, 0.16, fp / cells[k]); if (seen < 0.01) continue; float3 g = gullies(p.xy + bend * min(cells[k] * 0.9, 110.0) + 71 * k, down - way * 0.05, cells[k]); tall += g.x * share[k] * seen; way += g.yz * share[k] * seen; }
        float leaf = smoothstep(1.10, 1.36, wide.g / max(max(wide.r, wide.b), 0.004)) * smoothstep(0.26, 0.13, dot(wide, float3(0.3, 0.6, 0.1))), bare = carved * (1 - 0.75 * leaf); way *= 0.32 * bare;
        n = normalize(n - f.anchorEast.xyz * way.x - f.anchorNorth.xyz * way.y);
        float lum = dot(wide, float3(0.3, 0.6, 0.1)), icy = smoothstep(0.34, 0.62, lum) * smoothstep(0.86, 0.98, wide.b / max(wide.r, 0.004)) * steep;
        albedo *= max(1 + tall * 0.46 * bare, 0.35); hollow *= 1 + min(tall, 0.0) * 0.35 * bare;
        if (icy > 0.01) { // the photo shows only that there is snow about; the shape of the rock decides where
            float drift = noise.sample(wrapS, p / float3(260, 260, 90)).a - 0.5; float holds = smoothstep(-0.14, 0.18, dot(n0, up) - 0.62 - tall * 0.22 + drift * 0.55 - (hollow - 0.85) * 0.10 + (lum - 0.5) * 0.8); float3 stone = float3(0.135, 0.128, 0.125) * (0.55 + 0.75 * hollow + 0.25 * tall);
            albedo = mix(albedo, mix(stone, float3(0.74, 0.78, 0.84), holds), icy * 0.9); hollow = mix(hollow, 1.0, holds * icy);
        }
    }
    float3 photo = albedo, kind = 0; float white = whiteAt(p.z + (d1 - 0.5) * 180, f), wet = f.land.x * (1 - white);
    if ((white > 0.01 || wet > 0.01) && t.maskUV.w > 0.5) kind = mask.sample(tileS, t.maskUV.xy + in.uv * t.maskUV.z).rgb;
    float hard = smoothstep(0.82, 1.0, kind.b) * smoothstep(0.30, 0.13, 1 - min(photo.r, min(photo.g, photo.b)) / max(max(photo.r, max(photo.g, photo.b)), 0.004)); // paved, not the grass beside it
    if (white > 0.01) { // thin on steep ground, trodden away on roads, and dark trees show through
        float lum = dot(photo, float3(0.3, 0.6, 0.1)), dark = smoothstep(0.075, 0.025, lum) * smoothstep(0.9, 1.1, photo.g / max(photo.b, 0.003)), patch = noise.sample(wrapS, p / 310).a;
        float lies = white * smoothstep(0.50, 0.76, level_ + (d2 - 0.5) * 0.22 + (patch - 0.5) * 0.2) * (1 - 0.60 * hard) * (1 - 0.55 * max(dark, kind.g * 0.6 * step(lum, 0.12)));
        albedo = mix(albedo, snowOver(albedo, saturate(lum * 3.2) * 0.7 + (d2 + d3 - 1) * 0.35 * close + (patch - 0.5) * 0.25 + 0.15), saturate(lies * 1.05)); hollow = mix(hollow, 1.0, lies * 0.7);
    }
    albedo *= 1 - wet * mix(0.30, 0.48, hard);
    float shade = min(planeShadow(in.rel, f, shadow), cloudShade(in.rel, f, noise) * hillShadow(in.rel, up, f, hills)) * mix(0.18, 1.0, cityShadow(in.rel, up, f, city)); // the photo has shadows of its own
    float flat = max(f.sunColor.w, 0.12), nl = max(dot(n, f.sun.xyz), 0.0);
    if (close > 0.01 || dist < 2600) { // light and dark in the photo stand in for small bumps: furrows, bushes, kerbs
        float2 step_ = max(1.0 / float2(tex.get_width()), max(abs(dfdx(in.uv)), abs(dfdy(in.uv)))); const float3 weigh = float3(0.3, 0.6, 0.1);
        float l0 = dot(tex.sample(tileS, in.uv).rgb, weigh), lx = dot(tex.sample(tileS, in.uv + float2(step_.x, 0)).rgb, weigh), ly = dot(tex.sample(tileS, in.uv - float2(0, step_.y)).rgb, weigh);
        float2 b = clamp((float2(lx, ly) - l0) / (l0 + 0.08), -0.5, 0.5) * 0.55 * smoothstep(2600.0, 900.0, dist) * (1 - steep); b = (b + float2(d2 - 0.5, d3 - 0.5) * 0.35 * close) * bumpy;
        n = normalize(n - f.east.xyz * b.x - f.north.xyz * b.y); nl = max(dot(n, f.sun.xyz), 0.0);
    }
    // The photo already contains its own shading, so relief lighting is only partly applied.
    float relief = mix(1.0, clamp(nl / flat, 0.0, 1.9), 0.42 + 0.22 * steep);
    float facing = saturate(dot(-d, f.sun.xyz)); // fields and woods are brightest with the sun behind you, as no shadows show
    float3 sunL = f.sunColor.rgb * relief * shade * (0.96 + 0.20 * facing * facing * facing), amb = sky(up, f, lut) * (0.82 + 0.26 * dot(n, up)) * hollow + (0.05 + 0.07 * (1 - shade)) * f.sunColor.rgb + flashOn(in.rel, f) * 0.35;
    // Satellite pictures have their shadows baked in far darker than the eye sees them, so the darkest ground is opened up.
    albedo *= 1 + 0.75 * smoothstep(0.085, 0.012, dot(albedo, float3(0.3, 0.6, 0.1)));
    // The pictures paint high snow and ice teal or deep blue, from haze and shadow. Bring it back to white with a little blue.
    { float lum = dot(albedo, float3(0.3, 0.6, 0.1)), cold = smoothstep(1.02, 1.28, albedo.b / max(albedo.r, 0.004)) * smoothstep(0.015, 0.11, lum) * smoothstep(1700.0, 2600.0, p.z); // shadowed snow is the darkest and bluest of all
      albedo = mix(albedo, min(lum * 1.08, 0.85) * float3(0.98, 1.0, 1.05), cold * 0.9); }
    float3 c = albedo * (sunL * 0.95 + amb); float mirror = 0; // mirror: how much of what is seen here is a reflection
    c += f.sunColor.rgb * shade * 0.05 * pow(1 - max(dot(up, -d), 0.0), 4.0) * pow(saturate(dot(reflect(d, up), f.sun.xyz)), 6.0) * smoothstep(0.9, 0.99, level_); // the sheen of ground seen towards a low sun
    if (wet > 0.01 && dist < 9000) { // roads, squares and flat ground shine at a low angle
        float nv = max(dot(up, -d), 0.02), lies = mix(0.12, 0.30 + 0.55 * (dist < 1200 ? puddles(p.xy, noise) * smoothstep(1200.0, 700.0, dist) : 0.0), hard);
        mirror = lies * wet * (0.03 + 0.97 * pow(1 - nv, 4.0)) * smoothstep(0.96, 0.995, level_) * smoothstep(9000.0, 4000.0, dist); c += sky(normalize(reflect(d, up) + up * 0.05), f, lut) * mirror;
    }
    float blue = smoothstep(-0.01, 0.03, max(photo.b, photo.g) - photo.r) * smoothstep(0.30, 0.16, dot(photo, float3(0.33)));
    float field = smoothstep(0.62, 0.82, photo.b / max(photo.g, 0.004)); // farmland below sea level is much greener than water
    float water = smoothstep(0.25, 0.9, in.water) * blue * max(field, saturate(in.water - 1)), shore = 0;
    if (t.maskUV.w > 0.5) { float2 q = t.maskUV.xy + in.uv * t.maskUV.z; water = smoothstep(0.35, 0.65, mask.sample(tileS, q).r); shore = saturate(1.6 - 1.7 * mask.sample(tileS, q, level(3.5)).r); }
    water *= smoothstep(0.945, 0.985, level_); // the map's shoreline can lie a little way up a steep bank
    if (water > 0.01) {
        // Mostly one deep colour, as the photos are a patchwork of days. Near the shore more of the real colour shows through.
        float tint = noise.sample(wrapS, float3(p.xy / 5200, 0.6)).b; float3 deep = float3(0.008, 0.040, 0.058) * (0.75 + 0.5 * tint);
        albedo = mix(deep, wide * 0.85, 0.10 + 0.55 * shore);
        float time = f.sun.w, calm = 1 / (1 + dist / 900);
        float3 q = p; float2 g = 0;
        // The same patch of sea at three sizes and angles, so that no repeat shows.
        const float turn[3] = { 0.0, 0.83, -0.52 }, size[3] = { 173, 611, 47 }, tall[3] = { 0.80, 0.26, 0.62 };
        for (int k = 0; k < 3; k++) {
            float2 a = float2(cos(turn[k]), sin(turn[k])), b = float2(-a.y, a.x), u = float2(dot(q.xy, a), dot(q.xy, b)) / size[k];
            float2 w = sea.sample(seaS, u, gradient2d(float2(dot(px.xy, a), dot(px.xy, b)) / size[k], float2(dot(py.xy, a), dot(py.xy, b)) / size[k])).xy; g += (a * w.x + b * w.y) * tall[k];
        }
        float gust = noise.sample(wrapS, float3(q.xy / 2600 + time * 0.0012, 0.2)).b; g *= (0.40 + 1.0 * gust) * (1 - 0.65 * shore) / (1 + dist / 3500); // smoother and rougher patches
        float3 wn = normalize(up + (f.anchorEast.xyz * g.x + f.anchorNorth.xyz * g.y)); // far waves blur together
        float nv = max(dot(wn, -d), 0.02), fr = 0.02 + 0.98 * pow(1 - nv, 5.0);
        float3 rf = reflect(d, wn); rf += up * 0.12 * saturate(dist / 5000); rf += up * max(0.0, 0.02 - dot(rf, up)); rf = normalize(rf);
        float3 half3 = normalize(f.sun.xyz - d); float rough = mix(700.0, 90.0, saturate(dist / 15000));
        float glint = pow(max(dot(wn, half3), 0.0), rough) * rough * 0.030;
        float3 w = albedo * (f.sunColor.rgb * shade + amb) * 0.8;
        fr = min(fr, 0.80); mirror = mix(mirror, fr, water);
        c = mix(c, mix(w, heaven(in.rel, rf, 0.85 * smoothstep(12000.0, 2500.0, dist), f, lut, noise), fr) + f.sunColor.rgb * glint * shade * (0.05 + fr), water);
        // White horses where the wind gusts, and surf breaking along the shore. Too small to see from far off.
        float see = smoothstep(9000.0, 1500.0, dist);
        if (see > 0.01) {
            float a = noise.sample(wrapS, float3(q.xy / 190 + time * 0.004, 0.7)).b, b = noise.sample(wrapS, float3(q.yx / 47 - time * 0.011, 0.35)).g;
            float caps = smoothstep(0.62, 0.78, a) * smoothstep(0.55, 0.75, b) * smoothstep(0.50, 0.80, gust);
            float surf = smoothstep(0.55, 0.95, shore) * smoothstep(0.40, 0.70, b + 0.18 * sin(shore * 22 - time * 1.3));
            c = mix(c, (f.sunColor.rgb * shade * 0.9 + amb) * 0.75, saturate(caps * 0.8 + surf * 0.7) * see * water);
        }
    }
    // By moonlight the land would be all but black from high up. Eyes used to the dark make out coasts, rivers and ranges, so it is lifted, more the higher you are.
    if (f.mood.x > 0.5) c *= 1.5 + 2.6 * smoothstep(1500.0, 11000.0, f.up.w);
    if (f.fx2.z > 0.01) {
        c += albedo * beam(in.rel, up, f);
        if (t.maskUV.w > 0.5) c += streetLight(street.sample(tileS, t.maskUV.xy + in.uv * t.maskUV.z).r, p.xy, albedo, dist, px.xy / 0.45, py.xy / 0.45) * (1 - water) * f.fx2.z * (1 + 3.5 * smoothstep(6000.0, 40000.0, dist)); // towns far off stand out
    }
    return float4(haze(c, d, dist, f, lut), mirror > 0.004 ? 1 - mirror * through(d, dist, f).g : 1);
}
fragment float4 terrainFS(TerrainIO in [[stage_in]], constant TileU &t [[buffer(1)]], constant Frame &f [[buffer(2)]], texture2d<float> tex [[texture(0)]], texture2d<float> parent [[texture(1)]],
                          texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]], depth2d<float> city [[texture(5)]], texture2d<float> mask [[texture(6)]], texture2d<float> street [[texture(7)]], depth2d<float> hills [[texture(8)]], texture2d<float> sea [[texture(9)]]) { TileU own = t; return ground(in, own, f, tex, parent, lut, noise, shadow, city, mask, street, hills, sea); }
fragment float4 terrainAllFS(TerrainIO in [[stage_in]], const device TileA *all [[buffer(0)]], constant Frame &f [[buffer(2)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]], depth2d<float> city [[texture(5)]], depth2d<float> hills [[texture(8)]], texture2d<float> sea [[texture(9)]]) {
    const device TileA &a = all[in.k]; TileU t = a.u; return ground(in, t, f, a.tex, a.parent, lut, noise, shadow, city, a.mask, a.street, hills, sea);
}

static float3 stars(float3 d, float fine) { // fine: how wide a pixel is, as an angle
    float3 sum = 0;
    for (int k = 0; k < 2; k++) {
        float n = k ? 160.0 : 60.0; float3 q = d * n, i = floor(q), h = hash3(i + 17.0 * k + 200), at = normalize(i + 0.25 + 0.5 * h), o = hash3(i.zxy + 31.0 * k + 300);
        if (o.x > (k ? 0.10 : 0.07)) continue;
        float r = length(d - at) / fine, bright = (k ? 0.10 : 0.35) * (0.3 + 3 * pow(o.y, 5.0));
        sum += bright * exp(-r * r * 0.9) * mix(float3(1, 0.82, 0.65), float3(0.75, 0.86, 1), o.z);
    }
    return sum;
}
fragment float4 backdropFS(Dome in [[stage_in]], constant Frame &f [[buffer(0)]], constant PhotoU &p [[buffer(1)]], texture2d<float> lut [[texture(0)]], texture2d<float> a_ [[texture(12)]], texture2d<float> b_ [[texture(13)]]) {
    float2 n = in.uv * float2(2, -2) + float2(-1, 1);
    float3 d = normalize(f.camDir.xyz + f.camRight.xyz * n.x + f.camUp.xyz * n.y);
    float3 c = sky(d, f, lut); if (p.a.z > 0) c = photoSky(d, c, in.mean, f, p, a_, b_, 0); float s = dot(d, f.sun.xyz);
    if (f.bolt.w > 0) { float b = length(f.bolt.xyz); c += float3(0.78, 0.86, 1.0) * f.bolt.w * (0.30 + 1.6 * pow(max(dot(d, f.bolt.xyz / b), 0.0), 8.0)) / (1 + b * b / 6.4e7); }
    if (f.mood.x > 0.5) {
        float up = dot(d, f.up.xyz), disc = smoothstep(0.99997, 0.999975, s); float3 t = normalize(cross(f.sun.xyz, f.up.xyz)); float2 m = float2(dot(d, t), dot(d, cross(t, f.sun.xyz))) * 900;
        float band = exp(-pow(dot(d, normalize(float3(0.46, -0.20, 0.86))) * 4.5, 2.0));  // the Milky Way
        float cloudy = valueNoise(d * 9 + 40, 512) * valueNoise(d * 23 + 90, 512);
        c += (stars(d, length(f.camRight.xyz) * 2 / f.size.x * 0.75) + float3(0.022, 0.023, 0.029) * band * saturate(cloudy * 2.8 - 0.12) * (1 - 0.75 * smoothstep(0.34, 0.62, valueNoise(d * 14 + 7, 512)) * exp(-pow(dot(d, normalize(float3(0.46, -0.20, 0.86))) * 13, 2.0)))) * smoothstep(0.0, 0.25, up) * (1 - disc) * (1 - 0.85 * f.fx2.w) * (1 - 0.6 * saturate(f.glowUp.x));
        c += float3(1.0, 0.96, 0.86) * disc * (0.75 + 0.5 * valueNoise(float3(m, 3.0) * 0.9 + 60, 512)) + float3(0.06, 0.07, 0.09) * pow(max(s, 0.0), 900.0);
        return float4(c, 1);
    }
    c += f.sunColor.rgb * (smoothstep(0.99995, 0.99998, s) * 60 + pow(max(s, 0.0), 1800.0) * 1.5) * smoothstep(-0.01, 0.01, dot(d, f.up.xyz));
    return float4(c, 1);
}

// ---- buildings ----------------------------------------------------------------
struct Edge { float x0, y0, x1, y1, base, top, along; uint tag; }; // tag: rgb565, seed << 16, has colour << 24, raised << 25, mast << 26
struct CityU { float4 offset, east, north, up, size; };             // offset.w = 0..1 while rising out of the ground
struct RoofV { float x, y, z; uint normal; };
static float3 cityPoint(float2 xy, float z, constant CityU &c) { return c.offset.xyz + c.east.xyz * xy.x + c.north.xyz * xy.y + c.up.xyz * (z - dot(xy, xy) / (2 * R) - (1 - c.offset.w) * 60); }
static float3 wallPoint(uint i, const device Edge *e, constant CityU &c) {
    const uint q[6] = { 0, 1, 3, 0, 3, 2 }; const device Edge &w = e[i / 6]; uint k = q[i % 6];
    return cityPoint(k & 1 ? float2(w.x1, w.y1) : float2(w.x0, w.y0), k & 2 ? w.top : w.base, c);
}
struct WallIO { float4 pos [[position]]; float3 rel; float2 wall, map; float3 n [[flat]]; float height [[flat]]; uint tag [[flat]]; };
static WallIO wallAt(uint i, const device Edge *e, constant CityU &c, constant Frame &f) {
    const uint q[6] = { 0, 1, 3, 0, 3, 2 }; const device Edge &w = e[i / 6]; uint k = q[i % 6]; float2 a = float2(w.x0, w.y0), b = float2(w.x1, w.y1), xy = k & 1 ? b : a, d = normalize(b - a);
    WallIO o; o.rel = wallPoint(i, e, c); o.pos = f.viewProj * float4(o.rel, 1); o.n = c.east.xyz * d.y - c.north.xyz * d.x; o.height = w.top - w.base; o.tag = w.tag;
    o.wall = float2(w.along + (k & 1 ? length(b - a) : 0), k & 2 ? 0 : o.height); // metres along, metres below the roof
    float2 in = xy - float2(d.y, -d.x) * 4; o.map = float2(in.x / c.size.x + 0.5, 0.5 - in.y / c.size.y);
    return o;
}
vertex WallIO wallVS(uint i [[vertex_id]], const device Edge *e [[buffer(0)]], constant CityU &c [[buffer(1)]], constant Frame &f [[buffer(2)]]) { return wallAt(i, e, c, f); }
vertex float4 wallShadowVS(uint i [[vertex_id]], const device Edge *e [[buffer(0)]], constant CityU &c [[buffer(1)]], constant float4x4 &m [[buffer(2)]]) { return m * float4(wallPoint(i, e, c), 1); }
struct RoofIO { float4 pos [[position]]; float3 rel, n; float2 map, at; float tall [[flat]]; float seed [[flat]]; };
static RoofIO roofAt(uint i, const device RoofV *v, constant CityU &c, constant Frame &f) {
    RoofV r = v[i]; float2 s = unpack_snorm4x8_to_float(r.normal).xy; RoofIO o; o.rel = cityPoint(float2(r.x, r.y), r.z, c);
    o.pos = f.viewProj * float4(o.rel, 1); o.n = c.east.xyz * s.x + c.north.xyz * s.y + c.up.xyz * sqrt(max(0.0, 1 - dot(s, s))); o.map = float2(r.x / c.size.x + 0.5, 0.5 - r.y / c.size.y);
    o.at = float2(r.x, r.y); o.tall = float(r.normal >> 16 & 255) * 2; o.seed = float(r.normal >> 24) / 255; return o;
}
vertex RoofIO roofVS(uint i [[vertex_id]], const device RoofV *v [[buffer(0)]], constant CityU &c [[buffer(1)]], constant Frame &f [[buffer(2)]]) { return roofAt(i, v, c, f); }
vertex float4 roofShadowVS(uint i [[vertex_id]], const device RoofV *v [[buffer(0)]], constant CityU &c [[buffer(1)]], constant float4x4 &m [[buffer(2)]]) { return m * float4(cityPoint(float2(v[i].x, v[i].y), v[i].z, c), 1); }

/// How much of a pixel of width w falls in the repeating band a..b. Exact, so far windows blend to an even tone instead of flickering.
static float band(float x, float a, float b, float w) {
    float2 q = float2(x - w * 0.5, x + w * 0.5), s = floor(q) * (b - a) + clamp(fract(q) - a, 0.0, b - a); return saturate((s.y - s.x) / w);
}
static float4 wallColour(WallIO in, constant Frame &f, texture2d<float> photo, texture2d<float> lut, texture3d<float> noise, depth2d<float> shadow, depth2d<float> city, depth2d<float> hills) {
    float dist = length(in.rel); float3 d = in.rel / dist, n = normalize(in.n), up = f.up.xyz;
    float seed = float(in.tag >> 16 & 255) / 255, s2 = fract(seed * 17.3), s3 = fract(seed * 91.7), H = in.height;
    bool glass = H > 90 ? seed > 0.35 : H > 40 ? seed > 0.72 : false;
    // Wall colour: the mapped colour if there is one, else a common facade colour tinted by the photo.
    float3 pic = photo.sample(tileS, in.map, level(max(0.0, log2(float(photo.get_width())) - 7))).rgb; float lum = max(dot(pic, float3(0.3, 0.6, 0.1)), 0.02);
    const float3 tones[6] = { float3(0.52, 0.48, 0.42), float3(0.42, 0.40, 0.38), float3(0.36, 0.22, 0.16), float3(0.60, 0.57, 0.52), float3(0.45, 0.36, 0.27), float3(0.33, 0.33, 0.34) };
    float3 base = mix(tones[int(s2 * 5.99)], mix(float3(1), clamp(pic / lum, 0.6, 1.5), 0.6) * 0.42, 0.45) * (0.85 + 0.3 * s3);
    if (glass) base = mix(base, float3(0.20, 0.23, 0.26), 0.6);
    if (in.tag >> 24 & 1) { float3 c = float3(in.tag >> 11 & 31, (in.tag >> 5 & 63) * 0.5, in.tag & 31) / 31; base = pow(c, 2.2) * 0.75 + 0.02; }
    float storey = glass ? 3.9 : 3.2, bay = glass ? 1.5 + 0.9 * s3 : 2.4 + 1.6 * s3; float2 cell = float2(in.wall.x / bay, in.wall.y / storey), w = max(fwidth(cell), 1e-4);
    bool blank = in.tag >> 26 & 1; float kind = fract(seed * 53.1), top = in.wall.y;
    bool balcony = !glass && !blank && H > 24 && kind > 0.62;
    // Glass walls, ribbon windows, tall strips, single windows or doors onto balconies, so neighbours differ.
    float2 m = glass ? float2(0.035, 0.12 + 0.12 * s2) : balcony ? float2(0.10, 0.10) : kind < 0.20 ? float2(0.03, 0.30) : kind < 0.38 && H > 20 ? float2(0.27, 0.07) : float2(0.24 - 0.06 * s2, 0.27);
    float edge = glass ? 1.0 : 1.5, below = smoothstep(edge - 0.1, edge + 0.1, top); // a solid band along the top
    float win = band(cell.x, m.x, 1 - m.x, w.x) * band(cell.y, m.y, 1 - m.y * 0.7, w.y) * below * (blank ? 0 : 1);
    float sharp = saturate(1.5 - max(w.x, w.y) * 2), each = fract(sin(dot(floor(cell), float2(12.99, 78.23)) + seed * 40) * 43758.5);
    float plant = 0; if (H > 75 && !blank) { float every = 17 + floor(s2 * 9); plant = band(cell.y / every, 0.93, 1.0, w.y / every); win *= 1 - plant; } // floors of machinery behind louvres
    float grime = noise.sample(wrapS, float3(in.wall / float2(24, 60), seed), level(0)).a, streak = noise.sample(wrapS, float3(in.wall.x / 9, top / 160, seed)).a; base *= (0.86 + 0.28 * grime) * (glass ? 1.0 : 0.88 + 0.24 * streak);
    base *= 1 - 0.55 * plant * (0.6 + 0.4 * band(top / 0.5, 0.0, 0.5, w.y * storey / 0.5));
    base *= 1 - 0.13 * band(cell.y, 0.0, 0.08, w.y) * (glass ? 0 : 1);                       // a line at each floor
    if (blank) base *= 1 - 0.25 * band(in.wall.x / 0.6, 0.0, 0.3, w.x * bay / 0.6) * step(H, 9.0);
    base *= 1 - 0.22 * f.land.x;
    float street = smoothstep(0.0, 26.0, H - 4 - top);                                        // less sky reaches down between buildings
    float nl = max(dot(n, f.sun.xyz), 0.0), sh = nl > 0 ? min(planeShadow(in.rel, f, shadow), cloudShade(in.rel, f, noise) * hillShadow(in.rel, up, f, hills)) * cityShadow(in.rel, n, f, city) : 0;
    // Windows sit back in the wall and balconies stick out of it, so the sun casts a shadow below each head and slab.
    float drop = clamp(max(f.sunColor.w, 0.0) / max(nl, 0.12), 0.0, 3.0), reach = (glass ? 0.05 : balcony ? 0.55 : 0.22) * drop / storey, headY = balcony ? 0.0 : m.y;
    float cast = band(cell.y, headY, min(headY + reach, 0.98), w.y) * (balcony ? 1.0 : win); 
    float3 skyUp = sky(up, f, lut), side = sky(normalize(n + up * 0.4), f, lut), amb = (skyUp * 0.4 + side * 0.35 + 0.13 * f.sunColor.rgb * max(f.sunColor.w, 0.15)) * mix(0.55, 1.0, street) + flashOn(in.rel, f) * 0.35, sunny = f.sunColor.rgb * nl * sh * (1 - cast * below);
    if (balcony) amb *= 1 - 0.35 * band(cell.y, 0.0, 0.45, w.y) * below;
    float3 c = base * (sunny + amb);
    // Reflections: each pane is set at its own slight angle, and other buildings hide the lowest part of the sky.
    float3 r = reflect(d, n), flatWay = normalize(cross(up, n)); float nv = max(dot(n, -d), 0.02), fr = (glass ? 0.44 + 0.18 * s2 : 0.17) + 0.7 * pow(1 - nv, 5.0);
    r = normalize(r + ((each - 0.5) * up + (fract(each * 37.7) - 0.5) * flatWay) * (glass ? 0.05 : 0.09) * sharp);
    float rise = dot(r, up), round_ = atan2(dot(r, f.north.xyz), dot(r, f.east.xyz)) * 9 + seed * 6 + in.wall.x * 0.012, i0 = floor(round_), tower = fract(sin(i0 * 12.7 + 4.1) * 4375.5), roofline = (0.05 + 0.30 * tower * tower) * saturate(H / 90) - top / 900;
    float hides = smoothstep(0.012, -0.012, rise - roofline) * (glass ? 0.85 : 0.6); r = normalize(r + up * max(0.0, 0.04 - rise));
    float3 mirror = mix(sky(r, f, lut) * 1.05, (amb * 0.30 + f.sunColor.rgb * 0.045) * (0.6 + 0.8 * tower), hides);
    float cloudy = f.cloud.w > 0.5 ? smoothstep(0.50, 0.72, noise.sample(wrapS, float3(r.x, r.y, 0) / max(rise + 0.25, 0.1) * 0.35 + seed * 0.1, level(1)).r) * (1 - hides) * smoothstep(0.0, 0.2, rise) : 0;
    mirror += cloudy * (f.sunColor.rgb * 0.16 + amb * 0.25);
    float3 pane = (glass ? base * 0.28 : float3(0.035, 0.04, 0.045)) * (sunny + amb) * (1 + (each - 0.5) * 0.7 * sharp) + mirror * fr * mix(0.55, 1.0, street);
    if (!glass) { // curtains and blinds in some rooms, and a bar down the middle of each window
        float blind = step(0.62, each) * band(cell.y, m.y, m.y + (1 - 1.7 * m.y) * fract(each * 19.3), w.y) * sharp; pane = mix(pane, float3(0.42, 0.40, 0.36) * (sunny + amb) * 0.6, blind * 0.75);
        pane = mix(pane, c * 0.8, band(cell.x, 0.485, 0.515, w.x) * 0.8);
    }
    float gl = max(dot(r, f.sun.xyz), 0.0); pane += f.sunColor.rgb * pow(gl, 900.0) * 14 * sh * fr;
    c = mix(c, pane, win);
    if (balcony) { // the slab's edge, and a rail or a sheet of glass in front of the lower part
        float slab = band(cell.y, 0.0, 0.07, w.y) * below, rail = band(cell.y, 0.66, 1.0, w.y) * below * band(cell.x / 2, 0.04, 0.96, w.x / 2); float3 lit = f.sunColor.rgb * nl * sh + amb;
        c = mix(c, s2 > 0.5 ? mix(c, mirror * 0.45 + base * 0.25 * lit, 0.55) : base * 1.08 * lit, rail); c = mix(c, base * 1.18 * lit, slab);
    }
    if (f.fx2.z > 0.01) { float3 dark = c; // lit rooms, more of them in offices, and the glow of the street on the lowest floors
        float share = glass ? 0.34 + 0.25 * s2 : 0.20 + 0.22 * s3, floorOn = step(fract(sin(floor(cell.y) * 7.13 + seed * 91) * 4375.5), 0.16) * (glass ? 1.0 : 0.0);
        // From further off, groups of windows stand in for single ones, so towers sparkle instead of turning an even grey.
        float size = log2(max(max(w.x, w.y) * 1.6, 1.0)), l0 = floor(size); float2 g = floor(in.wall / float2(bay, storey)); float2 c0 = floor(g / exp2(l0)), c1 = floor(g / exp2(l0 + 1));
        float h0 = fract(sin(dot(c0, float2(12.99, 78.23)) + seed * 40 + l0) * 43758.5), h1 = fract(sin(dot(c1, float2(12.99, 78.23)) + seed * 40 + l0 + 1) * 43758.5), group = mix(h0, h1, size - l0);
        float busy = share * mix(0.45, 1.25, s2), far = busy * (0.10 + 3.2 * pow(group, 4.0));
        float on = mix(far, max(step(each, busy), floorOn * 0.9), sharp), tone = fract(each * 57.3);
        float3 room = mix(mix(float3(1.0, 0.62, 0.28), float3(1.0, 0.83, 0.60), tone), float3(0.80, 0.92, 1.0), glass ? step(0.7, s3) * 0.8 : 0.0);
        c += room * win * on * (0.35 + 0.65 * mix(0.5, fract(each * 131.7), sharp)) * 1.05;
        c += base * float3(1.0, 0.62, 0.30) * 0.5 * exp(-max(H - 4 - in.wall.y, 0.0) / 9) + base * beam(in.rel, n, f);
        if (H > 140) c += float3(1, 0.05, 0.03) * 3 * step(in.wall.y, 1.2) * step(0.93, fract(in.wall.x / 24)); // warning lights for aircraft
        c = mix(dark, c, f.fx2.z);
    }
    float shows = f.extra.w * win * fr * mix(0.55, 1.0, street) * (glass ? 1.0 : 0.6) * smoothstep(5000.0, 2500.0, dist); // above 1: an upright mirror
    return float4(haze(c, d, dist, f, lut), 1 + min(shows, 0.8) * through(d, dist, f).g);
}
// ---- runways and taxiways, laid over the photo ------------------------------------
struct StripV { float x, y, z, across, along, length, half_, kind; };
struct StripIO { float4 pos [[position]]; float3 rel; float2 at, map; float length [[flat]]; float half_ [[flat]]; float kind [[flat]]; };
vertex StripIO stripVS(uint i [[vertex_id]], const device StripV *v [[buffer(0)]], constant CityU &c [[buffer(1)]], constant Frame &f [[buffer(2)]]) {
    StripV s = v[i]; StripIO o; o.rel = cityPoint(float2(s.x, s.y), s.z, c); o.pos = f.viewProj * float4(o.rel, 1); o.pos.z *= s.kind > 0.5 ? 1.010 : 1.006; // drawn just in front of the ground
    o.at = float2(s.across, s.along); o.map = float2(s.x, s.y); o.length = s.length; o.half_ = s.half_; o.kind = s.kind; return o;
}
static float line(float x, float centre, float half_, float w) { return saturate((half_ - abs(x - centre)) / max(w, 1e-3) + 0.5) * min(1.0, 2 * half_ / max(w, 1e-3)); }
fragment float4 stripFS(StripIO in [[stage_in]], constant Frame &f [[buffer(2)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]], depth2d<float> city [[texture(5)]], depth2d<float> hills [[texture(8)]]) {
    float dist = length(in.rel); float3 d = in.rel / dist, up = f.up.xyz; float x = in.at.x, y = in.at.y; float2 w = fwidth(in.at);
    float a = noise.sample(wrapS, float3(in.map / 130, 0.2)).a, b = noise.sample(wrapS, float3(in.map / 14, 0.5)).a, g = noise.sample(wrapS, float3(in.map / 2.2, 0.7)).a;
    float3 c = float3(0.105, 0.105, 0.108) * (0.72 + 0.3 * a + 0.25 * b + 0.3 * g); float paint = 0, yellow = 0;
    if (in.kind > 0.5) {
        float ends = min(y, in.length - y);
        c *= 1 - 0.45 * smoothstep(9.0, 2.0, abs(x)) * smoothstep(90.0, 260.0, ends) * smoothstep(1100.0, 500.0, ends) * step(ends, 9000.0); // tyre marks
        c *= 1 - 0.18 * line(fract(x / 7.5 + 0.5) * 7.5, 3.75, 0.06, w.x) ;                                     // paving joints
        paint = max(line(abs(x), in.half_ - 1.4, 0.45, w.x), line(x, 0, 0.45, w.x) * band(y / 50, 0.0, 0.6, max(w.y / 50, 1e-4)) * step(60.0, ends));
        float bars = band((abs(x) - 1.5) / 3.4, 0.0, 0.53, max(w.x / 3.4, 1e-4)) * step(1.5, abs(x)) * step(abs(x), in.half_ - 3);
        paint = max(paint, bars * smoothstep(0.0, w.y + 0.1, ends - 6) * smoothstep(0.0, w.y + 0.1, 36 - ends));                        // threshold
        if (in.half_ > 20) paint = max(paint, line(abs(x), 9, 3, w.x) * smoothstep(0.0, w.y + 0.1, ends - 300) * smoothstep(0.0, w.y + 0.1, 345 - ends)); // aiming point
    } else yellow = line(x, 0, 0.15, w.x);
    float white = whiteAt(cloudSpace(in.rel, f).z, f), wet = f.land.x * (1 - white), pool = 0;
    if (white > 0.01) { // swept, but snow blows back over it in streaks and lies along the edges
        float blown = noise.sample(wrapS, float3(in.at / float2(34, 260), 0.4)).b * 0.6 + noise.sample(wrapS, float3(in.at / float2(26, 170), 0.8)).a * 0.4, edge = smoothstep(0.55, 1.0, abs(x) / max(in.half_, 1.0));
        c = mix(c, snowOver(c, 0.55 + 0.5 * (g - 0.5)), white * saturate(smoothstep(0.46, 0.72, blown + edge * 0.24) * 0.70 + edge * 0.30 + 0.12));
    }
    if (wet > 0.01) { pool = puddles(in.map, noise) * smoothstep(0.35, 0.8, f.land.x); c *= 1 - wet * (0.42 + 0.25 * pool); }
    float worn = (0.65 + 0.35 * b) * (1 - 0.6 * white); c = mix(c, float3(0.62), paint * worn); c = mix(c, float3(0.55, 0.36, 0.03), yellow * worn);
    float sh = min(planeShadow(in.rel, f, shadow), cloudShade(in.rel, f, noise) * hillShadow(in.rel, up, f, hills)) * mix(0.12, 1.0, cityShadow(in.rel, up, f, city));
    c *= f.sunColor.rgb * sh * 0.95 + sky(up, f, lut) * 0.8 + 0.05 * f.sunColor.rgb + flashOn(in.rel, f) * 0.35;
    if (f.fx2.z > 0.01) c += (paint > 0.3 ? 0.6 : 0.10) * beam(in.rel, up, f);
    float nv = max(dot(up, -d), 0.02), mirror = 0.35 * pow(1 - nv, 5.0) * (1 - wet); c += sky(normalize(reflect(d, up) + up * 0.06), f, lut) * mirror; mirror *= 0.4;
    if (wet > 0.01) { // a film of water all over, and puddles that mirror the sky with rings from the drops
        float2 cell = in.map / 0.45, i = floor(cell), o = cell - i - 0.5; float h = fract(sin(dot(i, float2(12.99, 78.23))) * 43758.5), age = fract(f.rain.z * 1.6 + h * 9), r = length(o), ring = sin((r - age * 0.5) * 40) * smoothstep(0.10, 0.0, abs(r - age * 0.5)) * (1 - age) * f.rain.x * smoothstep(60.0, 15.0, dist);
        float3 m = normalize(up + (f.east.xyz * o.x + f.north.xyz * o.y) / max(r, 0.01) * ring * 0.25 + f.east.xyz * (g - 0.5) * 0.10 * (1 - pool)); float fr = 0.03 + 0.97 * pow(1 - max(dot(m, -d), 0.02), 5.0);
        float k = wet * fr * mix(0.45, 0.95, pool); c += heaven(in.rel, normalize(reflect(d, m) + up * 0.04), pool, f, lut, noise) * k; mirror += k;
    }
    return float4(haze(c, d, dist, f, lut), 1 - saturate(mirror) * through(d, dist, f).g);
}

// ---- trees --------------------------------------------------------------------------
// Every possible tree is a point on a jittered grid. The photo and the map decide which ones really stand there.
struct TreeU { float4 cell, look, eye; }; // cell: first column, first row, step, detail. look: range, latitude, photo width, spacing. eye: the camera, for shadows
struct TreeIO { float4 pos [[position]]; float3 rel, n, face; float3 color [[flat]]; float3 leaf; float high; };
constant bool leafy [[function_constant(0)]]; // ragged edges up close
static float2 hash2(float2 p) { float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973)); q += dot(q, q.yzx + 33.33); return fract((q.xx + q.yz) * q.zy); }
struct Tree { bool here, pine, wood; float2 g, h; float3 base, photo; float tall, wide, lum, stand; };
/// Changes smoothly over several trees, so that woods grow in stands of different heights with gaps between.
static float stands(float2 p) { float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f); return mix(mix(hash2(i).x, hash2(i + float2(1, 0)).x, f.x), mix(hash2(i + float2(0, 1)).x, hash2(i + 1).x, f.x), f.y); }
static Tree findTree(uint k, constant CityU &c, TreeU t, float3 eye, texture2d<float> photo, texture2d<float> mask, texture2d<float, access::read> heights) {
    Tree r; r.here = false;
    float step = t.cell.z; float2 g = t.cell.xy + float2(k % 16, k / 16), h = hash2(g + 0.5), h2 = hash2(g.yx + 91.7), uv = (g + 0.08 + 0.84 * h) / 256;
    float3 m = mask.sample(smoothS, uv, level(0)).rgb;
    if (m.r > 0.2 || m.b > 0.35) return r;
    float3 a = photo.sample(smoothS, uv, level(max(0.0, log2(t.look.z / 512)))).rgb; float lum = dot(a, float3(0.3, 0.6, 0.1)); bool wood = m.g > 0.8;
    float green = a.g / max(max(a.r, a.b * 1.12), 0.002), limit = wood ? 0.20 : 0.030 + 0.075 * m.g; // dark green in the photo means leaves
    if (lum > limit || green < (wood ? 0.80 : 1.03) || (!wood && h2.x > 0.35 + m.g)) return r;
    float stand = stands(g / 6.0) * 0.7 + stands(g / 2.3 + 17.0) * 0.3;
    if (stand < 0.30 && hash2(g + 41.3).x < 0.8) return r; // a clearing
    float2 q = clamp(uv * 256 - 0.5, 0.0, 254.99); uint2 b = uint2(q); q -= float2(b);
    float z = mix(mix(heights.read(b).r, heights.read(b + uint2(1, 0)).r, q.x), mix(heights.read(b + uint2(0, 1)).r, heights.read(b + 1).r, q.x), q.y);
    r.base = cityPoint(float2((uv.x - 0.5) * c.size.x, (0.5 - uv.y) * c.size.y), max(z, 0.0), c);
    float grow = smoothstep(t.look.x, t.look.x * 0.8, length(r.base - eye)); if (grow <= 0) return r;
    r.pine = h2.y < smoothstep(38.0, 58.0, t.look.y) * 0.75 + smoothstep(900.0, 1900.0, z) * 0.9;
    r.tall = (wood ? 7 + 10 * h2.x : 4 + 7 * h2.x) * mix(0.55, 1.4, smoothstep(0.2, 0.8, stand)) * grow * (step > 1 ? 1.2 : 1.0) * (r.pine ? 1.25 : 1.0); r.wide = r.tall * (r.pine ? 0.21 : 0.30 + 0.16 * h.y) * (step > 1 ? 1.4 : 1.0);
    r.here = true; r.wood = wood; r.g = g; r.h = h; r.photo = a; r.lum = lum; r.stand = stand; return r;
}
/// Lists where trees really grow in each of a tile's 256 squares, once per tile. Every second one each way comes first, for the thinner woods far away.
kernel void treeCS(uint cell [[thread_position_in_grid]], device uchar *list [[buffer(0)]], device uint2 *counts [[buffer(1)]], constant CityU &c [[buffer(2)]], constant TreeU &from [[buffer(3)]],
                   texture2d<float> photo [[texture(0)]], texture2d<float> mask [[texture(1)]], texture2d<float, access::read> heights [[texture(2)]]) {
    TreeU t = from; t.cell = float4(float(cell % 16) * 16, float(cell / 16) * 16, 1, 0); uint n = 0, thin = 0;
    for (uint pass = 0; pass < 2; pass++) {
        for (uint k = 0; k < 256; k++) { if (((k & 1) == 0 && (k / 16 & 1) == 0) == (pass == 0) && findTree(k, c, t, float3(0), photo, mask, heights).here) list[cell * 256 + n++] = uchar(k); }
        if (pass == 0) thin = n;
    }
    counts[cell] = uint2(thin, n);
}
vertex TreeIO treeVS(uint i [[vertex_id]], uint k [[instance_id]], constant CityU &c [[buffer(1)]], constant Frame &f [[buffer(2)]], constant TreeU &t [[buffer(3)]], const device uchar *list [[buffer(4)]],
                     texture2d<float> photo [[texture(0)]], texture2d<float> mask [[texture(1)]], texture2d<float, access::read> heights [[texture(2)]]) {
    TreeIO o; o.pos = float4(0, 0, -1, 1); o.rel = 0; o.n = 0; o.face = 0; o.color = 0; o.leaf = 0; o.high = 0; // off screen unless a tree grows here
    Tree r = findTree(list[k], c, t, float3(0), photo, mask, heights); if (!r.here) return o;
    // Broadleaf crowns are a few merged clumps, pines are tiers of drooping branches.
    const uint segs[3] = { 12, 8, 5 }, rows[3] = { 7, 4, 3 }; uint lod = uint(t.cell.w), S = segs[lod], N = rows[lod], quad = i / 6; float tall = r.tall, wide = r.wide; float2 h = r.h; bool pine = r.pine;
    const uint2 corner[6] = { uint2(0, 0), uint2(1, 0), uint2(1, 1), uint2(0, 0), uint2(1, 1), uint2(0, 1) };
    float3 bark = float3(0.055, 0.040, 0.028);
    if (quad >= S * N) { // trunk
        uint2 v = uint2(quad - S * N, 0) + corner[i % 6]; float a = float(v.x % 5) / 5 * 2 * PI; float2 out = float2(cos(a), sin(a)); float w = tall * (v.y ? 0.018 : 0.028);
        o.rel = r.base + (c.east.xyz * out.x + c.north.xyz * out.y) * w + c.up.xyz * (v.y ? tall * 0.45 : -1.0); o.n = c.east.xyz * out.x + c.north.xyz * out.y; o.face = -normalize(o.rel); o.color = bark; o.leaf = float3(out * w, v.y * 4) + h.xyx * 30; o.high = 0.8; o.pos = f.viewProj * float4(o.rel, 1); return o;
    }
    uint2 v = uint2(quad % S, quad / S) + corner[i % 6];
    float ang = (float(v.x) / S + h.y) * 2 * PI, y = float(v.y) / N, spike = hash2(float2(v.x % S, v.y) + r.g).x, rad_, low = pine ? 0.10 : 0.20, lift = 0, round_ = PI * (0.12 + 0.88 * y), rise = y; float2 lean = 0;
    if (pine) { rad_ = (1 - y * 0.97) * (0.75 + 0.35 * spike) * (v.y & 1 ? 0.62 : 1.12); lift = v.y & 1 ? 0.03 : -0.03; }
    else {
        float clump = 0.5 + 0.5 * sin(ang * 2 + h.x * 6 + y * 3) * sin(ang * 3 - h.y * 9 + y * 5); // lobes that shift with height
        rad_ = pow(max(sin(round_), 0.0), 0.8) * (0.62 + 0.45 * clump + 0.55 * (spike - 0.5)); lean = (h - 0.5) * 0.35 * y; lift = 0.07 * (clump - 0.5) * sin(PI * y);
        rise = (0.93 - cos(round_)) / 1.93; // rings close up towards the top, so the crown is a dome and not a cone
    }
    if (v.y == N) rad_ = 0;
    float2 out = float2(cos(ang), sin(ang)); float high = low + (1 - low) * rise + lift; float2 flat = out * rad_ + lean;
    o.rel = r.base + (c.east.xyz * flat.x + c.north.xyz * flat.y) * wide + c.up.xyz * (high * tall - (lod == 0 ? 0.0 : 0.6));
    float3 nl = pine ? float3(out, 0.45) : float3(out * sin(round_), -cos(round_) + 0.25);
    o.n = normalize(c.east.xyz * nl.x + c.north.xyz * nl.y + c.up.xyz * nl.z); o.face = o.n; o.pos = f.viewProj * float4(o.rel, 1);
    float3 leaf = pine ? float3(0.028, 0.050, 0.026) : float3(0.040, 0.066, 0.020);
    float dry = smoothstep(0.35, 0.75, stands(r.g / 9.0 + 53.0));
    o.color = mix(r.photo * clamp(0.06 / max(r.lum, 0.004), 0.75, 1.5), leaf, 0.22) * (0.78 + 0.5 * h.x) * mix(float3(0.9, 1.0, 1.02), float3(1.18, 1.05, 0.82), dry * 0.7 + 0.3 * h.y); // each takes its colour from the ground it stands on
    o.leaf = float3(flat * wide, high * tall) + h.xyx * 40; o.high = rise; return o;
}
/// A disc facing the sun through the middle of each tree. Its near side stays lit and its far side falls into shade.
vertex float4 treeShadowVS(uint i [[vertex_id]], uint k [[instance_id]], constant CityU &c [[buffer(1)]], constant float4x4 &m [[buffer(2)]], constant TreeU &t [[buffer(3)]], constant float4 &sun [[buffer(4)]], const device uchar *list [[buffer(5)]],
                     texture2d<float> photo [[texture(0)]], texture2d<float> mask [[texture(1)]], texture2d<float, access::read> heights [[texture(2)]]) {
    Tree r = findTree(list[k], c, t, t.eye.xyz, photo, mask, heights); if (!r.here) return float4(9, 9, 0, 1);
    float3 up = c.up.xyz, side = normalize(cross(up, sun.xyz)), top = cross(sun.xyz, side); float el = saturate(dot(up, sun.xyz));
    uint j = i % 3 == 0 ? 0 : i / 3 + (i % 3 == 1 ? 0 : 1); float a = float(j) / 8 * 2 * PI, lump = 0.8 + 0.35 * hash2(r.g + j).x, tallness = length(float2(r.wide * el, r.tall * 0.42 * sqrt(1 - el * el)));
    float2 p = float2(cos(a) * r.wide * (r.pine ? 0.75 : 0.95) * (r.pine && sin(a) > 0.1 ? 0.55 : 1.0), sin(a) * tallness) * lump;
    if (i % 3 == 0) p = 0;
    return m * float4(r.base + up * r.tall * 0.58 + side * p.x + top * p.y, 1);
}
fragment float4 treeFS(TreeIO in [[stage_in]], constant Frame &f [[buffer(2)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]], depth2d<float> city [[texture(5)]], depth2d<float> hills [[texture(8)]]) {
    float dist = length(in.rel); float3 d = in.rel / dist, up = f.up.xyz; float a = noise.sample(wrapS, in.leaf / 13).g, b = noise.sample(wrapS, in.leaf / 4.5).g, fine = noise.sample(wrapS, in.leaf / 2.0).a, alpha = 1;
    if (leafy) { // cut the outline into leaves
        float edge = abs(dot(normalize(in.face), d)), hole = edge * 1.7 + (b - 0.45) * 1.8 + (fine - 0.5) * 2.2 - 0.42; alpha = saturate(hole / max(fwidth(hole), 0.25) + 0.5); alpha = mix(1.0, alpha, smoothstep(700.0, 350.0, dist));
        if (alpha < 0.05) discard_fragment();
    }
    float3 n = normalize(normalize(in.n) + (f.anchorEast.xyz * (a - 0.5) + f.anchorNorth.xyz * (fine - 0.5) + up * (b - 0.4)) * 1.3);
    float nl = saturate((dot(n, f.sun.xyz) + 0.25) / 1.25), sh = min(planeShadow(in.rel, f, shadow), cloudShade(in.rel, f, noise) * hillShadow(in.rel, up, f, hills)) * mix(0.3, 1.0, cityShadow(in.rel, up, f, city)); // sunlight filters through leaves
    float through = pow(saturate(dot(d, f.sun.xyz)), 3.0) * 0.9, deep = mix(0.35, 1.0, in.high) * (0.35 + 0.95 * b + 0.35 * (fine - 0.5));
    float white = whiteAt(cloudSpace(in.rel, f).z, f) * smoothstep(0.15, 0.75, dot(normalize(in.n), up) + (b - 0.45) * 0.9) * 0.85;
    float3 lit = f.sunColor.rgb * (nl * 1.15 + through) * sh + sky(up, f, lut) * (1.25 + 0.40 * dot(n, up)) + flashOn(in.rel, f) * 0.4;
    float3 c = mix(in.color * 1.45 * deep * (1 - 0.25 * f.land.x), float3(0.62, 0.66, 0.72) * (0.7 + 0.3 * in.high), white) * lit;
    return float4(haze(c, d, dist, f, lut), alpha);
}

static float4 roofColour(RoofIO in, constant Frame &f, texture2d<float> photo, texture2d<float> lut, texture3d<float> noise, depth2d<float> shadow, depth2d<float> city, depth2d<float> hills) {
    float dist = length(in.rel); float3 d = in.rel / dist, n = normalize(in.n), up = f.up.xyz, albedo = photo.sample(tileS, in.map).rgb;
    // Tall buildings lean in the photo, so the street often lands on their roofs. Those get plain roofing instead, as do flat roofs that look like grass.
    float level_ = smoothstep(0.96, 0.995, dot(n, up)), lum = dot(albedo, float3(0.3, 0.6, 0.1)), grass = smoothstep(1.05, 1.3, albedo.g / max(max(albedo.r, albedo.b), 0.004)) * smoothstep(5.0, 9.0, in.tall), plain = level_ * max(smoothstep(16.0, 40.0, in.tall) * 0.92, grass * 0.85);
    if (plain > 0.01) {
        float felt = noise.sample(wrapS, float3(in.at / 60, in.seed)).a, grit = noise.sample(wrapS, float3(in.at / 9, 0.3)).a; float2 q = in.at / 4.0, w = max(fwidth(q), 1e-3); float seam = max(band(q.x, 0.0, 0.03, w.x), band(q.y, 0.0, 0.03, w.y));
        float3 tone = mix(float3(0.20, 0.20, 0.205), float3(0.44, 0.42, 0.39), fract(in.seed * 7.7)) * (0.70 + 0.35 * felt + 0.28 * grit) * (1 - 0.3 * seam); albedo = mix(albedo, tone * mix(1.0, clamp(lum / 0.25, 0.6, 1.4), 0.35), plain);
    }
    { // Photos show pale roofs as pure white, and a whole town of them looks like snow. Most real ones are weathered grey or tan, and only a few are that bright.
        float l = dot(albedo, float3(0.3, 0.6, 0.1)), over = max(l - 0.20, 0.0), kind = fract(in.seed * 5.3), keep = kind > 0.90 ? 0.62 : mix(0.20, 0.42, kind);
        if (over > 0) { float dirt = noise.sample(wrapS, float3(in.at / 38, in.seed)).a - 0.5, pale = smoothstep(0.20, 0.50, l); albedo *= (0.20 + over * keep) / l * (1 + 0.45 * dirt * pale) * mix(float3(1), mix(float3(0.98, 1.0, 1.02), float3(1.07, 1.0, 0.89), fract(in.seed * 11.9)), pale); }
    }
    float white = whiteAt(cloudSpace(in.rel, f).z, f) * smoothstep(0.55, 0.85, dot(n, up)), wet = f.land.x * (1 - white);
    if (white > 0.01) albedo = mix(albedo, snowOver(albedo, 0.5 + 0.6 * (noise.sample(wrapS, float3(in.at / 23, in.seed)).a - 0.5)), white * 0.92);
    albedo *= 1 - 0.30 * wet;
    float nl = max(dot(n, f.sun.xyz), 0.0), flat = max(f.sunColor.w, 0.12), relief = mix(1.0, clamp(nl / flat, 0.0, 1.9), 0.75);
    float sh = min(planeShadow(in.rel, f, shadow), cloudShade(in.rel, f, noise) * hillShadow(in.rel, up, f, hills)) * mix(0.12, 1.0, cityShadow(in.rel, n, f, city));
    float3 c = albedo * (f.sunColor.rgb * relief * sh * 0.95 + sky(up, f, lut) * 0.8 + 0.05 * f.sunColor.rgb + flashOn(in.rel, f) * 0.35);
    if (wet > 0.01) c += sky(normalize(reflect(d, n) + up * 0.05), f, lut) * wet * 0.35 * (0.03 + 0.97 * pow(1 - max(dot(n, -d), 0.02), 4.0));
    return float4(haze(c, d, dist, f, lut), 1);
}
fragment float4 wallFS(WallIO in [[stage_in]], constant Frame &f [[buffer(2)]], texture2d<float> photo [[texture(0)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]], depth2d<float> city [[texture(5)]], depth2d<float> hills [[texture(8)]]) { return wallColour(in, f, photo, lut, noise, shadow, city, hills); }
fragment float4 roofFS(RoofIO in [[stage_in]], constant Frame &f [[buffer(2)]], texture2d<float> photo [[texture(0)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]], depth2d<float> city [[texture(5)]], depth2d<float> hills [[texture(8)]]) { return roofColour(in, f, photo, lut, noise, shadow, city, hills); }
/// Walls and roofs of a whole square together: the top bit of the index says which.
struct BlockIO { float4 pos [[position]]; float3 rel, n; float2 a, map; float x [[flat]]; float y [[flat]]; uint tag [[flat]]; uint wall [[flat]]; };
vertex BlockIO blockVS(uint i [[vertex_id]], const device Edge *e [[buffer(0)]], constant CityU &c [[buffer(1)]], constant Frame &f [[buffer(2)]], const device RoofV *v [[buffer(3)]]) {
    BlockIO o;
    if (i >> 31) { WallIO w = wallAt(i & 0x7fffffff, e, c, f); o.pos = w.pos; o.rel = w.rel; o.n = w.n; o.a = w.wall; o.map = w.map; o.x = w.height; o.y = 0; o.tag = w.tag; o.wall = 1; }
    else { RoofIO w = roofAt(i, v, c, f); o.pos = w.pos; o.rel = w.rel; o.n = w.n; o.a = w.at; o.map = w.map; o.x = w.tall; o.y = w.seed; o.tag = 0; o.wall = 0; }
    return o;
}
fragment float4 blockFS(BlockIO in [[stage_in]], constant Frame &f [[buffer(2)]], texture2d<float> photo [[texture(0)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]], depth2d<float> city [[texture(5)]], depth2d<float> hills [[texture(8)]]) {
    if (in.wall) { WallIO w; w.pos = in.pos; w.rel = in.rel; w.n = in.n; w.wall = in.a; w.map = in.map; w.height = in.x; w.tag = in.tag; return wallColour(w, f, photo, lut, noise, shadow, city, hills); }
    RoofIO q; q.pos = in.pos; q.rel = in.rel; q.n = in.n; q.at = in.a; q.map = in.map; q.tall = in.x; q.seed = in.y; return roofColour(q, f, photo, lut, noise, shadow, city, hills);
}

// ---- Google's 3D tiles: the photos already hold most of the light and shade --------
struct PhotoV { packed_float3 p; packed_float2 uv; };
struct PhotoIO { float4 pos [[position]]; float3 rel; float2 uv; };
vertex PhotoIO photoVS(uint i [[vertex_id]], const device PhotoV *v [[buffer(0)]], constant float4 &o [[buffer(1)]], constant Frame &f [[buffer(2)]]) {
    PhotoIO r; r.rel = float3(v[i].p) + o.xyz; r.pos = f.viewProj * float4(r.rel, 1); r.uv = float2(v[i].uv); return r;
}
fragment float4 photoFS(PhotoIO in [[stage_in]], constant Frame &f [[buffer(2)]], texture2d<float> tex [[texture(0)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]]) {
    float dist = length(in.rel); float3 d = in.rel / dist, up = f.up.xyz, albedo = tex.sample(tileS, in.uv).rgb;
    float3 n = normalize(cross(dfdx(in.rel), dfdy(in.rel))); if (dot(n, d) > 0) n = -n;
    float white = whiteAt(cloudSpace(in.rel, f).z, f) * smoothstep(0.45, 0.80, dot(n, up)) * 0.85; albedo = mix(albedo * (1 - 0.25 * f.land.x), snowOver(albedo, saturate(dot(albedo, float3(0.3, 0.6, 0.1)) * 2)), white);
    float relief = mix(1.0, clamp(dot(n, f.sun.xyz) / max(f.sunColor.w, 0.12), 0.0, 1.6), 0.2), shade = min(planeShadow(in.rel, f, shadow), cloudShade(in.rel, f, noise));
    float3 c = albedo * (f.sunColor.rgb * relief * shade * 0.95 + sky(up, f, lut) * 0.8 + 0.05 * f.sunColor.rgb + flashOn(in.rel, f) * 0.35);
    return float4(haze(c, d, dist, f, lut), 1);
}

// ---- aircraft, rings -----------------------------------------------------------
struct ModelV { packed_float3 p, n; };
struct ModelU { float4x4 model; float4 color; float4 pbr; }; // pbr: metal, rough, unlit
struct ModelIO { float4 pos [[position]]; float3 rel, n, at; uint k [[flat]]; }; // k: which of the many drawn at once
vertex ModelIO modelVS(uint i [[vertex_id]], uint k [[instance_id]], const device ModelV *v [[buffer(0)]], constant ModelU *ms [[buffer(1)]], constant Frame &f [[buffer(2)]]) {
    constant ModelU &m = ms[k]; ModelIO o; o.k = k; o.rel = (m.model * float4(float3(v[i].p), 1)).xyz; o.n = (m.model * float4(float3(v[i].n), 0)).xyz; o.at = float3(v[i].p); o.pos = f.viewProj * float4(o.rel, 1); return o;
}
vertex float4 shadowVS(uint i [[vertex_id]], uint k [[instance_id]], const device ModelV *v [[buffer(0)]], constant ModelU *ms [[buffer(1)]], constant Frame &f [[buffer(2)]]) {
    return f.shadow * (ms[k].model * float4(float3(v[i].p), 1));
}
struct Lit { float3 body, shine; float clear; }; // light from the surface, light off it, and how mirror-like it is from here
static Lit shade(float3 base, float metal, float rough, float3 rel, float3 n, float3 v, constant Frame &f, texture2d<float> lut, depth2d<float> shadow, depth2d<float> city, depth2d<float> hills, texture3d<float> noise, texture2d<float> last) {
    float3 F0 = mix(float3(0.04), base, metal), l = f.sun.xyz, h = normalize(l + v);
    float a = max(rough * rough, 0.02), nh = saturate(dot(n, h)), nl = saturate(dot(n, l)), nv = max(dot(n, v), 0.03);
    float D = a * a / (PI * pow(nh * nh * (a * a - 1) + 1, 2.0)), k = a / 2, G = 1 / ((nl * (1 - k) + k) * (nv * (1 - k) + k)) / 4;
    float3 F = F0 + (1 - F0) * pow(1 - saturate(dot(h, v)), 5.0), Fv = F0 + (max(float3(1 - rough), F0) - F0) * pow(1 - nv, 5.0);
    float sh = planeShadow(rel + n * 0.08, f, shadow) * cityShadow(rel, n, f, city) * hillShadow(rel, f.up.xyz, f, hills);
    float hemi = dot(n, f.up.xyz) * 0.5 + 0.5; float3 ground = f.sunColor.rgb * 0.16;
    float3 r = reflect(-v, n); float gloss = 1 - rough;
    float3 env = mix(groundSeen(rel, r, gloss, f, last, ground), heaven(rel, normalize(r + f.up.xyz * 0.05), gloss, f, lut, noise), smoothstep(-0.25 + 0.2 * gloss, 0.25 - 0.2 * gloss, dot(r, f.up.xyz)));
    Lit o; o.body = base * (1 - metal) * (f.sunColor.rgb * nl * sh + mix(ground, sky(f.up.xyz, f, lut) * 1.1 + 0.1 * f.sunColor.rgb, hemi) + flashOn(rel, f) * 0.35);
    o.shine = min(D * G * nl, 2.2) * F * f.sunColor.rgb * sh + env * Fv; o.clear = max(Fv.r, max(Fv.g, Fv.b)); return o;
}
fragment float4 modelFS(ModelIO in [[stage_in]], constant ModelU *ms [[buffer(1)]], constant Frame &f [[buffer(2)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]], depth2d<float> city [[texture(5)]], depth2d<float> hills [[texture(8)]], texture2d<float> last [[texture(10)]]) {
    constant ModelU &m = ms[in.k];
    if (m.pbr.z > 0.5) return float4(haze(m.color.rgb, normalize(in.rel), length(in.rel), f, lut), 1) * m.color.a;
    float3 v = -normalize(in.rel), n = normalize(in.n); if (dot(n, v) < 0) n = -n;
    float3 base = m.color.rgb;
    if (m.pbr.w > 0.5) { float z = (dot(in.rel, f.up.xyz) + f.up.w) / 3.9, w = max(fwidth(z), 1e-4); base *= mix(1.0, 0.45, band(z, 0.0, 0.6, w)) * mix(1.0, 0.6, band(z / 27, 0.0, 0.08, w / 27)); } // glass between floors
    float deep = 0;
    if (m.pbr.w < -0.5) { // inside the cockpit: a fine grain, and less light further down
        float grain = noise.sample(wrapS, in.at / 0.021).a * 0.6 + noise.sample(wrapS, in.at / 0.19).g * 0.4; deep = smoothstep(-0.16, -0.75, in.at.y);
        if (m.pbr.y > 0.3) base *= 0.78 + 0.44 * grain;
        base *= mix(1.0, 0.35, deep);
    }
    Lit o = shade(base, m.pbr.x, m.pbr.y, in.rel, n, v, f, lut, shadow, city, hills, noise, last); float3 c = o.body + o.shine;
    if (m.pbr.w < -0.5) { c = o.body + o.shine * (m.pbr.y < 0.2 ? 0.55 : 0.8) * (1 - 0.7 * deep); c += base * f.mood.x * float3(1.0, 0.50, 0.22) * mix(0.03, 0.55, smoothstep(-0.150, -0.172, in.at.y)) * (1 - 0.6 * deep); } // with lamps under the glareshield at night
    if (m.pbr.w > 0.5 && f.fx2.z > 0.01) { float z = (dot(in.rel, f.up.xyz) + f.up.w) / 3.9; c += f.fx2.z * float3(1.0, 0.72, 0.42) * 0.22 * band(z, 0.0, 0.6, max(fwidth(z), 1e-4)); }
    if (m.pbr.w < -0.1 && m.pbr.w > -0.5) c += base * float3(1.0, 0.62, 0.24) * 0.16 * f.fx2.z * (0.35 + 0.65 * saturate(dot(n, f.up.xyz) + 0.3)); // under the floodlights of an apron
    return m.color.a > 0.99 ? float4(haze(c, -v, length(in.rel), f, lut), SELF) : float4(haze(c, -v, length(in.rel), f, lut), 1) * m.color.a;
}

// ---- aircraft, with paint ----------------------------------------------------------
struct SkinV { packed_float3 p, n; packed_float2 uv; };
struct SkinIO { float4 pos [[position]]; float3 rel, n; float2 uv; uint k [[flat]]; };
vertex SkinIO skinVS(uint i [[vertex_id]], uint k [[instance_id]], const device SkinV *v [[buffer(0)]], constant ModelU *ms [[buffer(1)]], constant Frame &f [[buffer(2)]]) {
    constant ModelU &m = ms[k]; SkinIO o; o.k = k; o.rel = (m.model * float4(float3(v[i].p), 1)).xyz; o.n = (m.model * float4(float3(v[i].n), 0)).xyz; o.uv = float2(v[i].uv); o.pos = f.viewProj * float4(o.rel, 1); return o;
}
vertex float4 skinShadowVS(uint i [[vertex_id]], uint k [[instance_id]], const device SkinV *v [[buffer(0)]], constant ModelU *ms [[buffer(1)]], constant Frame &f [[buffer(2)]]) {
    return f.shadow * (ms[k].model * float4(float3(v[i].p), 1));
}
// pbr: metal, rough, seen from inside, and 1 for a texture or 2 for our own paint
fragment float4 skinFS(SkinIO in [[stage_in]], constant ModelU *ms [[buffer(1)]], constant Frame &f [[buffer(2)]], texture2d<float> skin [[texture(0)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]], depth2d<float> city [[texture(5)]], depth2d<float> hills [[texture(8)]], texture2d<float> last [[texture(10)]]) {
    constant ModelU &m = ms[in.k];
    constexpr sampler s(filter::linear, mip_filter::linear, address::repeat, max_anisotropy(8));
    float far = length(in.rel); if (m.pbr.z > 0.5 && far < 1.45 * m.pbr.z) discard_fragment(); // our own fuselage, around the pilot
    float3 v = -in.rel / far, n = normalize(in.n); if (dot(n, v) < 0) n = -n;
    if (m.pbr.x < 0) { float a = pow(abs(dot(n, v)), 1.6) * pow(1 - in.uv.x, 1.4) * m.color.a; return float4(m.color.rgb * a, a * 0.4); } // flame
    float3 base = m.color.rgb; float metal = m.pbr.x, rough = m.pbr.y, a = m.color.a, glow = 0;
    if (m.pbr.w > 0.5) {
        float4 t = skin.sample(s, in.uv);
        if (m.pbr.w > 1.5) { base = mix(float3(0.006, 0.010, 0.015), t.rgb / max(t.a, 0.02), t.a); rough = mix(0.05, rough, t.a); glow = (1 - t.a) * f.fx2.z; }
        else { if (t.a * a < (a > 0.9 ? 0.5 : 0.02)) discard_fragment(); base *= t.rgb; a *= t.a; }
    }
    Lit o = shade(base, metal, rough, in.rel, n, v, f, lut, shadow, city, hills, noise, last);
    if (m.color.a > 0.9 && m.pbr.w > 1.5 && rough < 0.6) { // a coat of clear varnish over the paint
        float nv = max(dot(n, v), 0.03), fr = (0.04 + 0.96 * pow(1 - nv, 5.0)) * smoothstep(0.6, 0.3, rough) * 0.8; float3 r = reflect(-v, n); float rise = dot(r, f.up.xyz);
        float3 env = mix(groundSeen(in.rel, r, 1, f, last, f.sunColor.rgb * 0.13 * float3(1.0, 0.98, 0.86)), heaven(in.rel, normalize(r + f.up.xyz * 0.03), 1, f, lut, noise), smoothstep(-0.03, 0.03, rise));
        o.body *= 1 - fr; o.shine = o.shine * (1 - fr) + env * fr + f.sunColor.rgb * min(pow(saturate(dot(r, f.sun.xyz)), 700.0) * 40, 12.0) * fr * planeShadow(in.rel + n * 0.08, f, shadow);
    }
    if (m.color.a > 0.9) return float4(haze(o.body + o.shine + float3(1.0, 0.75, 0.45) * 0.35 * glow, -v, far, f, lut), SELF);
    float cover = saturate(a + (1 - a) * o.clear * step(m.pbr.y, 0.3)); return float4(o.body * a + o.shine * (m.pbr.y < 0.3 ? 1.0 : a), cover);
}

// ---- inside the cockpit --------------------------------------------------------------
struct CabinIO { float4 pos [[position]]; float3 rel, n, at; float2 uv; };
vertex CabinIO cabinVS(uint i [[vertex_id]], uint k [[instance_id]], const device SkinV *v [[buffer(0)]], constant ModelU *ms [[buffer(1)]], constant Frame &f [[buffer(2)]]) {
    constant ModelU &m = ms[k]; CabinIO o; o.rel = (m.model * float4(float3(v[i].p), 1)).xyz; o.n = (m.model * float4(float3(v[i].n), 0)).xyz; o.at = float3(v[i].p); o.uv = float2(v[i].uv); o.pos = f.viewProj * float4(o.rel, 1); return o;
}
// pbr: metal, rough, how much sky gets in, and what it is: 0 plain, 1 printed, 2 a live screen, 3 leather, 4 a lamp, 5 cloth. color.w: how bright what shines is
fragment float4 cabinFS(CabinIO in [[stage_in]], constant ModelU &m [[buffer(1)]], constant Frame &f [[buffer(2)]], texture2d<float> art [[texture(0)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]], depth2d<float> shadow [[texture(4)]], depth2d<float> city [[texture(5)]], depth2d<float> hills [[texture(8)]]) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));
    float3 v = -normalize(in.rel), n = normalize(in.n), up = normalize(m.model[1].xyz); if (dot(n, v) < 0) n = -n;
    int kind = int(m.pbr.w + 0.5); float metal = m.pbr.x, rough = m.pbr.y, open = m.pbr.z, night = f.fx2.z; float3 base = m.color.rgb, own = 0;
    if (kind == 4) return float4(base * m.color.w * (base.g + base.r > 0.2 ? 1.3 : 0.4), SELF);
    float near = 1 - smoothstep(0.7, 1.6, length(in.rel));
    if (kind == 1) { float3 t = art.sample(s, in.uv).rgb; float lum = dot(t, float3(0.3, 0.6, 0.1)); base = t; own = t * smoothstep(0.25, 0.65, lum) * m.color.w; rough = mix(rough, 0.8, saturate(lum * 2)); }
    else if (kind == 2) { // four looks a pixel keep fine lines whole
        float2 a = dfdx(in.uv) * 0.25, b = dfdy(in.uv) * 0.25; float3 t = (art.sample(s, in.uv + a + b).rgb + art.sample(s, in.uv + a - b).rgb + art.sample(s, in.uv - a + b).rgb + art.sample(s, in.uv - a - b).rgb) * 0.25; own = t * m.color.w * 1.5; base = 0.012;
    } else {
        float fine = noise.sample(wrapS, in.at / 0.017).a, broad = noise.sample(wrapS, in.at / 0.23).g;
        if (kind == 3) { float e = 0.0007; float3 q = in.at / 0.030; float h = noise.sample(wrapS, q).a; n = normalize(n + (float3(noise.sample(wrapS, q + float3(e / 0.03, 0, 0)).a, noise.sample(wrapS, q + float3(0, e / 0.03, 0)).a, noise.sample(wrapS, q + float3(0, 0, e / 0.03)).a) - h) * -1.6 * near); base *= 0.93 + 0.12 * broad; rough = saturate(rough + (fine - 0.5) * 0.25); }
        else if (kind == 5) { base *= (0.78 + 0.42 * fine) * (0.96 + 0.07 * broad); }
        else if (rough > 0.3 && metal < 0.5) { base *= 0.90 + 0.14 * fine + 0.08 * broad; rough = saturate(rough + (fine - 0.5) * 0.12); } // the grain of painted metal
        else rough = saturate(rough + (broad - 0.5) * 0.1); // a little wear
    }
    // The sun comes in through the glass, and the shadow map says where. Skylight comes from above the sills only.
    float3 l = f.sun.xyz, h = normalize(l + v), F0 = mix(float3(0.04), base, metal); float a = max(rough * rough, 0.01), nh = saturate(dot(n, h)), nl = saturate(dot(n, l)), nv = max(dot(n, v), 0.04);
    float sh = nl > 0 ? planeShadow(in.rel + n * 0.006, f, shadow) * cityShadow(in.rel, n, f, city) * hillShadow(in.rel, f.up.xyz, f, hills) : 0;
    float D = a * a / (PI * pow(nh * nh * (a * a - 1) + 1, 2.0)), k = a / 2, G = 1 / ((nl * (1 - k) + k) * (nv * (1 - k) + k)) / 4; float3 F = F0 + (1 - F0) * pow(1 - saturate(dot(h, v)), 5.0), Fv = F0 + (max(float3(1 - rough), F0) - F0) * pow(1 - nv, 5.0);
    float high = dot(in.rel, up), deep = smoothstep(-0.14, -1.00, high), face = dot(n, up) * 0.5 + 0.5, ahead = saturate(dot(n, normalize(m.model[2].xyz)) * 0.5 + 0.5);
    float3 above = sky(f.up.xyz, f, lut) * 1.1 + 0.10 * f.sunColor.rgb, flat = sky(normalize(m.model[2].xyz + f.up.xyz * 0.25), f, lut);
    float light = mix(0.30, 1.0, face) * mix(1.0, 0.46, deep) * open; if (open < 0.9) light = mix(0.55, 1.0, max(ahead, face * 0.6)) * mix(1.0, 0.55, deep) * mix(open, 1.0, 0.35);
    float3 heavenly = mix(above, flat, 0.45); heavenly = mix(heavenly, float3(dot(heavenly, float3(0.3, 0.6, 0.1))), 0.45); float3 amb = heavenly * light * 3.0 + f.sunColor.rgb * float3(1.0, 0.95, 0.88) * (0.10 + 0.12 * saturate(f.sun.x * f.up.x + f.sun.y * f.up.y + f.sun.z * f.up.z)) * mix(0.75, 1.0, open) * (1 - 0.6 * deep) + flashOn(in.rel, f) * 0.3 * light; // and some that has bounced around inside
    float3 r = reflect(-v, n); float rise = dot(r, up), window = smoothstep(-0.05 - rough * 0.3, 0.12 + rough * 0.3, rise) * (open < 0.9 ? 1 - 0.85 * smoothstep(0.30, 0.55, rise) : 1.0) * (1 - 0.75 * deep);
    float3 env = mix(amb * 0.22, heaven(in.rel, normalize(r + f.up.xyz * 0.05), 1 - rough, f, lut, noise), window);
    float3 lampLight = night * float3(1.0, 0.62, 0.34) * 0.16 * smoothstep(-0.12, -0.20, high) * exp(-max(0.0, -0.2 - high) * 3.0) * (0.35 + 0.65 * face); // lamps under the coaming
    float3 c = base * (1 - metal) * (f.sunColor.rgb * nl * sh + amb + lampLight) + min(D * G * nl, 2.5) * F * f.sunColor.rgb * sh + env * Fv * (kind == 2 ? 0.7 : 0.85) + lampLight * F0 * 0.5;
    return float4(c + own, SELF);
}

// ---- crash particles -------------------------------------------------------------
struct Puff { float4 posSize, color; };
struct PuffIO { float4 pos [[position]]; float2 uv; float4 color; };
vertex PuffIO puffVS(uint i [[vertex_id]], uint k [[instance_id]], const device Puff *p [[buffer(0)]], constant Frame &f [[buffer(2)]]) {
    float2 c = float2(i & 1, i >> 1) * 2 - 1; PuffIO o;
    o.pos = f.viewProj * float4(p[k].posSize.xyz + (normalize(f.camRight.xyz) * c.x + normalize(f.camUp.xyz) * c.y) * p[k].posSize.w, 1); o.uv = c; o.color = p[k].color; return o;
}
fragment float4 puffFS(PuffIO in [[stage_in]]) { float a = smoothstep(1.0, 0.1, length(in.uv)) * in.color.a; return float4(in.color.rgb * a, a * 0.992); } // the last part marks smoke, so that what is behind does not shade it

// ---- light on the aprons, and vapour ---------------------------------------------
struct PoolIO { float4 pos [[position]]; float2 uv; float3 color; };
/// A round patch of light lying on the ground.
vertex PoolIO poolVS(uint i [[vertex_id]], uint k [[instance_id]], const device Puff *p [[buffer(0)]], constant Frame &f [[buffer(2)]]) {
    float2 c = float2(i & 1, i >> 1) * 2 - 1; float3 at = p[k].posSize.xyz; float dist = length(at);
    PoolIO o; o.pos = f.viewProj * float4(at + f.up.xyz * 0.5 + (normalize(f.east.xyz) * c.x + normalize(f.north.xyz) * c.y) * p[k].posSize.w, 1); o.pos.z *= 1.02 + min(dist, 6000.0) * 1e-5; o.uv = c;
    o.color = p[k].color.rgb * p[k].color.a * exp(-dist * 2.5e-5 * murk(f.up.w, f)); return o;
}
/// Brightens what is there instead of adding to it, so it can never outshine the ground it falls on.
fragment float4 poolFS(PoolIO in [[stage_in]]) { float d = saturate(1 - dot(in.uv, in.uv)); return float4(in.color * 5.0 * d * d, 0); }

struct Ribbon { float4 a, b, along, blong, look; };
struct RibbonIO { float4 pos [[position]]; float across, thick, light; };
vertex RibbonIO ribbonVS(uint i [[vertex_id]], uint k [[instance_id]], const device Ribbon *r [[buffer(0)]], constant Frame &f [[buffer(2)]]) {
    bool end = i > 1; float c = (i & 1) ? 1.0 : -1.0; float4 p = end ? r[k].b : r[k].a; float3 way = end ? r[k].blong.xyz : r[k].along.xyz, side = cross(way, p.xyz); float l = length(side), dist = length(p.xyz);
    float wide = max(p.w, dist * length(f.camRight.xyz) * 1.4 / f.size.x); RibbonIO o; o.pos = f.viewProj * float4(p.xyz + side / max(l, 1e-4) * c * wide, 1); o.across = c;
    o.thick = (end ? r[k].look.y : r[k].look.x) * smoothstep(0.02, 0.15, l / max(dist, 1e-3)) * smoothstep(1.0, 6.0, dist) * min(1.0, p.w / wide * 1.4); o.light = r[k].look.z; return o;
}
fragment float4 ribbonFS(RibbonIO in [[stage_in]]) { float e = 1 - in.across * in.across, a = in.thick * e * sqrt(e); return float4(float3(0.98, 0.99, 1.0) * in.light * a, a * 0.992); }

struct Cone { float4x4 model; float4 look; };
struct ConeIO { float4 pos [[position]]; float3 rel, n, at; float t; };
/// The cloud that flashes around an aircraft at the speed of sound: narrow at the front, wide and cut off sharply behind the wings.
vertex ConeIO coneVS(uint i [[vertex_id]], constant Cone &c [[buffer(0)]], constant Frame &f [[buffer(2)]]) {
    uint q = i / 6, v = i % 6; float s = float(q % 48 + (v == 1 || v == 2 || v == 4 ? 1 : 0)) / 48 * 2 * PI, t = float(q / 48 + (v == 2 || v == 4 || v == 5 ? 1 : 0)) / 10;
    float r = 0.05 + 0.27 * pow(t, 0.85), slope = 0.60; float3 at = float3(cos(s) * r, sin(s) * r * 0.86, 0.16 - 0.46 * t);
    ConeIO o; o.at = at; o.t = t; o.rel = (c.model * float4(at, 1)).xyz; o.n = normalize((c.model * float4(cos(s), sin(s), slope, 0)).xyz); o.pos = f.viewProj * float4(o.rel, 1); return o;
}
fragment float4 coneFS(ConeIO in [[stage_in]], constant Cone &c [[buffer(1)]], constant Frame &f [[buffer(2)]], texture3d<float> noise [[texture(3)]]) {
    constexpr sampler rep(filter::linear, mip_filter::linear, address::repeat); float nv = abs(dot(normalize(in.n), normalize(in.rel)));
    float puff = noise.sample(rep, in.at * float3(1.6, 1.6, 0.7) + float3(0, 0, c.look.z * 0.9)).g * 0.6 + noise.sample(rep, in.at * float3(5, 5, 1.6) + float3(0, 0, c.look.z * 2.3)).b * 0.4;
    float torn = mix(0.25, 1.0, smoothstep(0.38, 0.68, puff + 0.10 * in.t)), a = c.look.x * smoothstep(0.10, 0.80, in.t) * smoothstep(1.0, 0.93, in.t) * mix(0.80, 0.42, nv) * torn * smoothstep(1.0, 5.0, length(in.rel)); a = saturate(a); // thickest just before it is cut off, and torn towards the front
    return float4(float3(0.98, 0.99, 1.0) * c.look.y * a, a * 0.992);
}

// ---- wakes behind boats ------------------------------------------------------------
struct Wake { float4 at, dir, inward, look; };
struct WakeIO { float4 pos [[position]]; float3 rel; float2 uv, m; float4 look [[flat]]; float wide; };
vertex WakeIO wakeVS(uint i [[vertex_id]], uint k [[instance_id]], const device Wake *w [[buffer(0)]], constant Frame &f [[buffer(2)]]) {
    float s = float(i / 2) / 24, c = (i & 1) ? 1.0 : -1.0, far = s * w[k].at.w, r = w[k].inward.w, a = far / r; // back along the circle it sailed
    float3 in = w[k].inward.xyz, side = -in * cos(a) - w[k].dir.xyz * sin(a); float wide = mix(w[k].look.y, w[k].dir.w, pow(s, 0.8));
    WakeIO o; o.rel = w[k].at.xyz + in * r + side * (r + c * wide) + f.up.xyz * 0.3; o.pos = f.viewProj * float4(o.rel, 1);
    o.uv = float2(c, s); o.m = float2(c * wide, w[k].look.z - far); o.look = w[k].look; o.wide = wide; return o;
}
fragment float4 wakeFS(WakeIO in [[stage_in]], constant Frame &f [[buffer(2)]], texture2d<float> lut [[texture(2)]], texture3d<float> noise [[texture(3)]]) {
    constexpr sampler rep(filter::linear, mip_filter::linear, address::repeat);
    float x = abs(in.uv.x), s = in.uv.y, big = in.look.y, fade = (1 - s) * (1 - s);
    float2 fine = in.m / (5 + big * 0.8); // foam in clumps, breaking up with age
    float n = noise.sample(rep, float3(fine * float2(1.0, 0.6), in.look.w)).g * 0.55 + noise.sample(rep, float3(fine * 2.7, in.look.w * 3)).b * 0.45;
    float arms = smoothstep(0.55, 0.86, x) * smoothstep(1.0, 0.90, x) * fade * 0.75; // the V that spreads out
    float middle = abs(in.m.x) / (big * (0.8 + s * 1.6)), churn = smoothstep(1.0, 0.25, middle) * exp(-s * 4.5) * 1.25; // the stirred water straight behind
    float a = saturate((arms + churn) * mix(0.35, 1.5, smoothstep(0.35, 0.65, n))) * in.look.x * smoothstep(0.0, 0.02, s);
    float3 c = 0.85 * (f.sunColor.rgb * max(f.sunColor.w, 0.0) * 0.8 + sky(f.up.xyz, f, lut) * 0.9);
    return float4(haze(c, normalize(in.rel), length(in.rel), f, lut) * a, a);
}

// ---- lights that show from far away ---------------------------------------------------
struct LampIO { float4 pos [[position]]; float2 uv; float3 color; float seen; };
vertex LampIO lampVS(uint i [[vertex_id]], uint k [[instance_id]], const device Puff *p [[buffer(0)]], constant Frame &f [[buffer(2)]]) {
    float2 c = float2(i & 1, i >> 1) * 2 - 1; float3 at = p[k].posSize.xyz; float dist = max(dot(at, f.camDir.xyz), 0.1), pixel = dist * length(f.camRight.xyz) * 2 / f.size.x, real = p[k].posSize.w, size = max(min(real, dist * 0.05), pixel * p[k].color.w), close = smoothstep(1.0, 8.0, dist); // passing right by one must not fill the view
    LampIO o; o.pos = f.viewProj * float4(at + (normalize(f.camRight.xyz) * c.x + normalize(f.camUp.xyz) * c.y) * size * 2.2, 1); o.pos.z *= 1.03; o.uv = c * 2.2; o.seen = exp(-dist * 2.5e-5 * murk(f.up.w, f)) * close; o.color = p[k].color.rgb * o.seen; return o;
}
fragment float4 lampFS(LampIO in [[stage_in]]) { float r = dot(in.uv, in.uv), a = exp(-r * 1.6) + 0.10 * saturate(1 - r / 4.8); return float4(in.color * a, saturate(a) * 0.5 * in.seen); }

/// A runway light shining back off wet ground, as a streak that runs from it towards the eye.
vertex LampIO gleamVS(uint i [[vertex_id]], uint k [[instance_id]], const device Puff *p [[buffer(0)]], constant Frame &f [[buffer(2)]]) {
    LampIO o; o.pos = float4(0, 0, -1, 1); o.uv = 0; o.color = 0; o.seen = 0; float3 at = p[k].posSize.xyz, up = f.up.xyz, flat = at - up * dot(at, up); float dist = length(at), away = length(flat);
    if (dist > 7000 || away < 4 || p[k].posSize.w > 0.6) return o;
    float depth = max(dot(at, f.camDir.xyz), 0.1), pixel = depth * length(f.camRight.xyz) * 2 / f.size.x, s = float(i >> 1), c = float(i & 1) * 2 - 1, long_ = min(away * 0.58, 110.0); flat /= away;
    float3 side = normalize(cross(flat, up)), v = at - up * 0.6 - flat * (s * long_) + side * c * max(0.42, pixel * 1.5) * (1 - 0.45 * s);
    o.pos = f.viewProj * float4(v, 1); o.pos.z *= 1.2; o.uv = float2(c, s); o.color = p[k].color.rgb * f.land.x * 0.55 * exp(-dist * 2.5e-5 * murk(f.up.w, f)) * smoothstep(7000.0, 4000.0, dist); return o;
}
fragment float4 gleamFS(LampIO in [[stage_in]]) { float a = exp(-in.uv.x * in.uv.x * 3.5) * pow(1 - in.uv.y, 1.8) * smoothstep(0.0, 0.05, in.uv.y); return float4(in.color * a, 0); }

/// Raindrops and flakes fill a box that moves with the eye and wraps round, so there is no end to them.
struct RainU { float4 box, shift, fall; }; // box: its size, the width of a drop, how close they may come, 1 for snow. shift: how far they have moved, in boxes. fall: how they move past the eye, and for how many seconds each is seen
struct RainIO { float4 pos [[position]]; float2 uv; float4 color; };
vertex RainIO rainVS(uint i [[vertex_id]], uint k [[instance_id]], constant RainU &u [[buffer(1)]], constant Frame &f [[buffer(2)]], texture2d<float> lut [[texture(0)]]) {
    RainIO o; o.pos = float4(0, 0, -1, 1); o.uv = 0; o.color = 0; bool snow = u.box.w > 0.5;
    float3 h = hash3(float3(k % 89, k / 89, snow ? 5 : 2)), at = (fract(h + u.shift.xyz) - 0.5) * u.box.x, v = u.fall.xyz;
    if (snow) { float t = f.rain.z * (0.9 + h.x) + h.y * 40; at += (f.east.xyz * sin(t) + f.north.xyz * cos(t * 0.83 + h.z * 9)) * 0.35; }
    float speed = max(length(v), 0.01), wide = u.box.y * (snow ? 0.6 + 0.9 * h.z : 1.0); float3 way = v / speed; float half_ = clamp(speed * u.fall.w, wide, 6.0) * 0.5;
    float near = min(dot(at - way * half_, f.camDir.xyz), dot(at + way * half_, f.camDir.xyz)), z = dot(at, f.camDir.xyz), r = length(at); if (near < u.box.z || r > u.box.x * 0.5) return o;
    float pixel = z * length(f.camRight.xyz) * 2 / f.size.x, w = max(wide, pixel * (snow ? 1.5 : 1.15)); float3 side = normalize(cross(way, at)); if (half_ <= w) { side = normalize(f.camRight.xyz); way = normalize(f.camUp.xyz); half_ = w; }
    float2 c = float2(i & 1, i >> 1) * 2 - 1; o.pos = f.viewProj * float4(at + way * c.y * (half_ + w * 0.5) + side * c.x * w, 1); o.uv = c;
    float a = clamp(wide / w, 0.22, 1.0) * (snow ? 1.0 : 0.75) * smoothstep(0.5, 0.36, r / u.box.x) * smoothstep(u.box.z, u.box.z * 1.5 + 0.4, near) * mix(1.0, 0.55, saturate(half_ / 3));
    float3 light = sky(f.up.xyz, f, lut) * 0.75 + sky(normalize(at + f.up.xyz * r * 0.2), f, lut) * 0.35 + f.sunColor.rgb * 0.05 + flashOn(at, f) * 0.5 + beam(at, normalize(f.beam.xyz - at), f) * 0.35;
    o.color = float4(light * (snow ? 1.3 : 1.55), snow ? 0.8 : 0.3) * a; return o; // a drop catches light and hides little
}
fragment float4 rainFS(RainIO in [[stage_in]]) { float e = max(abs(in.uv.y) * 1.25 - 0.25, 0.0); return in.color * smoothstep(1.0, 0.15, sqrt(in.uv.x * in.uv.x + e * e)); }

/// A bolt of lightning, as short straight pieces.
struct BoltIO { float4 pos [[position]]; float x, dist; float3 color; };
vertex BoltIO boltVS(uint i [[vertex_id]], uint k [[instance_id]], const device float4 *p [[buffer(0)]], constant Frame &f [[buffer(2)]]) {
    float4 a = p[k * 2], b = p[k * 2 + 1], q = i >> 1 ? b : a; float3 side = normalize(cross(b.xyz - a.xyz, a.xyz + b.xyz)); float dist = length(q.xyz), wide = max(a.w * 1.6, dist * length(f.camRight.xyz) * 2 / f.size.x * (0.7 + a.w * 0.5)), c = float(i & 1) * 2 - 1;
    BoltIO o; o.pos = f.viewProj * float4(q.xyz + side * c * wide, 1); o.x = c; o.dist = dot(q.xyz, f.camDir.xyz); o.color = float3(0.80, 0.87, 1.0) * f.bolt.w * 38 * min(a.w, 1.0) * through(q.xyz / dist, dist, f) * smoothstep(f.cloud.x + 150, f.cloud.x - 100, cloudSpace(q.xyz, f).z); return o; // its top is lost in the cloud
}
// Drawn over the clouds, which are half the size of the picture, so it checks for itself what stands in front.
fragment float4 boltFS(BoltIO in [[stage_in]], constant Frame &f [[buffer(2)]], depth2d<float> depth [[texture(0)]]) { if (depth.read(min(uint2(in.pos.xy) * 2, uint2(f.size.xy) - 1)) > f.size.z / in.dist) discard_fragment(); float a = exp(-in.x * in.x * 3); return float4(in.color * a, 0); }

// ---- light in the lens and the air ---------------------------------------------------
/// Contact shading: how much of the light from all around is blocked by things close by. x: 0 to 1, y: distance.
fragment float4 aoFS(Full in [[stage_in]], constant Frame &f [[buffer(0)]], depth2d<float> depth [[texture(0)]]) {
    int2 q = int2(in.pos.xy) * 2, top = int2(f.size.xy) - 1; float z = depth.read(uint2(min(q, top))); if (z <= 0) return float4(1, 60000, 0, 0);
    float vz = f.size.z / z; if (vz > 5000) return float4(1, min(vz, 60000.0), 0, 0);
    float2 lens = float2(length(f.camRight.xyz), -length(f.camUp.xyz));
    #define AT(o) ({ int2 k = clamp(q + (o), int2(0), top); float d_ = f.size.z / max(depth.read(uint2(k)), 1e-7); float3(((float2(k) + 0.5) / f.size.xy * 2 - 1) * lens * d_, d_); })
    float3 p = AT(int2(0)), l = AT(int2(-2, 0)), r = AT(int2(2, 0)), u = AT(int2(0, -2)), d = AT(int2(0, 2));
    float3 dx = abs(r.z - p.z) < abs(p.z - l.z) ? r - p : p - l, dy = abs(d.z - p.z) < abs(p.z - u.z) ? d - p : p - u, n = normalize(cross(dx, dy)); if (dot(n, p) > 0) n = -n;
    float reach = min(clamp(vz * 0.035, 0.35, 28.0), vz * 0.10), px = min(reach / vz / lens.x * f.size.x * 0.5, 90.0); int N = max(6, int(f.fx.w) * 3 / 4);
    float turn = 6.2832 * fract(52.9829189 * fract(dot(floor(in.pos.xy), float2(0.06711056, 0.00583715)))), sum = 0;
    for (int i = 0; i < N; i++) {
        float t = (i + 0.5) / N, a = turn + t * 6.2832 * 2.4; float3 v = AT(int2(float2(cos(a), sin(a)) * (1.5 + t * px))) - p; float m = length(v);
        sum += max(0.0, dot(v, n) / max(m, 1e-4) - 0.10) * smoothstep(reach * 1.6, reach * 0.4, m);
    }
    return float4(mix(saturate(1 - sum / N * 2.1), 1.0, smoothstep(2500.0, 5000.0, vz)), vz, 0, 0);
}
/// What water and wet ground mirror of the picture itself: hills, buildings, trees and aircraft. a: how surely something was found.
fragment float4 mirrorFS(Full in [[stage_in]], constant Frame &f [[buffer(0)]], texture2d<float> color [[texture(0)]], depth2d<float> depth [[texture(1)]], texture2d<float> sea [[texture(2)]]) {
    uint2 q = min(uint2(in.pos.xy) * 2, uint2(f.size.xy) - 1); float k = color.read(q).a - 1; if (abs(k) < 0.04) return 0;
    float z = depth.read(q); if (z <= 0) return 0;
    float vz = f.size.z / z; float2 n2 = (float2(q) + 0.5) / f.size.xy * float2(2, -2) + float2(-1, 1); float3 up = f.up.xyz, rel = (f.camDir.xyz + f.camRight.xyz * n2.x + f.camUp.xyz * n2.y) * vz, d = normalize(rel);
    float2 g = sea.sample(seaS, cloudSpace(rel, f).xy / 173, level(log2(1 + vz / 300))).xy * 0.11 * (1 - 0.95 * saturate(f.land.x * 2)) / (1 + vz / 1200);
    float3 r = reflect(d, normalize(up + f.anchorEast.xyz * g.x + f.anchorNorth.xyz * g.y)); r = normalize(r + up * max(0.0, 0.004 - dot(r, up)));
    if (k > 0) { // the glass front of a building: the way it faces is read from the picture's own depths
        int2 top = int2(f.size.xy) - 1;
        #define AT(o) ({ int2 k_ = clamp(int2(q) + (o), int2(0), top); float2 m_ = (float2(k_) + 0.5) / f.size.xy * float2(2, -2) + float2(-1, 1); (f.camDir.xyz + f.camRight.xyz * m_.x + f.camUp.xyz * m_.y) * f.size.z / max(depth.read(uint2(k_)), 1e-7); })
        float3 a = AT(int2(-2, 0)), b = AT(int2(2, 0)), e = AT(int2(0, -2)), g_ = AT(int2(0, 2));
        #undef AT
        float3 dx = length_squared(b - rel) < length_squared(a - rel) ? b - rel : rel - a, dy = length_squared(g_ - rel) < length_squared(e - rel) ? g_ - rel : rel - e, n = cross(dx, dy);
        n -= up * dot(n, up); if (length_squared(n) < 1e-9) return 0; n = normalize(n); if (dot(n, d) > 0) n = -n; r = reflect(d, n); // walls stand upright
    }
    const int N = 28; float far = min(vz * 6, 30000.0), grow = pow(120.0, 1.0 / N), t = far / 120 * (0.75 + 0.5 * fract(52.9829189 * fract(dot(floor(in.pos.xy), float2(0.06711056, 0.00583715))))), last = 0;
    #define SEE(t) ({ float4 c_ = f.viewProj * float4(rel + r * (t), 1); float2 u_ = c_.xy / c_.w * float2(0.5, -0.5) + 0.5; float3(u_, c_.w); })
    for (int i = 0; i < N; i++) {
        float3 p = SEE(t); if (p.z < f.size.z || any(p.xy < 0) || any(p.xy > 1)) break;
        float deep = depth.read(min(uint2(p.xy * f.size.xy), uint2(f.size.xy) - 1)); if (deep <= 0) break; // past the skyline there is only sky
        float there = f.size.z / deep, behind = p.z - there;
        if (behind > 0 && behind < max((t - last) * 1.6, there * 0.03)) {
            float a = last, b = t; for (int k = 0; k < 5; k++) { float m = (a + b) / 2; float3 e = SEE(m); if (e.z > f.size.z / max(depth.read(min(uint2(e.xy * f.size.xy), uint2(f.size.xy) - 1)), 1e-7)) b = m; else a = m; }
            p = SEE(b); float2 edge = smoothstep(0.0, 0.10, min(p.xy, 1 - p.xy)); float4 hit = color.read(min(uint2(p.xy * f.size.xy), uint2(f.size.xy) - 1));
            float w = edge.x * edge.y * smoothstep(1.0, 0.6, t / far) * smoothstep(0.80, 0.97, hit.a) * smoothstep(32000.0, 16000.0, vz); return float4(min(hit.rgb, 20.0) * w, w); // water does not show in water
        }
        last = t; t *= grow;
    }
    return 0;
}
/// Sunlight hanging in the air, followed step by step along each line of sight through the shadows of clouds, hills and buildings. At night the landing light instead. a: distance.
fragment float4 airFS(Full in [[stage_in]], constant Frame &f [[buffer(0)]], depth2d<float> depth [[texture(0)]], texture3d<float> noise [[texture(1)]], depth2d<float> city [[texture(2)]], depth2d<float> hills [[texture(3)]]) {
    float z = depth.read(min(uint2(in.pos.xy) * 4 + 1, uint2(f.size.xy) - 1)), vz = min(f.size.z / max(z, 1e-7), 60000.0);
    float2 n2 = in.uv * float2(2, -2) + float2(-1, 1); float3 ray = f.camDir.xyz + f.camRight.xyz * n2.x + f.camUp.xyz * n2.y; float len = length(ray); float3 d = ray / len, sum = 0;
    float dist = min(vz * len, 26000.0), rise = dot(d, f.up.xyz), top = f.cloud.w > 0.5 ? f.cloud.x : 6000.0, j = fract(52.9829189 * fract(dot(floor(in.pos.xy), float2(0.06711056, 0.00583715))));
    if (f.up.w < top && rise > 0.001) dist = min(dist, (top - f.up.w) / rise); // only the air below the clouds
    if (f.up.w > top) return float4(0, 0, 0, vz);
    if (f.mood.x < 0.5 && f.sunColor.w > -0.01) {
        const int N = f.extra.z > 1.5 ? 26 : 14; float cosT = dot(d, f.sun.xyz), phase = 0.36 / pow(1.64 - 1.6 * cosT, 1.5) + 0.10, usual = f.cloud.w > 0.5 ? 0.66 : 0.90, got = 0;
        for (int i = 0; i < N; i++) {
            float a = float(i) / N, b = float(i + 1) / N, t = dist * mix(a * a, b * b, j), ds = dist * (b * b - a * a); float3 p = d * t;
            float lit = saturate((cloudShade(p, f, noise) - 0.36) / 0.64) * hillShadow(p, f.up.xyz, f, hills);
            if (f.cityInfo.y > 0.5 && t < 4000) { float4 s = f.city * float4(p, 1); if (max(abs(s.x), abs(s.y)) < 0.98) lit *= city.sample_compare(shadowS, s.xy * float2(0.5, -0.5) + 0.5, s.z - f.cityInfo.x * 1.2 * f.cityInfo.z); }
            float thick = 26e-6 * murk(f.up.w + rise * t, f) * exp(-max(f.up.w + rise * t, 0.0) / 1800); got += (lit - usual) * thick * exp(-thick * t) * ds; // brighter in the beams and darker in between
        }
        sum = f.sunColor.rgb * phase * got * (1 - 0.8 * f.land.w);
    } else if (f.beam.w > 0.5) {
        const int N = 20; float reach = min(dist, 500.0), wet = 0.0005 * murk(f.up.w, f) + 0.004 * f.rain.x;
        for (int i = 0; i < N; i++) { float a = float(i) / N, b = float(i + 1) / N, t = reach * mix(a * a, b * b, j); float3 p = d * t; sum += beam(p, normalize(f.beam.xyz - p), f) * wet * reach * (b * b - a * a); }
        sum *= (f.motion.w > 0.5 ? 0.005 : 0.012) * f.fx2.z; // from the cockpit it would hang before the eyes like fog
    }
    return float4(sum, vz);
}
/// Evens out the grain of the steps, but not across the edges of things.
fragment float4 airSoftFS(Full in [[stage_in]], texture2d<float> air [[texture(0)]]) {
    int2 q = int2(in.pos.xy), top = int2(air.get_width(), air.get_height()) - 1; float vz = air.read(uint2(q)).a, total = 0; float3 c = 0;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) { float4 s = air.read(uint2(clamp(q + int2(x, y), int2(0), top))); float w = 1 / (0.05 + abs(s.a - vz) / vz); c += s.rgb * w; total += w; }
    return float4(c / total, vz);
}
/// Blurs along the way each point has moved since the last picture. The player's own aircraft moves with the camera, so it stays sharp.
static float2 moved(float2 uv, float z, constant Frame &f, thread bool &own) {
    float2 n = uv * float2(2, -2) + float2(-1, 1); float3 ray = f.camDir.xyz + f.camRight.xyz * n.x + f.camUp.xyz * n.y; bool far = z <= 0; float vz = far ? 1.0 : f.size.z / z; float4 p = float4(ray * vz, far ? 0 : 1);
    own = !far && vz < f.motion.z; if (!own && !far && f.bodyLow.w > 0.5) { float3 b = (f.body * p).xyz; own = all(b > f.bodyLow.xyz) && all(b < f.bodyHigh.xyz); }
    float4 c = (own ? f.wasPlane : f.was) * p; if (c.w < 1e-4) return 0;
    return uv - (c.xy / c.w * float2(0.5, -0.5) + 0.5);
}
fragment float4 motionFS(Full in [[stage_in]], constant Frame &f [[buffer(0)]], texture2d<float> color [[texture(0)]], depth2d<float> depth [[texture(1)]]) {
    uint2 at = uint2(in.pos.xy); bool own, other; float2 v = moved(in.uv, depth.read(at), f, own) * f.motion.x; float px = length(v * f.size.xy), most = f.motion.y * f.size.x;
    float4 c = color.read(at); if (px < 0.7) return c; if (px > most) { v *= most / px; px = most; }
    int N = clamp(int(px * 0.6) + 3, 4, 14); float j = fract(52.9829189 * fract(dot(floor(in.pos.xy), float2(0.06711056, 0.00583715)))), total = 1;
    for (int i = 0; i < N; i++) {
        float2 p = in.uv + v * ((i + j) / N - 0.5); if (any(p < 0) || any(p > 1)) continue;
        moved(p, depth.read(min(uint2(p * f.size.xy), uint2(f.size.xy) - 1)), f, other); if (other != own) continue; // the aircraft does not smear over the ground, nor the ground over it
        c += color.sample(smoothS, p); total += 1;
    }
    return c / total;
}
/// A quarter-size copy of the picture for the next one's reflections, without the aircraft. a: how much of it counts.
fragment float4 lastFS(Full in [[stage_in]], constant Frame &f [[buffer(0)]], texture2d<float> color [[texture(0)]]) {
    uint2 q = uint2(in.pos.xy) * 4, top = uint2(f.size.xy) - 1; float4 sum = 0;
    for (uint i = 0; i < 4; i++) { float4 c = color.read(min(q + uint2(i & 1, i >> 1) * 2, top)); if (c.a < 1.002 || c.a > 1.012) sum += float4(sound(c.rgb, 20), 1); }
    return sum / 4;
}
/// What is bright enough to glow, plus the beams of light that slip past clouds and mountains.
fragment float4 brightFS(Full in [[stage_in]], constant Frame &f [[buffer(0)]], texture2d<float> color [[texture(0)]], texture2d<float> cloud [[texture(1)]], depth2d<float> depth [[texture(2)]]) {
    float2 e = 1 / f.size.xy; float3 c = 0; float total = 0;
    for (int k = 0; k < 4; k++) { float3 x = sound(color.read(uint2(clamp(in.uv * f.size.xy + float2(k & 1 ? 1 : -1, k & 2 ? 1 : -1), 0.0, f.size.xy - 1))).rgb, 200) * f.grade.rgb; float w = 1 / (1 + max(x.r, max(x.g, x.b))); c += x * w; total += w; } // small sparks must not flicker
    c /= total; float4 k = f.cloud.w > 0.5 ? cloud.sample(smoothS, in.uv) : float4(0, 0, 0, 1); c = sound(c * k.a + k.rgb * f.grade.rgb, 200);
    float most = max(c.r, max(c.g, c.b)), dark = saturate(f.fx2.z); c *= min(smoothstep(mix(0.9, 1.5, dark), mix(2.6, 4.5, dark), most), mix(5.0, 2.6, dark) / max(most, 1e-3)); // at night only real lamps glow, and each a little
    if (f.fx.z > 0.001 && f.extra.z < 0.5) { // only when light in the air is off
        float2 n = in.uv * float2(2, -2) + float2(-1, 1), to = (f.fx.xy - in.uv) * 0.96; float3 d = normalize(f.camDir.xyz + f.camRight.xyz * n.x + f.camUp.xyz * n.y);
        const int N = 28; float j = fract(52.9829189 * fract(dot(in.pos.xy, float2(0.06711056, 0.00583715)))), sum = 0, z = depth.read(uint2(in.uv * f.size.xy));
        for (int i = 0; i < N; i++) { float2 p = in.uv + to * ((i + j) / N); float2 off = abs(p - 0.5); if (max(off.x, off.y) >= 0.5) { sum += 0.6; continue; }
            sum += depth.read(uint2(p * f.size.xy)) > 0 ? 0.0 : f.cloud.w > 0.5 ? cloud.sample(smoothS, p).a : 1.0; }
        float ang = max(dot(d, f.sun.xyz), 0.0), air = z > 0 ? 1 - exp(-f.size.z / z / 9000) : 1.0;
        c += f.sunColor.rgb * f.grade.rgb * f.fx.z * (sum / N) * (pow(ang, 6.0) * 0.10 + pow(ang, 40.0) * 0.22) * air;
    }
    return float4(sound(c, 40), 1);
}
fragment float4 downFS(Full in [[stage_in]], texture2d<float> t [[texture(0)]]) {
    float2 e = 1 / float2(t.get_width(), t.get_height()); float3 c = t.sample(smoothS, in.uv).rgb * 0.25;
    for (int k = 0; k < 4; k++) c += t.sample(smoothS, in.uv + e * 1.4 * float2(k & 1 ? 1 : -1, k & 2 ? 1 : -1)).rgb * 0.1875;
    return float4(c, 1);
}
fragment float4 upFS(Full in [[stage_in]], texture2d<float> t [[texture(0)]]) { // spreads a smaller picture over a larger one, adding to it
    float2 e = 1 / float2(t.get_width(), t.get_height()); float3 c = t.sample(smoothS, in.uv).rgb * 0.25;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) if (x || y) c += t.sample(smoothS, in.uv + e * float2(x, y)).rgb * (x && y ? 0.0625 : 0.125);
    return float4(c * 0.85, 0);
}

/// Drops on the glass in front of the pilot. xy: how far they bend the view, z: how dark their rims are.
static float3 dropIn(float2 p, float2 stretch, float many, float time, float seed) {
    float2 i = floor(p), q = p - i - 0.5; float t = time + hash3(float3(i, seed)).x * 11; float3 h = hash3(float3(i, seed + 3 + floor(t) * 7)); float age = fract(t);
    if (h.z > many) return 0;
    float r = (0.13 + 0.22 * h.x * h.y) * smoothstep(0.0, 0.04, age) * smoothstep(1.0, 0.7, age); float2 e = (q - (h.xy - 0.5) * 0.45) / stretch; e.x *= 1 + 0.25 * sin(e.y * 9 + h.x * 6); float m = length(e) / max(r, 1e-3);
    return m >= 1 ? float3(0) : float3(-e / r * m * r * stretch, smoothstep(0.55, 1.0, m));
}
static float3 drops(float2 a, constant Frame &f) {
    float many = f.glassX.w, t = f.rain.z; float3 o = 0;
    o += dropIn(a * 62, float2(1), many * 0.60, t * 0.31, 11) * float3(1 / 62.0, 1 / 62.0, 1); o += dropIn(a * 27 + 4.3, float2(1, 1.15), many * 0.38, t * 0.23, 29) * float3(1 / 27.0, 1 / 27.0, 1);
    float2 run = float2(a.x * 21 + sin(a.y * 19) * 0.25, a.y * 7 - f.glassY.w); o += dropIn(run, float2(0.55, 1.3), many * 0.45, t * 0.5, 47) * float3(1 / 21.0, 1 / 7.0, 1); // running off along the glass
    return o;
}

// ---- final picture -----------------------------------------------------------------
/// Bright light rolls off to white the way film does (Stephen Hill's fit of the ACES curve).
static float3 film(float3 c) {
    c = float3x3(float3(0.59719, 0.07600, 0.02840), float3(0.35458, 0.90834, 0.13383), float3(0.04823, 0.01566, 0.83777)) * c;
    c = (c * (c + 0.0245786) - 0.000090537) / (c * (0.983729 * c + 0.4329510) + 0.238081);
    return saturate(float3x3(float3(1.60475, -0.10208, -0.00327), float3(-0.53108, 1.10813, -0.07276), float3(-0.07367, -0.00605, 1.07602)) * c);
}
fragment float4 postFS(Full in [[stage_in]], constant Frame &f [[buffer(0)]], texture2d<float> color [[texture(0)]], texture2d<float> cloud [[texture(1)]], texture2d<float> cloudZ [[texture(2)]], depth2d<float> depth [[texture(3)]], texture2d<float> ao [[texture(4)]], texture2d<float> glow [[texture(5)]], texture2d<float> air [[texture(7)]], texture2d<float> mirror [[texture(6)]]) {
    uint2 at = uint2(in.pos.xy); float2 uv = in.uv; float z = depth.read(at), rim = 0;
    if (f.glassX.w > 0.01 && z < f.size.z / 1.4) { // looking out through wet glass
        float2 n = uv * float2(2, -2) + float2(-1, 1); float3 d = normalize(f.camDir.xyz + f.camRight.xyz * n.x + f.camUp.xyz * n.y), g = float3(dot(d, f.glassX.xyz), dot(d, f.glassY.xyz), dot(d, f.glassZ.xyz));
        float3 k = drops(float2(atan2(g.x, g.z), asin(clamp(g.y, -1.0, 1.0))), f);
        if (any(k != 0)) { float2 to = clamp(uv + k.xy * float2(1, -f.size.x / f.size.y) * 5.5 / (2 * length(f.camRight.xyz)), 0.001, 0.999); uint2 there = uint2(to * f.size.xy); float zt = depth.read(there); if (zt < f.size.z / 1.4) { uv = to; at = there; z = zt; rim = k.z; } }
    }
    float4 seen = color.read(at); float3 c = sound(seen.rgb, 1000); if (f.fx2.y > 0.5 && abs(seen.a - 1) > 0.012) { // what is mirrored takes the place of the sky's reflection, smeared up and down as waves do
        float2 way = float2(dot(f.up.xyz, f.camRight.xyz), -dot(f.up.xyz, f.camUp.xyz)); way = way / max(length(way), 1e-4) / f.size.xy; float4 m = 0; float k = abs(1 - seen.a); bool wall = seen.a > 1;
        for (int i = -2; i <= 2; i++) m += mirror.sample(smoothS, uv + way * i * (wall ? 0.5 : 2.2)) * (3 - abs(i)) / 9;
        c = c * (1 - m.a * k / (k + (wall ? 0.22 : 0.04))) + m.rgb * k * (wall ? 1.25 : 1.15);
    }
    bool cloudy = f.cloud.w > 0.5, contact = f.fx.w > 0.5;
    if (cloudy || contact) { // enlarge the half-size clouds and shading without bleeding over nearer things
        float2 sz = floor(f.size.xy / 2), g = uv * sz - 0.5, b = floor(g), w = g - b;
        float4 sum = 0; float total = 0, shade = 0, all = 0, vz = min(f.size.z / max(z, 1e-7), 60000.0);
        for (int y = -1; y <= 2; y++) for (int x = -1; x <= 2; x++) {
            float2 o = float2(x, y), dd = abs(o - w); float wt = max(0.0, 2 - dd.x) * max(0.0, 2 - dd.y); uint2 q = uint2(clamp(b + o, 0.0, sz - 1));
            if (contact) { float2 s = ao.read(q).rg; float k = (0.3 + wt) / (0.02 + abs(s.y - vz) / vz); shade += s.x * k; all += k; }
            if (cloudy) { float cz = cloudZ.read(q).r; wt *= 1 / (1e-4 + abs(cz - z) / max(max(cz, z), 1e-7)); sum += cloud.read(q) * wt; total += wt; } }
        if (contact) { float s = mix(shade / all, 1.0, seen.a > 0.985 && seen.a < 1 ? saturate((1 - seen.a) / 0.007) : 0.0); c *= mix(float3(s), float3(1), 0.10 * (1 - s)); }
        if (cloudy) { sum /= total; c = c * sum.a + sum.rgb; }
    }
    if (f.extra.z > 0.5) { // light in the air, from a quarter-size picture
        float2 sz = floor(f.size.xy / 4), g = uv * sz - 0.5, b = floor(g), w = g - b; float vz = min(f.size.z / max(z, 1e-7), 60000.0), total = 0; float3 sum = 0;
        for (int y = 0; y <= 1; y++) for (int x = 0; x <= 1; x++) { float4 a = air.read(uint2(clamp(b + float2(x, y), 0.0, sz - 1))); float k = (x ? w.x : 1 - w.x) * (y ? w.y : 1 - w.y) + 0.01; k /= 0.02 + abs(a.a - vz) / vz; sum += a.rgb * k; total += k; }
        sum = f.motion.w > 0.5 && z > f.size.z / 1.6 ? float3(0) : sum / total; float dark = max(-dot(sum, float3(0.3, 0.6, 0.1)), 0.0), l0 = max(dot(c, float3(0.3, 0.6, 0.1)), 1e-4); c = c * (1 - min(dark * 0.6 / l0, 0.30)) + max(sum, 0.0);
    }
    c *= f.grade.rgb * (1 - 0.35 * rim);
    if (f.fx2.x > 0) c += sound(glow.sample(smoothS, uv).rgb, 40) * f.fx2.x * (f.motion.w > 0.5 && z > f.size.z / 1.6 ? 0.12 : 1.0); // the glare outside stays outside the cabin
    float l = dot(c, float3(0.2126, 0.7152, 0.0722)); c = max(mix(float3(l), c, f.grade.w * 0.93), 0.0);
    if (f.mood.x > 0.5) { // eyes see hardly any colour in moonlight, only a cool grey; lamps keep theirs
        float dim = smoothstep(0.085, 0.012, max(c.r, max(c.g, c.b))) * smoothstep(1.30, 0.95, c.r / max(c.b, 1e-4)); c = mix(c, l * float3(0.62, 0.96, 1.62), 0.70 * dim);
    }
    c = pow(film(c * 1.42), 1 / 2.2);
    float2 q = in.uv - 0.5; c *= 1 - dot(q, q) * 0.16;
    return float4(c, 1);
}
// The finished picture, a little crisper. The sharpening never goes beyond the colours next door, so no edge gets a halo.
fragment float4 copyFS(Full in [[stage_in]], texture2d<float> t [[texture(0)]]) {
    float2 d = 1 / float2(t.get_width(), t.get_height());
    float3 c = t.sample(smoothS, in.uv).rgb, n = t.sample(smoothS, in.uv - float2(0, d.y)).rgb, s = t.sample(smoothS, in.uv + float2(0, d.y)).rgb, w = t.sample(smoothS, in.uv - float2(d.x, 0)).rgb, e = t.sample(smoothS, in.uv + float2(d.x, 0)).rgb;
    float3 low = min(c, min(min(n, s), min(w, e))), high = max(c, max(max(n, s), max(w, e)));
    return float4(clamp(c + (4 * c - n - s - w - e) * 0.16, low, high), 1);
}

// ---- instruments -------------------------------------------------------------------
struct HudV { float2 pos, uv; float4 color, param; };
struct HudIO { float4 pos [[position]]; float2 uv; float4 color; float4 param [[flat]]; float2 px; };
vertex HudIO hudVS(uint i [[vertex_id]], const device HudV *v [[buffer(0)]], constant float4 &size [[buffer(1)]]) {
    HudIO o; o.pos = float4(v[i].pos / size.xy * float2(2, -2) + float2(-1, 1), 0, 1); o.uv = v[i].uv; o.color = v[i].color; o.param = v[i].param; o.px = v[i].pos; return o;
}
fragment float4 hudFS(HudIO in [[stage_in]], constant float4 &size [[buffer(1)]], constant float4 &clipC [[buffer(2)]], texture2d<float> atlas [[texture(0)]]) {
    int kind = int(in.param.x); float a = 1; float4 c = in.color; float s = size.z; // s = pixels per point
    if (kind == 1) a = atlas.sample(smoothS, in.uv).r;
    else if (kind == 2) a = saturate((in.param.y - abs(in.uv.x)) * s + 0.5);                          // line
    else if (kind == 3) a = saturate((in.param.y - abs(length(in.uv) - in.param.z)) * s + 0.5);       // ring
    else if (kind == 4) {                                                                             // artificial horizon
        float2 q = float2(in.uv.x * in.param.w - in.uv.y * in.param.z, in.uv.x * in.param.z + in.uv.y * in.param.w); float y = q.y + in.param.y;
        c = mix(float4(0.36, 0.61, 0.79, 1), float4(0.49, 0.37, 0.25, 1), saturate(y * s + 0.5));
        c = mix(c, float4(0.96, 0.97, 0.95, 1), saturate((1.0 - abs(y)) * s + 0.5));
        float m = abs(fmod(abs(y) + 7.5, 15.0) - 7.5); if (abs(y) > 7 && abs(y) < 38 && abs(q.x) < 10) c = mix(c, float4(0.96, 0.97, 0.95, 1), saturate((0.5 - m) * s + 0.5));
        a = saturate((46 - length(in.uv)) * s + 0.5);
    } else if (kind == 5) { c = float4(pow(atlas.sample(smoothS, in.uv).rgb, 1 / 2.2) * in.color.rgb, 1); } // map picture
    else if (kind == 6) { float2 q = abs(in.uv) - in.param.yz + in.param.w; a = saturate((in.param.w - length(max(q, 0.0)) - min(max(q.x, q.y), 0.0)) * s + 0.5); } // rounded box
    else if (kind == 8) a = smoothstep(0.28, 1.25, length(in.uv)); // the view closing in under heavy g
    else if (kind == 7) { // the whole Earth. uv: from its middle, in radii; color: the sun as seen there (east, north, up) and whether there is a picture; param: longitude, latitude, radius in points
        float r = length(in.uv), z = sqrt(max(1 - r * r, 0.0)), sa = sin(in.param.z), ca = cos(in.param.z); float2 p = in.uv; float3 n = r < 1 ? float3(p, z) : float3(p / r, 0);
        float day = smoothstep(-0.10, 0.25, dot(n, in.color.xyz)), lit = 0.30 + 0.75 * day;
        float sl = clamp(n.y * ca + n.z * sa, -0.9962, 0.9962), lat = asin(sl), lon = in.param.y + atan2(n.x, n.z * ca - n.y * sa); // the map stops at 85 degrees
        float3 land = float3(0.09, 0.19, 0.33);
        if (in.color.w > 0.5) { float2 uv = float2(fract(lon / (2 * PI) + 0.5), 0.5 - 0.5 * asinh(tan(lat)) / PI); land = atlas.sample(smoothS, uv, level(max(0.0, log2(2048 / (2 * PI * in.param.w * s * max(cos(lat), 0.15)))))).rgb; }
        else { float2 g = abs(fract(float2(lon, lat) * 12 / PI + 0.5) - 0.5) * PI / 12 * in.param.w * float2(cos(lat), 1) / max(z, 0.2); land += 0.16 * saturate(1.0 - min(g.x, g.y)); }
        float3 air = float3(0.35, 0.62, 1.0) * (0.25 + 0.75 * day);
        c.rgb = land * lit * mix(0.78, 1.0, z) + air * 0.55 * pow(1 - z, 3.0);
        float inside = saturate((1 - r) * in.param.w * s + 0.5), halo = exp(-max(r - 1, 0.0) * 38) * 0.6 * (0.25 + 0.75 * day);
        c.rgb = mix(air, c.rgb, inside); c.a = 1; a = mix(halo, 1.0, inside);
    }
    if (clipC.z > 0) { // the map: round, or square with a width and height
        float2 q = abs(in.px - clipC.xy); float r = 10;
        float2 k = q - clipC.zw + r;
        a *= saturate((clipC.w > 0 ? r - length(max(k, 0.0)) - min(max(k.x, k.y), 0.0) : clipC.z - length(q)) * s + 0.5);
    }
    return float4(c.rgb, 1) * c.a * a;
}
