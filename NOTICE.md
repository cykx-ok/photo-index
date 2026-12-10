# 第三方组件与模型许可 / Third-party notices

代码本体按根目录 [LICENSE](LICENSE)（MIT）发布。以下组件与模型**不在 MIT 范围内**，也不随本仓库分发：

- YuNet 2023mar (yunet.onnx): MIT
- SFace 2021dec (sface.onnx): Apache-2.0
- ArcFace w600k_r50 (w600k_r50.onnx, InsightFace): 非商用，仅限研究/个人使用，
  本仓库不包含该文件，由 scripts/fetch-models.sh 下载
- ONNX Runtime: MIT
- Google ML Kit / Apple Vision: 各自服务条款

---

各模型由 `scripts/fetch-models.sh` 按需下载，使用前请自行确认许可是否覆盖你的用途（尤其是 ArcFace w600k_r50 仅限非商用研究 / 个人使用）。若你需要商用，可在设置里切到 SFace（Apache-2.0）或 YuNet-only 的降级方案。
