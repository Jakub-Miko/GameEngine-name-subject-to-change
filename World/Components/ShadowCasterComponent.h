#pragma once
#include <Core/RuntimeTag.h>
#include <Renderer/RenderResource.h>
#include <World/World.h>
#include <Core/UnitConverter.h>

class ShadowCasterComponent {
    RUNTIME_TAG("ShadowCasterComponent")

public:
    ShadowCasterComponent(int width = 800, int height = 800, float near_plane = 0.1f, float far_plane = 500.0f,
                          float shadow_bias = 0.15f, bool screen_space_shadows = false);

    ShadowCasterComponent(const ShadowCasterComponent& other) : res_x(other.res_x), res_y(other.res_y),
                                                                cascades(other.cascades),
                                                                near_plane(other.near_plane),
                                                                far_plane(other.far_plane),
                                                                shadow_bias(other.shadow_bias),
                                                                screen_space_shadows(other.screen_space_shadows) {}

    ~ShadowCasterComponent() {}
    std::shared_ptr<RenderFrameBufferResource> shadow_map = nullptr;
    int res_x = 800, res_y = 600, cascades = 5;
    float near_plane = 0.1f, far_plane = 500.0f;
    float shadow_bias = 0.15f;
    glm::mat4 light_view_matrix = glm::mat4(1.0);
    bool screen_space_shadows = false;
};

template <>
class ComponentInitProxy<ShadowCasterComponent> {
public:
    static void OnCreate(World& world, Entity entity);
    static constexpr bool can_copy = true;
};

inline void to_json(nlohmann::json& nlohmann_json_j, const ShadowCasterComponent& nlohmann_json_t) {
    nlohmann_json_j["res_x"] = nlohmann_json_t.res_x;
    nlohmann_json_j["res_y"] = nlohmann_json_t.res_y;
    nlohmann_json_j["near_plane"] = nlohmann_json_t.near_plane;
    nlohmann_json_j["far_plane"] = nlohmann_json_t.far_plane;
    nlohmann_json_j["shadow_bias"] = nlohmann_json_t.shadow_bias;
    nlohmann_json_j["screen_space_shadows"] = nlohmann_json_t.screen_space_shadows;
}

inline void from_json(const nlohmann::json& nlohmann_json_j, ShadowCasterComponent& nlohmann_json_t) {
    nlohmann_json_j.at("res_x").get_to(nlohmann_json_t.res_x);
    nlohmann_json_j.at("res_y").get_to(nlohmann_json_t.res_y);
    nlohmann_json_j.at("near_plane").get_to(nlohmann_json_t.near_plane);
    nlohmann_json_j.at("far_plane").get_to(nlohmann_json_t.far_plane);
    nlohmann_json_j.at("shadow_bias").get_to(nlohmann_json_t.shadow_bias);
    if(nlohmann_json_j.contains("screen_space_shadows")) {
        nlohmann_json_j.at("screen_space_shadows").get_to(nlohmann_json_t.screen_space_shadows);
    }
};
