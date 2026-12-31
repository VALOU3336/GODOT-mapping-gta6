#include "natives.h"
#include "MapRuntime.h"
#include "WorldProbeNatives.h"

#include <array>
#include <filesystem>
#include <fstream>

namespace {

namespace fs = std::filesystem;
using namespace maploader;
namespace game_api = world_probe::game;

constexpr uint32_t supported_build = 1794606036;
constexpr uint64_t delete_entity_id = 0x42E65B68B32C7387ull;

HMODULE module_handle{};
bool toggle_requested{};
fs::path report_path;

Vector3 game_point(Point p) { return {p.x, p.y, p.z, 0.f}; }
Point point(Vector3 v) { return {v.x, v.y, v.z}; }
Entity entity(EntityRef r) { return {r.a, r.b}; }
EntityRef reference(Entity e) { return {e.a, e.b}; }
float radians(float degrees) { return std::fmod(degrees, 360.f) * 0.01745329251994329577f; }

float door_swing(uint64_t model) {
    // The hinges of the Vice City Heights pair are at opposite model origins.
    switch (model) {
        case 0x25D904760726F305ull: return 88.f;
        case 0x093D7C10308DA0BDull: return -88.f;
        default: return 0.f;
    }
}

void log(std::string_view text, bool notification = false) {
    std::string line = "MapLoader v7: ";
    line += text;
    logLine(line.c_str());
    if (notification) showNotification(line.c_str());
    std::ofstream file(report_path, std::ios::app);
    if (file) file << GetTickCount64() << ' ' << line << '\n';
}

#include "NacreLights.h"

struct Game {
    struct Door {
        EntityRef ref;
        uint64_t model{};
        Point hinge;
        float heading{}, swing{}, angle{};
        bool opening{};
    };

    std::vector<Door> doors;
    struct Tuft {
        EntityRef ref;
        uint64_t model;
        Point root;
        float heading;
    };
    std::vector<Tuft> tufts;
    ULONGLONG next_wind{};

    void update_grass(Point player, ULONGLONG now) {
        if (tufts.empty() || now < next_wind) return;
        next_wind = now + 50;
        const float t = float(now % 3600000) * .001f;
        const float speed = MISC::GET_WIND_SPEED();
        if (!std::isfinite(speed)) return;
        const float gain = std::clamp(speed * .039f, 0.f, .14f);
        std::erase_if(tufts, [&](const Tuft& g) {
            auto object = entity(g.ref);
            if (!exists(g.ref) || game_api::entity_model(object)!=g.model) return true;
            if (distance_squared(player,g.root)>35.f*35.f) return false;
            float phase = t*2.1f + .86f*g.root.x - .52f*g.root.y;
            float bend = gain*(.65f*std::sin(phase)+.35f*std::sin(phase*1.71f));
            ENTITY::SET_ENTITY_ROTATION(object,{bend*.42f,bend,g.heading,0.f},2,FALSE);
            return false;
        });
    }

    bool prepare_prop(const Spawn& s) const {
        if (!s.prop || !s.prop->collision) return true;
        STREAMING::REQUEST_COLLISION_AT_COORD(game_point(s.at));
        return collision_ready(s.at);
    }

    bool prop_destroyed(EntityRef ref, const Spawn& spec) const {
        const auto owned = entity(ref);
        return exists(ref) && game_api::entity_model(owned) == spec.model && ENTITY::IS_ENTITY_DEAD(owned) != FALSE;
    }

    bool configure_prop(Entity created, const Spawn& s) const {
        // spawnObject may add the model's collision radius to the authored pivot.
        // A tree already placed at the terrain surface must keep that pivot.
        if (exact_palm(s)) {
            if (!nativeExists(0x53E25C7ADC65CCAEull) || !nativeExists(0x6C660BB25792A0F9ull)
                || !nativeExists(0x294E68AB82610485ull)) return false;
            const auto before = point(ENTITY::GET_ENTITY_COORDS(created, FALSE));
            ENTITY::FREEZE_ENTITY_POSITION(created, TRUE);
            ENTITY::SET_ENTITY_COORDS_NO_OFFSET(created, game_point(s.at), FALSE, FALSE, FALSE, -1.f);
            const auto placed = point(ENTITY::GET_ENTITY_COORDS(created, FALSE));
            log("palm pivot " + s.name + " x " + std::to_string(s.at.x) + " y " + std::to_string(s.at.y)
                + " target " + std::to_string(s.at.z) + " before " + std::to_string(before.z)
                + " after " + std::to_string(placed.z));
            return valid(placed) && distance_squared(placed, s.at) <= 0.02f * 0.02f;
        }
        if (!s.prop && s.type == 0 &&
            (s.name == "coast_veg_bush_elephant_grass_med_01" || s.name == "coast_veg_bush_reeds_med_02")
            && s.model == name64(std::string_view(s.name).substr(6))) {
            if (!nativeExists(0x53E25C7ADC65CCAEull) || !nativeExists(0x294E68AB82610485ull)
                || !nativeExists(0xF6BAC47309907DF6ull) || !nativeExists(0xF0BA562555D0522Cull)) return false;
            ENTITY::FREEZE_ENTITY_POSITION(created, TRUE);
            ENTITY::SET_ENTITY_COLLISION(created, FALSE, TRUE, TRUE);
            ENTITY::SET_ENTITY_COORDS_NO_OFFSET(created, game_point(s.at), FALSE, FALSE, FALSE, -1.f);
            if (!ENTITY::GET_ENTITY_COLLISION_DISABLED(created)) return false;
            log("native vegetation " + s.name);
            return true;
        }
        if (!s.prop) return true;
        constexpr std::array<uint64_t,11> required{
            0x58378840A04BF80Full, 0xD56B797C20DBF2F3ull,
            0x12B7F8D164611CE5ull, 0xF6BAC47309907DF6ull, 0xF0BA562555D0522Cull,
            0x46F179E0F2F92ADDull, 0x0D0FFA028A20618Cull, 0x3BD903475A3C78C9ull,
            0x294E68AB82610485ull, 0x9D5FCC36F5C8DF0Eull, 0x18AFB44582A4E077ull
        };
        if (std::any_of(required.begin(), required.end(), [](auto id){return !nativeExists(id);})) return false;
        const auto& prop = *s.prop;
        if (prop.exact_pivot) {
            if (!nativeExists(0x53E25C7ADC65CCAEull) || !nativeExists(0x6C660BB25792A0F9ull)) return false;
            ENTITY::SET_ENTITY_COORDS_NO_OFFSET(created, game_point(s.at), FALSE, FALSE, FALSE, -1.f);
            const auto placed = point(ENTITY::GET_ENTITY_COORDS(created, FALSE));
            if (!valid(placed) || distance_squared(placed, s.at) > 0.02f * 0.02f) return false;
        }
        const auto previous_lod = ENTITY::GET_ENTITY_LOD_DIST(created);
        ENTITY::SET_ENTITY_LOD_DIST(created, prop.draw_distance);
        ENTITY::FREEZE_ENTITY_POSITION(created, TRUE);
        ENTITY::SET_ENTITY_LOAD_COLLISION_FLAG(created, prop.collision ? TRUE : FALSE);
        ENTITY::SET_ENTITY_COLLISION(created, prop.collision ? TRUE : FALSE, TRUE, TRUE);
        ENTITY::SET_ENTITY_INVINCIBLE(created, prop.damageable ? FALSE : TRUE);
        ENTITY::SET_ENTITY_CAN_BE_DAMAGED(created, prop.damageable ? TRUE : FALSE);
        const auto actual_lod = ENTITY::GET_ENTITY_LOD_DIST(created);
        const bool collision = ENTITY::GET_ENTITY_COLLISION_DISABLED(created) == FALSE;
        const bool damageable = ENTITY::GET_ENTITY_CAN_BE_DAMAGED(created) != FALSE;
        log("prop settings " + s.name + " lod " + std::to_string(previous_lod) + " -> " + std::to_string(actual_lod)
            + " collision " + std::to_string(collision) + " damage " + std::to_string(damageable));
        return actual_lod >= prop.draw_distance && collision == prop.collision && damageable == prop.damageable;
    }

    bool collision_ready(Point p) const { return ENTITY::HAS_COLLISION_LOADED_AROUND_POSITION(game_point(p)) != FALSE; }
    bool model_ready(uint64_t model) const { return game_api::loaded_model(model); }
    bool exists(EntityRef ref) const { return ref.valid() && ENTITY::DOES_ENTITY_EXIST(entity(ref)) != FALSE; }

    EntityRef create(const Spawn& s) {
        if (!vh::invoke<bool>(game_api::model_valid_id, s.model)) return {};
        Entity created{};
        if (s.type == 1) {
            if (!spawnVehicle(s.model, game_point(s.at), radians(s.heading), &created)) return {};
        } else {
            if (!spawnObject(s.model, game_point(s.at), &created)) return {};
            if (created.valid()) {
                ENTITY::SET_ENTITY_HEADING(created, radians(s.heading));
                if (!configure_prop(created, s)) {
                    log("prop settings unavailable " + s.name);
                    vh::invoke<void>(delete_entity_id, &created);
                    return {};
                }
                if (s.prop && s.prop->exact_pivot && !s.prop->collision && !s.prop->damageable
                    && (s.name == "mapper_wind_grass_03" || s.name == "mapper_wind_grass_04")
                    && s.model == name64(s.name)
                    && nativeExists(0x0121BBE16337CEB2ull) && nativeExists(0xFBEEAF5B004818B1ull)) {
                    tufts.push_back({reference(created),s.model,s.at,radians(s.heading)});
                    log("wind patch " + s.name);
                }
                const float swing = door_swing(s.model);
                if (swing != 0.f && nativeExists(0x294E68AB82610485ull)) {
                    ENTITY::FREEZE_ENTITY_POSITION(created, TRUE);
                    doors.push_back({reference(created), s.model, s.at, s.heading, swing});
                }
            }
        }
        return reference(created);
    }

    bool remove(EntityRef ref, const Spawn& spec) {
        std::erase_if(tufts, [ref](const Tuft& g) { return g.ref.a == ref.a && g.ref.b == ref.b; });
        auto owned = entity(ref);
        std::erase_if(doors, [ref](const Door& door) {
            return door.ref.a == ref.a && door.ref.b == ref.b;
        });
        if (!exists(ref) || game_api::entity_model(owned) != spec.model) return true;
        if (spec.type == 1) {
            const Ped player = PLAYER::PLAYER_PED_ID();
            if (player.valid() && PED::IS_PED_IN_ANY_VEHICLE(player, FALSE, FALSE, FALSE)) return false;
        }
        // Operate on a handle returned by our own creation, never a looked-up
        // original map entity. Check the original handle after the pointer call.
        vh::invoke<void>(delete_entity_id, &owned);
        return !exists(ref);
    }

    void hide(const Mask& mask) const { game_api::hide(game_point(mask.at), mask.radius, mask.model); }
    void restore(const Mask& mask) const { game_api::restore(game_point(mask.at), mask.radius, mask.model); }

    void report(std::string_view action, const std::string& id) const {
        log(std::string(action) + " [" + id + "]");
    }

    void update_doors(Point player, float seconds) {
        std::erase_if(doors, [&](Door& door) {
            const auto leaf = entity(door.ref);
            if (!exists(door.ref)) return true;
            const auto dx = player.x - door.hinge.x;
            const auto dy = player.y - door.hinge.y;
            const auto radius = door.opening ? 2.25f : 1.80f;
            const bool should_open = dx * dx + dy * dy < radius * radius
                && std::abs(player.z - door.hinge.z - 1.f) < 1.20f;
            door.opening = should_open;
            const auto target = should_open ? door.swing : 0.f;
            if (door.angle != target) {
                if (game_api::entity_model(leaf) != door.model) return true;
                const auto step = seconds * 155.f;
                door.angle += std::clamp(target - door.angle, -step, step);
                ENTITY::SET_ENTITY_HEADING(leaf, radians(door.heading + door.angle));
                if (door.angle == target) log(should_open ? "door opened" : "door closed");
            }
            return false;
        });
    }
};

// A streamed spawn can yield for several frames. Protect only a discontinuous
// arrival, before calling spawnObject. Never freeze ordinary travel or swimming.
struct Arrival {
    Entity held{};
    Point target{};
    std::optional<Point> previous;
    ULONGLONG deadline{}, ready_since{};
    bool active() const { return held.valid(); }
    void release(const char* reason) {
        if (!active()) return;
        if (ENTITY::DOES_ENTITY_EXIST(held)) ENTITY::FREEZE_ENTITY_POSITION(held, FALSE);
        held = {};
        log(reason);
    }

    void update(Runtime& runtime, Entity player, Point at, ULONGLONG now) {
        if (!runtime.has_terrain() || !valid(at)) {
            release("arrival cancelled");
            previous.reset();
            return;
        }
        const bool jumped = !previous || distance_squared(at,*previous)>32.f*32.f;
        previous = at;
        if (active() && (now>=deadline || distance_squared(target,at)>36.f)) {
            release(now>=deadline ? "arrival timeout" : "arrival moved");
        }
        if (!jumped && !active()) return;
        if (!runtime.footprint(at).tiles) { release("arrival outside terrain"); return; }
        // Include the first steps away from the destination in the hold.
        const auto footprint = runtime.footprint(at, arrival_margin);
        if (!active()) {
            if (footprint.ready() || !nativeExists(0xAD4630A3414E9FF6ull)
                || !nativeExists(0x5F09479E79B97520ull)
                || !nativeExists(0x294E68AB82610485ull)) return;
            auto subject = player;
            if (PED::IS_PED_IN_ANY_VEHICLE(player,FALSE,FALSE,FALSE)) {
                if (!nativeExists(0xE5D157829F6B52FEull)) return;
                subject = PED::GET_VEHICLE_PED_IS_USING(player,FALSE);
            }
            if (!subject.valid() || !ENTITY::DOES_ENTITY_EXIST(subject) || ENTITY::IS_ENTITY_STATIC(subject)) return;
            held = subject;
            target = at;
            deadline = now + 30000;
            ready_since = 0;
            ENTITY::FREEZE_ENTITY_POSITION(held,TRUE);
            log("arrival held for terrain tiles " + std::to_string(footprint.tiles));
        }
        STREAMING::REQUEST_COLLISION_AT_COORD(game_point(at));
        if (!footprint.ready() || !runtime.surface_loaded(at, [](EntityRef ref, const Spawn& s) {
            Entity tile = entity(ref);
            return ENTITY::DOES_ENTITY_EXIST(tile) && game_api::entity_model(tile)==s.model
                && !ENTITY::GET_ENTITY_COLLISION_DISABLED(tile) && ENTITY::HAS_COLLISION_LOADED_AROUND_ENTITY(tile);
        }, arrival_margin)) {
            ready_since = 0;
            return;
        }
        // Confirm over multiple physics steps, without querying script pointer outputs.
        if (!ready_since) ready_since = now;
        if (now - ready_since >= 150) release("arrival released on terrain collision");
    }
};

fs::path directory() {
    std::array<wchar_t, 32768> path{};
    const auto length = GetModuleFileNameW(module_handle, path.data(), DWORD(path.size()));
    if (length == 0 || length >= path.size()) return {};
    return fs::path(path.data()).parent_path();
}

struct FileStamp {
    uint64_t modified{}, bytes{}, identity{};
    DWORD volume{};
    bool operator==(const FileStamp&) const = default;
};

std::optional<FileStamp> stamp(const fs::path& path) {
    const auto file = CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return std::nullopt;
    BY_HANDLE_FILE_INFORMATION info{};
    const bool read = GetFileInformationByHandle(file, &info) != FALSE;
    CloseHandle(file);
    if (!read || (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) return std::nullopt;
    const auto join = [](DWORD high, DWORD low) { return (uint64_t(high) << 32) | low; };
    // An atomic replacement can have the same size and timestamp as its predecessor.
    return FileStamp{join(info.ftLastWriteTime.dwHighDateTime, info.ftLastWriteTime.dwLowDateTime),
        join(info.nFileSizeHigh, info.nFileSizeLow), join(info.nFileIndexHigh, info.nFileIndexLow), info.dwVolumeSerialNumber};
}

class Source {
public:
    explicit Source(const fs::path& folder) : package_(folder / L"mapping.rmp"), legacy_(folder / L"placements.txt") {
        std::array<wchar_t, 32768> path{};
        const auto length = GetEnvironmentVariableW(L"MAPPER_PLACEMENTS", path.data(), DWORD(path.size()));
        if (length && length < path.size()) {
            package_ = path.data();
            // An alternate mapping must never load the main mapping as a fallback.
            versioned_ = true;
        }
    }

    void poll(Runtime& runtime) {
        auto current = stamp(package_);
        bool is_legacy = false;
        if (!current) {
            // Once a versioned package has been applied, a missing or temporarily
            // locked file cannot silently replace it with an older legacy export.
            if (versioned_) return;
            current = stamp(legacy_);
            is_legacy = true;
            if (!current) return;
        }
        if (seen_ == current && is_legacy == seen_legacy_) return;
        if (current->bytes > max_bytes) {
            seen_ = current;
            seen_legacy_ = is_legacy;
            log("export refused: file exceeds the size limit", true);
            return;
        }
        const auto& path = is_legacy ? legacy_ : package_;
        std::ifstream file(path, std::ios::binary);
        if (!file) return;
        std::string data(static_cast<size_t>(current->bytes), '\0');
        if (!data.empty() && !file.read(data.data(), static_cast<std::streamsize>(data.size()))) return;
        if (!(stamp(path) == current) || file.peek() != EOF) return;
        seen_ = current;
        seen_legacy_ = is_legacy;
        auto parsed = parse(data, is_legacy);
        if (!parsed.error.empty()) {
            log("export refused: " + parsed.error, true);
            return;
        }
        size_t masks = 0, additions = 0;
        for (const auto& entry : parsed.entries) {
            masks += entry.mask ? 1 : 0;
            additions += entry.spawn ? 1 : 0;
        }
        runtime.replace(std::move(parsed.entries));
        versioned_ = !is_legacy;
        log("export loaded: " + std::to_string(additions) + " additions, " + std::to_string(masks) + " originals", true);
    }

private:
    fs::path package_, legacy_;
    std::optional<FileStamp> seen_;
    bool seen_legacy_ = false, versioned_ = false;
};

void on_key(DWORD key, WORD, BYTE, BOOL, BOOL alt, BOOL, BOOL released) {
    if (key == VK_F7 && !alt && released) toggle_requested = true;
}

void script_main() {
    const auto mods = directory();
    const auto folder = mods / L"CustomMap";
    report_path = folder / L"MapLoader.log";
    if (mods.empty() || !fs::exists(folder) || getGameVersion() != supported_build || getHookVersion() < 0x000600) {
        log("inactive: Xbox 1.0.2.1, ViceHook 0.6.0 and mods/CustomMap required");
        for (;;) WAIT(1500);
    }
    constexpr std::array<uint64_t, 12> required{
        game_api::hide_id, game_api::restore_id, game_api::model_valid_id, game_api::model_loaded_id,
        game_api::entity_model_id, delete_entity_id, 0xEC63BA54940423B9ull, 0xBA3B9AE430D463F9ull,
        0x6471F11FF69D8A77ull, 0xD1F0E9882BD42914ull, 0x6C660BB25792A0F9ull,
        0xE2DA35F466854298ull
    };
    for (const auto id : required) {
        if (id && !nativeExists(id)) {
            log("inactive: a required script function is missing");
            for (;;) WAIT(1500);
        }
    }
    Runtime runtime;
    Arrival arrival;
    Game game;
    Source source(folder);
    NacreLights lighting;
    const bool can_light = nativeExists(0xF206D80B2D261FB3ull);
    log(can_light ? "Nacre lighting available" : "Nacre lighting unavailable");
    log("ready; F7 toggles the exported map");
    ULONGLONG next_poll = 0, next_tick = 0;
    auto previous = GetTickCount64();
    for (;;) {
        const auto now = GetTickCount64();
        if (now >= next_poll) {
            source.poll(runtime);
            lighting.read_levels(folder / L"Nacre.txt");
            next_poll = now + 1000;
        }
        if (toggle_requested) {
            toggle_requested = false;
            runtime.toggle();
            lighting.clear();
            log(runtime.enabled() ? "exported map enabled" : "restoring original map", true);
        }
        if (now >= next_tick || !game.doors.empty() || runtime.has_terrain() || arrival.active()) {
            if (now >= next_tick) lighting.clear();
            const auto player = PLAYER::PLAYER_PED_ID();
            if (player.valid() && ENTITY::DOES_ENTITY_EXIST(player)) {
                const auto at = point(ENTITY::GET_ENTITY_COORDS(player, FALSE));
                arrival.update(runtime, player, at, now);
                if (runtime.has_terrain() && !arrival.active()) game.update_grass(at,now);
                if ((now >= next_tick || arrival.active()) && !(arrival.active() && arrival.ready_since))
                    runtime.tick(game, at);
                if (now >= next_tick && can_light && valid(at)) lighting.refresh(runtime, at);
                if (runtime.enabled() && !game.doors.empty()) {
                    game.update_doors(at, (std::min)(float(now - previous) * .001f, .10f));
                }
            } else arrival.release("arrival cancelled: no player");
            if (now >= next_tick) next_tick = now + 200;
        }
        previous = now;
        lighting.draw();
        WAIT(lighting.visible() || runtime.has_terrain() ? 0 : (game.doors.empty() ? 200 : 20));
    }
}

} // namespace

BOOL APIENTRY DllMain(HMODULE module, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        module_handle = module;
        scriptRegister(module, script_main);
        keyboardHandlerRegister(on_key);
    } else if (reason == DLL_PROCESS_DETACH) {
        keyboardHandlerUnregister(on_key);
        scriptUnregister(module);
    }
    return TRUE;
}
