#import <AppKit/AppKit.h>
#import <GameController/GameController.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>

#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <set>
#include <string>
#include <vector>

namespace {

namespace fs = std::filesystem;
using MainFn = int (*)(int, char**, char**, char**);

constexpr const char* kNextLib = "lib_MR2_SpinTires_extrakeys_next.dylib";
constexpr const char* kDriveCamera = "_ZZN7combine16SINGLETON_OBJECTINS_12DRIVE_CAMERAEE7GetThisEvE6s_this";
constexpr const char* kCenteredMode = "_ZN7combine29IsSpinTiresCameraCenteredModeEv";
constexpr unsigned kMaxModes = 16;

struct Config {
  int key = 109;
  int dump_key = -1;
  uint32_t pad_btn = 0x0100;
  uint32_t pad_modifier_btn = 0;
  double pad_double_tap_ms = 0;
  uint32_t steer_left_btn = 0;
  uint32_t steer_right_btn = 0;
  bool steer_keep_buttons = false;
  unsigned yaw_offset = 0x1fc;
  unsigned pitch_offset = 0x200;
  bool reset_pitch = true;
  float pitch = 0.0f;
  double duration_ms = 200;
  bool reset_orbit = false;
  unsigned orbit_yaw_offset = 0x1e8;
  unsigned orbit_pitch_offset = 0x1ec;
  unsigned mode_offset = 0x148;
  unsigned mode_stride = 0x58;
};

struct Anim {
  unsigned off;
  float from, to;
};

Config cfg;
FILE* log_file;
id monitor;
NSTimer* timer;
NSTimer* pad_timer;
bool pad_was_down;
NSDate* pad_last_tap;
NSTimer* steer_timer;
std::set<std::string> steer_patched;
bool entered;

void log(const char* fmt, ...) {
  if (!log_file) return;
  va_list ap;
  va_start(ap, fmt);
  vfprintf(log_file, fmt, ap);
  va_end(ap);
  fputc('\n', log_file);
  fflush(log_file);
}

fs::path self_dir() {
  Dl_info info{};
  dladdr(reinterpret_cast<void*>(&self_dir), &info);
  return fs::path(info.dli_fname ? info.dli_fname : "").parent_path();
}

fs::path data_dir() {
  const char* home = getenv("HOME");
  return fs::path(home ? home : "/tmp") / "Library" / "Application Support" / "SnowExtraKeys";
}

constexpr const char* kDefaultConfig =
    "# macOS virtual keycodes (kVK_*). F10 = 109, F11 = 103, F12 = 111, ` = 50. -1 disables.\n"
    "key = 109\n"
    "dump_key = -1\n"
    "# gamepad button bitmasks, 0 disables. A=4096 B=8192 X=16384 Y=32768 LB=256 RB=512\n"
    "# Options/Back=32 Menu/Start=16 L3=64 R3=128 Up=1 Down=2 Left=4 Right=8\n"
    "# pad_modifier_btn must be held with pad_btn when set\n"
    "pad_btn = 256\n"
    "pad_modifier_btn = 0\n"
    "# press pad_btn twice within this many ms to recenter, 0 = single press\n"
    "pad_double_tap_ms = 0\n"
    "# steer left/right with these gamepad buttons (same bitmasks as above, 0 disables), e.g. 4 and 8 for D-pad\n"
    "steer_left_btn = 0\n"
    "steer_right_btn = 0\n"
    "# 1 = the steer buttons also keep their own game actions\n"
    "steer_keep_buttons = 0\n"
    "# recenter animation length, 0 = instant\n"
    "duration_ms = 200\n"
    "# also reset vertical look\n"
    "reset_pitch = 1\n"
    "pitch = 0\n"
    "# DRIVE_CAMERA field offsets (game build specific)\n"
    "yaw_offset = 0x1fc\n"
    "pitch_offset = 0x200\n"
    "# third person orbit camera: reset to the mode's default angle\n"
    "reset_orbit = 0\n"
    "orbit_yaw_offset = 0x1e8\n"
    "orbit_pitch_offset = 0x1ec\n"
    "mode_offset = 0x148\n"
    "mode_stride = 0x58\n";

std::string config_key(const std::string& line) {
  auto eq = line.find('=');
  if (line.empty() || line[0] == '#' || eq == std::string::npos) return {};
  std::string k;
  std::istringstream(line.substr(0, eq)) >> k;
  return k;
}

void add_missing_config(const fs::path& path) {
  std::ifstream in(path);
  std::string existing((std::istreambuf_iterator<char>(in)), {});
  in.close();
  std::set<std::string> have;
  std::string line;
  std::istringstream lines(existing);
  while (std::getline(lines, line)) have.insert(config_key(line));
  std::string add, comments;
  std::istringstream defaults(kDefaultConfig);
  while (std::getline(defaults, line)) {
    auto k = config_key(line);
    if (k.empty()) {
      comments += line + "\n";
      continue;
    }
    if (!have.count(k)) {
      add += comments + line + "\n";
      comments.clear();
    } else {
      comments.clear();
    }
  }
  if (add.empty()) return;
  std::ofstream out(path, std::ios::app);
  if (!existing.empty() && existing.back() != '\n') out << "\n";
  out << add;
}

void load_config() {
  auto path = data_dir() / "config.ini";
  add_missing_config(path);
  std::ifstream in(path);
  std::string line;
  while (std::getline(in, line)) {
    if (line.empty() || line[0] == '#') continue;
    auto eq = line.find('=');
    if (eq == std::string::npos) continue;
    std::string k, v;
    std::istringstream(line.substr(0, eq)) >> k;
    std::istringstream(line.substr(eq + 1)) >> v;
    if (v.empty()) continue;
    long n = strtol(v.c_str(), nullptr, 0);
    if (k == "key") cfg.key = static_cast<int>(n);
    else if (k == "dump_key") cfg.dump_key = static_cast<int>(n);
    else if (k == "pad_btn") cfg.pad_btn = static_cast<uint32_t>(n);
    else if (k == "pad_modifier_btn") cfg.pad_modifier_btn = static_cast<uint32_t>(n);
    else if (k == "yaw_offset") cfg.yaw_offset = static_cast<unsigned>(n);
    else if (k == "pitch_offset") cfg.pitch_offset = static_cast<unsigned>(n);
    else if (k == "reset_pitch") cfg.reset_pitch = n != 0;
    else if (k == "pitch") cfg.pitch = strtof(v.c_str(), nullptr);
    else if (k == "pad_double_tap_ms") cfg.pad_double_tap_ms = std::max(0.0, strtod(v.c_str(), nullptr));
    else if (k == "steer_left_btn") cfg.steer_left_btn = static_cast<uint32_t>(n);
    else if (k == "steer_right_btn") cfg.steer_right_btn = static_cast<uint32_t>(n);
    else if (k == "steer_keep_buttons") cfg.steer_keep_buttons = n != 0;
    else if (k == "reset_orbit") cfg.reset_orbit = n != 0;
    else if (k == "orbit_yaw_offset") cfg.orbit_yaw_offset = static_cast<unsigned>(n);
    else if (k == "orbit_pitch_offset") cfg.orbit_pitch_offset = static_cast<unsigned>(n);
    else if (k == "mode_offset") cfg.mode_offset = static_cast<unsigned>(n);
    else if (k == "mode_stride") cfg.mode_stride = static_cast<unsigned>(n);
    else if (k == "duration_ms") cfg.duration_ms = std::max(0.0, strtod(v.c_str(), nullptr));
  }
  log("config: pad_btn=0x%x pad_modifier_btn=0x%x double_tap=%.0fms", cfg.pad_btn, cfg.pad_modifier_btn,
      cfg.pad_double_tap_ms);
  log("config: steer_left=0x%x steer_right=0x%x keep_buttons=%d", cfg.steer_left_btn, cfg.steer_right_btn,
      cfg.steer_keep_buttons);
  log("config: reset_orbit=%d orbit_yaw=0x%x orbit_pitch=0x%x mode=0x%x stride=0x%x", cfg.reset_orbit,
      cfg.orbit_yaw_offset, cfg.orbit_pitch_offset, cfg.mode_offset, cfg.mode_stride);
  log("config: key=%d dump_key=%d yaw=0x%x pitch=0x%x reset_pitch=%d pitch=%.3f duration=%.0fms", cfg.key, cfg.dump_key,
      cfg.yaw_offset, cfg.pitch_offset, cfg.reset_pitch, cfg.pitch, cfg.duration_ms);
}

char* drive_camera() {
  static void* const* s_this;
  if (!s_this) s_this = static_cast<void* const*>(dlsym(RTLD_DEFAULT, kDriveCamera));
  if (!s_this) {
    log("DRIVE_CAMERA symbol missing (game updated?)");
    return nullptr;
  }
  return static_cast<char*>(*s_this);
}

float& field(char* cam, unsigned off) { return *reinterpret_cast<float*>(cam + off); }

bool centered_mode() {
  static auto fn = reinterpret_cast<bool (*)()>(dlsym(RTLD_DEFAULT, kCenteredMode));
  return fn && fn();
}

const char* mode_block(char* cam) {
  unsigned mode = *reinterpret_cast<unsigned*>(cam + cfg.mode_offset);
  if (mode >= kMaxModes) return nullptr;
  return cam + mode * cfg.mode_stride;
}

bool orbit_default(char* cam, float& yaw, float& pitch) {
  const char* block = mode_block(cam);
  if (!block) return false;
  auto at = [&](unsigned off) { return *reinterpret_cast<const float*>(block + off); };
  if (centered_mode()) {
    yaw = 0;
    pitch = at(0x58);
  } else {
    yaw = at(0x40);
    pitch = at(0x44);
  }
  return std::isfinite(yaw) && std::isfinite(pitch);
}

void dump() {
  char* cam = drive_camera();
  if (!cam) {
    log("dump: no drive camera");
    return;
  }
  log("dump: DRIVE_CAMERA %p mode %u centered %d", cam, *reinterpret_cast<unsigned*>(cam + cfg.mode_offset),
      centered_mode());
  for (unsigned off = 0x1e0; off < 0x240; off += 0x10) {
    float* f = reinterpret_cast<float*>(cam + off);
    log("  +0x%03x  % .4f  % .4f  % .4f  % .4f", off, f[0], f[1], f[2], f[3]);
  }
  if (const char* block = mode_block(cam)) {
    auto f = reinterpret_cast<const float*>(block + 0x40);
    log("  mode block +0x40: % .4f % .4f % .4f % .4f  +0x58: % .4f", f[0], f[1], f[2], f[3], f[6]);
  }
}

float wrap_toward(float from, float to) {
  return to + std::remainder(from - to, 2.0f * static_cast<float>(M_PI));
}

void recenter() {
  char* cam = drive_camera();
  if (!cam) {
    log("recenter: no drive camera");
    return;
  }
  std::vector<Anim> anims;
  auto add = [&](unsigned off, float to, bool angle) {
    float from = field(cam, off);
    if (!std::isfinite(from)) return;
    anims.push_back({off, angle ? wrap_toward(from, to) : from, to});
  };
  add(cfg.yaw_offset, 0, true);
  if (cfg.reset_pitch) add(cfg.pitch_offset, cfg.pitch, false);
  float oyaw, opitch;
  if (cfg.reset_orbit && orbit_default(cam, oyaw, opitch)) {
    add(cfg.orbit_yaw_offset, oyaw, true);
    add(cfg.orbit_pitch_offset, opitch, false);
  }
  for (auto& a : anims) log("recenter: +0x%x %.3f -> %.3f", a.off, a.from, a.to);

  [timer invalidate];
  timer = nil;
  if (cfg.duration_ms <= 0) {
    for (auto& a : anims) field(cam, a.off) = a.to;
    return;
  }

  NSDate* start = [NSDate date];
  double duration = cfg.duration_ms / 1000.0;
  timer = [NSTimer timerWithTimeInterval:1.0 / 240
                                 repeats:YES
                                   block:^(NSTimer* t) {
                                     if (drive_camera() != cam) {
                                       [t invalidate];
                                       return;
                                     }
                                     double p = std::min(1.0, -[start timeIntervalSinceNow] / duration);
                                     float e = static_cast<float>(1 - std::pow(1 - p, 3));
                                     for (auto& a : anims) field(cam, a.off) = a.from + (a.to - a.from) * e;
                                     if (p >= 1) [t invalidate];
                                   }];
  [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}

void log_steer_axis(uint32_t held);

uint32_t pad_buttons() {
  uint32_t out = 0;
  for (GCController* c in [GCController controllers]) {
    GCExtendedGamepad* g = c.extendedGamepad;
    if (!g) continue;
    auto bit = [&](GCControllerButtonInput* b, uint32_t mask) {
      if (b && b.pressed) out |= mask;
    };
    bit(g.dpad.up, 0x0001);
    bit(g.dpad.down, 0x0002);
    bit(g.dpad.left, 0x0004);
    bit(g.dpad.right, 0x0008);
    bit(g.buttonMenu, 0x0010);
    bit(g.buttonOptions, 0x0020);
    bit(g.leftThumbstickButton, 0x0040);
    bit(g.rightThumbstickButton, 0x0080);
    bit(g.leftShoulder, 0x0100);
    bit(g.rightShoulder, 0x0200);
    bit(g.buttonA, 0x1000);
    bit(g.buttonB, 0x2000);
    bit(g.buttonX, 0x4000);
    bit(g.buttonY, 0x8000);
  }
  return out;
}

void poll_pad() {
  if (!NSApp.isActive) {
    pad_was_down = false;
    return;
  }
  uint32_t held = pad_buttons();
  log_steer_axis(held);
  uint32_t combo = cfg.pad_btn | cfg.pad_modifier_btn;
  bool down = (held & combo) == combo;
  if (down && !pad_was_down) {
    if (cfg.pad_double_tap_ms <= 0) {
      recenter();
    } else if (pad_last_tap && -[pad_last_tap timeIntervalSinceNow] * 1000 <= cfg.pad_double_tap_ms) {
      pad_last_tap = nil;
      recenter();
    } else {
      pad_last_tap = [NSDate date];
    }
  }
  pad_was_down = down;
}

void install_pad() {
  if (!cfg.pad_btn) return;
  pad_timer = [NSTimer timerWithTimeInterval:1.0 / 120
                                     repeats:YES
                                       block:^(NSTimer*) {
                                         poll_pad();
                                       }];
  [[NSRunLoop mainRunLoop] addTimer:pad_timer forMode:NSRunLoopCommonModes];
  [[NSNotificationCenter defaultCenter] addObserverForName:GCControllerDidConnectNotification
                                                    object:nil
                                                     queue:nil
                                                usingBlock:^(NSNotification* n) {
                                                  GCController* c = n.object;
                                                  log("gamepad connected: %s", c.vendorName.UTF8String ?: "?");
                                                }];
  log("gamepad polling on, %lu connected", static_cast<unsigned long>([GCController controllers].count));
}

struct JoyGuid {
  uint8_t data[16];
};

struct Sdl {
  int (*num_joysticks)();
  int (*is_game_controller)(int);
  JoyGuid (*device_guid)(int);
  void (*guid_string)(JoyGuid, char*, int);
  char* (*mapping_for_guid)(JoyGuid);
  int (*add_mapping)(const char*);
  void (*free)(void*);
  void* (*controller_open)(int);
  int16_t (*controller_axis)(void*, int);
  void (*controller_close)(void*);
};

Sdl sdl;
bool sdl_loaded;

void* find_game_symbol(const char* name) {
  for (uint32_t i = 0, n = _dyld_image_count(); i < n; i++) {
    const char* img = _dyld_get_image_name(i);
    if (!img || !strstr(img, "lib_MR2_SpinTires")) continue;
    void* h = dlopen(img, RTLD_LAZY | RTLD_NOLOAD);
    if (!h) continue;
    void* sym = dlsym(h, name);
    dlclose(h);
    if (sym) return sym;
  }
  return nullptr;
}

bool load_sdl(Sdl& sdl) {
  auto get = [](auto& fn, const char* name) {
    fn = reinterpret_cast<std::remove_reference_t<decltype(fn)>>(find_game_symbol(name));
    return fn != nullptr;
  };
  return get(sdl.num_joysticks, "SDL_NumJoysticks") && get(sdl.is_game_controller, "SDL_IsGameController") &&
         get(sdl.device_guid, "SDL_JoystickGetDeviceGUID") && get(sdl.guid_string, "SDL_JoystickGetGUIDString") &&
         get(sdl.mapping_for_guid, "SDL_GameControllerMappingForGUID") &&
         get(sdl.add_mapping, "SDL_GameControllerAddMapping") && get(sdl.free, "SDL_free") &&
         get(sdl.controller_open, "SDL_GameControllerOpen") && get(sdl.controller_axis, "SDL_GameControllerGetAxis") &&
         get(sdl.controller_close, "SDL_GameControllerClose");
}

const char* sdl_button_name(uint32_t mask) {
  switch (mask) {
    case 0x0001: return "dpup";
    case 0x0002: return "dpdown";
    case 0x0004: return "dpleft";
    case 0x0008: return "dpright";
    case 0x0010: return "start";
    case 0x0020: return "back";
    case 0x0040: return "leftstick";
    case 0x0080: return "rightstick";
    case 0x0100: return "leftshoulder";
    case 0x0200: return "rightshoulder";
    case 0x1000: return "a";
    case 0x2000: return "b";
    case 0x4000: return "x";
    case 0x8000: return "y";
    default: return nullptr;
  }
}

std::string steer_mapping(const std::string& mapping) {
  std::vector<std::string> parts;
  std::stringstream ss(mapping);
  for (std::string part; std::getline(ss, part, ',');) parts.push_back(part);
  const char* names[2] = {sdl_button_name(cfg.steer_left_btn), sdl_button_name(cfg.steer_right_btn)};
  const char* outputs[2] = {"-leftx:", "+leftx:"};
  std::string sources[2];
  auto is = [](const std::string& part, const char* name) {
    return name && part.rfind(std::string(name) + ":", 0) == 0;
  };
  for (auto& part : parts) {
    if (part.rfind("-leftx:", 0) == 0 || part.rfind("+leftx:", 0) == 0) return {};
    for (int i = 0; i < 2; i++)
      if (is(part, names[i])) sources[i] = part.substr(strlen(names[i]) + 1);
  }
  if (sources[0].empty() && sources[1].empty()) return {};
  std::string out, steer;
  for (int i = 0; i < 2; i++)
    if (!sources[i].empty()) steer += outputs[i] + sources[i] + ",";
  for (size_t idx = 0; idx < parts.size(); idx++) {
    auto& part = parts[idx];
    if (idx == 2) out += steer;
    if (part.empty()) continue;
    if (!cfg.steer_keep_buttons && ((is(part, names[0]) && !sources[0].empty()) || (is(part, names[1]) && !sources[1].empty())))
      continue;
    out += part + ",";
  }
  if (parts.size() <= 2) out += steer;
  return out;
}

void log_steer_axis(uint32_t held) {
  static uint32_t last;
  static int samples;
  uint32_t steer = held & (cfg.steer_left_btn | cfg.steer_right_btn);
  if (steer != last) samples = 3;
  last = steer;
  if (!sdl_loaded || samples <= 0) return;
  samples--;
  for (int i = 0, n = sdl.num_joysticks(); i < n; i++) {
    if (!sdl.is_game_controller(i)) continue;
    void* c = sdl.controller_open(i);
    if (!c) continue;
    log("steer debug: buttons=0x%x pad%d leftx=%d", steer, i, sdl.controller_axis(c, 0));
    sdl.controller_close(c);
  }
}

void patch_steering() {
  if (!sdl_loaded && !(sdl_loaded = load_sdl(sdl))) return;
  for (int i = 0, n = sdl.num_joysticks(); i < n; i++) {
    if (!sdl.is_game_controller(i)) continue;
    JoyGuid guid = sdl.device_guid(i);
    char id[33] = {};
    sdl.guid_string(guid, id, sizeof id);
    if (steer_patched.count(id)) continue;
    steer_patched.insert(id);
    char* raw = sdl.mapping_for_guid(guid);
    if (!raw) {
      log("dpad steer: no mapping for %s", id);
      continue;
    }
    std::string mapping = raw;
    sdl.free(raw);
    auto patched = steer_mapping(mapping);
    if (patched.empty()) {
      log("dpad steer: skipped %s: %s", id, mapping.c_str());
      continue;
    }
    int r = sdl.add_mapping(patched.c_str());
    log("dpad steer: %s %s -> %s", r < 0 ? "failed" : "patched", id, patched.c_str());
  }
}

void install_steer() {
  if (!sdl_button_name(cfg.steer_left_btn) && !sdl_button_name(cfg.steer_right_btn)) return;
  steer_timer = [NSTimer timerWithTimeInterval:1.0
                                       repeats:YES
                                         block:^(NSTimer*) {
                                           patch_steering();
                                         }];
  [[NSRunLoop mainRunLoop] addTimer:steer_timer forMode:NSRunLoopCommonModes];
}

void install_input() {
  monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskKeyUp
                                                  handler:^NSEvent*(NSEvent* ev) {
                                                    int code = ev.keyCode;
                                                    if (code != cfg.key && code != cfg.dump_key) return ev;
                                                    if (ev.type == NSEventTypeKeyDown && !ev.isARepeat) {
                                                      if (code == cfg.key) recenter();
                                                      else dump();
                                                    }
                                                    return nil;
                                                  }];
  log("event monitor %s", monitor ? "installed" : "failed");
}

void start_mod() {
  std::error_code ec;
  auto legacy = data_dir().parent_path() / "SnowCamReset";
  if (!fs::exists(data_dir(), ec) && fs::is_directory(legacy, ec)) {
    fs::rename(legacy, data_dir(), ec);
    fs::remove(data_dir() / "snowcamreset.log", ec);
  }
  fs::create_directories(data_dir(), ec);
  log_file = fopen((data_dir() / "snowextrakeys.log").c_str(), "w");
  log("SnowExtraKeys loaded (macOS)");
  load_config();
  dispatch_async(dispatch_get_main_queue(), ^{
    install_input();
    install_pad();
    install_steer();
  });
}

}  // namespace

extern "C" __attribute__((visibility("default"))) int snowextrakeys_main(int, char**, char**, char**) __asm__("_main");

extern "C" int snowextrakeys_main(int argc, char** argv, char** envp, char** apple) {
  if (entered) {
    fprintf(stderr, "SnowExtraKeys: loader loop, reinstall the game library\n");
    return 1;
  }
  entered = true;
  auto next = self_dir() / kNextLib;
  void* handle = dlopen(next.c_str(), RTLD_NOW | RTLD_GLOBAL);
  if (!handle) {
    fprintf(stderr, "SnowExtraKeys: cannot load %s: %s\n", next.c_str(), dlerror());
    return 1;
  }
  auto next_main = reinterpret_cast<MainFn>(dlsym(handle, "main"));
  if (!next_main || next_main == &snowextrakeys_main) {
    fprintf(stderr, "SnowExtraKeys: main not found in %s\n", next.c_str());
    return 1;
  }
  @autoreleasepool {
    start_mod();
  }
  return next_main(argc, argv, envp, apple);
}
