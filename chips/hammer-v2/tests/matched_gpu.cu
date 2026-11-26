#include <cuda/atomic>
#include <cuda_runtime.h>

#include <array>
#include <cassert>
#include <chrono>
#include <cstring>
#include <iomanip>
#include <iostream>
#include <limits>
#include <sstream>
#include <stdexcept>
#include <string>

using Word = unsigned long long;
using Clock = std::chrono::steady_clock;
constexpr unsigned max_size = 128;
constexpr unsigned repetitions = 9;

struct Output {
    Word low, high;
};
static_assert(sizeof(Word) == 8 && sizeof(Output) == 16);

struct Request {
    unsigned kind, size;
    Output expected;
};

__global__ void workload(unsigned kind, unsigned n, Word* scratch, Output* output) {
    Output result{0, 0};
    switch (kind) {
    case 0:
        result.low = 1;
        for (Word i = 1; i <= n; ++i) result.low = (result.low << 1) ^ i;
        break;
    case 1:
        result.low = 9;
        for (Word i = 1; i <= n; ++i) result.low = (result.low * 7) / 3 + i;
        break;
    case 2: {
        volatile Word* source = scratch;
        volatile Word* destination = scratch + max_size;
        for (Word i = 0; i < n; ++i) source[i] = 7 + 13*i;
        for (unsigned i = 0; i < n; ++i) destination[i] = source[i];
        for (unsigned i = 0; i < n; ++i) result.low += destination[i];
        break;
    }
    case 3: {
        volatile Word* next = scratch;
        for (unsigned i = 0; i < n; ++i) next[i] = (i + 5) % n;
        Word node = 0;
        for (unsigned i = 0; i < 2*n + 3; ++i) {
            node = next[node];
            result.low += node;
        }
        break;
    }
    case 4: {
        cuda::atomic_ref<Word, cuda::thread_scope_device> shared(scratch[0]);
        shared.store(0);
        for (unsigned i = 0; i < n; ++i) {
            Word before = shared.load();
            Word stale = before ^ 1;
            const Word desired = before + 1;
            result.high += !shared.compare_exchange_strong(stale, desired);
            const bool committed = shared.compare_exchange_strong(before, desired);
            assert(committed && "uncontended conditional update failed");
        }
        result.low = shared.load();
        break;
    }
    }
    *output = result;
}

void check(cudaError_t status, const char* operation) {
    if (status != cudaSuccess)
        throw std::runtime_error(std::string(operation) + ": " + cudaGetErrorString(status));
}

std::string uuid_string(const cudaUUID_t& uuid) {
    std::ostringstream text;
    text << "GPU-" << std::hex << std::setfill('0');
    for (unsigned i = 0; i < sizeof(uuid.bytes); ++i) {
        if (i == 4 || i == 6 || i == 8 || i == 10) text << '-';
        text << std::setw(2) << static_cast<unsigned>(static_cast<unsigned char>(uuid.bytes[i]));
    }
    return text.str();
}

auto elapsed_ns(Clock::time_point begin) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - begin).count();
}

void sample(const Request& request, unsigned index, unsigned repetition,
            Word* scratch, Output* device_output, cudaEvent_t start, cudaEvent_t stop) {
    Output actual;
    const auto begin = Clock::now();
    check(cudaEventRecord(start), "record start event");
    workload<<<1, 1>>>(request.kind, request.size, scratch, device_output);
    check(cudaGetLastError(), "launch workload");
    check(cudaEventRecord(stop), "record stop event");
    const auto submitted = elapsed_ns(begin);
    check(cudaEventSynchronize(stop), "synchronize workload");
    const auto completed = elapsed_ns(begin);
    check(cudaMemcpy(&actual, device_output, sizeof(actual), cudaMemcpyDeviceToHost), "read output");
    const auto end = elapsed_ns(begin);

    if (std::memcmp(&actual, &request.expected, sizeof(actual)) != 0) {
        std::ostringstream error;
        error << "case " << index << " (kind " << request.kind << ", size " << request.size
              << "), sample " << repetition << ": got (" << actual.low << ", " << actual.high
              << "), expected (" << request.expected.low << ", " << request.expected.high << ')';
        throw std::runtime_error(error.str());
    }
    float device_ms;
    check(cudaEventElapsedTime(&device_ms, start, stop), "read device timing");
    std::cout << "sample " << index << ' ' << request.kind << ' ' << request.size << ' '
              << repetition << ' ' << actual.low << ' ' << actual.high << ' '
              << std::setprecision(std::numeric_limits<float>::max_digits10) << device_ms << ' '
              << submitted << ' ' << completed - submitted << ' ' << end - completed << ' '
              << end << '\n';
}

int main(int argc, char** argv) {
    try {
        if (argc != 2) throw std::invalid_argument("expected leased GPU UUID argument");
        std::array<Request, 7> requests;
        for (auto& request : requests) {
            if (!(std::cin >> request.kind >> request.size >> request.expected.low >> request.expected.high)
                || request.kind > 4 || request.size == 0 || request.size > max_size)
                throw std::invalid_argument("missing or malformed CUDA workload request");
        }
        if (std::cin >> std::ws && !std::cin.eof())
            throw std::invalid_argument("unexpected extra CUDA workload requests");

        const auto setup_begin = Clock::now();
        int count, runtime_version, driver_api_version;
        check(cudaGetDeviceCount(&count), "enumerate visible CUDA devices");
        if (count != 1) throw std::runtime_error("expected exactly one visible CUDA device");
        cudaDeviceProp properties{};
        check(cudaGetDeviceProperties(&properties, 0), "identify visible CUDA device");
        const std::string uuid = uuid_string(properties.uuid);
        if (uuid != argv[1])
            throw std::runtime_error("visible GPU UUID " + uuid + " does not match lease " + argv[1]);
        if (properties.major != 7 || properties.minor != 0)
            throw std::runtime_error("leased GPU does not support sm_70");
        check(cudaSetDevice(0), "select leased device");
        check(cudaRuntimeGetVersion(&runtime_version), "identify CUDA runtime");
        check(cudaDriverGetVersion(&driver_api_version), "identify CUDA driver API");
        Word* scratch;
        Output* device_output;
        cudaEvent_t start, stop;
        check(cudaMalloc(&scratch, 2 * max_size * sizeof(Word)), "allocate workload scratch");
        check(cudaMalloc(&device_output, sizeof(Output)), "allocate workload output");
        check(cudaEventCreate(&start), "create start event");
        check(cudaEventCreate(&stop), "create stop event");
        const auto setup_ns = elapsed_ns(setup_begin);
        std::cout << "gpu " << uuid << ' ' << properties.major << ' ' << properties.minor << ' '
                  << runtime_version << ' ' << driver_api_version << ' ' << setup_ns << ' '
                  << properties.name << '\n';

        // All seven warm-ups must match before any measured sample is taken.
        for (unsigned i = 0; i < requests.size(); ++i)
            sample(requests[i], i, 0, scratch, device_output, start, stop);
        for (unsigned i = 0; i < requests.size(); ++i)
            for (unsigned rep = 1; rep <= repetitions; ++rep)
                sample(requests[i], i, rep, scratch, device_output, start, stop);

        check(cudaEventDestroy(stop), "destroy stop event");
        check(cudaEventDestroy(start), "destroy start event");
        check(cudaFree(device_output), "free workload output");
        check(cudaFree(scratch), "free workload scratch");
    } catch (const std::exception& error) {
        std::cerr << "Matched GPU: " << error.what() << '\n';
        return 1;
    }
}
