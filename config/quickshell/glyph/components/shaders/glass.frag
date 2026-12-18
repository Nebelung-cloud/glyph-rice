#version 440
// стекло Lucent для виджетов дома: берёт заранее размытую мини-копию обоев (live: false) по координатам виджета,
// подгоняет под wallLook/wallBright, обрезает по скруглённому прямоугольнику/кругу и кладёт тонировку + 1px кромку
// собрать: qsb --qt6 -o glass.frag.qsb glass.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;
    vec4 uvRect; // x, y, w, h в 0..1 от сцены
    vec4 tint;   // полупрозрачная заливка (Theme.surf)
    vec4 rim;    // 1px стеклянная кромка (Theme.rim)
    vec4 lo;
    vec4 hi;
    vec4 bg;
    float rad;
    float mono;
    float bright;
};
layout(binding = 1) uniform sampler2D src;

void main() {
    vec2 p = qt_TexCoord0 * size;
    vec2 halfSize = size * 0.5;
    float r = min(rad, min(halfSize.x, halfSize.y));
    vec2 q = abs(p - halfSize) - (halfSize - vec2(r));
    float dist = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;

    float mask = 1.0 - smoothstep(-0.75, 0.75, dist);
    if (mask <= 0.001) discard;

    vec2 uv = uvRect.xy + qt_TexCoord0 * uvRect.zw;
    vec3 w = texture(src, uv).rgb;
    float l = dot(w, vec3(0.299, 0.587, 0.114));
    vec3 wallCol = mix(bg.rgb, mix(w, mix(lo.rgb, hi.rgb, l), mono), bright);

    // Qt6 ShaderEffect передаёт QColor уже premultiplied — Porter-Duff source-over без двойного умножения на alpha
    vec3 col = wallCol * (1.0 - tint.a) + tint.rgb;
    float edge = smoothstep(-1.5, -0.5, dist);
    col = col * (1.0 - rim.a * edge) + rim.rgb * edge;

    fragColor = vec4(col * mask, mask) * qt_Opacity;
}
