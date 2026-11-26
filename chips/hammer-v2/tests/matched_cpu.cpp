#include <atomic>
#include <chrono>
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <utility>

using Word = std::uint64_t;
using Clock = std::chrono::steady_clock;

[[gnu::noinline]] std::pair<Word, Word> run(unsigned id, unsigned n) {
    Word value = 0, failed = 0;
    switch (id) {
    case 0:
        value = 1;
        for (Word i = 1; i <= n; ++i) value = (value << 1) ^ i;
        break;
    case 1:
        value = 9;
        for (Word i = 1; i <= n; ++i) value = (value * 7) / 3 + i;
        break;
    case 2: {
        volatile Word source[128], destination[128];
        for (Word i = 0; i < n; ++i) source[i] = 7 + 13*i;
        for (unsigned i = 0; i < n; ++i) destination[i] = source[i];
        for (unsigned i = 0; i < n; ++i) value += destination[i];
        break;
    }
    case 3: {
        volatile Word next[128];
        for (unsigned i = 0; i < n; ++i) next[i] = (i + 5) % n;
        Word node = 0;
        for (unsigned i = 0; i < 2*n + 3; ++i) {
            node = next[node];
            value += node;
        }
        break;
    }
    case 4: {
        std::atomic<Word> shared{0};
        for (unsigned i = 0; i < n; ++i) {
            Word before = shared.load();
            Word stale = before ^ 1;
            failed += !shared.compare_exchange_strong(stale, before + 1);
            if (!shared.compare_exchange_strong(before, before + 1))
                throw std::logic_error("uncontended conditional update failed");
        }
        value = shared.load();
        break;
    }
    default:
        throw std::invalid_argument("invalid workload");
    }
    return {value, failed};
}

int main() {
    unsigned id, n, repetitions;
    while (std::cin >> id >> n >> repetitions) {
        if (id > 4 || n == 0 || n > 128 || repetitions < 3 || repetitions > 100)
            throw std::invalid_argument("invalid benchmark request");
        for (unsigned i = 0; i <= repetitions; ++i) {
            const auto start = Clock::now();
            const auto [low, high] = run(id, n);
            const auto end = Clock::now();
            std::cout << id << ' ' << n << ' ' << i << ' ' << low << ' ' << high
                      << ' ' << std::chrono::duration_cast<std::chrono::nanoseconds>(end - start).count()
                      << '\n';
        }
    }
    if (!std::cin.eof()) throw std::invalid_argument("malformed benchmark request");
}
