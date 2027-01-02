// Thru3D-Portrait.exe MODEL: one photograph of a person in, its fine depth out. The model is the one the headsets
// download (native/rvm/portrait_detail.h), in MNN's own format, so it runs in MNN here as well. It is a program of its
// own because it is needed once per picture and holds several hundred megabytes while it works.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#undef near
#undef far
#include <MNN/Interpreter.hpp>
#include <MNN/Tensor.hpp>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <vector>
#include "pipe.h"

static constexpr int SIDE = 512, PIXELS = SIDE * SIDE;

static void require(bool valid) { if (!valid) throw std::runtime_error("portrait"); }

// rgb: the whole upright photograph, stretched to a square. The answer is padded to its real shape, w by h in the middle.
static std::vector<float> predict(const std::vector<char>& graph, const std::vector<uint8_t>& rgb, int w, int h) {
    std::unique_ptr<MNN::Interpreter, decltype(&MNN::Interpreter::destroy)> net(
        MNN::Interpreter::createFromBuffer(graph.data(), graph.size()), MNN::Interpreter::destroy);
    require(net != nullptr);
    MNN::ScheduleConfig config;
    config.type = MNN_FORWARD_CPU;
    config.numThread = 4;
    MNN::BackendConfig backend;
    backend.precision = MNN::BackendConfig::Precision_High;
    config.backendConfig = &backend;
    auto* session = net->createSession(config);
    require(session != nullptr);
    net->releaseModel();
    auto* source = net->getSessionInput(session, nullptr);
    auto* found = net->getSessionOutput(session, nullptr);
    require(source && found && source->elementSize() == 3 * PIXELS && found->elementSize() == PIXELS);
    MNN::Tensor input(source, MNN::Tensor::CAFFE), depth(found, MNN::Tensor::CAFFE);
    // BGR from 0 to 1, the edge pixels repeated across the padding, as the model was trained.
    const auto coordinate = [](int k, int n) { return std::clamp(((k - (SIDE - n) / 2) + .5f) * SIDE / n - .5f, 0.f, float(SIDE - 1)); };
    for (int y = 0; y < SIDE; ++y) {
        const float fy = coordinate(y, h);
        const int y0 = int(fy), y1 = std::min(SIDE - 1, y0 + 1);
        for (int x = 0; x < SIDE; ++x) {
            const float fx = coordinate(x, w);
            const int x0 = int(fx), x1 = std::min(SIDE - 1, x0 + 1);
            for (int c = 0; c < 3; ++c) {
                const auto line = [&](int row) {
                    const float a = rgb[3 * (row * SIDE + x0) + 2 - c] / 255.f, b = rgb[3 * (row * SIDE + x1) + 2 - c] / 255.f;
                    return a + (b - a) * (fx - x0);
                };
                const float a = line(y0);
                input.host<float>()[c * PIXELS + y * SIDE + x] = a + (line(y1) - a) * (fy - y0);
            }
        }
    }
    require(source->copyFromHostTensor(&input) && net->runSession(session) == MNN::NO_ERROR && found->copyToHostTensor(&depth));
    std::vector<float> result(depth.host<float>(), depth.host<float>() + PIXELS);
    for (float value : result) require(std::isfinite(value));
    return result;
}

int wmain(int argc, wchar_t** argv) {
    HANDLE input = GetStdHandle(STD_INPUT_HANDLE), output = GetStdHandle(STD_OUTPUT_HANDLE), pipe;
    // The engine prints to stdout.
    if (!DuplicateHandle(GetCurrentProcess(), output, GetCurrentProcess(), &pipe, 0, FALSE, DUPLICATE_SAME_ACCESS)) return 1;
    FILE* sink = nullptr;
    freopen_s(&sink, "NUL", "w", stdout);
    freopen_s(&sink, "NUL", "w", stderr);
    SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL_PRIORITY_CLASS); // the headset's pictures come first
    uint32_t response[2] = {};
    try {
        uint32_t size[2];
        std::vector<uint8_t> rgb(PIXELS * 3);
        require(argc == 2 && transfer(input, size, sizeof(size), false) && std::max(size[0], size[1]) == SIDE && std::min(size[0], size[1]) >= 1);
        require(transfer(input, rgb.data(), DWORD(rgb.size()), false));
        std::ifstream file(argv[1], std::ios::binary | std::ios::ate);
        require(file.good());
        std::vector<char> graph(size_t(file.tellg()));
        file.seekg(0);
        require(bool(file.read(graph.data(), std::streamsize(graph.size()))));
        auto depth = predict(graph, rgb, int(size[0]), int(size[1]));
        response[0] = uint32_t(depth.size() * sizeof(float));
        response[1] = 1;
        return transfer(pipe, response, sizeof(response), true) && transfer(pipe, depth.data(), response[0], true) ? 0 : 1;
    } catch (...) {
        response[0] = response[1] = 0;
        transfer(pipe, response, sizeof(response), true);
        return 3;
    }
}
