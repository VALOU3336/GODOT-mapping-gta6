#pragma once

#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <locale>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

namespace maploader {

inline constexpr std::string_view header = "MAPLOADER_WORLD 1";
inline constexpr size_t max_entries = 8192;
inline constexpr size_t max_bytes = 4 * 1024 * 1024;

struct Point {
    float x{}, y{}, z{};
    bool operator==(const Point& other) const { return x == other.x && y == other.y && z == other.z; }
};

inline bool valid(Point p) {
    return std::isfinite(p.x) && std::isfinite(p.y) && std::isfinite(p.z)
        && std::abs(p.x) <= 20000.f && std::abs(p.y) <= 20000.f && std::abs(p.z) <= 20000.f;
}

inline float distance_squared(Point a, Point b) {
    const auto x = a.x - b.x;
    const auto y = a.y - b.y;
    const auto z = a.z - b.z;
    return x*x + y*y + z*z;
}

struct PropSettings {
    bool collision{};
    bool damageable{};
    int draw_distance{};
    bool exact_pivot{};
    bool operator==(const PropSettings&) const = default;
};

struct Spawn {
    uint64_t model{};
    Point at;
    float heading{};
    int type{};
    std::string name;
    std::optional<PropSettings> prop;
    bool operator==(const Spawn& o) const {
        return model == o.model && at == o.at && heading == o.heading && type == o.type && name == o.name && prop == o.prop;
    }
};

struct Mask {
    uint64_t model{};
    Point at;
    float radius{};
    std::string name;
    bool operator==(const Mask& o) const {
        return model == o.model && at == o.at && radius == o.radius && name == o.name;
    }
};

struct Entry {
    std::string id;
    std::optional<Mask> mask;
    std::optional<Spawn> spawn;
    bool operator==(const Entry& o) const { return id == o.id && mask == o.mask && spawn == o.spawn; }
};

inline bool token(std::string_view s, size_t limit = 96) {
    return !s.empty() && s.size() <= limit && std::all_of(s.begin(), s.end(), [](unsigned char ch) {
        return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9')
            || ch == '_' || ch == '-';
    });
}

inline uint64_t rotate(uint64_t n, unsigned bits) { return (n << bits) | (n >> (64 - bits)); }

inline uint64_t read_word(std::string_view s) {
    uint64_t result = 0;
    for (size_t i = 0; i < s.size(); ++i) {
        auto c = static_cast<unsigned char>(s[i]);
        if (c >= 'A' && c <= 'Z') c = static_cast<unsigned char>(c + ('a' - 'A'));
        result |= uint64_t(c) << (i * 8);
    }
    return result;
}

// First 64 bits of MurmurHash3 x64/128, seed zero, ASCII lowercase.
// Package names are short tokens. Cross-checked with the local Name64 tool.
inline uint64_t name64(std::string_view s) {
    constexpr uint64_t c1 = 0x87c37b91114253d5ull, c2 = 0x4cf5ad432745937full;
    const auto mix1 = [c1, c2](uint64_t n) { return rotate(n * c1, 31) * c2; };
    const auto mix2 = [c1, c2](uint64_t n) { return rotate(n * c2, 33) * c1; };
    const auto finish = [](uint64_t n) {
        n = (n ^ (n >> 33)) * 0xff51afd7ed558ccdull;
        n = (n ^ (n >> 33)) * 0xc4ceb9fe1a85ec53ull;
        return n ^ (n >> 33);
    };
    uint64_t h1 = 0, h2 = 0;
    const auto length = static_cast<uint8_t>(s.size());
    while (s.size() >= 16) {
        h1 ^= mix1(read_word(s.substr(0, 8)));
        h1 = (rotate(h1, 27) + h2) * 5 + 0x52dce729;
        h2 ^= mix2(read_word(s.substr(8, 8)));
        h2 = (rotate(h2, 31) + h1) * 5 + 0x38495ab5;
        s.remove_prefix(16);
    }
    if (s.size() > 8) h2 ^= mix2(read_word(s.substr(8)));
    if (!s.empty()) h1 ^= mix1(read_word(s.substr(0, std::min<size_t>(8, s.size()))));
    h1 ^= length;
    h2 ^= length;
    h1 += h2;
    h2 += h1;
    return finish(h1) + finish(h2);
}

inline bool read_key(std::string_view word, uint64_t& key) {
    if (word.empty()) return false;
    const auto end = word.data() + word.size();
    const auto [last, error] = std::from_chars(word.data(), end, key);
    return error == std::errc{} && last == end;
}

inline bool read_spawn(std::istringstream& input, Spawn& s, bool allow_original = false) {
    std::string key;
    if (!(input >> key >> s.at.x >> s.at.y >> s.at.z >> s.heading >> s.type >> s.name)) return false;
    if (!read_key(key, s.model) || (!s.model && !allow_original)) return false;
    return valid(s.at) && std::isfinite(s.heading) && std::abs(s.heading) <= 360000.f
        && (s.type == 0 || s.type == 1) && token(s.name);
}

struct ParseResult {
    std::vector<Entry> entries;
    std::string error;
};

inline ParseResult parse(const std::string& input, bool legacy) {
    if (input.size() > max_bytes) return {{}, "file exceeds the size limit"};
    std::istringstream lines(input);
    lines.imbue(std::locale::classic());
    std::string line;
    size_t number = 0;
    bool configurable = false;
    bool exact_pivot = false;
    if (!legacy) {
        if (!std::getline(lines, line)) return {{}, "missing package header"};
        if (!line.empty() && line.back() == '\r') line.pop_back();
        exact_pivot = line == "MAPLOADER_WORLD 3";
        configurable = exact_pivot || line == "MAPLOADER_WORLD 2";
        if (!configurable && line != header) return {{}, "unknown package version"};
        ++number;
    }
    ParseResult result;
    std::unordered_set<std::string> ids;
    while (std::getline(lines, line)) {
        ++number;
        const auto first = line.find_first_not_of(" \t\r");
        if (first == std::string::npos || line[first] == '#') continue;
        const auto invalid = [&] { return ParseResult{{}, "invalid entry on line " + std::to_string(number)}; };
        if (line.size() > 512 || result.entries.size() >= max_entries) return invalid();
        std::istringstream fields(line);
        fields.imbue(std::locale::classic());
        Entry entry;
        if (legacy) {
            entry.id = "legacy_" + std::to_string(number);
            Spawn spawn;
            if (!read_spawn(fields, spawn)) return invalid();
            entry.spawn = std::move(spawn);
        } else {
            std::string kind;
            if (!(fields >> kind >> entry.id) || !token(entry.id, 48) || !ids.insert(entry.id).second) return invalid();
            if (kind == "H" || kind == "R") {
                Mask mask;
                if (!(fields >> mask.name >> mask.at.x >> mask.at.y >> mask.at.z >> mask.radius)
                    || !token(mask.name) || !valid(mask.at) || !std::isfinite(mask.radius)
                    || mask.radius < .20f || mask.radius > .90f) return invalid();
                mask.model = name64(mask.name);
                if (!mask.model) return invalid();
                entry.mask = std::move(mask);
            }
            if (kind == "A" || kind == "R" || (configurable && kind == "P")) {
                Spawn spawn;
                if (!read_spawn(fields, spawn, kind == "R")) return invalid();
                if (kind == "R") {
                    if (spawn.type != 0) return invalid();
                    if (spawn.model == 0) {
                        if (spawn.name != entry.mask->name) return invalid();
                        spawn.model = entry.mask->model;
                    }
                }
                if (kind == "P") {
                    int collision, damageable, distance;
                    if (!(fields >> collision >> damageable >> distance) || spawn.type != 0 ||
                        (collision != 0 && collision != 1) || (damageable != 0 && damageable != 1) ||
                        distance < 30 || distance > 155) return invalid();
                    spawn.prop = PropSettings{collision != 0, damageable != 0, distance, exact_pivot};
                }
                entry.spawn = std::move(spawn);
            } else if (kind != "H") {
                return invalid();
            }
        }
        std::string extra;
        if (fields >> extra) return invalid();
        result.entries.push_back(std::move(entry));
    }
    return result;
}

} // namespace maploader
