// VOXPHONE native SIP engine for macOS (ported from the Windows plugin): PJSIP (pjsua2) behind the Flutter channel "voxphone/sip".
//
// Threading: PJSIP calls the callbacks below on its own threads. They only push small events into a
// mutex-protected queue; Dart collects them with the "poll" method. All other methods run on the
// Flutter platform thread, which is registered with PJSIP on first use.
//
// Security: SIP passwords exist only in the account configuration handed to PJSIP. They are never
// logged, never written to disk and never put into events. PJSIP's log level is kept low.

#include "voxphone_shim.h"

#include <pjsua2.hpp>

#include <set>
#include <algorithm>
#include <atomic>
#include <stdexcept>
#include <cctype>
#include <cstring>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <utility>
#include <vector>
#include <cstring>
#include <cstdint>

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace voxphone_sip {

namespace {

using Event = EncodableMap;

EncodableValue S(const std::string &s) { return EncodableValue(s); }
EncodableValue I(int v) { return EncodableValue(static_cast<int32_t>(v)); }
EncodableValue B(bool v) { return EncodableValue(v); }

const EncodableValue *Find(const EncodableMap &m, const char *k) {
  auto it = m.find(EncodableValue(std::string(k)));
  return it == m.end() ? nullptr : &it->second;
}
int GetInt(const EncodableMap &m, const char *k, int d = 0) {
  const auto *v = Find(m, k);
  if (!v) return d;
  if (const auto *i = std::get_if<int32_t>(v)) return *i;
  if (const auto *l = std::get_if<int64_t>(v)) return static_cast<int>(*l);
  return d;
}
std::string GetStr(const EncodableMap &m, const char *k, const std::string &d = "") {
  const auto *v = Find(m, k);
  if (!v) return d;
  if (const auto *s = std::get_if<std::string>(v)) return *s;
  return d;
}
bool GetBool(const EncodableMap &m, const char *k, bool d = false) {
  const auto *v = Find(m, k);
  if (!v) return d;
  if (const auto *b = std::get_if<bool>(v)) return *b;
  return d;
}

// Only characters that can appear in a plain SIP URI we built ourselves. Rejects anything that could
// add parameters, headers or extra URIs (space, ; ? < > " , control characters).
bool SafeUri(const std::string &u) {
  if (u.size() < 7 || u.size() > 300) return false;
  if (u.rfind("sip:", 0) != 0 && u.rfind("sips:", 0) != 0) return false;
  for (unsigned char c : u) {
    if (std::isalnum(c)) continue;
    if (std::string("*#+._-%@:[]").find(static_cast<char>(c)) != std::string::npos) continue;
    return false;
  }
  return true;
}

bool SafeHost(const std::string &h) {
  if (h.empty() || h.size() > 255) return false;
  for (unsigned char c : h) {
    if (std::isalnum(c) || c == '.' || c == '-' || c == ':' || c == '[' || c == ']') continue;
    return false;
  }
  return true;
}

bool SafeUser(const std::string &u) {
  if (u.empty() || u.size() > 64) return false;
  for (unsigned char c : u) {
    if (std::isalnum(c) || std::string("*#+._-").find(static_cast<char>(c)) != std::string::npos) continue;
    return false;
  }
  return true;
}

std::string CleanDisplay(const std::string &s) {
  std::string out;
  for (unsigned char c : s) {
    if (c < 0x20 || c == '"' || c == '\\' || c == '<' || c == '>') continue;
    out.push_back(static_cast<char>(c));
    if (out.size() >= 64) break;
  }
  return out;
}

std::string DisplayNameOf(const std::string &remoteUri) {
  auto a = remoteUri.find('"');
  if (a == std::string::npos) return "";
  auto b = remoteUri.find('"', a + 1);
  if (b == std::string::npos) return "";
  return CleanDisplay(remoteUri.substr(a + 1, b - a - 1));
}

std::string TransportParam(const std::string &t) {
  if (t == "tcp") return ";transport=tcp";
  if (t == "tls") return ";transport=tls";
  return "";
}

}  // namespace

class VAccount;
class VCall;

class SipCore {
 public:
  SipCore();
  ~SipCore();

  void Push(Event e) {
    std::lock_guard<std::mutex> g(mu_);
    if (queue_.size() > 2000) queue_.pop_front();
    queue_.push_back(std::move(e));
  }

  EncodableList Poll();
  void WatchMedia();

  void MarkDead(int callId) {
    std::lock_guard<std::mutex> g(mu_);
    dead_.emplace_back(callId, voxphone_tick_ms());
  }

  void RegisterThread() {
    if (!started_) return;
    auto &ep = pj::Endpoint::instance();
    if (!ep.libIsThreadRegistered()) ep.libRegisterThread("flutter-ui");
  }

  void Init(const EncodableMap &a);
  void Shutdown();
  int AddAccount(const EncodableMap &a);
  void RemoveAccount(int id);
  void SetRegistration(int id, bool on);
  int MakeCall(int accId, const std::string &uri);
  void SetConference(int a, int b, bool on);
  VCall *Call(int id);
  void PushEnded(int id, int code, const std::string &reason);
  void OnIncoming(VAccount *acc, int callId);
  EncodableList Codecs();
  void SetCodec(const std::string &id, int prio);
  EncodableList AudioDevices();
  void SetAudioDevices(int in, int out);
  void RefreshAudio();
  void KeyTone(const std::string &digit);
  void DialTone(bool on);
  EncodableMap AudioStatus();
  void EnsureAudio(bool force = false);

  std::atomic<bool> dnd{false};

  struct MediaWatch {
    unsigned pkt = 0;      // audio packets received so far
    uint64_t since = 0;   // when that number last changed
  };
  uint64_t lastWatch_ = 0;
  std::map<int, MediaWatch> watch_;

 private:
  int wantIn_ = -1, wantOut_ = -1;  // the user's choice (-1 = automatic)
  int curIn_ = -1, curOut_ = -1;    // what the sound device was really opened with
  std::unique_ptr<pj::ToneGenerator> dialTone_;  // steady 350+440 Hz tone while the dialer waits for the first digit
  std::unique_ptr<pj::ToneGenerator> keyTone_;  // short local feedback tone for keypad presses
  bool tlsOk_ = false;              // the TLS transport could be created (PJSIP built with an SSL backend)
  bool micOk_ = false;              // a microphone is open (false = listen only)
  bool started_ = false;
  std::unique_ptr<pj::Endpoint> ep_;
  std::mutex mu_;
  std::deque<Event> queue_;
  std::map<int, std::unique_ptr<VAccount>> accs_;
  std::map<int, std::unique_ptr<VCall>> calls_;
  std::vector<std::pair<int, uint64_t>> dead_;
  int nextAcc_ = 1;

  friend class VCall;
  friend class VAccount;
};

class VAccount : public pj::Account {
 public:
  VAccount(SipCore &core, int uid) : core_(core), uid_(uid) {}
  int uid() const { return uid_; }

  void onRegState(pj::OnRegStateParam &prm) override {
    std::string state = "failed";
    if (prm.code / 100 == 2) {
      state = getInfo().regIsActive ? "ok" : "off";
    }
    Event e;
    e[S("type")] = S("reg");
    e[S("acc")] = I(uid_);
    e[S("state")] = S(state);
    e[S("code")] = I(static_cast<int>(prm.code));
    e[S("reason")] = S(prm.reason);
    core_.Push(std::move(e));
  }

  void onIncomingCall(pj::OnIncomingCallParam &prm) override { core_.OnIncoming(this, prm.callId); }

 private:
  SipCore &core_;
  int uid_;
};

class VCall : public pj::Call {
 public:
  VCall(SipCore &core, pj::Account &acc, int id = PJSUA_INVALID_ID) : pj::Call(acc, id), core_(core) {}

  bool muted = false;
  std::set<int> confPeers;  // other calls this one is bridged to (conference: every member is bridged to every other)
  bool silent = false;  // rejected by Do Not Disturb: no events for the UI
  bool endedSent = false;  // the UI has been told that this call is over (WatchMedia repeats it if it was lost)
  std::unique_ptr<pj::ToneGenerator> tone;
  std::unique_ptr<pj::ToneGenerator> ringback;  // local "ringing" tone for the caller

  // The PBX only says "ringing" (180) and sends no sound, so the phone makes the ringback tone itself. It stops
  // as soon as the far end sends real early media (a 183 with audio) or the call is answered or ended.
  void StartRingback() {
    if (ringback) return;
    try {
      pj::CallInfo ci = getInfo();
      for (const auto &m : ci.media)
        if (m.type == PJMEDIA_TYPE_AUDIO && m.status == PJSUA_CALL_MEDIA_ACTIVE) return;
      auto &mgr = pj::Endpoint::instance().audDevManager();
      ringback.reset(new pj::ToneGenerator());
      ringback->createToneGenerator();
      pj::ToneDesc d;
      d.freq1 = 440;
      d.freq2 = 480;
      d.on_msec = 2000;
      d.off_msec = 4000;
      d.volume = 0;
      pj::ToneDescVector v;
      v.push_back(d);
      ringback->play(v, true);
      ringback->startTransmit(mgr.getPlaybackDevMedia());
    } catch (pj::Error &) {
      ringback.reset();
    }
  }
  void StopRingback() {
    if (!ringback) return;
    try { ringback->stop(); } catch (pj::Error &) {}
    ringback.reset();
  }

  void onCallState(pj::OnCallStateParam &) override {
    pj::CallInfo ci = getInfo();
    if (ci.state == PJSIP_INV_STATE_EARLY && ci.role == PJSIP_ROLE_UAC) StartRingback();
    if (ci.state == PJSIP_INV_STATE_CONFIRMED || ci.state == PJSIP_INV_STATE_DISCONNECTED) StopRingback();
    std::string st;
    switch (ci.state) {
      case PJSIP_INV_STATE_CALLING: st = "dialing"; break;
      case PJSIP_INV_STATE_EARLY: st = "ringing"; break;
      case PJSIP_INV_STATE_CONFIRMED: st = "active"; break;
      case PJSIP_INV_STATE_DISCONNECTED: st = "ended"; break;
      default: return;
    }
    if (ci.state == PJSIP_INV_STATE_DISCONNECTED) endedSent = true;
    if (!silent) {
      Event e;
      e[S("type")] = S("call");
      e[S("call")] = I(ci.id);
      e[S("state")] = S(st);
      e[S("code")] = I(static_cast<int>(ci.lastStatusCode));
      e[S("reason")] = S(ci.lastReason);
      core_.Push(std::move(e));
    }
    if (ci.state == PJSIP_INV_STATE_DISCONNECTED) {
      // leave the conference: forget this call in its peers (call ids can be reused by later calls)
      for (int peer : std::set<int>(confPeers)) {
        VCall *o = core_.Call(peer);
        if (o) o->confPeers.erase(ci.id);
      }
      confPeers.clear();
      core_.MarkDead(ci.id);  // keep this last
    }
  }

  bool remoteHeld = false;  // the other party has put this call on hold (re-INVITE with sendonly/inactive)

  void onCallMediaState(pj::OnCallMediaStateParam &) override {
    WireAudio();
    try {
      pj::CallInfo ci = getInfo();
      bool held = false;
      for (const auto &m : ci.media)
        if (m.type == PJMEDIA_TYPE_AUDIO && m.status == PJSUA_CALL_MEDIA_REMOTE_HOLD) held = true;
      if (held != remoteHeld && !silent) {
        remoteHeld = held;
        Event e;
        e[S("type")] = S("call");
        e[S("call")] = I(ci.id);
        e[S("state")] = S(held ? "remote_hold" : "remote_resume");
        e[S("code")] = I(0);
        e[S("reason")] = S("");
        core_.Push(std::move(e));
      }
    } catch (pj::Error &) {
      // The call is going away.
    }
  }

  void onDtmfDigit(pj::OnDtmfDigitParam &prm) override {
    Event e;
    e[S("type")] = S("dtmf");
    e[S("call")] = I(getId());
    e[S("digit")] = S(prm.digit);
    core_.Push(std::move(e));
  }

  void WireAudio() {
    try {
      pj::CallInfo ci = getInfo();
      auto &mgr = pj::Endpoint::instance().audDevManager();
      for (unsigned i = 0; i < ci.media.size(); i++) {
        if (ci.media[i].type != PJMEDIA_TYPE_AUDIO) continue;
        if (ci.media[i].status != PJSUA_CALL_MEDIA_ACTIVE) continue;
        StopRingback();  // real audio from the far end replaces the local tone
        pj::AudioMedia am = getAudioMedia(static_cast<int>(i));
        am.startTransmit(mgr.getPlaybackDevMedia());
        if (muted) {
          try { mgr.getCaptureDevMedia().stopTransmit(am); } catch (pj::Error &) {}
        } else {
          mgr.getCaptureDevMedia().startTransmit(am);
        }
      }
      for (int peer : std::set<int>(confPeers)) {  // copy: the set may change from another thread while we bridge
        VCall *o = core_.Call(peer);
        if (!o) continue;
        try {
          pj::AudioMedia mine = getAudioMedia(-1);
          pj::AudioMedia theirs = o->getAudioMedia(-1);
          mine.startTransmit(theirs);
          theirs.startTransmit(mine);
        } catch (pj::Error &) {
          // The other leg has no active audio yet; it is bridged when its media becomes active.
        }
      }
    } catch (pj::Error &) {
      // The call may already be gone; nothing to wire.
    }
  }

  void SetMute(bool on) {
    muted = on;
    WireAudio();
  }

  void SendDtmf(const std::string &digits, const std::string &mode) {
    if (mode == "inband") {
      pj::AudioMedia am = getAudioMedia(-1);
      tone.reset(new pj::ToneGenerator());
      tone->createToneGenerator();
      pj::ToneDigitVector v;
      for (char c : digits) {
        pj::ToneDigit d;
        d.digit = c;
        d.on_msec = 120;
        d.off_msec = 80;
        d.volume = 0;
        v.push_back(d);
      }
      tone->playDigits(v);
      tone->startTransmit(am);
      return;
    }
    pj::CallSendDtmfParam p;
    p.method = (mode == "info") ? PJSUA_DTMF_METHOD_SIP_INFO : PJSUA_DTMF_METHOD_RFC2833;
    p.digits = digits;
    sendDtmf(p);
  }

 private:
  SipCore &core_;
};

// ----------------------------------------------------------------------------------------- core

// Ends a call whose audio stopped arriving for a long time (the far end vanished, or its hang-up message was
// lost). Without this such a call would stay "connected" with a running timer. Calls on hold are left alone.
static constexpr uint64_t kMediaTimeoutMs = 45000;

void SipCore::WatchMedia() {
  const uint64_t now = voxphone_tick_ms();
  if (now - lastWatch_ < 1000) return;
  lastWatch_ = now;
  std::vector<int> ids;
  {
    std::lock_guard<std::mutex> g(mu_);
    for (const auto &kv : calls_) ids.push_back(kv.first);
  }
  for (int id : ids) {
    VCall *c = Call(id);
    if (!c) { watch_.erase(id); continue; }
    try {
      pj::CallInfo ci = c->getInfo();
      if (ci.state == PJSIP_INV_STATE_DISCONNECTED) {
        // The other side hung up (BYE) but the "ended" event never reached the screen: say it now.
        watch_.erase(id);
        if (!c->endedSent && !c->silent) PushEnded(id, static_cast<int>(ci.lastStatusCode), ci.lastReason);
        c->endedSent = true;
        continue;
      }
      if (ci.state != PJSIP_INV_STATE_CONFIRMED) { watch_.erase(id); continue; }
      unsigned idx = 0;
      bool found = false, held = false;
      for (const auto &mi : ci.media) {
        if (mi.type != PJMEDIA_TYPE_AUDIO) continue;
        idx = mi.index;
        found = true;
        held = mi.status == PJSUA_CALL_MEDIA_LOCAL_HOLD || mi.status == PJSUA_CALL_MEDIA_REMOTE_HOLD ||
               mi.status == PJSUA_CALL_MEDIA_NONE;
        break;
      }
      if (!found) continue;
      MediaWatch &w = watch_[id];
      const unsigned pkt = c->getStreamStat(idx).rtcp.rxStat.pkt;
      if (held || w.since == 0 || pkt != w.pkt) { w.pkt = pkt; w.since = now; continue; }
      if (now - w.since > kMediaTimeoutMs) {
        watch_.erase(id);
        pj::CallOpParam p(true);
        p.statusCode = PJSIP_SC_REQUEST_TIMEOUT;
        p.reason = "No audio received";
        c->hangup(p);
      }
    } catch (pj::Error &) {
      // The engine no longer knows this call: it is over. Make sure the screen knows too.
      watch_.erase(id);
      if (!c->endedSent && !c->silent) PushEnded(id, 0, "Call ended");
      c->endedSent = true;
    }
  }
}

void SipCore::PushEnded(int id, int code, const std::string &reason) {
  Event e;
  e[S("type")] = S("call");
  e[S("call")] = I(id);
  e[S("state")] = S("ended");
  e[S("code")] = I(code);
  e[S("reason")] = S(reason);
  Push(std::move(e));
}

EncodableList SipCore::Poll() {
  EncodableList out;
  std::vector<std::unique_ptr<VCall>> release;  // destroyed after the lock is dropped
  {
    std::lock_guard<std::mutex> g(mu_);
    while (!queue_.empty()) {
      out.emplace_back(EncodableValue(std::move(queue_.front())));
      queue_.pop_front();
    }
    // Finished calls are freed a moment after their last callback, never inside it.
    const uint64_t now = voxphone_tick_ms();
    for (auto it = dead_.begin(); it != dead_.end();) {
      if (now - it->second > 1500) {
        auto c = calls_.find(it->first);
        if (c != calls_.end()) {
          release.push_back(std::move(c->second));
          calls_.erase(c);
        }
        it = dead_.erase(it);
      } else {
        ++it;
      }
    }
  }
  return out;
}

SipCore::SipCore() = default;
SipCore::~SipCore() { Shutdown(); }


// The log path comes from the UI: only an absolute path on a local drive, ending in .log.
static bool SafeLogPath(const std::string &p) {
  if (p.size() < 8 || p.size() > 1024) return false;
  if (p[0] != '/') return false;
  if (p.find("..") != std::string::npos) return false;
  std::string ext = p.substr(p.size() - 4);
  for (auto &ch : ext) ch = static_cast<char>(std::tolower(static_cast<unsigned char>(ch)));
  return ext == ".log";
}

void SipCore::Init(const EncodableMap &a) {
  if (started_) return;
  ep_.reset(new pj::Endpoint());
  ep_->libCreate();
  started_ = true;
  try {
    pj::EpConfig ec;
    ec.logConfig.level = 3;
    ec.logConfig.consoleLevel = 0;
    const std::string logPath = GetStr(a, "logPath");
    if (!logPath.empty() && SafeLogPath(logPath)) {  // optional troubleshooting log, off by default
      ec.logConfig.level = 4;                        // includes the SIP messages
      ec.logConfig.filename = logPath;
      ec.logConfig.fileFlags = 0;                    // start a fresh file each run
    }
    ec.uaConfig.userAgent = CleanDisplay(GetStr(a, "userAgent", "VOXPHONE/1.0"));
    ec.uaConfig.maxCalls = 8;
    ec.medConfig.ecTailLen = 200;  // acoustic echo cancellation
    const std::string stun = GetStr(a, "stun");
    if (!stun.empty() && SafeHost(stun)) ec.uaConfig.stunServer.push_back(stun);
    ep_->libInit(ec);
    // A UDP call must stay on UDP. By default PJSIP silently moves a request larger than ~1300 bytes (an INVITE with
    // many codecs plus credentials) to TCP, while the account is registered over UDP. The PBX then reaches the
    // caller over a different path, and its hang-up (BYE) never arrives, leaving the call "connected".
    pjsip_cfg()->endpt.disable_tcp_switch = PJ_TRUE;

    pj::TransportConfig tc;
    const int port = std::clamp(GetInt(a, "port", 0), 0, 65535);
    tc.port = port;  // 0 = random local port; 5060 lets other phones call this PC directly
    ep_->transportCreate(PJSIP_TRANSPORT_UDP, tc);
    try { ep_->transportCreate(PJSIP_TRANSPORT_TCP, tc); } catch (pj::Error &) {}
    try {
      pj::TransportConfig tls;
      tls.port = port == 0 ? 0 : (port == 5060 ? 5061 : std::min(port + 1, 65535));
      tls.tlsConfig.verifyServer = GetBool(a, "tlsVerify", true);
      const std::string ca = GetStr(a, "caFile");
      if (!ca.empty()) tls.tlsConfig.CaListFile = ca;
      ep_->transportCreate(PJSIP_TRANSPORT_TLS, tls);
      tlsOk_ = true;
    } catch (pj::Error &) {
      // PJSIP built without TLS (no OpenSSL): TLS accounts will simply fail to register.
    }
    ep_->libStart();
  } catch (...) {
    try { ep_->libDestroy(); } catch (...) {}
    ep_.reset();
    started_ = false;
    throw;
  }
}

void SipCore::Shutdown() {
  if (!started_) return;
  RegisterThread();
  try {
    calls_.clear();
    accs_.clear();
    ep_->hangupAllCalls();
    ep_->libDestroy();
  } catch (...) {}
  ep_.reset();
  started_ = false;
}

int SipCore::AddAccount(const EncodableMap &a) {
  if (GetBool(a, "local")) {
    // No registrar: used for direct IP calls (user@192.168.1.50) and for incoming direct calls.
    const int uid = nextAcc_++;
    auto acc = std::make_unique<VAccount>(*this, uid);
    pj::AccountConfig ac;
    ac.idUri = "sip:voxphone@localhost";
    ac.mediaConfig.srtpUse = PJMEDIA_SRTP_DISABLED;
    acc->create(ac);
    accs_[uid] = std::move(acc);
    return uid;
  }
  const std::string user = GetStr(a, "user");
  std::string auth = GetStr(a, "authUser");
  const std::string domain = GetStr(a, "domain");
  const std::string proxy = GetStr(a, "proxy");
  const std::string transport = GetStr(a, "transport", "udp");
  if (transport == "tls" && !tlsOk_)
    throw std::runtime_error("TLS is not available in this VOXPHONE build. Rebuild PJSIP with tools/build_pjsip_macos.sh --clean.");
  const std::string srtp = GetStr(a, "srtp", "off");
  if (!SafeUser(user) || !SafeHost(domain)) throw std::runtime_error("invalid user or domain");
  if (!auth.empty() && !SafeUser(auth)) throw std::runtime_error("invalid authentication user");
  if (!proxy.empty() && !SafeHost(proxy)) throw std::runtime_error("invalid proxy");
  if (auth.empty()) auth = user;

  const int uid = nextAcc_++;
  auto acc = std::make_unique<VAccount>(*this, uid);
  pj::AccountConfig ac;
  const std::string disp = CleanDisplay(GetStr(a, "displayName"));
  ac.idUri = (disp.empty() ? "" : "\"" + disp + "\" ") + "<sip:" + user + "@" + domain + ">";
  ac.regConfig.registrarUri = "sip:" + domain + TransportParam(transport);
  ac.regConfig.timeoutSec = static_cast<unsigned>(std::clamp(GetInt(a, "expiry", 300), 60, 3600));
  ac.regConfig.retryIntervalSec = 30;
  ac.sipConfig.authCreds.push_back(pj::AuthCredInfo("digest", "*", auth, 0, GetStr(a, "password")));
  if (!proxy.empty()) ac.sipConfig.proxies.push_back("sip:" + proxy + ";lr" + TransportParam(transport));
  ac.natConfig.udpKaIntervalSec = 15;
  ac.mediaConfig.srtpUse = srtp == "mandatory" ? PJMEDIA_SRTP_MANDATORY
                           : srtp == "optional" ? PJMEDIA_SRTP_OPTIONAL
                                                : PJMEDIA_SRTP_DISABLED;
  ac.mediaConfig.srtpSecureSignaling = (transport == "tls") ? 1 : 0;
  acc->create(ac);
  accs_[uid] = std::move(acc);
  return uid;
}

void SipCore::RemoveAccount(int id) { accs_.erase(id); }

void SipCore::SetRegistration(int id, bool on) {
  auto it = accs_.find(id);
  if (it == accs_.end()) throw std::runtime_error("unknown account");
  it->second->setRegistration(on);
}

int SipCore::MakeCall(int accId, const std::string &uri) {
  auto it = accs_.find(accId);
  if (it == accs_.end()) throw std::runtime_error("unknown account");
  if (!SafeUri(uri)) throw std::runtime_error("invalid destination");
  EnsureAudio();
  auto call = std::make_unique<VCall>(*this, *it->second);
  pj::CallOpParam p(true);
  call->makeCall(uri, p);
  const int id = call->getInfo().id;
  std::lock_guard<std::mutex> g(mu_);
  calls_[id] = std::move(call);
  return id;
}

VCall *SipCore::Call(int id) {
  std::lock_guard<std::mutex> g(mu_);
  auto it = calls_.find(id);
  return it == calls_.end() ? nullptr : it->second.get();
}

void SipCore::SetConference(int a, int b, bool on) {
  VCall *ca = Call(a);
  VCall *cb = Call(b);
  if (!ca || !cb || a == b) throw std::runtime_error("The calls no longer exist.");
  if (on) {
    ca->confPeers.insert(b);
    cb->confPeers.insert(a);
    for (VCall *c : {ca, cb}) {
      pj::CallInfo ci = c->getInfo();
      bool held = false;
      for (const auto &m : ci.media) {
        if (m.type == PJMEDIA_TYPE_AUDIO && m.status == PJSUA_CALL_MEDIA_LOCAL_HOLD) held = true;
      }
      if (held) {
        pj::CallOpParam p(true);
        p.opt.flag = PJSUA_CALL_UNHOLD;
        c->reinvite(p);  // media is bridged when it becomes active again
      }
    }
    ca->WireAudio();
    cb->WireAudio();
  } else {
    ca->confPeers.erase(b);
    cb->confPeers.erase(a);
    try {
      pj::AudioMedia x = ca->getAudioMedia(-1);
      pj::AudioMedia y = cb->getAudioMedia(-1);
      x.stopTransmit(y);
      y.stopTransmit(x);
    } catch (pj::Error &) {}
  }
}

void SipCore::OnIncoming(VAccount *acc, int callId) {
  auto call = std::make_unique<VCall>(*this, *acc, callId);
  pj::CallInfo ci = call->getInfo();
  VCall *raw = call.get();
  {
    std::lock_guard<std::mutex> g(mu_);
    calls_[callId] = std::move(call);
  }
  pj::CallOpParam p;
  if (dnd) {
    raw->silent = true;
    p.statusCode = PJSIP_SC_BUSY_HERE;
    raw->hangup(p);
    return;
  }
  p.statusCode = PJSIP_SC_RINGING;
  raw->answer(p);
  Event e;
  e[S("type")] = S("incoming");
  e[S("call")] = I(callId);
  e[S("acc")] = I(acc->uid());
  e[S("uri")] = S(ci.remoteUri);
  e[S("name")] = S(DisplayNameOf(ci.remoteUri));
  Push(std::move(e));
}

EncodableList SipCore::Codecs() {
  EncodableList out;
  for (const auto &c : ep_->codecEnum2()) {
    EncodableMap m;
    m[S("id")] = S(c.codecId);
    m[S("priority")] = I(static_cast<int>(c.priority));
    m[S("desc")] = S(c.desc);
    out.emplace_back(EncodableValue(std::move(m)));
  }
  return out;
}

void SipCore::SetCodec(const std::string &id, int prio) {
  ep_->codecSetPriority(id, static_cast<pj_uint8_t>(std::clamp(prio, 0, 255)));
}

EncodableList SipCore::AudioDevices() {
  EncodableList out;
  int i = 0;
  for (const auto &d : ep_->audDevManager().enumDev2()) {
    EncodableMap m;
    m[S("index")] = I(i++);
    m[S("name")] = S(d.name);
    m[S("input")] = B(d.inputCount > 0);
    m[S("output")] = B(d.outputCount > 0);
    out.emplace_back(EncodableValue(std::move(m)));
  }
  return out;
}

// Chooses real devices instead of relying on PJSIP's "default device" lookup, which fails with
// PJMEDIA_EAUD_NODEFDEV on some systems. The user's choice is used while it is still valid, otherwise the first
// device that fits. Without a microphone the call still works for listening. A running call is never disturbed.
void SipCore::EnsureAudio(bool force) {
  auto &mgr = ep_->audDevManager();
  if (!force && mgr.sndIsActive()) return;
  curIn_ = curOut_ = -1;
  micOk_ = false;
  const auto &devs = mgr.enumDev2();
  const int n = static_cast<int>(devs.size());
  auto pick = [&](int want, bool input) {
    auto fits = [&](int i) { return i >= 0 && i < n && (input ? devs[i].inputCount : devs[i].outputCount) > 0; };
    if (fits(want)) return want;
    for (int i = 0; i < n; ++i)
      if (fits(i)) return i;
    return -1;
  };
  const int out = pick(wantOut_, false);
  const int in = pick(wantIn_, true);
  if (out < 0)
    throw std::runtime_error(
        "No audio output device was found. Connect speakers or a headset and check the macOS sound settings.");
  if (in < 0) {
    mgr.setSndDevMode(PJSUA_SND_DEV_SPEAKER_ONLY);  // no microphone: you can hear the other side but not speak
    mgr.setPlaybackDev(out);
    curOut_ = out;
  } else {
    mgr.setSndDevMode(0);
    mgr.setCaptureDev(in);
    mgr.setPlaybackDev(out);
    curIn_ = in;
    curOut_ = out;
    micOk_ = true;
  }
}

EncodableMap SipCore::AudioStatus() {
  EncodableMap m;
  m[S("mic")] = B(micOk_);
  m[S("in")] = I(curIn_);
  m[S("out")] = I(curOut_);
  return m;
}

// Re-reads the sound devices (headset plugged in or removed). Never while a call is running.
void SipCore::DialTone(bool on) {
  if (!on) {
    if (dialTone_) {
      try { dialTone_->stop(); } catch (pj::Error &) {}
      dialTone_.reset();
    }
    return;
  }
  if (dialTone_) return;
  try {
    EnsureAudio();
    auto &mgr = pj::Endpoint::instance().audDevManager();
    dialTone_.reset(new pj::ToneGenerator());
    dialTone_->createToneGenerator();
    pj::ToneDesc d;
    d.freq1 = 350;
    d.freq2 = 440;
    d.on_msec = 1000;
    d.off_msec = 0;
    d.volume = 0;
    pj::ToneDescVector v;
    v.push_back(d);
    dialTone_->play(v, true);
    dialTone_->startTransmit(mgr.getPlaybackDevMedia());
  } catch (pj::Error &) {
    dialTone_.reset();
  }
}

void SipCore::KeyTone(const std::string &digit) {
  // Local key-press feedback (standard DTMF pairs); never sent to the far end.
  static const char kKeys[] = "123A456B789C*0#D";
  static const int kRow[4] = {697, 770, 852, 941};
  static const int kCol[4] = {1209, 1336, 1477, 1633};
  if (digit.size() != 1) return;
  const char *p = strchr(kKeys, digit[0]);
  if (!p || digit[0] == '\0') return;
  const int i = static_cast<int>(p - kKeys);
  try {
    EnsureAudio();
    auto &mgr = pj::Endpoint::instance().audDevManager();
    if (!keyTone_) {
      keyTone_.reset(new pj::ToneGenerator());
      keyTone_->createToneGenerator();
      keyTone_->startTransmit(mgr.getPlaybackDevMedia());
    }
    pj::ToneDesc d;
    d.freq1 = kRow[i / 4];
    d.freq2 = kCol[i % 4];
    d.on_msec = 90;
    d.off_msec = 10;
    d.volume = 0;
    pj::ToneDescVector v;
    v.push_back(d);
    keyTone_->play(v, false);
  } catch (pj::Error &) {
    keyTone_.reset();
  }
}

// A cheap fingerprint of the sound devices (names only, nothing is opened). The app compares it every
// couple of seconds to notice a headset being plugged in or removed.
static std::string AudioSignature() { return voxphone_audio_signature(); }

void SipCore::RefreshAudio() {
  {
    std::lock_guard<std::mutex> g(mu_);
    if (!calls_.empty()) return;
  }
  try { ep_->audDevManager().refreshDevs(); } catch (pj::Error &) {}
}

void SipCore::SetAudioDevices(int in, int out) {
  wantIn_ = in;
  wantOut_ = out;
  EnsureAudio(true);
}

// ----------------------------------------------------------------------------------------- plugin

VoxphoneSipPlugin::VoxphoneSipPlugin() : core_(std::make_unique<SipCore>()) {}
VoxphoneSipPlugin::~VoxphoneSipPlugin() = default;

void VoxphoneSipPlugin::HandleMethodCall(const flutter::MethodCall<EncodableValue> &call,
                                         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  static const EncodableMap kNone;
  const auto *argp = call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
  const EncodableMap &args = argp ? *argp : kNone;
  const std::string &m = call.method_name();

  try {
    if (m == "init") {
      core_->Init(args);
      core_->RegisterThread();
      result->Success();
      return;
    }
    core_->RegisterThread();

    if (m == "poll") {
      core_->WatchMedia();
      result->Success(EncodableValue(core_->Poll()));
      return;
    }
    if (m == "shutdown") { core_->Shutdown(); result->Success(); return; }
    if (m == "addAccount") { result->Success(I(core_->AddAccount(args))); return; }
    if (m == "removeAccount") { core_->RemoveAccount(GetInt(args, "id")); result->Success(); return; }
    if (m == "setRegistration") {
      core_->SetRegistration(GetInt(args, "id"), GetBool(args, "on", true));
      result->Success();
      return;
    }
    if (m == "makeCall") { result->Success(I(core_->MakeCall(GetInt(args, "acc"), GetStr(args, "uri")))); return; }
    if (m == "codecs") { result->Success(EncodableValue(core_->Codecs())); return; }
    if (m == "setCodecPriority") {
      core_->SetCodec(GetStr(args, "id"), GetInt(args, "priority"));
      result->Success();
      return;
    }
    if (m == "audioDevices") { result->Success(EncodableValue(core_->AudioDevices())); return; }
    if (m == "dialTone") { core_->DialTone(GetBool(args, "on")); result->Success(); return; }
    if (m == "keyTone") { core_->KeyTone(GetStr(args, "digit")); result->Success(); return; }
    if (m == "audioSignature") { result->Success(EncodableValue(AudioSignature())); return; }
    if (m == "refreshAudioDevices") { core_->RefreshAudio(); result->Success(); return; }
    if (m == "audioStatus") { result->Success(EncodableValue(core_->AudioStatus())); return; }
    if (m == "setAudioDevices") {
      core_->SetAudioDevices(GetInt(args, "input"), GetInt(args, "output"));
      result->Success();
      return;
    }
    if (m == "conference") {
      core_->SetConference(GetInt(args, "a", -1), GetInt(args, "b", -1), GetBool(args, "on", true));
      result->Success();
      return;
    }
    if (m == "setDnd") { core_->dnd.store(GetBool(args, "on")); result->Success(); return; }

    if (m == "ringStart") {
      std::string e;
      if (voxphone_ring_start(GetStr(args, "path"), &e)) result->Success(); else result->Error("ring", e);
      return;
    }
    if (m == "ringStop") { voxphone_ring_stop(); result->Success(); return; }

    // Everything below works on one call.
    VCall *c = core_->Call(GetInt(args, "call", -1));
    if (!c) { result->Error("no_call", "The call no longer exists."); return; }
    pj::CallOpParam p(true);

    if (m == "answer") {
      try { core_->EnsureAudio(); } catch (...) {}  // answer anyway; the call may then have no sound
      p.statusCode = PJSIP_SC_OK;
      c->answer(p);
    }
    else if (m == "hangup") {
      p.statusCode = static_cast<pjsip_status_code>(std::clamp(GetInt(args, "code", 603), 200, 699));
      c->hangup(p);
    }
    else if (m == "hold") {
      if (GetBool(args, "on")) {
        c->setHold(p);
      } else {
        p.opt.flag = PJSUA_CALL_UNHOLD;
        c->reinvite(p);
      }
    }
    else if (m == "mute") { c->SetMute(GetBool(args, "on")); }
    else if (m == "dtmf") {
      const std::string digits = GetStr(args, "digits");
      if (digits.empty() || digits.size() > 32 ||
          digits.find_first_not_of("0123456789ABCD*#") != std::string::npos) {
        result->Error("bad_args", "Invalid DTMF digits.");
        return;
      }
      c->SendDtmf(digits, GetStr(args, "mode", "rfc2833"));
    }
    else if (m == "transfer") {
      const std::string uri = GetStr(args, "uri");
      if (!SafeUri(uri)) { result->Error("bad_args", "Invalid transfer target."); return; }
      c->xfer(uri, p);
    }
    else if (m == "attendedTransfer") {
      VCall *other = core_->Call(GetInt(args, "other", -1));
      if (!other) { result->Error("no_call", "The consultation call no longer exists."); return; }
      c->xferReplaces(*other, p);
    }
    else { result->NotImplemented(); return; }
    result->Success();
  } catch (pj::Error &e) {
    // Short, readable reason for the user; the long internal expression goes in the details field.
    std::string reason = e.reason.empty() ? std::string("SIP error") : e.reason;
    if (reason.size() > 140) reason.resize(140);
    result->Error("sip_error", reason + " (code " + std::to_string(e.status) + ")", EncodableValue(e.title));
  } catch (std::exception &e) {
    result->Error("error", e.what());
  } catch (...) {
    result->Error("error", "Unknown native error.");
  }
}

}  // namespace voxphone_sip
