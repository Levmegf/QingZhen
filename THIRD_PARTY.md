# 第三方材料与分发边界

本仓库按文件来源区分授权。项目原创源码、界面、图标和原创文档采用 [MIT](LICENSE)。下列上游材料保留原条件。请在复制或修改时保留 [NOTICE](NOTICE)、版权、免责声明及适用的原文。仓库发布源码，不提供装有第三方运行环境的应用下载。

## 源码中实际包含的材料

| 位置 | 来源与条件 | 本项目的处理 |
|---|---|---|
| CoreNative/scorer.cpp、CoreNative/weights.h | [Pacidus / py-ssimulacra2 0.3.0](https://pypi.org/project/ssimulacra2/0.3.0/) · BSD-3-Clause | 根据评分逻辑及常量改写，加入原生 RGB 接口、分块计算和 NEON 双精度计算。保留 [Pacidus 原文](core/SSIMULACRA2-LICENSE) |
| 同上 | [JPEG XL 的 SSIMULACRA2](https://github.com/libjxl/libjxl/blob/191cf7e134add38459a460624ddb5fe7a16a176c/tools/ssimulacra2.cc) 与 [Opsin 参数](https://github.com/libjxl/libjxl/blob/191cf7e134add38459a460624ddb5fe7a16a176c/lib/jxl/opsin_params.h) · BSD-3-Clause | 保留 [版权和许可](Licenses/libjxl/LICENSE) 与 [上游专利声明](Licenses/libjxl/PATENTS)。专利声明范围以其原文为准 |
| core/jpeg_transform.py | 自行编写的 ctypes 接口，依据 [libjpeg-turbo 3.0.4 公开 ABI](https://github.com/libjpeg-turbo/libjpeg-turbo/blob/3.0.4/turbojpeg.h) | 没有复制 Python 绑定或 C 库实现。附上 [IJG 原文](Licenses/libjpeg-turbo/README.ijg)、[许可说明及 BSD 原文](Licenses/libjpeg-turbo/LICENSE.md) 和 [Arm SIMD 声明样例](Licenses/libjpeg-turbo/ARM-NEON-NOTICE.txt) |
| App/ui/presets.json | 项目整理的上传限制事实和适用范围，每条保留来源字段 | 原始页面及平台标识的权利归原权利人。缺少正式来源的条目仅供参考 |
| App/ui/logo.svg、App/Artwork.swift | 项目绘制的图标和插图 | SF Symbols 仅通过系统 API 按名称调用，未随仓库提供系统字体、Apple 图标或设计资源包 |

Arm SIMD 声明取自 [上游文件头](https://github.com/libjpeg-turbo/libjpeg-turbo/blob/3a53627306233013dcec61a90f0e9ed302ea5156/simd/arm/aarch64/jccolext-neon.c)。

## 由构建者在本机获取的组件

| 依赖 | 版本与许可线索 | 本机构建保留的资料 |
|---|---|---|
| [CPython](https://docs.python.org/3.12/license.html) | 可重定位的 3.12，PSF 条款及标准库各自的声明 | runtime/Python-LICENSE.txt。解释器供应方可能另含静态依赖 |
| [Pillow](https://pypi.org/project/pillow/13.0.0/) | 13.0.0，MIT-CMU。wheel 内含其他库 | wheel 的 licenses、METADATA、WHEEL、sboms。保留上游 CycloneDX 清单 |
| [pyjpegli](https://pypi.org/project/pyjpegli/0.3.2/) | 0.3.2，BSD-3-Clause | licenses 中的 JPEGli、Highway、libjpeg-turbo 等上游声明 |
| [libjpeg-turbo](https://github.com/libjpeg-turbo/libjpeg-turbo/releases/tag/3.0.4) | 3.0.4，IJG、BSD-3-Clause 与 SIMD 对应的 zlib 条件 | 本机只抽取 arm64 架构并临时签名，许可与致谢见上文 |
| HEIC | [Apple ImageIO](https://developer.apple.com/documentation/imageio)、[VideoToolbox](https://developer.apple.com/documentation/videotoolbox)、CoreMedia、CoreVideo、CoreGraphics | 链接 macOS 自带框架，未分发 Apple SDK 或框架副本。项目的 HEIC 桥接和容器处理代码采用 MIT |
| 仅测试使用 | [NumPy 2.3.5](https://pypi.org/project/numpy/2.3.5/)、[SciPy 1.17.1](https://pypi.org/project/scipy/1.17.1/)、[ssimulacra2 0.3.0](https://pypi.org/project/ssimulacra2/0.3.0/) | 独立开发环境保留各自 BSD 许可与第三方声明。应用不打包这些 Python 模块 |

构建后可在「帮助」面板点「开源许可」查看材料。Resources/ThirdPartyInventory.tsv 逐文件列出资源相对路径、字节数和 SHA-256。构建工具会对 Python 标准库进行筛选、压缩与字节码缓存，精简安装依赖，并对本机应用临时签名。

### 当前本机预览构建

- 使用 [python-build-standalone 20260825](https://github.com/astral-sh/python-build-standalone/releases/tag/20260825) 的 arm64 CPython 3.12.14。按同一版 PGO+LTO 完整归档的 PYTHON.json 核对静态组件。完整归档 SHA-256 为 `bce7da43c65a574be0185c9cf8ae8305c44afb53f746a05e8c51415c8c621bf7`。随附 [CPython、bzip2、Expat、libffi、liblzma、libuuid、mpdecimal、OpenSSL 3 和 SQLite 的上游声明](Licenses/python-standalone)。解释器文件由 uv 安装，完整归档仅供核对材料。
- Pillow 仅保留 _imaging 和 _webp 原生模块及其原生依赖，包含 TIFF、libjpeg-turbo、OpenJPEG、zlib-ng、XCB、Xau、liblzma、WebP、SharpYUV。wheel 的许可文本及 SBOM 随包保留，SBOM 还列出本应用未使用的模块。另附 [libjpeg-turbo 3.2.0](https://github.com/libjpeg-turbo/libjpeg-turbo/tree/3.2.0) 和 [zlib-ng 2.3.3](https://github.com/zlib-ng/zlib-ng/tree/2.3.3) 的[许可资料](Licenses/pillow)。
- 2.1.0 已移除 pillow-heif、libheif、libde265 与 x265。在本机预览构建中，HEIC 通过系统 API 调用。旧版本依赖和许可见对应标签。此变更不代表对特定产品、用途或市场作出 HEVC 专利授权保证。

## 下游分发

- 当前 GitHub 发布只提供源码，不包含运行环境、第三方动态库、测试照片或安装包。早期提交曾跟踪项目自身的 score.dylib 和 metal.dylib。
- 本机 DMG 使用临时签名，未公证。预览检查核实资源清单、许可文件、原生框架链接及被移除组件的常见特征。检查不能证明所有静态依赖或所有形式的再分发均已获得授权。
- 更换构建环境和组件时需复核其来源、版本与实际链接内容。正式分发前应按目标市场和用途确认编解码专利及其他权利，复查实际随包声明，完成 Developer ID 签名、公证和 Gatekeeper 核验。参考 [Apple 公证文档](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。
