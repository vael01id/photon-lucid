#if !defined INCLUDE_SKY_CLOUDS_SAMPLING
#define INCLUDE_SKY_CLOUDS_SAMPLING

// Sample filtered clouds
vec4 read_clouds_and_aurora(vec2 uv, out float apparent_distance) {
#if defined WORLD_OVERWORLD
    // Soften clouds for new pixels
    ivec2 c12_max = textureSize(colortex12, 0) - 1;
    ivec2 c12_texel = clamp(ivec2(uv * view_res * taau_render_scale), ivec2(0), c12_max);
    float pixel_age = texelFetch(colortex12, c12_texel, 0).y;
    float ld = mix(0.5, 3.0, dampen(max0(1.0 - 0.08 * pixel_age)));

    apparent_distance = texelFetch(colortex12, c12_texel, 0).x;
    if (isnan(apparent_distance) || isinf(apparent_distance)) {
        apparent_distance = 60000.0;
    }
    vec4 result = textureLod(colortex11, uv * taau_render_scale, ld);

    if (LIGHTNING_FLASH_UNIFORM > 0.01) {
        float ambient_scattering =
            texture(colortex12, uv * taau_render_scale).z;
        result.xyz += LIGHTNING_FLASH_UNIFORM * lightning_flash_intensity *
            ambient_scattering;
    }

    result.xyz *= clamp01(1.0 - blindness - darknessFactor);

    return result;
#else
    return vec4(0.0, 0.0, 0.0, 1.0);
#endif
}

#endif // INCLUDE_SKY_CLOUDS_SAMPLING
