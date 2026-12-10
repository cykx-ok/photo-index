#pragma once
#include <string>

// 单张图片文字识别（Vision 框架，中英文）。失败返回空串。
std::string pc_ocr_path(const char* path, bool fast);
