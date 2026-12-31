/*
--------------------------------------------------------------------------------

  Photon Shader by SixthSurge

  program/post/bloom/gaussian0.fsh
  1D horizontal gaussian blur pass for bloom tiles

--------------------------------------------------------------------------------
*/

#include "/include/global.glsl"

#define bloom_tile_scale(i) 0.5 * exp2(-(i))
#define bloom_tile_offset(i) \
    vec2(1.0 - exp2(-(i)), float((i) & 1) * (1.0 - 0.5 * exp2(-(i))))

layout(location = 0) out vec3 bloom_tiles;

/* RENDERTARGETS: 0 */

in vec2 uv;

uniform sampler2D colortex0;

uniform vec2 view_res;

void main() {
    ivec2 texel = ivec2(gl_FragCoord.xy);

    // Calculate the bounds of the tile containing the fragment

    int tile_index = int(-log2(clamp(1.0 - uv.x, eps, 1.0)));

    float tile_scale = bloom_tile_scale(tile_index);
    vec2 tile_offset = bloom_tile_offset(tile_index);

    ivec2 bounds_min = ivec2(view_res * tile_offset);
    ivec2 bounds_max = ivec2(view_res * (tile_offset + tile_scale));

    // Discard fragments that aren't part of a bloom tile

    if (clamp(texel.y, bounds_min.y, bounds_max.y) != texel.y ||
        tile_index > 5) {
        discard;
        return;
    }

    // Horizontal 5-tap hardware bilinear gaussian blur (exact 9-tap binomial weights)
    const float w0 = 0.2734375;
    const float w12 = 0.328125;
    const float w34 = 0.03515625;
    const float o12 = 1.33333333;
    const float o34 = 3.11111111;

    vec2 rcp_res = 1.0 / view_res;
    float min_x = (float(bounds_min.x) + 2.5) * rcp_res.x;
    float max_x = max(min_x, (float(bounds_max.x) - 1.5) * rcp_res.x);
    float y = gl_FragCoord.y * rcp_res.y;
    float x = gl_FragCoord.x * rcp_res.x;

    vec2 d12 = vec2(o12 * rcp_res.x, 0.0);
    vec2 d34 = vec2(o34 * rcp_res.x, 0.0);

    bloom_tiles = textureLod(colortex0, vec2(clamp(x, min_x, max_x), y), 0.0).rgb * w0;
    bloom_tiles += (textureLod(colortex0, vec2(clamp(x - d12.x, min_x, max_x), y), 0.0).rgb +
                    textureLod(colortex0, vec2(clamp(x + d12.x, min_x, max_x), y), 0.0).rgb) * w12;
    bloom_tiles += (textureLod(colortex0, vec2(clamp(x - d34.x, min_x, max_x), y), 0.0).rgb +
                    textureLod(colortex0, vec2(clamp(x + d34.x, min_x, max_x), y), 0.0).rgb) * w34;
}
