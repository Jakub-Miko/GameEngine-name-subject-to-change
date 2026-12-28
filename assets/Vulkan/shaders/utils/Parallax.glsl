#define PARALLAX_LAYERS 10

//vec3 ParallaxOcclusionMapping(vec2 uv, vec3 view_dir, float scale) {
//    int layers = int(PARALLAX_LAYERS);
//    float depth_step = 1.0 / float(layers);
//    float current_depth = 1.0;
//    vec2 current_uv = uv;
//    vec2 uv_step = view_dir.xy * (depth_step * scale / max(view_dir.z, 0.1));
//    float sampled_depth = texture(Heightmap, current_uv).x;
//
//    for (int i = 0; i < layers; i++) {
//        if (sampled_depth >= current_depth) break;
//        current_uv -= uv_step;
//        current_depth -= depth_step;
//        sampled_depth = texture(Heightmap, current_uv).x;
//    }
//
//    vec2 before_uv = current_uv + uv_step;
//    float before_sampled_depth = texture(Heightmap, before_uv).x;
//    float before_diff = (current_depth + depth_step) - before_sampled_depth;
//    float after_diff = sampled_depth - current_depth;
//
//    float denom = after_diff + before_diff;
//    float interpolate = (denom > 1e-5) ? clamp(after_diff / denom, 0.0, 1.0) : 0.0;
//
//    float d0 = clamp(1.0 - current_depth, 0.0, 1.0) * scale;
//    float d1 = clamp(1.0 - (current_depth + depth_step), 0.0, 1.0) * scale;
//
//    return mix(vec3(current_uv, d0), vec3(before_uv, d1), interpolate);
//}

vec3 ParallaxOcclusionMapping(vec2 uv, vec3 view_dir, float scale) {
    vec2 dx = dFdx(uv), dy = dFdy(uv);

    // more layers at grazing angles
    int layers = int(mix(48.0, 16.0, clamp(view_dir.z, 0.0, 1.0)));
    float layer_step = 1.0 / float(layers);
    vec2 uv_per_height = view_dir.xy * scale / max(view_dir.z, 0.1);

    // ray height: 1 = top surface, 0 = deepest
    float above = 1.0;
    float below = 1.0;
    for (int i = 0; i <= layers; i++) {
        below = 1.0 - float(i) * layer_step;
        float h = textureGrad(Heightmap, uv - uv_per_height * (1.0 - below), dx, dy).x;
        if (h >= below) break;
        above = below;
    }

    // binary search between the last two layers
    for (int i = 0; i < 6; i++) {
        float mid = 0.5 * (above + below);
        float h = textureGrad(Heightmap, uv - uv_per_height * (1.0 - mid), dx, dy).x;
        if (h >= mid) below = mid;
        else above = mid;
    }

    float ray_height = 0.5 * (above + below);
    return vec3(uv - uv_per_height * (1.0 - ray_height), (1.0 - ray_height) * scale);
}