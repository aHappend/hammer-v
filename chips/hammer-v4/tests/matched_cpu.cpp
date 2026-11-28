#include <array>
#include <chrono>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

using Word = uint64_t;
using Inputs = std::array<Word, 128>;
using Clock = std::chrono::steady_clock;

static void check(bool valid, const char* message) {
    if (!valid) throw std::runtime_error(message);
}

[[gnu::noinline]] static Word dot(const Word* a, const Word* b) {
    asm volatile("" : : "r"(a), "r"(b) : "memory");
    Word sum = 0;
    for (unsigned i = 0; i < 64; ++i) sum += a[i] * b[i];
    return sum;
}

static Inputs load(const std::string& path) {
    std::ifstream file(path, std::ios::binary);
    std::array<unsigned char, 1024> bytes{};
    check(bool(file.read(reinterpret_cast<char*>(bytes.data()), bytes.size())) &&
          file.peek() == std::char_traits<char>::eof(), "matched input is not exactly 1024 bytes");
    Inputs data{};
    for (unsigned i = 0; i < data.size(); ++i)
        for (unsigned lane = 0; lane < 8; ++lane)
            data[i] |= Word(bytes[8*i+lane]) << (8*lane);
    return data;
}

struct Sample {
    double seconds;
    Word checksum;
};

static Sample batch(const Inputs& data, unsigned repetitions, bool include_copy) {
    Word checksum = 0;
    const auto start = Clock::now();
    for (unsigned i = 0; i < repetitions; ++i) {
        if (include_copy) {
            Inputs staged = data;
            checksum += dot(staged.data(), staged.data()+64);
        } else {
            checksum += dot(data.data(), data.data()+64);
        }
    }
    return {std::chrono::duration<double>(Clock::now()-start).count(), checksum};
}

static void report(const char* key, const std::vector<Sample>& samples, unsigned batch_size) {
    std::cout << ",\"" << key << "\":[";
    for (unsigned i = 0; i < samples.size(); ++i) {
        if (i) std::cout << ',';
        const auto seconds = samples[i].seconds;
        std::cout << "{\"seconds\":" << seconds << ",\"mac_per_second\":"
                  << (64.0 * batch_size / seconds) << '}';
    }
    std::cout << ']';
}

int main(int argc, char** argv) {
    try {
        check(argc == 4, "usage: matched_cpu INPUT EXPECTED CALIBRATION_SECONDS");
        const auto source = load(argv[1]);
        const Word expected = std::stoull(argv[2]);
        const double target = std::stod(argv[3]);
        check(target > 0, "nonpositive sample calibration time");
        const Word observed = dot(source.data(), source.data()+64);
        check(observed == expected, "native CPU dot product disagrees with frozen oracle");
        constexpr unsigned warmup = 4, samples = 7;
        for (unsigned i = 0; i < warmup; ++i)
            check(batch(source, 4096, i % 2).checksum == expected*4096, "warmup result mismatch");
        unsigned batch_size = 4096;
        for (;;) {
            auto probe = batch(source, batch_size, false);
            check(probe.checksum == expected*batch_size, "calibration result mismatch");
            if (probe.seconds >= target) break;
            check(batch_size <= std::numeric_limits<unsigned>::max()/2, "calibration overflow");
            batch_size *= 2;
        }
        std::vector<Sample> compute, inclusive;
        for (unsigned i = 0; i < samples; ++i) {
            compute.push_back(batch(source, batch_size, false));
            inclusive.push_back(batch(source, batch_size, true));
            for (const Sample* sample : {&compute.back(), &inclusive.back()})
                check(sample->checksum == expected*batch_size && sample->seconds > 0,
                      "timed batch result or monotonic interval mismatch");
        }
        std::cout << std::setprecision(12) << "{\"sum64\":" << observed
                  << ",\"warmup_batches\":" << warmup << ",\"warmup_vectors_per_batch\":4096"
                  << ",\"vectors_per_batch\":" << batch_size << ",\"workload_bytes\":1024";
        report("compute_only", compute, batch_size);
        report("host_copy_and_call_inclusive", inclusive, batch_size);
        std::cout << "}\n";
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
