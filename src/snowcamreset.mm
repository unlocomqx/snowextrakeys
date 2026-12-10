#import <AppKit/AppKit.h>
#include <dlfcn.h>

#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>

namespace {

namespace fs = std::filesystem;
using MainFn = int (*)(int, char**, char**, char**);

constexpr const char* kNextLib = "lib_MR2_SpinTires_snowcam_next.dylib";
constexpr const char* kDriveCamera = "_ZZN7combine16SINGLETON_OBJECTINS_12DRIVE_CAMERAEE7GetThisEvE6s_this";

struct Config {
  int key = 109;
  int dump_key = -1;
  unsigned yaw_offset = 0x1fc;
  unsigned pitch_offset = 0x200;
  bool reset_pitch = true;
  float pitch = 0.0f;
  double duration_ms = 200;
};

Config cfg;
FILE* log_file;
id monitor;
NSTimer* timer;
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
  return fs::path(home ? home : "/tmp") / "Library" / "Application Support" / "SnowCamReset";
}

constexpr const char* kDefaultConfig =
    "# macOS virtual keycodes (kVK_*). F10 = 109, F11 = 103, F12 = 111, ` = 50. -1 disables.\n"
    "key = 109\n"
    "dump_key = -1\n"
    "# recenter animation length, 0 = instant\n"
    "duration_ms = 200\n"
    "# also reset vertical look\n"
    "reset_pitch = 1\n"
    "pitch = 0\n"
    "# DRIVE_CAMERA field offsets (game build specific)\n"
    "yaw_offset = 0x1fc\n"
    "pitch_offset = 0x200\n";

void load_config() {
  auto path = data_dir() / "config.ini";
  if (!fs::exists(path)) std::ofstream(path) << kDefaultConfig;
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
    else if (k == "yaw_offset") cfg.yaw_offset = static_cast<unsigned>(n);
    else if (k == "pitch_offset") cfg.pitch_offset = static_cast<unsigned>(n);
    else if (k == "reset_pitch") cfg.reset_pitch = n != 0;
    else if (k == "pitch") cfg.pitch = strtof(v.c_str(), nullptr);
    else if (k == "duration_ms") cfg.duration_ms = std::max(0.0, strtod(v.c_str(), nullptr));
  }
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

void dump() {
  char* cam = drive_camera();
  if (!cam) {
    log("dump: no drive camera");
    return;
  }
  log("dump: DRIVE_CAMERA %p", cam);
  for (unsigned off = 0x1e0; off < 0x240; off += 0x10) {
    float* f = reinterpret_cast<float*>(cam + off);
    log("  +0x%03x  % .4f  % .4f  % .4f  % .4f", off, f[0], f[1], f[2], f[3]);
  }
}

void recenter() {
  char* cam = drive_camera();
  if (!cam) {
    log("recenter: no drive camera");
    return;
  }
  float yaw0 = field(cam, cfg.yaw_offset);
  float pitch0 = field(cam, cfg.pitch_offset);
  if (!std::isfinite(yaw0) || !std::isfinite(pitch0)) {
    log("recenter: bad values yaw=%f pitch=%f", yaw0, pitch0);
    return;
  }
  yaw0 = std::remainder(yaw0, 2.0f * static_cast<float>(M_PI));
  float pitch1 = cfg.reset_pitch ? cfg.pitch : pitch0;
  log("recenter: yaw %.3f pitch %.3f -> %.3f", yaw0, pitch0, pitch1);

  [timer invalidate];
  timer = nil;
  if (cfg.duration_ms <= 0) {
    field(cam, cfg.yaw_offset) = 0;
    field(cam, cfg.pitch_offset) = pitch1;
    return;
  }

  NSDate* start = [NSDate date];
  double duration = cfg.duration_ms / 1000.0;
  timer = [NSTimer timerWithTimeInterval:1.0 / 240
                                 repeats:YES
                                   block:^(NSTimer* t) {
                                     char* c = drive_camera();
                                     if (c != cam) {
                                       [t invalidate];
                                       return;
                                     }
                                     double p = std::min(1.0, -[start timeIntervalSinceNow] / duration);
                                     float e = static_cast<float>(1 - std::pow(1 - p, 3));
                                     field(cam, cfg.yaw_offset) = yaw0 * (1 - e);
                                     field(cam, cfg.pitch_offset) = pitch0 + (pitch1 - pitch0) * e;
                                     if (p >= 1) [t invalidate];
                                   }];
  [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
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
  fs::create_directories(data_dir(), ec);
  log_file = fopen((data_dir() / "snowcamreset.log").c_str(), "w");
  log("SnowCamReset loaded (macOS)");
  load_config();
  dispatch_async(dispatch_get_main_queue(), ^{
    install_input();
  });
}

}  // namespace

extern "C" __attribute__((visibility("default"))) int snowcamreset_main(int, char**, char**, char**) __asm__("_main");

extern "C" int snowcamreset_main(int argc, char** argv, char** envp, char** apple) {
  if (entered) {
    fprintf(stderr, "SnowCamReset: loader loop, reinstall the game library\n");
    return 1;
  }
  entered = true;
  auto next = self_dir() / kNextLib;
  void* handle = dlopen(next.c_str(), RTLD_NOW | RTLD_GLOBAL);
  if (!handle) {
    fprintf(stderr, "SnowCamReset: cannot load %s: %s\n", next.c_str(), dlerror());
    return 1;
  }
  auto next_main = reinterpret_cast<MainFn>(dlsym(handle, "main"));
  if (!next_main || next_main == &snowcamreset_main) {
    fprintf(stderr, "SnowCamReset: main not found in %s\n", next.c_str());
    return 1;
  }
  @autoreleasepool {
    start_mod();
  }
  return next_main(argc, argv, envp, apple);
}
