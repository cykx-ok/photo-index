#include "face.h"

#include <onnxruntime_cxx_api.h>

#include <Accelerate/Accelerate.h>

#include <algorithm>
#include <filesystem>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <numeric>

namespace {

constexpr int kDet = 640;    // YuNet 输入边长
constexpr int kAlign = 112;  // 特征模型输入边长

// SFace 官方参考点（左眼/右眼/鼻尖/左嘴角/右嘴角），顺序与 YuNet 输出一致：
// YuNet 给的是 右眼、左眼、鼻尖、右嘴角、左嘴角
const float kRef[5][2] = {{38.2946f, 51.6963f},
                          {73.5318f, 51.5014f},
                          {56.0252f, 71.7366f},
                          {41.5493f, 92.3655f},
                          {70.7299f, 92.2041f}};
const float kRefMean[2] = {56.0262f, 71.9008f};

inline float Clamp01(float v) { return v < 0.f ? 0.f : (v > 1.f ? 1.f : v); }

inline float IoU(const FaceBox& a, const FaceBox& b) {
  const float x1 = std::max(a.x, b.x);
  const float y1 = std::max(a.y, b.y);
  const float x2 = std::min(a.x + a.w, b.x + b.w);
  const float y2 = std::min(a.y + a.h, b.y + b.h);
  const float iw = x2 - x1, ih = y2 - y1;
  if (iw <= 0 || ih <= 0) return 0.f;
  const float inter = iw * ih;
  return inter / (a.w * a.h + b.w * b.h - inter + 1e-9f);
}

// BGRA → 640×640 的 BGR float CHW。YuNet 要求：BGR 顺序、0–255、不做均值归一化。
bool MakeDetBlob(const ImageBuf& img, float* blob) {
  static thread_local std::vector<uint8_t> scaled;
  if (!pc_scale_bgra(img, kDet, kDet, &scaled)) return false;

  const int n = kDet * kDet;
  static thread_local std::vector<uint8_t> pB, pG, pR, pA;
  pB.resize(n);
  pG.resize(n);
  pR.resize(n);
  pA.resize(n);

  vImage_Buffer src = {scaled.data(), kDet, kDet, static_cast<size_t>(kDet) * 4};
  vImage_Buffer vb = {pB.data(), kDet, kDet, static_cast<size_t>(kDet)};
  vImage_Buffer vg = {pG.data(), kDet, kDet, static_cast<size_t>(kDet)};
  vImage_Buffer vr = {pR.data(), kDet, kDet, static_cast<size_t>(kDet)};
  vImage_Buffer va = {pA.data(), kDet, kDet, static_cast<size_t>(kDet)};
  if (vImageConvert_ARGB8888toPlanar8(&src, &vb, &vg, &vr, &va, kvImageNoFlags) !=
      kvImageNoError) {
    return false;
  }

  const size_t rowBytesF = static_cast<size_t>(kDet) * 4;
  float* chB = blob;
  float* chG = blob + n;
  float* chR = blob + 2 * n;
  vImage_Buffer fb = {chB, kDet, kDet, rowBytesF};
  vImage_Buffer fg = {chG, kDet, kDet, rowBytesF};
  vImage_Buffer fr = {chR, kDet, kDet, rowBytesF};
  if (vImageConvert_Planar8toPlanarF(&vb, &fb, 255.f, 0.f, kvImageNoFlags) !=
          kvImageNoError ||
      vImageConvert_Planar8toPlanarF(&vg, &fg, 255.f, 0.f, kvImageNoFlags) !=
          kvImageNoError ||
      vImageConvert_Planar8toPlanarF(&vr, &fr, 255.f, 0.f, kvImageNoFlags) !=
          kvImageNoError) {
    return false;
  }
  return true;
}

// 双线性采样（BGRA），越界按边缘钳制
inline void SampleBilinear(const ImageBuf& img, float x, float y, float* r,
                           float* g, float* b) {
  x = std::min(std::max(x, 0.f), static_cast<float>(img.w - 1));
  y = std::min(std::max(y, 0.f), static_cast<float>(img.h - 1));
  const int x0 = static_cast<int>(x), y0 = static_cast<int>(y);
  const int x1 = std::min(x0 + 1, img.w - 1), y1 = std::min(y0 + 1, img.h - 1);
  const float fx = x - x0, fy = y - y0;
  const uint8_t* p00 = &img.bgra[(static_cast<size_t>(y0) * img.w + x0) * 4];
  const uint8_t* p10 = &img.bgra[(static_cast<size_t>(y0) * img.w + x1) * 4];
  const uint8_t* p01 = &img.bgra[(static_cast<size_t>(y1) * img.w + x0) * 4];
  const uint8_t* p11 = &img.bgra[(static_cast<size_t>(y1) * img.w + x1) * 4];
  const float w00 = (1 - fx) * (1 - fy), w10 = fx * (1 - fy);
  const float w01 = (1 - fx) * fy, w11 = fx * fy;
  *b = p00[0] * w00 + p10[0] * w10 + p01[0] * w01 + p11[0] * w11;
  *g = p00[1] * w00 + p10[1] * w10 + p01[1] * w01 + p11[1] * w11;
  *r = p00[2] * w00 + p10[2] * w10 + p01[2] * w01 + p11[2] * w11;
}

}  // namespace

struct FaceEngine::Impl {
  Ort::Env env{ORT_LOGGING_LEVEL_WARNING, "photocore"};
  Ort::SessionOptions opts;
  std::unique_ptr<Ort::Session> det;
  std::unique_ptr<Ort::Session> rec;
  Ort::MemoryInfo mem{nullptr};
  std::vector<std::string> det_out;
  std::vector<std::string> rec_out;
  std::string det_in, rec_in;
  // true = ArcFace 口径（RGB，(x-127.5)/127.5）；false = SFace 口径（RGB，0–255）
  bool arcface = false;
};

FaceEngine::FaceEngine(const std::string& model_dir, int intra_threads,
                       std::string* err) {
  impl_ = std::make_unique<Impl>();
  try {
    impl_->opts.SetIntraOpNumThreads(intra_threads > 0 ? intra_threads : 1);
    impl_->opts.SetInterOpNumThreads(1);
    impl_->opts.SetLogSeverityLevel(3);  // 只报 ERROR，模型自带的初始化器警告不必打扰用户
    impl_->opts.SetGraphOptimizationLevel(
        GraphOptimizationLevel::ORT_ENABLE_ALL);
    impl_->opts.SetExecutionMode(ExecutionMode::ORT_SEQUENTIAL);

    const std::string det_path = model_dir + "/yunet.onnx";
    // 优先用 w600k_r50（ArcFace R50，512 维）：跨年龄/跨打扮明显更稳，
    // 单张嵌入代价约 56ms@4线程（SFace 8.7ms），全库人脸阶段从 4 分钟到 6 分钟。
    // 找不到就退回 sface.onnx（128 维），保证老环境还能跑。
    std::string rec_path = model_dir + "/w600k_r50.onnx";
    bool arcface = true;
    {
      std::error_code ec;
      if (!std::filesystem::exists(rec_path, ec)) {
        rec_path = model_dir + "/sface.onnx";
        arcface = false;
      }
    }
    impl_->arcface = arcface;
    impl_->det = std::make_unique<Ort::Session>(impl_->env, det_path.c_str(),
                                                impl_->opts);
    impl_->rec = std::make_unique<Ort::Session>(impl_->env, rec_path.c_str(),
                                                impl_->opts);
    impl_->mem = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);

    Ort::AllocatorWithDefaultOptions alloc;
    impl_->det_in = impl_->det->GetInputNameAllocated(0, alloc).get();
    for (size_t i = 0; i < impl_->det->GetOutputCount(); ++i) {
      impl_->det_out.push_back(
          impl_->det->GetOutputNameAllocated(i, alloc).get());
    }
    impl_->rec_in = impl_->rec->GetInputNameAllocated(0, alloc).get();
    impl_->rec_out.push_back(
        impl_->rec->GetOutputNameAllocated(0, alloc).get());
    ok_ = true;
  } catch (const std::exception& e) {
    if (err) *err = e.what();
    ok_ = false;
  }
}

FaceEngine::~FaceEngine() = default;

std::vector<FaceBox> FaceEngine::Detect(const ImageBuf& img,
                                        float score_thresh) {
  std::vector<FaceBox> result;
  if (!ok_ || !img.ok()) return result;

  static thread_local std::vector<float> blob;
  blob.resize(static_cast<size_t>(3) * kDet * kDet);
  if (!MakeDetBlob(img, blob.data())) return result;

  const std::array<int64_t, 4> shape{1, 3, kDet, kDet};
  Ort::Value input = Ort::Value::CreateTensor<float>(
      impl_->mem, blob.data(), blob.size(), shape.data(), 4);

  std::vector<const char*> out_names;
  out_names.reserve(impl_->det_out.size());
  for (auto& s : impl_->det_out) out_names.push_back(s.c_str());
  const char* in_names[] = {impl_->det_in.c_str()};

  std::vector<Ort::Value> outs;
  try {
    outs = impl_->det->Run(Ort::RunOptions{nullptr}, in_names, &input, 1,
                           out_names.data(), out_names.size());
  } catch (const std::exception&) {
    return result;
  }
  if (outs.size() < 12) return result;

  // 输出顺序与 OpenCV 实现一致：cls_8/16/32, obj_8/16/32, bbox_8/16/32, kps_8/16/32
  const int strides[3] = {8, 16, 32};
  for (int si = 0; si < 3; ++si) {
    const int stride = strides[si];
    const int cols = kDet / stride, rows = kDet / stride;
    const float* cls = outs[si].GetTensorMutableData<float>();
    const float* obj = outs[si + 3].GetTensorMutableData<float>();
    const float* bbox = outs[si + 6].GetTensorMutableData<float>();
    const float* kps = outs[si + 9].GetTensorMutableData<float>();

    for (int r = 0; r < rows; ++r) {
      for (int c = 0; c < cols; ++c) {
        const size_t idx = static_cast<size_t>(r) * cols + c;
        const float score =
            std::sqrt(Clamp01(cls[idx]) * Clamp01(obj[idx]));
        if (score < score_thresh) continue;

        const float cx = (c + bbox[idx * 4 + 0]) * stride;
        const float cy = (r + bbox[idx * 4 + 1]) * stride;
        const float w = std::exp(bbox[idx * 4 + 2]) * stride;
        const float h = std::exp(bbox[idx * 4 + 3]) * stride;

        FaceBox f;
        f.x = cx - w / 2.f;
        f.y = cy - h / 2.f;
        f.w = w;
        f.h = h;
        f.score = score;
        for (int n = 0; n < 5; ++n) {
          f.kps[n * 2] = (kps[idx * 10 + n * 2] + c) * stride;
          f.kps[n * 2 + 1] = (kps[idx * 10 + n * 2 + 1] + r) * stride;
        }
        result.push_back(f);
      }
    }
  }
  if (result.empty()) return result;

  // NMS（IoU 0.3，与 OpenCV 默认一致）
  std::sort(result.begin(), result.end(),
            [](const FaceBox& a, const FaceBox& b) { return a.score > b.score; });
  std::vector<FaceBox> kept;
  kept.reserve(result.size());
  for (const auto& f : result) {
    // 太小的人脸（640 输入下不足 14px）对“认人”没有价值，还会污染聚类
    if (f.w < kDet * 0.022f || f.h < kDet * 0.022f) continue;
    bool drop = false;
    for (const auto& k : kept) {
      if (IoU(f, k) > 0.3f) {
        drop = true;
        break;
      }
    }
    if (!drop) kept.push_back(f);
  }

  // 从 640 空间映射回解码图坐标
  const float sx = static_cast<float>(img.w) / kDet;
  const float sy = static_cast<float>(img.h) / kDet;
  for (auto& f : kept) {
    f.x *= sx;
    f.y *= sy;
    f.w *= sx;
    f.h *= sy;
    for (int n = 0; n < 5; ++n) {
      f.kps[n * 2] *= sx;
      f.kps[n * 2 + 1] *= sy;
    }
  }

  return kept;
}

bool FaceEngine::Embed(const ImageBuf& img, const FaceBox& face,
                       std::vector<float>* embedding) {
  if (!ok_ || !img.ok()) return false;

  // ---- 1. 相似变换（Umeyama，d=2 时可用旋转角闭式解）----
  double mx = 0, my = 0;
  for (int i = 0; i < 5; ++i) {
    mx += face.kps[i * 2];
    my += face.kps[i * 2 + 1];
  }
  mx /= 5;
  my /= 5;

  double a = 0, b = 0, var = 0;
  for (int i = 0; i < 5; ++i) {
    const double sx = face.kps[i * 2] - mx;
    const double sy = face.kps[i * 2 + 1] - my;
    const double dx = kRef[i][0] - kRefMean[0];
    const double dy = kRef[i][1] - kRefMean[1];
    a += sx * dy - sy * dx;
    b += sx * dx + sy * dy;
    var += sx * sx + sy * sy;
  }
  if (var < 1e-6) return false;
  const double theta = std::atan2(a, b);
  const double scale = std::sqrt(a * a + b * b) / var;
  if (!(scale > 1e-6)) return false;

  const double c = std::cos(theta), s = std::sin(theta);

  // ---- 2. 对齐并裁成 112×112 RGB float（SFace 要 RGB、0–255）----
  static thread_local std::vector<float> aligned;
  aligned.resize(static_cast<size_t>(3) * kAlign * kAlign);
  float* chR = aligned.data();
  float* chG = aligned.data() + kAlign * kAlign;
  float* chB = aligned.data() + 2 * kAlign * kAlign;

  for (int v = 0; v < kAlign; ++v) {
    for (int u = 0; u < kAlign; ++u) {
      const double dx = u - kRefMean[0];
      const double dy = v - kRefMean[1];
      // 逆变换：src = R^T * (dst - dstMean) / scale + srcMean
      const double sx = (c * dx + s * dy) / scale + mx;
      const double sy = (-s * dx + c * dy) / scale + my;
      float r, g, bl;
      SampleBilinear(img, static_cast<float>(sx), static_cast<float>(sy), &r,
                     &g, &bl);
      const int o = v * kAlign + u;
      if (impl_->arcface) {
        // ArcFace 预训练权重按 (x-127.5)/127.5 训练，喂 0–255 会让所有脸挤成一团
        chR[o] = (r - 127.5f) / 127.5f;
        chG[o] = (g - 127.5f) / 127.5f;
        chB[o] = (bl - 127.5f) / 127.5f;
      } else {
        chR[o] = r;
        chG[o] = g;
        chB[o] = bl;
      }
    }
  }

  // ---- 3. 推理 ----
  const std::array<int64_t, 4> shape{1, 3, kAlign, kAlign};
  Ort::Value input = Ort::Value::CreateTensor<float>(
      impl_->mem, aligned.data(), aligned.size(), shape.data(), 4);
  const char* in_names[] = {impl_->rec_in.c_str()};
  const char* out_names[] = {impl_->rec_out[0].c_str()};

  std::vector<Ort::Value> outs;
  try {
    outs = impl_->rec->Run(Ort::RunOptions{nullptr}, in_names, &input, 1,
                           out_names, 1);
  } catch (const std::exception&) {
    return false;
  }
  if (outs.empty()) return false;

  const float* feat = outs[0].GetTensorMutableData<float>();
  const auto info = outs[0].GetTensorTypeAndShapeInfo();
  const size_t dim = info.GetElementCount();
  if (dim != static_cast<size_t>(kDim)) return false;

  embedding->assign(feat, feat + dim);
  // L2 归一化，之后用点积即余弦相似度
  float norm = 0;
  for (float v : *embedding) norm += v * v;
  norm = std::sqrt(norm);
  if (norm < 1e-9f) return false;
  for (float& v : *embedding) v /= norm;
  return true;
}
