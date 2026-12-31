/*
--------------------------------------------------------------------------------

  Photon Shader by SixthSurge

  program/post/bloom/gaussian0.fsh
  1D vertical gaussian blur pass for bloom tiles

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

    float a = -log2(clamp(1.0 - uv.x, eps, 1.0));
    int tile_index = int(a);

    float tile_scale = bloom_tile_scale(tile_index);
    vec2 tile_offset = bloom_tile_offset(tile_index);

    ivec2 bounds_min = ivec2(view_res * tile_offset);
    ivec2 bounds_max = ivec2(view_res * (tile_offset + tile_scale));

    // Apply padding around bloom tiles

    if (clamp(texel.y, bounds_min.y, bounds_max.y) != texel.y ||
        tile_index > 5) {
        // Get index of closest tile
        int closest_tile = (uv.y < 0.66)
            ? int(0.5 * a + 0.25) * 2
            : int(0.5 * a - 0.25) * 2 + 1;
        closest_tile = clamp(closest_tile, 0, 5);

        // Get bounds of closest tile
        float closest_scale = bloom_tile_scale(closest_tile);
        vec2 closest_offset = bloom_tile_offset(closest_tile);
        ivec2 closest_bounds_min = ivec2(view_res * closest_offset + 1);
        ivec2 closest_bounds_max =
            ivec2(view_res * (closest_offset + closest_scale) - 1);
        closest_bounds_max = max(closest_bounds_min, closest_bounds_max);

        // Clamp to closest tile
        bloom_tiles = texelFetch(
                          colortex0,
                          clamp(texel, closest_bounds_min, closest_bounds_max),
                          0
        )
                          .rgb;

        return;
    }

    // Vertical 5-tap hardware bilinear gaussian blur (exact 9-tap binomial weights)
    const float w0 = 0.2734375;
    const float w12 = 0.328125;
    const float w34 = 0.03515625;
    const float o12 = 1.33333333;
    const float o34 = 3.11111111;

    vec2 rcp_res = 1.0 / view_res;
    float min_y = (float(bounds_min.y) + 2.5) * rcp_res.y;
    float max_y = max(min_y, (float(bounds_max.y) - 1.5) * rcp_res.y);
    float x = gl_FragCoord.x * rcp_res.x;
    float y = gl_FragCoord.y * rcp_res.y;

    float d12 = o12 * rcp_res.y;
    float d34 = o34 * rcp_res.y;

    bloom_tiles = textureLod(colortex0, vec2(x, clamp(y, min_y, max_y)), 0.0).rgb * w0;
    bloom_tiles += (textureLod(colortex0, vec2(x, clamp(y - d12, min_y, max_y)), 0.0).rgb +
                    textureLod(colortex0, vec2(x, clamp(y + d12, min_y, max_y)), 0.0).rgb) * w12;
    bloom_tiles += (textureLod(colortex0, vec2(x, clamp(y - d34, min_y, max_y)), 0.0).rgb +
                    textureLod(colortex0, vec2(x, clamp(y + d34, min_y, max_y)), 0.0).rgb) * w34;
}
