# 随包依赖与许可记录

| 组件 | 随包材料 |
| --- | --- |
| CPython 3.12 | runtime/Python-LICENSE.txt |
| Pillow 13.0.0 | runtime/Licenses/pillow-13.0.0 |
| pillow-heif 1.9.0、libheif 及编解码器 | runtime/Licenses/pillow_heif-1.9.0/licenses，含 LICENSES_bundled.txt |
| pyjpegli 0.3.2 及其第三方材料 | runtime/Licenses/pyjpegli-0.3.2/licenses |
| turbojpeg 0.0.2 与 libjpeg-turbo | 安装包仅提供 METADATA，公开分发前需单独核对绑定和动态库的许可与分发要求 |
| SSIMULACRA2 参考实现与参数 | core/SSIMULACRA2-LICENSE |

NumPy、SciPy 及 Python 评分参考实现仅用于开发验证。正式包收集安装源内已有的许可和包描述，不代表公开发布审查已经完成。许可证文件及二进制依赖的实际清单由构建时生成。发布前应检查所有动态库来源、所需通知与源代码提供义务，完成 Developer ID 签名与 Apple 公证。
