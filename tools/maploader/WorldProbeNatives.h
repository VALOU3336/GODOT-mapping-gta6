#pragma once

#include "nativecaller.h"

namespace world_probe::game {

inline constexpr uint64_t pin_closest_id = 0x75B661AD90CF97DAull;
inline constexpr uint64_t entity_model_id = 0x6DEF2C9A2589560Cull;
inline constexpr uint64_t closest_object_id = 0xB6C9BC961EBC05DDull;
inline constexpr uint64_t model_valid_id = 0xF848F103C6D37271ull;
inline constexpr uint64_t model_loaded_id = 0x622A2E49ED7C4747ull;
inline constexpr uint64_t hide_id = 0x65554E822EC9F6F5ull;
inline constexpr uint64_t restore_id = 0x8909DEC5C0C7567Aull;

inline int pin_closest(uint64_t model, Vector3 origin) {
    return vh::invoke<int>(pin_closest_id, model, origin, 0);
}

inline uint64_t entity_model(Entity entity) {
    return vh::invoke<uint64_t>(entity_model_id, entity);
}

inline Entity closest_object(Vector3 origin, float radius, uint64_t model) {
    return vh::invoke<Entity>(closest_object_id, origin, radius, model, FALSE, FALSE, FALSE);
}

inline bool loaded_model(uint64_t model) {
    return vh::invoke<bool>(model_valid_id, model) && vh::invoke<bool>(model_loaded_id, model);
}

inline void hide(Vector3 origin, float radius, uint64_t model) {
    vh::invoke<void>(hide_id, origin, radius, model, FALSE);
}

inline void restore(Vector3 origin, float radius, uint64_t model) {
    vh::invoke<void>(restore_id, origin, radius, model, FALSE);
}

} // namespace world_probe::game
