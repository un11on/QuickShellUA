#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 uSize;
    float uStyle;
    float uBarCount;
    vec4 uColor1;
    vec4 uColor2;
    vec4 uB0;
    vec4 uB1;
    vec4 uB2;
    vec4 uB3;
    vec4 uB4;
    vec4 uB5;
    vec4 uB6;
    vec4 uB7;
};

float getBar(int idx) {
    int i = clamp(idx, 0, 31);
    int g = i >> 2;
    int c = i & 3;
    vec4 v = uB0;
    if (g == 1) v = uB1;
    else if (g == 2) v = uB2;
    else if (g == 3) v = uB3;
    else if (g == 4) v = uB4;
    else if (g == 5) v = uB5;
    else if (g == 6) v = uB6;
    else if (g == 7) v = uB7;
    if (c == 0) return v.x;
    if (c == 1) return v.y;
    if (c == 2) return v.z;
    return v.w;
}

// Sample smooth interpolated spectrum across [0..1]
float sampleSpectrum(float x, float count) {
    float pos = clamp(x, 0.0, 1.0) * max(1.0, count - 1.0);
    int i0 = int(floor(pos));
    int i1 = min(int(count) - 1, i0 + 1);
    float f = smoothstep(0.0, 1.0, fract(pos));
    // Map active bar count cleanly across 32 bins
    int b0 = int(floor(float(i0) * 32.0 / max(1.0, count)));
    int b1 = int(floor(float(i1) * 32.0 / max(1.0, count)));
    return mix(getBar(b0), getBar(b1), f);
}

// Signed distance to a rounded box centered at origin with half-extents b and corner radius r
float sdRoundBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
    vec2 size = max(uSize, vec2(1.0));
    vec2 uv = qt_TexCoord0;
    // yUp: 0 at bottom, 1 at top
    float yUp = 1.0 - uv.y;
    vec2 px = vec2(uv.x * size.x, yUp * size.y);

    float count = clamp(uBarCount, 4.0, 32.0);
    int style = int(floor(uStyle + 0.5));

    vec3 c1 = uColor1.rgb;
    vec3 c2 = uColor2.rgb;

    vec3 outRgb = vec3(0.0);
    float outAlpha = 0.0;

    if (style == 0) {
        // Style 0: Rounded Bars with vertical gradient & subtle glow
        float slotW = size.x / count;
        int idx = clamp(int(floor(uv.x * count)), 0, int(count) - 1);
        int bin = int(floor((float(idx) + 0.5) * 32.0 / count));
        float amp = clamp(getBar(bin), 0.0, 1.0);

        float barW = max(1.5, slotW * 0.62);
        float minH = min(size.y * 0.14, 3.0);
        float barH = max(minH, amp * (size.y - 2.0));
        float radius = min(barW * 0.5, barH * 0.5);

        vec2 center = vec2((float(idx) + 0.5) * slotW, barH * 0.5 + 1.0);
        float d = sdRoundBox(px - center, vec2(barW * 0.5, barH * 0.5), radius);

        float fill = 1.0 - smoothstep(-0.6, 0.8, d);
        float glow = exp(-max(d, 0.0) * 0.35) * 0.28 * (0.3 + 0.7 * amp);

        float gradT = clamp(yUp / max(0.18, amp), 0.0, 1.0);
        vec3 col = mix(c1, c2, gradT * 0.85);
        // Subtle bright top highlight
        col += vec3(0.16) * smoothstep(0.75, 1.0, gradT) * amp;

        outAlpha = clamp(fill + glow, 0.0, 1.0);
        outRgb = col;
    } else if (style == 1) {
        // Style 1: Mirror — symmetric rounded wave bars expanding from vertical center
        float slotW = size.x / count;
        int idx = clamp(int(floor(uv.x * count)), 0, int(count) - 1);
        int bin = int(floor((float(idx) + 0.5) * 32.0 / count));
        float amp = clamp(getBar(bin), 0.0, 1.0);

        float barW = max(1.5, slotW * 0.60);
        float minH = min(size.y * 0.18, 4.0);
        float barH = max(minH, amp * (size.y - 2.0));
        float radius = min(barW * 0.5, barH * 0.5);

        vec2 center = vec2((float(idx) + 0.5) * slotW, size.y * 0.5);
        float d = sdRoundBox(px - center, vec2(barW * 0.5, barH * 0.5), radius);

        float fill = 1.0 - smoothstep(-0.6, 0.8, d);
        float glow = exp(-max(d, 0.0) * 0.32) * 0.30 * (0.25 + 0.75 * amp);

        float distCenter = abs(yUp - 0.5) * 2.0;
        vec3 col = mix(c1, c2, clamp(distCenter, 0.0, 1.0));
        col += vec3(0.14) * smoothstep(0.55, 1.0, distCenter) * amp;

        outAlpha = clamp(fill + glow, 0.0, 1.0);
        outRgb = col;
    } else {
        // Style 2: Wave — smooth filled wave with glowing neon crest
        float amp = sampleSpectrum(uv.x, count);
        float waveY = 0.08 + amp * 0.84;
        float distPx = (yUp - waveY) * size.y;

        // Filled body under curve
        float body = 1.0 - smoothstep(-1.0, 1.2, distPx);
        float bodyGrad = clamp(yUp / max(0.15, waveY), 0.0, 1.0);
        float bodyAlpha = body * (0.18 + 0.58 * bodyGrad);

        // Crisp neon crest line + halo
        float line = exp(-abs(distPx) * 0.85);
        float halo = exp(-abs(distPx) * 0.22) * 0.32 * (0.35 + 0.65 * amp);

        vec3 baseCol = mix(c1, c2, clamp(uv.x * 0.65 + bodyGrad * 0.35, 0.0, 1.0));
        vec3 crestCol = mix(c2, vec3(1.0), 0.35);

        outAlpha = clamp(bodyAlpha + line * 0.95 + halo, 0.0, 1.0);
        outRgb = mix(baseCol, crestCol, clamp(line * 0.85, 0.0, 1.0));
    }

    float finalA = clamp(outAlpha * qt_Opacity, 0.0, 1.0);
    fragColor = vec4(outRgb * finalA, finalA);
}
