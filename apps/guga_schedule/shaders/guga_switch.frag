#version 460 core
#include <flutter/runtime_effect.glsl>

// 咕嘎开关的液态玻璃滑块：光学与底栏透镜（guga_glass.frag）同一套——
// 圆弧截面折射、七段光谱色散、方向性菲涅尔光照和果冻形变，来源与许可见该文件头部
// 及 assets/licenses/（Kyant0/AndroidLiquidGlass Apache-2.0，
// DayDreamInAReverie/design-systems MIT）。
// 开关底下只有轨道和单元格底色两种已知内容，按形状解析采样，不截取背景。
// 坐标都是本地逻辑像素。
uniform vec2 uTrack;    // 轨道尺寸，左上角在原点
uniform vec4 uLens;     // 滑块中心 xy、半宽高 zw
uniform vec3 uOn;       // 当前轨道色
uniform vec3 uBg;       // 单元格底色
uniform float uPress;   // 0 白色滑块 – 1 玻璃泡
uniform float uAmount;  // 折射位移（逻辑像素）
uniform float uDispersion;
uniform float uEnergy;
uniform float uDpr;
uniform vec2 uBend;
uniform vec4 uInverse;
out vec4 fragColor;

float sdCapsule(vec2 p, vec2 halfSize) {
  float r = min(halfSize.x, halfSize.y);
  vec2 q = abs(p) - halfSize + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}
float coverage(float d) {
  return 1.0 - smoothstep(-0.65 / uDpr, 0.65 / uDpr, d);
}
float lensDistance(vec2 p, vec2 h) {
  p = mat2(uInverse.xy, uInverse.zw) * p;
  vec2 uv = clamp(p / max(h, vec2(1.0)), vec2(-1.3), vec2(1.3));
  p -= uBend * vec2(1.0 - uv.y * uv.y, 1.0 - uv.x * uv.x) * .7;
  return sdCapsule(p, h);
}
vec2 lensNormal(vec2 p, vec2 h) {
  const float e = .35;
  vec2 n = vec2(
    lensDistance(p + vec2(e, 0), h) - lensDistance(p - vec2(e, 0), h),
    lensDistance(p + vec2(0, e), h) - lensDistance(p - vec2(0, e), h));
  return n / max(length(n), .0001);
}
float gaussian(float x) {
  return exp(-x * x);
}
float surfaceLight(float d, vec2 n, float strength) {
  vec2 l = normalize(vec2(-.65, -1.));
  float a = pow(max(dot(n, l), 0.0), 7.0);
  float b = pow(max(dot(n, -l), 0.0), 7.0) * .52;
  float edge = clamp(1.0 + d / 8.0, 0.0, 1.0);
  float slope = pow(edge, 1.65) * .94;
  float nz = sqrt(max(1.0 - slope * slope, .001));
  float fresnel = .04 + .96 * pow(1.0 - nz, 5.0);
  float outline = gaussian((d + .7) / .65);
  float bloom = gaussian((d + 1.4) / 2.0);
  float caustic = gaussian((d + 3.0) / 1.65);
  return (outline * (.14 + a * .62 + b * .32) + bloom * (.025 + a + b) * .12
    + caustic * b * .07 + fresnel * .045) * strength;
}
// 透镜里看到的轨道边缘放软一点，色散才是渐变而不是彩条。
vec3 under(vec2 p) {
  float d = sdCapsule(p - uTrack * .5, uTrack * .5);
  return mix(uBg, uOn, 1.0 - smoothstep(-1.4, 1.4, d));
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  float tm = coverage(sdCapsule(p - uTrack * .5, uTrack * .5));
  vec2 lc = uLens.xy, halfSize = uLens.zw;
  vec2 q = p - lc;
  float ld = lensDistance(q, halfSize);
  float lm = coverage(ld);
  if (max(tm, lm) <= .0001) {
    fragColor = vec4(0);
    return;
  }
  vec3 lens = vec3(1.0);
  float activation = clamp(uPress, 0.0, 1.0);
  if (activation > .0001) {
    vec2 n = lensNormal(q, halfSize);
    float height = min(16.0, min(halfSize.x, halfSize.y) * .6) * activation;
    float band = clamp(1.0 + ld / max(height, .001), 0.0, 1.0);
    float circle = 1.0 - sqrt(max(0.0, 1.0 - band * band));
    vec2 radial = q / max(length(q), .0001);
    vec2 refractionNormal = n + radial;
    refractionNormal /= max(length(refractionNormal), .0001);
    vec2 offset = -refractionNormal * circle * uAmount * activation
      * (1.0 + uEnergy * .12);
    vec2 at = p + offset;
    float dispersion = uDispersion * q.x * q.y / max(halfSize.x * halfSize.y, 1.0);
    vec2 split = offset * dispersion;
    split *= min(1.0, 2.5 / max(length(split), .0001));
    vec3 r = under(at + split);
    vec3 o = under(at + split * (2.0 / 3.0));
    vec3 y = under(at + split * (1.0 / 3.0));
    vec3 g = under(at);
    vec3 cyan = under(at - split * (1.0 / 3.0));
    vec3 b = under(at - split * (2.0 / 3.0));
    vec3 v = under(at - split);
    vec3 glass = vec3((r.r + o.r + y.r) / 3.5 + v.r / 7.0,
      o.g / 7.0 + (y.g + g.g + cyan.g) / 3.5, (cyan.b + b.b + v.b) / 3.0);
    glass += surfaceLight(ld, n, .85 * activation);
    lens = mix(lens, clamp(glass, 0.0, 1.0), activation);
  }
  // 滑块叠在轨道上（预乘 alpha）。
  vec3 color = lens * lm + uOn * tm * (1.0 - lm);
  float alpha = lm + tm * (1.0 - lm);
  fragColor = vec4(color, alpha);
}
