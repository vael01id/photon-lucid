#if !defined INCLUDE_LIGHTING_CLOUD_SHADOWS
#define INCLUDE_LIGHTING_CLOUD_SHADOWS

#include "/include/sky/clouds/constants.glsl"
#include "/include/utility/bicubic.glsl"

const ivec2 cloud_shadow_res = ivec2(256);

const float cloud_shadow_extent = 256.0 / (CLOUDS_SCALE / 10.0);

vec2 shadow_view_to_cloud_shadow_space(vec3 shadow_view_pos) {
    vec2 cloud_shadow_pos = shadow_view_pos.xy / cloud_shadow_extent;
    cloud_shadow_pos /= 1.0 + length(cloud_shadow_pos);
    cloud_shadow_pos = cloud_shadow_pos * 0.5 + 0.5;

    return cloud_shadow_pos;
}

vec2 project_cloud_shadow_map(vec3 scene_pos) {
    return shadow_view_to_cloud_shadow_space(
        transform(shadowModelView, scene_pos)
    );
}

vec3 unproject_cloud_shadow_map(vec2 cloud_shadow_pos) {
    cloud_shadow_pos = cloud_shadow_pos * 2.0 - 1.0;
    float len = min(length(cloud_shadow_pos), 0.999);
    cloud_shadow_pos /= max(1.0 - len, 1e-3);

    vec3 shadow_view_pos = vec3(cloud_shadow_pos * cloud_shadow_extent, 1.0);

    return transform(shadowModelViewInverse, shadow_view_pos);
}

float cloud_cumulus_gap(float c_vert) {
    // colortex8.y stores vertical (un-slanted) all-layer transmittance (cumulus * altocumulus * cirrus)
    // so godrays and terrain clearings follow the uppermost cloud openings across sun elevations
    float rain_adapt = smoothstep(0.0, 0.35, rainStrength);
    float lo = mix(0.38, 0.09, rain_adapt);
    float hi = mix(0.85, 0.22, rain_adapt);
    return smoothstep(lo, hi, c_vert);
}

float get_cloud_shaft_shadow(sampler2D cloud_shadow_map, vec3 scene_pos) {
#ifndef CLOUD_SHADOWS
    return 1.0;
#else
    vec2 cloud_shadow_pos = project_cloud_shadow_map(scene_pos) *
        vec2(cloud_shadow_res) / vec2(textureSize(cloud_shadow_map, 0));

    if (clamp01(cloud_shadow_pos) != cloud_shadow_pos) {
        return 1.0;
    }

    float r =
        planet_radius + (scene_pos.y + eyeAltitude - SEA_LEVEL) * CLOUDS_SCALE;
    float altitude_fraction =
        linear_step(clouds_cumulus_radius, clouds_cumulus_top_radius, r);
    float cloud_shadow_fade =
        smoothstep(0.05, 0.15, light_dir.y) * clamp01(1.0 - altitude_fraction);

    float c_cum = textureLod(cloud_shadow_map, cloud_shadow_pos, 0.0).y;
    return mix(1.0, cloud_cumulus_gap(c_cum), cloud_shadow_fade);
#endif
}

float get_cloud_shadows(sampler2D cloud_shadow_map, vec3 scene_pos) {
#ifndef CLOUD_SHADOWS
    return 1.0;
#else
    vec2 cloud_shadow_pos = project_cloud_shadow_map(scene_pos) *
        vec2(cloud_shadow_res) / vec2(textureSize(cloud_shadow_map, 0));

    if (clamp01(cloud_shadow_pos) != cloud_shadow_pos) {
        return 1.0;
    }

    // fade out cloud shadows when:
    //  - the fragment is above the cloud layer
    //  - the sun is near the horizon
    float r =
        planet_radius + (scene_pos.y + eyeAltitude - SEA_LEVEL) * CLOUDS_SCALE;
    float altitude_fraction =
        linear_step(clouds_cumulus_radius, clouds_cumulus_top_radius, r);
    float cloud_shadow_fade =
        smoothstep(0.05, 0.15, light_dir.y) * clamp01(1.0 - altitude_fraction);

    vec2 cs_sample = textureLod(cloud_shadow_map, cloud_shadow_pos, 0.0).xy;
    float cloud_shadow = cs_sample.x;
    // During rain, lock terrain sunlit clearings to the same cumulus gaps as godray shafts
    cloud_shadow = mix(cloud_shadow, cloud_cumulus_gap(cs_sample.y), rainStrength * 0.85);
    cloud_shadow = cloud_shadow * cloud_shadow_fade + (1.0 - cloud_shadow_fade);

    return cloud_shadow * CLOUD_SHADOWS_INTENSITY +
        (1.0 - CLOUD_SHADOWS_INTENSITY);
#endif
}

#if defined PROGRAM_PREPARE && defined CLOUD_SHADOWS
#include "/include/sky/clouds/altocumulus.glsl"
#include "/include/sky/clouds/cirrus.glsl"
#include "/include/sky/clouds/cumulus.glsl"
#include "/include/sky/clouds/cumulus_congestus.glsl"

vec2 render_cloud_shadow_map(vec2 uv) {
    if (length(uv * 2.0 - 1.0) >= 0.99) {
        return vec2(1.0);
    }

    // Transform position from scene-space to clouds-space
    vec3 ray_origin = unproject_cloud_shadow_map(uv);
    ray_origin =
        vec3(ray_origin.xz, ray_origin.y + eyeAltitude - SEA_LEVEL).xzy *
            CLOUDS_SCALE +
        vec3(0.0, planet_radius, 0.0);

    vec3 pos;
    float t, density, extinction_coeff;
    float shadow = 1.0;
    float distance_fade;
    float distance_fade_strength = 0.00000001 * pulse(light_dir.y, -0.01, 0.2);

#ifdef CLOUDS_CUMULUS
    extinction_coeff = 0.25 * clouds_params.l0_extinction_coeff;
    t = intersect_sphere(
            ray_origin,
            light_dir,
            clouds_cumulus_radius + 0.25 * clouds_cumulus_thickness
    )
            .y;
    pos = ray_origin + light_dir * t;
    distance_fade = exp2(-distance_fade_strength * length(pos.xy));
    density = clouds_cumulus_density(pos);
    shadow *=
        exp(-1.00 * distance_fade * extinction_coeff *
            clouds_cumulus_thickness * rcp(abs(light_dir.y) + eps) * density);
#endif

#ifdef CLOUDS_ALTOCUMULUS
    extinction_coeff = mix(0.05, 0.1, day_factor) * CLOUDS_ALTOCUMULUS_DENSITY *
        (1.0 - 0.10 * rainStrength);
    t = intersect_sphere(
            ray_origin,
            light_dir,
            clouds_altocumulus_radius + 0.5 * clouds_altocumulus_thickness
    )
            .y;
    pos = ray_origin + light_dir * t;
    distance_fade = exp2(-distance_fade_strength * length(pos.xy));
    density = clouds_altocumulus_density(pos);
    shadow *=
        exp(-1.00 * distance_fade * extinction_coeff *
            clouds_altocumulus_thickness * rcp(abs(light_dir.y) + eps) *
            density);
#endif

    // Un-floored top-layer cirrus/cirrocumulus shadow for colortex8.y godrays
    float shadow_shaft = shadow;
#ifdef CLOUDS_CIRRUS
    t = intersect_sphere(ray_origin, light_dir, clouds_cirrus_radius).y;
    pos = ray_origin + light_dir * t;
    distance_fade = exp2(-distance_fade_strength * length(pos.xy));
    density = clouds_cirrus_density(pos.xz, 0.5);
    float shadow_cirrus = exp(
        -1.00 * distance_fade * clouds_cirrus_extinction_coeff *
        clouds_cirrus_thickness * rcp(abs(light_dir.y) + eps) * density
    );
    shadow *= shadow_cirrus * 0.5 + 0.5;
    shadow_shaft *= shadow_cirrus;
#endif

    // Store un-slanted all-layer transmittance in .y for full 8-bit precision & 0 per-step pow()
    float shadow_all_vert =
        pow(max(shadow_shaft, 1e-4), clamp(light_dir.y, 0.12, 1.0));
    return vec2(shadow, shadow_all_vert);
}
#endif
#endif // INCLUDE_LIGHTING_CLOUD_SHADOWS
