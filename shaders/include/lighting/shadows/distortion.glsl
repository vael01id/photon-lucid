#if !defined INCLUDE_LIGHTING_DISTORTION
#define INCLUDE_LIGHTING_DISTORTION

#include "/include/utility/fast_math.glsl"

// Logarithmic shadow distortion ported from Eclipse Shaders (Shadow_Params.glsl)
const float eclipse_shadow_k = 1.8;
const float eclipse_shadow_d0 =
    0.04 + (1.0 - clamp(shadowDistance - 64.0, 0.0, 1.0)) * 0.1;
const float eclipse_shadow_d1 = 0.61;
const float eclipse_shadow_a = exp(eclipse_shadow_d0);
const float eclipse_shadow_b = (exp(eclipse_shadow_d1) - eclipse_shadow_a) *
    (150.0 / 128.0);

float get_distortion_factor(vec2 shadow_clip_pos) {
    return log(length(shadow_clip_pos) * eclipse_shadow_b + eclipse_shadow_a) *
        eclipse_shadow_k;
}

float get_distortion_derivative(vec2 shadow_clip_pos, float distortion_factor) {
    float r = length(shadow_clip_pos);
    float denom = r * eclipse_shadow_b + eclipse_shadow_a;
    float df = max(distortion_factor, eps);
    float num = 1.0 - (eclipse_shadow_k * eclipse_shadow_b * r) /
        max(denom * df, eps);
    return max(num / df, 0.05);
}

vec3 distort_shadow_space(vec3 shadow_clip_pos, float distortion_factor) {
    return shadow_clip_pos *
        vec3(vec2(rcp(max(distortion_factor, eps))), SHADOW_DEPTH_SCALE);
}

vec3 distort_shadow_space(vec3 shadow_clip_pos) {
    float distortion_factor = get_distortion_factor(shadow_clip_pos.xy);
    return distort_shadow_space(shadow_clip_pos, distortion_factor);
}

vec3 undistort_shadow_space(vec3 shadow_clip_pos) {
    float rp = length(shadow_clip_pos.xy);
    float r = rp * get_distortion_factor(shadow_clip_pos.xy);
    for (int i = 0; i < 3; ++i) {
        float f = log(r * eclipse_shadow_b + eclipse_shadow_a) *
            eclipse_shadow_k;
        float g = r / max(f, eps) - rp;
        float gp = get_distortion_derivative(vec2(r, 0.0), f);
        r = max(r - g / gp, 0.0);
    }
    shadow_clip_pos.xy *= (rp > eps) ? (r / rp) : eclipse_shadow_d0 * eclipse_shadow_k;
    shadow_clip_pos.z *= rcp(SHADOW_DEPTH_SCALE);
    return shadow_clip_pos;
}

// Shadow bias method from Complementary Reimagined by Emin
// Many thanks to Emin for letting me use it <3
// https://www.complementary.dev/reimagined
vec3 get_shadow_bias(vec3 scene_pos, vec3 normal, float NoL, float skylight) {
#if defined WORLD_END
    skylight = 1.0;
#endif

    // Shadow bias without peter-panning
    return 0.25 * normal * clamp01(0.12 + 0.01 * length(scene_pos)) *
        (2.0 - clamp01(NoL));
}

#endif // INCLUDE_LIGHTING_DISTORTION
