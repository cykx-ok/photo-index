#pragma once

#include <memory>
#include <string>
#include <vector>

#include "image.h"

// 一张人脸的检测结果，坐标基于“解码图”（最长边 1280）
struct FaceBox {
  float x = 0, y = 0, w = 0, h = 0;
  float score = 0;
  float kps[10] = {0};  // 右眼、左眼、鼻尖、右嘴角、左嘴角（x,y 交替）
};

// YuNet 检测 + ArcFace 特征（w600k_r50，512 维）。线程安全：内部不使用可变共享状态（缓冲区为 thread_local），
// 因此可以多个线程共用一个实例。
class FaceEngine {
 public:
  FaceEngine(const std::string& model_dir, int intra_threads, std::string* err);
  ~FaceEngine();
  bool ok() const { return ok_; }

  // img 需为 BGRA；返回检测到的人脸（已做 NMS，按分数降序）
  std::vector<FaceBox> Detect(const ImageBuf& img, float score_thresh = 0.6f);

  // 五点对齐 + 特征提取；embedding 为 512 维、已 L2 归一化
  bool Embed(const ImageBuf& img, const FaceBox& face, std::vector<float>* embedding);

  static constexpr int kDim = 512;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
  bool ok_ = false;
};
