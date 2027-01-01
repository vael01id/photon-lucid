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

    // Light ambient mist keeps distant mountains/clouds dark and crisp behind bright ray ribbons
    float rain_fog = (high_grad * 0.0010 + med_grad * 0.012) * rainStrength;
    float base_mist = low_grad * 0.0010;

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
    float phase_beam = min(
        eclipse_fog_phase(LoV) * 2.2 + 0.28 * henyey_greenstein_phase(LoV, 0.65),
        2.2
    );
    float sky_phase = 0.5 + pow(1.0 - sqr(1.0 - clamp01(world_dir.y * 0.5 + 0.5)), 5.0) * 2.0;

#if defined PROGRAM_DEFERRED0
    vec3 ambient_color = ambient_color_fog;
#endif

    float sky_vis = max(skylight, eye_skylight);
    float in_a_cave = smoothstep(0.0, 0.15, sky_vis);
    if (in_a_cave <= 0.001) {
        return mat2x3(vec3(0.0), vec3(1.0));
    }

    vec3 indirect_fog = ambient_color * sky_phase;
    vec3 beam_color = light_color * phase_beam * mix(0.65, 1.0, rainStrength);
    beam_color = mix(
        beam_color,
        vec3(dot(beam_color, vec3(luminance_weights_rec2020))),
        0.65 * rainStrength
    );
    // Subtle cool-blue aerial haze keeps dark valleys atmospheric without washing into white fog
    const vec3 rayleigh_tint = vec3(0.45, 0.72, 1.0);

    vec3 scattering = vec3(0.0);
    vec3 beam_scat = vec3(0.0);
    float total_absorbance = 1.0;

#if defined SHADOW && !defined PROGRAM_DEFERRED0
    int max_shadow_texel = int(shadowMapResolution * MC_SHADOW_QUALITY) - 1;
#endif

    for (int i = 0; i < step_count; ++i, p_d *= step_mul) {
        float d = clamp01((p_d * inv_exp - inv_exp) * inv_span);
        float t = d * vl_length;
        float step_dl = max(vl_length * p_d * dd_scale * 0.125, eps);
        vec3 world_pos = world_start_pos + world_dir * t;
#if defined CLOUD_SHADOWS && !defined PROGRAM_DEFERRED0
        // Check cached cloud map first: skips shadow distortion + shadowtex1 + exp on ~89% of rain steps
        float shadow_val = get_cloud_shaft_shadow(colortex8, world_pos - cameraPosition);
#else
        float shadow_val = 1.0;
#endif

#if defined SHADOW && !defined PROGRAM_DEFERRED0
#ifdef AIR_FOG_COLORED_LIGHT_SHAFTS
        vec3 shadow = vec3(shadow_val);
        if (shadow_val > 0.002) {
            vec3 shadow_pos = shadow_start_pos + shadow_dir * t;
            vec3 shadow_screen_pos = distort_shadow_space(shadow_pos) * 0.5 + 0.5;
            vec2 edge_dist = min(shadow_screen_pos.xy, 1.0 - shadow_screen_pos.xy);
            float z_fade = smoothstep(0.0, 0.08, shadow_screen_pos.z) *
                smoothstep(0.0, 0.08, 1.0 - shadow_screen_pos.z);
            float shadow_bounds_fade =
                smoothstep(0.0, 0.12, min(edge_dist.x, edge_dist.y)) * z_fade;
            if (shadow_bounds_fade > eps) {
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
                shadow *= mix(
                    vec3(1.0),
                    step(shadow_screen_pos.z, depth1) * color,
                    shadow_bounds_fade
                );
            }
        }
#else
        float shadow = shadow_val;
        if (shadow_val > 0.002) {
            vec3 shadow_pos = shadow_start_pos + shadow_dir * t;
            vec3 shadow_screen_pos = distort_shadow_space(shadow_pos) * 0.5 + 0.5;
            vec2 edge_dist = min(shadow_screen_pos.xy, 1.0 - shadow_screen_pos.xy);
            float z_fade = smoothstep(0.0, 0.08, shadow_screen_pos.z) *
                smoothstep(0.0, 0.08, 1.0 - shadow_screen_pos.z);
            float shadow_bounds_fade =
                smoothstep(0.0, 0.12, min(edge_dist.x, edge_dist.y)) * z_fade;
            if (shadow_bounds_fade > eps) {
                ivec2 shadow_texel = clamp(
                    ivec2(shadow_screen_pos.xy * shadowMapResolution * MC_SHADOW_QUALITY),
                    ivec2(0),
                    ivec2(max_shadow_texel)
                );
                float depth1 = texelFetch(shadowtex1, shadow_texel, 0).x;
                shadow *= mix(
                    1.0,
                    step(shadow_screen_pos.z, depth1),
                    shadow_bounds_fade
                );
            }
        }
#endif
#else
        float shadow = shadow_val;
#endif

        // 1. Light ambient mist controls transmittance (mountains stay dark and crisp)
        float fog_density = eclipse_fog_density(world_pos) * in_a_cave;
        float fog_trans = exp(-fog_density * step_dl);
        vec3 amb_light = indirect_fog * 0.015 * rayleigh_tint;
        scattering += (amb_light - amb_light * fog_trans) * total_absorbance;

        total_absorbance *= mix(1.0, fog_trans, cube(sky_vis));
        if (total_absorbance < 0.01) {
            break;
        }

        // 2. Purely-additive shadow-carved godray ribbons (0.0 in storm shadows -> high contrast)
        if (shadow_val > 0.002) {
            float planet_volume = smoothstep(
                1.0 - exp(clamp01(1.0 - t * rcp(2400.0)) * -10.0),
                0.0,
                (world_pos.y - cameraPosition.y) - 500.0
            );
            float sky_beam_fade = sky ? smoothstep(950.0, 220.0, t) : 1.0;
            float shaft_h = exp2(-max0(world_pos.y - SEA_LEVEL) * rcp(220.0));
            float shaft_sigma = shaft_h * (0.0020 + 0.0068 * rainStrength) *
                OVERWORLD_FOG_INTENSITY * planet_volume * sky_beam_fade * in_a_cave;
            float shaft_abs = 1.0 - exp(-shaft_sigma * step_dl);
            beam_scat += beam_color * shadow * shaft_abs * total_absorbance;
        }
    }

    // Soft-shoulder cap keeps wide cloud openings silky instead of blowing out white
    float beam_lum = dot(beam_scat, vec3(luminance_weights_rec2020));
    float beam_cap = mix(0.28, 0.38, rainStrength);
    scattering += beam_scat * rcp(1.0 + beam_lum * rcp(beam_cap));

    // Subtle warm horizon lift at sunrise/sunset
    float evening_glow =
        0.35 * linear_step(0.05, 1.0, exp(-300.0 * sqr(sun_dir.y + 0.02)));
    scattering += scattering * evening_glow;
    scattering *= clamp01(1.0 - blindness - darknessFactor);

    return mat2x3(max0(scattering), vec3(clamp01(total_absorbance)));
}

#endif // INCLUDE_FOG_AIR_FOG_VL
