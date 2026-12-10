#include "image.h"

#import <Accelerate/Accelerate.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <AVFoundation/AVFoundation.h>
#import <Vision/Vision.h>

#include <algorithm>
#include <cstdlib>
#include <cctype>
#include <cmath>
#include <cstring>
#include <string>

namespace {

// 用 ImageIO 直接生成缩略图：从 JPEG/HEIC 的 DCT 层抽样解码，比整图解码快一个量级。
CGImageRef CreateThumb(const char* path, int maxDim) {
  NSString* s = [NSString stringWithUTF8String:path];
  if (s == nil) return nullptr;
  NSURL* url = [NSURL fileURLWithPath:s isDirectory:NO];
  CGImageSourceRef src =
      CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
  if (src == nullptr) return nullptr;

  NSDictionary* opts = @{
    (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
    (id)kCGImageSourceThumbnailMaxPixelSize : @(maxDim),
    // 应用 EXIF 方向，否则竖拍照片会躺着
    (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
    (id)kCGImageSourceShouldCacheImmediately : @YES,
  };
  CGImageRef img = CGImageSourceCreateThumbnailAtIndex(
      src, 0, (__bridge CFDictionaryRef)opts);
  CFRelease(src);
  return img;
}

// CGImage → BGRA 紧凑缓冲区（处理 rowBytes 对齐）
bool ToBgra(CGImageRef img, ImageBuf* out) {
  const size_t w = CGImageGetWidth(img);
  const size_t h = CGImageGetHeight(img);
  if (w == 0 || h == 0) return false;

  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  vImage_CGImageFormat fmt = {
      .bitsPerComponent = 8,
      .bitsPerPixel = 32,
      .colorSpace = cs,
      // 内存字节序 B,G,R,X —— 正好是 YuNet 需要的通道顺序
      .bitmapInfo = kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little,
      .version = 0,
      .decode = nullptr,
      .renderingIntent = kCGRenderingIntentDefault,
  };
  vImage_Buffer buf = {};
  vImage_Error err = vImageBuffer_InitWithCGImage(&buf, &fmt, nullptr, img,
                                                  kvImageNoFlags);
  CGColorSpaceRelease(cs);
  if (err != kvImageNoError) return false;

  out->w = static_cast<int>(buf.width);
  out->h = static_cast<int>(buf.height);
  const size_t rowBytes = static_cast<size_t>(buf.width) * 4;
  out->bgra.resize(rowBytes * buf.height);
  const uint8_t* p = static_cast<const uint8_t*>(buf.data);
  if (buf.rowBytes == rowBytes) {
    memcpy(out->bgra.data(), p, rowBytes * buf.height);
  } else {
    for (size_t y = 0; y < buf.height; ++y) {
      memcpy(out->bgra.data() + y * rowBytes, p + y * buf.rowBytes, rowBytes);
    }
  }
  free(buf.data);
  return true;
}

}  // namespace

bool pc_decode_bgra(const char* path, int max_dim, ImageBuf* out) {
  @autoreleasepool {
    CGImageRef img = CreateThumb(path, max_dim);
    if (img == nullptr) return false;
    const bool ok = ToBgra(img, out);
    CGImageRelease(img);
    return ok;
  }
}

bool pc_decode_gray_small(const char* path, int w, int h,
                          std::vector<uint8_t>* out) {
  ImageBuf mid;
  // 先解到 160px：足够保留结构，又比整图快得多
  if (!pc_decode_bgra(path, 160, &mid)) return false;

  std::vector<uint8_t> gray(static_cast<size_t>(mid.w) * mid.h);
  vImage_Buffer src = {mid.bgra.data(), static_cast<vImagePixelCount>(mid.h),
                       static_cast<vImagePixelCount>(mid.w),
                       static_cast<size_t>(mid.w) * 4};
  vImage_Buffer dst = {gray.data(), static_cast<vImagePixelCount>(mid.h),
                       static_cast<vImagePixelCount>(mid.w),
                       static_cast<size_t>(mid.w)};
  // 内存顺序是 B,G,R,X（BT.601 加权），除数是 256
  const int16_t kGray[4] = {29, 150, 77, 0};
  if (vImageMatrixMultiply_ARGB8888ToPlanar8(&src, &dst, kGray, 256, nullptr, 0,
                                             kvImageNoFlags) != kvImageNoError) {
    return false;
  }

  std::vector<uint8_t> small(static_cast<size_t>(w) * h);
  vImage_Buffer s = {small.data(), static_cast<vImagePixelCount>(h),
                     static_cast<vImagePixelCount>(w),
                     static_cast<size_t>(w)};
  if (vImageScale_Planar8(&dst, &s, nullptr, kvImageHighQualityResampling) !=
      kvImageNoError) {
    return false;
  }
  *out = std::move(small);
  return true;
}

bool pc_scale_bgra(const ImageBuf& src, int w, int h,
                   std::vector<uint8_t>* out) {
  if (!src.ok() || w <= 0 || h <= 0) return false;
  out->resize(static_cast<size_t>(w) * h * 4);
  vImage_Buffer s = {const_cast<uint8_t*>(src.bgra.data()),
                     static_cast<vImagePixelCount>(src.h),
                     static_cast<vImagePixelCount>(src.w),
                     static_cast<size_t>(src.w) * 4};
  vImage_Buffer d = {out->data(), static_cast<vImagePixelCount>(h),
                     static_cast<vImagePixelCount>(w), static_cast<size_t>(w) * 4};
  return vImageScale_ARGB8888(&s, &d, nullptr, kvImageHighQualityResampling) ==
         kvImageNoError;
}

bool pc_vision_check_face(const ImageBuf& img, float x, float y, float w, float h) {
  if (!img.ok() || w < 8 || h < 8) return false;
  @autoreleasepool {
    int x0 = static_cast<int>(x - w * 0.25f);
    int y0 = static_cast<int>(y - h * 0.25f);
    int x1 = static_cast<int>(x + w * 1.25f);
    int y1 = static_cast<int>(y + h * 1.25f);
    x0 = std::max(0, std::min(x0, img.w - 1));
    y0 = std::max(0, std::min(y0, img.h - 1));
    x1 = std::max(x0 + 1, std::min(x1, img.w));
    y1 = std::max(y0 + 1, std::min(y1, img.h));
    const int cw = x1 - x0, ch = y1 - y0;

    std::vector<uint8_t> crop(static_cast<size_t>(cw) * ch * 4);
    for (int r = 0; r < ch; ++r) {
      memcpy(crop.data() + static_cast<size_t>(r) * cw * 4,
             img.bgra.data() + (static_cast<size_t>(y0 + r) * img.w + x0) * 4,
             static_cast<size_t>(cw) * 4);
    }

    // Vision 在小图上会直接漏检（实测 112px 的紧凑人脸只剩 36% 通过），
    // 先按整数倍放大到短边至少 192px，再交给它。
    int ow = cw, oh = ch;
    std::vector<uint8_t> up;
    if (std::min(cw, ch) < 192) {
      int k = (192 + std::min(cw, ch) - 1) / std::min(cw, ch);
      if (k > 3) k = 3;
      ow = cw * k;
      oh = ch * k;
      up.resize(static_cast<size_t>(ow) * oh * 4);
      vImage_Buffer src = {crop.data(), static_cast<vImagePixelCount>(ch),
                           static_cast<vImagePixelCount>(cw),
                           static_cast<size_t>(cw) * 4};
      vImage_Buffer dst = {up.data(), static_cast<vImagePixelCount>(oh),
                           static_cast<vImagePixelCount>(ow),
                           static_cast<size_t>(ow) * 4};
      if (vImageScale_ARGB8888(&src, &dst, nullptr, kvImageHighQualityResampling) !=
          kvImageNoError) {
        return false;
      }
    }

    uint8_t* px = up.empty() ? crop.data() : up.data();
    vImage_Buffer buf = {px, static_cast<vImagePixelCount>(oh),
                         static_cast<vImagePixelCount>(ow),
                         static_cast<size_t>(ow) * 4};
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    vImage_CGImageFormat fmt = {
        .bitsPerComponent = 8,
        .bitsPerPixel = 32,
        .colorSpace = cs,
        .bitmapInfo = kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little,
        .version = 0,
        .decode = nullptr,
        .renderingIntent = kCGRenderingIntentDefault,
    };
    CGImageRef cg = vImageCreateCGImageFromBuffer(&buf, &fmt, nullptr, nullptr,
                                                  kvImageNoFlags, nullptr);
    CGColorSpaceRelease(cs);
    if (cg == nullptr) return false;

    VNDetectFaceRectanglesRequest* req = [[VNDetectFaceRectanglesRequest alloc] init];
    VNImageRequestHandler* handler =
        [[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
    NSError* err = nil;
    BOOL ran = [handler performRequests:@[ req ] error:&err];
    const bool found = ran && req.results.count > 0;
    CGImageRelease(cg);
    return found;
  }
}

// 生成缩略图并写盘（JPEG）。缩略图缓存是“用磁盘换时间”的第一号手段：
// 界面滚动和后续分析都读小图，不用每次解码几千像素的原图。
bool pc_portrait_jpeg(const ImageBuf& img, float cx, float cy, float side,
                      int out_size, const char* dst, float quality) {
  @autoreleasepool {
    if (!img.ok() || out_size <= 0) return false;
    CGFloat w = img.w, h = img.h;
    if (side < 8 || side > (CGFloat)std::max(img.w, img.h)) {
      side = (CGFloat)std::min(img.w, img.h);
    }
    if (side > w) side = w;
    if (side > h) side = h;
    if (side < 4) return false;
    // 挪“中心”而不是挪“窗口”：靠边的人脸也要待在画面正中，
    // 否则会被裁成只有半张脸（贴边自拍最常见）。
    if (cx < side / 2) cx = side / 2;
    if (cy < side / 2) cy = side / 2;
    if (cx > w - side / 2) cx = w - side / 2;
    if (cy > h - side / 2) cy = h - side / 2;
    const CGFloat x = cx - side / 2, y = cy - side / 2;

    // BGRA 缓冲直接包成 CGImage（不拷贝），再按矩形裁切
    CGDataProviderRef prov = CGDataProviderCreateWithData(
        nullptr, img.bgra.data(),
        static_cast<size_t>(img.w) * img.h * 4, nullptr);
    if (!prov) return false;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGImageRef full = CGImageCreate(
        img.w, img.h, 8, 32, static_cast<size_t>(img.w) * 4, cs,
        kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little, prov, nullptr,
        false, kCGRenderingIntentDefault);
    CGDataProviderRelease(prov);
    if (!full) {
      CGColorSpaceRelease(cs);
      return false;
    }
    CGImageRef crop = CGImageCreateWithImageInRect(
        full, CGRectMake(x, y, side, side));
    CGImageRelease(full);
    if (!crop) {
      CGColorSpaceRelease(cs);
      return false;
    }

    // 画到 out_size×out_size，自带高质量插值
    CGContextRef ctx = CGBitmapContextCreate(
        nullptr, out_size, out_size, 8, static_cast<size_t>(out_size) * 4, cs,
        kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!ctx) {
      CGImageRelease(crop);
      return false;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, out_size, out_size), crop);
    CGImageRelease(crop);
    CGImageRef scaled = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!scaled) return false;

    NSString* out = [NSString stringWithUTF8String:dst];
    NSURL* dstUrl = [NSURL fileURLWithPath:out isDirectory:NO];
    CGImageDestinationRef d = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)dstUrl, (__bridge CFStringRef)@"public.jpeg", 1, nullptr);
    if (!d) {
      CGImageRelease(scaled);
      return false;
    }
    NSDictionary* props = @{(id)kCGImageDestinationLossyCompressionQuality : @(quality)};
    CGImageDestinationAddImage(d, scaled, (__bridge CFDictionaryRef)props);
    const bool ok = CGImageDestinationFinalize(d);
    CFRelease(d);
    CGImageRelease(scaled);
    return ok;
  }
}

bool pc_export_jpeg(const char* path, const char* dst, int max_px, float quality,
                    bool keep_meta) {
  @autoreleasepool {
    NSString* src = [NSString stringWithUTF8String:path];
    NSString* out = [NSString stringWithUTF8String:dst];
    if (!src || !out) return false;
    NSURL* url = [NSURL fileURLWithPath:src isDirectory:NO];
    CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
    if (!s) return false;
    NSDictionary* props = (__bridge_transfer NSDictionary*)CGImageSourceCopyPropertiesAtIndex(
        s, 0, nullptr);

    int px = max_px;
    if (px <= 0) {
      // 0 = 保持原尺寸：用原始像素长边当上限（缩略接口只会缩小，不会放大）。
      NSNumber* w = props ? props[(id)kCGImagePropertyPixelWidth] : nil;
      NSNumber* h = props ? props[(id)kCGImagePropertyPixelHeight] : nil;
      const double m = MAX(w.doubleValue, h.doubleValue);
      px = m > 0 ? static_cast<int>(m) : 8192;
    }

    NSDictionary* opt = @{
      (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
      (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
      (id)kCGImageSourceThumbnailMaxPixelSize : @(px)
    };
    CGImageRef img = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)opt);
    CFRelease(s);
    if (!img) return false;

    NSMutableDictionary* dst_props = nil;
    if (keep_meta && props) {
      dst_props = [props mutableCopy];
      // 像素已经被摆正，方向标记必须清掉，否则看图软件会再转一次。
      [dst_props removeObjectForKey:(id)kCGImagePropertyOrientation];
      NSMutableDictionary* tiff = [dst_props[(id)kCGImagePropertyTIFFDictionary] mutableCopy];
      if (tiff) {
        [tiff removeObjectForKey:(id)kCGImagePropertyTIFFOrientation];
        dst_props[(id)kCGImagePropertyTIFFDictionary] = tiff;
      }
      NSMutableDictionary* exif = [dst_props[(id)kCGImagePropertyExifDictionary] mutableCopy];
      if (exif) {
        [exif removeObjectForKey:(id)kCGImagePropertyExifPixelXDimension];
        [exif removeObjectForKey:(id)kCGImagePropertyExifPixelYDimension];
        dst_props[(id)kCGImagePropertyExifDictionary] = exif;
      }
      // 大图缩成小图后这些字段会失真，交给系统按实际像素重写。
      [dst_props removeObjectForKey:(id)kCGImagePropertyPixelWidth];
      [dst_props removeObjectForKey:(id)kCGImagePropertyPixelHeight];
    }

    NSURL* dstUrl = [NSURL fileURLWithPath:out isDirectory:NO];
    CGImageDestinationRef d = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)dstUrl, (__bridge CFStringRef)@"public.jpeg", 1, nullptr);
    if (!d) {
      CGImageRelease(img);
      return false;
    }
    NSMutableDictionary* final_props = dst_props ? dst_props : [NSMutableDictionary dictionary];
    final_props[(id)kCGImageDestinationLossyCompressionQuality] = @(quality);
    CGImageDestinationAddImage(d, img, (__bridge CFDictionaryRef)final_props);
    const bool ok = CGImageDestinationFinalize(d);
    CFRelease(d);
    CGImageRelease(img);
    return ok;
  }
}

bool pc_thumbnail_jpeg(const char* path, const char* dst, int max_px,
                       float quality) {
  @autoreleasepool {
    NSString* src = [NSString stringWithUTF8String:path];
    NSString* out = [NSString stringWithUTF8String:dst];
    if (!src || !out) return false;
    NSURL* url = [NSURL fileURLWithPath:src isDirectory:NO];
    CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
    if (!s) return false;
    NSDictionary* opts = @{
      (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
      (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
      (id)kCGImageSourceThumbnailMaxPixelSize : @(max_px)
    };
    CGImageRef img = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(s);
    if (!img) return false;
    NSURL* dstUrl = [NSURL fileURLWithPath:out isDirectory:NO];
    CGImageDestinationRef d = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)dstUrl, (__bridge CFStringRef)@"public.jpeg", 1, nullptr);
    if (!d) {
      CGImageRelease(img);
      return false;
    }
    NSDictionary* props = @{(id)kCGImageDestinationLossyCompressionQuality : @(quality)};
    CGImageDestinationAddImage(d, img, (__bridge CFDictionaryRef)props);
    const bool ok = CGImageDestinationFinalize(d);
    CFRelease(d);
    CGImageRelease(img);
    return ok;
  }
}

// ---------------------------------------------------------------- 视频预览帧

bool pc_is_video_path(const char* path) {
  if (!path) return false;
  std::string p(path);
  const size_t dot = p.find_last_of('.');
  if (dot == std::string::npos) return false;
  std::string ext = p.substr(dot + 1);
  for (char& c : ext) c = static_cast<char>(::tolower(c));
  static const char* kVideoExts[] = {"mov", "mp4", "m4v", "avi", "mkv",
                                     "3gp", "webm", "mpg", "mpeg", "wmv"};
  for (const char* e : kVideoExts) {
    if (ext == e) return true;
  }
  return false;
}

namespace {

// 16×16 缩略图的平均亮度：用来识别"视频开头就是一片黑"的情况。
double MeanLuma(CGImageRef img) {
  const size_t w = 16, h = 16;
  std::vector<uint8_t> buf(w * h * 4, 0);
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(buf.data(), w, h, 8, w * 4, cs,
                                         kCGImageAlphaPremultipliedLast |
                                             kCGBitmapByteOrder32Big);
  CGColorSpaceRelease(cs);
  if (!c) return 0;
  CGContextDrawImage(c, CGRectMake(0, 0, static_cast<CGFloat>(w),
                                  static_cast<CGFloat>(h)), img);
  CGContextRelease(c);
  double sum = 0;
  for (size_t i = 0; i < w * h; ++i) {
    sum += 0.299 * buf[i * 4] + 0.587 * buf[i * 4 + 1] + 0.114 * buf[i * 4 + 2];
  }
  return sum / static_cast<double>(w * h);
}

bool WriteJpeg(CGImageRef img, const char* dst, float quality) {
  NSURL* dstUrl = [NSURL fileURLWithPath:[NSString stringWithUTF8String:dst]
                             isDirectory:NO];
  CGImageDestinationRef d = CGImageDestinationCreateWithURL(
      (__bridge CFURLRef)dstUrl, (__bridge CFStringRef)@"public.jpeg", 1, nullptr);
  if (!d) return false;
  NSDictionary* props = @{(id)kCGImageDestinationLossyCompressionQuality : @(quality)};
  CGImageDestinationAddImage(d, img, (__bridge CFDictionaryRef)props);
  const bool ok = CGImageDestinationFinalize(d);
  CFRelease(d);
  return ok;
}

}  // namespace

bool pc_video_frame_jpeg(const char* path, const char* dst, int max_px,
                         float quality, double* duration_sec) {
  if (duration_sec) *duration_sec = 0;
  if (!path || !dst) return false;
  @autoreleasepool {
    NSString* sp = [NSString stringWithUTF8String:path];
    if (sp == nil) return false;
    NSURL* url = [NSURL fileURLWithPath:sp isDirectory:NO];
    AVURLAsset* asset = [AVURLAsset URLAssetWithURL:url options:nil];
    if (asset == nil) return false;

    double dur = CMTimeGetSeconds(asset.duration);
    if (!std::isfinite(dur) || dur < 0) dur = 0;
    if (duration_sec) *duration_sec = dur;

    AVAssetImageGenerator* gen = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    gen.appliesPreferredTrackTransform = YES;
    gen.maximumSize = CGSizeMake(max_px, max_px);
    // 宽容 0.35s：允许解码器就近取关键帧，比精确抽帧快好几倍。
    gen.requestedTimeToleranceBefore = CMTimeMakeWithSeconds(0.35, 600);
    gen.requestedTimeToleranceAfter = CMTimeMakeWithSeconds(0.35, 600);

    // 候选时间点：0.05s（避开编码器起手黑场）→ 10% → 33%。
    // 拿到的帧太黑（平均亮度 < 18）就往后找，取其中最亮的一张，
    // 否则夜间视频的预览图会是一块纯黑。
    std::vector<double> tries{0.05};
    if (dur > 1.0) {
      tries.push_back(dur * 0.10);
      tries.push_back(dur * 0.33);
    }

    CGImageRef best = nullptr;
    double bestLuma = -1;
    for (double t : tries) {
      if (dur > 0.1 && t > dur - 0.05) t = dur - 0.05;
      if (t < 0) t = 0;
      CGImageRef img = [gen copyCGImageAtTime:CMTimeMakeWithSeconds(t, 600)
                                   actualTime:nullptr
                                        error:nullptr];
      if (!img) continue;
      const double luma = MeanLuma(img);
      if (!best || luma > bestLuma + 6.0) {
        if (best) CGImageRelease(best);
        best = img;
        bestLuma = luma;
      } else {
        CGImageRelease(img);
      }
      if (bestLuma >= 18.0) break;
    }
    if (!best) return false;
    const bool ok = WriteJpeg(best, dst, quality);
    CGImageRelease(best);
    return ok;
  }
}
