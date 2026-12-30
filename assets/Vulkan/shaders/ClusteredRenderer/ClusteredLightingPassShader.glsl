/*
#RootSignature
{
	"RootSignature": [
		{
			"name" : "conf",
			"type" : "constant_buffer"
		},
		{
			"name" : "point_light_buffer",
			"type" : "storage_buffer"
		},
		{
			"name" : "directional_light_buffer",
			"type" : "storage_buffer"
		},
		{
			"name" : "skylight_buffer",
			"type" : "storage_buffer"
		},
		{
			"name" : "light_assignment_buffer",
			"type" : "storage_buffer"
		},
		{
			"name" : "cluster_buffer",
			"type" : "storage_buffer"
		},
		{
			"name" : "GBufferMaterial",
			"type" : "material",
			"material_path": "api:GBufferMaterialLayout.json"
		},
		{
			"name" : "point_light_shadow_maps",
			"type" : "resource_store",
			"store_type" : "texture_2D_cubemap"
		},
		{
			"name" : "directional_light_shadow_maps",
			"type" : "resource_store",
			"store_type" : "texture_2D_array"
		},
		{
			"name" : "skylight_reflection_maps",
			"type" : "resource_store",
			"store_type" : "texture_2D_cubemap"
		}
	]

}
#end
*/
// #Vertex //--------------------------------------------------
#version 430

layout(location = 0) in vec2 position;

layout(set = 0, binding = 0) uniform conf {
	mat4 projection_matrix;
	vec2 pixel_size;
	float depth_constant_a;
	float depth_constant_b;
	int light_count;
};

out vec2 light_volume_pos;

void main() {
	gl_Position = vec4(position, 0.0, 1.0);
	vec3 light_pos = vec3(inverse(projection_matrix) * vec4(position.xy, -1.0, 1.0));
	light_volume_pos = light_pos.xy / abs(light_pos.z);
}

// #end
// #Fragment //------------------------------------------------
#version 430

#extension GL_EXT_nonuniform_qualifier : require

layout(location = 0) out vec4 color_out;

layout(set = 1, binding = 0) uniform sampler2D Color;
layout(set = 1, binding = 1) uniform sampler2D Normal;
layout(set = 1, binding = 2) uniform sampler2D Material;
layout(set = 1, binding = 3) uniform sampler2D DepthBuffer;

layout(set = 2, binding = 0) uniform samplerCube PointShadowMaps[];
layout(set = 3, binding = 0) uniform sampler2DArrayShadow DirectionalShadowMaps[];
layout(set = 4, binding = 0) uniform samplerCube SkylightReflectionMaps[];

#ifndef HARD_CODE_CASCADES
#define HARD_CODE_CASCADES 5
#endif

struct PointLight {
	mat4 light_matrix;
	vec4 position_and_radius;
	vec4 Light_Color;
	float range;
	float area;
	uint shadow_index;
	float light_far_plane;
	float light_near_plane;
	uint screen_space_shadows_enabled;
};

struct DirectionalLight {
	mat4 light_matrix[HARD_CODE_CASCADES];
	vec4 direction;
	vec4 Light_Color;
	vec2 shadowmap_pixel_size;
	uint shadow_index;
	float light_far_plane;
	float shadow_bias;
	uint screen_space_shadows_enabled;
};

struct Skylight {
	vec4 Light_Color;
	uint specular_map_index;
	uint diffuse_map_index;
};

layout(set = 0, binding = 0) uniform conf {
	mat4 projection_matrix;
	mat4 inverse_view_matrix;
	vec2 pixel_size;
	float depth_constant_a;
	float depth_constant_b;
	uvec3 cluster_grid_size;
	int point_light_count;
	int directional_light_count;
	int skylight_count;
	float near_plane;
	float far_plane;
	float screen_space_shadow_distance;
	float screen_space_shadow_bias;
	float screen_space_shadow_thickness;
	uint num_of_screenspace_shadow_samples;
	uint num_of_screenspace_shadow_fade_samples;
};

layout(set = 0, binding = 1) readonly buffer point_light_buffer {
	PointLight point_lights[];
};

layout(set = 0, binding = 2) readonly buffer directional_light_buffer {
	DirectionalLight directional_lights[];
};

layout(set = 0, binding = 3) readonly buffer skylight_buffer {
	Skylight skylights[];
};

layout(std430, set=0, binding = 4) readonly buffer light_assignment_buffer
{
	uint light_assignment_indicies[];
};

struct ClusterLightAssignment {
	uint start_index;
	uint count;
};

layout(std430, set=0, binding = 5) readonly buffer cluster_buffer
{
	ClusterLightAssignment cluster_assignments[];
};


in vec2 light_volume_pos;

struct GBufferData {
 	vec3 color;
	vec3 normals;
	float roughness;
	float metallic;
	vec4 view_space_pos_and_depth;
};

vec3 GetFragmentPosition(float depth) {
	return vec3(light_volume_pos, -1.0) * depth;
}

uint get_depth_slice_index(float depth) {
	float scale = cluster_grid_size.z / (log2(far_plane/near_plane));
	float bias = -scale*log2(near_plane);
	return int(min(max(log2(depth)*scale + bias, 0.0f), cluster_grid_size.z - 1));
}

uint get_cluster_index(vec2 coords, float depth) {
	uint slice = get_depth_slice_index(depth);

	coords.y = 1.0f - coords.y;
	uvec3 cluster_coords = uvec3(min(uvec2(coords.xy * vec2(cluster_grid_size.xy)), cluster_grid_size.xy - 1u),
		slice);

	uint index = cluster_coords.x
		+ cluster_coords.y * cluster_grid_size.x
		+ cluster_coords.z * cluster_grid_size.x * cluster_grid_size.y;

	return index;
}

float calculate_shadows_directional(vec3 view_space_pos, uint index, vec3 normal) {
	vec3 to_light = -normalize(directional_lights[index].direction.xyz);

	// flat geometric normal (ignores normal map and parallax)
	vec3 ng = normalize(cross(dFdx(view_space_pos), dFdy(view_space_pos)));
	if (dot(ng, view_space_pos) > 0.0) ng = -ng;

	// parallax: go to the recessed point, then toward the light back up to the surface
	float d = texelFetch(Material, ivec2(gl_FragCoord.xy), 0).x;  // your offset depth target
	vec3 displaced = view_space_pos * (d / -view_space_pos.z);
	float below = max(dot(view_space_pos - displaced, ng), 0.0);
	vec3 receiver = displaced + to_light * (below / max(dot(ng, to_light), 0.2));

	float depth = (abs(receiver.z) - near_plane) / (far_plane - near_plane);
	int cascade = clamp(int(sqrt(max(depth, 0.0)) * float(HARD_CODE_CASCADES)),
						0, HARD_CODE_CASCADES - 1);

	mat4 m = directional_lights[index].light_matrix[cascade];
	float texel_size = 2.0 * directional_lights[index].shadowmap_pixel_size.x
	/ length(vec3(m[0][0], m[1][0], m[2][0]));

	float n_dot_l = clamp(dot(ng, to_light), 0.0, 1.0);
	float slope = sqrt(1.0 - n_dot_l * n_dot_l);

	vec3 offset_pos = receiver
	+ ng * directional_lights[index].shadow_bias * texel_size * max(slope, 0.1);

	vec4 light_space_pos = m * vec4(offset_pos, 1.0);
	vec3 light_space_coords = light_space_pos.xyz / light_space_pos.w;
	float current_depth = light_space_coords.z;
	light_space_coords = light_space_coords * 0.5 + 0.5;

	vec2 texel = directional_lights[index].shadowmap_pixel_size;
	float accumulate = 0.0;
	for (int x = -1; x <= 1; x++) {
		for (int y = -1; y <= 1; y++) {
			vec4 shadow_coords = vec4(light_space_coords.x + x * texel.x,
			(1.0 - light_space_coords.y) + y * texel.y,
			cascade, current_depth);
			accumulate += texture(DirectionalShadowMaps[directional_lights[index].shadow_index],
								  shadow_coords);
		}
	}
	return accumulate / 9.0;
}
#include <shaders/utils/poisson_disks.glsl>

#define PCSS_SAMPLES 64

vec3 clip_ray(vec3 origin, vec3 direction ,vec3 minimum, vec3 maximum, float w) {
	vec3 signs = step(0.0, direction);
	vec3 wall_distances = (mix(minimum, maximum, signs) - origin) / direction;
	float t = min(wall_distances.x, min(wall_distances.y, wall_distances.z));
	t = w > 0.0 ? min(t, 1.0) : t;
	return t*direction;
}


float linear_depth(float d) {
	return depth_constant_b / (d - depth_constant_a);
}

bool ray_hit(vec3 p, inout float previous_depth) {
	vec2 uv = p.xy * vec2(0.5, -0.5) + 0.5;

	float ray_depth = linear_depth(p.z);
	float diff = ray_depth - texture(Material, uv).x;

	float bias = ray_depth * screen_space_shadow_bias;
	float thickness = max(ray_depth * screen_space_shadow_thickness, abs(ray_depth - previous_depth));
	previous_depth = ray_depth;

	return diff > bias && diff < bias + thickness;
}

float march_ray(vec3 origin, vec3 scaled_direction) {
	vec2 pixels = abs(scaled_direction.xy) * 0.5 / pixel_size;
	float ray_pixels = max(max(pixels.x, pixels.y), 1.0);

	vec3 pixel_step = scaled_direction / ray_pixels;
	int steps = min(int(ray_pixels), int(num_of_screenspace_shadow_samples));
	int solid_steps = max(steps - int(num_of_screenspace_shadow_fade_samples), 0);

	float previous_depth = linear_depth(origin.z);

	for (int i = 1; i <= solid_steps; i++) {
		if (ray_hit(origin + float(i) * pixel_step, previous_depth)) return 0.0;
	}

	for (int i = solid_steps + 1; i <= steps; i++) {
		if (ray_hit(origin + float(i) * pixel_step, previous_depth)) {
			return float(i - solid_steps) / float(steps - solid_steps + 1);
		}
	}

	return 1.0;
}

float calculate_screen_space_shadows(vec3 view_space_pos, vec3 light_view_space_pos, vec2 coords) {
	float offset_depth = texture(Material, coords).x;
	vec3 start = view_space_pos * (offset_depth / -view_space_pos.z);

	vec3 to_light = light_view_space_pos - start;
	float dist = length(to_light);
	vec3 target = start + to_light / dist * min(dist, screen_space_shadow_distance);

	vec4 light_pos = projection_matrix * vec4(target, 1.0);
	light_pos.xyz /= light_pos.w;

	vec4 screen_pos = projection_matrix * vec4(start,1);
	screen_pos /= screen_pos.w;

	vec3 screen_space_dir = (light_pos.xyz - screen_pos.xyz) * sign(light_pos.w);
	screen_space_dir = clip_ray(screen_pos.xyz, screen_space_dir, vec3(-1,-1,0), vec3(1,1,1), light_pos.w);

	return march_ray(screen_pos.xyz, screen_space_dir);
}

float calculate_shadows_point(vec3 view_space_pos, uint index, vec3 normal) {
	vec3 to_light = normalize(point_lights[index].position_and_radius.xyz - view_space_pos);

	// flat geometric normal (ignores normal map and parallax)
	vec3 ng = normalize(cross(dFdx(view_space_pos), dFdy(view_space_pos)));
	if (dot(ng, view_space_pos) > 0.0) ng = -ng;

	// parallax: go to the recessed point, then toward the light back up to the surface
	float d = texelFetch(Material, ivec2(gl_FragCoord.xy), 0).x;  // your offset depth target
	vec3 displaced = view_space_pos * (d / -view_space_pos.z);
	float below = max(dot(view_space_pos - displaced, ng), 0.0);
	vec3 receiver = displaced + to_light * (below / max(dot(ng, to_light), 0.2));

	// normal offset in view space, BEFORE the light matrix
	vec3 light_space_pos = (point_lights[index].light_matrix * vec4(receiver + ng * 0.02, 1.0)).xyz;

	float light_size_uv = point_lights[index].area / point_lights[index].light_near_plane;
	float receiver_depth = length(light_space_pos);
	float min_blocker_dist = max(point_lights[index].light_near_plane, point_lights[index].area);
	float blocker_search_size = light_size_uv * ((receiver_depth - min_blocker_dist) / receiver_depth);
	blocker_search_size = clamp(blocker_search_size, 0.0, 0.1);
	float current_depth = receiver_depth / point_lights[index].light_far_plane;

	vec3 pos = normalize(light_space_pos);
	pos.y *= -1.0;
	vec3 tangent = normalize(cross(pos, vec3(0, 1, 0)));
	vec3 bitangent = cross(pos, tangent);

	float accum = 0.0;
	float count = 0.0;
	for (int i = 0; i < PCSS_SAMPLES; i++) {
		float depth = texture(PointShadowMaps[nonuniformEXT(point_lights[index].shadow_index)],
							  normalize(pos + (poisson_disks[i].x * tangent + poisson_disks[i].y * bitangent) * blocker_search_size)).x;
		if (depth < current_depth) {
			accum += depth * point_lights[index].light_far_plane;
			count++;
		}
	}
	if (count < 1.0) return 1.0;
	accum /= count;

	float search_width = (receiver_depth - accum) / accum;
	search_width *= light_size_uv * point_lights[index].light_near_plane / receiver_depth;

	count = 0.0;
	for (int i = 0; i < PCSS_SAMPLES; i++) {
		float depth = texture(PointShadowMaps[nonuniformEXT(point_lights[index].shadow_index)],
							  normalize(pos + (poisson_disks[i].x * tangent + poisson_disks[i].y * bitangent) * search_width)).x;
		if (depth > current_depth) count++;
	}

	return count / float(PCSS_SAMPLES);
}
#include <shaders/utils/NormalPacking.glsl>
#include <shaders/utils/PointAttenuationFalloff.glsl>
#include <shaders/utils/PBR.glsl>

vec3 ComputeSkylight(uint index, vec3 normal, vec3 view_space_pos, vec3 color, float roughness) {
	vec3 reglected_normal = mat3(inverse_view_matrix) * reflect(normalize(view_space_pos), normal);
	reglected_normal.y = -reglected_normal.y;

	vec3 diffuse_contribution = texture(SkylightReflectionMaps[skylights[index].diffuse_map_index], normalize(reglected_normal)).xyz;
	vec3 specular_contribution = textureLod(SkylightReflectionMaps[skylights[index].specular_map_index], normalize(reglected_normal), roughness*4.0).xyz;

	return vec3(color.xyz * skylights[index].Light_Color.xyz * skylights[index].Light_Color.w * (diffuse_contribution + specular_contribution));
}

vec3 ComputePointLight(uint light_index, vec3 normals, vec3 view_space_pos, vec3 color, float roughness, float metallic, vec2 coords) {
	float shadow_contrib = 1.0f;
	if(point_lights[light_index].shadow_index != ~uint(0)) {
		shadow_contrib *= calculate_shadows_point(view_space_pos, light_index, normals);
	}

	if(point_lights[light_index].screen_space_shadows_enabled == 1) {
		shadow_contrib = min(shadow_contrib, calculate_screen_space_shadows(view_space_pos, point_lights[light_index].position_and_radius.xyz, coords));
	}

	vec3 light_direction = vec3(point_lights[light_index].position_and_radius) - view_space_pos;
	float ligth_distance = length(light_direction);
	light_direction /= ligth_distance;
	vec3 light_radiance = point_lights[light_index].Light_Color.xyz * point_lights[light_index].Light_Color.w;
	light_radiance *= PointAttenuationFalloff(ligth_distance, point_lights[light_index].range);
	light_radiance *= shadow_contrib;

	return CookTorranceModel(light_direction, -normalize(view_space_pos), normals,
							 color, roughness, metallic) * light_radiance;
}

vec3 ComputeDirectionalLight(uint light_index, vec3 normals, vec3 view_space_pos, vec3 color, float roughness, float metallic, vec2 coords) {
	float shadow_contrib = 1.0f;
	if(directional_lights[light_index].shadow_index != ~uint(0)) {
		shadow_contrib *= calculate_shadows_directional(view_space_pos, light_index, normals);
	}

	vec3 light_direction = normalize(vec3(directional_lights[light_index].direction));

	if(directional_lights[light_index].screen_space_shadows_enabled == 1) {
		shadow_contrib = min(shadow_contrib, calculate_screen_space_shadows(view_space_pos, view_space_pos - light_direction*1000.0, coords));
	}

	vec3 light_radiance = directional_lights[light_index].Light_Color.xyz * directional_lights[light_index].Light_Color.w;
	light_radiance *= shadow_contrib;
	vec4 Light_Color = directional_lights[light_index].Light_Color;

	return CookTorranceModel(-light_direction, -normalize(view_space_pos), normals,
							 color, roughness, metallic) * light_radiance;
}

GBufferData GetGBufferData(vec2 coords) {
	GBufferData data;
	data.view_space_pos_and_depth.w = depth_constant_b / (texture(DepthBuffer, coords.xy).x - depth_constant_a);
	data.normals = UnpackNormals(texture(Normal, coords.xy).xy);
	data.color = texture(Color, coords.xy).xyz;
	vec3 material = texture(Material, coords.xy).xyz;
	data.roughness = material.y;
	data.metallic = material.z;
	data.view_space_pos_and_depth.xyz = GetFragmentPosition(data.view_space_pos_and_depth.w);
	return data;
}

void main() {
	vec2 coords = vec2((gl_FragCoord.x * pixel_size.x), (gl_FragCoord.y * pixel_size.y));
	GBufferData gbuffer_data = GetGBufferData(coords);
	ClusterLightAssignment assignment = cluster_assignments[get_cluster_index(coords, gbuffer_data.view_space_pos_and_depth.w)];

	vec3 color = vec3(0.0,0.0,0.0);

	for(uint i = 0; i < directional_light_count; i++) {
		color += vec3(ComputeDirectionalLight(i, gbuffer_data.normals, gbuffer_data.view_space_pos_and_depth.xyz,
											  gbuffer_data.color, gbuffer_data.roughness, gbuffer_data.metallic, coords));
	}

	for(uint i = 0; i < skylight_count; i++) {
		color += vec3(ComputeSkylight(i, gbuffer_data.normals, gbuffer_data.view_space_pos_and_depth.xyz,
											  gbuffer_data.color, gbuffer_data.roughness));
	}

	uint end = assignment.start_index + assignment.count;
	for(uint i = assignment.start_index; i < end; i++) {
		uint light_index = light_assignment_indicies[i];
		color += vec3(ComputePointLight(light_index, gbuffer_data.normals, gbuffer_data.view_space_pos_and_depth.xyz,
											gbuffer_data.color, gbuffer_data.roughness, gbuffer_data.metallic, coords));
	}
	color_out = vec4(color,1.0);
}

// #end
