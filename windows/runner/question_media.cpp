#include "question_media.h"

#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <propvarutil.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <optional>
#include <thread>
#include <vector>

namespace {

using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
using Result = flutter::MethodResult<Value>;
constexpr int kRate = 16000;
constexpr DWORD kAudio = static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);
constexpr DWORD kVideo = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);

ComPtr<IMFSourceReader> OpenTrack(const std::filesystem::path& path,
                                 DWORD stream, const GUID& major,
                                 const GUID& subtype) {
  ComPtr<IMFAttributes> attributes;
  ComPtr<IMFSourceReader> reader;
  ComPtr<IMFMediaType> format;
  if (FAILED(MFCreateAttributes(&attributes, 2)) ||
      (stream == kVideo &&
       FAILED(attributes->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING,
                                    TRUE))) ||
      FAILED(MFCreateSourceReaderFromURL(path.c_str(), attributes.Get(),
                                         &reader)) ||
      FAILED(reader->SetStreamSelection(
          static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE)) ||
      FAILED(reader->SetStreamSelection(stream, TRUE)) ||
      FAILED(MFCreateMediaType(&format)) ||
      FAILED(format->SetGUID(MF_MT_MAJOR_TYPE, major)) ||
      FAILED(format->SetGUID(MF_MT_SUBTYPE, subtype)) ||
      (stream == kAudio &&
       FAILED(format->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16))) ||
      FAILED(reader->SetCurrentMediaType(stream, nullptr, format.Get()))) {
    return nullptr;
  }
  return reader;
}

bool DecodeAudio(const std::filesystem::path& path,
                 const std::filesystem::path& target,
                 const std::atomic_bool& stop) {
  auto reader = OpenTrack(path, kAudio, MFMediaType_Audio, MFAudioFormat_PCM);
  if (!reader) return false;
  UINT32 channels = 0;
  UINT32 rate = 0;
  auto update_format = [&]() {
    ComPtr<IMFMediaType> format;
    UINT32 bits = 0;
    return SUCCEEDED(reader->GetCurrentMediaType(kAudio, &format)) &&
           SUCCEEDED(format->GetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, &bits)) &&
           bits == 16 &&
           SUCCEEDED(format->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &channels)) &&
           channels >= 1 && channels <= 16 &&
           SUCCEEDED(format->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &rate)) &&
           rate >= 4000 && rate <= 192000;
  };
  if (!update_format()) return false;
  std::ofstream output(target, std::ios::binary);
  int phase = 0;
  int sum = 0;
  int count = 0;
  int total = 0;
  for (int empty = 0; !stop && empty < 1000;) {
    DWORD flags = 0;
    ComPtr<IMFSample> sample;
    if (FAILED(reader->ReadSample(kAudio, 0, nullptr, &flags, nullptr, &sample)) ||
        (flags & MF_SOURCE_READERF_ERROR)) return false;
    if (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) {
      if (!update_format()) return false;
      phase = sum = count = 0;
    }
    if (sample) {
      ComPtr<IMFMediaBuffer> buffer;
      BYTE* data = nullptr;
      DWORD length = 0;
      if (FAILED(sample->ConvertToContiguousBuffer(&buffer)) ||
          FAILED(buffer->Lock(&data, nullptr, &length))) return false;
      const auto* pcm = reinterpret_cast<const int16_t*>(data);
      std::vector<int16_t> mixed;
      for (size_t offset = 0; offset + channels <= length / 2;
           offset += channels) {
        int value = 0;
        for (size_t channel = 0; channel < channels; ++channel) {
          value += pcm[offset + channel];
        }
        sum += value / static_cast<int>(channels);
        ++count;
        phase += kRate;
        if (phase < static_cast<int>(rate)) continue;
        do {
          mixed.push_back(static_cast<int16_t>(sum / count));
          phase -= static_cast<int>(rate);
        } while (phase >= static_cast<int>(rate));
        sum = count = 0;
      }
      buffer->Unlock();
      output.write(reinterpret_cast<const char*>(mixed.data()),
                   static_cast<std::streamsize>(mixed.size() * 2));
      total += static_cast<int>(mixed.size());
      if (!output || total > kRate * 1200) return false;
      empty = 0;
    } else {
      ++empty;
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) return total > 0;
  }
  return false;
}

bool SaveFrame(IMFSourceReader* reader, IMFSample* sample,
               IWICImagingFactory* factory,
               const std::filesystem::path& path) {
  ComPtr<IMFMediaType> format;
  UINT32 width = 0;
  UINT32 height = 0;
  if (FAILED(reader->GetCurrentMediaType(kVideo, &format)) ||
      FAILED(MFGetAttributeSize(format.Get(), MF_MT_FRAME_SIZE, &width, &height)) ||
      !width || !height || static_cast<uint64_t>(width) * height > 16000000) {
    return false;
  }
  ComPtr<IMFMediaBuffer> buffer;
  if (FAILED(sample->ConvertToContiguousBuffer(&buffer))) return false;
  const double scale = std::min(1.0, 1280.0 / std::max(width, height));
  const UINT scaled_width = std::max(1u, static_cast<UINT>(width * scale));
  const UINT scaled_height = std::max(1u, static_cast<UINT>(height * scale));
  std::vector<BYTE> pixels(scaled_width * scaled_height * 3);
  BYTE* top = nullptr;
  LONG stride = 0;
  DWORD length = 0;
  ComPtr<IMF2DBuffer> surface;
  const bool two_dimensional = SUCCEEDED(buffer.As(&surface)) &&
                               SUCCEEDED(surface->Lock2D(&top, &stride));
  if (!two_dimensional) {
    if (FAILED(buffer->Lock(&top, nullptr, &length))) return false;
    UINT32 value = 0;
    stride = SUCCEEDED(format->GetUINT32(MF_MT_DEFAULT_STRIDE, &value))
                 ? static_cast<LONG>(value)
                 : static_cast<LONG>(width * 4);
    if (std::abs(static_cast<int64_t>(stride)) < width * 4 ||
        std::abs(static_cast<int64_t>(stride)) * height > length) {
      buffer->Unlock();
      return false;
    }
    if (stride < 0) top -= static_cast<int64_t>(stride) * (height - 1);
  }
  for (UINT row = 0; row < scaled_height; ++row) {
    const BYTE* source = top + static_cast<int64_t>(row * height / scaled_height) * stride;
    for (UINT column = 0; column < scaled_width; ++column) {
      const size_t input = column * width / scaled_width * 4;
      const size_t output = (static_cast<size_t>(row) * scaled_width + column) * 3;
      std::copy_n(source + input, 3, pixels.data() + output);
    }
  }
  if (two_dimensional) surface->Unlock2D();
  else buffer->Unlock();

  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  WICPixelFormatGUID pixel_format = GUID_WICPixelFormat24bppBGR;
  return SUCCEEDED(factory->CreateStream(&stream)) &&
         SUCCEEDED(stream->InitializeFromFilename(path.c_str(), GENERIC_WRITE)) &&
         SUCCEEDED(factory->CreateEncoder(GUID_ContainerFormatJpeg, nullptr,
                                           &encoder)) &&
         SUCCEEDED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) &&
         SUCCEEDED(encoder->CreateNewFrame(&frame, nullptr)) &&
         SUCCEEDED(frame->Initialize(nullptr)) &&
         SUCCEEDED(frame->SetSize(scaled_width, scaled_height)) &&
         SUCCEEDED(frame->SetPixelFormat(&pixel_format)) &&
         pixel_format == GUID_WICPixelFormat24bppBGR &&
         SUCCEEDED(frame->WritePixels(scaled_height, scaled_width * 3,
                                      static_cast<UINT>(pixels.size()), pixels.data())) &&
         SUCCEEDED(frame->Commit()) && SUCCEEDED(encoder->Commit());
}

flutter::EncodableList DecodeFrames(const std::filesystem::path& path,
                                    const std::filesystem::path& directory,
                                    const int64_t duration_hint,
                                    const std::atomic_bool& stop) {
  auto reader = OpenTrack(path, kVideo, MFMediaType_Video, MFVideoFormat_RGB32);
  if (!reader) return {};
  ComPtr<IWICImagingFactory> factory;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&factory)))) return {};
  PROPVARIANT info;
  PropVariantInit(&info);
  const HRESULT status = reader->GetPresentationAttribute(
      static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE), MF_PD_DURATION, &info);
  const int64_t duration = SUCCEEDED(status) && info.vt == VT_UI8 &&
                                   info.uhVal.QuadPart > 0
                               ? static_cast<int64_t>(info.uhVal.QuadPart)
                               : duration_hint * 10000;
  PropVariantClear(&info);
  const auto positions = duration <= 0
      ? std::vector<int>{0}
      : duration < 30000000 ? std::vector<int>{50}
                           : std::vector<int>{8, 36, 64, 92};
  flutter::EncodableList times;
  for (const int percentage : positions) {
    if (stop) break;
    const int64_t offset = duration / 100 * percentage;
    if (offset > 0) {
      PROPVARIANT position;
      InitPropVariantFromInt64(offset, &position);
      const HRESULT seek = reader->SetCurrentPosition(GUID_NULL, position);
      PropVariantClear(&position);
      if (FAILED(seek)) continue;
    }
    for (int index = 0; index < 600 && !stop; ++index) {
      DWORD flags = 0;
      int64_t timestamp = 0;
      ComPtr<IMFSample> sample;
      if (FAILED(reader->ReadSample(kVideo, 0, nullptr, &flags, &timestamp, &sample)) ||
          flags & (MF_SOURCE_READERF_ERROR | MF_SOURCE_READERF_ENDOFSTREAM)) {
        break;
      }
      if (!sample || timestamp < offset - 350000) continue;
      const auto file = directory / ("frame-" + std::to_string(times.size()) + ".jpg");
      if (SaveFrame(reader.Get(), sample.Get(), factory.Get(), file)) {
        times.emplace_back(timestamp / 10000);
      }
      break;
    }
  }
  return times;
}

std::optional<std::string> GetString(const flutter::EncodableMap& args,
                                     const char* key) {
  const auto entry = args.find(Value(key));
  if (entry == args.end()) return std::nullopt;
  const auto* text = std::get_if<std::string>(&entry->second);
  return text ? std::optional<std::string>(*text) : std::nullopt;
}

bool GetBool(const flutter::EncodableMap& args, const char* key) {
  const auto entry = args.find(Value(key));
  return entry != args.end() && std::holds_alternative<bool>(entry->second) &&
         std::get<bool>(entry->second);
}

int64_t GetDuration(const flutter::EncodableMap& args) {
  const auto entry = args.find(Value("durationMs"));
  if (entry == args.end()) return 0;
  int64_t millis = 0;
  if (const auto* narrow = std::get_if<int32_t>(&entry->second)) millis = *narrow;
  if (const auto* wide = std::get_if<int64_t>(&entry->second)) millis = *wide;
  return millis > 0 && millis <= 86400000 ? millis : 0;
}

}

struct QuestionMediaJobs::State {
  struct Job {
    std::atomic_bool stop = false;
    std::unique_ptr<Result> result;
    std::optional<Value> response;
  };
  std::mutex lock;
  HWND window = nullptr;
  std::map<std::string, std::shared_ptr<Job>> jobs;
};

QuestionMediaJobs::QuestionMediaJobs(HWND window,
                                     flutter::BinaryMessenger* messenger)
    : state_(std::make_shared<State>()) {
  state_->window = window;
  flutter::MethodChannel<Value> channel(
      messenger, "study_alarm/question_media",
      &flutter::StandardMethodCodec::GetInstance());
  const std::weak_ptr<State> state = state_;
  channel.SetMethodCallHandler([state](const auto& call, auto result) {
    const auto live = state.lock();
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!live || !args) {
      result->Error("ARGUMENT", "Invalid local media job");
      return;
    }
    const auto id = GetString(*args, "id");
    std::lock_guard<std::mutex> guard(live->lock);
    if (call.method_name() == "cancel") {
      if (id && live->jobs.count(*id)) live->jobs[*id]->stop = true;
      result->Success();
      return;
    }
    if (call.method_name() != "decode") {
      result->NotImplemented();
      return;
    }
    const auto path = GetString(*args, "path");
    const auto directory = GetString(*args, "directory");
    if (!id || !path || !directory || live->jobs.count(*id)) {
      result->Error("ARGUMENT", "Invalid local media job");
      return;
    }
    const auto job = std::make_shared<State::Job>();
    job->result = std::move(result);
    live->jobs.emplace(*id, job);
    const bool audio = GetBool(*args, "audio");
    const bool frames = GetBool(*args, "frames");
    const auto duration = GetDuration(*args);
    std::thread([live, job, path = *path, directory = *directory, audio, frames, duration]() {
      bool has_audio = false;
      flutter::EncodableList times;
      if (SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {
        if (SUCCEEDED(MFStartup(MF_VERSION))) {
          try {
            const auto input = std::filesystem::u8path(path);
            const auto target = std::filesystem::u8path(directory);
            if (audio && !job->stop) {
              has_audio = DecodeAudio(input, target / "audio.pcm", job->stop);
            }
            if (frames && !job->stop) {
              times = DecodeFrames(input, target, duration, job->stop);
            }
          } catch (...) {
          }
          MFShutdown();
        }
        CoUninitialize();
      }
      std::lock_guard<std::mutex> complete(live->lock);
      if (!live->window) return;
      job->response = Value(flutter::EncodableMap{
          {Value("audio"), Value(has_audio)}, {Value("times"), Value(times)},
      });
      PostMessage(live->window, kDecoded, 0, 0);
    }).detach();
  });
}

QuestionMediaJobs::~QuestionMediaJobs() {
  std::lock_guard<std::mutex> guard(state_->lock);
  state_->window = nullptr;
  for (const auto& entry : state_->jobs) entry.second->stop = true;
  state_->jobs.clear();
}

void QuestionMediaJobs::Complete() {
  std::vector<std::shared_ptr<State::Job>> done;
  {
    std::lock_guard<std::mutex> guard(state_->lock);
    for (auto entry = state_->jobs.begin(); entry != state_->jobs.end();) {
      if (entry->second->response) {
        done.push_back(entry->second);
        entry = state_->jobs.erase(entry);
      } else {
        ++entry;
      }
    }
  }
  for (const auto& job : done) job->result->Success(*job->response);
}
