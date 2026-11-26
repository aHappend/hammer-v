#include <array>
#include <chrono>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>

#ifdef __CUDACC__
#include <cuda_runtime.h>
#define HD __host__ __device__
#else
#define HD
#endif

using u64 = std::uint64_t;
constexpr int records = 64;
struct Pair { u64 a, b; };
struct Words { u64 sum, product, quotient, remainder; };
static_assert(sizeof(Pair) == 16 && sizeof(Words) == 32, "workload record layout");
using Input = std::array<Pair, records>;
using Output = std::array<Words, records>;
using WireInput = std::array<unsigned char, 16 * records>;
using WireOutput = std::array<unsigned char, 32 * records>;
using Clock = std::chrono::steady_clock;

HD Words evaluate(Pair pair) {
    const u64 a = pair.a, b = pair.b;
    if (b == 0) return {a, 0, ~u64{0}, a};
    const bool an = (a >> 63) != 0, bn = (b >> 63) != 0;
    const u64 am = an ? u64{0} - a : a, bm = bn ? u64{0} - b : b;
    const u64 q = am / bm, rem = am % bm;
    return {a + b, a * b, an != bn ? u64{0} - q : q, an ? u64{0} - rem : rem};
}

template <std::size_t N>
std::array<unsigned char, N> read_bytes(const char *path) {
    std::ifstream file(path, std::ios::binary);
    std::array<unsigned char, N> wire{};
    if (!file.read(reinterpret_cast<char *>(wire.data()), wire.size()) || file.peek() != EOF)
        throw std::runtime_error(std::string("Incorrect byte length: ") + path);
    return wire;
}

u64 get_word(const unsigned char *p) {
    u64 value = 0;
    for (int n = 0; n < 8; ++n) value |= u64(p[n]) << (8 * n);
    return value;
}

void put_word(unsigned char *p, u64 value) {
    for (int n = 0; n < 8; ++n) p[n] = static_cast<unsigned char>(value >> (8 * n));
}

Input unpack(const WireInput &wire) {
    Input layout{};
    for (int n = 0; n < records; ++n)
        layout[n] = {get_word(&wire[16*n]), get_word(&wire[16*n+8])};
    return layout;
}

WireOutput pack(const Output &out) {
    WireOutput bytes{};
    for (int n = 0; n < records; ++n) {
        put_word(&bytes[32*n], out[n].sum);
        put_word(&bytes[32*n+8], out[n].product);
        put_word(&bytes[32*n+16], out[n].quotient);
        put_word(&bytes[32*n+24], out[n].remainder);
    }
    return bytes;
}

void compare(const WireOutput &out, const WireOutput &oracle) {
    for (std::size_t i = 0; i < out.size(); ++i)
        if (out[i] != oracle[i])
            throw std::runtime_error("Independent oracle mismatch at output byte " + std::to_string(i));
}

double seconds(Clock::time_point start) {
    return std::chrono::duration<double>(Clock::now() - start).count();
}

#ifdef __CUDACC__
void checked(cudaError_t status) {
    if (status != cudaSuccess) throw std::runtime_error(cudaGetErrorString(status));
}

__global__ void kernel(const Pair *in, Words *out) {
    const unsigned int n = blockIdx.x * blockDim.x + threadIdx.x;
    if (n < records) out[n] = evaluate(in[n]);
}

struct Device {
    Pair *input = nullptr;
    Words *output = nullptr;
    cudaEvent_t begin = nullptr, end = nullptr;
    ~Device() {
        if (begin) cudaEventDestroy(begin);
        if (end) cudaEventDestroy(end);
        if (input) cudaFree(input);
        if (output) cudaFree(output);
    }
    void start(const WireInput &wire, const char *selected) {
        if (sizeof(u64) != 8 || *reinterpret_cast<const unsigned char *>(&little) != 1)
            throw std::runtime_error("CUDA path requires little-endian host words");
        checked(cudaSetDevice(0));
        cudaDeviceProp info{};
        checked(cudaGetDeviceProperties(&info, 0));
        std::ostringstream uuid;
        uuid << "GPU-" << std::hex << std::setfill('0');
        for (int n = 0; n < 16; ++n) {
            if (n == 4 || n == 6 || n == 8 || n == 10) uuid << '-';
            uuid << std::setw(2) << static_cast<unsigned>(static_cast<unsigned char>(info.uuid.bytes[n]));
        }
        if (uuid.str() != selected) throw std::runtime_error("CUDA-visible device UUID differs from admission");
        int runtime = 0, driver = 0;
        checked(cudaRuntimeGetVersion(&runtime));
        checked(cudaDriverGetVersion(&driver));
        std::cout << "DEVICE\t" << uuid.str() << '\t' << info.name << '\t' << info.major << '.' << info.minor
                  << '\t' << runtime << '\t' << driver << '\n';
        checked(cudaMalloc(&input, sizeof(Input)));
        checked(cudaMalloc(&output, sizeof(Output)));
        checked(cudaEventCreate(&begin));
        checked(cudaEventCreate(&end));
        checked(cudaMemcpy(input, wire.data(), wire.size(), cudaMemcpyHostToDevice));
    }
    std::pair<double, WireOutput> resident() {
        checked(cudaEventRecord(begin));
        kernel<<<1, records>>>(input, output);
        checked(cudaGetLastError());
        checked(cudaEventRecord(end));
        checked(cudaEventSynchronize(end));
        float ms = 0;
        checked(cudaEventElapsedTime(&ms, begin, end));
        WireOutput result{};
        checked(cudaMemcpy(result.data(), output, result.size(), cudaMemcpyDeviceToHost));
        return {double(ms) / 1000, result};
    }
    std::pair<double, WireOutput> end_to_end(const WireInput &wire) {
        WireOutput result{};
        const auto start = Clock::now();
        checked(cudaMemcpy(input, wire.data(), wire.size(), cudaMemcpyHostToDevice));
        kernel<<<1, records>>>(input, output);
        checked(cudaGetLastError());
        checked(cudaMemcpy(result.data(), output, result.size(), cudaMemcpyDeviceToHost));
        checked(cudaDeviceSynchronize());
        return {seconds(start), result};
    }
private:
    static constexpr u64 little = 1;
};
#else
[[gnu::noinline]] void kernel(const Input &in, Output &out) {
    for (int n = 0; n < records; ++n) out[n] = evaluate(in[n]);
}

struct Device {
    Input fixed{};
    Output output{};
    void start(const WireInput &wire, const char *) { fixed = unpack(wire); }
    std::pair<double, WireOutput> resident() {
        const auto start = Clock::now();
        kernel(fixed, output);
        const double elapsed = seconds(start);
        return {elapsed, pack(output)};
    }
    std::pair<double, WireOutput> end_to_end(const WireInput &wire) {
        const auto start = Clock::now();
        const Input input = unpack(wire);
        kernel(input, output);
        const WireOutput result = pack(output);
        return {seconds(start), result};
    }
};
#endif

int main(int argc, char **argv) {
    try {
        if (argc != 6) throw std::runtime_error("Expected input, oracle, warmup count, samples and device");
        const WireInput in = read_bytes<sizeof(WireInput)>(argv[1]);
        const WireOutput oracle = read_bytes<sizeof(WireOutput)>(argv[2]);
        const int warmup = std::stoi(argv[3]), samples = std::stoi(argv[4]);
        if (warmup < 1 || samples < 2) throw std::runtime_error("Insufficient sampling");
        Device dev;
        dev.start(in, argv[5]);
        auto first = dev.resident();
        compare(first.second, oracle);
        compare(dev.end_to_end(in).second, oracle);
        std::cout << "OUTPUT\t" << std::hex << std::setfill('0');
        for (auto byte : first.second) std::cout << std::setw(2) << unsigned(byte);
        std::cout << std::dec << '\n' << std::setprecision(17);
        for (int n = -warmup; n < samples; ++n) {
            const auto inner = dev.resident();
            const auto outer = dev.end_to_end(in);
            compare(inner.second, oracle);
            compare(outer.second, oracle);
            if (!(inner.first > 0) || !(outer.first > 0))
                throw std::runtime_error("Nonpositive clock observation");
            std::cout << (n < 0 ? "WARMUP" : "MEASURE") << '\t' << (n < 0 ? n + warmup : n) << '\t'
                      << inner.first << '\t' << outer.first << '\n';
        }
        return 0;
    } catch (const std::exception &error) {
        std::cerr << "Hammer matched baseline: " << error.what() << '\n';
        return 1;
    }
}
