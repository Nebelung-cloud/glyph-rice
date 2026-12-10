#version 440
// спрайт-лента (горизонтальная, frames кадров) с тонировкой под Theme: без QMovie и MultiEffect
// собрать: qsb --qt6 -o sprite.frag.qsb sprite.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 tint;
    float frame;
    float frames;
};
layout(binding = 1) uniform sampler2D source;

void main() {
    vec2 uv = vec2((qt_TexCoord0.x + frame) / frames, qt_TexCoord0.y);
    float a = texture(source, uv).a;
    if (a <= 0.001) discard;
    fragColor = vec4(tint.rgb * a, tint.a * a) * qt_Opacity;
}
