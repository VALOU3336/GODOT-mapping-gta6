#define NOMINMAX
#include <windows.h>
#undef near
#undef far
#include <array>
#include <filesystem>
#include <cassert>
#define main run_map_example_tests
#include "MapRuntimeTests.cpp"
#undef main
namespace fs = std::filesystem;
void log(const std::string&) {}
float radians(float x) { return x * .01745329252f; }
Point game_point(Point p) { return p; }
namespace GRAPHICS {
    int calls;
    void DRAW_LIGHT_WITH_RANGE(Point pos, int, int, int, float radius, float power) {
        assert(valid(pos) && radius > 0 && power > 0);
        ++calls;
    }
}
#include "NacreLights.h"
int main(int argc, char** argv) {
    assert(argc==2);
    std::ifstream file(argv[1],std::ios::binary);
    const std::string data((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    auto result = parse(data,false);
    assert(result.error.empty() && result.entries.size()==147);
    Runtime rt;
    FakeGame game;
    NacreLights lights;
    Point pier{-2286.5f,-5974.7f,2.94f};
    rt.replace(std::move(result.entries));
    lights.refresh(rt,pier);
    assert(!lights.visible());
    for (int i=0;i<200;++i) rt.tick(game,pier);
    assert(game.owned.size()==147);
    lights.refresh(rt,pier);
    assert(lights.count==21);
    lights.draw();
    assert(GRAPHICS::calls==21);
    lights.clear();
    lights.refresh(rt,Point{100,200,30});
    assert(!lights.visible());
    rt.toggle();
    lights.refresh(rt,pier);
    assert(!lights.visible());
    for(int i=0;i<200;++i) rt.tick(game,pier);
    assert(game.owned.empty());
    std::puts("PASS Nacre 147 placements, 21 lights, distance clipping, disable, unload");
}
