// Everything in the 3D view: the metallic PBR keycaps, the letters standing
// behind them and the floor. Keys are one instanced draw: instance 0 is the base
// plate, the rest are keys. Letters are one draw per shard. Cook-Torrance GGX for the lamps and for the lights each hit
// leaves behind; a procedural studio (softboxes on a ceiling) for reflections.

struct Uniforms {
    viewProj: mat4x4<f32>,
    eye: vec4<f32>,                       // xyz, w = time
    lightPos: array<vec4<f32>, 8>,        // xyz in board space, w = intensity
    lightColor: array<vec4<f32>, 8>,
    ripples: array<vec4<f32>, 4>,         // x, z, age, strength
    word: vec4<f32>,                      // half width, height, z, floor y
    ember: vec4<f32>,                     // light the cracks throw on the floor
    board: vec4<f32>,                     // keyboard tilt cos, sin; drop; z of its back edge
};

@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var legends: texture_2d<f32>;
@group(0) @binding(2) var legendSampler: sampler;

const CORNER: f32 = 0.2;
const PI: f32 = 3.14159265;
// Toward the lamp that shapes the letters and throws their shadows.
const KEY_LIGHT = vec3<f32>(-1.0, 0.55, 0.75);

// Keys live and are lit in board space, where the keyboard lies flat.
fn fromBoard(p: vec3<f32>) -> vec3<f32> {
    let up = p.y - u.word.w;
    let along = p.z - u.board.w;
    return vec3<f32>(p.x, u.word.w - u.board.z + up * u.board.x - along * u.board.y, u.board.w + up * u.board.y + along * u.board.x);
}

fn turnToBoard(d: vec3<f32>) -> vec3<f32> {
    return vec3<f32>(d.x, d.y * u.board.x + d.z * u.board.y, d.z * u.board.x - d.y * u.board.y);
}

fn toBoard(p: vec3<f32>) -> vec3<f32> {
    let foot = vec3<f32>(0.0, u.word.w, u.board.w);
    return turnToBoard(p - foot + vec3<f32>(0.0, u.board.z, 0.0)) + foot;
}

struct VIn {
    @location(0) outline: vec4<f32>,      // corner sign x/z, outward dir x/z
    @location(1) ring: vec4<f32>,         // inset, height 0..1, scale to centre, normal angle
    @location(2) center: vec4<f32>,       // xyz, w = half width
    @location(3) shape: vec4<f32>,        // half depth, height, press, legend cell (-1 none)
    @location(4) metal: vec4<f32>,        // F0 rgb, roughness
    @location(5) glow: vec4<f32>,         // emissive rgb, w = legend brightness
};

struct VOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) world: vec3<f32>,
    @location(1) normal: vec3<f32>,
    @location(2) local: vec3<f32>,        // x, z from key centre; height 0..1
    @location(3) metal: vec4<f32>,
    @location(4) glow: vec4<f32>,
    @location(5) @interpolate(flat) cell: f32,
};

@vertex
fn vs_main(v: VIn) -> VOut {
    let halfSize = vec2<f32>(v.center.w, v.shape.x);
    let flat2 = (v.outline.xy * (halfSize - vec2<f32>(CORNER)) + v.outline.zw * (CORNER - v.ring.x)) * v.ring.z;

    // Keycaps are dished, so each one catches its own highlight.
    let isKey = step(0.0, v.shape.w);
    let dish = isKey * 0.05 * (1.0 - v.ring.z * v.ring.z) * step(0.999, v.ring.y);
    var y = v.ring.y * v.shape.y - dish - v.shape.z * 0.3;

    for (var i = 0; i < 4; i++) {
        let r = u.ripples[i];
        let d = distance(v.center.xz, r.xy) - r.z * 15.0;
        y += isKey * r.w * exp(-d * d * 0.7) * exp(-r.z * 2.2);
    }

    var n = vec3<f32>(v.outline.z * cos(v.ring.w), sin(v.ring.w), v.outline.w * cos(v.ring.w));
    let onTop = step(0.999, v.ring.y) * isKey;
    n -= onTop * vec3<f32>(flat2.x / halfSize.x, 0.0, flat2.y / halfSize.y) * 0.16 * vec3<f32>(min(1.0, 0.5 / halfSize.x), 0.0, 1.0);

    var out: VOut;
    let world = vec3<f32>(v.center.x + flat2.x, v.center.y + y, v.center.z + flat2.y);
    out.clip = u.viewProj * vec4<f32>(fromBoard(world), 1.0);
    out.world = world;
    out.normal = n;
    out.local = vec3<f32>(flat2, v.ring.y);
    out.metal = v.metal;
    out.glow = v.glow;
    out.cell = v.shape.w;
    return out;
}

fn hash(p: vec2<f32>) -> f32 {
    return fract(sin(dot(p, vec2<f32>(127.1, 311.7))) * 43758.5453);
}

fn softbox(p: vec2<f32>, c: vec2<f32>, h: vec2<f32>, blur: f32) -> f32 {
    let d = abs(p - c) - h;
    return (1.0 - smoothstep(-blur, blur, d.x)) * (1.0 - smoothstep(-blur, blur, d.y));
}

// What the metal sees: reflections meet softboxes on a ceiling 5 units up, so
// they slide from key to key instead of tinting the whole board alike.
fn studio(world: vec3<f32>, r: vec3<f32>, rough: f32) -> vec3<f32> {
    let up = clamp(r.y * 0.5 + 0.5, 0.0, 1.0);
    var c = mix(vec3<f32>(0.012, 0.012, 0.02), vec3<f32>(0.10, 0.12, 0.17), up * up);
    c += vec3<f32>(0.20, 0.10, 0.06) * exp(-abs(r.y) * 5.0);
    if (r.y > 0.04) {
        let hit = world.xz + r.xz * (5.0 / r.y);
        let blur = 0.35 + rough * 5.0;
        c += vec3<f32>(1.35, 1.3, 1.25) * softbox(hit, vec2<f32>(-1.0, -4.5), vec2<f32>(6.5, 0.8), blur);
        c += vec3<f32>(0.5, 1.0, 1.5) * softbox(hit, vec2<f32>(6.5, -3.4), vec2<f32>(0.8, 4.0), blur);
        c += vec3<f32>(1.5, 0.45, 0.25) * softbox(hit, vec2<f32>(-8.0, -3.0), vec2<f32>(0.8, 4.0), blur);
    }
    return c;
}

fn ggx(n: vec3<f32>, v: vec3<f32>, l: vec3<f32>, f0: vec3<f32>, rough: f32) -> vec3<f32> {
    let h = normalize(v + l);
    let nl = max(dot(n, l), 0.0);
    let nv = max(dot(n, v), 0.001);
    let nh = max(dot(n, h), 0.0);
    let a = rough * rough;
    let a2 = a * a;
    let dd = nh * nh * (a2 - 1.0) + 1.0;
    let d = a2 / (PI * dd * dd);
    let k = (rough + 1.0) * (rough + 1.0) / 8.0;
    let g = 1.0 / ((nl * (1.0 - k) + k) * (nv * (1.0 - k) + k) * 4.0);
    let f = f0 + (vec3<f32>(1.0) - f0) * pow(1.0 - max(dot(h, v), 0.0), 5.0);
    return f * (d * g * nl);
}

fn aces(x: vec3<f32>) -> vec3<f32> {
    return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), vec3<f32>(0.0), vec3<f32>(1.0));
}

// The lights each hit leaves behind, on keys and letters alike. In board space.
fn hitLights(world: vec3<f32>, n: vec3<f32>, v: vec3<f32>, f0: vec3<f32>, rough: f32) -> vec3<f32> {
    var c = vec3<f32>(0.0);
    for (var k = 0; k < 8; k++) {
        let power = u.lightPos[k].w;
        if (power > 0.003) {
            let d = u.lightPos[k].xyz - world;
            let falloff = power / (1.0 + dot(d, d) * 1.4);
            let l = normalize(d);
            let spec = ggx(n, v, l, f0, max(rough, 0.35)) * 5.0;
            let sheen = f0 * max(dot(n, l), 0.0) * 0.9;
            c += (spec + sheen) * u.lightColor[k].rgb * falloff;
        }
    }
    return c;
}

@fragment
fn fs_main(i: VOut) -> @location(0) vec4<f32> {
    let isKey = step(0.0, i.cell);

    // Brushed grain along x, strongest on the flat tops.
    let grain = hash(vec2<f32>(floor(i.world.x * 2.0), floor(i.world.z * 260.0))) - 0.5;
    let n = normalize(i.normal + vec3<f32>(0.0, 0.0, grain * 0.008));
    let v = normalize(toBoard(u.eye.xyz) - i.world);
    let r = reflect(-v, n);
    var rough = clamp(i.metal.w + grain * 0.03, 0.08, 1.0);
    var f0 = i.metal.rgb;

    // The legend atlas is drawn by Rive's own text renderer.
    let cell = max(i.cell, 0.0);
    let uv = clamp(i.local.xy / 0.62 + vec2<f32>(0.5), vec2<f32>(0.01), vec2<f32>(0.99));
    let atlasUv = (vec2<f32>(cell % 8.0, floor(cell / 8.0)) + uv) / 8.0;
    let top = step(0.9, i.local.z) * step(0.5, n.y) * isKey;
    let mask = textureSample(legends, legendSampler, atlasUv).a * top;
    // Engraved edge: a dark lip round the letter keeps it readable on bright metal.
    let lip = 0.0045;
    let around = max(
        max(textureSample(legends, legendSampler, atlasUv + vec2<f32>(lip, lip)).a,
            textureSample(legends, legendSampler, atlasUv + vec2<f32>(-lip, lip)).a),
        max(textureSample(legends, legendSampler, atlasUv + vec2<f32>(lip, -lip)).a,
            textureSample(legends, legendSampler, atlasUv + vec2<f32>(-lip, -lip)).a)) * top;

    // Cheap occlusion: key sides darken toward the plate.
    let ao = mix(0.75, mix(0.12, 1.0, smoothstep(0.0, 0.95, i.local.z)), isKey);

    let nv = max(dot(n, v), 0.0);
    let fresnel = f0 + (max(vec3<f32>(1.0 - rough), f0) - f0) * pow(1.0 - nv, 5.0);
    var c = studio(i.world, r, rough) * fresnel * ao;
    c += ggx(n, v, normalize(vec3<f32>(-0.5, 0.9, 0.35)), f0, rough) * vec3<f32>(2.6, 2.4, 2.2) * ao;
    c += ggx(n, v, normalize(vec3<f32>(0.7, 0.5, -0.6)), f0, rough) * vec3<f32>(0.9, 1.5, 2.2) * ao;

    c += hitLights(i.world, n, v, f0, rough) * mix(0.5, 1.0, ao);

    // Light leaking out from under the cap, and the legend itself.
    c += i.glow.rgb * isKey * (pow(1.0 - i.local.z, 2.0) * 1.6 + 0.10);
    let ink = vec3<f32>(0.75, 0.78, 0.82) * i.glow.w + i.glow.rgb * 1.5;
    c *= 1.0 - 0.88 * around;
    c = mix(c, ink, mask);

    return vec4<f32>(pow(aces(c), vec3<f32>(1.0 / 2.2)), 1.0);
}

// ---- Letters ---------------------------------------------------------------

struct Shard {
    row0: vec4<f32>,
    row1: vec4<f32>,
    row2: vec4<f32>,
    glow: vec4<f32>,                      // rgb, heat
    look: vec4<f32>,                      // cracked, next to type, missed, seed
};
@group(1) @binding(0) var<uniform> shard: Shard;

struct LetterOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) world: vec3<f32>,
    @location(1) normal: vec3<f32>,
    @location(2) local: vec4<f32>,        // xyz, kind: 0 polished, 1 broken, 2 core
    @location(3) rim: f32,
};

@vertex
fn vs_letter(@location(0) position: vec4<f32>, @location(1) normal: vec4<f32>) -> LetterOut {
    let p = vec4<f32>(position.xyz, 1.0);
    let world = vec3<f32>(dot(shard.row0, p), dot(shard.row1, p), dot(shard.row2, p));
    var out: LetterOut;
    out.clip = u.viewProj * vec4<f32>(world, 1.0);
    out.world = world;
    out.normal = vec3<f32>(dot(shard.row0.xyz, normal.xyz), dot(shard.row1.xyz, normal.xyz), dot(shard.row2.xyz, normal.xyz));
    out.local = position;
    out.rim = normal.w;
    return out;
}

// Distance to the nearest border of a jittered cell grid: cracks in the core.
fn veins(p: vec2<f32>) -> f32 {
    let cell = floor(p);
    var a = 9.0;
    var b = 9.0;
    for (var y = -1; y <= 1; y++) {
        for (var x = -1; x <= 1; x++) {
            let c = cell + vec2<f32>(f32(x), f32(y));
            let d = length(c + vec2<f32>(hash(c), hash(c + 17.3)) - p);
            if (d < a) { b = a; a = d; } else { b = min(b, d); }
        }
    }
    return b - a;
}

@fragment
fn fs_letter(i: LetterOut) -> @location(0) vec4<f32> {
    let heat = shard.glow.w;
    let glow = shard.glow.rgb;
    let white = vec3<f32>(dot(glow, vec3<f32>(0.3, 0.5, 0.2)) + 0.12);
    if (i.local.w > 0.5) {
        // Molten: hot veins over a darker body, brighter still right after the hit.
        let q = i.local.xy * 6.0 + vec2<f32>(i.local.z * 5.0, i.local.z * 3.0) + shard.look.w;
        let line = 1.0 - smoothstep(0.0, 0.16, veins(q));
        let soft = exp(-veins(q) * 5.0);
        let c = glow * (0.16 + 0.75 * soft) * heat + (glow + white * 1.5) * line * heat * 1.2;
        return vec4<f32>(pow(aces(c), vec3<f32>(1.0 / 2.2)), 1.0);
    }
    var n = normalize(i.normal);
    let v = normalize(u.eye.xyz - i.world);
    let r = reflect(-v, n);
    let cracked = shard.look.x;
    // Untyped letters are bright brushed silver; spent ones go dark round their core.
    let base = mix(vec3<f32>(0.74, 0.79, 0.90), vec3<f32>(0.045, 0.065, 0.16), cracked);
    let f0 = mix(vec3<f32>(0.55, 0.60, 0.70), vec3<f32>(0.16, 0.20, 0.34), cracked);
    let rough = 0.36;
    let l = normalize(KEY_LIGHT);
    let height = clamp((i.world.y - u.word.w) / max(u.word.y, 0.01), 0.0, 1.0);
    let ao = mix(0.55, 1.0, smoothstep(0.0, 0.45, height));
    var c = base * (0.16 + 0.12 * n.y + 0.62 * max(dot(n, l), 0.0)) * ao;
    c += ggx(n, v, l, f0, rough) * vec3<f32>(1.5, 1.5, 1.45);
    c += ggx(n, v, normalize(vec3<f32>(0.8, 0.35, 0.3)), f0, rough) * vec3<f32>(0.3, 0.8, 1.7);
    // A tall light panel in front, so faces carry a slow vertical gradient.
    c += f0 * vec3<f32>(0.30, 0.36, 0.50) * smoothstep(-0.9, 0.2, r.y) * max(r.z, 0.0) * ao;
    c += f0 * i.rim * vec3<f32>(0.35, 0.42, 0.55) * max(n.y + 0.4, 0.0);
    c += hitLights(toBoard(i.world), turnToBoard(n), turnToBoard(v), f0, rough) * 0.8;
    // Cracked letters are lit from inside along their edges.
    c += glow * heat * cracked * (0.05 + 0.30 * i.rim);
    let next = vec3<f32>(0.10, 0.31, 1.0);
    let pulse = 0.75 + 0.25 * sin(u.eye.w * 9.0);
    c = mix(c, c * vec3<f32>(0.50, 0.72, 1.15) + next * (0.10 + 1.1 * i.rim) * pulse, shard.look.y);
    c = mix(c, vec3<f32>(0.95, 0.07, 0.07), shard.look.z * 0.75);
    return vec4<f32>(pow(aces(c), vec3<f32>(1.0 / 2.2)), 1.0);
}

// ---- Floor -----------------------------------------------------------------

struct FloorOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) world: vec3<f32>,
};

@vertex
fn vs_floor(@builtin(vertex_index) index: u32) -> FloorOut {
    let corner = vec2<f32>(f32(index & 1u), f32(index >> 1u));
    let world = vec3<f32>(mix(-30.0, 30.0, corner.x), u.word.w, mix(-22.0, 4.0, corner.y));
    var out: FloorOut;
    out.clip = u.viewProj * vec4<f32>(world, 1.0);
    out.world = world;
    return out;
}

fn boxDistance(p: vec2<f32>, half: vec2<f32>) -> f32 {
    return length(max(abs(p) - half, vec2<f32>(0.0)));
}

// Where a floor point sits in the shadow map.
fn shadowUv(p: vec2<f32>) -> vec2<f32> {
    return vec2<f32>((p.x + 8.0) / 22.0, (p.y + 12.0) / 10.0);
}

@vertex
fn vs_shadow(@location(0) position: vec4<f32>, @location(1) normal: vec4<f32>) -> @builtin(position) vec4<f32> {
    let p = vec4<f32>(position.xyz, 1.0);
    let world = vec3<f32>(dot(shard.row0, p), dot(shard.row1, p), dot(shard.row2, p));
    // Slide along the light until the point lands on the floor.
    let fall = max(world.y - u.word.w, 0.0) / KEY_LIGHT.y;
    let uv = shadowUv(world.xz - KEY_LIGHT.xz * fall);
    return vec4<f32>(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.5, 1.0);
}

@fragment
fn fs_shadow() -> @location(0) vec4<f32> {
    return vec4<f32>(1.0);
}

@group(2) @binding(0) var shadowMap: texture_2d<f32>;
@group(2) @binding(1) var shadowSampler: sampler;

// Crisp at the foot of the letters, softer the further the shadow has run.
fn letterShadow(p: vec2<f32>) -> f32 {
    let run = clamp((u.word.z - p.y) / 2.5, 0.0, 1.0);
    let radius = mix(0.04, 0.30, run);
    let spin = hash(p * 91.7) * 0.5;
    var sum = 0.0;
    for (var k = 0; k < 20; k++) {
        let a = (f32(k) + spin) * 2.39996;
        let r = sqrt((f32(k) + 0.5) / 20.0) * radius;
        sum += textureSampleLevel(shadowMap, shadowSampler, shadowUv(p + vec2<f32>(cos(a), sin(a)) * r), 0.0).a;
    }
    return sum / 20.0 * mix(0.98, 0.9, run);
}

// A pool of studio light on the floor, so there is something to cast shadows on.
// Output is premultiplied; it fades into the 2D backdrop.
@fragment
fn fs_floor(i: FloorOut) -> @location(0) vec4<f32> {
    let p = i.world.xz;
    let near = boxDistance(p - vec2<f32>(0.0, u.word.z), vec2<f32>(u.word.x, u.word.y * 0.16));
    let board = boxDistance(p, vec2<f32>(5.35, 2.35));
    let q = (p - vec2<f32>(0.0, -5.5)) / vec2<f32>(13.0, 9.0);
    let pool = exp(-dot(q, q) * 1.6);
    let there = step(0.01, u.word.x);
    let contact = there * 0.55 * exp(-near * 5.0);
    let shade = (1.0 - letterShadow(p)) * (1.0 - contact) * (1.0 - 0.45 * exp(-board * 1.8));
    let lit = vec3<f32>(0.095, 0.205, 0.700) * shade + vec3<f32>(0.003, 0.004, 0.018);
    let glow = u.ember.rgb * there * exp(-near * 1.1) * 0.30;
    let c = pow(aces(lit * 1.25 + glow), vec3<f32>(1.0 / 2.2));
    // Gone before the quad ends, so its near edge never shows.
    let cover = clamp(pool * 1.15, 0.0, 1.0) * (1.0 - smoothstep(-2.5, 3.5, p.y));
    return vec4<f32>(c * cover, cover);
}
