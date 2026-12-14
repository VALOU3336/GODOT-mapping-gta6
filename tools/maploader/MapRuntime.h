#pragma once

#include "MapRuntimePackage.h"
#include <unordered_map>

namespace maploader {

struct EntityRef {
    uint64_t a{}, b{};
    bool valid() const { return a || b; }
};

inline constexpr float mask_enter = 55.f;
inline constexpr float mask_leave = 115.f;
inline constexpr float spawn_enter = 95.f;
inline constexpr float spawn_leave = 170.f;
inline constexpr size_t mask_budget = 32;
inline constexpr size_t spawn_budget = 192;

struct State {
    Entry entry;
    EntityRef created;
    bool masked{};
    unsigned retry_at{};
    bool destroyed{};
};

class Runtime {
public:
    void replace(std::vector<Entry> next) {
        std::unordered_map<std::string, size_t> by_id;
        by_id.reserve(states_.size());
        for (size_t i = 0; i < states_.size(); ++i) by_id.emplace(states_[i].entry.id, i);
        std::vector<State> revised;
        revised.reserve(next.size());
        for (auto& entry : next) {
            const auto prior = by_id.find(entry.id);
            if (prior != by_id.end() && states_[prior->second].entry == entry) {
                revised.push_back(std::move(states_[prior->second]));
                by_id.erase(prior);
            } else {
                revised.push_back(State{std::move(entry), {}, false, 0});
            }
        }
        for (const auto& pair : by_id) {
            auto& current = states_[pair.second];
            if (current.masked || current.created.valid()) retired_.push_back(std::move(current));
        }
        states_ = std::move(revised);
    }

    bool enabled() const { return enabled_; }
    void toggle() {
        enabled_ = !enabled_;
        if (enabled_) for (auto& state : states_) state.retry_at = 0;
    }

    template<class Game>
    void tick(Game& game, Point player) {
        ++cycle_;
        for (auto it = retired_.begin(); it != retired_.end(); ++it) {
            if (clear(game, *it)) {
                if (!it->masked && !it->created.valid()) retired_.erase(it);
                return;
            }
        }
        // Unload only owned additions. Original map entries are restored through
        // their exact mask registration, including the original radius.
        for (auto& state : states_) {
            if (state.created.valid() && state.entry.spawn->prop && state.entry.spawn->prop->damageable
                && game.prop_destroyed(state.created, *state.entry.spawn)) {
                state.destroyed = true;
            }
            if (state.destroyed && state.created.valid()) {
                if (clear(game, state)) game.report("prop destroyed", state.entry.id);
                return;
            }
            if (state.masked && (!enabled_ || outside(player, state.entry.mask->at, mask_leave)
                || (state.entry.spawn && !game.exists(state.created)))) {
                if (clear(game, state)) return;
            }
            if (state.created.valid() && (!enabled_
                || (!state.masked && state.entry.spawn->type == 0 && outside(player, state.entry.spawn->at, spawn_leave)))) {
                if (clear(game, state)) return;
            }
        }
        if (!enabled_ || !valid(player)) return;

        if (order_.capacity() < states_.size()) order_.reserve(states_.size());
        order_.clear();
        size_t active_masks = 0, active_spawns = 0;
        for (auto& state : states_) {
            if (state.destroyed) continue;
            if (state.created.valid() && !game.exists(state.created)) {
                state.created = {};
                state.retry_at = cycle_ + 35;
            }
            active_masks += state.masked ? 1 : 0;
            active_spawns += state.created.valid() ? 1 : 0;
            if (state.retry_at > cycle_ || state.masked || (state.created.valid() && !state.entry.mask)) continue;
            const auto& entry = state.entry;
            const auto point = entry.mask ? entry.mask->at : entry.spawn->at;
            if (outside(player, point, entry.mask ? mask_enter : spawn_enter)) continue;
            if (entry.spawn && outside(player, entry.spawn->at, spawn_enter)) continue;
            if (std::any_of(retired_.begin(), retired_.end(), [&](const State& old) { return old.entry.id == entry.id; })) continue;
            order_.push_back({distance_squared(player, point), &state});
        }
        std::sort(order_.begin(), order_.end(), [](const Candidate& a, const Candidate& b) {
            if (bool(a.state->entry.mask) != bool(b.state->entry.mask)) return bool(a.state->entry.mask);
            return a.distance < b.distance;
        });
        unsigned queries = 0;
        for (auto& candidate : order_) {
            auto& state = *candidate.state;
            auto& entry = state.entry;
            if (entry.mask) {
                if (active_masks >= mask_budget) continue;
                if (++queries > 8) return;
                if (!game.model_ready(entry.mask->model) || !game.collision_ready(entry.mask->at)) {
                    state.retry_at = cycle_ + 6;
                    continue;
                }
            }
            if (entry.spawn && !state.created.valid()) {
                if (active_spawns >= spawn_budget) continue;
                if (++queries > 8) return;
                if (entry.spawn->prop ? !game.prepare_prop(*entry.spawn) : !game.collision_ready(entry.spawn->at)) {
                    state.retry_at = cycle_ + 6;
                    continue;
                }
                state.created = game.create(*entry.spawn);
                if (!state.created.valid()) {
                    state.retry_at = cycle_ + 50;
                    game.report("creation failed; original will be kept", entry.id);
                    return;
                }
                game.report("addition created", entry.id);
            }
            if (entry.mask) {
                // Spawn first. A failed replacement must never leave a hole in the scene.
                game.hide(*entry.mask);
                state.masked = true;
                game.report("original hide requested", entry.id);
            }
            return;
        }
    }

private:
    struct Candidate { float distance; State* state; };
    static bool outside(Point player, Point at, float distance) { return distance_squared(player, at) > distance * distance; }

    template<class Game>
    static bool clear(Game& game, State& state) {
        bool changed = false;
        if (state.masked) {
            game.restore(*state.entry.mask);
            state.masked = false;
            game.report("original restored", state.entry.id);
            changed = true;
        }
        if (state.created.valid() && game.remove(state.created, *state.entry.spawn)) {
            state.created = {};
            changed = true;
        }
        return changed;
    }

    std::vector<State> states_;
    std::vector<State> retired_;
    std::vector<Candidate> order_;
    unsigned cycle_ = 0;
    bool enabled_ = true;
};

} // namespace maploader
