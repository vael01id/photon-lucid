/*
--------------------------------------------------------------------------------

  Photon Shader by SixthSurge

  program/c0_vl:
  Calculate volumetric fog

--------------------------------------------------------------------------------
*/

#include "/include/global.glsl"

layout(location = 0) out vec3 fog_transmittance;
layout(location = 1) out vec4 fog_scattering;

/* RENDERTARGETS: 6,7 */

in vec2 uv;

flat in vec3 ambient_color;
flat in vec3 light_color;

#if defined WORLD_OVERWORLD
#include "/include/fog/overworld/parameters.glsl"
flat in OverworldFogParameters fog_params;
#endif

// ------------
//   Uniforms
// ------------

uniform sampler2D noisetex;

uniform sampler3D colortex0; // 3D worley noise
uniform sampler2D colortex1; // gbuffer data
uniform sampler2D colortex3; // translucent color
uniform sampler2D colortex4; // sky map
uniform sampler2D colortex7; // previous frame fog scattering
uniform sampler2D colortex8; // cloud shadow map

uniform sampler2D depthtex0;
uniform sampler2D depthtex1;

#ifndef WORLD_NETHER
#ifdef SHADOW
uniform sampler2D shadowtex0;
uniform sampler2D shadowtex1;
#ifdef SHADOW_COLOR
uniform sampler2D shadowcolor0;
#endif
#endif
#endif

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;

uniform mat4 gbufferPreviousModelView;
uniform mat4 gbufferPreviousProjection;

uniform mat4 shadowModelView;
uniform mat4 shadowModelViewInverse;
uniform mat4 shadowProjection;
uniform mat4 shadowProjectionInverse;

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;

uniform float near;
uniform float far;

uniform float blindness;
uniform float darknessFactor;
uniform float eyeAltitude;
uniform float rainStrength;
uniform float wetness;

uniform float sunAngle;
uniform float frameTimeCounter;

uniform int isEyeInWater;
uniform int worldTime;
uniform int moonPhase;
uniform int frameCounter;

uniform float world_age;
uniform bool world_age_changed;

uniform vec3 light_dir;
uniform vec3 sun_dir;
uniform vec3 moon_dir;

uniform vec2 view_res;
uniform vec2 view_pixel_size;
uniform vec2 taa_offset;

uniform float eye_skylight;
uniform float desert_sandstorm;

uniform float time_sunrise;
uniform float time_noon;
uniform float time_sunset;
uniform float time_midnight;

// ------------
//   Includes
// ------------

#if defined WORLD_OVERWORLD
#include "/include/fog/overworld/raymarched.glsl"
#endif

#if defined WORLD_END
#include "/include/fog/end_fog_vl.glsl"
#endif

#include "/include/fog/water_fog_vl.glsl"
#include "/include/misc/lod_mod_support.glsl"
#include "/include/utility/encoding.glsl"
#include "/include/utility/random.glsl"
#include "/include/utility/space_conversion.glsl"

#if defined LPV_VL && defined COLORED_LIGHTS
uniform sampler3D light_sampler_a;
uniform sampler3D light_sampler_b;

#include "/include/fog/lpv_fog.glsl"
#endif

void main() {
#if !defined VL && !(defined LPV_VL && defined COLORED_LIGHTS)
    fog_scattering = vec4(0.0);
    fog_transmittance = vec3(1.0);
    return;
#endif

    ivec2 fog_texel = ivec2(gl_FragCoord.xy);
    ivec2 view_texel = clamp(
        ivec2(gl_FragCoord.xy * taau_render_scale * rcp(VL_RENDER_SCALE)),
        ivec2(0),
        textureSize(depthtex0, 0) - 1
    );

    float depth0 = texelFetch(depthtex0, view_texel, 0).x;
    if (depth0 < hand_depth) {
        fog_scattering = vec4(0.0);
        fog_transmittance = vec3(1.0);
        return;
    }
    float depth1 = texelFetch(depthtex1, view_texel, 0).x;
    vec4 gbuffer_data_0 = texelFetch(colortex1, view_texel, 0);

#ifdef LOD_MOD_ACTIVE
    mat4 projection_matrix, projection_matrix_inverse;
    bool is_lod;
    float depth_lod = texelFetch(lod_depth_tex, view_texel, 0).x;

    if (depth0 == 1.0) {
        is_lod = true;
        depth0 = depth_lod;
        depth1 = depth_lod;
        projection_matrix = lod_projection_matrix;
        projection_matrix_inverse = lod_projection_matrix_inverse;
    } else {
        is_lod = false;
        projection_matrix = gbufferProjection;
        projection_matrix_inverse = gbufferProjectionInverse;
    }
#else
#define is_lod false
#define projection_matrix gbufferProjection
#define projection_matrix_inverse gbufferProjectionInverse
#endif

    float skylight = unpack_unorm_2x8(gbuffer_data_0.w).y;

    vec3 view_pos =
        screen_to_view_space(projection_matrix_inverse, vec3(uv, depth0), true);
    vec3 scene_pos = view_to_scene_space(view_pos);
    vec3 world_pos = scene_pos + cameraPosition;

    vec3 view_back_pos = screen_to_view_space(vec3(uv, depth1), true);
    vec3 scene_back_pos = view_to_scene_space(view_back_pos);
    vec3 world_back_pos = scene_back_pos + cameraPosition;

    float dither = texelFetch(noisetex, fog_texel & 511, 0).b;
    dither = r1(frameCounter, dither);

    vec3 world_start_pos = gbufferModelViewInverse[3].xyz + cameraPosition;
    vec3 world_end_pos = world_pos;

    // Volumetric lighting

#if defined VL
    switch (isEyeInWater) {
        case 0:
#if defined WORLD_OVERWORLD
            mat2x3 fog = raymarch_air_fog(
                world_start_pos,
                world_end_pos,
                depth0 == 1.0,
                skylight,
                dither
            );
#elif defined WORLD_NETHER
            mat2x3 fog = mat2x3(vec3(0.0), vec3(1.0));
#elif defined WORLD_END
            mat2x3 fog = raymarch_end_fog(
                world_start_pos,
                world_end_pos,
                depth0 == 1.0,
                dither
            );
#endif

            fog_scattering = vec4(fog[0], 1.0);
            fog_transmittance = fog[1];

            break;

        case 1:
            mat2x3 water_fog = raymarch_water_fog(
                world_start_pos,
                world_end_pos,
                depth0 == 1.0,
                dither
            );

            fog_scattering = vec4(water_fog[0], 1.0);
            fog_transmittance = water_fog[1];

            break;

        default:
            fog_scattering = vec4(0.0, 0.0, 0.0, 1.0);
            fog_transmittance = vec3(1.0);

            break;

        // Prevent potential game crash due to empty switch statement
        case -1:
            break;
    }
#else
    fog_scattering = vec4(0.0, 0.0, 0.0, 1.0);
    fog_transmittance = vec3(1.0);
#endif

#if defined LPV_VL && defined COLORED_LIGHTS
    fog_scattering.rgb +=
        get_lpv_fog_scattering(world_start_pos, world_end_pos, dither);
#endif

    // Encode linear view depth in colortex7.a for zero-ghost mob/cow/tree temporal rejection
    float enc_z = depth0 == 1.0 ? 1.0 : (1.0 - rcp(1.0 + max0(-view_pos.z) * 0.08));
    fog_scattering.a = enc_z;

#if defined VL
    // Eclipse-style temporal accumulation on colortex7 with depth rejection
    vec3 reproj_scene = depth0 == 1.0
        ? normalize(scene_pos) * 512.0
        : scene_pos;
    vec3 prev_view = transform(
        gbufferPreviousModelView,
        reproj_scene + (cameraPosition - previousCameraPosition)
    );
    vec2 prev_uv = project_and_divide(gbufferPreviousProjection, prev_view).xy * 0.5 + 0.5;
    bool valid_prev = frameCounter > 1 && !world_age_changed &&
        clamp01(prev_uv) == prev_uv && prev_view.z < -0.01;
    if (valid_prev) {
        vec4 prev_data = texture(colortex7, prev_uv);
        if (!any(isnan(prev_data)) && !any(isinf(prev_data))) {
            vec3 prev_scat = clamp(prev_data.rgb, vec3(0.0), vec3(65000.0));
            // Instant reset when a cow/mob/tree walks across sky or distant valley
            bool depth_discontinuity = abs(prev_data.a - enc_z) > 0.05;
            if (!depth_discontinuity) {
                float uv_move = length(prev_uv - uv);
                float cam_move = length(cameraPosition - previousCameraPosition);
                float alpha = clamp(
                    mix(0.12, 0.45, smoothstep(0.0, 0.035, uv_move) + 0.5 * smoothstep(0.0, 0.5, cam_move)),
                    0.12,
                    0.55
                );
                fog_scattering.rgb = mix(prev_scat, fog_scattering.rgb, alpha);
            }
        }
    }
#endif
}
