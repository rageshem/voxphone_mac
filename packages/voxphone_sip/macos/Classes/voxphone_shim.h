// Small replacements for the Flutter C++ wrapper types (which exist on Windows only), so that the shared
// SIP engine code (voxphone_sip_core.cpp, ported from the Windows plugin) compiles unchanged on macOS.
#ifndef VOXPHONE_SHIM_H_
#define VOXPHONE_SHIM_H_

#include <chrono>
#include <cstdint>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace flutter {

class EncodableValue;
using EncodableList = std::vector<EncodableValue>;
using EncodableMap = std::map<EncodableValue, EncodableValue>;

// Same alternatives as the Flutter standard message codec (the ones VOXPHONE uses).
class EncodableValue
    : public std::variant<std::monostate, bool, int32_t, int64_t, double, std::string, std::vector<uint8_t>,
                          EncodableList, EncodableMap> {
 public:
  using variant::variant;
  bool operator<(const EncodableValue &o) const {
    return static_cast<const variant &>(*this) < static_cast<const variant &>(o);
  }
};

template <typename T>
class MethodCall {
 public:
  MethodCall(std::string name, const T *args) : name_(std::move(name)), args_(args) {}
  const std::string &method_name() const { return name_; }
  const T *arguments() const { return args_; }

 private:
  std::string name_;
  const T *args_;
};

template <typename T>
class MethodResult {
 public:
  virtual ~MethodResult() = default;
  void Success() { OnSuccess(nullptr); }
  void Success(const T &v) { OnSuccess(&v); }
  void Error(const std::string &code, const std::string &msg) { OnError(code, msg, nullptr); }
  void Error(const std::string &code, const std::string &msg, const T &details) { OnError(code, msg, &details); }
  void NotImplemented() { OnNotImplemented(); }

 protected:
  virtual void OnSuccess(const T *v) = 0;
  virtual void OnError(const std::string &code, const std::string &msg, const T *details) = 0;
  virtual void OnNotImplemented() = 0;
};

}  // namespace flutter

namespace voxphone_sip {

class SipCore;

class VoxphoneSipPlugin {
 public:
  VoxphoneSipPlugin();
  ~VoxphoneSipPlugin();
  VoxphoneSipPlugin(const VoxphoneSipPlugin &) = delete;
  VoxphoneSipPlugin &operator=(const VoxphoneSipPlugin &) = delete;

  void HandleMethodCall(const flutter::MethodCall<flutter::EncodableValue> &call,
                        std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

 private:
  std::unique_ptr<SipCore> core_;
};

}  // namespace voxphone_sip

// Implemented in VoxphoneSipMacPlugin.mm (Cocoa / CoreAudio).
std::string voxphone_audio_signature();
bool voxphone_ring_start(const std::string &path, std::string *error);
void voxphone_ring_stop();

inline uint64_t voxphone_tick_ms() {
  return static_cast<uint64_t>(
      std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count());
}

#endif  // VOXPHONE_SHIM_H_
