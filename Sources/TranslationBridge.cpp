#include "TranslationBridge.h"
#include <ctranslate2/translator.h>
#include <sentencepiece_processor.h>
#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
struct Engine {
  sentencepiece::SentencePieceProcessor source, target;
  std::unique_ptr<ctranslate2::Translator> translator;
  explicit Engine(const std::string &directory) {
    auto status = source.Load(directory + "/source.spm");
    if (!status.ok()) throw std::runtime_error(status.ToString());
    status = target.Load(directory + "/target.spm");
    if (!status.ok()) throw std::runtime_error(status.ToString());
    ctranslate2::ReplicaPoolConfig config;
    config.num_threads_per_replica = 4;
    config.max_queued_batches = 1;
    translator = std::make_unique<ctranslate2::Translator>(
        directory, ctranslate2::Device::CPU, ctranslate2::ComputeType::DEFAULT,
        std::vector<int>{0}, false, config);
  }
  std::string translate(const std::string &text) {
    std::vector<std::string> tokens;
    auto status = source.Encode(text, &tokens);
    if (!status.ok()) throw std::runtime_error(status.ToString());
    // Bound memory and latency for an accidentally selected page of text.
    if (tokens.size() > 512) tokens.resize(512);
    ctranslate2::TranslationOptions options;
    options.beam_size = 2;
    options.max_input_length = 513;
    options.max_decoding_length = 512;
    options.repetition_penalty = 1.05;
    auto results = translator->translate_batch({tokens}, options);
    std::string output;
    status = target.Decode(results.at(0).hypotheses.at(0), &output);
    if (!status.ok()) throw std::runtime_error(status.ToString());
    return output;
  }
};
void set_error(char **error, const char *message) {
  if (error) *error = strdup(message);
}
}

void *ducky_engine_create(const char *directory, char **error) {
  if (error) *error = nullptr;
  try { return new Engine(directory); }
  catch (const std::exception &exception) { set_error(error, exception.what()); return nullptr; }
}
char *ducky_engine_translate(void *engine, const char *source, char **error) {
  if (error) *error = nullptr;
  try {
    if (!engine || !source) throw std::runtime_error("The local translator is unavailable.");
    return strdup(static_cast<Engine *>(engine)->translate(source).c_str());
  } catch (const std::exception &exception) { set_error(error, exception.what()); return nullptr; }
}
void ducky_engine_destroy(void *engine) { delete static_cast<Engine *>(engine); }
void ducky_string_free(char *value) { free(value); }
