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
    bool defer_remove = false;
    bool broken = false;
    bool prop_destroyed(EntityRef, const Spawn&) const { return broken; }
    std::unordered_set<uint64_t> owned;
    std::unordered_set<uint64_t> pending_removals;
    std::vector<std::string> events;
    std::vector<std::string> reports;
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
        if (defer_remove) {
            pending_removals.insert(ref.a);
            return false;
        }
        owned.erase(ref.a);
        return true;
    }
    void finish_removals() {
        for (auto ref : pending_removals) owned.erase(ref);
        pending_removals.clear();
    }
    void report(std::string_view name, const std::string& id) {
        reports.push_back(std::string(name) + " " + id);
    }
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
    check(name64("veg_bush_elephant_grass_med_01") == 88719306225203527ull, "coastal tall grass key");
    check(name64("veg_bush_reeds_med_02") == 408590065333297371ull, "coastal reeds key");
    {
        Spawn palm{9623346526010228629ull, {}, 0, 0, "veg_tree_palm_coconut_bend_lrg_01", {}};
        check(exact_palm(palm), "native coconut keeps authored pivot");
        palm.model++;
        check(!exact_palm(palm), "palm name alone cannot change an unrelated object");
    }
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
        const auto exact = parse(std::string("MAPLOADER_WORLD 3\n") + prop + "1 0 145\n", false);
        check(exact.error.empty() && exact.entries.size() == 1 && exact.entries[0].spawn->prop
            && exact.entries[0].spawn->prop->exact_pivot, "version 3 props use their mapping pivot");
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
    {
        std::string dense = "MAPLOADER_WORLD 3\n";
        for (size_t i = 0; i < spawn_budget + 2; ++i) {
            dense += "P dense" + std::to_string(i) +
                " 7093332492623251408 -1171.25 215 1.0 0 0 prop_barrier_windsock_01a 1 0 145\n";
        }
        auto package = parse(dense, false);
        check(package.error.empty() && package.entries.size() == spawn_budget + 2, "parse a dense resource sector");
        FakeGame game;
        Runtime runtime;
        runtime.replace(std::move(package.entries));
        runtime.tick(game, near);
        check(game.owned.size() == prop_changes_per_tick, "resource props are created in a bounded batch");
        for (size_t i = 0; i < spawn_budget; ++i) runtime.tick(game, near);
        check(game.owned.size() == spawn_budget, "batched creation respects the active prop budget");
        runtime.tick(game, {0, 0, 0});
        check(game.owned.size() == spawn_budget - prop_changes_per_tick, "leaving a sector removes a bounded batch of owned props");
        for (size_t i = 0; i < spawn_budget; ++i) runtime.tick(game, {0, 0, 0});
        runtime.tick(game, near);
        check(game.owned.size() == prop_changes_per_tick, "returning to a sector recreates props in batches");

        for (size_t i = 0; i < spawn_budget; ++i) runtime.tick(game, near);
        auto revised = parse(dense, false).entries;
        for (auto& entry : revised) entry.id.insert(0, "revised-");
        runtime.replace(std::move(revised));
        game.can_remove = false;
        game.events.clear();
        runtime.tick(game, near);
        check(game.owned.size() == spawn_budget && game.events.empty(),
            "an active prop awaiting removal still occupies its slot after a revision");
        game.can_remove = true;
        for (size_t i = 0; i < spawn_budget * 2; ++i) runtime.tick(game, near);
        check(game.owned.size() == spawn_budget, "the revised sector uses slots released by the old props");
    }
    {
        std::string crossing = "MAPLOADER_WORLD 3\n";
        const auto model = std::string(" 7093332492623251408 ");
        const auto tail = std::string(" 0 0 prop_barrier_windsock_01a 1 0 145\n");
        const size_t sector_size = spawn_budget / 2;
        for (size_t i = 0; i < sector_size; ++i) {
            crossing += "P west" + std::to_string(i) + model + "0 0 0" + tail;
            crossing += "P east" + std::to_string(i) + model + "400 0 0" + tail;
        }
        FakeGame game;
        Runtime runtime;
        runtime.replace(parse(crossing, false).entries);
        const Point west{0, 0, 0};
        const Point east{400, 0, 0};
        for (size_t i = 0; i < sector_size; ++i) runtime.tick(game, west);
        game.reports.clear();
        runtime.tick(game, east);
        check(game.owned.size() == sector_size + prop_changes_per_tick
            && std::count_if(game.reports.begin(), game.reports.end(), [](const auto& event) {
                return event.starts_with("addition created east");
            }) == prop_changes_per_tick, "nearby solid props are created on the first tick of a sector crossing");
        for (size_t i = 0; i < sector_size; ++i) runtime.tick(game, east);
        game.reports.clear();
        runtime.tick(game, west);
        check(game.owned.size() == sector_size + prop_changes_per_tick
            && std::count_if(game.reports.begin(), game.reports.end(), [](const auto& event) {
                return event.starts_with("addition created west");
            }) == prop_changes_per_tick, "nearby solid props are recreated on the first tick back");
        for (size_t i = 0; i < sector_size; ++i) runtime.tick(game, west);
        check(game.owned.size() == sector_size, "departed props are released as local creation finishes");
    }
    {
        std::string dense = "MAPLOADER_WORLD 3\n";
        const auto model = std::string(" 7093332492623251408 ");
        const auto tail = std::string(" 0 0 prop_barrier_windsock_01a ");
        for (size_t i = 0; i < spawn_budget; ++i) {
            dense += "P far" + std::to_string(i) + model + "0 0 0" + tail + "0 0 145\n";
        }
        for (int i = 0; i < 3; ++i) {
            dense += "P close" + std::to_string(i) + model + "106 " + std::to_string(i) + " 0" + tail + "1 0 145\n";
        }
        FakeGame game;
        Runtime runtime;
        runtime.replace(parse(dense, false).entries);
        for (size_t i = 0; i < spawn_budget; ++i) runtime.tick(game, {0, 0, 0});
        game.events.clear();
        game.scene = false;
        runtime.tick(game, {100, 0, 0});
        check(game.owned.size() == spawn_budget && game.events.empty(), "saturated sector keeps distant props while nearby collision loads");
        game.scene = true;
        game.can_remove = false;
        for (int i = 0; i < 6; ++i) runtime.tick(game, {100, 0, 0});
        check(game.owned.size() == spawn_budget && game.events.empty(), "failed removal does not exceed the active prop budget");
        game.can_remove = true;
        runtime.tick(game, {100, 0, 0});
        check(game.events == std::vector<std::string>{"remove", "create", "remove", "create"}
            && game.owned.size() == spawn_budget, "closer props take two prepared slots per cycle in a saturated sector");
        game.events.clear();
        runtime.tick(game, {100, 0, 0});
        check(game.events == std::vector<std::string>{"remove", "create"} && game.owned.size() == spawn_budget,
            "remaining nearby prop is picked up on the next cycle");
        game.events.clear();
        runtime.tick(game, {49, 0, 0});
        check(game.events.empty(), "small changes in relative distance do not churn active props");
        runtime.tick(game, {0, 0, 0});
        check(game.events == std::vector<std::string>{"remove", "create", "remove", "create"}
            && game.owned.size() == spawn_budget, "returning prioritizes the original nearby placements again");

        runtime.tick(game, {0, 0, 0});
        game.defer_remove = true;
        game.events.clear();
        game.reports.clear();
        runtime.tick(game, {100, 0, 0});
        check(game.events == std::vector<std::string>{"remove"} && game.owned.size() == spawn_budget,
            "asynchronous deletion waits for a slot before creating the nearer prop");
        game.finish_removals();
        game.events.clear();
        runtime.tick(game, {0, 0, 0});
        check(game.events == std::vector<std::string>{"create"} && game.owned.size() == spawn_budget
            && std::any_of(game.reports.begin(), game.reports.end(), [](const auto& event) { return event.starts_with("distant prop released far"); }),
            "a prop released asynchronously is available immediately on return");
    }
    {
        FakeGame game;
        Runtime runtime;
        std::string name = "mapper_t3_" + std::string(25,'a');
        Spawn tile{name64(name), {0,0,0}, 0, 0, name, PropSettings{true,false,145,true}};
        auto adjacent = tile;
        adjacent.at.x = 4;
        auto prop = tile;
        prop.name = "mapper_prop";
        prop.at = {3.8f,3.8f,1};
        const Point p = prop.at;
        runtime.replace({{"chair",{},prop},{"left",{},tile},{"right",{},adjacent}});
        check(runtime.footprint(p).tiles==2 && !runtime.footprint(p).ready(),"terrain seam pending");
        game.scene=false;
        runtime.tick(game,p);
        check(game.owned.empty(),"arrival waits on scene");
        game.scene=true;
        runtime.tick(game,p);
        auto live = [&](EntityRef ref, const Spawn& s){return game.exists(ref) && s.model == tile.model;};
        check(runtime.footprint(p).created==1 && !runtime.surface_loaded(p, live),"terrain before ordinary prop");
        runtime.tick(game,p);
        check(runtime.surface_loaded(p,live) && game.owned.size()==2,"both neighbours placed");
        check(!runtime.surface_loaded(p,[](EntityRef,const Spawn&){return false;}),"not released on missing collision");
        runtime.toggle();
        check(!runtime.footprint(p).tiles && !runtime.surface_loaded(p,live),"disable cancels terrain");
    }
    {
        Runtime runtime;
        FakeGame game;
        const std::string name = "mapper_t3_g" + std::string(24,'b');
        Spawn centre{name64(name), {0,0,-7}, 0, 0, name, PropSettings{true,false,145,true}};
        auto edge = centre;
        edge.at.x = 8;
        auto grass = centre;
        grass.name = "mapper_wind_grass_04";
        grass.at = {2,2,3};
        const Point p = grass.at;
        runtime.replace({{"grass",{},grass},{"edge",{},edge},{"centre",{},centre}});
        runtime.tick(game,p);
        check(runtime.footprint(p).ready() && !runtime.footprint(p,arrival_margin).ready(),"arrival ring waits beyond centre");
        runtime.tick(game,p);
        check(runtime.footprint(p,arrival_margin).ready() && !runtime.surface_loaded(p,
            [](EntityRef,const Spawn& s){return s.at.x==0;},arrival_margin),"arrival checks every terrain collision");
        check(!runtime.footprint({-6,1,3}).tiles,"nearby island alone does not freeze swimming");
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
