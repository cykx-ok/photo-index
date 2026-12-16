#include "ocr.h"

#include <cstring>

#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <Vision/Vision.h>

std::string pc_ocr_path(const char* path, bool fast) {
  @autoreleasepool {
    NSString* p = [NSString stringWithUTF8String:path];
    if (p == nil) return "";
    NSURL* url = [NSURL fileURLWithPath:p isDirectory:NO];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
    if (src == nullptr) return "";
    // 必须缩图再送 Vision：直接全尺寸（4096×3072）单张要 0.5 秒以上。
    // 2026-12 二次提速实测（1024/768/640/512 四档）：
    //   精确模式（截图）：1024 认字量是 1280 的 92%，耗时省约 15%；
    //   快速模式（照片）：640 仍能认出 35/39 张有字照片，耗时只有 1024 的 7 成。
    // 注意 Vision 的 Fast 等级不支持中文（整段识别为空），所以只能靠降分辨率提速。
    int max_px = 1024;
    if (const char* e = getenv("PHOTOCORE_OCR_PX")) {
      const int v = atoi(e);
      if (v >= 320 && v <= 4096) max_px = v;
    }
    if (fast && max_px > 640) max_px = 640;
    NSDictionary* opts = @{
      (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
      (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
      (id)kCGImageSourceThumbnailMaxPixelSize : @(max_px)
    };
    CGImageRef img = CGImageSourceCreateThumbnailAtIndex(
        src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    if (img == nullptr) return "";

    // 先做一次“有没有文字”的检测（比识别便宜一个数量级）。
    // 相机照片绝大多数没有文字，直接跳过识别能省下大半时间。
    // 实测：VNDetectTextRectangles 本身也要 200ms 级，整体没有提速还会漏字，
    // 所以默认关闭，只在需要研究时用环境变量打开。
    if (getenv("PHOTOCORE_OCR_GATE") && strcmp(getenv("PHOTOCORE_OCR_GATE"), "1") == 0) {
      VNDetectTextRectanglesRequest* probe =
          [[VNDetectTextRectanglesRequest alloc] init];
      probe.reportCharacterBoxes = NO;
      VNImageRequestHandler* ph =
          [[VNImageRequestHandler alloc] initWithCGImage:img options:@{}];
      NSError* perr = nil;
      const BOOL pok = [ph performRequests:@[ probe ] error:&perr];
      if (!pok || probe.results.count == 0) {
        CGImageRelease(img);
        return "";
      }
    }

    VNRecognizeTextRequest* req = [[VNRecognizeTextRequest alloc] init];
    req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    // 语言列表：中文模型本身就带拉丁字母，只留 zh-Hans 能省掉一份解码器开销。
    // PHOTOCORE_OCR_LANGS=zh,en 可以恢复双语（更准、更慢）。
    if (const char* e = getenv("PHOTOCORE_OCR_LANGS")) {
      if (strcmp(e, "zh,en") == 0) {
        req.recognitionLanguages = @[ @"zh-Hans", @"en-US" ];
      } else {
        req.recognitionLanguages = @[ @"zh-Hans" ];
      }
    } else {
      req.recognitionLanguages = @[ @"zh-Hans" ];
    }
    // 语言纠正会用词典回改识别结果，对“搜文字”帮助很小，却要多花 30% 时间。
    // 默认关掉；PHOTOCORE_OCR_LANGCORR=1 可以打开。
    bool langcorr = false;
    if (const char* e = getenv("PHOTOCORE_OCR_LANGCORR")) {
      langcorr = strcmp(e, "1") == 0;
    }
    req.usesLanguageCorrection = langcorr;
    // 识别器版本：rev2 比当前默认的 rev3 快约一倍，认出的字还略多（实测 162 vs 159 字/张）。
    // rev3 只在极端排版上略好，不值得为此多花一倍时间。PHOTOCORE_OCR_REV 可切回。
    if (const char* e = getenv("PHOTOCORE_OCR_REV")) {
      const int v = atoi(e);
      if (v >= 1 && v <= 3) req.revision = v;
    } else {
      req.revision = 2;
    }

    VNImageRequestHandler* handler =
        [[VNImageRequestHandler alloc] initWithCGImage:img options:@{}];
    NSString* text = @"";
    NSError* err = nil;
    if ([handler performRequests:@[ req ] error:&err]) {
      NSMutableArray<NSString*>* parts = [NSMutableArray array];
      for (VNRecognizedTextObservation* obs in req.results) {
        VNRecognizedText* t = [[obs topCandidates:1] firstObject];
        if (t.string.length > 0) [parts addObject:t.string];
      }
      text = [parts componentsJoinedByString:@" "];
    }
    CGImageRelease(img);

    std::string out = text.UTF8String ? text.UTF8String : "";
    // 制表符/换行会破坏“路径<TAB>文字”的行协议
    for (char& c : out) {
      if (c == '\t' || c == '\n' || c == '\r') c = ' ';
    }
    return out;
  }
}
