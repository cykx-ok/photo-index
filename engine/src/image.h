// 图片解码与缩放：ImageIO 解码（应用 EXIF 方向）+ Accelerate(vImage) 缩放。
// 不依赖 OpenCV；返回的像素是 BGRA，内存顺序 B,G,R,X（便于直接喂给 YuNet）。
#pragma once

#include <cstdint>
#include <string>
#include <vector>

struct ImageBuf {
  int w = 0;
  int h = 0;
  std::vector<uint8_t> bgra;  // 每像素 4 字节：B,G,R,X
  bool ok() const { return w > 0 && h > 0 && !bgra.empty(); }
};

// 解码图片，最长边不超过 max_dim；自动应用 EXIF 旋转。
bool pc_decode_bgra(const char* path, int max_dim, ImageBuf* out);

// 直接得到 w×h 的灰度图（9×8 dHash 专用）。内部按 160px 解码后高质量缩放。
bool pc_decode_gray_small(const char* path, int w, int h, std::vector<uint8_t>* out);

// 把 BGRA 缩放到指定尺寸（保持内容，不裁切），输出 BGRA。
bool pc_scale_bgra(const ImageBuf& src, int w, int h, std::vector<uint8_t>* out);

// 从 BGRA 里裁一个正方形（中心 cx,cy，边长 side），缩放到 out_size，写 JPEG。
// 用于“人物封面”：以脸为中心裁出头像，比整张照片缩略图干净得多。
bool pc_portrait_jpeg(const ImageBuf& img, float cx, float cy, float side,
                      int out_size, const char* dst, float quality);

// 导出压缩副本：保持原图长宽比，长边限制到 max_px（0 表示原尺寸），quality 0~1。
// keep_meta=true 时带上 EXIF/GPS 等元数据（方向信息会写入像素，不复写 Orientation）。
// 实况照片只导出静态图部分。返回 true 表示写盘成功。
__attribute__((visibility("default"))) bool pc_export_jpeg(const char* path, const char* dst, int max_px, float quality,
                    bool keep_meta);

// 生成缩略图并写盘（JPEG，最长边 max_px）。用于缩略图缓存。
bool pc_thumbnail_jpeg(const char* path, const char* dst, int max_px,
                       float quality);

// 视频预览帧 → JPEG。取靠前的画面（默认 0.05s，黑场会自动往后找），
// 让视频也有一张真实的预览图，而不是一个播放图标占位。
// duration_sec 可为 nullptr；成功时写入视频时长（秒），失败写 0。
bool pc_video_frame_jpeg(const char* path, const char* dst, int max_px,
                         float quality, double* duration_sec);

// 按扩展名判断是不是视频容器。
bool pc_is_video_path(const char* path);

// 用系统 Vision 的人脸检测复核一个候选框：YuNet 在圆形物体（马桶、碗、方向盘）
// 上会给到 0.9 的分数，几何和特征都对，只能靠另一套检测器把这类假脸挡掉。
// rect 为 img 坐标；内部会外扩 25% 再检测。线程安全。
bool pc_vision_check_face(const ImageBuf& img, float x, float y, float w, float h);
