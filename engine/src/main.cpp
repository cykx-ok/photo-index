// PhotoCore 命令行。行协议与旧的 Swift/Python 引擎保持一致，
// 这样 Flutter 侧只改路径就能切换到新引擎。
#include <csignal>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <thread>
#include <iostream>
#include <mutex>
#include <string>
#include <vector>

#include <mach-o/dyld.h>
#include <unistd.h>
#include <limits.h>

#include "photocore.h"
#include "pool.h"
#include "image.h"

namespace fs = std::filesystem;

namespace {

pc_ctx* g_ctx = nullptr;
std::atomic<bool> g_face_stopped{false};

void OnSignal(int) {
  g_face_stopped = true;
  if (g_ctx) pc_face_stop(g_ctx);
}

void Progress(void* user, const char* kind, int done, int total,
              const char* current) {
  (void)user;
  (void)kind;
  flockfile(stdout);
  if (current) printf("CURRENT %s\n", current);
  printf("PROGRESS %d %d\n", done, total);
  funlockfile(stdout);
}

void Partial(void* user, int people, int faces) {
  (void)user;
  flockfile(stdout);
  printf("PARTIAL %d %d\n", people, faces);
  funlockfile(stdout);
}

// stdin 逐行读路径
std::vector<std::string> ReadLines() {
  std::vector<std::string> out;
  std::string line;
  while (std::getline(std::cin, line)) {
    while (!line.empty() && (line.back() == '\r' || line.back() == ' ')) line.pop_back();
    if (!line.empty()) out.push_back(line);
  }
  return out;
}

int RunHash(pc_ctx* ctx) {
  auto paths = ReadLines();
  if (paths.empty()) return 0;
  std::vector<unsigned long long> hashes(paths.size(), 0);
  std::vector<const char*> ptrs;
  ptrs.reserve(paths.size());
  for (auto& s : paths) ptrs.push_back(s.c_str());

  std::mutex mu;
  std::atomic<int> done{0};
  pc_parallel_for(static_cast<int>(paths.size()), 8, [&](int i) {
    uint64_t h = 0;
    if (pc_hash_one(ctx, ptrs[i], &h)) {
      std::lock_guard<std::mutex> lock(mu);
      printf("%s\t%016llx\n", ptrs[i], static_cast<unsigned long long>(h));
    } else {
      std::lock_guard<std::mutex> lock(mu);
      printf("%s\t\n", ptrs[i]);
    }
    if (++done % 200 == 0) fflush(stdout);
  });
  fflush(stdout);
  return 0;
}

int RunOcr(pc_ctx* ctx) {
  auto paths = ReadLines();
  if (paths.empty()) return 0;
  const bool fast = getenv("OCR_FAST") && strcmp(getenv("OCR_FAST"), "1") == 0;
  std::mutex mu;
  std::atomic<int> done{0};
  // 线程数可调：一个进程内并行太多会跟 Vision 自己的内部线程抢核，
  // PHOTOCORE_THREADS=1 配合“多开进程”通常比单进程开 8 线程更快。
  int workers = 8;
  if (const char* e = getenv("PHOTOCORE_THREADS")) {
    const int v = atoi(e);
    if (v >= 1 && v <= 32) workers = v;
  }
  pc_parallel_for(static_cast<int>(paths.size()), workers, [&](int i) {
    const char* t = pc_ocr_one(ctx, paths[i].c_str(), fast ? 1 : 0);
    {
      std::lock_guard<std::mutex> lock(mu);
      printf("%s\t%s\n", paths[i].c_str(), t ? t : "");
      if (++done % 50 == 0) fflush(stdout);
    }
    pc_free(t);
  });
  fflush(stdout);
  return 0;
}

// 批量缩略图：stdin 每行 "src<TAB>dst"，stdout "dst<TAB>1|0<TAB>时长毫秒"，时长仅视频有
int RunThumb(pc_ctx* ctx) {
  std::vector<std::pair<std::string, std::string>> jobs;
  std::string line;
  while (std::getline(std::cin, line)) {
    const size_t tab = line.find('\t');
    if (tab == std::string::npos) continue;
    std::string a = line.substr(0, tab), b = line.substr(tab + 1);
    while (!b.empty() && (b.back() == '\r' || b.back() == ' ')) b.pop_back();
    if (!a.empty() && !b.empty()) jobs.emplace_back(a, b);
  }
  if (jobs.empty()) return 0;
  int max_px = 480;
  if (const char* e = getenv("PHOTOCORE_THUMB_PX")) {
    const int v = atoi(e);
    if (v >= 64 && v <= 1024) max_px = v;
  }
  std::mutex mu;
  std::atomic<int> done{0};
  pc_parallel_for(static_cast<int>(jobs.size()), 8, [&](int i) {
    double dur = 0;
    const int ok = pc_thumb_file_meta(ctx, jobs[i].first.c_str(), jobs[i].second.c_str(),
                                     max_px, &dur);
    std::lock_guard<std::mutex> lock(mu);
    if (dur > 0) {
      printf("%s\t%d\t%lld\n", jobs[i].second.c_str(), ok,
             static_cast<long long>(dur * 1000.0 + 0.5));
    } else {
      printf("%s\t%d\n", jobs[i].second.c_str(), ok);
    }
    if (++done % 50 == 0) fflush(stdout);
  });
  fflush(stdout);
  return 0;
}


int RunExport(pc_ctx* ctx) {
  (void)ctx;
  std::vector<std::pair<std::string, std::string>> jobs;
  std::string line;
  while (std::getline(std::cin, line)) {
    const size_t tab = line.find('\t');
    if (tab == std::string::npos) continue;
    std::string a = line.substr(0, tab), b = line.substr(tab + 1);
    while (!b.empty() && (b.back() == '\r' || b.back() == ' ')) b.pop_back();
    if (!a.empty() && !b.empty()) jobs.emplace_back(a, b);
  }
  if (jobs.empty()) return 0;
  int max_px = 2048;
  if (const char* e = getenv("PHOTOCORE_EXPORT_PX")) {
    const int v = atoi(e);
    if (v >= 0 && v <= 20000) max_px = v;
  }
  float q = 0.85f;
  if (const char* e = getenv("PHOTOCORE_EXPORT_Q")) {
    const double v = atof(e);
    if (v > 0.3 && v <= 1.0) q = static_cast<float>(v);
  }
  const bool meta = getenv("PHOTOCORE_EXPORT_META") != nullptr;
  int threads = 4;
  if (const char* e = getenv("PHOTOCORE_THREADS")) {
    const int v = atoi(e);
    if (v > 0 && v <= 16) threads = v;
  }
  std::mutex mu;
  std::atomic<int> done{0};
  pc_parallel_for(static_cast<int>(jobs.size()), threads, [&](int i) {
    std::error_code ec;
    const auto in_sz = fs::file_size(jobs[i].first, ec);
    const long long inb = ec ? 0 : static_cast<long long>(in_sz);
    // 目标路径保留了原库的子目录结构（DCIM/Camera/...），
    // 目录不存在时 CGImageDestination 会直接失败，这里先建出来。
    {
      std::error_code dec;
      const fs::path dst(jobs[i].second);
      if (dst.has_parent_path()) fs::create_directories(dst.parent_path(), dec);
    }
    const bool ok = pc_export_jpeg(jobs[i].first.c_str(), jobs[i].second.c_str(),
                                   max_px, q, meta);
    ec.clear();
    const auto out_sz = ok ? fs::file_size(jobs[i].second, ec) : 0;
    const long long outb = (ok && !ec) ? static_cast<long long>(out_sz) : 0;
    {
      std::lock_guard<std::mutex> lock(mu);
      printf("%s\t%lld\t%lld\n", jobs[i].second.c_str(), inb, outb);
      if (++done % 20 == 0) fflush(stdout);
    }
  });
  fflush(stdout);
  return 0;
}

std::string Arg(int argc, char** argv, const char* name, const char* def) {
  for (int i = 2; i + 1 < argc; ++i) {
    if (strcmp(argv[i], name) == 0) return argv[i + 1];
  }
  return def ? def : "";
}

int RunFace(pc_ctx* ctx, int argc, char** argv) {
  const std::string root = Arg(argc, argv, "--root", "");
  const std::string db = Arg(argc, argv, "--db", "");
  const std::string out = Arg(argc, argv, "--out", "");
  if (root.empty() || db.empty() || out.empty()) {
    fprintf(stderr, "用法: photocore face --root 目录 --db 索引库 --out 结果.json\n");
    return 1;
  }
  char err[1024] = {0};
  signal(SIGTERM, OnSignal);
  signal(SIGINT, OnSignal);
  int people = 0, total_faces = 0;
  const int rc = pc_face_scan(ctx, root.c_str(), db.c_str(), out.c_str(), Progress,
                              Partial, nullptr, &people, &total_faces, err,
                              sizeof(err));
  if (rc < 0) {
    printf("ERROR %s\n", err);
    fflush(stdout);
    return 2;
  }
  // 被暂停（收到 SIGTERM/SIGINT）和真正跑完是两回事：分开报，
  // 上层才不会把“暂停”显示成“完成”。
  if (g_face_stopped) {
    printf("STOPPED %d %d\n", people, total_faces);
  } else {
    printf("DONE %d %d\n", people, total_faces);
  }
  fflush(stdout);
  return 0;
}

int RunBench(pc_ctx* ctx, int argc, char** argv) {
  const std::string root = Arg(argc, argv, "--root", "");
  const int n = atoi(Arg(argc, argv, "--n", "200").c_str());
  if (root.empty()) {
    fprintf(stderr, "用法: photocore bench --root 目录 --n 张数\n");
    return 1;
  }
  char err[1024] = {0};

  auto t0 = std::chrono::steady_clock::now();
  int faces = 0;
  const double msPerImage = pc_face_bench(ctx, root.c_str(), n, &faces, err, sizeof(err));
  if (msPerImage < 0) {
    printf("ERROR %s\n", err);
    return 2;
  }
  const double total = std::chrono::duration<double, std::milli>(
                           std::chrono::steady_clock::now() - t0).count();
  printf("face: %d 张，%.1f ms/张（总 %.1f 秒），检测到 %d 张脸，%.0f 张/小时\n",
         n, msPerImage, total / 1000.0, faces, 3600000.0 / msPerImage);
  fflush(stdout);
  return 0;
}

}  // namespace

int main(int argc, char** argv) {
  setvbuf(stdout, nullptr, _IOLBF, 0);
  if (argc < 2) {
    fprintf(stderr,
            "用法:\n"
            "  photocore hash                      # stdin 路径，stdout 路径<TAB>hash\n"
            "  photocore ocr                       # stdin 路径，stdout 路径<TAB>文字\n"
            "  photocore thumb                     # stdin src<TAB>dst，生成缩略图\n"
            "  photocore export                    # stdin src<TAB>dst，压缩导出\n"
            "  photocore face --root R --db D --out O\n"
            "  photocore bench --root R --n 200\n");
    return 1;
  }

  // 模型目录：先看环境变量，再按可执行文件位置推断，最后退回当前目录。
  // 打包进 .app 后模型放在 Contents/Resources/models，不能再依赖 cwd。
  std::string model_dir;
  if (const char* env = getenv("PHOTOCORE_MODELS")) {
    model_dir = env;
  } else {
    char exe[PATH_MAX] = {0};
    uint32_t n = sizeof(exe);
    if (_NSGetExecutablePath(exe, &n) == 0) {
      std::error_code ec;
      fs::path dir = fs::path(exe).parent_path();
      for (const fs::path& cand :
           {dir / "models", dir / ".." / "models",
            dir / ".." / "Resources" / "models"}) {
        if (fs::exists(cand / "yunet.onnx", ec)) {
          model_dir = cand.lexically_normal().string();
          break;
        }
      }
    }
    if (model_dir.empty()) model_dir = "models";
  }
  g_ctx = pc_create(model_dir.c_str(), 0, nullptr, 0);

  // 父进程看门狗：应用被强杀（Cmd+Q、崩溃、活动监视器）时子进程会被过继给 launchd，
  // 用户就会看到“关了应用还在偷偷跑”的引擎。这里每 2 秒看一眼父进程，
  // 一旦变了（或变成 1/launchd）就自己退出，保证不留后台。
  if (const char* want = getenv("PHOTOCORE_PARENT_PID")) {
    const pid_t expect = static_cast<pid_t>(atoi(want));
    if (expect > 1) {
      std::thread([expect] {
        for (;;) {
          std::this_thread::sleep_for(std::chrono::milliseconds(400));
          const pid_t now = getppid();
          if (now != expect || now <= 1) _exit(0);
        }
      }).detach();
    }
  }

  int rc = 0;
  if (strcmp(argv[1], "hash") == 0) {
    rc = RunHash(g_ctx);
  } else if (strcmp(argv[1], "ocr") == 0) {
    rc = RunOcr(g_ctx);
  } else if (strcmp(argv[1], "face") == 0) {
    rc = RunFace(g_ctx, argc, argv);
  } else if (strcmp(argv[1], "thumb") == 0) {
    rc = RunThumb(g_ctx);
  } else if (strcmp(argv[1], "export") == 0) {
    rc = RunExport(g_ctx);
  } else if (strcmp(argv[1], "bench") == 0) {
    rc = RunBench(g_ctx, argc, argv);
  } else {
    fprintf(stderr, "未知命令: %s\n", argv[1]);
    rc = 1;
  }
  pc_destroy(g_ctx);
  return rc;
}
