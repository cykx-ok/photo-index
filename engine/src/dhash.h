#pragma once
#include <cstdint>
#include <vector>

// 9×8 差分哈希（dHash）：横向相邻像素比较，得 64 位。
// 对缩放、轻微调色、重新压缩稳定，适合找重复照片。
inline uint64_t pc_dhash_from_gray(const uint8_t* g) {
  uint64_t h = 0;
  for (int y = 0; y < 8; ++y) {
    for (int x = 0; x < 8; ++x) {
      const int i = y * 9 + x;
      h = (h << 1) | (g[i] < g[i + 1] ? 1ull : 0ull);
    }
  }
  return h;
}

// 直接对文件算哈希；失败返回 false
bool pc_dhash_file(const char* path, uint64_t* out);
