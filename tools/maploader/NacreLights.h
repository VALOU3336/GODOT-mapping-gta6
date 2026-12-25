// Local offsets in metres, attached only to active models of the Nacre set.
// The model keys include the content digest, scale and material profile.
struct NacreLights {
    struct Lamp {
        Point at;
        int r, g, b;
        float radius, energy;
    };
    std::array<Lamp, 24> lamps{};
    std::array<float, 5> gain{1,1,1,1,1};
    size_t count{}, reported{};

    void clear() { count = 0; }
    bool visible() const { return count != 0; }
    void read_levels(const fs::path& path) {
        // Optional calibration for the test profile. No path or command in this data.
        WIN32_FILE_ATTRIBUTE_DATA attr{};
        if (!GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &attr)
                || attr.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)
                || attr.nFileSizeHigh || attr.nFileSizeLow > 96) return;
        std::ifstream in(path);
        in.imbue(std::locale::classic());
        std::array<float,5> next{};
        for (auto& f : next) if (!(in >> f) || !std::isfinite(f) || f < 0.f || f > 500.f) return;
        if ((in >> std::ws).eof() && next != gain) {
            gain = next;
            log("Nacre light gains applied");
        }
    }
    void refresh(const Runtime& runtime, Point player) {
        runtime.visit_streamed_props([&](const Spawn& s) {
            if (distance_squared(s.at,player) > 85.f*85.f) return;
            const auto put = [&](int group, float x,float y,float z,int r,int g,int b,float radius,float energy) {
                if (count >= lamps.size() || gain[group] == 0.f) return;
                const float a = radians(s.heading);
                Point p{s.at.x + x*std::cos(a) - y*std::sin(a),s.at.y + x*std::sin(a) + y*std::cos(a),s.at.z + z};
                const float d = std::sqrt(distance_squared(player,p));
                if (d >= 80.f) return;
                const float fade = std::clamp((80.f-d)*.05f,0.f,1.f);
                lamps[count++] = {p,r,g,b,radius,energy*gain[group]*fade};
            };
            switch (s.model) {
            case 8371898297963307371ull:  // Lustre
                put(0,0,0,-2.14f,255,194,122,7.6f,6.f);
                break;
            case 12606552121621465943ull: // Roulette
            case 6322937773487894931ull:  // Blackjack
                put(1,0,0,3.55f,255,218,162,6.6f,5.f);
                break;
            case 10274450883498705792ull: // Bar
                for (int i=-1;i<=1;i++) put(2,2.85f*i,-1.85f,3.25f,255,154,87,5.6f,4.2f);
                break;
            case 6799577463029947982ull:  // Perle
                put(3,0,-1.4f,2.8f,61,195,255,4.9f,3.1f);
                break;
            case 9411671306934894857ull:  // Auvent
                for (int i : {-1,1}) put(4,2.5f*i,0,-.52f,255,181,99,5.6f,4.f);
                break;
            case 7120239759278490067ull: // Enseigne
                put(4,0,-2.f,1.42f,80,219,255,5.8f,4.f);
                break;
            }
        });
        if (count != reported) {
            reported = count;
            log("Nacre lights active " + std::to_string(count));
        }
    }
    void draw() const {
        for (size_t i=0;i<count;++i) {
            const auto& l=lamps[i];
            GRAPHICS::DRAW_LIGHT_WITH_RANGE(game_point(l.at),l.r,l.g,l.b,l.radius,l.energy);
        }
    }
};
