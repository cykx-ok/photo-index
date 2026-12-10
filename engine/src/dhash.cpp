#include "dhash.h"
#include "image.h"

bool pc_dhash_file(const char* path, uint64_t* out) {
  std::vector<uint8_t> gray;
  if (!pc_decode_gray_small(path, 9, 8, &gray)) return false;
  *out = pc_dhash_from_gray(gray.data());
  return true;
}
