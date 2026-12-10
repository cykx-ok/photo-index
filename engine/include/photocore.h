#ifndef PHOTOCORE_H
#define PHOTOCORE_H

// PhotoCore 对外 C 接口：供 Flutter(dart:ffi) 或其他语言调用。
// 所有字符串均为 UTF-8。返回 0 表示成功，负数表示失败。

#include <stddef.h>

// 默认隐藏所有符号，只导出下面显式标记的 C 接口
#if defined(_WIN32)
#define PC_API __declspec(dllexport)
#else
#define PC_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct pc_ctx pc_ctx;

// 进度回调：kind="face"/"hash"/"ocr"；current 可为 NULL。
typedef void (*pc_progress_cb)(void* user, const char* kind, int done, int total, const char* current);
// 人物结果更新：每处理一批重新归并后调用，通知界面刷新
typedef void (*pc_partial_cb)(void* user, int people, int faces);

// 创建上下文。model_dir 指向含 yunet.onnx / sface.onnx 的目录；
// threads<=0 时按 CPU 核数自动取值。
PC_API pc_ctx* pc_create(const char* model_dir, int threads, char* err, size_t err_len);
PC_API void   pc_destroy(pc_ctx* ctx);
PC_API const char* pc_version(void);

// 生成一张缩略图（最长边 max_px 的 JPEG）。返回 1 成功、0 失败。
// 视频取预览帧（靠前画面，黑场自动后移），照片走 ImageIO。
PC_API int pc_thumb_file(pc_ctx* ctx, const char* src, const char* dst, int max_px);

// 同上，另外回吐视频时长（秒）；照片写 0。duration_sec 可为 nullptr。
PC_API int pc_thumb_file_meta(pc_ctx* ctx, const char* src, const char* dst,
                              int max_px, double* duration_sec);

// 单张相似度哈希；成功写出 64 位 dHash 并返回 1，失败返回 0。
PC_API int pc_hash_one(pc_ctx* ctx, const char* path, unsigned long long* out);

// 批量哈希：内部多线程，out 需由调用方准备 n 个元素；失败项对应值不变。
// 返回成功数量。
PC_API int pc_hash_many(pc_ctx* ctx, const char** paths, int n, unsigned long long* out,
                 pc_progress_cb cb, void* user);

// 指向 w*h 的灰度图（调用方释放 *out），用于界面显示缩略图等。
PC_API int pc_thumbnail_gray(pc_ctx* ctx, const char* path, int w, int h, unsigned char** out);

// 人脸扫描。root 为照片根目录，db 为 SQLite 路径，out_json 为结果文件。
// 已分析过的照片会跳过（增量）。可被 pc_face_stop 中断。
// 成功返回 0，out_people/out_faces 回传人物数与入簇人脸数；失败返回负数。
PC_API int pc_face_scan(pc_ctx* ctx, const char* root, const char* db, const char* out_json,
                 pc_progress_cb prog, pc_partial_cb partial, void* user,
                 int* out_people, int* out_faces, char* err, size_t err_len);

PC_API void pc_face_stop(pc_ctx* ctx);

// 单张图的文字识别（UTF-8，调用方用 pc_free 释放）。fast!=0 用快速模式。
PC_API const char* pc_ocr_one(pc_ctx* ctx, const char* path, int fast);
PC_API void pc_free(const char* p);

// 余弦相似度（两个已归一化的 128 维特征）
PC_API double pc_cosine(const float* a, const float* b, int dim);

// 基准测试：对 root 下前 n 张图做「解码 + 检测 + 特征」，返回平均每张毫秒数
PC_API double pc_face_bench(pc_ctx* ctx, const char* root, int n, int* faces,
                     char* err, size_t err_len);

// 单张图检测（调试/单张分析用）。boxes 需准备 max_faces*5 个 float，
// 依次写 x,y,w,h,score；返回检测到的人脸数，负数表示失败。
PC_API int pc_detect_one(pc_ctx* ctx, const char* path, float* boxes,
                         int max_faces);

#ifdef __cplusplus
}
#endif

#endif  // PHOTOCORE_H
