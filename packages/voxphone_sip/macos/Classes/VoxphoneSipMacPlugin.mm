// Flutter (macOS) glue for the shared SIP engine: channel "voxphone/sip", ringtone playback, sound-device fingerprint.
#import "VoxphoneSipMacPlugin.h"

#import <AppKit/AppKit.h>
#import <CoreAudio/CoreAudio.h>

#include <sys/stat.h>

#include "voxphone_shim.h"

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

// ------------------------------------------------------------------------------------------- value conversion

static EncodableValue ToValue(id o) {
  if (!o || o == (id)[NSNull null]) return EncodableValue();
  if ([o isKindOfClass:[NSString class]]) return EncodableValue(std::string([(NSString *)o UTF8String] ?: ""));
  if ([o isKindOfClass:[NSNumber class]]) {
    NSNumber *n = (NSNumber *)o;
    if (CFGetTypeID((__bridge CFTypeRef)n) == CFBooleanGetTypeID()) return EncodableValue((bool)[n boolValue]);
    const char *t = [n objCType];
    if (strcmp(t, "d") == 0 || strcmp(t, "f") == 0) return EncodableValue([n doubleValue]);
    const long long v = [n longLongValue];
    if (v >= INT32_MIN && v <= INT32_MAX) return EncodableValue(static_cast<int32_t>(v));
    return EncodableValue(static_cast<int64_t>(v));
  }
  if ([o isKindOfClass:[NSArray class]]) {
    EncodableList l;
    for (id e in (NSArray *)o) l.push_back(ToValue(e));
    return EncodableValue(std::move(l));
  }
  if ([o isKindOfClass:[NSDictionary class]]) {
    EncodableMap m;
    [(NSDictionary *)o enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) { m[ToValue(k)] = ToValue(v); }];
    return EncodableValue(std::move(m));
  }
  return EncodableValue();
}

static id FromValue(const EncodableValue &v) {
  if (std::holds_alternative<std::monostate>(v)) return [NSNull null];
  if (auto *b = std::get_if<bool>(&v)) return [NSNumber numberWithBool:*b];
  if (auto *i = std::get_if<int32_t>(&v)) return [NSNumber numberWithInt:*i];
  if (auto *l = std::get_if<int64_t>(&v)) return [NSNumber numberWithLongLong:*l];
  if (auto *d = std::get_if<double>(&v)) return [NSNumber numberWithDouble:*d];
  if (auto *s = std::get_if<std::string>(&v)) return [NSString stringWithUTF8String:s->c_str()] ?: @"";
  if (auto *list = std::get_if<EncodableList>(&v)) {
    NSMutableArray *a = [NSMutableArray arrayWithCapacity:list->size()];
    for (const auto &e : *list) [a addObject:FromValue(e)];
    return a;
  }
  if (auto *map = std::get_if<EncodableMap>(&v)) {
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:map->size()];
    for (const auto &kv : *map) {
      id k = FromValue(kv.first);
      if (k && k != (id)[NSNull null]) d[k] = FromValue(kv.second);
    }
    return d;
  }
  return [NSNull null];
}

// ------------------------------------------------------------------------------------------- result bridge

class FlutterResultBridge : public flutter::MethodResult<EncodableValue> {
 public:
  explicit FlutterResultBridge(FlutterResult r) : r_(r) {}

 protected:
  void OnSuccess(const EncodableValue *v) override { r_(v ? FromValue(*v) : nil); }
  void OnError(const std::string &code, const std::string &msg, const EncodableValue *details) override {
    r_([FlutterError errorWithCode:[NSString stringWithUTF8String:code.c_str()]
                           message:[NSString stringWithUTF8String:msg.c_str()] ?: @"error"
                           details:details ? FromValue(*details) : nil]);
  }
  void OnNotImplemented() override { r_(FlutterMethodNotImplemented); }

 private:
  FlutterResult r_;
};

// ------------------------------------------------------------------------------------------- ringtone

static NSSound *gRing = nil;

bool voxphone_ring_start(const std::string &utf8, std::string *err) {
  auto fail = [&](const char *m) { *err = m; return false; };
  if (utf8.empty() || utf8.size() > 1024) return fail("Invalid ringtone path.");
  if (utf8[0] != '/') return fail("Use the full path of a ringtone file.");
  if (utf8.find("..") != std::string::npos) return fail("Invalid ringtone path.");
  NSString *path = [NSString stringWithUTF8String:utf8.c_str()];
  if (!path) return fail("Invalid ringtone path.");
  NSString *ext = [[path pathExtension] lowercaseString];
  if (![@[ @"wav", @"aif", @"aiff", @"mp3", @"m4a" ] containsObject:ext])
    return fail("The ringtone must be a .wav, .aiff, .mp3 or .m4a file.");
  struct stat st;
  if (stat(utf8.c_str(), &st) != 0 || !S_ISREG(st.st_mode)) return fail("The ringtone file was not found.");
  if (st.st_size == 0 || st.st_size > 25LL * 1024 * 1024) return fail("The ringtone file is empty or larger than 25 MB.");
  __block bool ok = false;
  void (^play)(void) = ^{
    [gRing stop];
    gRing = [[NSSound alloc] initWithContentsOfFile:path byReference:NO];
    gRing.loops = YES;
    ok = gRing != nil && [gRing play];
  };
  if ([NSThread isMainThread]) play(); else dispatch_sync(dispatch_get_main_queue(), play);
  if (!ok) return fail("macOS could not play this file.");
  return true;
}

void voxphone_ring_stop() {
  void (^stop)(void) = ^{ [gRing stop]; gRing = nil; };
  if ([NSThread isMainThread]) stop(); else dispatch_sync(dispatch_get_main_queue(), stop);
}

// ------------------------------------------------------------------------------------------- sound devices

static bool HasStreams(AudioDeviceID d, AudioObjectPropertyScope scope) {
  AudioObjectPropertyAddress a = {kAudioDevicePropertyStreams, scope, kAudioObjectPropertyElementMain};
  UInt32 size = 0;
  return AudioObjectGetPropertyDataSize(d, &a, 0, nullptr, &size) == noErr && size > 0;
}

// A cheap fingerprint of the sound devices (names only, nothing is opened): the app compares it every couple of
// seconds to notice a headset being plugged in or removed.
std::string voxphone_audio_signature() {
  std::string s;
  AudioObjectPropertyAddress a = {kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
  UInt32 size = 0;
  if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &a, 0, nullptr, &size) != noErr || size == 0) return s;
  std::vector<AudioDeviceID> ids(size / sizeof(AudioDeviceID));
  if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, nullptr, &size, ids.data()) != noErr) return s;
  for (AudioDeviceID d : ids) {
    CFStringRef name = nullptr;
    UInt32 sz = sizeof(name);
    AudioObjectPropertyAddress na = {kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    if (AudioObjectGetPropertyData(d, &na, 0, nullptr, &sz, &name) != noErr || !name) continue;
    std::string n([(__bridge NSString *)name UTF8String] ?: "");
    CFRelease(name);
    if (HasStreams(d, kAudioObjectPropertyScopeOutput)) s += "o:" + n + "\n";
    if (HasStreams(d, kAudioObjectPropertyScopeInput)) s += "i:" + n + "\n";
  }
  return s;
}

// ------------------------------------------------------------------------------------------- plugin

@implementation VoxphoneSipMacPlugin {
  std::unique_ptr<voxphone_sip::VoxphoneSipPlugin> _impl;
}

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  FlutterMethodChannel *ch = [FlutterMethodChannel methodChannelWithName:@"voxphone/sip"
                                                         binaryMessenger:[registrar messenger]];
  VoxphoneSipMacPlugin *inst = [[VoxphoneSipMacPlugin alloc] init];
  inst->_impl.reset(new voxphone_sip::VoxphoneSipPlugin());
  [registrar addMethodCallDelegate:inst channel:ch];
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  EncodableValue args = ToValue(call.arguments);
  flutter::MethodCall<EncodableValue> c(std::string([call.method UTF8String]), &args);
  _impl->HandleMethodCall(c, std::make_unique<FlutterResultBridge>(result));
}

@end
