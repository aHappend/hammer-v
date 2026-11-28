#include <cuda_runtime.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>

namespace {
using Word = std::uint64_t;
constexpr int terms = 64, batch = 8192, warmups = 3, samples = 12, threads = 128;
constexpr std::size_t input_bytes = batch * 2 * terms * sizeof(Word);
constexpr std::size_t output_bytes = batch * sizeof(Word);

void check(cudaError_t result, const char* operation) {
    if (result != cudaSuccess)
        throw std::runtime_error(std::string(operation) + ": " + cudaGetErrorString(result));
}

#define CUDA(call) check((call), #call)

__global__ void dot(const Word* inputs, Word* outputs) {
    const unsigned i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i >= batch) return;
    Word sum = 0;
    for (int j = 0; j < terms; ++j) {
        const unsigned offset = j * batch + i;
        sum += inputs[offset] * inputs[terms * batch + offset];
    }
    outputs[i] = sum;
}

void launch(const Word* inputs, Word* outputs, cudaStream_t stream) {
    dot<<<(batch + threads - 1) / threads, threads, 0, stream>>>(inputs, outputs);
    CUDA(cudaGetLastError());
}

void read_exact(const char* path, void* data, std::size_t size) {
    std::ifstream file(path, std::ios::binary);
    if (!file.read(static_cast<char*>(data), size) || file.peek() != std::char_traits<char>::eof())
        throw std::runtime_error(std::string("Wrong byte length or unreadable file: ") + path);
}

std::string uuid_string(const cudaUUID_t& uuid) {
    std::ostringstream result;
    result << "GPU-" << std::hex << std::setfill('0');
    for (int i = 0; i < 16; ++i) {
        if (i == 4 || i == 6 || i == 8 || i == 10) result << '-';
        result << std::setw(2) << static_cast<unsigned>(static_cast<unsigned char>(uuid.bytes[i]));
    }
    return result.str();
}

std::string hex_bytes(const Word& word) {
    std::ostringstream result;
    result << std::hex << std::setfill('0');
    const auto* bytes = reinterpret_cast<const unsigned char*>(&word);
    for (unsigned i = 0; i < sizeof(word); ++i) result << std::setw(2) << unsigned(bytes[i]);
    return result.str();
}

void verify(const Word* result, const Word& expected, const char* phase, int sample) {
    for (int i = 0; i < batch; ++i)
        if (std::memcmp(result + i, &expected, sizeof(Word)) != 0)
            throw std::runtime_error(std::string(phase) + " sample " + std::to_string(sample) +
                                     " result " + std::to_string(i) + ": expected " +
                                     hex_bytes(expected) + ", got " + hex_bytes(result[i]));
}

void print_intervals(const char* key, const std::array<double, samples>& times) {
    double sum = 0;
    std::cout << ",\"" << key << "\":{\"intervals_s\":[";
    for (int i = 0; i < samples; ++i) {
        if (i) std::cout << ',';
        std::cout << times[i];
        sum += times[i];
    }
    std::cout << "],\"workloads_per_s\":" << double(batch) * samples / sum
              << ",\"macs_per_s\":" << double(terms) * batch * samples / sum << '}';
}
}  // namespace

int main(int argc, char** argv) {
    try {
        if (argc != 4) throw std::runtime_error("usage: matched_gpu UUID INPUT EXPECTED");
        int count, runtime, driver;
        CUDA(cudaGetDeviceCount(&count));
        if (count != 1) throw std::runtime_error("Runtime must expose exactly one GPU");
        CUDA(cudaSetDevice(0));
        cudaDeviceProp property{};
        CUDA(cudaGetDeviceProperties(&property, 0));
        const std::string uuid = uuid_string(property.uuid), name = property.name;
        if (uuid != argv[1] || name.find("V100") == std::string::npos ||
            name.find_first_of("\"\\\t\r\n") != std::string::npos || property.major != 7 || property.minor != 0)
            throw std::runtime_error("Unexpected CUDA device: " + name + " " + uuid);
        CUDA(cudaRuntimeGetVersion(&runtime));
        CUDA(cudaDriverGetVersion(&driver));

        Word endian = 1, expected;
        if (*reinterpret_cast<const unsigned char*>(&endian) != 1)
            throw std::runtime_error("Little-endian host required");
        std::array<Word, 2 * terms> words{};
        read_exact(argv[2], words.data(), sizeof(words));
        read_exact(argv[3], &expected, sizeof(expected));
        Word *host_input, *host_output, *device_input, *device_output;
        CUDA(cudaMallocHost(&host_input, input_bytes));
        CUDA(cudaMallocHost(&host_output, output_bytes));
        CUDA(cudaMalloc(&device_input, input_bytes));
        CUDA(cudaMalloc(&device_output, output_bytes));
        for (int i = 0; i < 2 * terms; ++i)
            std::fill_n(host_input + i * batch, batch, words[i]);

        cudaStream_t stream;
        cudaEvent_t start, stop;
        CUDA(cudaStreamCreateWithFlags(&stream, cudaStreamNonBlocking));
        CUDA(cudaEventCreate(&start));
        CUDA(cudaEventCreate(&stop));
        auto upload = [&] {
            CUDA(cudaMemcpyAsync(device_input, host_input, input_bytes, cudaMemcpyHostToDevice, stream));
        };
        auto download = [&] {
            CUDA(cudaMemcpyAsync(host_output, device_output, output_bytes, cudaMemcpyDeviceToHost, stream));
            CUDA(cudaStreamSynchronize(stream));
        };
        auto inclusive = [&] {
            upload();
            launch(device_input, device_output, stream);
            download();
        };
        auto poison = [&] {
            CUDA(cudaMemsetAsync(device_output, 0xd5, output_bytes, stream));
            CUDA(cudaStreamSynchronize(stream));
        };
        poison();
        inclusive();
        verify(host_output, expected, "initial", 0);
        for (int i = 0; i < warmups; ++i) {
            poison();
            inclusive();
            verify(host_output, expected, "warmup", i);
        }
        std::array<double, samples> compute{}, end_to_end{};
        for (int i = 0; i < samples; ++i) {
            poison();
            CUDA(cudaEventRecord(start, stream));
            launch(device_input, device_output, stream);
            CUDA(cudaEventRecord(stop, stream));
            download();
            float ms = 0;
            CUDA(cudaEventElapsedTime(&ms, start, stop));
            compute[i] = ms * 1e-3;
            verify(host_output, expected, "compute", i);
            poison();
            const auto before = std::chrono::steady_clock::now();
            inclusive();
            end_to_end[i] = std::chrono::duration<double>(std::chrono::steady_clock::now() - before).count();
            verify(host_output, expected, "transfer/launch", i);
            if (!std::isfinite(compute[i]) || compute[i] <= 0 ||
                !std::isfinite(end_to_end[i]) || end_to_end[i] <= 0)
                throw std::runtime_error("Invalid CUDA timing interval");
        }
        const std::string actual = hex_bytes(host_output[0]);
        CUDA(cudaEventDestroy(stop));
        CUDA(cudaEventDestroy(start));
        CUDA(cudaStreamDestroy(stream));
        CUDA(cudaFree(device_output));
        CUDA(cudaFree(device_input));
        CUDA(cudaFreeHost(host_output));
        CUDA(cudaFreeHost(host_input));
        std::cout << std::setprecision(12)
                  << "{\"device\":{\"uuid\":\"" << uuid << "\",\"name\":\"" << name
                  << "\",\"capability\":\"7.0\",\"runtime_version\":" << runtime
                  << ",\"driver_version\":" << driver << "},\"output_hex\":\"" << actual
                  << "\",\"workloads_per_batch\":" << batch << ",\"warmup_batches\":" << warmups
                  << ",\"timed_batches_per_interval\":" << samples << ",\"input_bytes_per_batch\":" << input_bytes
                  << ",\"output_bytes_per_batch\":" << output_bytes
                  << ",\"verified_workloads\":" << batch * (1 + warmups + 2 * samples);
        print_intervals("compute_only", compute);
        print_intervals("h2d_launch_d2h", end_to_end);
        std::cout << "}\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
