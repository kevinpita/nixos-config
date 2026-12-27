#include <ggml-backend.h>
#include <pulse/error.h>
#include <pulse/simple.h>
#include <whisper.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <csignal>
#include <cstdio>
#include <future>
#include <memory>
#include <numeric>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace {
constexpr int rate = WHISPER_SAMPLE_RATE;
constexpr int frame = rate / 50; // 20 ms
std::atomic<bool> finishing{false};
static_assert(decltype(finishing)::is_always_lock_free);

// Cut in the quietest 200 ms near the end. Keep at least a second for the next phrase.
size_t split_point(const std::vector<float> &audio) {
    constexpr int width = rate / 5;
    if (audio.size() <= static_cast<size_t>(rate)) {
        return audio.size();
    }
    const size_t fallback = audio.size() - rate;
    size_t cut = fallback;
    float quietest = INFINITY;
    const size_t start_pos = audio.size() > static_cast<size_t>(4 * rate) ? audio.size() - 4 * rate : 0;
    for (size_t i = start_pos; i + width <= fallback; i += frame) {
        const float *start = audio.data() + i;
        float energy = std::inner_product(start, start + width, start, 0.0f);
        if (std::isfinite(energy) && energy < quietest) {
            quietest = energy;
            cut = i + width / 2;
        }
    }
    return cut;
}

std::string transcribe(whisper_context *ctx, whisper_full_params params, const float *samples, size_t count) {
    if (std::none_of(samples, samples + count, [](float s) { return std::abs(s) > 0.0001f; })) {
        return {};
    }
    if (whisper_full(ctx, params, samples, count) != 0) {
        throw std::runtime_error("Whisper could not transcribe the audio");
    }
    std::string text;
    for (int i = 0; i < whisper_full_n_segments(ctx); ++i) {
        text += whisper_full_get_segment_text(ctx, i);
        text += '\n';
    }
    return text;
}
} // namespace

int main(int argc, char **argv) try {
    if (argc != 5) {
        throw std::runtime_error("Expected model, language, threads and audio source");
    }
    std::signal(SIGUSR1, [](int) { finishing.store(true); });
    auto params = whisper_full_default_params(WHISPER_SAMPLING_BEAM_SEARCH);
    params.greedy = whisper_full_default_params(WHISPER_SAMPLING_GREEDY).greedy;
    params.language = argv[2];
    params.n_threads = std::stoi(argv[3]);
    params.no_timestamps = true;
    params.print_progress = false;
    if (params.n_threads <= 0 || (std::string_view(argv[2]) != "auto" && whisper_lang_id(argv[2]) < 0)) {
        throw std::runtime_error("Invalid thread count or language");
    }

    const char *source = std::string_view(argv[4]) == "default" ? nullptr : argv[4];
    const pa_sample_spec spec{PA_SAMPLE_FLOAT32NE, rate, 1};
    const pa_buffer_attr buffer{UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX, frame * sizeof(float)};
    int error;
    std::unique_ptr<pa_simple, decltype(&pa_simple_free)> mic(
        pa_simple_new(nullptr, "Dictation", PA_STREAM_RECORD, source, "Speech", &spec, nullptr, &buffer, &error),
        pa_simple_free);
    if (!mic) {
        throw std::runtime_error(pa_strerror(error));
    }

    ggml_backend_load_all();
    std::unique_ptr<whisper_context, decltype(&whisper_free)> ctx(
        whisper_init_from_file_with_params(argv[1], whisper_context_default_params()), whisper_free);
    if (!ctx) {
        throw std::runtime_error("Whisper could not load the model");
    }

    std::vector<float> audio, batch;
    std::future<std::string> pending;
    std::string text;
    while (!finishing.load()) {
        float samples[frame];
        if (pa_simple_read(mic.get(), samples, sizeof(samples), &error) < 0) {
            throw std::runtime_error(pa_strerror(error));
        }
        audio.insert(audio.end(), samples, samples + frame);
        if (audio.size() < 10 * rate ||
            (pending.valid() && pending.wait_for(std::chrono::seconds(0)) != std::future_status::ready)) {
            continue;
        }
        // Only one inference may use the context. Keep recording while it runs.
        if (pending.valid()) {
            text += pending.get();
        }
        size_t cut = split_point(audio);
        batch.swap(audio);
        audio.assign(batch.begin() + cut, batch.end());
        pending = std::async(std::launch::async, transcribe, ctx.get(), params, batch.data(), cut);
    }
    mic.reset();
    if (pending.valid()) {
        text += pending.get();
    }
    if (!audio.empty()) {
        text += transcribe(ctx.get(), params, audio.data(), audio.size());
    }
    std::fputs(text.c_str(), stdout);
    return 0;
} catch (const std::exception &error) {
    std::fprintf(stderr, "dictate-stream: %s\n", error.what());
    return 1;
}
