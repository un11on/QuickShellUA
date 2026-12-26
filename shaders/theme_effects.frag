#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 uSize;
    float uTime;
    float uIntensity;
    float uParticleType;
    float uDensity;
    float uSpeed;
    float uGravity;
    float uWind;
    float uAurora;
    float uGlint;
    float uAmbient;
    float uRadius;
    vec4 uColor1;
    vec4 uColor2;
    vec4 uColor3;
};

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}

// Single-pass tiled procedural particle layer (O(1) per pixel regardless of particle count!)
float particleLayer(vec2 px, float cellSize, float layerSeed, float t, int pType) {
    float dirY = (uGravity < 0.0) ? -1.0 : 1.0;
    float fallSpd = max(12.0, abs(uGravity) * 34.0 + 16.0) * max(0.35, uSpeed);
    float windSpd = uWind * 28.0 * max(0.35, uSpeed);

    vec2 p = px;
    if (pType == 4) {
        // Slanted raindrop
        p.x -= t * (windSpd + 22.0);
        p.y -= t * fallSpd * 3.2;
    } else if (pType == 2 || pType == 8) {
        // Gentle starfield drift
        p.x -= t * 3.0 * layerSeed;
        p.y -= t * 2.0 * dirY;
    } else {
        p.x -= t * windSpd;
        p.y -= t * fallSpd * dirY;
    }

    vec2 cell = floor(p / cellSize);
    vec2 local = fract(p / cellSize) - 0.5;

    float h = hash12(cell + layerSeed * 19.7);
    if (h > uDensity) {
        return 0.0;
    }

    vec2 rnd = hash22(cell + layerSeed * 41.3);
    vec2 offset = (rnd - 0.5) * 0.62;

    // Gentle sinusoidal sway for snow, leaves, petals, fireflies, mist
    if (pType == 1 || pType == 3 || pType == 5 || pType == 6) {
        float swayAmp = (pType == 5) ? 0.18 : 0.11;
        offset.x += sin(t * (1.2 + rnd.x * 1.4) + rnd.y * 6.2831) * swayAmp;
    }

    vec2 d = (local - offset) * cellSize;
    float twinkle = 0.65 + 0.35 * sin(t * (1.6 + rnd.x * 2.2) + rnd.y * 6.2831);
    float sz = (2.2 + rnd.y * 3.0) * (0.75 + 0.35 * layerSeed);

    if (pType == 1) {
        // Snowflake: soft core + subtle 6-axis crystal glint
        float r = length(d);
        float core = smoothstep(sz * 0.95, sz * 0.15, r);
        float ang = atan(d.y, d.x) + t * (0.4 - rnd.x * 0.8);
        float rays = pow(abs(cos(ang * 3.0)), 6.0) * smoothstep(sz * 1.45, 0.0, r) * 0.55;
        return (core + rays) * twinkle;
    } else if (pType == 2 || pType == 8) {
        // 4-point twinkling star
        float r = length(d);
        float starCross = exp(-abs(d.x) * 1.4 / max(1.0, sz * 0.45)) * exp(-abs(d.y) * 0.35 / max(1.0, sz * 0.6))
                        + exp(-abs(d.y) * 1.4 / max(1.0, sz * 0.45)) * exp(-abs(d.x) * 0.35 / max(1.0, sz * 0.6));
        float dotCore = smoothstep(sz * 0.65, 0.0, r);
        return clamp((dotCore + starCross * 0.45) * twinkle, 0.0, 1.0);
    } else if (pType == 3) {
        // Rotating leaf / petal ellipse
        float ang = t * (0.8 + rnd.x) + rnd.y * 6.2831;
        float ca = cos(ang), sa = sin(ang);
        vec2 rd = vec2(d.x * ca - d.y * sa, d.x * sa + d.y * ca);
        float e = length(vec2(rd.x / (sz * 0.65), rd.y / (sz * 1.35)));
        return smoothstep(1.0, 0.25, e) * (0.65 + 0.35 * twinkle);
    } else if (pType == 4) {
        // Raindrop streak
        vec2 rd = vec2(d.x + d.y * 0.18, d.y);
        float e = length(vec2(rd.x / 1.1, rd.y / (sz * 2.4)));
        return smoothstep(1.0, 0.15, e) * 0.75;
    } else if (pType == 5) {
        // Glowing firefly with soft outer halo
        float r = length(d);
        float halo = smoothstep(sz * 2.4, 0.0, r) * 0.35;
        float core = smoothstep(sz * 0.7, 0.0, r);
        return (core + halo) * twinkle;
    } else if (pType == 6) {
        // Soft drifting mist wisp
        float e = length(vec2(d.x / (sz * 3.8), d.y / (sz * 1.5)));
        return smoothstep(1.0, 0.0, e) * 0.32 * twinkle;
    } else {
        // Glare / soft luminous dot
        float r = length(d);
        return smoothstep(sz * 0.85, 0.0, r) * twinkle;
    }
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 px = uv * uSize;
    vec4 col = vec4(0.0);

    // 1. Ambient corner glows (replaces 4 nested QML Rectangles)
    if (uAmbient > 0.005) {
        vec2 dTR = (px - vec2(uSize.x, 0.0)) / max(120.0, min(uSize.x, uSize.y) * 0.75);
        float gTR = smoothstep(1.15, 0.0, length(dTR)) * 0.34 * uAmbient;
        col.rgb += uColor3.rgb * gTR;
        col.a += gTR;

        vec2 dBL = (px - vec2(0.0, uSize.y)) / max(100.0, min(uSize.x, uSize.y) * 0.58);
        float gBL = smoothstep(1.1, 0.0, length(dBL)) * 0.24 * uAmbient;
        col.rgb += uColor2.rgb * gBL;
        col.a += gBL;
    }

    // 2. Solar nebula mode (replaces SolarBackdrop 8x Repeater + nebula Rectangles)
    int pType = int(uParticleType + 0.5);
    if (pType == 8) {
        vec2 c1 = (uv - vec2(0.5, 0.5)) * vec2(uSize.x / max(1.0, uSize.y), 1.0);
        float neb1 = smoothstep(0.62, 0.0, length(c1)) * uColor2.a;
        vec2 c2 = (uv - vec2(0.5, 0.42)) * vec2(uSize.x / max(1.0, uSize.y), 1.0);
        float neb2 = smoothstep(0.38, 0.0, length(c2)) * uColor3.a;
        col.rgb += uColor2.rgb * neb1 + uColor3.rgb * neb2;
        col.a += neb1 + neb2;
    }

    // 3. Winter Aurora ribbon (single smooth GPU wave, replaces 240Hz QML SequentialAnimation)
    if (uAurora > 0.5) {
        float topMask = smoothstep(0.52, 0.0, uv.y);
        float wave1 = sin(uv.x * 4.2 + uTime * 0.38) * 0.5 + 0.5;
        float wave2 = sin(uv.x * 6.5 - uTime * 0.27 + 1.4) * 0.5 + 0.5;
        float band = topMask * smoothstep(0.0, 0.22, uv.x) * smoothstep(1.0, 0.78, uv.x);
        float a1 = band * (0.35 + 0.65 * wave1) * min(0.26, 0.19 * uIntensity);
        float a2 = band * (0.30 + 0.70 * wave2) * min(0.20, 0.14 * uIntensity);
        col.rgb += mix(uColor1.rgb, uColor2.rgb, uv.x) * a1 + uColor3.rgb * a2;
        col.a += a1 + a2;
    }

    // 4. Procedural 2-layer parallax particles (replaces CPU Canvas + JS Timer!)
    if (pType > 0 && uDensity > 0.01) {
        float farLayer = particleLayer(px, 86.0, 0.65, uTime * 0.62, pType) * 0.52;
        float nearLayer = particleLayer(px, 124.0, 1.15, uTime, pType) * 0.88;
        float pMask = clamp((farLayer + nearLayer) * uIntensity, 0.0, 1.0);
        vec3 pCol = mix(uColor1.rgb, uColor2.rgb, clamp(nearLayer, 0.0, 1.0) * 0.35);
        col.rgb += pCol * pMask;
        col.a += pMask;
    }

    // 5. Rare icy glass glint sweep (replaces 240Hz QML SequentialAnimation)
    if (uGlint > 0.5) {
        float cycle = mod(uTime, 9.0);
        if (cycle < 1.5) {
            float prog = cycle / 1.5;
            float sweepPos = -0.25 + prog * 1.5;
            float diag = uv.x + uv.y * 0.32;
            float glint = smoothstep(0.08, 0.0, abs(diag - sweepPos)) * 0.11 * uIntensity;
            col.rgb += vec3(0.90, 0.97, 1.0) * glint;
            col.a += glint;
        }
    }

    // 6. Analytical rounded-rectangle SDF clip (zero extra FBO / layer.enabled!)
    if (uRadius > 0.5) {
        float r = min(uRadius, min(uSize.x, uSize.y) * 0.5);
        vec2 halfSz = uSize * 0.5;
        vec2 q = abs(px - halfSz) - (halfSz - vec2(r));
        float sdf = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
        float rMask = 1.0 - smoothstep(-0.75, 0.75, sdf);
        col *= rMask;
    }

    col.a = clamp(col.a, 0.0, 1.0);
    // Qt6 ShaderEffect expects premultiplied alpha output
    fragColor = vec4(col.rgb * qt_Opacity, col.a * qt_Opacity);
}
