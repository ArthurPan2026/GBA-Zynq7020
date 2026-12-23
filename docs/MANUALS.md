# GBA-Zynq7020 v2.0.0 · 手册审阅工程

适用产品为 v2.0.0，产品提交为 baa789dabf7d3e860efebd59517af8583ec47c72。文档拟用 Rev. 1.0，当前为审阅稿。固件、产品标签和已发布的校验清单保持原状。

## 生成六册审阅稿

在虚拟环境中安装 Python 3.12 或 3.15，准备 Microsoft YaHei 或 Noto Sans CJK SC。以下命令在工程根目录执行。构建器读取归档文件，不访问开发板。

```sh
python -m pip install git+https://github.com/ArthurPan2026/FPGADocs.git@11b84b3
fpgadocs docs/manifest.toml --out build/manual-review
```

使用带有可选 manuals 子命令的 FPGAFlow 源码时，可执行 `fpga-flow manuals docs/manifest.toml --out build/manual-review`。该入口需要单独安装 fpgadocs 并加入 PATH。已发布的 FPGAFlow 2.0.1 不包含此接口。

| 内容 | 中文源 | English source |
|---|---|---|
| Quick Start | [快速入门](zh-CN/manuals/QSG.md) | [Quick Start](en/manuals/QSG.md) |
| User Guide | [用户手册](zh-CN/manuals/UG.md) | [User Guide](en/manuals/UG.md) |
| Technical Reference | [技术参考](zh-CN/manuals/TRM.md) | [Technical Reference](en/manuals/TRM.md) |

源文件中的 include 指令由构建器按二级标题取节。figure 指令引入独立 SVG。实际读者使用生成的 PDF。清单中的 approved 为 false，在双语和证据复核前禁止正式发布。

## 数据和材料

[结构化摘录](evidence/routed.json)来自硬件运行 20261223T034809Z-2518d299c5。仅使用已有数据时无需安装 Vivado。若需从归档重建审阅证据 ZIP，请将 post-route 中的 timing_summary.rpt、hold_util_after.rpt 以及 profile-scenarios 下四份 timing_summary.rpt 放入独立目录 reports。四份场景报告分别命名为 480p60.rpt、720p60.rpt、1080p30.rpt 和 1080p60.rpt。

```sh
python docs/review_evidence.py reports build/manual-review/GBA-Evidence-review.zip
```

打包前逐项核对报告哈希。摘录保留原始数值。实板记录为发布版说明节选，不能充当串口原始日志。尚需补充实拍照片、同版固件的双语操作截图、案例及接口详图、正式英文审校、仿真与形式化证据筛选和素材授权检查。

## Review status

The documents target firmware v2.0.0. Install the pinned builder above, then run the offline build from the project root. The manuals are review copies. Captures, attribution, selected raw evidence and editorial checks are pending. Do not treat this branch as a firmware release.
