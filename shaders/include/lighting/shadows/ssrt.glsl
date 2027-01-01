#if !defined INCLUDE_LIGHTING_SHADOWS_SSRT_SHADOWS
#define INCLUDE_LIGHTING_SHADOWS_SSRT_SHADOWS

#include "/include/lighting/shadows/common.glsl"
#include "/include/utility/random.glsl"
#include "/include/utility/sampling.glsl"
#include "/include/utility/space_conversion.glsl"

bool raymarch_shadow(
    sampler2D depth_sampler,
    mat4 projection_matrix,
    mat4 projection_matrix_inverse,
    float z_near,
    float z_far,
    vec3 ray_origin_screen,
    vec3 ray_origin_view,
    vec3 ray_dir_view,
    bool has_sss,
    float dither,
    out float sss_depth
) {
    const uint step_count = uint(SHADOW_SSRT_STEPS);

    // Prevent ray from crossing behind the camera near plane (Eclipse SSRT_Shadows)
    float max_dist = z_far * 1.7320508;
    float ray_length =
        (ray_origin_view.z + ray_dir_view.z * max_dist > -z_near)
            ? (-z_near - ray_origin_view.z) / max(ray_dir_view.z, eps)
            : max_dist;

    // Uniform screen-space step (~0.032 reach for tighter cache locality + finer ridge hits)
    vec3 ray_step =
        view_to_screen_space(
            projection_matrix,
            ray_origin_view + ray_dir_view * ray_length,
            true
        ) -
        ray_origin_screen;
    float step_denom = max(max(abs(ray_step.x), abs(ray_step.y)) / 0.0005, 400.0);
    ray_step *= (64.0 / float(step_count)) / step_denom;

    vec3 ray_pos = ray_origin_screen + ray_step * (0.3 + dither);

    bool hit = false;
    bool hit_after_sss = false;
    bool sss_raymarch = has_sss;
    vec3 exit_pos = ray_origin_screen;
    ivec2 max_depth_texel = textureSize(depth_sampler, 0) - 1;
    // Match rendered TAAU bounds [0, view_res * taau_render_scale) for BOTH colortex15 and vxDepthTexOpaque
    vec2 active_depth_size = min(view_res * taau_render_scale, vec2(max_depth_texel + 1));
    float inv_far = rcp(max(z_far, 1.0));

    for (uint i = 0u; i < step_count; ++i, ray_pos += ray_step) {
#ifdef LOD_MOD_ACTIVE
        if (ray_pos.z < 0.0) {
            continue;
        }
#endif
        if (clamp01(ray_pos.xy) != ray_pos.xy || ray_pos.z >= 1.0) {
            break;
        }

        ivec2 depth_texel = clamp(
            ivec2(ray_pos.xy * active_depth_size),
            ivec2(0),
            max_depth_texel
        );
        float depth = texelFetch(depth_sampler, depth_texel, 0).x;

        if (depth != 0.0 && depth < ray_pos.z) {
            float z_ray = screen_to_view_space_depth(
                projection_matrix_inverse,
                ray_pos.z
            );
            float z_sample =
                screen_to_view_space_depth(projection_matrix_inverse, depth);

            float z_diff = z_ray - z_sample;
            float z_bias = max(0.06, z_ray * 0.0012);
            float z_norm = max0(z_ray * inv_far);
            float rel_dist = z_diff / max(z_ray, eps);
            // Match Eclipse SSRT_Shadows relative thickness (~2.5m @ 100m, stops giant black blobs)
            bool inside =
                z_diff > z_bias && rel_dist < 0.035 / (1.0 + z_norm);
            hit = inside || hit;

            if (sss_raymarch) {
                if (!inside) {
                    exit_pos = ray_pos;
                    sss_raymarch = false;
                }
            } else {
                hit_after_sss = inside || hit_after_sss;
                if (hit) {
                    break;
                }
            }
        } else if (sss_raymarch) {
            exit_pos = ray_pos;
            sss_raymarch = false;
        }
    }

    if (has_sss) {
        exit_pos =
            screen_to_view_space(projection_matrix_inverse, exit_pos, true);
        sss_depth = hit_after_sss
            ? -1.0
            : max0(distance(ray_origin_view, exit_pos) * 0.2);
    } else {
        sss_depth = 0.0;
    }

    return hit;
}

float get_screen_space_shadows(
    vec2 position_screen_xy,
    vec3 position_view,
    float depth,
#ifdef LOD_MOD_ACTIVE
    float depth_lod,
#endif
    float skylight,
    bool has_sss,
    inout float sss_depth
) {
    float light_leak_fix = get_lightmap_light_leak_prevention(skylight);
    if (light_leak_fix <= eps) {
        sss_depth = 0.0;
        return 0.0;
    }

    // Static blue-noise dither avoids per-frame strobing on thin distant Voxy cliffs
    float dither = texelFetch(noisetex, ivec2(gl_FragCoord.xy) & 511, 0).b;

    // No random sphere jitter: avoids speckled shadow halos on distant foliage
    vec3 ray_dir = view_light_dir;

#ifdef LOD_MOD_ACTIVE
    // Which depth map to raymarch depends on distance
    // Closer fragments: use combined depth texture (so MC terrain can cast)
    // Further fragments: use LoD depth texture (maximise precision)

    bool raymarch_combined_depth = length_squared(position_view) <
        sqr(far + 64.0); // heuristic of 4 chunks overlap
    bool hit;

    /*
    #ifdef MC_GL_KHR_shader_subgroup
    // Using subgroup ops, we make sure that if any fragments in a warp are
    raymarching the
    // combined depth buffer, they all do, to avoid divergent branches.
    raymarch_combined_depth = subgroupAny(raymarch_combined_depth);
    #endif
    */

    if (raymarch_combined_depth) {
        hit = raymarch_shadow(
            combined_depth_tex,
            combined_projection_matrix,
            combined_projection_matrix_inverse,
            combined_near,
            combined_far,
            vec3(position_screen_xy, depth),
            position_view,
            ray_dir,
            has_sss,
            dither,
            sss_depth
        );
    } else {
        hit = raymarch_shadow(
            lod_depth_tex_solid,
            lod_projection_matrix,
            lod_projection_matrix_inverse,
            combined_near,
            combined_far,
            vec3(position_screen_xy, depth_lod),
            screen_to_view_space(
                lod_projection_matrix_inverse,
                vec3(position_screen_xy, depth_lod),
                true
            ),
            ray_dir,
            has_sss,
            dither,
            sss_depth
        );
    }
#else
    bool hit = raymarch_shadow(
        depthtex1,
        gbufferProjection,
        gbufferProjectionInverse,
        near,
        far * 4.0,
        vec3(position_screen_xy, depth),
        position_view,
        view_light_dir,
        has_sss,
        dither,
        sss_depth
    );
#endif

    return float(!hit) * light_leak_fix;
}

#endif // INCLUDE_LIGHTING_SHADOWS_SSRT_SHADOWS
