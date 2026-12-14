#include "MapRuntime.h"

#include <cstdio>
#include <fstream>
#include <unordered_set>

using namespace maploader;

namespace {
int failures = 0;
int passes = 0;
void check(bool value, const char* message) {
    std::printf("%s %s\n", value ? "PASS" : "FAIL", message);
    if (value) ++passes;
    else ++failures;
}

struct FakeGame {
    bool loaded = true;
    bool scene = true;
    bool can_create = true;
    bool can_remove = true;
    bool broken = false;
    bool prop_destroyed(EntityRef, const Spawn&) const { return broken; }
    std::unordered_set<uint64_t> owned;
    std::vector<std::string> events;
    uint64_t next = 0;
    bool model_ready(uint64_t) const { return loaded; }
    bool collision_ready(Point) const { return scene; }
    bool prepare_prop(const Spawn& s) const { return !s.prop->collision || scene; }
    bool exists(EntityRef value) const { return owned.find(value.a) != owned.end(); }
    EntityRef create(const Spawn&) {
        events.push_back("create");
        if (!can_create) return {};
        owned.insert(++next);
        return {next, 1};
    }
    void hide(const Mask&) { events.push_back("hide"); }
    void restore(const Mask&) { events.push_back("restore"); }
    bool remove(EntityRef ref, const Spawn&) {
        if (!can_remove) return false;
        events.push_back("remove");
        owned.erase(ref.a);
        return true;
    }
    void report(std::string_view, const std::string&) {}
};

const std::string hide = "H w1 veg_pot_areca_palm_sml_01 -1172.756226 214.513779 0.937062 0.9\n";
const std::string replace = "R w1 veg_pot_areca_palm_sml_01 -1172.756226 214.513779 0.937062 0.9 "
                            "7093332492623251408 -1171.25 215 1.0 90 0 prop_barrier_windsock_01a\n";
const std::string add = "A a1 7093332492623251408 -1171.25 215 1.0 90 0 prop_barrier_windsock_01a\n";
constexpr Point near{-1168.66f, 214.53f, 1.90f};

ParseResult package(std::string_view rows) {
    return parse(std::string(header) + "\n" + std::string(rows), false);
}
}

int main(int argc, char** argv) {
    check(name64("veg_pot_areca_palm_sml_01") == 0xC890E499D14C8A0Full, "game-confirmed 64-bit palm key");
    check(name64("Prop_Barrier_Windsock_01a") == 0x62709451E88B87D0ull, "catalogue name64 with case normalization");
    auto loaded = package(hide + add);
    check(loaded.error.empty() && loaded.entries.size() == 2 && loaded.entries[0].mask.has_value(), "read a combined atomic package");
    check(!package(hide + hide).error.empty(), "reject duplicate operation identity");
    check(!package("H w1 veg_pot_areca_palm_sml_01 -1172 214 1 5\n").error.empty(), "reject broad masks");
    check(!package("R w1 veg_pot_areca_palm_sml_01 -1172 214 1 0.9 0 -1173 214 1 0 0 unrelated\n").error.empty(), "reject ambiguous original model alias");
    check(package("").entries.empty() && package("").error.empty(), "empty package restores active map");
    check(!parse("invalid header\n", false).error.empty(), "invalid package does not become an empty map");
    check(parse("17321337392738566642 -1110.6 -1730.6 4.0 180 1 comet7\n", true).entries[0].spawn->heading == 180.f,
        "legacy placements and unsigned key still read");
    {
        FakeGame game;
        Runtime runtime;
        runtime.replace(package(hide).entries);
        runtime.tick(game, {0, 0, 0});
        game.loaded = false;
        runtime.tick(game, near);
        check(game.events.empty(), "outside and unloaded states do not hide an original");
        game.loaded = true;
        for (int i = 0; i < 7; ++i) runtime.tick(game, near);
        runtime.replace(package(hide).entries);
        runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"hide"}, "unchanged export does not duplicate a mask");
        runtime.tick(game, {0, 0, 0});
        runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"hide", "restore", "hide"}, "leave then return restores and re-applies the mask");
        runtime.toggle();
        runtime.tick(game, near);
        runtime.toggle();
        runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"hide", "restore", "hide", "restore", "hide"}, "toggle comparison restores then re-enables originals");
        runtime.replace({});
        runtime.tick(game, near);
        check(game.events.back() == "restore", "remove export restores original");
    }
    {
        FakeGame game;
        Runtime runtime;
        runtime.replace(package(replace).entries);
        game.can_create = false;
        runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"create"}, "failed replacement does not hide original");
        game.events.clear();
        game.can_create = true;
        for (int i = 0; i < 51; ++i) runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"create", "hide"}, "replacement creates successfully before hiding");
        runtime.replace(package(hide).entries);
        runtime.tick(game, near);
        runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"create", "hide", "restore", "remove", "hide"}, "diff retires the replacement and applies the new mask");
    }
    {
        FakeGame game;
        Runtime runtime;
        runtime.replace(package(add).entries);
        runtime.tick(game, near);
        runtime.replace(package(add).entries);
        runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"create"}, "unchanged export does not duplicate an addition");
        runtime.replace({});
        runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"create", "remove"}, "retiring a placement deletes the owned addition");
    }
    {
        const auto v2 = std::string("MAPLOADER_WORLD 2\n");
        const auto prop = std::string("P a2 7093332492623251408 -1171.25 215 1.0 0 0 prop_barrier_windsock_01a ");
        const auto validated = parse(v2 + prop + "1 0 145\n", false);
        check(validated.error.empty() && validated.entries.size() == 1
            && validated.entries[0].spawn->prop == PropSettings{true, false, 145}, "read configurable static prop");
        check(!parse(v2 + prop + "2 0 145\n", false).error.empty(), "reject unknown collision setting");
        check(!parse(v2 + prop + "1 2 145\n", false).error.empty(), "reject unknown damage setting");
        check(!parse(v2 + prop + "1 1 400\n", false).error.empty(), "reject excessive render distance");
        check(!package(prop + "1 0 145\n").error.empty(), "older format rejects a configurable prop");
        FakeGame game;
        game.scene = false;
        Runtime runtime;
        runtime.replace(validated.entries);
        runtime.tick(game, near);
        check(game.events.empty(), "solid prop waits for sector collision");
        runtime.replace(parse(v2 + prop + "0 1 145\n", false).entries);
        runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"create"}, "decorative prop can spawn without sector collision");
        runtime.tick(game, {0, 0, 0});
        runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"create","remove","create"}, "configurable prop is recreated on return");
        game.broken = true;
        runtime.tick(game, near);
        runtime.tick(game, {0, 0, 0});
        runtime.tick(game, near);
        check(game.events == std::vector<std::string>{"create","remove","create","remove"}, "destroyed props stay absent after a sector reload");
    }
    if (argc == 2) {
        std::ifstream file(argv[1], std::ios::binary);
        const std::string input((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
        auto actual = parse(input, false);
        check(actual.error.empty() && actual.entries.size() == 3, "runtime parses actual editor export");
        check(std::count_if(actual.entries.begin(), actual.entries.end(), [](const Entry& entry) {
            return entry.mask && entry.mask->model == 0xC890E499D14C8A0Full;
        }) == 1, "actual editor palm resolves to live-confirmed model key");
    }
    std::printf("Runtime checks: %d passed, %d failed\n", passes, failures);
    return failures == 0 ? 0 : 1;
}
