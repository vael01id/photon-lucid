#if !defined INCLUDE_FOG_AIR_FOG_VL
#define INCLUDE_FOG_AIR_FOG_VL

#include "/include/fog/overworld/constants.glsl"
#include "/include/lighting/cloud_shadows.glsl"
#include "/include/lighting/shadows/distortion.glsl"
#include "/include/misc/lod_mod_support.glsl"
#include "/include/sky/atmosphere.glsl"
#include "/include/utility/encoding.glsl"
#include "/include/utility/phase_functions.glsl"
#include "/include/utility/random.glsl"
#include "/include/utility/space_conversion.glsl"

// Faithful port of Eclipse's overworld_fog.glsl phase + atmospheric shaft pipeline
float eclipse_rayleigh_phase(float cos_theta) {
    return cos_theta * (0.1 * rcp_pi) + (0.28 * rcp_pi);
}

float eclipse_fog_phase(float light_dot_view) {
    float lin = clamp(-light_dot_view * 0.5 + 0.5, 1e-4, 1.0);
    return exp2(pow(lin, 0.3) * -15.0) * 1.5 + sqrt(exp2(sqrt(lin) * -12.5));
}

float eclipse_fog_density(vec3 world_pos) {
    float h = max0(world_pos.y - (SEA_LEVEL + 1.0));
    float low_grad = exp2(-0.15 * h);
    float med_grad = exp2(-0.06 * h);
    float high_grad = exp2(-0.001 * h);

    // Eclipse low/mid-altitude rain mist lets descending shafts reach river, forest, and lake
    float rain_fog = (high_grad * 0.012 + med_grad * 0.35) * rainStrength * 0.15;
    float base_mist = low_grad * 0.0025 * (1.0 - 0.3 * rainStrength);

#ifdef AIR_FOG_CLOUDY_NOISE
    const vec2 wind = 0.0003 * vec2(1.0, 0.7);
    float noise = texture(noisetex, 0.001 * world_pos.xz + wind * frameTimeCounter).w;
    base_mist *= 0.5 + 1.5 * sqr(noise);
#endif

    return (base_mist + rain_fog) * OVERWORLD_FOG_INTENSITY;
}

mat2x3 raymarch_air_fog(
    vec3 world_start_pos,
    vec3 world_end_pos,
    bool sky,
    float skylight,
    float dither
) {
    vec3 world_dir = world_end_pos - world_start_pos;

    float length_sq = length_squared(world_dir);
    float norm = inversesqrt(max(length_sq, eps));
    float ray_length = length_sq * norm;
    world_dir *= norm;

    vec3 shadow_start_pos =
        transform(shadowModelView, world_start_pos - cameraPosition);
    shadow_start_pos = project_ortho(shadowProjection, shadow_start_pos);

    vec3 shadow_dir = mat3(shadowModelView) * world_dir;
    shadow_dir = diagonal(shadowProjection).xyz * shadow_dir;

#ifdef LOD_MOD_ACTIVE
    float fog_end = max(far, float(lod_render_distance));
#else
    float fog_end = far;
#endif

    // No hard Y=320/Y=38 plane clipping (eliminates horizontal slice line when above Y=320)
    float vl_length = sky ? fog_end : clamp(ray_length, 0.0, fog_end);
    if (vl_length <= eps) {
        return mat2x3(vec3(0.0), vec3(1.0));
    }

    uint step_count = uint(
        float(air_fog_min_step_count) +
        air_fog_step_count_growth * min(vl_length, air_fog_vl_max_distance)
    );
    step_count = min(step_count, air_fog_max_step_count);

    // Eclipse exponential step distribution (expFactor = 11.0, 0 extra samples)
    const float exp_factor = 11.0;
    const float inv_exp = rcp(exp_factor);
    const float inv_span = rcp(1.0 - inv_exp);
    float inv_steps = rcp(float(step_count));
    float step_mul = pow(exp_factor, inv_steps);
    float p_d = pow(exp_factor, dither * inv_steps);
    float dd_scale = log(exp_factor) * inv_steps * rcp(exp_factor - 1.0);

    float LoV = dot(world_dir, light_dir);
    // Broad secondary Mie lobe in rain mist matches Eclipse's panoramic off-axis river/lake shafts
    float broad_phase = henyey_greenstein_phase(LoV, 0.45);
    float sun_phase = eclipse_fog_phase(LoV) * 5.0 + broad_phase * 2.5 * rainStrength;
    float sky_phase = 0.5 + pow(1.0 - sqr(1.0 - clamp01(world_dir.y * 0.5 + 0.5)), 5.0) * 2.0;
    float ray_l = eclipse_rayleigh_phase(LoV);

    // Eclipse neutral-white Mie & cool-blue Rayleigh coefficients
    const vec3 ecl_rc = vec3(5.8e-6, 1.35e-5, 3.31e-5);
    const vec3 ecl_mc = vec3(3.0e-6, 3.0e-6, 3.0e-6);

#if defined PROGRAM_DEFERRED0
    vec3 ambient_color = ambient_color_fog;
#endif

    float sky_vis = max(skylight, eye_skylight);
    float in_a_cave = smoothstep(0.0, 0.15, sky_vis);
    if (in_a_cave <= 0.001) {
        return mat2x3(vec3(0.0), vec3(1.0));
    }

    vec3 direct_color = light_color * sun_phase;
    vec3 indirect_fog = ambient_color * sky_phase;

    vec3 scattering = vec3(0.0);
    float total_absorbance = 1.0;
    vec3 atm_absorbance = vec3(1.0);

#if defined SHADOW && !defined PROGRAM_DEFERRED0
    int max_shadow_texel = int(shadowMapResolution * MC_SHADOW_QUALITY) - 1;
#endif

    for (int i = 0; i < step_count; ++i, p_d *= step_mul) {
        float d = clamp01((p_d * inv_exp - inv_exp) * inv_span);
        float t = d * vl_length;
        float step_dl = max(vl_length * p_d * dd_scale * 0.125, eps);
        vec3 world_pos = world_start_pos + world_dir * t;
        vec3 shadow_pos = shadow_start_pos + shadow_dir * t;
        vec3 shadow_screen_pos = distort_shadow_space(shadow_pos) * 0.5 + 0.5;

#if defined SHADOW && !defined PROGRAM_DEFERRED0
        vec2 edge_dist = min(shadow_screen_pos.xy, 1.0 - shadow_screen_pos.xy);
        float z_fade = smoothstep(0.0, 0.08, shadow_screen_pos.z) *
            smoothstep(0.0, 0.08, 1.0 - shadow_screen_pos.z);
        float shadow_bounds_fade =
            smoothstep(0.0, 0.12, min(edge_dist.x, edge_dist.y)) * z_fade;
        bool in_shadow_bounds = shadow_bounds_fade > eps;
#ifdef AIR_FOG_COLORED_LIGHT_SHAFTS
        vec3 shadow = vec3(1.0);
        if (in_shadow_bounds) {
            ivec2 shadow_texel = clamp(
                ivec2(shadow_screen_pos.xy * shadowMapResolution * MC_SHADOW_QUALITY),
                ivec2(0),
                ivec2(max_shadow_texel)
            );
            float depth0 = texelFetch(shadowtex0, shadow_texel, 0).x;
            float depth1 = texelFetch(shadowtex1, shadow_texel, 0).x;
            vec3 color =
                clamp01(texelFetch(shadowcolor0, shadow_texel, 0).rgb * 4.0);
            float color_weight =
                step(depth0, shadow_screen_pos.z) * step(eps, max_of(color));

            color = color * color_weight + (1.0 - color_weight);
            shadow = mix(
                vec3(1.0),
                step(shadow_screen_pos.z, depth1) * color,
                shadow_bounds_fade
            );
        }
#else
        float shadow = 1.0;
        if (in_shadow_bounds) {
            ivec2 shadow_texel = clamp(
                ivec2(shadow_screen_pos.xy * shadowMapResolution * MC_SHADOW_QUALITY),
                ivec2(0),
                ivec2(max_shadow_texel)
            );
            float depth1 = texelFetch(shadowtex1, shadow_texel, 0).x;
            shadow = mix(
                1.0,
                step(shadow_screen_pos.z, depth1),
                shadow_bounds_fade
            );
        }
#endif
#else
        float shadow = 1.0;
#endif

#if defined CLOUD_SHADOWS && !defined PROGRAM_DEFERRED0
        // Carve crisp Eclipse-style shafts through cumulus breaks (1 cached fetch/step)
        shadow *= get_cloud_shaft_shadow(colortex8, world_pos - cameraPosition);
#endif

        // 1. Main low/rain fog (carries descending sunlit shafts onto terrain/water)
        float fog_density = eclipse_fog_density(world_pos) * in_a_cave;
        float fog_trans = exp(-fog_density * step_dl);
        vec3 main_light = direct_color * shadow + indirect_fog * 0.08;
        scattering += (main_light - main_light * fog_trans) * total_absorbance;

        total_absorbance *= mix(1.0, fog_trans, cube(sky_vis));
        if (total_absorbance < 0.01) {
            break;
        }

        // 2. Eclipse purely-additive atmospheric haze + volumetric godray shafts
        // Smoothly fades above cameraPosition.y + 500 with zero horizontal slab cutoff
        float planet_volume = smoothstep(
            1.0 - exp(clamp01(1.0 - t * rcp(2400.0)) * -10.0),
            0.0,
            (world_pos.y - cameraPosition.y) - 500.0
        );
        vec2 air_coef = exp2(
            -max0(world_pos.y - SEA_LEVEL) * vec2(6.0 / 8000.0, 7.0 / 1200.0)
        ) * (192.0 * OVERWORLD_FOG_INTENSITY) * planet_volume;

        vec3 rL = ecl_rc * air_coef.x;
        vec3 m = ecl_mc * (air_coef.y + fog_density * 300.0);

        vec3 atm_trans = exp(-(rL + m) * step_dl);
        vec3 atm_src = (
            direct_color * shadow * (ray_l * rL + sun_phase * m) +
            ambient_color * (rL + m) * (0.01 + 0.99 * cube(sky_vis)) * 0.18
        ) * in_a_cave;
        scattering += (atm_src - atm_src * atm_trans) / (rL + m + 1e-6) * atm_absorbance;

        atm_absorbance *= atm_trans * fog_trans;
    }

    // Subtle warm horizon lift at sunrise/sunset
    float evening_glow =
        0.35 * linear_step(0.05, 1.0, exp(-300.0 * sqr(sun_dir.y + 0.02)));
    scattering += scattering * evening_glow;
    scattering *= clamp01(1.0 - blindness - darknessFactor);

    return mat2x3(max0(scattering), vec3(clamp01(total_absorbance)));
}

#endif // INCLUDE_FOG_AIR_FOG_VL
