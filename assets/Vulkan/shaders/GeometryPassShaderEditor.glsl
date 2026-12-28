#RootSignature
{
	"RootSignature": [
		{
			"type" : "push_constants",
			"size" : 68
		},
		{
			"name" : "mvp",
			"type" : "constant_buffer"
		},
		{
			"name" : "DeferredGPassMaterial",
			"type" : "material",
			"material_path": "api:GeometryMaterial.json"
		}
	]
}
#end

#Vertex //--------------------------------------------------
#version 430

layout(location = 0) in vec3 position;
layout(location = 1) in vec3 normal;
layout(location = 2) in vec4 tangent;
layout(location = 3) in vec2 uv;

out vec2 uv_fragment;
out vec3 pos_fragment;
out vec3 normal_fragment;
out mat3 TBN;

layout(push_constant) uniform model_view {
    mat4 mv_matrix;
	uint entity_id;
};

layout( set = 0, binding = 0 ) uniform mvp{
	mat4 projection_matrix;
};

layout(set = 1, binding = 0) uniform material{
	vec4 Base_Color;
	float roughness_bias;
	float roughness_gain;
	float metallic_bias;
	float metallic_gain;
	float height_scale;
};

void main() {
	vec3 normal_transformed = normalize(mat3(transpose(inverse(mv_matrix))) * normal.xyz).xyz;
	vec3 tangent_transformed = normalize(mat3(transpose(inverse(mv_matrix))) * tangent.xyz).xyz;
	vec3 bitangent_transformed = cross(normal_transformed, tangent_transformed) * tangent.w;

	TBN = mat3(tangent_transformed, bitangent_transformed, normal_transformed);
	
	pos_fragment = (mv_matrix * vec4(position, 1.0)).xyz;
	gl_Position = projection_matrix * mv_matrix * vec4(position, 1.0);
	uv_fragment = uv;
	uv_fragment.y = 1 - uv_fragment.y;
	normal_fragment = normalize(mat3(transpose(inverse(mv_matrix))) * normal.xyz).xyz;
}


#end
#Fragment //------------------------------------------------
#version 430

in vec2 uv_fragment;
in vec3 pos_fragment;
in vec3 normal_fragment;
in mat3 TBN;

layout(location = 0) out vec4 color_out;
layout(location = 1) out vec2 normal_out;
layout(location = 2) out vec4 roughness_out;
layout(location = 3) out uint ids_out;

layout(set = 1, binding = 1) uniform sampler2D Color;
layout(set = 1, binding = 2) uniform sampler2D Normal;
layout(set = 1, binding = 3) uniform sampler2D Roughness;
layout(set = 1, binding = 4) uniform sampler2D Heightmap;

layout(set = 1, binding = 0) uniform material{
	vec4 Base_Color;
	float roughness_bias;
	float roughness_gain;
	float metallic_bias;
	float metallic_gain;
	float height_scale;
};

layout(push_constant) uniform model_view {
	mat4 mv_matrix;
	uint entity_id;
};

#include <shaders/utils/NormalPacking.glsl>
#include <shaders/utils/Parallax.glsl>

void main() {
	vec3 view_dir = normalize(transpose(TBN) * -pos_fragment);
	vec3 adjusted_uvs_and_depth = ParallaxOcclusionMapping(uv_fragment, view_dir, height_scale);
	ids_out = entity_id;
	color_out = vec4(texture(Color,adjusted_uvs_and_depth.xy).xyz,1) * Base_Color;
	vec4 pbr = vec4(texture(Roughness, adjusted_uvs_and_depth.xy).xyz, 1.0);
	pbr.y = clamp(pbr.y * roughness_gain + roughness_bias, 0.0, 1.0);
	pbr.z = clamp(pbr.z * metallic_gain + metallic_bias, 0.0, 1.0);


	float units_per_uv = length(dFdx(pos_fragment)) / max(length(dFdx(uv_fragment)), 1e-8);
	float below = adjusted_uvs_and_depth.z * units_per_uv;   // depth under the surface

	vec3 ng = normalize(normal_fragment);
	float k = below / max(-dot(ng, pos_fragment), 0.2 * length(pos_fragment));
	pbr.x = -pos_fragment.z * (1.0 + k);


	roughness_out = pbr;
	vec3 n_ts = texture(Normal, adjusted_uvs_and_depth.xy).rgb * 2.0 - 1.0;
	n_ts.y = -n_ts.y;
	normal_out = PackNormals(normalize(TBN * n_ts));
}

#end
