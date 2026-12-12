#version 440
// подсветка сетки под курсором: точки в круге вокруг mouse белеют, к краю — плавно гаснут
// собрать: qsb --qt6 -o hover.frag.qsb hover.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;     // px
    vec2 origin;   // px, левый верх квадрата на экране
    vec2 mouse;    // px, экранные
    float pitch;   // шаг сетки, px
    float dotR;    // радиус точки, px
    float radius;  // радиус круга, px
    float strength; // 0 … 1
};

void main() {
    vec2 p = origin + qt_TexCoord0 * size;
    vec2 c = (floor(p / pitch) + 0.5) * pitch;
    float d = distance(c, mouse) / max(radius, 1.0);
    float k = (1.0 - smoothstep(0.0, 1.0, d));
    k = k * k * strength;
    float r = dotR * (1.0 + 0.6 * k);
    float m = 1.0 - smoothstep(r - 0.6, r + 0.6, distance(p, c));
    float a = m * k;
    fragColor = vec4(vec3(a), a) * qt_Opacity;
}
