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

vec2 air_fog_density(vec3 world_pos) {
    const vec2 mul = -rcp(air_fog_falloff_half_life);
    const vec2 add = -mul * air_fog_falloff_start;

    vec2 density = exp2(min(world_pos.y * mul + add, 0.0));

    // fade away below sea level
    density *= linear_step(air_fog_volume_bottom, SEA_LEVEL, world_pos.y);

#ifdef AIR_FOG_CLOUDY_NOISE
    const vec3 wind = 0.0003 * vec3(1.0, 0.0, 0.7);

    float noise =
        texture(noisetex, 0.001 * world_pos.xz + wind.xz * frameTimeCounter).w;

    density.y *= 4.0 * sqr(noise);
#endif

    return density * (0.5 * OVERWORLD_FOG_INTENSITY);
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

    float safe_y = abs(world_dir.y) < eps
        ? (world_dir.y < 0.0 ? -eps : eps)
        : world_dir.y;
    float distance_to_lower_plane =
        (air_fog_volume_bottom - eyeAltitude) / safe_y;
    float distance_to_upper_plane =
        (air_fog_volume_top - eyeAltitude) / safe_y;
    float distance_to_volume_start, distance_to_volume_end;

    if (eyeAltitude < air_fog_volume_bottom) {
        // Below volume
        distance_to_volume_start = distance_to_lower_plane;
        distance_to_volume_end =
            world_dir.y < 0.0 ? -1.0 : distance_to_upper_plane;
    } else if (eyeAltitude < air_fog_volume_top) {
        // Inside volume
        distance_to_volume_start = 0.0;
        distance_to_volume_end = world_dir.y < 0.0
            ? distance_to_lower_plane
            : distance_to_upper_plane;
    } else {
        // Above volume
        distance_to_volume_start = distance_to_upper_plane;
        distance_to_volume_end =
            world_dir.y < 0.0 ? distance_to_lower_plane : -1.0;
    }

#ifdef LOD_MOD_ACTIVE
    float fog_end = float(lod_render_distance);
#else
    float fog_end = far;
#endif

    if (distance_to_volume_end < 0.0) {
        return mat2x3(vec3(0.0), vec3(1.0));
    }

    ray_length = sky ? distance_to_volume_end : ray_length;
    ray_length = clamp(ray_length - distance_to_volume_start, 0.0, fog_end);

    // Span full fog_end with Eclipse-style exponential step distribution (same step count, 0 extra cost)
    float vl_length = ray_length;

    uint step_count = uint(
        float(air_fog_min_step_count) + air_fog_step_count_growth * min(vl_length, air_fog_vl_max_distance)
    );
    step_count = min(step_count, air_fog_max_step_count);

    const float exp_factor = 11.0;
    const float inv_exp = rcp(exp_factor);
    const float inv_span = rcp(1.0 - inv_exp);
    float inv_steps = rcp(float(step_count));
    float step_mul = pow(exp_factor, inv_steps);
    float p_d = pow(exp_factor, dither * inv_steps);
    float dd_scale = log(exp_factor) * inv_steps * rcp(exp_factor - 1.0);

    vec3 transmittance = vec3(1.0);
    float shaft_mie_sun = 0.0;

    mat2x3 light_sun = mat2x3(0.0); // Rayleigh, mie
    mat2x3 light_sky = mat2x3(0.0); // Rayleigh, mie

#if defined SHADOW && !defined PROGRAM_DEFERRED0
    int max_shadow_texel = int(shadowMapResolution * MC_SHADOW_QUALITY) - 1;
#endif

    for (int i = 0; i < step_count; ++i, p_d *= step_mul) {
        float d = clamp01((p_d * inv_exp - inv_exp) * inv_span);
        float step_length = max(vl_length * p_d * dd_scale, eps);
        float t = distance_to_volume_start + d * vl_length;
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
        // Carve Eclipse-style godrays through cloud breaks across the entire valley (1 cached fetch/step)
        float c_shadow_raw = get_cloud_shadows(colortex8, world_pos - cameraPosition);
        float c_shadow = smoothstep(0.18, 0.85, c_shadow_raw);
        shadow *= c_shadow;
#else
        float c_shadow = 1.0;
#endif

        vec2 density = air_fog_density(world_pos) * step_length;

        vec3 step_optical_depth =
            fog_params.rayleigh_scattering_coeff * density.x +
            fog_params.mie_extinction_coeff * density.y;
        vec3 step_transmittance = exp(-step_optical_depth);
        vec3 step_transmitted_fraction =
            (1.0 - step_transmittance) / max(step_optical_depth, eps);

        vec3 visible_scattering = step_transmitted_fraction * transmittance;

        light_sun[0] += visible_scattering * density.x * shadow;
        light_sun[1] += visible_scattering * density.y * shadow;
        light_sky[0] += visible_scattering * density.x;
        light_sky[1] += visible_scattering * density.y;

        // Eclipse-style high-altitude Mie shaft media (171-block half-life vs Photon's 7-block),
        // strictly added to sunlit rays so valleys at Y=100..280 get godrays without washing out sky
        float shaft_haze = exp2(-max0(world_pos.y - SEA_LEVEL) * rcp(171.0)) *
            step_length * max(skylight, eye_skylight);
        shaft_mie_sun += shaft_haze * dot(visible_scattering, vec3(0.333)) *
            dot(vec3(shadow), vec3(0.333));

        transmittance *= step_transmittance;
    }

    light_sun[0] *= fog_params.rayleigh_scattering_coeff;
    light_sun[1] *= fog_params.mie_scattering_coeff;
    light_sky[0] *= fog_params.rayleigh_scattering_coeff;
    light_sky[1] *= fog_params.mie_scattering_coeff;

    if (!sky) {
        // Skylight falloff
        light_sky[0] *= max(skylight, eye_skylight);
        light_sky[1] *= max(skylight, eye_skylight);
    }

    float LoV = dot(world_dir, light_dir);
    float mie_phase = 0.7 * henyey_greenstein_phase(LoV, 0.5) +
        0.3 * henyey_greenstein_phase(LoV, -0.2);

    /*
    // Single scattering
    vec3 scattering  = light_color * (light_sun * vec2(isotropic_phase,
    mie_phase)); scattering += ambient_color * (light_sky *
    vec2(isotropic_phase));
    /*/
    // Multiple scattering
    vec3 scattering = vec3(0.0);
    float scatter_amount = 1.0;
    float anisotropy = 1.0;

#if defined PROGRAM_DEFERRED0
    vec3 ambient_color = ambient_color_fog;
#endif

    scattering += 2.0 * light_sky * vec2(isotropic_phase) * ambient_color;

    for (int i = 0; i < 4; ++i) {
        float mie_phase =
            0.55 * henyey_greenstein_phase(LoV, 0.68 * anisotropy) +
            0.30 * henyey_greenstein_phase(LoV, 0.35 * anisotropy) +
            0.15 * henyey_greenstein_phase(LoV, -0.2 * anisotropy);

        // Keep sunlit beams vibrant through cloud breaks even during rain (cloud_shadow blocks overcast)
        scattering += scatter_amount *
            (light_sun * vec2(isotropic_phase, mie_phase)) * light_color *
            mix(1.0, 0.55, rainStrength);

        scatter_amount *= 0.5;
        anisotropy *= 0.7;
    }
    //*/

    // Eclipse fogPhase() forward lobe for crisp cloud-carved valley godrays
    float ecl_lin = clamp(-LoV * 0.5 + 0.5, 0.001, 1.0);
    float ecl_phase =
        exp2(pow(ecl_lin, 0.3) * -15.0) * 1.5 +
        sqrt(exp2(sqrt(ecl_lin) * -12.5));
    float shaft_strength = mix(0.00045, 0.0014, rainStrength) *
        OVERWORLD_FOG_INTENSITY * max0(light_dir.y * 2.5);
    scattering += min(shaft_mie_sun, 400.0) * ecl_phase * shaft_strength * light_color;

    scattering *= clamp01(1.0 - blindness - darknessFactor);

    // Artifically brighten fog in the early morning and evening (looks nice)
    float evening_glow =
        0.75 * linear_step(0.05, 1.0, exp(-300.0 * sqr(sun_dir.y + 0.02)));
    scattering += scattering * evening_glow;

    return mat2x3(scattering, transmittance);
}

#endif // INCLUDE_FOG_AIR_FOG_VL
