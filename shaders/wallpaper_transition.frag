#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float uProgress;
    float uStyle;
    float uAspect;
};

layout(binding = 1) uniform sampler2D oldTex;
layout(binding = 2) uniform sampler2D newTex;

void main() {
    vec2 uv = qt_TexCoord0;
    vec4 oldCol = texture(oldTex, uv);
    vec4 newCol = texture(newTex, uv);

    float p = clamp(uProgress, 0.0, 1.0);
    int style = int(floor(uStyle + 0.5));
    float mask = 0.0;

    if (style == 0) {
        // Circle: smooth expanding ripple from center (aspect-corrected, swww-like)
        float aspect = max(0.1, uAspect);
        vec2 delta = (uv - vec2(0.5)) * vec2(aspect, 1.0);
        float dist = length(delta);
        float maxRadius = length(vec2(0.5 * aspect, 0.5));
        float feather = 0.12 * maxRadius;
        float radius = mix(-feather, maxRadius + feather, p);
        mask = 1.0 - smoothstep(radius - feather, radius + feather, dist);
    } else if (style == 1) {
        // Wipe: diagonal soft curtain from top-left to bottom-right
        float diag = (uv.x * 0.65 + uv.y * 0.35);
        float feather = 0.14;
        float edge = mix(-feather, 1.0 + feather, p);
        mask = 1.0 - smoothstep(edge - feather, edge + feather, diag);
    } else if (style == 2) {
        // Fade: smooth crossfade
        mask = smoothstep(0.0, 1.0, p);
    } else {
        // None: instant switch
        mask = step(0.001, p);
    }

    vec4 col = mix(oldCol, newCol, clamp(mask, 0.0, 1.0));
    fragColor = col * qt_Opacity;
}
