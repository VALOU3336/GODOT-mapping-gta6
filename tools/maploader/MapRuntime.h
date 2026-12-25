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
inline constexpr size_t spawn_budget = 256;
inline constexpr unsigned prop_changes_per_tick = 4;
inline constexpr float prop_rebalance_margin = 10.f;

struct State {
    Entry entry;
    EntityRef created;
    bool masked{};
    unsigned retry_at{};
    bool destroyed{};
    unsigned release_until{};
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
    template<class Visitor>
    void visit_streamed_props(Visitor visit) const {
        if (!enabled_) return;
        for (const auto& state : states_) {
            const auto& s = state.entry.spawn;
            if (state.created.valid() && !state.destroyed && s && s->prop) visit(*s);
        }
    }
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
        unsigned prop_changes = 0;
        const bool streaming = enabled_ && valid(player);
        departures_.clear();
        for (auto& state : states_) {
            if (state.created.valid() && state.entry.spawn->prop && state.entry.spawn->prop->damageable
                && game.prop_destroyed(state.created, *state.entry.spawn)) {
                state.destroyed = true;
            }
            if (state.destroyed && state.created.valid()) {
                if (!clear(game, state)) return;
                game.report("prop destroyed", state.entry.id);
                if (!batchable_prop(state.entry) || ++prop_changes == prop_changes_per_tick) return;
                continue;
            }
            if (state.masked && (!enabled_ || outside(player, state.entry.mask->at, mask_leave)
                || (state.entry.spawn && !game.exists(state.created)))) {
                if (clear(game, state)) return;
            }
            if (state.created.valid() && (!enabled_
                || (!state.masked && state.entry.spawn->type == 0 && outside(player, state.entry.spawn->at, spawn_leave)))) {
                if (streaming && batchable_prop(state.entry)) {
                    departures_.push_back(&state);
                    continue;
                }
                if (clear(game, state) && (!batchable_prop(state.entry) || ++prop_changes == prop_changes_per_tick)) return;
            }
        }
        if (!streaming) return;

        if (order_.capacity() < states_.size()) order_.reserve(states_.size());
        order_.clear();
        active_props_.clear();
        size_t active_masks = 0;
        // A replaced entity still consumes a slot until the game accepts its deletion.
        size_t active_spawns = std::count_if(retired_.begin(), retired_.end(), [](const State& old) {
            return old.created.valid();
        });
        for (auto& state : states_) {
            if (state.destroyed) continue;
            if (state.created.valid() && !game.exists(state.created)) {
                const bool released = state.release_until >= cycle_;
                state.created = {};
                state.release_until = 0;
                state.retry_at = released ? cycle_ : cycle_ + 35;
                if (released) game.report("distant prop released", state.entry.id);
            }
            active_masks += state.masked ? 1 : 0;
            active_spawns += state.created.valid() ? 1 : 0;
            if (state.created.valid() && batchable_prop(state.entry)) {
                active_props_.push_back({distance_squared(player, state.entry.spawn->at), &state});
            }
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
                if (++queries > 8) break;
                if (!game.model_ready(entry.mask->model) || !game.collision_ready(entry.mask->at)) {
                    state.retry_at = cycle_ + 6;
                    continue;
                }
            }
            if (entry.spawn && !state.created.valid()) {
                auto displaced = active_props_.end();
                if (active_spawns >= spawn_budget) {
                    if (!batchable_prop(entry) || active_props_.empty()) continue;
                    displaced = std::max_element(active_props_.begin(), active_props_.end(), [](const Candidate& a, const Candidate& b) {
                        return a.distance < b.distance;
                    });
                    const float minimum = std::sqrt(candidate.distance) + prop_rebalance_margin;
                    if (displaced->distance <= minimum * minimum) continue;
                    if (prop_changes + 2 > prop_changes_per_tick) break;
                }
                if (++queries > 8) break;
                if (entry.spawn->prop ? !game.prepare_prop(*entry.spawn) : !game.collision_ready(entry.spawn->at)) {
                    state.retry_at = cycle_ + 6;
                    continue;
                }
                if (displaced != active_props_.end()) {
                    // A nearby prop takes an existing slot only once its model and collision are ready.
                    auto& distant = *displaced->state;
                    // The title can still report the handle alive until the next script cycle.
                    distant.release_until = cycle_ + 8;
                    if (!clear(game, distant)) return;
                    game.report("distant prop released", distant.entry.id);
                    *displaced = active_props_.back();
                    active_props_.pop_back();
                    --active_spawns;
                    ++prop_changes;
                }
                state.created = game.create(*entry.spawn);
                if (!state.created.valid()) {
                    state.retry_at = cycle_ + 50;
                    game.report("creation failed; original will be kept", entry.id);
                    if (!batchable_prop(entry)) return;
                    break;
                }
                game.report("addition created", entry.id);
                ++active_spawns;
            }
            if (entry.mask) {
                // Spawn first. A failed replacement must never leave a hole in the scene.
                game.hide(*entry.mask);
                state.masked = true;
                game.report("original hide requested", entry.id);
            }
            if (!batchable_prop(entry) || ++prop_changes == prop_changes_per_tick) return;
        }
        // After servicing nearby placements, use spare calls to release the previous sector.
        // A departure may already have supplied a slot to an arrival above.
        for (auto* state : departures_) {
            if (!state->created.valid()) continue;
            state->release_until = cycle_ + 8;
            clear(game, *state);
            if (++prop_changes == prop_changes_per_tick) return;
        }
    }

private:
    struct Candidate { float distance; State* state; };
    static bool outside(Point player, Point at, float distance) { return distance_squared(player, at) > distance * distance; }
    static bool batchable_prop(const Entry& entry) {
        return !entry.mask && entry.spawn && entry.spawn->prop && entry.spawn->prop->exact_pivot;
    }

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
            state.release_until = 0;
            changed = true;
        }
        return changed;
    }

    std::vector<State> states_;
    std::vector<State> retired_;
    std::vector<Candidate> order_;
    std::vector<Candidate> active_props_;
    std::vector<State*> departures_;
    unsigned cycle_ = 0;
    bool enabled_ = true;
};

} // namespace maploader
