#version 460 core
#include <flutter/runtime_effect.glsl>

// Circle-profile refraction / spectral reconstruction adapted from
// Kyant0/AndroidLiquidGlass (Copyright 2025 Kyant, Apache-2.0).
// Modified for Flutter: explicit samplers, nested dock/tab composition and SDF lighting.
// Directional Fresnel lighting informed
// by DayDreamInAReverie/design-systems (MIT). See licenses/ and README.
// All positions are LOCAL LOGICAL PIXELS. These are Paint.shader samplers,
// NOT engine-owned ImageFilter textures. The two offscreen render targets need
// an OpenGLES Y correction (including the two-row atlas, before row selection).
// Clear navigation optics adapted from YunKao 6578d132: untinted scene,
// bounded dispersion and no interior wash. Dock optics stay fixed;
// the moving lens follows the host press spring.
uniform vec2 uSize;
uniform vec4 uCapture;
uniform vec4 uLens;
uniform vec2 uPointer;
uniform float uPress;
uniform float uDark;
uniform float uDockAmount;
uniform float uDockHeight;
uniform float uLensAmount;
uniform float uLensHeight;
uniform float uDispersion;
uniform float uTint;
uniform float uCompare;
uniform float uDpr;
uniform vec2 uBend;
uniform vec4 uInverse;
uniform float uEnergy;
uniform float uVertical;
uniform vec3 uNavBackground;
uniform vec3 uIconFeedback;
uniform sampler2D uScene;
uniform sampler2D uTabs;
uniform sampler2D uLensScene;
out vec4 fragColor;

float sdCapsule(vec2 p, vec2 halfSize) {
  float r = min(halfSize.x, halfSize.y);
  vec2 q = abs(p) - halfSize + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}
vec2 normalAt(vec2 p, vec2 halfSize) {
  vec2 q = abs(p) - halfSize + min(halfSize.x, halfSize.y);
  vec2 n = max(q, 0.0);
  if (dot(n, n) > 0.00001) return sign(p) * normalize(n);
  return sign(p) * (q.x > q.y ? vec2(1, 0) : vec2(0, 1));
}
float coverage(float d) {
  return 1.0 - smoothstep(-0.65 / uDpr, 0.65 / uDpr, d);
}
// design-systems surfaceDistance / jellyMatrix, evaluated in inverse space.
// The same curved surface drives silhouette, normals, refraction and lighting.
float lensDistance(vec2 p, vec2 h) {
  p = mat2(uInverse.xy, uInverse.zw) * p;
  vec2 uv = clamp(p / max(h, vec2(1.0)), vec2(-1.3), vec2(1.3));
  p -= uBend * vec2(1.0-uv.y*uv.y, 1.0-uv.x*uv.x) * .7;
  return sdCapsule(p, h);
}
vec2 lensNormal(vec2 p, vec2 h) {
  const float e = .35;
  vec2 n = vec2(
    lensDistance(p + vec2(e, 0), h) - lensDistance(p - vec2(e, 0), h),
    lensDistance(p + vec2(0, e), h) - lensDistance(p - vec2(0, e), h));
  return n / max(length(n), .0001);
}
vec2 bend(vec2 p, vec2 halfSize, float height, float amount, float depth) {
  float d = sdCapsule(p, halfSize);
  float band = clamp(1.0 + d / max(height, .001), 0.0, 1.0);
  float circle = 1.0 - sqrt(max(0.0, 1.0 - band * band));
  vec2 n = normalAt(p, halfSize);
  vec2 radial = p / max(length(p), .0001);
  n = n + radial * depth;
  n /= max(length(n), .0001);
  // NEGATIVE displacement: the reference pulls the scene into the bevel.
  return -n * circle * amount * (1.0 - uCompare);
}
vec3 scene(vec2 p) {
  vec2 uv = (p - uCapture.xy) / uCapture.zw;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uScene, clamp(uv, vec2(.001), vec2(.999))).rgb;
}
vec3 clearScene(vec2 p) {
  vec2 uv = (p - uCapture.xy) / uCapture.zw;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uLensScene, clamp(uv, vec2(.001), vec2(.999))).rgb;
}
float gaussian(float x) {
  // GLSL pow is undefined for negative bases, even for a square exponent.
  return exp(-x * x);
}
float surfaceLight(float d, vec2 n, vec2 center, float strength, vec2 pointer) {
  vec2 l = normalize(vec2(-.65, -1.) + (pointer - center) / max(max(uSize.x, uSize.y), 1.) * .8);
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
    + caustic * b * .07 + fresnel * .045) * strength * (1.0 - uCompare);
}
vec4 tabs(vec2 p, float accent) {
  float itemWidth = (mix(uSize.x, uSize.y, uVertical) - 8.0) / 5.0;
  float index = clamp(floor((mix(p.x, p.y, uVertical) - 4.0) / itemWidth), 0.0, 4.0);
  float position = 4.0 + (index + .5) * itemWidth;
  vec2 center = mix(vec2(position, uSize.y * .5), vec2(uSize.x * .5, position), uVertical);
  // 只移动选中图标的采样坐标，不重建整张图集或改变透镜的落点。
  float selected = accent * (1.0 - step(.5, abs(index - uIconFeedback.x)));
  float mask = selected * (1.0 - smoothstep(13.0, 23.0, length(p - center + vec2(0, 8))));
  p.y += 3.0 * mask * uIconFeedback.y;
  p = center + (p - center) / (1.0 + .20 * uPress * accent);
  if (p.x < 0.0 || p.x > uSize.x || p.y < 0.0 || p.y > uSize.y) return vec4(0);
  vec2 uv = vec2(p.x / uSize.x, (p.y + uSize.y * accent) / (uSize.y * 2.0));
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  vec4 ink = texture(uTabs, uv);
  ink.rgb = mix(ink.rgb, vec3(ink.a), .38 * mask * uIconFeedback.z);
  return ink;
}
vec3 lensSample(vec2 p) {
  vec4 ink = tabs(p, 1.0);
  return ink.rgb + clearScene(p) * (1.0 - ink.a);
}
vec3 dock(vec2 p, float accent) {
  vec2 halfSize = uSize * .5;
  vec2 q = p - halfSize;
  float d = sdCapsule(q, halfSize);
  vec2 at = p + bend(q, halfSize, uDockHeight, uDockAmount, 0.0);
  vec3 c = scene(at);
  float luma = dot(c, vec3(.2126, .7152, .0722));
  c = mix(vec3(luma), c, 1.12);
  c = mix(c, uNavBackground, uTint);
  // 底座沿用静态光源，手指只驱动胶囊高光。
  c += surfaceLight(d, normalAt(q, halfSize), halfSize, .75, vec2(40, 0));
  c = mix(scene(p), c, coverage(d));
  vec4 ink = tabs(p, accent);
  return ink.rgb + c * (1.0 - ink.a);
}
void main() {
  vec2 p = FlutterFragCoord().xy;
  float activation = clamp(uPress, 0.0, 1.0);
  vec2 dockHalf = uSize * .5;
  float dd = sdCapsule(p - uSize * .5, dockHalf);
  vec2 lc = uLens.xy + uLens.zw * .5;
  vec2 halfSize = uLens.zw * .5;
  vec2 q = p - lc;
  float ld = lensDistance(q, halfSize);
  float lm = coverage(ld);
  float mask = max(coverage(dd), lm);
  if (mask <= .0001) { fragColor = vec4(0); return; }
  vec3 c = dock(p, 0.0);
  if (lm > .0001) {
    // 静止时保留普通选中底色，按压弹簧同时控制透镜出现和退场。
    vec3 selected = mix(dock(p, 1.0), vec3(uDark), mix(.08, .12, uDark));
    if (activation > .0001) {
      vec2 n = lensNormal(q, halfSize);
      float height = min(16.0, min(uLens.z, uLens.w) * .30) * activation;
      float band = clamp(1.0 + ld / max(height, .001), 0.0, 1.0);
      float circle = 1.0 - sqrt(max(0.0, 1.0 - band * band));
      vec2 radial = q / max(length(q), .0001);
      vec2 refractionNormal = n + radial;
      refractionNormal /= max(length(refractionNormal), .0001);
      vec2 offset = -refractionNormal * circle * uLensAmount * activation
        * (1.0+uEnergy*.12) * (1.0-uCompare);
      vec2 at = p + offset;
      float dispersion = uDispersion * q.x * q.y / max(halfSize.x * halfSize.y, 1.0);
      vec2 split = offset * dispersion;
      split *= min(1.0, 2.5 / max(length(split), .0001));
      vec3 r = lensSample(at + split);
      vec3 o = lensSample(at + split * (2.0/3.0));
      vec3 y = lensSample(at + split * (1.0/3.0));
      vec3 g = lensSample(at);
      vec3 cyan = lensSample(at - split * (1.0/3.0));
      vec3 b = lensSample(at - split * (2.0/3.0));
      vec3 v = lensSample(at - split);
      vec3 lens = vec3((r.r+o.r+y.r)/3.5+v.r/7.0,
        o.g/7.0+(y.g+g.g+cyan.g)/3.5, (cyan.b+b.b+v.b)/3.0);
      lens += surfaceLight(ld, n, lc, .85 * activation, uPointer);
      selected = mix(selected, lens, activation);
    }
    c = mix(c, selected, lm);
  }
  fragColor = vec4(clamp(c, 0.0, 1.0) * mask, mask);
}
